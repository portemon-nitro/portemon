-- Synthetic source-shaped archives for the summary producer acceptance:
-- the byte-backed mon fixture tree plus the summary ui/shared/resdat/
-- metadata/motion/font/dex/message-bank sources in compact valid form,
-- so the Lua recipe leaves and the SummaryAssetCompiler oracle run over
-- identical bytes. Message banks 237/720/722/749/750 keep the mon
-- fixture encodings (the mon catalog reads them from the same archive).

local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")
local G2dBankFixture = require("tests.support.G2dBankFixture")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local HgssArchives = require("romdump.src.config.HgssArchives")
local SummarySources = require("romdump.src.config.SummarySources")
local charmap = require("romdump.src.catalog.hgss.charmap")

local SummarySourceFixture = {}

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
  local payload = u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0)
    .. u32(#tileBytes) .. u32(0x18) .. tileBytes
  return container("RGCN", "CHAR", payload)
end

local function charMemberRaw(tileBytesList)
  local tileBytes = table.concat(tileBytesList)
  local payload = u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0)
    .. u32(#tileBytes) .. u32(0x18) .. tileBytes
  return container("RGCN", "CHAR", payload)
end

local function paletteMember(colorCount, seed)
  local colors = {}
  for color = 0, colorCount - 1 do
    colors[#colors + 1] = u16(((color + 1) * (131 + seed) * 7) % 0x8000)
  end
  local paletteBytes = table.concat(colors)
  local ttlp = "TTLP" .. u32(0x18 + #paletteBytes) .. u32(3) .. u32(0)
    .. u32(#paletteBytes) .. u32(0x10) .. paletteBytes
  return "RLCN" .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #ttlp) .. u16(0x10) .. u16(1) .. ttlp
end

local function screenMember(width, height)
  local entries = {}
  for _ = 0, (width / 8) * (height / 8) - 1 do
    entries[#entries + 1] = u16(0)
  end
  local entryBytes = table.concat(entries)
  local payload = u16(width) .. u16(height) .. u32(0) .. u32(#entryBytes) .. entryBytes
  return container("RCSN", "SCRN", payload)
end

local function narc(members)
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

local function obj(x, y, tile, pal)
  return { x = x, y = y, tile = tile, pal = pal, size = 1 }
end

local function cellBank()
  return G2dBankFixture.cellBank({
    { obj(0, 0, 0, 0) },
    { obj(1, 2, 0, 0) },
    { obj(0, 0, 1, 0) },
    { obj(3, 4, 0, 1) },
  })
end

local function animBank(sequenceCount, frameCounts)
  local anims = {}
  for sequenceId = 0, sequenceCount - 1 do
    local frames = {}
    for frame = 0, (frameCounts and frameCounts[sequenceId + 1] or 2) - 1 do
      frames[#frames + 1] = { cell = frame % 4, duration = 3 }
    end
    anims[sequenceId + 1] = {
      frames = frames,
      playMode = sequenceId == 0 and 2 or 1,
    }
  end
  return G2dBankFixture.animBank(anims)
end

local function uiArchive()
  local members = blankMembers(79)
  members[0 + 1] = paletteMember(256, 1)
  members[1 + 1] = charMember(200, 2)
  members[2 + 1] = charMember(200, 3)
  members[20 + 1] = charMember(200, 4)
  for _, map in ipairs({ 13, 12, 14, 19, 17, 18, 10, 9, 11, 21 }) do
    members[map + 1] = screenMember(256, 192)
  end
  for _, stamp in ipairs(SummarySources.stamps) do
    members[stamp.member + 1] = screenMember(stamp.width, stamp.height)
  end
  for ball = 1, 24 do
    members[(0x18 + ball) + 1] = charMember(4, ball % 9 + 1)
  end
  for slot = 0, 11 do
    members[(0x31 + slot) + 1] = paletteMember(16, slot + 3)
  end
  members[61 + 1] = paletteMember(16, 7)
  -- Resdat-resolved members (chrome sets 2/34/44), distinct from all
  -- members above: ui-side char/palette/cell/animation resources.
  members[62 + 1] = charMember(4, 5)
  members[63 + 1] = cellBank()
  members[64 + 1] = paletteMember(48, 8)
  members[65 + 1] = animBank(8)
  members[66 + 1] = charMember(4, 6)
  members[67 + 1] = paletteMember(48, 9)
  return narc(members)
end

local function sharedArchive()
  local members = blankMembers(160)
  members[136 + 1] = paletteMember(80, 2)
  local seenArt = {}
  for _, entry in ipairs(SummarySources.ribbons) do
    if not seenArt[entry.art] then
      seenArt[entry.art] = true
      members[entry.art + 1] = charMember(16, entry.art % 9 + 1)
    end
  end
  members[47 + 1] = animBank(1)
  members[48 + 1] = cellBank()
  members[50 + 1] = animBank(2)
  members[51 + 1] = cellBank()
  for _, charId in ipairs(SummarySources.markings.charMembers) do
    members[charId + 1] = charMember(4, 3)
  end
  -- Resdat-resolved shared-side resources.
  members[140 + 1] = paletteMember(48, 4)
  members[145 + 1] = animBank(3)
  members[150 + 1] = charMember(4, 7)
  members[151 + 1] = cellBank()
  members[152 + 1] = cellBank()
  members[153 + 1] = animBank(6, { 1, 2, 2, 2, 2, 2 })
  return narc(members)
end

local function resdatList(records)
  local rows = { u32(0) }
  for _, record in ipairs(records) do
    rows[#rows + 1] = u32(record.narcId) .. u32(record.memberId) .. u32(0) .. u32(record.objectId) .. u32(0) .. u32(0)
  end
  rows[#rows + 1] = string.rep(u32(0xFFFFFFFE), 6)
  return table.concat(rows)
end

local function resdatArchive()
  local uiNarc = HgssArchives.resolve(SummarySources.archives.ui.symbol, "heartgold").narcId
  local sharedNarc = HgssArchives.resolve(SummarySources.archives.shared.symbol, "heartgold").narcId
  local members = blankMembers(86)
  members[SummarySources.resdat.charTable + 1] = resdatList({
    { narcId = uiNarc, memberId = 62, objectId = 100 },
    { narcId = sharedNarc, memberId = 150, objectId = 110 },
    { narcId = uiNarc, memberId = 66, objectId = 120 },
  })
  members[SummarySources.resdat.paletteTable + 1] = resdatList({
    { narcId = sharedNarc, memberId = 140, objectId = 101 },
    { narcId = uiNarc, memberId = 64, objectId = 111 },
    { narcId = uiNarc, memberId = 67, objectId = 121 },
  })
  members[SummarySources.resdat.cellTable + 1] = resdatList({
    { narcId = uiNarc, memberId = 63, objectId = 102 },
    { narcId = sharedNarc, memberId = 151, objectId = 112 },
    { narcId = sharedNarc, memberId = 152, objectId = 122 },
  })
  members[SummarySources.resdat.animationTable + 1] = resdatList({
    { narcId = sharedNarc, memberId = 145, objectId = 103 },
    { narcId = uiNarc, memberId = 65, objectId = 113 },
    { narcId = sharedNarc, memberId = 153, objectId = 123 },
  })
  local rows = {}
  local sets = {
    [2] = { 100, 101, 102, 103 },
    [34] = { 120, 121, 122, 123 },
    [44] = { 110, 111, 112, 113 },
  }
  for setIndex = 0, 44 do
    local set = sets[setIndex] or { 0, 0, 0, 0 }
    rows[#rows + 1] = u32(set[1]) .. u32(set[2]) .. u32(set[3]) .. u32(set[4]) .. string.rep(u32(0), 4)
  end
  members[SummarySources.resdat.header + 1] = table.concat(rows)
  return narc(members)
end

local function glyphACode()
  local best
  for code, text in pairs(charmap.glyphs) do
    if text == "A" and (best == nil or code < best) then
      best = code
    end
  end
  return assert(best, "charmap carries glyph A")
end

local function labelMessage(code)
  return { code, code, 0xFFFF }
end

local function summaryBankMessages()
  local code = glyphACode()
  local memoTemplates = {}
  for _, condition in ipairs(SummarySources.memoConditions) do
    memoTemplates[condition.template] = true
  end
  local trainerMemoId
  for index, name in ipairs(SummarySources.summaryNames) do
    if name == "trainerMemo" then
      trainerMemoId = index - 1
    end
  end
  local nameCount = 0
  for key in pairs(SummarySources.summaryNames) do
    assert(type(key) == "number", "summary names are positional")
    if key > nameCount then
      nameCount = key
    end
  end
  local messages = {}
  for index = 0, nameCount - 1 do
    local name = SummarySources.summaryNames[index + 1]
    if name == nil then
      messages[index + 1] = { 0xFFFF }
    elseif memoTemplates[index] then
      messages[index + 1] = { code, 0xFFFE, 0x0133, 1, 0, 0xFFFF }
    elseif index == 1 then
      messages[index + 1] = { 0xFFFE, 0x0205, 0, code, code, 0xFFFF }
    elseif index == trainerMemoId then
      messages[index + 1] = { code, 0xFFFE, 0xFF00, 1, 3, 0xFFFF }
    else
      messages[index + 1] = labelMessage(code)
    end
  end
  assert(#messages == 195, "summary bank fixture carries the named census")
  return messages
end

local function plainBankMessages(code, count)
  local messages = {}
  for index = 0, count - 1 do
    local message = {}
    for _ = 1, 1 + index % 3 do
      message[#message + 1] = code
    end
    message[#message + 1] = 0xFFFF
    messages[index + 1] = message
  end
  return messages
end

local function monBankMessages(count)
  local messages = {}
  for _ = 1, count do
    messages[#messages + 1] = { 0x012F, 0xFFFF }
  end
  return messages
end

local function messagesArchive()
  local code = glyphACode()
  local members = blankMembers(3000)
  members[237 + 1] = FieldMessageBank.encodeForTests(monBankMessages(496), 0x1237)
  members[720 + 1] = FieldMessageBank.encodeForTests(monBankMessages(124), 0x1720)
  members[722 + 1] = FieldMessageBank.encodeForTests(monBankMessages(124), 0x1722)
  members[749 + 1] = FieldMessageBank.encodeForTests(monBankMessages(468), 0x1749)
  members[750 + 1] = FieldMessageBank.encodeForTests(monBankMessages(468), 0x1750)
  members[302 + 1] = FieldMessageBank.encodeForTests(summaryBankMessages(), 0x1302)
  members[424 + 1] = FieldMessageBank.encodeForTests(plainBankMessages(code, 192), 0x1424)
  members[239 + 1] = FieldMessageBank.encodeForTests(plainBankMessages(code, 12), 0x1239)
  members[279 + 1] = FieldMessageBank.encodeForTests(plainBankMessages(code, 4), 0x1279)
  members[281 + 1] = FieldMessageBank.encodeForTests(plainBankMessages(code, 10), 0x1281)
  members[280 + 1] = FieldMessageBank.encodeForTests(plainBankMessages(code, 4), 0x1280)
  return narc(members)
end

local function metadataArchive()
  local function record(program)
    local entry = string.char(1, program, 0) .. string.rep("\0", 40)
    return entry .. entry .. string.rep("\0", 3)
  end
  local records = {}
  for species = 0, 493 do
    local program = species == 1 and 1 or species == 2 and 2 or 0
    records[#records + 1] = record(program)
  end
  local members = blankMembers(1)
  members[0 + 1] = table.concat(records)
  return narc(members)
end

local function wordsMember(words)
  local parts = {}
  for _, word in ipairs(words) do
    parts[#parts + 1] = u32(word)
  end
  return table.concat(parts)
end

local function motionArchive()
  local members = blankMembers(3)
  members[0 + 1] = wordsMember({ 0 })
  members[1 + 1] = wordsMember({ 31, 2, 0 })
  members[2 + 1] = wordsMember({ 11, 2, 31, 1, 12, 0 })
  return narc(members)
end

local function dexArchive()
  local parts = {}
  for species = 0, 493 do
    parts[#parts + 1] = u16((species * 7) % 494)
  end
  local members = blankMembers(1)
  members[0 + 1] = table.concat(parts)
  return narc(members)
end

local function fontArchive()
  local tiles = {}
  for tile = 0, 15 do
    if tile == 11 then
      tiles[#tiles + 1] = string.rep(string.char(0x11), 32)
    elseif tile == 12 then
      tiles[#tiles + 1] = string.rep(string.char(0x22), 32)
    else
      tiles[#tiles + 1] = string.rep("\0", 32)
    end
  end
  local members = blankMembers(8)
  members[SummarySources.levelPrefix.fontMember + 1] = charMemberRaw(tiles)
  return narc(members)
end

local function treeNode(tree, path)
  local node = tree
  local segments = {}
  for segment in path:gmatch("[^/]+") do
    segments[#segments + 1] = segment
  end
  for index = 1, #segments - 1 do
    local child
    for _, candidate in ipairs(node.dirs) do
      if candidate.name == segments[index] then
        child = candidate
        break
      end
    end
    if child == nil then
      child = { name = segments[index], files = {}, dirs = {} }
      node.dirs[#node.dirs + 1] = child
    end
    node = child
  end
  return node, segments[#segments]
end

local function putFile(tree, path, content)
  local node, name = treeNode(tree, path)
  for _, file in ipairs(node.files) do
    if file.name == name then
      file.content = content
      return
    end
  end
  node.files[#node.files + 1] = { name = name, content = content }
end

function SummarySourceFixture.build()
  local MonJobFixture = require("romdump.tests.mon_job_reuse_test")
  local tree = MonJobFixture.tests.syntheticCatalogTree()
  putFile(tree, SummarySources.archives.messages.path, messagesArchive())
  putFile(tree, SummarySources.archives.ui.path, uiArchive())
  putFile(tree, SummarySources.archives.shared.path, sharedArchive())
  putFile(tree, SummarySources.archives.resdat.path, resdatArchive())
  putFile(tree, SummarySources.archives.metadata.path, metadataArchive())
  putFile(tree, SummarySources.archives.motion.path, motionArchive())
  putFile(tree, SummarySources.archives.dexOrder.path, dexArchive())
  putFile(tree, SummarySources.archives.font.path, fontArchive())
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

return SummarySourceFixture
