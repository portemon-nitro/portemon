-- Byte-backed acceptance for the easy-chat split: the native data
-- root and the presentation leaves plus emit.bundle root must publish
-- bundles deep-equal to EasyChatCompiler over the synthetic easy-chat
-- ROM, through the current EasyChatCache readers, with the data root
-- never attesting presentation readiness.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")

local T = {}

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-easy-chat-contract",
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
    Assert.isTrue(ticket:status().state ~= "failed", "easy-chat source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "easy-chat source admission settles")
    love.timer.sleep(0.001)
  end
end

local function isLeaf(name)
  return name:sub(1, 10) == "easy-chat." and name ~= "easy-chat-data"
end

local function easyChatFamilies()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "mon-catalog" or family.name == "easy-chat-data" or family.name == "easy-chat" or isLeaf(family.name) then
      families[#families + 1] = family
    end
  end
  local leaves = 0
  for _, family in ipairs(families) do
    if isLeaf(family.name) then
      leaves = leaves + 1
    end
  end
  assert(leaves > 4, "easy-chat recipe leaves are missing: only " .. tostring(#families) .. " families registered")
  return families, leaves
end

local function leafCount(families)
  local count = 0
  for _, family in ipairs(families) do
    if isLeaf(family.name) then
      count = count + 1
    end
  end
  return count
end

local function openOracleRomFs(romBytes, sha1)
  local RomSource = require("romdump.src.source.RomSource")
  local GameVersion = require("romdump.src.source.GameVersion")
  local RomFs = require("romdump.src.source.RomFs")
  local source = RomSource.fromString(romBytes, "synthetic-easy-chat-oracle")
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

local function speciesStub(catalog)
  local byNative = {}
  for key, record in pairs(catalog.species) do
    if type(record) == "table" and type(record.nativeId) == "number" then
      byNative[record.nativeId] = key
    end
  end
  return {
    speciesKeyByNativeId = function(_, nativeId)
      return byNative[nativeId]
    end,
  }
end

local function syntheticRom()
  local romBytes = require("tests.support.EasyChatSourceFixture").build()
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local MonJobFixture = require("romdump.tests.mon_job_reuse_test")
  local catalog = MonJobFixture.tests.compileAndPublishByteBackedCatalog(romBytes)
  local EasyChatCompiler = require("romdump.src.digest.ui.EasyChatCompiler")
  local romFs = openOracleRomFs(romBytes, sha1)
  local data, dataErr = EasyChatCompiler.compileData(romFs, "heartgold", speciesStub(catalog))
  assert(data ~= nil, "easy-chat data oracle compiles over the fixture: " .. tostring(dataErr))
  local bundle, bundleErr = EasyChatCompiler.compilePresentation(romFs, "heartgold", data)
  romFs:close()
  assert(bundle ~= nil, "easy-chat presentation oracle compiles over the fixture: " .. tostring(bundleErr))
  return romBytes, sha1, data, bundle
end

local function fakeSourcePlan()
  local generation = string.rep("a", 40)
  return {
    mapIds = {},
    cells = {},
    mapCells = {},
    messageBankIds = {},
    scriptMemberIds = {},
    scriptGenerationKey = generation,
    scriptMarker = "script-cache-v8:" .. string.rep("b", 40) .. ":" .. generation,
    audioBankIds = { 700, 701, 702 },
    audioSequences = {
      { sequenceId = 11, symbol = "SEQ_SE_DP_SELECT", bankId = 700 },
      { sequenceId = 12, symbol = "SEQ_SE_DP_BUTTON9", bankId = 701 },
      { sequenceId = 13, symbol = "SEQ_SE_DP_CUSTOM06", bankId = 702 },
    },
    excludedMaps = {},
  }
end

local function openSession(romBytes, sha1, families)
  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "easy-chat.nds",
    format = "nds",
  }, {
    {
      id = "easy-chat-fixture",
      label = "Easy chat fixture",
      displayName = "Synthetic easy-chat source",
      sha1 = sha1,
      gameCode = "IPKE",
      expectedSize = #romBytes,
    },
  }, "easy-chat-fixture")
  awaitSource(sourceTicket)
  local session =
    producer:select(profile(runtime, "d" .. string.rep("e", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  return producer, session
end

local function storeCache(session)
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  return CacheFs.fromStore(ResidentCache.fromNative(session:store()))
end

function T.easy_chat_roots_publish_the_current_reader_bundles()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local EasyChatCache = require("libs.assets.src.EasyChatCache")
  local romBytes, sha1, oracleData, oracleBundle = syntheticRom()
  local families, leaves = easyChatFamilies(), leafCount(easyChatFamilies())
  local producer, session = openSession(romBytes, sha1, families)

  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  plan:adopt("source-plan", fakeSourcePlan())

  -- Baseline prerequisite: the native mon catalog fact.
  local catalogRequest = assert(plan:request("mon-catalog"), "mon-catalog request resolves")
  awaitReady(session, session:request(catalogRequest, "required"))
  local catalogMetadata = assert(
    session:lookup(reference("mon-catalog")).metadata,
    "native mon-catalog result is committed"
  )
  Assert.isTrue(plan:adoptResult(reference("mon-catalog"), catalogMetadata), "catalog projection adopts")

  -- Data root: plain native job over the mon-catalog edge only.
  local dataRequest = assert(plan:request("easy-chat-data"), "easy-chat-data request resolves")
  local dataJob
  for _, job in ipairs(dataRequest.jobs) do
    if job.family == "easy-chat-data" then
      dataJob = job
    end
  end
  dataJob = assert(dataJob, "easy-chat-data carries its native job")
  Assert.equal(#dataJob.depends, 1, "easy-chat-data depends on the mon catalog only")
  Assert.equal(dataJob.depends[1].family, "mon-catalog", "easy-chat-data depends on mon-catalog")
  awaitReady(session, session:request(dataRequest, "required"))

  local cache = storeCache(session)
  local expectedRecord = {}
  for key, value in pairs(oracleData) do
    if key ~= "marker" and key ~= "provenance" and key ~= "dependencyHash" then
      expectedRecord[key] = value
    end
  end
  Assert.deepEqual(
    assert(cache:loadLua(EasyChatCache.catalogPath())),
    expectedRecord,
    "easy-chat catalog matches the Lua oracle"
  )
  Assert.deepEqual(
    assert(cache:loadLua(EasyChatCache.provenancePath("data"))),
    oracleData.provenance,
    "easy-chat data provenance matches the Lua oracle"
  )
  Assert.equal(cache:read(EasyChatCache.dataMarkerPath()), oracleData.marker, "easy-chat data marker matches")
  Assert.isTrue(EasyChatCache.isDataReady(cache, oracleData.marker), "the current reader accepts the data root")
  Assert.isFalse(
    EasyChatCache.isReady(cache, oracleBundle.marker),
    "data readiness must not attest presentation readiness"
  )

  -- Presentation phase one: leaves plus baseline prerequisites.
  local phase1, prerequisites = plan:request("easy-chat")
  Assert.isNil(phase1, "easy-chat waits for its leaf projections before finalizing")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["field-ui"], "phase one surfaces the field-ui edge")
  Assert.isTrue(prerequisiteFamilies["field-font"], "phase one surfaces the field-font edge")
  Assert.isTrue(prerequisiteFamilies["audio-catalog"], "phase one surfaces the audio-catalog edge")
  Assert.isTrue(prerequisiteFamilies["easy-chat-data"], "phase one surfaces the data root edge")
  Assert.isTrue(prerequisiteFamilies["audio-bank"], "phase one surfaces the resolved audio banks")

  for _, family in ipairs(families) do
    if isLeaf(family.name) then
      local leafRequest = assert(plan:request(family.name, {}), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      if metadata ~= nil then
        Assert.isTrue(plan:adoptResult(reference(family.name), metadata), "leaf projection adopts: " .. family.name)
      end
    end
  end

  local phase2 = assert(plan:request("easy-chat"), "easy-chat finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "easy-chat" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the easy-chat finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the easy-chat root carries its finalize payload")
  local dependsFamilies, committedDepends = {}, {}
  for _, dependency in ipairs(finalizeJob.depends) do
    dependsFamilies[dependency.family] = true
    if isLeaf(dependency.family) or dependency.family == "easy-chat-data" then
      committedDepends[#committedDepends + 1] = dependency
    end
  end
  Assert.isTrue(dependsFamilies["field-ui"], "the finalizer depends on the field-ui edge")
  Assert.isTrue(dependsFamilies["field-font"], "the finalizer depends on the field-font edge")
  Assert.isTrue(dependsFamilies["audio-catalog"], "the finalizer depends on the audio-catalog edge")
  Assert.isTrue(dependsFamilies["easy-chat-data"], "the finalizer depends on the data root fact")
  Assert.equal(#finalizeJob.depends, leaves + 7, "the finalizer depends on every leaf plus baseline edges")
  Assert.equal(#committedDepends, leaves + 1, "committed presentation closure is leaves plus the data root")
  -- The synthetic session carries no field-ui/field-font/audio ROM
  -- data, so the finalizer is admitted over its committed leaves and
  -- the data root; the full prerequisite depends are asserted above.
  awaitReady(session, session:request({
    roots = { reference("easy-chat") },
    jobs = { {
      family = "easy-chat",
      selector = {},
      depends = committedDepends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))

  cache = storeCache(session)
  Assert.equal(cache:read(EasyChatCache.markerPath()), oracleBundle.marker, "easy-chat marker matches the oracle")
  Assert.deepEqual(
    assert(cache:loadLua(EasyChatCache.manifestPath())),
    oracleBundle.manifest,
    "easy-chat manifest matches the Lua oracle"
  )
  Assert.deepEqual(
    assert(cache:loadLua(EasyChatCache.provenancePath("presentation"))),
    oracleBundle.provenance,
    "easy-chat presentation provenance matches the Lua oracle"
  )
  Assert.isTrue(EasyChatCache.isReady(cache, oracleBundle.marker), "the current reader accepts the presentation root")
  for _, path in ipairs(EasyChatCache.referencedPaths(oracleBundle.manifest)) do
    Assert.equal(cache:read(path), oracleBundle.assets[path], "easy-chat image matches the oracle: " .. path)
  end
  producer:shutdown()
end

function T.easy_chat_phase_shapes()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local _, leaves = easyChatFamilies()
  local plan = ProductionPlan.create("heartgold")

  local pending, prerequisites = plan:request("easy-chat")
  Assert.isNil(pending, "easy-chat waits for the adopted source-plan audio inventory")
  Assert.deepEqual(prerequisites, { plan:reference("source-plan") }, "easy-chat first waits on source-plan")

  plan:adopt("source-plan", fakeSourcePlan())
  local phase1, leafPrerequisites = plan:request("easy-chat")
  Assert.isNil(phase1, "easy-chat waits for its leaf projections before finalizing")
  Assert.isTrue(leafPrerequisites ~= nil, "phase one surfaces the leaf prerequisites")
  Assert.equal(#leafPrerequisites, leaves + 7, "phase one surfaces exactly the leaves plus baseline edges")
  local seen = {}
  for _, prerequisite in ipairs(leafPrerequisites) do
    seen[prerequisite.family] = true
  end
  Assert.isTrue(seen["field-ui"], "phase one surfaces the field-ui edge")
  Assert.isTrue(seen["field-font"], "phase one surfaces the field-font edge")
  Assert.isTrue(seen["audio-catalog"], "phase one surfaces the audio-catalog edge")
  Assert.isTrue(seen["easy-chat-data"], "phase one surfaces the data root edge")
  Assert.isTrue(seen["audio-bank"], "phase one surfaces the resolved audio banks")

  local dataRequest = assert(plan:request("easy-chat-data"), "easy-chat-data request resolves without adoption")
  local dataJob
  for _, job in ipairs(dataRequest.jobs) do
    if job.family == "easy-chat-data" then
      dataJob = job
    end
  end
  dataJob = assert(dataJob, "easy-chat-data carries its native job immediately")
  Assert.equal(dataJob.depends[1].family, "mon-catalog", "easy-chat-data depends on mon-catalog")
end

return { metadata = { capabilities = {} }, tests = T }
