-- Named creation policies: the starter wrapper pins every source value
-- for its candidate, and the script-gift wrapper applies held item, form,
-- and ability overrides after ordinary creation, rejecting combinations
-- the final form cannot represent.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")

local T = {}

local function throwsCode(code, fn)
  local err = Assert.throws(fn)
  Assert.isTrue(Errors.is(err), "expected a structured error")
  Assert.equal(err.code, code)
end

function T.starter_creation_pins_policy_values()
  local catalog = CatalogFixture.makeCatalog()
  local context = CatalogFixture.domainContext(catalog)
  local MonFactory = require("libs.mons.src.gen4.MonFactory")
  local Experience = require("libs.mons.src.gen4.Experience")
  local Personality = require("libs.mons.src.gen4.Personality")
  local BoxCodec = require("libs.mons.src.gen4.BoxCodec")
  local args = CatalogFixture.factoryArgs(0x22222222, catalog)
  local factory = MonFactory.new(args)

  local mon = factory:createStarter({
    species = "CHIKORITA",
    profile = CatalogFixture.profile(),
    location = 7,
    date = CatalogFixture.metDate(),
  })

  Assert.equal(mon.species, "CHIKORITA")
  Assert.equal(mon.form, 0)
  Assert.equal(mon.personality, 3481990971)
  Assert.equal(Personality.nature(mon.personality), 21)
  Assert.equal(Personality.gender(31, mon.personality), "male")
  Assert.deepEqual(mon.ivs, {
    hp = 30,
    attack = 1,
    defense = 12,
    speed = 16,
    specialAttack = 13,
    specialDefense = 19,
  })
  Assert.equal(mon.experience, 135)
  Assert.equal(Experience.level(catalog:growthCurve("medium_slow"), mon.experience), 5)
  Assert.equal(mon.ability, "OVERGROW")
  Assert.equal(mon.heldItem, "NONE")
  Assert.equal(mon.origin.ball, "POKE_BALL")
  Assert.equal(mon.origin.trainerId, 2271560481)
  Assert.equal(mon.origin.trainerName, "RED")
  Assert.equal(mon.met.level, 5)
  Assert.equal(mon.met.location, 7)
  Assert.equal(mon.met.terrain, 12)
  Assert.deepEqual(mon.moves, {
    { move = "TACKLE", pp = 35, ppUps = 0 },
    { move = "GROWL", pp = 40, ppUps = 0 },
  })
  Assert.equal(mon.condition.currentHp, 21)
  Assert.equal(args.rng:capture().calls, 4)

  local encoded = BoxCodec.encode(mon, context)
  Assert.equal(#encoded, 136)
end

function T.script_gift_applies_item_form_and_ability_after_creation()
  local catalog = CatalogFixture.makeCatalog()
  local context = CatalogFixture.domainContext(catalog)
  local MonFactory = require("libs.mons.src.gen4.MonFactory")
  local BoxCodec = require("libs.mons.src.gen4.BoxCodec")
  local args = CatalogFixture.factoryArgs(0x33333333, catalog)
  local factory = MonFactory.new(args)

  local mon = factory:createScriptGift({
    species = "EEVEE",
    level = 5,
    form = 1,
    profile = CatalogFixture.profile(),
    location = 11,
    date = CatalogFixture.metDate(),
    heldItem = "SITRUS_BERRY",
    ability = "ADAPTABILITY",
  })

  Assert.equal(mon.personality, 3264344792)
  -- The drawn personality selects the first ability slot, so the final
  -- second-slot ability proves the override ran after ordinary creation.
  Assert.equal(mon.personality % 2, 0)
  Assert.equal(mon.ability, "ADAPTABILITY")
  Assert.equal(mon.form, 1)
  Assert.equal(mon.heldItem, "SITRUS_BERRY")
  Assert.equal(mon.origin.ball, "POKE_BALL")
  Assert.equal(mon.met.terrain, 24)
  Assert.equal(mon.met.location, 11)
  Assert.equal(mon.met.level, 5)
  Assert.deepEqual(mon.moves, {
    { move = "TACKLE", pp = 35, ppUps = 0 },
    { move = "TAIL_WHIP", pp = 30, ppUps = 0 },
  })
  Assert.equal(mon.condition.currentHp, 20)
  Assert.equal(args.rng:capture().calls, 4)

  local encoded = BoxCodec.encode(mon, context)
  Assert.equal(#encoded, 136)

  -- An ability outside the final form fails at semantic record admission.
  throwsCode("MON_RECORD_INVALID", function()
    factory:createScriptGift({
      species = "EEVEE",
      level = 5,
      form = 1,
      profile = CatalogFixture.profile(),
      location = 11,
      date = CatalogFixture.metDate(),
      heldItem = "SITRUS_BERRY",
      ability = "OVERGROW",
    })
  end)
  -- The alternate form's ability is consistent now, so admission reaches the
  -- held-item identity, which the item catalog itself rejects.
  throwsCode("ITEM_RECORD_INVALID", function()
    factory:createScriptGift({
      species = "EEVEE",
      level = 5,
      form = 1,
      profile = CatalogFixture.profile(),
      location = 11,
      date = CatalogFixture.metDate(),
      heldItem = "BOGUS_ITEM",
    })
  end)
end

-- The source unhatched script-gift egg: a level-1 form-zero egg in a
-- Poke Ball whose friendship is the personal egg cycles, whose egg
-- record carries the receipt location and date, and whose meeting
-- record is cleared to location zero, no date, and level zero. The
-- biological species stays on the record while the default display
-- resolves to the localized egg label, with no custom nickname,
-- fateful encounter, or inherited moves. Generation draws the exact
-- four normal values; the caller owns party insertion.
function T.script_egg_pins_the_unhatched_gift_shape()
  local catalog = CatalogFixture.makeCatalog()
  local args = CatalogFixture.factoryArgs(0x12345678, catalog)
  local MonFactory = require("libs.mons.src.gen4.MonFactory")
  local factory = MonFactory.new(args)

  local mon = factory:createScriptEgg({
    species = "PICHU",
    profile = CatalogFixture.profile(),
    location = 2014,
    date = { year = 2009, month = 9, day = 13 },
  })

  Assert.equal(mon.species, "PICHU")
  Assert.equal(mon.form, 0)
  Assert.equal(mon.personality, 0x84EA0B71)
  Assert.deepEqual(mon.ivs, {
    hp = 10,
    attack = 12,
    defense = 22,
    speed = 0,
    specialAttack = 7,
    specialDefense = 29,
  })
  Assert.equal(mon.experience, 0)
  Assert.equal(mon.friendship, 20)
  Assert.equal(mon.ability, "STATIC")
  Assert.equal(mon.heldItem, "NONE")
  Assert.equal(mon.origin.ball, "POKE_BALL")
  Assert.equal(mon.origin.trainerId, 2271560481)
  Assert.equal(mon.origin.trainerName, "RED")
  Assert.isTrue(mon.isEgg)
  Assert.isNil(mon.nickname)
  Assert.isFalse(mon.fatefulEncounter)
  Assert.deepEqual(mon.egg, { location = 2014, date = { year = 2009, month = 9, day = 13 } })
  Assert.deepEqual(mon.met, { location = 0, level = 0, terrain = 0 })
  Assert.deepEqual(mon.moves, {
    { move = "TACKLE", pp = 35, ppUps = 0 },
  })
  Assert.equal(mon.condition.currentHp, 11)
  Assert.equal(require("libs.mons.src.Mon").displayName(mon, catalog), "EGG")
  local captured = args.rng:capture()
  Assert.equal(captured.calls, 4)
  Assert.equal(captured.state, 0xF4E023DC)
end

-- The event-locked Spiky-Ear Pichu distribution: a fixed level-30 form-1
-- Pichu with the source moveset at full power points, the Zap Plate, and
-- an arithmetically forced Naughty female personality (no generator
-- draws), exactly like the retail ROM.
function T.spiky_ear_pichu_pins_the_event_distribution()
  local catalog = CatalogFixture.makeCatalog()
  local Personality = require("libs.mons.src.gen4.Personality")
  local MonFactory = require("libs.mons.src.gen4.MonFactory")
  local args = CatalogFixture.factoryArgs(0x5151ED, catalog)
  local factory = MonFactory.new(args)

  local mon = factory:createSpikyEarPichu({
    profile = CatalogFixture.profile(),
    location = 7,
    date = CatalogFixture.metDate(),
  })

  Assert.equal(mon.species, "PICHU")
  Assert.equal(mon.form, 1, "the event form is applied")
  Assert.equal(mon.met.level, 30)
  Assert.equal(mon.ability, "STATIC")
  Assert.equal(mon.heldItem, "ZAP_PLATE")
  Assert.equal(Personality.nature(mon.personality), 4, "the forced nature is Naughty")
  Assert.equal(Personality.gender(127, mon.personality), "female", "the forced pid reads female")
  Assert.equal(mon.personality % 2, 0, "the forced pid keeps the ability parity")
  Assert.deepEqual(mon.moves, {
    { move = "HELPING_HAND", pp = 20, ppUps = 0 },
    { move = "VOLT_TACKLE", pp = 15, ppUps = 0 },
    { move = "SWAGGER", pp = 15, ppUps = 0 },
    { move = "PAIN_SPLIT", pp = 20, ppUps = 0 },
  })
  Assert.equal(mon.origin.ball, "POKE_BALL")
  Assert.equal(mon.met.terrain, 24)
  Assert.equal(mon.met.location, 7)
  Assert.equal(mon.origin.trainerId, CatalogFixture.profile().trainerId)
  Assert.isFalse(mon.isEgg, "the gift arrives as a mon")
  Assert.equal(mon.egg.location, 0)
  Assert.isFalse(mon.fatefulEncounter, "the gift itself is not fateful")
  -- The forced personality consumes no generator draws: only the two
  -- individual-value draws run, exactly like the source CreateMon with a
  -- fixed personality.
  Assert.equal(args.rng:capture().calls, 2)
end

-- A script gift that names an alternate form but no ability takes that form's
-- own ability slot (native UpdateBoxMonAbility), so a form-1 gift is a
-- consistent record instead of the base form's ability on an alternate form.
function T.script_gift_alternate_form_takes_its_own_ability_slot()
  local MonFactory = require("libs.mons.src.gen4.MonFactory")
  local catalog = require("libs.mons.tests.catalog_fixture").makeCatalog()
  local factory = MonFactory.new(require("libs.mons.tests.catalog_fixture").factoryArgs(0x33333333, catalog))
  local formOne = catalog:form("EEVEE", 1).abilities
  local gift = factory:createScriptGift({
    species = "EEVEE",
    level = 5,
    form = 1,
    profile = catalog and require("libs.mons.tests.catalog_fixture").profile(),
    location = 11,
    date = require("libs.mons.tests.catalog_fixture").metDate(),
    heldItem = "NONE",
  })
  Assert.equal(gift.form, 1)
  Assert.isTrue(
    gift.ability == formOne[1] or gift.ability == formOne[2],
    "the alternate form's own ability slot applies instead of the base form's"
  )
end

-- Hatch reconstruction keeps the source's derived-health and cleared-terrain
-- rules: a Shedinja always stays at one HP, and the source copies no meeting
-- terrain through HatchEgg_RecreateMon.
function T.bred_and_hatched_records_clamp_shedinja_and_clear_hatch_terrain()
  local catalog = CatalogFixture.makeCatalog()
  local MonFactory = require("libs.mons.src.gen4.MonFactory")
  local factory = MonFactory.new(CatalogFixture.factoryArgs(0x42424242, catalog))

  local mother = {
    species = "SHEDINJA",
    form = 0,
    heldItem = "NONE",
    personality = 0,
    moves = {},
    ivs = { hp = 1, attack = 2, defense = 3, speed = 4, specialAttack = 5, specialDefense = 6 },
    origin = { trainerId = 1, language = "english" },
  }
  local father = {
    species = "SHEDINJA",
    form = 0,
    heldItem = "NONE",
    personality = 1,
    moves = {},
    ivs = { hp = 7, attack = 8, defense = 9, speed = 10, specialAttack = 11, specialDefense = 12 },
    origin = { trainerId = 2, language = "english" },
  }
  local bred = factory:createBredEgg({
    species = "SHEDINJA",
    form = 0,
    personality = 0x12345678,
    moves = {},
    parents = { mother, father },
    profile = CatalogFixture.profile(),
    location = 2014,
    date = CatalogFixture.metDate(),
  })
  Assert.equal(bred.condition.currentHp, 1, "a bred Shedinja egg keeps the source one-HP condition")

  local egg = factory:createScriptEgg({
    species = "SHEDINJA",
    profile = CatalogFixture.profile(),
    location = 2014,
    date = CatalogFixture.metDate(),
  })
  egg.met.terrain = 12
  local hatched = factory:createHatchedMon({ egg = egg })
  Assert.equal(hatched.condition.currentHp, 1, "a hatched Shedinja keeps the source one-HP condition")
  Assert.equal(hatched.met.terrain, 0, "HatchEgg_RecreateMon copies no meeting terrain")

  local traded = factory:createNpcTrade({
    species = "SHEDINJA",
    level = 1,
    personality = 0x12345678,
    otId = 9,
    otName = "BLUE",
    otGender = 1,
    language = "english",
    heldItem = "NONE",
    nickname = "SHEDINJA",
    ivs = { hp = 1, attack = 2, defense = 3, speed = 4, specialAttack = 5, specialDefense = 6 },
    contest = { cool = 0, beauty = 0, cute = 0, smart = 0, tough = 0 },
    location = 7,
    date = CatalogFixture.metDate(),
  })
  Assert.equal(traded.condition.currentHp, 1, "the NPC trade recompute also clamps Shedinja")
end

return { tests = T }
