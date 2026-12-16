-- Native pokemon-subject naming animation production through the embedded runtime and current reader.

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

local function namingAnimationCase(familyId, animKey, label, role, expectedAnimId)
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
  Assert.equal(
    cfg.objAnims[animKey],
    expectedAnimId,
    "the " .. label .. " animation keeps its source animation identity"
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
  for id = 0, 51 do
    if id == expectedAnimId then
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
  local animation = assert(animData.anims[expectedAnimId + 1], "the source " .. label .. " animation exists")
  Assert.isTrue(#animation.frames == 2, "the synthetic naming animation carries two frames")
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
      { asset = "naming screen " .. role, member = cfg.objAnimMember }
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
    title = "NAMING ANIMATION",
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
      displayName = "naming-animation-" .. familyId .. ".nds",
      format = "nds",
    },
    {
      {
        id = "naming-animation-" .. familyId .. "-fixture",
        label = "Naming animation " .. label .. " fixture",
        displayName = "Synthetic naming animation " .. label .. " source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "naming-animation-" .. familyId .. "-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "naming animation " .. label .. " source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "naming animation " .. label .. " source admission settles")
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
  Assert.isTrue(family ~= nil, "ProductionPlan owns the " .. label .. " naming animation")
  Assert.equal(
    family.operation,
    "nitro.g2d.animation",
    "the " .. label .. " animation uses its local animation composition operation"
  )
  
  
  Assert.equal(family.outputs.atlas.path, FieldUiAssetCache.assetDir() .. "/naming-screen-" .. role .. ".g4im")
  local selectedProfile = profile(runtime, "d" .. string.rep("8", 64), { family }, sha1, "heartgold")
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request(familyId, {})
  Assert.isNil(prerequisites, "the " .. label .. " naming animation has no discovery prerequisite")
  local ticket = session:request(request, "required")
  awaitReady(session, ticket)
  local observation = session:observe(ticket)
  Assert.deepEqual(
    observation.metadata,
    expectedMetadata,
    "native " .. label .. " naming animation projection matches the current Lua animation composition"
  )
  local cache =
    require("libs.storage.src.CacheFs").fromStore(require("libs.storage.src.ResidentCache").fromNative(session:store()))
  local actualBytes = assert(cache:readData(family.outputs.atlas.path)):getString()
  Assert.equal(
    actualBytes,
    expectedBytes,
    "native " .. label .. " naming animation atlas matches the current Lua atlas composition"
  )
  local decoded = RasterImageFormat.read(actualBytes)
  Assert.equal(decoded.width, atlasWidth)
  Assert.equal(decoded.height, atlasHeight)
  producer:shutdown()
end

function T.field_ui_naming_screen_slot_selected_uses_its_source_animation()
  namingAnimationCase("field-ui-naming-slot-selected", "slotSelected", "slot-selected", "slot-selected", 44)
end

function T.field_ui_naming_screen_subject_male_uses_its_source_animation()
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local anchor = FieldUiAssets.namingScreen.objAnchors.subject
  Assert.deepEqual({ x = anchor.x, y = anchor.y }, { x = 24, y = 8 }, "the male subject keeps its source anchor")
  namingAnimationCase("field-ui-naming-subject-male", "subjectMale", "subject-male", "subject-male", 48)
end

function T.field_ui_naming_screen_subject_female_uses_its_source_animation()
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local anchor = FieldUiAssets.namingScreen.objAnchors.subject
  Assert.deepEqual({ x = anchor.x, y = anchor.y }, { x = 24, y = 8 }, "the female subject keeps its source anchor")
  namingAnimationCase("field-ui-naming-subject-female", "subjectFemale", "subject-female", "subject-female", 49)
end

function T.field_ui_naming_screen_subject_rival_uses_its_source_animation()
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local anchor = FieldUiAssets.namingScreen.objAnchors.subject
  Assert.deepEqual({ x = anchor.x, y = anchor.y }, { x = 24, y = 8 }, "the rival subject keeps its source anchor")
  namingAnimationCase("field-ui-naming-subject-rival", "rivalSubject", "subject-rival", "subject-rival", 51)
end

function T.field_ui_naming_screen_pokemon_gender_male_uses_its_source_animation()
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local anchor = FieldUiAssets.namingScreen.pokemonGenderMarkerAnchor
  Assert.deepEqual(
    { x = anchor.x, y = anchor.y },
    { x = 210, y = 27 },
    "the male gender marker keeps its source anchor"
  )
  namingAnimationCase(
    "field-ui-naming-pokemon-gender-male",
    "pokemonGenderMale",
    "pokemon-gender-male",
    "pokemon-gender-male",
    45
  )
end

function T.field_ui_naming_screen_pokemon_gender_female_uses_its_source_animation()
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local anchor = FieldUiAssets.namingScreen.pokemonGenderMarkerAnchor
  Assert.deepEqual(
    { x = anchor.x, y = anchor.y },
    { x = 210, y = 27 },
    "the female gender marker keeps its source anchor"
  )
  namingAnimationCase(
    "field-ui-naming-pokemon-gender-female",
    "pokemonGenderFemale",
    "pokemon-gender-female",
    "pokemon-gender-female",
    46
  )
end

local function pokemonSubjectIconCell(frontExtra, underlayExtra)
  return {
    { x = 5, y = 7, tile = 703, pal = 6, shape = 0, size = 2, attr0extra = frontExtra, attr2extra = 0 },
    { x = 5, y = 7, tile = 703, pal = 5, shape = 0, size = 2, attr0extra = underlayExtra, attr2extra = 0 },
  }
end

local function pokemonSubjectCellBank(cell52, cell53)
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local cells = {}
  for _ = 1, 52 do
    cells[#cells + 1] = { { x = 0, y = 0, tile = 0, pal = 0 } }
  end
  cells[#cells + 1] = cell52
  cells[#cells + 1] = cell53
  return G2dBankFixture.cellBank(cells)
end

local function pokemonSubjectAnimBank()
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local animCells = {}
  for _ = 1, 50 do
    animCells[#animCells + 1] = 0
  end
  animCells[#animCells + 1] = { { cell = 52, duration = 2 }, { cell = 53, duration = 3 } }
  return G2dBankFixture.animBank(animCells)
end

local function requestPokemonSubject(label, cellBytes, animBytes)
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local cfg = FieldUiAssets.namingScreen
  Assert.equal(cfg.objAnims.pokemonSubject, 50, "the pokemon subject keeps its source animation identity")
  Assert.deepEqual(cfg.pokemonSubjectCells, { 52, 53 }, "the pokemon subject keeps its source icon cells")
  local members = {}
  for memberId = 0, cfg.objAnimMember do
    members[memberId + 1] = cellBytes
  end
  members[cfg.objCellMember + 1] = cellBytes
  members[cfg.objAnimMember + 1] = animBytes
  local archive = require("tests.support.NarcBuilder").build(members)
  archive = archive:sub(1, 4) .. string.char(0xFF, 0xFE) .. archive:sub(7)
  local archivePath = HgssArchives.resolve(cfg.alias, "heartgold").path
  local romBytes, meta = NdsBuilder.build({
    gameCode = "IPKE",
    title = "POKEMON SUBJECT",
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
      displayName = "naming-pokemon-subject-" .. label .. ".nds",
      format = "nds",
    },
    {
      {
        id = "naming-pokemon-subject-" .. label .. "-fixture",
        label = "Naming pokemon subject " .. label .. " fixture",
        displayName = "Synthetic naming pokemon subject " .. label .. " source",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    },
    "naming-pokemon-subject-" .. label .. "-fixture"
  )
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(
      sourceTicket:status().state ~= "failed",
      "naming pokemon subject " .. label .. " source admission succeeds"
    )
    Assert.isTrue(
      love.timer.getTime() < sourceDeadline,
      "naming pokemon subject " .. label .. " source admission settles"
    )
    love.timer.sleep(0.001)
  end
  local plan = ProductionPlan.create("heartgold")
  local profileContract = profile(runtime, "d" .. string.rep("7", 64), {}, sha1, "heartgold").assetContract
  local plannedProfile = plan:profile("d" .. string.rep("7", 64), profileContract)
  local family
  for _, candidate in ipairs(plannedProfile.families) do
    if candidate.name == "field-ui-naming-pokemon-subject" then
      family = candidate
    end
  end
  Assert.isTrue(family ~= nil, "ProductionPlan owns the pokemon subject naming record")
  Assert.equal(
    family.operation,
    "nitro.g2d.animation_metadata",
    "the pokemon subject uses its local icon-composition operation"
  )
  
  
  Assert.deepEqual(family.outputs, {}, "the pokemon subject publishes only its typed record")
  local selectedProfile = profile(runtime, "d" .. string.rep("8", 64), { family }, sha1, "heartgold")
  local session = producer:select(selectedProfile, nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local request, prerequisites = plan:request("field-ui-naming-pokemon-subject", {})
  Assert.isNil(prerequisites, "the pokemon subject naming record has no discovery prerequisite")
  local ticket = session:request(request, "required")
  return { producer = producer, session = session, ticket = ticket }
end

local function awaitRejected(session, ticket, label)
  local deadline = love.timer.getTime() + 15
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      Assert.equal(observation.state, "failed", "native " .. label .. " must fail its icon validation")
      return
    end
    Assert.isTrue(love.timer.getTime() < deadline, "native " .. label .. " rejection must settle")
    love.timer.sleep(0.001)
  end
end

local function pokemonSubjectRejects(label, cell52, cell53, animBytes)
  local run =
    requestPokemonSubject(label, pokemonSubjectCellBank(cell52, cell53), animBytes or pokemonSubjectAnimBank())
  awaitRejected(run.session, run.ticket, label)
  run.producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
