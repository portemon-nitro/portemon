-- Byte-backed acceptance for the pc family. Synthetic storage, mailbox,
-- stationery, photo-album, font, touch-subwindow, list-menu, and message
-- NARCs carry every member the Lua oracle consumes; the Lua recipe over
-- generic native operations must publish a bundle deep-equal to
-- PcAssetCompiler over the same bytes with reader parity.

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

-- Stationery write char: tile 0 row 0 carries pixel values 2..6 for the
-- five highlight entries, tile 1 is the solid backdrop tile.
local function stationeryCharFile()
  local tiles = {}
  tiles[#tiles + 1] = string.char(0x32, 0x54, 0x62, 0x32) .. string.rep(string.char(0x11), 28)
  tiles[#tiles + 1] = string.rep(string.char(0x11), 32)
  tiles[#tiles + 1] = string.rep(string.char(0), 64)
  return container("RGCN", {
    block(
      "CHAR",
      u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0) .. u32(128) .. u32(0x18) .. table.concat(tiles)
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

-- Member 69 palette: bank 2 is one silhouette colour (the selection
-- outline audit requires entries 1..15 of the bank to agree).
local function outlinePaletteFile()
  local colors = {}
  for slot = 0, 47 do
    if slot >= 32 then
      colors[#colors + 1] = u16(0x1234)
    else
      colors[#colors + 1] = u16((slot * 733 + 41) % 0x8000)
    end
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
    versionId = "native-pc-contract",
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

local GLYPH_B, GLYPH_O, GLYPH_X = 0x012C, 0x0139, 0x0142
local DIGIT_0 = 0x0121
local EOS = 0xFFFF

local function plainMessages(count)
  local messages = {}
  for index = 0, count - 1 do
    messages[index + 1] = { GLYPH_B, GLYPH_O, EOS }
  end
  return messages
end

local function boxLabelMessages()
  local messages = {}
  for label = 1, 18 do
    messages[label] = { GLYPH_B, GLYPH_O, GLYPH_X, DIGIT_0 + math.floor(label / 10), DIGIT_0 + label % 10, EOS }
  end
  return messages
end

local function messagesNarc()
  local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
  local members = {}
  for memberId = 0, 300 do
    members[memberId + 1] = "\0"
  end
  members[0 + 1] = FieldMessageBank.encodeForTests(plainMessages(4), 0x1234)
  members[24 + 1] = FieldMessageBank.encodeForTests(boxLabelMessages(), 0x1234)
  members[25 + 1] = FieldMessageBank.encodeForTests(plainMessages(2), 0x1234)
  members[232 + 1] = FieldMessageBank.encodeForTests(plainMessages(2), 0x1234)
  members[233 + 1] = FieldMessageBank.encodeForTests(plainMessages(4), 0x1234)
  members[279 + 1] = FieldMessageBank.encodeForTests(plainMessages(2), 0x1234)
  members[300 + 1] = FieldMessageBank.encodeForTests(plainMessages(2), 0x1234)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function blankMembers(count)
  local members = {}
  for memberId = 0, count - 1 do
    members[memberId + 1] = "\0"
  end
  return members
end

local function cellBank(count)
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local cells = {}
  for _ = 1, count do
    cells[#cells + 1] = { { x = 0, y = 0, tile = 0, pal = 0 } }
  end
  return G2dBankFixture.cellBank(cells)
end

local function animBank(count)
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local anims = {}
  for _ = 1, count do
    anims[#anims + 1] = { frames = { { cell = 0, duration = 2 } }, playMode = 1 }
  end
  return G2dBankFixture.animBank(anims)
end

local function storageNarc()
  local members = blankMembers(87)
  members[0 + 1] = screenFile(256, 192, 0)
  members[1 + 1] = charFile(64)
  members[2 + 1] = screenFile(256, 192, 0)
  members[3 + 1] = charFile(64)
  members[4 + 1] = paletteFile(48)
  members[5 + 1] = screenFile(256, 192, 0)
  members[6 + 1] = charFile(64)
  members[7 + 1] = paletteFile(48)
  members[8 + 1] = screenFile(256, 192, 0)
  members[9 + 1] = screenFile(256, 192, 0)
  members[10 + 1] = screenFile(256, 192, 0)
  members[11 + 1] = screenFile(256, 48, 0)
  members[12 + 1] = screenFile(256, 56, 0)
  members[13 + 1] = screenFile(256, 192, 0)
  members[14 + 1] = charFile(128)
  members[15 + 1] = screenFile(256, 192, 0)
  for ordinal = 0, 23 do
    members[16 + ordinal + 1] = charFile(4)
    members[40 + ordinal + 1] = paletteFile(16)
  end
  members[64 + 1] = charFile(24)
  members[65 + 1] = paletteFile(32)
  members[66 + 1] = charFile(64)
  members[67 + 1] = cellBank(16)
  members[68 + 1] = animBank(15)
  members[69 + 1] = outlinePaletteFile()
  members[70 + 1] = charFile(16)
  members[71 + 1] = paletteFile(16)
  members[74 + 1] = charFile(16)
  members[75 + 1] = paletteFile(48)
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  members[76 + 1] = G2dBankFixture.cellBank({
    {
      { x = -12, y = -12, tile = 0, pal = 0 },
      { x = 4, y = -12, tile = 4, pal = 0 },
      { x = -12, y = 4, tile = 6, pal = 0 },
      { x = 4, y = 4, tile = 8, pal = 0 },
    },
  })
  members[85 + 1] = screenFile(256, 72, 0)
  members[86 + 1] = screenFile(96, 80, 0)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function mailboxNarc()
  local members = blankMembers(11)
  members[0 + 1] = screenFile(256, 192, 0)
  members[1 + 1] = charFile(64)
  members[2 + 1] = paletteFile(16)
  members[4 + 1] = screenFile(256, 192, 0)
  members[5 + 1] = charFile(64)
  members[6 + 1] = paletteFile(16)
  members[7 + 1] = charFile(64)
  members[8 + 1] = cellBank(4)
  members[9 + 1] = animBank(6)
  members[10 + 1] = paletteFile(16)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function stationeryNarc()
  local members = blankMembers(37)
  for stationeryType = 0, 11 do
    members[stationeryType + 1] = paletteFile(64)
    members[12 + stationeryType + 1] = stationeryCharFile()
    members[24 + stationeryType + 1] = screenFile(256, 192, 0)
  end
  members[36 + 1] = screenFile(256, 192, 2)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function photoAlbumNarc()
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local members = blankMembers(13)
  members[0 + 1] = paletteFile(16)
  members[1 + 1] = charFile(64)
  members[2 + 1] = cellBank(4)
  local anims = {}
  local frameCounts = { 2, 2, 2, 2, 1, 1, 1, 1, 1, 1 }
  local first = true
  for _, count in ipairs(frameCounts) do
    local frames = {}
    for _ = 1, count do
      frames[#frames + 1] = { cell = 0, duration = first and 12 or 1 }
      first = false
    end
    anims[#anims + 1] = { frames = frames, playMode = 1 }
  end
  members[3 + 1] = G2dBankFixture.animBank(anims)
  members[4 + 1] = paletteFile(16)
  members[5 + 1] = charFile(64)
  members[6 + 1] = screenFile(256, 192, 0)
  members[9 + 1] = charFile(64)
  members[10 + 1] = screenFile(256, 192, 0)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function fontNarc()
  local members = blankMembers(11)
  members[5 + 1] = charFile(16)
  members[7 + 1] = paletteFile(16)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function touchNarc()
  local members = blankMembers(10)
  members[0 + 1] = paletteFile(32)
  members[1 + 1] = charFile(64)
  for button = 0, 3 do
    members[2 + button + 1] = screenFile(48, 32, 0)
  end
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function listMenuNarc()
  local members = { paletteFile(16), charFile(4) }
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
  put({ "a", "0", "1" }, "9", storageNarc())
  put({ "a", "2", "5" }, "0", mailboxNarc())
  put({ "a", "0", "7" }, "9", stationeryNarc())
  put({ "a", "1", "7" }, "1", photoAlbumNarc())
  put({ "a", "0", "1" }, "6", fontNarc())
  put({ "a", "1", "5" }, "2", touchNarc())
  put({ "a", "0", "2" }, "7", messagesNarc())
  put({ "a", "1", "6" }, "5", listMenuNarc())
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-pc")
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

local function pcFamilies()
  local Menus = require("romdump.src.build.recipes.Menus")
  local families = {}
  for _, family in ipairs(Menus.families({ id = "heartgold" })) do
    if family.name == "pc" or family.name:sub(1, 3) == "pc." then
      families[#families + 1] = family
    end
  end
  Assert.isTrue(#families > 1, "pc recipe leaves are missing")
  return families
end

function T.pc_operation_publishes_the_current_cache_contract()
  local runtime = require("portemon.runtime")
  local PcCache = require("libs.assets.src.PcCache")
  local PcAssetCompiler = require("romdump.src.digest.ui.PcAssetCompiler")
  local PcCacheWriter = require("romdump.src.digest.ui.PcCacheWriter")
  local romBytes = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(PcAssetCompiler.compile(oracleFs))
  local backend = require("tests.support.FakeCache").new()
  local oracleCache = require("libs.storage.src.CacheFs").forVersion("heartgold", backend)
  Assert.isTrue(
    require("tests.support.ResidentArtifactFixture").publish(oracleCache, "pc", "global", function(artifact)
      return PcCacheWriter.stage(artifact, oracle)
    end),
    "the real bundle publishes"
  )
  local oracleMarker = PcCache.marker(oracle.provenance.versionRomSha1, oracle.dependencyHash)
  Assert.isTrue(PcCache.isReady(oracleCache, oracleMarker), "the current cache accepts the Lua bundle")
  oracleFs:close()

  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = "pc.nds", format = "nds",
  }, {{
    id = "pc-fixture", label = "PC fixture",
    displayName = "Synthetic pc source", sha1 = sha1,
    gameCode = "IPKE", expectedSize = #romBytes,
  }}, "pc-fixture")
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "synthetic source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "source admission settles")
    love.timer.sleep(0.001)
  end
  local families = pcFamilies()
  local session =
    producer:select(profile(runtime, "d" .. string.rep("4", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request("pc")
  Assert.isNil(phase1, "pc waits for its leaf projections before finalizing")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["pc.source-facts-storage"], "phase one surfaces the storage facts leaf")
  Assert.isTrue(prerequisiteFamilies["pc.messages-24"], "phase one surfaces a message leaf")
  Assert.isTrue(prerequisiteFamilies["pc.stationery-highlights-0"], "phase one surfaces a highlights leaf")
  Assert.isTrue(prerequisiteFamilies["field-font"], "phase one surfaces the baseline font edge")
  Assert.isTrue(prerequisiteFamilies["items"], "phase one surfaces the baseline items edge")
  Assert.isTrue(prerequisiteFamilies["mon-catalog"], "phase one surfaces the baseline mon-catalog edge")
  Assert.isNil(prerequisiteFamilies["source-plan"], "pc has no source-plan gate")
  Assert.equal(#prerequisites, #families - 1 + 3, "phase one surfaces exactly the leaves plus baseline edges")
  for _, family in ipairs(families) do
    if family.name ~= "pc" then
      local leafRequest = assert(plan:request(family.name), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      if metadata ~= nil then
        Assert.isTrue(plan:adoptResult(reference(family.name), metadata), "leaf projection adopts: " .. family.name)
      end
    end
  end
  local phase2 = assert(plan:request("pc"), "pc finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "pc" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the pc finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the pc root carries its finalize payload")
  local dependsFamilies, committedDepends = {}, {}
  for _, dependency in ipairs(finalizeJob.depends) do
    dependsFamilies[dependency.family] = true
    if dependency.family:sub(1, 3) == "pc." then
      committedDepends[#committedDepends + 1] = dependency
    end
  end
  Assert.isTrue(dependsFamilies["field-font"], "the finalizer depends on the baseline font edge")
  Assert.isTrue(dependsFamilies["items"], "the finalizer depends on the baseline items edge")
  Assert.isTrue(dependsFamilies["mon-catalog"], "the finalizer depends on the baseline mon-catalog edge")
  Assert.isTrue(dependsFamilies["pc.source-facts-storage"], "the finalizer depends on the facts leaves")
  Assert.equal(#finalizeJob.depends, #families - 1 + 3, "the finalizer depends on every leaf plus baseline edges")
  -- The synthetic fixture carries no field-font/items/mon-catalog ROM
  -- data, so the test session admits the finalizer over its committed
  -- pc leaves; the full prerequisite depends are asserted above.
  awaitReady(session, session:request({
    roots = { reference("pc") },
    jobs = { {
      family = "pc",
      selector = {},
      depends = committedDepends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted = assert(cache:loadLua(PcCache.manifestPath()), "native pc publishes manifest")
  Assert.deepEqual(emitted, oracle.manifest, "native pc manifest matches the Lua oracle")
  local emittedProvenance =
    assert(cache:loadLua(PcCache.provenancePath()), "native pc publishes provenance")
  Assert.deepEqual(emittedProvenance, oracle.provenance, "native pc provenance matches the Lua oracle")
  Assert.equal(cache:read(PcCache.markerPath()), oracleMarker, "native pc marker matches")
  for _, path in ipairs(PcCache.referencedPaths(oracle.manifest)) do
    Assert.equal(cache:read(path), oracle.assets[path], "native pc image matches the oracle: " .. path)
  end
  Assert.isTrue(PcCache.isReady(cache, oracleMarker), "the current cache accepts the native bundle")
  producer:shutdown()
end

function T.production_plan_registers_the_pc_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local PcCache = require("libs.assets.src.PcCache")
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
  local family = assert(byName["pc"], "ProductionPlan owns the pc family")
  Assert.equal(family.operation, "emit.bundle")
  local distinct = 0
  for _ in pairs(byName) do
    distinct = distinct + 1
  end
  Assert.equal(distinct, #profileData.families, "family names are unique")
  Assert.equal(family.outputs.manifest.path, PcCache.manifestPath())
  Assert.equal(family.outputs.provenance.path, PcCache.provenancePath())
  Assert.equal(family.outputs.marker.path, PcCache.markerPath())
  local leaves = {
    ["pc.screen-storage-boxPane"] = "nitro.g2d.screen",
    ["pc.metrics-screens"] = "raster.metrics",
    ["pc.tiles-wallpaper-gap"] = "nitro.g2d.tiles",
    ["pc.list-menu-tiles"] = "nitro.g2d.tiles",
    ["pc.box-thumbnail-0"] = "nitro.g2d.tile_grid",
    ["pc.swatch-art-0"] = "nitro.g2d.cell",
    ["pc.sprite-arrow-left"] = "nitro.g2d.animation",
    ["pc.mailbox-animation-0"] = "nitro.g2d.animation",
    ["pc.photo-animation-0"] = "nitro.g2d.animation",
    ["pc.stationery-write-bg-0"] = "raster.compose",
    ["pc.stationery-backdrop-0"] = "nitro.g2d.tiles",
    ["pc.stationery-highlights-0"] = "raster.indexed_highlights",
    ["pc.palette-swatches"] = "nitro.g2d.palette",
    ["pc.messages-24"] = "hgss.message_entries",
    ["pc.source-facts-storage"] = "hgss.source_facts",
    ["pc.source-facts-messages"] = "hgss.source_facts",
  }
  for name, operation in pairs(leaves) do
    local leaf = assert(byName[name], "pc leaf is registered: " .. name)
    Assert.equal(leaf.operation, operation, "pc leaf operation: " .. name)
  end
  -- Two-phase request: leaves plus the preserved baseline edges, with
  -- no source-plan gate.
  local pending, prerequisites = plan:request("pc")
  Assert.isNil(pending, "pc waits for its leaf projections before finalizing")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["field-font"], "pc keeps the baseline font edge")
  Assert.isTrue(prerequisiteFamilies["items"], "pc keeps the baseline items edge")
  Assert.isTrue(prerequisiteFamilies["mon-catalog"], "pc keeps the baseline mon-catalog edge")
  Assert.isNil(prerequisiteFamilies["source-plan"], "pc carries no source-plan prerequisite")
end

return { metadata = { capabilities = {} }, tests = T }
