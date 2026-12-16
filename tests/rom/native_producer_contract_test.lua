-- Native raster production through the embedded runtime and current reader.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local Schema = require("libs.script.src.Schema")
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

local function screenSources(tileIndex)
  local character = block(
    "CHAR",
    u16(8)
      .. u16(0x20)
      .. u32(3)
      .. u16(0)
      .. u16(0)
      .. u32(0)
      .. u32(64)
      .. u32(0x18)
      .. string.rep(string.char(0x11), 32)
      .. string.rep(string.char(0x22), 32)
  )
  local paletteColors = u16(0) .. u16(0x001F) .. u16(0x03E0) .. string.rep(u16(0), 14) .. u16(0x7C00) .. u16(0x03FF)
  local palette = "TTLP"
    .. u32(24 + #paletteColors)
    .. u32(3)
    .. u32(0)
    .. u32(#paletteColors)
    .. u32(16)
    .. paletteColors
  local screen = block("SCRN", u16(8) .. u16(8) .. u32(0) .. u32(2) .. u16(tileIndex))
  return container("RGCN", { character }),
    "RLCN" .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #palette) .. u16(0x10) .. u16(1) .. palette,
    container("RCSN", { screen })
end

local function signpostSources()
  local tileBytes = string.rep(string.char(0x11), 32)
  local charPayload = u16(8)
    .. u16(18 * 32)
    .. u32(3)
    .. u16(0)
    .. u16(0)
    .. u32(0)
    .. u32(18 * 32)
    .. u32(0x18)
    .. string.rep(tileBytes, 18)
  local character = container("RGCN", { block("CHAR", charPayload) })
  local paletteColors = ""
  for bank = 0, 3 do
    for slot = 0, 15 do
      paletteColors = paletteColors .. u16((bank * 5 + slot * 3) % 0x7fff)
    end
  end
  local paletteBlock = "TTLP"
    .. u32(24 + #paletteColors)
    .. u32(3)
    .. u32(0)
    .. u32(#paletteColors)
    .. u32(16)
    .. paletteColors
  local palette = "RLCN"
    .. string.char(0xff, 0xfe)
    .. u16(0x0100)
    .. u32(0x10 + #paletteBlock)
    .. u16(0x10)
    .. u16(1)
    .. paletteBlock
  return character, palette
end

local function signpostCharacter(tileCount, value)
  local tileBytes = string.rep(string.char(value), 32)
  local payload = u16(8)
    .. u16(tileCount * 32)
    .. u32(3)
    .. u16(0)
    .. u16(0)
    .. u32(0)
    .. u32(tileCount * 32)
    .. u32(0x18)
    .. string.rep(tileBytes, tileCount)
  return container("RGCN", { block("CHAR", payload) })
end

local function profile(runtime, luaDigest, families, romSha1, versionId)
  return {
    versionId = versionId or "native-producer-contract",
    romSha1 = romSha1 or string.rep("a", 40),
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

local function rasterFamily(name, imagePath, tileIndex)
  local character, palette, screen = screenSources(tileIndex)
  return {
    name = name,
    operation = "nitro.g2d.screen",
    sources = {
      character = { kind = "bytes", data = character },
      palette = { kind = "bytes", data = palette },
      screen = { kind = "bytes", data = screen },
    },
    parameters = { transparentZero = true, backdrop = false },
    outputs = { image = { kind = "file", path = imagePath } },
    size = "normal",
  }
end

local function reference(family)
  return { family = family, selector = {} }
end

local function requestJob(family)
  return { family = family, selector = {}, depends = {} }
end

local function planRefKey(ref)
  local fields = {}
  for field in pairs(ref.selector) do
    fields[#fields + 1] = field
  end
  table.sort(fields)
  local values = { ref.family }
  for _, field in ipairs(fields) do
    values[#values + 1] = field .. "=" .. tostring(ref.selector[field])
  end
  return table.concat(values, "|")
end

local function literal(value)
  local valueType = type(value)
  if valueType == "boolean" or valueType == "number" or valueType == "string" then
    return { kind = valueType, value = value }
  end
  local keys = {}
  for key in pairs(value) do
    keys[#keys + 1] = key
  end
  table.sort(keys, function(left, right)
    if type(left) ~= type(right) then
      return type(left) == "number"
    end
    return left < right
  end)
  local entries = {}
  for _, key in ipairs(keys) do
    local keyType = type(key)
    entries[#entries + 1] = {
      key = { kind = keyType, value = key },
      value = literal(value[key]),
    }
  end
  return { kind = "table", entries = entries }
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
  local deadline = love.timer.getTime() + (timeoutSeconds or 15)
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

local function putU32(bytes, offset, value)
  return bytes:sub(1, offset) .. u32(value) .. bytes:sub(offset + 5)
end

local function cameraRom(overlay)
  local overlays = {}
  for index = 1, 9 do
    overlays[index] = { content = "", ramAddress = 0x02200000, ramSize = 0 }
  end
  overlays[2] = { content = overlay, ramAddress = 0x02200000, ramSize = #overlay }
  return NdsBuilder.build({
    gameCode = "TST1",
    title = "FIELD CAMERA",
    makerCode = "00",
    overlays9 = overlays,
  })
end

local function cameraFamily(cache)
  return {
    name = "arbitrary-camera-family",
    operation = "hgss.field_camera",
    sources = { overlay = { kind = "overlay", cpu = "arm9", overlayId = 1 } },
    parameters = {
      pointerFileOffsets = { 0x532C, 0x547C },
      recordCount = 17,
      recordSize = 0x24,
      expectedTableRamAddress = 0x02206478,
    },
    outputs = {
      profiles = { kind = "file", path = cache.profilesPath() },
      provenance = { kind = "file", path = cache.provenancePath() },
      marker = { kind = "file", path = cache.markerPath() },
    },
    size = "heavy",
  }
end

local function readRaster(session, path)
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local data = assert(cache:readData(path))
  return RasterImageFormat.read(data)
end

local function treeWithFile(path, content)
  local root = { files = {}, dirs = {} }
  local parts = {}
  for part in path:gmatch("[^/]+") do
    parts[#parts + 1] = part
  end
  local parent = root
  for index = 1, #parts - 1 do
    local name = parts[index]
    local directory
    for _, candidate in ipairs(parent.dirs) do
      if candidate.name == name then
        directory = candidate
        break
      end
    end
    if directory == nil then
      directory = { name = name, files = {}, dirs = {} }
      parent.dirs[#parent.dirs + 1] = directory
    end
    parent = directory
  end
  parent.files[#parent.files + 1] = { name = parts[#parts], content = content }
  return root
end

local function namingScreenArchive()
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local cfg = FieldUiAssets.namingScreen
  local character = screenSources(0)
  local paletteColors = {}
  for slot = 0, 31 do
    paletteColors[#paletteColors + 1] = u16((slot * 71) % 0x8000)
  end
  local palettePayload = table.concat(paletteColors)
  local paletteBlock = "TTLP"
    .. u32(24 + #palettePayload)
    .. u32(3)
    .. u32(0)
    .. u32(#palettePayload)
    .. u32(16)
    .. palettePayload
  local palette = "RLCN"
    .. string.char(0xFF, 0xFE)
    .. u16(0x0100)
    .. u32(0x10 + #paletteBlock)
    .. u16(0x10)
    .. u16(1)
    .. paletteBlock
  local entries = string.rep(u16(0), 256 / 8 * (192 / 8))
  local screen = container("RCSN", {
    block("SCRN", u16(256) .. u16(192) .. u32(0) .. u32(#entries) .. entries),
  })
  local members = {}
  for memberId = 0, cfg.baseScreenMember do
    members[memberId + 1] = character
  end
  members[cfg.paletteMember + 1] = palette
  members[cfg.charMember + 1] = character
  members[cfg.baseScreenMember + 1] = screen
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xFF, 0xFE) .. archive:sub(7)
  return cfg, HgssArchives.resolve(cfg.alias, "heartgold").path, archive, character, palette, screen
end

function T.rom_file_sources_resolve_through_a_real_operation_request()
  local runtime = require("portemon.runtime")
  local character, palette, screen = screenSources(0)
  local romBytes, meta = NdsBuilder.build({
    gameCode = "TST1",
    title = "SOURCE OPERATION",
    makerCode = "00",
    tree = {
      files = {
        { name = "character.bin", content = character },
        { name = "palette.bin", content = palette },
        { name = "screen.bin", content = screen },
      },
    },
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = romBytes,
    displayName = "operation.nds",
    format = "nds",
  }, {
    {
      id = "operation-fixture",
      label = "Operation fixture",
      displayName = "Synthetic operation source",
      sha1 = sha1,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "operation-fixture")
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "synthetic source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "source admission settles")
    love.timer.sleep(0.001)
  end
  local transferred = sourceTicket:takeSource()
  local family = rasterFamily("rom-path-screen", "data/generated/native-screen/rom-path.g4im", 0)
  family.sources = {
    character = { kind = "rom_file", path = "character.bin" },
    palette = { kind = "rom_file", path = "palette.bin" },
    screen = { kind = "rom_file", path = "screen.bin" },
  }
  local session = producer:select(profile(runtime, "d" .. string.rep("3", 64), { family }, sha1), nil, "interactive")
  session:offerSource(transferred.source)
  awaitActive(session)
  local ticket = session:request({
    roots = { reference(family.name) },
    jobs = { requestJob(family.name) },
  }, "required")
  awaitReady(session, ticket)
  local raster = readRaster(session, family.outputs.image.path)
  Assert.equal(raster.width, 8, "ROM FNT path resolves to the native operation input")
  producer:shutdown()
end

function T.same_binary_production_plans_use_source_discovery_with_custom_families()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
  local FieldMessageCompiler = require("romdump.src.digest.ui.FieldMessageCompiler")
  local FieldEffectsRomFixture = require("tests.support.FieldEffectsRomFixture")
  local romBytes, meta = FieldEffectsRomFixture.build()
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local buildIdentity = runtime.info().inputDigest
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "two-plan.nds",
      format = "nds",
    },
    {
      {
        id = "two-plan-fixture",
        label = "Two-plan fixture",
        displayName = "Synthetic source plan",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "two-plan-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "two-plan source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "two-plan source admission settles")
    love.timer.sleep(0.001)
  end

  local assetContract = {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  }
  local planA = ProductionPlan.create("heartgold")
  local profileA = planA:profile("d" .. string.rep("a", 64), assetContract)
  profileA.romSha1 = sha1
  local sourcePlanFamily, messageFamily
  for _, family in ipairs(profileA.families) do
    if family.name == "source-plan" then
      sourcePlanFamily = family
    end
    if family.name == "message-bank" then
      messageFamily = family
    end
  end
  Assert.isTrue(sourcePlanFamily ~= nil, "ProductionPlan supplies source discovery")
  Assert.isTrue(messageFamily ~= nil, "ProductionPlan supplies selected message-bank compilation")
  profileA.families = { sourcePlanFamily, messageFamily }

  local characterA, paletteA, screenA = screenSources(0)
  local firstScreen = {
    name = "caller-selected-screen-a",
    operation = "nitro.g2d.screen",
    sources = {
      character = { kind = "bytes", data = characterA },
      palette = { kind = "bytes", data = paletteA },
      screen = { kind = "bytes", data = screenA },
    },
    parameters = { transparentZero = true, backdrop = false },
    outputs = { image = { kind = "file", path = "data/generated/two-plan/a.g4im" } },
    size = "normal",
  }
  local literalA = { [0] = "zero", [3] = false, label = "first", nested = { [2] = true, name = "a" } }
  local firstLiteral = {
    name = "caller-selected-literal-a",
    operation = "emit.lua_data",
    sources = {},
    parameters = { value = literal(literalA) },
    outputs = { file = { kind = "file", path = "data/generated/two-plan/a.lua" } },
    size = "normal",
  }
  profileA.families[#profileA.families + 1] = firstScreen
  profileA.families[#profileA.families + 1] = firstLiteral

  local sessionA = producer:select(profileA, nil, "interactive")
  sessionA:offerSource(sourceTicket:takeSource().source)
  awaitActive(sessionA)
  local sourcePlanRef = reference("source-plan")
  local sourceTicketA = sessionA:request({
    roots = { sourcePlanRef },
    jobs = { requestJob("source-plan") },
  }, "required")
  awaitReady(sessionA, sourceTicketA)
  local sourceInventory =
    assert(sessionA:lookup(sourcePlanRef).metadata, "first plan publishes a typed SourcePlan fact")
  Assert.isTrue(#sourceInventory.messageBankIds >= 2, "fixture source discovery selects two distinct message banks")
  Assert.isTrue(planA:adopt("source-plan", sourceInventory), "first ProductionPlan adopts native source discovery")
  local bankIdA, bankIdB = sourceInventory.messageBankIds[1], sourceInventory.messageBankIds[2]
  local bankRequestA, missingA = planA:request("message-bank", { bankId = bankIdA })
  Assert.isNil(missingA, "first plan has no missing message-bank prerequisites")
  bankRequestA.roots[#bankRequestA.roots + 1] = reference(firstScreen.name)
  bankRequestA.roots[#bankRequestA.roots + 1] = reference(firstLiteral.name)
  bankRequestA.jobs[#bankRequestA.jobs + 1] = requestJob(firstScreen.name)
  bankRequestA.jobs[#bankRequestA.jobs + 1] = requestJob(firstLiteral.name)
  local ticketA = sessionA:request(bankRequestA, "required")
  awaitReady(sessionA, ticketA)

  local firstRaster = readRaster(sessionA, firstScreen.outputs.image.path)
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cacheA = CacheFs.fromStore(ResidentCache.fromNative(sessionA:store()))
  Assert.deepEqual(
    assert(cacheA:loadLua(firstLiteral.outputs.file.path)),
    literalA,
    "caller literal keeps mixed string/numeric keys, sparse indices, and nested values"
  )
  Assert.isTrue(
    FieldMessageCache.isBankReady(cacheA, bankIdA),
    "ProductionPlan-selected message bank passes its current reader"
  )

  local planB = ProductionPlan.create("heartgold")
  local profileB = planB:profile("d" .. string.rep("b", 64), assetContract)
  profileB.romSha1 = sha1
  local profileBSourcePlan, profileBMessageFamily
  for _, family in ipairs(profileB.families) do
    if family.name == "source-plan" then
      profileBSourcePlan = family
    end
    if family.name == "message-bank" then
      profileBMessageFamily = family
    end
  end
  Assert.deepEqual(
    profileBSourcePlan,
    sourcePlanFamily,
    "two ProductionPlan profiles retain the same source-discovery descriptor"
  )
  Assert.deepEqual(
    profileBMessageFamily,
    messageFamily,
    "two ProductionPlan profiles retain the same source-selected family descriptor"
  )
  profileB.families = { profileBSourcePlan, profileBMessageFamily }
  profileB.families[#profileB.families + 1] = firstScreen
  profileB.families[#profileB.families + 1] = firstLiteral
  Assert.deepEqual(
    profileB.families[3],
    firstScreen,
    "second plan retains the first arbitrary screen descriptor unchanged"
  )
  Assert.deepEqual(
    profileB.families[4],
    firstLiteral,
    "second plan retains the first arbitrary literal descriptor unchanged"
  )
  local characterB, paletteB, screenB = screenSources(1)
  local secondScreen = {
    name = "caller-selected-screen-b",
    operation = "nitro.g2d.screen",
    sources = {
      character = { kind = "bytes", data = characterB },
      palette = { kind = "bytes", data = paletteB },
      screen = { kind = "bytes", data = screenB },
    },
    parameters = { transparentZero = false, backdrop = true },
    outputs = { image = { kind = "file", path = "data/generated/two-plan/b.g4im" } },
    size = "normal",
  }
  local literalB = { [1] = "one", [5] = 12, enabled = true, nested = { [0] = "sparse" } }
  local secondLiteral = {
    name = "caller-selected-literal-b",
    operation = "emit.lua_data",
    sources = {},
    parameters = { value = literal(literalB) },
    outputs = { file = { kind = "file", path = "data/generated/two-plan/b.lua" } },
    size = "normal",
  }
  profileB.families[#profileB.families + 1] = secondScreen
  profileB.families[#profileB.families + 1] = secondLiteral

  local sourceTicketB = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "two-plan.nds",
      format = "nds",
    },
    {
      {
        id = "two-plan-fixture",
        label = "Two-plan fixture",
        displayName = "Synthetic source plan",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "two-plan-fixture"
  )
  local sourceDeadlineB = love.timer.getTime() + 15
  while sourceTicketB:status().state ~= "verified" do
    Assert.isTrue(sourceTicketB:status().state ~= "failed", "second plan source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadlineB, "second plan source admission settles")
    love.timer.sleep(0.001)
  end
  local sessionB = producer:select(profileB, nil, "interactive")
  sessionB:offerSource(sourceTicketB:takeSource().source)
  awaitActive(sessionB)
  local sourcePlanTicketB = sessionB:request({
    roots = { sourcePlanRef },
    jobs = { requestJob("source-plan") },
  }, "required")
  awaitReady(sessionB, sourcePlanTicketB)
  local secondInventory =
    assert(sessionB:lookup(sourcePlanRef).metadata, "second plan publishes its own typed SourcePlan fact")
  Assert.deepEqual(
    secondInventory.messageBankIds,
    sourceInventory.messageBankIds,
    "second profile reuses the exact selected membership"
  )
  Assert.isTrue(planB:adopt("source-plan", secondInventory), "second ProductionPlan adopts the reused discovery result")
  local bankRequestB, missingB = planB:request("message-bank", { bankId = bankIdB })
  Assert.isNil(missingB, "second plan has no missing message-bank prerequisites")
  bankRequestB.roots[#bankRequestB.roots + 1] = reference(secondScreen.name)
  bankRequestB.roots[#bankRequestB.roots + 1] = reference(secondLiteral.name)
  bankRequestB.jobs[#bankRequestB.jobs + 1] = requestJob(secondScreen.name)
  bankRequestB.jobs[#bankRequestB.jobs + 1] = requestJob(secondLiteral.name)
  local ticketB = sessionB:request(bankRequestB, "required")
  awaitReady(sessionB, ticketB)

  local secondRaster = readRaster(sessionB, secondScreen.outputs.image.path)
  Assert.isTrue(
    secondRaster.pixelHash ~= firstRaster.pixelHash,
    "changed source selection and screen parameters produce different pixels"
  )
  local cacheB = CacheFs.fromStore(ResidentCache.fromNative(sessionB:store()))
  Assert.deepEqual(
    assert(cacheB:loadLua(secondLiteral.outputs.file.path)),
    literalB,
    "second profile emits its changed mixed/sparse literal"
  )
  Assert.isTrue(
    FieldMessageCache.isBankReady(cacheB, bankIdB),
    "changed selector publishes a second current-reader message bank"
  )
  Assert.equal(
    runtime.info().inputDigest,
    buildIdentity,
    "both ProductionPlan descriptors use one unchanged native build identity"
  )
  producer:shutdown()
end

function T.arbitrary_app_runs_on_unchanged_binary_with_lua_only_schema()
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local NsbmdFixture = require("tests.support.NsbmdFixture")
  local Tex0Fixture = require("tests.support.Tex0Fixture")
  local runtime = require("portemon.runtime")
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local buildIdentity = runtime.info().inputDigest
  local producer = runtime.newProducer()
  local NarcBuilder = require("tests.support.NarcBuilder")
  local witnessModel = NsbmdFixture.build({
    modelName = "zz_witness",
    textureName = "tex0",
    paletteName = "pal0",
    origWidth = 8,
    origHeight = 8,
    embeddedTex0 = Tex0Fixture.block({ textures = { "tex0" }, palettes = { "pal0" } }),
  })
  local modelNarc = NarcBuilder.build({ witnessModel })
  modelNarc = modelNarc:sub(1, 4) .. string.char(0xFF, 0xFE) .. modelNarc:sub(7)
  local witnessTree = treeWithFile("data/zz-witness/model.narc", modelNarc)
  witnessTree.files[#witnessTree.files + 1] = { name = "sample.bin", content = "witness" }
  local romBytes = NdsBuilder.build({
    gameCode = "TST1",
    title = "WITNESS",
    makerCode = "00",
    tree = witnessTree,
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local function admit(id)
    local ticket = producer:beginSource({
      kind = "bytes", data = romBytes, displayName = id .. ".nds", format = "nds",
    }, {
      {
        id = id, label = "Witness fixture", displayName = "Witness source",
        sha1 = sha1, gameCode = "TST1", expectedSize = #romBytes,
      },
    }, id)
    local deadline = love.timer.getTime() + 15
    while ticket:status().state ~= "verified" do
      Assert.isTrue(ticket:status().state ~= "failed", "witness source admission succeeds")
      Assert.isTrue(love.timer.getTime() < deadline, "witness source admission settles")
      love.timer.sleep(0.001)
    end
    return ticket:takeSource().source
  end
  local function witnessFamilies(schema, withSecondScreen)
    local families = { rasterFamily("zz-witness.screen-a", "data/generated/zz-witness/a.g4im", 0) }
    if withSecondScreen then
      families[#families + 1] =
        rasterFamily("zz-witness.screen-b", "data/generated/zz-witness/b.g4im", 1)
    end
    families[#families + 1] = {
      name = "zz-witness.animation-metadata",
      operation = "nitro.g2d.animation_metadata",
      sources = {
        animation = {
          kind = "bytes",
          data = G2dBankFixture.animBank({
            {
              animType = 1,
              playMode = 2,
              frames = {
                { cell = 0, duration = 2, tx = -3, ty = 2 },
                { cell = 0, duration = 5, tx = 4, ty = -1 },
              },
            },
            { frames = { { cell = 0, duration = 3 } }, playMode = 1 },
          }),
        },
      },
      parameters = {},
      outputs = {},
      size = "normal",
    }
    families[#families + 1] = {
      name = "zz-witness.model",
      operation = "nitro.g3d.model",
      sources = {
        model = { kind = "narc_member", path = "data/zz-witness/model.narc", memberId = 0 },
      },
      parameters = {
        key = "zz-witness-model",
        archiveAlias = "zz-witness",
        memberId = 0,
        clips = {},
        static = true,
      },
      outputs = {
        geometryBanks = { kind = "key", directory = "data/generated/zz-witness/geometry/", suffix = ".g4gx" },
        textureBanks = { kind = "key", directory = "data/generated/zz-witness/textures/", suffix = ".g4tx" },
      },
      size = "normal",
    }
    families[#families + 1] = {
      name = "zz-witness.compose",
      operation = "raster.compose",
      sources = {},
      parameters = {
        width = 4,
        height = 8,
        layers = {
          {
            kind = "asset",
            asset = {
              job = { family = "zz-witness.screen-a", selector = "" },
              path = "data/generated/zz-witness/a.g4im",
            },
            composition = "replace",
            crop = { x = 0, y = 0, width = 4, height = 8 },
          },
        },
      },
      outputs = { image = { kind = "file", path = "data/generated/zz-witness/composed.g4im" } },
      size = "normal",
    }
    families[#families + 1] = {
      name = "zz-witness.bundle",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        manifest = { kind = "file", path = "data/generated/zz-witness/bundle-manifest.lua" },
        complete = { kind = "file", path = "data/generated/zz-witness/bundle-complete" },
      },
      size = "normal",
    }
    families[#families + 1] = {
      name = "zz-witness.manifest",
      operation = "emit.lua_data",
      sources = {},
      parameters = {
        value = literal({
          schema = schema,
          app = "zz-witness",
          screens = withSecondScreen and 2 or 1,
        }),
      },
      outputs = { file = { kind = "file", path = "data/generated/zz-witness/manifest.lua" } },
      size = "normal",
    }
    return families
  end
  local function requestAll(session, families, schema)
    local present = {}
    for _, family in ipairs(families) do
      present[family.name] = true
    end
    local independent = { "zz-witness.screen-a", "zz-witness.animation-metadata", "zz-witness.model", "zz-witness.manifest" }
    if present["zz-witness.screen-b"] then
      independent[#independent + 1] = "zz-witness.screen-b"
    end
    local roots, jobs = {}, {}
    for _, name in ipairs(independent) do
      roots[#roots + 1] = reference(name)
      jobs[#jobs + 1] = requestJob(name)
    end
    awaitReady(session, session:request({ roots = roots, jobs = jobs }, "required"))
    awaitReady(
      session,
      session:request({
        roots = { reference("zz-witness.compose") },
        jobs = {
          { family = "zz-witness.compose", selector = {}, depends = { reference("zz-witness.screen-a") } },
        },
      }, "required")
    )
    local references = { "data/generated/zz-witness/a.g4im", "data/generated/zz-witness/composed.g4im" }
    if present["zz-witness.screen-b"] then
      references[#references + 1] = "data/generated/zz-witness/b.g4im"
    end
    table.sort(references)
    local depends = {
      reference("zz-witness.screen-a"),
      reference("zz-witness.animation-metadata"),
      reference("zz-witness.model"),
      reference("zz-witness.compose"),
    }
    if present["zz-witness.screen-b"] then
      depends[#depends + 1] = reference("zz-witness.screen-b")
    end
    awaitReady(
      session,
      session:request({
        roots = { reference("zz-witness.bundle") },
        jobs = {
          {
            family = "zz-witness.bundle",
            selector = {},
            depends = depends,
            finalize = {
              records = {
                {
                  role = "manifest",
                  kind = "lua",
                  value = literal({
                    schema = schema,
                    app = "zz-witness",
                    screens = present["zz-witness.screen-b"] and 2 or 1,
                  }),
                },
                { role = "complete", kind = "bytes", value = "zz-witness-complete" },
              },
              references = references,
            },
          },
        },
      }, "required")
    )
  end
  local familiesA = witnessFamilies("zz-witness-manifest-v1", true)
  local sessionA =
    producer:select(profile(runtime, "d" .. string.rep("a", 64), familiesA, sha1), nil, "interactive")
  sessionA:offerSource(admit("zz-witness-a"))
  awaitActive(sessionA)
  requestAll(sessionA, familiesA, "zz-witness-manifest-v1")
  local rasterA = readRaster(sessionA, "data/generated/zz-witness/a.g4im")
  local rasterB = readRaster(sessionA, "data/generated/zz-witness/b.g4im")
  Assert.equal(rasterA.width, 8, "arbitrary app screenleaf renders through the native operation")
  Assert.isTrue(rasterA.pixelHash ~= rasterB.pixelHash, "second screen uses a different palette bank")
  local cacheA = CacheFs.fromStore(ResidentCache.fromNative(sessionA:store()))
  Assert.deepEqual(assert(cacheA:loadLua("data/generated/zz-witness/manifest.lua")), {
    schema = "zz-witness-manifest-v1",
    app = "zz-witness",
    screens = 2,
  }, "Lua-only manifest schema rides the arbitrary app recipe")
  local animationMetadata =
    assert(sessionA:lookup(reference("zz-witness.animation-metadata")).metadata)
  Assert.equal(animationMetadata.sequences[1].playMode, "forward_loop", "animated bank sequence loops")
  Assert.equal(animationMetadata.sequences[1].frames[1].duration, 2)
  Assert.equal(animationMetadata.sequences[1].frames[1].translateX, -3, "signed SRT translate survives")
  Assert.equal(animationMetadata.sequences[1].frames[2].duration, 5)
  Assert.equal(animationMetadata.sequences[2].frames[1].duration, 3)
  Assert.equal(
    sessionA:lookup(reference("zz-witness.model")).state,
    "ready",
    "the g3d model leaf compiles through the recipe"
  )
  Assert.equal(readRaster(sessionA, "data/generated/zz-witness/composed.g4im").width, 4, "the compose crop cuts the leaf")
  Assert.deepEqual(assert(cacheA:loadLua("data/generated/zz-witness/bundle-manifest.lua")), {
    schema = "zz-witness-manifest-v1",
    app = "zz-witness",
    screens = 2,
  }, "the emit.bundle root composes the witness leaves")
  Assert.equal(cacheA:readData("data/generated/zz-witness/bundle-complete"):getString(), "zz-witness-complete")
  Assert.equal(runtime.info().inputDigest, buildIdentity, "arbitrary app selection leaves the binary identity unchanged")
  local familiesB = witnessFamilies("zz-witness-manifest-v2", false)
  local sessionB =
    producer:select(profile(runtime, "d" .. string.rep("b", 64), familiesB, sha1), nil, "interactive")
  sessionB:offerSource(admit("zz-witness-b"))
  awaitActive(sessionB)
  requestAll(sessionB, familiesB, "zz-witness-manifest-v2")
  local cacheB = CacheFs.fromStore(ResidentCache.fromNative(sessionB:store()))
  Assert.deepEqual(assert(cacheB:loadLua("data/generated/zz-witness/manifest.lua")), {
    schema = "zz-witness-manifest-v2",
    app = "zz-witness",
    screens = 1,
  }, "changed Lua-only schema publishes without any binary change")
  Assert.deepEqual(assert(cacheB:loadLua("data/generated/zz-witness/bundle-manifest.lua")), {
    schema = "zz-witness-manifest-v2",
    app = "zz-witness",
    screens = 1,
  }, "the bundle root recomposes without the removed screen role")
  Assert.isTrue(cacheB:readData("data/generated/zz-witness/bundle-complete") ~= nil, "the recomposed bundle completes")
  Assert.isNil(cacheB:readData("data/generated/zz-witness/b.g4im"), "removed screen role stays absent")
  Assert.equal(runtime.info().inputDigest, buildIdentity, "Lua-only schema change leaves the binary identity unchanged")
  producer:shutdown()
end

function T.production_plan_closes_native_discovery_and_mon_pages_into_scopes()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local SdatFixture = require("tests.support.SdatFixture")
  local FieldEffectsRomFixture = require("tests.support.FieldEffectsRomFixture")
  local sequenceIds = { 2, 1004, 1008, 1009, 1010, 1500, 1508, 1522, 1798, 2328, 1591, 1603, 2368 }
  local sequences = {}
  for index, sequenceId in ipairs(sequenceIds) do
    sequences[sequenceId] = { bankId = index == 1 and 184 or (index % 2 == 0 and 1 or 2) }
  end
  local sound = SdatFixture.build({
    sequences = sequences,
    banks = {
      [1] = { waveArchives = { 0, 0xFFFF, 0xFFFF, 0xFFFF } },
      [2] = { waveArchives = { 0, 0xFFFF, 0xFFFF, 0xFFFF } },
      [184] = { waveArchives = { 0, 0xFFFF, 0xFFFF, 0xFFFF } },
    },
    waveArchives = { [0] = {} },
  })
  local romBytes, meta = FieldEffectsRomFixture.build(sound)
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local buildIdentity = runtime.info().inputDigest
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "production-plan.nds",
      format = "nds",
    },
    {
      {
        id = "production-plan-fixture",
        label = "Production plan fixture",
        displayName = "Synthetic source plan",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "production-plan-fixture"
  )
  local deadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "production-plan source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "production-plan source admission settles")
    love.timer.sleep(0.001)
  end

  local assetContract = {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  }
  local plan = ProductionPlan.create("heartgold")
  local profileData = plan:profile("d" .. string.rep("c", 64), assetContract)
  profileData.romSha1 = sha1
  -- The synthetic source keeps its own storage folder: this session flushes
  -- a snapshot, and a heartgold version id would overwrite the runner-
  -- prepared shared cache.zip with the fixture identity.
  profileData.versionId = "native-producer-contract-plan"
  local sourceFamily
  local monFamilies = {}
  for _, family in ipairs(profileData.families) do
    if family.name == "source-plan" then
      sourceFamily = family
    end
    if family.name == "mon-catalog" or family.name == "mon-layout" or family.name == "mon-icon-page" then
      monFamilies[family.name] = family
    end
  end
  Assert.isTrue(sourceFamily ~= nil, "ProductionPlan owns source discovery")
  Assert.isTrue(monFamilies["mon-catalog"] ~= nil, "ProductionPlan owns the mon catalog prerequisite for icon pages")
  local function fakeMarker(suffix)
    return "mon-cache-v5:" .. string.rep("b", 40) .. ":" .. suffix
  end
  local layout = {
    iconPageIds = { 0, 7, 22 },
    portraitPageIds = { 0, 4, 13 },
    iconPageMarkers = {
      fakeMarker(string.rep("c", 40)),
      fakeMarker(string.rep("d", 40)),
      fakeMarker(string.rep("e", 40)),
    },
    portraitPageMarkers = {
      fakeMarker(string.rep("f", 40)),
      fakeMarker(string.rep("0", 40)),
      fakeMarker(string.rep("1", 40)),
    },
    iconPageCombos = {
      { { naix = 3, palette = 2 } },
      { { naix = 4, palette = 0 } },
      { { naix = 5, palette = 1 }, { naix = 6, palette = 1 } },
    },
    portraitPageCombos = {
      { { archiveId = 0, characterMemberId = 10, paletteMemberId = 20 } },
      { { archiveId = 1, characterMemberId = 11, paletteMemberId = 21 } },
      { { archiveId = 0, characterMemberId = 12, paletteMemberId = 22 } },
    },
  }
  local layoutPath = "data/generated/production-plan/mon-layout.lua"
  local layoutFamily = {
    name = "mon-layout",
    operation = "emit.lua_data",
    sources = {},
    parameters = { value = literal(layout) },
    outputs = { file = { kind = "file", path = layoutPath } },
    size = "normal",
  }
  profileData.families = { sourceFamily, layoutFamily }

  local mapRefBefore = plan:reference("map", { mapId = 1 })
  local missingMap, mapPrerequisites = plan:request("map", { mapId = 1 })
  Assert.isNil(missingMap, "map request waits for native SourcePlan adoption")
  Assert.deepEqual(
    mapPrerequisites,
    { plan:reference("source-plan") },
    "map request names exactly the missing SourcePlan fact"
  )
  local scopeMissing, sourcePrerequisites = plan:scopes()
  Assert.isNil(scopeMissing, "scope closure waits for source and mon-layout discovery")
  Assert.deepEqual(sourcePrerequisites, { plan:reference("source-plan"), plan:reference("mon-layout") })

  local session = producer:select(profileData, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local sourcePlanRef = plan:reference("source-plan")
  local sourceRequest = assert(plan:request("source-plan", {}))
  awaitReady(session, session:request(sourceRequest, "required"))
  local sourceInventory = assert(
    session:lookup(sourcePlanRef).metadata,
    "native source discovery publishes the SourcePlan consumed by ProductionPlan"
  )
  Assert.isTrue(
    sourceInventory.mapIds[1] == 1,
    "synthetic source discovery selects map one for the pre-inventory reference"
  )
  -- The pokedex phase-one message-bank edges visit the complete sweep;
  -- union its buildable banks into the adopted inventory (the native
  -- snapshot below still restores the pristine discovered list).
  local discoveredBankIds = sourceInventory.messageBankIds
  local PokedexSources = require("romdump.src.config.PokedexSources")
  local mergedBankIds = {}
  local seenBankIds = {}
  for _, bankId in ipairs(discoveredBankIds) do
    seenBankIds[bankId] = true
    mergedBankIds[#mergedBankIds + 1] = bankId
  end
  for _, bankId in ipairs(PokedexSources.messageBankIds()) do
    if not PokedexSources.unbuildableMessageBanks[bankId] and not seenBankIds[bankId] then
      seenBankIds[bankId] = true
      mergedBankIds[#mergedBankIds + 1] = bankId
    end
  end
  table.sort(mergedBankIds)
  sourceInventory.messageBankIds = mergedBankIds
  Assert.deepEqual(
    plan:reference("map", { mapId = 1 }),
    mapRefBefore,
    "map reference identity is independent of source inventory adoption"
  )
  Assert.isTrue(plan:adopt("source-plan", sourceInventory), "native SourcePlan is adopted")
  Assert.isTrue(plan:adopt("source-plan", sourceInventory), "equal SourcePlan adoption is accepted")
  Assert.deepEqual(plan:reference("map", { mapId = 1 }), mapRefBefore, "map reference remains identical after adoption")

  local mapRequest, stillMissing = plan:request("map", { mapId = 1 })
  Assert.isNil(stillMissing, "adopted map request has no missing prerequisite")
  Assert.deepEqual(mapRequest.roots, { mapRefBefore }, "adopted request retains the original map root")
  local mapJobs = {}
  for _, job in ipairs(mapRequest.jobs) do
    mapJobs[job.family .. ":" .. tostring(
      job.selector.mapId
        or job.selector.matrixMemberId and (job.selector.matrixMemberId .. "-" .. job.selector.index)
        or "global"
    )] =
      job
  end
  Assert.isTrue(mapJobs["source-plan:global"] ~= nil, "map closure includes source discovery")
  Assert.isTrue(mapJobs["world-catalog:global"] ~= nil, "map closure includes the world catalog")
  Assert.isTrue(mapJobs["field-cell-index:global"] ~= nil, "map closure includes the field-cell index")
  Assert.isTrue(mapJobs["map:1"] ~= nil, "map closure includes the selected map root")
  local mapCellGroup
  for _, group in ipairs(sourceInventory.mapCells) do
    if group.mapId == 1 then
      mapCellGroup = group
    end
  end
  Assert.isTrue(mapCellGroup ~= nil, "selected map has a source-discovered cell group")
  for _, cell in ipairs(mapCellGroup.cells) do
    Assert.isTrue(
      mapJobs["field-cell:" .. cell.matrixMemberId .. "-" .. cell.index] ~= nil,
      "map closure includes each source-selected field cell"
    )
  end
  local mapDependencies = {
    plan:reference("source-plan"),
    plan:reference("world-catalog"),
    plan:reference("field-cell-index"),
  }
  for _, cell in ipairs(mapCellGroup.cells) do
    mapDependencies[#mapDependencies + 1] = plan:reference("field-cell", cell)
  end
  Assert.deepEqual(
    mapJobs["map:1"].depends,
    mapDependencies,
    "map root declares its explicit source, world, index, and cell closure"
  )
  local monLayoutRef = plan:reference("mon-layout")
  awaitReady(
    session,
    session:request({
      roots = { monLayoutRef },
      jobs = { requestJob("mon-layout") },
    }, "required")
  )
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emittedLayout = assert(cache:loadLua(layoutPath), "native literal operation publishes mon-layout data")
  Assert.deepEqual(emittedLayout, layout, "native layout output preserves page zero and sparse IDs")
  local noScopes, missingLayout = plan:scopes()
  Assert.isNil(noScopes, "scopes still wait for mon-layout adoption")
  Assert.deepEqual(missingLayout, { plan:reference("mon-layout") })
  Assert.isTrue(plan:adopt("mon-layout", emittedLayout), "native mon-layout output is adopted")
  Assert.isTrue(plan:adopt("mon-layout", emittedLayout), "equal mon-layout adoption is idempotent")
  Assert.throws(function()
    plan:adopt("mon-layout", { iconPageIds = { 0, 8 }, portraitPageIds = { 0, 4, 13 } })
  end, "conflicting page membership is rejected")
  Assert.throws(function()
    plan:adopt("mon-layout", { iconPageIds = { 0, 4294967296 }, portraitPageIds = {} })
  end, "out-of-range page IDs fail before a job can be requested")
  local callbackLayout = { iconPageIds = {}, portraitPageIds = {}, callback = function() end }
  Assert.throws(function()
    plan:adopt("mon-layout", callbackLayout)
  end, "executable metadata fails before worker publication")
  local cyclicLayout = { iconPageIds = {}, portraitPageIds = {} }
  cyclicLayout.loop = cyclicLayout
  Assert.throws(function()
    plan:adopt("mon-layout", cyclicLayout)
  end, "cyclic metadata fails before worker publication")
  local conflictingSource = {}
  for field, value in pairs(sourceInventory) do
    conflictingSource[field] = value
  end
  conflictingSource.messageBankIds = {}
  Assert.throws(function()
    plan:adopt("source-plan", conflictingSource)
  end, "conflicting source membership is rejected")

  local iconPending, iconPrerequisites = plan:request("mon-icon-page", { pageId = 0 })
  Assert.isNil(iconPending, "icon page waits for its adopted pack result")
  Assert.deepEqual(
    iconPrerequisites,
    { plan:reference("mon-icon-page.pack", { pageId = 0 }) },
    "icon page names exactly its pack prerequisite"
  )
  Assert.isTrue(
    plan:adoptResult(
      plan:reference("mon-icon-page.pack", { pageId = 0 }),
      { pageId = 0, width = 256, height = 128, portraits = false, paletteCount = 0 }
    ),
    "pack result adopts for the page finalize"
  )
  local iconRequest = assert(plan:request("mon-icon-page", { pageId = 0 }))
  local iconJobs = {}
  for _, job in ipairs(iconRequest.jobs) do
    iconJobs[job.family] = job
  end
  Assert.deepEqual(
    iconJobs["mon-catalog"].depends,
    {},
    "page zero request expands through catalog and adopted mon-layout"
  )
  Assert.deepEqual(
    iconJobs["mon-layout"].depends,
    { plan:reference("mon-catalog") },
    "page zero layout depends on the catalog"
  )
  Assert.deepEqual(
    iconJobs["mon-icon-visual"].selector,
    { naix = 3, palette = 2 },
    "page zero packs its adopted layout combo as a visual leaf"
  )
  Assert.deepEqual(iconJobs["mon-icon-page.pack"].depends, {
    plan:reference("mon-layout"),
    plan:reference("mon-icon-visual", { naix = 3, palette = 2 }),
  }, "page pack depends on the layout and its visual leaves")
  Assert.deepEqual(iconJobs["mon-icon-page"].depends, {
    plan:reference("mon-layout"),
    plan:reference("mon-icon-page.pack", { pageId = 0 }),
  }, "page zero root depends on layout and pack")
  Assert.isTrue(iconJobs["mon-icon-page"].finalize ~= nil, "page zero root carries its marker finalize")
  local summaryPending, summaryPrerequisites = plan:request("mon-summary", {})
  Assert.isNil(summaryPending, "summary waits for the adopted catalog digest")
  local summaryPageIds = {}
  for _, prerequisite in ipairs(summaryPrerequisites) do
    if prerequisite.family == "mon-icon-page" or prerequisite.family == "mon-portrait-page" then
      summaryPageIds[prerequisite.family .. ":" .. prerequisite.selector.pageId] = true
    end
  end
  Assert.isTrue(
    plan:adoptResult(plan:reference("mon-catalog"), { catalogHash = string.rep("a", 40) }),
    "catalog digest adopts for the summary finalize"
  )
  local monSummary = assert(plan:request("mon-summary", {}))
  Assert.isTrue(monSummary.jobs[#monSummary.jobs].finalize ~= nil, "summary root carries its bundle finalize")
  for _, pageId in ipairs(layout.iconPageIds) do
    Assert.isTrue(summaryPageIds["mon-icon-page:" .. pageId], "summary includes every sparse icon page")
  end
  for _, pageId in ipairs(layout.portraitPageIds) do
    Assert.isTrue(summaryPageIds["mon-portrait-page:" .. pageId], "summary includes every sparse portrait page")
  end

  local scopes = assert(plan:scopes())
  local milestones = {}
  for _, milestone in ipairs(scopes.milestones) do
    milestones[milestone.name] = milestone.roots
  end
  Assert.deepEqual(milestones["startup-loader"], { plan:reference("startup-loader") })
  Assert.deepEqual(milestones["startup-title"], {
    plan:reference("startup-title"),
    plan:reference("field-font"),
  })
  local roots = {}
  for _, group in ipairs({ milestones["startup-loader"], milestones["startup-title"], milestones["startup-audio"] }) do
    for _, ref in ipairs(group) do
      roots[ref.family .. ":" .. planRefKey(ref)] = true
    end
  end
  Assert.isTrue(roots["startup-loader:startup-loader"])
  Assert.isTrue(roots["startup-title:startup-title"])
  Assert.isTrue(roots["field-font:field-font"])
  Assert.isTrue(roots["source-plan:source-plan"])
  Assert.isTrue(roots["audio-catalog:audio-catalog"])
  local firstPlay = {}
  for _, ref in ipairs(milestones["first-play"]) do
    firstPlay[ref.family .. ":" .. planRefKey(ref)] = ref
  end
  Assert.isTrue(firstPlay["map:map|mapId=1"] == nil, "first-play roots stop at planning instead of demanding every map")
  Assert.isTrue(
    firstPlay["startup-loader:startup-loader"] == nil and firstPlay["startup-title:startup-title"] == nil,
    "startup-only roots remain separate from first-play closure"
  )
  for _, ref in ipairs(milestones["new-game-intro"]) do
    Assert.isTrue(
      firstPlay[ref.family .. ":" .. planRefKey(ref)] ~= nil,
      "first-play closure contains every intro request"
    )
  end
  for _, ref in ipairs(milestones["field-planning"]) do
    Assert.isTrue(firstPlay[ref.family .. ":" .. planRefKey(ref)] ~= nil, "first-play closure contains field planning")
  end
  for _, ref in ipairs(milestones["field-runtime"]) do
    Assert.isTrue(firstPlay[ref.family .. ":" .. planRefKey(ref)] ~= nil, "first-play closure contains field runtime")
  end
  local complete = {}
  for _, ref in ipairs(scopes.complete) do
    complete[ref.family .. ":" .. planRefKey(ref)] = true
  end
  Assert.isTrue(complete["map:map|mapId=1"], "complete closure includes source-selected map one")
  for _, cell in ipairs(mapCellGroup.cells) do
    Assert.isTrue(
      complete["field-cell:field-cell|index=" .. cell.index .. "|matrixMemberId=" .. cell.matrixMemberId],
      "complete closure includes each source-selected map cell"
    )
  end
  for _, pageId in ipairs(layout.iconPageIds) do
    Assert.isTrue(
      complete["mon-icon-page:" .. planRefKey(plan:reference("mon-icon-page", { pageId = pageId }))],
      "complete closure includes page zero and sparse icon pages"
    )
  end
  for _, pageId in ipairs(layout.portraitPageIds) do
    Assert.isTrue(
      complete["mon-portrait-page:" .. planRefKey(plan:reference("mon-portrait-page", { pageId = pageId }))],
      "complete closure includes sparse portrait pages"
    )
  end
  local demandBattle = {
    { family = "battle-scene", selector = { sceneKey = "general/grass/day" } },
    { family = "battle-effect", selector = { effectKey = "POUND" } },
    { family = "battle-presentation", selector = {} },
    { family = "battle-trainer-picture", selector = { side = "front", classKey = "YOUNGSTER" } },
    { family = "battle-ball", selector = { itemKey = "POKE_BALL" } },
    { family = "battle-evolution", selector = {} },
  }
  local inMilestone = {}
  for _, group in pairs(milestones) do
    for _, ref in ipairs(group) do
      inMilestone[ref.family] = true
    end
  end
  for _, ref in ipairs(scopes.complete) do
    inMilestone[ref.family] = true
  end
  for _, ref in ipairs(demandBattle) do
    Assert.isFalse(inMilestone[ref.family], ref.family .. " stays demand-only")
    if ref.family == "battle-trainer-picture" then
      -- Two-phase root: phase one surfaces the selected picture's leaves;
      -- the adopted-results phase-two roots are proven by the battle
      -- presentation contract test.
      local request, prerequisites = plan:request(ref.family, ref.selector)
      Assert.isNil(request, ref.family .. " waits for its leaf projections")
      Assert.deepEqual(prerequisites, {
        plan:reference("battle-trainer-picture.front-YOUNGSTER.frames"),
        plan:reference("battle-trainer-picture.front-YOUNGSTER.palette"),
      }, ref.family .. " phase one surfaces exactly its picture leaves")
    elseif ref.family == "battle-ball" then
      local request, prerequisites = plan:request(ref.family, ref.selector)
      Assert.isNil(request, ref.family .. " waits for its leaf projections")
      Assert.deepEqual(prerequisites, {
        plan:reference("battle-ball.POKE_BALL.throw"),
        plan:reference("battle-ball.POKE_BALL.opening"),
        plan:reference("battle-ball.POKE_BALL.palette"),
        plan:reference("battle-ball.fade-colors"),
        plan:reference("battle-ball.POKE_BALL.seal"),
        plan:reference("battle-ball.POKE_BALL.burst"),
        plan:reference("battle-ball.POKE_BALL.generic-burst"),
      }, ref.family .. " phase one surfaces exactly its ball leaves")
    elseif ref.family == "battle-scene" then
      local request, prerequisites = plan:request(ref.family, ref.selector)
      Assert.isNil(request, ref.family .. " waits for its leaf and the baseline global edge")
      Assert.deepEqual(prerequisites, {
        plan:reference("battle-presentation"),
        plan:reference("battle-scene.program", { sceneKey = "general/grass/day" }),
      }, ref.family .. " phase one surfaces exactly the global edge and the scene leaf")
    elseif ref.family == "battle-effect" then
      local request, prerequisites = plan:request(ref.family, ref.selector)
      Assert.isNil(request, ref.family .. " waits for its leaf and the baseline global edge")
      Assert.deepEqual(prerequisites, {
        plan:reference("battle-presentation"),
        plan:reference("battle-effect.program", { effectKey = "POUND" }),
      }, ref.family .. " phase one surfaces exactly the global edge and the effect leaf")
    elseif ref.family == "battle-presentation" then
      local request, prerequisites = plan:request(ref.family, ref.selector)
      Assert.isNil(request, ref.family .. " waits for its grouped leaf projections")
      local BattleGlobal = require("romdump.src.build.recipes.BattleGlobal")
      local expectedRefs = {}
      for _, leafName in ipairs(BattleGlobal.leafNames()) do
        expectedRefs[#expectedRefs + 1] = plan:reference(leafName)
      end
      Assert.deepEqual(
        prerequisites,
        expectedRefs,
        ref.family .. " phase one surfaces exactly its grouped leaves"
      )
    elseif ref.family == "battle-evolution" then
      local request, prerequisites = plan:request(ref.family, ref.selector)
      Assert.isNil(request, ref.family .. " waits for its leaf projections")
      Assert.deepEqual(prerequisites, {
        plan:reference("battle-evolution.particles"),
        plan:reference("battle-evolution.main"),
        plan:reference("battle-evolution.sub"),
        plan:reference("battle-evolution.menu"),
        plan:reference("battle-evolution.cursor-idle"),
        plan:reference("battle-evolution.cursor-select"),
        plan:reference("battle-evolution.text-palette"),
      }, ref.family .. " phase one surfaces exactly its evolution leaves")
    else
      local request = assert(plan:request(ref.family, ref.selector))
      Assert.deepEqual(request.roots, { ref }, ref.family .. " remains explicitly requestable")
    end
  end

  local firstSweep, firstState = plan:nextSweep()
  Assert.isTrue(type(firstSweep) == "table", "complete sweep emits one bounded request")
  Assert.equal(firstState, "pending", "sweep remains pending while roots remain")
  plan:adopt("source-plan", sourceInventory)
  local secondSweep, secondState = plan:nextSweep()
  Assert.isTrue(type(secondSweep) == "table", "equal adoption does not exhaust the sweep")
  Assert.equal(secondState, "pending")
  Assert.isFalse(
    planRefKey(secondSweep.roots[1]) == planRefKey(firstSweep.roots[1]),
    "equal adoption preserves the current bounded sweep position"
  )
  local swept = 2
  while true do
    local request, state = plan:nextSweep()
    if state == "done" then
      Assert.isNil(request)
      break
    end
    Assert.equal(state, "pending")
    Assert.isTrue(type(request) == "table", "sweep advances by one request")
    swept = swept + 1
    Assert.isTrue(swept <= #scopes.complete + 1, "sweep is bounded by complete roots")
  end
  Assert.isTrue(swept <= #scopes.complete, "sweep exhausts after the complete scope")
  Assert.equal(
    runtime.info().inputDigest,
    buildIdentity,
    "source and mon-layout discovery do not change the native runtime build identity"
  )

  local revision = session:flush()
  local snapshotDeadline = love.timer.getTime() + 30
  while true do
    local status = session:snapshotStatus()
    if status.state == "clean" and status.durableRevision >= revision then
      break
    end
    Assert.isTrue(
      status.state ~= "failed",
      "ProductionPlan native facts persist: " .. tostring(status.error and status.error.message)
    )
    Assert.isTrue(love.timer.getTime() < snapshotDeadline, "ProductionPlan snapshot settles")
    love.timer.sleep(0.001)
  end
  session = producer:select(profileData, nil, "interactive")
  awaitActive(session)
  local restoredSource = session:lookup(sourcePlanRef)
  Assert.equal(restoredSource.state, "ready", "native SourcePlan fact restores from the session snapshot")
  local restoredMetadata = assert(restoredSource.metadata)
  sourceInventory.messageBankIds = discoveredBankIds
  Assert.deepEqual(restoredMetadata, sourceInventory, "snapshot restores the exact source inventory")
  local restoredReferencePlan = ProductionPlan.create("heartgold")
  local mapRefRestored = restoredReferencePlan:reference("map", { mapId = 1 })
  Assert.deepEqual(mapRefRestored, mapRefBefore, "reference identity before discovery matches the restored plan")
  Assert.isTrue(restoredReferencePlan:adopt("source-plan", restoredMetadata))
  local restoredCache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local restoredLayout = assert(restoredCache:loadLua(layoutPath))
  Assert.isTrue(
    restoredReferencePlan:adopt("mon-layout", restoredLayout),
    "native mon-layout data restores and can be adopted"
  )
  Assert.deepEqual(
    restoredReferencePlan:reference("map", { mapId = 1 }),
    mapRefBefore,
    "reference remains identical after native snapshot restore and inventory adoption"
  )
  Assert.equal(runtime.info().inputDigest, buildIdentity, "snapshot restore retains the same native runtime identity")
  producer:shutdown()
end

function T.field_camera_operation_publishes_cache_reader_profiles()
  local runtime = require("portemon.runtime")
  local FieldCameraCache = require("libs.assets.src.field.FieldCameraCache")
  local ramAddress = 0x02200000
  local tableAddress = 0x02206478
  local overlay = string.rep("\0", 0x7000)
  overlay = putU32(overlay, 0x532C, tableAddress)
  overlay = putU32(overlay, 0x547C, tableAddress)
  local romBytes, meta = cameraRom(overlay)
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "camera.nds",
      format = "nds",
    },
    {
      {
        id = "camera-fixture",
        label = "Camera fixture",
        displayName = "Synthetic camera source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "camera-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "camera source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "camera source admission settles")
    love.timer.sleep(0.001)
  end
  local family = cameraFamily(FieldCameraCache)
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), { family }, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local ticket = session:request({
    roots = { reference(family.name) },
    jobs = { requestJob(family.name) },
  }, "required")
  awaitReady(session, ticket)

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local profiles = assert(cache:loadLua(FieldCameraCache.profilesPath()))
  local provenance = assert(cache:loadLua(FieldCameraCache.provenancePath()))
  Assert.equal(profiles.schema, FieldCameraCache.SCHEMA)
  Assert.equal(profiles.recordCount, 17)
  Assert.equal(profiles.profiles[0].cameraType, 0)
  Assert.equal(profiles.profiles[0].projection, "perspective")
  Assert.equal(provenance.fileId, 1)
  Assert.equal(provenance.tableRamAddress, tableAddress)
  Assert.isTrue(FieldCameraCache.isReady(cache, cache:read(FieldCameraCache.markerPath())))
  producer:shutdown()
end

function T.field_camera_operation_rejects_bad_pointer_and_truncated_table_without_publication()
  local runtime = require("portemon.runtime")
  local FieldCameraCache = require("libs.assets.src.field.FieldCameraCache")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local CacheFs = require("libs.storage.src.CacheFs")
  local function rejected(overlay, label)
    local romBytes, meta = cameraRom(overlay)
    local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
      return string.format("%02x", value:byte())
    end)
    local producer = runtime.newProducer()
    local sourceTicket = producer:beginSource(
      {
        kind = "bytes",
        data = romBytes,
        displayName = "camera-bad.nds",
        format = "nds",
      },
      {
        {
          id = "camera-bad-fixture",
          label = "Camera bad fixture",
          displayName = "Synthetic camera source",
          sha1 = sha1,
          gameCode = meta.gameCode,
          expectedSize = meta.romSize,
        },
      },
      "camera-bad-fixture"
    )
    local sourceDeadline = love.timer.getTime() + 15
    while sourceTicket:status().state ~= "verified" do
      Assert.isTrue(sourceTicket:status().state ~= "failed", label .. " source admission succeeds")
      Assert.isTrue(love.timer.getTime() < sourceDeadline, label .. " source admission settles")
      love.timer.sleep(0.001)
    end
    local family = cameraFamily(FieldCameraCache)
    local session = producer:select(profile(runtime, "d" .. string.rep("5", 64), { family }, sha1), nil, "interactive")
    session:offerSource(sourceTicket:takeSource().source)
    awaitActive(session)
    local ticket = session:request({
      roots = { reference(family.name) },
      jobs = { requestJob(family.name) },
    }, "required")
    local deadline = love.timer.getTime() + 15
    local observation
    repeat
      observation = session:observe(ticket)
      Assert.isTrue(love.timer.getTime() < deadline, label .. " settles")
      if observation.state == "pending" then
        love.timer.sleep(0.001)
      end
    until observation.state ~= "pending"
    Assert.equal(observation.state, "failed", label .. " rejects malformed camera source")
    local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
    Assert.isFalse(cache:exists(FieldCameraCache.profilesPath(), "file"), label .. " publishes no profiles")
    Assert.isFalse(cache:exists(FieldCameraCache.markerPath(), "file"), label .. " publishes no marker")
    producer:shutdown()
  end

  local disagree = string.rep("\0", 0x7000)
  disagree = putU32(disagree, 0x532C, 0x02206478)
  disagree = putU32(disagree, 0x547C, 0x0220647C)
  rejected(disagree, "disagreeing camera pointers")

  local truncated = string.rep("\0", 0x6500)
  truncated = putU32(truncated, 0x532C, 0x02206478)
  truncated = putU32(truncated, 0x547C, 0x02206478)
  rejected(truncated, "truncated camera table")
end

function T.field_weather_operation_publishes_the_current_catalog_contract()
  local runtime = require("portemon.runtime")
  local FieldWeatherCache = require("libs.assets.src.field.FieldWeatherCache")
  local romBytes, meta = NdsBuilder.build({
    gameCode = "TST1",
    title = "FIELD WEATHER",
    makerCode = "00",
    tree = { files = {} },
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "weather.nds",
      format = "nds",
    },
    {
      {
        id = "weather-fixture",
        label = "Weather fixture",
        displayName = "Synthetic weather source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "weather-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "weather source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "weather source admission settles")
    love.timer.sleep(0.001)
  end
  local sources = require("romdump.src.config.FieldWeatherSources")
  local MapCatalog = require("romdump.src.digest.map.MapCatalog")
  local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
  local family = {
    name = "arbitrary-weather-family",
    operation = "hgss.field_weather",
    sources = {},
    parameters = {
      diamondDustDates = sources.diamondDustDates,
      mtSilverSummitMapId = MapCatalog.idForSymbol(sources.mtSilverSummitMapSymbol),
      lakeOfRageMapId = MapCatalog.idForSymbol(sources.lakeOfRageMapSymbol),
      defogFlagId = FieldScriptSymbols.flagsByName[sources.defogFlagName],
      flashFlagId = FieldScriptSymbols.flagsByName[sources.flashFlagName],
    },
    outputs = {
      catalog = { kind = "file", path = FieldWeatherCache.catalogPath() },
      provenance = { kind = "file", path = FieldWeatherCache.provenancePath() },
      marker = { kind = "file", path = FieldWeatherCache.markerPath() },
    },
    size = "normal",
  }
  local session = producer:select(profile(runtime, "d" .. string.rep("6", 64), { family }, sha1), nil, "interactive")
  local admittedSource = sourceTicket:takeSource().source
  session:offerSource(admittedSource)
  awaitActive(session)
  local ticket = session:request({
    roots = { reference(family.name) },
    jobs = { requestJob(family.name) },
  }, "required")
  awaitReady(session, ticket)

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local catalog = assert(cache:loadLua(FieldWeatherCache.catalogPath()))
  local provenance = assert(cache:loadLua(FieldWeatherCache.provenancePath()))
  local valid, validationError = FieldWeatherCache.validateCatalog(catalog)
  Assert.isTrue(
    valid,
    "the current field-weather cache reader accepts the catalog: "
      .. tostring(validationError and validationError.message)
  )
  Assert.equal(catalog.schema, FieldWeatherCache.SCHEMA)
  Assert.equal(catalog.presets[0].enabled, false)
  Assert.equal(catalog.presets[1].offset, 0x726F)
  Assert.equal(catalog.presets[11].table[32], 255)
  Assert.equal(#catalog.rules, 4)
  Assert.equal(catalog.rules[1].mapId, sources.mtSilverSummitMapId)
  Assert.equal(catalog.rules[1].dates[1].month, sources.diamondDustDates[1].month)
  Assert.equal(catalog.rules[2].mapId, sources.lakeOfRageMapId)
  Assert.equal(catalog.rules[3].flagId, sources.defogFlagId)
  Assert.equal(catalog.rules[4].flagId, sources.flashFlagId)
  Assert.equal(provenance.schema, "g4-field-weather-provenance-v1")
  Assert.equal(provenance.dependencies[1].name, "HgssFieldFog")
  Assert.equal(provenance.dependencies[2].name, "catalog")
  Assert.isTrue(FieldWeatherCache.isReady(cache, cache:read(FieldWeatherCache.markerPath())))
  local Hashing = require("romdump.src.digest.Hashing")
  local expected = assert(require("romdump.src.digest.field.FieldWeatherCompiler").compile({
    metadata = function()
      return { sha1 = sha1 }
    end,
  }, Hashing.sha1hex, Hashing.hashLua))
  Assert.equal(cache:read(FieldWeatherCache.markerPath()), expected.marker)
  Assert.equal(provenance.dependencies[2].sha1, expected.depHash)
  catalog.presets[0].table[1] = 256
  Assert.isFalse(FieldWeatherCache.validateCatalog(catalog), "reader validation rejects corrupt fog density")
  producer:shutdown()
end

function T.field_effects_operation_publishes_the_current_asset_cache_contract()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
  local romBytes, meta = require("tests.support.FieldEffectsRomFixture").build()
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "effects.nds",
      format = "nds",
    },
    {
      {
        id = "effects-fixture",
        label = "Effects fixture",
        displayName = "Synthetic effects source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "effects-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "effects source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "effects source admission settles")
    love.timer.sleep(0.001)
  end
  local planned = ProductionPlan.create("heartgold"):profile("d" .. string.rep("8", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local families = {}
  for _, candidate in ipairs(planned.families) do
    if candidate.name == "field-effects" or candidate.name:sub(1, 14) == "field-effects." then
      families[#families + 1] = candidate
    end
  end
  Assert.isTrue(
    #families > 1,
    "the selected field-effects leaves come from ProductionPlan plus the emit.bundle root"
  )
  local session =
    producer:select(profile(runtime, "d" .. string.rep("8", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request("field-effects")
  Assert.isNil(phase1, "field-effects waits for its leaf projections before finalizing")
  Assert.isTrue(prerequisites ~= nil, "phase one surfaces the leaf prerequisites")
  for _, prerequisite in ipairs(prerequisites) do
    local leafRequest =
      assert(plan:request(prerequisite.family, {}), "leaf request resolves: " .. prerequisite.family)
    awaitReady(session, session:request(leafRequest, "required"))
    local metadata = session:lookup(reference(prerequisite.family)).metadata
    Assert.isTrue(metadata ~= nil, "leaf projection is committed: " .. prerequisite.family)
    Assert.isTrue(
      plan:adoptResult(reference(prerequisite.family), metadata),
      "leaf projection adopts: " .. prerequisite.family
    )
  end
  local phase2 = assert(
    plan:request("field-effects"),
    "field-effects finalizes once leaf projections are adopted"
  )
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "field-effects" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the field-effects finalizer job")
  awaitReady(session, session:request({
    roots = { reference("field-effects") },
    jobs = { {
      family = "field-effects",
      selector = {},
      depends = finalizeJob.depends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local marker = cache:read(FieldEffectAssetCache.markerPath())
  local index = assert(cache:loadLua(FieldEffectAssetCache.indexPath()))
  Assert.isTrue(
    FieldEffectAssetCache.isReady(cache, marker),
    "the current field-effect cache reader accepts the bundle"
  )
  Assert.equal(index.schema, require("libs.assets.src.DerivedAssetContract").fieldEffects.indexSchema)
  local lance = assert(cache:loadLua(FieldEffectAssetCache.definitionPath("lance_departure")))
  Assert.equal(lance.model.key, "field-effect:lance_departure")
  Assert.equal(#lance.clipIds, 2)
  for _, sequenceId in ipairs({ 1, 3 }) do
    local sequence = assert(lance.trainerSequences[sequenceId])
    Assert.equal(#sequence.frames, 1)
    Assert.equal(sequence.frames[1].duration, 3)
    Assert.equal(sequence.playMode, "forward")
    Assert.equal(sequence.loopStartFrameIdx, 0)
    Assert.isTrue(cache:exists(sequence.frames[1].path), "Lance trainer frame is published")
  end
  for _, gender in ipairs({ "male", "female" }) do
    local sequences = lance.flyCutIn.trainers[gender].sequences
    for _, sequenceId in ipairs({ 1, 2, 3, 6 }) do
      local sequence = assert(sequences[sequenceId])
      Assert.equal(#sequence.frames, 1)
      Assert.equal(sequence.frames[1].duration, 3)
      Assert.isTrue(cache:exists(sequence.frames[1].path), "Fly cut-in trainer frame is published")
    end
  end
  Assert.isTrue(cache:exists(lance.flyer.path), "Lance flyer image is published")
  Assert.isTrue(cache:exists(lance.flyCutIn.flyer.path), "Fly cut-in flyer image is published")
  producer:shutdown()
end

function T.field_emotes_operation_publishes_a_current_cache_reader_descriptor()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldEmoteAssetCache = require("libs.assets.src.field.FieldEmoteAssetCache")
  local romBytes, meta = require("tests.support.FieldEffectsRomFixture").build()
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "emotes.nds",
      format = "nds",
    },
    {
      {
        id = "emote-fixture",
        label = "Emote fixture",
        displayName = "Synthetic emote source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "emote-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "emote source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "emote source admission settles")
    love.timer.sleep(0.001)
  end
  local planned = ProductionPlan.create("heartgold"):profile("d" .. string.rep("9", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local family
  for _, candidate in ipairs(planned.families) do
    if candidate.name == "field-emotes" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "the selected field-emote descriptor comes from ProductionPlan")

  local session = producer:select(profile(runtime, "d" .. string.rep("9", 64), { family }, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local ticket = session:request({
    roots = { reference(family.name) },
    jobs = { requestJob(family.name) },
  }, "required")
  awaitReady(session, ticket)

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local descriptor = assert(cache:loadLua(FieldEmoteAssetCache.exclamationDescriptorPath()))
  local valid, validationError = FieldEmoteAssetCache.validateDescriptor(descriptor)
  Assert.isTrue(
    valid,
    "the current field-emote reader accepts the descriptor: " .. tostring(validationError and validationError.message)
  )
  Assert.equal(descriptor.schema, FieldEmoteAssetCache.SCHEMA)
  Assert.equal(descriptor.model.key, "field-emote:exclamation")
  Assert.isTrue(FieldEmoteAssetCache.isReady(cache, cache:read(FieldEmoteAssetCache.markerPath())))
  producer:shutdown()
end

function T.field_move_cut_in_banner_uses_edition_sources_and_publishes_reader_assets()
  -- The cut-in banner family is a Lua recipe over generic operations
  -- with an emit.bundle root; byte parity against the Lua oracle for
  -- both editions lives in native_cut_in_banner_contract_test.
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local BannerCache = require("libs.assets.src.field.FieldMoveCutInBannerAssetCache")
  local BannerSources = require("romdump.src.config.FieldMoveCutInBannerSources")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local runtime = require("portemon.runtime")
  for _, versionId in ipairs({ "heartgold", "soulsilver" }) do
    local planned = ProductionPlan.create(versionId):profile("d" .. string.rep("e", 64), {
      revision = DerivedAssetContract.revision,
      scriptApi = Schema.API_VERSION,
      sourceDigest = runtime.info().assetContractSourceDigest,
      definitions = NativeAssetContract,
    })
    local byName = {}
    for _, candidate in ipairs(planned.families) do
      byName[candidate.name] = candidate
    end
    local family =
      assert(byName["field-move-cut-in-banner"], versionId .. " cut-in banner recipe is present in ProductionPlan")
    Assert.equal(family.operation, "emit.bundle", versionId .. " cut-in banner root is the generic finalizer")
    Assert.equal(
      family.outputs.manifest.path,
      BannerCache.manifestPath(),
      versionId .. " cut-in banner manifest binding is preserved"
    )
    Assert.equal(
      family.outputs.provenance.path,
      BannerCache.provenancePath(),
      versionId .. " cut-in banner provenance binding is preserved"
    )
    Assert.equal(
      family.outputs.marker.path,
      BannerCache.markerPath(),
      versionId .. " cut-in banner marker binding is preserved"
    )
    local members = BannerSources.bannerMembers(versionId)
    local banner = assert(byName["field-move-cut-in-banner.banner"], versionId .. " banner leaf is present")
    Assert.equal(
      banner.operation,
      "nitro.g2d.screen",
      versionId .. " banner renders through the generic screen operation"
    )
    Assert.equal(
      banner.sources.character.memberId,
      members.char,
      versionId .. " banner leaf selects the edition char member"
    )
    Assert.equal(
      banner.sources.screen.memberId,
      members.screen,
      versionId .. " banner leaf selects the edition screen member"
    )
    Assert.equal(
      banner.sources.palette.memberId,
      members.palette,
      versionId .. " banner leaf selects the edition palette member"
    )
    Assert.equal(
      banner.sources.character.path,
      HgssArchives.resolve(BannerSources.ARCHIVE_ALIAS, versionId).path,
      versionId .. " banner leaf selects the curated archive"
    )
    Assert.equal(
      byName["field-move-cut-in-banner.scroll-01"].operation,
      "nitro.g2d.animation",
      versionId .. " scroll rows render through the generic animation operation"
    )
    Assert.equal(
      byName["field-move-cut-in-banner.source-facts"].operation,
      "hgss.source_facts",
      versionId .. " provenance hashes project through the generic source-facts operation"
    )
    local plan = ProductionPlan.create(versionId)
    local request, prerequisites = plan:request("field-move-cut-in-banner", {})
    Assert.isNil(request, versionId .. " cut-in banner waits for its leaf projections before finalizing")
    Assert.equal(
      #prerequisites,
      1 + #BannerSources.SCROLL_SPRITES + 1,
      versionId .. " cut-in banner has no undiscovered prerequisite"
    )
  end
end

function T.source_selected_message_bank_is_produced_for_the_current_cache_reader()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldMessageCompiler = require("romdump.src.digest.ui.FieldMessageCompiler")
  local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local Narc = require("libs.nds.src.nitro.Narc")
  local runtime = require("portemon.runtime")
  local romBytes, meta = require("tests.support.FieldEffectsRomFixture").build()
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "messages.nds",
      format = "nds",
    },
    {
      {
        id = "messages-fixture",
        label = "Messages fixture",
        displayName = "Synthetic message source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "messages-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "message source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "message source admission settles")
    love.timer.sleep(0.001)
  end
  local planned = ProductionPlan.create("heartgold"):profile("d" .. string.rep("c", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local sourcePlanFamily
  for _, candidate in ipairs(planned.families) do
    if candidate.name == "source-plan" then
      sourcePlanFamily = candidate
    end
  end
  Assert.isTrue(sourcePlanFamily ~= nil, "the current SourcePlan recipe is present")
  local bankIds = sourcePlanFamily.parameters.messageBankIds
  local selectedBankId = assert(bankIds[1], "SourcePlan selects message banks")
  local family
  for _, candidate in ipairs(planned.families) do
    if candidate.name == "message-bank" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "SourcePlan-selected message bank has a ProductionPlan family for FieldMessageCache")

  local archiveInfo = HgssArchives.resolve("messages", "heartgold")
  Assert.equal(family.sources.archive.path, archiveInfo.path, "the recipe selects the Lua-owned messages archive path")
  local luaSource = {}
  function luaSource:read(fileId)
    return fileId == 0 and meta.messagesArchive or nil
  end
  function luaSource:resolvedNarc(alias)
    if alias ~= "messages" then
      return nil
    end
    return {
      symbol = archiveInfo.symbol,
      alias = archiveInfo.alias,
      narcId = archiveInfo.narcId,
      path = archiveInfo.path,
      fileId = 0,
    }
  end
  function luaSource:openNarc(alias)
    if alias ~= "messages" then
      return nil
    end
    return Narc.open(meta.messagesArchive, archiveInfo.path)
  end
  function luaSource:metadata()
    return { sha1 = sha1 }
  end
  function luaSource:version()
    return "heartgold"
  end
  local luaCompiler = FieldMessageCompiler.newSession(luaSource)
  local luaBundle, luaError = luaCompiler:compileBank(selectedBankId)
  Assert.isTrue(luaBundle ~= nil, "Lua compiler oracle compiles the selected source bank: " .. tostring(luaError))
  Assert.equal(
    luaBundle.dependencies.messageNarc.path,
    family.sources.archive.path,
    "Lua compiler provenance and the operation recipe name the same archive path"
  )
  Assert.equal(luaBundle.dependencies.versionRomSha1, sha1, "Lua compiler provenance uses the verified source identity")
  local messageArchive = assert(Narc.open(meta.messagesArchive, archiveInfo.path))
  local selectedMember = assert(messageArchive:readMember(selectedBankId))
  local selectedMemberSha1 = love.data.hash("sha1", selectedMember):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  Assert.equal(
    luaBundle.dependencies["bank" .. selectedBankId .. "MemberSha1"],
    selectedMemberSha1,
    "Lua compiler provenance hashes the selected source member"
  )

  local session = producer:select(
    profile(runtime, "d" .. string.rep("c", 64), { sourcePlanFamily, family }, sha1),
    nil,
    "interactive"
  )
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local sourcePlanReference = { family = sourcePlanFamily.name, selector = {} }
  local ticket = session:request({
    roots = { { family = family.name, selector = { bankId = selectedBankId } } },
    jobs = {
      { family = sourcePlanFamily.name, selector = {}, depends = {} },
      { family = family.name, selector = { bankId = selectedBankId }, depends = { sourcePlanReference } },
    },
  }, "required")
  awaitReady(session, ticket)

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.isTrue(
    FieldMessageCache.isBankReady(cache, selectedBankId),
    "the selected compact bank passes the current FieldMessageCache reader"
  )
  Assert.equal(
    cache:read(FieldMessageCache.bankPath(selectedBankId)),
    luaBundle.data:getString(),
    "the committed native bank bytes match the current Lua compiler oracle"
  )
  luaCompiler:close()
  luaBundle.data:release()
  producer:shutdown()
end

function T.source_selected_audio_bank_publishes_the_current_audio_cache_closure()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local SourcePlan = require("romdump.src.build.SourcePlan")
  local AudioCache = require("libs.assets.src.audio.AudioCache")
  local AudioCacheValidator = require("libs.assets.src.audio.AudioCacheValidator")
  local AudioCompiler = require("romdump.src.digest.audio.AudioCompiler")
  local Swar = require("libs.nds.src.nitro.sound.Swar")
  local runtime = require("portemon.runtime")
  local NdsRom = require("romdump.src.source.NdsRom")
  local RomSource = require("romdump.src.source.RomSource")

  local sequence = require("tests.support.SseqFixture").build({
    { op = "fe", mask = 3 },
    { op = "program", program = 7 },
    {
      op = "prefix",
      kind = "random",
      command = {
        op = "note",
        key = 60,
        velocity = 200,
        duration = { kind = "random", lo = -5, hi = 9 },
      },
    },
    {
      op = "prefix",
      kind = "variable",
      command = {
        op = "note",
        key = 62,
        velocity = 90,
        duration = { kind = "variable", var = 4 },
      },
    },
    { op = "note", key = 64, velocity = 80, duration = 300 },
    { op = "wait", duration = 5 },
    {
      op = "prefix",
      kind = "variable",
      command = { op = "wait", duration = { kind = "variable", var = 2 } },
    },
    { op = "u8", command = 0xC0, amount = 64 },
    { op = "u8", command = 0xC3, amount = 200 },
    { op = "u8", command = 0xC4, amount = 128 },
    { op = "u8", command = 0xD5, amount = 33 },
    { op = "u8", command = 0xD7, amount = 1 },
    { op = "u16", command = 0xE1, amount = 500 },
    { op = "u16", command = 0xE3, amount = 65534 },
    { op = "u16", command = 0xE0, amount = 300 },
    { op = "setvar", var = 3, amount = 65535 },
    {
      op = "prefix",
      kind = "random",
      command = {
        op = "addvar",
        var = 3,
        amount = { kind = "random", lo = 10, hi = -3 },
      },
    },
    { op = "cmp_eq", var = 3, amount = 10 },
    { op = "cmp_ne", var = 3, amount = 65521 },
    { op = "nop_op", command = 0x82 },
    { op = "raw", bytes = string.char(0xB7, 5, 0x34, 0x12) },
    { op = "u8", command = 0xD8, amount = 9 },
    { op = "u16", command = 0xE2, amount = 123 },
    { op = "nop_op", command = 0xF0 },
    { op = "nop_op", command = 0xFE },
    { op = "u8", command = 0xD6, amount = 7 },
    { op = "note", key = 65, velocity = 70, duration = 4 },
    { op = "fin" },
    { op = "raw", bytes = string.char(0xA0, 0xFF, 0x00) },
  })
  local controlSequence = require("tests.support.SseqFixture").build({
    { op = "fe", mask = 3 },
    { op = "program", program = 1 },
    { op = "call", target = { cmd = 17 } },
    { op = "jump", target = { cmd = 7 } },
    { op = "raw", bytes = string.char(0x00, 0xFF, 0xA0) },
    { op = "note", key = 1, velocity = 50, duration = 2 },
    { op = "note", key = 66, velocity = 80, duration = 6 },
    { op = "u8", command = 0xD4, amount = 2 },
    { op = "note", key = 67, velocity = 70, duration = 3 },
    { op = "raw", bytes = string.char(0xFC) },
    { op = "cmp_eq", var = 0, amount = 1 },
    {
      op = "prefix",
      kind = "if",
      command = { op = "note", key = 75, velocity = 60, duration = 2 },
    },
    { op = "open_track", track = 1, target = { cmd = 29 } },
    { op = "open_track", track = 0, target = { cmd = 15 } },
    { op = "note", key = 76, velocity = 60, duration = 2 },
    { op = "fin" },
    { op = "note", key = 68, velocity = 60, duration = 2 },
    { op = "call", target = { cmd = 20 } },
    { op = "ret" },
    { op = "note", key = 70, velocity = 60, duration = 2 },
    { op = "call", target = { cmd = 23 } },
    { op = "ret" },
    { op = "note", key = 72, velocity = 60, duration = 2 },
    { op = "call", target = { cmd = 27 } },
    { op = "note", key = 73, velocity = 60, duration = 2 },
    { op = "ret" },
    { op = "note", key = 74, velocity = 60, duration = 2 },
    { op = "ret" },
    { op = "note", key = 80, velocity = 60, duration = 2 },
    { op = "fin" },
  })
  local loopSequence = require("tests.support.SseqFixture").build({
    { op = "program", program = 3 },
    {
      op = "prefix",
      kind = "if",
      command = { op = "call", target = { cmd = 17 } },
    },
    { op = "note", key = 51, velocity = 60, duration = 2 },
    {
      op = "prefix",
      kind = "variable",
      command = {
        op = "u8",
        command = 0xD4,
        amount = { kind = "variable", var = 2 },
      },
    },
    { op = "note", key = 52, velocity = 60, duration = 2 },
    { op = "raw", bytes = string.char(0xFC) },
    { op = "u8", command = 0xD4, amount = 2 },
    { op = "u8", command = 0xD4, amount = 2 },
    { op = "u8", command = 0xD4, amount = 2 },
    { op = "u8", command = 0xD4, amount = 2 },
    { op = "note", key = 53, velocity = 60, duration = 2 },
    { op = "raw", bytes = string.char(0xFC) },
    { op = "raw", bytes = string.char(0xFC) },
    { op = "raw", bytes = string.char(0xFC) },
    { op = "note", key = 54, velocity = 60, duration = 2 },
    { op = "fin" },
    { op = "note", key = 55, velocity = 60, duration = 2 },
    { op = "ret" },
  })
  local bank = require("tests.support.SbnkFixture").build({
    {
      type = 1,
      param = {
        swav = 0,
        swarSlot = 0,
        rootKey = 60,
        attack = 127,
        decay = 0,
        sustain = 127,
        release = 127,
        pan = 64,
      },
    },
    {
      type = 2,
      param = { swav = 13, swarSlot = 0, rootKey = 57, attack = 9, decay = 8, sustain = 70, release = 6, pan = 40 },
    },
    {
      type = 3,
      param = { swav = 0, swarSlot = 0, rootKey = 58, attack = 7, decay = 6, sustain = 60, release = 5, pan = 96 },
    },
    {
      type = 0x11,
      keys = { 48, 42, 72 },
      leaves = {
        {
          type = 1,
          param = {
            swav = 0,
            swarSlot = 0,
            rootKey = 40,
            attack = 12,
            decay = 3,
            sustain = 90,
            release = 18,
            pan = 32,
          },
        },
        {
          type = 1,
          param = {
            swav = 7,
            swarSlot = 0,
            rootKey = 50,
            attack = 13,
            decay = 4,
            sustain = 91,
            release = 19,
            pan = 48,
          },
        },
        {
          type = 1,
          param = {
            swav = 1,
            swarSlot = 0,
            rootKey = 70,
            attack = 14,
            decay = 5,
            sustain = 92,
            release = 20,
            pan = 80,
          },
        },
      },
    },
    {
      type = 5,
      param = { swav = 0, swarSlot = 0, rootKey = 60, attack = 1, decay = 2, sustain = 3, release = 4, pan = 5 },
    },
    {
      type = 0x10,
      minKey = 36,
      maxKey = 38,
      leaves = {
        {
          type = 1,
          param = {
            swav = 0,
            swarSlot = 0,
            rootKey = 36,
            attack = 15,
            decay = 5,
            sustain = 93,
            release = 21,
            pan = 33,
          },
        },
        {
          type = 5,
          param = { swav = 0, swarSlot = 0, rootKey = 37, attack = 1, decay = 2, sustain = 3, release = 4, pan = 5 },
        },
        {
          type = 2,
          param = {
            swav = 13,
            swarSlot = 0,
            rootKey = 38,
            attack = 16,
            decay = 6,
            sustain = 94,
            release = 22,
            pan = 34,
          },
        },
      },
    },
    {
      type = 0x11,
      keys = { 48, 72 },
      leaves = {
        {
          type = 5,
          param = { swav = 0, swarSlot = 0, rootKey = 40, attack = 1, decay = 2, sustain = 3, release = 4, pan = 5 },
        },
        {
          type = 2,
          param = {
            swav = 9,
            swarSlot = 0,
            rootKey = 70,
            attack = 17,
            decay = 7,
            sustain = 95,
            release = 23,
            pan = 81,
          },
        },
      },
    },
  })
  local emptyBank = require("tests.support.SbnkFixture").build({
    {
      type = 3,
      param = {
        swav = 0,
        swarSlot = 0,
        rootKey = 41,
        attack = 5,
        decay = 4,
        sustain = 80,
        release = 7,
        pan = 55,
      },
    },
  })
  local waveArchive = require("tests.support.SwarFixture").build({
    require("tests.support.SwarFixture").pcm16({ 0, 4096, -4096, 0 }),
    require("tests.support.SwarFixture").pcm16({ 2048, -2048, 1024, -1024 }),
  })
  local decodedWaveArchive = assert(Swar.decode(waveArchive))
  Assert.equal(decodedWaveArchive.waveCount, 2, "the fixture SWAR contains both zero-based members")
  local soundArchive = require("tests.support.SdatFixture").build({
    sequences = {
      [0] = { bankId = 0, playerId = 0 },
      [1] = { bankId = 0, playerId = 0 },
      [2] = { bankId = 0, playerId = 0 },
    },
    banks = {
      [0] = { waveArchives = { 0, 0xFFFF, 0xFFFF, 0xFFFF } },
      [1] = { waveArchives = { 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF } },
    },
    waveArchives = { [0] = {} },
    players = { [0] = { maxSequences = 8, channelMask = 0xFFFF, heapSize = 0x1000 } },
    payloads = {
      [0] = sequence,
      [1] = controlSequence,
      [2] = loopSequence,
      [3] = bank,
      [4] = emptyBank,
      [5] = waveArchive,
    },
    extraFiles = 0,
  })
  local romBytes, meta = require("tests.support.FieldEffectsRomFixture").build(soundArchive)
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local version = {
    id = "heartgold",
    sha1 = sha1,
    gameCode = meta.gameCode,
    expectedSize = #romBytes,
    label = "Synthetic HeartGold",
    displayName = "Synthetic HeartGold",
  }
  local versions = {
    forGameCode = function(code)
      return code == version.gameCode and version or nil
    end,
    forSha1 = function(digest)
      return digest == version.sha1 and version or nil
    end,
  }
  local oracleRom = assert(NdsRom.open(RomSource.fromString(romBytes, "audio-bank-oracle.nds"), versions))
  local sdatFileId
  for fileId, entry in pairs(oracleRom:fileMap()) do
    if entry.sourcePath == AudioCompiler.SOURCE_PATH then
      sdatFileId = fileId
    end
  end
  Assert.isTrue(sdatFileId ~= nil, "the synthetic cartridge maps the configured SDAT path")
  Assert.equal(
    oracleRom:readFatFile(sdatFileId),
    soundArchive,
    "the configured SDAT path points at the complete synthetic archive"
  )
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "audio-bank.nds",
      format = "nds",
    },
    {
      {
        id = "audio-bank-fixture",
        label = "Audio bank fixture",
        displayName = "Synthetic audio source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "audio-bank-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "audio source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "audio source admission settles")
    love.timer.sleep(0.001)
  end

  local planned = ProductionPlan.create("heartgold"):profile("d" .. string.rep("c", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local sourcePlanFamily, bankFamily
  for _, candidate in ipairs(planned.families) do
    if candidate.name == "source-plan" then
      sourcePlanFamily = candidate
    end
    if candidate.name == "audio-bank" then
      bankFamily = candidate
    end
  end
  Assert.isTrue(sourcePlanFamily ~= nil, "the current SourcePlan recipe is present")
  Assert.isTrue(bankFamily ~= nil, "SourcePlan-selected audio bank has a ProductionPlan family for AudioCache")

  local sourcePlanReference = { family = sourcePlanFamily.name, selector = {} }
  local session = producer:select(
    profile(runtime, "d" .. string.rep("c", 64), { sourcePlanFamily, bankFamily }, sha1),
    nil,
    "interactive"
  )
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local sourcePlanTicket = session:request({
    roots = { { family = sourcePlanFamily.name, selector = {} } },
    jobs = { { family = sourcePlanFamily.name, selector = {}, depends = {} } },
  }, "required")
  awaitReady(session, sourcePlanTicket)
  local sourceInventory =
    assert(session:observe(sourcePlanTicket).metadata, "the native SourcePlan exposes its selected source inventory")
  Assert.deepEqual(sourceInventory.audioBankIds, { 0, 1 }, "SourcePlan selects the fixture banks")
  local bankPlan = { bankId = 0, sequenceIds = {} }
  for _, candidate in ipairs(sourceInventory.audioSequences) do
    if candidate.bankId == 0 and (bankPlan.sequenceIds[#bankPlan.sequenceIds] ~= candidate.sequenceId) then
      bankPlan.sequenceIds[#bankPlan.sequenceIds + 1] = candidate.sequenceId
    end
  end
  Assert.deepEqual(bankPlan.sequenceIds, { 0, 1, 2 }, "SourcePlan selects the fixture sequences")
  local oracleSamples, oracleMetadata = {}, {}
  local oracleSource = {}
  function oracleSource:readSourcePath(path)
    Assert.equal(path, AudioCompiler.SOURCE_PATH)
    return meta.soundArchive
  end
  function oracleSource:metadata()
    return { sha1 = sha1 }
  end
  function oracleSource:version()
    return "heartgold"
  end
  function oracleSource:fileIdForPath(path)
    Assert.equal(path, AudioCompiler.SOURCE_PATH)
    return sdatFileId
  end
  local oracle, oracleError = AudioCompiler.compileBank(oracleSource, bankPlan, function(key, metadata, pcm)
    oracleSamples[key] = pcm
    oracleMetadata[key] = metadata
  end)
  Assert.isTrue(oracle ~= nil, "Lua AudioCompiler oracle compiles the selected closure: " .. tostring(oracleError))
  local oracleSplit = assert(oracle.bank.instruments[3], "the Lua oracle retains the key-split program")
  Assert.equal(oracleSplit.kind, "key_split", "the Lua oracle preserves the key-split kind")
  Assert.deepEqual(
    {
      { lowKey = oracleSplit.ranges[1].lowKey, highKey = oracleSplit.ranges[1].highKey },
      { lowKey = oracleSplit.ranges[2].lowKey, highKey = oracleSplit.ranges[2].highKey },
    },
    { { lowKey = 0, highKey = 48 }, { lowKey = 49, highKey = 72 } },
    "the Lua oracle ignores the unreachable 42 high after 48"
  )
  local oracleSampleCount = 0
  for _ in pairs(oracleSamples) do
    oracleSampleCount = oracleSampleCount + 1
  end
  Assert.equal(oracleSampleCount, 2, "the Lua oracle never resolves absent SWAV 7 on the unreachable leaf")
  Assert.equal(
    oracle.bank.instruments[0].voice.generator.kind,
    "sample",
    "the direct PCM program lowers to a sample voice"
  )
  Assert.equal(oracle.bank.instruments[1].voice.generator.kind, "square", "the PSG program lowers to a square voice")
  Assert.equal(oracle.bank.instruments[1].voice.generator.duty, 5, "the PSG duty comes from its SBNK SWAV field")
  Assert.equal(oracle.bank.instruments[2].voice.generator.kind, "noise", "the noise program lowers to a noise voice")
  Assert.deepEqual(
    oracle.bank.instruments[4],
    { kind = "direct", voice = { kind = "dummy" } },
    "the direct dummy program lowers to a dummy voice"
  )
  local oracleDrums = assert(oracle.bank.instruments[5], "the Lua oracle retains the drum-set program")
  Assert.equal(oracleDrums.kind, "drum_set", "the Lua oracle preserves the drum-set kind")
  Assert.equal(oracleDrums.lowKey, 36, "the drum-set low key comes from its SBNK range")
  Assert.equal(oracleDrums.highKey, 38, "the drum-set high key comes from its SBNK range")
  Assert.equal(oracleDrums.voices[1].generator.kind, "sample", "the first drum leaf lowers to a sample voice")
  Assert.deepEqual(oracleDrums.voices[2], { kind = "dummy" }, "the dummy drum leaf lowers to a dummy voice")
  Assert.equal(oracleDrums.voices[3].generator.kind, "square", "the PSG drum leaf lowers to a square voice")
  Assert.equal(oracleDrums.voices[3].generator.duty, 5, "the PSG drum duty wraps modulo 8")
  local oracleDummySplit = assert(oracle.bank.instruments[6], "the Lua oracle retains the dummy-leaf key split")
  Assert.deepEqual(
    oracleDummySplit.ranges[1].voice,
    { kind = "dummy" },
    "the dummy key-split leaf lowers to a dummy voice"
  )
  Assert.equal(
    oracleDummySplit.ranges[2].voice.generator.duty,
    1,
    "the key-split PSG duty wraps modulo 8"
  )
  local ticket = session:request({
    roots = { { family = bankFamily.name, selector = { bankId = 0 } } },
    jobs = { { family = bankFamily.name, selector = { bankId = 0 }, depends = { sourcePlanReference } } },
  }, "required")
  awaitReady(session, ticket)

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.isTrue(bankPlan ~= nil, "the requested bank belongs to the committed SourcePlan")
  Assert.equal(#sourceInventory.audioBankIds, 2, "the fixture selects two source audio banks")
  local problem = AudioCacheValidator.validateBankClosure(cache, 0, bankPlan.sequenceIds)
  Assert.isTrue(problem == nil, "the current AudioCache reader accepts the bank closure: " .. tostring(problem))

  local committedBank = cache:loadLua(AudioCache.bankPath(0))
  Assert.deepEqual(committedBank, oracle.bank, "the committed bank record matches AudioCompiler")
  local split = assert(committedBank.instruments[3], "the key-split program is retained")
  Assert.equal(split.kind, "key_split", "the key-split program keeps its instrument kind")
  Assert.deepEqual(
    {
      { lowKey = split.ranges[1].lowKey, highKey = split.ranges[1].highKey },
      { lowKey = split.ranges[2].lowKey, highKey = split.ranges[2].highKey },
    },
    { { lowKey = 0, highKey = 48 }, { lowKey = 49, highKey = 72 } },
    "ordered key windows preserve Lua's first-reachable-high semantics"
  )
  for _, sequenceId in ipairs(bankPlan.sequenceIds) do
    Assert.deepEqual(
      cache:loadLua(AudioCache.sequencePath(sequenceId)),
      oracle.sequences[sequenceId],
      "the committed sequence record matches AudioCompiler"
    )
  end
  local sampleCount = 0
  for key, expectedBytes in pairs(oracleSamples) do
    Assert.equal(
      cache:read(AudioCache.samplePath(key)),
      expectedBytes,
      "each committed sample payload matches AudioCompiler"
    )
    sampleCount = sampleCount + 1
  end
  Assert.equal(sampleCount, 2, "direct and reachable split leaves produce two semantic samples")
  for key, expected in pairs(oracleMetadata) do
    Assert.deepEqual(
      cache:loadLua(AudioCache.sampleMetadataPath(key)),
      expected,
      "sample metadata matches AudioCompiler for " .. key
    )
  end
  Assert.equal(ticket and session:observe(ticket).state, "ready", "the producer receipt is ready")

  local emptyOracle, emptyOracleError = AudioCompiler.compileBank(
    oracleSource,
    { bankId = 1, sequenceIds = {} },
    function(key)
      error("the empty-sequence bank streams no samples, got " .. tostring(key))
    end
  )
  Assert.isTrue(emptyOracle ~= nil, "the Lua oracle compiles the empty-sequence bank: " .. tostring(emptyOracleError))
  local emptyTicket = session:request({
    roots = { { family = bankFamily.name, selector = { bankId = 1 } } },
    jobs = { { family = bankFamily.name, selector = { bankId = 1 }, depends = { sourcePlanReference } } },
  }, "required")
  awaitReady(session, emptyTicket)
  cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emptyProblem = AudioCacheValidator.validateBankClosure(cache, 1, {})
  Assert.isTrue(
    emptyProblem == nil,
    "the current AudioCache reader accepts the empty-sequence bank closure: " .. tostring(emptyProblem)
  )
  Assert.deepEqual(
    cache:loadLua(AudioCache.bankPath(1)),
    emptyOracle.bank,
    "the empty-sequence bank record matches AudioCompiler"
  )
  producer:shutdown()
end

function T.source_plan_selected_audio_catalog_matches_the_current_cache_reader()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local SourcePlan = require("romdump.src.build.SourcePlan")
  local AudioCache = require("libs.assets.src.audio.AudioCache")
  local AudioCacheValidator = require("libs.assets.src.audio.AudioCacheValidator")
  local AudioCacheWriter = require("romdump.src.digest.audio.AudioCacheWriter")
  local AudioCompiler = require("romdump.src.digest.audio.AudioCompiler")
  local runtime = require("portemon.runtime")
  local NdsRom = require("romdump.src.source.NdsRom")
  local RomSource = require("romdump.src.source.RomSource")

  local sequence = require("tests.support.SseqFixture").build({
    { op = "program", program = 0 },
    { op = "note", key = 60, velocity = 100, duration = 3 },
    { op = "fin" },
  })
  local bank = require("tests.support.SbnkFixture").build({
    {
      type = 1,
      param = {
        swav = 0,
        swarSlot = 0,
        rootKey = 60,
        attack = 127,
        decay = 0,
        sustain = 127,
        release = 127,
        pan = 64,
      },
    },
  })
  local waveArchive = require("tests.support.SwarFixture").build({
    require("tests.support.SwarFixture").pcm16({ 0, 4096, -4096, 0 }),
  })
  local soundArchive = require("tests.support.SdatFixture").build({
    sequences = { [0] = { bankId = 0, playerId = 0 } },
    banks = { [0] = { waveArchives = { 0, 0xFFFF, 0xFFFF, 0xFFFF } } },
    waveArchives = { [0] = {} },
    players = { [0] = { maxSequences = 1, channelMask = 0xFFFF, heapSize = 0x1000 } },
    payloads = { [0] = sequence, [1] = bank, [2] = waveArchive },
    extraFiles = 0,
  })
  local romBytes, meta = require("tests.support.FieldEffectsRomFixture").build(soundArchive)
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local version = {
    id = "heartgold",
    sha1 = sha1,
    gameCode = meta.gameCode,
    expectedSize = #romBytes,
    label = "Synthetic HeartGold",
    displayName = "Synthetic HeartGold",
  }
  local versions = {
    forGameCode = function(code)
      return code == version.gameCode and version or nil
    end,
    forSha1 = function(digest)
      return digest == version.sha1 and version or nil
    end,
  }
  local oracleRom = assert(NdsRom.open(RomSource.fromString(romBytes, "audio-catalog-oracle.nds"), versions))
  local sdatFileId
  for fileId, entry in pairs(oracleRom:fileMap()) do
    if entry.sourcePath == AudioCompiler.SOURCE_PATH then
      sdatFileId = fileId
    end
  end
  Assert.isTrue(sdatFileId ~= nil, "the synthetic cartridge maps the configured SDAT path")
  Assert.equal(
    oracleRom:readFatFile(sdatFileId),
    soundArchive,
    "the configured SDAT path points at the complete synthetic archive"
  )
  local oracleSource = {}
  function oracleSource:readSourcePath(path)
    Assert.equal(path, AudioCompiler.SOURCE_PATH)
    return soundArchive
  end
  function oracleSource:metadata()
    return { sha1 = sha1 }
  end
  function oracleSource:version()
    return "heartgold"
  end
  function oracleSource:fileIdForPath(path)
    Assert.equal(path, AudioCompiler.SOURCE_PATH)
    return sdatFileId
  end
  local oracle, oracleError = AudioCompiler.planSource(oracleSource)
  Assert.isTrue(oracle ~= nil, "Lua AudioCompiler plans the source catalog: " .. tostring(oracleError))

  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "audio-catalog.nds",
      format = "nds",
    },
    {
      {
        id = "audio-catalog-fixture",
        label = "Audio catalog fixture",
        displayName = "Synthetic audio source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "audio-catalog-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "audio source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "audio source admission settles")
    love.timer.sleep(0.001)
  end

  local planned = ProductionPlan.create("heartgold"):profile("d" .. string.rep("c", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local sourcePlanFamily, catalogFamily, bankFamily, summaryFamily
  for _, candidate in ipairs(planned.families) do
    if candidate.name == "source-plan" then
      sourcePlanFamily = candidate
    end
    if candidate.name == "audio-catalog" then
      catalogFamily = candidate
    end
    if candidate.name == "audio-bank" then
      bankFamily = candidate
    end
    if candidate.name == "audio-summary" then
      summaryFamily = candidate
    end
  end
  Assert.isTrue(sourcePlanFamily ~= nil, "the current SourcePlan recipe is present")
  Assert.isTrue(catalogFamily ~= nil, "the current audio catalog recipe is present")
  Assert.isTrue(bankFamily ~= nil, "the current audio bank recipe is present")
  Assert.isTrue(summaryFamily ~= nil, "SourcePlan-selected audio bank closures have an AudioCache summary recipe")
  local session = producer:select(
    profile(
      runtime,
      "d" .. string.rep("c", 64),
      { sourcePlanFamily, catalogFamily, bankFamily, summaryFamily },
      sha1,
      "heartgold"
    ),
    nil,
    "interactive"
  )
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local sourcePlanTicket = session:request({
    roots = { { family = sourcePlanFamily.name, selector = {} } },
    jobs = { { family = sourcePlanFamily.name, selector = {}, depends = {} } },
  }, "required")
  awaitReady(session, sourcePlanTicket)
  local sourceInventory =
    assert(session:observe(sourcePlanTicket).metadata, "the native SourcePlan exposes its selected source inventory")
  Assert.deepEqual(sourceInventory.audioBankIds, { 0 }, "SourcePlan selects the fixture bank")
  Assert.equal(#sourceInventory.audioSequences, 1, "SourcePlan selects one fixture sequence")
  Assert.equal(sourceInventory.audioSequences[1].sequenceId, 0, "SourcePlan selects sequence zero")
  Assert.equal(sourceInventory.audioSequences[1].bankId, 0, "SourcePlan binds sequence zero to bank zero")
  local bankPlans = oracle.plan.bankPlans
  Assert.equal(#bankPlans, 1, "the source fixture has one planned audio bank closure")
  local bankPlan = bankPlans[1]
  local summaryPrerequisites = {
    { family = sourcePlanFamily.name, selector = {} },
    { family = catalogFamily.name, selector = {} },
    { family = bankFamily.name, selector = { bankId = bankPlan.bankId } },
  }
  local summaryAvailable = pcall(function()
    session:request({
      roots = { { family = summaryFamily.name, selector = {} } },
      jobs = { { family = summaryFamily.name, selector = {}, depends = summaryPrerequisites } },
    }, "required")
  end)
  Assert.isFalse(summaryAvailable, "summary cannot be requested until catalog and selected bank jobs are defined")
  Assert.isTrue(catalogFamily ~= nil, "SourcePlan-selected audio membership has an AudioCache catalog recipe")
  local catalogTicket = session:request({
    roots = { { family = catalogFamily.name, selector = {} } },
    jobs = {
      {
        family = catalogFamily.name,
        selector = {},
        depends = {
          { family = sourcePlanFamily.name, selector = {} },
        },
      },
    },
  }, "required")
  awaitReady(session, catalogTicket)
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local committedIndex = assert(cache:loadLua(AudioCache.indexPath()), "audio catalog index is committed")
  local problem = AudioCacheValidator.validateCatalog(committedIndex)
  Assert.isTrue(problem == nil, "AudioCache accepts the catalog: " .. tostring(problem))
  Assert.deepEqual(
    committedIndex,
    oracle.plan.index,
    "the committed index preserves Lua sequence/bank/player records and symbol aliases"
  )

  local bankTicket = session:request({
    roots = { { family = bankFamily.name, selector = { bankId = bankPlan.bankId } } },
    jobs = {
      {
        family = bankFamily.name,
        selector = { bankId = bankPlan.bankId },
        depends = {
          { family = sourcePlanFamily.name, selector = {} },
        },
      },
    },
  }, "required")
  awaitReady(session, bankTicket)
  local completedCache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  problem = AudioCacheValidator.validateWithIndex(completedCache, committedIndex)
  Assert.isTrue(
    problem == nil,
    "the current AudioCache full reader accepts the committed selected closure: " .. tostring(problem)
  )

  local dependencies = {
    { family = sourcePlanFamily.name, selector = {} },
    { family = catalogFamily.name, selector = {} },
    { family = bankFamily.name, selector = { bankId = bankPlan.bankId } },
  }
  local summaryTicket = session:request({
    roots = { { family = summaryFamily.name, selector = {} } },
    jobs = { { family = summaryFamily.name, selector = {}, depends = dependencies } },
  }, "required")
  awaitReady(session, summaryTicket)
  local summaryFact = assert(
    session:observe(summaryTicket).metadata,
    "audio summary publishes its receipt marker as typed result metadata"
  )
  local catalogMarker = AudioCacheWriter.catalogMarker(oracle.plan, oracle.identity)
  local summaryMarker = AudioCacheWriter.summaryMarker(oracle.plan, catalogMarker)
  Assert.equal(
    summaryFact.marker,
    summaryMarker,
    "the committed audio summary receipt matches AudioCacheWriter.summaryMarker"
  )
  local summaryLookup = session:lookup({ family = summaryFamily.name, selector = {} })
  Assert.equal(
    #summaryLookup.fact.depends,
    #dependencies,
    "summary completion records SourcePlan, catalog, and every selected bank prerequisite"
  )
  producer:shutdown()
end

function T.source_plan_selected_message_summary_has_a_cache_index_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local runtime = require("portemon.runtime")
  local romBytes, meta = require("tests.support.FieldEffectsRomFixture").build()
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "message-summary.nds",
      format = "nds",
    },
    {
      {
        id = "message-summary-fixture",
        label = "Message summary fixture",
        displayName = "Synthetic message-summary source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "message-summary-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "message-summary source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "message-summary source admission settles")
    love.timer.sleep(0.001)
  end
  local planned = ProductionPlan.create("heartgold"):profile("d" .. string.rep("c", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local sourcePlanFamily, summaryFamily
  for _, candidate in ipairs(planned.families) do
    if candidate.name == "source-plan" then
      sourcePlanFamily = candidate
    end
    if candidate.name == "message-summary" then
      summaryFamily = candidate
    end
  end
  Assert.isTrue(sourcePlanFamily ~= nil, "the current SourcePlan family is declared")
  Assert.isTrue(
    summaryFamily ~= nil,
    "SourcePlan-selected message banks have a family-index recipe for FieldMessageCache.isReady"
  )

  local bankFamily
  for _, candidate in ipairs(planned.families) do
    if candidate.name == "message-bank" then
      bankFamily = candidate
    end
  end
  Assert.isTrue(bankFamily ~= nil, "the current message-bank producer recipe is declared")
  Assert.deepEqual(
    summaryFamily.parameters.value,
    literal({
      schema = require("libs.assets.src.field.FieldMessageCache").INDEX_SCHEMA,
      version = "heartgold",
      bankIds = sourcePlanFamily.parameters.messageBankIds,
    }),
    "message summary emits the exact current tagged Lua index selection"
  )
  Assert.deepEqual(summaryFamily.outputs, {
    file = { kind = "file", path = require("libs.assets.src.field.FieldMessageCache").indexPath() },
  }, "message summary publishes only the current cache index")

  local session = producer:select(
    profile(runtime, "d" .. string.rep("c", 64), { sourcePlanFamily, bankFamily, summaryFamily }, sha1),
    nil,
    "interactive"
  )
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local sourcePlanRef = { family = "source-plan", selector = {} }
  local sourcePlanTicket = session:request({
    roots = { sourcePlanRef },
    jobs = { { family = sourcePlanRef.family, selector = {}, depends = {} } },
  }, "required")
  awaitReady(session, sourcePlanTicket)
  local sourceInventory =
    assert(session:observe(sourcePlanTicket).metadata, "native SourcePlan exposes its selected source inventory")
  Assert.deepEqual(
    sourceInventory.messageBankIds,
    sourcePlanFamily.parameters.messageBankIds,
    "native source discovery exposes the selected message bank IDs to Lua planning"
  )
  local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local incompleteCache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.isFalse(
    FieldMessageCache.isReady(incompleteCache),
    "SourcePlan alone cannot make an unindexed message family ready"
  )

  local plan = ProductionPlan.create("heartgold")
  Assert.isTrue(plan:adopt("source-plan", sourceInventory), "native SourcePlan inventory is adopted")
  local request, prerequisites = plan:request("message-summary", {})
  Assert.isNil(prerequisites, "message summary has a complete source inventory")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)

  local FieldMessageCompiler = require("romdump.src.digest.ui.FieldMessageCompiler")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local Narc = require("libs.nds.src.nitro.Narc")
  local archiveInfo = HgssArchives.resolve("messages", "heartgold")
  local luaSource = {}
  function luaSource:read(fileId)
    return fileId == 0 and meta.messagesArchive or nil
  end
  function luaSource:resolvedNarc(alias)
    if alias ~= "messages" then
      return nil
    end
    return {
      symbol = archiveInfo.symbol,
      alias = archiveInfo.alias,
      narcId = archiveInfo.narcId,
      path = archiveInfo.path,
      fileId = 0,
    }
  end
  function luaSource:openNarc(alias)
    if alias ~= "messages" then
      return nil
    end
    return Narc.open(meta.messagesArchive, archiveInfo.path)
  end
  function luaSource:metadata()
    return { sha1 = sha1 }
  end
  function luaSource:version()
    return "heartgold"
  end
  local luaBundle = assert(FieldMessageCompiler.compile(luaSource))
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.isTrue(
    FieldMessageCache.isReady(cache),
    "all SourcePlan-selected banks and their index pass the current FieldMessageCache reader"
  )
  local index = cache:loadLua(FieldMessageCache.indexPath())
  Assert.deepEqual(index, luaBundle.index, "the committed summary index matches Lua compiler selection")
  Assert.equal(index.version, "heartgold", "the committed index retains its selected version")
  Assert.deepEqual(
    index.bankIds,
    sourceInventory.messageBankIds,
    "the committed index preserves native SourcePlan order and membership"
  )
  for _, bankId in ipairs(index.bankIds) do
    Assert.equal(
      cache:read(FieldMessageCache.bankPath(bankId)),
      luaBundle.banks[bankId]:getString(),
      "each committed bank matches the current Lua compiler oracle"
    )
    luaBundle.banks[bankId]:release()
  end
  producer:shutdown()
end

function T.field_font_recipe_publishes_every_current_reader_asset()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
  local NarcBuilder = require("tests.support.NarcBuilder")
  local fontMembers = assert(select(5, require("tests.support.FieldFontSourceFixture").build()))
  local members = {}
  for memberId = 0, 7 do
    members[memberId + 1] = fontMembers[memberId] or ""
  end
  local rawFontArchive = NarcBuilder.build(members)
  local fontArchive = rawFontArchive:sub(1, 4) .. string.char(0xFF, 0xFE) .. rawFontArchive:sub(7)
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local fontPath = HgssArchives.resolve("font", "heartgold").path
  local tree = { files = {}, dirs = {} }
  local node = tree
  local parts = {}
  for part in fontPath:gmatch("[^/]+") do
    parts[#parts + 1] = part
  end
  for index = 1, #parts - 1 do
    local child
    for _, candidate in ipairs(node.dirs) do
      if candidate.name == parts[index] then
        child = candidate
        break
      end
    end
    if not child then
      child = { name = parts[index], files = {}, dirs = {} }
      node.dirs[#node.dirs + 1] = child
    end
    node = child
  end
  node.files[#node.files + 1] = { name = parts[#parts], content = fontArchive }
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "SYNTHETIC FONT",
    makerCode = "01",
    tree = tree,
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local NdsRom = require("romdump.src.source.NdsRom")
  local Narc = require("libs.nds.src.nitro.Narc")
  local Hashing = require("romdump.src.digest.Hashing")
  local RomSource = require("romdump.src.source.RomSource")
  local FieldFontCompiler = require("romdump.src.digest.ui.FieldFontCompiler")
  local version = {
    id = "heartgold",
    sha1 = sha1,
    gameCode = meta.gameCode,
    expectedSize = #romBytes,
    label = "Synthetic HeartGold",
    displayName = "Synthetic HeartGold",
  }
  local versions = {
    forGameCode = function(code)
      return code == version.gameCode and version or nil
    end,
    forSha1 = function(digest)
      return digest == version.sha1 and version or nil
    end,
  }
  local oracleSource = RomSource.fromString(romBytes, "field-font-oracle.nds")
  local oracleRom = assert(NdsRom.open(oracleSource, versions))
  local fontPath = require("romdump.src.config.HgssArchives").resolve("font", "heartgold").path
  local fontFileId
  for fileId, entry in pairs(oracleRom:fileMap()) do
    if entry.sourcePath == fontPath then
      fontFileId = fileId
    end
  end
  Assert.isTrue(fontFileId ~= nil, "the synthetic cartridge maps the configured font archive")
  local luaFontFile = oracleRom:fileMap()[fontFileId]
  Assert.equal(
    oracleRom:readFatFile(fontFileId),
    fontArchive,
    "the selected font path points at the complete synthetic NARC bytes"
  )
  local archiveInfo = require("romdump.src.config.HgssArchives").resolve("font", "heartgold")
  local oracleNarc = assert(Narc.open(fontArchive, fontPath))
  local oracleRomFs = {
    resolvedNarc = function(_, alias)
      Assert.equal(alias, "font")
      return {
        symbol = archiveInfo.symbol,
        alias = archiveInfo.alias,
        narcId = archiveInfo.narcId,
        fileId = fontFileId,
        path = fontPath,
      }
    end,
    read = function(_, fileId)
      Assert.equal(fileId, fontFileId)
      return fontArchive
    end,
    openNarc = function(_, alias)
      Assert.equal(alias, "font")
      return oracleNarc
    end,
    metadata = function()
      return { sha1 = sha1 }
    end,
    version = function()
      return "heartgold"
    end,
  }
  local oracleBundle = assert(FieldFontCompiler.compile(oracleRomFs, Hashing.sha1hex, Hashing.hashLua))
  oracleRom:release()
  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "field-font.nds",
      format = "nds",
    },
    {
      {
        id = "field-font-fixture",
        label = "Field font fixture",
        displayName = "Synthetic field-font source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "field-font-fixture"
  )
  local deadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "field-font source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "field-font source admission settles")
    love.timer.sleep(0.001)
  end

  local plan = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local family
  local fontFamilies = {}
  local leafByName = {}
  for _, candidate in ipairs(plan.families) do
    if candidate.name == "field-font" then
      family = candidate
      fontFamilies[#fontFamilies + 1] = candidate
    end
    if candidate.name:sub(1, 16) == "field-font.font-" then
      leafByName[candidate.name] = candidate
      fontFamilies[#fontFamilies + 1] = candidate
    end
  end
  Assert.isTrue(family ~= nil, "the field-font recipe publishes the current FieldFontCache bundle")
  Assert.equal(#fontFamilies, 4, "field-font declares one leaf per required font plus the root")
  Assert.equal(family.operation, "emit.bundle", "field-font root is the generic finalizer")
  Assert.equal(
    leafByName["field-font.font-0"].sources.font.path,
    fontPath,
    "field-font selection follows HgssArchives"
  )
  Assert.equal(
    leafByName["field-font.font-0"].operation,
    "hgss.field_font",
    "field-font leaves use the typed producer operation"
  )
  local fontArchiveRecord = HgssArchives.resolve("font", "heartgold")
  Assert.isTrue(fontArchiveRecord ~= nil, "field-font archive record resolves")
  Assert.deepEqual(family.outputs, {
    provenance = { kind = "file", path = FieldFontCache.provenancePath() },
    marker = { kind = "file", path = FieldFontCache.markerPath() },
    ["def-0"] = { kind = "file", path = FieldFontCache.defPath(0) },
    ["def-1"] = { kind = "file", path = FieldFontCache.defPath(1) },
    ["def-4"] = { kind = "file", path = FieldFontCache.defPath(4) },
  }, "field-font root declares every finalizer path required by its current writer and reader")
  Assert.deepEqual(leafByName["field-font.font-0"].outputs, {
    atlas = { kind = "file", path = FieldFontCache.atlasPath(0) },
    maskAtlas = { kind = "file", path = FieldFontCache.maskAtlasPath(0) },
    focusIndicators = { kind = "file", path = FieldFontCache.focusIndicatorsPath(0) },
  }, "field-font leaves declare every image path required by the current reader")

  local verifiedSource = sourceTicket:takeSource().source
  local inspectDeadline = love.timer.getTime() + 15
  local nativeCartridgeTicket = producer:inspectSource(verifiedSource, { kind = "cartridge" })
  while nativeCartridgeTicket:status().state ~= "ready" do
    Assert.isTrue(nativeCartridgeTicket:status().state ~= "failed", "native font cartridge inspection succeeds")
    Assert.isTrue(love.timer.getTime() < inspectDeadline, "native font cartridge inspection settles")
    love.timer.sleep(0.001)
  end
  local nativeCartridge = nativeCartridgeTicket:take()
  local nativeFontFile
  for _, entry in ipairs(nativeCartridge.files) do
    if entry.path == "romfs/" .. fontPath then
      nativeFontFile = entry
    end
  end
  Assert.isTrue(nativeFontFile ~= nil, "native cartridge inspection preserves the configured font path")
  Assert.equal(nativeFontFile.fileId, fontFileId, "native cartridge inspection assigns the same FAT identity as NdsRom")
  Assert.equal(
    nativeFontFile.offset,
    luaFontFile.offset,
    "native cartridge inspection preserves the selected font FAT offset"
  )
  Assert.equal(
    nativeFontFile.size,
    luaFontFile.size,
    "native cartridge inspection preserves the selected font FAT size"
  )
  Assert.equal(
    nativeFontFile.size,
    #fontArchive,
    "the selected font FAT span covers the complete synthetic NARC (file="
      .. tostring(nativeFontFile.size)
      .. ", narc="
      .. tostring(#fontArchive)
      .. ")"
  )
  local nativeFileTicket = producer:inspectSource(verifiedSource, { kind = "file", fileId = fontFileId })
  while nativeFileTicket:status().state ~= "ready" do
    Assert.isTrue(nativeFileTicket:status().state ~= "failed", "native font source file inspection succeeds")
    Assert.isTrue(love.timer.getTime() < inspectDeadline, "native font source file inspection settles")
    love.timer.sleep(0.001)
  end
  local nativeFile = nativeFileTicket:take()
  Assert.equal(
    nativeFile.bytes:getString(),
    fontArchive,
    "native verified-source file ID resolves to the intended synthetic font NARC"
  )
  local nativeNarcTicket = producer:inspectSource(verifiedSource, { kind = "narc", fileId = fontFileId })
  while nativeNarcTicket:status().state ~= "ready" do
    Assert.isTrue(nativeNarcTicket:status().state ~= "failed", "native font NARC directory inspection succeeds")
    Assert.isTrue(love.timer.getTime() < inspectDeadline, "native font NARC directory inspection settles")
    love.timer.sleep(0.001)
  end
  Assert.equal(
    nativeNarcTicket:take().memberCount,
    8,
    "native NARC directory resolves the same eight synthetic members"
  )

  local session = producer:select(
    profile(runtime, "d" .. string.rep("e", 64), fontFamilies, sha1, "heartgold"),
    nil,
    "interactive"
  )
  session:offerSource(verifiedSource)
  awaitActive(session)
  local requestPlan = ProductionPlan.create("heartgold")
  requestPlan.version.sha1 = sha1
  local phase1, prerequisites = requestPlan:request("field-font")
  Assert.isNil(phase1, "field-font waits for its leaf projections before finalizing")
  Assert.equal(#prerequisites, 3, "phase one surfaces exactly the field-font leaves")
  for _, leaf in ipairs(fontFamilies) do
    if leaf.name ~= "field-font" then
      local leafRequest = assert(requestPlan:request(leaf.name, {}), "leaf request resolves: " .. leaf.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(leaf.name)).metadata
      Assert.isTrue(metadata ~= nil, "leaf projection is committed: " .. leaf.name)
      Assert.isTrue(
        requestPlan:adoptResult(reference(leaf.name), metadata),
        "leaf projection adopts: " .. leaf.name
      )
    end
  end
  local phase2 = assert(requestPlan:request("field-font"), "field-font finalizes once leaves are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "field-font" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the field-font finalizer job")
  local ticket = session:request({
    roots = { reference(family.name) },
    jobs = { {
      family = "field-font",
      selector = {},
      depends = finalizeJob.depends,
      finalize = finalizeJob.finalize,
    } },
  }, "required")
  awaitReady(session, ticket)
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local marker = cache:read(FieldFontCache.markerPath())
  Assert.equal(marker, oracleBundle.marker, "field-font marker matches the current Lua compiler")
  local provenance = cache:loadLua(FieldFontCache.provenancePath())
  Assert.equal(provenance.schema, "g4-field-font-provenance-v1", "field-font provenance uses the current writer schema")
  Assert.deepEqual(
    provenance.dependencies,
    oracleBundle.dependencies,
    "field-font provenance dependencies match the current Lua compiler"
  )
  Assert.isTrue(FieldFontCache.isReady(cache, marker), "all required fonts pass the current cache reader")
  for _, fontId in ipairs(FieldFontCache.REQUIRED_FONT_IDS) do
    local expected = assert(oracleBundle.fonts[fontId])
    local definition = assert(cache:loadLua(FieldFontCache.defPath(fontId)))
    Assert.deepEqual(definition, expected.font, "font definition matches the current Lua compiler")
    local valid, reason = FieldFontCache.validateDefinition(definition)
    Assert.isTrue(valid, "font definition passes its current validator: " .. tostring(reason))
    for _, imageCase in ipairs({
      { path = FieldFontCache.atlasPath(fontId), image = expected.atlas },
      { path = FieldFontCache.maskAtlasPath(fontId), image = expected.maskAtlas },
      { path = FieldFontCache.focusIndicatorsPath(fontId), image = expected.focusIndicators },
    }) do
      local path = imageCase.path
      Assert.isTrue(cache:exists(path, "file"), "reader asset exists: " .. path)
      local image = assert(cache:readData(path))
      local imageBytes = image:getString()
      local expectedBytes =
        RasterImageFormat.encode(imageCase.image.width, imageCase.image.height, imageCase.image.pixels)
      if imageBytes ~= expectedBytes then
        local firstDifference = 1
        while
          firstDifference <= math.min(#imageBytes, #expectedBytes)
          and imageBytes:byte(firstDifference) == expectedBytes:byte(firstDifference)
        do
          firstDifference = firstDifference + 1
        end
        Assert.equal(
          imageBytes,
          expectedBytes,
          "G4IM bytes match the current Lua raster compiler: "
            .. path
            .. " actual="
            .. #imageBytes
            .. " expected="
            .. #expectedBytes
            .. " dims="
            .. imageCase.image.width
            .. "x"
            .. imageCase.image.height
            .. " pixels="
            .. #imageCase.image.pixels
            .. " firstByte="
            .. firstDifference
            .. " actualValue="
            .. tostring(imageBytes:byte(firstDifference))
            .. " expectedValue="
            .. tostring(expectedBytes:byte(firstDifference))
        )
      end
    end
  end
  producer:shutdown()
end

function T.field_entry_recipe_publishes_the_current_reader_bundle()
  -- The field-entry family is a Lua recipe over generic operations with
  -- an emit.bundle root; byte parity against the Lua oracle lives in
  -- native_field_entry_contract_test.
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldEntryCache = require("libs.assets.src.field.FieldEntryAssetCache")
  local FieldEntrySources = require("romdump.src.config.FieldEntrySources")
  local runtime = require("portemon.runtime")
  local contractProfile = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local byName = {}
  for _, candidate in ipairs(contractProfile.families) do
    byName[candidate.name] = candidate
  end
  local family = assert(byName["field-entry"], "the ProductionPlan profile includes the field-entry root family")
  Assert.equal(family.operation, "emit.bundle", "field-entry root is the generic emit.bundle finalizer")
  Assert.equal(
    family.outputs.manifest.path,
    FieldEntryCache.manifestPath(),
    "the field-entry manifest binding is preserved"
  )
  Assert.equal(
    family.outputs.provenance.path,
    FieldEntryCache.provenancePath(),
    "the field-entry provenance binding is preserved"
  )
  Assert.equal(family.outputs.marker.path, FieldEntryCache.markerPath(), "the field-entry marker binding is preserved")
  Assert.equal(
    byName["field-entry.banner-0"].operation,
    "nitro.g2d.tiles",
    "banner skins render through the generic tiles operation"
  )
  Assert.equal(
    byName["field-entry.banner-palette-0"].operation,
    "nitro.g2d.palette",
    "banner text palettes project through the generic palette operation"
  )
  Assert.equal(
    byName["field-entry.preview-0"].operation,
    "nitro.g2d.screen",
    "previews render through the generic screen operation"
  )
  Assert.equal(
    byName["field-entry.source-facts-area"].operation,
    "hgss.source_facts",
    "provenance hashes project through the generic source-facts operation"
  )
  local leafCount = 18 + #FieldEntrySources.uniqueBases() + 3
  local plan = ProductionPlan.create("heartgold")
  local request, prerequisites = plan:request("field-entry", {})
  Assert.isNil(request, "field-entry waits for its leaf projections before finalizing")
  Assert.equal(#prerequisites, leafCount, "field-entry has no undiscovered per-map prerequisite")
end

function T.map_data_produces_byte_parity_with_the_lua_oracle_and_reader()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local MapCatalog = require("romdump.src.digest.map.MapCatalog")
  local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
  local FieldMapDataCompiler = require("romdump.src.digest.field.FieldMapDataCompiler")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local NarcBuilder = require("tests.support.NarcBuilder")
  local NdsBuilder = require("tests.support.NdsBuilder")
  local ZoneEventsBuilder = require("tests.support.ZoneEventsBuilder")
  local LandDataBuilder = require("tests.support.LandDataBuilder")
  local Hashing = require("romdump.src.digest.Hashing")
  local LuaWriter = require("libs.codec.src.LuaWriter")

  local map = MapCatalog.require("MAP_NEW_BARK")
  local landMemberId = 7
  local matrixBytes = (function()
    local NB = require("tests.support.NitroBuilder")
    local name = "mat1"
    return NB.u8(1) .. NB.u8(1) .. NB.u8(0) .. NB.u8(0) .. NB.u8(#name) .. name .. NB.u16(landMemberId)
  end)()
  local landBytes = LandDataBuilder.build({ bgsPayload = "" })
  local areaBytes = (function()
    local NB = require("tests.support.NitroBuilder")
    return NB.u16(0) .. NB.u16(0) .. NB.u16(0xFFFF) .. NB.u8(1) .. NB.u8(0)
  end)()
  local lightText = table.concat({
    "0,",
    "1,11,11,11,-296,-296,-296,",
    "0,0,0,0,0,0,0,",
    "0,0,0,0,0,0,0,",
    "0,0,0,0,0,0,0,",
    "14,14,16,",
    "10,10,10,",
    "14,14,16,",
    "8,8,11,",
    "",
  }, "\r\n") .. "\r\nEOF\r\n"
  local zoneBytes = ZoneEventsBuilder.build()
  local headerBytes = ""
  local rockBytes = string.rep("\0", 4)
  local headbuttBytes = string.rep("\0", 4)

  local function tweakedNarc(members)
    local bytes = NarcBuilder.build(members)
    return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
  end
  local function sparseNarc(neededId, content)
    local members = {}
    for memberId = 0, neededId do
      members[memberId + 1] = ""
    end
    members[neededId + 1] = content
    return tweakedNarc(members)
  end
  local zoneArchive = sparseNarc(map.eventMemberId, zoneBytes)
  local scriptArchive = sparseNarc(map.scriptHeaderMemberId, headerBytes)
  local matrixArchive = sparseNarc(map.matrixMemberId, matrixBytes)
  local landArchive = sparseNarc(landMemberId, landBytes)
  local areaArchive = sparseNarc(map.areaDataMemberId, areaBytes)
  local rockArchive = sparseNarc(map.id, rockBytes)
  local headbuttArchive = sparseNarc(map.id, headbuttBytes)

  local zonePath = HgssArchives.resolve("zone_events", "heartgold").path
  local scriptPath = HgssArchives.resolve("field_script_headers", "heartgold").path
  local matrixPath = HgssArchives.resolve("map_matrices", "heartgold").path
  local landPath = HgssArchives.resolve("land_data", "heartgold").path
  local areaPath = HgssArchives.resolve("area_data", "heartgold").path
  local rockPath = HgssArchives.resolve("rock_smash_items", "heartgold").path
  local headbuttPath = HgssArchives.resolve("headbutt_encounters", "heartgold").path

  local root = { files = {}, dirs = {} }
  local function addPath(path, content)
    local parts = {}
    for part in path:gmatch("[^/]+") do
      parts[#parts + 1] = part
    end
    local parent = root
    for index = 1, #parts - 1 do
      local directory
      for _, candidate in ipairs(parent.dirs) do
        if candidate.name == parts[index] then
          directory = candidate
          break
        end
      end
      if directory == nil then
        directory = { name = parts[index], files = {}, dirs = {} }
        parent.dirs[#parent.dirs + 1] = directory
      end
      parent = directory
    end
    parent.files[#parent.files + 1] = { name = parts[#parts], content = content }
  end
  addPath(zonePath, zoneArchive)
  if scriptPath ~= zonePath then
    addPath(scriptPath, scriptArchive)
  end
  addPath(matrixPath, matrixArchive)
  addPath(landPath, landArchive)
  addPath(areaPath, areaArchive)
  addPath(rockPath, rockArchive)
  addPath(headbuttPath, headbuttArchive)
  addPath("data/area01light.txt", lightText)
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "SYNTHETIC MAP DATA",
    makerCode = "01",
    tree = root,
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)

  local contractProfile = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local family
  for _, candidate in ipairs(contractProfile.families) do
    if candidate.name == "map-data" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "the ProductionPlan profile includes the map-data compiler family")
  Assert.equal(family.operation, "hgss.map_data", "map-data is compiled by its typed producer operation")
  Assert.equal(
    family.sources.zoneEvents.path,
    zonePath,
    "the map-data zone-event source selection follows HgssArchives"
  )

  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "map-data.nds",
      format = "nds",
    },
    {
      {
        id = "map-data-fixture",
        label = "Map-data fixture",
        displayName = "Synthetic map-data source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "map-data-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "map-data source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "map-data source admission settles")
    love.timer.sleep(0.001)
  end
  local selectedProfile = profile(runtime, "d" .. string.rep("e", 64), { family }, sha1, "heartgold")
  local verifiedSource = sourceTicket:takeSource().source
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(verifiedSource)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  local request, prerequisites = plan:request("map-data", { mapId = map.id })
  Assert.isNil(prerequisites, "map-data carries no undiscovered inventory prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)

  local NdsRom = require("romdump.src.source.NdsRom")
  local RomSource = require("romdump.src.source.RomSource")
  local Narc = require("libs.nds.src.nitro.Narc")
  local oracleVersion = {
    id = "heartgold",
    sha1 = sha1,
    gameCode = meta.gameCode,
    expectedSize = meta.romSize,
    label = "Synthetic HeartGold",
    displayName = "Synthetic HeartGold",
  }
  local oracleVersions = {
    forGameCode = function(code)
      return code == oracleVersion.gameCode and oracleVersion or nil
    end,
    forSha1 = function(digest)
      return digest == oracleVersion.sha1 and oracleVersion or nil
    end,
  }
  local oracleRom = assert(NdsRom.open(RomSource.fromString(romBytes, "map-data-oracle.nds"), oracleVersions))
  local fileIdByPath = {}
  for fileId, entry in pairs(oracleRom:fileMap()) do
    fileIdByPath[entry.sourcePath] = fileId
  end
  local aliasPaths = {
    zone_events = zonePath,
    field_script_headers = scriptPath,
    map_matrices = matrixPath,
    land_data = landPath,
    area_data = areaPath,
    rock_smash_items = rockPath,
    headbutt_encounters = headbuttPath,
  }
  local narcByAlias = {}
  for alias, path in pairs(aliasPaths) do
    local archiveFileId = assert(fileIdByPath[path], "the NDS fixture maps the configured path: " .. path)
    local archiveBytes = assert(oracleRom:readFatFile(archiveFileId))
    narcByAlias[alias] = assert(Narc.open(archiveBytes, path))
  end
  local oracleFs = {
    resolvedNarc = function(_, alias)
      local info = HgssArchives.resolve(alias, "heartgold")
      return {
        symbol = info.symbol,
        alias = info.alias,
        narcId = info.narcId,
        fileId = assert(fileIdByPath[info.path], "oracle archive is selected: " .. tostring(alias)),
        path = info.path,
      }
    end,
    read = function(_, fileId)
      return assert(oracleRom:readFatFile(fileId))
    end,
    openNarc = function(_, alias)
      return assert(narcByAlias[alias])
    end,
    readSourcePath = function(_, _)
      return lightText
    end,
    metadata = function()
      return { sha1 = sha1 }
    end,
    version = function()
      return "heartgold"
    end,
  }
  local oracleBundle = assert(FieldMapDataCompiler.compile(oracleFs, map.id))
  oracleRom:release()

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local fieldPath, dependenciesPath, markerPath =
    FieldMapDataCache.fieldPath(map.id),
    FieldMapDataCache.dependenciesPath(map.id),
    FieldMapDataCache.markerPath(map.id)
  local nativeFieldBytes = assert(cache:readData(fieldPath)):getString()
  local nativeDependenciesBytes = assert(cache:readData(dependenciesPath)):getString()
  Assert.equal(
    nativeFieldBytes,
    LuaWriter.encode(oracleBundle.field),
    "the committed field record is byte-identical to the current Lua compiler"
  )
  Assert.equal(
    nativeDependenciesBytes,
    LuaWriter.encode(oracleBundle.dependencies),
    "the committed dependencies record is byte-identical to the current Lua compiler"
  )
  Assert.equal(cache:read(markerPath), oracleBundle.marker, "the committed marker matches the current Lua compiler")
  Assert.isTrue(
    FieldMapDataCache.isReady(cache, map.id, oracleBundle.marker),
    "the committed map-data passes the current cache reader"
  )
  local field = cache:loadLua(fieldPath)
  Assert.equal(field.mapId, map.id, "the committed field record carries its map identity")
  Assert.equal(field.transitionEnvironment, "outdoors", "new bark town uses the outdoor transition")
  Assert.equal(field.music.day, "SEQ_" .. map.dayMusic, "the day music carries the canonical sequence reference")
  producer:shutdown()
end

function T.raster_compose_metrics_and_bundle_adopt_typed_results()
  local runtime = require("portemon.runtime")
  local leafPath = "assets/generated/raster/leaf.g4im"
  local composePath = "assets/generated/raster/composed.g4im"
  local leafFamily = rasterFamily("raster-leaf", leafPath, 1)
  local assetRef = {
    job = { family = "raster-leaf", selector = "" },
    path = leafPath,
  }
  local composeFamily = {
    name = "raster-compose",
    operation = "raster.compose",
    sources = {},
    parameters = {
      width = 8,
      height = 8,
      layers = { { kind = "asset", asset = assetRef, composition = "replace" } },
    },
    outputs = { image = { kind = "file", path = composePath } },
    size = "normal",
  }
  local metricsFamily = {
    name = "raster-metrics",
    operation = "raster.metrics",
    sources = {},
    parameters = {
      images = { { kind = "asset", asset = assetRef } },
      opaqueBounds = true,
      bottomEdgeColors = true,
    },
    outputs = {},
    size = "normal",
  }
  local manifestPath = "data/generated/raster/manifest.lua"
  local bundleFamily = {
    name = "raster-bundle",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = manifestPath },
      complete = { kind = "file", path = "data/generated/raster/complete" },
    },
    size = "normal",
  }
  local producer = runtime.newProducer()
  local session = producer:select(
    profile(runtime, "d" .. string.rep("9", 64), { leafFamily, composeFamily, metricsFamily, bundleFamily }),
    nil,
    "interactive"
  )
  awaitActive(session)
  awaitReady(
    session,
    session:request({
      roots = { reference("raster-leaf") },
      jobs = { requestJob("raster-leaf") },
    }, "required")
  )
  local leafRaster = readRaster(session, leafPath)
  Assert.equal(leafRaster.width, 8)
  Assert.equal(leafRaster.height, 8)

  awaitReady(
    session,
    session:request({
      roots = { reference("raster-compose") },
      jobs = {
        {
          family = "raster-compose",
          selector = {},
          depends = { reference("raster-leaf") },
        },
      },
    }, "required")
  )
  local composedRaster = readRaster(session, composePath)
  Assert.equal(
    composedRaster.pixelHash,
    leafRaster.pixelHash,
    "the composed replacement layer carries the committed leaf pixels"
  )
  local composeMetadata =
    assert(session:lookup(reference("raster-compose")).metadata, "the compose result projects to Lua")
  Assert.equal(composeMetadata.path, composePath)
  Assert.equal(composeMetadata.width, 8)
  Assert.equal(composeMetadata.height, 8)

  awaitReady(
    session,
    session:request({
      roots = { reference("raster-metrics") },
      jobs = {
        {
          family = "raster-metrics",
          selector = {},
          depends = { reference("raster-leaf") },
        },
      },
    }, "required")
  )
  local metricsMetadata =
    assert(session:lookup(reference("raster-metrics")).metadata, "the metrics result projects to Lua")
  Assert.equal(metricsMetadata.imageSizes[1].width, 8)
  Assert.equal(metricsMetadata.imageSizes[1].height, 8)
  Assert.equal(metricsMetadata.opaqueBounds.x, 0)
  Assert.equal(metricsMetadata.opaqueBounds.y, 0)
  Assert.equal(metricsMetadata.opaqueBounds.width, 8)
  Assert.equal(metricsMetadata.opaqueBounds.height, 8)
  Assert.equal(type(metricsMetadata.bottomEdgeColors[1].r), "number")

  awaitReady(
    session,
    session:request({
      roots = { reference("raster-bundle") },
      jobs = {
        {
          family = "raster-bundle",
          selector = {},
          depends = { reference("raster-compose"), reference("raster-metrics") },
          finalize = {
            records = {
              { role = "manifest", kind = "lua", value = literal({ schema = "raster-contract", width = 8 }) },
              { role = "complete", kind = "bytes", value = "raster-complete" },
            },
            references = { composePath },
          },
        },
      },
    }, "required")
  )
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local manifest = cache:loadLua(manifestPath)
  Assert.equal(manifest.schema, "raster-contract")
  Assert.equal(manifest.width, 8)
  Assert.equal(cache:readData("data/generated/raster/complete"):getString(), "raster-complete")
  producer:shutdown()
end

function T.partial_snapshot_hydrates_leaves_without_a_source_then_finalizes()
  local runtime = require("portemon.runtime")
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local leafPath = "data/generated/zz-partial/leaf.g4im"
  local manifestPath = "data/generated/zz-partial/manifest.lua"
  local completePath = "data/generated/zz-partial/complete"
  local leafFamily = rasterFamily("zz-partial.leaf", leafPath, 0)
  local bundleFamily = {
    name = "zz-partial.root",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = manifestPath },
      complete = { kind = "file", path = completePath },
    },
    size = "normal",
  }
  local profileData =
    profile(runtime, "d" .. string.rep("c", 64), { leafFamily, bundleFamily })
  local producer = runtime.newProducer()
  local session = producer:select(profileData, nil, "interactive")
  awaitActive(session)
  awaitReady(session, session:request({ roots = { reference("zz-partial.leaf") }, jobs = { requestJob("zz-partial.leaf") } }, "required"))
  Assert.equal(session:lookup(reference("zz-partial.root")).state, "absent", "only the leaf is committed")
  local revision = session:flush()
  local snapshotDeadline = love.timer.getTime() + 30
  while true do
    local status = session:snapshotStatus()
    if status.state == "clean" and status.durableRevision >= revision then
      break
    end
    Assert.isTrue(status.state ~= "failed", "partial snapshot is durable: " .. tostring(status.error))
    Assert.isTrue(love.timer.getTime() < snapshotDeadline, "partial snapshot settles")
    love.timer.sleep(0.001)
  end
  session = producer:select(profileData, nil, "interactive")
  awaitActive(session)
  Assert.equal(
    session:lookup(reference("zz-partial.leaf")).state,
    "ready",
    "the committed leaf hydrates without offering a source"
  )
  Assert.equal(session:lookup(reference("zz-partial.root")).state, "absent", "the root was not in the partial snapshot")
  local restoredCache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.isTrue(restoredCache:readData(leafPath) ~= nil, "the hydrated leaf bytes are readable")
  awaitReady(
    session,
    session:request({
      roots = { reference("zz-partial.root") },
      jobs = {
        {
          family = "zz-partial.root",
          selector = {},
          depends = { reference("zz-partial.leaf") },
          finalize = {
            records = {
              { role = "manifest", kind = "lua", value = literal({ schema = "zz-partial-v1" }) },
              { role = "complete", kind = "bytes", value = "zz-partial-complete" },
            },
            references = { leafPath },
          },
        },
      },
    }, "required")
  )
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.equal(assert(cache:loadLua(manifestPath)).schema, "zz-partial-v1", "the hydrated leaf finalizes to the bundle root")
  Assert.equal(cache:readData(completePath):getString(), "zz-partial-complete")
  Assert.equal(session:lookup(reference("zz-partial.root")).state, "ready", "the finalized root is committed")
  producer:shutdown()
end

function T.g2d_extension_operations_project_typed_results()
  local runtime = require("portemon.runtime")
  local character, palette = screenSources(0)
  local cellBank = container("RECN", {
    block(
      "CEBK",
      u16(1)
        .. u16(0)
        .. u32(0x18)
        .. u32(0)
        .. string.rep(string.char(0), 12)
        .. u16(1)
        .. u16(0)
        .. u32(0)
        .. u16(0)
        .. u16(0)
        .. u16(0)
    ),
  })
  local animationBank = container("RNAN", {
    block(
      "ABNK",
      u16(1)
        .. u16(2)
        .. u32(0x18)
        .. u32(0x28)
        .. u32(0x38)
        .. string.rep(string.char(0), 8)
        .. u16(2)
        .. u16(1)
        .. u32(0x00010000)
        .. u32(2)
        .. u32(0)
        .. u32(0)
        .. u16(3)
        .. u16(0)
        .. u32(2)
        .. u16(5)
        .. u16(0)
        .. u16(0)
        .. u16(0)
    ),
  })
  local editedScreen = container("RCSN", {
    block("SCRN", u16(16) .. u16(8) .. u32(0) .. u32(4) .. u16(0) .. u16(0)),
  })
  local g4msg = "G4MS"
    .. u16(1)
    .. u16(40)
    .. u32(3)
    .. u32(1)
    .. u32(1)
    .. u32(40)
    .. u32(48)
    .. u32(56)
    .. u32(58)
    .. u32(64)
    .. u32(0)
    .. u32(3)
    .. u16(65)
    .. u16(1)
    .. u32(0)
    .. "A"
    .. string.char(0)
    .. u16(65)
    .. u16(65535)
    .. u16(1)
  local families = {
    {
      name = "g2d-cell",
      operation = "nitro.g2d.cell",
      sources = {
        character = { kind = "bytes", data = character },
        palette = { kind = "bytes", data = palette },
        cells = { kind = "bytes", data = cellBank },
      },
      parameters = { cellId = 0 },
      outputs = { image = { kind = "file", path = "assets/generated/g2d-ext/cell.g4im" } },
      size = "normal",
    },
    {
      name = "g2d-tiles",
      operation = "nitro.g2d.tiles",
      sources = {
        character = { kind = "bytes", data = character },
        palette = { kind = "bytes", data = palette },
      },
      parameters = {
        widthTiles = 2,
        heightTiles = 2,
        entries = {
          { sourceIndex = 1, destX = 1, destY = 0 },
          { sourceIndex = 0, destX = 0, destY = 1, flipH = true },
        },
      },
      outputs = { image = { kind = "file", path = "assets/generated/g2d-ext/tiles.g4im" } },
      size = "normal",
    },
    {
      name = "g2d-animation",
      operation = "nitro.g2d.animation",
      sources = {
        character = { kind = "bytes", data = character },
        palette = { kind = "bytes", data = palette },
        cells = { kind = "bytes", data = cellBank },
        animation = { kind = "bytes", data = animationBank },
      },
      parameters = { sequenceId = 0, frameIds = { 1, 0 } },
      outputs = {
        frames = {
          kind = "id",
          directory = "assets/generated/g2d-ext/frames/",
          suffix = ".g4im",
          minDigits = 1,
        },
      },
      size = "normal",
    },
    {
      name = "g2d-palette",
      operation = "nitro.g2d.palette",
      sources = { palette = { kind = "bytes", data = palette } },
      parameters = { banks = { 0 }, entries = { 1, 2 } },
      outputs = {},
      size = "normal",
    },
    {
      name = "g2d-screen-edits",
      operation = "nitro.g2d.screen",
      sources = {
        character = { kind = "bytes", data = character },
        palette = { kind = "bytes", data = palette },
        screen = { kind = "bytes", data = editedScreen },
      },
      parameters = {
        transparentZero = true,
        backdrop = false,
        edits = { { index = 1, tile = 1 } },
        region = { x = 1, y = 0, widthTiles = 1, heightTiles = 1 },
      },
      outputs = { image = { kind = "file", path = "assets/generated/g2d-ext/screen.g4im" } },
      size = "normal",
    },
    {
      name = "message-bank-bytes",
      operation = "emit.bytes",
      sources = { bytes = g4msg },
      parameters = {},
      outputs = { file = { kind = "file", path = "data/generated/g2d-ext/bank.g4msg" } },
      size = "normal",
    },
    {
      name = "message-entries",
      operation = "hgss.message_entries",
      sources = {},
      parameters = {
        assetRef = {
          job = { family = "message-bank-bytes", selector = "" },
          path = "data/generated/g2d-ext/bank.g4msg",
        },
        messageIds = { 0 },
        charmapVersion = "fixture-v1",
        charmap = {
          schema = 1,
          glyphs = { { id = 65, value = "A" } },
          controlNames = { { id = 513, value = "PAUSE" } },
        },
      },
      outputs = {},
      size = "normal",
    },
  }
  local producer = runtime.newProducer()
  local session = producer:select(profile(runtime, "d" .. string.rep("7", 64), families), nil, "interactive")
  awaitActive(session)
  local function run(name, depends)
    awaitReady(
      session,
      session:request({
        roots = { reference(name) },
        jobs = { { family = name, selector = {}, depends = depends or {} } },
      }, "required")
    )
    return session:lookup(reference(name)).metadata
  end
  local cellMetadata = assert(run("g2d-cell"), "the cell result projects to Lua")
  Assert.equal(cellMetadata.path, "assets/generated/g2d-ext/cell.g4im")
  Assert.equal(cellMetadata.width, 8)
  Assert.equal(cellMetadata.height, 8)
  Assert.equal(cellMetadata.originX, 0)
  Assert.equal(readRaster(session, cellMetadata.path).width, 8)

  local tilesMetadata = assert(run("g2d-tiles"), "the tiles result projects to Lua")
  Assert.equal(tilesMetadata.path, "assets/generated/g2d-ext/tiles.g4im")
  Assert.equal(tilesMetadata.width, 16)
  Assert.equal(tilesMetadata.height, 16)

  local animationMetadata = assert(run("g2d-animation"), "the animation result projects to Lua")
  Assert.equal(animationMetadata.playMode, "forward_loop")
  Assert.equal(animationMetadata.loopStartFrameIdx, 1)
  Assert.equal(animationMetadata.frames[1].frameId, 1)
  Assert.equal(animationMetadata.frames[1].duration, 5)
  Assert.equal(animationMetadata.frames[1].path, "assets/generated/g2d-ext/frames/1.g4im")
  Assert.equal(animationMetadata.frames[2].frameId, 0)
  Assert.equal(animationMetadata.frames[2].duration, 3)
  Assert.equal(readRaster(session, animationMetadata.frames[1].path).width, 8)

  local paletteMetadata = assert(run("g2d-palette"), "the palette result projects to Lua")
  Assert.equal(paletteMetadata.entries[1].bank, 0)
  Assert.equal(paletteMetadata.entries[1].index, 1)
  Assert.equal(paletteMetadata.entries[1].r, 255)
  Assert.equal(paletteMetadata.entries[1].a, 255)
  Assert.equal(paletteMetadata.entries[2].g, 255)

  run("g2d-screen-edits")
  Assert.equal(
    readRaster(session, "assets/generated/g2d-ext/screen.g4im").width,
    8,
    "the edited tile region renders one tile wide"
  )

  run("message-bank-bytes")
  local messageMetadata =
    assert(run("message-entries", { reference("message-bank-bytes") }), "the message-entries result projects to Lua")
  Assert.equal(messageMetadata.entries[1].id, 0)
  Assert.equal(messageMetadata.entries[1].text, "A")
  Assert.equal(messageMetadata.entries[1].tokens[1], 65)
  Assert.equal(messageMetadata.entries[1].tokens[2], 65535)
  Assert.equal(messageMetadata.entries[1].tokens[3], 1)
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
