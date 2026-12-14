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
-- message base). Walker icon members index the retail icon NAIX minus
-- seven, per the decomp PokewalkerApp_GetSpeciesIconFile/
-- GetBoxMonIconFile selections.
--
-- Both supported version ids resolve to the one shared entry below.
-- Every fixed raster, mask, course, route-image, score-table, and
-- walker-font span named here was compared byte-for-byte between the
-- SoulSilver cartridge and a prepared HeartGold dump of the same
-- overlay shape: the decompressed HeartGold overlay differs from the
-- SoulSilver overlay only in four code bytes, and every walker data
-- span below (including the graphic-font member the walker font reads)
-- is byte-identical between the two. That is the evidence for sharing
-- one physical entry. A fresh HeartGold cartridge witness is still
-- outstanding: no HeartGold cartridge file has been run through this
-- mapping yet, and the compiler's member-count/payload-size and
-- checksum assertions remain the loud failure if a cartridge layout
-- ever diverges. Do not extend the shared entry to a new version on
-- dump evidence alone.

-- The entry shape is annotated as PokewalkerSourceEntry in the compiler
-- that consumes it (romdump/src/build/PokewalkerAssets.lua); this config
-- directory is outside the LuaLS workspace, so the class lives there.
-- Fixed LCD raster sources, keyed by their semantic role. Addresses are
-- loaded overlay addresses copied by the decomp upload assembler
-- (PokewalkerApp_BuildUploadImage): the numeric ov112_ addresses are
-- the copy sites themselves and each named digit/cursor/ball symbol was
-- calibrated against the contiguous labelled anchors in the overlay
-- data. Digits are not contiguous in the source image. Each message
-- role is one 96x16 copy in upload order. Width/height are the raster
-- geometry the upload copy carries (span is width*height/4 bytes),
-- except the confirmation prompt, whose 0x180-byte copy publishes only
-- its first 0x140 bytes as an 80x16 raster.
local MESSAGE_ADDRESSES = {
  0x021FCF98, 0x021F8198, 0x021F8318, 0x021F8498, 0x021FC998, 0x021F8618, 0x021F8798, 0x021F8918,
  0x021FC398, 0x021F8A98, 0x021F8C18, 0x021F8D98, 0x021F8F18, 0x021F9098, 0x021F9218, 0x021F9398,
  0x021FB798, 0x021F9518, 0x021F9698, 0x021F9818, 0x021FB198, 0x021F9998, 0x021F9B18, 0x021F9C98,
  0x021FAB98, 0x021F9E18, 0x021F9F98, 0x021FA118, 0x021FA298, 0x021FA418, 0x021FA598, 0x021FA718,
  0x021FA898, 0x021FAA18, 0x021FAD18, 0x021FAE98, 0x021FB018, 0x021FB318, 0x021FB498, 0x021FB618,
  0x021FB918, 0x021FBA98, 0x021FBC18, 0x021FBD98, 0x021FBF18, 0x021FC098, 0x021FC218, 0x021FC518,
  0x021FC698, 0x021FC818, 0x021FCB18, 0x021FCC98, 0x021FCE18, 0x021FD118, 0x021FD298, 0x021FD418,
  0x021FD598, 0x021FD718, 0x021FD898, 0x021FDA18, 0x021FDB98, 0x021FDD18, 0x021FDE98, 0x021FE018,
  0x021F7B98, 0x021F7D18, 0x021F7E98, 0x021F8018,
}

local DIGIT_ADDRESSES = {
  0x021F5758, 0x021F5858, 0x021F5778, 0x021F5918, 0x021F5838,
  0x021F5978, 0x021F5798, 0x021F5878, 0x021F57B8, 0x021F58B8,
}

local CURSOR_ADDRESSES = {
  up = { 0x021F56C8, 0x021F5718, 0x021F55F8 },
  down = { 0x021F5698, 0x021F5598, 0x021F55E8 },
  left = { 0x021F55D8, 0x021F5688, 0x021F55C8 },
  right = { 0x021F56B8, 0x021F5588, 0x021F55A8 },
}

local function buildLcdRasters()
  local rasters = {}
  local function add(key, address, width, height)
    rasters[#rasters + 1] = { key = key, address = address, width = width, height = height }
  end
  for digit = 0, 9 do
    add("digit." .. digit, DIGIT_ADDRESSES[digit + 1], 8, 16)
  end
  add("watts", 0x021F5998, 16, 16)
  add("ball", 0x021F56F8, 8, 8)
  add("treasure", 0x021F5648, 8, 8)
  for _, direction in ipairs({ "up", "down", "left", "right" }) do
    for variant = 0, 2 do
      add("cursor." .. direction .. "." .. variant, CURSOR_ADDRESSES[direction][variant + 1], 8, 8)
    end
  end
  add("returnArrow", 0x021F58F8, 8, 16)
  add("next", 0x021F5668, 8, 8)
  add("battery", 0x021F56A8, 8, 8)
  add("menu.radar.label", 0x021F7418, 80, 16)
  add("menu.dowsing.label", 0x021F7558, 80, 16)
  add("menu.radar.icon", 0x021F5B98, 16, 16)
  add("menu.dowsing.icon", 0x021F5CD8, 16, 16)
  add("grass", 0x021F5C58, 16, 16)
  add("litGrass", 0x021F59D8, 16, 16)
  add("attemptsLabel", 0x021F6178, 32, 16)
  add("attemptsSuffix", 0x021F5E18, 24, 16)
  add("radarGrass", 0x021F6DD8, 32, 24)
  add("bubble.0", 0x021F5A58, 16, 16)
  add("bubble.1", 0x021F5A98, 16, 16)
  add("bubble.2", 0x021F5B18, 16, 16)
  add("revealMarker", 0x021F5B58, 16, 16)
  add("hitEffect", 0x021F62F8, 16, 32)
  add("criticalHitEffect", 0x021F6378, 16, 32)
  add("cloud", 0x021F6718, 32, 24)
  add("hpSegment", 0x021F5738, 8, 8)
  add("star", 0x021F5708, 8, 8)
  add("battleMenu", 0x021FE198, 96, 32)
  for index, address in ipairs(MESSAGE_ADDRESSES) do
    add("message." .. (index - 1), address, 96, 16)
  end
  add("confirmationPrompt", 0x021F72D8, 80, 16)
  return rasters
end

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
  lcdRasters = buildLcdRasters(),
  -- Mask sources are eight per-column bytes, LSB top, not rasters. The
  -- next-arrow mask is copied from the overlay; the ball mask is the
  -- eight-byte gap the upload assembler never writes (the destination
  -- ball and event-ball copies end at that gap and the treasure copy
  -- resumes after it, and the application struct the upload image lives
  -- in is zero-initialised before the upload is built), so it publishes
  -- as eight zero column bytes with no source bytes to read.
  lcdMasks = {
    { key = "ballMask", zeroColumns = true },
    { key = "nextMask", address = 0x021F5638 },
  },
  -- The walker prints dynamic text with font id 5, which the decomp font
  -- loader resolves to member 10 of the graphic-font archive; the field
  -- dialogue fonts are other members of the same archive.
  walkerFontSymbol = "font",
  walkerFontMemberId = 10,
  -- Note score bodies are reached through a 16-entry u32 pointer table
  -- with a parallel 16-byte size table in the same overlay.
  scorePointerTableAddress = 0x021FF244,
  scoreSizeTableAddress = 0x021FF2CC,
  scoreCount = 16,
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
