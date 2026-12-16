-- Source-only member selection for the generated HGSS field-move cut-in
-- banner class. The banner is the BG3 backdrop inside the cut-in window,
-- loaded once per cut-in by FieldMoveCutIn_InitBannerGraphics and freed by
-- FieldMoveCutIn_FreeBannerGraphics (field_move_cut_in.c): the HEARTGOLD
-- branch loads NCGR member 0, NSCR member 1, NCLR member 2, while the other
-- edition loads 3, 4, and 5 from the same choose_starter_sub_res archive.
-- CutInBanner_LoadPalette unpacks the NCLR member and places its first
-- sixteen colors at hardware BG palette slot 12; CutInBanner_LoadChar loads
-- the NCGR tiles at character base 0; CutInBanner_LoadScreen loads the NSCR
-- tilemap and then rewrites the whole 32x32 tilemap to palette slot 12
-- (BgTilemapRectChangePalette over 0, 0, 32, 32). Effect palettes, trainer
-- Effect palettes, trainer and mon sprites, clouds, fly extras, and landing
-- art share the archive but are not selected here. This class stages the
-- banner and its scrolling sprite layer. Every
-- archive alias and member number lives here and in the compiler
-- dependencies; the generated manifest never carries them. Member numbers
-- are zero-based per the repository convention.

local FieldMoveCutInBannerSources = {}

FieldMoveCutInBannerSources.provenance = {
  repo = "retail ROM",
}

-- Curated archive alias; the compiler opens it through the source reader.
FieldMoveCutInBannerSources.ARCHIVE_ALIAS = "cut_in_banner"

-- The hardware BG palette slot the retail loader places the banner colors
-- at (LoadPalette's 12 * 0x20 destination and the tilemap rewrite target).
-- The generated G4IM raster bakes these sixteen colors, and the manifest records
-- the slot as the semantic presentation fact the composition was built
-- against.
FieldMoveCutInBannerSources.PALETTE_SLOT = 12

-- The 32x32-tile BG3 tilemap the retail rewrite covers, in pixels.
FieldMoveCutInBannerSources.BANNER_WIDTH = 256
FieldMoveCutInBannerSources.BANNER_HEIGHT = 256

-- Edition -> zero-based banner members (char, screen, palette) from the
-- InitBannerGraphics edition branches. The archive is shared; only the
-- member selection differs per edition.
FieldMoveCutInBannerSources.BANNERS = {
  heartgold = { char = 0, screen = 1, palette = 2 },
  soulsilver = { char = 3, screen = 4, palette = 5 },
}

FieldMoveCutInBannerSources.SCROLL_SPRITES = {
  { x = 15, y = 63, speed = 16, priority = 0x85, animation = 0 },
  { x = 76, y = 67, speed = 16, priority = 0x85, animation = 0 },
  { x = 128, y = 61, speed = 24, priority = 0x80, animation = 1 },
  { x = 240, y = 69, speed = 16, priority = 0x85, animation = 0 },
  { x = 40, y = 78, speed = 24, priority = 0x80, animation = 1 },
  { x = 72, y = 91, speed = 16, priority = 0x85, animation = 0 },
  { x = 208, y = 86, speed = 24, priority = 0x80, animation = 1 },
  { x = 56, y = 109, speed = 16, priority = 0x85, animation = 0 },
  { x = 95, y = 109, speed = 24, priority = 0x80, animation = 1 },
  { x = 159, y = 100, speed = 16, priority = 0x85, animation = 0 },
  { x = 24, y = 126, speed = 24, priority = 0x80, animation = 1 },
  { x = 140, y = 125, speed = 24, priority = 0x80, animation = 1 },
  { x = 221, y = 124, speed = 24, priority = 0x80, animation = 1 },
}

-- Rows are gCutInScrollSpriteTemplates in field_move_cut_in.c. Coordinates
-- are screen pixels; speed is the per-vblank horizontal delta. Priority and
-- animation are the NSprite priority and animation-sequence selectors.

FieldMoveCutInBannerSources.SCROLL_SPRITE_MEMBERS = { char = 14, cell = 15, animation = 16, palette = 6 }
FieldMoveCutInBannerSources.SCROLL_SPRITE_HASH_ORDER = { "char", "cell", "animation", "palette" }

-- The zero-based banner members for one edition. Only the two shipped
-- editions resolve; anything else is a source-selection defect, never a
-- silent fallback to one edition's artwork.
---@param versionId string
---@return { char: integer, screen: integer, palette: integer }
function FieldMoveCutInBannerSources.bannerMembers(versionId)
  local selection = FieldMoveCutInBannerSources.BANNERS[versionId]
  assert(type(selection) == "table", "the cut-in banner has no source selection for version " .. tostring(versionId))
  return { char = selection.char, screen = selection.screen, palette = selection.palette }
end

return FieldMoveCutInBannerSources
