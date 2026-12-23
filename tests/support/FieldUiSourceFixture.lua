-- Synthetic source-shaped G2D archives for field-ui producer acceptance:
-- every consumed archive/member in compact valid form so the Lua recipe
-- leaves and the FieldUiCompiler oracle run over identical bytes.

local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")
local G2dBankFixture = require("tests.support.G2dBankFixture")
local FieldMessageBank = require("romdump.src.build.recipes.support.FieldMessageBank")
local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
local OptionsSources = require("romdump.src.config.OptionsSources")

local FieldUiSourceFixture = {}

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

local function container(magic, blockMagic, payload)
  local block = blockMagic:reverse() .. u32(8 + #payload) .. payload
  return magic .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #block) .. u16(0x10) .. u16(1) .. block
end

local function charMember(tileCount, pixelIndex)
  local byte = pixelIndex + pixelIndex * 16
  local tileBytes = string.rep(string.char(byte), tileCount * 32)
  local payload = u16(8)
    .. u16(0x20)
    .. u32(3)
    .. u16(0)
    .. u16(0)
    .. u32(0)
    .. u32(#tileBytes)
    .. u32(0x18)
    .. tileBytes
  return container("RGCN", "CHAR", payload)
end

local function paletteMember(colorCount, seed)
  local colors = {}
  for color = 0, colorCount - 1 do
    colors[#colors + 1] = u16(((color + 1) * (131 + seed)) % 0x8000)
  end
  local paletteBytes = table.concat(colors)
  local ttlp = "TTLP" .. u32(0x18 + #paletteBytes) .. u32(3) .. u32(0)
    .. u32(#paletteBytes) .. u32(0x10) .. paletteBytes
  return "RLCN" .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #ttlp)
    .. u16(0x10) .. u16(1) .. ttlp
end

local function screenMember(width, height, entryFor)
  local entries = {}
  for index = 0, (width / 8) * (height / 8) - 1 do
    local tile, palette = 0, 0
    if entryFor then
      tile, palette = entryFor(math.floor(index / (width / 8)), index % (width / 8))
    end
    entries[#entries + 1] = u16(tile + palette * 4096)
  end
  local entryBytes = table.concat(entries)
  local payload = u16(width) .. u16(height) .. u32(0) .. u32(#entryBytes) .. entryBytes
  return container("RCSN", "SCRN", payload)
end

local function narc(members)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFE, 0xFF) .. bytes:sub(7)
end

local function blankMembers(count)
  local members = {}
  for memberId = 0, count - 1 do
    members[memberId + 1] = "\0"
  end
  return members
end

local function obj(x, y, tile, pal, size)
  return { x = x, y = y, tile = tile, pal = pal, size = size or 1 }
end

local function namingArchive()
  local members = blankMembers(15)
  members[0 + 1] = paletteMember(48, 1)
  members[1 + 1] = paletteMember(144, 2)
  members[2 + 1] = charMember(1, 1)
  members[4 + 1] = screenMember(256, 192)
  members[6 + 1] = screenMember(256, 112)
  members[7 + 1] = screenMember(256, 112)
  members[8 + 1] = screenMember(256, 112)
  members[10 + 1] = charMember(720, 3)
  local cells = {}
  cells[1] = { obj(0, 0, 0, 0) }
  for cellIndex = 2, 52 do
    cells[cellIndex] = { obj(0, 0, 0, 0) }
  end
  cells[53] = { obj(10, 20, 703, 6, 2), obj(10, 20, 703, 5, 2) }
  cells[54] = { obj(12, 22, 703, 6, 2), obj(12, 22, 703, 5, 2) }
  members[12 + 1] = G2dBankFixture.cellBank(cells)
  local anims = {}
  for animId = 0, 51 do
    if animId == 50 then
      anims[animId + 1] = { frames = { { cell = 52, duration = 4 }, { cell = 53, duration = 4 } }, playMode = 1 }
    elseif animId >= 39 then
      anims[animId + 1] = { frames = { { cell = 0, duration = 4 }, { cell = 0, duration = 4 } }, playMode = 2 }
    else
      anims[animId + 1] = { frames = { { cell = 0, duration = 3 }, { cell = 0, duration = 3 } }, playMode = 1 }
    end
  end
  members[14 + 1] = G2dBankFixture.animBank(anims)
  return narc(members)
end

local function startMenuArchive()
  local cfg = FieldUiAssets.startMenu
  local members = blankMembers(71)
  members[cfg.backgroundCharMember + 1] = charMember(1, 1)
  members[cfg.backgroundScreenMember + 1] = screenMember(256, 192)
  members[cfg.backgroundPaletteMember + 1] = paletteMember(16, 3)
  members[cfg.subBackgroundCharMember + 1] = charMember(176, 2)
  members[cfg.subBackgroundScreenMember + 1] = screenMember(256, 192)
  members[cfg.subBackgroundPaletteMember + 1] = paletteMember(80, 4)
  for _, memberId in ipairs(cfg.iconCharMembers) do
    members[memberId + 1] = charMember(20, 5)
  end
  members[cfg.iconPaletteMember + 1] = paletteMember(32, 5)
  members[cfg.iconCellMember + 1] = G2dBankFixture.cellBank({
    { obj(5, 6, 0, 0) },
    { obj(7, 6, 0, 0) },
    { obj(5, 9, 0, 0) },
    { obj(8, 10, 0, 0) },
  })
  members[cfg.iconAnimMember + 1] = G2dBankFixture.animBank({
    { frames = { { cell = 0, duration = 3 }, { cell = 0, duration = 3 } }, playMode = 1 },
    { frames = { { cell = 1, duration = 2 }, { cell = 0, duration = 2 } }, playMode = 1 },
    { frames = { { cell = 3, duration = 2 }, { cell = 0, duration = 2 } }, playMode = 1 },
    { frames = { { cell = 2, duration = 2 }, { cell = 0, duration = 2 } }, playMode = 1 },
    { frames = { { cell = 0, duration = 3 }, { cell = 0, duration = 3 } }, playMode = 1 },
    { frames = { { cell = 1, duration = 2 }, { cell = 0, duration = 2 }, { cell = 2, duration = 2 } }, playMode = 2 },
  })
  local shoes = cfg.runningShoes
  members[shoes.charMember + 1] = charMember(16, 6)
  members[shoes.cellMember + 1] = G2dBankFixture.cellBank({ { obj(0, 0, 0, 0) } })
  local shoeAnims = {}
  for animId = 0, 11 do
    shoeAnims[animId + 1] = { frames = { { cell = 0, duration = 3 }, { cell = 0, duration = 3 } }, playMode = 1 }
  end
  members[shoes.animMember + 1] = G2dBankFixture.animBank(shoeAnims)
  -- Member 7 is the SUB palette, already seeded above.
  return narc(members)
end

local function dialogueArchive()
  local cfg = FieldUiAssets.dialogueFrames
  local members = blankMembers(46)
  members[cfg.standardFrameMember + 1] = charMember(9, 1)
  members[cfg.standardPaletteMember + 1] = paletteMember(16, 6)
  members[cfg.continueCursorMember + 1] = charMember(12, 2)
  for frame = 0, cfg.frameCount - 1 do
    members[cfg.firstFrameMember + frame + 1] = charMember(18, 3 + frame % 5)
    members[cfg.firstPaletteMember + frame + 1] = paletteMember(16, 7 + frame)
  end
  return narc(members)
end

local function signpostArchive()
  local cfg = FieldUiAssets.signposts
  local members = blankMembers(54)
  members[cfg.frameMember + 1] = charMember(18, 1)
  members[cfg.paletteMember + 1] = paletteMember(64, 8)
  for _, sourceType in ipairs(cfg.sourceTypes) do
    local spec = cfg.wayfinding[sourceType]
    if spec then
      for _, map in ipairs(spec.maps) do
        members[spec.memberBase + map + 1] = charMember(24, 2 + map % 4)
      end
    end
  end
  return narc(members)
end

local function trainerArchive()
  local cfg = FieldUiAssets.trainerCard
  local members = blankMembers(48)
  members[cfg.frontCharMember + 1] = charMember(1, 1)
  members[cfg.frontScreenMember + 1] = screenMember(256, 192)
  members[cfg.frontPaletteMember + 1] = paletteMember(16, 9)
  return narc(members)
end

local function yesNoArchive()
  local cfg = FieldUiAssets.yesNoPrompt
  local members = blankMembers(6)
  members[cfg.paletteMember + 1] = paletteMember(32, 10)
  members[cfg.charMember + 1] = charMember(1, 1)
  for _, memberId in ipairs({ cfg.yesNormalScreen, cfg.yesSelectedScreen, cfg.noNormalScreen, cfg.noSelectedScreen }) do
    members[memberId + 1] = screenMember(48, 32)
  end
  return narc(members)
end

local function bagArchive()
  local cfg = FieldUiAssets.inputGlyphs
  local members = blankMembers(52)
  members[cfg.charMember + 1] = charMember(302, 1)
  members[cfg.paletteMember + 1] = paletteMember(144, 11)
  return narc(members)
end

local function optionsArchive()
  local members = blankMembers(20)
  local bank = OptionsSources.members
  for _, memberId in ipairs({ bank.palettes[1], bank.palettes[2], bank.facePalette, bank.previewPalette }) do
    members[memberId + 1] = paletteMember(16, 12)
  end
  for _, memberId in ipairs({ bank.chars[1], bank.chars[2], bank.chars[3], bank.previewChar }) do
    members[memberId + 1] = charMember(16, 2)
  end
  members[bank.faceChar + 1] = charMember(40, 3)
  local cells = G2dBankFixture.cellBank({ { obj(0, 0, 0, 0) } })
  for _, memberId in ipairs(bank.cells) do
    members[memberId + 1] = cells
  end
  local function animBank(sequenceCount)
    local anims = {}
    for sequenceId = 0, sequenceCount - 1 do
      anims[sequenceId + 1] = { frames = { { cell = 0, duration = 3 }, { cell = 0, duration = 3 } }, playMode = 2 }
    end
    return G2dBankFixture.animBank(anims)
  end
  members[bank.animations[1] + 1] = animBank(2)
  members[bank.animations[2] + 1] = animBank(2)
  members[bank.animations[3] + 1] = animBank(2)
  members[bank.animations[4] + 1] = animBank(4)
  local plates = OptionsSources.rowPlates
  local fillerByRow = {}
  for index, tileRow in ipairs({ plates.oddBand.topTileRow, plates.oddBand.midTileRow, plates.oddBand.bottomTileRow }) do
    fillerByRow[tileRow] = plates.oddFillers[index]
  end
  for index, tileRow in ipairs({ plates.evenBand.topTileRow, plates.evenBand.midTileRow, plates.evenBand.bottomTileRow }) do
    fillerByRow[tileRow] = plates.evenFillers[index]
  end
  members[bank.faceScreen + 1] = screenMember(256, 256, function(tileRow, column)
    local filler = fillerByRow[tileRow]
    if filler ~= nil and column >= 1 and column <= 11 then
      return filler, 0
    end
    if filler ~= nil and column >= 13 and column <= 30 then
      return 1, 0
    end
    return 0, 0
  end)
  members[bank.previewScreen + 1] = screenMember(256, 256)
  members[OptionsSources.selectionOverlayScreen + 1] = screenMember(256, 56)
  return narc(members)
end

local function resdatList(members)
  local rows = { u32(0) }
  for resourceId, memberId in ipairs(members) do
    rows[#rows + 1] = u32(OptionsSources.archive.narcId)
      .. u32(memberId)
      .. u32(0)
      .. u32(resourceId - 1)
      .. u32(0)
      .. u32(0)
  end
  rows[#rows + 1] = string.rep(u32(0xFFFFFFFE), 6)
  return table.concat(rows)
end

local function resdatArchive()
  local members = blankMembers(78)
  local lists = OptionsSources.resdat.lists
  members[lists.animation + 1] = resdatList(OptionsSources.members.animations)
  members[lists.cell + 1] = resdatList(OptionsSources.members.cells)
  members[lists.char + 1] = resdatList(OptionsSources.members.chars)
  members[lists.palette + 1] = resdatList(OptionsSources.members.palettes)
  local rows = {}
  for _, setName in ipairs({ "pills", "leftArrow", "rightArrow", "actions" }) do
    local set = OptionsSources.sets[setName]
    rows[#rows + 1] = u32(set.char)
      .. u32(set.palette)
      .. u32(set.cell)
      .. u32(set.animation)
      .. u32(0xFFFFFFFF)
      .. u32(0xFFFFFFFF)
      .. u32(0)
      .. u32(0)
  end
  rows[#rows + 1] = string.rep(u32(0xFFFFFFFE), 8)
  members[OptionsSources.resdat.headers + 1] = table.concat(rows)
  return narc(members)
end

local function messagesArchive()
  local members = blankMembers(46)
  local messages = {}
  for index = 0, 59 do
    messages[index + 1] = { 0x012B, 0x012C, 0xFFFF }
  end
  members[OptionsSources.messageBank + 1] = FieldMessageBank.encodeForTests(messages, 0x1234)
  return narc(members)
end

local function addPath(tree, path, content)
  local node = tree
  local parts = {}
  for part in path:gmatch("[^/]+") do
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
  node.files[#node.files + 1] = { name = parts[#parts], content = content }
end

function FieldUiSourceFixture.build()
  local archives = {
    [FieldUiAssets.namingScreen.alias] = namingArchive(),
    [FieldUiAssets.startMenu.alias] = startMenuArchive(),
    [FieldUiAssets.dialogueFrames.alias] = dialogueArchive(),
    [FieldUiAssets.signposts.alias] = signpostArchive(),
    [FieldUiAssets.trainerCard.alias] = trainerArchive(),
    [FieldUiAssets.yesNoPrompt.alias] = yesNoArchive(),
    [FieldUiAssets.inputGlyphs.archiveAlias] = bagArchive(),
    [OptionsSources.archive.symbol] = optionsArchive(),
    [OptionsSources.resdat.symbol] = resdatArchive(),
    [OptionsSources.messagesArchive.symbol] = messagesArchive(),
  }
  local paths = {}
  local tree = { files = {}, dirs = {} }
  for alias, bytes in pairs(archives) do
    local path = HgssArchives.resolve(alias, "heartgold").path
    paths[alias] = path
    addPath(tree, path, bytes)
  end
  local romBytes, metadata = NdsBuilder.build({
    gameCode = "IPKE",
    title = "SYNTHETIC FIELD UI",
    makerCode = "01",
    tree = tree,
  })
  return { archives = archives, paths = paths, romBytes = romBytes, metadata = metadata }
end

return FieldUiSourceFixture
