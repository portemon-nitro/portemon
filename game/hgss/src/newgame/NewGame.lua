-- HGSS New Game coordinator. It reserves a stable identity, creates the
-- source-shaped unpublished opening state, and later finalizes the partial
-- Oak profile without publishing gameplay to storage.

local GameSave = require("libs.hgss.src.save.GameSave")
local BagSave = require("libs.hgss.src.save.BagSave")
local DaycareState = require("libs.hgss.src.save.DaycareState")
local MartSave = require("libs.hgss.src.save.MartSave")
local Mailbox = require("libs.hgss.src.save.Mailbox")
local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")
local PlayTime = require("libs.hgss.src.save.PlayTime")
local PlayerData = require("libs.hgss.src.save.PlayerData")
local FieldTravelState = require("libs.hgss.src.field.FieldTravelState")
local FashionCaseState = require("libs.hgss.src.save.FashionCaseState")
local FieldPoisonSave = require("libs.hgss.src.save.FieldPoisonSave")
local FieldFriendshipSave = require("libs.hgss.src.save.FieldFriendshipSave")
local FollowingMonState = require("libs.hgss.src.save.FollowingMonState")
local GymMechanismState = require("libs.hgss.src.field.GymMechanismState")
local SafariZoneSave = require("libs.hgss.src.save.SafariZoneSave")
local PokeathlonSave = require("libs.hgss.src.save.PokeathlonSave")
local BerryPotsSave = require("libs.hgss.src.save.BerryPotsSave")
local SysInfoState = require("libs.hgss.src.save.SysInfoState")
local MonsSave = require("libs.mons.src.MonsSave")
local U32 = require("libs.codec.src.U32")

local NewGame = {}

-- Fresh-game rival mail (pret/pokeheartgold src/overlay_36.c
-- InitGameStateAfterOakSpeech_Internal): the PC mailbox slot zero carries an
-- AIR letter from the opposite-gender friend, with a Marill icon, the
-- ADVENTURE!/EXCITED! and I love POKEMON! lines, and an empty third line.
-- Author names are the msg_0445 pair (Ethan/Lyra); word ids are the retail
-- Easy Chat globals and template keys are the compiled mail-template
-- bank/message identities (292:4 and 293:1).
local RIVAL_MAIL = {
  type = 9,
  language = 2,
  games = { heartgold = 7, soulsilver = 8 },
  icon = { species = "MARILL", form = 0, palette = 2 },
  lines = {
    { template = "mail-template:2:4", words = { "1371", "1417" } },
    { template = "mail-template:3:1", words = { "1479", false } },
    false,
  },
}

local function rivalMailFor(gender, versionId)
  assert(gender == 0 or gender == 1, "rival mail requires the finalized player gender")
  local game = RIVAL_MAIL.games[versionId]
  assert(type(game) == "number", "rival mail requires a known version identity")
  local authorName = gender == 0 and "Lyra" or "Ethan"
  local authorGender = gender == 0 and 1 or 0
  return {
    schema = "g4-mail-v1",
    type = RIVAL_MAIL.type,
    author = {
      trainerId = 0,
      name = authorName,
      gender = authorGender,
      language = RIVAL_MAIL.language,
      game = game,
    },
    icons = {
      { species = RIVAL_MAIL.icon.species, form = RIVAL_MAIL.icon.form, palette = RIVAL_MAIL.icon.palette },
      false,
      false,
    },
    lines = {
      {
        template = RIVAL_MAIL.lines[1].template,
        words = { RIVAL_MAIL.lines[1].words[1], RIVAL_MAIL.lines[1].words[2] },
      },
      {
        template = RIVAL_MAIL.lines[2].template,
        words = { RIVAL_MAIL.lines[2].words[1], RIVAL_MAIL.lines[2].words[2] },
      },
      false,
    },
  }
end

local function populateRivalMailbox(candidate, gender)
  -- The rival seed stays in its v1 icon shape here on purpose: prepared
  -- Mailbox changes admit current v2 only, while the explicit v1 to v2
  -- migration at the restore boundary preserves this exact seed. The
  -- snapshot shape stays trivially valid (twenty slots); admission and
  -- icon conversion happen at restore, never at seeding.
  local slots = {}
  for slot = 1, Mailbox.CAPACITY do
    slots[slot] = slot == 1 and rivalMailFor(gender, candidate.versionId) or false
  end
  candidate.mailbox = { schema = Mailbox.SCHEMA, slots = slots }
end

local FACING = {
  north = true,
  south = true,
  west = true,
  east = true,
}

local function assertMapIdentity(mapIdentity)
  assert(type(mapIdentity) == "table", "NewGame requires a source map identity")
  local allowed = { mapSymbol = true, fieldX = true, fieldZ = true, facing = true }
  for key in pairs(mapIdentity) do
    assert(allowed[key] == true, "NewGame map identity has unknown key " .. tostring(key))
  end
  assert(type(mapIdentity.mapSymbol) == "string", "NewGame map identity requires mapSymbol")
  assert(type(mapIdentity.fieldX) == "number" and mapIdentity.fieldX % 1 == 0, "NewGame fieldX must be an integer")
  assert(type(mapIdentity.fieldZ) == "number" and mapIdentity.fieldZ % 1 == 0, "NewGame fieldZ must be an integer")
  assert(FACING[mapIdentity.facing] == true, "NewGame facing must be a cardinal direction")
end

-- One-time opening generator seed: the Fowler-Noll-Vo hash (FNV-1) over the
-- save identity and the injected timestamp, mapped through unsigned 32-bit
-- arithmetic. The trainer id is rolled later at Oak finalization and cannot
-- seed the candidate bucket; save identity plus timestamp carry uniqueness.
-- A zero digest never persists as a generator state.
---@param saveId string
---@param nowSeconds integer
---@return integer
local function deriveMonSeed(saveId, nowSeconds)
  assert(type(saveId) == "string", "seed derivation requires the save identity")
  assert(
    type(nowSeconds) == "number" and nowSeconds % 1 == 0 and nowSeconds >= 0,
    "seed derivation requires a non-negative integer timestamp"
  )
  local text = saveId .. ":" .. tostring(nowSeconds)
  local hash = 2166136261
  for index = 1, #text do
    hash = (U32.mul(hash, 16777619) + string.byte(text, index)) % U32.MOD
  end
  if hash == 0 then
    return 1
  end
  return hash
end

---@param options table<string, unknown>
---@return table<string, unknown> candidate
function NewGame.createCandidate(options)
  assert(type(options) == "table", "NewGame.createCandidate requires options")
  assert(
    type(options.saveService) == "table" and type(options.saveService.reserve) == "function",
    "NewGame requires a save reservation"
  )
  assert(type(options.versionId) == "string", "NewGame requires a versionId")
  assert(
    type(options.eventState) == "table" and type(options.eventState.setFlag) == "function",
    "NewGame requires event state"
  )
  assert(
    type(options.scriptSymbols) == "table" and type(options.scriptSymbols.flagsByName) == "table",
    "NewGame requires script symbols"
  )
  assertMapIdentity(options.mapIdentity)
  local openingFlag = options.scriptSymbols.flagsByName.FLAG_UNK_960
  assert(type(openingFlag) == "number", "NewGame requires the opening event flag symbol")

  local saveId = options.saveService:reserve()
  local valid, saveIdError = GameSave.validateSaveId(saveId)
  if not valid then
    error(saveIdError)
  end
  options.eventState:setFlag(openingFlag)

  -- The unpublished candidate always carries the required empty mons bucket:
  -- only the one-time generator seed persists before any save validates. An
  -- explicit seed wins for deterministic tests; otherwise the save identity
  -- and injected timestamp derive it. No starter exists yet. A caller-supplied
  -- catalog (directly, or lazily through a loader) is accepted for backward
  -- compatibility and ignored: the bucket carries no catalog identity and
  -- candidate creation performs no catalog IO.
  local nowSeconds = options.nowSeconds ~= nil and options.nowSeconds or os.time()
  local seed = options.monSeed
  if seed == nil then
    seed = deriveMonSeed(saveId, nowSeconds)
  end
  assert(
    type(seed) == "number" and seed % 1 == 0 and seed >= 0 and seed <= 0xFFFFFFFF,
    "NewGame mon seed must be an unsigned 32-bit integer"
  )
  local mons = MonsSave.empty(seed)
  local localDate = options.localDate
  if localDate == nil then
    local now = os.date("*t", nowSeconds)
    localDate = { year = now.year, month = now.month, day = now.day }
  end
  assert(type(localDate) == "table", "a new game adventure start must be a civil date")
  local dateStamp = localDate --[[@as { year: integer, month: integer, day: integer }]]
  local sysInfo = SysInfoState.new(SysInfoState.empty())
  assert(sysInfo:setAdventureStartedAt(dateStamp), "a new game begins at one adventure-start date")

  return {
    saveId = saveId,
    versionId = options.versionId,
    location = {
      mapSymbol = options.mapIdentity.mapSymbol,
      fieldX = options.mapIdentity.fieldX,
      fieldZ = options.mapIdentity.fieldZ,
      facing = options.mapIdentity.facing,
    },
    profileDraft = { money = 3000, coins = 0 },
    options = PlayerData.defaultOptions(),
    playTime = PlayTime.new(),
    worldState = options.eventState,
    surfaceId = nil,
    playerData = nil,
    mons = mons,
    fieldPoison = FieldPoisonSave.initial(),
    fieldFriendship = FieldFriendshipSave.initial(),
    -- No gym mechanism is active in a new game and the follower is visible:
    -- both buckets start from their own owning constructors, never from a
    -- second handwritten schema.
    gymmick = GymMechanismState.restore(nil):capture(),
    followingMon = FollowingMonState.new():capture(),
    -- A new game holds no parent in the Day Care and no egg: the bucket comes
    -- from its own owner's constructor, never a second handwritten schema.
    daycare = DaycareState.initial(),
    bag = BagSave.empty(),
    fashionCase = FashionCaseState.empty(),
    sysInfo = sysInfo:capture(),
    mart = MartSave.empty(),
    mailbox = Mailbox.new():capture(),
    photoAlbum = PhotoAlbum.new():capture(),
    -- New games start badge-less at the mother's house respawn (the source
    -- default lastSpawn); the candidate carries the travel value record so
    -- save assembly persists it without inventing history.
    fieldTravel = { lastHealSpawn = FieldTravelState.DEFAULT_LAST_HEAL_SPAWN },
  }
end

---@param candidate table<string, unknown>
---@param confirmation table<string, unknown> { name: string, gender: integer }
---@param options table<string, unknown> { randomU32: fun(): number, playerDataContext: table<string, unknown> }
---@return table<string, unknown>|nil, Errors.Error?
function NewGame.finalize(candidate, confirmation, options)
  assert(type(candidate) == "table" and candidate.playerData == nil, "NewGame candidate must be partial")
  assert(type(confirmation) == "table", "NewGame confirmation is required")
  assert(type(options) == "table" and type(options.randomU32) == "function", "NewGame requires a randomU32 provider")
  assert(type(options.playerDataContext) == "table", "NewGame requires PlayerData validation context")

  local draft, draftError = PlayerData.validate({
    profile = {
      name = confirmation.name,
      gender = confirmation.gender,
      trainerId = 0,
      money = candidate.profileDraft.money,
      coins = candidate.profileDraft.coins,
      badges = {},
      nationalDex = false,
      runningShoes = false,
      runningShoesLock = false,
      rivalName = PlayerData.DEFAULT_RIVAL_NAME,
    },
    options = candidate.options,
  }, options.playerDataContext)
  if not draft then
    return nil, draftError
  end

  local trainerId = options.randomU32()
  assert(
    type(trainerId) == "number"
      and trainerId == math.floor(trainerId)
      and trainerId >= 0
      and trainerId <= PlayerData.MAX_TRAINER_ID,
    "randomU32 must return an unsigned 32-bit integer"
  )
  local finalized, finalError = PlayerData.validate({
    profile = {
      name = draft.profile.name,
      gender = draft.profile.gender,
      trainerId = trainerId,
      money = draft.profile.money,
      coins = draft.profile.coins,
      badges = {},
      nationalDex = false,
      runningShoes = false,
      runningShoesLock = false,
      rivalName = draft.profile.rivalName,
    },
    options = draft.options,
  }, options.playerDataContext)
  if not finalized then
    return nil, finalError
  end
  candidate.playerData = finalized
  -- The rolled trainer identity also seeds the solo Safari personal layout,
  -- exactly as the new-game path draws both facts from the one value.
  local trainerIdInteger = trainerId --[[@as integer]]
  candidate.safari = SafariZoneSave.initial(trainerIdInteger)
  candidate.pokeathlon = PokeathlonSave.initial()
  candidate.berryPots = BerryPotsSave.initial()
  populateRivalMailbox(candidate, finalized.profile.gender)
  return candidate
end

return NewGame
