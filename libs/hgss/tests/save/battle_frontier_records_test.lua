local Assert = require("tests.support.Assert")
local BattleFrontierRecords = require("libs.hgss.src.save.BattleFrontierRecords")

local T = {}

function T.new_record_owner_starts_with_five_source_counters_and_updates_monotonically()
  local records = BattleFrontierRecords.new()
  Assert.deepEqual(records:bucket(), {
    schema = BattleFrontierRecords.SCHEMA,
    stateVersion = BattleFrontierRecords.STATE_VERSION,
    streaks = { 0, 0, 0, 0, 0 },
    milestoneFlags = { false, false, false, false, false, false },
  })
  records:record(1, 100)
  records:record(2, 120)
  records:record(2, 90)
  Assert.deepEqual(records:bucket().streaks, { 100, 120, 0, 0, 0 })
  records:recordSourceId(8, 100)
  Assert.equal(records:bucket().streaks[5], 100, "source record 8 maps to the fifth stored slot")
  local sourceRecordIds = { 0, 2, 4, 6, 8 }
  for _, sourceRecordId in ipairs(sourceRecordIds) do
    local qualifying = BattleFrontierRecords.new()
    qualifying:recordSourceId(sourceRecordId, 100)
    Assert.isTrue(qualifying:qualifiesForTrainerCardStar(), "record " .. sourceRecordId .. " qualifies alone")
    qualifying:recordSourceId(sourceRecordId, 120)
    Assert.isTrue(
      qualifying:qualifiesForTrainerCardStar(),
      "record " .. sourceRecordId .. " remains qualified above 100"
    )
  end

  local belowThreshold = BattleFrontierRecords.new()
  for _, sourceRecordId in ipairs(sourceRecordIds) do
    belowThreshold:recordSourceId(sourceRecordId, 99)
  end
  Assert.isFalse(belowThreshold:qualifiesForTrainerCardStar())
end

-- The milestone ladder (frontier_field_support.c): nothing waits below
-- a 20-win streak, claiming records each tier in order, and a fully
-- claimed ladder reports no pending milestone at any streak.
function T.milestone_ladder_reads_and_claims_each_tier_in_order()
  local records = BattleFrontierRecords.new()
  records:record(1, 19)
  Assert.equal(records:milestone(), 0, "no milestone waits below twenty wins")
  Assert.equal(records:claimMilestone(), 0)
  records:record(1, 20)
  Assert.equal(records:milestone(), 1, "the twenty-win prize waits")
  Assert.equal(records:claimMilestone(), 1)
  Assert.equal(records:milestone(), 0, "the claimed tier no longer waits below fifty wins")
  records:record(1, 50)
  Assert.equal(records:milestone(), 2, "the fifty-win prize waits")
  Assert.equal(records:claimMilestone(), 2)
  records:record(1, 100)
  Assert.equal(records:milestone(), 3, "the hundred-win prize waits")
  Assert.equal(records:claimMilestone(), 3)
  Assert.equal(records:milestone(), 0, "a fully claimed ladder waits on nothing")
  Assert.equal(records:claimMilestone(), 0)
  local restored = BattleFrontierRecords.restore(records:bucket())
  Assert.equal(restored:milestone(), 0, "claimed tiers survive a save round trip")
  Assert.deepEqual(restored:bucket(), records:bucket())
end

-- The v1 bucket predates the milestone flags: it restores with every
-- claim unclaimed, and the next capture writes the v2 shape.
function T.legacy_v1_bucket_restores_with_unclaimed_milestones()
  local records = BattleFrontierRecords.restore({
    schema = BattleFrontierRecords.LEGACY_V1_SCHEMA,
    stateVersion = BattleFrontierRecords.LEGACY_V1_STATE_VERSION,
    streaks = { 25, 0, 0, 0, 0 },
  })
  Assert.equal(records:milestone(), 1, "the legacy streak still owes its first prize")
  Assert.equal(records:bucket().schema, BattleFrontierRecords.SCHEMA)
  Assert.equal(records:bucket().stateVersion, BattleFrontierRecords.STATE_VERSION)
end

function T.restoration_rejects_missing_or_malformed_record_counters()
  local ok, err = pcall(BattleFrontierRecords.restore, {})
  Assert.isFalse(ok)
  Assert.isTrue(tostring(err):find("schema", 1, true) ~= nil)

  ok = pcall(BattleFrontierRecords.restore, {
    schema = BattleFrontierRecords.SCHEMA,
    stateVersion = BattleFrontierRecords.STATE_VERSION,
    streaks = { 100, 100, -1, 100, 100 },
  })
  Assert.isFalse(ok)
end

return { tests = T }
