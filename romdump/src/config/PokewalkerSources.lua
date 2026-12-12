-- Curated walker source selection for the supported cartridges. Every fact
-- below was established against the SoulSilver cartridge itself: overlay
-- 112 discovery named its file, load address, and decompressed size, the
-- course table and route-image pointer table were located in the loaded
-- overlay image, and the walker icon/picture archives were resolved by
-- their NitroFS paths with every member decompressed and measured.
-- Authoritative behavior references are the pinned decomp files
-- src/application/pokewalker/pokewalker_upload.c (stroll data assembly,
-- icon/picture payload sizes, course name message base),
-- src/application/pokewalker/pokewalker_ui.c (picture geometry, icon
-- file numbering, route image use), and
-- src/application/pokewalker/pokewalker_link.c (course description
-- message base). Both supported version ids resolve to the one shared
-- entry below; those mappings are the SoulSilver-established set. Walker
-- icon members index the retail icon NAIX minus seven, per the decomp
-- PokewalkerApp_GetSpeciesIconFile/GetBoxMonIconFile selections. No
-- HeartGold cartridge witness has yet confirmed the identical physical
-- layout: HeartGold currently resolves to this SoulSilver-established
-- entry, and the compiler's member-count/payload-size assertions are
-- the loud failure if its layout diverges. Do not read the shared entry
-- as proof that both layouts match.

-- The entry shape is annotated as PokewalkerSourceEntry in the compiler
-- that consumes it (romdump/src/build/PokewalkerAssets.lua); this config
-- directory is outside the LuaLS workspace, so the class lives there.
---@type PokewalkerSourceEntry
local SHARED = {
  overlayCpu = "arm9",
  overlayId = 112,
  courseTableAddress = 0x021F4138,
  courseRecordStride = 192,
  courseRecordCount = 27,
  ordinaryCourseCount = 20,
  routeImageTableAddress = 0x021FF52C,
  routeImageCount = 8,
  routeImageBytes = 0xC0,
  routeImageWidth = 32,
  routeImageHeight = 24,
  walkerIconSymbol = "NARC_a_2_4_8",
  walkerIconMemberCount = 540,
  walkerIconWidth = 32,
  walkerIconHeight = 24,
  walkerIconFrames = 2,
  walkerIconFrameBytes = 0xC0,
  walkerIconPayloadBytes = 0x180,
  pictureSymbol = "NARC_a_2_5_6",
  pictureMemberCount = 664,
  pictureWidth = 64,
  pictureHeight = 48,
  pictureFrames = 2,
  pictureFrameBytes = 0x300,
  picturePayloadBytes = 0x600,
  uiSymbol = "NARC_a_2_4_7",
  uiMemberCount = 24,
  messageArchiveAlias = "messages",
  messageBank = 274,
  courseNameMessageBase = 91,
  courseDescriptionMessageBase = 119,
  walkerIconFrameTicks = 8,
}

---@type table<string, PokewalkerSourceEntry>
local ENTRIES = {
  heartgold = SHARED,
  soulsilver = SHARED,
}

local PokewalkerSources = {}

---@param versionId string
---@return PokewalkerSourceEntry? shared source entry for the version
---@return string? reason the version has no source entry
function PokewalkerSources.forVersion(versionId)
  local entry = ENTRIES[versionId]
  if entry == nil then
    return nil, "no walker source entry exists for version " .. tostring(versionId)
  end
  return entry, nil
end

PokewalkerSources.ENTRIES = ENTRIES

return PokewalkerSources
