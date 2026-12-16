-- Byte-backed acceptance for the field-entry recipe: synthetic areawindow
-- banner and location-preview archives; the Lua recipe leaves plus the
-- emit.bundle root must publish a bundle deep-equal to FieldEntryAsset-
-- Compiler over the same bytes with current reader parity.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")

local T = {}

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-field-entry-contract",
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

local function reference(family)
  return { family = family, selector = {} }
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

local function fieldEntryFamilies()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "field-entry" or family.name:sub(1, 12) == "field-entry." then
      families[#families + 1] = family
    end
  end
  assert(#families > 1, "field-entry recipe leaves are missing")
  return families
end

local function leafCount(families)
  local count = 0
  for _, family in ipairs(families) do
    if family.name ~= "field-entry" then
      count = count + 1
    end
  end
  return count
end

function T.field_entry_recipe_publishes_the_current_reader_bundle()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldEntryCache = require("libs.assets.src.field.FieldEntryAssetCache")
  local FieldEntrySources = require("romdump.src.config.FieldEntrySources")
  local fixture = require("tests.support.FieldEntrySourceFixture").build()
  local sha1 = love.data.hash("sha1", fixture.romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local NdsRom = require("romdump.src.source.NdsRom")
  local RomSource = require("romdump.src.source.RomSource")
  local Narc = require("libs.nds.src.nitro.Narc")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local Hashing = require("romdump.src.digest.Hashing")
  local FieldEntryCompiler = require("romdump.src.digest.ui.FieldEntryAssetCompiler")
  local version = {
    id = "heartgold", sha1 = sha1, gameCode = fixture.metadata.gameCode,
    expectedSize = #fixture.romBytes, label = "Synthetic HeartGold", displayName = "Synthetic HeartGold",
  }
  local versions = {
    forGameCode = function(code) return code == version.gameCode and version or nil end,
    forSha1 = function(digest) return digest == version.sha1 and version or nil end,
  }
  local oracleRom = assert(NdsRom.open(RomSource.fromString(fixture.romBytes, "field-entry-oracle.nds"), versions))
  local fileIdByPath = {}
  for fileId, entry in pairs(oracleRom:fileMap()) do fileIdByPath[entry.sourcePath] = fileId end
  local areaFileId = assert(fileIdByPath[fixture.areaPath], "the NDS fixture maps the area-window source path")
  local previewFileId = assert(fileIdByPath[fixture.previewPath], "the NDS fixture maps the preview source path")
  Assert.equal(oracleRom:readFatFile(areaFileId), fixture.areaWindowsArchive,
    "the configured area-window path resolves to the complete synthetic archive")
  Assert.equal(oracleRom:readFatFile(previewFileId), fixture.previewsArchive,
    "the configured preview path resolves to the complete synthetic archive")

  local areaInfo = HgssArchives.resolve(FieldEntrySources.AREA_WINDOWS_ALIAS, "heartgold")
  local previewInfo = HgssArchives.resolve(FieldEntrySources.PREVIEWS_ALIAS, "heartgold")
  local archiveInfoByAlias = {
    [FieldEntrySources.AREA_WINDOWS_ALIAS] = { info = areaInfo, fileId = areaFileId, bytes = fixture.areaWindowsArchive },
    [FieldEntrySources.PREVIEWS_ALIAS] = { info = previewInfo, fileId = previewFileId, bytes = fixture.previewsArchive },
  }
  local narcByAlias = {
    [FieldEntrySources.AREA_WINDOWS_ALIAS] = assert(Narc.open(fixture.areaWindowsArchive, fixture.areaPath)),
    [FieldEntrySources.PREVIEWS_ALIAS] = assert(Narc.open(fixture.previewsArchive, fixture.previewPath)),
  }
  local oracleRomFs = {
    resolvedNarc = function(_, alias)
      local source = assert(archiveInfoByAlias[alias], "the compiler selected a configured source alias")
      return {
        symbol = source.info.symbol, alias = source.info.alias, narcId = source.info.narcId,
        fileId = source.fileId, path = source.info.path,
      }
    end,
    read = function(_, fileId)
      for _, source in pairs(archiveInfoByAlias) do
        if source.fileId == fileId then return source.bytes end
      end
      return nil
    end,
    openNarc = function(_, alias) return narcByAlias[alias] end,
    metadata = function() return { sha1 = sha1 } end,
    version = function() return "heartgold" end,
  }
  local oracleBundle = assert(FieldEntryCompiler.compile(oracleRomFs, Hashing.sha1hex, Hashing.hashLua))
  oracleRom:release()
  Assert.equal(#FieldEntrySources.uniqueBases(), 76, "the source selector closes over every distinct preview triple")
  Assert.equal(#oracleBundle.dependencies, 1 + 2 + 18 + 76 * 3,
    "the Lua oracle hashes both archives and every selected source member in compiler order")
  local outputAssetCount = 0
  for _ in pairs(oracleBundle.assets) do outputAssetCount = outputAssetCount + 1 end
  Assert.equal(outputAssetCount, 85, "the Lua oracle emits nine banners and 76 selected previews")

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = fixture.romBytes, displayName = "field-entry.nds", format = "nds",
  }, {{
    id = "field-entry-fixture", label = "Field entry fixture", displayName = "Synthetic field-entry source",
    sha1 = sha1, gameCode = fixture.metadata.gameCode, expectedSize = fixture.metadata.romSize,
  }}, "field-entry-fixture")
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "field-entry source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "field-entry source admission settles")
    love.timer.sleep(0.001)
  end

  local families = fieldEntryFamilies()
  local leaves = leafCount(families)
  local session = producer:select(profile(runtime, "d" .. string.rep("e", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request("field-entry")
  Assert.isNil(phase1, "field-entry waits for its leaf projections before finalizing")
  Assert.isTrue(prerequisites ~= nil, "phase one surfaces the leaf prerequisites")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["field-entry.banner-0"], "phase one surfaces a banner leaf")
  Assert.isTrue(prerequisiteFamilies["field-entry.banner-palette-8"], "phase one surfaces a banner palette leaf")
  Assert.isTrue(prerequisiteFamilies["field-entry.preview-75"], "phase one surfaces the last preview leaf")
  Assert.isTrue(prerequisiteFamilies["field-entry.source-facts-area"], "phase one surfaces the area source-facts leaf")
  Assert.isNil(prerequisiteFamilies["source-plan"], "field-entry has no source-plan gate")
  Assert.equal(#prerequisites, leaves, "phase one surfaces exactly the field-entry leaves")
  for _, family in ipairs(families) do
    if family.name ~= "field-entry" then
      local leafRequest = assert(plan:request(family.name), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      if metadata ~= nil then
        Assert.isTrue(plan:adoptResult(reference(family.name), metadata), "leaf projection adopts: " .. family.name)
      end
    end
  end
  local phase2 = assert(plan:request("field-entry"), "field-entry finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "field-entry" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the field-entry finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the field-entry root carries its finalize payload")
  Assert.equal(#finalizeJob.depends, leaves, "the finalizer depends on every field-entry leaf and nothing else")
  awaitReady(session, session:request({
    roots = { reference("field-entry") },
    jobs = { {
      family = "field-entry",
      selector = {},
      depends = finalizeJob.depends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local marker = cache:read(FieldEntryCache.markerPath())
  Assert.equal(marker, oracleBundle.marker, "field-entry marker matches the current Lua compiler")
  local provenance = cache:loadLua(FieldEntryCache.provenancePath())
  Assert.equal(provenance.schema, "g4-field-entry-provenance-v1",
    "field-entry provenance uses the current writer schema")
  Assert.deepEqual(provenance.dependencies, oracleBundle.dependencies,
    "field-entry provenance preserves the Lua dependency order and source hashes")
  Assert.deepEqual(cache:loadLua(FieldEntryCache.manifestPath()), oracleBundle.manifest,
    "the committed manifest matches the current Lua compiler")
  Assert.isTrue(FieldEntryCache.isReady(cache, marker),
    "all selected banners and destination previews pass the current cache reader")
  local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
  for path, expectedBytes in pairs(oracleBundle.assets) do
    Assert.isTrue(cache:exists(path, "file"), "field-entry reader output exists: " .. path)
    local actual = assert(cache:readData(path)):getString()
    Assert.equal(actual, expectedBytes, "field-entry G4IM bytes match the current Lua compiler: " .. path)
    local decoded = RasterImageFormat.read(actual)
    Assert.isTrue(decoded.width == FieldEntryCache.BANNER_WIDTH or decoded.width == FieldEntryCache.PREVIEW_WIDTH,
      "field-entry raster dimensions are a supported banner or preview width")
  end
  producer:shutdown()
end

function T.production_plan_registers_the_field_entry_recipe()
  local FieldEntryCache = require("libs.assets.src.field.FieldEntryAssetCache")
  local families = fieldEntryFamilies()
  local byName = {}
  for _, family in ipairs(families) do
    byName[family.name] = family
  end
  local root = assert(byName["field-entry"], "ProductionPlan owns the field-entry family")
  Assert.equal(root.operation, "emit.bundle")
  Assert.equal(root.outputs.manifest.path, FieldEntryCache.manifestPath())
  Assert.equal(root.outputs.provenance.path, FieldEntryCache.provenancePath())
  Assert.equal(root.outputs.marker.path, FieldEntryCache.markerPath())
  Assert.equal(byName["field-entry.banner-0"].operation, "nitro.g2d.tiles")
  Assert.equal(byName["field-entry.banner-0"].outputs.image.path, FieldEntryCache.assetDir() .. "/banner-0.g4im")
  Assert.equal(byName["field-entry.banner-palette-0"].operation, "nitro.g2d.palette")
  Assert.equal(byName["field-entry.preview-0"].operation, "nitro.g2d.screen")
  Assert.equal(byName["field-entry.preview-0"].outputs.image.path, FieldEntryCache.assetDir() .. "/preview-0.g4im")
  Assert.equal(byName["field-entry.preview-75"].outputs.image.path, FieldEntryCache.assetDir() .. "/preview-75.g4im")
  Assert.equal(byName["field-entry.source-facts-area"].operation, "hgss.source_facts")
  Assert.isNil(byName["field-entry.source-facts-previews-0"], "preview facts chunk under distinct leaf names")

  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local phase1, prerequisites = plan:request("field-entry")
  Assert.isNil(phase1, "field-entry waits for its leaf projections before finalizing")
  Assert.equal(#prerequisites, leafCount(families), "phase one surfaces exactly the field-entry leaves")
end

return { metadata = { capabilities = {} }, tests = T }
