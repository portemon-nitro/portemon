-- Native mon catalog and mon page-one production against the byte-backed fixture and oracle.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local Schema = require("libs.script.src.Schema")

local T = {}

local function profile(runtime, luaDigest, families, romSha1, versionId)
  return {
    versionId = versionId or "native-producer-contract",
    romSha1 = romSha1 or string.rep("a", 40),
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

function T.mon_catalog_plan_recipe_is_grounded_in_the_byte_backed_mon_fixture()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local MonJobFixture = require("romdump.tests.mon_job_reuse_test")
  local romBytes = MonJobFixture.tests.syntheticCatalogNdsBytes()
  local catalog, layoutOracle, iconPageZero, portraitPageZero =
    MonJobFixture.tests.compileAndPublishByteBackedCatalog(romBytes)
  Assert.equal(catalog.schema, "g4-mon-catalog-v7", "Lua oracle publishes the current catalog schema")
  Assert.equal(catalog.version.id, "heartgold")

  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "mon-catalog.nds",
      format = "nds",
    },
    {
      {
        id = "mon-catalog-fixture",
        label = "Mon catalog fixture",
        displayName = "Byte-backed mon source",
        sha1 = sha1,
        gameCode = "IPKE",
        expectedSize = #romBytes,
      },
    },
    "mon-catalog-fixture"
  )
  local deadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "byte-backed mon NDS source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "byte-backed mon NDS source admission settles")
    love.timer.sleep(0.001)
  end
  local assetContract = {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  }
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), assetContract)
  profileData.romSha1 = sha1
  local sourcePlanFamily, catalogFamily, layoutFamily, iconPageFamily, portraitPageFamily, summaryFamily
  local iconVisualFamily, portraitVisualFamily, iconPackFamily, portraitPackFamily
  for _, family in ipairs(profileData.families) do
    if family.name == "source-plan" then
      sourcePlanFamily = family
    end
    if family.name == "mon-catalog" then
      catalogFamily = family
    end
    if family.name == "mon-layout" then
      layoutFamily = family
    end
    if family.name == "mon-icon-page" then
      iconPageFamily = family
    end
    if family.name == "mon-portrait-page" then
      portraitPageFamily = family
    end
    if family.name == "mon-summary" then
      summaryFamily = family
    end
    if family.name == "mon-icon-visual" then
      iconVisualFamily = family
    end
    if family.name == "mon-portrait-visual" then
      portraitVisualFamily = family
    end
    if family.name == "mon-icon-page.pack" then
      iconPackFamily = family
    end
    if family.name == "mon-portrait-page.pack" then
      portraitPackFamily = family
    end
  end
  Assert.isTrue(
    catalogFamily ~= nil,
    "ProductionPlan owns the current MonCache catalog recipe for a byte-backed source"
  )
  Assert.isTrue(layoutFamily ~= nil, "ProductionPlan owns the current MonLayout recipe for a byte-backed source")
  Assert.isTrue(iconPageFamily ~= nil, "ProductionPlan owns the current icon page recipe for a byte-backed source")
  Assert.isTrue(
    portraitPageFamily ~= nil,
    "ProductionPlan owns the current portrait page recipe for a byte-backed source"
  )
  Assert.isTrue(
    summaryFamily ~= nil,
    "ProductionPlan owns the current MonCache summary recipe for a byte-backed source"
  )
  Assert.isTrue(
    iconVisualFamily ~= nil and portraitVisualFamily ~= nil and iconPackFamily ~= nil and portraitPackFamily ~= nil,
    "ProductionPlan owns the mon visual and pack leaves for a byte-backed source"
  )
  Assert.equal(iconPageFamily.operation, "emit.bundle", "icon page root is the Lua marker finalizer")
  Assert.equal(portraitPageFamily.operation, "emit.bundle", "portrait page root is the Lua marker finalizer")
  Assert.equal(summaryFamily.operation, "emit.bundle", "mon summary root is the Lua bundle finalizer")
  Assert.isTrue(sourcePlanFamily ~= nil, "ProductionPlan owns the source-plan prerequisite for a byte-backed summary")
  Assert.equal(catalogFamily.operation, "hgss.mon_catalog")
  Assert.equal(catalogFamily.sources.personal.path, "a/0/0/2")
  Assert.equal(catalogFamily.outputs.catalog.path, "data/generated/mon/catalog.lua")
  Assert.equal(layoutFamily.operation, "hgss.mon_layout")
  local MonSources = require("romdump.src.config.MonSources")
  Assert.deepEqual(
    layoutFamily.parameters.sourceConfig.spinda.spotRows,
    MonSources.SPINDA_SPOT_ROWS,
    "MonLayout retains the complete Mons-owned Spinda personalization shape"
  )
  for _, spotGroup in ipairs(layoutFamily.parameters.sourceConfig.spinda.spotRows) do
    Assert.isTrue(#spotGroup > 0, "Spinda spot groups retain their rows")
    for _, spotRow in ipairs(spotGroup) do
      Assert.equal(#spotRow, 3, "Spinda spot rows retain their three source coordinates")
      for _, coordinate in ipairs(spotRow) do
        Assert.isTrue(type(coordinate) == "number", "Spinda spot coordinates are numeric")
      end
    end
  end
  profileData.families = {
    sourcePlanFamily,
    catalogFamily,
    layoutFamily,
    iconPageFamily,
    portraitPageFamily,
    summaryFamily,
    iconVisualFamily,
    portraitVisualFamily,
    iconPackFamily,
    portraitPackFamily,
  }
  local session = producer:select(profileData, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local catalogRequest = assert(ProductionPlan.create("heartgold"):reference("mon-catalog"))
  awaitReady(
    session,
    session:request({
      roots = { catalogRequest },
      jobs = { requestJob("mon-catalog") },
    }, "required")
  )
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local MonCache = require("libs.assets.src.MonCache")
  local MonCacheWriter = require("romdump.src.digest.mons.MonCacheWriter")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emittedCatalog =
    assert(cache:loadLua(MonCache.catalogPath()), "native mon-catalog operation publishes catalog bytes")
  Assert.deepEqual(emittedCatalog, catalog, "byte-backed native assembly matches the Lua MonCatalogCompiler oracle")
  local expectedMarker = MonCacheWriter.catalogMarker(sha1, catalog)
  local actualMarker = cache:read(MonCache.catalogMarkerPath())
  Assert.equal(
    actualMarker,
    expectedMarker,
    "native marker must match MonCacheWriter: expected "
      .. tostring(expectedMarker)
      .. ", got "
      .. tostring(actualMarker)
  )
  Assert.isTrue(
    MonCache.isCatalogReady(cache, expectedMarker),
    "the current MonCache reader accepts the native catalog and marker"
  )
  local plan = ProductionPlan.create("heartgold")
  local layoutRequest = assert(plan:request("mon-layout"))
  awaitReady(session, session:request(layoutRequest, "required"), 120)
  local layoutMetadata = assert(
    session:lookup(plan:reference("mon-layout")).metadata,
    "native mon-layout result provides the compact ProductionPlan projection"
  )
  local layoutCache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.isTrue(plan:adopt("mon-layout", layoutMetadata), "ProductionPlan adopts native page membership")
  Assert.isTrue(
    #layoutMetadata.iconPageIds > 0 and #layoutMetadata.portraitPageIds > 0,
    "native layout exposes both page inventories"
  )
  local iconBytes, iconReadError = layoutCache:read(MonCache.iconManifestPath())
  Assert.isTrue(iconBytes ~= nil, "native icon manifest bytes are published: " .. tostring(iconReadError))
  local iconManifest, iconParseError = layoutCache:loadLua(MonCache.iconManifestPath())
  Assert.isTrue(iconManifest ~= nil, "native icon manifest parses: " .. tostring(iconParseError))
  Assert.deepEqual(iconManifest, layoutOracle.icons, "native icon manifest matches MonPresentationCompiler.plan")
  local portraitManifest, portraitParseError = layoutCache:loadLua(MonCache.portraitManifestPath())
  Assert.isTrue(portraitManifest ~= nil, "native portrait manifest parses: " .. tostring(portraitParseError))
  Assert.deepEqual(
    portraitManifest,
    layoutOracle.portraits,
    "native portrait manifest matches MonPresentationCompiler.plan"
  )
  Assert.equal(
    layoutCache:read(MonCache.layoutMarkerPath()),
    MonCacheWriter.layoutMarker(sha1, layoutOracle.icons, layoutOracle.portraits),
    "native layout marker matches MonCacheWriter"
  )
  Assert.isTrue(
    MonCache.isLayoutReady(layoutCache, MonCacheWriter.layoutMarker(sha1, layoutOracle.icons, layoutOracle.portraits)),
    "the current MonCache reader accepts native layout manifests"
  )
  Assert.isTrue(
    MonCacheWriter.isLayoutSourceReady(
      layoutCache,
      sha1,
      MonCacheWriter.layoutMarker(sha1, layoutOracle.icons, layoutOracle.portraits)
    ),
    "the current private page-plan reader accepts native layout source records"
  )
  local iconPackRequest = assert(plan:request("mon-icon-page.pack", { pageId = 0 }))
  awaitReady(session, session:request(iconPackRequest, "required"), 120)
  local iconPackMetadata = assert(
    session:lookup(plan:reference("mon-icon-page.pack", { pageId = 0 })).metadata,
    "native icon pack result provides its projection"
  )
  Assert.isTrue(
    plan:adoptResult(plan:reference("mon-icon-page.pack", { pageId = 0 }), iconPackMetadata),
    "ProductionPlan adopts the icon pack result"
  )
  local iconPageRequest = assert(plan:request("mon-icon-page", { pageId = 0 }))
  awaitReady(session, session:request(iconPageRequest, "required"), 120)
  local pageCache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local expectedPageMarker = MonCacheWriter.pageMarker(sha1, "icons", 0, layoutOracle.icons)
  Assert.equal(
    pageCache:read(MonCache.iconPageMarkerPath(0)),
    expectedPageMarker,
    "native page zero marker matches MonCacheWriter"
  )
  Assert.isTrue(
    MonCache.isPageReady(pageCache, "icons", 0, expectedPageMarker),
    "the current MonCache reader accepts native icon page zero"
  )
  local pageRaster = RasterImageFormat.read(assert(pageCache:readData(MonCache.iconPagePath(0))))
  Assert.equal(pageRaster.width, iconPageZero.width, "native icon page width matches compilePage")
  Assert.equal(pageRaster.height, iconPageZero.height, "native icon page height matches compilePage")
  local actualPixels = type(pageRaster.indexData) == "string" and pageRaster.indexData
    or pageRaster.indexData:toString()
  local firstPixelDifference
  for byteIndex = 1, #iconPageZero.pixels do
    if actualPixels:byte(byteIndex) ~= iconPageZero.pixels:byte(byteIndex) then
      firstPixelDifference = byteIndex
      break
    end
  end
  Assert.equal(
    actualPixels,
    iconPageZero.pixels,
    "native icon page pixels match compilePage; first differing byte "
      .. tostring(firstPixelDifference)
      .. " has native "
      .. tostring(firstPixelDifference and actualPixels:byte(firstPixelDifference))
      .. " vs Lua "
      .. tostring(firstPixelDifference and iconPageZero.pixels:byte(firstPixelDifference))
  )
  local portraitPackRequest = assert(plan:request("mon-portrait-page.pack", { pageId = 0 }))
  awaitReady(session, session:request(portraitPackRequest, "required"), 120)
  local portraitPackMetadata = assert(
    session:lookup(plan:reference("mon-portrait-page.pack", { pageId = 0 })).metadata,
    "native portrait pack result provides its projection"
  )
  Assert.isTrue(
    plan:adoptResult(plan:reference("mon-portrait-page.pack", { pageId = 0 }), portraitPackMetadata),
    "ProductionPlan adopts the portrait pack result"
  )
  local portraitRequest = assert(plan:request("mon-portrait-page", { pageId = 0 }))
  awaitReady(session, session:request(portraitRequest, "required"), 120)
  local portraitCache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local expectedPortraitMarker = MonCacheWriter.pageMarker(sha1, "portraits", 0, layoutOracle.portraits)
  Assert.equal(
    portraitCache:read(MonCache.portraitPageMarkerPath(0)),
    expectedPortraitMarker,
    "native portrait page zero marker matches MonCacheWriter"
  )
  Assert.isTrue(
    MonCache.isPageReady(portraitCache, "portraits", 0, expectedPortraitMarker),
    "the current MonCache reader accepts portrait page zero and its sidecars"
  )
  local portraitRaster = RasterImageFormat.read(assert(portraitCache:readData(MonCache.portraitPagePath(0))))
  Assert.equal(portraitRaster.width, portraitPageZero.width, "native portrait page width matches compilePage")
  Assert.equal(portraitRaster.height, portraitPageZero.height, "native portrait page height matches compilePage")
  local actualPortraitPixels = type(portraitRaster.indexData) == "string" and portraitRaster.indexData
    or portraitRaster.indexData:toString()
  Assert.equal(actualPortraitPixels, portraitPageZero.pixels, "native portrait page pixels match compilePage")
  Assert.equal(
    portraitCache:read(MonCache.portraitIndexPagePath(0)),
    portraitPageZero.indicesR8,
    "native portrait index plane matches compilePage"
  )
  Assert.equal(
    portraitCache:read(MonCache.portraitPalettePagePath(0)),
    portraitPageZero.basePalettesRgb555,
    "native portrait palette banks match compilePage"
  )
  awaitReady(session, session:request(assert(plan:request("source-plan", {})), "required"), 120)
  local function driveMonPage(kind, pageId)
    local packRef = plan:reference(kind .. ".pack", { pageId = pageId })
    if plan:adoptedResult(packRef) == nil then
      awaitReady(session, session:request(assert(plan:request(kind .. ".pack", { pageId = pageId })), "required"), 120)
      Assert.isTrue(
        plan:adoptResult(packRef, assert(session:lookup(packRef).metadata, "pack result provides its projection")),
        "ProductionPlan adopts the pack result for " .. kind .. " page " .. pageId
      )
    end
    awaitReady(session, session:request(assert(plan:request(kind, { pageId = pageId })), "required"), 120)
  end
  for _, pageId in ipairs(layoutOracle.icons.pageIds) do
    driveMonPage("mon-icon-page", pageId)
  end
  for _, pageId in ipairs(layoutOracle.portraits.pageIds) do
    driveMonPage("mon-portrait-page", pageId)
  end
  local catalogMetadata = assert(
    session:lookup(plan:reference("mon-catalog")).metadata,
    "native mon-catalog result provides the digest projection"
  )
  Assert.isTrue(
    plan:adoptResult(plan:reference("mon-catalog"), catalogMetadata),
    "ProductionPlan adopts the catalog digest for the summary finalize"
  )
  local summaryRequest = assert(plan:request("mon-summary"))
  awaitReady(session, session:request(summaryRequest, "required"), 120)
  local summaryCache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local Hashing = require("romdump.src.digest.Hashing")
  local MonSources = require("romdump.src.config.MonSources")
  local iconMarkers, portraitMarkers = {}, {}
  for _, pageId in ipairs(layoutOracle.icons.pageIds) do
    iconMarkers[#iconMarkers + 1] = MonCacheWriter.pageMarker(sha1, "icons", pageId, layoutOracle.icons)
  end
  for _, pageId in ipairs(layoutOracle.portraits.pageIds) do
    portraitMarkers[#portraitMarkers + 1] = MonCacheWriter.pageMarker(sha1, "portraits", pageId, layoutOracle.portraits)
  end
  local expectedIndex =
    MonCacheWriter.buildIndex(catalog.version, Hashing.hashLua(catalog), iconMarkers, portraitMarkers)
  local actualIndex, indexParseError = summaryCache:loadLua(MonCache.indexPath())
  Assert.isTrue(actualIndex ~= nil, "native summary index parses: " .. tostring(indexParseError))
  Assert.deepEqual(actualIndex, expectedIndex, "native MonCache index matches MonCacheWriter")
  local expectedSummaryMarker = MonCacheWriter.summaryMarker(expectedIndex)
  Assert.equal(
    summaryCache:read(MonCache.markerPath()),
    expectedSummaryMarker,
    "native MonCache summary marker matches MonCacheWriter"
  )
  Assert.deepEqual(summaryCache:loadLua(MonCache.provenancePath()), {
    schema = "g4-mon-provenance-v1",
    source = MonSources.provenance,
    rom = { version = catalog.version.id, sha1 = sha1 },
  }, "native MonCache provenance matches the current owner")
  Assert.isTrue(
    MonCache.isReady(summaryCache, expectedSummaryMarker),
    "the current MonCache reader accepts the completed summary"
  )
  producer:shutdown()
end

-- Mon page 1 (icon + portrait) beyond the green page-0 path: the same closed
-- page operations parameterized by pageId must stage the second bounded page
-- byte-identical to the Lua page oracle, with writer markers and reader
-- readiness, and the complete sweep must carry page-1 membership.
function T.mon_page_one_production_matches_oracle_and_reads_ready()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local MonJobFixture = require("romdump.tests.mon_job_reuse_test")
  local romBytes = MonJobFixture.tests.syntheticCatalogNdsBytes()
  local catalog, layoutOracle, _, _, iconPageOne, portraitPageOne =
    MonJobFixture.tests.compileAndPublishByteBackedCatalog(romBytes)
  Assert.equal(catalog.version.id, "heartgold")

  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "mon-page-one.nds",
      format = "nds",
    },
    {
      {
        id = "mon-page-one-fixture",
        label = "Mon page-one fixture",
        displayName = "Byte-backed mon page-one source",
        sha1 = sha1,
        gameCode = "IPKE",
        expectedSize = #romBytes,
      },
    },
    "mon-page-one-fixture"
  )
  local deadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "byte-backed mon page-one source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "byte-backed mon page-one source admission settles")
    love.timer.sleep(0.001)
  end
  local assetContract = {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  }
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("f", 64), assetContract)
  profileData.romSha1 = sha1
  local sourcePlanFamily, catalogFamily, layoutFamily, iconPageFamily, portraitPageFamily
  local iconVisualFamily, portraitVisualFamily, iconPackFamily, portraitPackFamily
  for _, family in ipairs(profileData.families) do
    if family.name == "source-plan" then
      sourcePlanFamily = family
    end
    if family.name == "mon-catalog" then
      catalogFamily = family
    end
    if family.name == "mon-layout" then
      layoutFamily = family
    end
    if family.name == "mon-icon-page" then
      iconPageFamily = family
    end
    if family.name == "mon-portrait-page" then
      portraitPageFamily = family
    end
    if family.name == "mon-icon-visual" then
      iconVisualFamily = family
    end
    if family.name == "mon-portrait-visual" then
      portraitVisualFamily = family
    end
    if family.name == "mon-icon-page.pack" then
      iconPackFamily = family
    end
    if family.name == "mon-portrait-page.pack" then
      portraitPackFamily = family
    end
  end
  Assert.isTrue(iconPageFamily ~= nil, "ProductionPlan owns the icon page recipe for page one")
  Assert.isTrue(portraitPageFamily ~= nil, "ProductionPlan owns the portrait page recipe for page one")
  profileData.families = {
    sourcePlanFamily,
    catalogFamily,
    layoutFamily,
    iconPageFamily,
    portraitPageFamily,
    iconVisualFamily,
    portraitVisualFamily,
    iconPackFamily,
    portraitPackFamily,
  }
  local session = producer:select(profileData, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  local catalogRequest = assert(plan:request("mon-catalog"))
  awaitReady(
    session,
    session:request({
      roots = { plan:reference("mon-catalog") },
      jobs = { requestJob("mon-catalog") },
    }, "required")
  )
  Assert.deepEqual(catalogRequest.jobs[1], {
    family = "mon-catalog",
    selector = {},
    depends = {},
  })
  local layoutRequest = assert(plan:request("mon-layout"))
  awaitReady(session, session:request(layoutRequest, "required"), 120)
  local layoutMetadata = assert(
    session:lookup(plan:reference("mon-layout")).metadata,
    "native mon-layout result provides the page-one membership"
  )
  Assert.isTrue(plan:adopt("mon-layout", layoutMetadata), "ProductionPlan adopts native page membership")
  Assert.isTrue(
    #layoutMetadata.iconPageIds > 1 and #layoutMetadata.portraitPageIds > 1,
    "native layout exposes more than the green page zero"
  )
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local MonCache = require("libs.assets.src.MonCache")
  local MonCacheWriter = require("romdump.src.digest.mons.MonCacheWriter")

  local iconPackRequest = assert(plan:request("mon-icon-page.pack", { pageId = 1 }))
  awaitReady(session, session:request(iconPackRequest, "required"), 120)
  Assert.isTrue(
    plan:adoptResult(
      plan:reference("mon-icon-page.pack", { pageId = 1 }),
      assert(
        session:lookup(plan:reference("mon-icon-page.pack", { pageId = 1 })).metadata,
        "native icon pack-one result provides its projection"
      )
    ),
    "ProductionPlan adopts the icon pack-one result"
  )
  local iconPageRequest = assert(plan:request("mon-icon-page", { pageId = 1 }))
  local iconJobs = {}
  for _, job in ipairs(iconPageRequest.jobs) do
    iconJobs[job.family] = job
  end
  Assert.deepEqual(
    iconJobs["mon-catalog"].depends,
    {},
    "page-one request expands through catalog and adopted mon-layout"
  )
  Assert.deepEqual(
    iconJobs["mon-layout"].depends,
    { plan:reference("mon-catalog") },
    "page-one layout depends on the catalog"
  )
  Assert.isTrue(
    iconJobs["mon-icon-page.pack"] ~= nil
      and iconJobs["mon-icon-visual"] ~= nil
      and iconJobs["mon-icon-page"].finalize ~= nil,
    "page-one request expands through visual leaf, pack, and marker root"
  )
  awaitReady(session, session:request(iconPageRequest, "required"), 120)
  local pageCache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local expectedPageMarker = MonCacheWriter.pageMarker(sha1, "icons", 1, layoutOracle.icons)
  Assert.equal(
    pageCache:read(MonCache.iconPageMarkerPath(1)),
    expectedPageMarker,
    "native icon page-one marker matches MonCacheWriter"
  )
  Assert.isTrue(
    MonCache.isPageReady(pageCache, "icons", 1, expectedPageMarker),
    "the current MonCache reader accepts native icon page one"
  )
  local pageRaster = RasterImageFormat.read(assert(pageCache:readData(MonCache.iconPagePath(1))))
  Assert.equal(pageRaster.width, iconPageOne.width, "native icon page-one width matches compilePage")
  Assert.equal(pageRaster.height, iconPageOne.height, "native icon page-one height matches compilePage")
  local actualPixels = type(pageRaster.indexData) == "string" and pageRaster.indexData
    or pageRaster.indexData:toString()
  Assert.equal(actualPixels, iconPageOne.pixels, "native icon page-one pixels match compilePage")

  local portraitPackRequest = assert(plan:request("mon-portrait-page.pack", { pageId = 1 }))
  awaitReady(session, session:request(portraitPackRequest, "required"), 120)
  Assert.isTrue(
    plan:adoptResult(
      plan:reference("mon-portrait-page.pack", { pageId = 1 }),
      assert(
        session:lookup(plan:reference("mon-portrait-page.pack", { pageId = 1 })).metadata,
        "native portrait pack-one result provides its projection"
      )
    ),
    "ProductionPlan adopts the portrait pack-one result"
  )
  local portraitRequest = assert(plan:request("mon-portrait-page", { pageId = 1 }))
  awaitReady(session, session:request(portraitRequest, "required"), 120)
  local portraitCache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local expectedPortraitMarker = MonCacheWriter.pageMarker(sha1, "portraits", 1, layoutOracle.portraits)
  Assert.equal(
    portraitCache:read(MonCache.portraitPageMarkerPath(1)),
    expectedPortraitMarker,
    "native portrait page-one marker matches MonCacheWriter"
  )
  Assert.isTrue(
    MonCache.isPageReady(portraitCache, "portraits", 1, expectedPortraitMarker),
    "the current MonCache reader accepts portrait page one and its sidecars"
  )
  local portraitRaster = RasterImageFormat.read(assert(portraitCache:readData(MonCache.portraitPagePath(1))))
  Assert.equal(portraitRaster.width, portraitPageOne.width, "native portrait page-one width matches compilePage")
  Assert.equal(portraitRaster.height, portraitPageOne.height, "native portrait page-one height matches compilePage")
  local actualPortraitPixels = type(portraitRaster.indexData) == "string" and portraitRaster.indexData
    or portraitRaster.indexData:toString()
  Assert.equal(actualPortraitPixels, portraitPageOne.pixels, "native portrait page-one pixels match compilePage")
  Assert.equal(
    portraitCache:read(MonCache.portraitIndexPagePath(1)),
    portraitPageOne.indicesR8,
    "native portrait page-one index plane matches compilePage"
  )
  Assert.equal(
    portraitCache:read(MonCache.portraitPalettePagePath(1)),
    portraitPageOne.basePalettesRgb555,
    "native portrait page-one palette banks match compilePage"
  )

  local summaryPending, summaryPrerequisites = plan:request("mon-summary")
  Assert.isNil(summaryPending, "summary waits for the adopted catalog digest")
  local summaryPages = {}
  for _, prerequisite in ipairs(summaryPrerequisites) do
    if prerequisite.family == "mon-icon-page" or prerequisite.family == "mon-portrait-page" then
      summaryPages[prerequisite.family .. ":" .. prerequisite.selector.pageId] = true
    end
  end
  Assert.isTrue(summaryPages["mon-icon-page:1"], "summary closure includes icon page one")
  Assert.isTrue(summaryPages["mon-portrait-page:1"], "summary closure includes portrait page one")
  local catalogMetadata = assert(
    session:lookup(plan:reference("mon-catalog")).metadata,
    "native mon-catalog result provides the digest projection"
  )
  Assert.isTrue(
    plan:adoptResult(plan:reference("mon-catalog"), catalogMetadata),
    "ProductionPlan adopts the catalog digest for the summary finalize"
  )
  local summaryRequest = assert(plan:request("mon-summary"))
  local summaryJobFamilies = {}
  for _, job in ipairs(summaryRequest.jobs) do
    summaryJobFamilies[job.family] = job
  end
  Assert.isTrue(summaryJobFamilies["mon-summary"].finalize ~= nil, "summary root carries its bundle finalize")
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
