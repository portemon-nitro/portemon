-- Strict persisted state for the retail friendship step counter: the
-- 0..127 phase behind the whole-party friendship tick every 128th
-- committed step. The bucket carries exactly its schema and the counter,
-- rejects malformed records without repairing them, and round-trips
-- through capture/restore. A missing bucket restores to the defined
-- initial phase so pre-friendship saves resume without shifting the
-- cadence. Pure domain module: no love dependency.

local Errors = require("libs.errors.src.Errors")
local GameSaveErrors = require("libs.hgss.src.save.GameSaveErrors")

---@class FieldFriendshipSave
local FieldFriendshipSave = {}

FieldFriendshipSave.SCHEMA = "hgss-field-friendship-v1"

---@param message string
---@param context table<string, unknown>?
local function fail(message, context)
  Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, message, context or {})
end

---@return table<string, unknown> the defined initial phase
function FieldFriendshipSave.initial()
  return { schema = FieldFriendshipSave.SCHEMA, steps = 0 }
end

---@param bucket unknown
---@return table<string, unknown> canonical detached shape
local function checkShape(bucket)
  if type(bucket) ~= "table" then
    fail("field friendship bucket must be a table", {})
  end
  assert(type(bucket) == "table", "shape validation reads the bucket record")
  if bucket.schema ~= FieldFriendshipSave.SCHEMA then
    fail("field friendship schema must be " .. FieldFriendshipSave.SCHEMA, { schema = bucket.schema })
  end
  if type(bucket.steps) ~= "number" or bucket.steps % 1 ~= 0 or bucket.steps < 0 or bucket.steps > 127 then
    fail("field friendship steps must be an integer in 0..127", { steps = bucket.steps })
  end
  for key in pairs(bucket) do
    if key ~= "schema" and key ~= "steps" then
      fail("field friendship bucket has an unknown field", { field = key })
    end
  end
  return { schema = FieldFriendshipSave.SCHEMA, steps = bucket.steps }
end

-- Restores a bucket for loading: a missing bucket yields the defined
-- initial phase, a present bucket validates exactly.
---@param bucket table<string, unknown>?
---@return table<string, unknown> canonical detached record
function FieldFriendshipSave.restore(bucket)
  if bucket == nil then
    return FieldFriendshipSave.initial()
  end
  return checkShape(bucket)
end

-- Captures a bucket from a state owner exposing the persistable counter.
-- Only the 0..127 phase persists.
---@param state table<string, unknown>
---@return table<string, unknown>
function FieldFriendshipSave.capture(state)
  if type(state) ~= "table" or type(state.capture) ~= "function" then
    fail("field friendship capture needs a counter state", {})
  end
  assert(type(state) == "table", "capture reads the state owner")
  local captured = state:capture()
  if type(captured) ~= "table" then
    fail("field friendship capture carries no state", {})
  end
  assert(type(captured) == "table", "capture reads the persistable fields")
  return checkShape({ schema = FieldFriendshipSave.SCHEMA, steps = captured.steps })
end

return FieldFriendshipSave
