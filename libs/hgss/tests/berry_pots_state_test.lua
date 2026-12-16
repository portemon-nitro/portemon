-- Live berry pot growth and transactions against the real Bag and stats
-- owners, driven only by synthetic growth facts and injected civil-time
-- samples. Expected values are hand-computed from the retail segment
-- arithmetic, never from a second simulator.

local Assert = require("tests.support.Assert")
local GameStats = require("libs.hgss.src.mons.GameStats")
local GameStatsSave = require("libs.hgss.src.save.GameStatsSave")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local ItemFixture = require("libs.items.tests.item_fixture")

local T = {}

local function berryPotsModule()
  local ok, module = pcall(require, "libs.hgss.src.field.BerryPots")
  if not ok then
    error("the berry pot domain owner is missing", 2)
  end
  return module
end

-- 2024-02-28 12:00:00 as continuous Gregorian seconds from 0001-01-01.
local BASE_SECONDS = 63844718400

local function sample(year, month, day, hour, minute, second)
  return {
    year = year,
    month = month,
    day = day,
    hour = hour,
    minute = minute,
    second = second,
  }
end

local BASE = sample(2024, 2, 28, 12, 0, 0)

-- A sample this many whole minutes after BASE (same civil day arithmetic,
-- with the 2024 leap day and month rollover handled explicitly).
local function laterMinutes(minutes)
  local total = 12 * 60 + minutes
  local dayOffset = math.floor(total / 1440)
  local minuteOfDay = total % 1440
  local day = 28 + dayOffset
  local month = 2
  if day > 29 then
    month = 3
    day = day - 29
  end
  return sample(2024, month, day, math.floor(minuteOfDay / 60), minuteOfDay % 60, 0)
end

local function clearedPot(mulchKey, moisture)
  return {
    berryKey = false,
    stage = 0,
    minutesToNextStage = 0,
    drainMinutes = 0,
    yield = 0,
    regrowthCount = 0,
    moisture = moisture or 0,
    health = 0,
    mulchKey = mulchKey or false,
  }
end

local function potRecord(overrides)
  local pot = clearedPot()
  for key, value in pairs(overrides) do
    pot[key] = value
  end
  return pot
end

local function recordWith(pots, reference)
  local dense = {}
  for index = 1, 4 do
    dense[index] = pots[index] or clearedPot()
  end
  return {
    schema = "hgss-berry-pots-v1",
    stateVersion = 1,
    lastRtcSeconds = reference,
    pots = dense,
  }
end

local function makeWorld()
  local catalog = ItemFixture.makeCatalog()
  local function keyByNative(nativeId)
    return catalog:itemKeyByNativeId(nativeId)
  end
  local world = {
    catalog = catalog,
    bag = HgssBagService.new({ catalog = catalog }),
    stats = GameStats.new({ species = { CHIKORITA = true } }),
    cheri = keyByNative(149),
    pomeg = keyByNative(169),
    sitrus = keyByNative(158),
    oddBerry = keyByNative(150),
    growthMulch = keyByNative(95),
    dampMulch = keyByNative(96),
    stableMulch = keyByNative(97),
    gooeyMulch = keyByNative(98),
    rootFossil = keyByNative(99),
  }
  world.growth = {
    [world.cheri] = { intervalMinutes = 180, drainPerHour = 15, yieldMultiplier = 1 },
    [world.pomeg] = { intervalMinutes = 120, drainPerHour = 35, yieldMultiplier = 2 },
    [world.sitrus] = { intervalMinutes = 900, drainPerHour = 8, yieldMultiplier = 3 },
    [world.oddBerry] = { intervalMinutes = 121, drainPerHour = 7, yieldMultiplier = 2 },
  }
  return world
end

local function stock(world, key, quantity)
  Assert.isTrue(world.bag:add(key, quantity), "setup stocks " .. tostring(key))
end

local function owner(world, record)
  return berryPotsModule().new(record, world.bag, world.stats)
end

local function initializedOwner(world)
  local pots = owner(world, recordWith({}, false))
  Assert.deepEqual(pots:catchUp(BASE, world.growth), {}, "first sample only sets the reference")
  Assert.equal(pots:capture().lastRtcSeconds, BASE_SECONDS)
  return pots
end

local function plant(world, pots, index, key)
  local ok, reason = pots:applyItem(index, "plant", key, world.bag:revision(), world.growth)
  Assert.isTrue(ok, "setup plant refused: " .. tostring(reason))
end

local function fertilize(world, pots, index, key)
  local ok, reason = pots:applyItem(index, "fertilize", key, world.bag:revision(), world.growth)
  Assert.isTrue(ok, "setup fertilize refused: " .. tostring(reason))
end

-- Advances by the stated whole minutes from the resting BASE reference
-- and rebases the reference back to BASE, so each call measures a pure
-- growth delta and later calls stay independent of earlier ones.
local function advance(world, pots, minutes)
  local projections = pots:catchUp(laterMinutes(minutes), world.growth)
  pots:catchUp(BASE, world.growth)
  return projections
end

function T.planting_grows_through_every_stage_at_exact_boundaries()
  local world = makeWorld()
  stock(world, world.cheri, 2)
  local pots = initializedOwner(world)
  plant(world, pots, 0, world.cheri)
  Assert.deepEqual(pots:pot(0), {
    berryKey = world.cheri,
    stage = 1,
    minutesToNextStage = 180,
    drainMinutes = 0,
    yield = 0,
    regrowthCount = 0,
    moisture = 100,
    health = 5,
    mulchKey = false,
  })
  Assert.deepEqual(advance(world, pots, 179), {}, "one minute before sprouting changes no shown stage or soil")
  Assert.deepEqual(
    pots:pot(0),
    potRecord({ berryKey = world.cheri, stage = 1, minutesToNextStage = 1, drainMinutes = 59, moisture = 70, health = 5 })
  )
  Assert.deepEqual(advance(world, pots, 1), { { index = 0, beforeStage = 1, stage = 2, beforeSoil = 2, soil = 2 } })
  Assert.deepEqual(
    pots:pot(0),
    potRecord({ berryKey = world.cheri, stage = 2, minutesToNextStage = 180, moisture = 55, health = 5 })
  )
  Assert.deepEqual(advance(world, pots, 180), { { index = 0, beforeStage = 2, stage = 3, beforeSoil = 2, soil = 1 } })
  Assert.deepEqual(
    pots:pot(0),
    potRecord({ berryKey = world.cheri, stage = 3, minutesToNextStage = 180, moisture = 10, health = 5 })
  )
  Assert.deepEqual(advance(world, pots, 180), { { index = 0, beforeStage = 3, stage = 4, beforeSoil = 1, soil = 0 } })
  Assert.deepEqual(
    pots:pot(0),
    potRecord({ berryKey = world.cheri, stage = 4, minutesToNextStage = 180, moisture = 0, health = 3 })
  )
  Assert.deepEqual(advance(world, pots, 180), { { index = 0, beforeStage = 4, stage = 5, beforeSoil = 0, soil = 0 } })
  Assert.deepEqual(
    pots:pot(0),
    potRecord({ berryKey = world.cheri, stage = 5, minutesToNextStage = 720, yield = 2, moisture = 0, health = 0 })
  )
  for index = 1, 3 do
    Assert.deepEqual(pots:pot(index), clearedPot(), " untouched pots stay cleared")
  end
  Assert.equal(world.bag:quantity(world.cheri), 1, "planting took exactly one berry")
  Assert.equal(world.stats:bucket().berriesPlanted, 1)
  Assert.equal(world.stats:score(), 0, "planting awards no score")
end

function T.watering_wets_the_soil_without_resetting_the_partial_drain_hour()
  local world = makeWorld()
  stock(world, world.cheri, 1)
  local pots = initializedOwner(world)
  plant(world, pots, 0, world.cheri)
  advance(world, pots, 90)
  Assert.deepEqual(
    pots:pot(0),
    potRecord({
      berryKey = world.cheri,
      stage = 1,
      minutesToNextStage = 90,
      drainMinutes = 30,
      moisture = 85,
      health = 5,
    })
  )
  local bagRevision = world.bag:revision()
  local statsBucket = world.stats:bucket()
  pots:water(0)
  Assert.deepEqual(
    pots:pot(0),
    potRecord({
      berryKey = world.cheri,
      stage = 1,
      minutesToNextStage = 90,
      drainMinutes = 30,
      moisture = 100,
      health = 5,
    }),
    "watering restores moisture only"
  )
  advance(world, pots, 30)
  Assert.deepEqual(
    pots:pot(0),
    potRecord({ berryKey = world.cheri, stage = 1, minutesToNextStage = 60, moisture = 85, health = 5 }),
    "the retained partial hour completes after watering"
  )
  pots:water(2)
  Assert.deepEqual(pots:pot(2), clearedPot(false, 100), "an empty pot can be watered across")
  Assert.equal(world.bag:revision(), bagRevision, "watering consumes nothing")
  Assert.deepEqual(world.stats:bucket(), statsBucket, "watering records no statistic")
  Assert.equal(pots:capture().lastRtcSeconds, BASE_SECONDS, "watering never samples the clock")
end

function T.yields_follow_health_times_multiplier_with_a_floor_of_two()
  local wateredWorld = makeWorld()
  stock(wateredWorld, wateredWorld.cheri, 1)
  local watered = initializedOwner(wateredWorld)
  plant(wateredWorld, watered, 0, wateredWorld.cheri)
  for _ = 1, 4 do
    watered:water(0)
    advance(wateredWorld, watered, 180)
  end
  Assert.deepEqual(
    watered:pot(0),
    potRecord({ berryKey = wateredWorld.cheri, stage = 5, minutesToNextStage = 720, yield = 5, moisture = 55, health = 5 }),
    "a fully watered Cheri yields its full multiplier"
  )

  local dryWorld = makeWorld()
  stock(dryWorld, dryWorld.pomeg, 1)
  local dry = initializedOwner(dryWorld)
  plant(dryWorld, dry, 0, dryWorld.pomeg)
  advance(dryWorld, dry, 480)
  Assert.deepEqual(
    dry:pot(0),
    potRecord({ berryKey = dryWorld.pomeg, stage = 5, minutesToNextStage = 480, yield = 2, moisture = 0, health = 0 }),
    "a neglected Pomeg bottoms out at the minimum yield"
  )

  local wetWorld = makeWorld()
  stock(wetWorld, wetWorld.pomeg, 1)
  local wet = initializedOwner(wetWorld)
  plant(wetWorld, wet, 0, wetWorld.pomeg)
  for _ = 1, 4 do
    wet:water(0)
    advance(wetWorld, wet, 120)
  end
  Assert.deepEqual(
    wet:pot(0),
    potRecord({ berryKey = wetWorld.pomeg, stage = 5, minutesToNextStage = 480, yield = 10, moisture = 30, health = 5 }),
    "a watered Pomeg yields two per health point"
  )

  local ripeWorld = makeWorld()
  local ripeRecord = recordWith({
    potRecord({ berryKey = ripeWorld.sitrus, stage = 4, minutesToNextStage = 10, moisture = 100, health = 5 }),
  }, BASE_SECONDS)
  local ripe = owner(ripeWorld, ripeRecord)
  advance(ripeWorld, ripe, 10)
  Assert.deepEqual(
    ripe:pot(0),
    potRecord({
      berryKey = ripeWorld.sitrus,
      stage = 5,
      minutesToNextStage = 3600,
      drainMinutes = 10,
      yield = 15,
      moisture = 100,
      health = 5,
    }),
    "a healthy bloom yields three per health point"
  )

  local sickWorld = makeWorld()
  local sickRecord = recordWith({
    potRecord({ berryKey = sickWorld.sitrus, stage = 4, minutesToNextStage = 10, moisture = 100, health = 0 }),
  }, BASE_SECONDS)
  local sick = owner(sickWorld, sickRecord)
  advance(sickWorld, sick, 10)
  Assert.equal(sick:pot(0).yield, 2, "zero health still yields the minimum")
end

function T.mulch_rebalances_interval_drain_and_ripe_duration()
  local cases = {
    { mulch = "growthMulch", timer = 135 },
    { mulch = "dampMulch", timer = 270 },
    { mulch = "stableMulch", timer = 180 },
    { mulch = "gooeyMulch", timer = 180 },
  }
  for _, case in ipairs(cases) do
    local world = makeWorld()
    stock(world, world.cheri, 1)
    stock(world, world[case.mulch], 1)
    local pots = initializedOwner(world)
    fertilize(world, pots, 0, world[case.mulch])
    plant(world, pots, 0, world.cheri)
    Assert.equal(pots:pot(0).minutesToNextStage, case.timer, "planting arms the mulched interval")
    Assert.equal(pots:pot(0).mulchKey, world[case.mulch])
  end

  local growthWorld = makeWorld()
  stock(growthWorld, growthWorld.cheri, 1)
  stock(growthWorld, growthWorld.growthMulch, 1)
  local growthPots = initializedOwner(growthWorld)
  fertilize(growthWorld, growthPots, 0, growthWorld.growthMulch)
  plant(growthWorld, growthPots, 0, growthWorld.cheri)
  advance(growthWorld, growthPots, 540)
  Assert.deepEqual(
    growthPots:pot(0),
    potRecord({
      berryKey = growthWorld.cheri,
      stage = 5,
      minutesToNextStage = 540,
      yield = 2,
      moisture = 0,
      health = 1,
      mulchKey = growthWorld.growthMulch,
    }),
    "Growth mulch shortens stages and the ripe wait alike"
  )

  local dampWorld = makeWorld()
  stock(dampWorld, dampWorld.cheri, 1)
  stock(dampWorld, dampWorld.dampMulch, 1)
  local dampPots = initializedOwner(dampWorld)
  fertilize(dampWorld, dampPots, 0, dampWorld.dampMulch)
  plant(dampWorld, dampPots, 0, dampWorld.cheri)
  advance(dampWorld, dampPots, 1080)
  Assert.deepEqual(
    dampPots:pot(0),
    potRecord({
      berryKey = dampWorld.cheri,
      stage = 5,
      minutesToNextStage = 1080,
      yield = 2,
      moisture = 0,
      health = 2,
      mulchKey = dampWorld.dampMulch,
    }),
    "Damp mulch lengthens stages and the ripe wait alike"
  )

  local stableWorld = makeWorld()
  stock(stableWorld, stableWorld.cheri, 1)
  stock(stableWorld, stableWorld.stableMulch, 1)
  local stablePots = initializedOwner(stableWorld)
  fertilize(stableWorld, stablePots, 0, stableWorld.stableMulch)
  plant(stableWorld, stablePots, 0, stableWorld.cheri)
  advance(stableWorld, stablePots, 720)
  Assert.equal(stablePots:pot(0).stage, 5)
  Assert.equal(stablePots:pot(0).minutesToNextStage, 1080, "Stable mulch holds ripe fruit six intervals")

  local oddGrowthWorld = makeWorld()
  stock(oddGrowthWorld, oddGrowthWorld.oddBerry, 1)
  stock(oddGrowthWorld, oddGrowthWorld.growthMulch, 1)
  local oddGrowth = initializedOwner(oddGrowthWorld)
  fertilize(oddGrowthWorld, oddGrowth, 0, oddGrowthWorld.growthMulch)
  plant(oddGrowthWorld, oddGrowth, 0, oddGrowthWorld.oddBerry)
  Assert.equal(oddGrowth:pot(0).minutesToNextStage, 90, "three quarters of 121 rounds down to 90")
  advance(oddGrowthWorld, oddGrowth, 90)
  Assert.deepEqual(
    oddGrowth:pot(0),
    potRecord({
      berryKey = oddGrowthWorld.oddBerry,
      stage = 2,
      minutesToNextStage = 90,
      drainMinutes = 30,
      moisture = 90,
      health = 5,
      mulchKey = oddGrowthWorld.growthMulch,
    }),
    "an odd drain rate gains its floored half"
  )

  local oddDampWorld = makeWorld()
  stock(oddDampWorld, oddDampWorld.oddBerry, 1)
  stock(oddDampWorld, oddDampWorld.dampMulch, 1)
  local oddDamp = initializedOwner(oddDampWorld)
  fertilize(oddDampWorld, oddDamp, 0, oddDampWorld.dampMulch)
  plant(oddDampWorld, oddDamp, 0, oddDampWorld.oddBerry)
  Assert.equal(oddDamp:pot(0).minutesToNextStage, 181, "121 plus its floored half is 181")
  advance(oddDampWorld, oddDamp, 181)
  Assert.deepEqual(
    oddDamp:pot(0),
    potRecord({
      berryKey = oddDampWorld.oddBerry,
      stage = 2,
      minutesToNextStage = 181,
      drainMinutes = 1,
      moisture = 91,
      health = 5,
      mulchKey = oddDampWorld.dampMulch,
    }),
    "an odd drain rate halves down to 3"
  )
end

function T.ripe_pots_do_not_drain_and_regrowth_keeps_soil_remainder_and_mulch()
  local world = makeWorld()
  local record = recordWith({
    potRecord({
      berryKey = world.cheri,
      stage = 5,
      minutesToNextStage = 60,
      drainMinutes = 25,
      yield = 4,
      regrowthCount = 3,
      moisture = 37,
      health = 2,
      mulchKey = world.growthMulch,
    }),
  }, BASE_SECONDS)
  local pots = owner(world, record)
  Assert.deepEqual(advance(world, pots, 30), {}, "ripe time shows no change while waiting")
  Assert.deepEqual(
    pots:pot(0),
    potRecord({
      berryKey = world.cheri,
      stage = 5,
      minutesToNextStage = 30,
      drainMinutes = 25,
      yield = 4,
      regrowthCount = 3,
      moisture = 37,
      health = 2,
      mulchKey = world.growthMulch,
    }),
    "ripe pots neither drain nor accumulate a drain remainder"
  )
  Assert.deepEqual(advance(world, pots, 30), { { index = 0, beforeStage = 5, stage = 2, beforeSoil = 1, soil = 1 } })
  Assert.deepEqual(
    pots:pot(0),
    potRecord({
      berryKey = world.cheri,
      stage = 2,
      minutesToNextStage = 135,
      drainMinutes = 25,
      yield = 0,
      regrowthCount = 4,
      moisture = 37,
      health = 5,
      mulchKey = world.growthMulch,
    }),
    "regrowth restarts at sprouting, keeps the soil, and restores health"
  )
end

function T.final_regrowth_and_lifetime_shortcut_clear_the_whole_pot()
  local world = makeWorld()
  local record = recordWith({
    potRecord({
      berryKey = world.cheri,
      stage = 5,
      minutesToNextStage = 10,
      yield = 2,
      regrowthCount = 9,
      moisture = 40,
      health = 1,
    }),
    potRecord({
      berryKey = world.cheri,
      stage = 5,
      minutesToNextStage = 10,
      yield = 2,
      regrowthCount = 14,
      moisture = 40,
      health = 1,
      mulchKey = world.gooeyMulch,
    }),
    potRecord({
      berryKey = world.cheri,
      stage = 5,
      minutesToNextStage = 10,
      drainMinutes = 15,
      yield = 2,
      regrowthCount = 9,
      moisture = 40,
      health = 1,
      mulchKey = world.gooeyMulch,
    }),
  }, BASE_SECONDS)
  local pots = owner(world, record)
  advance(world, pots, 10)
  Assert.deepEqual(pots:pot(0), clearedPot(), "the tenth regrowth expiry clears an unmulched pot")
  Assert.deepEqual(pots:pot(1), clearedPot(), "the fifteenth regrowth expiry clears a Gooey pot")
  Assert.deepEqual(
    pots:pot(2),
    potRecord({
      berryKey = world.cheri,
      stage = 2,
      minutesToNextStage = 180,
      drainMinutes = 15,
      regrowthCount = 10,
      moisture = 40,
      health = 5,
      mulchKey = world.gooeyMulch,
    }),
    "Gooey mulch outlives the tenth regrowth"
  )

  local lifeWorld = makeWorld()
  stock(lifeWorld, lifeWorld.cheri, 2)
  local lifePots = initializedOwner(lifeWorld)
  plant(lifeWorld, lifePots, 0, lifeWorld.cheri)
  advance(lifeWorld, lifePots, 12779)
  Assert.deepEqual(
    lifePots:pot(0),
    potRecord({ berryKey = lifeWorld.cheri, stage = 5, minutesToNextStage = 1, yield = 2, regrowthCount = 9 }),
    "one minute before the lifetime ends the fruit still hangs"
  )
  advance(lifeWorld, lifePots, 1)
  Assert.deepEqual(lifePots:pot(0), clearedPot(), "the final expiry clears the pot")
end

function T.one_advance_updates_four_pots_independently()
  local world = makeWorld()
  local record = recordWith({
    potRecord({ berryKey = world.cheri, stage = 1, minutesToNextStage = 180, moisture = 100, health = 5 }),
    potRecord({ berryKey = world.pomeg, stage = 4, minutesToNextStage = 120, moisture = 100, health = 5 }),
    clearedPot(world.growthMulch, 100),
    potRecord({ berryKey = world.cheri, stage = 5, minutesToNextStage = 720, yield = 2, health = 0 }),
  }, BASE_SECONDS)
  local pots = owner(world, record)
  Assert.deepEqual(
    advance(world, pots, 120),
    { { index = 1, beforeStage = 4, stage = 5, beforeSoil = 2, soil = 1 } },
    "only the ripened pot reports a visible change"
  )
  Assert.deepEqual(
    pots:pot(0),
    potRecord({ berryKey = world.cheri, stage = 1, minutesToNextStage = 60, moisture = 70, health = 5 })
  )
  Assert.deepEqual(
    pots:pot(1),
    potRecord({ berryKey = world.pomeg, stage = 5, minutesToNextStage = 480, yield = 10, moisture = 30, health = 5 })
  )
  Assert.deepEqual(pots:pot(2), clearedPot(world.growthMulch, 100), "an empty mulched pot is skipped by growth")
  Assert.deepEqual(
    pots:pot(3),
    potRecord({ berryKey = world.cheri, stage = 5, minutesToNextStage = 600, yield = 2, health = 0 })
  )
end

function T.projections_report_each_changed_pot_once_in_index_order()
  local world = makeWorld()
  local record = recordWith({
    potRecord({ berryKey = world.cheri, stage = 1, minutesToNextStage = 60, moisture = 51, health = 5 }),
    potRecord({ berryKey = world.pomeg, stage = 1, minutesToNextStage = 120, moisture = 51, health = 5 }),
    potRecord({ berryKey = world.cheri, stage = 1, minutesToNextStage = 180, moisture = 100, health = 5 }),
    potRecord({ berryKey = world.cheri, stage = 5, minutesToNextStage = 720, yield = 2, moisture = 20, health = 0 }),
  }, BASE_SECONDS)
  local pots = owner(world, record)
  Assert.deepEqual(advance(world, pots, 60), {
    { index = 0, beforeStage = 1, stage = 2, beforeSoil = 2, soil = 1 },
    { index = 1, beforeStage = 1, stage = 1, beforeSoil = 2, soil = 1 },
  }, "stage-only and soil-only changes each report once; timer-only changes stay silent")
  Assert.deepEqual(
    pots:pot(2),
    potRecord({ berryKey = world.cheri, stage = 1, minutesToNextStage = 120, moisture = 85, health = 5 })
  )
  Assert.equal(pots:pot(3).minutesToNextStage, 660)
end

function T.single_long_advance_matches_segmented_advances()
  local world = makeWorld()
  stock(world, world.cheri, 2)
  local single = initializedOwner(world)
  plant(world, single, 0, world.cheri)
  advance(world, single, 720)

  local segmentedWorld = makeWorld()
  stock(segmentedWorld, segmentedWorld.cheri, 1)
  local segmented = initializedOwner(segmentedWorld)
  plant(segmentedWorld, segmented, 0, segmentedWorld.cheri)
  for _ = 1, 4 do
    advance(segmentedWorld, segmented, 180)
  end
  Assert.deepEqual(single:capture(), segmented:capture(), "catching up in pieces lands on the same state")
  Assert.deepEqual(
    single:pot(0),
    potRecord({ berryKey = world.cheri, stage = 5, minutesToNextStage = 720, yield = 2, health = 0 })
  )
end

function T.clock_keeps_subminute_remainders_and_rebases_on_rollback()
  local world = makeWorld()
  stock(world, world.cheri, 1)
  local pots = owner(world, recordWith({}, false))
  Assert.deepEqual(pots:catchUp(BASE, world.growth), {})
  Assert.equal(pots:capture().lastRtcSeconds, BASE_SECONDS, "the first sample sets the reference exactly")
  plant(world, pots, 0, world.cheri)

  pots:catchUp(sample(2024, 2, 28, 12, 0, 59), world.growth)
  Assert.equal(pots:capture().lastRtcSeconds, BASE_SECONDS, "59 seconds consume nothing")
  Assert.equal(pots:pot(0).minutesToNextStage, 180)

  pots:catchUp(sample(2024, 2, 28, 12, 1, 0), world.growth)
  Assert.equal(pots:capture().lastRtcSeconds, BASE_SECONDS + 60)
  Assert.deepEqual(
    pots:pot(0),
    potRecord({ berryKey = world.cheri, stage = 1, minutesToNextStage = 179, drainMinutes = 1, moisture = 100, health = 5 }),
    "60 seconds advance one whole minute"
  )

  pots:catchUp(sample(2024, 2, 28, 12, 2, 1), world.growth)
  Assert.equal(pots:capture().lastRtcSeconds, BASE_SECONDS + 121, "61 seconds advance one minute and rebase")
  Assert.equal(pots:pot(0).minutesToNextStage, 178)

  pots:catchUp(sample(2024, 2, 28, 12, 3, 0), world.growth)
  Assert.equal(pots:capture().lastRtcSeconds, BASE_SECONDS + 121, "the dropped second is not carried forward")
  Assert.equal(pots:pot(0).minutesToNextStage, 178)

  pots:catchUp(BASE, world.growth)
  Assert.equal(pots:capture().lastRtcSeconds, BASE_SECONDS, "a backwards sample rebases the reference")
  Assert.equal(pots:pot(0).minutesToNextStage, 178, "a backwards sample grows nothing")
end

function T.clock_crosses_leap_day_and_year_boundaries_by_single_minutes()
  local world = makeWorld()
  local pots = owner(world, recordWith({}, false))
  pots:catchUp(sample(2024, 2, 29, 12, 0, 0), world.growth)
  Assert.equal(pots:capture().lastRtcSeconds, 63844804800, "the leap day keeps its own noon")
  pots:catchUp(sample(2024, 3, 1, 12, 0, 0), world.growth)
  Assert.equal(pots:capture().lastRtcSeconds, 63844891200, "March follows the leap day directly")

  local leapWorld = makeWorld()
  local leapPots = owner(
    leapWorld,
    recordWith({
      potRecord({ berryKey = leapWorld.cheri, stage = 1, minutesToNextStage = 180, moisture = 100, health = 5 }),
    }, 63844847940)
  )
  leapPots:catchUp(sample(2024, 3, 1, 0, 0, 0), leapWorld.growth)
  Assert.equal(leapPots:pot(0).minutesToNextStage, 179, "23:59 to midnight across the leap day is one minute")

  local yearWorld = makeWorld()
  local yearPots = owner(
    yearWorld,
    recordWith({
      potRecord({ berryKey = yearWorld.cheri, stage = 1, minutesToNextStage = 180, moisture = 100, health = 5 }),
    }, 63871286340)
  )
  yearPots:catchUp(sample(2025, 1, 1, 0, 0, 0), yearWorld.growth)
  Assert.equal(yearPots:capture().lastRtcSeconds, 63871286400)
  Assert.equal(yearPots:pot(0).minutesToNextStage, 179, "the year boundary is one minute")
end

function T.failed_catch_up_leaves_every_pot_and_the_reference_untouched()
  local world = makeWorld()
  local record = recordWith({
    potRecord({ berryKey = world.cheri, stage = 1, minutesToNextStage = 180, moisture = 100, health = 5 }),
    clearedPot(),
    potRecord({ berryKey = world.pomeg, stage = 1, minutesToNextStage = 120, moisture = 100, health = 5 }),
  }, BASE_SECONDS)
  local pots = owner(world, record)
  local before = pots:capture()

  local missingGrowth = {}
  for key, value in pairs(world.growth) do
    if key ~= world.pomeg then
      missingGrowth[key] = value
    end
  end
  Assert.throws(function()
    pots:catchUp(laterMinutes(60), missingGrowth)
  end, "a missing growth record for a later pot fails the whole advance")
  Assert.deepEqual(pots:capture(), before)

  Assert.throws(function()
    pots:catchUp(sample(2024, 13, 1, 12, 0, 0), world.growth)
  end, "an impossible civil sample fails")
  Assert.deepEqual(pots:capture(), before)

  local badGrowth = { [world.cheri] = { intervalMinutes = 0, drainPerHour = 15, yieldMultiplier = 1 } }
  Assert.throws(function()
    pots:catchUp(laterMinutes(60), badGrowth)
  end, "a non-positive growth interval fails")
  Assert.deepEqual(pots:capture(), before)
end

function T.planting_before_catch_up_ages_by_the_elapsed_minutes()
  local world = makeWorld()
  stock(world, world.cheri, 1)
  local pots = initializedOwner(world)
  plant(world, pots, 0, world.cheri)
  Assert.equal(pots:capture().lastRtcSeconds, BASE_SECONDS, "planting keeps the reference")
  advance(world, pots, 180)
  Assert.equal(pots:pot(0).stage, 2, "the new berry ages by the minutes since the reference")
  Assert.equal(pots:pot(0).moisture, 55)
end

function T.long_offline_advance_expires_the_pot_without_growing_it_again()
  local world = makeWorld()
  stock(world, world.cheri, 1)
  local pots = initializedOwner(world)
  plant(world, pots, 0, world.cheri)
  pots:catchUp(sample(2024, 3, 29, 12, 0, 0), world.growth)
  Assert.deepEqual(pots:pot(0), clearedPot(), "a month past planting ends cleared, never replanted")
end

function T.stock_totals_sum_every_berry_and_mulch_stack()
  local world = makeWorld()
  stock(world, world.cheri, 3)
  stock(world, world.pomeg, 2)
  stock(world, world.sitrus, 4)
  stock(world, world.growthMulch, 2)
  stock(world, world.dampMulch, 1)
  stock(world, world.gooeyMulch, 3)
  local pots = initializedOwner(world)
  Assert.equal(pots:totalStock("plant"), 9)
  Assert.equal(pots:totalStock("fertilize"), 6)
  Assert.throws(function()
    pots:totalStock("water")
  end, "an unknown stock action is a programming error")
end

function T.fertilize_and_plant_take_one_each_and_planting_counts_once()
  local world = makeWorld()
  stock(world, world.cheri, 2)
  stock(world, world.pomeg, 1)
  stock(world, world.growthMulch, 2)
  local pots = initializedOwner(world)

  fertilize(world, pots, 1, world.growthMulch)
  Assert.deepEqual(pots:pot(1), clearedPot(world.growthMulch, 0))
  Assert.equal(world.bag:quantity(world.growthMulch), 1)
  Assert.equal(world.stats:bucket().berriesPlanted, 0, "mulching records no statistic")
  Assert.equal(world.stats:score(), 0)

  plant(world, pots, 1, world.cheri)
  Assert.deepEqual(
    pots:pot(1),
    potRecord({
      berryKey = world.cheri,
      stage = 1,
      minutesToNextStage = 135,
      moisture = 100,
      health = 5,
      mulchKey = world.growthMulch,
    }),
    "planting preserves the mulch and arms the mulched interval"
  )
  Assert.equal(world.bag:quantity(world.cheri), 1)
  Assert.equal(world.stats:bucket().berriesPlanted, 1)
  Assert.equal(world.stats:berriesPlanted(), 1)
  Assert.equal(world.stats:score(), 0, "planting awards no score")
  Assert.equal(world.stats:revision(), 1, "one planting publishes one stats change")
  Assert.equal(pots:capture().lastRtcSeconds, BASE_SECONDS, "planting keeps the reference")

  plant(world, pots, 0, world.pomeg)
  Assert.equal(world.stats:bucket().berriesPlanted, 2, "each planting counts exactly once")
end

local function refusedSnapshot(world, pots)
  return { pots = pots:capture(), bag = world.bag:capture(), stats = world.stats:bucket() }
end

function T.refused_items_pots_and_stock_change_nothing()
  local world = makeWorld()
  stock(world, world.cheri, 2)
  stock(world, world.growthMulch, 1)
  stock(world, world.dampMulch, 1)
  stock(world, world.rootFossil, 1)
  local pots = initializedOwner(world)

  local function refused(action, index, key, reason)
    local before = refusedSnapshot(world, pots)
    local ok, refusal = pots:applyItem(index, action, key, world.bag:revision(), world.growth)
    Assert.isFalse(ok)
    Assert.equal(refusal, reason)
    Assert.deepEqual(refusedSnapshot(world, pots), before, "a refusal commits nothing")
  end

  refused("fertilize", 0, world.cheri, "invalid_item")
  refused("fertilize", 0, world.rootFossil, "invalid_item")
  refused("fertilize", 0, world.gooeyMulch, "no_stock")
  refused("plant", 0, world.growthMulch, "invalid_item")
  refused("plant", 0, world.rootFossil, "invalid_item")
  refused("plant", 0, world.pomeg, "no_stock")

  fertilize(world, pots, 0, world.growthMulch)
  refused("fertilize", 0, world.dampMulch, "invalid_pot")

  plant(world, pots, 0, world.cheri)
  refused("plant", 0, world.cheri, "invalid_pot")
  refused("fertilize", 0, world.dampMulch, "invalid_pot")
end

function T.stale_revisions_refuse_planting_and_harvest_without_mutation()
  local world = makeWorld()
  stock(world, world.cheri, 1)
  local pots = initializedOwner(world)
  local before = refusedSnapshot(world, pots)
  local ok, refusal = pots:applyItem(0, "plant", world.cheri, world.bag:revision() + 1, world.growth)
  Assert.isFalse(ok)
  Assert.equal(refusal, "stale")
  Assert.deepEqual(refusedSnapshot(world, pots), before)

  local ripeWorld = makeWorld()
  local ripePots = owner(
    ripeWorld,
    recordWith({
      potRecord({ berryKey = ripeWorld.pomeg, stage = 5, minutesToNextStage = 480, yield = 10, moisture = 30, health = 5 }),
    }, BASE_SECONDS)
  )
  local ripeBefore = refusedSnapshot(ripeWorld, ripePots)
  local harvested, harvestRefusal = ripePots:harvest(0, ripeWorld.bag:revision() + 1)
  Assert.isNil(harvested)
  Assert.equal(harvestRefusal, "stale")
  Assert.deepEqual(refusedSnapshot(ripeWorld, ripePots), ripeBefore)
end

function T.watering_a_ripe_pot_only_restores_its_soil()
  local world = makeWorld()
  local record = recordWith({
    potRecord({
      berryKey = world.cheri,
      stage = 5,
      minutesToNextStage = 720,
      drainMinutes = 20,
      yield = 5,
      moisture = 10,
      health = 5,
    }),
  }, BASE_SECONDS)
  local pots = owner(world, record)
  local before = refusedSnapshot(world, pots)
  pots:water(0)
  Assert.deepEqual(
    pots:pot(0),
    potRecord({
      berryKey = world.cheri,
      stage = 5,
      minutesToNextStage = 720,
      drainMinutes = 20,
      yield = 5,
      moisture = 100,
      health = 5,
    })
  )
  Assert.deepEqual(world.bag:capture(), before.bag)
  Assert.deepEqual(world.stats:bucket(), before.stats)
end

function T.harvest_awards_the_whole_yield_once_and_clears_the_mulch()
  local world = makeWorld()
  stock(world, world.pomeg, 2)
  local record = recordWith({
    potRecord({
      berryKey = world.pomeg,
      stage = 5,
      minutesToNextStage = 480,
      yield = 10,
      moisture = 30,
      health = 5,
      mulchKey = world.dampMulch,
    }),
  }, BASE_SECONDS)
  local pots = owner(world, record)
  Assert.isTrue(pots:canHarvest(0), "a ripe yield that fits can be harvested")
  local harvested = assert(pots:harvest(0, world.bag:revision()))
  Assert.deepEqual(harvested, { berryKey = world.pomeg, quantity = 10 })
  Assert.equal(world.bag:quantity(world.pomeg), 12, "the whole yield joins the matching stack")
  Assert.equal(world.stats:score(), 1, "harvest scores one point once")
  Assert.equal(world.stats:bucket().berriesPlanted, 0, "harvest records no planting")
  Assert.deepEqual(pots:pot(0), clearedPot(), "harvest clears every field including the mulch")

  local again, refusal = pots:harvest(0, world.bag:revision())
  Assert.isNil(again)
  Assert.equal(refusal, "invalid_pot")
  Assert.equal(world.bag:quantity(world.pomeg), 12, "a second claim awards nothing twice")
  Assert.equal(world.stats:score(), 1)
end

function T.harvest_respects_capacity_and_ripeness_without_partial_awards()
  local world = makeWorld()
  stock(world, world.cheri, 997)
  local record = recordWith({
    potRecord({ berryKey = world.cheri, stage = 5, minutesToNextStage = 720, yield = 5, health = 5 }),
    potRecord({ berryKey = world.cheri, stage = 4, minutesToNextStage = 180, moisture = 55, health = 5 }),
  }, BASE_SECONDS)
  local pots = owner(world, record)
  Assert.isFalse(pots:canHarvest(0), "a yield that overflows the stack cannot be taken")
  Assert.isFalse(pots:canHarvest(1), "unripe fruit cannot be harvested")
  local before = refusedSnapshot(world, pots)

  local harvested, refusal = pots:harvest(0, world.bag:revision())
  Assert.isNil(harvested)
  Assert.equal(refusal, "bag_full")
  local early, earlyRefusal = pots:harvest(1, world.bag:revision())
  Assert.isNil(early)
  Assert.equal(earlyRefusal, "invalid_pot")
  Assert.deepEqual(refusedSnapshot(world, pots), before, "refused harvests leave pots, bag and stats untouched")
end

function T.capped_statistics_never_overflow_and_do_not_block_transactions()
  local function cappedStats()
    local bucket = GameStatsSave.initial()
    bucket.score = GameStats.SCORE_CAP
    bucket.berriesPlanted = 999999999
    return GameStats.restore(bucket, { species = { CHIKORITA = true } })
  end

  local world = makeWorld()
  world.stats = cappedStats()
  stock(world, world.cheri, 1)
  local pots = berryPotsModule().new(recordWith({}, BASE_SECONDS), world.bag, world.stats)
  plant(world, pots, 0, world.cheri)
  Assert.equal(world.bag:quantity(world.cheri), 0, "planting still takes its berry at the cap")
  Assert.equal(world.stats:bucket().berriesPlanted, 999999999, "the planted count saturates")
  Assert.equal(world.stats:score(), GameStats.SCORE_CAP)

  local harvestWorld = makeWorld()
  harvestWorld.stats = cappedStats()
  local harvestPots = berryPotsModule().new(
    recordWith({
      potRecord({ berryKey = harvestWorld.pomeg, stage = 5, minutesToNextStage = 480, yield = 10, health = 5 }),
    }, BASE_SECONDS),
    harvestWorld.bag,
    harvestWorld.stats
  )
  local harvested = assert(harvestPots:harvest(0, harvestWorld.bag:revision()))
  Assert.deepEqual(harvested, { berryKey = harvestWorld.pomeg, quantity = 10 })
  Assert.equal(harvestWorld.bag:quantity(harvestWorld.pomeg), 10, "harvest still pays out at the cap")
  Assert.equal(harvestWorld.stats:score(), GameStats.SCORE_CAP, "the score saturates without wrapping")
  Assert.deepEqual(harvestPots:pot(0), clearedPot())
end

function T.returned_pots_and_captures_are_detached_from_live_state()
  local world = makeWorld()
  stock(world, world.cheri, 1)
  stock(world, world.growthMulch, 1)
  local pots = initializedOwner(world)
  plant(world, pots, 0, world.cheri)
  fertilize(world, pots, 1, world.growthMulch)

  local snapshot = pots:pot(0)
  Assert.isFalse(snapshot == pots:pot(0), "each read returns a fresh record")
  snapshot.stage = 5
  snapshot.moisture = 0
  snapshot.berryKey = false
  Assert.equal(pots:pot(0).stage, 1)
  Assert.equal(pots:pot(0).moisture, 100)

  local captured = pots:capture()
  captured.pots[1].stage = 5
  captured.pots[2].mulchKey = false
  captured.lastRtcSeconds = 0
  Assert.equal(pots:pot(0).stage, 1)
  Assert.equal(pots:pot(1).mulchKey, world.growthMulch)
  Assert.equal(pots:capture().lastRtcSeconds, BASE_SECONDS)
  Assert.isFalse(captured.pots[1] == captured.pots[2])
end

function T.invalid_indexes_actions_and_items_are_programming_errors()
  local world = makeWorld()
  stock(world, world.cheri, 1)
  local pots = initializedOwner(world)
  local revision = world.bag:revision()
  for _, index in ipairs({ -1, 4, 1.5, "0" }) do
    Assert.throws(function()
      pots:pot(index)
    end, "pot reads reject out-of-range indexes")
    Assert.throws(function()
      pots:water(index)
    end, "watering rejects out-of-range indexes")
    Assert.throws(function()
      pots:applyItem(index, "plant", world.cheri, revision, world.growth)
    end, "planting rejects out-of-range indexes")
    Assert.throws(function()
      pots:harvest(index, revision)
    end, "harvesting rejects out-of-range indexes")
  end
  Assert.throws(function()
    pots:applyItem(0, "dig", world.cheri, revision, world.growth)
  end, "unknown actions are programming errors, not refusals")
end

function T.mutations_require_an_initialized_clock_reference()
  local world = makeWorld()
  stock(world, world.cheri, 1)
  local pots = owner(world, recordWith({}, false))
  Assert.throws(function()
    pots:applyItem(0, "plant", world.cheri, world.bag:revision(), world.growth)
  end, "planting before the first sample is refused loudly")
  Assert.throws(function()
    pots:water(0)
  end, "watering before the first sample is refused loudly")
  Assert.deepEqual(pots:capture(), recordWith({}, false), "refused mutations leave the untouched record alone")
end

return { tests = T }
