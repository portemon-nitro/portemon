-- Curated source selectors for the Voltorb Flip presentation: the
-- application archive member roles, the card/memo/digit tile bases, the
-- message bank and its compiled id range, the text ink indices, the
-- cursor palette overrides, and the audio cue/scene closure. Retail
-- authority: the Voltorb Flip overlay (voltorb_flip.c SetTile and its
-- digit printers, voltorb_flip_input.c cursor palette selection) over
-- the archive NitroSystem files. Runtime records never carry archive
-- member ids; every value here is a producer-side source fact.

local VoltorbFlipSources = {}

VoltorbFlipSources.provenance = {
  repo = "retail ROM",
}

VoltorbFlipSources.versions = { heartgold = true, soulsilver = true }

-- The application archive (NARC_application_voltorb_flip, a/2/6/4) is
-- byte-identical across both editions. Member 5 is loaded by no traced
-- overlay path and is never compiled.
VoltorbFlipSources.archive = {
  alias = "NARC_application_voltorb_flip",
  symbol = "NARC_application_voltorb_flip",
  members = {
    mainPalette = 0,
    subPalette = 1,
    mainChar = 2,
    subChar = 3,
    boardScreen = 4,
    coinsScreen = 6,
    hintScreen = 7,
    howToPlayScreen = 8,
    memoTutorialScreen = 9,
    mainObjPalette = 10,
    mainObjChar = 11,
    mainCells = 12,
    mainAnimation = 13,
    subObjPalette = 14,
    subObjChar = 15,
    subCells = 16,
    subAnimation = 17,
  },
  -- Source screens are 256x256 maps; the visible native portion is the
  -- top 256x192.
  visibleHeight = 192,
  -- The cell banks select numeric OBJ mapping zero (1D32K object
  -- mapping in the overlay's OAM transfer parameters).
  cellMapping = 0,
}

-- Main-engine sprite sequences 0..24 plus the SUB bank's single
-- sequence. The board cursor sprites (sequences 4, 7, 18, 23, 24) are
-- drawn under palette overrides 2 (memo closed) and 4 (memo open)
-- instead of the sprite default bank.
VoltorbFlipSources.animations = {
  mainFirstSequenceId = 0,
  mainLastSequenceId = 24,
  subSequenceId = 0,
  cursorSequences = { 4, 7, 18, 23, 24 },
  cursorPaletteBanks = { 2, 4 },
}

-- Card fragments are 3x3 SetTile blocks: tile base + row*32 + col over
-- the MAIN BG0 char/palette. Shared fragments: face-down back (23),
-- edge (26), and the 45-degree back angle (119). Faces are keyed by the
-- model face numbering (0 Voltorb, 1/2/3 the one/two/three), translated
-- from the source card kinds' angle/front tile pairs.
VoltorbFlipSources.cards = {
  shared = { back = 23, edge = 26, backAngle = 119 },
  faces = {
    [0] = { angle = 0x6B, front = 0x0B },
    [1] = { angle = 0x74, front = 0x14 },
    [2] = { angle = 0x71, front = 0x11 },
    [3] = { angle = 0x6E, front = 0x0E },
  },
}

-- Memo marks are single MAIN BG tiles; the hint points digits are the
-- single tiles 1..10; the voltorb-count digits pair tiles 203+n (top)
-- and 235+n (bottom). Wallet coin digits are 16x32 SUB BG blocks whose
-- eight tiles walk the source digit base pairs in row-major order.
VoltorbFlipSources.tiles = {
  memo = { voltorb = 0x21, one = 0x22, two = 0x23, three = 0x24 },
  pointsDigitFirstTile = 1,
  voltorbDigitTopTile = 203,
  voltorbDigitBottomTile = 235,
  coinDigitBases = { 0xA0, 0xA1, 0xC0, 0xC1, 0xE0, 0xE1, 0x100, 0x101 },
}

-- Bank 39 of the message archive carries the flip text; ids 0..43
-- compile as token programs. Ids 28, 35, 36, 38, and 39 are referenced
-- by no traced overlay path: compiling the whole bank is deliberate
-- over-inclusion for a fixed retail bank, never a license to invent
-- uses for them.
VoltorbFlipSources.messages = {
  archive = { alias = "messages", symbol = "NARC_msgdata_msg" },
  bank = 39,
  firstId = 0,
  lastId = 43,
}

-- Text ink roles follow VoltorbFlip_LoadBgGfx: the main framed and
-- small windows ride palette slot 12 (LoadFontPal1, graphic_font
-- member 8); their windows fill with pixel 15 and the parameterized
-- printer's font entry is foreground 1, background 15, shadow 2, so
-- the framed background role is palette index 15. The sub-screen labels ride
-- slot 12 (LoadFontPal0, member 7), its title windows at
-- MAKE_TEXT_COLOR(15, 1, 0); and the memo/quit button labels plus the
-- tutorial button windows ride palette 13/14 (graphic_font member 9)
-- at (1, 2, 0). The touchscreen list rows ride the shared list-menu
-- palette (sbox_gra member 0) at palette offset 11: normal rows at
-- MAKE_TEXT_COLOR(1, 2, 3) filled with pixel 3, the selected row at
-- (4, 5, 6) filled with pixel 6 (touchscreen_list_menu.c). Entries
-- name { foreground, shadow, background } slots in the role's font
-- palette member.
VoltorbFlipSources.textInk = {
  main = { archive = "NARC_graphic_font", member = 8, foreground = 1, shadow = 2, background = 15 },
  subLabel = { archive = "NARC_graphic_font", member = 7, foreground = 1, shadow = 2, background = 0 },
  title = { archive = "NARC_graphic_font", member = 7, foreground = 15, shadow = 1, background = 0 },
  boardLabel = { archive = "NARC_graphic_font", member = 9, foreground = 1, shadow = 2, background = 0 },
  listNormal = { archive = "sbox_gra", member = 0, foreground = 1, shadow = 2, background = 3 },
  listSelected = { archive = "sbox_gra", member = 0, foreground = 4, shadow = 5, background = 6 },
}

-- The shared touchscreen list-menu frame tiles (TouchscreenListMenu_
-- DrawButtons over sbox_gra): the retail template's character offset
-- 31 is a destination VRAM tile base -- the loader loads the whole
-- source character data at that destination -- so the frame roles
-- are source tiles 0..26 relative to it: groups of three consecutive
-- tiles per frame role (top, side, separator, bottom) plus their
-- highlighted variants twelve tiles later and the below-selection
-- separator eighteen later. The runtime never sees the destination
-- base.
VoltorbFlipSources.listMenu = {
  archive = "sbox_gra",
  paletteMember = 0,
  charMember = 1,
  firstTile = 0,
  lastTile = 26,
}

-- Every sound cue the overlay plays, by complete source sequence
-- symbol, plus the two check-only identities the overlay merely
-- polls for playback (SLOT02, PANERU_MEKURUMAE) and the YesNoPrompt
-- decision cue (BUTTON9) its confirmations play. Scenes 64 and 70
-- are sound-only secondary scenes (they load the slot/coin effect
-- banks and play no music), so they carry no sequence of their own
-- here; the named effect sequences below are the audible closure.
VoltorbFlipSources.audio = {
  sequences = {
    "SEQ_SE_GS_SLOT01",
    "SEQ_SE_GS_SLOT02",
    "SEQ_SE_GS_SLOT03",
    "SEQ_SE_DP_BOX03",
    "SEQ_SE_DP_SELECT",
    "SEQ_SE_DP_DECIDE",
    "SEQ_ME_CARDGAME1",
    "SEQ_SE_GS_PANERU_MEKURUMAE",
    "SEQ_SE_GS_PANERU_MEKURU",
    "SEQ_SE_GS_COIN_HAZURE",
    "SEQ_ME_CARDGAME2",
    "SEQ_ME_MUSHITORI3",
    "SEQ_SE_GS_COIN_PAYOUT_ONE",
    "SEQ_SE_GS_COIN_PAYOUT_LAST",
    "SEQ_SE_GS_OKOZUKAI",
    "SEQ_SE_DP_BUTTON3",
    "SEQ_SE_DP_CARD2",
    "SEQ_SE_DP_BOX01",
    "SEQ_SE_DP_BUTTON9",
  },
}

return VoltorbFlipSources
