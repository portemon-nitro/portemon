-- Validation for composed item catalog roots. The shape contract mirrors
-- the generated item asset catalog, with two deliberate policy differences:
-- native identities are optional (custom entries resolve semantically with
-- no numeric identity) and no full native-range coverage is required.
-- Declared native identities must still be unique integers in 0..536,
-- pocket definitions and display names keep their exact source contract,
-- and pocket-gated machine and berry identities apply unchanged. The strict
-- generated-asset validator is untouched: this schema never validates
-- ROM-produced roots.

local Errors = require("libs.errors.src.Errors")
local Validate = require("libs.assets.src.Validate")
local ItemAssetSchema = require("libs.assets.src.ItemAssetSchema")
local BattleDataSchema = require("libs.assets.src.battle.BattleDataSchema")

---@class ResolvedItemSchema
local ResolvedItemSchema = {}

-- Pocket definitions are the schema-owned source contract, shared rather
-- than recopied so the two validators cannot drift apart.
ResolvedItemSchema.POCKETS = ItemAssetSchema.POCKETS
ResolvedItemSchema.MIN_NATIVE_ID = ItemAssetSchema.MIN_NATIVE_ID
ResolvedItemSchema.MAX_NATIVE_ID = ItemAssetSchema.MAX_NATIVE_ID
ResolvedItemSchema.MAX_MOVE_NATIVE_ID = ItemAssetSchema.MAX_MOVE_NATIVE_ID

local function fail(message, context)
  Errors.raise("ITEM_RESOLVED_INVALID", message, context or {})
end

---@param record table<string, unknown>
---@param allowed table<string, boolean>
---@param context table<string, unknown>
local function checkKeys(record, allowed, context)
  for key in pairs(record) do
    if allowed[key] == nil then
      fail("unknown field " .. tostring(key), context)
    end
  end
end

---@param value unknown
---@param context table<string, unknown>
---@param field string
local function checkText(value, context, field)
  if type(value) ~= "string" or value == "" then
    fail(field .. " must be a non-empty string", context)
  end
end

---@param value unknown
---@param context table<string, unknown>
---@param field string
local function checkBoolean(value, context, field)
  if type(value) ~= "boolean" then
    fail(field .. " must be a boolean", context)
  end
end

---@param value unknown
---@param low integer
---@param high integer
---@param context table<string, unknown>
---@param field string
local function checkInteger(value, low, high, context, field)
  if type(value) ~= "number" or value % 1 ~= 0 or value < low or value > high then
    fail(field .. " must be an integer in " .. low .. ".." .. high, context)
  end
end

local EV_STATS = {
  hp = true,
  attack = true,
  defense = true,
  speed = true,
  specialAttack = true,
  specialDefense = true,
}

local DEFERRED_REASONS = {
  level_up = true,
  evolution = true,
  battle_only = true,
  mail = true,
  form_change = true,
}

---@param key string
---@param value table<string, unknown>
---@param context table<string, unknown>
local function assertFriendship(key, value, context)
  if value == nil then
    return
  end
  if type(value) ~= "table" then
    fail("item " .. key .. " partyUse friendship must be a record", context)
  end
  checkKeys(value, { lo = true, med = true, hi = true }, context)
  checkInteger(value.lo, -255, 255, context, "item " .. key .. " friendship lo")
  checkInteger(value.med, -255, 255, context, "item " .. key .. " friendship med")
  checkInteger(value.hi, -255, 255, context, "item " .. key .. " friendship hi")
end

---@param key string
---@param value integer
---@param context table<string, unknown>
local function assertMood(key, value, context)
  if value == nil then
    return
  end
  checkInteger(value, -127, 127, context, "item " .. key .. " partyUse mood")
end

---@param key string
---@param value table<string, unknown>
---@param context table<string, unknown>
local function assertMedicine(key, value, context)
  checkKeys(
    value,
    { kind = true, cures = true, restore = true, revive = true, friendship = true, mood = true },
    context
  )
  if type(value.cures) ~= "table" then
    fail("item " .. key .. " partyUse cures must be a record", context)
  end
  checkKeys(value.cures, { sleep = true, poison = true, burn = true, freeze = true, paralysis = true }, context)
  for _, cure in ipairs({ "sleep", "poison", "burn", "freeze", "paralysis" }) do
    checkBoolean(value.cures[cure], context, "item " .. key .. " cure " .. cure)
  end
  if value.restore ~= nil then
    if type(value.restore) ~= "table" then
      fail("item " .. key .. " partyUse restore must be a record", context)
    end
    checkKeys(value.restore, { kind = true, amount = true }, context)
    if
      value.restore.kind ~= "fixed"
      and value.restore.kind ~= "full"
      and value.restore.kind ~= "half"
      and value.restore.kind ~= "quarter"
    then
      fail("item " .. key .. " restore kind must be fixed, full, half or quarter", context)
    end
    if value.restore.kind == "fixed" then
      checkInteger(value.restore.amount, 1, 999, context, "item " .. key .. " restore amount")
    elseif value.restore.amount ~= nil then
      fail("item " .. key .. " non-fixed restore carries no amount", context)
    end
  end
  if value.revive ~= "none" and value.revive ~= "single" then
    fail("item " .. key .. " revive must be none or single", context)
  end
  assertFriendship(key, value.friendship, context)
  assertMood(key, value.mood, context)
end

---@param key string
---@param value table<string, unknown>
---@param context table<string, unknown>
local function assertPp(key, value, context)
  checkKeys(
    value,
    { kind = true, target = true, restore = true, boost = true, friendship = true, mood = true },
    context
  )
  if value.target ~= "one" and value.target ~= "all" then
    fail("item " .. key .. " power-point target must be one or all", context)
  end
  if value.restore ~= nil and value.boost ~= nil then
    fail("item " .. key .. " carries both restore and boost", context)
  end
  if value.restore ~= nil then
    if value.restore ~= "full" then
      checkInteger(value.restore, 1, 126, context, "item " .. key .. " restore")
    end
  elseif value.boost ~= nil then
    checkInteger(value.boost, 1, 3, context, "item " .. key .. " boost")
  else
    fail("item " .. key .. " carries no power-point operation", context)
  end
  assertFriendship(key, value.friendship, context)
  assertMood(key, value.mood, context)
end

---@param key string
---@param value table<string, unknown>
---@param context table<string, unknown>
local function assertEv(key, value, context)
  checkKeys(value, { kind = true, changes = true, friendship = true, mood = true }, context)
  if type(value.changes) ~= "table" or #value.changes == 0 then
    fail("item " .. key .. " partyUse changes must be a non-empty array", context)
  end
  for index, change in ipairs(value.changes) do
    if type(change) ~= "table" then
      fail("item " .. key .. " change " .. index .. " must be a record", context)
    end
    checkKeys(change, { stat = true, delta = true }, context)
    if EV_STATS[change.stat] ~= true then
      fail("item " .. key .. " change " .. index .. " names an unknown stat", context)
    end
    checkInteger(change.delta, -100, 100, context, "item " .. key .. " change " .. index .. " delta")
    if change.delta == 0 then
      fail("item " .. key .. " change " .. index .. " delta must not be zero", context)
    end
  end
  assertFriendship(key, value.friendship, context)
  assertMood(key, value.mood, context)
end

---@param key string
---@param value table<string, unknown>
---@param context table<string, unknown>
local function assertPartyUse(key, value, context)
  if type(value) ~= "table" then
    fail("item " .. key .. " partyUse must be a record", context)
  end
  if value.kind == "none" then
    checkKeys(value, { kind = true }, context)
  elseif value.kind == "medicine" then
    assertMedicine(key, value, context)
  elseif value.kind == "pp" then
    assertPp(key, value, context)
  elseif value.kind == "ev" then
    assertEv(key, value, context)
  elseif value.kind == "revive_all" then
    checkKeys(value, { kind = true }, context)
  elseif value.kind == "machine" then
    checkKeys(value, { kind = true }, context)
  elseif value.kind == "deferred" then
    checkKeys(value, { kind = true, reason = true, friendship = true, mood = true }, context)
    if DEFERRED_REASONS[value.reason] ~= true then
      fail("item " .. key .. " deferral names an unknown reason", context)
    end
    if value.friendship ~= nil and value.reason ~= "level_up" then
      fail("item " .. key .. " only a level-up deferral carries friendship", context)
    end
    if value.mood ~= nil and value.reason ~= "level_up" and value.reason ~= "battle_only" then
      fail("item " .. key .. " only a level-up or battle-only deferral carries mood", context)
    end
    assertFriendship(key, value.friendship, context)
    assertMood(key, value.mood, context)
  else
    fail("item " .. key .. " partyUse kind must be a closed effect kind", context)
  end
end

---@param key string
---@param value table<string, unknown>
---@param context table<string, unknown>
-- Direct in-place field use, validated when present so catalogs produced
-- before the field-use import stay valid. Mirrors the generated asset
-- shape: repels arm the roamer counter, flutes set the encounter flute,
-- honey triggers Sweet Scent.
local function assertDirectUse(key, value, context)
  if type(value) ~= "table" then
    fail("item " .. key .. " directUse must be a record", context)
  end
  if value.kind == "repel" then
    checkKeys(value, { kind = true, steps = true }, context)
    checkInteger(value.steps, 1, 255, context, "item " .. key .. " repel steps")
  elseif value.kind == "flute" then
    checkKeys(value, { kind = true, flute = true }, context)
    if value.flute ~= "black" and value.flute ~= "white" then
      fail("item " .. key .. " flute must be black or white", context)
    end
  elseif value.kind == "honey" then
    checkKeys(value, { kind = true }, context)
  else
    fail("item " .. key .. " directUse kind must be repel, flute or honey", context)
  end
end

local function assertFling(key, value, context)
  if type(value) ~= "table" then
    fail("item " .. key .. " fling must be a record", context)
  end
  checkKeys(value, { effect = true, power = true }, context)
  checkInteger(value.effect, 0, 255, context, "item " .. key .. " fling effect")
  checkInteger(value.power, 0, 255, context, "item " .. key .. " fling power")
end

---@param key string
---@param value table<string, unknown>
---@param context table<string, unknown>
local function assertNaturalGift(key, value, context)
  if type(value) ~= "table" then
    fail("item " .. key .. " naturalGift must be a record", context)
  end
  checkKeys(value, { power = true, typeId = true, type = true }, context)
  checkInteger(value.power, 0, 255, context, "item " .. key .. " natural-gift power")
  checkInteger(value.typeId, 0, 31, context, "item " .. key .. " natural-gift typeId")
  if value.type ~= nil then
    BattleDataSchema.assertTypeKey(value.type, context, "item " .. key .. " natural-gift type")
  end
end

---@param value unknown
---@return boolean
local function isFiniteInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

---@param key string
---@param record table<string, unknown>
---@param pockets table<string, unknown>
---@param context table<string, unknown>
local function assertItem(key, record, pockets, context)
  if type(key) ~= "string" or key == "" then
    fail("item keys must be non-empty strings", context)
  end
  if type(record) ~= "table" then
    fail("item " .. key .. " must be a record", context)
  end
  -- Composed records may carry mod metadata beyond the engine-known
  -- fields; every known field below stays typed and no unknown field is
  -- ever read as engine behavior.
  -- Custom entries carry no numeric identity; declared identities stay in
  -- the native range and unique across the catalog.
  if record.nativeId ~= nil then
    checkInteger(
      record.nativeId,
      ResolvedItemSchema.MIN_NATIVE_ID,
      ResolvedItemSchema.MAX_NATIVE_ID,
      context,
      "item " .. key .. " nativeId"
    )
  end
  checkText(record.name, context, "item " .. key .. " name")
  checkText(record.nameIndefinite, context, "item " .. key .. " nameIndefinite")
  checkText(record.namePlural, context, "item " .. key .. " namePlural")
  -- Source prices ride the native catalog; custom entries may omit the
  -- price or price above the source u16 domain, while declared native
  -- prices stay in the source u16 domain and ordinary native serialization
  -- remains bounded.
  if record.price ~= nil then
    if record.nativeId ~= nil then
      checkInteger(record.price, 0, 65535, context, "item " .. key .. " price")
    elseif not isFiniteInteger(record.price) or record.price < 0 then
      fail("item " .. key .. " price must be a finite non-negative integer", context)
    end
  end
  if type(record.description) ~= "string" then
    fail("item " .. key .. " description must be a string", context)
  end
  if type(record.pocket) ~= "string" or record.pocket == "" then
    fail("item " .. key .. " pocket must be a non-empty string", context)
  end
  if pockets[record.pocket] == nil then
    fail("item " .. key .. " has an unknown pocket", context)
  end
  checkBoolean(record.preventToss, context, "item " .. key .. " preventToss")
  checkBoolean(record.selectable, context, "item " .. key .. " selectable")
  checkBoolean(record.isBall, context, "item " .. key .. " isBall")
  checkBoolean(record.friendshipBoost, context, "item " .. key .. " friendshipBoost")
  checkText(record.icon, context, "item " .. key .. " icon")
  checkBoolean(record.isHm, context, "item " .. key .. " isHm")
  checkBoolean(record.canHold, context, "item " .. key .. " canHold")
  if
    record.heldFormEffect ~= "none"
    and record.heldFormEffect ~= "arceus_plate"
    and record.heldFormEffect ~= "griseous_orb"
  then
    fail("item " .. key .. " heldFormEffect must be none, arceus_plate or griseous_orb", context)
  end
  assertPartyUse(key, record.partyUse, context)
  if record.fieldUseFunc ~= nil then
    checkInteger(record.fieldUseFunc, 0, 255, context, "item " .. key .. " fieldUseFunc")
  end
  if record.directUse ~= nil then
    assertDirectUse(key, record.directUse, context)
  end
  if record.heldBehavior ~= nil then
    BattleDataSchema.assertBehaviorRef(record.heldBehavior, context, "item " .. key .. " heldBehavior")
  end
  if record.fling ~= nil then
    assertFling(key, record.fling, context)
  end
  if record.naturalGift ~= nil then
    assertNaturalGift(key, record.naturalGift, context)
  end
  if record.pocket == "tmhm" then
    checkInteger(
      record.tmhmMoveNativeId,
      0,
      ResolvedItemSchema.MAX_MOVE_NATIVE_ID,
      context,
      "item " .. key .. " tmhmMoveNativeId"
    )
  elseif record.tmhmMoveNativeId ~= nil then
    fail("item " .. key .. " carries a move identity outside the TM/HM pocket", context)
  end
  if record.pocket == "berries" then
    checkText(record.berryNameSingular, context, "item " .. key .. " berryNameSingular")
    checkText(record.berryNamePlural, context, "item " .. key .. " berryNamePlural")
  else
    if record.berryNameSingular ~= nil or record.berryNamePlural ~= nil then
      fail("item " .. key .. " carries berry names outside the berry pocket", context)
    end
  end
end

---@param items table<string, table<string, unknown>>
---@param context table<string, unknown>
local function collectNativeIds(items, context)
  local ids = {}
  for key, record in pairs(items) do
    local id = record.nativeId
    if id ~= nil then
      if ids[id] then
        fail("duplicate item native identity " .. tostring(id), context)
      end
      ids[id] = key
    end
  end
end

---@param key string
---@param definition table<string, unknown>
---@param context table<string, unknown>
local function assertCustomPocket(key, definition, context)
  if type(key) ~= "string" or key == "" then
    fail("pocket keys must be non-empty strings", context)
  end
  if type(definition) ~= "table" then
    fail("pocket " .. key .. " must be a record", context)
  end
  if definition.nativeId ~= nil then
    fail("pocket " .. key .. " carries a native identity outside the source pockets", context)
  end
  if not isFiniteInteger(definition.capacity) or definition.capacity < 1 then
    fail("pocket " .. key .. " capacity must be a finite positive integer", context)
  end
  if not isFiniteInteger(definition.maxQuantity) or definition.maxQuantity < 1 then
    fail("pocket " .. key .. " maxQuantity must be a finite positive integer", context)
  end
  if definition.ordering ~= "manual" and definition.ordering ~= "native_id" then
    fail("pocket " .. key .. " ordering must be manual or native_id", context)
  end
end

---@param pockets table<string, unknown>
---@param context table<string, unknown>
local function assertPockets(pockets, context)
  if type(pockets) ~= "table" then
    fail("pockets must be a record", context)
  end
  for key, definition in pairs(pockets) do
    local expected = ResolvedItemSchema.POCKETS[key]
    if expected == nil then
      -- Named custom pockets extend the eight source definitions with
      -- finite positive limits and a supported ordering. Mod metadata may
      -- ride on the definition; only the engine-known fields are read.
      assertCustomPocket(key, definition, context)
    else
      assert(expected ~= nil, "the pocket contract carries the validated entry")
      if type(definition) ~= "table" then
        fail("pocket " .. key .. " must be a record", context)
      end
      if
        definition.nativeId ~= expected.nativeId
        or definition.capacity ~= expected.capacity
        or definition.maxQuantity ~= expected.maxQuantity
        or definition.ordering ~= expected.ordering
      then
        fail("pocket " .. key .. " does not match the source pocket contract", context)
      end
    end
  end
  for key in pairs(ResolvedItemSchema.POCKETS) do
    if pockets[key] == nil then
      fail("pocket " .. key .. " is missing", context)
    end
  end
end

---@param pocketNames table<string, unknown>
---@param pockets table<string, unknown>
---@param context table<string, unknown>
local function assertPocketNames(pocketNames, pockets, context)
  if type(pocketNames) ~= "table" then
    fail("pocketNames must be a record", context)
  end
  for key, name in pairs(pocketNames) do
    if pockets[key] == nil then
      fail("unknown pocket name " .. tostring(key), context)
    end
    checkText(name, context, "pocket name " .. key)
  end
  for key in pairs(pockets) do
    if pocketNames[key] == nil then
      fail("pocket name " .. key .. " is missing", context)
    end
  end
end

-- Full composed-catalog validation: shapes plus unique declared native
-- identities. Custom entries without a numeric identity validate like any
-- other entry; nothing is invented for them.
---@param catalog table<string, unknown>
---@return boolean true when the composed catalog is valid
function ResolvedItemSchema.assertCatalog(catalog)
  local context = {}
  if type(catalog) ~= "table" then
    fail("catalog must be a record", context)
  end
  -- Composed roots may carry mod metadata beyond the engine-known
  -- members; every known member below stays typed and versioned.
  if catalog.schema ~= "g4-item-catalog-v7" then
    fail("catalog schema must be g4-item-catalog-v7", context)
  end
  if type(catalog.version) ~= "table" then
    fail("catalog version must be a record", context)
  end
  checkKeys(catalog.version, { id = true, language = true }, context)
  checkText(catalog.version.id, context, "catalog version id")
  checkText(catalog.version.language, context, "catalog version language")
  if type(catalog.items) ~= "table" or Validate.isArray(catalog.items) then
    fail("items must be a keyed record", context)
  end
  if type(catalog.pockets) ~= "table" then
    fail("pockets must be a record", context)
  end
  assert(type(catalog.pockets) == "table", "pockets carry the validated record")
  for key, record in pairs(catalog.items) do
    assertItem(key, record, catalog.pockets, context)
  end
  collectNativeIds(catalog.items, context)
  assertPockets(catalog.pockets, context)
  assertPocketNames(catalog.pocketNames, catalog.pockets, context)
  return true
end

return ResolvedItemSchema
