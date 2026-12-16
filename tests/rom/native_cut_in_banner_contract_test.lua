-- Byte-backed acceptance for the field-move cut-in banner recipe:
-- synthetic choose_starter_sub_res archives for both editions; the Lua
-- recipe leaves plus the emit.bundle root must publish a bundle
-- deep-equal to FieldMoveCutInBannerCompiler over the same bytes with
-- current reader parity.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")

local T = {}

local ROOT = "field-move-cut-in-banner"

local function profile(runtime, luaDigest, families, romSha1, versionId)
  return {
    versionId = "native-cut-in-banner-contract-" .. versionId,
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

local function bannerFamilies(versionId)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create(versionId):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, family in ipairs(profileData.families) do
    if family.name == ROOT or family.name:sub(1, #ROOT + 1) == ROOT .. "." then
      families[#families + 1] = family
    end
  end
  assert(#families > 1, "cut-in banner recipe leaves are missing")
  return families
end

local function leafCount(families)
  local count = 0
  for _, family in ipairs(families) do
    if family.name ~= ROOT then
      count = count + 1
    end
  end
  return count
end

local function runEdition(versionId)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local BannerCache = require("libs.assets.src.field.FieldMoveCutInBannerAssetCache")
  local BannerCompiler = require("romdump.src.digest.field.FieldMoveCutInBannerCompiler")
  local Narc = require("libs.nds.src.nitro.Narc")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local BannerSources = require("romdump.src.config.FieldMoveCutInBannerSources")
  local Fixture = require("tests.support.FieldMoveCutInBannerRomFixture")

  local archiveBytes = Fixture.archive(versionId)
  local romBytes, meta = Fixture.build(versionId)
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local archivePath = HgssArchives.resolve(BannerSources.ARCHIVE_ALIAS, versionId).path
  local luaSource = {}
  function luaSource:read(fileId) return fileId == 0 and archiveBytes or nil end
  function luaSource:resolvedNarc(alias)
    return alias == BannerSources.ARCHIVE_ALIAS and { path = archivePath, fileId = 0 } or nil
  end
  function luaSource:openNarc(alias)
    return alias == BannerSources.ARCHIVE_ALIAS and Narc.open(archiveBytes, archivePath) or nil
  end
  function luaSource:metadata() return { sha1 = sha1 } end
  function luaSource:version() return versionId end
  local oracleBundle = assert(BannerCompiler.compile(luaSource))

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = versionId .. ".nds", format = "nds",
  }, {{
    id = "cut-in-" .. versionId,
    label = versionId,
    displayName = versionId,
    sha1 = sha1,
    gameCode = meta.gameCode,
    expectedSize = meta.romSize,
  }}, "cut-in-" .. versionId)
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", versionId .. " synthetic source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, versionId .. " source admission settles")
    love.timer.sleep(0.001)
  end

  local families = bannerFamilies(versionId)
  local leaves = leafCount(families)
  local session = producer:select(profile(runtime, "d" .. string.rep("e", 64), families, sha1, versionId), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create(versionId)
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request(ROOT)
  Assert.isNil(phase1, "cut-in banner waits for its leaf projections before finalizing")
  Assert.isTrue(prerequisites ~= nil, "phase one surfaces the leaf prerequisites")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies[ROOT .. ".banner"], "phase one surfaces a banner leaf")
  Assert.isTrue(prerequisiteFamilies[ROOT .. ".scroll-01"], "phase one surfaces the first scroll leaf")
  Assert.isTrue(prerequisiteFamilies[ROOT .. ".scroll-13"], "phase one surfaces the last scroll leaf")
  Assert.isTrue(prerequisiteFamilies[ROOT .. ".source-facts"], "phase one surfaces the source-facts leaf")
  Assert.isNil(prerequisiteFamilies["source-plan"], "cut-in banner has no source-plan gate")
  Assert.equal(#prerequisites, leaves, "phase one surfaces exactly the cut-in banner leaves")
  for _, family in ipairs(families) do
    if family.name ~= ROOT then
      local leafRequest = assert(plan:request(family.name), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      if metadata ~= nil then
        Assert.isTrue(plan:adoptResult(reference(family.name), metadata), "leaf projection adopts: " .. family.name)
      end
    end
  end
  local phase2 = assert(plan:request(ROOT), "cut-in banner finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == ROOT then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the cut-in banner finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the cut-in banner root carries its finalize payload")
  Assert.equal(#finalizeJob.depends, leaves, "the finalizer depends on every cut-in banner leaf and nothing else")
  awaitReady(session, session:request({
    roots = { reference(ROOT) },
    jobs = { {
      family = ROOT,
      selector = {},
      depends = finalizeJob.depends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local marker = cache:read(BannerCache.markerPath())
  Assert.equal(marker, oracleBundle.marker, versionId .. " marker matches the current Lua compiler")
  local provenance = cache:loadLua(BannerCache.provenancePath())
  Assert.equal(provenance.schema, "g4-field-move-cut-in-banner-provenance-v1",
    "cut-in banner provenance uses the current writer schema")
  Assert.deepEqual(provenance.dependencies, oracleBundle.dependencies,
    versionId .. " provenance preserves the Lua dependency order and source hashes")
  Assert.deepEqual(cache:loadLua(BannerCache.manifestPath()), oracleBundle.manifest,
    versionId .. " committed manifest matches the current Lua compiler")
  Assert.isTrue(BannerCache.isReady(cache, marker),
    versionId .. " banner cache passes the current cache reader")
  for path, expectedBytes in pairs(oracleBundle.assets) do
    Assert.isTrue(cache:exists(path, "file"), versionId .. " reader output exists: " .. path)
    local actual = assert(cache:readData(path)):getString()
    Assert.equal(actual, expectedBytes, versionId .. " G4IM bytes match the current Lua compiler: " .. path)
  end
  producer:shutdown()
  return oracleBundle.assets[BannerCache.assetDir() .. "/banner.g4im"]
end

function T.cut_in_banner_recipe_publishes_the_current_reader_bundle()
  local heartgoldBanner = runEdition("heartgold")
  local soulsilverBanner = runEdition("soulsilver")
  Assert.isTrue(heartgoldBanner ~= soulsilverBanner,
    "the edition-specific source members produce distinct banner payloads")
end

function T.production_plan_registers_the_cut_in_banner_recipe()
  local BannerCache = require("libs.assets.src.field.FieldMoveCutInBannerAssetCache")
  local families = bannerFamilies("heartgold")
  local byName = {}
  for _, family in ipairs(families) do
    byName[family.name] = family
  end
  local root = assert(byName[ROOT], "ProductionPlan owns the cut-in banner family")
  Assert.equal(root.operation, "emit.bundle")
  Assert.equal(root.outputs.manifest.path, BannerCache.manifestPath())
  Assert.equal(root.outputs.provenance.path, BannerCache.provenancePath())
  Assert.equal(root.outputs.marker.path, BannerCache.markerPath())
  Assert.equal(byName[ROOT .. ".banner"].operation, "nitro.g2d.screen")
  Assert.equal(byName[ROOT .. ".banner"].outputs.image.path, BannerCache.assetDir() .. "/banner.g4im")
  Assert.equal(byName[ROOT .. ".scroll-01"].operation, "nitro.g2d.animation")
  Assert.equal(byName[ROOT .. ".scroll-13"].operation, "nitro.g2d.animation")
  Assert.equal(byName[ROOT .. ".source-facts"].operation, "hgss.source_facts")

  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local phase1, prerequisites = plan:request(ROOT)
  Assert.isNil(phase1, "cut-in banner waits for its leaf projections before finalizing")
  Assert.equal(#prerequisites, leafCount(families), "phase one surfaces exactly the cut-in banner leaves")
end

return { metadata = { capabilities = {} }, tests = T }
