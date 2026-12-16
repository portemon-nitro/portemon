-- Byte-backed acceptance for the bank keypad family. Synthetic number-entry
-- and message NARCs carry every member the Lua oracle consumes; the Lua
-- recipe leaves plus the emit.bundle root must publish a bundle
-- deep-equal to BankAssetCompiler over the same bytes with reader parity.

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
    versionId = "native-bank-contract",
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

local GLYPH_A, GLYPH_B, GLYPH_C = 0x012B, 0x012C, 0x012D
local EOS = 0xFFFF

local function labelsBank()
  local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
  local messages = {}
  for index = 0, 26 do
    messages[index + 1] = { EOS }
  end
  messages[24 + 1] = { GLYPH_A, GLYPH_B, EOS }
  messages[25 + 1] = { GLYPH_B, GLYPH_A, EOS }
  messages[26 + 1] = { GLYPH_A, GLYPH_B, GLYPH_C, EOS }
  return FieldMessageBank.encodeForTests(messages, 0x1234)
end

local function messagesNarc()
  local members = {}
  for memberId = 0, 196 do
    members[memberId + 1] = "\0"
  end
  members[196 + 1] = labelsBank()
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function animBank(count)
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local anims = {}
  for _ = 1, count do
    anims[#anims + 1] = { frames = { { cell = 0, duration = 2 } }, playMode = 1 }
  end
  return G2dBankFixture.animBank(anims)
end

local function keypadNarc()
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local members = {}
  for memberId = 0, 10 do
    members[memberId + 1] = "\0"
  end
  local cell = G2dBankFixture.cellBank({ { { x = 0, y = 0, tile = 0, pal = 0 } } })
  -- Digit glyphs: char 1, palette 0, cell 2, animation 3.
  members[1 + 1] = charFile(4)
  members[0 + 1] = paletteFile(16)
  members[2 + 1] = cell
  members[3 + 1] = animBank(11)
  -- Digit pad: char 5, palette 4, cell 6, animation 7.
  members[5 + 1] = charFile(4)
  members[4 + 1] = paletteFile(16)
  members[6 + 1] = cell
  members[7 + 1] = animBank(6)
  -- Background: palette 8, char 9, screen 10.
  members[8 + 1] = paletteFile(16)
  members[9 + 1] = charFile(64)
  members[10 + 1] = screenFile(256, 192, 0)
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
  put({ "a", "2", "3" }, "6", keypadNarc())
  put({ "a", "0", "2" }, "7", messagesNarc())
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-bank")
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

local function bankFamilies()
  local Menus = require("romdump.src.build.recipes.Menus")
  local families = {}
  for _, family in ipairs(Menus.families({ id = "heartgold" })) do
    if family.name == "bank" or family.name:sub(1, 5) == "bank." then
      families[#families + 1] = family
    end
  end
  assert(#families > 1, "bank recipe leaves are missing")
  return families
end

function T.bank_operation_publishes_the_current_cache_contract()
  local runtime = require("portemon.runtime")
  local BankCache = require("libs.assets.src.BankCache")
  local BankAssetSchema = require("libs.assets.src.BankAssetSchema")
  local BankAssetCompiler = require("romdump.src.digest.ui.BankAssetCompiler")
  local BankCacheWriter = require("romdump.src.digest.ui.BankCacheWriter")
  local romBytes = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(BankAssetCompiler.compile(oracleFs))
  Assert.isTrue(pcall(BankAssetSchema.validate, oracle.manifest), "the Lua oracle manifest passes the schema")
  local backend = require("tests.support.FakeCache").new()
  local oracleCache = require("libs.storage.src.CacheFs").forVersion("heartgold", backend)
  Assert.isTrue(
    require("tests.support.ResidentArtifactFixture").publish(oracleCache, "bank", "global", function(artifact)
      return BankCacheWriter.stage(artifact, oracle)
    end),
    "the real bundle publishes"
  )
  Assert.isTrue(BankCache.isReady(oracleCache, oracle.marker), "the current BankCache accepts the Lua bundle")
  oracleFs:close()

  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = "bank.nds", format = "nds",
  }, {{
    id = "bank-fixture", label = "Bank fixture",
    displayName = "Synthetic bank source", sha1 = sha1,
    gameCode = "IPKE", expectedSize = #romBytes,
  }}, "bank-fixture")
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "synthetic source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "source admission settles")
    love.timer.sleep(0.001)
  end
  local families = bankFamilies()
  local session =
    producer:select(profile(runtime, "d" .. string.rep("4", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request("bank")
  Assert.isNil(phase1, "bank waits for its leaf projections before finalizing")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["bank.source-facts"], "phase one surfaces the source-facts leaf")
  Assert.isTrue(prerequisiteFamilies["bank.messages"], "phase one surfaces the message leaf")
  Assert.isTrue(prerequisiteFamilies["bank.pack-atlas"], "phase one surfaces the pack leaf")
  Assert.isNil(prerequisiteFamilies["source-plan"], "bank has no source-plan gate")
  for _, family in ipairs(families) do
    if family.name ~= "bank" then
      local leafRequest = assert(plan:request(family.name), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      if metadata ~= nil then
        Assert.isTrue(plan:adoptResult(reference(family.name), metadata), "leaf projection adopts: " .. family.name)
      end
    end
  end
  local phase2 = assert(plan:request("bank"), "bank finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "bank" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the bank finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the bank root carries its finalize payload")
  local dependsFamilies = {}
  for _, dependency in ipairs(finalizeJob.depends) do
    dependsFamilies[dependency.family] = true
  end
  Assert.isTrue(dependsFamilies["bank.pack-atlas"], "the finalizer depends on the pack leaf")
  Assert.isTrue(dependsFamilies["bank.source-facts"], "the finalizer depends on the source-facts leaf")
  Assert.isTrue(dependsFamilies["bank.layer"], "the finalizer depends on the layer leaf")
  Assert.equal(#finalizeJob.depends, 19, "the finalizer depends on every bank leaf and nothing else")
  awaitReady(session, session:request({
    roots = { reference("bank") },
    jobs = { {
      family = "bank",
      selector = {},
      depends = finalizeJob.depends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted = assert(cache:loadLua(BankCache.manifestPath()), "native bank operation publishes manifest bytes")
  Assert.deepEqual(emitted, oracle.manifest, "native bank manifest matches the Lua oracle")
  local emittedProvenance =
    assert(cache:loadLua(BankCache.provenancePath()), "native bank operation publishes provenance bytes")
  Assert.deepEqual(emittedProvenance, oracle.provenance, "native bank provenance matches the Lua oracle")
  Assert.equal(cache:read(BankCache.markerPath()), oracle.marker, "native bank marker matches the Lua oracle")
  for _, path in ipairs(BankCache.referencedPaths(emitted)) do
    Assert.notNil(cache:read(path), "native bank publishes image " .. path)
  end
  for _, path in ipairs(BankCache.referencedPaths(oracle.manifest)) do
    Assert.equal(cache:read(path), oracle.assets[path], "native bank image matches the oracle: " .. path)
  end
  Assert.isTrue(BankCache.isReady(cache, oracle.marker), "the current BankCache accepts the native bundle")
  producer:shutdown()
end

function T.production_plan_registers_the_bank_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local BankCache = require("libs.assets.src.BankCache")
  local plan = ProductionPlan.create("heartgold")
  local profileData = plan:profile("d" .. string.rep("4", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local byName = {}
  for _, family in ipairs(profileData.families) do
    byName[family.name] = family
  end
  local family = assert(byName["bank"], "ProductionPlan owns the bank family")
  Assert.equal(family.operation, "emit.bundle")
  local distinct = 0
  for _ in pairs(byName) do
    distinct = distinct + 1
  end
  Assert.equal(distinct, #profileData.families, "family names are unique")
  Assert.equal(family.outputs.manifest.path, BankCache.manifestPath())
  Assert.equal(family.outputs.provenance.path, BankCache.provenancePath())
  Assert.equal(family.outputs.marker.path, BankCache.markerPath())
  local leaves = {
    ["bank.layer"] = "nitro.g2d.screen",
    ["bank.metrics-layer"] = "raster.metrics",
    ["bank.sprite-pad-3"] = "nitro.g2d.animation",
    ["bank.sprite-digit-10"] = "nitro.g2d.animation",
    ["bank.pack-atlas"] = "raster.pack",
    ["bank.messages"] = "hgss.message_entries",
    ["bank.source-facts"] = "hgss.source_facts",
  }
  for name, operation in pairs(leaves) do
    local leaf = assert(byName[name], "bank leaf is registered: " .. name)
    Assert.equal(leaf.operation, operation, "bank leaf operation: " .. name)
  end
  local layerLeaf = assert(byName["bank.layer"])
  Assert.equal(layerLeaf.outputs.image.path, BankCache.assetDir() .. "/keypad.g4im")
  local packLeaf = assert(byName["bank.pack-atlas"])
  Assert.equal(packLeaf.outputs.image.path, BankCache.assetDir() .. "/sprites.g4im")
  Assert.equal(#packLeaf.parameters.images, 16, "the pack leaf carries the ordered sprite frames")
  Assert.equal(
    packLeaf.parameters.images[1].asset.job.family,
    "bank.sprite-pad-1",
    "the first packed frame is the cursor sequence"
  )
  -- Bank has no source-plan gate and no prerequisites beyond its leaves.
  local pending, prerequisites = plan:request("bank")
  Assert.isNil(pending, "bank waits for its leaf projections before finalizing")
  Assert.equal(#prerequisites, 19, "bank phase one surfaces exactly its leaves")
  for _, prerequisite in ipairs(prerequisites) do
    Assert.isTrue(prerequisite.family ~= "source-plan", "bank carries no source-plan prerequisite")
  end
end

return { metadata = { capabilities = {} }, tests = T }
