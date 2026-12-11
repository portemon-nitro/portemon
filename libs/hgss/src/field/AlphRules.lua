-- Source Ruins of Alph chamber and Unown-form rules: the exact hidden-room
-- reactions (alph_checks.c), the unlocked form pools and choice order
-- (encounter_check.c EncounterGen_ChooseUnownForm), and the encounter-map
-- facts the encounter service gates on. Pure semantic facts only: event
-- flags and caught forms arrive read-only from the caller, selection draws
-- from the supplied stream, and no query draws.

local AlphRules = {}

-- Source: CheckUseEscapeRopeInAlphChamber / CheckUseFlashInAlphChamber /
-- CheckUseWaterStoneInAlphChamber. Each reaction runs its room's compiled
-- script index 2 (the shake that opens the secret room); the inscription
-- script at index 1 is a separate opening task and never a reaction.
local REACTIONS = {
  ["MAP_RUINS_OF_ALPH_NORTHEAST_ENTRANCE_FIRST_ROOM"] = {
    action = "escape_rope",
    scriptId = "vanilla.hgss.scr_seq.0039.script_002",
  },
  ["MAP_RUINS_OF_ALPH_SOUTHEAST_ENTRANCE_FIRST_ROOM"] = {
    action = "flash",
    scriptId = "vanilla.hgss.scr_seq.0041.script_002",
  },
  ["MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_FIRST_ROOM"] = {
    action = "water_stone",
    scriptId = "vanilla.hgss.scr_seq.0043.script_002",
  },
}

---@param mapSymbol string
---@param fieldX integer
---@param fieldZ integer
---@param facing string
---@param action string escape_rope, flash, or water_stone
---@return { action: string, scriptId: string }?
function AlphRules.hiddenReaction(mapSymbol, fieldX, fieldZ, facing, action)
  assert(type(mapSymbol) == "string" and mapSymbol ~= "", "hidden reactions name their map")
  assert(type(fieldX) == "number" and fieldX % 1 == 0, "hidden reactions name an integer tile x")
  assert(type(fieldZ) == "number" and fieldZ % 1 == 0, "hidden reactions name an integer tile z")
  assert(type(facing) == "string", "hidden reactions name a facing")
  assert(type(action) == "string", "hidden reactions name an action")
  local reaction = REACTIONS[mapSymbol]
  if reaction == nil or reaction.action ~= action or fieldX ~= 6 or fieldZ ~= 3 or facing ~= "north" then
    return nil
  end
  return { action = reaction.action, scriptId = reaction.scriptId }
end

-- Source sUnlockedUnown pools in puzzle order: Kabuto, Aerodactyl, Omanyte,
-- Ho-Oh; the Sinjoh pool holds only the two punctuation forms.
local POOLS = {
  { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9 },
  { 17, 18, 19, 20, 21 },
  { 10, 11, 12, 13, 14, 15, 16 },
  { 22, 23, 24, 25 },
}
local SINJOH_POOL = { 26, 27 }

---@param flags table<integer, boolean> the four puzzle flags in source order
---@param mapFacts { sinjoh: boolean? }
---@return integer[] dense unlocked native form ids in source order
function AlphRules.availableForms(flags, mapFacts)
  assert(type(flags) == "table", "available forms read the puzzle flags")
  assert(type(mapFacts) == "table", "available forms read the map facts")
  for index = 1, 4 do
    assert(flags[index] == true or flags[index] == false, "puzzle flags are booleans in source order")
  end
  assert(mapFacts.sinjoh == nil or type(mapFacts.sinjoh) == "boolean", "the Sinjoh fact is a boolean")
  local available = {}
  if mapFacts.sinjoh == true then
    for _, form in ipairs(SINJOH_POOL) do
      available[#available + 1] = form
    end
    return available
  end
  for index, pool in ipairs(POOLS) do
    if flags[index] == true then
      for _, form in ipairs(pool) do
        available[#available + 1] = form
      end
    end
  end
  return available
end

---@param available integer[] dense unlocked native form ids
---@param caught table<integer, boolean> caught forms keyed by native form id
---@param unownRadio boolean whether the Unown radio sound plays
---@param stream table<string, unknown> labeled draw stream
---@param isSinjoh boolean? whether the special Sinjoh map selects from its punctuation pool
---@return integer? the chosen native form id, or nil for an empty pool
function AlphRules.chooseForm(available, caught, unownRadio, stream, isSinjoh)
  assert(type(available) == "table", "form choice reads its available pool")
  assert(type(caught) == "table", "form choice reads the caught forms")
  assert(type(unownRadio) == "boolean", "form choice reads the radio state")
  for _, form in ipairs(available) do
    assert(type(form) == "number" and form % 1 == 0 and form >= 0 and form <= 27, "available forms are native ids")
  end
  if #available == 0 then
    return nil
  end
  assert(type(stream) == "table" and type(stream.nextU16) == "function", "form choice consults the labeled stream")
  local draw = stream.nextU16
  local cause = { kind = "encounter" }
  local pool = available
  -- The Sinjoh branch (encounter_check.c EncounterGen_ChooseUnownForm)
  -- picks a punctuation form with one draw and never consults the radio
  -- bias, however the radio state reads.
  if isSinjoh == true then
    return pool[draw(stream, "unown_form", cause) % #pool + 1]
  end
  if unownRadio then
    local uncaught = {}
    for _, form in ipairs(available) do
      if caught[form] ~= true then
        uncaught[#uncaught + 1] = form
      end
    end
    -- Source: the radio branch engages only with an uncaught form standing
    -- and a passed gate below fifty; a refused gate falls back to the
    -- whole pool with the gate draw spent.
    if #uncaught > 0 and draw(stream, "unown_radio_gate", cause) % 100 < 50 then
      pool = uncaught
    end
  end
  return pool[draw(stream, "unown_form", cause) % #pool + 1]
end

-- The maps behind FieldSystem_CanGenerateStepEncounter (encounter_check.c):
-- the underground hall and its Sinjoh variants refuse step encounters until
-- a puzzle is solved. Only the hall entrance Sinjoh event map reads as a
-- Sinjoh map for form choice (EncounterGenState_Init).
local GATED_MAPS = {
  ["MAP_RUINS_OF_ALPH_UNDERGROUND_HALL"] = true,
  ["MAP_RUINS_OF_ALPH_UNDERGROUND_HALL_SINJOH_EVENT"] = true,
  ["MAP_RUINS_OF_ALPH_HALL_ENTRANCE_SINJOH_EVENT"] = true,
  ["MAP_RUINS_OF_ALPH_UNDERGROUND_HALL_SINJOH_EVENT_2"] = true,
}
local SINJOH_MAP = "MAP_RUINS_OF_ALPH_HALL_ENTRANCE_SINJOH_EVENT"

---@param mapSymbol string
---@param flags table<integer, boolean> the four puzzle flags in source order
---@param caughtVariants integer[] caught Unown native form ids
---@return { gated: boolean, sinjoh: boolean, flags: boolean[], caught: table<integer, boolean> }? nil off the gated maps
function AlphRules.encounterFacts(mapSymbol, flags, caughtVariants)
  assert(type(mapSymbol) == "string" and mapSymbol ~= "", "encounter facts name their map")
  assert(type(flags) == "table", "encounter facts read the puzzle flags")
  assert(type(caughtVariants) == "table", "encounter facts read the caught variants")
  if GATED_MAPS[mapSymbol] ~= true then
    return nil
  end
  local caught = {}
  for _, form in ipairs(caughtVariants) do
    assert(type(form) == "number" and form % 1 == 0 and form >= 0 and form <= 27, "caught variants are native ids")
    caught[form] = true
  end
  return {
    gated = true,
    sinjoh = mapSymbol == SINJOH_MAP,
    flags = { flags[1] == true, flags[2] == true, flags[3] == true, flags[4] == true },
    caught = caught,
  }
end

-- The step-encounter gate behind FieldSystem_CanGenerateStepEncounter:
-- a gated map needs at least one solved puzzle, independently of which
-- forms that unlocks (the Sinjoh pool is never gated by form count).
---@param flags table<integer, boolean> the four puzzle flags in source order
---@return boolean
function AlphRules.hasAnyPuzzleFlag(flags)
  assert(type(flags) == "table", "puzzle flags read as a list")
  for index = 1, 4 do
    if flags[index] == true then
      return true
    end
  end
  return false
end

return AlphRules
