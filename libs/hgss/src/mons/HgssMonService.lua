-- HGSS mon service: the sole runtime owner of the live party, the exact
-- Generation-IV creation generator, the mon factory bound to HGSS
-- player/version policy, and every immediate mon/party script operation.
-- Constructed once per field runtime from a validated catalog and the
-- canonical mons save bucket; screens, scripts, and the follower selector
-- borrow it, and save capture asks it for a canonical bucket. Consumers
-- observe party changes by polling partyRevision; there are no callbacks.
-- Pure domain module: no rendering, actors, assets, or love resources.

local Experience = require("libs.mons.src.gen4.Experience")
local Friendship = require("libs.mons.src.gen4.Friendship")
local Moves = require("libs.mons.src.gen4.Moves")
local Mon = require("libs.mons.src.Mon")
local Party = require("libs.mons.src.Party")
local MonFactory = require("libs.mons.src.gen4.MonFactory")
local MonsErrors = require("libs.mons.src.errors")
local MonsSave = require("libs.mons.src.MonsSave")
local MonStats = require("libs.mons.src.gen4.MonStats")
local NativeLegality = require("libs.mons.src.gen4.NativeLegality")
local Personality = require("libs.mons.src.gen4.Personality")
local Errors = require("libs.errors.src.Errors")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")
local GameStats = require("libs.hgss.src.mons.GameStats")

---@class HgssMonService
---@field private _catalog MonCatalog
---@field private _context MonsSave.Context
---@field private _party Party
---@field private _boxes Boxes
---@field private _rng Gen4Lcrng
---@field private _factory MonFactory
---@field private _profile { name: string, gender: integer, trainerId: integer }
---@field private _game string
---@field private _language string
---@field private _mapSection integer|fun(): integer|nil
---@field private _date MonDate|(fun(): MonDate)|nil
---@field private _dex table<string, unknown>|nil borrowed authoritative dex knowledge behind receipt and form registration (nil on headless seams; receipt and registration operations fail without it)
---@field private _stats table<string, unknown>|nil borrowed live game-stats owner behind receipt counts (nil on headless seams; receipt skips counts without it)
local HgssMonService = {}
HgssMonService.__index = HgssMonService

-- Native game identities (the retail ROM's version layout; the domain
-- tests pin heartgold to 7 and soulsilver to 8).
HgssMonService.GAMES = {
  sapphire = 1,
  ruby = 2,
  emerald = 3,
  firered = 4,
  leafgreen = 5,
  heartgold = 7,
  soulsilver = 8,
  diamond = 10,
  pearl = 11,
  platinum = 12,
  gamecube = 15,
}

-- Native language identities in the Generation-IV mon data layout.
HgssMonService.LANGUAGES = {
  japanese = 1,
  english = 2,
  french = 3,
  italian = 4,
  german = 5,
  spanish = 7,
  korean = 8,
}

-- Source gender values written at the script variable boundary.
HgssMonService.GENDER_MALE = 0
HgssMonService.GENDER_FEMALE = 1
HgssMonService.GENDERLESS = 2

-- Absent-slot sentinel written at the script variable boundary when a party
-- search finds no mon. Six is the source party size, never a valid slot.
HgssMonService.NO_SLOT = 6

-- Nature display names in native 0..24 order.
local NATURE_NAMES = {
  "Hardy",
  "Lonely",
  "Brave",
  "Adamant",
  "Naughty",
  "Bold",
  "Docile",
  "Relaxed",
  "Impish",
  "Lax",
  "Timid",
  "Hasty",
  "Serious",
  "Jolly",
  "Naive",
  "Modest",
  "Mild",
  "Quiet",
  "Bashful",
  "Rash",
  "Calm",
  "Gentle",
  "Sassy",
  "Careful",
  "Quirky",
}

-- Contest value keys in native contest-type order.
local CONTEST_KEYS = { "cool", "beauty", "cute", "smart", "tough", "sheen" }

-- The source packed gift base (MAPSEC_GIFT 2000) and its mystery-zone section:
-- a meeting record above the gift base reads the mystery zone
-- (include/constants/map_sections.h, BoxMonSetTrainerMemo case 6).
local HGSS_GIFT_LOCATION_BASE = 2000
local HGSS_MYSTERY_ZONE_SECTION = 0
-- The original Togepi gift always records Mr. Pokemon's gift map section
-- (Mapsec_FromTypeAndIndex(MAPSECTYPE_GIFT, MAPLOC(METLOC_MR_POKEMON))).
local HGSS_MR_POKEMON_GIFT_LOCATION = 2013

-- Generated catalog type keys project to the native Gen-IV identities only
-- when a script result crosses the HGSS adapter boundary.
local NATIVE_TYPE_IDS = {
  normal = 0,
  fighting = 1,
  flying = 2,
  poison = 3,
  ground = 4,
  rock = 5,
  bug = 6,
  ghost = 7,
  steel = 8,
  mystery = 9,
  fire = 10,
  water = 11,
  grass = 12,
  electric = 13,
  psychic = 14,
  ice = 15,
  dragon = 16,
  dark = 17,
}

---@param nature integer
---@return string
function HgssMonService.natureName(nature)
  assert(
    type(nature) == "number" and nature % 1 == 0 and nature >= 0 and nature <= 24,
    "nature name requires an integer in 0..24"
  )
  return NATURE_NAMES[nature + 1]
end

---@alias MonDate { year: integer, month: integer, day: integer }

---@class HgssMonServiceOptions
---@field catalog MonCatalog
---@field bucket MonsSave.Bucket
---@field profile { name: string, gender: integer, trainerId: integer }
---@field game string
---@field language string
---@field charmap table<string, unknown>
---@field games table<string, integer>?
---@field languages table<string, integer>?
---@field items table<string, unknown>?
---@field balls table<string, unknown>?
---@field mapSection? integer|fun(): integer|nil
---@field date? MonDate|(fun(): MonDate)|nil
---@field dateProvider? (fun(): MonDate)|nil
---@field dex? table<string, unknown> borrowed authoritative dex knowledge behind receipt and form registration (required in production; absent only on headless seams)
---@field stats? table<string, unknown> borrowed live game-stats owner behind receipt counts (absent only until the field composes its stats owner)
---@param opts HgssMonServiceOptions
---@return HgssMonService
function HgssMonService.new(opts)
  assert(type(opts) == "table", "mon service requires an options record")
  assert(opts.catalog ~= nil, "mon service requires a catalog")
  assert(type(opts.bucket) == "table", "mon service requires a mons bucket")
  assert(type(opts.profile) == "table", "mon service requires an owner profile")
  assert(type(opts.game) == "string", "mon service requires a game key")
  assert(type(opts.language) == "string", "mon service requires a language key")
  assert(type(opts.charmap) == "table", "mon service requires a charmap")
  local games = opts.games or HgssMonService.GAMES
  local languages = opts.languages or HgssMonService.LANGUAGES
  assert(type(games) == "table" and games[opts.game] ~= nil, "mon service game must resolve")
  assert(type(languages) == "table" and languages[opts.language] ~= nil, "mon service language must resolve")
  -- Item and ball identities resolve through the generated catalog alone;
  -- no runtime numbering table is built or consulted.
  local context = {
    catalog = opts.catalog,
    charmap = opts.charmap,
    games = games,
    languages = languages,
  }
  local restored = MonsSave.restore(opts.bucket, context)
  local profile = {
    name = opts.profile.name,
    gender = opts.profile.gender,
    trainerId = opts.profile.trainerId,
  }
  assert(type(profile.name) == "string", "mon service profile requires a trainer name")
  assert(type(profile.trainerId) == "number", "mon service profile requires a trainer id")
  local factory = MonFactory.new({
    catalog = opts.catalog,
    rng = restored.rng,
    charmap = opts.charmap,
    games = games,
    languages = languages,
    game = opts.game,
    language = opts.language,
  })
  local dex = opts.dex
  if dex ~= nil then
    assert(type(dex) == "table", "mon service dex must be the knowledge owner")
    assert(type(dex.describe) == "function", "mon service dex must describe admitted mons")
    assert(type(dex.prepareChanges) == "function", "mon service dex must stage history changes")
    assert(type(dex.isSeen) == "function", "mon service dex must answer sightings")
  end
  local stats = opts.stats
  if stats ~= nil then
    assert(type(stats) == "table", "mon service stats must be the game-stats owner")
    assert(type(stats.describe) == "function", "mon service stats must describe admitted mons")
    assert(type(stats.prepareChanges) == "function", "mon service stats must stage count changes")
    assert(type(stats.isCounted) == "function", "mon service stats must answer counted species")
  end
  local service = setmetatable({
    _catalog = opts.catalog,
    _context = context,
    _party = restored.party,
    _boxes = restored.boxes,
    _rng = restored.rng,
    _factory = factory,
    _profile = profile,
    _game = opts.game,
    _language = opts.language,
    _mapSection = opts.mapSection,
    _date = opts.date ~= nil and opts.date or opts.dateProvider,
    _dex = dex,
    _stats = stats,
  }, HgssMonService)
  return service
end

---@return MonCatalog
function HgssMonService:catalog()
  return self._catalog
end

---@return table<string, unknown>
function HgssMonService:capture()
  return MonsSave.capture(self._party:capture(), self._rng:capture(), self._boxes:capture())
end

function HgssMonService:boxCount()
  return self._boxes:count()
end
function HgssMonService:boxRevision()
  return self._boxes:revision()
end
function HgssMonService:boxMon(box, slot)
  return self._boxes:mon(box, slot)
end
function HgssMonService:boxMetadata(box)
  return self._boxes:metadata(box)
end
---@return boolean[]
function HgssMonService:boxBonusUnlocks()
  return self._boxes:bonusUnlocks()
end
function HgssMonService:activeBox()
  return self._boxes:activeBox()
end
function HgssMonService:boxSnapshot()
  return self._boxes:capture()
end

-- Reports whether any PC box holds an empty slot for a caught mon.
-- The battle scenario owner reads this once at launch for the TryUseItem
-- PC-room gate (battle_bag_menu.c msg 45).
---@return boolean true while at least one box slot is empty
function HgssMonService:boxHasSpace()
  return self._boxes:hasSpace()
end

-- Every mon the PC boxes currently store, the source
-- PCStorage_CountMonsInAllBoxes answer behind ScrCmd_CountAliveMonsAndPC.
-- Box slots are read through the same address pair the PC storage paths use.
-- Empty PC box slots across every box, the native
-- PCStorage_CountEmptySpotsInAllBoxes answer behind
-- ScrCmd_CountPCEmptySpace. The party never counts; the scan reads
-- every box slot through the same address pair the PC paths use and
-- mutates nothing.
---@return integer
function HgssMonService:pcEmptySpace()
  local Boxes = require("libs.mons.src.Boxes")
  local empty = 0
  for box = 0, self._boxes:count() - 1 do
    for slot = 0, Boxes.SLOTS_PER_BOX - 1 do
      if self._boxes:mon(box, slot) == nil then
        empty = empty + 1
      end
    end
  end
  return empty
end

---@return integer
function HgssMonService:storedMonCount()
  local Boxes = require("libs.mons.src.Boxes")
  local count = 0
  for box = 0, self._boxes:count() - 1 do
    for slot = 0, Boxes.SLOTS_PER_BOX - 1 do
      local mon = self._boxes:mon(box, slot)
      if mon ~= nil and not mon.isEgg then
        count = count + 1
      end
    end
  end
  return count
end

---@return integer
function HgssMonService:partyCount()
  return self._party:count()
end

---@return integer
function HgssMonService:partyRevision()
  return self._party:revision()
end

-- The detached Aprijuice custody row of one occupied party slot. Rows
-- belong to party custody, never to the mon record, so this read goes
-- through the party owner rather than the borrowed record.
---@param slot0 integer
---@return table<string, integer>
function HgssMonService:partyAprijuice(slot0)
  return self._party:aprijuice(slot0)
end

---@param slot0 integer
---@return table<string, unknown>
function HgssMonService:partyMon(slot0)
  return self._party:get(slot0)
end

---@return integer|nil
function HgssMonService:leadSlot()
  return self._party:leadSlot()
end

---@return integer|nil
function HgssMonService:leadAliveSlot()
  return self._party:leadAliveSlot()
end

---@param slot0 integer
---@param what string
local function checkSlotNumber(slot0, what)
  if type(slot0) ~= "number" or slot0 % 1 ~= 0 then
    MonsErrors.raise(MonsErrors.SAVE_INVALID, what .. " slot must be an integer", { slot = slot0 })
  end
end

---@param value string|integer
---@return string
function HgssMonService:_speciesKey(value)
  if type(value) == "string" then
    self._catalog:species(value)
    return value
  end
  if type(value) == "number" and value % 1 == 0 then
    return self._catalog:speciesKeyByNativeId(value)
  end
  MonsErrors.raise(MonsErrors.RECORD_INVALID, "species identity must be a key or native id", {})
  error("unreachable", 0)
end

---@param value string|integer
---@return string
function HgssMonService:_moveKey(value)
  if type(value) == "string" then
    self._catalog:move(value)
    return value
  end
  if type(value) == "number" and value % 1 == 0 then
    return self._catalog:moveKeyByNativeId(value)
  end
  MonsErrors.raise(MonsErrors.RECORD_INVALID, "move identity must be a key or native id", {})
  error("unreachable", 0)
end

---@param value string|integer|nil
---@return string|nil
function HgssMonService:_abilityKeyOrNil(value)
  -- The source default sentinels (0 in vanilla gifts, 0xFFFF) keep the
  -- PID-selected ability; a nonzero operand names a native ability.
  if value == nil or value == 0 or value == 0xFFFF then
    return nil
  end
  if type(value) == "string" then
    self._catalog:ability(value)
    return value
  end
  if type(value) == "number" and value % 1 == 0 then
    return self._catalog:abilityKeyByNativeId(value)
  end
  MonsErrors.raise(MonsErrors.RECORD_INVALID, "ability identity must be a key or native id", {})
  error("unreachable", 0)
end

---@param value string|integer|nil
---@return string
function HgssMonService:_itemKey(value)
  if value == nil then
    return "NONE"
  end
  if type(value) == "string" then
    self._catalog:item(value)
    return value
  end
  if type(value) == "number" and value % 1 == 0 then
    return self._catalog:itemKeyByNativeId(value)
  end
  MonsErrors.raise(MonsErrors.RECORD_INVALID, "held item identity must be a key or native id", {})
  error("unreachable", 0)
end

---@return integer|nil
function HgssMonService:_currentMapSection()
  local section = self._mapSection
  if type(section) == "function" then
    return section()
  elseif type(section) == "number" then
    return section
  end
  return nil
end

---@param request table<string, unknown>
---@return integer
function HgssMonService:_metLocation(request)
  if request.location ~= nil then
    if type(request.location) ~= "number" or request.location % 1 ~= 0 or request.location < 0 then
      MonsErrors.raise(MonsErrors.RECORD_INVALID, "met location must be a non-negative integer", {})
    end
    return request.location
  end
  local value = self:_currentMapSection()
  if type(value) ~= "number" or value % 1 ~= 0 or value < 0 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "script-gift creation requires the current map section", {})
  end
  assert(type(value) == "number", "met location resolved to a non-negative integer")
  return value
end

---@param request table<string, unknown>
---@return MonDate
function HgssMonService:_metDate(request)
  local configured = request.date ~= nil and request.date or self._date
  ---@type MonDate|nil
  local date = nil
  if type(configured) == "function" then
    date = configured()
  elseif type(configured) == "table" then
    date = configured
  end
  if type(date) ~= "table" then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "script-gift creation requires a met date", {})
  end
  assert(type(date) == "table", "met date resolved to a date record")
  return { year = date.year, month = date.month, day = date.day }
end

---@param slot0 integer
---@return table<string, unknown>
function HgssMonService:_liveMon(slot0)
  checkSlotNumber(slot0, "party")
  return self._party:get(slot0)
end

---@param slot0 integer
---@param mon table<string, unknown>
function HgssMonService:_store(slot0, mon)
  local canonical = Mon.validate(mon, self._context)
  self._party:set(slot0, canonical)
end

---@param mon table<string, unknown>
---@return integer
function HgssMonService:_level(mon)
  local species = self._catalog:species(mon.species)
  return Experience.level(self._catalog:growthCurve(species.growthCurve), mon.experience)
end

---@param mon table<string, unknown>
---@return integer
function HgssMonService:_maxHp(mon)
  return self:derive(mon).maxHp
end

---@return integer|nil
function HgssMonService:currentMapSection()
  return self:_currentMapSection()
end

-- Source maximum-HP adjustment for a recalculated mon: a fainted mon
-- keeps zero health while a living mon keeps its damage across the new
-- maximum. The single canonical owner lives in MonStats; this seam stays
-- so existing callers keep their spelling.
---@param oldMaxHp integer
---@param newMaxHp integer
---@param currentHp integer
---@return integer
function HgssMonService.adjustHpForMaxChange(oldMaxHp, newMaxHp, currentHp)
  return MonStats.adjustHpForMaxChange(oldMaxHp, newMaxHp, currentHp)
end

-- Finalizes a copied mon whose effort values changed: rederives through
-- the shared calculations and adjusts current health to the new maximum
-- without reviving the fainted. The staged copy keeps its old health
-- until the adjustment runs, so a failed derivation leaves it untouched.
---@param staged table<string, unknown>
---@param oldMaxHp integer
---@return table<string, unknown>
function HgssMonService:refreshStagedHp(staged, oldMaxHp)
  assert(type(staged) == "table", "staged finalization needs a mon record")
  local condition = assert(staged.condition) --[[@as table<string, unknown>]]
  local currentHp = assert(condition.currentHp) --[[@as integer]]
  local updated = self:derive(staged)
  condition.currentHp = HgssMonService.adjustHpForMaxChange(oldMaxHp, updated.maxHp, currentHp)
  return staged
end

-- Read-only full derived-stat projection for item and summary
-- calculations: level plus every computed stat through the shared
-- battle-stat projection. The borrowed record is calculated directly;
-- nothing is validated, stored, or copied, and no revision moves.
---@param mon table<string, unknown>
---@return { level: integer, maxHp: integer, attack: integer, defense: integer, speed: integer, specialAttack: integer, specialDefense: integer }
function HgssMonService:derive(mon)
  return MonStats.derive(mon, self._catalog)
end

-- Stages validated mon replacements without touching the live party.
-- Every candidate passes record validation before the candidate aggregate
-- is allocated; native representability is enforced only at the explicit
-- native boundary, so domain-valid custom mons publish like native ones.
-- Returns nil and "stale"
-- when the expected revision drifted; otherwise returns a one-use opaque
-- preparation whose publish installs the candidate. A repeated publish is
-- a programming error, never a second revision increment.
---@class PartyPreparation
---@field changed boolean
---@field isCurrent fun(): boolean
---@field publish fun()
---@param expectedRevision integer
---@param updates { slot: integer, mon: table<string, unknown>, aprijuice?: table<string, integer> }[]
---@param appends table<string, unknown>[]
---@return PartyPreparation|nil, string|nil
function HgssMonService:preparePartyBatch(expectedRevision, updates, appends)
  assert(type(expectedRevision) == "number", "party preparation requires the expected revision")
  assert(type(updates) == "table", "party preparation requires an update array")
  assert(type(appends) == "table", "party preparation requires an append array")
  if expectedRevision ~= self._party:revision() then
    return nil, "stale"
  end
  local checked = {}
  for _, update in ipairs(updates) do
    assert(type(update) == "table", "party preparation updates must be records")
    local staged = { slot = update.slot, mon = self:_checked(update.mon), aprijuice = update.aprijuice }
    checked[#checked + 1] = staged
  end
  local catches = {}
  for _, mon in ipairs(appends) do
    catches[#catches + 1] = self:_checked(mon)
  end
  local candidate = self._party:withChanges(checked, catches)
  local captured = self._party
  local capturedRevision = self._party:revision()
  local changed = candidate:revision() ~= capturedRevision
  local consumed = false
  local function isCurrent()
    return self._party == captured and self._party:revision() == capturedRevision
  end
  local function publish()
    assert(not consumed, "party preparation publishes exactly once")
    consumed = true
    self._party = candidate
  end
  return { changed = changed, isCurrent = isCurrent, publish = publish }
end

---@param name string
---@return boolean true when the name fits the nineteen-glyph field in encodable glyphs
function HgssMonService:boxNameValid(name)
  if type(name) ~= "string" then
    return false
  end
  local glyphs = 0
  for glyph in Utf8Glyphs.iter(name) do
    if self._context.charmap[glyph] == nil then
      return false
    end
    glyphs = glyphs + 1
  end
  return glyphs <= 19
end

---@param expected { partyRevision: integer, boxRevision: integer }
---@param changes table<string, unknown>
---@return PartyPreparation|nil, string|nil
function HgssMonService:preparePcChanges(expected, changes)
  assert(type(expected) == "table", "PC preparation requires both expected revisions")
  assert(type(changes) == "table", "PC preparation requires a change record")
  if (changes.party ~= nil) ~= (changes.partyAprijuice ~= nil) then
    MonsErrors.raise(MonsErrors.SAVE_INVALID, "a full party roster requires explicit parallel custody rows", {})
  end
  if expected.partyRevision ~= self._party:revision() or expected.boxRevision ~= self._boxes:revision() then
    return nil, "stale"
  end
  local partyCandidate = self._party
  if changes.party ~= nil then
    if type(changes.party) ~= "table" then
      MonsErrors.raise(MonsErrors.SAVE_INVALID, "PC party replacement must be an array", {})
    end
    local count, maximum = 0, 0
    for index in pairs(changes.party) do
      if type(index) ~= "number" or index < 1 or index % 1 ~= 0 then
        MonsErrors.raise(MonsErrors.SAVE_INVALID, "PC party replacement must be a dense array", {})
      end
      count = count + 1
      maximum = math.max(maximum, index)
    end
    if count ~= maximum then
      MonsErrors.raise(MonsErrors.SAVE_INVALID, "PC party replacement must be a dense array", {})
    end
    local checked = {}
    for index, mon in ipairs(changes.party) do
      checked[index] = self:_checked(mon)
    end
    partyCandidate = self._party:withRoster(checked, changes.partyAprijuice)
  end
  local boxUpdates = {}
  for _, update in ipairs(changes.boxUpdates or {}) do
    assert(type(update) == "table", "PC box updates must be records")
    local mon
    if update.mon == false then
      mon = false
    else
      mon = self:_checked(update.mon)
    end
    boxUpdates[#boxUpdates + 1] = {
      box = update.box,
      slot = update.slot,
      mon = mon,
    }
  end
  for _, update in ipairs(changes.metadata or {}) do
    if update.name ~= nil then
      if type(update.name) ~= "string" then
        MonsErrors.raise(MonsErrors.SAVE_INVALID, "box name must be text", {})
      end
      local glyphs = 0
      for glyph in Utf8Glyphs.iter(update.name) do
        if self._context.charmap[glyph] == nil then
          MonsErrors.raise(MonsErrors.SAVE_INVALID, "box name contains an unencodable glyph", {})
        end
        glyphs = glyphs + 1
      end
      if glyphs > 19 then
        MonsErrors.raise(MonsErrors.SAVE_INVALID, "box name exceeds nineteen glyphs", {})
      end
    end
  end
  local boxCandidate, stale = self._boxes:prepareChanges(expected.boxRevision, {
    updates = boxUpdates,
    metadata = changes.metadata,
    activeBox = changes.activeBox,
    bonusUnlocks = changes.bonusUnlocks,
  })
  if boxCandidate == nil then
    return nil, stale
  end
  local capturedParty, capturedBoxes = self._party, self._boxes
  local partyChanged = partyCandidate:revision() ~= capturedParty:revision()
  local changed = partyChanged or boxCandidate.changed
  local consumed = false
  local function isCurrent()
    return self._party == capturedParty
      and self._boxes == capturedBoxes
      and self._party:revision() == expected.partyRevision
      and self._boxes:revision() == expected.boxRevision
  end
  local function publish()
    assert(not consumed, "PC preparation publishes exactly once")
    assert(isCurrent(), "PC preparation must be current before publication")
    consumed = true
    if partyChanged then
      self._party = partyCandidate
    end
    boxCandidate.publish()
  end
  return { changed = changed, isCurrent = isCurrent, publish = publish }
end

---@param expectedRevision integer
---@param updates { slot: integer, mon: table<string, unknown>, aprijuice?: table<string, integer> }[]
---@return PartyPreparation|nil, string|nil
function HgssMonService:preparePartyChanges(expectedRevision, updates)
  return self:preparePartyBatch(expectedRevision, updates, {})
end

-- Stages party updates that may transform a held mon (the party-menu
-- Griseous Orb give/take path) together with one caught observation for
-- each non-egg mon whose form changed, so the transformed variant enters
-- Dex history exactly like Pokedex_SetMonCaughtFlag after a form-change
-- animation.
---@param expectedRevision integer
---@param updates { slot: integer, mon: table<string, unknown>, aprijuice?: table<string, integer> }[]
---@return PartyPreparation|nil, string|nil
function HgssMonService:preparePartyFormChanges(expectedRevision, updates)
  local partyPrep, stale = self:preparePartyBatch(expectedRevision, updates, {})
  if partyPrep == nil then
    return nil, stale
  end
  local dexPrep = nil
  local dex = self._dex
  if dex ~= nil then
    local observations = {}
    for _, update in ipairs(updates) do
      local current = self._party:get(update.slot)
      if
        type(current) == "table"
        and current.isEgg ~= true
        and update.mon.isEgg ~= true
        and update.mon.form ~= current.form
      then
        observations[#observations + 1] = { kind = "caught", specimen = dex:describe(update.mon) }
      end
    end
    if #observations > 0 then
      dexPrep = dex:prepareChanges({ observations = observations })
    end
  end
  local function isCurrent()
    return partyPrep.isCurrent() and (dexPrep == nil or dexPrep.isCurrent())
  end
  local function publish()
    partyPrep.publish()
    if dexPrep ~= nil then
      dexPrep.publish()
    end
  end
  return { isCurrent = isCurrent, publish = publish }
end

---@param mon table<string, unknown>
---@return boolean
function HgssMonService:_isOwned(mon)
  return mon.origin.trainerId == self._profile.trainerId
    and mon.origin.trainerGender == self._profile.gender
    and mon.origin.trainerName == self._profile.name
end

---@param mon table<string, unknown>
---@return table<string, unknown>
function HgssMonService:_checked(mon)
  return Mon.validate(mon, self._context)
end

-- Adds a validated legal mon; false when the party is full, without
-- mutation. There is no PC fallback.
---@param mon table<string, unknown>
---@return boolean
function HgssMonService:addMon(mon)
  return self._party:add(self:_checked(mon))
end

-- The borrowed dex owner behind receipt and form registration. The
-- production composition always wires one; headless seams without it
-- fail loudly instead of publishing a party without its history.
---@return table<string, unknown> borrowed dex knowledge owner
function HgssMonService:_dexOwner()
  local dex = self._dex
  if type(dex) ~= "table" then
    MonsErrors.raise(MonsErrors.SAVE_INVALID, "mon service requires pokedex knowledge for this operation", {})
  end
  assert(type(dex) == "table", "mon service dex is the knowledge owner")
  return dex
end

-- Publishes one staged party preparation together with its staged dex
-- and game-stats preparations after rechecking every currency. The checks
-- and the stores run synchronously with no yield between them, so a stale
-- candidate on any side publishes neither party nor history. This is
-- a private staging helper, not a public transaction abstraction.
---@param partyPrep PartyPreparation
---@param dexPrep table<string, unknown>|nil staged dex candidate, or nil when the change carries no history
---@param statsPrep table<string, unknown>|nil staged stats candidate, or nil when the change carries no counts
local function publishStaged(partyPrep, dexPrep, statsPrep)
  assert(partyPrep.isCurrent(), "party changed during staged publication")
  if dexPrep ~= nil then
    assert(dexPrep.isCurrent(), "dex changed during staged publication")
  end
  if statsPrep ~= nil then
    assert(statsPrep.isCurrent(), "stats changed during staged publication")
  end
  partyPrep.publish()
  if dexPrep ~= nil then
    dexPrep.publish()
  end
  if statsPrep ~= nil then
    statsPrep.publish()
  end
end

-- Stages one registration pair for an uncounted non-egg admission: the
-- once-per-species unique count plus its register score at the retail
-- point value, mirroring GameStats_IncSpeciesCaught behind
-- UpdatePokedexWithReceivedSpecies and the battle evolution staging.
-- Already-counted species stage nothing here, and the owner
-- independently stages nothing for them; eggs and unwired seams record
-- the register score only, never a unique count: receipt paths score
-- iff the species is not yet dex-caught
-- (tmp/refs/pokeheartgold/src/update_dex_received.c
-- GameStats_IncSpeciesCaught) while the unique counter advances only at
-- evolution publish. Returns nil when the admission carries no stats
-- facts.
---@param mon table<string, unknown> already-validated record the factory admitted
---@return table<integer, table<string, unknown>>|nil staged stats observations, or nil when nothing is new
function HgssMonService:_statsObservations(mon)
  local stats = self._stats
  if type(stats) ~= "table" then
    return nil
  end
  if mon.isEgg == true then
    return nil
  end
  local described = stats:describe(mon)
  if described.isEgg == true then
    return nil
  end
  -- Freshness reads the live dex caught flag first, the same authority
  -- retail checks; without a dex owner the stats counted set stands in.
  local dex = self._dex
  local fresh = nil
  if type(dex) == "table" and type(dex.isCaught) == "function" then
    local ok, caught = pcall(dex.isCaught, dex, described.species)
    if ok then
      fresh = caught ~= true
    end
  end
  if fresh == nil then
    fresh = stats:isCounted(described.species) ~= true
  end
  if fresh ~= true then
    return nil
  end
  return {
    {
      kind = "score",
      species = described.species,
      event = GameStats.SCORE_EVENT_REGISTER_SPECIES_CAUGHT,
      points = GameStats.SCORE_POINTS[GameStats.SCORE_EVENT_REGISTER_SPECIES_CAUGHT],
    },
  }
end

-- Explicit successful receipt of one factory-admitted record: refuses a
-- full party without touching any owner, and otherwise publishes the
-- exact party append together with one non-egg caught observation plus
-- the matching register-score observation (receipt paths never count
-- unique) in a single synchronous step. Skips validation because the
-- factory already
-- admitted the record; public receiveMon validates arbitrary input.
-- Headless seams without a wired dex owner keep the legacy party-only
-- behavior so existing structural tests stay independent of history;
-- seams without a wired stats owner likewise skip counts.
---@param mon table<string, unknown> already-validated record the factory admitted
---@return boolean false on a full party, without publication
function HgssMonService:_receiveAdmitted(mon)
  assert(type(mon) == "table", "explicit receipt requires an admitted mon record")
  if self._party:count() >= Party.MAX then
    return false
  end
  local partyRevision = self._party:revision()
  local dexPrep = nil
  if self._dex ~= nil and mon.isEgg ~= true then
    local dex = self:_dexOwner()
    dexPrep = dex:prepareChanges({
      observations = { { kind = "caught", specimen = dex:describe(mon) } },
    })
  end
  local statsPrep = nil
  local statsObservations = self:_statsObservations(mon)
  if statsObservations ~= nil then
    local stats = self._stats
    assert(type(stats) == "table", "mon service stats is the game-stats owner")
    statsPrep = stats:prepareChanges({ observations = statsObservations })
  end
  local partyPrep, stale = self:preparePartyBatch(partyRevision, {}, { mon })
  if partyPrep == nil then
    assert(stale == "stale", "party preparation reports its staleness")
    MonsErrors.raise(MonsErrors.SAVE_INVALID, "party changed during explicit receipt", {})
  end
  assert(partyPrep ~= nil, "explicit receipt stages its party append")
  publishStaged(partyPrep, dexPrep, statsPrep)
  return true
end

-- Explicit successful receipt: validates the admitted record, returns
-- false on a full party with neither party nor dex nor stats publication,
-- and otherwise publishes the exact party append plus one non-egg caught
-- observation and the matching register-score observation together.
-- Receipt itself draws nothing. Requires the wired
-- dex owner; eggs and previews never reach this operation. Stats publish
-- only while a stats owner is wired.
---@param mon table<string, unknown>
---@return boolean
function HgssMonService:receiveMon(mon)
  self:_dexOwner()
  return self:_receiveAdmitted(self:_checked(mon))
end

-- Stages one completed out-of-battle evolution as a single preparation:
-- the evolved record replaces its party slot, side products append to the
-- party, and every non-egg result stages a caught dex observation plus a
-- blind unique count and register score (retail EVO_STATE_REGISTER and
-- the shed side product in evolution_scene.c). Returns nil and "stale"
-- when the party moved since the expected revision; publication lands
-- party, dex, and stats together or not at all.
---@param expectedRevision integer
---@param slot0 integer
---@param mon table<string, unknown>
---@param additionalMons table<string, unknown>[]
---@return { isCurrent: fun(): boolean, publish: fun() }|nil, string|nil
function HgssMonService:prepareEvolution(expectedRevision, slot0, mon, additionalMons)
  assert(type(additionalMons) == "table", "evolution preparation names its side products")
  local partyPrep, stale = self:preparePartyBatch(expectedRevision, { { slot = slot0, mon = mon } }, additionalMons)
  if partyPrep == nil then
    return nil, stale
  end
  local dexObservations = {}
  local statsObservations = {}
  local counted = {}
  local results = { mon }
  for _, extra in ipairs(additionalMons) do
    results[#results + 1] = extra
  end
  for _, result in ipairs(results) do
    if result.isEgg ~= true then
      if self._dex ~= nil then
        dexObservations[#dexObservations + 1] = { kind = "caught", specimen = self._dex:describe(result) }
      end
      if self._stats ~= nil then
        local species = self._stats:describe(result).species
        if not counted[species] then
          counted[species] = true
          statsObservations[#statsObservations + 1] = { kind = "unique_caught", species = species }
          statsObservations[#statsObservations + 1] = {
            kind = "score",
            species = species,
            event = GameStats.SCORE_EVENT_REGISTER_SPECIES_CAUGHT,
            points = GameStats.SCORE_POINTS[GameStats.SCORE_EVENT_REGISTER_SPECIES_CAUGHT],
          }
        end
      end
    end
  end
  local dexPrep = nil
  if #dexObservations > 0 then
    dexPrep = self._dex:prepareChanges({ observations = dexObservations })
  end
  local statsPrep = nil
  if #statsObservations > 0 then
    statsPrep = self._stats:prepareChanges({ observations = statsObservations })
  end
  local function isCurrent()
    return partyPrep.isCurrent()
      and (dexPrep == nil or dexPrep.isCurrent())
      and (statsPrep == nil or statsPrep.isCurrent())
  end
  local function publish()
    publishStaged(partyPrep, dexPrep, statsPrep)
  end
  return { isCurrent = isCurrent, publish = publish }
end

-- The source NPC exchange receipt (NPCTrade_ReceiveMonToSlot): the created
-- record replaces the selected party slot in one revision and the Pokedex
-- records the caught species with its register score while the species is
-- still fresh. Party, Dex and statistics publish together after every
-- candidate is current, so a repeated exchange or a presentation failure can
-- never publish twice. The source copies the record into the slot without the
-- Aprijuice modifiers; a freshly created trade record carries none.
---@param slot0 integer
---@param mon table<string, unknown>
function HgssMonService:exchangePartyMon(slot0, mon)
  checkSlotNumber(slot0, "NPC trade")
  local admitted = self:_checked(mon)
  local dexPrep = nil
  local dex = self._dex
  if type(dex) == "table" and admitted.isEgg ~= true then
    dexPrep = dex:prepareChanges({
      observations = { { kind = "caught", specimen = dex:describe(admitted) } },
    })
  end
  local statsPrep = nil
  local statsObservations = self:_statsObservations(admitted)
  if statsObservations ~= nil then
    local stats = self._stats
    assert(type(stats) == "table", "mon service stats is the game-stats owner")
    statsPrep = stats:prepareChanges({ observations = statsObservations })
  end
  local partyPrep, stale = self:preparePartyChanges(self._party:revision(), {
    { slot = slot0, mon = admitted, aprijuice = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 } },
  })
  if partyPrep == nil then
    assert(stale == "stale", "party preparation reports its staleness")
    MonsErrors.raise(MonsErrors.SAVE_INVALID, "party changed during the NPC exchange", { slot = slot0 })
  end
  assert(partyPrep ~= nil, "the NPC exchange stages its party update")
  publishStaged(partyPrep, dexPrep, statsPrep)
end

-- One source NPC trade record from its generated identity: the catalog's
-- semantic keys and the caller's resolved meeting memo and level go to the
-- factory's own policy. Nothing is published here.
---@param request table<string, unknown>
---@return table<string, unknown>
function HgssMonService:createNpcTradeMon(request)
  assert(type(request) == "table", "NPC trade creation requires a request record")
  local identity = assert(request.identity, "NPC trade creation requires its generated identity")
  assert(type(identity) == "table", "NPC trade creation requires its generated identity")
  return self._factory:createNpcTrade({
    species = identity.offeredSpecies,
    level = request.level,
    personality = identity.personality,
    otId = identity.otId,
    otName = identity.otName,
    otGender = identity.otGender,
    language = identity.language,
    heldItem = identity.heldItem,
    nickname = identity.nickname,
    ivs = identity.ivs,
    contest = identity.contest,
    location = request.location,
    date = self:_metDate(request),
  })
end

-- Synthetic sighting of one semantic species: creates the normal
-- level-50 form-zero temporary specimen through the exact generation
-- (four draws, no insertion) and records its seen fact only, keeping
-- the first specimen personality and gender. Reads no history for the
-- query path; the query below consumes no draws.
---@param species string|integer semantic species key or native identity
---@return boolean true after the sighting publishes
function HgssMonService:markSpeciesSeen(species)
  local key = self:_speciesKey(species)
  local dex = self:_dexOwner()
  local mon = self._factory:createNormal({
    species = key,
    level = 50,
    form = 0,
    profile = self._profile,
    ball = "POKE_BALL",
    location = self:_metLocation({}),
    terrain = 4,
    date = self:_metDate({}),
  })
  local prep = dex:prepareChanges({
    observations = { { kind = "seen", specimen = dex:describe(mon) } },
  })
  assert(prep.isCurrent(), "dex changed during synthetic observation")
  prep.publish()
  return true
end

-- Answers whether the dex owner holds the species sighting. Resolves
-- the key exactly like receipt and consumes no generator draws.
---@param species string|integer semantic species key or native identity
---@return boolean
function HgssMonService:hasSeenSpecies(species)
  return self:_dexOwner():isSeen(self:_speciesKey(species))
end

-- Specialized Deoxys form change: restages every matching party mon in
-- party order with the requested form, the form ability, and refreshed
-- stats, then registers their final non-egg specimens together. No
-- match is a noop. Every staged mon validates before either
-- publication, so a failure leaves all earlier matches untouched.
---@param form integer requested deoxys form
function HgssMonService:setPartyDeoxysForm(form)
  if type(form) ~= "number" or form % 1 ~= 0 or form < 0 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "deoxys form must be a non-negative integer", { form = form })
  end
  self._catalog:form("DEOXYS", form)
  local dex = self:_dexOwner()
  local matches = {}
  for slot = 0, self._party:count() - 1 do
    if self._party:get(slot).species == "DEOXYS" then
      matches[#matches + 1] = slot
    end
  end
  if #matches == 0 then
    return
  end
  local abilities = self._catalog:form("DEOXYS", form).abilities
  local updates = {}
  local observations = {}
  for _, slot in ipairs(matches) do
    local staged = self._party:get(slot)
    local oldMax = self:derive(staged).maxHp
    staged.form = form
    staged.ability = abilities[Personality.abilitySlot(#abilities, staged.personality)]
    self:refreshStagedHp(staged, oldMax)
    updates[#updates + 1] = { slot = slot, mon = staged }
    if staged.isEgg ~= true then
      observations[#observations + 1] = { kind = "caught", specimen = dex:describe(staged) }
    end
  end
  local partyPrep, stale = self:preparePartyBatch(self._party:revision(), updates, {})
  if partyPrep == nil then
    assert(stale == "stale", "party preparation reports its staleness")
    MonsErrors.raise(MonsErrors.SAVE_INVALID, "party changed during deoxys form change", {})
  end
  assert(partyPrep ~= nil, "deoxys change stages its party updates")
  publishStaged(partyPrep, dex:prepareChanges({ observations = observations }))
end

-- Source appliance moves per requested Rotom form; form zero is the
-- base with no appliance move.
local ROTOM_APPLIANCE_BY_FORM = {
  [1] = "OVERHEAT",
  [2] = "HYDRO_PUMP",
  [3] = "BLIZZARD",
  [4] = "AIR_SLASH",
  [5] = "LEAF_STORM",
}

local ROTOM_APPLIANCE_MOVES = {
  OVERHEAT = true,
  HYDRO_PUMP = true,
  BLIZZARD = true,
  AIR_SLASH = true,
  LEAF_STORM = true,
}

-- Specialized Rotom form change on one party slot: replaces the first
-- appliance move with the requested move at base power points without
-- boosts, deletes later appliance moves and compacts, appends through
-- the default slot on a full moveset, and repairs an emptied moveset
-- with the base move. Refreshes the form ability and stats while a
-- fainted mon stays fainted. A selected non-Rotom keeps its content
-- but still registers the unchanged non-egg specimen, matching the
-- source caller. Failures publish neither party nor history.
---@param slot0 integer zero-based party slot
---@param defaultMoveSlot0 integer zero-based replacement slot, read only when a full moveset gains its appliance move
---@param _ unknown the source spare operand, carried for call-shape fidelity and ignored
---@param form integer requested rotom form
function HgssMonService:updateRotomForm(slot0, defaultMoveSlot0, _, form)
  checkSlotNumber(slot0, "party")
  if type(form) ~= "number" or form % 1 ~= 0 or form < 0 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "rotom form must be a non-negative integer", { form = form })
  end
  self._catalog:form("ROTOM", form)
  local staged = self:_liveMon(slot0)
  local dex = self:_dexOwner()
  if staged.species ~= "ROTOM" then
    if staged.isEgg ~= true then
      local unchanged = dex:prepareChanges({
        observations = { { kind = "caught", specimen = dex:describe(staged) } },
      })
      assert(unchanged.isCurrent(), "dex changed during rotom registration")
      unchanged.publish()
    end
    return
  end
  local requested = ROTOM_APPLIANCE_BY_FORM[form]
  local kept = {}
  local placed = false
  for _, entry in ipairs(staged.moves) do
    if ROTOM_APPLIANCE_MOVES[entry.move] then
      if requested ~= nil and not placed then
        local definition = self._catalog:move(requested)
        kept[#kept + 1] = { move = requested, pp = definition.basePp, ppUps = 0 }
        placed = true
      end
    else
      kept[#kept + 1] = { move = entry.move, pp = entry.pp, ppUps = entry.ppUps }
    end
  end
  if requested ~= nil and not placed then
    local definition = self._catalog:move(requested)
    local appliance = { move = requested, pp = definition.basePp, ppUps = 0 }
    if #kept < 4 then
      kept[#kept + 1] = appliance
    else
      if
        type(defaultMoveSlot0) ~= "number"
        or defaultMoveSlot0 % 1 ~= 0
        or defaultMoveSlot0 < 0
        or defaultMoveSlot0 > 3
      then
        MonsErrors.raise(
          MonsErrors.RECORD_INVALID,
          "rotom default move slot must be an integer in 0..3",
          { slot = defaultMoveSlot0 }
        )
      end
      kept[defaultMoveSlot0 + 1] = appliance
    end
  end
  if #kept == 0 then
    local repair = self._catalog:move("THUNDER_SHOCK")
    kept[1] = { move = "THUNDER_SHOCK", pp = repair.basePp, ppUps = 0 }
  end
  local oldMax = self:derive(staged).maxHp
  staged.moves = kept
  staged.form = form
  local abilities = self._catalog:form("ROTOM", form).abilities
  staged.ability = abilities[Personality.abilitySlot(#abilities, staged.personality)]
  self:refreshStagedHp(staged, oldMax)
  local partyPrep, stale = self:preparePartyBatch(self._party:revision(), { { slot = slot0, mon = staged } }, {})
  if partyPrep == nil then
    assert(stale == "stale", "party preparation reports its staleness")
    MonsErrors.raise(MonsErrors.SAVE_INVALID, "party changed during rotom form change", {})
  end
  assert(partyPrep ~= nil, "rotom change stages its party update")
  local observations = {}
  if staged.isEgg ~= true then
    observations[1] = { kind = "caught", specimen = dex:describe(staged) }
  end
  publishStaged(partyPrep, dex:prepareChanges({ observations = observations }))
end

-- Applies one ordinary form to a copied mon record: the form's ability table
-- picks the PID-selected slot ability and health clamps to the re-derived
-- maximum without reviving a fainted mon, exactly like the source
-- UpdateBoxMonAbility plus CalcMonLevelAndStats.
---@param service HgssMonService the live mon service the form derives through
---@param staged table<string, unknown>
---@param form integer
---@return table<string, unknown>
local function applyOrdinaryForm(service, staged, form)
  local oldMax = service:derive(staged).maxHp
  staged.form = form
  local abilities = service:catalog():form(staged.species, form).abilities
  assert(type(abilities) == "table", "the target form lists its abilities")
  if #abilities == 1 then
    staged.ability = abilities[1]
  elseif #abilities == 2 then
    staged.ability = abilities[Personality.abilitySlot(2, staged.personality)]
  end
  service:refreshStagedHp(staged, oldMax)
  return staged
end

-- Validates one stored mon record against this service's own catalog context
-- and answers the detached canonical copy. The Day Care bucket persists
-- canonical parents outside the party, so its schema owner restores and
-- deposits through this seam instead of carrying a second mon validator.
---@param mon unknown
---@return table<string, unknown> canonical detached copy
function HgssMonService:validateStoredMon(mon)
  return self:_checked(mon)
end

-- The source form sanitizers for one stored mon
-- (Mon_UpdateGiratinaForm, Mon_UpdateRotomForm(mon, 0, 0) and
-- Mon_UpdateShayminForm(mon, 0)): a Giratina follows its held item back to
-- the altered form, a Rotom loses its appliance move through the established
-- appliance policy and keeps the base move when nothing is left, and a
-- Shaymin returns to its land form. Every case rewrites the form's ability
-- and clamps health like CalcMonLevelAndStats. The returned record is a
-- detached copy: the caller publishes it, and no Dex receipt or party change
-- happens here.
---@param mon table<string, unknown>
---@return table<string, unknown>
function HgssMonService:ordinaryFormMon(mon)
  assert(type(mon) == "table", "form sanitize requires a mon record")
  local staged = self:_checked(mon)
  if staged.form <= 0 then
    return staged
  end
  local species = staged.species
  if species == "GIRATINA" then
    local HeldItemFormPolicy = require("libs.hgss.src.mons.HeldItemFormPolicy")
    local held = self._catalog:item(staged.heldItem)
    return HeldItemFormPolicy.apply(staged, held, self)
  end
  if species == "ROTOM" then
    local kept = {}
    for _, entry in ipairs(staged.moves) do
      if not ROTOM_APPLIANCE_MOVES[entry.move] then
        kept[#kept + 1] = entry
      end
    end
    if #kept == 0 then
      local repair = self._catalog:move("THUNDER_SHOCK")
      kept[1] = { move = "THUNDER_SHOCK", pp = repair.basePp, ppUps = 0 }
    end
    staged.moves = kept
    return applyOrdinaryForm(self, staged, 0)
  end
  if species == "SHAYMIN" then
    return applyOrdinaryForm(self, staged, 0)
  end
  return staged
end

---@param slot0 integer
---@return table<string, unknown>
function HgssMonService:removeMon(slot0)
  checkSlotNumber(slot0, "party removal")
  return self._party:remove(slot0)
end

---@param left0 integer
---@param right0 integer
function HgssMonService:swapPartyMons(left0, right0)
  checkSlotNumber(left0, "party swap")
  checkSlotNumber(right0, "party swap")
  self._party:swap(left0, right0)
end

-- Builds one starter candidate through the source starter policy without
-- touching the party. The starter task pre-creates all three candidates
-- through this operation and publishes the confirmed instance with addMon,
-- so generation never observes party fullness and confirmation never
-- rerolls. Species and form validation run before any generator draw.
---@param speciesKey string
---@param metContext { location: integer?, date: MonDate|(fun(): MonDate)|nil }?
---@return table<string, unknown>
function HgssMonService:buildStarter(speciesKey, metContext)
  assert(type(speciesKey) == "string", "starter creation requires a species key")
  local species = self:_speciesKey(speciesKey)
  self._catalog:form(species, 0)
  local context = metContext or {}
  assert(type(context) == "table", "starter met context must be a record")
  return self._factory:createStarter({
    species = species,
    profile = self._profile,
    location = self:_metLocation(context),
    date = self:_metDate(context),
  })
end

-- Creates the starter candidate through the source starter policy and
-- inserts the exact instance into the party.
---@param speciesKey string
---@param metContext { location: integer, date: MonDate|(fun(): MonDate)|nil }
---@return table<string, unknown>
function HgssMonService:createStarter(speciesKey, metContext)
  assert(type(speciesKey) == "string", "starter creation requires a species key")
  assert(type(metContext) == "table", "starter creation requires a met context")
  local mon = self:buildStarter(speciesKey, metContext)
  local received = self:_receiveAdmitted(mon)
  assert(received, "starter creation requires a free party slot")
  return self._party:get(self._party:count() - 1)
end

-- Field-script gift in source order: the current map section resolves
-- first, creation consumes its exact generator draws even when the party
-- is full, then explicit receipt reports the source boolean result and
-- registers the caught fact when a dex owner is wired. Invalid identity
-- data fails explicitly without adding a mon.
---@param request { species: string|integer, level: integer, heldItem?: string|integer, form?: integer, ability?: string|integer, location?: integer, date?: MonDate|(fun(): MonDate) }
---@return boolean
function HgssMonService:giveMon(request)
  assert(type(request) == "table", "script-gift creation requires a request record")
  local species = self:_speciesKey(request.species)
  if type(request.level) ~= "number" or request.level % 1 ~= 0 or request.level < 1 or request.level > 100 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "script-gift level must be an integer in 1..100", {})
  end
  local form = request.form ~= nil and request.form or 0
  if type(form) ~= "number" or form % 1 ~= 0 or form < 0 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "script-gift form must be a non-negative integer", {})
  end
  local mon = self._factory:createScriptGift({
    species = species,
    level = request.level,
    profile = self._profile,
    ball = "POKE_BALL",
    location = self:_metLocation(request),
    date = self:_metDate(request),
    heldItem = self:_itemKey(request.heldItem),
    form = form,
    ability = self:_abilityKeyOrNil(request.ability),
  })
  return self:_receiveAdmitted(mon)
end

-- Field-script gift egg (ScrCmd_GiveEgg in retail scrcmd_party.c): the
-- capacity check runs before any date lookup or generator draw, so a full
-- party is a complete no-op returning false. With room, the semantic
-- receipt location is the gift map-section base 2000 plus the source
-- offset narrowed to u16 (Primo offset 14 yields 2014; the current map
-- section is never read), and exactly one level-1 unhatched egg enters
-- through the named factory policy. Receipt publishes the party append
-- with no dex, stat, naming, or hatching effects; the runtime discards
-- the internal boolean.
---@param request { species: string|integer, locationOffset: integer, date?: MonDate|(fun(): MonDate)|nil }
---@return boolean
function HgssMonService:giveEgg(request)
  assert(type(request) == "table", "script-egg receipt requires a request record")
  if self._party:count() >= Party.MAX then
    return false
  end
  local species = self:_speciesKey(request.species)
  local offset = request.locationOffset
  if type(offset) ~= "number" or offset % 1 ~= 0 or offset < 0 or offset > 0xFFFF then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "script-egg gift offset must be an integer in 0..65535", {})
  end
  assert(type(offset) == "number", "script-egg gift offset resolved to a u16")
  local mon = self._factory:createScriptEgg({
    species = species,
    profile = self._profile,
    location = (2000 + offset) % 65536,
    date = self:_metDate(request),
  })
  return self:_receiveAdmitted(mon)
end

-- The saved generation stream (source LCRandom). The Day Care's own step
-- check and Everstone draws continue this sequence, so breeding and mon
-- creation share one generator and nothing else seeds a second one.
---@return integer
function HgssMonService:drawLcRandom()
  return self._rng:nextU16()
end

-- Source GiveEggToPlayer's bred egg record without any publication: the
-- resolved species and mother form, the receiving trainer's own personality,
-- the source individual-value inheritance, the inherited move set, and the
-- native Day Care receipt location/date. The caller owns the party append and
-- the Day Care reset; no Dex, statistic, or hatch receipt is staged here.
---@param request { species: string|integer, form: integer, personality: integer, moves: table<string, unknown>[], parents: table[], locationOffset: integer, date?: MonDate|(fun(): MonDate)|nil }
---@return table<string, unknown>
function HgssMonService:createBredEgg(request)
  assert(type(request) == "table", "bred-egg creation requires a request record")
  local offset = request.locationOffset
  if type(offset) ~= "number" or offset % 1 ~= 0 or offset < 0 or offset > 0xFFFF then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "bred-egg gift offset must be an integer in 0..65535", {})
  end
  assert(type(offset) == "number", "bred-egg gift offset resolved to a u16")
  return self._factory:createBredEgg({
    species = self:_speciesKey(request.species),
    form = request.form,
    personality = request.personality,
    moves = request.moves,
    parents = request.parents,
    profile = self._profile,
    location = (2000 + offset) % 65536,
    date = self:_metDate(request),
  })
end

-- Field-script Spiky-Ear Pichu gift in source order: the party-full
-- refusal reports before any creation, so unlike the ordinary script
-- gift no generator draws run when the party is full. On success the
-- inserted Pichu publishes its caught observation (form 1 female, its
-- ordered variant, language) together with the party append and the
-- fresh receipt score in one synchronous step.
---@param metContext { location: integer?, date: MonDate|(fun(): MonDate)|nil }?
---@return boolean
function HgssMonService:giveSpikyEarPichu(metContext)
  local context = metContext or {}
  assert(type(context) == "table", "spiky-ear pichu gift requires a met context")
  if self._party:count() >= Party.MAX then
    return false
  end
  local mon = self._factory:createSpikyEarPichu({
    profile = self._profile,
    location = self:_metLocation(context),
    date = self:_metDate(context),
  })
  local dexPrep = nil
  if self._dex ~= nil then
    local dex = self:_dexOwner()
    dexPrep = dex:prepareChanges({
      observations = { { kind = "caught", specimen = dex:describe(mon) } },
    })
  end
  local statsPrep = nil
  local statsObservations = self:_statsObservations(mon)
  if statsObservations ~= nil then
    local stats = self._stats
    assert(type(stats) == "table", "mon service stats is the game-stats owner")
    statsPrep = stats:prepareChanges({ observations = statsObservations })
  end
  local partyPrep, stale = self:preparePartyBatch(self._party:revision(), {}, { mon })
  if partyPrep == nil then
    assert(stale == "stale", "party preparation reports its staleness")
    MonsErrors.raise(MonsErrors.SAVE_INVALID, "party changed during the Spiky-Ear Pichu gift", {})
  end
  assert(partyPrep ~= nil, "the Spiky-Ear Pichu gift stages its party append")
  publishStaged(partyPrep, dexPrep, statsPrep)
  return true
end

---@param slot0 integer
---@return table<string, unknown>
function HgssMonService:returnLoanMon(slot0)
  checkSlotNumber(slot0, "loan return")
  return self._party:remove(slot0)
end

-- Sets one move slot: an index below the current count replaces, an index
-- exactly at the end appends while slots remain, anything else fails.
---@param slot0 integer
---@param moveSlot0 integer
---@param move string|integer
function HgssMonService:setMove(slot0, moveSlot0, move)
  local mon = self:_liveMon(slot0)
  checkSlotNumber(moveSlot0, "move")
  local key = self:_moveKey(move)
  local definition = self._catalog:move(key)
  local moves = {}
  for index, entry in ipairs(mon.moves) do
    moves[index] = { move = entry.move, pp = entry.pp, ppUps = entry.ppUps }
  end
  local entry = { move = key, pp = definition.basePp, ppUps = 0 }
  if moveSlot0 < #moves then
    moves[moveSlot0 + 1] = entry
  elseif moveSlot0 == #moves and #moves < 4 then
    moves[#moves + 1] = entry
  else
    MonsErrors.raise(MonsErrors.SAVE_INVALID, "move slot is out of range", { slot = moveSlot0 })
  end
  mon.moves = moves
  self:_store(slot0, mon)
end

---@param slot0 integer
---@param moveSlot0 integer
function HgssMonService:deleteMove(slot0, moveSlot0)
  local mon = self:_liveMon(slot0)
  checkSlotNumber(moveSlot0, "move")
  if moveSlot0 >= #mon.moves then
    MonsErrors.raise(MonsErrors.SAVE_INVALID, "move slot is out of range", { slot = moveSlot0 })
  end
  local moves = {}
  for index, entry in ipairs(mon.moves) do
    if index ~= moveSlot0 + 1 then
      moves[#moves + 1] = { move = entry.move, pp = entry.pp, ppUps = entry.ppUps }
    end
  end
  mon.moves = moves
  self:_store(slot0, mon)
end

---@param slot0 integer
---@param move string|integer
---@return boolean
function HgssMonService:monHasMove(slot0, move)
  local key = self:_moveKey(move)
  for _, entry in ipairs(self:_liveMon(slot0).moves) do
    if entry.move == key then
      return true
    end
  end
  return false
end

---@param move string|integer
---@return integer|nil
function HgssMonService:partySlotWithMove(move)
  local key = self:_moveKey(move)
  return self._party:findFirst(function(mon)
    for _, entry in ipairs(mon.moves) do
      if entry.move == key then
        return true
      end
    end
    return false
  end)
end

---@param slot0 integer
---@return integer
function HgssMonService:countMonMoves(slot0)
  return #self:_liveMon(slot0).moves
end

---@param slot0 integer
---@param moveSlot0 integer
---@return integer
function HgssMonService:monMove(slot0, moveSlot0)
  local mon = self:_liveMon(slot0)
  checkSlotNumber(moveSlot0, "move")
  local entry = mon.moves[moveSlot0 + 1]
  if entry == nil then
    MonsErrors.raise(MonsErrors.SAVE_INVALID, "move slot is out of range", { slot = moveSlot0 })
  end
  assert(entry ~= nil, "move entry carries the validated move")
  return self._catalog:move(entry.move).nativeId
end

-- The source hatch reconstruction (HatchEgg_RecreateMon/HatchEggMon) without
-- any publication: one detached egg record becomes the mon it carried. The
-- caller stages the party update together with its own custody change, so a
-- failed hatch claim never leaves a converted record behind.
---@param mon table<string, unknown> the detached egg record
---@return table<string, unknown>
function HgssMonService:buildHatchedMon(mon)
  local egg = self:_checked(mon)
  if egg.isEgg ~= true then
    MonsErrors.raise(MonsErrors.SAVE_INVALID, "hatch reconstruction requires an unhatched egg", {})
  end
  return self._factory:createHatchedMon({ egg = egg })
end

-- The source hatch receipt (HatchEggMon's surviving half and
-- MonSetTrainerMemo strategy 6): the meeting record becomes the current map
-- section and today's date under the cleared meeting level the hatch wrote,
-- the default species name stays in place, and the Pokedex records the caught
-- species with its register score while the species is still fresh. The party
-- record and the history publish together after every candidate is current;
-- no generator draw runs. A map section above the source gift base reads the
-- mystery zone, exactly like the native clamp.
---@param slot0 integer
function HgssMonService:finishHatch(slot0)
  local mon = self:_liveMon(slot0)
  if mon.isEgg == true then
    MonsErrors.raise(MonsErrors.SAVE_INVALID, "hatch receipt requires a hatched record", { slot = slot0 })
  end
  local staged = {}
  for key, value in pairs(mon) do
    staged[key] = value
  end
  local mapSection = self:_currentMapSection()
  if type(mapSection) ~= "number" or mapSection % 1 ~= 0 or mapSection < 0 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "the hatch receipt requires the current map section", {})
  end
  assert(type(mapSection) == "number", "the hatch receipt resolved its map section")
  if mapSection > HGSS_GIFT_LOCATION_BASE then
    mapSection = HGSS_MYSTERY_ZONE_SECTION
  end
  -- MonSetTrainerMemo strategy 6: a non-owner egg first carries its pre-hatch
  -- meeting record into the egg receipt fields; every hatch then writes the
  -- new meeting record and makes the hatching player the original trainer.
  if not self:_isOwned(mon) then
    local egg = { location = mon.met.location }
    if mon.met.date ~= nil then
      egg.date = {
        year = mon.met.date.year,
        month = mon.met.date.month,
        day = mon.met.date.day,
      }
    end
    staged.egg = egg
  else
    local egg = { location = mon.egg.location }
    if mon.egg.date ~= nil then
      egg.date = {
        year = mon.egg.date.year,
        month = mon.egg.date.month,
        day = mon.egg.date.day,
      }
    end
    staged.egg = egg
  end
  staged.origin = {
    trainerId = self._profile.trainerId,
    trainerName = self._profile.name,
    trainerGender = self._profile.gender,
    game = mon.origin.game,
    ball = mon.origin.ball,
    language = mon.origin.language,
  }
  staged.met = {
    location = mapSection,
    date = self:_metDate({}),
    level = mon.met.level,
    terrain = mon.met.terrain,
  }
  staged.nickname = nil
  local dexPrep = nil
  local dex = self._dex
  if type(dex) == "table" then
    dexPrep = dex:prepareChanges({
      observations = { { kind = "caught", specimen = dex:describe(mon) } },
    })
  end
  local statsPrep = nil
  local statsObservations = self:_statsObservations(mon)
  if statsObservations ~= nil then
    local stats = self._stats
    assert(type(stats) == "table", "mon service stats is the game-stats owner")
    statsPrep = stats:prepareChanges({ observations = statsObservations })
  end
  local partyPrep, stale = self:preparePartyChanges(self._party:revision(), { { slot = slot0, mon = staged } })
  if partyPrep == nil then
    assert(stale == "stale", "party preparation reports its staleness")
    MonsErrors.raise(MonsErrors.SAVE_INVALID, "party changed during the hatch receipt", { slot = slot0 })
  end
  assert(partyPrep ~= nil, "the hatch receipt stages its party update")
  publishStaged(partyPrep, dexPrep, statsPrep)
end

-- The original gift egg (ScrCmd_GiveTogepiEgg) without any publication: the
-- level-one Togepi egg with its source receipt and Extrasensory in the source
-- move slot. Capacity is checked by the caller before this creation draws.
---@param request { location: integer, date: MonDate|(fun(): MonDate)|nil }
---@return table<string, unknown>
function HgssMonService:createTogepiEgg(request)
  assert(type(request) == "table", "the gift-egg creation requires a request record")
  local location = request.location
  if location == nil then
    location = HGSS_MR_POKEMON_GIFT_LOCATION
  end
  return self._factory:createTogepiEgg({
    profile = self._profile,
    location = self:_metLocation({ location = location }),
    date = self:_metDate(request),
  })
end

---@param slot0 integer
---@return integer
function HgssMonService:partyMonSpecies(slot0)
  return self._catalog:species(self:_liveMon(slot0).species).nativeId
end

---@param slot0 integer
---@return boolean
function HgssMonService:partyMonIsMine(slot0)
  if type(slot0) ~= "number" or slot0 % 1 ~= 0 or slot0 < 0 or slot0 >= self._party:count() then
    return false
  end
  return self:_isOwned(self._party:get(slot0))
end

---@return integer
function HgssMonService:partyCountNotEgg()
  local count = 0
  for index = 0, self._party:count() - 1 do
    if not self._party:get(index).isEgg then
      count = count + 1
    end
  end
  return count
end

---@return integer
function HgssMonService:partyCountEgg()
  local count = 0
  for index = 0, self._party:count() - 1 do
    if self._party:get(index).isEgg then
      count = count + 1
    end
  end
  return count
end

-- Alive party mons only: conscious non-egg members. An excluded slot
-- (the party size when nothing is excluded) skips exactly that position.
-- Counts that include PC storage stay deferred to the absent box aggregate.
---@param excludeSlot integer|nil
---@return integer
function HgssMonService:countAliveMons(excludeSlot)
  local excluded = nil
  if excludeSlot ~= nil and excludeSlot ~= HgssMonService.NO_SLOT then
    checkSlotNumber(excludeSlot, "alive count exclusion")
    if excludeSlot < 0 or excludeSlot >= self._party:count() then
      MonsErrors.raise(MonsErrors.SAVE_INVALID, "alive count exclusion slot is out of range", { slot = excludeSlot })
    end
    excluded = excludeSlot
  end
  local count = 0
  for index = 0, self._party:count() - 1 do
    if index ~= excluded then
      local mon = self._party:get(index)
      if not mon.isEgg and mon.condition.currentHp > 0 then
        count = count + 1
      end
    end
  end
  return count
end

---@param level integer
---@return integer
function HgssMonService:partyCountAtOrBelowLevel(level)
  if type(level) ~= "number" or level % 1 ~= 0 or level < 1 or level > 100 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "level bound must be an integer in 1..100", {})
  end
  local count = 0
  for index = 0, self._party:count() - 1 do
    if self:_level(self._party:get(index)) <= level then
      count = count + 1
    end
  end
  return count
end

---@param species string|integer
---@return integer
function HgssMonService:countSpecies(species)
  local key = self:_speciesKey(species)
  local count = 0
  for index = 0, self._party:count() - 1 do
    if self._party:get(index).species == key then
      count = count + 1
    end
  end
  return count
end

---@param species string|integer
---@return integer|nil
function HgssMonService:partySlotWithSpecies(species)
  return self._party:findFirst(function(mon)
    return mon.species == self:_speciesKey(species)
  end)
end

---@param slot0 integer
---@return integer
function HgssMonService:monNature(slot0)
  return Personality.nature(self:_liveMon(slot0).personality)
end

---@param nature integer
---@return integer|nil
function HgssMonService:partySlotWithNature(nature)
  if type(nature) ~= "number" or nature % 1 ~= 0 or nature < 0 or nature > 24 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "nature must be an integer in 0..24", {})
  end
  return self._party:findFirst(function(mon)
    return Personality.nature(mon.personality) == nature
  end)
end

---@param slot0 integer
---@return integer
function HgssMonService:monGender(slot0)
  local mon = self:_liveMon(slot0)
  local ratio = self._catalog:species(mon.species).genderRatio
  local gender = Personality.gender(ratio, mon.personality)
  if gender == "male" then
    return HgssMonService.GENDER_MALE
  end
  if gender == "female" then
    return HgssMonService.GENDER_FEMALE
  end
  return HgssMonService.GENDERLESS
end

---@param slot0 integer
---@return integer
function HgssMonService:monFriendship(slot0)
  return self:_liveMon(slot0).friendship
end

---@param slot0 integer
---@param friendshipDelta integer
---@param moodDelta integer
---@return table<string, unknown>
function HgssMonService:applyFollowerInteractionDeltas(slot0, friendshipDelta, moodDelta)
  local mon = self:_liveMon(slot0)
  if
    type(friendshipDelta) ~= "number"
    or friendshipDelta % 1 ~= 0
    or type(moodDelta) ~= "number"
    or moodDelta % 1 ~= 0
  then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "follower interaction deltas must be integers", {})
  end
  if friendshipDelta == 0 and moodDelta == 0 then
    return mon
  end
  local friendship = math.max(0, math.min(255, mon.friendship + friendshipDelta))
  local mood = math.max(-127, math.min(127, mon.mood + moodDelta))
  if friendship ~= mon.friendship or mood ~= mon.mood then
    mon.friendship = friendship
    mon.mood = mood
    self:_store(slot0, mon)
  end
  return mon
end

-- FollowMonMood_Add on the first alive mon, the follower's mood record.
-- Without an alive mon there is no follower, and nothing changes.
---@param amount integer
function HgssMonService:addFollowerMood(amount)
  local slot = self:leadAliveSlot()
  if slot ~= nil then
    self:applyFollowerInteractionDeltas(slot, 0, amount)
  end
end

-- Whether a live party member carries the source type used by move
-- performer reactions such as Sweet Scent.
---@param slot0 integer
---@param typeKey string
---@return boolean
function HgssMonService:partyMonHasType(slot0, typeKey)
  assert(type(typeKey) == "string" and typeKey ~= "", "party type checks need a catalog type")
  local mon = self:_liveMon(slot0)
  for _, key in ipairs(self._catalog:form(mon.species, mon.form).types) do
    if key == typeKey then
      return true
    end
  end
  return false
end

-- A field move the follower performs cheers it when the first alive mon
-- has the move's type (FieldSystem_FirstAliveMonHasType then
-- FollowMonMood_Add(1)): Surf for Water, Fly for Flying, and so on.
---@param typeKey string a catalog type key
function HgssMonService:cheerFollowerOfType(typeKey)
  local slot = self:leadAliveSlot()
  if slot == nil then
    return
  end
  local mon = self:_liveMon(slot)
  for _, key in ipairs(self._catalog:form(mon.species, mon.form).types) do
    if key == typeKey then
      self:applyFollowerInteractionDeltas(slot, 0, 1)
      return
    end
  end
end

---@param slot0 integer
---@param leaf integer
---@return boolean
function HgssMonService:tryGiveShinyLeaf(slot0, leaf)
  local mon = self:_liveMon(slot0)
  if type(leaf) ~= "number" or leaf % 1 ~= 0 or leaf < 1 or leaf > 5 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "Shiny Leaf number must be an integer in 1..5", {})
  end
  local bit = 2 ^ (leaf - 1)
  if math.floor(mon.shinyLeaves / bit) % 2 == 1 then
    return false
  end
  mon.shinyLeaves = mon.shinyLeaves + bit
  self:_store(slot0, mon)
  return true
end

---@param slot0 integer
---@return integer
function HgssMonService:shinyLeafCount(slot0)
  local leaves = self:_liveMon(slot0).shinyLeaves
  local count = 0
  for bit = 0, 4 do
    if math.floor(leaves / (2 ^ bit)) % 2 == 1 then
      count = count + 1
    end
  end
  if count == 5 and math.floor(leaves / 32) % 2 == 1 then
    return 6
  end
  return count
end

---@param slot0 integer
---@return boolean
function HgssMonService:tryGiveShinyLeafCrown(slot0)
  local mon = self:_liveMon(slot0)
  if self:shinyLeafCount(slot0) ~= 5 then
    return false
  end
  mon.shinyLeaves = mon.shinyLeaves + 32
  self:_store(slot0, mon)
  return true
end

---@param event integer
---@param slot0 integer
---@return boolean
function HgssMonService:followerEventTrigger(event, slot0)
  local mon = self:_liveMon(slot0)
  if type(event) ~= "number" or event % 1 ~= 0 or event < 0 or event > 3 or mon.isEgg then
    return false
  end
  local species = mon.species
  if event == 0 then
    return mon.fatefulEncounter
      and mon.egg.location == 0
      and (species == "PICHU" or species == "PIKACHU" or species == "RAICHU")
      and Personality.shiny(mon.origin.trainerId, mon.personality)
  end
  if event == 1 then
    return species == "ARCEUS"
      and mon.egg.location == 0
      and not mon.fatefulEncounter
      and mon.origin.trainerId ~= self._profile.trainerId
      and (mon.origin.game == "diamond" or mon.origin.game == "pearl" or mon.origin.game == "platinum")
      and mon.met.location == 86
  end
  if event == 2 then
    return species == "ARCEUS" and mon.fatefulEncounter and mon.egg.location == 0
  end
  return species == "CELEBI" and mon.fatefulEncounter and mon.egg.location == 0
end

-- The retail 128-step walking tick (FieldSystem_CalculateFriendship):
-- every party mon draws the saved stream once in slot order and skips on
-- an odd draw, then every non-egg mon left standing resolves the WALKING
-- band with the shared bonuses at the given map section. Eggs draw like
-- every other slot but never move. Mood never moves here. Mutations
-- publish through the aggregate exactly like the other bounded mon writes.
---@param location integer|nil native map section the tick resolves against
function HgssMonService:applyWalkingFriendship(location)
  if location ~= nil then
    if type(location) ~= "number" or location % 1 ~= 0 or location < 0 then
      MonsErrors.raise(MonsErrors.RECORD_INVALID, "walking friendship location must be a non-negative integer", {})
    end
  end
  for slot0 = 0, self._party:count() - 1 do
    local mon = self:_liveMon(slot0)
    local skipped = Friendship.walkingSkipped(self._rng)
    if mon.isEgg ~= true and not skipped then
      mon.friendship = Friendship.applyEvent({
        friendship = mon.friendship,
        ball = mon.origin.ball,
        eggLocation = mon.egg.location,
        heldBoost = self._catalog:item(mon.heldItem).friendshipBoost,
      }, Friendship.EVENT.WALKING, location)
      self:_store(slot0, mon)
    end
  end
end

---@param slot0 integer
---@param amount integer
---@return integer
function HgssMonService:monAddFriendship(slot0, amount)
  local mon = self:_liveMon(slot0)
  if type(amount) ~= "number" or amount % 1 ~= 0 or amount < 0 or amount > 255 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "friendship delta must be an integer in 0..255", {})
  end
  mon.friendship = math.min(255, mon.friendship + amount)
  self:_store(slot0, mon)
  return mon.friendship
end

---@param slot0 integer
---@param amount integer
---@return integer
function HgssMonService:monSubFriendship(slot0, amount)
  local mon = self:_liveMon(slot0)
  if type(amount) ~= "number" or amount % 1 ~= 0 or amount < 0 or amount > 255 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "friendship delta must be an integer in 0..255", {})
  end
  mon.friendship = math.max(0, mon.friendship - amount)
  self:_store(slot0, mon)
  return mon.friendship
end

---@param index integer
---@return string
local function contestKey(index)
  if type(index) ~= "number" or index % 1 ~= 0 or index < 0 or index > 5 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "contest type must be an integer in 0..5", {})
  end
  return CONTEST_KEYS[index + 1]
end

---@param slot0 integer
---@param index integer
---@return integer
function HgssMonService:monContestValue(slot0, index)
  return self:_liveMon(slot0).contest[contestKey(index)]
end

---@param slot0 integer
---@param index integer
---@param amount integer
---@return integer
function HgssMonService:monAddContestValue(slot0, index, amount)
  local mon = self:_liveMon(slot0)
  if type(amount) ~= "number" or amount % 1 ~= 0 or amount < 0 or amount > 255 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "contest delta must be an integer in 0..255", {})
  end
  local key = contestKey(index)
  mon.contest[key] = math.min(255, mon.contest[key] + amount)
  self:_store(slot0, mon)
  return mon.contest[key]
end

---@param value number
---@return integer
local function popcount(value)
  local count = 0
  local remaining = value
  while remaining > 0 do
    count = count + (remaining % 2)
    remaining = math.floor(remaining / 2)
  end
  return math.floor(count)
end

-- The source ribbon identity -> stored-boxed-bit binding, produced from the
-- same retail ribbon table the summary family transcribes. The owner verifies
-- the binding instead of trusting a caller-supplied bit.
---@param field string
---@param bit integer
---@return boolean
local function validRibbonBit(field, bit)
  if type(bit) ~= "number" or bit % 1 ~= 0 or bit < 0 then
    return false
  end
  if field == "gba" then
    return bit <= 31
  end
  if field == "ds1" then
    return bit <= 27
  end
  if field == "ds2" then
    return bit <= 19
  end
  return false
end

-- ScrCmd_GiveRibbon (src/scrcmd_party.c) sets the named ribbon on the party
-- slot unconditionally: the source writes TRUE into the ribbon's mon-data
-- field, leaves every other stored bit alone and has no removal counterpart.
---@param slot0 integer
---@param field string
---@param bit integer
function HgssMonService:giveRibbon(slot0, field, bit)
  if not validRibbonBit(field, bit) then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "ribbon binding must address a boxed ribbon bit", {
      field = field,
      bit = bit,
    })
  end
  local mon = self:_liveMon(slot0)
  assert(type(mon.ribbons) == "table", "admitted mons carry their ribbon fields")
  local place = 2 ^ bit
  local stored = mon.ribbons[field]
  if math.floor(stored / place) % 2 == 0 then
    mon.ribbons[field] = stored + place
  end
  self:_store(slot0, mon)
end

---@param slot0 integer
---@return integer
function HgssMonService:monRibbonCount(slot0)
  local ribbons = self:_liveMon(slot0).ribbons
  return popcount(ribbons.ds1) + popcount(ribbons.gba) + popcount(ribbons.ds2)
end

---@return integer
function HgssMonService:partyRibbonCount()
  local total = 0
  for index = 0, self._party:count() - 1 do
    total = total + self:monRibbonCount(index)
  end
  return total
end

---@return boolean
function HgssMonService:partyHasPokerus()
  for index = 0, self._party:count() - 1 do
    if self._party:get(index).pokerus ~= 0 then
      return true
    end
  end
  return false
end

---@param slot0 integer
---@return { level: integer, maxHp: integer }
function HgssMonService:partyMonDerived(slot0)
  local mon = self:_liveMon(slot0)
  return { level = self:_level(mon), maxHp = self:_maxHp(mon) }
end

---@param slot0 integer
---@return integer
function HgssMonService:monForm(slot0)
  return self:_liveMon(slot0).form
end

---@param slot0 integer
---@return integer, integer
function HgssMonService:monTypes(slot0)
  local mon = self:_liveMon(slot0)
  local form = self._catalog:form(mon.species, mon.form)
  local function nativeType(key)
    local id = NATIVE_TYPE_IDS[key]
    if id == nil then
      MonsErrors.raise(
        MonsErrors.LEGALITY_INVALID,
        "form type " .. tostring(key) .. " has no native identity",
        { identity = key, field = "type" }
      )
    end
    return id --[[@as integer]]
  end
  local first = form.types[1]
  local second = form.types[2] or form.types[1]
  return nativeType(first), nativeType(second)
end

---@param slot0 integer
---@return integer
function HgssMonService:scriptMonLevel(slot0)
  local mon = self:_liveMon(slot0)
  if mon.isEgg then
    return 0
  end
  return self:_level(mon)
end

---@param slot0 integer
---@param form integer
function HgssMonService:setMonForm(slot0, form)
  local mon = self:_liveMon(slot0)
  self._catalog:form(mon.species, form)
  mon.form = form
  self:_store(slot0, mon)
end

-- Source Pokemon_RemoveCapsule (src/pokemon.c): the ball capsule identity and
-- its seals are cleared on the live mon. The expected revision pins the
-- confirmation to the party it was asked about, so a stale confirmation can
-- never clear a different parent. Answers whether anything changed.
---@param slot0 integer
---@param expectedRevision integer
---@return boolean changed
function HgssMonService:removeCapsule(slot0, expectedRevision)
  local mon = self:_liveMon(slot0)
  assert(expectedRevision == self._party:revision(), "the capsule confirmation reads the current party revision")
  local capsule = mon.capsule
  local present = type(capsule) == "table" and (capsule.id ~= 0 or #capsule.seals > 0)
  if not present then
    return false
  end
  mon.capsule = { id = 0, seals = {} }
  self:_store(slot0, mon)
  return true
end

---@param slot0 integer
---@param nickname string
function HgssMonService:setNickname(slot0, nickname)
  local mon = self:_liveMon(slot0)
  -- MON_DATA_NICKNAME_STRING_AND_FLAG keeps hasNickname false when the
  -- entered text equals the localized species name.
  if nickname == self._catalog:species(mon.species).name then
    mon.nickname = nil
  else
    mon.nickname = nickname
  end
  self:_store(slot0, mon)
end

---@param item string|integer
---@return boolean
function HgssMonService:partyHasHeldItem(item)
  local key = self:_itemKey(item)
  for index = 0, self._party:count() - 1 do
    local mon = self._party:get(index)
    if mon.heldItem == key then
      return true
    end
  end
  return false
end

---@return boolean
function HgssMonService:partyLegal()
  for index = 0, self._party:count() - 1 do
    local ok, result = pcall(NativeLegality.project, self._party:get(index), self._context)
    if not ok then
      if Errors.is(result) then
        return false
      end
      error(result, 0)
    end
  end
  return true
end

---@return boolean
function HgssMonService:hasKyogreGroudon()
  for _, key in ipairs({ "KYOGRE", "GROUDON" }) do
    local known = pcall(function()
      self._catalog:species(key)
    end)
    if known and self:countSpecies(key) > 0 then
      return true
    end
  end
  return false
end

---@param species string|integer|nil
---@return integer|nil
function HgssMonService:partySlotWithFatefulEncounter(species)
  local key = nil
  if species ~= nil then
    key = self:_speciesKey(species)
  end
  return self._party:findFirst(function(mon)
    if not mon.fatefulEncounter then
      return false
    end
    return key == nil or mon.species == key
  end)
end

-- Restores every party mon to full health, clears persistent conditions,
-- and restores each move to its maximum power points through the aggregate,
-- one owned mutation per mon.
function HgssMonService:healParty()
  for index = 0, self._party:count() - 1 do
    local mon = self._party:get(index)
    mon.condition = { currentHp = self:_maxHp(mon), effects = {} }
    for _, entry in ipairs(mon.moves) do
      entry.pp = Moves.maxPp(self._catalog:move(entry.move).basePp, entry.ppUps)
    end
    self:_store(index, mon)
  end
end

-- Source-shaped script operations. Each mirrors one reviewed HGSS party
-- script command's observable behavior: egg masking, exact result sentinels, inverted
-- ownership polarity, duplicate-species mode, ribbon-kind aggregation, the
-- friendship bonus order, and contest no-op cases. Numeric results are the
-- exact values the script variable carries; party records never store
-- sentinels. The clean query/mutation methods above stay for non-script
-- callers and keep their conventional contracts.
---@param slot0 integer
---@param move string|integer
---@return boolean
function HgssMonService:scriptMonHasMove(slot0, move)
  local key = self:_moveKey(move)
  local mon = self:_liveMon(slot0)
  if mon.isEgg then
    return false
  end
  for _, entry in ipairs(mon.moves) do
    if entry.move == key then
      return true
    end
  end
  return false
end

---@param move string|integer
---@return integer
function HgssMonService:scriptSlotWithMove(move)
  local key = self:_moveKey(move)
  for index = 0, self._party:count() - 1 do
    local mon = self._party:get(index)
    if not mon.isEgg then
      for _, entry in ipairs(mon.moves) do
        if entry.move == key then
          return index
        end
      end
    end
  end
  return 6
end

---@param slot0 integer
---@return integer
function HgssMonService:scriptPartyMonSpecies(slot0)
  local mon = self:_liveMon(slot0)
  if mon.isEgg then
    return 0
  end
  return self._catalog:species(mon.species).nativeId
end

-- Ownership compares only the numeric trainer identity with source u16
-- width: equal identities report FALSE (0) and differing identities
-- report TRUE (1).
---@param slot0 integer
---@return integer
function HgssMonService:scriptPartyMonOwnershipResult(slot0)
  if type(slot0) ~= "number" or slot0 % 1 ~= 0 or slot0 < 0 or slot0 >= self._party:count() then
    return 0
  end
  if self._party:get(slot0).origin.trainerId % 65536 == self._profile.trainerId % 65536 then
    return 0
  end
  return 1
end

---@param level integer
---@return integer
function HgssMonService:scriptCountAtOrBelowLevel(level)
  if type(level) ~= "number" or level % 1 ~= 0 or level < 1 or level > 100 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "level bound must be an integer in 1..100", {})
  end
  local count = 0
  for index = 0, self._party:count() - 1 do
    local mon = self._party:get(index)
    if not mon.isEgg and self:_level(mon) <= level then
      count = count + 1
    end
  end
  return count
end

-- Out-of-range slots and eggs read nature zero instead of faulting.
---@param slot0 integer
---@return integer
function HgssMonService:scriptMonNature(slot0)
  if type(slot0) ~= "number" or slot0 % 1 ~= 0 or slot0 < 0 or slot0 >= self._party:count() then
    return 0
  end
  local mon = self._party:get(slot0)
  if mon.isEgg then
    return 0
  end
  return Personality.nature(mon.personality)
end

---@param nature integer
---@return integer
function HgssMonService:scriptSlotWithNature(nature)
  if type(nature) ~= "number" or nature % 1 ~= 0 or nature < 0 or nature > 24 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "nature must be an integer in 0..24", {})
  end
  for index = 0, self._party:count() - 1 do
    local mon = self._party:get(index)
    if not mon.isEgg and Personality.nature(mon.personality) == nature then
      return index
    end
  end
  return 255
end

-- A zero species operand is duplicate detection among non-eggs: 1 as soon
-- as any two share a species, else 0. Any other operand counts exact
-- non-egg matches. Eggs never contribute on either path.
---@param species string|integer
---@return integer
function HgssMonService:scriptCountSpecies(species)
  if type(species) == "number" and species == 0 then
    local seen = {}
    for index = 0, self._party:count() - 1 do
      local mon = self._party:get(index)
      if not mon.isEgg then
        if seen[mon.species] then
          return 1
        end
        seen[mon.species] = true
      end
    end
    return 0
  end
  local key = self:_speciesKey(species)
  local count = 0
  for index = 0, self._party:count() - 1 do
    local mon = self._party:get(index)
    if not mon.isEgg and mon.species == key then
      count = count + 1
    end
  end
  return count
end

---@param species string|integer
---@return integer
function HgssMonService:scriptSlotWithSpecies(species)
  if type(species) == "number" and species == 0 then
    -- No non-egg party mon carries species zero, so the source scan simply
    -- misses instead of faulting.
    return 255
  end
  local key = self:_speciesKey(species)
  for index = 0, self._party:count() - 1 do
    local mon = self._party:get(index)
    if not mon.isEgg and mon.species == key then
      return index
    end
  end
  return 255
end

-- ScrCmd_PlayerHasSpecies (src/scrcmd_party.c): true when the party holds a
-- non-egg member of the named native species.
---@param species string|integer
---@return boolean
function HgssMonService:scriptPlayerHasSpecies(species)
  local key = self:_speciesKey(species)
  for index = 0, self._party:count() - 1 do
    local mon = self._party:get(index)
    if not mon.isEgg and mon.species == key then
      return true
    end
  end
  return false
end

---@param field string
---@param bit integer
---@return boolean
function HgssMonService:_anyNonEggRibbonBit(field, bit)
  local place = 2 ^ bit
  for index = 0, self._party:count() - 1 do
    local mon = self._party:get(index)
    if not mon.isEgg and math.floor(mon.ribbons[field] / place) % 2 == 1 then
      return true
    end
  end
  return false
end

-- Ribbon-kind aggregation: every source ribbon kind is one bit in the three
-- boxed ribbon fields, except the two spare bits no kind ever sets (the ds1
-- spare at bit 28 and the ds2 spare at bit 20). Each represented kind counts
-- once no matter how many mons own it, and eggs never contribute.
---@return integer
function HgssMonService:scriptPartyRibbonCount()
  local count = 0
  for bit = 0, 27 do
    if self:_anyNonEggRibbonBit("ds1", bit) then
      count = count + 1
    end
  end
  for bit = 0, 31 do
    if self:_anyNonEggRibbonBit("gba", bit) then
      count = count + 1
    end
  end
  for bit = 0, 19 do
    if self:_anyNonEggRibbonBit("ds2", bit) then
      count = count + 1
    end
  end
  return count
end

-- The narrow checksum-failed-egg query, not broad native legality.
-- Semantic records cannot carry checksum failure and the boxed codec
-- rejects corrupt bytes, so every representable party reports FALSE (0).
---@return integer
function HgssMonService:scriptPartyLegalResult()
  return 0
end

-- Friendship mutation in source order: a zero modifier bypasses every
-- bonus; otherwise the Luxury Ball and current-native-section increments
-- apply first, the friendship-boost held item scales the running total by
-- 150 percent with integer division, and the final value saturates at 255.
-- The section comparison reads the native map-section identity against the
-- mon's egg location, and the item fact comes from the generated catalog.
---@param slot0 integer
---@param amount integer
---@return integer
function HgssMonService:scriptAddFriendship(slot0, amount)
  if type(amount) ~= "number" or amount % 1 ~= 0 or amount < 0 or amount > 65535 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "friendship modifier must be an integer in 0..65535", {})
  end
  local mon = self:_liveMon(slot0)
  -- The source script command applies to any party slot, eggs included,
  -- so no egg fact rides along; the shared item write orders the zero
  -- bypass, the luxury and current-native-section increments, and the
  -- 150-percent held-item scaling exactly like the command body.
  mon.friendship = Friendship.applyItem({
    friendship = mon.friendship,
    ball = mon.origin.ball,
    eggLocation = mon.egg.location,
    heldBoost = self._catalog:item(mon.heldItem).friendshipBoost,
  }, amount, self:_currentMapSection())
  self:_store(slot0, mon)
  return mon.friendship
end

-- Contest mutation: a selector at or above six is a silent no-op, a maxed
-- sheen blocks the update entirely, and any other selector adds the
-- modifier to its contest value with saturation at 255. Large source-valid
-- modifiers saturate instead of failing.
---@param slot0 integer
---@param selector integer
---@param amount integer
---@return integer
function HgssMonService:scriptAddContestValue(slot0, selector, amount)
  if type(amount) ~= "number" or amount % 1 ~= 0 or amount < 0 or amount > 65535 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "contest modifier must be an integer in 0..65535", {})
  end
  if type(selector) ~= "number" or selector % 1 ~= 0 or selector < 0 then
    MonsErrors.raise(MonsErrors.RECORD_INVALID, "contest selector must be a non-negative integer", {})
  end
  local mon = self:_liveMon(slot0)
  if selector >= 6 then
    return mon.contest.sheen
  end
  local key = CONTEST_KEYS[selector + 1]
  if mon.contest.sheen == 255 then
    return mon.contest[key]
  end
  mon.contest[key] = math.min(255, mon.contest[key] + amount)
  self:_store(slot0, mon)
  return mon.contest[key]
end

return HgssMonService
