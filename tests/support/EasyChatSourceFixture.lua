-- Synthetic source-shaped archives for the easy-chat producer
-- acceptance: the byte-backed mon fixture tree plus the message bank
-- archive (word/template/interface banks at retail counts, mon banks
-- 237/720/722/749/750 kept decodable for the mon catalog) and the
-- LZ10-wrapped editor graphics archive, so the native leaves and the
-- EasyChatCompiler oracle run over identical bytes.

local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")
local G2dBankFixture = require("tests.support.G2dBankFixture")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local EasyChatSources = require("romdump.src.config.EasyChatSources")

local EasyChatSourceFixture = {}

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

local function charMember(tileCount)
  local tiles = {}
  for tile = 0, tileCount - 1 do
    local byte = (tile % 15) + 1
    tiles[#tiles + 1] = string.rep(string.char(byte + byte * 16), 32)
  end
  local tileBytes = table.concat(tiles)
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

local function screenMember(width, height, seed, maxBank)
  local entries = {}
  for index = 0, (width / 8) * (height / 8) - 1 do
    local tile = (index * 3 + seed) % 24
    local palette = (index + seed) % (maxBank + 1)
    local flips = index % 11 == 0 and 0x0400 or 0
    if index % 13 == 0 then
      flips = flips + 0x0800
    end
    entries[#entries + 1] = u16(tile + flips + palette * 4096)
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

-- Minimal LZ10 literal-only encoder: header plus one flag byte per
-- eight literal bytes. Synthetic members only (mirrors the oracle
-- test encoder).
local function lz10encode(plain)
  local out = {
    string.char(0x10, #plain % 256, math.floor(#plain / 256) % 256, math.floor(#plain / 65536) % 256),
  }
  local index = 1
  while index <= #plain do
    out[#out + 1] = string.char(0)
    out[#out + 1] = plain:sub(index, index + 7)
    index = index + 8
  end
  return table.concat(out)
end

local COMPRESSED = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [7] = true, [8] = true, [9] = true, [11] = true, [12] = true }

local function obj(x, y, tile, pal)
  return { x = x, y = y, tile = tile, pal = pal, size = 1 }
end

local function graphicsArchive()
  local members = blankMembers(17)
  members[0 + 1] = screenMember(256, 192, 1, 2)
  members[1 + 1] = charMember(48)
  members[2 + 1] = screenMember(512, 256, 2, 13)
  members[3 + 1] = charMember(48)
  members[4 + 1] = screenMember(256, 192, 3, 13)
  members[5 + 1] = charMember(48)
  members[6 + 1] = paletteMember(224, 1)
  members[7 + 1] = G2dBankFixture.cellBank({
    { obj(0, 0, 0, 0), obj(8, 8, 1, 1) },
    {},
    { obj(2, 3, 2, 0) },
  })
  local anims = {}
  for sequenceId = 0, 27 do
    if sequenceId == 0 then
      anims[#anims + 1] = {
        frames = {
          { cell = 0, duration = 4 },
          { cell = 1, duration = 2 },
          { cell = 2, duration = 3 },
        },
        playMode = 2,
      }
    else
      anims[#anims + 1] = {
        frames = { { cell = sequenceId % 3, duration = 3 } },
        playMode = sequenceId % 4 == 0 and 2 or 1,
      }
    end
  end
  members[8 + 1] = G2dBankFixture.animBank(anims)
  members[9 + 1] = charMember(16)
  members[10 + 1] = paletteMember(32, 4)
  members[11 + 1] = screenMember(256, 192, 5, 2)
  members[12 + 1] = charMember(24)
  members[13 + 1] = paletteMember(48, 2)
  members[14 + 1] = screenMember(88, 96, 6, 13)
  members[15 + 1] = screenMember(256, 256, 7, 13)
  members[16 + 1] = paletteMember(256, 3)
  for memberId = 0, 16 do
    if COMPRESSED[memberId] then
      members[memberId + 1] = lz10encode(members[memberId + 1])
    end
  end
  return narc(members)
end

local function defaultMessages(count)
  local messages = {}
  for _ = 1, count do
    messages[#messages + 1] = { 0x012B, 0xFFFF }
  end
  return messages
end

local function templateMessages()
  local messages = {}
  for number = 0, 19 do
    local units = { 0x012B }
    for slot = 0, (number % 3) - 1 do
      units[#units + 1] = 0xFFFE
      units[#units + 1] = 0x0100
      units[#units + 1] = 1
      units[#units + 1] = slot
    end
    units[#units + 1] = 0xFFFF
    messages[#messages + 1] = units
  end
  return messages
end

local function messagesArchive()
  local members = blankMembers(752)
  local function put(bankId, messages)
    members[bankId + 1] = FieldMessageBank.encodeForTests(messages, 0x1000 + bankId)
  end
  for _, entry in ipairs(EasyChatSources.wordBanks) do
    local messages = defaultMessages(entry.wordCount)
    if entry.messageBank == 285 then
      messages[1] = { 0x012B, 0xFFFE, 0x0100, 1, 2, 0xE000, 0xFFFE, 0x0205, 0, 0x012B, 0xFFFF }
    elseif entry.messageBank == 286 then
      messages[1] = { 0xE100, 0x012F, 0xFFFF }
    end
    put(entry.messageBank, messages)
  end
  for _, bankId in ipairs(EasyChatSources.logicalTemplateBanks) do
    put(bankId, templateMessages())
  end
  put(282, defaultMessages(13))
  put(283, defaultMessages(13))
  put(284, defaultMessages(3))
  -- Mon catalog banks sharing the archive (237 already carries the
  -- word-bank encoding above at the mon count).
  put(720, defaultMessages(124))
  put(722, defaultMessages(124))
  put(749, defaultMessages(468))
  put(750, defaultMessages(468))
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

function EasyChatSourceFixture.build()
  local MonJobFixture = require("romdump.tests.mon_job_reuse_test")
  local tree = MonJobFixture.tests.syntheticCatalogTree()
  putFile(tree, "a/0/2/7", messagesArchive())
  putFile(tree, EasyChatSources.graphics.path, graphicsArchive())
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

return EasyChatSourceFixture
