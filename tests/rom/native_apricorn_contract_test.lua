-- Byte-backed acceptance for the apricorn-box family. Synthetic background,
-- resdat, and action-menu NARCs carry every member the Lua oracle consumes;
-- the Lua recipe leaves plus the emit.bundle root must publish a bundle
-- deep-equal to ApricornBoxAssetCompiler over the same bytes with reader parity.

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

local function charFile(tileCount)
  local tiles = {}
  for index = 1, tileCount * 32 do
    tiles[#tiles + 1] = string.char((index * 7) % 256)
  end
  return container("RGCN", {
    block(
      "CHAR",
      u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0) .. u32(tileCount * 32) .. u32(0x18)
        .. table.concat(tiles)
    ),
  })
end

local function paletteFile(colorCount)
  local colors = {}
  for slot = 0, colorCount - 1 do
    colors[#colors + 1] = u16((slot * 733 + 41) % 0x8000)
  end
  colors = table.concat(colors)
  local payload = "TTLP" .. u32(24 + #colors) .. u32(3) .. u32(0) .. u32(#colors) .. u32(16) .. colors
  return "RLCN" .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #payload) .. u16(0x10) .. u16(1) .. payload
end

local function screenFile(width, height, palette)
  local count = (width / 8) * (height / 8)
  local entries = {}
  local word = (palette or 0) * 4096
  for _ = 1, count do
    entries[#entries + 1] = u16(word % 65536) .. u16(math.floor(word / 65536))
  end
  return container("RCSN", {
    block("SCRN", u16(width) .. u16(height) .. u32(0) .. u32(count * 2) .. table.concat(entries)),
  })
end

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-apricorn-contract",
    romSha1 = romSha1 or string.rep("c", 40),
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
  local deadline = love.timer.getTime() + 30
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

local function animationBank()
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local anims = {}
  for index = 0, 31 do
    if index >= 9 and index <= 15 then
      anims[#anims + 1] = { frames = { { cell = 0, duration = 2 } }, playMode = 2 }
    else
      anims[#anims + 1] = { frames = { { cell = 0, duration = 2 } }, playMode = 1 }
    end
  end
  return G2dBankFixture.animBank(anims)
end

local function backgroundsNarc()
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local members = {}
  members[0 + 1] = paletteFile(16)
  members[1 + 1] = charFile(64)
  members[2 + 1] = screenFile(256, 192, 0)
  members[3 + 1] = paletteFile(160)
  members[4 + 1] = charFile(64)
  members[5 + 1] = screenFile(256, 192, 0)
  members[6 + 1] = screenFile(256, 192, 0)
  members[7 + 1] = paletteFile(16)
  members[8 + 1] = charFile(4)
  members[9 + 1] = G2dBankFixture.cellBank({ { { x = 0, y = 0, tile = 0, pal = 0 } } })
  members[10 + 1] = animationBank()
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function resourceList(fileId)
  -- One row selecting archive 220 member fileId, then the sentinel row.
  local parts = { u32(1) }
  parts[#parts + 1] = u32(220) .. u32(fileId) .. u32(0) .. u32(0) .. u32(220) .. u32(220)
  for _ = 1, 6 do
    parts[#parts + 1] = u32(0xFFFFFFFE)
  end
  return table.concat(parts)
end

local function resdatNarc()
  local members = {}
  for memberId = 0, 76 do
    members[memberId + 1] = "\0"
  end
  members[16 + 1] = resourceList(10)
  members[17 + 1] = resourceList(9)
  members[18 + 1] = resourceList(8)
  members[19 + 1] = resourceList(7)
  members[76 + 1] = u32(0) .. u32(0) .. u32(0) .. u32(0) .. u32(0xFFFFFFFF) .. u32(0xFFFFFFFF) .. u32(0) .. u32(3)
    .. string.rep(u32(0xFFFFFFFE), 8)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function actionMenuNarc()
  local members = { paletteFile(16), charFile(27) }
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function fixtureNdsBytes()
  local tree = { files = {}, dirs = {} }
  local function mkdir(path)
    local node = tree
    for _, segment in ipairs(path) do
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
    return node
  end
  local function put(path, name, content)
    local node = mkdir(path)
    node.files[#node.files + 1] = { name = name, content = content }
  end
  put({ "a", "2", "1" }, "8", backgroundsNarc())
  put({ "a", "1", "7" }, "5", resdatNarc())
  put({ "a", "1", "6" }, "5", actionMenuNarc())
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-apricorn")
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

local function apricornFamilies()
  local Menus = require("romdump.src.build.recipes.Menus")
  local families = {}
  for _, family in ipairs(Menus.families({ id = "heartgold" })) do
    if family.name == "apricorn-box" or family.name:sub(1, 9) == "apricorn." then
      families[#families + 1] = family
    end
  end
  assert(#families > 1, "apricorn recipe leaves are missing")
  return families
end

local function syntheticSourcePlan()
  local generationKey = string.rep("a", 40)
  return {
    mapIds = {},
    cells = {},
    mapCells = {},
    messageBankIds = { 21, 224 },
    scriptMemberIds = {},
    scriptGenerationKey = generationKey,
    scriptMarker = "script-cache-v8:" .. string.rep("b", 40) .. ":" .. generationKey,
    audioBankIds = {},
    audioSequences = {},
    excludedMaps = {},
  }
end

function T.apricorn_operation_publishes_the_current_cache_contract()
  local runtime = require("portemon.runtime")
  local ApricornBoxAssetCache = require("libs.assets.src.ApricornBoxAssetCache")
  local ApricornBoxAssetCompiler = require("romdump.src.digest.ui.ApricornBoxAssetCompiler")
  local ApricornBoxCacheWriter = require("romdump.src.digest.ui.ApricornBoxCacheWriter")
  local romBytes = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(ApricornBoxAssetCompiler.compile(oracleFs))
  local backend = require("tests.support.FakeCache").new()
  local oracleCache = require("libs.storage.src.CacheFs").forVersion("heartgold", backend)
  Assert.isTrue(
    require("tests.support.ResidentArtifactFixture").publish(oracleCache, "apricorn-box", "global", function(artifact)
      return ApricornBoxCacheWriter.stage(artifact, oracle)
    end),
    "the real bundle publishes"
  )
  Assert.isTrue(ApricornBoxAssetCache.isReady(oracleCache, oracle.marker), "the current cache accepts the Lua bundle")
  oracleFs:close()

  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = "apricorn.nds", format = "nds",
  }, {{
    id = "apricorn-fixture", label = "Apricorn fixture",
    displayName = "Synthetic apricorn source", sha1 = sha1,
    gameCode = "IPKE", expectedSize = #romBytes,
  }}, "apricorn-fixture")
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "synthetic source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "source admission settles")
    love.timer.sleep(0.001)
  end
  local families = apricornFamilies()
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local gated, gatePrerequisites = plan:request("apricorn-box")
  Assert.isNil(gated, "apricorn waits for the adopted source-plan")
  Assert.deepEqual(gatePrerequisites, { { family = "source-plan", selector = {} } })
  Assert.isTrue(plan:adopt("source-plan", syntheticSourcePlan()), "synthetic source inventory adopts")
  local phase1, prerequisites = plan:request("apricorn-box")
  Assert.isNil(phase1, "apricorn waits for its leaf projections before finalizing")
  local prerequisiteFamilies, prerequisiteBanks = {}, {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
    if prerequisite.family == "message-bank" then
      prerequisiteBanks[prerequisite.selector.bankId] = true
    end
  end
  Assert.isTrue(prerequisiteFamilies["apricorn.source-facts"], "phase one surfaces the source-facts leaf")
  Assert.isTrue(prerequisiteFamilies["apricorn.cursor"], "phase one surfaces the cursor leaf")
  Assert.isTrue(prerequisiteBanks[21], "phase one surfaces message bank 21")
  Assert.isTrue(prerequisiteBanks[224], "phase one surfaces message bank 224")
  Assert.equal(#prerequisites, 17, "phase one surfaces fifteen leaves and both message banks")
  for _, family in ipairs(families) do
    if family.name ~= "apricorn-box" then
      local leafRequest = assert(plan:request(family.name), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      Assert.notNil(metadata, "leaf projection exists: " .. family.name)
      Assert.isTrue(
        plan:adoptResult(reference(family.name), metadata),
        "leaf projection adopts: " .. family.name
      )
    end
  end
  local phase2 = assert(plan:request("apricorn-box"), "apricorn finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "apricorn-box" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the apricorn finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the apricorn root carries its finalize payload")
  local dependsFamilies, dependsBanks, committedDepends = {}, {}, {}
  for _, dependency in ipairs(finalizeJob.depends) do
    dependsFamilies[dependency.family] = true
    if dependency.family == "message-bank" then
      dependsBanks[dependency.selector.bankId] = true
    else
      committedDepends[#committedDepends + 1] = dependency
    end
  end
  Assert.isTrue(dependsFamilies["apricorn.cursor"], "the finalizer depends on the cursor leaf")
  Assert.isTrue(dependsFamilies["apricorn.source-facts"], "the finalizer depends on the source-facts leaf")
  Assert.isTrue(dependsBanks[21], "the finalizer depends on message bank 21")
  Assert.isTrue(dependsBanks[224], "the finalizer depends on message bank 224")
  Assert.equal(#finalizeJob.depends, 17, "the finalizer depends on every leaf and both message banks")
  -- The synthetic fixture carries no message-bank ROM data, so the test
  -- session admits the finalizer over its committed apricorn leaves; the
  -- full message-bank depends are asserted on the plan job above.
  awaitReady(session, session:request({
    roots = { reference("apricorn-box") },
    jobs = { {
      family = "apricorn-box",
      selector = {},
      depends = committedDepends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted = assert(cache:loadLua(ApricornBoxAssetCache.manifestPath()), "native apricorn publishes manifest")
  Assert.deepEqual(emitted, oracle.manifest, "native apricorn manifest matches the Lua oracle")
  local emittedProvenance =
    assert(cache:loadLua(ApricornBoxAssetCache.provenancePath()), "native apricorn publishes provenance")
  Assert.deepEqual(emittedProvenance, oracle.provenance, "native apricorn provenance matches the Lua oracle")
  Assert.equal(cache:read(ApricornBoxAssetCache.markerPath()), oracle.marker, "native apricorn marker matches")
  for _, path in ipairs(ApricornBoxAssetCache.referencedPaths(oracle.manifest)) do
    Assert.equal(cache:read(path), oracle.assets[path], "native apricorn image matches the oracle: " .. path)
  end
  Assert.isTrue(ApricornBoxAssetCache.isReady(cache, oracle.marker), "the current cache accepts the native bundle")
  producer:shutdown()
end

function T.production_plan_registers_the_apricorn_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local ApricornBoxAssetCache = require("libs.assets.src.ApricornBoxAssetCache")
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
  local family = assert(byName["apricorn-box"], "ProductionPlan owns the apricorn-box family")
  Assert.equal(family.operation, "emit.bundle")
  local distinct = 0
  for _ in pairs(byName) do
    distinct = distinct + 1
  end
  Assert.equal(distinct, #profileData.families, "family names are unique")
  Assert.equal(family.outputs.manifest.path, ApricornBoxAssetCache.manifestPath())
  Assert.equal(family.outputs.provenance.path, ApricornBoxAssetCache.provenancePath())
  Assert.equal(family.outputs.marker.path, ApricornBoxAssetCache.markerPath())
  local leaves = {
    ["apricorn.pane-upper"] = "raster.compose",
    ["apricorn.pane-lower"] = "raster.compose",
    ["apricorn.quantity-panel"] = "raster.compose",
    ["apricorn.action-menu-tiles"] = "nitro.g2d.tiles",
    ["apricorn.row-1"] = "nitro.g2d.animation",
    ["apricorn.row-metadata"] = "nitro.g2d.animation_metadata",
    ["apricorn.cursor"] = "nitro.g2d.resdat_frames",
    ["apricorn.palette-close"] = "nitro.g2d.palette",
    ["apricorn.source-facts"] = "hgss.source_facts",
  }
  for name, operation in pairs(leaves) do
    local leaf = assert(byName[name], "apricorn leaf is registered: " .. name)
    Assert.equal(leaf.operation, operation, "apricorn leaf operation: " .. name)
  end
  local cursorLeaf = assert(byName["apricorn.cursor"])
  Assert.equal(#cursorLeaf.parameters.sequences, 14, "the cursor leaf carries every selection sequence")
  Assert.equal(cursorLeaf.parameters.expectedNarcId, 220, "cursor records resolve in the backgrounds archive")
  Assert.equal(
    cursorLeaf.outputs.firstFrame.path,
    ApricornBoxAssetCache.assetDir() .. "/selection-cursor.g4im"
  )
  local plan = ProductionPlan.create("heartgold")
  local gated, gatePrerequisites = plan:request("apricorn-box")
  Assert.isNil(gated, "apricorn waits for the adopted source-plan")
  Assert.deepEqual(gatePrerequisites, { { family = "source-plan", selector = {} } })
  Assert.isTrue(plan:adopt("source-plan", syntheticSourcePlan()), "synthetic source inventory adopts")
  local pending, prerequisites = plan:request("apricorn-box")
  Assert.isNil(pending, "apricorn waits for its leaf projections before finalizing")
  Assert.equal(#prerequisites, 17, "phase one surfaces fifteen leaves and both message banks")
end

return { metadata = { capabilities = {} }, tests = T }
