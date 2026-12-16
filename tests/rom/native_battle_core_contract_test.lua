-- Byte-backed acceptance for the battle core catalog operations.
--
-- Each scenario builds one synthetic cartridge containing every source
-- member the Lua catalog oracle consumes, runs the Lua oracle over that
-- same cartridge, requests the closed native operation over the identical
-- bytes, and proves the committed payload is deep-equal to the oracle
-- while the current cache reader/schema accepts it. No commercial bytes
-- are used.
--
-- Slice scope: battle-data, trainers, and encounters only (singleton
-- families with closed per-shape ops). Presentation leaves (trainer
-- pictures, balls, evolution, scenes, effects) reuse distinct native
-- pipelines and land as follow-up slices with their own oracle parity.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")
local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")

local T = {}

local MEMBER_SIZE = 0xC4

local function u8(value)
  return string.char(value % 256)
end

local function u16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function repeatByte(value, count)
  local bytes = {}
  for _ = 1, count do
    bytes[#bytes + 1] = u8(value)
  end
  return table.concat(bytes)
end

local function u16List(values)
  local bytes = {}
  for _, value in ipairs(values) do
    bytes[#bytes + 1] = u16(value)
  end
  return table.concat(bytes)
end

-- One water/rock/rod slot: level_min u8, level_max u8, species u16.
local function waterSlot(minLevel, maxLevel, speciesId)
  return u8(minLevel) .. u8(maxLevel) .. u16(speciesId)
end

-- Builds a complete 0xC4-byte encounter member. Land levels are shared
-- across times of day; each time of day carries its own twelve-species
-- array. Species identities below are all pinned MonSources keys.
local function encounterMember(fields)
  local landLevels = fields.landLevels or repeatByte(5, 12)
  local parts = {
    u8(fields.walkRate or 20),
    u8(fields.surfRate or 10),
    u8(fields.rockRate or 0),
    u8(fields.oldRate or 15),
    u8(fields.goodRate or 20),
    u8(fields.superRate or 25),
    u8(0),
    u8(0),
    landLevels,
    u16List(fields.morning or {}),
    u16List(fields.day or {}),
    u16List(fields.night or {}),
    u16List(fields.radioHoenn or { 0, 0 }),
    u16List(fields.radioSinnoh or { 0, 0 }),
  }
  for _, slot in ipairs(fields.surf or {}) do
    parts[#parts + 1] = waterSlot(slot[1], slot[2], slot[3])
  end
  for _, slot in ipairs(fields.rock or {}) do
    parts[#parts + 1] = waterSlot(slot[1], slot[2], slot[3])
  end
  for _, slot in ipairs(fields.oldRod or {}) do
    parts[#parts + 1] = waterSlot(slot[1], slot[2], slot[3])
  end
  for _, slot in ipairs(fields.goodRod or {}) do
    parts[#parts + 1] = waterSlot(slot[1], slot[2], slot[3])
  end
  for _, slot in ipairs(fields.superRod or {}) do
    parts[#parts + 1] = waterSlot(slot[1], slot[2], slot[3])
  end
  parts[#parts + 1] = u16(fields.landSwarm or 0)
  parts[#parts + 1] = u16(fields.surfSwarm or 0)
  parts[#parts + 1] = u16(fields.nightFish or 0)
  parts[#parts + 1] = u16(fields.fishSwarm or 0)
  return table.concat(parts)
end

local function defaultWaters(speciesId)
  local slots = {}
  for _ = 1, 5 do
    slots[#slots + 1] = { 10, 20, speciesId }
  end
  return slots
end

local function defaultRocks(speciesId)
  return { { 15, 25, speciesId }, { 20, 30, speciesId } }
end

local function defaultRods(speciesId)
  local slots = {}
  for _ = 1, 5 do
    slots[#slots + 1] = { 5, 15, speciesId }
  end
  return slots
end

local function baseFields(overrides)
  local fields = {
    morning = { 16, 16, 19, 19, 25, 25, 41, 41, 74, 74, 16, 19 },
    day = { 16, 16, 19, 19, 25, 25, 41, 41, 74, 74, 16, 19 },
    night = { 19, 19, 41, 41, 41, 41, 16, 16, 74, 74, 19, 41 },
    radioHoenn = { 25, 16 },
    radioSinnoh = { 19, 41 },
    surf = defaultWaters(72),
    rock = defaultRocks(74),
    oldRod = defaultRods(129),
    goodRod = defaultRods(129),
    superRod = defaultRods(129),
  }
  for key, value in pairs(overrides or {}) do
    fields[key] = value
  end
  return fields
end

-- Native NARC byte-order convention (bytes FF FE at offset 4, matching the
-- native cartridge parser): the Lua oracle ignores the byte-order field, so
-- the same patched bytes serve both paths.
local function nativeNarc(bytes)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function encountersBytes(members)
  return nativeNarc(NarcBuilder.build(members))
end

local function encounterMembers()
  return {
    encounterMember(baseFields()),
    encounterMember(baseFields({ walkRate = 30, landSwarm = 25, surfSwarm = 72, nightFish = 129, fishSwarm = 72 })),
  }
end

local function fixtureNdsBytes()
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local path = HgssArchives.resolve("encounters", "heartgold").path
  local members = encounterMembers()
  local tree = { files = {}, dirs = {} }
  local node = tree
  local segments = {}
  for segment in path:gmatch("[^/]+") do
    segments[#segments + 1] = segment
  end
  for index = 1, #segments - 1 do
    local found
    for _, candidate in ipairs(node.dirs) do
      if candidate.name == segments[index] then
        found = candidate
        break
      end
    end
    if found == nil then
      found = { name = segments[index], files = {}, dirs = {} }
      node.dirs[#node.dirs + 1] = found
    end
    node = found
  end
  node.files[#node.files + 1] = { name = segments[#segments], content = encountersBytes(members) }
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree }), members
end

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-battle-core-contract",
    romSha1 = romSha1,
    luaDigest = luaDigest,
    assetContract = {
      revision = DerivedAssetContract.revision,
      scriptApi = Schema.API_VERSION,
      sourceDigest = runtime.info().assetContractSourceDigest,
      definitions = NativeAssetContract,
    },
    families = families,
  }
end

local function reference(family)
  return { family = family, selector = {} }
end

local function requestJob(family)
  return { family = family, selector = {}, depends = {} }
end

local function awaitActive(session)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = session:status()
    if status.state == "active" then
      return
    end
    Assert.isTrue(status.state ~= "failed", "synthetic profile must activate: " .. tostring(status.error))
    Assert.isTrue(love.timer.getTime() < deadline, "native profile activation must settle")
    love.timer.sleep(0.001)
  end
end

local function awaitReady(session, ticket, timeoutSeconds)
  local deadline = love.timer.getTime() + (timeoutSeconds or 15)
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      Assert.equal(observation.state, "ready", "native operation must publish its requested outputs: " ..
        tostring(observation.error and observation.error.message or observation.error))
      return
    end
    Assert.isTrue(love.timer.getTime() < deadline, "native operation must settle")
    love.timer.sleep(0.001)
  end
end

local function admitBytes(runtime, romBytes, gameCode)
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = "battle-core.nds", format = "nds",
  }, {{
    id = "battle-core-fixture", label = "Battle core fixture",
    displayName = "Byte-backed battle source", sha1 = sha1,
    gameCode = gameCode, expectedSize = #romBytes,
  }}, "battle-core-fixture")
  local deadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "byte-backed source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "byte-backed source admission settles")
    love.timer.sleep(0.001)
  end
  return producer, sourceTicket, sha1
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-battle-core")
  local sha1 = source:sha1()
  local version = { id = "heartgold", sha1 = sha1, gameCode = "IPKE", expectedSize = #bytes }
  local oldForSha1, oldForGameCode = GameVersion.forSha1, GameVersion.forGameCode
  GameVersion.forSha1 = function(candidate)
    return candidate == sha1 and version or nil
  end
  GameVersion.forGameCode = function(candidate)
    return candidate == "IPKE" and version or nil
  end
  local ok, result = pcall(RomFs.open, "heartgold", source)
  GameVersion.forSha1, GameVersion.forGameCode = oldForSha1, oldForGameCode
  if not ok then
    error(result, 0)
  end
  return assert(result, "synthetic NDS should open as its injected test identity"), sha1
end

local function keyRows(source)
  local ids = {}
  for nativeId in pairs(source) do
    if type(nativeId) == "number" then
      ids[#ids + 1] = nativeId
    end
  end
  table.sort(ids)
  local rows = {}
  for _, nativeId in ipairs(ids) do
    rows[#rows + 1] = { nativeId = nativeId, key = source[nativeId] }
  end
  return rows
end

local function encountersFamily(encounterArchiveBytes)
  local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
  local BattleSources = require("romdump.src.config.BattleSources")
  local MonSources = require("romdump.src.config.MonSources")
  local roamerRoutes = {}
  for index, symbol in ipairs(BattleSources.roamerSources.routes) do
    roamerRoutes[#roamerRoutes + 1] = symbol
    Assert.equal(index, #roamerRoutes, "roamer routes keep source order")
  end
  local roamerAdjacency = {}
  for index, neighbours in ipairs(BattleSources.roamerSources.adjacency) do
    local copy = {}
    for _, neighbour in ipairs(neighbours) do
      copy[#copy + 1] = neighbour
    end
    roamerAdjacency[#roamerAdjacency + 1] = copy
  end
  local roamerSlots = {}
  for _, slot in ipairs(BattleSources.roamerSources.slots) do
    roamerSlots[#roamerSlots + 1] = {
      slot = slot.slot, key = slot.key, species = slot.species,
      level = slot.level, regionMin = slot.regionMin, regionCount = slot.regionCount,
    }
  end
  local source = BattleSources.encounterSources
  return {
    name = "encounters",
    operation = "hgss.encounters",
    sources = {
      encounters = { kind = "bytes", data = encounterArchiveBytes },
    },
    parameters = {
      versionId = "heartgold",
      encounterLayout = {
        memberSize = source.memberSize,
        landSlots = source.landSlots,
        surfSlots = source.surfSlots,
        rockSlots = source.rockSlots,
        rodSlots = source.rodSlots,
        radioSlots = source.radioSlots,
        offsets = {
          walkRate = source.offsets.walkRate,
          surfRate = source.offsets.surfRate,
          rockRate = source.offsets.rockRate,
          oldRate = source.offsets.oldRate,
          goodRate = source.offsets.goodRate,
          superRate = source.offsets.superRate,
          landLevels = source.offsets.landLevels,
          morning = source.offsets.morning,
          day = source.offsets.day,
          night = source.offsets.night,
          radioHoenn = source.offsets.radioHoenn,
          radioSinnoh = source.offsets.radioSinnoh,
          surf = source.offsets.surf,
          rock = source.offsets.rock,
          oldRod = source.offsets.oldRod,
          goodRod = source.offsets.goodRod,
          superRod = source.offsets.superRod,
          landSwarm = source.offsets.landSwarm,
          surfSwarm = source.offsets.surfSwarm,
          nightFish = source.offsets.nightFish,
          fishSwarm = source.offsets.fishSwarm,
        },
      },
      slotWeights = {
        land = BattleSources.slotWeights.land,
        surf = BattleSources.slotWeights.surf,
        rod = BattleSources.slotWeights.rod,
        rock = BattleSources.slotWeights.rock,
      },
      replacementSlots = {
        radioFirst = BattleSources.replacementSlots.radioFirst,
        radioSecond = BattleSources.replacementSlots.radioSecond,
        landSwarm = BattleSources.replacementSlots.landSwarm,
        surfSwarm = BattleSources.replacementSlots.surfSwarm,
        nightFishRods = BattleSources.replacementSlots.nightFishRods,
        fishSwarmRods = BattleSources.replacementSlots.fishSwarmRods,
      },
      speciesKeys = keyRows(MonSources.speciesKeys),
      roamerSources = {
        routes = roamerRoutes,
        adjacency = roamerAdjacency,
        slots = roamerSlots,
      },
    },
    outputs = {
      catalog = { kind = "file", path = BattleDataCache.encountersPath() },
      marker = { kind = "file", path = BattleDataCache.encountersMarkerPath() },
    },
    size = "normal",
  }
end

function T.production_plan_registers_the_encounters_catalog_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("4", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local byName = {}
  for _, family in ipairs(profileData.families) do
    byName[family.name] = family
  end
  local encounters = assert(byName["encounters"], "ProductionPlan owns the encounters family")
  Assert.equal(encounters.operation, "hgss.encounters")
  Assert.equal(encounters.outputs.catalog.path, BattleDataCache.encountersPath())
  Assert.equal(encounters.outputs.marker.path, BattleDataCache.encountersMarkerPath())
end

function T.encounters_catalog_matches_the_lua_oracle_and_current_reader()
  local runtime = require("portemon.runtime")
  local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
  local BattleDataSchema = require("libs.assets.src.battle.BattleDataSchema")
  local EncounterCatalogCompiler =
    require("romdump.src.digest.encounters.EncounterCatalogCompiler")
  local Hashing = require("romdump.src.digest.Hashing")
  local romBytes, members = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(EncounterCatalogCompiler.compileFromDump(oracleFs, { versionId = "heartgold" }))
  Assert.isTrue(
    BattleDataSchema.assertEncounterCatalog(oracle),
    "the Lua oracle catalog passes the shared schema"
  )
  oracleFs:close()

  local producer, sourceTicket = admitBytes(runtime, romBytes, "IPKE")
  local family = encountersFamily(encountersBytes(members))
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), { family }, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  awaitReady(
    session,
    session:request({ roots = { reference("encounters") }, jobs = { requestJob("encounters") } }, "required")
  )
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted =
    assert(cache:loadLua(BattleDataCache.encountersPath()), "native encounters operation publishes catalog bytes")
  Assert.deepEqual(emitted, oracle, "native encounters catalog matches the Lua EncounterCatalogCompiler oracle")
  Assert.isTrue(
    BattleDataSchema.assertEncounterCatalog(emitted),
    "the current BattleDataSchema accepts the native catalog"
  )
  local expectedMarker = BattleDataCache.encountersMarker(sha1, Hashing.hashLua(oracle))
  Assert.equal(cache:read(BattleDataCache.encountersMarkerPath()), expectedMarker,
    "native encounters marker matches the current owner")
  Assert.isTrue(BattleDataCache.isEncountersReady(cache, expectedMarker),
    "the committed encounters pass the current cache reader")
  local first = assert(emitted.tables[0], "member zero survives the native projection")
  Assert.equal(first.rates.walking, 20, "member zero keeps its walking rate")
  Assert.equal(first.replacements.landSwarm.species, "NONE", "member zero keeps its empty land swarm")
  local second = assert(emitted.tables[1], "member one survives the native projection")
  Assert.equal(second.rates.walking, 30, "member one keeps its walking rate")
  Assert.equal(second.replacements.landSwarm.species, "PIKACHU", "member one keeps its land swarm species")
  Assert.equal(#emitted.roamers.slots, 4, "the native catalog carries the four roaming slots")
  producer:shutdown()
end

function T.encounters_operation_rejects_a_truncated_member_without_publication()
  local runtime = require("portemon.runtime")
  local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
  local members = encounterMembers()
  members[1] = members[1]:sub(1, MEMBER_SIZE - 1)
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local path = HgssArchives.resolve("encounters", "heartgold").path
  local segments = {}
  for segment in path:gmatch("[^/]+") do
    segments[#segments + 1] = segment
  end
  local tree = { files = {}, dirs = {} }
  local node = tree
  for index = 1, #segments - 1 do
    local child = { name = segments[index], files = {}, dirs = {} }
    node.dirs[#node.dirs + 1] = child
    node = child
  end
  node.files[#node.files + 1] = { name = segments[#segments], content = encountersBytes(members) }
  local romBytes = NdsBuilder.build({ gameCode = "IPKE", tree = tree })

  local producer, sourceTicket, sha1 = admitBytes(runtime, romBytes, "IPKE")
  local family = encountersFamily(encountersBytes(members))
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), { family }, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local ticket =
    session:request({ roots = { reference("encounters") }, jobs = { requestJob("encounters") } }, "required")
  local deadline = love.timer.getTime() + 15
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      Assert.equal(observation.state, "failed", "a truncated encounter member must fail the operation")
      break
    end
    Assert.isTrue(love.timer.getTime() < deadline, "the failing operation must settle")
    love.timer.sleep(0.001)
  end
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.isNil(cache:read(BattleDataCache.encountersPath()), "a failed encounters job publishes no catalog")
  producer:shutdown()
end

local function battleDataFamily()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("4", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  for _, family in ipairs(profileData.families) do
    if family.name == "battle-data" then
      return family
    end
  end
  error("ProductionPlan owns no battle-data family", 0)
end

function T.production_plan_registers_the_battle_data_recipe()
  local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
  local family = battleDataFamily()
  Assert.equal(family.operation, "hgss.battle_data")
  Assert.equal(family.outputs.catalog.path, BattleDataCache.battleDataPath())
  Assert.equal(family.outputs.marker.path, BattleDataCache.battleDataMarkerPath())
  Assert.isTrue(family.sources.moves ~= nil, "battle-data selects its move-table source")
  Assert.isTrue(family.sources.messages ~= nil, "battle-data selects its message source")
end

function T.battle_data_catalog_matches_the_lua_oracle_and_current_reader()
  local runtime = require("portemon.runtime")
  local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
  local BattleDataSchema = require("libs.assets.src.battle.BattleDataSchema")
  local BattleDataCompiler = require("romdump.src.digest.battle.BattleDataCompiler")
  local Hashing = require("romdump.src.digest.Hashing")
  local MonJobFixture = require("romdump.tests.mon_job_reuse_test")
  local romBytes = MonJobFixture.tests.syntheticCatalogNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(BattleDataCompiler.compileFromDump(oracleFs, { versionId = "heartgold" }))
  Assert.isTrue(
    BattleDataSchema.assertBattleData(oracle),
    "the Lua oracle catalog passes the shared schema"
  )
  oracleFs:close()

  local producer, sourceTicket = admitBytes(runtime, romBytes, "IPKE")
  local family = battleDataFamily()
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), { family }, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  awaitReady(
    session,
    session:request({ roots = { reference("battle-data") }, jobs = { requestJob("battle-data") } }, "required")
  )
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted =
    assert(cache:loadLua(BattleDataCache.battleDataPath()), "native battle-data operation publishes catalog bytes")
  Assert.deepEqual(emitted, oracle, "native battle-data catalog matches the Lua BattleDataCompiler oracle")
  Assert.isTrue(
    BattleDataSchema.assertBattleData(emitted),
    "the current BattleDataSchema accepts the native catalog"
  )
  local expectedMarker = BattleDataCache.marker(sha1, Hashing.hashLua(oracle))
  Assert.equal(cache:read(BattleDataCache.battleDataMarkerPath()), expectedMarker,
    "native battle-data marker matches the current owner")
  Assert.isTrue(BattleDataCache.isBattleDataReady(cache, expectedMarker),
    "the committed battle data pass the current cache reader")
  local pound = assert(emitted.moves.POUND, "move one survives the native projection")
  Assert.equal(pound.category, "physical", "move one keeps its category")
  Assert.equal(pound.moveType, "normal", "move one keeps its type")
  Assert.equal(pound.behavior.key, "move_pound", "move one keeps its behavior binding")
  Assert.equal(pound.target, "range_0", "move one keeps its range target")
  Assert.equal(pound.flags.contact, false, "move one keeps its contact flag")
  Assert.equal(emitted.version.id, "heartgold", "the native catalog keeps its version")
  producer:shutdown()
end

function T.battle_data_operation_rejects_a_truncated_member_without_publication()
  local runtime = require("portemon.runtime")
  local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
  local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local moves = {}
  for memberId = 0, 467 do
    moves[memberId + 1] = string.rep("\0", 16)
  end
  moves[2] = string.rep("\0", 15)
  local bank = {}
  for _ = 1, 468 do
    bank[#bank + 1] = { 0x012F, 0xFFFF }
  end
  local messages = {}
  for memberId = 0, 750 do
    messages[memberId + 1] = FieldMessageBank.encodeForTests({ { 0x012F, 0xFFFF } }, memberId)
  end
  messages[750] = FieldMessageBank.encodeForTests(bank, 749)
  messages[751] = FieldMessageBank.encodeForTests(bank, 750)
  local tree = { files = {}, dirs = {} }
  local function insertFile(path, content)
    local node = tree
    local segments = {}
    for segment in path:gmatch("[^/]+") do
      segments[#segments + 1] = segment
    end
    for index = 1, #segments - 1 do
      local found
      for _, candidate in ipairs(node.dirs) do
        if candidate.name == segments[index] then
          found = candidate
          break
        end
      end
      if found == nil then
        found = { name = segments[index], files = {}, dirs = {} }
        node.dirs[#node.dirs + 1] = found
      end
      node = found
    end
    node.files[#node.files + 1] = { name = segments[#segments], content = content }
  end
  insertFile(HgssArchives.resolve("moves", "heartgold").path, nativeNarc(NarcBuilder.build(moves)))
  insertFile(HgssArchives.resolve("messages", "heartgold").path, nativeNarc(NarcBuilder.build(messages)))
  local romBytes = NdsBuilder.build({ gameCode = "IPKE", tree = tree })

  local producer, sourceTicket, sha1 = admitBytes(runtime, romBytes, "IPKE")
  local family = battleDataFamily()
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), { family }, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local ticket =
    session:request({ roots = { reference("battle-data") }, jobs = { requestJob("battle-data") } }, "required")
  local deadline = love.timer.getTime() + 15
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      Assert.equal(observation.state, "failed", "a truncated move member must fail the operation")
      break
    end
    Assert.isTrue(love.timer.getTime() < deadline, "the failing operation must settle")
    love.timer.sleep(0.001)
  end
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.isNil(cache:read(BattleDataCache.battleDataPath()), "a failed battle-data job publishes no catalog")
  producer:shutdown()
end

-- Packs ASCII uppercase glyph codes into one TRNAME substitution message,
-- mirroring the retail BufferTrainerName packing (9-bit codes in 15-bit
-- units, terminated by 0x1FF, message closed by EOS).
local function packTrainerName(text)
  local units = { 0xF100 }
  local codes = {}
  for index = 1, #text do
    codes[#codes + 1] = 0x012B + (text:byte(index) - 65)
  end
  codes[#codes + 1] = 0x1FF
  local acc, bits = 0, 0
  for _, code in ipairs(codes) do
    acc = acc + code * (2 ^ bits)
    bits = bits + 9
    while bits >= 15 do
      units[#units + 1] = acc % 32768
      acc = math.floor(acc / 32768)
      bits = bits - 15
    end
  end
  if bits > 0 then
    units[#units + 1] = acc
  end
  units[#units + 1] = 0xFFFF
  return units
end

local function trainerU16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function trainerU32(value)
  return string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  )
end

-- 20-byte TRDATA header: trainerType, class, unk_2, npoke, four u16 items,
-- u32 aiFlags, u32 doubleBattle.
local function trainerHeader(trainerType, class, npoke, items, aiFlags, doubleBattle)
  local bytes = string.char(trainerType, class, 0, npoke)
  for slot = 1, 4 do
    bytes = bytes .. trainerU16(items[slot] or 0)
  end
  return bytes .. trainerU32(aiFlags or 0) .. trainerU32(doubleBattle or 0)
end

local function partyMemberHead(difficulty, level, speciesId)
  return string.char(difficulty, 0) .. trainerU16(level) .. trainerU16(speciesId)
end

local function trainerFixtureMembers()
  local plain = function(difficulty, level, speciesId)
    return partyMemberHead(difficulty, level, speciesId) .. trainerU16(0)
  end
  local movesMember = function(difficulty, level, speciesId, moves)
    local bytes = partyMemberHead(difficulty, level, speciesId)
    for _, moveId in ipairs(moves) do
      bytes = bytes .. trainerU16(moveId)
    end
    return bytes .. trainerU16(0)
  end
  local data = {
    trainerHeader(0, 2, 2, { 17 }, 0, 0),
    trainerHeader(1, 2, 1, {}, 3, 0),
    trainerHeader(0, 23, 1, {}, 0, 1),
    trainerHeader(0, 2, 0, {}, 0, 0),
    trainerHeader(3, 2, 1, {}, 0, 0),
  }
  local parties = {
    plain(30, 5, 19) .. plain(40, 7, 16),
    movesMember(50, 9, 25, { 33, 45, 0, 0 }),
    plain(50, 5, 25),
    "",
    partyMemberHead(70, 14, 74) .. trainerU16(234) .. trainerU16(10)
      .. trainerU16(33) .. trainerU16(0) .. trainerU16(0) .. trainerU16(0),
  }
  return data, parties
end

local function trainerFixturePairs()
  local pairs = { { 0, 0 }, { 0, 1 }, { 1, 0 }, { 2, 1 }, { 4, 0 }, { 4, 2 } }
  local bytes = {}
  for _, record in ipairs(pairs) do
    bytes[#bytes + 1] = trainerU16(record[1]) .. trainerU16(record[2])
  end
  local offsets = { 0, 8, 12, 24, 16 }
  local offsetBytes = {}
  for _, offset in ipairs(offsets) do
    offsetBytes[#offsetBytes + 1] = trainerU16(offset)
  end
  return table.concat(offsetBytes), table.concat(bytes)
end

local function trainerFixtureMessageMembers()
  local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
  local members = {}
  for memberId = 0, 728 do
    members[memberId + 1] = FieldMessageBank.encodeForTests({ { 0xFFFF } }, memberId)
  end
  local names = { "AB", "CDEF", "GHIJK", "LM", "NOPQR" }
  local bank = {}
  for index, text in ipairs(names) do
    bank[index] = packTrainerName(text)
  end
  members[730] = FieldMessageBank.encodeForTests(bank, 729)
  return members, names
end

local function insertNarcFile(tree, path, members)
  local node = tree
  local segments = {}
  for segment in path:gmatch("[^/]+") do
    segments[#segments + 1] = segment
  end
  for index = 1, #segments - 1 do
    local found
    for _, candidate in ipairs(node.dirs) do
      if candidate.name == segments[index] then
        found = candidate
        break
      end
    end
    if found == nil then
      found = { name = segments[index], files = {}, dirs = {} }
      node.dirs[#node.dirs + 1] = found
    end
    node = found
  end
  node.files[#node.files + 1] = { name = segments[#segments], content = nativeNarc(NarcBuilder.build(members)) }
end

local function fixtureTrainerNdsBytes(dataMembers, partyMembers, offsetBytes, pairBytes, messageMembers)
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local BattleSources = require("romdump.src.config.BattleSources")
  local tree = { files = {}, dirs = {} }
  insertNarcFile(tree, HgssArchives.resolve("trainer_data", "heartgold").path, dataMembers)
  insertNarcFile(tree, HgssArchives.resolve("trainer_parties", "heartgold").path, partyMembers)
  insertNarcFile(tree, HgssArchives.resolve(BattleSources.trainerFieldMessages.offsetNarc, "heartgold").path, { offsetBytes })
  insertNarcFile(tree, HgssArchives.resolve(BattleSources.trainerFieldMessages.pairNarc, "heartgold").path, { pairBytes })
  insertNarcFile(tree, HgssArchives.resolve("messages", "heartgold").path, messageMembers)
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function trainersFamily()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("4", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  for _, family in ipairs(profileData.families) do
    if family.name == "trainers" then
      return family
    end
  end
  error("ProductionPlan owns no trainers family", 0)
end

function T.production_plan_registers_the_trainers_recipe()
  local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
  local family = trainersFamily()
  Assert.equal(family.operation, "hgss.trainers")
  Assert.equal(family.outputs.catalog.path, BattleDataCache.trainersPath())
  Assert.equal(family.outputs.marker.path, BattleDataCache.trainersMarkerPath())
  Assert.isTrue(family.sources.trainerData ~= nil, "trainers selects its header archive")
  Assert.isTrue(family.sources.trainerParties ~= nil, "trainers selects its party archive")
  Assert.isTrue(family.sources.trainerFieldOffsets ~= nil, "trainers selects its field offset archive")
  Assert.isTrue(family.sources.trainerFieldPairs ~= nil, "trainers selects its field pair archive")
  Assert.isTrue(family.sources.messages ~= nil, "trainers selects its message archive")
  Assert.isTrue(family.parameters.trainerLayout ~= nil, "trainers carries its Lua-owned layout selection")
  Assert.isTrue(family.parameters.prizeMoneyRates ~= nil, "trainers carries its Lua-owned prize rates")
  Assert.isTrue(family.parameters.encounterMusic ~= nil, "trainers carries its Lua-owned encounter music")
  Assert.isTrue(family.parameters.movementTypes ~= nil, "trainers carries its Lua-owned movement table")
end

function T.trainers_catalog_matches_the_lua_oracle_and_current_reader()
  local runtime = require("portemon.runtime")
  local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
  local BattleDataSchema = require("libs.assets.src.battle.BattleDataSchema")
  local TrainerCatalogCompiler = require("romdump.src.digest.battle.TrainerCatalogCompiler")
  local Hashing = require("romdump.src.digest.Hashing")
  local dataMembers, partyMembers = trainerFixtureMembers()
  local offsetBytes, pairBytes = trainerFixturePairs()
  local messageMembers = trainerFixtureMessageMembers()
  local romBytes = fixtureTrainerNdsBytes(dataMembers, partyMembers, offsetBytes, pairBytes, messageMembers)
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(TrainerCatalogCompiler.compileFromDump(oracleFs, { versionId = "heartgold" }))
  Assert.isTrue(
    BattleDataSchema.assertTrainerCatalog(oracle),
    "the Lua oracle catalog passes the shared schema"
  )
  oracleFs:close()

  local producer, sourceTicket = admitBytes(runtime, romBytes, "IPKE")
  local family = trainersFamily()
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), { family }, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  awaitReady(
    session,
    session:request({ roots = { reference("trainers") }, jobs = { requestJob("trainers") } }, "required")
  )
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted =
    assert(cache:loadLua(BattleDataCache.trainersPath()), "native trainers operation publishes catalog bytes")
  Assert.deepEqual(emitted, oracle, "native trainers catalog matches the Lua TrainerCatalogCompiler oracle")
  Assert.isTrue(
    BattleDataSchema.assertTrainerCatalog(emitted),
    "the current BattleDataSchema accepts the native catalog"
  )
  local expectedMarker = BattleDataCache.trainersMarker(sha1, Hashing.hashLua(oracle))
  Assert.equal(cache:read(BattleDataCache.trainersMarkerPath()), expectedMarker,
    "native trainers marker matches the current owner")
  Assert.isTrue(BattleDataCache.isTrainersReady(cache, expectedMarker),
    "the committed trainers pass the current cache reader")
  local plain = assert(emitted.trainers[0], "trainer zero survives the native projection")
  Assert.deepEqual(plain.nameReference, { name = "AB" }, "trainer zero keeps its tokenized display name")
  Assert.equal(plain.prizeMoney.classRate, 4, "trainer zero keeps its pinned prize rate")
  Assert.deepEqual(plain.encounterMusic, { johto = "SEQ_GS_EYE_J_SHOUNEN", kanto = "SEQ_GS_EYE_J_SHOUNEN" },
    "trainer zero keeps its encounter music selection")
  Assert.deepEqual(plain.fieldMessages, { [0] = 0, [1] = 1 }, "trainer zero keeps its field-message pair scan")
  Assert.deepEqual(plain.items, { "POTION" }, "trainer zero keeps its carried item")
  local custom = assert(emitted.trainers[1], "trainer one survives the native projection")
  Assert.deepEqual(custom.party[1].moves, { "TACKLE", "GROWL" }, "custom moves survive exactly")  Assert.deepEqual(custom.aiPasses, { "ai_pass_0", "ai_pass_1" }, "AI flags project to named passes")
  local rival = assert(emitted.trainers[2], "the rival survives the native projection")
  Assert.deepEqual(rival.nameReference, { rival = true }, "the rival name stays a save indirection")
  Assert.isTrue(rival.doubleBattle, "the rival doubles flag survives projection")
  Assert.isNil(emitted.trainers[3], "the empty sentinel member never becomes a trainer")
  local geared = assert(emitted.trainers[4], "trainer four survives the native projection")
  Assert.deepEqual(geared.nameReference, { name = "NOPQR" }, "trainer four keeps its tokenized display name")
  Assert.equal(geared.party[1].heldItem, "LEFTOVERS", "the held item survives projection")
  Assert.deepEqual(geared.party[1].moves, { "SCRATCH", "TACKLE" }, "item custom moves survive exactly")
  local movementCount = 0
  for _ in pairs(emitted.nativeMovementByType) do
    movementCount = movementCount + 1
  end
  Assert.equal(movementCount, 57, "the native movement table covers all 57 source selectors")
  Assert.equal(emitted.nativeMovementByType.stationary, 0, "the stationary profile keeps selector zero")
  Assert.equal(emitted.fieldMessageBank, 728, "the catalog keeps its field-message bank")
  Assert.equal(emitted.version.id, "heartgold", "the native catalog keeps its version")
  producer:shutdown()
end

function T.trainers_operation_rejects_a_truncated_member_without_publication()
  local runtime = require("portemon.runtime")
  local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
  local dataMembers, partyMembers = trainerFixtureMembers()
  dataMembers[2] = dataMembers[2]:sub(1, 19)
  local offsetBytes, pairBytes = trainerFixturePairs()
  local messageMembers = trainerFixtureMessageMembers()
  local romBytes = fixtureTrainerNdsBytes(dataMembers, partyMembers, offsetBytes, pairBytes, messageMembers)

  local producer, sourceTicket, sha1 = admitBytes(runtime, romBytes, "IPKE")
  local family = trainersFamily()
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), { family }, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local ticket =
    session:request({ roots = { reference("trainers") }, jobs = { requestJob("trainers") } }, "required")
  local deadline = love.timer.getTime() + 15
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      Assert.equal(observation.state, "failed", "a truncated trainer header must fail the operation")
      break
    end
    Assert.isTrue(love.timer.getTime() < deadline, "the failing operation must settle")
    love.timer.sleep(0.001)
  end
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.isNil(cache:read(BattleDataCache.trainersPath()), "a failed trainers job publishes no catalog")
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
