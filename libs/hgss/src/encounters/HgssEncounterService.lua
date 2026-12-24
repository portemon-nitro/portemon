-- Encounter opportunity and retained preparation owner. A field attempt is a
-- semantic operation, not a frame update: locomotion movements advance the
-- step counters and consult the random stream, while idle, forced, and
-- scripted movements never draw. Every committed ordinary step advances the
-- entry grace (steps that never reach an attempt arrive through noteStep);
-- the grace refuses land, water, and roaming step checks before any table
-- lookup or draw. Step table attempts on land and water then take the
-- native pair of opportunity rolls (the movement roll, then the table
-- rate); roaming steps stage the tile's own land-or-water rate through the
-- same roll order before borrowing the stored identity. Successful table
-- attempts stage selection and generation in source order (magnet-pull or
-- static slot coercion ahead of the slot roll, then the level roll on
-- every method but grass — land slots carry one fixed level read with
-- no roll — then the wild identity trace, with suppression evaluated
-- after level selection and lead abilities applied at their source
-- stages), while roamers borrow without selection, deterrence, or
-- generation draws. The prepared encounter is
-- retained until consumed once or restored without reroll. Consuming a
-- preparation ends the step-driven counting the native post-battle return
-- clears; map entries reset it through resetStepCounters. Rejected input
-- consumes no draws and no attempt identities. Wild capture metadata beyond
-- the map identity stays neutral unless the caller supplies a validated
-- origin record: without one generation records the lookup identity with
-- fixed neutral values. Pure domain module: no love dependency.

local AlphRules = require("libs.hgss.src.field.AlphRules")
local EncounterSelection = require("libs.hgss.src.encounters.EncounterSelection")
local Errors = require("libs.errors.src.Errors")
local HgssEncounterRate = require("libs.hgss.src.encounters.HgssEncounterRate")
local Stats = require("libs.mons.src.gen4.Stats")

---@class HgssEncounterService
---@field private _catalog HgssEncounterCatalog
---@field private _factory WildMonFactory
---@field private _roamers HgssRoamerState?
---@field private _game string?
---@field private _typeOf fun(species: string, form: integer): string[]?
---@field private _levelOf fun(mon: table<string, unknown>): integer
---@field private _nextAttemptId integer
---@field private _revision integer
---@field private _steps integer
---@field private _inhibitSteps integer
---@field private _reverseTurnSteps integer
---@field private _lastFacing string
---@field private _pending table<string, unknown>?
---@field private _pendingAttemptId integer?
---@field private _protected boolean
---@field private _lastConsumed integer?
local HgssEncounterService = {}
HgssEncounterService.__index = HgssEncounterService

HgssEncounterService.RULESET = "hgss-wild"
HgssEncounterService.FORMAT = "wild-single"
HgssEncounterService.SNAPSHOT_SCHEMA = "hgss-encounter-service-v2"

-- Every lead ability that shifts an encounter, shared with the field
-- adapter that maps live party abilities onto attempt facts.
HgssEncounterService.LEAD_ABILITIES = HgssEncounterRate.LEAD_ABILITIES

-- Neutral wild capture metadata, recorded because the typed attempt context
-- carries no clock, ball, or native terrain source.
local WILD_BALL = "POKE_BALL"
local WILD_TERRAIN = 0
local WILD_DATE = { year = 2000, month = 1, day = 1 }

local CHECKING_MOVEMENTS = { step = true, fish = true }
-- Field-move attempts (Rock Smash, Headbutt, Sweet Scent) consult their
-- tables like a checking movement but are not steps: no counter advances.
local FIELD_MOVE_MOVEMENTS = { field_move = true }
local IDLE_MOVEMENTS = { still = true, menu = true }
local FORCED_MOVEMENTS = { forced = true, forced_movement = true }
local SCRIPTED_MOVEMENTS = { scripted = true, scripted_movement = true }

local LEAD_ABILITIES = HgssEncounterService.LEAD_ABILITIES

-- The closed facing vocabulary behind the reverse-turn tracker. Absent
-- facts skip the tracker update.
local FACING = {
  north = true,
  south = true,
  east = true,
  west = true,
}

-- The closed locomotion vocabulary behind the native movement roll: the
-- avatar pace on a step attempt. Absent facts read as walking.
local LOCOMOTION = {
  walk = true,
  run = true,
  cycle = true,
  surf = true,
}

-- The closed live-music effect vocabulary the request modifiers carry.
-- Species replacement reads hoenn/sinnoh; the rate stage reads
-- march/lullaby; every other effect tunes neither slots nor rates.
local RADIO_EFFECTS = {
  none = true,
  march = true,
  lullaby = true,
  hoenn = true,
  sinnoh = true,
  unown = true,
  pokeflute = true,
}

-- Maps one live-music effect to the catalog radio identity: only regional
-- music replaces species; every other effect resolves silence.
---@param effect string
---@return string
local function catalogRadioForEffect(effect)
  if effect == "hoenn" or effect == "sinnoh" then
    return effect
  end
  return "none"
end

-- Maps one live-music effect to the rate-stage music fact: only march and
-- lullaby shift the staged rate; every other effect stages silence.
---@param effect string
---@return string
local function rateMusicForEffect(effect)
  if effect == "march" or effect == "lullaby" then
    return effect
  end
  return "none"
end

---@param value unknown
---@return unknown
local function copyValue(value)
  if type(value) ~= "table" then
    return value
  end
  local out = {}
  for key, item in pairs(value) do
    out[key] = copyValue(item)
  end
  return out
end

---@class HgssEncounterService.Args
---@field catalog HgssEncounterCatalog
---@field wildFactory WildMonFactory
---@field levelOf fun(mon: table<string, unknown>): integer
---@field roamers HgssRoamerState?
---@field game string?
---@field speciesTypes (fun(species: string, form: integer): string[]?)?
---@param args HgssEncounterService.Args
---@return HgssEncounterService
function HgssEncounterService.new(args)
  assert(type(args) == "table", "encounter service requires an argument record")
  assert(
    args.catalog ~= nil and type(args.catalog.tableFor) == "function",
    "encounter service requires an encounter catalog"
  )
  assert(
    args.wildFactory ~= nil
      and type(args.wildFactory.create) == "function"
      and type(args.wildFactory.createStatic) == "function",
    "encounter service requires a wild mon factory"
  )
  if args.roamers ~= nil then
    assert(type(args.roamers.prepareEncounter) == "function", "encounter service roamers must borrow identities")
  end
  if args.game ~= nil then
    assert(type(args.game) == "string", "encounter service game must be a string")
  end
  -- The slot-type provider behind magnet-pull/static coercion. Absent
  -- slot types cannot narrow the ladder, so attempts without one skip
  -- the coercion draws and roll normally; production wires the live mon
  -- catalog.
  if args.speciesTypes ~= nil then
    assert(type(args.speciesTypes) == "function", "encounter service slot types arrive as a provider")
  end
  assert(type(args.levelOf) == "function", "encounter service lead levels arrive as a current-level provider")
  return setmetatable({
    _catalog = args.catalog,
    _factory = args.wildFactory,
    _roamers = args.roamers,
    _game = args.game,
    _typeOf = args.speciesTypes,
    _levelOf = args.levelOf,
    _nextAttemptId = 1,
    _revision = 0,
    _steps = 0,
    _inhibitSteps = 0,
    _reverseTurnSteps = 0,
    -- The native turn tracker starts cleared, which reads as facing
    -- north against the direction vocabulary below.
    _lastFacing = "north",
    _pending = nil,
    _pendingAttemptId = nil,
    _protected = false,
    _lastConsumed = nil,
  }, HgssEncounterService)
end

---@param met unknown
local function checkMetRecord(met)
  if type(met) ~= "table" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter met context must be a record", {})
  end
  assert(type(met) == "table", "met checks read the met record")
  local location = met.location
  if type(location) ~= "number" or location % 1 ~= 0 or location < 0 or location > 0xFFFF then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter met location must be an integer in 0..65535", {})
  end
  local date = met.date
  if type(date) ~= "table" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter met context requires a date record", {})
  end
  assert(type(date) == "table", "met checks read the date record")
  if type(date.year) ~= "number" or date.year % 1 ~= 0 or date.year < 2000 or date.year > 2255 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter met date year must be an integer in 2000..2255", {})
  end
  if type(date.month) ~= "number" or date.month % 1 ~= 0 or date.month < 1 or date.month > 12 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter met date month must be an integer in 1..12", {})
  end
  if type(date.day) ~= "number" or date.day % 1 ~= 0 or date.day < 1 or date.day > 31 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter met date day must be an integer in 1..31", {})
  end
  local terrain = met.terrain
  if terrain ~= nil and (type(terrain) ~= "number" or terrain % 1 ~= 0 or terrain < 0 or terrain > 0xFF) then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter met terrain must be an integer in 0..255", {})
  end
end

---@param context unknown
---@return table<string, unknown>
local function checkContext(context)
  if type(context) ~= "table" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter attempts require a context record", {})
  end
  assert(type(context) == "table", "attempts read their context record")
  if type(context.eventId) ~= "number" or context.eventId % 1 ~= 0 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter attempts require an integer event identity", {})
  end
  if type(context.mapId) ~= "number" or context.mapId % 1 ~= 0 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter attempts require an integer map identity", {})
  end
  if type(context.method) ~= "string" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter attempts require a method", {})
  end
  if type(context.movement) ~= "string" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter attempts require a movement", {})
  end
  if type(context.modifiers) ~= "table" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter attempts require a modifier record", {})
  end
  if type(context.environment) ~= "table" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter attempts require an environment record", {})
  end
  if context.met ~= nil then
    checkMetRecord(context.met)
  end
  return context
end

---@param modifiers table<string, unknown>
local function checkModifiers(modifiers)
  local repel = modifiers.repel or false
  if repel ~= false and repel ~= true then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter repel state must be a boolean", {})
  end
  if modifiers.repelSteps ~= nil then
    local steps = modifiers.repelSteps
    if type(steps) ~= "number" or steps % 1 ~= 0 or steps < 0 then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter repel steps must be a non-negative integer", {})
    end
  end
  if modifiers.swarm ~= nil and modifiers.swarm ~= false and modifiers.swarm ~= true then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter swarm state must be a boolean", {})
  end
  if modifiers.radio ~= nil and type(modifiers.radio) ~= "string" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter radio state must be a string", {})
  end
  if type(modifiers.radio) == "string" and RADIO_EFFECTS[modifiers.radio] ~= true then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter radio effect " .. tostring(modifiers.radio) .. " is unknown", {
      radio = modifiers.radio,
    })
  end
  if modifiers.rod ~= nil and type(modifiers.rod) ~= "string" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter rod state must be a string", {})
  end
  -- The tile method behind a roaming step attempt: land or surf water,
  -- staging the tile's own table rate for the opportunity rolls. Only
  -- roamer attempts read it, and they must name it.
  if modifiers.tileMethod ~= nil and modifiers.tileMethod ~= "grass" and modifiers.tileMethod ~= "surf" then
    Errors.raise(
      "ENCOUNTER_INVALID_INPUT",
      "encounter tile method " .. tostring(modifiers.tileMethod) .. " is unknown",
      {
        tileMethod = modifiers.tileMethod,
      }
    )
  end
  if modifiers.locomotion ~= nil and LOCOMOTION[modifiers.locomotion] ~= true then
    Errors.raise(
      "ENCOUNTER_INVALID_INPUT",
      "encounter locomotion " .. tostring(modifiers.locomotion) .. " is unknown",
      {
        locomotion = modifiers.locomotion,
      }
    )
  end
  if modifiers.veryTallGrass ~= nil and type(modifiers.veryTallGrass) ~= "boolean" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter very-tall-grass state must be a boolean", {})
  end
  if modifiers.facing ~= nil and FACING[modifiers.facing] ~= true then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter facing " .. tostring(modifiers.facing) .. " is unknown", {
      facing = modifiers.facing,
    })
  end
  if modifiers.roamerKey ~= nil and type(modifiers.roamerKey) ~= "string" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter roamer state must be a string key", {})
  end
  if modifiers.roamerMapId ~= nil and (type(modifiers.roamerMapId) ~= "number" or modifiers.roamerMapId % 1 ~= 0) then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter roamer map must be an integer map identity", {})
  end
  if modifiers.sweetScent ~= nil and modifiers.sweetScent ~= true and modifiers.sweetScent ~= false then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter sweet scent state must be a boolean", {})
  end
  if modifiers.honey ~= nil and modifiers.honey ~= true and modifiers.honey ~= false then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter honey state must be a boolean", {})
  end
  if
    modifiers.headbutt ~= nil and (type(modifiers.headbutt) ~= "table" or type(modifiers.headbutt.slots) ~= "table")
  then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter headbutt state must carry its slots", {})
  end
  -- The active contest session supplies its ten source slots through this
  -- explicit fact; without it a contest attempt has no provider table.
  if
    modifiers.bugContest ~= nil
    and (type(modifiers.bugContest) ~= "table" or type(modifiers.bugContest.slots) ~= "table")
  then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter contest state must carry its slots", {})
  end
  -- The active safari visit supplies its ten source slots and the
  -- terrain method that routed the attempt; without them a safari
  -- attempt has no provider table or stage.
  if modifiers.safari ~= nil then
    local safari = modifiers.safari
    if type(safari) ~= "table" or type(safari.slots) ~= "table" then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter safari state must carry its slots", {})
    end
    assert(type(safari) == "table", "safari modifiers read their state record")
    local tileMethod = safari.tileMethod
    if tileMethod ~= "grass" and tileMethod ~= "surf" and tileMethod ~= "fish" then
      Errors.raise(
        "ENCOUNTER_INVALID_INPUT",
        "encounter safari tile method " .. tostring(tileMethod) .. " is unknown",
        { tileMethod = tileMethod }
      )
    end
  end
  local leadAbility = modifiers.leadAbility
  if leadAbility ~= nil and LEAD_ABILITIES[leadAbility] ~= true then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter lead ability " .. tostring(leadAbility) .. " is unknown", {
      leadAbility = leadAbility,
    })
  end
  -- The flute behind the rate stage: black halves, white boosts by half.
  -- Sweet-scented scripted checks never stage one; production facts stay
  -- absent until the flute item use owns them.
  if modifiers.flute ~= nil and modifiers.flute ~= "black" and modifiers.flute ~= "white" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter flute " .. tostring(modifiers.flute) .. " is unknown", {
      flute = modifiers.flute,
    })
  end
  -- Whether a follower walks behind the player for the fishing bite bonus.
  if modifiers.followActive ~= nil and modifiers.followActive ~= false and modifiers.followActive ~= true then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter follower state must be a boolean", {})
  end
  -- The lead gender behind cute-charm coercion. Only charming attempts
  -- read it; every other attempt leaves it absent.
  if modifiers.leadGender ~= nil and modifiers.leadGender ~= "male" and modifiers.leadGender ~= "female" then
    Errors.raise(
      "ENCOUNTER_INVALID_INPUT",
      "encounter lead gender " .. tostring(modifiers.leadGender) .. " is unknown",
      {
        leadGender = modifiers.leadGender,
      }
    )
  end
  -- The Alph facts behind gated maps and Unown form choice: puzzle flags
  -- in source order and the caught-form set keyed by native form id.
  local alph = modifiers.alph
  if alph ~= nil then
    if type(alph) ~= "table" then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter Alph facts must be a record", {})
    end
    assert(type(alph) == "table", "Alph checks read the Alph record")
    for _, key in ipairs({ "gated", "sinjoh" }) do
      if alph[key] ~= nil and alph[key] ~= true and alph[key] ~= false then
        Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter Alph " .. key .. " state must be a boolean", {})
      end
    end
    if type(alph.flags) ~= "table" then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter Alph facts require the puzzle flags", {})
    end
    assert(type(alph.flags) == "table", "Alph checks read the puzzle flags")
    for index = 1, 4 do
      if alph.flags[index] ~= true and alph.flags[index] ~= false then
        Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter Alph puzzle flags must be booleans", {})
      end
    end
    if type(alph.caught) ~= "table" then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter Alph facts require the caught forms", {})
    end
    assert(type(alph.caught) == "table", "Alph checks read the caught forms")
    for form, caught in pairs(alph.caught) do
      if type(form) ~= "number" or form % 1 ~= 0 or form < 0 or form > 27 or (caught ~= true and caught ~= false) then
        Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter Alph caught forms key native ids to booleans", {})
      end
    end
  end
end

-- Whether the native generation suppression refuses this slot: an
-- Unown slot never generates until a puzzle is solved, on every
-- generation path (encounter_check.c:918). Maps carrying no Alph
-- facts keep the generated species untouched.
---@param species string
---@param modifiers table<string, unknown>
---@return boolean
local function alphSuppressesSlot(species, modifiers)
  if species ~= "UNOWN" or type(modifiers.alph) ~= "table" then
    return false
  end
  local alph = modifiers.alph --[[@as table<string, unknown>]]
  return not AlphRules.hasAnyPuzzleFlag(alph.flags --[[@as table<integer, boolean>]])
end

-- Assigns the chosen Unown form after generation, matching the native
-- order in addGeneratedMonToBattleSetupParty: held item first, form second.
-- Maps without Alph facts keep the generated form untouched and draw nothing.
---@param mon table<string, unknown>
---@param species string
---@param modifiers table<string, unknown>
---@param stream table<string, unknown>
---@return boolean assigned false only when no form is available, which the suppression above already refuses
local function applyAlphForm(mon, species, modifiers, stream)
  if species ~= "UNOWN" or type(modifiers.alph) ~= "table" then
    return true
  end
  local alph = modifiers.alph --[[@as table<string, unknown>]]
  local flags = alph.flags --[[@as table<integer, boolean>]]
  local pool = AlphRules.availableForms(flags, { sinjoh = alph.sinjoh == true })
  local form = AlphRules.chooseForm(
    pool,
    alph.caught --[[@as table<integer, boolean>]],
    modifiers.radio == "unown",
    stream,
    alph.sinjoh == true
  )
  if form == nil then
    return false
  end
  mon.form = form
  return true
end

---@param lead unknown
---@return integer current lead level
function HgssEncounterService:_leadLevel(lead)
  if type(lead) ~= "table" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "lead abilities and repel require the party lead", {})
  end
  assert(type(lead) == "table", "lead checks read the party lead")
  local level = self._levelOf(lead)
  if type(level) ~= "number" or level % 1 ~= 0 or level < 0 or level > 255 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "the party lead current level must be a whole level", {})
  end
  assert(type(level) == "number", "lead checks read the lead current level")
  return level
end

---@param self HgssEncounterService
---@param context table<string, unknown>
local function checkLeadRequirements(self, context)
  local modifiers = context.modifiers
  assert(type(modifiers) == "table", "lead checks read the modifier record")
  -- Establishing repel without a lead is rejected, but an already-counting
  -- repel outlives a missing lead: without a lead level nothing can be
  -- blocked, so the attempt simply proceeds.
  if modifiers.repel == true and modifiers.repelSteps == nil then
    self:_leadLevel(context.lead)
  end
  if modifiers.leadAbility ~= nil then
    self:_leadLevel(context.lead)
    if modifiers.leadAbility == "synchronize" then
      local leadNature = modifiers.leadNature
      if type(leadNature) ~= "number" or leadNature % 1 ~= 0 or leadNature < 0 or leadNature > Stats.MAX_NATURE then
        Errors.raise(
          "ENCOUNTER_INVALID_INPUT",
          "synchronize coercion requires a lead nature in 0.." .. Stats.MAX_NATURE,
          {}
        )
      end
    elseif modifiers.leadAbility == "cute_charm" then
      local leadGender = modifiers.leadGender
      if leadGender ~= "male" and leadGender ~= "female" then
        Errors.raise("ENCOUNTER_INVALID_INPUT", "cute charm coercion requires a lead gender", {
          leadGender = leadGender,
        })
      end
    end
  end
end

---@param method string
---@return boolean
local function isTableMethod(method)
  return method == "grass" or method == "surf" or method == "fish" or method == "rock_smash"
end

---@param self HgssEncounterService
---@param context table<string, unknown>
---@return { steps: integer, repelSteps: integer }
function HgssEncounterService:_advanceCounters(context)
  local modifiers = context.modifiers
  assert(type(modifiers) == "table", "counters read the modifier record")
  -- The field owns the repel counter and decrements it once per committed
  -- step; the service only advances its own step counter here and echoes
  -- the field-supplied repel value back.
  local repelOut = modifiers.repelSteps or 0
  if CHECKING_MOVEMENTS[context.movement] == true then
    self._steps = self._steps + 1
  end
  return { steps = self._steps, repelSteps = repelOut }
end

-- Tracks one facing observation for the reverse-turn boost: a step that
-- reverses direction (north against south, east against west) counts one
-- turn step, saturating like the native counter, and every observation
-- becomes the next comparison. Absent facings skip the update.
---@param facing string?
function HgssEncounterService:_updateTurnTracker(facing)
  if facing == nil then
    return
  end
  assert(type(facing) == "string", "the turn tracker reads the step facing")
  local last = self._lastFacing
  if
    (facing == "north" and last == "south")
    or (facing == "south" and last == "north")
    or (facing == "west" and last == "east")
    or (facing == "east" and last == "west")
  then
    if self._reverseTurnSteps < 0xFFFF then
      self._reverseTurnSteps = self._reverseTurnSteps + 1
    end
  end
  self._lastFacing = facing
end

---@param self HgssEncounterService
---@param context table<string, unknown>
---@param attemptId integer
---@return table<string, unknown>
function HgssEncounterService:_wildOptions(context, attemptId)
  assert(attemptId ~= nil, "wild options carry the attempt identity")
  local met = context.met
  if type(met) == "table" then
    local terrain = WILD_TERRAIN
    if met.terrain ~= nil then
      terrain = met.terrain
    end
    local date = assert(met.date, "validated met context carries its date")
    assert(type(date) == "table", "validated met context carries its date record")
    return {
      profile = context.playerProfile,
      ball = WILD_BALL,
      location = met.location,
      terrain = terrain,
      date = { year = date.year, month = date.month, day = date.day },
    }
  end
  return {
    profile = context.playerProfile,
    ball = WILD_BALL,
    location = context.mapId,
    terrain = WILD_TERRAIN,
    date = copyValue(WILD_DATE),
  }
end

---@param self HgssEncounterService
---@param context table<string, unknown>
---@param attemptId integer
---@param mon table<string, unknown>
---@param reason string
---@return table<string, unknown>
function HgssEncounterService:_prepare(mon, context, attemptId, reason)
  local modifiers = context.modifiers
  assert(type(modifiers) == "table", "preparation reads the modifier record")
  local environment = context.environment
  assert(type(environment) == "table", "preparation reads the environment record")
  local encounter = {
    id = attemptId,
    mons = { { mon = mon, source = nil } },
    ruleset = HgssEncounterService.RULESET,
    format = HgssEncounterService.FORMAT,
    environment = copyValue(environment),
    provenance = { method = context.method, mapId = context.mapId, attemptId = attemptId },
  }
  self._pending = encounter
  self._pendingAttemptId = attemptId
  return {
    kind = "prepared",
    attemptId = attemptId,
    stateRevision = self._revision,
    stateDelta = self:_advanceCounters(context),
    encounter = encounter,
    reason = reason,
  }
end

---@param self HgssEncounterService
---@param context table<string, unknown>
---@param attemptId integer
---@param reason string
---@return table<string, unknown>
function HgssEncounterService:_miss(context, attemptId, reason)
  return {
    kind = "none",
    attemptId = attemptId,
    stateRevision = self._revision,
    stateDelta = self:_advanceCounters(context),
    reason = reason,
  }
end

-- Carries the generation-relevant lead facts (synchronize nature,
-- cute-charm gender, compound-eyes held odds) onto one wild options
-- record. Every other lead ability stages nothing at generation, and
-- an egg lead arrives with none, matching the native state init.
---@param options table<string, unknown>
---@param modifiers table<string, unknown>
local function applyLeadGenerationOptions(options, modifiers)
  local leadAbility = modifiers.leadAbility
  if leadAbility == "synchronize" then
    options.leadAbility = "synchronize"
    options.leadNature = modifiers.leadNature
  elseif leadAbility == "compoundeyes" then
    options.leadAbility = "compoundeyes"
  elseif leadAbility == "cute_charm" then
    options.leadAbility = "cute_charm"
    options.leadGender = modifiers.leadGender
  end
end

---@param self HgssEncounterService
---@param context table<string, unknown>
---@param stream table<string, unknown>
---@param attemptId integer
---@return table<string, unknown>
function HgssEncounterService:_attemptStatic(context, stream, attemptId)
  local modifiers = context.modifiers
  assert(type(modifiers) == "table", "static attempts read the modifier record")
  local scripted = modifiers.static
  if type(scripted) ~= "table" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "scripted encounters require a static record", {})
  end
  assert(type(scripted) == "table", "static attempts read the static record")
  local options = self:_wildOptions(context, attemptId)
  applyLeadGenerationOptions(options, modifiers)
  local mon = self._factory:createStatic(scripted.species, scripted.level, stream, options)
  local encounter = {
    id = attemptId,
    mons = { { mon = mon, source = nil } },
    ruleset = HgssEncounterService.RULESET,
    format = HgssEncounterService.FORMAT,
    environment = copyValue(context.environment),
    provenance = { method = context.method, mapId = context.mapId, attemptId = attemptId },
  }
  self._pending = encounter
  self._pendingAttemptId = attemptId
  local modifiersOut = context.modifiers
  assert(type(modifiersOut) == "table", "static attempts echo their counters")
  return {
    kind = "prepared",
    attemptId = attemptId,
    stateRevision = self._revision,
    stateDelta = { steps = self._steps, repelSteps = modifiersOut.repelSteps or 0 },
    encounter = encounter,
    reason = "static",
  }
end

---@param self HgssEncounterService
---@param context table<string, unknown>
---@param stream table<string, unknown>
---@param attemptId integer
---@return table<string, unknown>
function HgssEncounterService:_attemptRoamer(context, stream, attemptId)
  if self._roamers == nil then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "roamer encounters require roamer state", {})
  end
  assert(self._roamers ~= nil, "roamer attempts borrow the stored identity")
  local modifiers = context.modifiers
  assert(type(modifiers) == "table", "roamer attempts read the modifier record")
  if type(modifiers.roamerKey) ~= "string" or modifiers.roamerKey == "" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "roamer encounters require a roamer key", {})
  end
  local tileMethod = modifiers.tileMethod
  if tileMethod ~= "grass" and tileMethod ~= "surf" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "roamer encounters require a land or water tile method", {
      tileMethod = tileMethod,
    })
  end
  assert(tileMethod == "grass" or tileMethod == "surf", "roamer attempts stage their tile rate")
  -- The stored identity is borrowed before the rolls: borrowing draws
  -- nothing and selects nothing, so rejected roamer facts still consume
  -- no draws. Natively the roamer gate sits after the rolls, but its
  -- draws vanish with the explicit key, leaving the staged order
  -- (movement, opportunity, borrow) unobservable past the rolls.
  local record = self._roamers:prepareEncounter(modifiers.roamerKey)
  assert(type(record) == "table", "roamer attempts borrow the stored record")
  local missReason = self:_stageTileOpportunity(context, stream, tileMethod)
  if missReason ~= nil then
    return self:_miss(context, attemptId, missReason)
  end
  -- Deterrence never applies to roamers, and Sweet Scent never arms
  -- repel on the scripted path: only an armed repel against a lower
  -- roamer suppresses, with no suppression draw. The repel level is the
  -- first alive mon, falling back to the lead when no split is supplied.
  if modifiers.sweetScent ~= true then
    local repelSteps = modifiers.repelSteps
    if modifiers.repel == true and (repelSteps == nil or repelSteps > 0) then
      local mon = record.mon
      local met = type(mon) == "table" and mon.met or nil
      local roamerLevel = type(met) == "table" and met.level or nil
      if type(roamerLevel) ~= "number" or roamerLevel % 1 ~= 0 then
        Errors.raise("ENCOUNTER_INVALID_INPUT", "the borrowed roamer carries no level", {
          roamer = modifiers.roamerKey,
        })
      end
      assert(type(roamerLevel) == "number", "roamer repel reads the stored level")
      local repelLead = context.firstAlive or context.lead
      if repelLead ~= nil and roamerLevel < self:_leadLevel(repelLead) then
        return self:_miss(context, attemptId, "repel")
      end
    end
  end
  return self:_prepare(copyValue(record.mon), context, attemptId, "roamer")
end

-- Stages one tile opportunity for a step or field-move table attempt: the
-- tile lookup and its rate, then the native pair of opportunity rolls
-- (the movement roll for rated step checks on land and water, then the
-- table rate). An empty tile rate misses before any draw or tracker
-- update; Sweet Scent skips the whole roll stage, matching the native
-- scripted check that draws encounters without rolling. Returns the miss
-- reason, or nil plus the selected ordered slots once the opportunity
-- passes.
---@param self HgssEncounterService
---@param context table<string, unknown>
---@param stream table<string, unknown>
---@param tileMethod string land or water method staging the rolls
---@return string? miss reason, nil when the tile opportunity passes
---@return table<string, unknown>? selected ordered slots on a pass
function HgssEncounterService:_stageTileOpportunity(context, stream, tileMethod)
  local modifiers = context.modifiers
  assert(type(modifiers) == "table", "tile attempts read the modifier record")
  local method = context.method
  assert(type(method) == "string", "tile attempts name the attempt method")
  local missReason = tileMethod == "fish" and "no_bite" or "no_opportunity"
  local radioEffect = modifiers.radio or "none"
  assert(type(radioEffect) == "string", "tile attempts read the music effect")
  assert(type(stream) == "table" and type(stream.nextU16) == "function", "tile attempts consult the labeled stream")
  local resolved = self._catalog:tableFor(context.mapId, {
    timeOfDay = context.timeOfDay,
    swarm = modifiers.swarm == true,
    radio = catalogRadioForEffect(radioEffect),
    game = self._game,
    rod = modifiers.rod,
  })
  local selected = EncounterSelection.selectTable(resolved, tileMethod, {
    timeOfDay = context.timeOfDay,
    rod = modifiers.rod,
  })
  if selected.rate == 0 then
    return missReason, nil
  end
  -- Sweet Scent always draws an encounter on a table with a rate. The
  -- scripted path never stages a rate: it reads the tile rate raw.
  if modifiers.sweetScent == true then
    return nil, selected.slots
  end
  -- Ability, flute, held-item, and fishing-friendship adjustments apply
  -- in native order; egg leads arrive with no ability, so the ability
  -- stage needs no egg gate of its own. Only land and water stage the
  -- flute and held item: fishing and rock smash stage the ability alone,
  -- matching the native paths. The roll site caps the result.
  local environment = context.environment
  assert(type(environment) == "table", "tile attempts read the environment record")
  local lead = context.lead
  local repelSource = context.firstAlive or lead
  local heldItem = nil
  if type(lead) == "table" then
    heldItem = lead.heldItem
  end
  local friendship = nil
  if type(repelSource) == "table" then
    friendship = repelSource.friendship
  end
  local isFishing = tileMethod == "fish"
  local stagesFluteAndHeld = tileMethod == "grass" or tileMethod == "surf"
  local rate = math.min(
    HgssEncounterRate.tableRate({
      baseRate = selected.rate,
      isFishing = isFishing,
      leadAbility = modifiers.leadAbility,
      weather = environment.weather,
      flute = stagesFluteAndHeld and modifiers.flute or nil,
      heldItem = stagesFluteAndHeld and heldItem or nil,
      friendship = friendship,
      followActive = modifiers.followActive == true,
      isEgg = type(lead) == "table" and lead.isEgg == true,
    }),
    HgssEncounterRate.MAX_RATE
  )
  local draw = stream.nextU16
  local cause = { kind = "encounter", method = method }
  local movement = context.movement
  assert(type(movement) == "string", "tile attempts read the attempt movement")
  -- Step attempts on land and water take the native movement roll before
  -- the table rate: the avatar pace, the very-tall-grass bonus, the
  -- reverse-turn boost, and the live music stage the first of the two
  -- opportunity rolls. Field-move attempts and the other table methods
  -- consult only their own single roll below.
  if movement == "step" and (tileMethod == "grass" or tileMethod == "surf") then
    self:_updateTurnTracker(modifiers.facing)
    local movementRate = HgssEncounterRate.movementRate({
      locomotion = modifiers.locomotion or "walk",
      veryTallGrass = modifiers.veryTallGrass == true,
      reverseTurnSteps = self._reverseTurnSteps,
      radio = rateMusicForEffect(radioEffect),
    })
    if not EncounterSelection.trigger(movementRate, draw(stream, "movement", cause) % 100) then
      return missReason, nil
    end
  end
  if not EncounterSelection.trigger(rate, draw(stream, "opportunity", cause) % 100) then
    return missReason, nil
  end
  return nil, selected.slots
end

-- Resolves a magnet-pull/static coerced slot, or nil when the attempt
-- rolls normally. A matching lead draws the native 50% gate first: a
-- failed gate and an empty or total type match both fall through to the
-- normal slot roll (the gate draw stays consumed), while a passed gate
-- with a narrowing match draws the uniform pick over the ordered
-- matching indices. Without a type provider the gate cannot evaluate
-- and the attempt rolls normally with no coercion draws.
---@param slots table<string, unknown>[] ordered slots
---@param leadAbility string?
---@param stream table<string, unknown>
---@param cause table<string, unknown>
---@return integer? 1-based coerced slot index, or nil for a normal roll
function HgssEncounterService:_coercedSlot(slots, leadAbility, stream, cause)
  local target = nil
  if leadAbility == "magnet_pull" then
    target = "steel"
  elseif leadAbility == "static" then
    target = "electric"
  end
  if target == nil or self._typeOf == nil then
    return nil
  end
  assert(type(stream.nextU16) == "function", "coercion consults the labeled stream")
  local draw = stream.nextU16
  if draw(stream, "slot_coerce", cause) % 2 ~= 0 then
    return nil
  end
  local matches = EncounterSelection.matchingTypeSlots(slots, target, self._typeOf)
  if matches == nil then
    return nil
  end
  return matches[draw(stream, "slot_coerce_pick", cause) % #matches + 1]
end

---@param self HgssEncounterService
---@param context table<string, unknown>
---@param stream table<string, unknown>
---@param attemptId integer
---@return table<string, unknown>
function HgssEncounterService:_attemptTable(context, stream, attemptId)
  local modifiers = context.modifiers
  assert(type(modifiers) == "table", "table attempts read the modifier record")
  local method = context.method
  assert(type(method) == "string", "table attempts read the encounter method")
  -- The Alph gate stands before any encounter draw: on a gated map with no
  -- solved puzzle, step checks and Honey generate nothing (the native
  -- CanGenerateStepEncounter refusal the Honey task consults). The
  -- Sweet Scent move never pre-gates: it rolls, then the Unown
  -- suppression below refuses the slot. Other methods never gate.
  local alph = modifiers.alph
  if
    type(alph) == "table"
    and alph.gated == true
    and (method == "grass" or method == "surf")
    and (context.movement == "step" or modifiers.honey == true)
  then
    local facts = alph --[[@as table<string, unknown>]]
    if
      not AlphRules.hasAnyPuzzleFlag(facts.flags --[[@as table<integer, boolean>]])
    then
      return self:_miss(context, attemptId, "alph_gate")
    end
  end
  local missReason, slots = self:_stageTileOpportunity(context, stream, method)
  if missReason ~= nil then
    return self:_miss(context, attemptId, missReason)
  end
  assert(type(slots) == "table", "table attempts read their selected slots")
  assert(type(stream.nextU16) == "function", "table attempts consult the labeled stream")
  local draw = stream.nextU16
  local cause = { kind = "encounter", method = method }
  -- The source roamer gate sits after the tile rolls: a standing roamer
  -- replaces the ordinary table encounter with its borrowed identity.
  -- A repel-suppressed chosen roamer ends the attempt with no ordinary
  -- fallback; Sweet Scent skips the repel check like the native scripted
  -- check. Step and forced-scent paths share this gate; other movements
  -- and methods never consult roamers.
  local roamerMapId = modifiers.roamerMapId
  local movement = context.movement
  if
    type(roamerMapId) == "number"
    and roamerMapId % 1 == 0
    and self._roamers ~= nil
    and (method == "grass" or method == "surf")
    and (movement == "step" or modifiers.sweetScent == true)
  then
    assert(roamerMapId % 1 == 0, "roamer attempts read the integer map identity")
    local roamerKey = self._roamers:opportunityKey(roamerMapId --[[@as integer]], stream, cause)
    if roamerKey ~= nil then
      local record = self._roamers:prepareEncounter(roamerKey)
      assert(type(record) == "table", "roamer attempts borrow the stored record")
      if modifiers.sweetScent ~= true then
        local repelSteps = modifiers.repelSteps
        if modifiers.repel == true and (repelSteps == nil or repelSteps > 0) then
          local mon = record.mon
          local met = type(mon) == "table" and mon.met or nil
          local roamerLevel = type(met) == "table" and met.level or nil
          if type(roamerLevel) ~= "number" or roamerLevel % 1 ~= 0 then
            Errors.raise("ENCOUNTER_INVALID_INPUT", "the borrowed roamer carries no level", {
              roamer = roamerKey,
            })
          end
          assert(type(roamerLevel) == "number", "roamer repel reads the stored level")
          local repelLead = context.firstAlive or context.lead
          if repelLead ~= nil and roamerLevel < self:_leadLevel(repelLead) then
            return self:_miss(context, attemptId, "repel")
          end
        end
      end
      local prepared = self:_prepare(copyValue(record.mon), context, attemptId, "roamer")
      prepared.roamerKey = roamerKey
      prepared.encounter.roamerKey = roamerKey
      return prepared
    end
  end
  local leadAbility = modifiers.leadAbility
  -- Magnet pull and static coerce the slot before the normal roll, on
  -- every table path including sweet scent; a refused gate or a
  -- non-narrowing match falls through to the roll below.
  local slotIndex = self:_coercedSlot(slots, leadAbility, stream, cause)
  if slotIndex == nil then
    slotIndex = EncounterSelection.selectSlot(slots, draw(stream, "slot", cause) % 100)
  end
  local slot = slots[slotIndex]
  assert(type(slot) == "table", "slot selection resolves its ordered slot")
  -- Hustle, vital spirit, and pressure influence the level: on land
  -- they reselect the highest-level same-species slot half the time,
  -- while windowed methods roll the level first and pin the maximum on
  -- a failed check.
  local hustle = (leadAbility == "hustle" or leadAbility == "vital_spirit" or leadAbility == "pressure")
    and context.lead ~= nil
  -- Land tables carry a single fixed level per slot, read with no roll;
  -- the other methods roll inside the selected slot's window, pinned to
  -- the maximum when the slot-level check fails it.
  local level
  if method == "grass" then
    if hustle and draw(stream, "slot_level", cause) % 2 ~= 0 then
      slotIndex = EncounterSelection.highestSameSpeciesSlot(slots, slotIndex)
      slot = slots[slotIndex]
      assert(type(slot) == "table", "slot reselection resolves its ordered slot")
    end
    level = EncounterSelection.selectLandLevel(slot)
  else
    local windowRoll = draw(stream, "level", cause)
    if hustle and draw(stream, "slot_level", cause) % 2 ~= 0 then
      -- The pinned maximum reads like a fixed land level: no second roll.
      level = EncounterSelection.selectLandLevel(slot)
    else
      level = EncounterSelection.selectLevel(slot, windowRoll)
    end
  end
  -- The Unown slot suppression stands before deterrence and repel:
  -- off the gated step path it is the only Alph refusal, and it draws
  -- nothing.
  if
    alphSuppressesSlot(slot.species --[[@as string]], modifiers)
  then
    return self:_miss(context, attemptId, "alph_unown_suppressed")
  end
  -- Sweet Scent ignores both deterrence and repel: the native scripted
  -- check never arms either suppression flag. Repel arms only on the
  -- step path: fishing, rock smash, and field moves never arm it, so
  -- their facts read inert. The repel level is the first alive mon,
  -- falling back to the lead when no split is supplied.
  if modifiers.sweetScent ~= true then
    if (leadAbility == "intimidate" or leadAbility == "keen_eye") and context.lead ~= nil then
      local leadLevel = self:_leadLevel(context.lead)
      if leadLevel > 5 and level <= leadLevel - 5 then
        if draw(stream, "suppress", cause) % 2 == 0 then
          return self:_miss(context, attemptId, "suppressed")
        end
      end
    end
    assert(type(movement) == "string", "table attempts read the attempt movement")
    if movement == "step" and (method == "grass" or method == "surf") then
      local repelSteps = modifiers.repelSteps
      if modifiers.repel == true and (repelSteps == nil or repelSteps > 0) then
        local repelLead = context.firstAlive or context.lead
        if repelLead ~= nil and level < self:_leadLevel(repelLead) then
          return self:_miss(context, attemptId, "repel")
        end
      end
    end
  end
  local options = self:_wildOptions(context, attemptId)
  applyLeadGenerationOptions(options, modifiers)
  local mon = self._factory:create(slot.species, level, stream, options)
  if
    not applyAlphForm(mon, slot.species --[[@as string]], modifiers, stream)
  then
    return self:_miss(context, attemptId, "alph_unown_suppressed")
  end
  return self:_prepare(mon, context, attemptId, "triggered")
end

-- Surf attempts inside a live hunt draw the map's regular surf slots
-- under the contest battle setup: the native step check selects the
-- contest setup from the flag alone, then branches on encounter type,
-- and only the land branch generates from contest slots. Generation
-- therefore follows the ordinary surf path (coerced slot, windowed
-- level, no perfect-individual retry) while preparation keeps the
-- contest method so battle admission stays contest-scoped.
---@param self HgssEncounterService
---@param context table<string, unknown>
---@param stream table<string, unknown>
---@param attemptId integer
---@param slots table<string, unknown>[] staged surf slots
---@return table<string, unknown>
function HgssEncounterService:_attemptBugContestSurf(context, stream, attemptId, slots)
  local modifiers = context.modifiers
  assert(type(modifiers) == "table", "contest surf attempts read the modifier record")
  assert(type(stream.nextU16) == "function", "contest surf attempts consult the labeled stream")
  local draw = stream.nextU16
  local cause = { kind = "encounter", method = "bug_contest" }
  local leadAbility = modifiers.leadAbility
  if context.lead ~= nil and context.lead.isEgg == true then
    leadAbility = nil
  end
  local slotIndex = self:_coercedSlot(slots, leadAbility, stream, cause)
  if slotIndex == nil then
    slotIndex = EncounterSelection.selectSlot(slots, draw(stream, "slot", cause) % 100)
  end
  local slot = slots[slotIndex]
  assert(type(slot) == "table", "contest surf slot selection resolves its ordered slot")
  local hustle = (leadAbility == "hustle" or leadAbility == "vital_spirit" or leadAbility == "pressure")
    and context.lead ~= nil
  local level
  local windowRoll = draw(stream, "level", cause)
  if hustle and draw(stream, "slot_level", cause) % 2 ~= 0 then
    level = EncounterSelection.selectLandLevel(slot)
  else
    level = EncounterSelection.selectLevel(slot, windowRoll)
  end
  if
    alphSuppressesSlot(slot.species --[[@as string]], modifiers)
  then
    return self:_miss(context, attemptId, "alph_unown_suppressed")
  end
  if modifiers.sweetScent ~= true and context.movement == "step" then
    local repelSteps = modifiers.repelSteps
    if modifiers.repel == true and (repelSteps == nil or repelSteps > 0) then
      local repelLead = context.firstAlive or context.lead
      if repelLead ~= nil and level < self:_leadLevel(repelLead) then
        return self:_miss(context, attemptId, "repel")
      end
    end
  end
  local options = self:_wildOptions(context, attemptId)
  if leadAbility == "synchronize" then
    options.leadAbility = "synchronize"
    options.leadNature = modifiers.leadNature
  elseif leadAbility == "compoundeyes" then
    options.leadAbility = "compoundeyes"
  elseif leadAbility == "cute_charm" then
    options.leadAbility = "cute_charm"
    options.leadGender = modifiers.leadGender
  end
  local mon = self._factory:create(slot.species, level, stream, options)
  if
    not applyAlphForm(mon, slot.species --[[@as string]], modifiers, stream)
  then
    return self:_miss(context, attemptId, "alph_unown_suppressed")
  end
  return self:_prepare(mon, context, attemptId, "triggered")
end

-- Contest attempts draw from the active session's ten source slots: a
-- step attempt first stages the standing land tile's opportunity rolls,
-- then the slot roll walks the descending native cutoffs to the first
-- slot whose cutoff is at or below the roll, then the level roll
-- resolves inside that slot's window. Generation keeps the bounded
-- perfect-individual candidate retry. Repel suppression reads the
-- rolled level with no further draw, exactly like the native contest
-- generation. A forced Sweet Scent attempt stages only the raw tile
-- rate: a zero rate generates nothing and otherwise draws with no roll.
---@param self HgssEncounterService
---@param context table<string, unknown>
---@param stream table<string, unknown>
---@param attemptId integer
---@return table<string, unknown>
function HgssEncounterService:_attemptBugContest(context, stream, attemptId)
  local modifiers = context.modifiers
  assert(type(modifiers) == "table", "contest attempts read the modifier record")
  local contest = modifiers.bugContest
  if type(contest) ~= "table" or type(contest.slots) ~= "table" then
    Errors.raise("ENCOUNTER_MISSING_TABLE", "encounter method bug_contest has no provider slots", {
      method = "bug_contest",
    })
  end
  assert(type(contest) == "table", "contest attempts read their session slots")
  local slots = contest.slots
  if #slots ~= 10 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "contest encounters carry exactly ten source slots", {
      slots = #slots,
    })
  end
  local tileMethod = contest.tileMethod == "surf" and "surf" or "grass"
  if contest.tileMethod ~= nil and contest.tileMethod ~= "grass" and contest.tileMethod ~= "surf" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "contest attempts name a land or surf tile method", {
      tileMethod = contest.tileMethod,
    })
  end
  local stagedSlots = nil
  if context.movement == "step" or (context.movement == "field_move" and modifiers.sweetScent == true) then
    local missReason, selected = self:_stageTileOpportunity(context, stream, tileMethod)
    if missReason ~= nil then
      return self:_miss(context, attemptId, missReason)
    end
    stagedSlots = selected
  end
  if tileMethod == "surf" then
    assert(type(stagedSlots) == "table", "contest surf attempts read their staged surf slots")
    return self:_attemptBugContestSurf(context, stream, attemptId, stagedSlots)
  end
  -- The whole descending cutoff sequence validates before any draw:
  -- every slot carries a species and a level window, cutoffs never
  -- rise, and the closing slot sits at zero so every roll resolves.
  local previousCutoff = 100
  for index, slot in ipairs(slots) do
    if type(slot) ~= "table" then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "contest encounter slots must be records", {})
    end
    assert(type(slot) == "table", "contest slot selection reads its slots")
    local threshold = slot.rate
    local slotMin = slot.lvlmin
    local slotMax = slot.lvlmax
    if
      type(slot.species) ~= "string"
      or slot.species == ""
      or type(threshold) ~= "number"
      or threshold % 1 ~= 0
      or threshold < 0
      or threshold > previousCutoff
      or type(slotMin) ~= "number"
      or slotMin % 1 ~= 0
      or type(slotMax) ~= "number"
      or slotMax % 1 ~= 0
      or slotMin < 0
      or slotMax < 1
      or slotMax < slotMin
      or slotMax > 255
    then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "contest encounter slot carries invalid facts", { slot = index })
    end
    assert(type(threshold) == "number")
    previousCutoff = threshold --[[@as integer]]
  end
  local closing = slots[#slots]
  assert(type(closing) == "table", "contest slot selection reads its slots")
  local closingCutoff = closing.rate
  if closingCutoff ~= 0 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "contest encounter cutoffs descend to zero", {})
  end
  assert(type(stream.nextU16) == "function", "contest attempts consult the labeled stream")
  local draw = stream.nextU16
  local cause = { kind = "encounter", method = "bug_contest" }
  local roll = draw(stream, "slot", cause) % 100
  local chosen = nil
  for _, slot in ipairs(slots) do
    assert(type(slot) == "table", "contest slot selection reads its slots")
    local threshold = slot.rate
    assert(type(threshold) == "number", "contest slot selection reads its cutoffs")
    if roll >= threshold then
      chosen = slot
      break
    end
  end
  assert(type(chosen) == "table", "contest slot selection resolves its slot")
  local minLevel = chosen.lvlmin
  local maxLevel = chosen.lvlmax
  if
    type(minLevel) ~= "number"
    or minLevel % 1 ~= 0
    or type(maxLevel) ~= "number"
    or maxLevel % 1 ~= 0
    or minLevel < 0
    or maxLevel < 1
    or maxLevel < minLevel
    or maxLevel > 255
  then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "contest encounter slot carries an invalid level window", {})
  end
  assert(type(minLevel) == "number" and type(maxLevel) == "number")
  local level =
    EncounterSelection.selectLevel({ minLevel = minLevel, maxLevel = maxLevel }, draw(stream, "level", cause))
  if modifiers.sweetScent ~= true then
    local repelSteps = modifiers.repelSteps
    if modifiers.repel == true and (repelSteps == nil or repelSteps > 0) then
      local repelLead = context.firstAlive or context.lead
      if repelLead ~= nil and level < self:_leadLevel(repelLead) then
        return self:_miss(context, attemptId, "repel")
      end
    end
  end
  local options = self:_wildOptions(context, attemptId)
  -- Egg leads carry no ability in the native generation state, so a
  -- stated lead ability on an egg lead draws no ability stage here
  -- either, mirroring the safari contract for direct callers.
  local leadAbility = modifiers.leadAbility
  if context.lead ~= nil and context.lead.isEgg == true then
    leadAbility = nil
  end
  if leadAbility == "synchronize" then
    options.leadAbility = "synchronize"
    options.leadNature = modifiers.leadNature
  elseif leadAbility == "compoundeyes" then
    options.leadAbility = "compoundeyes"
  elseif leadAbility == "cute_charm" then
    options.leadAbility = "cute_charm"
    options.leadGender = modifiers.leadGender
  end
  -- Native contest generation asks for the bounded perfect-individual
  -- candidate retry just like safari generation does.
  options.forceOnePerfectIV = true
  local mon = self._factory:create(chosen.species, level, stream, options)
  return self:_prepare(mon, context, attemptId, "triggered")
end

-- Safari attempts draw from the active visit's ten fixed-level slots: a
-- step or fishing attempt first stages the tile opportunity, then magnet
-- pull or static may coerce the slot ahead of the uniform slot roll, and
-- the slot level reads fixed with no level roll. Deterrence and repel
-- suppression read that fixed level before generation, exactly like the
-- native safari generation.
---@param self HgssEncounterService
---@param context table<string, unknown>
---@param stream table<string, unknown>
---@param attemptId integer
---@return table<string, unknown>
function HgssEncounterService:_attemptSafari(context, stream, attemptId)
  local modifiers = context.modifiers
  assert(type(modifiers) == "table", "safari attempts read the modifier record")
  local safari = modifiers.safari
  if type(safari) ~= "table" or type(safari.slots) ~= "table" then
    Errors.raise("ENCOUNTER_MISSING_TABLE", "encounter method safari has no provider slots", {
      method = "safari",
    })
  end
  assert(type(safari) == "table", "safari attempts read their visit slots")
  local slots = safari.slots
  if #slots ~= 10 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "safari encounters carry exactly ten source slots", {
      slots = #slots,
    })
  end
  for _, slot in ipairs(slots) do
    if type(slot) ~= "table" then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "safari encounter slots must be records", {})
    end
    assert(type(slot) == "table")
    local minLevel = slot.minLevel
    if minLevel == nil then
      minLevel = slot.level
    end
    if minLevel == nil then
      minLevel = slot.lvlmin
    end
    local maxLevel = slot.maxLevel
    if maxLevel == nil then
      maxLevel = slot.level
    end
    if maxLevel == nil then
      maxLevel = slot.lvlmax
    end
    if
      type(slot.species) ~= "string"
      or slot.species == ""
      or type(minLevel) ~= "number"
      or minLevel % 1 ~= 0
      or minLevel < 0
      or minLevel > 255
      or minLevel ~= maxLevel
    then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "safari encounter slots carry one fixed level", {})
    end
  end
  -- Tile opportunity stages by encounter type, not by what caused
  -- the encounter: a walked step rolls movement and rate, a cast
  -- rolls its bite, and a forced Sweet Scent check reads only the
  -- raw tile rate before generating (the native scripted check
  -- refuses a zero rate and otherwise draws with no roll stage).
  local stagedMethod = nil
  if context.movement == "step" then
    stagedMethod = safari.tileMethod == "surf" and "surf" or "grass"
  elseif context.movement == "fish" then
    stagedMethod = "fish"
  elseif context.movement == "field_move" and modifiers.sweetScent == true then
    stagedMethod = safari.tileMethod == "surf" and "surf" or "grass"
  end
  if stagedMethod ~= nil then
    local missReason = self:_stageTileOpportunity(context, stream, stagedMethod)
    if missReason ~= nil then
      return self:_miss(context, attemptId, missReason)
    end
  end
  assert(type(stream.nextU16) == "function", "safari attempts consult the labeled stream")
  local draw = stream.nextU16
  local cause = { kind = "encounter", method = "safari" }
  -- Egg leads carry no ability in the native generation state, so a
  -- stated lead ability on an egg lead draws no ability stage here
  -- either (the field adapter already strips it; this keeps the
  -- service contract honest for direct callers).
  local leadAbility = modifiers.leadAbility
  if context.lead ~= nil and context.lead.isEgg == true then
    leadAbility = nil
  end
  local slotIndex = self:_coercedSlot(slots, leadAbility, stream, cause)
  if slotIndex == nil then
    slotIndex = draw(stream, "slot", cause) % 10 + 1
  end
  -- Land only -- the grass tile kind, however the encounter was
  -- caused -- the native level effect reseats the chosen slot to
  -- the highest same-species slot on an odd check
  -- (ApplyAbilityEffectToSlotLevel in FieldSystem_GenerateSafariEncounter)
  if
    safari.tileMethod ~= "surf"
    and safari.tileMethod ~= "fish"
    and (leadAbility == "hustle" or leadAbility == "vital_spirit" or leadAbility == "pressure")
    and context.lead ~= nil
  then
    if draw(stream, "slot_level", cause) % 2 ~= 0 then
      local chosen = slots[slotIndex]
      assert(type(chosen) == "table", "safari slot selection resolves its slot")
      local chosenMax = chosen.maxLevel
      if chosenMax == nil then
        chosenMax = chosen.level
      end
      for index, candidate in ipairs(slots) do
        assert(type(candidate) == "table", "safari reseat reads its slot records")
        local candidateMax = candidate.maxLevel
        if candidateMax == nil then
          candidateMax = candidate.level
        end
        if candidate.species == chosen.species and type(candidateMax) == "number" and candidateMax > chosenMax then
          slotIndex = index
          chosenMax = candidateMax
          chosen = candidate
        end
      end
    end
  end
  local slot = slots[slotIndex]
  assert(type(slot) == "table", "safari slot selection resolves its slot")
  local level = slot.level
  if level == nil then
    level = slot.minLevel
  end
  if level == nil then
    level = slot.lvlmin
  end
  assert(type(level) == "number", "safari slots resolve their fixed level")
  if modifiers.sweetScent ~= true then
    if (leadAbility == "intimidate" or leadAbility == "keen_eye") and context.lead ~= nil then
      local leadLevel = self:_leadLevel(context.lead)
      if leadLevel > 5 and level <= leadLevel - 5 then
        if draw(stream, "suppress", cause) % 2 == 0 then
          return self:_miss(context, attemptId, "suppressed")
        end
      end
    end
    -- Only the walked step check arms repel in the native state
    -- init; fishing and field-move attempts are never suppressed.
    if context.movement == "step" then
      local repelSteps = modifiers.repelSteps
      if modifiers.repel == true and (repelSteps == nil or repelSteps > 0) then
        local repelLead = context.firstAlive or context.lead
        if repelLead ~= nil and level < self:_leadLevel(repelLead) then
          return self:_miss(context, attemptId, "repel")
        end
      end
    end
  end
  local options = self:_wildOptions(context, attemptId)
  if leadAbility == "synchronize" then
    options.leadAbility = "synchronize"
    options.leadNature = modifiers.leadNature
  elseif leadAbility == "compoundeyes" then
    options.leadAbility = "compoundeyes"
  elseif leadAbility == "cute_charm" then
    options.leadAbility = "cute_charm"
    options.leadGender = modifiers.leadGender
  end
  -- Native safari generation asks for the bounded perfect-IV
  -- candidate retry on every method (generateWildNonShinyAndAddToParty
  -- with forceOnePerfectIV TRUE).
  options.forceOnePerfectIV = true
  local mon = self._factory:create(slot.species, level, stream, options)
  return self:_prepare(mon, context, attemptId, "triggered")
end

-- Headbutt draws from the struck tree's supplied slots with no opportunity
-- roll: the magnet-pull/static coercion or the slot roll, then the level
-- roll, then deterrence, then the wild identity. Repel never arms off the
-- step path.
---@param self HgssEncounterService
---@param context table<string, unknown>
---@param stream table<string, unknown>
---@param attemptId integer
---@return table<string, unknown>
function HgssEncounterService:_attemptHeadbutt(context, stream, attemptId)
  local modifiers = context.modifiers
  assert(type(modifiers) == "table", "headbutt attempts read the modifier record")
  local headbutt = modifiers.headbutt
  assert(type(headbutt) == "table", "headbutt attempts read their slots")
  local slots = headbutt.slots
  local draw = stream.nextU16
  local cause = { kind = "encounter", method = "headbutt" }
  local leadAbility = modifiers.leadAbility
  local slotIndex = self:_coercedSlot(slots, leadAbility, stream, cause)
  if slotIndex == nil then
    slotIndex = EncounterSelection.selectSlot(slots, draw(stream, "slot", cause) % 100)
  end
  local slot = slots[slotIndex]
  local windowRoll = draw(stream, "level", cause)
  -- Hustle, vital spirit, and pressure pin the rolled level to the
  -- slot maximum half the time, matching the native level roll.
  local level
  if
    (leadAbility == "hustle" or leadAbility == "vital_spirit" or leadAbility == "pressure")
    and context.lead ~= nil
    and draw(stream, "slot_level", cause) % 2 ~= 0
  then
    level = EncounterSelection.selectLandLevel(slot)
  else
    level = EncounterSelection.selectLevel(slot, windowRoll)
  end
  if
    alphSuppressesSlot(slot.species --[[@as string]], modifiers)
  then
    return self:_miss(context, attemptId, "alph_unown_suppressed")
  end
  if (leadAbility == "intimidate" or leadAbility == "keen_eye") and context.lead ~= nil then
    local leadLevel = self:_leadLevel(context.lead)
    if leadLevel > 5 and level <= leadLevel - 5 then
      if draw(stream, "suppress", cause) % 2 == 0 then
        return self:_miss(context, attemptId, "suppressed")
      end
    end
  end
  local options = self:_wildOptions(context, attemptId)
  applyLeadGenerationOptions(options, modifiers)
  local mon = self._factory:create(slot.species, level, stream, options)
  if
    not applyAlphForm(mon, slot.species --[[@as string]], modifiers, stream)
  then
    return self:_miss(context, attemptId, "alph_unown_suppressed")
  end
  return self:_prepare(mon, context, attemptId, "triggered")
end

-- Runs one semantic field attempt. Scripted encounters bypass movement
-- gating; locomotion consults the tables while idle, forced, and scripted
-- movements return without drawing.
---@param context table<string, unknown>
---@param stream table<string, unknown>
---@return table<string, unknown>
function HgssEncounterService:attempt(context, stream)
  local checked = checkContext(context)
  checkModifiers(checked.modifiers)
  local method = checked.method
  local safari = checked.modifiers.safari
  if type(safari) == "table" then
    if checked.movement == "fish" and safari.tileMethod ~= "fish" then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "fishing safari attempts require the fish tile method", {
        tileMethod = safari.tileMethod,
      })
    end
    if checked.movement ~= "fish" and safari.tileMethod == "fish" then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "a non-fishing safari attempt cannot name the fish tile method", {
        tileMethod = safari.tileMethod,
      })
    end
  end
  assert(type(method) == "string", "attempts dispatch on the encounter method")
  local movement = checked.movement
  assert(type(movement) == "string", "attempts dispatch on the movement")
  if type(stream) ~= "table" or type(stream.nextU16) ~= "function" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter attempts require a labeled draw stream", {})
  end
  if method == "static" then
    checkLeadRequirements(self, checked)
    if self._protected then
      Errors.raise("ENCOUNTER_PENDING", "an encounter is already prepared", { attemptId = self._pendingAttemptId })
    end
    local attemptId = self._nextAttemptId
    self._nextAttemptId = attemptId + 1
    self._revision = self._revision + 1
    return self:_attemptStatic(checked, stream, attemptId)
  end
  if CHECKING_MOVEMENTS[movement] ~= true and FIELD_MOVE_MOVEMENTS[movement] ~= true then
    if
      IDLE_MOVEMENTS[movement] ~= true
      and FORCED_MOVEMENTS[movement] ~= true
      and SCRIPTED_MOVEMENTS[movement] ~= true
    then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "unknown encounter movement " .. tostring(movement), {
        movement = movement,
      })
    end
    checkLeadRequirements(self, checked)
    if self._protected then
      Errors.raise("ENCOUNTER_PENDING", "an encounter is already prepared", { attemptId = self._pendingAttemptId })
    end
    local attemptId = self._nextAttemptId
    self._nextAttemptId = attemptId + 1
    self._revision = self._revision + 1
    if IDLE_MOVEMENTS[movement] == true then
      return self:_miss(checked, attemptId, "idle")
    elseif FORCED_MOVEMENTS[movement] == true then
      return self:_miss(checked, attemptId, "forced_movement")
    else
      return self:_miss(checked, attemptId, "scripted_movement")
    end
  end
  if method == "headbutt" and checked.modifiers.headbutt ~= nil then
    checkLeadRequirements(self, checked)
    if self._protected then
      Errors.raise("ENCOUNTER_PENDING", "an encounter is already prepared", { attemptId = self._pendingAttemptId })
    end
    local attemptId = self._nextAttemptId
    self._nextAttemptId = attemptId + 1
    self._revision = self._revision + 1
    return self:_attemptHeadbutt(checked, stream, attemptId)
  end
  if method == "bug_contest" then
    checkLeadRequirements(self, checked)
    if self._protected then
      Errors.raise("ENCOUNTER_PENDING", "an encounter is already prepared", { attemptId = self._pendingAttemptId })
    end
    if movement == "step" and self._inhibitSteps < 0xFFFF then
      self._inhibitSteps = self._inhibitSteps + 1
    end
    local contestAttemptId = self._nextAttemptId
    self._nextAttemptId = contestAttemptId + 1
    self._revision = self._revision + 1
    if movement == "step" and self._inhibitSteps <= 3 then
      return self:_miss(checked, contestAttemptId, "grace")
    end
    return self:_attemptBugContest(checked, stream, contestAttemptId)
  end
  if method == "safari" then
    checkLeadRequirements(self, checked)
    if self._protected then
      Errors.raise("ENCOUNTER_PENDING", "an encounter is already prepared", { attemptId = self._pendingAttemptId })
    end
    if movement == "step" and self._inhibitSteps < 0xFFFF then
      self._inhibitSteps = self._inhibitSteps + 1
    end
    local safariAttemptId = self._nextAttemptId
    self._nextAttemptId = safariAttemptId + 1
    self._revision = self._revision + 1
    if movement == "step" and self._inhibitSteps <= 3 then
      return self:_miss(checked, safariAttemptId, "grace")
    end
    return self:_attemptSafari(checked, stream, safariAttemptId)
  end
  if not isTableMethod(method) and method ~= "roamer" then
    if method == "headbutt" or method == "safari" or method == "bug_contest" or method == "unown" then
      Errors.raise("ENCOUNTER_MISSING_TABLE", "encounter method " .. method .. " has no provider slots", {
        method = method,
      })
    end
    Errors.raise("ENCOUNTER_INVALID_INPUT", "unknown encounter method " .. tostring(method), { method = method })
  end
  checkLeadRequirements(self, checked)
  if self._protected then
    Errors.raise("ENCOUNTER_PENDING", "an encounter is already prepared", { attemptId = self._pendingAttemptId })
  end
  -- Every committed ordinary step advances the entry grace, matching the
  -- native per-step counter: steps that never reach an attempt arrive
  -- through noteStep instead, so each step counts exactly once.
  if movement == "step" then
    if self._inhibitSteps < 0xFFFF then
      self._inhibitSteps = self._inhibitSteps + 1
    end
  end
  local attemptId = self._nextAttemptId
  self._nextAttemptId = attemptId + 1
  self._revision = self._revision + 1
  -- The entry grace refuses land, water, and roaming step checks before
  -- any table lookup or draw, matching the native early refusal.
  if
    movement == "step"
    and (method == "grass" or method == "surf" or method == "roamer")
    and self._inhibitSteps <= 3
  then
    return self:_miss(checked, attemptId, "grace")
  end
  if method == "roamer" then
    return self:_attemptRoamer(checked, stream, attemptId)
  end
  return self:_attemptTable(checked, stream, attemptId)
end

-- Advances the step-driven encounter counters for one committed ordinary
-- step that never reaches an attempt: the entry grace counts every
-- completed step while only encounter tiles test it. Never draws, never
-- prepares, never fails; steps that attempt arrive through attempt
-- instead, so each step counts exactly once.
function HgssEncounterService:noteStep()
  if self._inhibitSteps < 0xFFFF then
    self._inhibitSteps = self._inhibitSteps + 1
  end
end

-- Resets the step-driven encounter counters for a map entry or warp: the
-- native field system clears both counters whenever a warp completes. The
-- turn tracker's last facing persists across entries, matching the native
-- tracker that no reset site clears.
function HgssEncounterService:resetStepCounters()
  self._inhibitSteps = 0
  self._reverseTurnSteps = 0
end

-- Consumes a prepared encounter exactly once, transferring its ownership to
-- the caller without rerolling. Repeat consumption is rejected.
---@param attemptId integer
---@return table<string, unknown>
function HgssEncounterService:consume(attemptId)
  if self._pending ~= nil and self._pendingAttemptId == attemptId then
    local encounter = self._pending
    self._pending = nil
    self._pendingAttemptId = nil
    self._protected = false
    self._lastConsumed = attemptId
    -- A launched encounter ends the step-driven counting the native
    -- post-battle return clears: with the field frozen until then, no
    -- attempt can observe the difference.
    self._inhibitSteps = 0
    self._reverseTurnSteps = 0
    assert(type(encounter) == "table", "consumption transfers the prepared encounter")
    return encounter
  end
  if self._lastConsumed ~= nil and self._lastConsumed == attemptId then
    Errors.raise("ENCOUNTER_ALREADY_CONSUMED", "encounter " .. tostring(attemptId) .. " was already consumed", {
      attemptId = attemptId,
    })
  end
  Errors.raise("ENCOUNTER_INVALID_INPUT", "no prepared encounter " .. tostring(attemptId), { attemptId = attemptId })
  error("unreachable consume", 0)
end

-- Captures the restorable service snapshot: attempt identity, revision,
-- step counters, and the pending encounter. The snapshot is plain data.
---@return table<string, unknown>
function HgssEncounterService:capture()
  return {
    schema = HgssEncounterService.SNAPSHOT_SCHEMA,
    nextAttemptId = self._nextAttemptId,
    revision = self._revision,
    steps = self._steps,
    inhibitSteps = self._inhibitSteps,
    reverseTurnSteps = self._reverseTurnSteps,
    lastFacing = self._lastFacing,
    pending = copyValue(self._pending),
    pendingAttemptId = self._pendingAttemptId,
  }
end

-- Restores a captured snapshot without rerolling, returning a poll view of
-- the pending encounter. Malformed snapshots fail without mutation.
---@param snapshot unknown
---@return { attemptId: integer, encounter: table<string, unknown>? }
function HgssEncounterService:restore(snapshot)
  if type(snapshot) ~= "table" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter restoration requires a snapshot record", {})
  end
  assert(type(snapshot) == "table", "restoration reads the snapshot record")
  for key in pairs(snapshot) do
    if
      key ~= "schema"
      and key ~= "nextAttemptId"
      and key ~= "revision"
      and key ~= "steps"
      and key ~= "inhibitSteps"
      and key ~= "reverseTurnSteps"
      and key ~= "lastFacing"
      and key ~= "pending"
      and key ~= "pendingAttemptId"
    then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter snapshot contains an unknown field", { field = key })
    end
  end
  if snapshot.schema ~= HgssEncounterService.SNAPSHOT_SCHEMA then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter snapshot carries an unknown schema", {})
  end
  if type(snapshot.nextAttemptId) ~= "number" or snapshot.nextAttemptId % 1 ~= 0 or snapshot.nextAttemptId < 1 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter snapshot carries an invalid attempt identity", {})
  end
  if type(snapshot.revision) ~= "number" or snapshot.revision % 1 ~= 0 or snapshot.revision < 0 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter snapshot carries an invalid revision", {})
  end
  if type(snapshot.steps) ~= "number" or snapshot.steps % 1 ~= 0 or snapshot.steps < 0 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter snapshot carries an invalid step counter", {})
  end
  if type(snapshot.inhibitSteps) ~= "number" or snapshot.inhibitSteps % 1 ~= 0 or snapshot.inhibitSteps < 0 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter snapshot carries an invalid inhibit counter", {})
  end
  if
    type(snapshot.reverseTurnSteps) ~= "number"
    or snapshot.reverseTurnSteps % 1 ~= 0
    or snapshot.reverseTurnSteps < 0
  then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter snapshot carries an invalid reverse-turn counter", {})
  end
  if
    snapshot.lastFacing ~= "north"
    and snapshot.lastFacing ~= "south"
    and snapshot.lastFacing ~= "east"
    and snapshot.lastFacing ~= "west"
  then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter snapshot carries an unknown facing", {})
  end
  if snapshot.pending ~= nil then
    if type(snapshot.pending) ~= "table" then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter snapshot carries an invalid pending encounter", {})
    end
    if type(snapshot.pendingAttemptId) ~= "number" then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter snapshot carries an invalid pending identity", {})
    end
  elseif snapshot.pendingAttemptId ~= nil then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter snapshot carries an invalid pending identity", {})
  end
  self._nextAttemptId = snapshot.nextAttemptId
  self._revision = snapshot.revision
  self._steps = snapshot.steps
  self._inhibitSteps = snapshot.inhibitSteps
  self._reverseTurnSteps = snapshot.reverseTurnSteps
  self._lastFacing = snapshot.lastFacing
  self._pending = copyValue(snapshot.pending)
  self._pendingAttemptId = snapshot.pendingAttemptId
  -- Adopted encounters are protected: unlike fresh staging, which a newer
  -- attempt supersedes, restored state must not be silently discarded, so
  -- new preparations wait until the adopted encounter is consumed.
  self._protected = snapshot.pending ~= nil
  if self._pending ~= nil then
    assert(type(self._pendingAttemptId) == "number", "restoration retains the pending identity")
    return { attemptId = self._pendingAttemptId, encounter = copyValue(self._pending) }
  end
  return { attemptId = 0, encounter = nil }
end

return HgssEncounterService
