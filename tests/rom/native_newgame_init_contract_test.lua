-- Byte-backed acceptance for the new-game-init split: the source-facts
-- leaf plus the emit.bundle root must publish the initializer and marker
-- deep-equal to NewGameInitCompiler.compileFromRom over a synthetic
-- cartridge, through the current NewGameInitCache reader. The root is
-- two-phase (leaf adoption gates the finalizer) with no source-plan gate,
-- matching the retired baseline job.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")
local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")
local ScriptFixture = require("tests.support.ScriptFixture")

local T = {}

local LEAF = "new-game-init.source"
local ROOT = "new-game-init"

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-newgame-init-contract",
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

local function awaitSource(ticket)
  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "verified" do
    Assert.isTrue(ticket:status().state ~= "failed", "new-game-init source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "new-game-init source admission settles")
    love.timer.sleep(0.001)
  end
end

local function nativeNarc(bytes)
  return bytes:sub(1, 4) .. string.char(0xFE, 0xFF) .. bytes:sub(7)
end

local function initMemberBytes()
  return ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 30, args = { { value = 413, width = 2 } } },
          { op = 505, args = {} },
          { op = 30, args = { { value = 420, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
end

local function scriptsBytes()
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local resolved = HgssArchives.resolve("field_scripts", "heartgold")
  local members = {}
  local filler = ScriptFixture.member({
    scripts = { { offset = 0x20, instructions = { { op = 2, args = {} } } } },
  })
  for memberId = 0, 149 do
    members[memberId + 1] = memberId == 149 and initMemberBytes() or filler
  end
  return resolved.path, nativeNarc(NarcBuilder.build(members))
end

local function syntheticRom()
  local path, content = scriptsBytes()
  local tree = { files = {}, dirs = {} }
  local node = tree
  local segments = {}
  for segment in path:gmatch("[^/]+") do
    segments[#segments + 1] = segment
  end
  for index = 1, #segments - 1 do
    local found
    for _, candidate in ipairs(node.dirs) do
      if candidate.name == segments[index] then
        found = candidate
        break
      end
    end
    if found == nil then
      found = { name = segments[index], files = {}, dirs = {} }
      node.dirs[#node.dirs + 1] = found
    end
    node = found
  end
  node.files[#node.files + 1] = { name = segments[#segments], content = content }
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local producer = require("portemon.runtime").newProducer()
  local source = RomSource.fromString(bytes, "synthetic-newgame-init", producer)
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

local function newGameInitFamilies()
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
  Assert.equal(#families, 2, "ProductionPlan owns exactly the new-game-init leaf and root families")
  return families
end

function T.new_game_init_recipe_publishes_the_oracle_initializer_and_marker()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local NewGameInitCache = require("libs.assets.src.newgame.NewGameInitCache")
  local NewGameInitCompiler = require("romdump.src.build.recipes.support.NewGameInitCompiler")
  local romBytes, meta = syntheticRom()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(NewGameInitCompiler.compileFromRom(oracleFs))
  oracleFs:close()
  Assert.equal(#oracle.artifact.operations, 3, "oracle decodes flag, lottery and flag operations")

  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "newgame-init.nds",
    format = "nds",
  }, {
    {
      id = "newgame-init-fixture",
      label = "New-game-init fixture",
      displayName = "Synthetic new-game-init source",
      sha1 = sha1,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "newgame-init-fixture")
  awaitSource(sourceTicket)

  local families = newGameInitFamilies()
  local session = producer:select(profile(runtime, "d" .. string.rep("e", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)

  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  Assert.deepEqual(plan:reference(ROOT), { family = ROOT, selector = {} },
    "new-game-init reference carries the empty selector")
  plan._payloadFetcher = function(ref)
    return session:lookup(ref).metadata or {}
  end
  local leafRef = reference(LEAF)
  local pending, prerequisites = plan:request(ROOT)
  Assert.isNil(pending, "the root waits for its source leaf fact")
  Assert.deepEqual(prerequisites, { leafRef }, "phase one surfaces only the standard-init source leaf")

  local leafRequest = assert(plan:request(LEAF))
  awaitReady(session, session:request(leafRequest, "required"))
  local metadata = session:lookup(leafRef).metadata
  Assert.isTrue(metadata ~= nil and metadata.facts ~= nil, "the source leaf projects its facts")
  Assert.isTrue(plan:adoptCommitted(leafRef), "source fact adopts")

  local phase2 = assert(plan:request(ROOT), "the root finalizes once the leaf is adopted")
  local finalizeJob
  local submitJobs = {}
  for _, job in ipairs(phase2.jobs) do
    if job.family == ROOT then
      finalizeJob = job
    end
    if not job.bundleMarker then
      submitJobs[#submitJobs + 1] = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the new-game-init finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the root carries its finalize payload")
  Assert.deepEqual(finalizeJob.depends, { leafRef }, "the root depends only on its source leaf")
  awaitReady(session, session:request({ roots = phase2.roots, jobs = submitJobs }, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local marker = cache:read(NewGameInitCache.markerPath())
  Assert.equal(marker, oracle.marker, "new-game-init marker matches the current Lua compiler")
  Assert.deepEqual(cache:loadLua(NewGameInitCache.path()), oracle.artifact,
    "new-game-init initializer matches the current Lua compiler")
  Assert.isTrue(NewGameInitCache.isReady(cache, oracle.marker),
    "published initializer passes the current readiness reader")
  Assert.isFalse(NewGameInitCache.isReady(cache, "stale-marker"),
    "a stale marker never reads as ready")
  producer:shutdown()
end

function T.production_plan_registers_the_new_game_init_recipe()
  local NewGameInitCache = require("libs.assets.src.newgame.NewGameInitCache")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local families = newGameInitFamilies()
  local leaf, root
  for _, family in ipairs(families) do
    if family.name == LEAF then
      leaf = family
    else
      root = family
    end
  end
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {}, "new-game-init root reads no source")
  Assert.deepEqual(root.parameters, {}, "new-game-init root carries no frozen parameters")
  Assert.equal(root.size, "normal")
  Assert.deepEqual(root.outputs, {
    init = { kind = "file", path = NewGameInitCache.path() },
    marker = { kind = "file", path = NewGameInitCache.markerPath() },
  }, "new-game-init root owns the initializer and its marker")
  Assert.equal(leaf.operation, "hgss.source_facts")
  Assert.deepEqual(leaf.sources, {}, "the source leaf selects through parameters")
  Assert.deepEqual(leaf.outputs, {}, "the source leaf publishes only its result projection")
  Assert.equal(leaf.size, "normal")
  Assert.equal(leaf.parameters.maxValueBytes, 4096, "the source leaf carries the full bounded value cap")
  Assert.equal(#leaf.parameters.facts, 1, "the source leaf selects one fact")
  local selection = leaf.parameters.facts[1]
  Assert.equal(selection.values, true, "the selection requests the member values")
  Assert.deepEqual(selection.source, {
    kind = "narc_member",
    path = HgssArchives.resolve("field_scripts", "heartgold").path,
    memberId = 149,
    lz10 = "auto",
  }, "the selection names the standard-init member")
end

return { metadata = { capabilities = {} }, tests = T }
