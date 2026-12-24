-- Validated encounter-table lookup over a compiled native catalog. Lookup
-- resolves one map member with its swarm, radio-music, and fishing
-- replacements applied, preserving the ordered native intervals: duplicate
-- species slots never merge. Replacements apply only for their supported
-- game and only while their species names a real entry; an absent optional
-- feature reads as its inactive state. Every lookup returns a detached
-- copy, so callers can never mutate the published catalog. Rod arrays
-- without a requested rod resolve to the member's neutral surf content.
-- Pure domain module: no love dependency and no native decoding.

local BattleDataSchema = require("libs.assets.src.battle.BattleDataSchema")
local Errors = require("libs.errors.src.Errors")
local Validate = require("libs.assets.src.Validate")

---@class HgssEncounterCatalog
---@field private _compiled table<string, unknown>
local HgssEncounterCatalog = {}
HgssEncounterCatalog.__index = HgssEncounterCatalog

HgssEncounterCatalog.NONE_SPECIES = "NONE"

local LAND_TIMES = { "morning", "day", "night" }

local ROD_KEYS = {
  old_rod = "oldRod",
  good_rod = "goodRod",
  super_rod = "superRod",
}

---@param value unknown
---@return unknown
local function copyValue(value)
  if type(value) ~= "table" then
    return value
  end
  local out = {}
  for key, item in pairs(value) do
    out[key] = copyValue(item)
  end
  return out
end

---@param compiled unknown
---@return HgssEncounterCatalog
function HgssEncounterCatalog.new(compiled)
  if type(compiled) ~= "table" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "the encounter catalog requires a compiled record", {})
  end
  assert(type(compiled) == "table", "catalog construction validates the compiled record")
  local ok, validationErr = pcall(function()
    return BattleDataSchema.assertEncounterCatalog(compiled)
  end)
  if not ok then
    if Errors.is(validationErr) then
      Errors.raise("ENCOUNTER_INVALID_INPUT", "the compiled encounter catalog is invalid", {
        reason = Errors.format(validationErr),
      })
    end
    error(validationErr, 0)
  end
  return setmetatable({ _compiled = copyValue(compiled) }, HgssEncounterCatalog)
end

---@param record unknown
---@param game string?
---@return boolean
local function replacementIsActive(record, game)
  return type(record) == "table"
    and (game == nil or record.game == game)
    and type(record.species) == "string"
    and record.species ~= HgssEncounterCatalog.NONE_SPECIES
end

---@param array unknown
---@param index integer
---@param species string
local function setSlotSpecies(array, index, species)
  if type(array) == "table" and type(array[index]) == "table" then
    array[index].species = species
  end
end

-- Native radio-music replacement over one land array: the first species
-- covers zero-based slots 2,3 and the second covers 4,5, each only while
-- it names a real entry. Levels and weights stay with the slots.
---@param slots table<string, unknown>[]
---@param first unknown
---@param second unknown
---@param game string?
local function applyRadioSlots(slots, first, second, game)
  if replacementIsActive(first, game) then
    assert(type(first) == "table", "the active music carries its species")
    assert(type(first.species) == "string", "the active music names its species")
    setSlotSpecies(slots, 3, first.species)
    setSlotSpecies(slots, 4, first.species)
  end
  if replacementIsActive(second, game) then
    assert(type(second) == "table", "the active music carries its species")
    assert(type(second.species) == "string", "the active music names its species")
    setSlotSpecies(slots, 5, second.species)
    setSlotSpecies(slots, 6, second.species)
  end
end

---@param resolved table<string, unknown>
---@param first unknown
---@param second unknown
---@param game string?
local function applyRadioReplacement(resolved, first, second, game)
  local land = resolved.land
  if type(land) ~= "table" then
    return
  end
  assert(type(land) == "table", "replacement reads the resolved land arrays")
  for _, timeOfDay in ipairs(LAND_TIMES) do
    local slots = land[timeOfDay]
    if type(slots) == "table" then
      applyRadioSlots(slots, first, second, game)
    end
  end
end

---@param opts unknown
---@return table<string, unknown>
local function checkLookupOptions(opts)
  if type(opts) ~= "table" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter lookup requires an options record", {})
  end
  assert(type(opts) == "table", "lookup reads its resolution options")
  return opts
end

-- Resolves one member with its active replacements. The result keeps the
-- member shape with the requested land time flattened beside it, so table
-- selection can read either spelling.
---@param memberId integer
---@param opts table<string, unknown>?
---@return table<string, unknown>
function HgssEncounterCatalog:tableFor(memberId, opts)
  local options = checkLookupOptions(opts or {})
  local tables = self._compiled.tables
  assert(type(tables) == "table", "the catalog carries its member tables")
  local member = tables[memberId]
  if type(member) ~= "table" then
    Errors.raise("ENCOUNTER_MISSING_TABLE", "no encounter table for member " .. tostring(memberId), {
      member = memberId,
    })
  end
  assert(type(member) == "table", "lookup resolves a present member")
  local timeOfDay = options.timeOfDay
  if timeOfDay ~= "morning" and timeOfDay ~= "day" and timeOfDay ~= "night" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter lookup requires a known time of day", {
      member = memberId,
      timeOfDay = timeOfDay,
    })
  end
  local radio = options.radio or "none"
  if radio ~= "none" and radio ~= "hoenn" and radio ~= "sinnoh" then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter lookup requires a known radio station", {
      member = memberId,
      radio = radio,
    })
  end
  local rod = options.rod
  if rod ~= nil and (type(rod) ~= "string" or ROD_KEYS[rod] == nil) then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter lookup requires a known rod", {
      member = memberId,
      rod = rod,
    })
  end
  local game = options.game
  if game ~= nil and (type(game) ~= "string" or game == "") then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "encounter lookup requires a known game", {
      member = memberId,
      game = game,
    })
  end
  local swarm = options.swarm == true
  local resolved = copyValue(member)
  assert(type(resolved) == "table", "lookup resolves a detached member")
  local replacements = resolved.replacements
  assert(type(replacements) == "table", "the member carries its replacement records")
  if swarm then
    local landSwarm = replacements.landSwarm
    if replacementIsActive(landSwarm, game) then
      assert(type(landSwarm) == "table", "the active swarm carries its species")
      local land = resolved.land
      assert(type(land) == "table", "the swarm reads the resolved land arrays")
      for _, time in ipairs(LAND_TIMES) do
        setSlotSpecies(land[time], 1, landSwarm.species)
        setSlotSpecies(land[time], 2, landSwarm.species)
      end
    end
    local surfSwarm = replacements.surfSwarm
    if replacementIsActive(surfSwarm, game) then
      assert(type(surfSwarm) == "table", "the active swarm carries its species")
      setSlotSpecies(resolved.surf, 1, surfSwarm.species)
    end
  end
  if radio == "hoenn" then
    applyRadioReplacement(resolved, replacements.radioHoenn, replacements.radioHoennAlt, game)
  elseif radio == "sinnoh" then
    applyRadioReplacement(resolved, replacements.radioSinnoh, replacements.radioSinnohAlt, game)
  end
  local rodKey = type(rod) == "string" and ROD_KEYS[rod] or nil
  if rodKey ~= nil then
    if (rod == "good_rod" or rod == "super_rod") and replacementIsActive(replacements.nightFish, game) then
      local nightFish = replacements.nightFish
      assert(type(nightFish) == "table", "the active night record carries its slot")
      assert(type(nightFish.slot) == "number", "the night record carries its native slot")
      setSlotSpecies(resolved[rodKey], nightFish.slot + 1, nightFish.species)
    end
    if swarm and replacementIsActive(replacements.fishSwarm, game) then
      local fishSwarm = replacements.fishSwarm
      assert(type(fishSwarm) == "table", "the active swarm carries its slot")
      local indices = nil
      if type(fishSwarm.rods) == "table" then
        local perRod = fishSwarm.rods[rod]
        if Validate.isArray(perRod) then
          indices = perRod
        end
      end
      if indices == nil then
        assert(type(fishSwarm.slot) == "number", "the swarm record carries its native slot")
        indices = { fishSwarm.slot }
      end
      assert(type(indices) == "table", "the swarm resolves its native slots")
      for _, nativeSlot in ipairs(indices) do
        setSlotSpecies(resolved[rodKey], nativeSlot + 1, fishSwarm.species)
      end
    end
  end
  -- Rod arrays without a requested rod carry the member's neutral surf
  -- content rather than an unrequested rod table.
  local neutralSurf = copyValue(member.surf)
  for _, key in ipairs({ "oldRod", "goodRod", "superRod" }) do
    if key ~= rodKey then
      resolved[key] = copyValue(neutralSurf)
    end
  end
  local land = resolved.land
  assert(type(land) == "table", "the resolved member carries its land arrays")
  for _, time in ipairs(LAND_TIMES) do
    resolved[time] = land[time]
  end
  return resolved
end

-- Factual swarm replacement options for one member under the same
-- replacement predicate and method eligibility the encounter lookup uses:
-- only land, surf, and rods whose rate and target slots can actually admit
-- the active swarm replacement appear. The list is detached and ordered by
-- method so the daily event projection and bulletin stay deterministic.
---@param memberId integer
---@param game string?
---@return { method: string, species: string }[]
function HgssEncounterCatalog:swarmOptions(memberId, game)
  local tables = self._compiled.tables
  assert(type(tables) == "table", "the catalog carries its member tables")
  local member = tables[memberId]
  if type(member) ~= "table" then
    Errors.raise("ENCOUNTER_MISSING_TABLE", "no encounter table for member " .. tostring(memberId), {
      member = memberId,
    })
  end
  assert(type(member) == "table", "swarm options resolve a present member")
  if game ~= nil and (type(game) ~= "string" or game == "") then
    Errors.raise("ENCOUNTER_INVALID_INPUT", "swarm options require a known game", { member = memberId, game = game })
  end
  local replacements = member.replacements
  assert(type(replacements) == "table", "the member carries its replacement records")
  local rates = member.rates
  assert(type(rates) == "table", "the member carries its encounter rates")
  local function anySlot(array, indices)
    if type(array) ~= "table" then
      return false
    end
    for _, index in ipairs(indices) do
      if type(array[index]) == "table" then
        return true
      end
    end
    return false
  end
  local options = {}
  local landSwarm = replacements.landSwarm
  local land = member.land
  local landAdmits = type(land) == "table"
    and (anySlot(land.morning, { 1, 2 }) or anySlot(land.day, { 1, 2 }) or anySlot(land.night, { 1, 2 }))
  if replacementIsActive(landSwarm, game) and type(rates.walking) == "number" and rates.walking > 0 and landAdmits then
    assert(type(landSwarm) == "table", "the active land swarm carries its species")
    assert(type(landSwarm.species) == "string", "the active land swarm names its species")
    options[#options + 1] = { method = "land", species = landSwarm.species }
  end
  local surfSwarm = replacements.surfSwarm
  if
    replacementIsActive(surfSwarm, game)
    and type(rates.surfing) == "number"
    and rates.surfing > 0
    and anySlot(member.surf, { 1 })
  then
    assert(type(surfSwarm) == "table", "the active surf swarm carries its species")
    assert(type(surfSwarm.species) == "string", "the active surf swarm names its species")
    options[#options + 1] = { method = "surf", species = surfSwarm.species }
  end
  local fishSwarm = replacements.fishSwarm
  if replacementIsActive(fishSwarm, game) then
    assert(type(fishSwarm) == "table", "the active fishing swarm carries its species")
    assert(type(fishSwarm.species) == "string", "the active fishing swarm names its species")
    for _, rod in ipairs({ "old_rod", "good_rod", "super_rod" }) do
      local rateKey = rod == "old_rod" and "oldRod" or rod == "good_rod" and "goodRod" or "superRod"
      local memberKey = rod == "old_rod" and "oldRod" or rod == "good_rod" and "goodRod" or "superRod"
      local rate = rates[rateKey]
      local slots = member[memberKey]
      local indices = nil
      if type(fishSwarm.rods) == "table" and Validate.isArray(fishSwarm.rods[rod]) then
        indices = fishSwarm.rods[rod]
      elseif type(fishSwarm.slot) == "number" then
        indices = { fishSwarm.slot }
      end
      local admits = false
      if type(indices) == "table" and #indices > 0 and type(slots) == "table" then
        admits = true
        for _, nativeSlot in ipairs(indices) do
          if type(nativeSlot) ~= "number" or nativeSlot < 0 or type(slots[nativeSlot + 1]) ~= "table" then
            admits = false
            break
          end
        end
      end
      if type(rate) == "number" and rate > 0 and admits then
        options[#options + 1] = { method = rod, species = fishSwarm.species }
      end
    end
  end
  return options
end

-- The talk broadcast's factual species list for one member
-- (pokemon_talk.c SampleSpeciesFromMapEncounters): deduped species keys
-- in source order — land morning/day/night slots, surf, rock smash, the
-- three rods, then the night-fish species — each method gated on its
-- nonzero encounter rate, the NONE sentinel skipped.
---@param memberId integer
---@param game string?
---@return string[]
function HgssEncounterCatalog:talkSpecies(memberId, game)
  local tables = self._compiled.tables
  assert(type(tables) == "table", "the catalog carries its member tables")
  local member = tables[memberId]
  if type(member) ~= "table" then
    Errors.raise("ENCOUNTER_MISSING_TABLE", "no encounter table for member " .. tostring(memberId), {
      memberId = memberId,
    })
  end
  assert(type(member) == "table", "talk species resolve a present member")
  local rates = member.rates
  assert(type(rates) == "table", "the member carries its encounter rates")
  local out, seen = {}, {}
  local function add(species)
    if type(species) == "string" and species ~= HgssEncounterCatalog.NONE_SPECIES and seen[species] ~= true then
      seen[species] = true
      out[#out + 1] = species
    end
  end
  local function addSlots(slots)
    if type(slots) ~= "table" then
      return
    end
    for _, slot in ipairs(slots) do
      if type(slot) == "table" then
        add(slot.species)
      end
    end
  end
  if type(rates.walking) == "number" and rates.walking > 0 and type(member.land) == "table" then
    -- The source interleaves the three land slot lists per slot index
    -- (morning[i], day[i], night[i]), so the talk draw's modulo index
    -- lands on the same species.
    local morning = type(member.land.morning) == "table" and member.land.morning or {}
    local day = type(member.land.day) == "table" and member.land.day or {}
    local night = type(member.land.night) == "table" and member.land.night or {}
    for index = 1, math.max(#morning, #day, #night) do
      for _, slots in ipairs({ morning, day, night }) do
        local slot = slots[index]
        if type(slot) == "table" then
          add(slot.species)
        end
      end
    end
  end
  if type(rates.surfing) == "number" and rates.surfing > 0 then
    addSlots(member.surf)
  end
  if type(rates.rockSmash) == "number" and rates.rockSmash > 0 then
    addSlots(member.rockSmash)
  end
  for _, rod in ipairs({ "oldRod", "goodRod", "superRod" }) do
    local rate = rates[rod]
    if type(rate) == "number" and rate > 0 then
      addSlots(member[rod])
    end
  end
  local replacements = member.replacements
  if type(replacements) == "table" and replacementIsActive(replacements.nightFish, game) then
    add(replacements.nightFish.species)
  end
  return out
end

-- Resolves one special encounter context without inventing slots: safari,
-- bug contest, unown, and roaming sources travel as records, never as
-- campaigns.
---@param memberId integer
---@param context string
---@return table<string, unknown>
function HgssEncounterCatalog:specialTable(memberId, context)
  local tables = self._compiled.tables
  assert(type(tables) == "table", "the catalog carries its member tables")
  local member = tables[memberId]
  if type(member) ~= "table" then
    Errors.raise("ENCOUNTER_MISSING_TABLE", "no encounter table for member " .. tostring(memberId), {
      member = memberId,
    })
  end
  assert(type(member) == "table", "special lookup resolves a present member")
  local special = member.special
  if type(special) == "table" then
    for _, record in pairs(special) do
      if type(record) == "table" and record.context == context then
        -- The contest tables are global source data published once
        -- beside the member tables; the per-member record only names
        -- the context until the compiled tables ride along.
        if context == "bug_contest" and type(record.sets) ~= "table" and type(self._compiled.bugContest) == "table" then
          return copyValue(self._compiled.bugContest)
        end
        if context == "safari" and type(record.areas) ~= "table" and type(self._compiled.safari) == "table" then
          return copyValue(self._compiled.safari)
        end
        return copyValue(record)
      end
    end
  end
  Errors.raise(
    "ENCOUNTER_MISSING_TABLE",
    "no special encounter context " .. tostring(context) .. " for member " .. tostring(memberId),
    { member = memberId, context = context }
  )
  error("unreachable special lookup", 0)
end

-- The compiled solo Safari tables the catalog publishes beside its member
-- tables: the twelve area records and the placed-object facts. The
-- current published catalog always carries them (readiness attests
-- completeness before the cache is admitted), so absence is a
-- malformed catalog, never empty tables slot queries would misread.
---@return table<string, unknown>
function HgssEncounterCatalog:safariData()
  local safari = self._compiled.safari
  assert(type(safari) == "table", "the compiled encounter catalog carries its safari tables")
  return copyValue(safari)
end

-- The compiled bug-catching contest tables the catalog publishes beside
-- its member tables: the four source encounter sets and the opponent
-- records as one detached global record, independent of any map member.
-- The published catalog always carries them, so absence is a malformed
-- catalog, never an empty table a session could misread.
---@return table<string, unknown>
function HgssEncounterCatalog:bugContestData()
  local contest = self._compiled.bugContest
  assert(type(contest) == "table", "the compiled encounter catalog carries its bug contest tables")
  return copyValue(contest)
end

-- The compiled solo Pokeathlon opposing teams the catalog publishes
-- beside its member tables: the detached { teams = ... } record the
-- course constructor consumes, keyed by zero-based pool member.
---@return table<string, unknown> detached compiled team record
function HgssEncounterCatalog:pokeathlonTeams()
  local teams = self._compiled.pokeathlonTeams
  assert(type(teams) == "table", "the compiled encounter catalog carries its pokeathlon teams")
  return copyValue(teams)
end

-- The source roamer graph the compiled catalog publishes beside its member
-- tables: the four created slots with their species, level and in-region
-- bounds, the eligible route map symbols in source index order, and the
-- adjacency table addressed by those indexes. Detached, so the field-owned
-- roamer collaborator can never mutate the published catalog.
---@return table<string, unknown>
function HgssEncounterCatalog:nativeRoamerData()
  local roamers = self._compiled.roamers
  assert(type(roamers) == "table", "the compiled encounter catalog carries its roamer graph")
  return copyValue(roamers)
end

return HgssEncounterCatalog
