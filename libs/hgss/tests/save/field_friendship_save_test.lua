-- Strict persisted record for the retail friendship step counter: the
-- 0..127 phase that fires the whole-party friendship tick every 128th
-- committed step. The bucket carries exactly its schema and the counter,
-- rejects malformed records without repairing them, and round-trips
-- through capture/restore. Pure domain code.

local Assert = require("tests.support.Assert")
local FieldFriendshipSave = require("libs.hgss.src.save.FieldFriendshipSave")

local T = { metadata = { capabilities = {} }, tests = {} }

-- Valid buckets round-trip: the defined initial phase, a phased restore,
-- a missing bucket defaulting to phase zero, and capture output
-- restoring exactly.
function T.tests.valid_buckets_restore_and_round_trip()
  Assert.deepEqual(
    FieldFriendshipSave.initial(),
    { schema = FieldFriendshipSave.SCHEMA, steps = 0 },
    "new records start on friendship phase zero"
  )
  local phased = FieldFriendshipSave.restore({ schema = FieldFriendshipSave.SCHEMA, steps = 127 })
  Assert.equal(phased.steps, 127)
  local defaulted = FieldFriendshipSave.restore(nil)
  Assert.equal(defaulted.steps, 0, "pre-friendship saves resume without shifting the cadence")
  Assert.deepEqual(defaulted, FieldFriendshipSave.initial(), "the default is the initial record")
  local owner = {
    capture = function()
      return { steps = 64 }
    end,
  }
  local record = FieldFriendshipSave.capture(owner)
  Assert.equal(record.steps, 64)
  Assert.equal(record.schema, FieldFriendshipSave.SCHEMA)
  Assert.deepEqual(FieldFriendshipSave.restore(record), record, "capture output restores exactly")
end

-- Malformed buckets fail validation without repair: out-of-range or
-- non-integer counters, schema mismatches, unknown fields, and non-tables.
function T.tests.malformed_counters_fail_without_repair()
  for _, steps in ipairs({ -1, 128, 1.5, "64" }) do
    local ok = pcall(FieldFriendshipSave.restore, { schema = FieldFriendshipSave.SCHEMA, steps = steps })
    Assert.isFalse(ok, "steps " .. tostring(steps) .. " must fail validation")
  end
  local okSchema = pcall(FieldFriendshipSave.restore, { schema = "bogus", steps = 0 })
  Assert.isFalse(okSchema, "schema mismatches must fail validation")
  local okField = pcall(FieldFriendshipSave.restore, { schema = FieldFriendshipSave.SCHEMA, steps = 0, extra = 1 })
  Assert.isFalse(okField, "unknown fields must fail validation")
  local okTable = pcall(FieldFriendshipSave.restore, "friendship")
  Assert.isFalse(okTable, "non-table buckets must fail validation")
  local okCapture = pcall(FieldFriendshipSave.capture, {})
  Assert.isFalse(okCapture, "capture without a counter state must fail validation")
end

return T
