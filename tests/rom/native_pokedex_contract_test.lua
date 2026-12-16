-- Byte-backed acceptance for the pokedex split: the native data root
-- and the presentation leaves plus emit.bundle root must publish
-- bundles deep-equal to PokedexCatalogCompiler/PokedexAssetCompiler
-- over the synthetic pokedex ROM, through the current PokedexCache
-- readers, with the data root never attesting presentation readiness.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")

local T = {}

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-pokedex-contract",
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
    Assert.isTrue(ticket:status().state ~= "failed", "pokedex source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "pokedex source admission settles")
    love.timer.sleep(0.001)
  end
end

local function isLeaf(name)
  return name:sub(1, 8) == "pokedex."
end

local function pokedexFamilies()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "mon-catalog" or family.name == "pokedex-data" or family.name == "pokedex" or isLeaf(family.name) then
      families[#families + 1] = family
    end
  end
  local leaves = 0
  for _, family in ipairs(families) do
    if isLeaf(family.name) then
      leaves = leaves + 1
    end
  end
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

local function buildableMessageBanks()
  local PokedexSources = require("romdump.src.config.PokedexSources")
  local banks = {}
  for _, bankId in ipairs(PokedexSources.messageBankIds()) do
    if not PokedexSources.unbuildableMessageBanks[bankId] then
      banks[#banks + 1] = bankId
    end
  end
  return banks
end

local function fakeSourcePlan()
  local generation = string.rep("a", 40)
  local bankIds = {}
  for _, bankId in ipairs(buildableMessageBanks()) do
    bankIds[#bankIds + 1] = bankId
  end
  table.sort(bankIds)
  return {
    mapIds = {},
    cells = {},
    mapCells = {},
    messageBankIds = bankIds,
    scriptMemberIds = {},
    scriptGenerationKey = generation,
    scriptMarker = "script-cache-v8:" .. string.rep("b", 40) .. ":" .. generation,
    audioBankIds = {},
    audioSequences = {},
    excludedMaps = {},
  }
end

local function openOracleRomFs(romBytes, sha1)
  local RomSource = require("romdump.src.source.RomSource")
  local GameVersion = require("romdump.src.source.GameVersion")
  local RomFs = require("romdump.src.source.RomFs")
  local source = RomSource.fromString(romBytes, "synthetic-pokedex-oracle")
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

-- Oracle mon catalog stub rebuilt from the adopted native
-- MonCatalogResult projection plus the config language owner.
local function oracleMonCatalog(metadata)
  local MonSources = require("romdump.src.config.MonSources")
  local species = {}
  for _, record in ipairs(metadata.species) do
    local forms = {}
    for _, formId in ipairs(record.formIds) do
      forms[formId] = {}
    end
    species[record.key] = { forms = forms, genderRatio = record.genderRatio }
  end
  return {
    species = species,
    version = { id = "heartgold", language = assert(MonSources.versionLanguages["heartgold"]) },
  }
end

local function compileOracles(romBytes, sha1, monStub)
  local PokedexCatalogCompiler = require("romdump.src.digest.ui.PokedexCatalogCompiler")
  local PokedexAssetCompiler = require("romdump.src.digest.ui.PokedexAssetCompiler")
  local romFs = openOracleRomFs(romBytes, sha1)
  local dataSink = {}
  local catalog, catalogErr = PokedexCatalogCompiler.compile(romFs, "heartgold", monStub, dataSink)
  assert(catalog ~= nil, "pokedex data oracle compiles over the fixture: " .. tostring(catalogErr))
  local presentationSink = {}
  local manifest, manifestErr = PokedexAssetCompiler.compile(romFs, "heartgold", catalog, presentationSink)
  romFs:close()
  assert(manifest ~= nil, "pokedex presentation oracle compiles over the fixture: " .. tostring(manifestErr))
  return catalog, dataSink, manifest, presentationSink
end

local function openSession(romBytes, sha1, families)
  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "pokedex.nds",
    format = "nds",
  }, {
    {
      id = "pokedex-fixture",
      label = "Pokedex fixture",
      displayName = "Synthetic pokedex source",
      sha1 = sha1,
      gameCode = "IPKE",
      expectedSize = #romBytes,
    },
  }, "pokedex-fixture")
  awaitSource(sourceTicket)
  local session =
    producer:select(profile(runtime, "d" .. string.rep("e", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  return producer, session
end

-- Page cell lists are inventories: readers collect the named cells and
-- never use position. The oracle builds the order by iterating a
-- hash-keyed bank set with pairs, whose order is seeded per Lua state
-- and varies across processes, so compare both sides sorted. Every
-- other manifest field still compares exactly.
local function sortPageCells(node)
  if type(node) ~= "table" then
    return
  end
  for key, value in pairs(node) do
    if key == "cells" and type(value) == "table" then
      table.sort(value)
    elseif type(value) == "table" then
      sortPageCells(value)
    end
  end
end

local function storeCache(session)
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  return CacheFs.fromStore(ResidentCache.fromNative(session:store()))
end

function T.pokedex_roots_publish_the_current_reader_bundles()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local PokedexCache = require("libs.assets.src.PokedexCache")
  local romBytes = require("tests.support.PokedexSourceFixture").build()
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local families, leaves = pokedexFamilies(), leafCount(pokedexFamilies())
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
  local oracleCatalog, oracleDataSink, oracleManifest, oracleSink =
    compileOracles(romBytes, sha1, oracleMonCatalog(catalogMetadata))
  assert(leaves > 4, "pokedex recipe leaves are missing: only " .. tostring(#families) .. " families registered")

  -- Data root: plain native job over the mon-catalog edge only.
  local dataRequest = assert(plan:request("pokedex-data"), "pokedex-data request resolves")
  local dataJob
  for _, job in ipairs(dataRequest.jobs) do
    if job.family == "pokedex-data" then
      dataJob = job
    end
  end
  dataJob = assert(dataJob, "pokedex-data carries its native job")
  Assert.equal(#dataJob.depends, 1, "pokedex-data depends on the mon catalog only")
  Assert.equal(dataJob.depends[1].family, "mon-catalog", "pokedex-data depends on mon-catalog")
  awaitReady(session, session:request(dataRequest, "required"))
  local dataMetadata = assert(
    session:lookup(reference("pokedex-data")).metadata,
    "native pokedex projection is committed"
  )
  Assert.isTrue(plan:adoptResult(reference("pokedex-data"), dataMetadata), "pokedex projection adopts")

  local cache = storeCache(session)
  Assert.deepEqual(
    assert(cache:loadLua(PokedexCache.catalogPath())),
    oracleCatalog,
    "pokedex catalog matches the Lua oracle"
  )
  Assert.deepEqual(
    assert(cache:loadLua(PokedexCache.provenancePath("data"))),
    oracleDataSink.provenance,
    "pokedex data provenance matches the Lua oracle"
  )
  Assert.equal(cache:read(PokedexCache.dataMarkerPath()), oracleDataSink.marker, "pokedex data marker matches")
  Assert.isTrue(PokedexCache.isDataReady(cache, oracleDataSink.marker), "the current reader accepts the data root")
  Assert.isFalse(
    PokedexCache.isReady(cache, oracleSink.marker),
    "data readiness must not attest presentation readiness"
  )

  -- Presentation phase one: leaves plus baseline prerequisites. There
  -- is no source-plan gate on this root (baseline edges are exact).
  local banks = buildableMessageBanks()
  local phase1, prerequisites = plan:request("pokedex")
  Assert.isNil(phase1, "pokedex waits for its leaf projections before finalizing")
  Assert.equal(#prerequisites, leaves + 3 + #banks, "phase one surfaces exactly the leaves plus baseline edges")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["pokedex-data"], "phase one surfaces the data root edge")
  Assert.isTrue(prerequisiteFamilies["mon-layout"], "phase one surfaces the mon-layout edge")
  Assert.isTrue(prerequisiteFamilies["field-font"], "phase one surfaces the field-font edge")
  Assert.isTrue(prerequisiteFamilies["message-bank"], "phase one surfaces the message bank edges")

  local MonSources = require("romdump.src.config.MonSources")
  local PokedexSources = require("romdump.src.config.PokedexSources")
  for _, family in ipairs(families) do
    if isLeaf(family.name) then
      local selector = {}
      local gender, shinyTag = family.name:match("^pokedex%.spinda%-(%w+)%-(%w+)$")
      if gender ~= nil then
        local spec = PokedexSources.spinda
        local ids = MonSources.portraitIds(spec.speciesId, gender, spec.facing, shinyTag == "shiny", spec.form)
        selector = {
          archiveId = ids.narc == "pokemon_graphics_other" and 1 or 0,
          characterMemberId = ids.charMemberId,
          paletteMemberId = ids.palMemberId,
        }
      end
      local leafRequest = assert(plan:request(family.name, selector), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name, selector)).metadata
      if metadata ~= nil then
        Assert.isTrue(
          plan:adoptResult(reference(family.name, selector), metadata),
          "leaf projection adopts: " .. family.name
        )
      end
    end
  end

  local phase2 = assert(plan:request("pokedex"), "pokedex finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "pokedex" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the pokedex finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the pokedex root carries its finalize payload")
  local dependsFamilies = {}
  for _, dependency in ipairs(finalizeJob.depends) do
    dependsFamilies[dependency.family] = true
  end
  Assert.isTrue(dependsFamilies["pokedex-data"], "the finalizer depends on the data root fact")
  Assert.isTrue(dependsFamilies["mon-layout"], "the finalizer depends on the mon-layout edge")
  Assert.isTrue(dependsFamilies["field-font"], "the finalizer depends on the field-font edge")
  Assert.isTrue(dependsFamilies["message-bank"], "the finalizer depends on the message bank edges")
  Assert.equal(#finalizeJob.depends, leaves + 3 + #banks, "the finalizer depends on every leaf plus baseline edges")
  -- The synthetic session carries no mon-layout/font/message ROM data,
  -- so the finalizer is admitted over its committed leaves and the
  -- data root; the full prerequisite depends are asserted above.
  local committedDepends = {}
  for _, dependency in ipairs(finalizeJob.depends) do
    if isLeaf(dependency.family) or dependency.family == "pokedex-data" then
      committedDepends[#committedDepends + 1] = dependency
    end
  end
  awaitReady(session, session:request({
    roots = { reference("pokedex") },
    jobs = { {
      family = "pokedex",
      selector = {},
      depends = committedDepends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))

  cache = storeCache(session)
  Assert.equal(cache:read(PokedexCache.markerPath()), oracleSink.marker, "pokedex marker matches the oracle")
  local cacheManifest = assert(cache:loadLua(PokedexCache.manifestPath()))
  sortPageCells(cacheManifest.pages)
  sortPageCells(oracleManifest.pages)
  Assert.deepEqual(cacheManifest, oracleManifest, "pokedex manifest matches the Lua oracle")
  Assert.deepEqual(
    assert(cache:loadLua(PokedexCache.provenancePath("presentation"))),
    oracleSink.provenance,
    "pokedex presentation provenance matches the Lua oracle"
  )
  Assert.isTrue(PokedexCache.isReady(cache, oracleSink.marker), "the current reader accepts the presentation root")
  for _, path in ipairs(PokedexCache.referencedPaths(oracleManifest)) do
    Assert.equal(cache:read(path), oracleSink.assets[path], "pokedex image matches the oracle: " .. path)
  end
  producer:shutdown()
end

function T.pokedex_phase_shapes()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local _, leaves = pokedexFamilies()
  local banks = buildableMessageBanks()
  local plan = ProductionPlan.create("heartgold")

  local pending, prerequisites = plan:request("pokedex")
  Assert.isNil(pending, "pokedex waits for its leaf projections before finalizing")
  Assert.equal(#prerequisites, leaves + 3 + #banks, "phase one surfaces exactly the leaves plus baseline edges")
  local seen = {}
  for _, prerequisite in ipairs(prerequisites) do
    seen[prerequisite.family] = true
  end
  Assert.isTrue(seen["pokedex-data"], "phase one surfaces the data root edge")
  Assert.isTrue(seen["mon-layout"], "phase one surfaces the mon-layout edge")
  Assert.isTrue(seen["field-font"], "phase one surfaces the field-font edge")
  Assert.isTrue(seen["message-bank"], "phase one surfaces the message bank edges")
  Assert.isFalse(seen["source-plan"], "pokedex has no source-plan gate")

  local dataRequest = assert(plan:request("pokedex-data"), "pokedex-data request resolves without adoption")
  local dataJob
  for _, job in ipairs(dataRequest.jobs) do
    if job.family == "pokedex-data" then
      dataJob = job
    end
  end
  dataJob = assert(dataJob, "pokedex-data carries its native job immediately")
  Assert.equal(dataJob.depends[1].family, "mon-catalog", "pokedex-data depends on mon-catalog")
end

return { metadata = { capabilities = {} }, tests = T }
