-- Byte-backed acceptance for the startup-loader split: the
-- hgss.startup_loader_visuals leaf plus the emit.bundle root must publish
-- the walking catalog and per-subject atlases deep-equal to
-- StartupVisualCompiler's bundle over a synthetic cartridge, through the
-- StartupAssetCache.loadWalker reader. The root is two-phase (leaf
-- adoption gates the finalizer) with no source-plan gate and no marker
-- file, matching the retired baseline bundle. A fixture whose east walk
-- carries a single distinct frame is rejected by both compilers.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")
local FieldActorsRomFixture = require("tests.support.FieldActorsRomFixture")

local T = {}

local LEAF = "startup-loader.visuals"
local ROOT = "startup-loader"

local function profile(runtime, families, romSha1)
  return {
    versionId = "native-startup-loader-contract",
    romSha1 = romSha1,
    luaDigest = "d" .. string.rep("e", 64),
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

local function awaitActive(session)
  local deadline = love.timer.getTime() + 60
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
  local deadline = love.timer.getTime() + 120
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
  local deadline = love.timer.getTime() + 60
  while ticket:status().state ~= "verified" do
    Assert.isTrue(ticket:status().state ~= "failed", "startup-loader source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "startup-loader source admission settles")
    love.timer.sleep(0.001)
  end
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-startup-loader")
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

local function loaderFamilies()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == ROOT or family.name == LEAF then
      families[#families + 1] = family
    end
  end
  Assert.equal(#families, 2, "ProductionPlan owns exactly the startup-loader leaf and root families")
  return families
end

local function openSession(producer, romBytes, meta, sha1)
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "startup-loader.nds",
    format = "nds",
  }, {
    {
      id = "startup-loader-fixture",
      label = "Startup-loader fixture",
      displayName = "Synthetic startup-loader source",
      sha1 = sha1,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "startup-loader-fixture")
  awaitSource(sourceTicket)
  local session = producer:select(profile(require("portemon.runtime"), loaderFamilies(), sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  return session
end

function T.startup_loader_recipe_publishes_the_oracle_catalog_and_atlases()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local StartupAssetCache = require("libs.assets.src.StartupAssetCache")
  local StartupVisualCompiler = require("romdump.src.digest.startup.StartupVisualCompiler")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local romBytes, meta = FieldActorsRomFixture.build()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(StartupVisualCompiler.compile(oracleFs))
  oracleFs:close()

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local session = openSession(producer, romBytes, meta, sha1)

  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  Assert.deepEqual(plan:reference(ROOT), { family = ROOT, selector = {} },
    "startup-loader reference carries the empty selector")
  local leafRef = reference(LEAF)
  local pending, prerequisites = plan:request(ROOT)
  Assert.isNil(pending, "the root waits for its visuals leaf")
  Assert.deepEqual(prerequisites, { leafRef }, "phase one surfaces only the startup visuals leaf")

  local leafRequest = assert(plan:request(LEAF))
  awaitReady(session, session:request(leafRequest, "required"))
  local metadata = session:lookup(leafRef).metadata
  Assert.isTrue(metadata ~= nil and metadata.subjects ~= nil, "the visuals leaf projects its subject facts")
  Assert.isTrue(plan:adoptResult(leafRef, metadata), "visuals projection adopts")

  local phase2 = assert(plan:request(ROOT), "the root finalizes once the leaf is adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == ROOT then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the startup-loader finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the root carries its finalize payload")
  Assert.deepEqual(finalizeJob.depends, { leafRef }, "the root depends only on its visuals leaf")
  Assert.equal(#finalizeJob.finalize.records, 1, "the root publishes only the walking catalog (no marker)")
  Assert.equal(finalizeJob.finalize.records[1].role, "catalog")
  Assert.equal(finalizeJob.finalize.records[1].kind, "lua")
  awaitReady(session, session:request(phase2, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local catalog = assert(cache:loadLua(StartupAssetCache.walkerCatalogPath()))
  Assert.isTrue(
    type(catalog.generationId) == "string" and catalog.generationId ~= "",
    "the catalog stamps a generation identity"
  )
  local expectedManifest = {}
  for key, value in pairs(oracle.manifest) do
    expectedManifest[key] = value
  end
  local publishedManifest = {}
  for key, value in pairs(catalog) do
    publishedManifest[key] = value
  end
  publishedManifest.generationId = nil
  Assert.deepEqual(publishedManifest, expectedManifest,
    "walking catalog matches the oracle manifest (heroes, followers, east-walk visuals)")
  local readback, readError = StartupAssetCache.loadWalker(cache, "heartgold")
  Assert.isTrue(readback ~= nil, "published catalog passes the loadWalker reader: " .. tostring(readError))
  Assert.deepEqual(readback, catalog, "loadWalker returns the published catalog")
  for path, atlas in pairs(oracle.atlases) do
    Assert.equal(
      cache:read(path),
      RasterEncoder.encode(atlas.width, atlas.height, atlas.pixels),
      "atlas bytes match the oracle subject atlas at " .. path
    )
  end
  producer:shutdown()
end

function T.startup_loader_rejects_a_single_frame_east_walk_in_both_compilers()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local StartupVisualCompiler = require("romdump.src.digest.startup.StartupVisualCompiler")
  local romBytes, meta = FieldActorsRomFixture.build({ singleFrameEastWalk = true })
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracleOk = pcall(StartupVisualCompiler.compile, oracleFs)
  oracleFs:close()
  Assert.isFalse(oracleOk, "the oracle rejects a subject whose east walk has one distinct frame")

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local session = openSession(producer, romBytes, meta, sha1)
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local leafRef = reference(LEAF)
  local leafRequest = assert(plan:request(LEAF))
  awaitReady(session, session:request(leafRequest, "required"))
  local metadata = session:lookup(leafRef).metadata
  Assert.isTrue(plan:adoptResult(leafRef, metadata), "visuals projection adopts")
  Assert.throws(function()
    plan:request(ROOT)
  end, "the production finalizer rejects a single-frame east walk")
  producer:shutdown()
end

function T.production_plan_registers_the_startup_loader_recipe()
  local StartupAssetCache = require("libs.assets.src.StartupAssetCache")
  local MonSources = require("romdump.src.config.MonSources")
  local PlayerAvatar = require("romdump.src.catalog.hgss.player_avatar")
  local families = loaderFamilies()
  local leaf, root
  for _, family in ipairs(families) do
    if family.name == LEAF then
      leaf = family
    else
      root = family
    end
  end
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {}, "startup-loader root reads no source")
  Assert.deepEqual(root.parameters, {}, "startup-loader root carries no frozen parameters")
  Assert.deepEqual(root.outputs, {
    catalog = { kind = "file", path = StartupAssetCache.walkerCatalogPath() },
  }, "startup-loader root owns only the walking catalog (no marker)")
  Assert.equal(leaf.operation, "hgss.startup_loader_visuals")
  Assert.deepEqual(leaf.outputs, {
    atlases = {
      kind = "key",
      directory = "assets/generated/startup/loader/subjects/",
      suffix = ".g4im",
    },
  }, "the visuals leaf publishes atlases by subject key")
  local subjects = assert(leaf.parameters.subjects)
  Assert.equal(#subjects, 2 + StartupAssetCache.walkerPairCount() / 2, "one subject per hero and catalog follower")
  Assert.deepEqual(subjects[1], {
    key = "heroes/ethan",
    spriteId = PlayerAvatar.statesForGender(0).walking,
  }, "the first hero subject is ethan walking")
  Assert.deepEqual(subjects[2], {
    key = "heroes/lyra",
    spriteId = PlayerAvatar.statesForGender(1).walking,
  }, "the second hero subject is lyra walking")
  local speciesIds = {}
  for pairIndex = 1, StartupAssetCache.walkerPairCount() / 2 do
    speciesIds[#speciesIds + 1] = StartupAssetCache.walkerChoice(pairIndex).followerSpeciesId
  end
  table.sort(speciesIds)
  for index, speciesId in ipairs(speciesIds) do
    Assert.deepEqual(subjects[2 + index], {
      key = "followers/" .. tostring(speciesId),
      spriteId = MonSources.followerSpriteId(speciesId, 0, false),
    }, "follower subject for species " .. tostring(speciesId))
  end
end

return { metadata = { capabilities = {} }, tests = T }
