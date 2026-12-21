-- Strict persisted state for HGSS shop transactions. It stores only the
-- balances, ownership and statistics needed to reproduce mart behavior.

local Aprijuice = require("libs.hgss.src.items.Aprijuice")
local Errors = require("libs.errors.src.Errors")
local GameSaveErrors = require("libs.hgss.src.save.GameSaveErrors")

local MartSave = {}
MartSave.SCHEMA = "g4-mart-save-v3"
-- The historical v3 output identity, pinned so a future schema
-- revision never rewrites what older migration steps produce.
MartSave.V3_SCHEMA = "g4-mart-save-v3"
MartSave.LEGACY_V2_SCHEMA = "g4-mart-save-v2"
MartSave.LEGACY_V1_SCHEMA = "g4-mart-save-v1"

local function invalid(message, context)
  Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, message, context or { bucket = "mart" })
end

local function integer(value, minimum, maximum)
  return type(value) == "number" and value % 1 == 0 and value >= minimum and value <= maximum
end

local JUICE_STATS = { "power", "stamina", "skill", "jump", "speed" }
local JUICE_FIELDS = {
  queue = true,
  flavors = true,
  mildness = true,
  servings = true,
  mixState = true,
  mixProgress = true,
  ageRemainder = true,
}

-- The empty mixer record every new or migrated bucket starts from.
---@return table<string, unknown>
local function emptyJuice()
  return {
    queue = {},
    flavors = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
    mildness = 0,
    servings = 0,
    mixState = 0,
    mixProgress = 0,
    ageRemainder = 0,
  }
end

MartSave.emptyJuice = emptyJuice

-- Validates and copies the nested mixer record against the semantic
-- Apricorn catalog. Queue entries are ordered Apricorn keys; flavors are
-- five 0..63 values; timers are the persisted elapsed step progress and
-- aging remainder, never absolute stamps.
---@param value unknown
---@param catalog table<string, unknown>
---@return table<string, unknown>
local function validateJuice(value, catalog)
  if type(value) ~= "table" then
    invalid("aprijuice state must be a record")
  end
  assert(type(value) == "table")
  for key in pairs(value) do
    if not JUICE_FIELDS[key] then
      invalid("aprijuice state carries an unknown field", { bucket = "mart", field = key })
    end
  end
  local queue = value.queue
  if type(queue) ~= "table" or #queue > Aprijuice.QUEUE_CAPACITY then
    invalid("aprijuice queue must hold at most " .. tostring(Aprijuice.QUEUE_CAPACITY) .. " Apricorns")
  end
  local queueCopy = {}
  for index, key in ipairs(queue) do
    if type(key) ~= "string" or catalog.apricorns[key] == nil then
      invalid("aprijuice queue carries an unknown Apricorn", { bucket = "mart", key = key })
    end
    queueCopy[index] = key
  end
  -- A sparse queue keeps its holes invisible to ipairs; the dense count
  -- check rejects any table whose entries are not exactly 1..n.
  local queued = 0
  for _ in pairs(queue) do
    queued = queued + 1
  end
  if queued ~= #queueCopy then
    invalid("aprijuice queue must be dense")
  end
  local flavors = value.flavors
  if type(flavors) ~= "table" then
    invalid("aprijuice flavors must be a record")
  end
  assert(type(flavors) == "table")
  local flavorCopy = {}
  local flavorCount = 0
  for key, flavor in pairs(flavors) do
    flavorCount = flavorCount + 1
    local known = false
    for _, stat in ipairs(JUICE_STATS) do
      if key == stat then
        known = true
      end
    end
    if not known or not integer(flavor, 0, 63) then
      invalid("aprijuice flavor is out of range", { bucket = "mart", key = key })
    end
    flavorCopy[key] = flavor
  end
  if flavorCount ~= #JUICE_STATS then
    invalid("aprijuice flavors must cover five stats")
  end
  if
    not integer(value.mildness, 0, 255)
    or not integer(value.servings, 0, 3)
    or not integer(value.mixState, 0, 3)
    or not integer(value.mixProgress, 0, 1073741823)
    or not integer(value.ageRemainder, 0, 99)
  then
    invalid("aprijuice mildness, servings, state, or timers are out of range")
  end
  assert(type(value) == "table")
  return {
    queue = queueCopy,
    flavors = flavorCopy,
    mildness = value.mildness,
    servings = value.servings,
    mixState = value.mixState,
    mixProgress = value.mixProgress,
    ageRemainder = value.ageRemainder,
  }
end

local function validateCountMap(value, catalog, maximum, what)
  if type(value) ~= "table" then
    invalid(what .. " must be a map")
  end
  local out = {}
  for key, count in pairs(value) do
    if type(key) ~= "string" or catalog[key] == nil then
      invalid(what .. " contains an unknown key", { bucket = "mart", key = key })
    end
    if not integer(count, 0, maximum) then
      invalid(what .. " count is out of range", { bucket = "mart", key = key })
    end
    if count > 0 then
      out[key] = count
    end
  end
  return out
end

function MartSave.empty()
  local capsules = {}
  for index = 1, 12 do
    capsules[index] = {}
  end
  return {
    schema = MartSave.SCHEMA,
    athletePoints = 0,
    dailyPurchasedMask = 0,
    lastProcessedDay = 0,
    ownedDataCardsMask = 0,
    apricorns = {},
    apricornDayOrdinal = 0,
    apricornHarvestedMask = 0,
    kurtOrder = nil,
    aprijuice = emptyJuice(),
    sealCase = { loose = {}, capsules = capsules },
    statistics = { currencySpent = 0, premierBallsEarned = 0 },
  }
end

local function validateRecord(value, catalog, schema)
  assert(
    type(catalog) == "table" and type(catalog.apricorns) == "table" and type(catalog.seals) == "table",
    "MartSave requires the generated semantic catalog"
  )
  if type(value) ~= "table" or value.schema ~= schema then
    invalid("mart schema is invalid")
  end
  if
    not integer(value.athletePoints, 0, 99999)
    or not integer(value.dailyPurchasedMask, 0, 4095)
    or not integer(value.lastProcessedDay, 0, 3652059)
    or not integer(value.ownedDataCardsMask, 0, 134217727)
  then
    invalid("mart balances, masks, or day ordinal are out of range")
  end
  local current = schema == MartSave.SCHEMA
  local hasKurtEra = schema ~= MartSave.LEGACY_V1_SCHEMA
  local kurtOrder
  if hasKurtEra then
    if not integer(value.apricornDayOrdinal, 0, 3652059) or not integer(value.apricornHarvestedMask, 0, 2147483647) then
      invalid("Apricorn day ordinal or harvested mask is out of range")
    end
    local order = value.kurtOrder
    if order ~= nil then
      if
        type(order) ~= "table"
        or catalog.apricorns[order.apricornKey] == nil
        or not integer(order.quantity, 1, 99)
      then
        invalid("Kurt order is invalid")
      end
      kurtOrder = { apricornKey = order.apricornKey, quantity = order.quantity }
    end
  end
  local sealCase, statistics = value.sealCase, value.statistics
  if type(sealCase) ~= "table" or type(sealCase.capsules) ~= "table" or type(statistics) ~= "table" then
    invalid("seal case and statistics are required")
  end
  if not integer(statistics.currencySpent, 0, 999999999) or not integer(statistics.premierBallsEarned, 0, 999999) then
    invalid("mart statistics are out of range")
  end
  local loose = validateCountMap(sealCase.loose, catalog.seals, 99, "seal case loose")
  local capsules, equipped = {}, {}
  for index = 1, 12 do
    local capsule = sealCase.capsules[index]
    if type(capsule) ~= "table" or #capsule > 8 then
      invalid("capsule is missing or exceeds eight seals", { bucket = "mart", capsule = index })
    end
    capsules[index] = {}
    for slot, placed in ipairs(capsule) do
      if
        type(placed) ~= "table"
        or catalog.seals[placed.key] == nil
        or not integer(placed.x, 0, 255)
        or not integer(placed.y, 0, 255)
      then
        invalid("capsule seal record is invalid", { bucket = "mart", capsule = index, slot = slot })
      end
      equipped[placed.key] = (equipped[placed.key] or 0) + 1
      capsules[index][slot] = { key = placed.key, x = placed.x, y = placed.y }
    end
  end
  for key, count in pairs(equipped) do
    if count + (loose[key] or 0) > 99 then
      invalid("loose and equipped seal count exceeds 99", { bucket = "mart", key = key })
    end
  end
  return {
    schema = schema,
    athletePoints = value.athletePoints,
    dailyPurchasedMask = value.dailyPurchasedMask,
    lastProcessedDay = value.lastProcessedDay,
    ownedDataCardsMask = value.ownedDataCardsMask,
    apricorns = validateCountMap(value.apricorns, catalog.apricorns, 99, "apricorns"),
    apricornDayOrdinal = hasKurtEra and value.apricornDayOrdinal or nil,
    apricornHarvestedMask = hasKurtEra and value.apricornHarvestedMask or nil,
    kurtOrder = kurtOrder,
    aprijuice = current and validateJuice(value.aprijuice, catalog) or nil,
    sealCase = { loose = loose, capsules = capsules },
    statistics = { currencySpent = statistics.currencySpent, premierBallsEarned = statistics.premierBallsEarned },
  }
end

function MartSave.validate(value, catalog)
  local ok, result = pcall(validateRecord, value, catalog, MartSave.SCHEMA)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result
  end
  error(result)
end

-- Historical v1 -> v2 migration, pinned to the v2 successor: the Kurt-era
-- fields initialize empty and no mixer record exists yet. The output is a
-- canonical v2 record, validated as v2, never relabelled as current.
function MartSave.migrateV1(value, catalog)
  local ok, result = pcall(validateRecord, value, catalog, MartSave.LEGACY_V1_SCHEMA)
  if not ok then
    if Errors.is(result) then
      return nil, result
    end
    error(result)
  end
  local migrated = result --[[@as table<string, unknown>]]
  migrated.schema = MartSave.LEGACY_V2_SCHEMA
  migrated.apricornDayOrdinal = 0
  migrated.apricornHarvestedMask = 0
  migrated.kurtOrder = nil
  local okV2, resultV2 = pcall(validateRecord, migrated, catalog, MartSave.LEGACY_V2_SCHEMA)
  if not okV2 then
    if Errors.is(resultV2) then
      return nil, resultV2
    end
    error(resultV2)
  end
  return resultV2
end

-- v2 -> v3 migration: every v2 field survives and the mixer starts from
-- the empty record. The output validates as the current schema.
function MartSave.migrateV2(value, catalog)
  local ok, result = pcall(validateRecord, value, catalog, MartSave.LEGACY_V2_SCHEMA)
  if not ok then
    if Errors.is(result) then
      return nil, result
    end
    error(result)
  end
  local migrated = result --[[@as table<string, unknown>]]
  migrated.schema = MartSave.SCHEMA
  migrated.aprijuice = emptyJuice()
  return MartSave.validate(migrated, catalog)
end

return MartSave
