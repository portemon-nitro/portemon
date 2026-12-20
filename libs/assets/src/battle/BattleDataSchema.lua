-- Authoritative validation for the source-independent battle input class: the
-- compiled move battle facts plus the trainer and encounter catalogs the
-- native import pipeline publishes. These validators check semantic
-- references and discriminated payload shapes only, never Nintendo bit
-- layouts; native-identity universes stay with the producer inventory and
-- the ROM conformance suites. Shared neutral shape checks live here so the
-- native producer schemas reuse them instead of cloning record validation.
-- Love-free and filesystem-free.

local Errors = require("libs.errors.src.Errors")
local Validate = require("libs.assets.src.Validate")
local FieldObjectMovement = require("libs.assets.src.field.FieldObjectMovement")

---@class BattleDataSchema
local BattleDataSchema = {}

local TYPE_KEYS = {
  normal = true,
  fighting = true,
  flying = true,
  poison = true,
  ground = true,
  rock = true,
  bug = true,
  ghost = true,
  steel = true,
  mystery = true,
  fire = true,
  water = true,
  grass = true,
  electric = true,
  psychic = true,
  ice = true,
  dragon = true,
  dark = true,
}

local CATEGORY_KEYS = { physical = true, special = true, status = true }

local function fail(code, message, context)
  Errors.raise(code, message, context or {})
end

local function checkRecord(record, allowed, context, code, field)
  if type(record) ~= "table" then
    fail(code, field .. " must be a record", context)
  end
  if allowed ~= nil then
    for key in pairs(record) do
      if allowed[key] == nil then
        fail(code, field .. " carries unknown field " .. tostring(key), context)
      end
    end
  end
end

local function checkInt(value, lower, upper, context, code, field)
  if type(value) ~= "number" or value % 1 ~= 0 or value < lower or (upper ~= nil and value > upper) then
    fail(code, field .. " must be an integer in " .. tostring(lower) .. ".." .. tostring(upper), context)
  end
end

local function checkNonEmptyString(value, context, code, field)
  if type(value) ~= "string" or value == "" then
    fail(code, field .. " must be a non-empty string", context)
  end
end

-- One semantic behavior reference: the bound behavior key plus its
-- serializable parameters. Parameter values stay scalar so staged payloads
-- remain plain data.
function BattleDataSchema.assertBehaviorRef(behavior, context, field)
  context = context or {}
  field = field or "behavior"
  checkRecord(behavior, { key = true, params = true }, context, "BATTLE_DATA_INVALID", field)
  checkNonEmptyString(behavior.key, context, "BATTLE_DATA_INVALID", field .. ".key")
  if type(behavior.params) ~= "table" then
    fail("BATTLE_DATA_INVALID", field .. ".params must be a record", context)
  end
  for name, value in pairs(behavior.params) do
    if type(name) ~= "string" or name == "" then
      fail("BATTLE_DATA_INVALID", field .. ".params carries an unnamed parameter", context)
    end
    if type(value) ~= "string" and type(value) ~= "number" and type(value) ~= "boolean" then
      fail("BATTLE_DATA_INVALID", field .. ".params." .. name .. " must be a scalar", context)
    end
  end
  return true
end

-- Shared source type-key membership: the lower-case type vocabulary is one
-- source fact, so producer schemas reuse this check instead of cloning the
-- key set. The value itself must name a key; callers that admit absent
-- values branch on nil before calling here.
function BattleDataSchema.assertTypeKey(typeKey, context, field)
  context = context or {}
  field = field or "type"
  if type(typeKey) ~= "string" or TYPE_KEYS[typeKey] == nil then
    fail("BATTLE_DATA_INVALID", field .. " must name a source type key", context)
  end
  return true
end

-- Named boolean execution flags: every flag name is a non-empty string and
-- every value is a boolean, so consumers never interpret absent flags.
local function checkFlags(flags, context, code, field)
  if type(flags) ~= "table" then
    fail(code, field .. " must be a record", context)
  end
  for name, value in pairs(flags) do
    if type(name) ~= "string" or name == "" then
      fail(code, field .. " carries an unnamed flag", context)
    end
    if type(value) ~= "boolean" then
      fail(code, field .. " flag " .. name .. " must be a boolean", context)
    end
  end
end

-- Shared execution-meaning record: a behavior reference plus a named target
-- and boolean flags. Both the battle-data facts and the native mon catalog
-- reuse this check instead of cloning record validation.
function BattleDataSchema.assertBattleRecord(battle, context, field)
  context = context or {}
  field = field or "battle"
  checkRecord(battle, { behavior = true, target = true, flags = true }, context, "BATTLE_DATA_INVALID", field)
  BattleDataSchema.assertBehaviorRef(battle.behavior, context, field .. " behavior")
  checkNonEmptyString(battle.target, context, "BATTLE_DATA_INVALID", field .. " target")
  checkFlags(battle.flags, context, "BATTLE_DATA_INVALID", field .. " flags")
  if type(battle.flags.protectable) ~= "boolean" or type(battle.flags.flinchEligible) ~= "boolean" then
    fail("BATTLE_DATA_INVALID", field .. " flags must declare protection and flinch eligibility", context)
  end
  return true
end

-- Semantic move battle facts: native numbers keep their source values and
-- spelling (lower-case type key, basePp), execution meaning travels as a
-- behavior reference plus a named target and boolean flags.
function BattleDataSchema.assertMoveBattleFacts(facts, context)
  context = context or {}
  checkRecord(facts, {
    nativeId = true,
    name = true,
    description = true,
    effect = true,
    category = true,
    power = true,
    moveType = true,
    accuracy = true,
    basePp = true,
    effectChance = true,
    range = true,
    priority = true,
    behavior = true,
    target = true,
    flags = true,
  }, context, "BATTLE_DATA_INVALID", "move")
  checkInt(facts.nativeId, 1, nil, context, "BATTLE_DATA_INVALID", "move nativeId")
  checkNonEmptyString(facts.name, context, "BATTLE_DATA_INVALID", "move name")
  if type(facts.description) ~= "string" then
    fail("BATTLE_DATA_INVALID", "move description must be a string", context)
  end
  checkInt(facts.effect, 0, 65535, context, "BATTLE_DATA_INVALID", "move effect")
  if CATEGORY_KEYS[facts.category] == nil then
    fail("BATTLE_DATA_INVALID", "move carries an unknown category", context)
  end
  checkInt(facts.power, 0, 255, context, "BATTLE_DATA_INVALID", "move power")
  if TYPE_KEYS[facts.moveType] == nil then
    fail("BATTLE_DATA_INVALID", "move carries an unknown type", context)
  end
  checkInt(facts.accuracy, 0, 100, context, "BATTLE_DATA_INVALID", "move accuracy")
  checkInt(facts.basePp, 0, 40, context, "BATTLE_DATA_INVALID", "move basePp")
  checkInt(facts.effectChance, 0, 100, context, "BATTLE_DATA_INVALID", "move effectChance")
  checkInt(facts.range, 0, 65535, context, "BATTLE_DATA_INVALID", "move range")
  checkInt(facts.priority, -128, 127, context, "BATTLE_DATA_INVALID", "move priority")
  BattleDataSchema.assertBattleRecord({
    behavior = facts.behavior,
    target = facts.target,
    flags = facts.flags,
  }, context, "move battle")
  return true
end

-- Compiled battle data: one version plus every projected move keyed by its
-- semantic key. Totality (every usable native move resolves exactly once)
-- is the producer coverage step, not this shape check.
function BattleDataSchema.assertBattleData(compiled)
  local context = {}
  checkRecord(compiled, {
    schema = true,
    version = true,
    moves = true,
  }, context, "BATTLE_DATA_INVALID", "battle data")
  checkNonEmptyString(compiled.schema, context, "BATTLE_DATA_INVALID", "battle data schema")
  checkRecord(compiled.version, { id = true }, context, "BATTLE_DATA_INVALID", "battle data version")
  checkNonEmptyString(compiled.version.id, context, "BATTLE_DATA_INVALID", "battle data version id")
  checkRecord(compiled.moves, nil, context, "BATTLE_DATA_INVALID", "battle data moves")
  for key, facts in pairs(compiled.moves) do
    if type(key) ~= "string" or key == "" then
      fail("BATTLE_DATA_INVALID", "move keys must be non-empty strings", context)
    end
    BattleDataSchema.assertMoveBattleFacts(facts, { move = key })
  end
  return true
end

local function checkIdentityParams(params, context, field)
  if type(params) ~= "table" then
    fail("BATTLE_DATA_INVALID", field .. " must be a record", context)
  end
end

local function assertTemplate(template, context, field)
  checkRecord(template, {
    species = true,
    form = true,
    level = true,
    difficulty = true,
    heldItem = true,
    moves = true,
    identityPolicy = true,
    identityParams = true,
  }, context, "BATTLE_DATA_INVALID", field)
  checkNonEmptyString(template.species, context, "BATTLE_DATA_INVALID", field .. ".species")
  checkInt(template.form, 0, nil, context, "BATTLE_DATA_INVALID", field .. ".form")
  checkInt(template.level, 0, 255, context, "BATTLE_DATA_INVALID", field .. ".level")
  checkInt(template.difficulty, 0, 255, context, "BATTLE_DATA_INVALID", field .. ".difficulty")
  checkNonEmptyString(template.heldItem, context, "BATTLE_DATA_INVALID", field .. ".heldItem")
  if template.moves ~= nil then
    if not Validate.isArray(template.moves) then
      fail("BATTLE_DATA_INVALID", field .. ".moves must be an array", context)
    end
    for _, moveKey in ipairs(template.moves) do
      checkNonEmptyString(moveKey, context, "BATTLE_DATA_INVALID", field .. ".moves entry")
    end
  end
  checkNonEmptyString(template.identityPolicy, context, "BATTLE_DATA_INVALID", field .. ".identityPolicy")
  checkIdentityParams(template.identityParams, context, field .. ".identityParams")
end

local function assertNameReference(reference, context)
  checkRecord(reference, nil, context, "BATTLE_DATA_INVALID", "trainer nameReference")
  if reference.rival == true then
    if reference.name ~= nil then
      fail("BATTLE_DATA_INVALID", "a rival indirection carries no fixed name", context)
    end
  elseif type(reference.name) ~= "string" or reference.name == "" then
    fail("BATTLE_DATA_INVALID", "an ordinary trainer carries its display name", context)
  end
end

--- Projected trainer record: one trainer class, its ordered party, its
--- named passes, and the compact ordered list of carried items with
--- zero to four real item keys in source order.
local function assertTrainerRecord(trainerIndex, record)
  local context = { trainer = trainerIndex }
  checkRecord(record, {
    trainerClass = true,
    nameReference = true,
    party = true,
    aiPasses = true,
    doubleBattle = true,
    items = true,
    prizeMoney = true,
    messageSelectors = true,
    speechSelector = true,
    encounterMusic = true,
    fieldMessages = true,
  }, context, "BATTLE_DATA_INVALID", "trainer " .. tostring(trainerIndex))
  checkInt(record.trainerClass, 0, nil, context, "BATTLE_DATA_INVALID", "trainer class")
  assertNameReference(record.nameReference, context)
  if not Validate.isArray(record.party) then
    fail("BATTLE_DATA_INVALID", "trainer party must be an array", context)
  end
  for slot, template in ipairs(record.party) do
    assertTemplate(template, context, "trainer party slot " .. slot)
  end
  if not Validate.isArray(record.aiPasses) then
    fail("BATTLE_DATA_INVALID", "trainer aiPasses must be an array", context)
  end
  for _, pass in ipairs(record.aiPasses) do
    checkNonEmptyString(pass, context, "BATTLE_DATA_INVALID", "trainer aiPass")
  end
  if type(record.doubleBattle) ~= "boolean" then
    fail("BATTLE_DATA_INVALID", "trainer doubleBattle must be a boolean", context)
  end
  -- Carried items compact at the semantic boundary: an ordered list
  -- of zero to four real item keys in source order. "NONE" is never
  -- a carried item here; working-slot padding lives in battle memory.
  if not Validate.isArray(record.items) or #record.items > 4 then
    fail("BATTLE_DATA_INVALID", "trainer items must carry at most four ordered items", context)
  end
  for _, itemKey in ipairs(record.items) do
    checkNonEmptyString(itemKey, context, "BATTLE_DATA_INVALID", "trainer item")
    if itemKey == "NONE" then
      fail("BATTLE_DATA_INVALID", "trainer items carry only real carried items", context)
    end
  end
  checkRecord(record.prizeMoney, nil, context, "BATTLE_DATA_INVALID", "trainer prizeMoney")
  checkRecord(record.messageSelectors, nil, context, "BATTLE_DATA_INVALID", "trainer messageSelectors")
  if
    type(record.speechSelector) ~= "string"
    or #record.speechSelector ~= 55
    or record.speechSelector:sub(1, 15) ~= "trainer-speech:"
    or record.speechSelector:sub(16):match("^[0-9a-f]+$") == nil
  then
    fail("BATTLE_DATA_INVALID", "trainer battle speech uses an opaque semantic selector", context)
  end
  -- The source eyes-meet selector answers one canonical sequence per native
  -- region (src/field_bgm.c::FieldBGM_GetEyesMeetForTrainer).
  checkRecord(
    record.encounterMusic,
    { johto = true, kanto = true },
    context,
    "BATTLE_DATA_INVALID",
    "trainer encounterMusic"
  )
  checkNonEmptyString(record.encounterMusic.johto, context, "BATTLE_DATA_INVALID", "trainer encounterMusic.johto")
  checkNonEmptyString(record.encounterMusic.kanto, context, "BATTLE_DATA_INVALID", "trainer encounterMusic.kanto")
  -- Native field speech: source message kind to the msgdata bank message index
  -- the pair archive selects. A trainer without pairs carries none.
  if record.fieldMessages ~= nil then
    if type(record.fieldMessages) ~= "table" then
      fail("BATTLE_DATA_INVALID", "trainer fieldMessages must be a record when present", context)
    end
    for kind, messageIndex in pairs(record.fieldMessages) do
      checkInt(kind, 0, 20, context, "BATTLE_DATA_INVALID", "trainer field message kind")
      checkInt(messageIndex, 0, nil, context, "BATTLE_DATA_INVALID", "trainer field message index")
    end
  end
end

-- Projected trainer catalog: one version plus every trainer record keyed by
-- its native trainer index with an ordered party of normalized templates.
function BattleDataSchema.assertTrainerCatalog(compiled)
  local context = {}
  checkRecord(compiled, {
    schema = true,
    version = true,
    trainers = true,
    nativeMovementByType = true,
    fieldMessageBank = true,
  }, context, "BATTLE_DATA_INVALID", "trainer catalog")
  checkNonEmptyString(compiled.schema, context, "BATTLE_DATA_INVALID", "trainer catalog schema")
  checkRecord(compiled.version, { id = true }, context, "BATTLE_DATA_INVALID", "trainer catalog version")
  checkNonEmptyString(compiled.version.id, context, "BATTLE_DATA_INVALID", "trainer catalog version id")
  checkRecord(compiled.trainers, nil, context, "BATTLE_DATA_INVALID", "trainer catalog trainers")
  for trainerIndex, record in pairs(compiled.trainers) do
    if type(trainerIndex) ~= "number" or trainerIndex % 1 ~= 0 then
      fail("BATTLE_DATA_INVALID", "trainer keys must be integer identities", context)
    end
    assertTrainerRecord(trainerIndex, record)
  end
  -- The closed inverse of the producer's source movement selectors: a semantic
  -- movement profile maps back to exactly one native selector in 0..56.
  checkRecord(
    compiled.nativeMovementByType,
    nil,
    context,
    "BATTLE_DATA_INVALID",
    "trainer catalog nativeMovementByType"
  )
  checkInt(compiled.fieldMessageBank, 0, nil, context, "BATTLE_DATA_INVALID", "trainer message bank")
  local seen = {}
  for semanticType, rawMovement in pairs(compiled.nativeMovementByType) do
    if type(semanticType) ~= "string" or not FieldObjectMovement.isType(semanticType) then
      fail("BATTLE_DATA_INVALID", "native movement keys name source movement profiles", context)
    end
    if not Validate.isNonNegativeInteger(rawMovement) or rawMovement > 56 then
      fail("BATTLE_DATA_INVALID", "native movement selectors stay in the source's 0..56 range", context)
    end
    if seen[rawMovement] == true then
      fail("BATTLE_DATA_INVALID", "native movement selectors map from exactly one profile", context)
    end
    seen[rawMovement] = true
  end
  return true
end

local function assertEncounterSlot(slot, context, field)
  checkRecord(slot, {
    species = true,
    form = true,
    minLevel = true,
    maxLevel = true,
    weight = true,
  }, context, "BATTLE_DATA_INVALID", field)
  checkNonEmptyString(slot.species, context, "BATTLE_DATA_INVALID", field .. ".species")
  checkInt(slot.form, 0, nil, context, "BATTLE_DATA_INVALID", field .. ".form")
  checkInt(slot.minLevel, 0, 255, context, "BATTLE_DATA_INVALID", field .. ".minLevel")
  checkInt(slot.maxLevel, 0, 255, context, "BATTLE_DATA_INVALID", field .. ".maxLevel")
  if slot.minLevel > slot.maxLevel then
    fail("BATTLE_DATA_INVALID", field .. " carries an inverted level window", context)
  end
  checkInt(slot.weight, 0, nil, context, "BATTLE_DATA_INVALID", field .. ".weight")
end

local function assertSlotArray(slots, count, context, field)
  if not Validate.isArray(slots) or #slots ~= count then
    fail("BATTLE_DATA_INVALID", field .. " must carry exactly " .. count .. " ordered slots", context)
  end
  for index, slot in ipairs(slots) do
    assertEncounterSlot(slot, context, field .. " slot " .. index)
  end
end

local function assertReplacement(name, replacement, context)
  checkRecord(replacement, nil, context, "BATTLE_DATA_INVALID", "replacement " .. name)
  checkNonEmptyString(replacement.species, context, "BATTLE_DATA_INVALID", "replacement " .. name .. " species")
  checkInt(replacement.slot, 0, nil, context, "BATTLE_DATA_INVALID", "replacement " .. name .. " slot")
  checkNonEmptyString(replacement.game, context, "BATTLE_DATA_INVALID", "replacement " .. name .. " game")
end

local function assertEncounterTable(memberId, mapTable)
  local context = { member = memberId }
  checkRecord(mapTable, {
    rates = true,
    land = true,
    surf = true,
    rockSmash = true,
    oldRod = true,
    goodRod = true,
    superRod = true,
    replacements = true,
    special = true,
  }, context, "BATTLE_DATA_INVALID", "encounter table " .. tostring(memberId))
  checkRecord(mapTable.rates, {
    walking = true,
    surfing = true,
    rockSmash = true,
    oldRod = true,
    goodRod = true,
    superRod = true,
  }, context, "BATTLE_DATA_INVALID", "encounter rates")
  for _, method in ipairs({ "walking", "surfing", "rockSmash", "oldRod", "goodRod", "superRod" }) do
    checkInt(mapTable.rates[method], 0, 255, context, "BATTLE_DATA_INVALID", "encounter rate " .. method)
  end
  checkRecord(
    mapTable.land,
    { morning = true, day = true, night = true },
    context,
    "BATTLE_DATA_INVALID",
    "encounter land"
  )
  assertSlotArray(mapTable.land.morning, 12, context, "encounter morning")
  assertSlotArray(mapTable.land.day, 12, context, "encounter day")
  assertSlotArray(mapTable.land.night, 12, context, "encounter night")
  assertSlotArray(mapTable.surf, 5, context, "encounter surf")
  assertSlotArray(mapTable.rockSmash, 2, context, "encounter rockSmash")
  assertSlotArray(mapTable.oldRod, 5, context, "encounter oldRod")
  assertSlotArray(mapTable.goodRod, 5, context, "encounter goodRod")
  assertSlotArray(mapTable.superRod, 5, context, "encounter superRod")
  checkRecord(mapTable.replacements, nil, context, "BATTLE_DATA_INVALID", "encounter replacements")
  for name, replacement in pairs(mapTable.replacements) do
    assertReplacement(name, replacement, context)
  end
  if mapTable.special ~= nil then
    checkRecord(mapTable.special, nil, context, "BATTLE_DATA_INVALID", "encounter special")
    for name, record in pairs(mapTable.special) do
      checkRecord(record, nil, context, "BATTLE_DATA_INVALID", "special context " .. name)
      checkNonEmptyString(record.context, context, "BATTLE_DATA_INVALID", "special context " .. name .. " kind")
    end
  end
end

-- The source roamer graph beside the member tables: the four created slots
-- with their species/level and in-region bounds, plus the eligible route list
-- and the adjacency table addressed by the same route indexes.
function BattleDataSchema.assertEncounterRoamers(roamers)
  local context = {}
  checkRecord(
    roamers,
    { slots = true, routes = true, adjacency = true },
    context,
    "BATTLE_DATA_INVALID",
    "encounter roamers"
  )
  if type(roamers.routes) ~= "table" then
    fail("BATTLE_DATA_INVALID", "encounter roamer routes must be a list", context)
  end
  for index, route in ipairs(roamers.routes) do
    checkNonEmptyString(route, context, "BATTLE_DATA_INVALID", "encounter roamer route " .. index)
  end
  if type(roamers.adjacency) ~= "table" or #roamers.adjacency ~= #roamers.routes then
    fail("BATTLE_DATA_INVALID", "encounter roamer adjacency covers every route", context)
  end
  for index, neighbours in ipairs(roamers.adjacency) do
    if type(neighbours) ~= "table" or #neighbours == 0 then
      fail("BATTLE_DATA_INVALID", "encounter roamer adjacency names its neighbours", context)
    end
    for _, neighbour in ipairs(neighbours) do
      checkInt(neighbour, 0, #roamers.routes - 1, context, "BATTLE_DATA_INVALID", "encounter roamer neighbour")
      if neighbour == index - 1 then
        fail("BATTLE_DATA_INVALID", "encounter roamer adjacency never names its own route", context)
      end
    end
  end
  if type(roamers.slots) ~= "table" or #roamers.slots == 0 then
    fail("BATTLE_DATA_INVALID", "encounter roamer slots must be a list", context)
  end
  for index, slot in ipairs(roamers.slots) do
    checkRecord(
      slot,
      { slot = true, key = true, species = true, level = true, regionMin = true, regionCount = true },
      context,
      "BATTLE_DATA_INVALID",
      "encounter roamer slot " .. index
    )
    checkInt(slot.slot, 0, #roamers.slots - 1, context, "BATTLE_DATA_INVALID", "encounter roamer slot index")
    if slot.slot ~= index - 1 then
      fail("BATTLE_DATA_INVALID", "encounter roamer slots keep their source order", context)
    end
    checkNonEmptyString(slot.key, context, "BATTLE_DATA_INVALID", "encounter roamer slot key")
    checkNonEmptyString(slot.species, context, "BATTLE_DATA_INVALID", "encounter roamer slot species")
    checkInt(slot.level, 1, 100, context, "BATTLE_DATA_INVALID", "encounter roamer slot level")
    checkInt(slot.regionMin, 0, #roamers.routes - 1, context, "BATTLE_DATA_INVALID", "encounter roamer region start")
    checkInt(slot.regionCount, 1, #roamers.routes, context, "BATTLE_DATA_INVALID", "encounter roamer region size")
    if slot.regionMin + slot.regionCount > #roamers.routes then
      fail("BATTLE_DATA_INVALID", "encounter roamer region stays inside the route graph", context)
    end
  end
end

-- One contest encounter slot: species, level window, cumulative rate and
-- base judging score.
local function assertContestSlot(slot, context, field)
  checkRecord(slot, {
    species = true,
    form = true,
    minLevel = true,
    lvlmin = true,
    maxLevel = true,
    lvlmax = true,
    rate = true,
    weight = true,
    score = true,
  }, context, "BATTLE_DATA_INVALID", field)
  checkNonEmptyString(slot.species, context, "BATTLE_DATA_INVALID", field .. ".species")
  local minLevel = slot.lvlmin
  if minLevel == nil then
    minLevel = slot.minLevel
  end
  local maxLevel = slot.lvlmax
  if maxLevel == nil then
    maxLevel = slot.maxLevel
  end
  checkInt(minLevel, 0, 255, context, "BATTLE_DATA_INVALID", field .. ".minLevel")
  checkInt(maxLevel, 0, 255, context, "BATTLE_DATA_INVALID", field .. ".maxLevel")
  if minLevel > maxLevel then
    fail("BATTLE_DATA_INVALID", field .. " carries an inverted level window", context)
  end
  local rate = slot.rate
  if rate == nil then
    rate = slot.weight
  end
  checkInt(rate, 0, 255, context, "BATTLE_DATA_INVALID", field .. ".rate")
  checkInt(slot.score, 0, 255, context, "BATTLE_DATA_INVALID", field .. ".score")
end

-- One contest opponent candidate: species, base score, score draw modulus
-- and the national-dex/weekday eligibility gates.
local function assertContestOpponent(record, context, field)
  checkRecord(
    record,
    { species = true, score = true, randmod = true, national = true, day = true },
    context,
    "BATTLE_DATA_INVALID",
    field
  )
  checkNonEmptyString(record.species, context, "BATTLE_DATA_INVALID", field .. ".species")
  checkInt(record.score, 0, nil, context, "BATTLE_DATA_INVALID", field .. ".score")
  checkInt(record.randmod, 0, nil, context, "BATTLE_DATA_INVALID", field .. ".randmod")
  if record.national ~= true and record.national ~= false then
    fail("BATTLE_DATA_INVALID", field .. ".national must be a boolean", context)
  end
  checkInt(record.day, 0, 7, context, "BATTLE_DATA_INVALID", field .. ".day")
end

-- The compiled contest tables beside the member tables: four ten-slot
-- encounter sets and ten eight-record opponent lists.
local function assertBugContestRecord(record)
  local context = {}
  checkRecord(
    record,
    { context = true, sets = true, opponents = true },
    context,
    "BATTLE_DATA_INVALID",
    "contest tables"
  )
  if record.context ~= "bug_contest" then
    fail("BATTLE_DATA_INVALID", "contest tables must name the bug-contest context", context)
  end
  if type(record.sets) ~= "table" then
    fail("BATTLE_DATA_INVALID", "contest tables require their encounter sets", context)
  end
  for set = 0, 3 do
    local slots = record.sets[set]
    if not Validate.isArray(slots) or #slots ~= 10 then
      fail("BATTLE_DATA_INVALID", "contest encounter set " .. set .. " must carry ten slots", context)
    end
    for position, slot in ipairs(slots) do
      assertContestSlot(slot, context, "contest set " .. set .. " slot " .. position)
    end
  end
  if type(record.opponents) ~= "table" then
    fail("BATTLE_DATA_INVALID", "contest tables require their opponent lists", context)
  end
  for opponent = 0, 9 do
    local records = record.opponents[opponent]
    if not Validate.isArray(records) or #records ~= 8 then
      fail("BATTLE_DATA_INVALID", "contest opponent " .. opponent .. " must carry eight records", context)
    end
    for position, entry in ipairs(records) do
      assertContestOpponent(entry, context, "contest opponent " .. opponent .. " record " .. position)
    end
  end
  return true
end

-- One compiled solo Safari slot: species and one fixed level. Only bonus
-- slots carry their unlock conditions; a base slot with conditions is
-- malformed.
local function assertSafariSlot(slot, context, field, allowRequires)
  local allowed = { species = true, level = true, minLevel = true, maxLevel = true }
  if allowRequires then
    allowed.requires = true
  end
  checkRecord(slot, allowed, context, "BATTLE_DATA_INVALID", field)
  checkNonEmptyString(slot.species, context, "BATTLE_DATA_INVALID", field .. ".species")
  checkInt(slot.level, 0, 255, context, "BATTLE_DATA_INVALID", field .. ".level")
  checkInt(slot.minLevel, 0, 255, context, "BATTLE_DATA_INVALID", field .. ".minLevel")
  checkInt(slot.maxLevel, 0, 255, context, "BATTLE_DATA_INVALID", field .. ".maxLevel")
  if slot.minLevel ~= slot.level or slot.maxLevel ~= slot.level then
    fail("BATTLE_DATA_INVALID", field .. " must carry one fixed level", context)
  end
end

-- The compiled solo Safari tables beside the member tables: twelve area
-- records with ten base slots and any bonus slots per method and time
-- band, plus the twenty-four placed-object facts.
local function assertSafariRecord(record)
  local context = {}
  checkRecord(record, { context = true, areas = true, objects = true }, context, "BATTLE_DATA_INVALID", "safari tables")
  if record.context ~= "safari" then
    fail("BATTLE_DATA_INVALID", "safari tables must name the safari context", context)
  end
  if type(record.areas) ~= "table" then
    fail("BATTLE_DATA_INVALID", "safari tables require their area records", context)
  end
  local methods = { "land", "surf", "oldRod", "goodRod", "superRod" }
  local times = { "morning", "day", "night" }
  local methodKeys = {}
  for _, method in ipairs(methods) do
    methodKeys[method] = true
  end
  local timeKeys = {}
  for _, time in ipairs(times) do
    timeKeys[time] = true
  end
  for areaKey in pairs(record.areas) do
    if type(areaKey) ~= "number" or areaKey % 1 ~= 0 or areaKey < 0 or areaKey > 11 then
      fail("BATTLE_DATA_INVALID", "safari areas carry only type identities 0..11", context)
    end
  end
  for areaType = 0, 11 do
    local area = record.areas[areaType]
    local field = "safari area " .. areaType
    if type(area) ~= "table" then
      fail("BATTLE_DATA_INVALID", field .. " is required", context)
    end
    assert(type(area) == "table")
    checkRecord(area, { base = true, bonus = true }, context, "BATTLE_DATA_INVALID", field)
    for _, groupName in ipairs({ "base", "bonus" }) do
      local group = area[groupName]
      if type(group) ~= "table" then
        fail("BATTLE_DATA_INVALID", field .. " requires its " .. groupName .. " tables", context)
      end
      assert(type(group) == "table")
      checkRecord(group, methodKeys, context, "BATTLE_DATA_INVALID", field .. " " .. groupName)
      for _, method in ipairs(methods) do
        local byMethod = group[method]
        if type(byMethod) ~= "table" then
          fail("BATTLE_DATA_INVALID", field .. " requires its " .. method .. " tables", context)
        end
        assert(type(byMethod) == "table")
        checkRecord(byMethod, timeKeys, context, "BATTLE_DATA_INVALID", field .. " " .. groupName .. " " .. method)
        for _, time in ipairs(times) do
          local slots = byMethod[time]
          local slotField = field .. " " .. groupName .. " " .. method .. " " .. time
          if not Validate.isArray(slots) then
            fail("BATTLE_DATA_INVALID", slotField .. " must be a slot array", context)
          end
          assert(type(slots) == "table")
          if groupName == "base" and #slots ~= 10 then
            fail("BATTLE_DATA_INVALID", slotField .. " must carry ten slots", context)
          end
          if groupName == "bonus" and #slots > 10 then
            fail("BATTLE_DATA_INVALID", slotField .. " carries more bonus slots than seats", context)
          end
          for position, slot in ipairs(slots) do
            assertSafariSlot(slot, context, slotField .. " slot " .. position, groupName == "bonus")
            if groupName == "bonus" then
              local requires = slot.requires
              if not Validate.isArray(requires) or #requires < 1 or #requires > 2 then
                fail("BATTLE_DATA_INVALID", slotField .. " slot " .. position .. " requires its conditions", context)
              end
              assert(type(requires) == "table")
              for _, requirement in ipairs(requires) do
                if type(requirement) ~= "table" then
                  fail("BATTLE_DATA_INVALID", slotField .. " conditions read as records", context)
                end
                assert(type(requirement) == "table")
                checkRecord(
                  requirement,
                  { objectType = true, level = true },
                  context,
                  "BATTLE_DATA_INVALID",
                  slotField .. " condition"
                )
                checkInt(requirement.objectType, 1, 4, context, "BATTLE_DATA_INVALID", slotField .. ".objectType")
                checkInt(requirement.level, 0, 255, context, "BATTLE_DATA_INVALID", slotField .. ".level")
              end
            end
          end
        end
      end
    end
  end
  if type(record.objects) ~= "table" then
    fail("BATTLE_DATA_INVALID", "safari tables require their object facts", context)
  end
  for objectKey in pairs(record.objects) do
    if type(objectKey) ~= "number" or objectKey % 1 ~= 0 or objectKey < 0 or objectKey > 23 then
      fail("BATTLE_DATA_INVALID", "safari objects carry only source identities 0..23", context)
    end
  end
  for objectId = 0, 23 do
    local facts = record.objects[objectId]
    local field = "safari object " .. objectId
    if type(facts) ~= "table" then
      fail("BATTLE_DATA_INVALID", field .. " is required", context)
    end
    assert(type(facts) == "table")
    checkRecord(facts, {
      width = true,
      height = true,
      objectType = true,
      placementRequiresSurf = true,
      modelKey = true,
      femaleModelKey = true,
    }, context, "BATTLE_DATA_INVALID", field)
    checkInt(facts.width, 1, 32, context, "BATTLE_DATA_INVALID", field .. ".width")
    checkInt(facts.height, 1, 32, context, "BATTLE_DATA_INVALID", field .. ".height")
    checkInt(facts.objectType, 0, 4, context, "BATTLE_DATA_INVALID", field .. ".objectType")
    if facts.placementRequiresSurf ~= true and facts.placementRequiresSurf ~= false then
      fail("BATTLE_DATA_INVALID", field .. ".placementRequiresSurf must be a boolean", context)
    end
    if type(facts.modelKey) ~= "string" or facts.modelKey == "" then
      fail("BATTLE_DATA_INVALID", field .. ".modelKey must name its model", context)
    end
    if
      facts.femaleModelKey ~= nil
      and (
        type(facts.femaleModelKey) ~= "string"
        or facts.femaleModelKey == ""
        or facts.femaleModelKey == facts.modelKey
      )
    then
      fail("BATTLE_DATA_INVALID", field .. ".femaleModelKey must name a distinct model", context)
    end
  end
  return true
end

-- The compiled solo Pokeathlon opposing teams published beside the
-- member tables: one hundred members keyed by their zero-based pool
-- index, each three species keys at form zero with the trainer name
-- and message references the course reads.
---@param record unknown candidate pokeathlon team record under validation
local function assertPokeathlonTeams(record)
  local context = {}
  checkRecord(record, { teams = true }, context, "BATTLE_DATA_INVALID", "pokeathlon teams")
  local teams = (record --[[@as table<string, unknown>]]).teams
  if type(teams) ~= "table" then
    fail("BATTLE_DATA_INVALID", "pokeathlon teams require their member table", context)
  end
  assert(type(teams) == "table")
  local count = 0
  for memberId, team in pairs(teams) do
    count = count + 1
    local field = "pokeathlon team " .. tostring(memberId)
    if type(memberId) ~= "number" or memberId % 1 ~= 0 or memberId < 0 or memberId > 99 then
      fail("BATTLE_DATA_INVALID", field .. " key must be a zero-based pool index", context)
    end
    if type(team) ~= "table" then
      fail("BATTLE_DATA_INVALID", field .. " is required", context)
    end
    assert(type(team) == "table")
    checkRecord(
      team,
      { species = true, form = true, nameId = true, msgId = true },
      context,
      "BATTLE_DATA_INVALID",
      field
    )
    if team.form ~= 0 then
      fail("BATTLE_DATA_INVALID", field .. " fields form zero", context)
    end
    checkInt(team.nameId, 0, 255, context, "BATTLE_DATA_INVALID", field .. ".nameId")
    checkInt(team.msgId, 0, 255, context, "BATTLE_DATA_INVALID", field .. ".msgId")
    local species = team.species
    if type(species) ~= "table" or #species ~= 3 then
      fail("BATTLE_DATA_INVALID", field .. " names three species", context)
    end
    assert(type(species) == "table")
    for seat = 1, 3 do
      checkNonEmptyString(species[seat], context, "BATTLE_DATA_INVALID", field .. " species " .. seat)
    end
  end
  if count ~= 100 then
    fail("BATTLE_DATA_INVALID", "pokeathlon teams hold one hundred members", context)
  end
end

-- Projected encounter catalog: one version plus every map member table keyed
-- by its native member identity with ordered per-method slots.
function BattleDataSchema.assertEncounterCatalog(compiled)
  local context = {}
  checkRecord(compiled, {
    schema = true,
    version = true,
    tables = true,
    roamers = true,
    bugContest = true,
    safari = true,
    pokeathlonTeams = true,
  }, context, "BATTLE_DATA_INVALID", "encounter catalog")
  checkNonEmptyString(compiled.schema, context, "BATTLE_DATA_INVALID", "encounter catalog schema")
  checkRecord(compiled.version, { id = true }, context, "BATTLE_DATA_INVALID", "encounter catalog version")
  checkNonEmptyString(compiled.version.id, context, "BATTLE_DATA_INVALID", "encounter catalog version id")
  checkRecord(compiled.tables, nil, context, "BATTLE_DATA_INVALID", "encounter catalog tables")
  for memberId, mapTable in pairs(compiled.tables) do
    if type(memberId) ~= "number" or memberId % 1 ~= 0 then
      fail("BATTLE_DATA_INVALID", "encounter table keys must be integer identities", context)
    end
    assertEncounterTable(memberId, mapTable)
  end
  if compiled.roamers ~= nil then
    BattleDataSchema.assertEncounterRoamers(compiled.roamers)
  end
  if compiled.bugContest ~= nil then
    assertBugContestRecord(compiled.bugContest)
  end
  if compiled.safari ~= nil then
    assertSafariRecord(compiled.safari)
  end
  if compiled.pokeathlonTeams ~= nil then
    assertPokeathlonTeams(compiled.pokeathlonTeams)
  end
  return true
end

-- The published-artifact completeness attestation: the current
-- encounter schema carries the bug-contest tables, the solo Safari
-- tables, and the Pokeathlon opposing teams beside the member
-- tables, so a catalog missing any of them is not the current
-- published shape. Intermediate compiler shapes (member tables
-- before the activity producers attach) keep validating through
-- assertEncounterCatalog above; only final attestation and cache
-- readiness require completeness here.
function BattleDataSchema.assertEncounterCatalogComplete(compiled)
  BattleDataSchema.assertEncounterCatalog(compiled)
  local context = {}
  if compiled.bugContest == nil then
    fail("BATTLE_DATA_INVALID", "encounter catalog requires its bug-contest tables", context)
  end
  if compiled.safari == nil then
    fail("BATTLE_DATA_INVALID", "encounter catalog requires its safari tables", context)
  end
  if compiled.pokeathlonTeams == nil then
    fail("BATTLE_DATA_INVALID", "encounter catalog requires its pokeathlon teams", context)
  end
  return true
end

return BattleDataSchema
