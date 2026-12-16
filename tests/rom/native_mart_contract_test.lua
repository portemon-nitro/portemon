-- Byte-backed acceptance for the mart family. Synthetic shop, resdat, and
-- message NARCs carry every member the Lua oracle consumes; the Lua recipe
-- leaves plus the emit.bundle root must publish a bundle deep-equal to
-- MartAssetCompiler over the same bytes with reader parity.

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
    entries[#entries + 1] = u16(word)
  end
  return container("RCSN", {
    block("SCRN", u16(width) .. u16(height) .. u32(0) .. u32(count * 2) .. table.concat(entries)),
  })
end

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-mart-contract",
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

local function awaitFailed(session, ticket, label)
  local deadline = love.timer.getTime() + 30
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      Assert.equal(observation.state, "failed", label .. " must settle failed, not pending")
      return observation
    end
    Assert.isTrue(love.timer.getTime() < deadline, label .. " must settle")
    love.timer.sleep(0.001)
  end
end

local GLYPH_A, GLYPH_B, GLYPH_C = 0x012B, 0x012C, 0x012D
local EOS = 0xFFFF

local function roleMessages()
  local MartSources = require("romdump.src.config.MartSources")
  local messages = {}
  for index = 0, 49 do
    messages[index + 1] = { GLYPH_A, GLYPH_B, EOS }
  end
  for role, messageIndex in pairs(MartSources.messages.roles) do
    local units = { GLYPH_A }
    for _, binding in ipairs(MartSources.messages.bindings[role] or {}) do
      units[#units + 1] = 0xFFFE
      units[#units + 1] = 0x0100 + binding.variable
      units[#units + 1] = #binding.args
      for _, argument in ipairs(binding.args) do
        units[#units + 1] = argument
      end
      units[#units + 1] = GLYPH_B
    end
    if role == "itemReceived" then
      units[#units + 1] = 0xFFFE
      units[#units + 1] = MartSources.messages.transactionReceivedControl
      units[#units + 1] = 0
    end
    units[#units + 1] = EOS
    messages[messageIndex + 1] = units
  end
  return messages
end

local function plainMessages(count, first, second)
  local messages = {}
  for index = 0, count - 1 do
    messages[index + 1] = { first, second, EOS }
  end
  return messages
end

local function messagesNarc()
  local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
  local members = {}
  for memberId = 0, 737 do
    members[memberId + 1] = "\0"
  end
  members[434 + 1] = FieldMessageBank.encodeForTests(plainMessages(49, GLYPH_A, GLYPH_C), 0x1234)
  members[435 + 1] = FieldMessageBank.encodeForTests(roleMessages(), 0x1234)
  members[737 + 1] = FieldMessageBank.encodeForTests(plainMessages(260, GLYPH_B, GLYPH_C), 0x1234)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function shopNarc()
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local members = {}
  for memberId = 0, 25 do
    members[memberId + 1] = "\0"
  end
  members[0 + 1] = charFile(64)
  members[1 + 1] = paletteFile(16)
  members[2 + 1] = screenFile(256, 192, 0)
  members[3 + 1] = screenFile(256, 192, 0)
  members[15 + 1] = paletteFile(16)
  members[16 + 1] = charFile(64)
  members[17 + 1] = screenFile(256, 192, 0)
  members[18 + 1] = screenFile(256, 192, 0)
  members[19 + 1] = screenFile(256, 192, 0)
  members[20 + 1] = screenFile(256, 192, 0)
  members[22 + 1] = paletteFile(32)
  members[23 + 1] = charFile(16)
  local cells = {}
  for _ = 1, 24 do
    cells[#cells + 1] = { { x = 0, y = 0, tile = 0, pal = 0 } }
  end
  members[24 + 1] = G2dBankFixture.cellBank(cells)
  local anims = {}
  for _ = 1, 20 do
    anims[#anims + 1] = { frames = { { cell = 0, duration = 2 } }, playMode = 1 }
  end
  members[25 + 1] = G2dBankFixture.animBank(anims)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function resdatNarc()
  local members = {}
  for memberId = 0, 88 do
    members[memberId + 1] = "\0"
  end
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
  put({ "a", "0", "6" }, "0", shopNarc())
  put({ "a", "1", "7" }, "5", resdatNarc())
  put({ "a", "0", "2" }, "7", messagesNarc())
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-mart")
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

local function martFamilies()
  local Menus = require("romdump.src.build.recipes.Menus")
  local families = {}
  for _, family in ipairs(Menus.families({ id = "heartgold" })) do
    if family.name == "mart" or family.name:sub(1, 5) == "mart." then
      families[#families + 1] = family
    end
  end
  assert(#families > 1, "mart recipe leaves are missing")
  return families
end

local function syntheticSourcePlan()
  local generationKey = string.rep("a", 40)
  return {
    mapIds = { 0 },
    messageBankIds = { 3 },
    cells = { { matrixMemberId = 3, index = 0 } },
    mapCells = { { mapId = 0, cells = { { matrixMemberId = 3, index = 0 } } } },
    scriptMemberIds = { 0 },
    scriptGenerationKey = generationKey,
    scriptMarker = "script-cache-v8:" .. string.rep("b", 40) .. ":" .. generationKey,
    audioBankIds = { 700 },
    audioSequences = {
      { sequenceId = 100, symbol = "SEQ_SE_DP_SELECT", bankId = 700 },
      { sequenceId = 101, symbol = "SEQ_SE_GS_GEARCANCEL", bankId = 700 },
      { sequenceId = 102, symbol = "SEQ_SE_DP_BAG_004", bankId = 700 },
      { sequenceId = 1603, bankId = 700 },
    },
    excludedMaps = {},
  }
end

function T.mart_operation_publishes_the_current_cache_contract()
  local runtime = require("portemon.runtime")
  local MartCache = require("libs.assets.src.MartCache")
  local MartAssetCompiler = require("romdump.src.digest.ui.MartAssetCompiler")
  local MartCacheWriter = require("romdump.src.digest.ui.MartCacheWriter")
  local romBytes = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(MartAssetCompiler.compile(oracleFs))
  local backend = require("tests.support.FakeCache").new()
  local oracleCache = require("libs.storage.src.CacheFs").forVersion("heartgold", backend)
  Assert.isTrue(
    require("tests.support.ResidentArtifactFixture").publish(oracleCache, "mart", "global", function(artifact)
      return MartCacheWriter.stage(artifact, oracle)
    end),
    "the real bundle publishes"
  )
  Assert.isTrue(MartCache.isReady(oracleCache, oracle.marker), "the current cache accepts the Lua bundle")
  oracleFs:close()

  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = "mart.nds", format = "nds",
  }, {{
    id = "mart-fixture", label = "Mart fixture",
    displayName = "Synthetic mart source", sha1 = sha1,
    gameCode = "IPKE", expectedSize = #romBytes,
  }}, "mart-fixture")
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "synthetic source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "source admission settles")
    love.timer.sleep(0.001)
  end
  local families = martFamilies()
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  Assert.isTrue(plan:adopt("source-plan", syntheticSourcePlan()), "synthetic source inventory adopts")
  local phase1, prerequisites = plan:request("mart")
  Assert.isNil(phase1, "mart waits for its leaf projections before finalizing")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["items"], "phase one surfaces the item prerequisite")
  Assert.isTrue(prerequisiteFamilies["audio-catalog"], "phase one surfaces the audio catalog prerequisite")
  Assert.isTrue(prerequisiteFamilies["audio-bank"], "phase one surfaces the audio bank prerequisite")
  Assert.isTrue(prerequisiteFamilies["mart.source-facts"], "phase one surfaces the source-facts leaf")
  for _, family in ipairs(families) do
    if family.name ~= "mart" then
      local leafRequest = assert(plan:request(family.name), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      if metadata ~= nil then
        Assert.isTrue(
          plan:adoptResult(reference(family.name), metadata),
          "leaf projection adopts: " .. family.name
        )
      end
    end
  end
  local phase2 = assert(plan:request("mart"), "mart finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "mart" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the mart finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the mart root carries its finalize payload")
  local dependsFamilies = {}
  local committedDepends = {}
  for _, dependency in ipairs(finalizeJob.depends) do
    dependsFamilies[dependency.family] = true
    if dependency.family:sub(1, 5) == "mart." then
      committedDepends[#committedDepends + 1] = dependency
    end
  end
  Assert.isTrue(dependsFamilies["items"], "the finalizer depends on the item prerequisite")
  Assert.isTrue(dependsFamilies["audio-catalog"], "the finalizer depends on the audio catalog prerequisite")
  Assert.isTrue(dependsFamilies["audio-bank"], "the finalizer depends on the audio bank prerequisite")
  Assert.isTrue(dependsFamilies["mart.source-facts"], "the finalizer depends on the source-facts leaf")
  -- The synthetic fixture carries no item/audio ROM data, so the test
  -- session admits the finalizer over its committed mart leaves; the
  -- full prerequisite depends are asserted on the plan job above.
  awaitReady(session, session:request({
    roots = { reference("mart") },
    jobs = { {
      family = "mart",
      selector = {},
      depends = committedDepends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted = assert(cache:loadLua(MartCache.manifestPath()), "native mart publishes manifest")
  Assert.deepEqual(emitted, oracle.manifest, "native mart manifest matches the Lua oracle")
  local emittedCatalog = assert(cache:loadLua(MartCache.catalogPath()), "native mart publishes catalog")
  Assert.deepEqual(emittedCatalog, oracle.catalog, "native mart catalog matches the Lua oracle")
  local emittedProvenance =
    assert(cache:loadLua(MartCache.provenancePath()), "native mart publishes provenance")
  Assert.deepEqual(emittedProvenance, oracle.provenance, "native mart provenance matches the Lua oracle")
  Assert.equal(cache:read(MartCache.markerPath()), oracle.marker, "native mart marker matches")
  for _, path in ipairs(MartCache.referencedPaths(oracle.manifest)) do
    Assert.equal(cache:read(path), oracle.assets[path], "native mart image matches the oracle: " .. path)
  end
  Assert.isTrue(MartCache.isReady(cache, oracle.marker), "the current cache accepts the native bundle")
  producer:shutdown()
end

local function martSessionWithPlan(families, luaDigest)
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local romBytes = fixtureNdsBytes()
  local _, sha1 = openOracleRom(romBytes)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = "mart.nds", format = "nds",
  }, {{
    id = "mart-fixture", label = "Mart fixture",
    displayName = "Synthetic mart source", sha1 = sha1,
    gameCode = "IPKE", expectedSize = #romBytes,
  }}, "mart-fixture")
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "synthetic source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "source admission settles")
    love.timer.sleep(0.001)
  end
  local session = producer:select(profile(runtime, luaDigest, families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  Assert.isTrue(plan:adopt("source-plan", syntheticSourcePlan()), "synthetic source inventory adopts")
  return producer, session, plan
end

local function martCache(session)
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  return CacheFs.fromStore(ResidentCache.fromNative(session:store()))
end

function T.mart_leaf_failure_settles_failed_without_publishing_the_root()
  local MartCache = require("libs.assets.src.MartCache")
  local families = martFamilies()
  local siblingPath
  for _, family in ipairs(families) do
    if family.name == "mart.focus-item" then
      family.parameters.cellId = 9999
    end
    if family.name == "mart.upper-items" then
      siblingPath = family.outputs.image.path
    end
  end
  Assert.isTrue(siblingPath ~= nil, "the sibling screen leaf is registered")
  local producer, session, plan = martSessionWithPlan(families, "d" .. string.rep("5", 64))
  awaitReady(session, session:request(assert(plan:request("mart.upper-items")), "required"))
  Assert.equal(
    session:lookup(reference("mart.upper-items")).state,
    "ready",
    "the sibling leaf commits before the failing leaf runs"
  )
  local failedTicket = session:request(assert(plan:request("mart.focus-item")), "required")
  awaitFailed(session, failedTicket, "the mart leaf with an out-of-range cell")
  Assert.equal(
    session:lookup(reference("mart.upper-items")).state,
    "ready",
    "the committed sibling leaf persists after the leaf failure"
  )
  local cache = martCache(session)
  Assert.isTrue(cache:readData(siblingPath) ~= nil, "the committed sibling leaf bytes persist")
  Assert.equal(session:lookup(reference("mart")).state, "absent", "the bundle root stays absent")
  Assert.isNil(cache:read(MartCache.markerPath()), "no bundle marker is published")
  Assert.isNil(cache:loadLua(MartCache.manifestPath()), "no bundle manifest is published")
  local phase2 = plan:request("mart")
  Assert.isNil(phase2, "the plan cannot finalize while the failed leaf is unadopted")
  producer:shutdown()
end

function T.mart_manifest_validation_failure_blocks_finalizer_submission()
  local MartCache = require("libs.assets.src.MartCache")
  local families = martFamilies()
  local producer, session, plan = martSessionWithPlan(families, "d" .. string.rep("6", 64))
  for _, family in ipairs(families) do
    if family.name ~= "mart" then
      awaitReady(session, session:request(assert(plan:request(family.name)), "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      if metadata ~= nil then
        if family.name == "mart.metrics-upper" then
          metadata.imageSizes[1].width = -1
        end
        Assert.isTrue(
          plan:adoptResult(reference(family.name), metadata),
          "leaf projection adopts: " .. family.name
        )
      end
    end
  end
  local ok, err = pcall(function()
    return plan:request("mart")
  end)
  Assert.isFalse(ok, "the mart finalize manifest must fail schema validation")
  Assert.isTrue(
    tostring(err):find("violates its generated contract", 1, true) ~= nil,
    "finalize construction rejects the manifest before submission: " .. tostring(err)
  )
  Assert.equal(session:lookup(reference("mart")).state, "absent", "no bundle request is submitted")
  local cache = martCache(session)
  Assert.isNil(cache:read(MartCache.markerPath()), "no bundle marker is published")
  Assert.isNil(cache:loadLua(MartCache.manifestPath()), "no bundle manifest is published")
  producer:shutdown()
end

function T.production_plan_registers_the_mart_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local MartCache = require("libs.assets.src.MartCache")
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
  local family = assert(byName["mart"], "ProductionPlan owns the mart family")
  Assert.equal(family.operation, "emit.bundle")
  local distinct = 0
  for _ in pairs(byName) do
    distinct = distinct + 1
  end
  Assert.equal(distinct, #profileData.families, "family names are unique")
  Assert.equal(family.outputs.manifest.path, MartCache.manifestPath())
  Assert.equal(family.outputs.catalog.path, MartCache.catalogPath())
  Assert.equal(family.outputs.provenance.path, MartCache.provenancePath())
  Assert.equal(family.outputs.marker.path, MartCache.markerPath())
  local leaves = {
    ["mart.upper-items"] = "nitro.g2d.screen",
    ["mart.lower-quantity"] = "nitro.g2d.screen",
    ["mart.browse-0-overlay"] = "nitro.g2d.screen",
    ["mart.browse-0"] = "raster.compose",
    ["mart.focus-item"] = "nitro.g2d.cell",
    ["mart.control-confirm-normal"] = "nitro.g2d.cell",
    ["mart.animation-selection-entry"] = "nitro.g2d.animation",
    ["mart.metrics-upper"] = "raster.metrics",
    ["mart.metrics-lower"] = "raster.metrics",
    ["mart.palette"] = "nitro.g2d.palette",
    ["mart.messages"] = "hgss.message_entries",
    ["mart.messages-seals"] = "hgss.message_entries",
    ["mart.messages-decorations"] = "hgss.message_entries",
    ["mart.source-facts"] = "hgss.source_facts",
  }
  for name, operation in pairs(leaves) do
    local leaf = assert(byName[name], "mart leaf is registered: " .. name)
    Assert.equal(leaf.operation, operation, "mart leaf operation: " .. name)
  end
  local plan = ProductionPlan.create("heartgold")
  local pending, prerequisites = plan:request("mart")
  Assert.isNil(pending, "mart waits for the source inventory")
  Assert.deepEqual(prerequisites, { { family = "source-plan", selector = {} } })
  Assert.isTrue(plan:adopt("source-plan", syntheticSourcePlan()), "synthetic source inventory adopts")
  local phase1, phase1Prerequisites = plan:request("mart")
  Assert.isNil(phase1, "mart waits for adopted leaf projections")
  local families = {}
  for _, prerequisite in ipairs(phase1Prerequisites) do
    families[prerequisite.family] = true
  end
  Assert.isTrue(families["items"], "phase one keeps the item prerequisite")
  Assert.isTrue(families["audio-catalog"], "phase one keeps the audio catalog prerequisite")
  Assert.isTrue(families["audio-bank"], "phase one keeps the audio bank prerequisite")
  Assert.isTrue(families["mart.messages"], "phase one surfaces the message leaf")
end

return { metadata = { capabilities = {} }, tests = T }
