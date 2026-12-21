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

function T.feeding_penalty_matches_source_float_truncation_in_bracket_six()
  -- Source penalty is (u8)((float)total * (1.0f - 0.1f * k)); at k = 6
  -- the single-precision factor sits just below 0.4, so a total that is
  -- a multiple of five truncates one below the exact rational value.
  local record = flavors(20, 0, 10, 0, 0)
  Assert.deepEqual(Aprijuice.modifiers(juiceRecord(record, 150)), flavors(40, -11, 15, 0, 0))
  Assert.deepEqual(Aprijuice.modifiers(juiceRecord(record, 174)), flavors(40, -11, 15, 0, 0))
end

function T.flavor_total_sums_flavors_and_caps_at_one_hundred()
  Assert.equal(Aprijuice.flavorTotal(flavors(20, 0, 10, 0, 0)), 30)
  Assert.equal(Aprijuice.flavorTotal(flavors(63, 63, 63, 63, 63)), 100)
  Assert.equal(Aprijuice.flavorTotal(flavors(0, 0, 0, 0, 0)), 0)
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
  Assert.equal(ranking.entries[2].stat, Aprijuice.NONE)
  Assert.equal(ranking.entries[2].amount, 10)
  Assert.equal(ranking.entries[3].stat, Aprijuice.NONE)
  Assert.equal(ranking.entries[3].amount, 10)
  Assert.equal(ranking.entries[3].strength, 0)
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
  Assert.deepEqual(
    blended.flavors,
    flavors(28, 28, 28, 28, 28),
    "white lowers every flavor without the hundred-total shave"
  )
end

function T.mixing_total_wraps_like_the_source_byte_accumulator()
  -- The source total is a u8: five flavors at the 63 clamp sum to 315,
  -- which wraps below the hundred-total shave threshold, so no flavor
  -- is shaved.
  local blended = Aprijuice.mix({
    queue = { "BLK_APRICORN" },
    flavors = flavors(63, 63, 63, 63, 63),
    mildness = 0,
  })
  Assert.deepEqual(blended.flavors, flavors(63, 63, 63, 63, 63))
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

  for _, mixState in ipairs({ 0, 1, 2, 3 }) do
    local accepted = bucketWith({
      queue = {},
      flavors = flavors(0, 0, 0, 0, 0),
      mildness = 0,
      servings = 0,
      mixState = mixState,
      mixProgress = 0,
      ageRemainder = 0,
    })
    Assert.notNil(MartSave.validate(accepted, catalog), "completion discriminator " .. mixState .. " validates")
  end
  for _, mixState in ipairs({ -1, 4 }) do
    local outOfRange = bucketWith({
      queue = {},
      flavors = flavors(0, 0, 0, 0, 0),
      mildness = 0,
      servings = 0,
      mixState = mixState,
      mixProgress = 0,
      ageRemainder = 0,
    })
    Assert.isNil(MartSave.validate(outOfRange, catalog), "an out-of-range completion discriminator is refused")
  end
  local negativeProgress = bucketWith({
    queue = {},
    flavors = flavors(0, 0, 0, 0, 0),
    mildness = 0,
    servings = 0,
    mixState = 0,
    mixProgress = -1,
    ageRemainder = 0,
  })
  Assert.isNil(MartSave.validate(negativeProgress, catalog), "negative step progress is refused")
  local overRemainder = bucketWith({
    queue = {},
    flavors = flavors(0, 0, 0, 0, 0),
    mildness = 0,
    servings = 0,
    mixState = 0,
    mixProgress = 0,
    ageRemainder = 100,
  })
  Assert.isNil(MartSave.validate(overRemainder, catalog), "an aging remainder at the threshold is refused")
end

function T.presets_return_detached_records_and_missing_indices_are_nil()
  local preset = assert(Aprijuice.preset(0))
  preset.flavors.power = 63
  preset.flavors.skill = 0
  preset.mildness = 0
  preset.fanCount = 99
  Assert.deepEqual(
    Aprijuice.preset(0),
    { fanCount = 0, mildness = 116, flavors = flavors(22, 0, 10, 0, 0) },
    "returned presets are detached from later caller edits"
  )
  Assert.isNil(Aprijuice.preset(-1), "a negative preset index has no record")
  Assert.isNil(Aprijuice.preset(Aprijuice.PRESET_COUNT), "an index at the preset count has no record")
end

function T.malformed_mixer_inputs_raise_instead_of_producing_values()
  Assert.throws(function()
    Aprijuice.mix({
      queue = { "NOT_APRICORN" },
      flavors = flavors(0, 0, 0, 0, 0),
      mildness = 0,
    })
  end, "an unknown queued Apricorn is an internal error")
  Assert.throws(function()
    Aprijuice.modifiers({ flavors = flavors(64, 0, 0, 0, 0), mildness = 0 })
  end, "a flavor above the supported range is an internal error")
  Assert.throws(function()
    Aprijuice.rank({ flavors = flavors(0, 0, 0, 0, 0), mildness = 256 })
  end, "mildness above the source range is an internal error")
end

return { tests = T }
