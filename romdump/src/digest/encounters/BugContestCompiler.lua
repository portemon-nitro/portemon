-- Projection of the native bug-contest tables into semantic records: the
-- four ten-slot encounter sets and the ten opponent candidate lists the
-- retail contest reads at registration (BugContest_InitEncounters and
-- BugContest_InitOpponents in the pinned decomp). Source layouts are the
-- eight-byte records of data/mushi/mushi_encount.bin (species, level
-- window, cumulative rate, base score) and data/mushi/mushi_trainer.bin
-- (national-dex gate, weekday gate, species, base score, score draw
-- modulus). Species resolve to semantic keys here in the producer; the
-- runtime only ever reads the compiled records.

local BinaryReader = require("libs.codec.src.BinaryReader")
local Errors = require("libs.errors.src.Errors")
local MonSources = require("romdump.src.config.MonSources")

local BugContestCompiler = {}

local ENCOUNTER_PATH = "data/mushi/mushi_encount.bin"
local OPPONENT_PATH = "data/mushi/mushi_trainer.bin"
local ENCOUNTER_SETS = 4
local SLOTS_PER_SET = 10
local OPPONENT_COUNT = 10
local RECORDS_PER_OPPONENT = 8
local RECORD_SIZE = 8

---@param speciesId integer
---@param what string
---@return string|nil, Errors.Error|nil
local function resolveSpecies(speciesId, what)
  local key = MonSources.speciesKeys[speciesId]
  if key == nil or speciesId == 0 then
    return nil,
      Errors.new("ENCOUNTER_BAD_SPECIES", what .. " references unknown species " .. speciesId, { species = speciesId })
  end
  return key
end

-- Decodes the contest encounter file: four sets of ten eight-byte slots.
---@param bytes string
---@return table<integer, table<string, unknown>[]>|nil, Errors.Error|nil
function BugContestCompiler.decodeEncounterSets(bytes)
  if #bytes ~= ENCOUNTER_SETS * SLOTS_PER_SET * RECORD_SIZE then
    return nil,
      Errors.new(
        "ENCOUNTER_BAD_SIZE",
        "contest encounter source is " .. #bytes .. " bytes, expected " .. ENCOUNTER_SETS * SLOTS_PER_SET * RECORD_SIZE,
        { size = #bytes }
      )
  end
  local reader = BinaryReader.new(bytes, "contest encounter source")
  local sets = {}
  for set = 0, ENCOUNTER_SETS - 1 do
    local slots = {}
    for position = 0, SLOTS_PER_SET - 1 do
      local offset = (set * SLOTS_PER_SET + position) * RECORD_SIZE
      local species, speciesErr = resolveSpecies(reader:u16le(offset), "contest encounter set " .. set)
      if species == nil then
        return nil, speciesErr
      end
      local minLevel = reader:u8(offset + 2)
      local maxLevel = reader:u8(offset + 3)
      if maxLevel < 1 then
        return nil,
          Errors.new(
            "ENCOUNTER_BAD_LEVELS",
            "contest encounter set " .. set .. " carries a zero maximum level",
            { set = set, slot = position }
          )
      end
      if minLevel > maxLevel then
        return nil,
          Errors.new(
            "ENCOUNTER_BAD_LEVELS",
            "contest encounter set " .. set .. " carries an inverted level window",
            { set = set, slot = position }
          )
      end
      slots[position + 1] = {
        species = species,
        lvlmin = minLevel,
        lvlmax = maxLevel,
        rate = reader:u8(offset + 4),
        score = reader:u8(offset + 5),
      }
    end
    sets[set] = slots
  end
  return sets
end

-- Decodes the contest opponent file: ten opponents of eight records.
---@param bytes string
---@return table<integer, table<string, unknown>[]>|nil, Errors.Error|nil
function BugContestCompiler.decodeOpponents(bytes)
  if #bytes ~= OPPONENT_COUNT * RECORDS_PER_OPPONENT * RECORD_SIZE then
    return nil,
      Errors.new(
        "ENCOUNTER_BAD_SIZE",
        "contest opponent source is "
          .. #bytes
          .. " bytes, expected "
          .. OPPONENT_COUNT * RECORDS_PER_OPPONENT * RECORD_SIZE,
        { size = #bytes }
      )
  end
  local reader = BinaryReader.new(bytes, "contest opponent source")
  local opponents = {}
  for opponent = 0, OPPONENT_COUNT - 1 do
    local records = {}
    for position = 0, RECORDS_PER_OPPONENT - 1 do
      local offset = (opponent * RECORDS_PER_OPPONENT + position) * RECORD_SIZE
      local species, speciesErr = resolveSpecies(reader:u16le(offset + 2), "contest opponent " .. opponent)
      if species == nil then
        return nil, speciesErr
      end
      local score = reader:u16le(offset + 4)
      local randmod = reader:u16le(offset + 6)
      if randmod < 1 or score < randmod then
        return nil,
          Errors.new(
            "ENCOUNTER_BAD_SCORE",
            "contest opponent " .. opponent .. " carries a score below its draw modulus",
            { opponent = opponent, slot = position }
          )
      end
      records[position + 1] = {
        national = reader:u8(offset) ~= 0,
        day = reader:u8(offset + 1),
        species = species,
        score = score,
        randmod = randmod,
      }
    end
    opponents[opponent] = records
  end
  return opponents
end

-- Compiles both native contest files into the one semantic record the
-- encounter catalog publishes beside its member tables.
---@param encounterBytes string
---@param opponentBytes string
---@return table<string, unknown>|nil, Errors.Error|nil
function BugContestCompiler.compileRecord(encounterBytes, opponentBytes)
  local sets, setsErr = BugContestCompiler.decodeEncounterSets(encounterBytes)
  if sets == nil then
    return nil, setsErr
  end
  local opponents, opponentsErr = BugContestCompiler.decodeOpponents(opponentBytes)
  if opponents == nil then
    return nil, opponentsErr
  end
  return { context = "bug_contest", sets = sets, opponents = opponents }
end

-- Reads both contest files from a supported dump and compiles the record.
---@param romFs RomFs
---@return table<string, unknown>|nil, Errors.Error|string|nil
function BugContestCompiler.compileFromDump(romFs)
  assert(romFs ~= nil and type(romFs.readSourcePath) == "function", "contest compilation requires a RomFs")
  local encounterBytes, encounterErr = romFs:readSourcePath(ENCOUNTER_PATH)
  if encounterBytes == nil then
    return nil, encounterErr
  end
  local opponentBytes, opponentErr = romFs:readSourcePath(OPPONENT_PATH)
  if opponentBytes == nil then
    return nil, opponentErr
  end
  return BugContestCompiler.compileRecord(assert(encounterBytes), assert(opponentBytes))
end

return BugContestCompiler
