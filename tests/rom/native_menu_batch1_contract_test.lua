-- Byte-backed acceptance for shared move icons.
-- Synthetic NARC at a/0/0/8 carries every member the Lua oracle consumes;
-- the Lua recipe leaves plus the emit.bundle root must publish a manifest
-- deep-equal to MoveIconAssetCompiler over the same bytes with current
-- reader parity.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")
local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")

local T = {}

local function u16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function u32(value)
  return string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  )
end

local function block(magic, payload)
  return magic:reverse() .. u32(8 + #payload) .. payload
end

local function container(magic, parts)
  local body = table.concat(parts)
  return magic .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #body) .. u16(0x10) .. u16(#parts) .. body
end

local function charBytes()
  return container("RGCN", {
    block(
      "CHAR",
      u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0) .. u32(64) .. u32(0x18)
        .. string.rep(string.char(0x11), 32)
        .. string.rep(string.char(0x22), 32)
    ),
  })
end

local function paletteBytes()
  local colors = {}
  for slot = 0, 47 do
    colors[#colors + 1] = u16((slot * 733) % 0x8000)
  end
  colors = table.concat(colors)
  local payload = "TTLP" .. u32(24 + #colors) .. u32(3) .. u32(0) .. u32(#colors) .. u32(16) .. colors
  return "RLCN" .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #payload) .. u16(0x10) .. u16(1) .. payload
end

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-menu-batch1-contract",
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

local function moveIconsNarc()
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local MoveIconSources = require("romdump.src.config.MoveIconSources")
  local char = charBytes()
  local palette = paletteBytes()
  local cell = G2dBankFixture.cellBank({ { { x = 0, y = 0, tile = 0, pal = 0 } } })
  local anim = G2dBankFixture.animBank({ 0 })
  local members = {}
  for memberId = 0, 246 do
    members[memberId + 1] = char
  end
  members[MoveIconSources.shared.palette + 1] = palette
  members[MoveIconSources.shared.cell + 1] = cell
  members[MoveIconSources.shared.animation + 1] = anim
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function moveIconsFamilies()
  local Menus = require("romdump.src.build.recipes.Menus")
  local families = {}
  for _, family in ipairs(Menus.families({ id = "heartgold" })) do
    if family.name == "move-icons" or family.name:sub(1, 11) == "move-icons." then
      families[#families + 1] = family
    end
  end
  assert(#families > 1, "move-icons recipe leaves are missing")
  return families
end

local function fixtureNdsBytes(narcBytes)
  local tree = { files = {}, dirs = {} }
  local node = tree
  for _, segment in ipairs({ "a", "0", "0" }) do
    local found
    for _, candidate in ipairs(node.dirs) do
      if candidate.name == segment then
        found = candidate
        break
      end
    end
    if found == nil then
      found = { name = segment, files = {}, dirs = {} }
      node.dirs[#node.dirs + 1] = found
    end
    node = found
  end
  node.files[#node.files + 1] = { name = "8", content = narcBytes }
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-move-icons")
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
  return assert(result, "synthetic NDS should open"), sha1
end

function T.move_icons_recipe_publishes_the_current_cache_contract()
  local runtime = require("portemon.runtime")
  local MoveIconCache = require("libs.assets.src.MoveIconCache")
  local MoveIconAssetSchema = require("libs.assets.src.MoveIconAssetSchema")
  local MoveIconAssetCompiler = require("romdump.src.digest.ui.MoveIconAssetCompiler")
  local narcBytes = moveIconsNarc()
  local romBytes = fixtureNdsBytes(narcBytes)
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(MoveIconAssetCompiler.compile(oracleFs))
  Assert.isTrue(pcall(MoveIconAssetSchema.assertManifest, oracle.manifest), "the Lua oracle manifest passes the schema")
  oracleFs:close()

  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = "move-icons.nds", format = "nds",
  }, {{
    id = "move-icons-fixture", label = "Move icons fixture",
    displayName = "Synthetic move icons source", sha1 = sha1,
    gameCode = "IPKE", expectedSize = #romBytes,
  }}, "move-icons-fixture")
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "synthetic source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "source admission settles")
    love.timer.sleep(0.001)
  end
  local families = moveIconsFamilies()
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request("move-icons")
  Assert.isNil(phase1, "move-icons waits for its leaf projections before finalizing")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["move-icons.source-facts"], "phase one surfaces the source-facts leaf")
  Assert.isTrue(prerequisiteFamilies["move-icons.type-normal"], "phase one surfaces a type icon leaf")
  Assert.isTrue(prerequisiteFamilies["move-icons.category-physical"], "phase one surfaces a category icon leaf")
  Assert.isNil(prerequisiteFamilies["source-plan"], "move-icons has no source-plan gate")
  Assert.equal(#prerequisites, 22, "phase one surfaces exactly the icon and source-facts leaves")
  for _, family in ipairs(families) do
    if family.name ~= "move-icons" then
      local leafRequest = assert(plan:request(family.name), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      Assert.isTrue(plan:adoptResult(reference(family.name), metadata), "leaf projection adopts: " .. family.name)
    end
  end
  local phase2 = assert(plan:request("move-icons"), "move-icons finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "move-icons" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the move-icons finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the move-icons root carries its finalize payload")
  local dependsFamilies = {}
  for _, dependency in ipairs(finalizeJob.depends) do
    dependsFamilies[dependency.family] = true
  end
  Assert.isTrue(dependsFamilies["move-icons.type-normal"], "the finalizer depends on a type icon leaf")
  Assert.isTrue(dependsFamilies["move-icons.source-facts"], "the finalizer depends on the source-facts leaf")
  Assert.equal(#finalizeJob.depends, 22, "the finalizer depends on every move-icons leaf and nothing else")
  awaitReady(session, session:request({
    roots = { reference("move-icons") },
    jobs = { {
      family = "move-icons",
      selector = {},
      depends = finalizeJob.depends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted = assert(cache:loadLua(MoveIconCache.manifestPath()), "native move-icons recipe publishes manifest bytes")
  Assert.deepEqual(emitted, oracle.manifest, "native move-icons manifest matches the Lua oracle")
  local emittedProvenance =
    assert(cache:loadLua(MoveIconCache.provenancePath()), "native move-icons recipe publishes provenance bytes")
  Assert.deepEqual(emittedProvenance, oracle.provenance, "native move-icons provenance matches the Lua oracle")
  Assert.equal(cache:read(MoveIconCache.markerPath()), oracle.marker, "native move-icons marker matches the Lua oracle")
  for _, path in ipairs(MoveIconCache.referencedPaths(emitted)) do
    Assert.notNil(cache:read(path), "native move-icons publishes image " .. path)
  end
  for _, path in ipairs(MoveIconCache.referencedPaths(oracle.manifest)) do
    Assert.equal(cache:read(path), oracle.assets[path], "native move-icons image matches the oracle: " .. path)
  end
  Assert.isTrue(MoveIconCache.isReady(cache, oracle.marker), "the current MoveIconCache accepts the native bundle")
  producer:shutdown()
end

function T.production_plan_registers_the_move_icons_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local MoveIconCache = require("libs.assets.src.MoveIconCache")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("4", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local byName = {}
  for _, family in ipairs(profileData.families) do
    byName[family.name] = family
  end
  local family = assert(byName["move-icons"], "ProductionPlan owns the move-icons family")
  Assert.equal(family.operation, "emit.bundle")
  Assert.equal(family.outputs.manifest.path, MoveIconCache.manifestPath())
  Assert.equal(family.outputs.provenance.path, MoveIconCache.provenancePath())
  Assert.equal(family.outputs.marker.path, MoveIconCache.markerPath())
  local typeLeaf = assert(byName["move-icons.type-normal"], "move-icons type leaf is registered")
  Assert.equal(typeLeaf.operation, "nitro.g2d.cell")
  Assert.equal(typeLeaf.outputs.image.path, MoveIconCache.assetDir() .. "/type-normal.g4im")
  local categoryLeaf = assert(byName["move-icons.category-physical"], "move-icons category leaf is registered")
  Assert.equal(categoryLeaf.operation, "nitro.g2d.cell")
  Assert.equal(categoryLeaf.outputs.image.path, MoveIconCache.assetDir() .. "/category-physical.g4im")
  local factsLeaf = assert(byName["move-icons.source-facts"], "move-icons source-facts leaf is registered")
  Assert.equal(factsLeaf.operation, "hgss.source_facts")
  local plan = ProductionPlan.create("heartgold")
  local pending, prerequisites = plan:request("move-icons")
  Assert.isNil(pending, "move-icons waits for its leaf projections before finalizing")
  Assert.equal(#prerequisites, 22, "move-icons phase one surfaces exactly its leaves")
  for _, prerequisite in ipairs(prerequisites) do
    Assert.isTrue(prerequisite.family ~= "source-plan", "move-icons carries no source-plan prerequisite")
  end
end

return { metadata = { capabilities = {} }, tests = T }
