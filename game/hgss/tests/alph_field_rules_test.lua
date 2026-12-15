-- The Ruins of Alph hidden-chamber reactions at the field-use seam: the
-- source chamber checks name one exact entrance room, the fixed tile
-- (6, 3), and north facing for each of the Escape Rope, Flash, and Water
-- Stone reactions, and each reaction is its own room script. Every other
-- room, tile, facing, or action pairing stays on the ordinary field-use
-- route. The captured context and eligibility policy keep answering the
-- ordinary routes exactly as before.

local Assert = require("tests.support.Assert")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldMoveContext = require("game.hgss.src.field.FieldMoveContext")
local FieldMovePolicy = require("libs.hgss.src.field.FieldMovePolicy")
local PokedexDexFixture = require("libs.hgss.tests.mons.pokedex_dex_fixture")
local PokedexKnowledge = require("libs.hgss.src.mons.PokedexKnowledge")
local PokedexScriptService = require("game.hgss.src.pokedex.PokedexScriptService")
local Schema = require("libs.script.src.Schema")

local T = {}

local RULES_MODULE = "libs.hgss.src.field.AlphRules"

---@param behavior string
---@return table
local function requireRules(behavior)
  local ok, loaded = pcall(require, RULES_MODULE)
  Assert.isTrue(ok, "missing Alph chamber owner: " .. behavior)
  return assert(loaded)
end

local NORTHEAST = "MAP_RUINS_OF_ALPH_NORTHEAST_ENTRANCE_FIRST_ROOM"
local SOUTHEAST = "MAP_RUINS_OF_ALPH_SOUTHEAST_ENTRANCE_FIRST_ROOM"
local SOUTHWEST = "MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_FIRST_ROOM"

function T.each_source_spot_selects_its_exact_chamber_reaction()
  local Rules = requireRules("the exact chamber reactions")
  Assert.deepEqual(
    Rules.hiddenReaction(NORTHEAST, 6, 3, "north", "escape_rope"),
    { action = "escape_rope", scriptId = "vanilla.hgss.scr_seq.0039.script_002" },
    "the Escape Rope spot selects the northeast chamber script"
  )
  Assert.deepEqual(
    Rules.hiddenReaction(SOUTHEAST, 6, 3, "north", "flash"),
    { action = "flash", scriptId = "vanilla.hgss.scr_seq.0041.script_002" },
    "the Flash spot selects the southeast chamber script"
  )
  Assert.deepEqual(
    Rules.hiddenReaction(SOUTHWEST, 6, 3, "north", "water_stone"),
    { action = "water_stone", scriptId = "vanilla.hgss.scr_seq.0043.script_002" },
    "the Water Stone spot selects the southwest chamber script"
  )
end

function T.neighbouring_facts_never_select_a_reaction()
  local Rules = requireRules("chamber reaction refusals")
  local spots = {
    { NORTHEAST, "escape_rope" },
    { SOUTHEAST, "flash" },
    { SOUTHWEST, "water_stone" },
  }
  for _, spot in ipairs(spots) do
    local mapSymbol, action = spot[1], spot[2]
    Assert.isNil(Rules.hiddenReaction(mapSymbol, 5, 3, "north", action), action .. " refuses the western neighbour")
    Assert.isNil(Rules.hiddenReaction(mapSymbol, 6, 2, "north", action), action .. " refuses the front neighbour")
    Assert.isNil(Rules.hiddenReaction(mapSymbol, 6, 4, "north", action), action .. " refuses the rear neighbour")
    Assert.isNil(Rules.hiddenReaction(mapSymbol, 6, 3, "south", action), action .. " refuses a south facing")
    Assert.isNil(Rules.hiddenReaction(mapSymbol, 6, 3, "east", action), action .. " refuses an east facing")
    Assert.isNil(Rules.hiddenReaction(mapSymbol, 6, 3, "west", action), action .. " refuses a west facing")
    Assert.isNil(
      Rules.hiddenReaction("MAP_RUINS_OF_ALPH_UNDERGROUND_HALL", 6, 3, "north", action),
      action .. " refuses the underground hall"
    )
    Assert.isNil(Rules.hiddenReaction("MAP_ROUTE_29", 6, 3, "north", action), action .. " refuses ordinary maps")
  end
end

function T.a_reaction_never_fires_for_another_actions_spot()
  local Rules = requireRules("cross-action chamber refusals")
  Assert.isNil(Rules.hiddenReaction(NORTHEAST, 6, 3, "north", "flash"), "Flash never fires in the Escape Rope room")
  Assert.isNil(
    Rules.hiddenReaction(NORTHEAST, 6, 3, "north", "water_stone"),
    "the Water Stone never fires in the Escape Rope room"
  )
  Assert.isNil(
    Rules.hiddenReaction(SOUTHEAST, 6, 3, "north", "escape_rope"),
    "the Escape Rope never fires in the Flash room"
  )
  Assert.isNil(Rules.hiddenReaction(SOUTHWEST, 6, 3, "north", "flash"), "Flash never fires in the Water Stone room")
end

-- The chamber reaction scripts are the room-shake scripts, never the
-- inscription scripts that open the hidden room itself: no reaction names
-- the second script of its room.
function T.no_reaction_selects_the_inscription_script()
  local Rules = requireRules("inscription script exclusion")
  for _, spot in ipairs({
    { NORTHEAST, "escape_rope" },
    { SOUTHEAST, "flash" },
    { SOUTHWEST, "water_stone" },
  }) do
    local reaction = Rules.hiddenReaction(spot[1], 6, 3, "north", spot[2])
    Assert.isTrue(reaction ~= nil, spot[2] .. " selects a reaction at its spot")
    Assert.isFalse(reaction.scriptId:sub(-3) == "001", spot[2] .. " never selects the inscription script")
  end
end

local function fieldUse(overrides)
  local value = {
    flyAllowed = true,
    teleportAllowed = true,
    escapeAllowed = true,
    alphFlashRoom = false,
    alphEscapeRopeRoom = false,
    icePathB2F = false,
    cave = false,
    unionOrColosseum = false,
    bikeAllowed = true,
  }
  for key, item in pairs(overrides or {}) do
    value[key] = item
  end
  return value
end

local function policyContext(overrides)
  local context = {
    badges = {},
    humanFollower = false,
    rocketCostume = false,
    weatherId = 0,
    alphFlashSpot = false,
    alphEscapeRopeSpot = false,
    fieldUse = fieldUse({ escapeAllowed = false }),
  }
  for key, item in pairs(overrides or {}) do
    context[key] = item
  end
  return context
end

-- The pre-existing eligibility seam keeps its answers: the Flash room spot
-- needs no badge, the Escape Rope spot admits the rope where the cave rule
-- would refuse it, and off-spot the ordinary refusals stand.
function T.ordinary_eligibility_keeps_its_answers_at_the_spots()
  local flash = FieldMoveContext.capture({
    badges = {},
    mapSymbol = SOUTHEAST,
    mapId = 314,
    fieldUse = fieldUse({ alphFlashRoom = true }),
    avatarMode = "walking",
    humanFollower = false,
    followingMon = false,
    rocketCostume = false,
    safari = false,
    palPark = false,
    bikeLocked = false,
    weatherId = 0,
    facingActor = nil,
    surfEdge = false,
    facingWaterfall = false,
    facingWhirlpool = false,
    climbTile = false,
    headbuttTree = false,
    fishingWater = false,
    bikeHostileGround = false,
    localX = 6,
    localZ = 3,
    facing = "north",
  })
  Assert.equal(FieldMovePolicy.check("flash", flash).kind, "ok", "Flash at its spot needs no badge")

  Assert.equal(
    FieldMovePolicy.checkEscapeRope(policyContext({ alphEscapeRopeSpot = true })).kind,
    "ok",
    "the Escape Rope spot admits the rope outside escape-permitted caves"
  )
  Assert.equal(
    FieldMovePolicy.checkEscapeRope(policyContext()).kind,
    "not_here",
    "off the spot the ordinary cave refusal stands"
  )
end

-- The step-encounter gate and the Sinjoh form pick are separate native
-- rules: the gate needs any one puzzle flag (the Sinjoh pool itself is
-- never the gate), and the Sinjoh pick spends exactly one draw with no
-- radio consultation.
function T.step_gate_needs_any_puzzle_flag_and_sinjoh_spends_one_draw()
  local Rules = requireRules("the Sinjoh gate and form pick")
  Assert.isFalse(Rules.hasAnyPuzzleFlag({ false, false, false, false }), "no puzzle solved keeps the gate shut")
  Assert.isTrue(Rules.hasAnyPuzzleFlag({ false, true, false, false }), "one puzzle solved opens the gate")
  Assert.deepEqual(
    Rules.availableForms({ false, false, false, false }, { sinjoh = true }),
    { 26, 27 },
    "the Sinjoh pool stands regardless of puzzle flags"
  )

  local draws = 0
  local stream = {
    nextU16 = function()
      draws = draws + 1
      return 3
    end,
  }
  local caught = { [26] = true }
  local form = Rules.chooseForm({ 26, 27 }, caught, true, stream, true)
  Assert.equal(draws, 1, "the Sinjoh pick spends exactly one draw even with the radio on")
  Assert.equal(form, 27, "the single draw indexes the punctuation pool natively")

  draws = 0
  local ordinary = Rules.chooseForm({ 26, 27 }, caught, true, stream, false)
  Assert.equal(draws, 2, "the ordinary radio path spends its gate draw plus the pick draw")
  Assert.equal(ordinary, 27, "the passed radio gate narrows the pool to the uncaught form")
end

-- Source pools in puzzle order (EncounterGen_ChooseUnownForm): Kabuto,
-- Aerodactyl, Omanyte, Ho-Oh; every flag mask unlocks exactly its pools.
local SOURCE_POOLS = {
  { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9 },
  { 17, 18, 19, 20, 21 },
  { 10, 11, 12, 13, 14, 15, 16 },
  { 22, 23, 24, 25 },
}

function T.every_flag_mask_unlocks_exactly_its_source_pools()
  local Rules = requireRules("the unlocked form pools")
  for mask = 0, 15 do
    local flags = {}
    local expected = {}
    for index = 1, 4 do
      flags[index] = mask % (2 ^ index) >= 2 ^ (index - 1)
      if flags[index] then
        for _, form in ipairs(SOURCE_POOLS[index]) do
          expected[#expected + 1] = form
        end
      end
    end
    Assert.deepEqual(
      Rules.availableForms(flags, {}),
      expected,
      "flag mask " .. mask .. " unlocks its pools in source puzzle order"
    )
  end
  Assert.deepEqual(
    Rules.availableForms({ true, true, true, true }, { sinjoh = true }),
    { 26, 27 },
    "the Sinjoh map pool is the two punctuation forms regardless of puzzle flags"
  )
end

-- A scripted draw stream: values are served in order and the draw count is
-- the observable rng consumption the native choice sequence spends.
local function drawStream(values)
  local draws = 0
  return {
    count = function()
      return draws
    end,
    nextU16 = function()
      draws = draws + 1
      return values[draws] or 0
    end,
  }
end

function T.radio_gate_spends_its_draw_only_at_the_source_boundaries()
  local Rules = requireRules("the radio form choice")
  local available = { 0, 1, 2, 3 }
  local caughtOne = { [0] = true }

  local gate49 = drawStream({ 49, 0 })
  Assert.equal(
    Rules.chooseForm(available, caughtOne, true, gate49, false),
    1,
    "a gate draw of 49 narrows to the uncaught pool and picks its first form"
  )
  Assert.equal(gate49.count(), 2, "the passed radio gate spends the gate draw plus the pick draw")

  local gate50 = drawStream({ 50, 0 })
  Assert.equal(
    Rules.chooseForm(available, caughtOne, true, gate50, false),
    0,
    "a gate draw of 50 keeps the whole pool, caught form included"
  )
  Assert.equal(gate50.count(), 2, "the refused radio gate still spends its gate draw")

  local radioOff = drawStream({ 1 })
  Assert.equal(
    Rules.chooseForm(available, caughtOne, false, radioOff, false),
    1,
    "with the radio off the pick indexes the whole pool directly"
  )
  Assert.equal(radioOff.count(), 1, "the radio-off path spends no gate draw")

  local allCaught = drawStream({ 1 })
  local everyForm = { [0] = true, [1] = true, [2] = true, [3] = true }
  Assert.equal(
    Rules.chooseForm(available, everyForm, true, allCaught, false),
    1,
    "with every form caught the pick still indexes the whole pool"
  )
  Assert.equal(allCaught.count(), 1, "an empty uncaught pool never spends the radio gate draw")

  local empty = drawStream({})
  Assert.isNil(Rules.chooseForm({}, {}, true, empty, false), "an empty pool chooses no form")
  Assert.equal(empty.count(), 0, "an empty pool spends no draw")
end

function T.only_the_four_gated_maps_carry_encounter_facts()
  local Rules = requireRules("the gated encounter maps")
  local flags = { true, false, true, false }
  for _, mapSymbol in ipairs({
    "MAP_RUINS_OF_ALPH_UNDERGROUND_HALL",
    "MAP_RUINS_OF_ALPH_UNDERGROUND_HALL_SINJOH_EVENT",
    "MAP_RUINS_OF_ALPH_UNDERGROUND_HALL_SINJOH_EVENT_2",
  }) do
    local facts = Rules.encounterFacts(mapSymbol, flags, { 26, 26 })
    Assert.isTrue(
      facts ~= nil and facts.gated and not facts.sinjoh,
      mapSymbol .. " is gated without punctuation form choice"
    )
    Assert.deepEqual(facts.flags, flags, mapSymbol .. " carries the puzzle flags in source order")
    Assert.deepEqual(facts.caught, { [26] = true }, mapSymbol .. " deduplicates the caught forms into facts")
  end
  local sinjoh = Rules.encounterFacts("MAP_RUINS_OF_ALPH_HALL_ENTRANCE_SINJOH_EVENT", flags, {})
  Assert.isTrue(sinjoh ~= nil and sinjoh.sinjoh, "only the hall entrance Sinjoh map chooses punctuation forms")
  Assert.isNil(
    Rules.encounterFacts("MAP_RUINS_OF_ALPH", flags, {}),
    "the outside ruins map carries no gated encounter facts"
  )
  Assert.isNil(Rules.encounterFacts("MAP_ROUTE_29", flags, {}), "ordinary maps carry no gated encounter facts")
end

local function dexServiceWithForms(caughtForms, seenForms)
  local monCatalog = PokedexDexFixture.makeCatalog()
  local pokedexCatalog = PokedexDexFixture.buildPokedexCatalog()
  local owner = PokedexKnowledge.new(PokedexDexFixture.refs(monCatalog, pokedexCatalog))
  local function observe(form, kind)
    local specimen = PokedexDexFixture.makeMon(monCatalog, { species = "UNOWN", form = form, personality = 0 })
    owner:prepareChanges({ observations = { { kind = kind, specimen = owner:describe(specimen) } } }):publish()
  end
  for _, form in ipairs(seenForms or {}) do
    observe(form, "seen")
  end
  for _, form in ipairs(caughtForms or {}) do
    observe(form, "caught")
  end
  local service = PokedexScriptService.new({
    dex = owner,
    catalog = pokedexCatalog,
    profile = {},
    eventState = FieldEventState.new(),
  })
  return service, owner, monCatalog, pokedexCatalog
end

-- The native count reads every caught form (letters and punctuation),
-- while the alphabet predicate reads caught letters only; sightings and
-- repeat catches never move either answer, and catch order is the
-- acquisition order in the knowledge owner.
function T.caught_count_covers_punctuation_while_the_predicate_stays_letters_only()
  local lettersExceptZ = {}
  for form = 0, 24 do
    lettersExceptZ[#lettersExceptZ + 1] = form
  end
  local service = dexServiceWithForms(lettersExceptZ, { 25, 26, 27 })
  Assert.equal(service:caughtUnownCount(), 25, "seen-only forms never count as caught")
  Assert.isFalse(service:caughtAllUnownLetters(), "twenty-five letters do not satisfy the alphabet predicate")

  local substituted, substitutedOwner, substitutedCatalog = dexServiceWithForms(lettersExceptZ, {})
  substitutedOwner
    :prepareChanges({
      observations = {
        {
          kind = "caught",
          specimen = substitutedOwner:describe(
            PokedexDexFixture.makeMon(substitutedCatalog, { species = "UNOWN", form = 26, personality = 0 })
          ),
        },
      },
    })
    :publish()
  Assert.equal(
    substituted:caughtUnownCount(),
    26,
    "twenty-five letters plus one punctuation form count as twenty-six caught"
  )
  Assert.isFalse(substituted:caughtAllUnownLetters(), "a punctuation form never substitutes for the missing letter")

  local allForms = {}
  for form = 0, 27 do
    allForms[#allForms + 1] = form
  end
  local complete, completeOwner, monCatalog, pokedexCatalog = dexServiceWithForms(allForms, {})
  Assert.equal(complete:caughtUnownCount(), 28, "all twenty-eight caught forms count")
  Assert.isTrue(complete:caughtAllUnownLetters(), "all twenty-six letters satisfy the alphabet predicate")
  Assert.deepEqual(completeOwner:caughtVariants("UNOWN"), allForms, "caught forms keep native acquisition order")
  local restored = PokedexKnowledge.restore(completeOwner:bucket(), PokedexDexFixture.refs(monCatalog, pokedexCatalog))
  Assert.deepEqual(restored:caughtVariants("UNOWN"), allForms, "caught order round-trips through the save bucket")

  local repeated = dexServiceWithForms({ 7, 7, 7 }, { 7 })
  Assert.equal(repeated:caughtUnownCount(), 1, "repeat catches of one form count once")
  Assert.isFalse(repeated:caughtAllUnownLetters(), "one repeated form never satisfies the alphabet predicate")
end

function T.count_help_describes_the_full_caught_form_count()
  local notes = nil
  for _, section in ipairs(Schema.CONSTRUCTORS) do
    for _, entry in ipairs(section.rows or {}) do
      if entry.signature == "S.caughtUnownCount(spec)" then
        notes = entry.notes
      end
    end
  end
  Assert.notNil(notes, "the count constructor documents its semantics")
  Assert.isTrue(
    tostring(notes):find("punctuation", 1, true) ~= nil,
    "the count help names the punctuation forms it includes, got: " .. tostring(notes)
  )
  Assert.isTrue(
    tostring(notes):find("alphabet letters only", 1, true) == nil,
    "the count help must not claim a letters-only count, got: " .. tostring(notes)
  )
end

return { tests = T }
