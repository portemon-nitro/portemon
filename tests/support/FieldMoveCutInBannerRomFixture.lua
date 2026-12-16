-- Synthetic HGSS and SoulSilver source archives for cut-in banner acceptance.
local Fixture = {}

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

local function container(magic, blocks)
  local body = table.concat(blocks)
  return magic .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #body) .. u16(0x10) .. u16(#blocks) .. body
end

local function character(value)
  local tiles = string.rep(string.char(value * 17), 32)
  local payload = u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0)
    .. u32(#tiles) .. u32(0x18) .. tiles
  return container("RGCN", { block("CHAR", payload) })
end

local function palette()
  local colors = u16(0) .. u16(31) .. u16(31 * 1024) .. string.rep(u16(0), 13)
  local payload = u32(3) .. u32(0) .. u32(#colors) .. u32(8) .. string.rep("\0", 8) .. colors
  local chunk = "TTLP" .. u32(8 + #payload) .. payload
  return "RLCN" .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #chunk)
    .. u16(0x10) .. u16(1) .. chunk
end

local function screen()
  local entries = string.rep(u16(0), 32 * 32)
  local payload = u16(256) .. u16(256) .. u32(0) .. u32(#entries) .. entries
  return container("RCSN", { block("SCRN", payload) })
end

local function archive(versionId, sources)
  local SourceConfig = require("romdump.src.config.FieldMoveCutInBannerSources")
  local banner = SourceConfig.bannerMembers(versionId)
  local members = {}
  for memberId = 0, 16 do
    members[memberId + 1] = character(1)
  end
  members[banner.char + 1] = character(versionId == "heartgold" and 1 or 2)
  members[banner.screen + 1] = screen()
  members[banner.palette + 1] = palette()
  members[6 + 1] = palette()
  members[14 + 1] = character(1)
  members[15 + 1] = require("tests.support.G2dBankFixture").cellBank({ {
    { x = 0, y = 0, tile = 0, pal = 0 },
  } })
  members[16 + 1] = require("tests.support.G2dBankFixture").animBank({ 0, 0 })
  local narc = require("tests.support.NarcBuilder").build(members)
  return narc:sub(1, 4) .. string.char(0xFF, 0xFE) .. narc:sub(7)
end

Fixture.archive = archive

local function addPath(tree, path, content)
  local parts = {}
  for part in path:gmatch("[^/]+") do
    parts[#parts + 1] = part
  end
  local parent = tree
  for index = 1, #parts - 1 do
    local name = parts[index]
    local child
    for _, candidate in ipairs(parent.dirs) do
      if candidate.name == name then child = candidate break end
    end
    if child == nil then
      child = { name = name, files = {}, dirs = {} }
      parent.dirs[#parent.dirs + 1] = child
    end
    parent = child
  end
  parent.files[#parent.files + 1] = { name = parts[#parts], content = content }
end

---@param versionId "heartgold"|"soulsilver"
---@return string romBytes
---@return { gameCode: string, romSize: integer }
function Fixture.build(versionId)
  local GameVersion = require("romdump.src.source.GameVersion")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local version = assert(GameVersion.VERSIONS[versionId])
  local archivePath = HgssArchives.resolve("cut_in_banner", versionId).path
  local tree = { files = {}, dirs = {} }
  addPath(tree, archivePath, archive(versionId))
  return require("tests.support.NdsBuilder").build({
    gameCode = version.gameCode,
    title = version.displayName,
    makerCode = "00",
    tree = tree,
  })
end

return Fixture
