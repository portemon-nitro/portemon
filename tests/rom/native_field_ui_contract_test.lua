-- Byte-backed acceptance for the field-ui recipe: synthetic archives for
-- every consumed source; the Lua recipe leaves plus the emit.bundle root
-- must publish a bundle deep-equal to FieldUiCompiler over the same bytes
-- with current reader parity.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")

local T = {}

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-field-ui-contract",
    romSha1 = romSha1 or string.rep("b", 40),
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

local function selectorFor(family)
  return {}
end

local function reference(family)
  return { family = family, selector = selectorFor(family) }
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

local function fieldUiFamilies()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "field-ui" or family.name:sub(1, 9) == "field-ui-" then
      families[#families + 1] = family
    end
  end
  assert(#families > 1, "field-ui recipe leaves are missing")
  return families
end

local function leafCount(families)
  local count = 0
  for _, family in ipairs(families) do
    if family.name ~= "field-ui" then
      count = count + 1
    end
  end
  return count
end

function T.field_ui_recipe_publishes_the_current_reader_bundle()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local fixture = require("tests.support.FieldUiSourceFixture").build()
  local sha1 = love.data.hash("sha1", fixture.romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local NdsRom = require("romdump.src.source.NdsRom")
  local RomSource = require("romdump.src.source.RomSource")
  local Narc = require("libs.nds.src.nitro.Narc")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local Hashing = require("romdump.src.digest.Hashing")
  local FieldUiCompiler = require("romdump.src.digest.ui.FieldUiCompiler")
  local version = {
    id = "heartgold", sha1 = sha1, gameCode = fixture.metadata.gameCode,
    expectedSize = #fixture.romBytes, label = "Synthetic HeartGold", displayName = "Synthetic HeartGold",
  }
  local versions = {
    forGameCode = function(code) return code == version.gameCode and version or nil end,
    forSha1 = function(digest) return digest == version.sha1 and version or nil end,
  }
  local oracleRom = assert(NdsRom.open(RomSource.fromString(fixture.romBytes, "field-ui-oracle.nds"), versions))
  local fileIdByPath = {}
  for fileId, entry in pairs(oracleRom:fileMap()) do
    fileIdByPath[entry.sourcePath] = fileId
  end
  local archiveInfoByAlias = {}
  local narcByAlias = {}
  for alias, bytes in pairs(fixture.archives) do
    local info = HgssArchives.resolve(alias, "heartgold")
    local fileId = assert(fileIdByPath[fixture.paths[alias]], "the NDS fixture maps source path for " .. alias)
    archiveInfoByAlias[alias] = { info = info, fileId = fileId, bytes = bytes }
    narcByAlias[alias] = assert(Narc.open(bytes, fixture.paths[alias]))
    Assert.equal(oracleRom:readFatFile(fileId), bytes, "the configured path resolves to the complete archive: " .. alias)
  end
  local oracleRomFs = {
    resolvedNarc = function(_, alias)
      local source = assert(archiveInfoByAlias[alias], "the compiler selected a configured source alias: " .. tostring(alias))
      return {
        symbol = source.info.symbol, alias = source.info.alias, narcId = source.info.narcId,
        fileId = source.fileId, path = source.info.path,
      }
    end,
    read = function(_, fileId)
      for _, source in pairs(archiveInfoByAlias) do
        if source.fileId == fileId then
          return source.bytes
        end
      end
      return nil
    end,
    openNarc = function(_, alias) return narcByAlias[alias] end,
    metadata = function() return { sha1 = sha1 } end,
    version = function() return "heartgold" end,
  }
  local oracleBundle = assert(FieldUiCompiler.compile(oracleRomFs, Hashing.sha1hex, Hashing.hashLua))
  oracleRom:release()

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = fixture.romBytes, displayName = "field-ui.nds", format = "nds",
  }, {{
    id = "field-ui-fixture", label = "Field UI fixture", displayName = "Synthetic field-ui source",
    sha1 = sha1, gameCode = fixture.metadata.gameCode, expectedSize = fixture.metadata.romSize,
  }}, "field-ui-fixture")
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "field-ui source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "field-ui source admission settles")
    love.timer.sleep(0.001)
  end

  local families = fieldUiFamilies()
  local leaves = leafCount(families)
  local session = producer:select(profile(runtime, "d" .. string.rep("e", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request("field-ui")
  Assert.isNil(phase1, "field-ui waits for its leaf projections before finalizing")
  Assert.isTrue(prerequisites ~= nil, "phase one surfaces the leaf prerequisites")
  Assert.equal(#prerequisites, leaves, "phase one surfaces exactly the field-ui leaves")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["field-ui-naming-base"], "phase one surfaces the naming base leaf")
  Assert.isTrue(prerequisiteFamilies["field-ui-start-menu-icons"], "phase one surfaces the start menu icons leaf")
  Assert.isTrue(prerequisiteFamilies["field-ui-options-chrome"], "phase one surfaces the options chrome leaf")
  Assert.isTrue(prerequisiteFamilies["field-ui-source-facts-naming"], "phase one surfaces a source-facts leaf")
  Assert.isNil(prerequisiteFamilies["source-plan"], "field-ui has no source-plan gate")
  for _, family in ipairs(families) do
    if family.name ~= "field-ui" then
      local leafRequest = assert(
        plan:request(family.name, selectorFor(family.name)),
        "leaf request resolves: " .. family.name
      )
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      if metadata ~= nil then
        Assert.isTrue(plan:adoptResult(reference(family.name), metadata), "leaf projection adopts: " .. family.name)
      end
    end
  end
  local phase2 = assert(plan:request("field-ui"), "field-ui finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "field-ui" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the field-ui finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the field-ui root carries its finalize payload")
  Assert.equal(#finalizeJob.depends, leaves, "the finalizer depends on every field-ui leaf and nothing else")
  awaitReady(session, session:request({
    roots = { reference("field-ui") },
    jobs = { {
      family = "field-ui",
      selector = {},
      depends = finalizeJob.depends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local marker = cache:read(FieldUiAssetCache.markerPath())
  local provenance = cache:loadLua(FieldUiAssetCache.provenancePath())
  Assert.equal(provenance.schema, "g4-field-ui-provenance-v1", "field-ui provenance uses the current writer schema")
  Assert.deepEqual(
    provenance.dependencies,
    oracleBundle.dependencies,
    "dependencies"
  )
  Assert.equal(marker, oracleBundle.marker, "field-ui marker matches the current Lua compiler")
  Assert.deepEqual(
    cache:loadLua(FieldUiAssetCache.manifestPath()),
    oracleBundle.manifest,
    "the committed manifest matches the current Lua compiler"
  )
  Assert.isTrue(FieldUiAssetCache.isReady(cache, marker), "all field-ui assets pass the current cache reader")
  local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
  for path, asset in pairs(oracleBundle.assets) do
    Assert.isTrue(cache:exists(path, "file"), "field-ui reader output exists: " .. path)
    local actual = assert(cache:readData(path)):getString()
    local expectedBytes = asset
    if type(asset) == "table" then
      expectedBytes = RasterImageFormat.encode(asset.width, asset.height, asset.pixels)
    end
    Assert.equal(actual, expectedBytes, "field-ui G4IM bytes match the current Lua compiler: " .. path)
  end
  producer:shutdown()
end

function T.production_plan_registers_the_field_ui_recipe()
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local families = fieldUiFamilies()
  local byName = {}
  for _, family in ipairs(families) do
    byName[family.name] = family
  end
  local root = assert(byName["field-ui"], "ProductionPlan owns the field-ui family")
  Assert.equal(root.operation, "emit.bundle")
  Assert.equal(root.outputs.manifest.path, FieldUiAssetCache.manifestPath())
  Assert.equal(root.outputs.provenance.path, FieldUiAssetCache.provenancePath())
  Assert.equal(root.outputs.marker.path, FieldUiAssetCache.markerPath())
  Assert.equal(byName["field-ui-naming-base"].operation, "nitro.g2d.screen")
  Assert.equal(
    byName["field-ui-naming-base"].outputs.image.path,
    FieldUiAssetCache.assetDir() .. "/naming-screen-base.g4im"
  )
  Assert.equal(byName["field-ui-naming-page-lower"].operation, "raster.compose")
  Assert.equal(byName["field-ui-naming-control-upper"].operation, "nitro.g2d.animation")
  Assert.equal(byName["field-ui-naming-cursor-keyboard"].operation, "nitro.g2d.animation")
  Assert.equal(byName["field-ui-input-glyphs"].operation, "raster.compose")
  Assert.equal(byName["field-ui-start-menu-icons"].operation, "raster.pack")
  Assert.equal(byName["field-ui-options-chrome"].operation, "raster.pack")
  Assert.equal(byName["field-ui-options-labels"].operation, "hgss.message_entries")
  Assert.equal(byName["field-ui-source-facts-naming"].operation, "hgss.source_facts")

  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local phase1, prerequisites = plan:request("field-ui")
  Assert.isNil(phase1, "field-ui waits for its leaf projections before finalizing")
  Assert.equal(#prerequisites, leafCount(families), "phase one surfaces exactly the field-ui leaves")
end

return { metadata = { capabilities = {} }, tests = T }
