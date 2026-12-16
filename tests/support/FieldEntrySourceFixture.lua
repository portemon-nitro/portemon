-- Small source-shaped G2D archives for field-entry producer acceptance.

local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")
local FieldEntrySources = require("romdump.src.config.FieldEntrySources")
local HgssArchives = require("romdump.src.config.HgssArchives")

local FieldEntrySourceFixture = {}

local function u16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function u32(value)
  return string.char(value % 256, math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256, math.floor(value / 16777216) % 256)
end

local function container(magic, blockMagic, payload)
  local block = blockMagic:reverse() .. u32(8 + #payload) .. payload
  return magic .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #block) .. u16(0x10) .. u16(1) .. block
end

local function charMember(tileCount, pixelIndex)
  local tileBytes = string.rep(string.char(pixelIndex + pixelIndex * 16), tileCount * 32)
  local payload = u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0)
    .. u32(#tileBytes) .. u32(0x18) .. tileBytes
  return container("RGCN", "CHAR", payload)
end

local function paletteMember()
  local colors = {}
  for color = 0, 15 do
    colors[#colors + 1] = u16((color * 131) % 0x8000)
  end
  local paletteBytes = table.concat(colors)
  local ttlp = "TTLP" .. u32(0x18 + #paletteBytes) .. u32(3) .. u32(0)
    .. u32(#paletteBytes) .. u32(0x10) .. paletteBytes
  return "RLCN" .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #ttlp)
    .. u16(0x10) .. u16(1) .. ttlp
end

local function screenMember()
  local width, height = 256, 192
  local entries = string.rep(u16(0), width / 8 * (height / 8))
  local payload = u16(width) .. u16(height) .. u32(0) .. u32(#entries) .. entries
  return container("RCSN", "SCRN", payload)
end

local function narc(members)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function addPath(tree, path, content)
  local node = tree
  local parts = {}
  for part in path:gmatch("[^/]+") do parts[#parts + 1] = part end
  for index = 1, #parts - 1 do
    local child
    for _, candidate in ipairs(node.dirs) do
      if candidate.name == parts[index] then child = candidate; break end
    end
    if not child then
      child = { name = parts[index], files = {}, dirs = {} }
      node.dirs[#node.dirs + 1] = child
    end
    node = child
  end
  node.files[#node.files + 1] = { name = parts[#parts], content = content }
end

function FieldEntrySourceFixture.build()
  local bannerMembers = {}
  for memberId = 0, FieldEntrySources.BANNER_STYLE_COUNT * 2 - 1 do
    bannerMembers[memberId + 1] = memberId % 2 == 0 and charMember(69, 1) or paletteMember()
  end
  local previewMembers = {}
  local bases = FieldEntrySources.uniqueBases()
  for memberId = 0, bases[#bases] + 2 do
    local slot = memberId % 3
    previewMembers[memberId + 1] = slot == 0 and paletteMember()
      or slot == 1 and charMember(1, 1)
      or screenMember()
  end

  local areaWindowsArchive = narc(bannerMembers)
  local previewsArchive = narc(previewMembers)
  local areaPath = HgssArchives.resolve(FieldEntrySources.AREA_WINDOWS_ALIAS, "heartgold").path
  local previewPath = HgssArchives.resolve(FieldEntrySources.PREVIEWS_ALIAS, "heartgold").path
  local tree = { files = {}, dirs = {} }
  addPath(tree, areaPath, areaWindowsArchive)
  addPath(tree, previewPath, previewsArchive)
  local romBytes, metadata = NdsBuilder.build({
    gameCode = "IPKE", title = "SYNTHETIC FIELD ENTRY", makerCode = "01", tree = tree,
  })
  return {
    areaWindowsArchive = areaWindowsArchive,
    previewsArchive = previewsArchive,
    areaPath = areaPath,
    previewPath = previewPath,
    romBytes = romBytes,
    metadata = metadata,
  }
end

return FieldEntrySourceFixture
