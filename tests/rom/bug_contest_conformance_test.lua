-- Contest source tables bound to each ready dump: the compiled encounter
-- catalog carries the four ten-slot contest sets and the ten opponent
-- candidate lists exactly as the dump's own contest files record them,
-- with species resolved to semantic keys. Expected records are decoded
-- here directly from the raw dump files, never through the compiler under
-- test.

local Assert = require("tests.support.Assert")
local BinaryReader = require("libs.codec.src.BinaryReader")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

local function requirePresent(name, behavior)
  local ok, loaded = pcall(require, name)
  Assert.isTrue(ok, "missing conformance behavior: " .. behavior .. " (" .. name .. ")")
  assert(loaded ~= nil, "the conformance module loads")
  return loaded --[[@as table]]
end

local function fieldOf(record, names)
  for _, name in ipairs(names) do
    if record[name] ~= nil then
      return record[name]
    end
  end
  return nil
end

-- Decodes the raw contest encounter file independently: four sets of ten
-- eight-byte records (species, minimum level, maximum level, cumulative
-- rate, base score, two filler bytes).
local function decodeEncounterSets(romFs, versionId)
  local MonSources = require("romdump.src.config.MonSources")
  local bytes, err = romFs:readSourcePath("data/mushi/mushi_encount.bin")
  Assert.isTrue(bytes ~= nil, versionId .. " carries the contest encounter file: " .. tostring(err))
  assert(bytes ~= nil, "contest encounter bytes load")
  Assert.equal(#bytes, 320, versionId .. " contest encounter file holds forty slot records")
  local reader = BinaryReader.new(bytes, "contest encounter source")
  local sets = {}
  for set = 0, 3 do
    sets[set] = {}
    for slot = 0, 9 do
      local offset = (set * 10 + slot) * 8
      local speciesId = reader:u16le(offset)
      sets[set][slot + 1] = {
        species = MonSources.speciesKeys[speciesId],
        minLevel = reader:u8(offset + 2),
        maxLevel = reader:u8(offset + 3),
        rate = reader:u8(offset + 4),
        score = reader:u8(offset + 5),
      }
      Assert.isTrue(sets[set][slot + 1].species ~= nil, "contest slot species resolve to semantic keys")
    end
  end
  return sets
end

-- Decodes the raw contest opponent file independently: ten opponents of
-- eight eight-byte records (national-dex gate, weekday gate, species,
-- base score, score draw modulus).
local function decodeOpponents(romFs, versionId)
  local MonSources = require("romdump.src.config.MonSources")
  local bytes, err = romFs:readSourcePath("data/mushi/mushi_trainer.bin")
  Assert.isTrue(bytes ~= nil, versionId .. " carries the contest opponent file: " .. tostring(err))
  assert(bytes ~= nil, "contest opponent bytes load")
  Assert.equal(#bytes, 640, versionId .. " contest opponent file holds eighty candidate records")
  local reader = BinaryReader.new(bytes, "contest opponent source")
  local opponents = {}
  for opponent = 0, 9 do
    opponents[opponent] = {}
    for candidate = 0, 7 do
      local offset = (opponent * 8 + candidate) * 8
      local speciesId = reader:u16le(offset + 2)
      opponents[opponent][candidate + 1] = {
        national = reader:u8(offset) ~= 0,
        day = reader:u8(offset + 1),
        species = MonSources.speciesKeys[speciesId],
        score = reader:u16le(offset + 4),
        randmod = reader:u16le(offset + 6),
      }
      Assert.isTrue(
        opponents[opponent][candidate + 1].species ~= nil,
        "opponent candidate species resolve to semantic keys"
      )
    end
  end
  return opponents
end

local function isSlotArray(value)
  if type(value) ~= "table" or #value ~= 10 then
    return false
  end
  for _, entry in ipairs(value) do
    if type(entry) ~= "table" or fieldOf(entry, { "species", "speciesKey" }) == nil then
      return false
    end
    if fieldOf(entry, { "score", "baseScore" }) == nil then
      return false
    end
  end
  return true
end

local function isOpponentArray(value)
  if type(value) ~= "table" or #value ~= 8 then
    return false
  end
  for _, entry in ipairs(value) do
    if type(entry) ~= "table" then
      return false
    end
    if fieldOf(entry, { "species", "speciesKey" }) == nil then
      return false
    end
    if fieldOf(entry, { "randmod", "randMod", "scoreModulus" }) == nil then
      return false
    end
  end
  return true
end

local function collectArrays(value, depth, seen, matched, predicate)
  if type(value) ~= "table" or depth > 6 or seen[value] then
    return
  end
  seen[value] = true
  if predicate(value) then
    matched[#matched + 1] = value
  end
  for _, child in pairs(value) do
    if type(child) == "table" then
      collectArrays(child, depth + 1, seen, matched, predicate)
    end
  end
end

local function normalizeSlot(entry)
  return {
    species = fieldOf(entry, { "species", "speciesKey" }),
    minLevel = fieldOf(entry, { "minLevel", "lvlmin", "levelMin", "min" }),
    maxLevel = fieldOf(entry, { "maxLevel", "lvlmax", "levelMax", "max" }),
    rate = fieldOf(entry, { "rate", "weight", "cumulativeRate" }),
    score = fieldOf(entry, { "score", "baseScore" }),
  }
end

local function normalizeOpponent(entry)
  local national = fieldOf(entry, { "national", "requiresNationalDex", "nationalDex", "hasNationalDex" })
  if type(national) == "number" then
    national = national ~= 0
  end
  local day = fieldOf(entry, { "day", "weekday", "dayOfWeek" })
  if day == nil and national ~= nil then
    day = 7
  end
  return {
    national = national,
    day = day,
    species = fieldOf(entry, { "species", "speciesKey" }),
    score = fieldOf(entry, { "score", "baseScore" }),
    randmod = fieldOf(entry, { "randmod", "randMod", "scoreModulus" }),
  }
end

local function setsInOrder(arrays, expectedSets)
  -- Sets may publish keyed by source set number or as an ordered array;
  -- the match against every expected set pins the order either way.
  local remaining = {}
  for index, entry in ipairs(arrays) do
    remaining[index] = entry
  end
  local ordered = {}
  for set = 0, 3 do
    local expected = expectedSets[set]
    local foundAt = nil
    for index, entry in pairs(remaining) do
      if entry ~= nil and #entry == 10 then
        local matches = true
        for position = 1, 10 do
          local actual = normalizeSlot(entry[position])
          local wanted = expected[position]
          if
            actual.species ~= wanted.species
            or actual.minLevel ~= wanted.minLevel
            or actual.maxLevel ~= wanted.maxLevel
            or actual.rate ~= wanted.rate
            or actual.score ~= wanted.score
          then
            matches = false
            break
          end
        end
        if matches then
          foundAt = index
          break
        end
      end
    end
    Assert.isTrue(foundAt ~= nil, "the compiled contest record carries source encounter set " .. set .. " unchanged")
    ordered[set] = remaining[foundAt]
    remaining[foundAt] = nil
  end
  return ordered
end

function T.compiled_contest_tables_match_the_dump_contest_files(romFs, versionId)
  Assert.notNil(romFs, "the contest table oracle runs with its ready dump open")
  local Catalog = requirePresent(
    "libs.hgss.src.encounters.HgssEncounterCatalog",
    "special contest contexts resolve through the encounter catalog"
  )
  local EncounterCatalogCompiler = requirePresent(
    "romdump.src.digest.encounters.EncounterCatalogCompiler",
    "contest tables compile into the encounter catalog"
  )
  local expectedSets = decodeEncounterSets(romFs, versionId)
  local expectedOpponents = decodeOpponents(romFs, versionId)

  local compiled = assert(EncounterCatalogCompiler.compileFromDump(romFs, { versionId = versionId }))
  local catalog = Catalog.new(compiled)
  local memberId = nil
  for key in pairs(compiled.tables) do
    if memberId == nil or key < memberId then
      memberId = key
    end
  end
  Assert.notNil(memberId, versionId .. " yields encounter tables carrying the contest context")

  local record = catalog:specialTable(memberId, "bug_contest")
  Assert.isTrue(type(record) == "table", "the contest special record resolves by its context name")
  Assert.equal(record.context, "bug_contest", "the contest special record names its context")
  local slots = {}
  collectArrays(record, 0, {}, slots, isSlotArray)
  Assert.isTrue(#slots >= 4, "the compiled contest record carries all four ten-slot encounter sets")
  setsInOrder(slots, expectedSets)

  local opponents = {}
  collectArrays(record, 0, {}, opponents, isOpponentArray)
  Assert.isTrue(#opponents >= 10, "the compiled contest record carries all ten opponent candidate lists")
  local remaining = {}
  for index, entry in ipairs(opponents) do
    remaining[index] = entry
  end
  for opponent = 0, 9 do
    local expected = expectedOpponents[opponent]
    local foundAt = nil
    for index, entry in pairs(remaining) do
      if entry ~= nil then
        local matches = true
        for position = 1, 8 do
          local actual = normalizeOpponent(entry[position])
          local wanted = expected[position]
          if
            actual.species ~= wanted.species
            or actual.score ~= wanted.score
            or actual.randmod ~= wanted.randmod
            or actual.national ~= wanted.national
            or actual.day ~= wanted.day
          then
            matches = false
            break
          end
        end
        if matches then
          foundAt = index
          break
        end
      end
    end
    Assert.isTrue(
      foundAt ~= nil,
      "the compiled contest record carries opponent " .. opponent .. " candidates unchanged"
    )
    remaining[foundAt] = nil
  end
end

-- The compiled contest tables publish as one detached global record:
-- mutating a returned record never reaches the catalog or a second
-- read, and every source set's descending cutoffs keep all ten slots
-- reachable at their source shares.
function T.global_contest_tables_are_detached_and_every_slot_stays_reachable(romFs, versionId)
  Assert.notNil(romFs, "the contest table oracle runs with its ready dump open")
  local Catalog = requirePresent(
    "libs.hgss.src.encounters.HgssEncounterCatalog",
    "contest tables publish through the encounter catalog"
  )
  local EncounterCatalogCompiler = requirePresent(
    "romdump.src.digest.encounters.EncounterCatalogCompiler",
    "contest tables compile into the encounter catalog"
  )
  local expectedSets = decodeEncounterSets(romFs, versionId)
  local compiled = assert(EncounterCatalogCompiler.compileFromDump(romFs, { versionId = versionId }))
  local catalog = Catalog.new(compiled)
  Assert.isTrue(
    type(catalog.bugContestData) == "function",
    "the encounter catalog publishes its compiled contest tables as one global record"
  )
  local record = catalog:bugContestData()
  Assert.isTrue(type(record) == "table", "the global contest record resolves as a table")
  Assert.equal(record.context, "bug_contest", "the global contest record names its context")
  local slots = {}
  collectArrays(record, 0, {}, slots, isSlotArray)
  Assert.isTrue(#slots >= 4, "the global contest record carries all four ten-slot encounter sets")
  local ordered = setsInOrder(slots, expectedSets)

  local firstSet = ordered[0]
  firstSet[1].rate = 999
  firstSet[1].species = "MUTATED"
  local reread = catalog:bugContestData()
  local rereadSlots = {}
  collectArrays(reread, 0, {}, rereadSlots, isSlotArray)
  local rereadOrdered = setsInOrder(rereadSlots, expectedSets)
  Assert.equal(
    rereadOrdered[0][1].rate,
    expectedSets[0][1].rate,
    "mutating a returned contest record never reaches the catalog"
  )
  Assert.equal(
    rereadOrdered[0][1].species,
    expectedSets[0][1].species,
    "the catalog still publishes the source opening slot unchanged"
  )

  for set = 0, 3 do
    local rates = {}
    for position = 1, 10 do
      rates[position] = expectedSets[set][position].rate
    end
    Assert.deepEqual(
      rates,
      { 80, 60, 50, 40, 30, 20, 15, 10, 5, 0 },
      versionId .. " contest set " .. set .. " cutoffs descend to zero"
    )
    local counts = {}
    for roll = 0, 99 do
      for position, cutoff in ipairs(rates) do
        if roll >= cutoff then
          counts[position] = (counts[position] or 0) + 1
          break
        end
      end
    end
    Assert.deepEqual(
      counts,
      { 20, 20, 10, 10, 10, 10, 5, 5, 5, 5 },
      versionId .. " contest set " .. set .. " keeps every slot reachable at its source share"
    )
  end
end

return RomSuite.fromFacts(T)
