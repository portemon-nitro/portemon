-- Byte-backed acceptance for the spawns split: the leafless emit.bundle
-- root must publish an index and marker deep-equal to
-- FieldMapDataCompiler.compileSpawnDestinations, through the current
-- FieldMapDataCache spawn readers.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")

local T = {}

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-spawns-contract",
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

local function awaitReady(session, ticket)
  local deadline = love.timer.getTime() + 15
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      Assert.equal(
        observation.state,
        "ready",
        "native operation must publish its requested outputs: "
          .. tostring(observation.error and observation.error.message or observation.error)
      )
      return
    end
    Assert.isTrue(love.timer.getTime() < deadline, "native operation must settle")
    love.timer.sleep(0.001)
  end
end

local function awaitSource(ticket)
  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "verified" do
    Assert.isTrue(ticket:status().state ~= "failed", "spawns source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "spawns source admission settles")
    love.timer.sleep(0.001)
  end
end

local function spawnsFamilies()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "spawns" then
      families[#families + 1] = family
    end
  end
  Assert.equal(#families, 1, "ProductionPlan owns exactly the spawns root family")
  return families
end

local function syntheticRom()
  local NdsBuilder = require("tests.support.NdsBuilder")
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "SYNTHETIC SPAWNS",
    makerCode = "01",
    tree = { files = {}, dirs = {} },
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  return romBytes, meta, sha1
end

function T.spawns_recipe_publishes_the_current_reader_index_and_marker()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
  local FieldMapDataCompiler = require("romdump.src.digest.field.FieldMapDataCompiler")
  local Hashing = require("romdump.src.digest.Hashing")
  local romBytes, meta, sha1 = syntheticRom()
  local oracle = assert(FieldMapDataCompiler.compileSpawnDestinations({
    metadata = function()
      return { sha1 = sha1 }
    end,
  }, Hashing.hashLua))

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "spawns.nds",
    format = "nds",
  }, {
    {
      id = "spawns-fixture",
      label = "Spawns fixture",
      displayName = "Synthetic spawns source",
      sha1 = sha1,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "spawns-fixture")
  awaitSource(sourceTicket)

  local families = spawnsFamilies()
  local session = producer:select(profile(runtime, "d" .. string.rep("e", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  Assert.deepEqual(plan:reference("spawns"), { family = "spawns", selector = {} },
    "spawns reference carries the empty selector")
  local request, prerequisites = plan:request("spawns")
  Assert.isNil(prerequisites, "the leafless spawns root has no prerequisites")
  local request = assert(request, "spawns finalizes immediately from frozen config")
  Assert.equal(#request.jobs, 1, "spawns request carries only its root job")
  local job = request.jobs[1]
  Assert.equal(job.family, "spawns")
  Assert.deepEqual(job.depends, {}, "the spawns finalizer depends on no leaves")
  Assert.isTrue(job.finalize ~= nil, "the spawns root carries its finalize payload")
  awaitReady(session, session:request(request, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local marker = cache:read(FieldMapDataCache.spawnIndexMarkerPath())
  Assert.equal(marker, oracle.marker, "spawns marker matches the current Lua compiler")
  Assert.deepEqual(cache:loadLua(FieldMapDataCache.spawnIndexPath()), oracle.index,
    "spawns index matches the current Lua compiler")
  Assert.isTrue(FieldMapDataCache.isSpawnIndexReady(cache, oracle.marker),
    "published spawns pass the current readiness reader")
  Assert.isFalse(FieldMapDataCache.isSpawnIndexReady(cache, "stale-marker"),
    "a stale marker never reads as ready")
  Assert.deepEqual(
    FieldMapDataCache.spawnDestination(cache, "SPAWN_NEW_BARK"),
    oracle.index.spawns.SPAWN_NEW_BARK,
    "outdoor spawn reader resolves the cited destination"
  )
  Assert.deepEqual(
    FieldMapDataCache.specialSpawnDestination(cache, "SPAWN_FRONTIER"),
    oracle.index.specialSpawns.SPAWN_FRONTIER,
    "special spawn reader resolves the cited destination"
  )
  Assert.deepEqual(
    FieldMapDataCache.blackoutDestination(cache, "SPAWN_CHERRYGROVE"),
    oracle.index.blackoutSpawns.SPAWN_CHERRYGROVE,
    "blackout spawn reader resolves the cited destination"
  )
  local flypoint = assert(oracle.index.flypoints["hg.flypoint.new-bark"], "flypoint block exists")
  Assert.deepEqual(FieldMapDataCache.flypointDestination(cache, "hg.flypoint.new-bark"), {
    map = flypoint.map,
    fieldX = flypoint.fieldX,
    fieldZ = flypoint.fieldZ,
    specialSpawnKey = flypoint.spawnKey,
  }, "flypoint reader resolves the cited spawn landing")
  Assert.equal(
    FieldMapDataCache.spawnKeyForDeathMap(cache, "MAP_NEW_BARK_PLAYER_HOUSE_1F"),
    "SPAWN_NEW_BARK",
    "death-map reader resolves the owning heal spawn"
  )
  producer:shutdown()
end

function T.production_plan_registers_the_spawns_recipe()
  local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
  local families = spawnsFamilies()
  local root = families[1]
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {}, "spawns root reads no source")
  Assert.deepEqual(root.parameters, {}, "spawns root carries no frozen parameters")
  Assert.equal(root.size, "normal")
  Assert.deepEqual(root.outputs, {
    index = { kind = "file", path = FieldMapDataCache.spawnIndexPath() },
    marker = { kind = "file", path = FieldMapDataCache.spawnIndexMarkerPath() },
  }, "spawns root owns the spawn index and its marker")
end

return { metadata = { capabilities = {} }, tests = T }
