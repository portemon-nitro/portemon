-- The Ruins of Alph hidden-chamber reactions at the field-use seam: the
-- source chamber checks name one exact entrance room, the fixed tile
-- (6, 3), and north facing for each of the Escape Rope, Flash, and Water
-- Stone reactions, and each reaction is its own room script. Every other
-- room, tile, facing, or action pairing stays on the ordinary field-use
-- route. The captured context and eligibility policy keep answering the
-- ordinary routes exactly as before.

local Assert = require("tests.support.Assert")
local FieldMoveContext = require("game.hgss.src.field.FieldMoveContext")
local FieldMovePolicy = require("libs.hgss.src.field.FieldMovePolicy")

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

return { tests = T }
