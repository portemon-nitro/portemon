-- Source wild mon identity and held-item generation. Identity stages five
-- labeled draws in fixed source order: the synchronizing-lead check first
-- when a synchronizing lead applies, the cute-charm check first when a
-- charming lead applies, then two personality draws, two
-- individual-value draws, and the single held-item roll. The fixed trace
-- is deterministic, not draw-identical to the native generator: natively
-- CreateMonWithNature loops fresh personality draws until the nature
-- matches (pokemon.c), and cute charm mints its personality
-- arithmetically with no personality draws at all
-- (GenPersonalityByGenderAndNature). Exact native personalities are
-- unreachable from any fixed trace (and from any replay whose seed history
-- diverges), so this owner fixes the positions instead: the outcome rules
-- stay native-exact (check odds, nature/gender forcing, held windows)
-- while individual values, held items, and every draw after the identity
-- sit at stable positions. One explicit generation policy extends the
-- trace: forceOnePerfectIV retries whole identity candidates (at most
-- four, like the native TRUE variant) until one carries a 31 IV, with
-- a successful cute-charm check bypassing the retry and only the
-- accepted candidate drawing its held item. Ordinary construction
-- reuses the mon domain factory at an explicit lower boundary:
-- the labeled draws are staged here and served to the factory through a
-- single-use draw adapter, so ability, experience, moves, validation, and
-- native projection stay identical to ordinary creation. A passed
-- synchronize check forces the lead nature onto the drawn personality
-- without extra draws; a passed cute-charm check against a coerceable
-- species forces the opposite lead gender the same way, clearing the low
-- personality byte for a female wild and setting it for a male one.
-- Genderless and single-gender species never roll the check. Held items
-- follow the native percent roll against the 45/95 windows (20/80 behind
-- compound eyes), holding the shared entry unconditionally when both
-- species entries agree, else nothing below the lower window. Unknown
-- species, out-of-range levels, and unknown or mismatched lead abilities
-- fail before any draw is consumed. Pure domain module: no love dependency.
--
-- Structural conventions, verified against the decomp: the TRAINER and
-- FRONTIER battle-type gate in WildMonSetRandomHeldItem (pokemon.c:3748)
-- is structural, not a parameter — trainer mons never pass through this
-- owner (HgssTrainerFactory uses explicit held items) and scenario
-- factories pass through existing records without re-rolling. Egg leads
-- arrive with no lead ability, so the native !isEgg gate is satisfied
-- structurally. Form-specific BASE_ITEM_1/2 resolves at form 0: no wild
-- HGSS alt-form varies its held entries (Unown assigns its form after the
-- held roll natively, encounter_check.c:1352-1356, and holds nothing).

local Errors = require("libs.errors.src.Errors")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonFactory = require("libs.mons.src.gen4.MonFactory")
local Personality = require("libs.mons.src.gen4.Personality")
local Stats = require("libs.mons.src.gen4.Stats")
local U32 = require("libs.codec.src.U32")

---@class WildMonFactory
---@field private _catalog MonCatalog
---@field private _charmap table<string, integer>
---@field private _games table<string, integer>
---@field private _languages table<string, integer>
---@field private _game string
---@field private _language string
local WildMonFactory = {}
WildMonFactory.__index = WildMonFactory

WildMonFactory.SYNCHRONIZE_ABILITY = "synchronize"
WildMonFactory.COMPOUND_EYES_ABILITY = "compoundeyes"
WildMonFactory.CUTE_CHARM_ABILITY = "cute_charm"

WildMonFactory.FEMALE_FORCED_LOW_BYTE = 0
WildMonFactory.MALE_FORCED_LOW_BYTE = 255

---@class WildMonOptions
---@field profile table<string, unknown>
---@field ball string
---@field location integer
---@field terrain integer
---@field date table<string, integer>
---@field leadAbility string?
---@field leadNature integer?
---@field leadGender string?
---@field forcedShiny boolean? scripted launch asking for the source's generated shiny identity
---@field fateful boolean? scripted launch marking the created foe as a fateful encounter
---@field forceOnePerfectIV boolean? bounded perfect-IV candidate retry (native safari generation)

---@class WildMonDraws
---@field personality integer
---@field ivFirst integer
---@field ivSecond integer
---@field held integer single percent roll against the held windows

---@param args { catalog: MonCatalog, items: ItemCatalog, charmap: table<string, integer>, games: table<string, integer>, languages: table<string, integer>, game: string, language: string }
---@return WildMonFactory
function WildMonFactory.new(args)
  assert(type(args) == "table", "wild construction requires an argument record")
  assert(args.catalog ~= nil, "wild construction requires a mon catalog")
  assert(type(args.charmap) == "table", "wild construction requires a charmap")
  assert(type(args.games) == "table", "wild construction requires a game table")
  assert(type(args.languages) == "table", "wild construction requires a language table")
  assert(type(args.game) == "string" and args.games[args.game] ~= nil, "wild construction game must resolve")
  assert(
    type(args.language) == "string" and args.languages[args.language] ~= nil,
    "wild construction language must resolve"
  )
  return setmetatable({
    _catalog = args.catalog,
    _charmap = args.charmap,
    _games = args.games,
    _languages = args.languages,
    _game = args.game,
    _language = args.language,
  }, WildMonFactory)
end

---@return MonsSave.Context
function WildMonFactory:_context()
  return {
    catalog = self._catalog,
    charmap = self._charmap,
    games = self._games,
    languages = self._languages,
  }
end

---@param species unknown
---@return table<string, unknown>
function WildMonFactory:_speciesOrRaise(species)
  if type(species) ~= "string" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "wild construction requires a species key", { species = species })
  end
  assert(type(species) == "string", "wild construction resolves its species key")
  local ok, definition = pcall(self._catalog.species, self._catalog, species)
  if not ok then
    if Errors.is(definition) then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "wild construction names an unknown species", { species = species })
    end
    error(definition, 0)
  end
  assert(type(definition) == "table", "the catalog carries the species definition")
  return definition
end

---@param level unknown
---@param species string
local function checkLevel(level, species)
  if type(level) ~= "number" or level % 1 ~= 0 or level < 1 or level > Stats.MAX_LEVEL then
    Errors.raise(
      "ENCOUNTER_INVALID_INPUT",
      "wild construction level must be an integer in 1.." .. Stats.MAX_LEVEL,
      { species = species, level = level }
    )
  end
end

---@param options WildMonOptions
---@return integer? forced nature, or nil without a synchronizing lead
local function checkLeadAbility(options)
  local leadAbility = options.leadAbility
  if leadAbility == nil then
    if options.leadGender ~= nil then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "a lead gender without cute charm is unused", {
        leadGender = options.leadGender,
      })
    end
    return nil
  end
  if leadAbility == WildMonFactory.COMPOUND_EYES_ABILITY then
    if options.leadNature ~= nil then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "compound eyes takes no lead nature", {
        leadNature = options.leadNature,
      })
    end
    if options.leadGender ~= nil then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "compound eyes takes no lead gender", {
        leadGender = options.leadGender,
      })
    end
    return nil
  end
  if leadAbility == WildMonFactory.CUTE_CHARM_ABILITY then
    if options.leadNature ~= nil then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "cute charm takes no lead nature", {
        leadNature = options.leadNature,
      })
    end
    return nil
  end
  if leadAbility ~= WildMonFactory.SYNCHRONIZE_ABILITY then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "wild construction names an unknown lead ability", {
      leadAbility = leadAbility,
    })
  end
  local leadNature = options.leadNature
  if type(leadNature) ~= "number" or leadNature % 1 ~= 0 or leadNature < 0 or leadNature > Stats.MAX_NATURE then
    Errors.raise(
      "ENCOUNTER_INVALID_INPUT",
      "synchronize coercion requires a lead nature in 0.." .. Stats.MAX_NATURE,
      { leadNature = leadNature }
    )
  end
  assert(type(leadNature) == "number", "coercion carries the lead nature")
  return leadNature
end

---@param options WildMonOptions
---@return string? forced opposite gender, or nil without a charming lead
local function checkCuteCharm(options)
  local leadAbility = options.leadAbility
  if leadAbility == nil or leadAbility == WildMonFactory.COMPOUND_EYES_ABILITY then
    return nil
  end
  if leadAbility ~= WildMonFactory.CUTE_CHARM_ABILITY then
    return nil
  end
  local leadGender = options.leadGender
  if leadGender ~= "male" and leadGender ~= "female" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "cute charm coercion requires a lead gender", {
      leadGender = leadGender,
    })
  end
  assert(leadGender == "male" or leadGender == "female", "coercion carries the lead gender")
  if leadGender == "male" then
    return "female"
  end
  return "male"
end

-- Whether the species can be gender-coerced: single-gender and genderless
-- ratios never roll the cute-charm check, matching the native ratio gate.
---@param speciesDef table<string, unknown>
---@return boolean
local function isGenderCoerceable(speciesDef)
  local ratio = speciesDef.genderRatio
  if type(ratio) ~= "number" or ratio % 1 ~= 0 or ratio < 0 or ratio > 255 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "wild construction names a species with no gender ratio", {
      ratio = ratio,
    })
  end
  assert(type(ratio) == "number", "coercion reads the species gender ratio")
  return ratio ~= 0 and ratio ~= 254 and ratio ~= 255
end

---@param stream table<string, unknown>
local function checkStream(stream)
  if type(stream) ~= "table" or type(stream.nextU16) ~= "function" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "wild construction requires a labeled draw stream", {})
  end
end

-- Forces the lead nature onto a drawn personality, wrapping in u32
-- space exactly as the drawn value would.
---@param personality integer
---@param leadNature integer
---@return integer
local function applyForcedNature(personality, leadNature)
  local forced = personality - (personality % 25) + leadNature
  if forced > U32.MAX then
    forced = forced - U32.MOD
  end
  return forced
end

-- Forces the opposite lead gender onto a drawn personality.
---@param personality integer
---@param forcedGender string
---@return integer
local function applyForcedGender(personality, forcedGender)
  assert(forcedGender == "male" or forcedGender == "female", "coercion carries the forced gender")
  -- NOTE (retail fidelity): the native cute-charm path mints its
  -- personality arithmetically from the forced gender and nature
  -- (GenPersonalityByGenderAndNature, pokemon.c) with no personality
  -- draws at all, so its low byte varies with the nature. The fixed
  -- trace instead draws a personality and forces the gender outcome
  -- arithmetically: clearing the low byte always reads female and
  -- setting it always reads male against every mixed ratio, and
  -- neither operation can overflow the personality. The gender
  -- outcome is native-exact; the minted value is not (see the
  -- module header's fixed-trace policy).
  local forced = personality - (personality % 256)
  if forcedGender == "male" then
    forced = forced + WildMonFactory.MALE_FORCED_LOW_BYTE
  else
    forced = forced + WildMonFactory.FEMALE_FORCED_LOW_BYTE
  end
  return forced
end

-- Whether either staged IV draw carries a perfect 31 in any of its
-- three five-bit fields, the exact split ordinary creation applies.
---@param ivFirst integer
---@param ivSecond integer
---@return boolean
local function hasPerfectIv(ivFirst, ivSecond)
  local function perfect(draw)
    return draw % 32 == 31 or math.floor(draw / 32) % 32 == 31 or math.floor(draw / 1024) % 32 == 31
  end
  return perfect(ivFirst) or perfect(ivSecond)
end

-- Stages the five labeled identity draws, forcing the lead nature onto the
-- drawn personality when the synchronize check passes, or forcing the
-- opposite lead gender when the cute-charm check passes against a
-- coerceable species. At most one check ever draws: synchronize and cute
-- charm never share a lead.
---@param stream table<string, unknown>
---@param leadNature integer?
---@param forcedGender string?
---@param coerceable boolean
---@return WildMonDraws
local function drawIdentity(stream, leadNature, forcedGender, coerceable)
  assert(type(stream.nextU16) == "function", "identity draws consult the labeled stream")
  local draw = stream.nextU16
  local cause = { kind = "encounter" }
  local forced = false
  if leadNature ~= nil then
    local check = draw(stream, "synchronize", cause)
    forced = (check % 2) == 0
  elseif forcedGender ~= nil and coerceable then
    local check = draw(stream, "cute_charm", cause)
    forced = (check % 3) ~= 0
  end
  local low = draw(stream, "personality_low", cause)
  local high = draw(stream, "personality_high", cause)
  local personality = low + high * U32.HALF_BASE
  if forced then
    if leadNature ~= nil then
      personality = applyForcedNature(personality, leadNature)
    else
      assert(forcedGender ~= nil, "coercion carries the forced gender")
      personality = applyForcedGender(personality, forcedGender)
    end
  end
  return {
    personality = personality,
    ivFirst = draw(stream, "iv_first", cause),
    ivSecond = draw(stream, "iv_second", cause),
    held = draw(stream, "held_item", cause),
  }
end

-- Stages identity for the bounded perfect-IV policy: a successful
-- cute-charm check accepts its single candidate with no retry (the
-- native early return); otherwise up to four candidates redraw
-- personality and IVs -- synchronize checking per candidate, as the
-- native per-candidate nature draw does -- until one carries a 31,
-- keeping the fourth regardless. Only the accepted candidate draws
-- its held item, after selection.
---@param stream table<string, unknown>
---@param leadNature integer?
---@param forcedGender string?
---@param coerceable boolean
---@return WildMonDraws
local function drawPerfectIvIdentity(stream, leadNature, forcedGender, coerceable)
  assert(type(stream.nextU16) == "function", "identity draws consult the labeled stream")
  local draw = stream.nextU16
  local cause = { kind = "encounter" }
  ---@type WildMonDraws?
  local accepted = nil
  if leadNature == nil and forcedGender ~= nil and coerceable then
    local check = draw(stream, "cute_charm", cause)
    if check % 3 ~= 0 then
      local low = draw(stream, "personality_low", cause)
      local high = draw(stream, "personality_high", cause)
      accepted = {
        personality = applyForcedGender(low + high * U32.HALF_BASE, forcedGender),
        ivFirst = draw(stream, "iv_first", cause),
        ivSecond = draw(stream, "iv_second", cause),
        held = 0,
      }
    end
  end
  for candidate = 1, 4 do
    if accepted ~= nil then
      break
    end
    local forcedNature = nil
    if leadNature ~= nil and draw(stream, "synchronize", cause) % 2 == 0 then
      forcedNature = leadNature
    end
    local low = draw(stream, "personality_low", cause)
    local high = draw(stream, "personality_high", cause)
    local personality = low + high * U32.HALF_BASE
    if forcedNature ~= nil then
      personality = applyForcedNature(personality, forcedNature)
    end
    local ivFirst = draw(stream, "iv_first", cause)
    local ivSecond = draw(stream, "iv_second", cause)
    if candidate == 4 or hasPerfectIv(ivFirst, ivSecond) then
      accepted = {
        personality = personality,
        ivFirst = ivFirst,
        ivSecond = ivSecond,
        held = 0,
      }
    end
  end
  assert(accepted ~= nil, "perfect-IV generation accepts a candidate within its bound")
  accepted.held = draw(stream, "held_item", cause)
  return accepted
end

-- Serves the staged draws through the exact generator interface ordinary
-- creation consumes: the personality fills the single two-draw slot, then
-- one single slot per individual-value draw. The generator is constructed
-- locally for one creation and never escapes, so no live random state is
-- shared or reseeded.
---@param draws WildMonDraws
---@return Gen4Lcrng
local function stagedGenerator(draws)
  local pending = { draws.personality, draws.ivFirst, draws.ivSecond }
  local generator = Lcrng.new(0)
  function generator:nextU32FromTwoDraws()
    local value = table.remove(pending, 1)
    assert(value ~= nil, "ordinary creation draws its staged personality once")
    return value
  end
  function generator:nextU16()
    local value = table.remove(pending, 1)
    assert(value ~= nil, "ordinary creation draws its staged individual values once")
    return value
  end
  return generator
end

-- Selects the held item from the species entries against the single
-- percent roll. Matching common and rare entries hold unconditionally;
-- otherwise the roll keeps the common entry from the lower window, the
-- rare entry from the upper window, else nothing. Species without entries
-- still consume the roll and hold none.
---@param speciesDef table<string, unknown>
---@param heldRoll integer raw percent roll
---@param compoundEyes boolean
---@return string
function WildMonFactory:_heldItemOrRaise(speciesDef, heldRoll, compoundEyes)
  if type(heldRoll) ~= "number" or heldRoll % 1 ~= 0 or heldRoll < 0 or heldRoll > 65535 then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "wild construction requires a held roll in 0..65535", {})
  end
  assert(type(heldRoll) == "number", "held selection reads its percent roll")
  local heldItems = speciesDef.heldItems
  local commonKey = nil
  local rareKey = nil
  if type(heldItems) == "table" then
    local common = heldItems.common
    if type(common) == "table" and type(common.item) == "string" and common.item ~= "NONE" then
      commonKey = common.item
    end
    local rare = heldItems.rare
    if type(rare) == "table" and type(rare.item) == "string" and rare.item ~= "NONE" then
      rareKey = rare.item
    end
  end
  -- NOTE (retail fidelity): the native windows are 45/95 without
  -- compound eyes and 20/80 with it, against one percent roll.
  local lower = 45
  local upper = 95
  if compoundEyes then
    lower = 20
    upper = 80
  end
  local roll = heldRoll % 100
  local held = "NONE"
  if commonKey ~= nil and commonKey == rareKey then
    held = commonKey
  elseif roll >= lower then
    if roll < upper then
      held = commonKey or "NONE"
    else
      held = rareKey or "NONE"
    end
  end
  if held ~= "NONE" then
    local ok, definition = pcall(self._catalog.item, self._catalog, held)
    if not ok or type(definition) ~= "table" then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "wild construction names an unknown held item", { heldItem = held })
    end
  end
  return held
end

---@param species string
---@param level integer
---@param stream table<string, unknown>
---@param options WildMonOptions
---@param leadNature integer?
---@param forcedGender string?
---@param compoundEyes boolean
---@param forceOnePerfectIV boolean
---@return table<string, unknown>
function WildMonFactory:_createWithLead(
  species,
  level,
  stream,
  options,
  leadNature,
  forcedGender,
  compoundEyes,
  forceOnePerfectIV
)
  local speciesDef = self:_speciesOrRaise(species)
  checkLevel(level, species)
  checkStream(stream)
  if type(options) ~= "table" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "wild construction requires a capture record", { species = species })
  end
  assert(type(options) == "table", "construction reads its capture record")
  assert(compoundEyes == true or compoundEyes == false, "construction reads its compound-eyes fact")
  assert(forceOnePerfectIV == true or forceOnePerfectIV == false, "construction reads its perfect-IV retry fact")
  local coerceable = isGenderCoerceable(speciesDef)
  local draws
  if forceOnePerfectIV then
    draws = drawPerfectIvIdentity(stream, leadNature, forcedGender, coerceable)
  else
    draws = drawIdentity(stream, leadNature, forcedGender, coerceable)
  end
  local held = self:_heldItemOrRaise(speciesDef, draws.held, compoundEyes)
  local inner = MonFactory.new({
    catalog = self._catalog,
    rng = stagedGenerator(draws),
    charmap = self._charmap,
    games = self._games,
    languages = self._languages,
    game = self._game,
    language = self._language,
  })
  local mon = inner:createNormal({
    species = species,
    level = level,
    form = 0,
    profile = options.profile,
    ball = options.ball,
    location = options.location,
    terrain = options.terrain,
    date = options.date,
    heldItem = held,
  })
  return mon
end

-- Builds one wild mon for the given species and level. Scripted encounters
-- share the uniform trace; lead abilities never apply to them. An
-- explicit forceOnePerfectIV option retries identity candidates
-- within the native bound instead; absent or false keeps the
-- ordinary single-candidate trace.
---@param species string
---@param level integer
---@param stream table<string, unknown>
---@param options WildMonOptions
---@return table<string, unknown>
function WildMonFactory:create(species, level, stream, options)
  if type(options) ~= "table" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "wild construction requires a capture record", { species = species })
  end
  assert(type(options) == "table", "construction reads its capture record")
  local forceOnePerfectIV = options.forceOnePerfectIV
  if forceOnePerfectIV ~= nil and forceOnePerfectIV ~= true and forceOnePerfectIV ~= false then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "wild construction perfect-IV retry must be a boolean", {
      species = species,
    })
  end
  local leadAbility = options.leadAbility
  local compoundEyes = leadAbility == WildMonFactory.COMPOUND_EYES_ABILITY
  return self:_createWithLead(
    species,
    level,
    stream,
    options,
    checkLeadAbility(options),
    checkCuteCharm(options),
    compoundEyes,
    forceOnePerfectIV == true
  )
end

-- pokemon.c::GenerateShinyPersonality: one candidate consumes two
-- low-three-bit draws followed by thirteen single-bit draws, each of which
-- shifts the value left two places. The candidate is accepted only when its
-- trainer/opponent parity against the owning trainer identity is shiny, so
-- the palette comes from the drawn identity and never from a cosmetic flag.
-- A coercing lead first rolls its check (cute charm against a coerceable
-- species, else synchronize); a passed check accepts only candidates whose
-- gender or nature matches the lead, redrawing fresh candidates exactly
-- like the native shiny generator. The draws come from the one supplied
-- stream; individual values are drawn once afterwards like every other
-- scripted creation.
---@param stream table<string, unknown>
---@param trainerId integer the owning trainer identity (secret and public ids)
---@param leadNature integer? forced nature behind a passed synchronize check
---@param forcedGender string? forced gender behind a passed cute-charm check
---@param genderRatio integer species gender ratio behind the gender read
---@return WildMonDraws
local function drawShinyIdentity(stream, trainerId, leadNature, forcedGender, genderRatio)
  assert(type(stream.nextU16) == "function", "forced shiny construction consults the labeled stream")
  local draw = stream.nextU16
  local cause = { kind = "encounter" }
  local targetNature = nil
  local targetGender = nil
  if forcedGender ~= nil then
    if draw(stream, "cute_charm", cause) % 3 ~= 0 then
      targetGender = forcedGender
    end
  elseif leadNature ~= nil then
    if draw(stream, "synchronize", cause) % 2 == 0 then
      targetNature = leadNature
    end
  end
  while true do
    local personality = draw(stream, "shiny_personality_low", cause) % 8
    personality = personality + (draw(stream, "shiny_personality_high", cause) % 8) * 8
    for _ = 1, 13 do
      personality = (personality * 4 + draw(stream, "shiny_personality_bit", cause) % 2) % U32.MOD
    end
    if Personality.shiny(trainerId, personality) then
      local natureOk = targetNature == nil or Personality.nature(personality) == targetNature
      local genderOk = targetGender == nil or Personality.gender(genderRatio, personality) == targetGender
      if natureOk and genderOk then
        return {
          personality = personality,
          ivFirst = draw(stream, "iv_first", cause),
          ivSecond = draw(stream, "iv_second", cause),
          held = draw(stream, "held_item", cause),
        }
      end
    end
  end
end

-- Builds one scripted wild mon with a fixed species and level, through the
-- native single-wild generation path: a supplied lead coerces exactly as on
-- the ordinary wild path (synchronize nature, cute-charm gender, compound
-- eyes held windows), and callers that mint identities without a battle
-- lead (native roamers) simply supply none. A launch that asks for the
-- source's forced shiny identity draws it from the same stream before the
-- individual values, and a fateful launch marks the created foe through the
-- mon record; every other scripted launch keeps the ordinary fixed trace,
-- which is no shiny lock: the drawn identity decides.
---@param species string
---@param level integer
---@param stream table<string, unknown>
---@param options WildMonOptions
---@return table<string, unknown>
function WildMonFactory:createStatic(species, level, stream, options)
  if type(options) ~= "table" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "wild construction requires a capture record", { species = species })
  end
  assert(type(options) == "table", "scripted construction reads its capture record")
  local speciesDef = self:_speciesOrRaise(species)
  checkLevel(level, species)
  checkStream(stream)
  local leadNature = checkLeadAbility(options)
  local forcedGender = checkCuteCharm(options)
  local compoundEyes = options.leadAbility == WildMonFactory.COMPOUND_EYES_ABILITY
  local coerceable = isGenderCoerceable(speciesDef)
  local draws
  if options.forcedShiny == true then
    local profile = options.profile
    local trainerId = type(profile) == "table" and profile.trainerId or nil
    if type(trainerId) ~= "number" or trainerId % 1 ~= 0 or trainerId < 0 then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "forced shiny construction requires the owning trainer identity", {
        species = species,
      })
    end
    assert(type(trainerId) == "number", "forced shiny construction reads its trainer identity")
    draws = drawShinyIdentity(
      stream,
      trainerId,
      leadNature,
      (coerceable and forcedGender or nil),
      speciesDef.genderRatio --[[@as integer]]
    )
  else
    draws = drawIdentity(stream, leadNature, forcedGender, coerceable)
  end
  local held = self:_heldItemOrRaise(speciesDef, draws.held, compoundEyes)
  local inner = MonFactory.new({
    catalog = self._catalog,
    rng = stagedGenerator(draws),
    charmap = self._charmap,
    games = self._games,
    languages = self._languages,
    game = self._game,
    language = self._language,
  })
  local mon = inner:createNormal({
    species = species,
    level = level,
    form = 0,
    profile = options.profile,
    ball = options.ball,
    location = options.location,
    terrain = options.terrain,
    date = options.date,
    heldItem = held,
  })
  mon.fatefulEncounter = options.fateful == true
  return mon
end

return WildMonFactory
