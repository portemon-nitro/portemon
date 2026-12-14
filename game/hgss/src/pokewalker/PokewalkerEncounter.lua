-- Pure walker encounter policy: seeded trio selection for one stroll and
-- construction of the real mon record a retained catch becomes at receipt.
-- Selection draws one generator bit per ordered encounter pair from a
-- local generator seeded by the caller, copies the chosen course rows,
-- and reduces every row's step threshold when the companion's types meet
-- the course's advantage types. Receipt construction forces the source
-- nature/gender/ability personality (nature drawn from the stored receipt
-- seed, never the main game's generator), creates the ordinary record in
-- a POKE_BALL at the walker receipt location with the stored held item
-- and moves at base PP, and validates it through the native legality
-- projection. No mutation of inputs, no save access.

local Lcrng = require("libs.mons.src.gen4.Lcrng")
local Mon = require("libs.mons.src.Mon")
local MonFactory = require("libs.mons.src.gen4.MonFactory")
local Moves = require("libs.mons.src.gen4.Moves")
local NativeLegality = require("libs.mons.src.gen4.NativeLegality")
local Personality = require("libs.mons.src.gen4.Personality")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")

---@class PokewalkerEncounterContext
---@field catalog MonCatalog
---@field profile { name: string, gender: integer, trainerId: integer }
---@field game string
---@field language string
---@field charmap table<string, unknown>

local PokewalkerEncounter = {}
PokewalkerEncounter.__index = PokewalkerEncounter

local RECEIPT_LOCATION = 233
local RECEIPT_TERRAIN = 0
local NATURE_COUNT = 24

---@param value unknown
---@return unknown
local function deepCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, item in pairs(value) do
    result[key] = deepCopy(item)
  end
  return result
end

-- Selects the stroll's fixed trio: one seeded draw per ordered pair
-- (rows 1-2, 3-4, 5-6 of the course), each row copied detached, with the
-- threshold reduced to three quarters when any companion type matches
-- any course advantage type.
---@param course table<string, unknown>
---@param companion table<string, unknown>
---@param catalog MonCatalog
---@param seed integer u32 trio selection seed
---@return table[] trio dense three detached encounter records
function PokewalkerEncounter.choose(course, companion, catalog, seed)
  assert(type(course) == "table", "walker trio selection requires the course record")
  assert(type(companion) == "table", "walker trio selection requires the companion record")
  assert(catalog ~= nil, "walker trio selection requires the mon catalog")
  local encounters = course.encounters
  assert(type(encounters) == "table" and #encounters == 6, "walker trio selection requires six encounter rows")
  local advantageTypes = course.advantageTypes
  assert(type(advantageTypes) == "table", "walker trio selection requires the advantage types")
  local form = catalog:form(companion.species --[[@as string]], companion.form --[[@as integer]])
  local matched = false
  for _, companionType in ipairs(form.types) do
    for _, advantageType in ipairs(advantageTypes) do
      if companionType == advantageType then
        matched = true
      end
    end
  end
  local rng = Lcrng.new(seed)
  local trio = {}
  for pair = 0, 2 do
    local draw = rng:nextU16() % 2
    local row = deepCopy(encounters[pair * 2 + 1 + draw])
    if matched then
      row.minimumSteps = math.floor(row.minimumSteps * 75 / 100)
    end
    trio[#trio + 1] = row
  end
  return trio
end

-- Builds the admitted record for one retained catch at receipt. The
-- nature is the receipt seed's first local draw modulo the twenty-four
-- ordinary natures; the same local generator then supplies the factory's
-- ordinary IV draws, so a retry from the same stored seed rebuilds the
-- identical individual. The forced personality pins nature, the
-- descriptor's gender at the species ratio, ability parity with the
-- nature, and a non-shiny value; empty move slots drop out of the dense
-- canonical array and every kept move starts at base PP with no PP ups.
---@param descriptor table<string, unknown> one retained encounter record
---@param context PokewalkerEncounterContext
---@param receiptSeed integer u32 stable seed stored with the catch
---@param date { year: integer, month: integer, day: integer } receipt date
---@return table<string, unknown> validated ordinary mon record
function PokewalkerEncounter.buildCaught(descriptor, context, receiptSeed, date)
  assert(type(descriptor) == "table", "walker receipt requires the catch descriptor")
  assert(type(context) == "table", "walker receipt requires its construction context")
  assert(type(date) == "table", "walker receipt requires the receipt date")
  local catalog = assert(context.catalog, "walker receipt requires the mon catalog") --[[@as MonCatalog]]
  local profile = assert(context.profile, "walker receipt requires the player profile") --[[@as table<string, unknown>]]
  local species = catalog:species(descriptor.species --[[@as string]])
  local rng = Lcrng.new(receiptSeed)
  local nature = rng:nextU16() % NATURE_COUNT
  -- The forced-personality API speaks only male/female; a genderless
  -- descriptor passes the valid male argument and the genderless ratio
  -- itself yields the genderless result, exactly as the source mapping
  -- routes every non-female row through the male branch.
  local forcedGender = descriptor.gender == "female" and "female" or "male"
  local personality = Personality.forcedNatureGenderAbility(
    profile.trainerId --[[@as integer]],
    species.genderRatio,
    nature,
    forcedGender,
    nature % 2
  )
  assert(
    Personality.gender(species.genderRatio, personality) == descriptor.gender,
    "walker receipt gender must follow the descriptor at the species ratio"
  )
  local games = HgssMonService.GAMES
  local languages = HgssMonService.LANGUAGES
  local factory = MonFactory.new({
    catalog = catalog,
    rng = rng,
    charmap = context.charmap,
    games = games,
    languages = languages,
    game = context.game,
    language = context.language,
  })
  local heldItem = descriptor.heldItem
  if heldItem == false or heldItem == nil then
    heldItem = "NONE"
  end
  local mon = factory:createNormal({
    species = descriptor.species --[[@as string]],
    level = descriptor.level --[[@as integer]],
    form = descriptor.form --[[@as integer]],
    profile = profile --[[@as { name: string, gender: integer, trainerId: integer }]],
    ball = "POKE_BALL",
    location = RECEIPT_LOCATION,
    terrain = RECEIPT_TERRAIN,
    date = date,
    heldItem = heldItem --[[@as string]],
    personality = personality,
  })
  local moves = {}
  local descriptorMoves = descriptor.moves --[[@as table<integer, unknown>]]
  assert(type(descriptorMoves) == "table", "walker receipt descriptor requires its move slots")
  for index = 1, #descriptorMoves do
    local moveKey = descriptorMoves[index]
    if type(moveKey) == "string" then
      moves[#moves + 1] = { move = moveKey, pp = Moves.maxPp(catalog:move(moveKey).basePp, 0), ppUps = 0 }
    end
  end
  mon.moves = moves
  local validationContext = {
    catalog = catalog,
    charmap = context.charmap,
    games = games,
    languages = languages,
  }
  local canonical = Mon.validate(mon, validationContext)
  NativeLegality.project(canonical, validationContext)
  return canonical
end

return PokewalkerEncounter
