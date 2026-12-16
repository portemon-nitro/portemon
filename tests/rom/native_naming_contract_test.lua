-- Native naming-screen, selected-screen and signpost production through the embedded runtime and current reader.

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

function T.field_ui_naming_screen_base_uses_its_source_selected_g2d_members()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local cfg, archivePath, archive, characterBytes, paletteBytes, screenBytes = namingScreenArchive()
  local character = assert(G2dDecoder.decodeChar(characterBytes))
  local palette = assert(G2dDecoder.decodePalette(paletteBytes))
  local screen = assert(G2dDecoder.decodeScreen(screenBytes))
  Assert.equal(screen.width, 256, "the source naming background is a DS-width screen")
  Assert.equal(screen.height, 192, "the source naming background is a DS-height screen")
  local image = G2dRasterizer.renderScreen(
    character,
    { colors = palette.colors },
    screen,
    { asset = "naming screen base", member = cfg.baseScreenMember },
    { transparentZero = false }
  )
  local expectedBytes = RasterEncoder.encode(image.width, image.height, image.pixels)
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "FIELD UI BASE",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "field-ui-base.nds",
      format = "nds",
    },
    {
      {
        id = "field-ui-base-fixture",
        label = "Field UI base fixture",
        displayName = "Synthetic field UI source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "field-ui-base-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "field-ui byte-backed source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "field-ui source admission settles")
    love.timer.sleep(0.001)
  end

  local plan = ProductionPlan.create("heartgold")
  local profileContract = profile(runtime, "d" .. string.rep("7", 64), {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile("d" .. string.rep("7", 64), profileContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == "field-ui-naming-base" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan owns the source-selected field-ui naming base slice")
  Assert.equal(family.operation, "nitro.g2d.screen", "the slice reuses the shared native G2D screen operation")
  
  
  
  Assert.equal(
    family.outputs.image.path,
    FieldUiAssetCache.assetDir() .. "/naming-screen-base.g4im",
    "the sub-slice writes the established field-ui raster path"
  )

  local selectedProfile = profile(runtime, "d" .. string.rep("8", 64), { family }, sha1, "heartgold")
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request("field-ui-naming-base", {})
  Assert.isNil(prerequisites, "the static naming base has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local actual = assert(session:lookup(reference("field-ui-naming-base")))
  Assert.isTrue(actual.state == "ready", "the selected field-ui raster fact is committed")
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(family.outputs.image.path)):getString()
  Assert.equal(actualBytes, expectedBytes, "native field-ui pixels match the current Lua G2D raster owner")
  local decoded = RasterImageFormat.read(actualBytes)
  Assert.equal(decoded.width, 256)
  Assert.equal(decoded.height, 192)
  producer:shutdown()
end

function T.field_ui_naming_screen_lower_page_uses_its_source_selected_screen()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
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
  local entries = {}
  for index = 0, 32 * 14 - 1 do
    entries[#entries + 1] = u16(index % 2)
  end
  local pageScreen = container("RCSN", {
    block("SCRN", u16(256) .. u16(112) .. u32(0) .. u32(#entries * 2) .. table.concat(entries)),
  })
  local members = {}
  for memberId = 0, cfg.pageScreenMembers.lower do
    members[memberId + 1] = character
  end
  members[cfg.paletteMember + 1] = palette
  members[cfg.charMember + 1] = character
  members[cfg.pageScreenMembers.lower + 1] = pageScreen
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xFF, 0xFE) .. archive:sub(7)
  local archivePath = HgssArchives.resolve(cfg.alias, "heartgold").path
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "NAMING LOWER PAGE",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "naming-lower.nds",
      format = "nds",
    },
    {
      {
        id = "naming-lower-fixture",
        label = "Naming lower fixture",
        displayName = "Synthetic naming lower source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "naming-lower-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "naming lower byte-backed source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "naming lower source admission settles")
    love.timer.sleep(0.001)
  end

  local plan = ProductionPlan.create("heartgold")
  local profileContract = profile(runtime, "d" .. string.rep("7", 64), {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile("d" .. string.rep("7", 64), profileContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == "field-ui-naming-page-lower" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan owns the lower naming page raster")
  Assert.equal(
    family.operation,
    "raster.compose",
    "the lower page uses its local page composition operation"
  )
  
  
  Assert.equal(family.outputs.image.path, FieldUiAssetCache.assetDir() .. "/naming-screen-page-lower.g4im")

  local characterData = assert(G2dDecoder.decodeChar(character))
  local paletteData = assert(G2dDecoder.decodePalette(palette))
  local screenData = assert(G2dDecoder.decodeScreen(pageScreen))
  local page = G2dRasterizer.renderScreen(characterData, { colors = paletteData.colors }, screenData, {
    asset = "naming screen lower page",
    member = cfg.pageScreenMembers.lower,
  })
  local window = cfg.keyboardWindow
  local role = window.pages.lower
  local colors = paletteData.colors
  local base = colors[16 + role.base + 1]
  local alternate = colors[16 + role.alternate + 1]
  local outputRows = {}
  for y = 0, page.height - 1 do
    local rowPixels = {}
    for x = 0, page.width - 1 do
      if x >= window.x and x < window.x + window.width and y >= window.y and y < window.y + window.height then
        local row, column = math.floor((y - window.y) / window.rowHeight), math.floor((x - window.x) / window.cellWidth)
        local color = row < window.rows and column < window.columns and (row + column) % 2 == 1 and alternate or base
        rowPixels[#rowPixels + 1] = string.char(color.r, color.g, color.b, 255)
      else
        local offset = (y * page.width + x) * 4 + 1
        rowPixels[#rowPixels + 1] = page.pixels:sub(offset, offset + 3)
      end
    end
    outputRows[y + 1] = table.concat(rowPixels)
  end
  local expectedBytes = RasterEncoder.encode(page.width, page.height, table.concat(outputRows))
  local selectedProfile = profile(runtime, "d" .. string.rep("8", 64), { family }, sha1, "heartgold")
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request("field-ui-naming-page-lower", {})
  Assert.isNil(prerequisites, "the lower naming page has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(family.outputs.image.path)):getString()
  Assert.equal(actualBytes, expectedBytes, "native lower naming page matches the current Lua source composition")
  local decoded = RasterImageFormat.read(actualBytes)
  Assert.equal(decoded.width, 256)
  Assert.equal(decoded.height, 112)
  producer:shutdown()
end

function T.field_ui_naming_screen_upper_page_uses_its_source_selected_screen()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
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
  local entries = {}
  for index = 0, 32 * 14 - 1 do
    entries[#entries + 1] = u16(index % 2)
  end
  local pageScreen = container("RCSN", {
    block("SCRN", u16(256) .. u16(112) .. u32(0) .. u32(#entries * 2) .. table.concat(entries)),
  })
  local members = {}
  for memberId = 0, cfg.pageScreenMembers.upper do
    members[memberId + 1] = character
  end
  members[cfg.paletteMember + 1] = palette
  members[cfg.charMember + 1] = character
  members[cfg.pageScreenMembers.upper + 1] = pageScreen
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xFF, 0xFE) .. archive:sub(7)
  local archivePath = HgssArchives.resolve(cfg.alias, "heartgold").path
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "NAMING UPPER PAGE",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "naming-upper.nds",
      format = "nds",
    },
    {
      {
        id = "naming-upper-fixture",
        label = "Naming upper fixture",
        displayName = "Synthetic naming upper source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "naming-upper-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "naming upper byte-backed source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "naming upper source admission settles")
    love.timer.sleep(0.001)
  end

  local plan = ProductionPlan.create("heartgold")
  local profileContract = profile(runtime, "d" .. string.rep("7", 64), {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile("d" .. string.rep("7", 64), profileContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == "field-ui-naming-page-upper" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan owns the upper naming page raster")
  Assert.equal(
    family.operation,
    "raster.compose",
    "the upper page uses its local page composition operation"
  )
  
  
  Assert.equal(family.outputs.image.path, FieldUiAssetCache.assetDir() .. "/naming-screen-page-upper.g4im")

  local characterData = assert(G2dDecoder.decodeChar(character))
  local paletteData = assert(G2dDecoder.decodePalette(palette))
  local screenData = assert(G2dDecoder.decodeScreen(pageScreen))
  local page = G2dRasterizer.renderScreen(characterData, { colors = paletteData.colors }, screenData, {
    asset = "naming screen upper page",
    member = cfg.pageScreenMembers.upper,
  })
  local window = cfg.keyboardWindow
  local role = window.pages.upper
  local colors = paletteData.colors
  local base = colors[16 + role.base + 1]
  local alternate = colors[16 + role.alternate + 1]
  local outputRows = {}
  for y = 0, page.height - 1 do
    local rowPixels = {}
    for x = 0, page.width - 1 do
      if x >= window.x and x < window.x + window.width and y >= window.y and y < window.y + window.height then
        local row, column = math.floor((y - window.y) / window.rowHeight), math.floor((x - window.x) / window.cellWidth)
        local color = row < window.rows and column < window.columns and (row + column) % 2 == 1 and alternate or base
        rowPixels[#rowPixels + 1] = string.char(color.r, color.g, color.b, 255)
      else
        local offset = (y * page.width + x) * 4 + 1
        rowPixels[#rowPixels + 1] = page.pixels:sub(offset, offset + 3)
      end
    end
    outputRows[y + 1] = table.concat(rowPixels)
  end
  local expectedBytes = RasterEncoder.encode(page.width, page.height, table.concat(outputRows))
  local selectedProfile = profile(runtime, "d" .. string.rep("8", 64), { family }, sha1, "heartgold")
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request("field-ui-naming-page-upper", {})
  Assert.isNil(prerequisites, "the upper naming page has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(family.outputs.image.path)):getString()
  Assert.equal(actualBytes, expectedBytes, "native upper naming page matches the current Lua source composition")
  local decoded = RasterImageFormat.read(actualBytes)
  Assert.equal(decoded.width, 256)
  Assert.equal(decoded.height, 112)
  producer:shutdown()
end

function T.field_ui_naming_screen_symbols_page_uses_its_source_selected_screen()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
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
  local entries = {}
  for index = 0, 32 * 14 - 1 do
    entries[#entries + 1] = u16(index % 2)
  end
  local pageScreen = container("RCSN", {
    block("SCRN", u16(256) .. u16(112) .. u32(0) .. u32(#entries * 2) .. table.concat(entries)),
  })
  local members = {}
  for memberId = 0, cfg.pageScreenMembers.symbols do
    members[memberId + 1] = character
  end
  members[cfg.paletteMember + 1] = palette
  members[cfg.charMember + 1] = character
  members[cfg.pageScreenMembers.symbols + 1] = pageScreen
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xFF, 0xFE) .. archive:sub(7)
  local archivePath = HgssArchives.resolve(cfg.alias, "heartgold").path
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "NAMING SYMBOLS PAGE",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "naming-symbols.nds",
      format = "nds",
    },
    {
      {
        id = "naming-symbols-fixture",
        label = "Naming symbols fixture",
        displayName = "Synthetic naming symbols source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "naming-symbols-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "naming symbols byte-backed source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "naming symbols source admission settles")
    love.timer.sleep(0.001)
  end

  local plan = ProductionPlan.create("heartgold")
  local profileContract = profile(runtime, "d" .. string.rep("7", 64), {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile("d" .. string.rep("7", 64), profileContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == "field-ui-naming-page-symbols" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan owns the symbols naming page raster")
  Assert.equal(
    family.operation,
    "raster.compose",
    "the symbols page uses its local page composition operation"
  )
  
  
  Assert.equal(family.outputs.image.path, FieldUiAssetCache.assetDir() .. "/naming-screen-page-symbols.g4im")

  local characterData = assert(G2dDecoder.decodeChar(character))
  local paletteData = assert(G2dDecoder.decodePalette(palette))
  local screenData = assert(G2dDecoder.decodeScreen(pageScreen))
  local page = G2dRasterizer.renderScreen(characterData, { colors = paletteData.colors }, screenData, {
    asset = "naming screen symbols page",
    member = cfg.pageScreenMembers.symbols,
  })
  local window = cfg.keyboardWindow
  local role = window.pages.symbols
  local colors = paletteData.colors
  local base = colors[16 + role.base + 1]
  local alternate = colors[16 + role.alternate + 1]
  local outputRows = {}
  for y = 0, page.height - 1 do
    local rowPixels = {}
    for x = 0, page.width - 1 do
      if x >= window.x and x < window.x + window.width and y >= window.y and y < window.y + window.height then
        local row, column = math.floor((y - window.y) / window.rowHeight), math.floor((x - window.x) / window.cellWidth)
        local color = row < window.rows and column < window.columns and (row + column) % 2 == 1 and alternate or base
        rowPixels[#rowPixels + 1] = string.char(color.r, color.g, color.b, 255)
      else
        local offset = (y * page.width + x) * 4 + 1
        rowPixels[#rowPixels + 1] = page.pixels:sub(offset, offset + 3)
      end
    end
    outputRows[y + 1] = table.concat(rowPixels)
  end
  local expectedBytes = RasterEncoder.encode(page.width, page.height, table.concat(outputRows))
  local selectedProfile = profile(runtime, "d" .. string.rep("8", 64), { family }, sha1, "heartgold")
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request("field-ui-naming-page-symbols", {})
  Assert.isNil(prerequisites, "the symbols naming page has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(family.outputs.image.path)):getString()
  Assert.equal(actualBytes, expectedBytes, "native symbols naming page matches the current Lua source composition")
  local decoded = RasterImageFormat.read(actualBytes)
  Assert.equal(decoded.width, 256)
  Assert.equal(decoded.height, 112)
  producer:shutdown()
end

function T.field_ui_naming_screen_control_upper_uses_its_source_selected_sprite()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local cfg = FieldUiAssets.namingScreen
  local characterBytes = screenSources(0)
  local paletteColors = {}
  for slot = 0, 9 * 16 - 1 do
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
  local objPalette = "RLCN"
    .. string.char(0xFF, 0xFE)
    .. u16(0x0100)
    .. u32(0x10 + #paletteBlock)
    .. u16(0x10)
    .. u16(1)
    .. paletteBlock
  local cellBytes = G2dBankFixture.cellBank({
    { { x = 0, y = 0, tile = 0, pal = 0 } },
    { { x = 0, y = 0, tile = 0, pal = 0 } },
    { { x = 0, y = 0, tile = 0, pal = 0 } },
    { { x = 0, y = 0, tile = 1, pal = 0 } },
  })
  local animBytes = G2dBankFixture.animBank({ 0, 0, 0, 0 })
  local members = {}
  for memberId = 0, cfg.objAnimMember do
    members[memberId + 1] = characterBytes
  end
  members[cfg.objPaletteMember + 1] = objPalette
  members[cfg.objCharMember + 1] = characterBytes
  members[cfg.objCellMember + 1] = cellBytes
  members[cfg.objAnimMember + 1] = animBytes
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xFF, 0xFE) .. archive:sub(7)
  local archivePath = HgssArchives.resolve(cfg.alias, "heartgold").path
  local characterData = assert(G2dDecoder.decodeChar(characterBytes))
  local paletteData = assert(G2dDecoder.decodePalette(objPalette))
  local cellData = assert(G2dDecoder.decodeCell(cellBytes))
  local animData = assert(G2dDecoder.decodeAnimation(animBytes))
  local animation = assert(animData.anims[cfg.objAnims.upper + 1], "the source upper control animation exists")
  local frame = G2dRasterizer.renderAnimationFrame(
    characterData,
    { colors = paletteData.colors },
    cellData,
    animation,
    1,
    { asset = "naming screen control-upper", member = cfg.objAnimMember }
  )
  local expectedBytes = RasterEncoder.encode(frame.width, frame.height, frame.pixels)
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "NAMING CONTROL UPPER",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "naming-control-upper.nds",
      format = "nds",
    },
    {
      {
        id = "naming-control-upper-fixture",
        label = "Naming control upper fixture",
        displayName = "Synthetic naming control upper source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "naming-control-upper-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "naming control upper source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "naming control upper source admission settles")
    love.timer.sleep(0.001)
  end

  local plan = ProductionPlan.create("heartgold")
  local profileContract = profile(runtime, "d" .. string.rep("7", 64), {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile("d" .. string.rep("7", 64), profileContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == "field-ui-naming-control-upper" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan owns the upper naming control sprite")
  Assert.equal(
    family.operation,
    "nitro.g2d.animation",
    "the upper control uses its local sprite composition operation"
  )
  
  
  Assert.equal(family.outputs.frames.file, FieldUiAssetCache.assetDir() .. "/naming-screen-control-upper.g4im")
  local selectedProfile = profile(runtime, "d" .. string.rep("8", 64), { family }, sha1, "heartgold")
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request("field-ui-naming-control-upper", {})
  Assert.isNil(prerequisites, "the upper naming control has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(family.outputs.frames.file)):getString()
  Assert.equal(actualBytes, expectedBytes, "native upper naming control matches the current Lua OAM composition")
  local decoded = RasterImageFormat.read(actualBytes)
  Assert.equal(decoded.width, frame.width)
  Assert.equal(decoded.height, frame.height)
  producer:shutdown()
end

local function namingControlCase(controlId, animKey, label)
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local cfg = FieldUiAssets.namingScreen
  local characterBytes = screenSources(0)
  local paletteColors = {}
  for slot = 0, 9 * 16 - 1 do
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
  local objPalette = "RLCN"
    .. string.char(0xFF, 0xFE)
    .. u16(0x0100)
    .. u32(0x10 + #paletteBlock)
    .. u16(0x10)
    .. u16(1)
    .. paletteBlock
  local cellBytes = G2dBankFixture.cellBank({
    { { x = 0, y = 0, tile = 0, pal = 0 } },
    { { x = 0, y = 0, tile = 0, pal = 0 } },
    { { x = 0, y = 0, tile = 0, pal = 0 } },
    { { x = 0, y = 0, tile = 1, pal = 0 } },
  })
  local animCells = {}
  for _ = 1, 38 do
    animCells[#animCells + 1] = 0
  end
  local animBytes = G2dBankFixture.animBank(animCells)
  local members = {}
  for memberId = 0, cfg.objAnimMember do
    members[memberId + 1] = characterBytes
  end
  members[cfg.objPaletteMember + 1] = objPalette
  members[cfg.objCharMember + 1] = characterBytes
  members[cfg.objCellMember + 1] = cellBytes
  members[cfg.objAnimMember + 1] = animBytes
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xFF, 0xFE) .. archive:sub(7)
  local archivePath = HgssArchives.resolve(cfg.alias, "heartgold").path
  local characterData = assert(G2dDecoder.decodeChar(characterBytes))
  local paletteData = assert(G2dDecoder.decodePalette(objPalette))
  local cellData = assert(G2dDecoder.decodeCell(cellBytes))
  local animData = assert(G2dDecoder.decodeAnimation(animBytes))
  local animation = assert(animData.anims[cfg.objAnims[animKey] + 1], "the source " .. label .. " animation exists")
  local frame = G2dRasterizer.renderAnimationFrame(
    characterData,
    { colors = paletteData.colors },
    cellData,
    animation,
    1,
    { asset = "naming screen " .. label, member = cfg.objAnimMember }
  )
  local expectedBytes = RasterEncoder.encode(frame.width, frame.height, frame.pixels)
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "NAMING CONTROL",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local familyName = "field-ui-naming-control-" .. controlId
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "naming-control-" .. controlId .. ".nds",
      format = "nds",
    },
    {
      {
        id = "naming-control-" .. controlId .. "-fixture",
        label = "Naming control " .. label .. " fixture",
        displayName = "Synthetic naming control " .. label .. " source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "naming-control-" .. controlId .. "-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "naming control " .. label .. " source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "naming control " .. label .. " source admission settles")
    love.timer.sleep(0.001)
  end
  local plan = ProductionPlan.create("heartgold")
  local profileContract = profile(runtime, "d" .. string.rep("7", 64), {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile("d" .. string.rep("7", 64), profileContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == familyName then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan owns the " .. label .. " naming control sprite")
  Assert.equal(
    family.operation,
    "nitro.g2d.animation",
    "the " .. label .. " control uses its local sprite composition operation"
  )
  
  
  Assert.equal(
    family.outputs.frames.file,
    FieldUiAssetCache.assetDir() .. "/naming-screen-control-" .. controlId .. ".g4im"
  )
  local selectedProfile = profile(runtime, "d" .. string.rep("8", 64), { family }, sha1, "heartgold")
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request(familyName, {})
  Assert.isNil(prerequisites, "the " .. label .. " naming control has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(family.outputs.frames.file)):getString()
  Assert.equal(
    actualBytes,
    expectedBytes,
    "native " .. label .. " naming control matches the current Lua OAM composition"
  )
  local decoded = RasterImageFormat.read(actualBytes)
  Assert.equal(decoded.width, frame.width)
  Assert.equal(decoded.height, frame.height)
  producer:shutdown()
end

function T.field_ui_naming_screen_control_lower_uses_its_source_selected_sprite()
  namingControlCase("lower", "lower", "lower")
end

function T.field_ui_naming_screen_control_symbols_uses_its_source_selected_sprite()
  namingControlCase("symbols", "symbols", "symbols")
end

function T.field_ui_naming_screen_control_back_uses_its_source_selected_sprite()
  namingControlCase("back", "back", "back")
end

function T.field_ui_naming_screen_control_ok_uses_its_source_selected_sprite()
  namingControlCase("ok", "ok", "ok")
end

function T.field_ui_naming_screen_control_backing_uses_its_source_selected_sprite()
  namingControlCase("backing", "backing", "backing")
end

local function namingControlSelectedCase(pageId, selectedKey, label)
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local cfg = FieldUiAssets.namingScreen
  local characterBytes = screenSources(0)
  local paletteColors = {}
  for slot = 0, 9 * 16 - 1 do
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
  local objPalette = "RLCN"
    .. string.char(0xFF, 0xFE)
    .. u16(0x0100)
    .. u32(0x10 + #paletteBlock)
    .. u16(0x10)
    .. u16(1)
    .. paletteBlock
  local cellBytes = G2dBankFixture.cellBank({
    { { x = 0, y = 0, tile = 0, pal = 0 } },
    { { x = 0, y = 0, tile = 0, pal = 0 } },
    { { x = 0, y = 0, tile = 0, pal = 0 } },
    { { x = 0, y = 0, tile = 1, pal = 0 } },
  })
  local animCells = {}
  for _ = 1, 11 do
    animCells[#animCells + 1] = 0
  end
  local animBytes = G2dBankFixture.animBank(animCells)
  local members = {}
  for memberId = 0, cfg.objAnimMember do
    members[memberId + 1] = characterBytes
  end
  members[cfg.objPaletteMember + 1] = objPalette
  members[cfg.objCharMember + 1] = characterBytes
  members[cfg.objCellMember + 1] = cellBytes
  members[cfg.objAnimMember + 1] = animBytes
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xFF, 0xFE) .. archive:sub(7)
  local archivePath = HgssArchives.resolve(cfg.alias, "heartgold").path
  local characterData = assert(G2dDecoder.decodeChar(characterBytes))
  local paletteData = assert(G2dDecoder.decodePalette(objPalette))
  local cellData = assert(G2dDecoder.decodeCell(cellBytes))
  local animData = assert(G2dDecoder.decodeAnimation(animBytes))
  local animation = assert(animData.anims[cfg.objAnims[selectedKey] + 1], "the source " .. label .. " animation exists")
  local frame = G2dRasterizer.renderAnimationFrame(
    characterData,
    { colors = paletteData.colors },
    cellData,
    animation,
    1,
    { asset = "naming screen " .. label, member = cfg.objAnimMember }
  )
  local expectedBytes = RasterEncoder.encode(frame.width, frame.height, frame.pixels)
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "NAMING SEL",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local familyName = "field-ui-naming-control-" .. pageId .. "-selected"
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "naming-selected-" .. pageId .. ".nds",
      format = "nds",
    },
    {
      {
        id = "naming-selected-" .. pageId .. "-fixture",
        label = "Naming selected " .. label .. " fixture",
        displayName = "Synthetic naming selected " .. label .. " source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "naming-selected-" .. pageId .. "-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "naming selected " .. label .. " source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "naming selected " .. label .. " source admission settles")
    love.timer.sleep(0.001)
  end
  local plan = ProductionPlan.create("heartgold")
  local profileContract = profile(runtime, "d" .. string.rep("7", 64), {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile("d" .. string.rep("7", 64), profileContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == familyName then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan owns the " .. label .. " naming control sprite")
  Assert.equal(
    family.operation,
    "nitro.g2d.animation",
    "the " .. label .. " control uses its local sprite composition operation"
  )
  
  
  Assert.equal(
    family.outputs.frames.file,
    FieldUiAssetCache.assetDir() .. "/naming-screen-control-" .. pageId .. "-selected.g4im"
  )
  local selectedProfile = profile(runtime, "d" .. string.rep("8", 64), { family }, sha1, "heartgold")
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request(familyName, {})
  Assert.isNil(prerequisites, "the " .. label .. " naming control has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(family.outputs.frames.file)):getString()
  Assert.equal(
    actualBytes,
    expectedBytes,
    "native " .. label .. " naming control matches the current Lua OAM composition"
  )
  local decoded = RasterImageFormat.read(actualBytes)
  Assert.equal(decoded.width, frame.width)
  Assert.equal(decoded.height, frame.height)
  producer:shutdown()
end

function T.field_ui_naming_screen_control_upper_selected_uses_its_source_selected_sprite()
  namingControlSelectedCase("upper", "upperSelected", "upper-selected")
end

function T.field_ui_naming_screen_control_lower_selected_uses_its_source_selected_sprite()
  namingControlSelectedCase("lower", "lowerSelected", "lower-selected")
end

function T.field_ui_naming_screen_control_symbols_selected_uses_its_source_selected_sprite()
  namingControlSelectedCase("symbols", "symbolsSelected", "symbols-selected")
end

function T.field_ui_naming_screen_slot_normal_uses_its_source_selected_sprite()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local cfg = FieldUiAssets.namingScreen
  local characterBytes = screenSources(0)
  local paletteColors = {}
  for slot = 0, 9 * 16 - 1 do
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
  local objPalette = "RLCN"
    .. string.char(0xFF, 0xFE)
    .. u16(0x0100)
    .. u32(0x10 + #paletteBlock)
    .. u16(0x10)
    .. u16(1)
    .. paletteBlock
  local cellBytes = G2dBankFixture.cellBank({
    { { x = 0, y = 0, tile = 0, pal = 0 } },
    { { x = 0, y = 0, tile = 0, pal = 0 } },
    { { x = 0, y = 0, tile = 0, pal = 0 } },
    { { x = 0, y = 0, tile = 1, pal = 0 } },
  })
  local animCells = {}
  for _ = 1, 44 do
    animCells[#animCells + 1] = 0
  end
  local animBytes = G2dBankFixture.animBank(animCells)
  local members = {}
  for memberId = 0, cfg.objAnimMember do
    members[memberId + 1] = characterBytes
  end
  members[cfg.objPaletteMember + 1] = objPalette
  members[cfg.objCharMember + 1] = characterBytes
  members[cfg.objCellMember + 1] = cellBytes
  members[cfg.objAnimMember + 1] = animBytes
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xFF, 0xFE) .. archive:sub(7)
  local archivePath = HgssArchives.resolve(cfg.alias, "heartgold").path
  local characterData = assert(G2dDecoder.decodeChar(characterBytes))
  local paletteData = assert(G2dDecoder.decodePalette(objPalette))
  local cellData = assert(G2dDecoder.decodeCell(cellBytes))
  local animData = assert(G2dDecoder.decodeAnimation(animBytes))
  local animation = assert(animData.anims[cfg.objAnims.slotNormal + 1], "the source slot normal animation exists")
  local frame = G2dRasterizer.renderAnimationFrame(
    characterData,
    { colors = paletteData.colors },
    cellData,
    animation,
    1,
    { asset = "naming screen slot normal", member = cfg.objAnimMember }
  )
  local expectedBytes = RasterEncoder.encode(frame.width, frame.height, frame.pixels)
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "NAMING SLOT",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "naming-slot-normal.nds",
      format = "nds",
    },
    {
      {
        id = "naming-slot-normal-fixture",
        label = "Naming slot normal fixture",
        displayName = "Synthetic naming slot normal source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "naming-slot-normal-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "naming slot normal source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "naming slot normal source admission settles")
    love.timer.sleep(0.001)
  end
  local plan = ProductionPlan.create("heartgold")
  local profileContract = profile(runtime, "d" .. string.rep("7", 64), {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile("d" .. string.rep("7", 64), profileContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == "field-ui-naming-slot-normal" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan owns the slot normal naming sprite")
  Assert.equal(
    family.operation,
    "nitro.g2d.animation",
    "the slot normal uses its local sprite composition operation"
  )
  
  
  Assert.equal(family.outputs.frames.file, FieldUiAssetCache.assetDir() .. "/naming-screen-slot-normal.g4im")
  local selectedProfile = profile(runtime, "d" .. string.rep("8", 64), { family }, sha1, "heartgold")
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request("field-ui-naming-slot-normal", {})
  Assert.isNil(prerequisites, "the slot normal naming sprite has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(family.outputs.frames.file)):getString()
  Assert.equal(actualBytes, expectedBytes, "native slot normal naming sprite matches the current Lua OAM composition")
  local decoded = RasterImageFormat.read(actualBytes)
  Assert.equal(decoded.width, frame.width)
  Assert.equal(decoded.height, frame.height)
  producer:shutdown()
end

local function namingPressedCase(pressedId, animKey, label)
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local cfg = FieldUiAssets.namingScreen
  local expectedAnimId = pressedId == "back" and 24 or 26
  Assert.equal(
    cfg.objAnims[animKey],
    expectedAnimId,
    "the " .. label .. " pressed animation keeps its source animation identity"
  )
  local anchor = cfg.objAnchors[pressedId]
  local expectedAnchor = pressedId == "back" and { x = 158, y = 68 } or { x = 198, y = 68 }
  Assert.deepEqual(
    { x = anchor.x, y = anchor.y },
    expectedAnchor,
    "the " .. label .. " pressed animation keeps its source anchor"
  )
  local characterBytes = screenSources(0)
  local paletteColors = {}
  for slot = 0, 9 * 16 - 1 do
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
  local objPalette = "RLCN"
    .. string.char(0xFF, 0xFE)
    .. u16(0x0100)
    .. u32(0x10 + #paletteBlock)
    .. u16(0x10)
    .. u16(1)
    .. paletteBlock
  local cellBytes = G2dBankFixture.cellBank({
    { { x = 0, y = 0, tile = 0, pal = 0 } },
    { { x = 0, y = 0, tile = 1, pal = 0 } },
  })
  local animCells = {}
  for id = 0, 26 do
    if id == cfg.objAnims.backPressed or id == cfg.objAnims.okPressed then
      animCells[#animCells + 1] = { { cell = 0, duration = 2 }, { cell = 1, duration = 3 } }
    else
      animCells[#animCells + 1] = 0
    end
  end
  local animBytes = G2dBankFixture.animBank(animCells)
  local members = {}
  for memberId = 0, cfg.objAnimMember do
    members[memberId + 1] = characterBytes
  end
  members[cfg.objPaletteMember + 1] = objPalette
  members[cfg.objCharMember + 1] = characterBytes
  members[cfg.objCellMember + 1] = cellBytes
  members[cfg.objAnimMember + 1] = animBytes
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xFF, 0xFE) .. archive:sub(7)
  local archivePath = HgssArchives.resolve(cfg.alias, "heartgold").path
  local characterData = assert(G2dDecoder.decodeChar(characterBytes))
  local paletteData = assert(G2dDecoder.decodePalette(objPalette))
  local cellData = assert(G2dDecoder.decodeCell(cellBytes))
  local animData = assert(G2dDecoder.decodeAnimation(animBytes))
  local animation = assert(animData.anims[cfg.objAnims[animKey] + 1], "the source " .. label .. " animation exists")
  Assert.isTrue(#animation.frames == 2, "the synthetic pressed animation carries two frames")
  local frames = {}
  local atlasWidth, atlasHeight = 0, 0
  for frameIndex = 1, #animation.frames do
    local decodedFrame = animation.frames[frameIndex]
    local frame = G2dRasterizer.renderAnimationFrame(
      characterData,
      { colors = paletteData.colors },
      cellData,
      animation,
      frameIndex,
      { asset = "naming screen control-" .. pressedId .. "-pressed", member = cfg.objAnimMember }
    )
    frames[#frames + 1] = {
      width = frame.width,
      height = frame.height,
      pixels = frame.pixels,
      offset = { x = frame.offset.x, y = frame.offset.y },
      duration = decodedFrame.duration,
    }
    atlasWidth = atlasWidth + frame.width
    atlasHeight = math.max(atlasHeight, frame.height)
  end
  local rows = {}
  for y = 0, atlasHeight - 1 do
    local rowParts = {}
    for _, frame in ipairs(frames) do
      rowParts[#rowParts + 1] = frame.pixels:sub(y * frame.width * 4 + 1, (y + 1) * frame.width * 4)
    end
    rows[#rows + 1] = table.concat(rowParts)
  end
  local expectedBytes = RasterEncoder.encode(atlasWidth, atlasHeight, table.concat(rows))
  local expectedFrames = {}
  for frameIndex, frame in ipairs(frames) do
    expectedFrames[#expectedFrames + 1] = {
      path = FieldUiAssetCache.assetDir() .. "/naming-screen-control-" .. pressedId .. "-pressed.g4im",
      frameId = frameIndex - 1,
      width = frame.width,
      height = frame.height,
      originX = frame.offset.x,
      originY = frame.offset.y,
      duration = frame.duration,
      emptyCell = false,
    }
  end
  local expectedMetadata = {
    playMode = animation.playMode,
    loopStartFrameIdx = animation.loopStartFrameIdx,
    frames = expectedFrames,
  }
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "NAMING PRESS",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local familyName = "field-ui-naming-control-" .. pressedId .. "-pressed"
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "naming-pressed-" .. pressedId .. ".nds",
      format = "nds",
    },
    {
      {
        id = "naming-pressed-" .. pressedId .. "-fixture",
        label = "Naming pressed " .. label .. " fixture",
        displayName = "Synthetic naming pressed " .. label .. " source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "naming-pressed-" .. pressedId .. "-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "naming pressed " .. label .. " source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "naming pressed " .. label .. " source admission settles")
    love.timer.sleep(0.001)
  end
  local plan = ProductionPlan.create("heartgold")
  local profileContract = profile(runtime, "d" .. string.rep("7", 64), {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile("d" .. string.rep("7", 64), profileContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == familyName then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan owns the " .. label .. " naming pressed animation")
  Assert.equal(
    family.operation,
    "nitro.g2d.animation",
    "the " .. label .. " pressed animation uses its local pressed composition operation"
  )
  
  
  Assert.equal(
    family.outputs.atlas.path,
    FieldUiAssetCache.assetDir() .. "/naming-screen-control-" .. pressedId .. "-pressed.g4im"
  )
  local selectedProfile = profile(runtime, "d" .. string.rep("8", 64), { family }, sha1, "heartgold")
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request(familyName, {})
  Assert.isNil(prerequisites, "the " .. label .. " naming pressed animation has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local observation = session:observe(ticket)
  Assert.deepEqual(
    observation.metadata,
    expectedMetadata,
    "native " .. label .. " naming pressed animation projection matches the current Lua animation composition"
  )
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(family.outputs.atlas.path)):getString()
  Assert.equal(
    actualBytes,
    expectedBytes,
    "native " .. label .. " naming pressed atlas matches the current Lua atlas composition"
  )
  local decoded = RasterImageFormat.read(actualBytes)
  Assert.equal(decoded.width, atlasWidth)
  Assert.equal(decoded.height, atlasHeight)
  producer:shutdown()
end

function T.field_ui_naming_screen_control_back_pressed_uses_its_source_pressed_animation()
  namingPressedCase("back", "backPressed", "back-pressed")
end

function T.field_ui_naming_screen_control_ok_pressed_uses_its_source_pressed_animation()
  namingPressedCase("ok", "okPressed", "ok-pressed")
end

local function namingCursorMaskPixels(pixels)
  local kept = {}
  for index = 1, #pixels, 4 do
    local red, green, blue, alpha = pixels:byte(index, index + 3)
    if red == 255 and green == 255 and blue == 255 and alpha == 255 then
      kept[#kept + 1] = "\255\255\255\255"
    else
      kept[#kept + 1] = "\0\0\0\0"
    end
  end
  return table.concat(kept)
end

local function namingCursorPackAtlasRow(frames, RasterEncoder)
  local atlasWidth, atlasHeight = 0, 0
  for _, frame in ipairs(frames) do
    atlasWidth = atlasWidth + frame.width
    atlasHeight = math.max(atlasHeight, frame.height)
  end
  local rows = {}
  for y = 0, atlasHeight - 1 do
    local rowParts = {}
    for _, frame in ipairs(frames) do
      if y < frame.height then
        rowParts[#rowParts + 1] = frame.pixels:sub(y * frame.width * 4 + 1, (y + 1) * frame.width * 4)
      else
        rowParts[#rowParts + 1] = string.rep("\0", frame.width * 4)
      end
    end
    rows[#rows + 1] = table.concat(rowParts)
  end
  return RasterEncoder.encode(atlasWidth, atlasHeight, table.concat(rows)), atlasWidth, atlasHeight
end

local function namingCursorCase(familyId, animKey, label, role, expectedAnimId)
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local cfg = FieldUiAssets.namingScreen
  Assert.equal(cfg.objAnims[animKey], expectedAnimId, "the " .. label .. " cursor keeps its source animation identity")
  local characterBytes = screenSources(0)
  local paletteColors = {}
  for slot = 0, 9 * 16 - 1 do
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
  local objPalette = "RLCN"
    .. string.char(0xFF, 0xFE)
    .. u16(0x0100)
    .. u32(0x10 + #paletteBlock)
    .. u16(0x10)
    .. u16(1)
    .. paletteBlock
  local cellBytes = G2dBankFixture.cellBank({
    { { x = 0, y = 0, tile = 0, pal = 0 } },
    { { x = 0, y = 0, tile = 1, pal = 0 } },
  })
  local animCells = {}
  for _ = 1, 42 do
    animCells[#animCells + 1] = 0
  end
  animCells[expectedAnimId + 1] = { { cell = 0, duration = 2 }, { cell = 1, duration = 3 } }
  local animBytes = G2dBankFixture.animBank(animCells)
  local members = {}
  for memberId = 0, cfg.objAnimMember do
    members[memberId + 1] = characterBytes
  end
  members[cfg.objPaletteMember + 1] = objPalette
  members[cfg.objCharMember + 1] = characterBytes
  members[cfg.objCellMember + 1] = cellBytes
  members[cfg.objAnimMember + 1] = animBytes
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xFF, 0xFE) .. archive:sub(7)
  local archivePath = HgssArchives.resolve(cfg.alias, "heartgold").path
  local characterData = assert(G2dDecoder.decodeChar(characterBytes))
  local paletteData = assert(G2dDecoder.decodePalette(objPalette))
  local cellData = assert(G2dDecoder.decodeCell(cellBytes))
  local animData = assert(G2dDecoder.decodeAnimation(animBytes))
  local animation = assert(animData.anims[expectedAnimId + 1], "the source " .. label .. " animation exists")
  Assert.isTrue(#animation.frames == 2, "the synthetic cursor animation carries two frames")
  local markerColors = {}
  for _ = 1, 9 * 16 do
    markerColors[#markerColors + 1] = { r = 0, g = 0, b = 0 }
  end
  markerColors[29 + 1] = { r = 255, g = 255, b = 255 }
  local normalFrames, maskFrames = {}, {}
  for frameIndex = 1, #animation.frames do
    local decodedFrame = animation.frames[frameIndex]
    local frame = G2dRasterizer.renderAnimationFrame(
      characterData,
      { colors = paletteData.colors },
      cellData,
      animation,
      frameIndex,
      { asset = "naming screen " .. role, member = cfg.objAnimMember }
    )
    normalFrames[#normalFrames + 1] = {
      width = frame.width,
      height = frame.height,
      pixels = frame.pixels,
      offset = { x = frame.offset.x, y = frame.offset.y },
      duration = decodedFrame.duration,
    }
    local mask = G2dRasterizer.renderAnimationFrame(
      characterData,
      { colors = markerColors },
      cellData,
      animation,
      frameIndex,
      { asset = "naming screen " .. role, member = cfg.objAnimMember }
    )
    Assert.equal(mask.width, frame.width, "the pulse mask matches its frame geometry")
    Assert.equal(mask.height, frame.height, "the pulse mask matches its frame geometry")
    maskFrames[#maskFrames + 1] = {
      width = mask.width,
      height = mask.height,
      pixels = namingCursorMaskPixels(mask.pixels),
    }
  end
  local expectedBytes, atlasWidth, atlasHeight = namingCursorPackAtlasRow(normalFrames, RasterEncoder)
  local expectedMaskBytes, maskWidth, maskHeight = namingCursorPackAtlasRow(maskFrames, RasterEncoder)
  local expectedFrames = {}
  for frameIndex, frame in ipairs(normalFrames) do
    expectedFrames[#expectedFrames + 1] = {
      path = FieldUiAssetCache.assetDir() .. "/naming-screen-" .. role .. ".g4im",
      frameId = frameIndex - 1,
      width = frame.width,
      height = frame.height,
      originX = frame.offset.x,
      originY = frame.offset.y,
      duration = frame.duration,
      emptyCell = false,
    }
  end
  local expectedMetadata = {
    playMode = animation.playMode,
    loopStartFrameIdx = animation.loopStartFrameIdx,
    frames = expectedFrames,
  }
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "NAMING CURSOR",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "naming-cursor-" .. familyId .. ".nds",
      format = "nds",
    },
    {
      {
        id = "naming-cursor-" .. familyId .. "-fixture",
        label = "Naming cursor " .. label .. " fixture",
        displayName = "Synthetic naming cursor " .. label .. " source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "naming-cursor-" .. familyId .. "-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "naming cursor " .. label .. " source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "naming cursor " .. label .. " source admission settles")
    love.timer.sleep(0.001)
  end
  local plan = ProductionPlan.create("heartgold")
  local profileContract = profile(runtime, "d" .. string.rep("7", 64), {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile("d" .. string.rep("7", 64), profileContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == familyId then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan owns the " .. label .. " naming cursor")
  Assert.equal(
    family.operation,
    "nitro.g2d.animation",
    "the " .. label .. " cursor uses its pulse-mask composition operation"
  )
  
  
  Assert.equal(family.outputs.atlas.path, FieldUiAssetCache.assetDir() .. "/naming-screen-" .. role .. ".g4im")
  Assert.equal(family.outputs.maskAtlas.path, FieldUiAssetCache.assetDir() .. "/naming-screen-" .. role .. "-mask.g4im")
  local selectedProfile = profile(runtime, "d" .. string.rep("8", 64), { family }, sha1, "heartgold")
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request(familyId, {})
  Assert.isNil(prerequisites, "the " .. label .. " naming cursor has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local observation = session:observe(ticket)
  Assert.deepEqual(
    observation.metadata,
    expectedMetadata,
    "native " .. label .. " cursor projection matches the current Lua animation composition"
  )
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(family.outputs.atlas.path)):getString()
  Assert.equal(
    actualBytes,
    expectedBytes,
    "native " .. label .. " cursor atlas matches the current Lua atlas composition"
  )
  local actualMaskBytes = assert(cache:readData(family.outputs.maskAtlas.path)):getString()
  Assert.equal(actualMaskBytes, expectedMaskBytes, "native " .. label .. " pulse mask matches the entry-29 composition")
  local decoded = RasterImageFormat.read(actualBytes)
  Assert.equal(decoded.width, atlasWidth)
  Assert.equal(decoded.height, atlasHeight)
  local decodedMask = RasterImageFormat.read(actualMaskBytes)
  Assert.equal(decodedMask.width, maskWidth)
  Assert.equal(decodedMask.height, maskHeight)
  producer:shutdown()
end

function T.field_ui_naming_screen_cursor_keyboard_uses_its_source_cursor_animation()
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local cfg = FieldUiAssets.namingScreen
  Assert.deepEqual(
    { x = cfg.cursorOrigin.x, y = cfg.cursorOrigin.y },
    { x = 26, y = 91 },
    "the keyboard cursor keeps its source origin"
  )
  Assert.equal(cfg.cursorStepX, 16, "the keyboard cursor keeps its horizontal step")
  Assert.equal(cfg.cursorStepY, 19, "the keyboard cursor keeps its vertical step")
  namingCursorCase("field-ui-naming-cursor-keyboard", "cursorKeyboard", "keyboard", "cursor-keyboard", 39)
end

function T.field_ui_naming_screen_cursor_home_upper_uses_its_source_cursor_animation()
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local anchor = FieldUiAssets.namingScreen.homeCursorAnchors.upper
  Assert.deepEqual({ x = anchor.x, y = anchor.y }, { x = 25, y = 68 }, "the upper home cursor keeps its source anchor")
  namingCursorCase("field-ui-naming-cursor-home-upper", "cursorHomePage", "home-upper", "cursor-home-upper", 40)
end

function T.field_ui_naming_screen_cursor_home_lower_uses_its_source_cursor_animation()
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local anchor = FieldUiAssets.namingScreen.homeCursorAnchors.lower
  Assert.deepEqual({ x = anchor.x, y = anchor.y }, { x = 57, y = 68 }, "the lower home cursor keeps its source anchor")
  namingCursorCase("field-ui-naming-cursor-home-lower", "cursorHomePage", "home-lower", "cursor-home-lower", 40)
end

function T.field_ui_naming_screen_cursor_home_symbols_uses_its_source_cursor_animation()
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local anchor = FieldUiAssets.namingScreen.homeCursorAnchors.symbols
  Assert.deepEqual(
    { x = anchor.x, y = anchor.y },
    { x = 89, y = 68 },
    "the symbols home cursor keeps its source anchor"
  )
  namingCursorCase("field-ui-naming-cursor-home-symbols", "cursorHomePage", "home-symbols", "cursor-home-symbols", 40)
end

function T.field_ui_naming_screen_cursor_home_back_uses_its_source_cursor_animation()
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local anchor = FieldUiAssets.namingScreen.homeCursorAnchors.back
  Assert.deepEqual({ x = anchor.x, y = anchor.y }, { x = 158, y = 68 }, "the back home cursor keeps its source anchor")
  namingCursorCase("field-ui-naming-cursor-home-back", "cursorHomeConfirm", "home-back", "cursor-home-back", 41)
end

function T.field_ui_naming_screen_cursor_home_ok_uses_its_source_cursor_animation()
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local anchor = FieldUiAssets.namingScreen.homeCursorAnchors.ok
  Assert.deepEqual({ x = anchor.x, y = anchor.y }, { x = 198, y = 68 }, "the ok home cursor keeps its source anchor")
  namingCursorCase("field-ui-naming-cursor-home-ok", "cursorHomeConfirm", "home-ok", "cursor-home-ok", 41)
end

function T.field_ui_options_selection_overlay_uses_its_source_selected_screen()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local OptionsSources = require("romdump.src.config.OptionsSources")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local characterBytes = screenSources(0)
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
  local paletteBytes = "RLCN"
    .. string.char(0xFF, 0xFE)
    .. u16(0x0100)
    .. u32(0x10 + #paletteBlock)
    .. u16(0x10)
    .. u16(1)
    .. paletteBlock
  local entries = {}
  for index = 0, 32 * 7 - 1 do
    entries[#entries + 1] = u16(index % 2)
  end
  local screenBytes = container("RCSN", {
    block("SCRN", u16(256) .. u16(56) .. u32(0) .. u32(#entries * 2) .. table.concat(entries)),
  })
  local charMember = OptionsSources.members.faceChar
  local paletteMember = OptionsSources.members.facePalette
  local screenMember = OptionsSources.selectionOverlayScreen
  Assert.equal(charMember, 7, "the overlay char selection is the audited face char")
  Assert.equal(paletteMember, 2, "the overlay palette selection is the audited face palette")
  Assert.equal(screenMember, 18, "the overlay screen selection is the audited overlay member")
  local members = {}
  for memberId = 0, screenMember do
    members[memberId + 1] = characterBytes
  end
  members[paletteMember + 1] = paletteBytes
  members[charMember + 1] = characterBytes
  members[screenMember + 1] = screenBytes
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xFF, 0xFE) .. archive:sub(7)
  local archivePath = HgssArchives.resolve(OptionsSources.archive.symbol, "heartgold").path
  local characterData = assert(G2dDecoder.decodeChar(characterBytes))
  local paletteData = assert(G2dDecoder.decodePalette(paletteBytes))
  local screenData = assert(G2dDecoder.decodeScreen(screenBytes))
  local render = G2dRasterizer.renderScreen(characterData, { colors = paletteData.colors }, screenData, {
    asset = "options selection overlay",
    member = screenMember,
  })
  Assert.equal(render.width, 256, "the overlay source surface is the audited 256-wide map")
  Assert.equal(render.height, 56, "the overlay source surface is the audited 56-tall map")
  local strip = {}
  for y = 13, 42 do
    strip[#strip + 1] = render.pixels:sub(y * 256 * 4 + 1, (y + 1) * 256 * 4)
  end
  local expectedBytes = RasterEncoder.encode(256, 30, table.concat(strip))
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "OPTIONS OVERLAY",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "options-overlay.nds",
      format = "nds",
    },
    {
      {
        id = "options-overlay-fixture",
        label = "Options overlay fixture",
        displayName = "Synthetic options overlay source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "options-overlay-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "options overlay source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "options overlay source admission settles")
    love.timer.sleep(0.001)
  end
  local plan = ProductionPlan.create("heartgold")
  local profileContract = profile(runtime, "d" .. string.rep("7", 64), {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile("d" .. string.rep("7", 64), profileContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == "field-ui-options-selection-overlay" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan owns the options selection overlay")
  Assert.equal(
    family.operation,
    "raster.compose",
    "the overlay uses its local selection-overlay composition operation"
  )
  
  
  Assert.equal(family.outputs.image.path, FieldUiAssetCache.assetDir() .. "/options-selection-overlay.g4im")
  local selectedProfile = profile(runtime, "d" .. string.rep("8", 64), { family }, sha1, "heartgold")
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request("field-ui-options-selection-overlay", {})
  Assert.isNil(prerequisites, "the options selection overlay has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(family.outputs.image.path)):getString()
  Assert.equal(actualBytes, expectedBytes, "native overlay matches the current Lua cropped screen composition")
  local decoded = RasterImageFormat.read(actualBytes)
  Assert.equal(decoded.width, 256)
  Assert.equal(decoded.height, 30)
  producer:shutdown()
end

local function assertSelectedG2dScreen(
  selectorName,
  alias,
  charMemberId,
  paletteMemberId,
  screenMemberId,
  outputName,
  label,
  screenWidth,
  screenHeight,
  paletteBank
)
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local archivePath = HgssArchives.resolve(alias, "heartgold").path
  local characterBytes, paletteBytes = screenSources(0)
  screenWidth, screenHeight = screenWidth or 256, screenHeight or 192
  local entries = string.rep(u16(0), screenWidth / 8 * (screenHeight / 8))
  local screenBytes = container("RCSN", {
    block("SCRN", u16(screenWidth) .. u16(screenHeight) .. u32(0) .. u32(#entries) .. entries),
  })
  local members = {}
  for memberId = 0, math.max(screenMemberId, paletteMemberId) do
    members[memberId + 1] = characterBytes
  end
  members[paletteMemberId + 1] = paletteBytes
  members[charMemberId + 1] = characterBytes
  members[screenMemberId + 1] = screenBytes
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xFF, 0xFE) .. archive:sub(7)
  local character = assert(G2dDecoder.decodeChar(characterBytes))
  local palette = assert(G2dDecoder.decodePalette(paletteBytes))
  local screen = assert(G2dDecoder.decodeScreen(screenBytes))
  if paletteBank ~= nil then
    local entries = {}
    for index, entry in ipairs(screen.entries) do
      entries[index] = { tile = entry.tile, palette = paletteBank, flipH = entry.flipH, flipV = entry.flipV }
    end
    screen = { width = screen.width, height = screen.height, entries = entries }
  end
  local image = G2dRasterizer.renderScreen(
    character,
    { colors = palette.colors },
    screen,
    { asset = label, member = screenMemberId }
  )
  local expectedBytes = RasterEncoder.encode(image.width, image.height, image.pixels)
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "FIELD UI SCREEN",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "field-ui-screen.nds",
      format = "nds",
    },
    {
      {
        id = "field-ui-screen-fixture",
        label = "Field UI screen fixture",
        displayName = "Synthetic Field UI screen source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "field-ui-screen-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "field-ui screen source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "field-ui screen source admission settles")
    love.timer.sleep(0.001)
  end
  local plan = ProductionPlan.create("heartgold")
  local digest = "d" .. string.rep("7", 64)
  local profileContract = profile(runtime, digest, {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile(digest, profileContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == selectorName then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan owns the source-selected " .. label .. " raster")
  Assert.equal(family.operation, "nitro.g2d.screen")
  
  
  
  if paletteBank ~= nil then
    Assert.equal(family.parameters.paletteBank, paletteBank)
  end
  Assert.equal(family.outputs.image.path, FieldUiAssetCache.assetDir() .. "/" .. outputName)
  local selectedProfile = profile(runtime, "d" .. string.rep("8", 64), { family }, sha1, "heartgold")
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request(selectorName, {})
  Assert.isNil(prerequisites, "the selected static screen raster has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local actual = assert(session:lookup(reference(selectorName)))
  Assert.isTrue(actual.state == "ready", "the selected screen raster fact is committed")
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(family.outputs.image.path)):getString()
  Assert.equal(actualBytes, expectedBytes, "native pixels match the current Lua G2D raster owner")
  producer:shutdown()
end

function T.field_ui_start_menu_main_uses_its_source_selected_g2d_members()
  local cfg = require("romdump.src.config.FieldUiAssets").startMenu
  assertSelectedG2dScreen(
    "field-ui-start-menu-main",
    cfg.alias,
    cfg.backgroundCharMember,
    cfg.backgroundPaletteMember,
    cfg.backgroundScreenMember,
    "start-menu.g4im",
    "start menu main background"
  )
end

function T.field_ui_start_menu_sub_uses_its_source_selected_g2d_members()
  local cfg = require("romdump.src.config.FieldUiAssets").startMenu
  assertSelectedG2dScreen(
    "field-ui-start-menu-sub",
    cfg.alias,
    cfg.subBackgroundCharMember,
    cfg.subBackgroundPaletteMember,
    cfg.subBackgroundScreenMember,
    "start-menu-chrome-sub.g4im",
    "start menu sub background"
  )
end

function T.field_ui_trainer_card_screen_uses_its_source_selected_g2d_members()
  local cfg = require("romdump.src.config.FieldUiAssets").trainerCard
  assertSelectedG2dScreen(
    "field-ui-trainer-card",
    cfg.alias,
    cfg.frontCharMember,
    cfg.frontPaletteMember,
    cfg.frontScreenMember,
    "trainer-card.g4im",
    "trainer card front background"
  )
end

function T.field_ui_yes_no_prompt_yes_normal_uses_its_source_selected_g2d_members()
  local cfg = require("romdump.src.config.FieldUiAssets").yesNoPrompt
  assertSelectedG2dScreen(
    "field-ui-yes-no-yes-normal",
    cfg.alias,
    cfg.charMember,
    cfg.paletteMember,
    cfg.yesNormalScreen,
    "yes-no-prompt-yes-normal.g4im",
    "Yes/No prompt YES normal",
    48,
    32,
    0
  )
end

function T.field_ui_yes_no_prompt_yes_selected_uses_its_source_selected_g2d_members()
  local cfg = require("romdump.src.config.FieldUiAssets").yesNoPrompt
  assertSelectedG2dScreen(
    "field-ui-yes-no-yes-selected",
    cfg.alias,
    cfg.charMember,
    cfg.paletteMember,
    cfg.yesSelectedScreen,
    "yes-no-prompt-yes-selected.g4im",
    "Yes/No prompt YES selected",
    48,
    32,
    0
  )
end

function T.field_ui_yes_no_prompt_no_normal_uses_its_source_selected_g2d_members()
  local cfg = require("romdump.src.config.FieldUiAssets").yesNoPrompt
  assertSelectedG2dScreen(
    "field-ui-yes-no-no-normal",
    cfg.alias,
    cfg.charMember,
    cfg.paletteMember,
    cfg.noNormalScreen,
    "yes-no-prompt-no-normal.g4im",
    "Yes/No prompt NO normal",
    48,
    32,
    1
  )
end

function T.field_ui_yes_no_prompt_no_selected_uses_its_source_selected_g2d_members()
  local cfg = require("romdump.src.config.FieldUiAssets").yesNoPrompt
  assertSelectedG2dScreen(
    "field-ui-yes-no-no-selected",
    cfg.alias,
    cfg.charMember,
    cfg.paletteMember,
    cfg.noSelectedScreen,
    "yes-no-prompt-no-selected.g4im",
    "Yes/No prompt NO selected",
    48,
    32,
    1
  )
end

function T.field_ui_signpost_tiles_compose_source_palette_banks_with_the_lua_grid_oracle()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local cfg = FieldUiAssets.signposts
  local archivePath = HgssArchives.resolve(cfg.alias, "heartgold").path
  local characterBytes, paletteBytes = signpostSources()
  local members = { characterBytes, paletteBytes }
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xff, 0xfe) .. archive:sub(7)
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "SIGNPOST TILES",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local charData = assert(G2dDecoder.decodeChar(characterBytes))
  local paletteData = assert(G2dDecoder.decodePalette(paletteBytes))
  local expectedPixels = ""
  for _, sourceType in ipairs(cfg.sourceTypes) do
    local row = G2dRasterizer.renderTileGrid(charData, { colors = paletteData.colors }, 0, 18, 1, sourceType)
    expectedPixels = expectedPixels .. row.pixels
  end
  local expected = RasterEncoder.encode(18 * 8, #cfg.sourceTypes * 8, expectedPixels)

  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "field-ui-signpost.nds",
      format = "nds",
    },
    {
      {
        id = "field-ui-signpost-fixture",
        label = "Field UI signpost fixture",
        displayName = "Synthetic signpost source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "field-ui-signpost-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "signpost source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "signpost source admission settles")
    love.timer.sleep(0.001)
  end

  local plan = ProductionPlan.create("heartgold")
  local digest = "d" .. string.rep("7", 64)
  local assetContract = profile(runtime, digest, {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile(digest, assetContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == "field-ui-signpost-tiles" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan selects the signpost frame tile atlas")
  Assert.equal(family.operation, "raster.compose")
  
  
  
  Assert.equal(family.outputs.image.path, FieldUiAssetCache.assetDir() .. "/signpost-tiles.g4im")

  local session = producer:select(profile(runtime, digest, { family }, sha1, "heartgold"), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request("field-ui-signpost-tiles", {})
  Assert.isNil(prerequisites, "the static signpost tile atlas has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(family.outputs.image.path)):getString()
  Assert.equal(actualBytes, expected, "native signpost tile atlas matches the Lua palette-bank composition")
  local image = RasterImageFormat.read(actualBytes)
  Assert.equal(image.width, 18 * 8)
  Assert.equal(image.height, #cfg.sourceTypes * 8)
  producer:shutdown()
end

function T.field_ui_signpost_wayfinding_stacks_selected_members_with_the_lua_grid_oracle()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local cfg = FieldUiAssets.signposts
  local archivePath = HgssArchives.resolve(cfg.alias, "heartgold").path
  local _, paletteBytes = signpostSources()
  local rows = {}
  local maxMember = cfg.paletteMember
  for _, sourceType in ipairs(cfg.sourceTypes) do
    local spec = cfg.wayfinding[sourceType]
    if spec then
      for _, map in ipairs(spec.maps) do
        local memberId = spec.memberBase + map
        rows[#rows + 1] = { sourceType = sourceType, memberId = memberId }
        maxMember = math.max(maxMember, memberId)
      end
    end
  end
  local members = {}
  for memberId = 0, maxMember do
    if memberId == cfg.paletteMember then
      members[#members + 1] = paletteBytes
    else
      members[#members + 1] = signpostCharacter(24, ((memberId % 7) + 1) * 0x11)
    end
  end
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xff, 0xfe) .. archive:sub(7)
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "SIGNPOST WAYFINDING",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)

  local palette = assert(G2dDecoder.decodePalette(paletteBytes))
  local expectedPixels = ""
  for _, row in ipairs(rows) do
    local bytes = members[row.memberId + 1]
    local char = assert(G2dDecoder.decodeChar(bytes))
    local image = G2dRasterizer.renderTileGrid(char, { colors = palette.colors }, 0, 6, 4, row.sourceType)
    expectedPixels = expectedPixels .. image.pixels
  end
  local columns = FieldUiAssetCache.GEOMETRY.WAYFINDING_COLUMNS
  local tileRows = FieldUiAssetCache.GEOMETRY.WAYFINDING_ROWS
  local outputPath = FieldUiAssetCache.assetDir() .. "/wayfinding-tiles.g4im"
  local expected = RasterEncoder.encode(columns * 8, #rows * tileRows * 8, expectedPixels)

  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "field-ui-signpost-wayfinding.nds",
      format = "nds",
    },
    {
      {
        id = "field-ui-signpost-wayfinding-fixture",
        label = "Field UI signpost wayfinding fixture",
        displayName = "Synthetic signpost wayfinding source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "field-ui-signpost-wayfinding-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "wayfinding source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "wayfinding source admission settles")
    love.timer.sleep(0.001)
  end

  local plan = ProductionPlan.create("heartgold")
  local digest = "d" .. string.rep("7", 64)
  local assetContract = profile(runtime, digest, {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile(digest, assetContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == "field-ui-signpost-wayfinding" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan selects the signpost wayfinding atlas")
  Assert.equal(family.operation, "raster.compose")
  
  
  
  Assert.equal(family.parameters.width, columns * 8)
  Assert.equal(family.parameters.height, 35 * tileRows * 8)
  Assert.equal(family.outputs.image.path, outputPath)

  local session = producer:select(profile(runtime, digest, { family }, sha1, "heartgold"), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request("field-ui-signpost-wayfinding", {})
  Assert.isNil(prerequisites, "the signpost wayfinding atlas has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(outputPath)):getString()
  Assert.equal(actualBytes, expected, "native wayfinding atlas matches the Lua member and palette composition")
  local image = RasterImageFormat.read(actualBytes)
  Assert.equal(image.width, columns * 8)
  Assert.equal(image.height, #rows * tileRows * 8)
  producer:shutdown()
end

function T.field_ui_dialogue_frame_tiles_compose_selected_members_with_the_lua_grid_oracle()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local cfg = FieldUiAssets.dialogueFrames
  local archivePath = HgssArchives.resolve(cfg.alias, "heartgold").path
  local _, paletteBytes = signpostSources()
  local rows = {}
  for frame = 0, cfg.frameCount - 1 do
    rows[#rows + 1] = {
      characterMember = cfg.firstFrameMember + frame,
      paletteMember = cfg.firstPaletteMember + frame,
      columns = FieldUiAssetCache.GEOMETRY.FRAME_TILES,
    }
  end
  rows[#rows + 1] = {
    characterMember = cfg.standardFrameMember,
    paletteMember = cfg.standardPaletteMember,
    columns = 9,
  }
  local memberKinds = {}
  for _, row in ipairs(rows) do
    memberKinds[row.characterMember] = row.columns
    memberKinds[row.paletteMember] = "palette"
  end
  local maxMember = cfg.firstPaletteMember + cfg.frameCount - 1
  local members = {}
  for memberId = 0, maxMember do
    local kind = memberKinds[memberId]
    if kind == "palette" then
      members[#members + 1] = paletteBytes
    else
      members[#members + 1] = signpostCharacter(kind or 18, ((memberId % 7) + 1) * 0x11)
    end
  end
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xff, 0xfe) .. archive:sub(7)
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "DIALOGUE FRAME ATLAS",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)

  local expectedPixels = ""
  for _, row in ipairs(rows) do
    local char = assert(G2dDecoder.decodeChar(members[row.characterMember + 1]))
    local palette = assert(G2dDecoder.decodePalette(members[row.paletteMember + 1]))
    local image = G2dRasterizer.renderTileGrid(char, { colors = palette.colors }, 0, row.columns, 1, 0)
    local rowPixels = {}
    local sourceRowBytes = row.columns * 8 * 4
    local padding = string.rep("\0", (FieldUiAssetCache.GEOMETRY.FRAME_TILES - row.columns) * 8 * 4)
    for y = 0, 7 do
      rowPixels[#rowPixels + 1] = image.pixels:sub(y * sourceRowBytes + 1, (y + 1) * sourceRowBytes)
      rowPixels[#rowPixels + 1] = padding
    end
    expectedPixels = expectedPixels .. table.concat(rowPixels)
  end
  local outputPath = FieldUiAssetCache.assetDir() .. "/dialogue-frame-tiles.g4im"
  local expected = RasterEncoder.encode(FieldUiAssetCache.GEOMETRY.FRAME_TILES * 8, #rows * 8, expectedPixels)

  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "field-ui-dialogue-frames.nds",
      format = "nds",
    },
    {
      {
        id = "field-ui-dialogue-frame-fixture",
        label = "Field UI dialogue frame fixture",
        displayName = "Synthetic dialogue frame source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "field-ui-dialogue-frame-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "dialogue frame source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "dialogue frame source admission settles")
    love.timer.sleep(0.001)
  end

  local plan = ProductionPlan.create("heartgold")
  local digest = "d" .. string.rep("7", 64)
  local assetContract = profile(runtime, digest, {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile(digest, assetContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == "field-ui-dialogue-frame-tiles" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan selects the dialogue frame tile atlas")
  Assert.equal(family.operation, "raster.compose")
  
  
  Assert.equal(family.parameters.width, FieldUiAssetCache.GEOMETRY.FRAME_TILES * 8)
  Assert.equal(family.outputs.image.path, outputPath)

  local session = producer:select(profile(runtime, digest, { family }, sha1, "heartgold"), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request("field-ui-dialogue-frame-tiles", {})
  Assert.isNil(prerequisites, "the dialogue frame tile atlas has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(outputPath)):getString()
  Assert.equal(actualBytes, expected, "native dialogue frame atlas matches the Lua grid composition")
  local image = RasterImageFormat.read(actualBytes)
  Assert.equal(image.width, FieldUiAssetCache.GEOMETRY.FRAME_TILES * 8)
  Assert.equal(image.height, #rows * 8)
  producer:shutdown()
end

function T.field_ui_dialogue_continue_cursor_composes_source_frames_and_cursor_phases()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local cfg = FieldUiAssets.dialogueFrames
  local archivePath = HgssArchives.resolve(cfg.alias, "heartgold").path
  local _, paletteBytes = signpostSources()
  local rows = {}
  local memberKinds = { [cfg.continueCursorMember] = "cursor" }
  for frame = 0, cfg.frameCount - 1 do
    local row = {
      characterMember = cfg.firstFrameMember + frame,
      paletteMember = cfg.firstPaletteMember + frame,
    }
    rows[#rows + 1] = row
    memberKinds[row.characterMember] = "frame"
    memberKinds[row.paletteMember] = "palette"
  end
  local maxMember = cfg.firstPaletteMember + cfg.frameCount - 1
  local members = {}
  for memberId = 0, maxMember do
    local kind = memberKinds[memberId]
    if kind == "palette" then
      members[#members + 1] = paletteBytes
    elseif kind == "cursor" then
      members[#members + 1] = signpostCharacter(12, 0x22)
    else
      members[#members + 1] = signpostCharacter(18, memberId % 2 == 0 and 0x11 or 0x33)
    end
  end
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xff, 0xfe) .. archive:sub(7)
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "DIALOGUE CURSOR",
    makerCode = "00",
    tree = treeWithFile(archivePath, archive),
  })
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)

  local rowPixels = {}
  local cursorChar = assert(G2dDecoder.decodeChar(members[cfg.continueCursorMember + 1]))
  for _, row in ipairs(rows) do
    local frameChar = assert(G2dDecoder.decodeChar(members[row.characterMember + 1]))
    local framePalette = assert(G2dDecoder.decodePalette(members[row.paletteMember + 1]))
    local backing = G2dRasterizer.renderTileGrid(frameChar, { colors = framePalette.colors }, 10, 2, 1, 0)
    local phases = {}
    for phase = 0, 2 do
      phases[phase + 1] = G2dRasterizer.renderTileGrid(cursorChar, { colors = framePalette.colors }, phase * 4, 2, 2, 0)
    end
    for y = 0, 15 do
      for phase = 0, 2 do
        local cursor = phases[phase + 1]
        for x = 0, 15 do
          local pixel
          if x < 13 then
            local cursorOffset = (y * 16 + x + 3) * 4 + 1
            if cursor.pixels:byte(cursorOffset + 3) ~= 0 then
              pixel = cursor.pixels:sub(cursorOffset, cursorOffset + 3)
            end
          end
          if pixel == nil then
            local backingOffset = ((y % 8) * 16 + x) * 4 + 1
            pixel = backing.pixels:sub(backingOffset, backingOffset + 3)
          end
          rowPixels[#rowPixels + 1] = pixel
        end
      end
    end
  end
  local outputPath = FieldUiAssetCache.assetDir() .. "/dialogue-continue-cursor.g4im"
  local expected = RasterEncoder.encode(48, cfg.frameCount * 16, table.concat(rowPixels))

  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "field-ui-dialogue-cursor.nds",
      format = "nds",
    },
    {
      {
        id = "field-ui-dialogue-cursor-fixture",
        label = "Field UI dialogue cursor fixture",
        displayName = "Synthetic dialogue cursor source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "field-ui-dialogue-cursor-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "dialogue cursor source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "dialogue cursor source admission settles")
    love.timer.sleep(0.001)
  end

  local plan = ProductionPlan.create("heartgold")
  local digest = "d" .. string.rep("7", 64)
  local assetContract = profile(runtime, digest, {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile(digest, assetContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == "field-ui-dialogue-continue-cursor" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan selects the dialogue continue-cursor atlas")
  Assert.equal(family.operation, "raster.compose")
  
  
  Assert.equal(family.parameters.height, cfg.frameCount * 16)
  Assert.equal(family.outputs.image.path, outputPath)

  local session = producer:select(profile(runtime, digest, { family }, sha1, "heartgold"), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request("field-ui-dialogue-continue-cursor", {})
  Assert.isNil(prerequisites, "the dialogue cursor atlas has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(outputPath)):getString()
  Assert.equal(actualBytes, expected, "native dialogue cursor atlas matches the Lua composition")
  local image = RasterImageFormat.read(actualBytes)
  Assert.equal(image.width, 48)
  Assert.equal(image.height, cfg.frameCount * 16)
  producer:shutdown()
end

function T.lua_selected_screens_share_the_same_native_algorithm_and_current_reader()
  local runtime = require("portemon.runtime")
  local buildIdentity = runtime.info().inputDigest
  local producer = runtime.newProducer()
  local firstPath = "data/generated/native-screen/first.g4im"
  local secondPath = "data/generated/native-screen/second.g4im"
  local firstFamily = rasterFamily("first-party-chosen-name", firstPath, 0)
  local families = { firstFamily }
  local first = producer:select(profile(runtime, "d" .. string.rep("1", 64), families), nil, "interactive")
  awaitActive(first)

  local ticket = first:request({
    roots = { reference(firstFamily.name) },
    jobs = { requestJob(firstFamily.name) },
  }, "required")
  awaitReady(first, ticket)

  local firstRaster = readRaster(first, firstPath)
  Assert.equal(firstRaster.width, 8, "the real raster reader sees the NSCR width")
  Assert.equal(firstRaster.height, 8, "the real raster reader sees the NSCR height")
  Assert.equal(runtime.info().inputDigest, buildIdentity, "adding a Lua family does not rebuild the native runtime")

  local changedFamily = rasterFamily("renamed-party-family", secondPath, 1)
  local expandedFamilies = { firstFamily, changedFamily }
  local second = producer:select(profile(runtime, "d" .. string.rep("2", 64), expandedFamilies), nil, "interactive")
  awaitActive(second)
  Assert.isTrue(
    second:status().identity.generationId ~= first:status().identity.generationId,
    "changed Lua policy changes the selected generation"
  )
  local renamedTicket = second:request({
    roots = { reference(firstFamily.name), reference(changedFamily.name) },
    jobs = { requestJob(firstFamily.name), requestJob(changedFamily.name) },
  }, "required")
  awaitReady(second, renamedTicket)
  local retainedRaster = readRaster(second, firstPath)
  local renamedRaster = readRaster(second, changedFamily.outputs.image.path)
  Assert.equal(firstRaster.pixelHash, retainedRaster.pixelHash, "the retained family descriptor keeps its output")
  Assert.isTrue(firstRaster.pixelHash ~= renamedRaster.pixelHash, "the added family selects the second screen")
  Assert.equal(runtime.info().inputDigest, buildIdentity, "the added family runs on the same native binary")

  producer:shutdown()
end

function T.native_tile_grid_matches_the_current_lua_grid_renderer()
  local runtime = require("portemon.runtime")
  local characterBytes, paletteBytes = screenSources(0)
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  local character = assert(G2dDecoder.decodeChar(characterBytes))
  local palette = assert(G2dDecoder.decodePalette(paletteBytes))
  local oracle = G2dRasterizer.renderTileGrid(character, { colors = palette.colors }, 0, 2, 1, 0)
  local expected = RasterEncoder.encode(oracle.width, oracle.height, oracle.pixels)
  local outputPath = "data/generated/native-screen/tile-grid.g4im"
  local family = {
    name = "caller-selected-tile-grid",
    operation = "nitro.g2d.tile_grid",
    sources = {
      character = { kind = "bytes", data = characterBytes },
      palette = { kind = "bytes", data = paletteBytes },
    },
    parameters = { firstTile = 0, columns = 2, rows = 1, paletteBank = 0 },
    outputs = { image = { kind = "file", path = outputPath } },
    size = "normal",
  }
  local producer = runtime.newProducer()
  local session = producer:select(profile(runtime, "d" .. string.rep("b", 64), { family }), nil, "interactive")
  awaitActive(session)
  local ticket = session:request({ roots = { reference(family.name) }, jobs = { requestJob(family.name) } }, "required")
  awaitReady(session, ticket)
  local actual = readRaster(session, outputPath)
  Assert.equal(actual.width, oracle.width)
  Assert.equal(actual.height, oracle.height)
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  Assert.equal(
    assert(cache:readData(outputPath)):getString(),
    expected,
    "native tile-grid pixels match the current Lua tile-grid renderer"
  )
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
