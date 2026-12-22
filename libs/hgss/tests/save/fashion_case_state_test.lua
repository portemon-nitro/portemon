-- Fashion Case accessory quantities are a strict copied save value.

local Assert = require("tests.support.Assert")
local FashionCaseState = require("libs.hgss.src.save.FashionCaseState")

local T = {}

function T.accessory_caps_capture_and_restore_are_exact()
  local state = FashionCaseState.new(FashionCaseState.empty())
  for _ = 1, 9 do
    Assert.isTrue(state:tryAdd(0))
  end
  Assert.isFalse(state:tryAdd(0))
  Assert.isTrue(state:tryAdd(61))
  Assert.isFalse(state:tryAdd(61))

  local captured = state:capture()
  local restored = FashionCaseState.new(captured)
  Assert.equal(restored:quantity(0), 9)
  Assert.equal(restored:quantity(61), 1)
  captured.counts[1] = 0
  Assert.equal(state:quantity(0), 9, "captures do not alias live quantities")
end

function T.trusted_restore_takes_ownership_without_revalidation()
  local state = FashionCaseState.new(FashionCaseState.empty())
  for _ = 1, 9 do
    Assert.isTrue(state:tryAdd(0))
  end
  Assert.isTrue(state:tryAdd(61))
  local snapshot = state:capture()

  local calls = 0
  local original = FashionCaseState.validate
  FashionCaseState.validate = function(...)
    calls = calls + 1
    return original(...)
  end
  local ok, restored = pcall(FashionCaseState.new, snapshot)
  FashionCaseState.validate = original
  Assert.isTrue(ok, "trusted Fashion Case restore succeeds")
  Assert.equal(calls, 0, "trusted Fashion Case restore must not revalidate owner state")
  Assert.deepEqual(restored:capture(), snapshot, "restored quantities capture back to the snapshot")
  Assert.equal(restored:quantity(0), 9)
  Assert.equal(restored:quantity(61), 1)
  Assert.isFalse(restored:tryAdd(0), "accessory caps still bind restored state")
  Assert.isFalse(restored:tryAdd(61))
end

function T.giving_accessories_clamps_to_source_caps_and_reports_fit()
  local state = FashionCaseState.new(FashionCaseState.empty())
  Assert.isTrue(state:canGiveAccessory(0, 9), "a stackable accessory can receive up to nine")
  Assert.isFalse(state:canGiveAccessory(0, 10), "a stackable accessory refuses beyond nine")
  Assert.isTrue(state:canGiveAccessory(61, 1), "a unique accessory can receive one")
  Assert.isFalse(state:canGiveAccessory(61, 2), "a unique accessory refuses beyond one")
  state:giveAccessory(0, 12)
  Assert.equal(state:quantity(0), 9, "Giving a stackable accessory clamps to its cap")
  state:giveAccessory(61, 4)
  Assert.equal(state:quantity(61), 1, "Giving a unique accessory clamps to one")
  Assert.isTrue(state:hasAccessoryCount(0, 9), "the owned count reaches its threshold")
  Assert.isFalse(state:hasAccessoryCount(0, 10), "the owned count stays below a larger threshold")
  Assert.isTrue(state:hasAccessoryCount(61, 1), "the unique accessory count reaches one")
  Assert.isFalse(state:hasAccessoryCount(62, 1), "an unowned accessory stays below one")
end

function T.contest_backgrounds_record_each_receipt_order_once()
  local state = FashionCaseState.new(FashionCaseState.empty())
  Assert.isFalse(state:hasWallpaper(0), "a fresh Fashion Case owns no contest backgrounds")
  Assert.equal(state:wallpaperOrder(0), 18, "an unowned background carries the source none sentinel")
  state:giveContestBackground(0)
  state:giveContestBackground(3)
  state:giveContestBackground(0)
  Assert.isTrue(state:hasWallpaper(0), "a granted background is owned")
  Assert.isTrue(state:hasWallpaper(3), "a second granted background is owned")
  Assert.isFalse(state:hasWallpaper(1), "an ungranted background stays unowned")
  Assert.equal(state:wallpaperOrder(0), 0, "the first background records receipt order zero")
  Assert.equal(state:wallpaperOrder(3), 1, "the second distinct background records receipt order one")
  local captured = state:capture()
  local restored = FashionCaseState.new(captured)
  Assert.deepEqual(restored:capture(), captured, "wallpaper receipt order round-trips through capture")
  captured.wallpapers[1] = 18
  Assert.isTrue(state:hasWallpaper(0), "captures do not alias live wallpaper orders")
end

function T.v1_records_migrate_to_empty_wallpapers_and_preserve_counts()
  local legacy = { schema = "hgss-fashion-case-v1", counts = FashionCaseState.empty().counts }
  legacy.counts[1] = 9
  legacy.counts[62] = 1
  local migrated = FashionCaseState.validate(legacy)
  Assert.equal(migrated.schema, "hgss-fashion-case-v2", "v1 records advance to the wallpapers schema")
  Assert.equal(migrated.counts[1], 9, "legacy stackable quantities survive migration")
  Assert.equal(migrated.counts[62], 1, "legacy unique quantities survive migration")
  for backgroundId = 0, 17 do
    Assert.equal(migrated.wallpapers[backgroundId + 1], 18, "migrated backgrounds start unowned")
  end
  local restored = FashionCaseState.new(legacy)
  Assert.equal(restored:quantity(0), 9, "trusted v1 restore migrates its quantities")
  Assert.isFalse(restored:hasWallpaper(0), "trusted v1 restore owns no background")
end

local function fixedRng(rolls)
  local index = 0
  return {
    nextInt = function(_, maxExclusive)
      index = index + 1
      local roll = assert(rolls[index], "unexpected RNG draw")
      assert(roll >= 0 and roll < maxExclusive, "RNG roll must stay below the requested bound")
      return roll
    end,
  }
end

function T.taking_accessories_follows_the_source_stack_and_unique_rules()
  local state = FashionCaseState.new(FashionCaseState.empty())
  state:giveAccessory(0, 8)
  state:takeAccessory(0, 3)
  Assert.equal(state:quantity(0), 5, "a stackable accessory subtracts the requested quantity")
  state:takeAccessory(0, 9)
  Assert.equal(state:quantity(0), 0, "a stackable accessory floors at zero")
  state:giveAccessory(61, 1)
  state:takeAccessory(61, 0)
  Assert.equal(state:quantity(61), 0, "a unique accessory clears regardless of quantity like the source")
end

function T.gift_and_backdrop_helpers_match_the_source_domains()
  local state = FashionCaseState.new(FashionCaseState.empty())
  local giftAccessories = {
    47,
    56,
    57,
    58,
    59,
    60,
    61,
    62,
    63,
    64,
    65,
    66,
    67,
    68,
    69,
    70,
    71,
    72,
    73,
    74,
    75,
    76,
    77,
    78,
    79,
    80,
    81,
    82,
    83,
    84,
    85,
    86,
    87,
    88,
    89,
    90,
    91,
    95,
    96,
  }
  Assert.isFalse(state:giftAccessoriesFull(), "a fresh Fashion Case still has gift accessories to hand out")
  Assert.equal(state:getRandomGiftAccessory(fixedRng({ 0 })), 47, "the first gift draw picks the first gift accessory")
  Assert.equal(state:getRandomGiftAccessory(fixedRng({ 38 })), 96, "the last gift draw picks the last gift accessory")
  for _, accessoryId in ipairs(giftAccessories) do
    state:giveAccessory(accessoryId, 9)
  end
  Assert.isTrue(state:giftAccessoriesFull(), "every source gift accessory at cap closes the gift pool")

  Assert.isFalse(state:hasAllBackdrops(), "a fresh Fashion Case owns none of the fourteen gift backdrops")
  for backgroundId = 0, 13 do
    state:giveContestBackground(backgroundId)
  end
  Assert.isTrue(state:hasAllBackdrops(), "the first fourteen backgrounds complete the gift backdrop set")
  Assert.isFalse(state:hasWallpaper(14), "the fifteenth background stays outside the gift set")
  Assert.throws(function()
    state:getRandomMissingBackdrop(fixedRng({ 0 }))
  end, "a complete gift backdrop set has no missing backdrop to draw")

  local missingState = FashionCaseState.new(FashionCaseState.empty())
  missingState:giveContestBackground(0)
  missingState:giveContestBackground(2)
  Assert.equal(
    missingState:getRandomMissingBackdrop(fixedRng({ 0 })),
    1,
    "the first missing draw skips owned backgrounds ascending"
  )
  Assert.equal(
    missingState:getRandomMissingBackdrop(fixedRng({ 11 })),
    13,
    "the last missing draw reaches the final gift backdrop"
  )
end

function T.random_givable_accessories_scan_only_the_source_window()
  local state = FashionCaseState.new(FashionCaseState.empty())
  Assert.equal(state:getRandomGivableAccessory(fixedRng({ 0 })), 34, "the first givable draw starts at accessory 34")
  Assert.equal(state:getRandomGivableAccessory(fixedRng({ 15 })), 49, "the last givable draw ends at accessory 49")
  state:giveAccessory(34, 9)
  Assert.equal(
    state:getRandomGivableAccessory(fixedRng({ 0 })),
    35,
    "a full accessory is skipped without consuming another draw"
  )
  for accessoryId = 35, 49 do
    state:giveAccessory(accessoryId, 9)
  end
  local noDraw = {
    nextInt = function()
      error("an exhausted givable window must not roll")
    end,
  }
  Assert.equal(
    state:getRandomGivableAccessory(noDraw),
    0xFFFF,
    "an exhausted givable window writes the source none sentinel"
  )
end

function T.validation_rejects_wrong_shape_and_quantities()
  local cases = {
    function(record)
      record.schema = "old-fashion-case"
    end,
    function(record)
      record.extra = true
    end,
    function(record)
      record.counts[100] = nil
    end,
    function(record)
      record.counts[101] = 0
    end,
    function(record)
      record.counts[1] = -1
    end,
    function(record)
      record.counts[1] = 0.5
    end,
    function(record)
      record.counts[1] = 10
    end,
    function(record)
      record.counts[62] = 2
    end,
    function(record)
      record.wallpapers[18] = nil
    end,
    function(record)
      record.wallpapers[19] = 18
    end,
    function(record)
      record.wallpapers[1] = 19
    end,
    function(record)
      record.wallpapers[1] = 1
    end,
    function(record)
      record.wallpapers[1] = 0
      record.wallpapers[2] = 0
    end,
  }
  for _, corrupt in ipairs(cases) do
    local malformed = FashionCaseState.empty()
    corrupt(malformed)
    Assert.throws(function()
      FashionCaseState.validate(malformed)
    end)
  end
end

return { tests = T }
