-- Byte-backed acceptance for the battle-scene demand-only recipe.
--
-- The production selector root `battle-scene` {sceneKey} runs over its
-- single scene leaf (the closed native scene compile) plus the baseline
-- global prerequisite edge, and the committed payload is deep-equal to
-- the Lua oracle `compileScene` staging while the current cache reader
-- accepts it. Scenes stay demand-only: requestable by key, never
-- enrolled in complete/sweep membership. No commercial bytes are used.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")

local T = {}

local SCENE_KEY = "general/grass/day"

local function openOracleRom(romBytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(romBytes, "synthetic-battle-scene")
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
    kind = "bytes",
    data = romBytes,
    displayName = "battle-scene.nds",
    format = "nds",
  }, {
    {
      id = "battle-scene-fixture",
      label = "Battle scene fixture",
      displayName = "Byte-backed battle source",
      sha1 = sha1,
      gameCode = gameCode,
      expectedSize = #romBytes,
    },
  }, "battle-scene-fixture")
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
    Assert.isTrue(love.timer.getTime() < deadline, "synthetic profile activation must settle")
    love.timer.sleep(0.001)
  end
end

local function awaitReady(session, ticket, timeoutSeconds)
  local deadline = love.timer.getTime() + (timeoutSeconds or 30)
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

local function productionFamilies(runtime, romSha1, names)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local byName = {}
  for _, family in ipairs(profileData.families) do
    byName[family.name] = family
  end
  local families = {}
  for _, name in ipairs(names) do
    families[#families + 1] = assert(byName[name], "ProductionPlan owns the " .. name .. " family")
  end
  return families, byName
end

function T.production_plan_registers_the_battle_scene_recipe()
  local runtime = require("portemon.runtime")
  local _, byName = productionFamilies(runtime, "0", { "battle-scene", "battle-scene.program" })
  local root = byName["battle-scene"]
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {})
  Assert.equal(root.outputs.record.kind, "id")
  Assert.equal(root.outputs.record.directory, "data/generated/battle/scenes/")
  Assert.equal(root.outputs.record.suffix, ".lua")
  Assert.equal(root.outputs.marker.kind, "id")
  Assert.equal(root.outputs.marker.directory, "data/generated/battle/scenes/")
  Assert.equal(root.outputs.marker.suffix, ".complete")
  local leaf = byName["battle-scene.program"]
  Assert.equal(leaf.operation, "hgss.battle_scene")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local request, prerequisites = plan:request("battle-scene", { sceneKey = SCENE_KEY })
  Assert.isNil(request, "the scene root waits for its leaf and the baseline global edge")
  Assert.deepEqual(prerequisites, {
    plan:reference("battle-presentation"),
    plan:reference("battle-scene.program", { sceneKey = SCENE_KEY }),
  }, "phase one surfaces exactly the global prerequisite and the scene leaf")
  local ok = pcall(function()
    plan:request("battle-scene", { sceneKey = "general/grass/bogus" })
  end)
  Assert.isFalse(ok, "an unknown scene key is rejected by the plan")
  local PlanRegistries = require("romdump.src.build.plan.PlanRegistries")
  for _, entry in ipairs(PlanRegistries.COMPLETE_STATIC) do
    Assert.isTrue(
      entry ~= "battle-scene" and entry:sub(1, 14) ~= "battle-scene:",
      "scenes stay out of complete scope: " .. entry
    )
  end
end

function T.battle_scene_matches_the_lua_oracle_and_current_reader()
  local runtime = require("portemon.runtime")
  local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
  local BattlePresentationCompiler = require("romdump.src.digest.battle.BattlePresentationCompiler")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local BattlePresentationGlobalRomFixture = require("tests.support.BattlePresentationGlobalRomFixture")
  local romBytes = BattlePresentationGlobalRomFixture.build()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle, compileErr = BattlePresentationCompiler.compileScene(oracleFs, { versionId = "heartgold" }, SCENE_KEY)
  Assert.isTrue(oracle ~= nil, "oracle compiles the synthetic scene: " .. tostring(compileErr))
  oracleFs:close()
  local expectedMarker = BattlePresentationCompiler.sceneMarker(sha1, oracle)

  local captured = { files = {}, luas = {}, roots = {} }
  local fake = {}
  function fake:addOwnedRoot(path)
    captured.roots[#captured.roots + 1] = path
  end
  function fake:write(path, bytes)
    captured.files[path] = bytes
  end
  function fake:writeLua(path, value)
    captured.luas[path] = value
  end
  BattlePresentationCompiler.stageScene(fake, oracle, expectedMarker)

  local producer, sourceTicket = admitBytes(runtime, romBytes, "IPKE")
  local BattleGlobal = require("romdump.src.build.recipes.BattleGlobal")
  local familyNames = { "battle-presentation", "battle-scene.program", "battle-scene" }
  for _, leafName in ipairs(BattleGlobal.leafNames()) do
    familyNames[#familyNames + 1] = leafName
  end
  local families = productionFamilies(runtime, sha1, familyNames)
  local profile = {
    versionId = "native-battle-scene-contract",
    romSha1 = sha1,
    luaDigest = "d" .. string.rep("e", 64),
    assetContract = {
      revision = DerivedAssetContract.revision,
      scriptApi = Schema.API_VERSION,
      sourceDigest = runtime.info().assetContractSourceDigest,
      definitions = NativeAssetContract,
    },
    families = families,
  }
  local session = producer:select(profile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request("battle-scene", { sceneKey = SCENE_KEY })
  Assert.isNil(phase1, "the scene root waits for its leaf and the baseline global edge")
  for _, ref in ipairs(prerequisites) do
    if ref.family == "battle-presentation" then
      local globalPhase1, globalPrerequisites = plan:request("battle-presentation", {})
      Assert.isNil(globalPhase1, "the global prerequisite waits for its grouped leaves")
      for _, leafRef in ipairs(globalPrerequisites) do
        local leafRequest =
          assert(plan:request(leafRef.family, leafRef.selector), "global leaf resolves: " .. leafRef.family)
        awaitReady(session, session:request(leafRequest, "required"), 120)
        local leafMetadata = session:lookup(leafRef).metadata
        if leafMetadata ~= nil then
          Assert.isTrue(plan:adoptResult(leafRef, leafMetadata), "global leaf adopts: " .. leafRef.family)
        end
      end
      local globalPhase2 = assert(plan:request("battle-presentation", {}), "the global prerequisite finalizes")
      awaitReady(session, session:request(globalPhase2, "required"), 180)
    else
      local leafRequest = assert(plan:request(ref.family, ref.selector), "prerequisite resolves: " .. ref.family)
      awaitReady(session, session:request(leafRequest, "required"), 120)
      local metadata = session:lookup(ref).metadata
      Assert.isTrue(
        plan:adoptResult(ref, assert(metadata, "prerequisite publishes: " .. ref.family)),
        "prerequisite adopts: " .. ref.family
      )
    end
  end
  local phase2 = assert(plan:request("battle-scene", { sceneKey = SCENE_KEY }), "the scene root finalizes once prerequisites commit")
  Assert.deepEqual(
    phase2.roots,
    { { family = "battle-scene", selector = { sceneKey = SCENE_KEY } } },
    "the root JobRef is unchanged"
  )
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "battle-scene" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the scene finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the scene root carries its finalize payload")
  Assert.deepEqual(finalizeJob.depends, prerequisites, "the finalizer depends on the baseline global edge and the leaf")
  awaitReady(session, session:request(phase2, "required"), 120)
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  for path, value in pairs(captured.luas) do
    Assert.deepEqual(cache:loadLua(path), value, "committed lua payload matches the oracle staging: " .. path)
  end
  for path, bytes in pairs(captured.files) do
    Assert.equal(cache:read(path), bytes, "committed file bytes match the oracle staging: " .. path)
  end
  table.sort(captured.roots)
  local published = {}
  for path in pairs(captured.luas) do
    published[#published + 1] = path
  end
  for path in pairs(captured.files) do
    published[#published + 1] = path
  end
  table.sort(published)
  Assert.deepEqual(captured.roots, published, "the scene publishes exactly the oracle staged files")
  Assert.isTrue(
    BattlePresentationCache.isSceneReady(cache, SCENE_KEY, expectedMarker),
    "the committed scene passes the current cache reader"
  )
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
