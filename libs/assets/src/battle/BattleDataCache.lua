-- Readiness and paths for the derived battle input class. The class carries
-- three independently rebuildable families (move battle facts, trainer
-- records, encounter tables) published by the native import pipeline. Each
-- family stages its whole semantic payload; a family reads as ready only
-- when its payload still satisfies the semantic schema. Runtime loads trust the staged root
-- identity and never rescan whole catalogs; explicit readiness revalidates
-- the payload through its semantic schema. Paths are cache-relative; all IO goes
-- through a CacheFs. No native decoding happens here and no ROM handle is
-- retained.

---@class BattleDataCache
local BattleDataCache = {}

local Contract = require("libs.assets.src.DerivedAssetContract")
local BattleDataSchema = require("libs.assets.src.battle.BattleDataSchema")

BattleDataCache.BATTLE_DATA_SCHEMA = Contract.battleData.schema
BattleDataCache.TRAINER_SCHEMA = Contract.trainerCatalog.schema
BattleDataCache.ENCOUNTER_SCHEMA = Contract.encounterCatalog.schema

local DATA_DIR = "data/generated/battle"

---@return string
function BattleDataCache.dir()
  return DATA_DIR
end

---@return string cache-relative staged battle-data payload path
function BattleDataCache.battleDataPath()
  return DATA_DIR .. "/battle_data.lua"
end

---@return string cache-relative staged trainer-catalog payload path
function BattleDataCache.trainersPath()
  return DATA_DIR .. "/trainers.lua"
end

---@return string cache-relative staged encounter-catalog payload path
function BattleDataCache.encountersPath()
  return DATA_DIR .. "/encounters.lua"
end

---@return { battleData: string, trainers: string, encounters: string } cache-relative payload paths
function BattleDataCache.paths()
  return {
    battleData = BattleDataCache.battleDataPath(),
    trainers = BattleDataCache.trainersPath(),
    encounters = BattleDataCache.encountersPath(),
  }
end

---@param cacheFs CacheFs
---@return table<string, unknown> compiled move battle facts
function BattleDataCache.loadBattleData(cacheFs)
  local compiled = assert(cacheFs:loadLua(BattleDataCache.battleDataPath()))
  assert(
    type(compiled) == "table" and compiled.schema == BattleDataCache.BATTLE_DATA_SCHEMA,
    "battle data is unavailable"
  )
  return compiled
end

---@param cacheFs CacheFs
---@return table<string, unknown> projected trainer catalog
function BattleDataCache.loadTrainers(cacheFs)
  local compiled = assert(cacheFs:loadLua(BattleDataCache.trainersPath()))
  assert(
    type(compiled) == "table" and compiled.schema == BattleDataCache.TRAINER_SCHEMA,
    "trainer catalog is unavailable"
  )
  return compiled
end

---@param cacheFs CacheFs
---@return table<string, unknown> projected encounter catalog
function BattleDataCache.loadEncounters(cacheFs)
  local compiled = assert(cacheFs:loadLua(BattleDataCache.encountersPath()))
  assert(
    type(compiled) == "table" and compiled.schema == BattleDataCache.ENCOUNTER_SCHEMA,
    "encounter catalog is unavailable"
  )
  return compiled
end

-- True only when the staged payload is present and still satisfies its
-- semantic schema.
---@param cacheFs CacheFs
---@return boolean
function BattleDataCache.isBattleDataReady(cacheFs)
  local ok = pcall(function()
    BattleDataSchema.assertBattleData(assert(cacheFs:loadLua(BattleDataCache.battleDataPath())))
  end)
  return ok
end

---@param cacheFs CacheFs
---@return boolean
function BattleDataCache.isTrainersReady(cacheFs)
  local ok = pcall(function()
    BattleDataSchema.assertTrainerCatalog(assert(cacheFs:loadLua(BattleDataCache.trainersPath())))
  end)
  return ok
end

---@param cacheFs CacheFs
---@return boolean
function BattleDataCache.isEncountersReady(cacheFs)
  local ok = pcall(function()
    -- Readiness attests the published shape, not the intermediate
    -- compiler shape: a catalog missing its activity
    -- tables (bug contest, safari, pokeathlon teams) is incomplete
    -- and must rebuild instead of failing every field boot later.
    BattleDataSchema.assertEncounterCatalogComplete(assert(cacheFs:loadLua(BattleDataCache.encountersPath())))
  end)
  return ok
end

return BattleDataCache
