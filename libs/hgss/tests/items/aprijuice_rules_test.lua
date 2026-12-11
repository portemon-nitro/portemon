-- Pure Aprijuice arithmetic against independently derived source
-- vectors: the mildness penalty brackets, odd-amount truncation, rank
-- ties and the mixed entry, the stronger-flavors mildness reduction, the
-- white total-limit exemption, and strict mixer-record validation.

local Assert = require("tests.support.Assert")
local Aprijuice = require("libs.hgss.src.items.Aprijuice")
local MartSave = require("libs.hgss.src.save.MartSave")

local T = {}

local function flavors(power, stamina, skill, jump, speed)
  return { power = power, stamina = stamina, skill = skill, jump = jump, speed = speed }
end

local function juiceRecord(flavorValues, mildness)
  return { flavors = flavorValues, mildness = mildness }
end

function T.feeding_truncates_odd_amounts_toward_zero()
  -- Top amount 7 -> (u8)(1.5 * 7) = 10, plus the top-flavor ten = 20;
  -- mildness 0 penalizes the full top total of 7 on the weakest flavor.
  local mods = Aprijuice.modifiers(juiceRecord(flavors(7, 0, 0, 0, 0), 0))
  Assert.deepEqual(mods, flavors(20, -7, 0, 0, 0))
end

function T.feeding_penalty_follows_every_mildness_bracket()
  local record = flavors(20, 0, 10, 0, 0)
  -- Total 30: mildness 255 takes a tenth (3), 200..254 a fifth (6),
  -- bracket k = mildness / 25 takes total * (1 - k / 10) truncated.
  Assert.deepEqual(Aprijuice.modifiers(juiceRecord(record, 255)), flavors(40, -3, 15, 0, 0))
  Assert.deepEqual(Aprijuice.modifiers(juiceRecord(record, 200)), flavors(40, -6, 15, 0, 0))
  Assert.deepEqual(Aprijuice.modifiers(juiceRecord(record, 199)), flavors(40, -9, 15, 0, 0))
  Assert.deepEqual(Aprijuice.modifiers(juiceRecord(record, 116)), flavors(40, -18, 15, 0, 0))
  Assert.deepEqual(Aprijuice.modifiers(juiceRecord(record, 25)), flavors(40, -27, 15, 0, 0))
end

function T.feeding_an_empty_record_grants_no_modifiers()
  Assert.deepEqual(Aprijuice.modifiers(juiceRecord(flavors(0, 0, 0, 0, 0), 0)), flavors(0, 0, 0, 0, 0))
  local ranking = Aprijuice.rank(juiceRecord(flavors(0, 0, 0, 0, 0), 0))
  Assert.equal(ranking.count, 0)
  Assert.equal(ranking.entries[1].stat, Aprijuice.NONE)
end

function T.rank_ties_pack_the_mixed_entry_and_feed_from_rank_order()
  local record = juiceRecord(flavors(10, 10, 10, 10, 10), 0)
  local ranking = Aprijuice.rank(record)
  Assert.equal(ranking.count, 5)
  Assert.equal(ranking.ties, 5)
  Assert.equal(ranking.entries[1].stat, Aprijuice.MIXED)
  Assert.equal(ranking.entries[1].amount, 10)
  Assert.equal(ranking.entries[1].strength, 2)
  -- Mixed top reads rank order: power (1.5 * 10 + 10), skill second
  -- (1.5 * 10), and the full total-of-two penalty lands on stamina.
  Assert.deepEqual(Aprijuice.modifiers(record), flavors(25, -20, 15, 0, 0))
end

function T.rank_orders_equal_flavors_by_native_position()
  local ranking = Aprijuice.rank(juiceRecord(flavors(0, 9, 9, 0, 9), 0))
  Assert.deepEqual(
    ranking.order,
    { "skill", "speed", "stamina", "power", "jump" },
    "equal amounts keep native flavor order after stronger ones"
  )
end

function T.mixing_reduces_mildness_when_a_lagging_flavor_rises()
  -- Blue raises speed outside the two strongest flavors (power, skill),
  -- so mildness pays ten; the negative jump delta clamps at zero.
  local blended = Aprijuice.mix({
    queue = { "BLU_APRICORN" },
    flavors = flavors(20, 0, 20, 0, 0),
    mildness = 100,
  })
  Assert.equal(blended.mildness, 90)
  Assert.deepEqual(blended.flavors, flavors(20, 0, 20, 0, 4))
  Assert.equal(blended.servings, 3)
end

function T.white_apricorns_are_exempt_from_the_total_limit_shave()
  local blended = Aprijuice.mix({
    queue = { "WHT_APRICORN" },
    flavors = flavors(30, 30, 30, 30, 30),
    mildness = 0,
  })
  Assert.deepEqual(blended.flavors, flavors(28, 28, 28, 28, 28), "white lowers every flavor without the hundred-total shave")
end

function T.mixing_returns_detached_values_and_preserves_the_input()
  local state = { queue = { "RED_APRICORN" }, flavors = flavors(1, 2, 3, 4, 5), mildness = 40 }
  local blended = Aprijuice.mix(state)
  blended.flavors.power = 63
  Assert.deepEqual(state.flavors, flavors(1, 2, 3, 4, 5), "mixing never mutates its input state")
  Assert.equal(state.mildness, 40)
end

function T.mixer_record_validation_refuses_malformed_juice()
  local catalog = {
    cards = {},
    apricorns = { RED_APRICORN = true },
    seals = {},
  }
  local function bucketWith(juice)
    local bucket = MartSave.empty()
    bucket.aprijuice = juice
    return bucket
  end
  local valid = bucketWith({
    queue = { "RED_APRICORN" },
    flavors = flavors(1, 2, 3, 4, 5),
    mildness = 9,
    servings = 2,
    mixState = 2,
    mixProgress = 3,
    ageRemainder = 4,
  })
  Assert.notNil(MartSave.validate(valid, catalog), "a complete mixer record validates")

  local sparseQueue = bucketWith({
    queue = { [2] = "RED_APRICORN" },
    flavors = flavors(0, 0, 0, 0, 0),
    mildness = 0,
    servings = 0,
    mixState = 0,
    mixProgress = 0,
    ageRemainder = 0,
  })
  Assert.isNil(MartSave.validate(sparseQueue, catalog), "a sparse queue is refused")

  local hotJuice = bucketWith({
    queue = {},
    flavors = flavors(0, 0, 0, 0, 0),
    mildness = 256,
    servings = 0,
    mixState = 0,
    mixProgress = 0,
    ageRemainder = 0,
  })
  Assert.isNil(MartSave.validate(hotJuice, catalog), "mildness above the byte range is refused")

  local overServed = bucketWith({
    queue = {},
    flavors = flavors(0, 0, 0, 0, 0),
    mildness = 0,
    servings = 4,
    mixState = 0,
    mixProgress = 0,
    ageRemainder = 0,
  })
  Assert.isNil(MartSave.validate(overServed, catalog), "more than three servings is refused")

  local foreignFlavor = bucketWith({
    queue = {},
    flavors = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0, luck = 1 },
    mildness = 0,
    servings = 0,
    mixState = 0,
    mixProgress = 0,
    ageRemainder = 0,
  })
  Assert.isNil(MartSave.validate(foreignFlavor, catalog), "an unknown flavor field is refused")
  Assert.isNil(MartSave.validate(bucketWith(nil), catalog), "a missing mixer record is refused")
end

return { tests = T }
