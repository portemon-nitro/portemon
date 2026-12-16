-- Byte-backed acceptance for the summary split: native leaves plus the
-- emit.bundle root must publish a bundle deep-equal to
-- SummaryAssetCompiler over the synthetic summary ROM, through the
-- current SummaryCache reader.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")

local T = {}

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-summary-contract",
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

local function reference(family, selector)
  return { family = family, selector = selector or {} }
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
    Assert.isTrue(ticket:status().state ~= "failed", "summary source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "summary source admission settles")
    love.timer.sleep(0.001)
  end
end

local function summaryFamilies()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if
      family.name == "mon-catalog"
      or family.name == "mon-layout"
      or family.name == "mon-portrait-visual"
      or family.name == "summary"
      or family.name:sub(1, 8) == "summary."
    then
      families[#families + 1] = family
    end
  end
  assert(
    #families > 4,
    "summary recipe leaves are missing: only " .. tostring(#families) .. " summary/mon families registered"
  )
  return families
end

local function leafCount(families)
  local count = 0
  for _, family in ipairs(families) do
    if family.name:sub(1, 8) == "summary." then
      count = count + 1
    end
  end
  return count
end

local function openOracleRomFs(romBytes, sha1)
  local RomSource = require("romdump.src.source.RomSource")
  local GameVersion = require("romdump.src.source.GameVersion")
  local RomFs = require("romdump.src.source.RomFs")
  local source = RomSource.fromString(romBytes, "synthetic-summary-oracle")
  local version = { id = "heartgold", sha1 = sha1, gameCode = "IPKE", expectedSize = #romBytes }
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
  return assert(result, "synthetic NDS should open as its injected test identity")
end

local function syntheticRom()
  local romBytes = require("tests.support.SummarySourceFixture").build()
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local MonJobFixture = require("romdump.tests.mon_job_reuse_test")
  local catalog, layout = MonJobFixture.tests.compileAndPublishByteBackedCatalog(romBytes)
  local SummaryAssetCompiler = require("romdump.src.digest.ui.SummaryAssetCompiler")
  local romFs = openOracleRomFs(romBytes, sha1)
  local bundle, err = SummaryAssetCompiler.compile(romFs, catalog, layout.portraits)
  romFs:close()
  assert(bundle ~= nil, "summary oracle compiles over the fixture: " .. tostring(err and err.message or err))
  return romBytes, sha1, bundle
end

local function openSession(romBytes, sha1, families)
  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "summary.nds",
    format = "nds",
  }, {
    {
      id = "summary-fixture",
      label = "Summary fixture",
      displayName = "Synthetic summary source",
      sha1 = sha1,
      gameCode = "IPKE",
      expectedSize = #romBytes,
    },
  }, "summary-fixture")
  awaitSource(sourceTicket)
  local session =
    producer:select(profile(runtime, "d" .. string.rep("e", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  return producer, session
end

function T.summary_recipe_publishes_the_current_reader_bundle()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local SummaryCache = require("libs.assets.src.SummaryCache")
  local romBytes, sha1, oracleBundle = syntheticRom()
  local families = summaryFamilies()
  local leaves = leafCount(families)
  local producer, session = openSession(romBytes, sha1, families)

  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1

  -- Baseline prerequisites first: mon-catalog and mon-layout facts.
  local catalogRequest = assert(plan:request("mon-catalog"), "mon-catalog request resolves")
  awaitReady(session, session:request(catalogRequest, "required"))
  local catalogMetadata = assert(
    session:lookup(reference("mon-catalog")).metadata,
    "native mon-catalog result is committed"
  )
  Assert.isTrue(plan:adoptResult(reference("mon-catalog"), catalogMetadata), "catalog projection adopts")
  local layoutRequest = assert(plan:request("mon-layout"), "mon-layout request resolves")
  awaitReady(session, session:request(layoutRequest, "required"))
  local layoutMetadata = assert(
    session:lookup(reference("mon-layout")).metadata,
    "native mon-layout result is committed"
  )
  Assert.isTrue(plan:adopt("mon-layout", layoutMetadata), "mon-layout inventory adopts")

  local phase1, prerequisites = plan:request("summary")
  Assert.isNil(phase1, "summary waits for its leaf projections before finalizing")
  Assert.isTrue(prerequisites ~= nil, "phase one surfaces the leaf prerequisites")
  Assert.equal(#prerequisites, leaves, "phase one surfaces exactly the summary leaves")
  for _, prerequisite in ipairs(prerequisites) do
    Assert.isTrue(
      prerequisite.family:sub(1, 8) == "summary.",
      "phase one prerequisite is a summary leaf: " .. prerequisite.family
    )
    Assert.isTrue(prerequisite.family ~= "source-plan", "summary has no source-plan gate")
  end

  for _, family in ipairs(families) do
    if family.name:sub(1, 8) == "summary." then
      local leafRequest = assert(plan:request(family.name, {}), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      if metadata ~= nil then
        Assert.isTrue(plan:adoptResult(reference(family.name), metadata), "leaf projection adopts: " .. family.name)
      end
    end
  end

  local phase2 = assert(plan:request("summary"), "summary finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "summary" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the summary finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the summary root carries its finalize payload")
  awaitReady(session, session:request({
    roots = { reference("summary") },
    jobs = { {
      family = "summary",
      selector = {},
      depends = finalizeJob.depends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local marker = cache:read(SummaryCache.markerPath())
  Assert.equal(marker, oracleBundle.marker, "summary marker matches the current Lua compiler")
  Assert.deepEqual(
    assert(cache:loadLua(SummaryCache.manifestPath())),
    oracleBundle.manifest,
    "summary manifest matches the current Lua compiler"
  )
  Assert.deepEqual(
    assert(cache:loadLua(SummaryCache.provenancePath())),
    oracleBundle.dependencies,
    "summary provenance matches the current Lua compiler"
  )
  Assert.isTrue(SummaryCache.isReady(cache, marker), "the current summary cache reader accepts the bundle")
  for _, path in ipairs(SummaryCache.referencedPaths(oracleBundle.manifest)) do
    Assert.equal(cache:read(path), oracleBundle.assets[path], "summary image matches the oracle: " .. path)
  end
  producer:shutdown()
end

function T.summary_phase_one_surfaces_only_its_leaves()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local families = summaryFamilies()
  local leaves = leafCount(families)
  local plan = ProductionPlan.create("heartgold")

  local pending, prerequisites = plan:request("summary")
  Assert.isNil(pending, "summary waits for the adopted mon-layout inventory")
  Assert.deepEqual(prerequisites, { plan:reference("mon-layout") }, "summary first waits on mon-layout")

  plan:adopt("mon-layout", {
    iconPageIds = { 0 },
    portraitPageIds = { 0 },
    iconPageMarkers = { "x:y:z" },
    portraitPageMarkers = { "x:y:z" },
    iconPageCombos = { { { naix = 0, palette = 0 } } },
    portraitPageCombos = { { { archiveId = 0, characterMemberId = 0, paletteMemberId = 0 } } },
  })
  local phase1, leafPrerequisites = plan:request("summary")
  Assert.isNil(phase1, "summary waits for its leaf projections before finalizing")
  Assert.isTrue(leafPrerequisites ~= nil, "phase one surfaces the leaf prerequisites")
  Assert.equal(#leafPrerequisites, leaves, "phase one surfaces exactly the summary leaves")
  for _, prerequisite in ipairs(leafPrerequisites) do
    Assert.isTrue(
      prerequisite.family:sub(1, 8) == "summary.",
      "phase one prerequisite is a summary leaf: " .. prerequisite.family
    )
  end
end

return { metadata = { capabilities = {} }, tests = T }
