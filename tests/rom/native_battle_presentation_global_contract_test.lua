-- Byte-backed acceptance for the battle-presentation global operation.
--
-- Full-singleton scope per ledger: family `battle-presentation`, operation
-- `hgss.battle_presentation`, `{}` selector. The committed payload is the
-- entire compileGlobal bundle (manifest + provenance + marker + images +
-- source-index sidecars + decoded resource payloads) proven deep-equal to
-- the Lua oracle while BattlePresentationCache.isGlobalReady accepts it.
-- No commercial bytes are used. Scenes/effects stay demand-only: they are
-- requestable standalone but never enrolled in complete/sweep membership.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")

local T = {}

local function openOracleRom(romBytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(romBytes, "synthetic-battle-presentation-global")
  local sha1 = source:sha1()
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
  return assert(result, "synthetic NDS should open as its injected test identity"), sha1
end

local function admitBytes(runtime, romBytes, gameCode)
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = "battle-presentation-global.nds", format = "nds",
  }, {{
    id = "battle-presentation-global-fixture", label = "Battle presentation global fixture",
    displayName = "Byte-backed battle source", sha1 = sha1,
    gameCode = gameCode, expectedSize = #romBytes,
  }}, "battle-presentation-global-fixture")
  local deadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "byte-backed source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "byte-backed source admission settles")
    love.timer.sleep(0.001)
  end
  return producer, sourceTicket, sha1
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
  local deadline = love.timer.getTime() + (timeoutSeconds or 120)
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

function T.production_plan_registers_the_battle_presentation_global_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local byName = {}
  for _, family in ipairs(profileData.families) do
    byName[family.name] = family
  end
  local global = assert(byName["battle-presentation"], "ProductionPlan owns the battle-presentation family")
  Assert.equal(global.operation, "emit.bundle")
  Assert.deepEqual(global.sources, {}, "the global root finalizer carries no sources")
  Assert.deepEqual(global.selector or {}, {}, "global uses the singleton selector")
  Assert.equal(global.outputs.manifest.kind, "file")
  Assert.equal(global.outputs.provenance.kind, "file")
  Assert.equal(global.outputs.marker.kind, "file")
  Assert.isNil(global.outputs.images, "the global root publishes no image role")
  Assert.isNil(global.outputs.sourceIndices, "the global root publishes no source-index role")
  Assert.isNil(global.outputs.resources, "the global root publishes no resource role")
  local BattleGlobal = require("romdump.src.build.recipes.BattleGlobal")
  local leafNames = BattleGlobal.leafNames()
  Assert.isTrue(#leafNames >= 25, "the global recipe declares its grouped leaves")
  for _, leafName in ipairs(leafNames) do
    Assert.isTrue(byName[leafName] ~= nil, "ProductionPlan owns the global leaf family " .. leafName)
  end
  Assert.equal(
    byName["battle-global.menus"].outputs.renders.kind,
    "key",
    "menu leaves publish images by key"
  )
  Assert.equal(
    byName["battle-global.menus"].outputs.sourceIndices.kind,
    "key",
    "menu leaves publish source indices by key"
  )
  Assert.equal(
    byName["battle-global.catalog-transitions"].outputs.resources.kind,
    "key",
    "catalog leaves publish resources by key"
  )
  Assert.equal(
    byName["battle-global.message-scriptController"].outputs.resources.kind,
    "key",
    "message leaves publish bank payloads by key"
  )
  local plan = ProductionPlan.create("heartgold")
  local phase1, prerequisites = plan:request("battle-presentation", {})
  Assert.isNil(phase1, "the global root waits for every grouped leaf")
  Assert.equal(#prerequisites, #leafNames, "phase one surfaces exactly the grouped leaves")
end

function T.battle_presentation_global_matches_oracle_and_reader()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local byName = {}
  for _, family in ipairs(profileData.families) do
    byName[family.name] = family
  end
  local global = assert(byName["battle-presentation"], "ProductionPlan owns the battle-presentation family")
  Assert.equal(global.operation, "emit.bundle")
  -- Full-manifest oracle parity: the synthetic cartridge below carries
  -- every source the singleton reads (all compileGlobal sections: menus,
  -- messages incl. evolution entries, HUD, backgrounds, transitions,
  -- coverage, resources, provenance). The committed bundle must be
  -- deep-equal to the Lua oracle while isGlobalReady accepts it.
  local Fixture = require("tests.support.BattlePresentationGlobalRomFixture")
  local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
  local BattlePresentationCompiler = require("romdump.src.digest.battle.BattlePresentationCompiler")
  local romBytes = Fixture.build()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local bundle =
    assert(BattlePresentationCompiler.compileGlobal(oracleFs, { versionId = "heartgold" }))
  oracleFs:close()
  local runtime = require("portemon.runtime")
  local producer, sourceTicket = admitBytes(runtime, romBytes, "IPKE")
  local BattleGlobal = require("romdump.src.build.recipes.BattleGlobal")
  local leafNames = BattleGlobal.leafNames()
  local families = { global }
  for _, leafName in ipairs(leafNames) do
    families[#families + 1] = assert(byName[leafName], "ProductionPlan owns the global leaf family " .. leafName)
  end
  local session = producer:select({
    versionId = "native-battle-presentation-global-contract",
    romSha1 = sha1,
    luaDigest = "d" .. string.rep("e", 64),
    assetContract = {
      revision = DerivedAssetContract.revision,
      scriptApi = Schema.API_VERSION,
      sourceDigest = runtime.info().assetContractSourceDigest,
      definitions = NativeAssetContract,
    },
    families = families,
  }, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request("battle-presentation", {})
  Assert.isNil(phase1, "the global root waits for its grouped leaves")
  Assert.equal(#prerequisites, #leafNames, "phase one surfaces exactly the grouped leaves")
  for _, ref in ipairs(prerequisites) do
    local leafRequest = assert(plan:request(ref.family, ref.selector), "global leaf resolves: " .. ref.family)
    awaitReady(session, session:request(leafRequest, "required"), 120)
    local metadata = session:lookup(ref).metadata
    if metadata ~= nil then
      Assert.isTrue(
        plan:adoptResult(ref, metadata),
        "global leaf result adopts: " .. ref.family
      )
    end
  end
  local phase2 = assert(plan:request("battle-presentation", {}), "the global root finalizes once leaves commit")
  Assert.deepEqual(
    phase2.roots,
    { { family = "battle-presentation", selector = {} } },
    "the root JobRef is unchanged"
  )
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "battle-presentation" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the global finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the global root carries its finalize payload")
  Assert.deepEqual(finalizeJob.depends, prerequisites, "the finalizer depends on the grouped leaves only")
  awaitReady(session, session:request(phase2, "required"), 180)
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted = assert(
    cache:loadLua(BattlePresentationCache.manifestPath()),
    "native global operation publishes its manifest"
  )
  Assert.deepEqual(emitted, bundle.manifest, "native manifest matches the Lua oracle bundle")
  local expectedMarker = BattlePresentationCompiler.globalMarker(sha1, bundle)
  Assert.equal(
    cache:read(BattlePresentationCache.markerPath()),
    expectedMarker,
    "native global marker matches the current owner"
  )
  Assert.isTrue(
    BattlePresentationCache.isGlobalReady(cache, expectedMarker),
    "the committed bundle passes the current cache reader"
  )
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local menuSlice = assert(bundle.images["menu-command-1"], "the oracle stages the command menu slice")
  Assert.equal(
    cache:read(BattlePresentationCache.globalImagePath("menu-command-1")),
    RasterEncoder.encode(menuSlice.width, menuSlice.height, menuSlice.pixels),
    "the committed menu slice bytes match the oracle raster encoding"
  )
  local offsetsPayload = assert(
    bundle.resourcePayloads["data/generated/battle/resources/trainer-message-index/offsets.lua"],
    "the oracle stages the trainer offset resource payload"
  )
  Assert.deepEqual(
    cache:loadLua("data/generated/battle/resources/trainer-message-index/offsets.lua"),
    offsetsPayload,
    "the committed trainer offset payload matches the oracle"
  )
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
