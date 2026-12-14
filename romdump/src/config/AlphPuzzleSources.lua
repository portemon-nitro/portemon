-- Producer-side Ruins of Alph picture-puzzle selectors. Source
-- authority: the overlay-110 puzzle task (src/alph_puzzle.c) loads
-- its graphics from NARC_application_annon_puzzle_gra (a/1/7/2):
-- the OBJ palette and the four per-puzzle tile character sets, the
-- cursor cell/animation set, the tile cell/animation set, the BG
-- palette and character set, and the main/hover/sub screens. Its
-- sprite resources resolve through the resdat lists (char bin 10,
-- palette bin 11, cell bin 9, animation bin 8, header bin 74) --
-- list ids, never graphics members. Messages come from bank 2
-- (font 4 for Quit and hints, font 1 for the confirmation), and the
-- clear pulse blends MAIN_OBJ palette offset 0x2B, count 5, toward
-- white. Member ids are the archive's zero-based members; physical
-- NARC ids never enter the compiler inputs.

local AlphPuzzleSources = {}

AlphPuzzleSources.provenance = {
  repo = "retail ROM",
}

AlphPuzzleSources.archive = {
  alias = "NARC_application_annon_puzzle_gra",
  symbol = "NARC_application_annon_puzzle_gra",
  path = "a/1/7/2",
  members = {
    objPalette = 0,
    cursorChar = 1,
    cursorCells = 2,
    cursorAnim = 3,
    firstTileChar = 4,
    tileCells = 8,
    tileAnim = 9,
    bgPalette = 10,
    bgChar = 11,
    mainScreen = 12,
    hoverScreen = 13,
    subScreen = 14,
    subOverlayScreen = 15,
  },
}

AlphPuzzleSources.messages = {
  archive = { alias = "messages", symbol = "NARC_msgdata_msg" },
  bank = 2,
  messageIds = { 0, 1, 2, 3, 4, 5 },
}

-- The hint and Quit windows print in BG palette bank 3 of the
-- puzzle BG palette (the main BG bank 4 is overwritten by the font
-- palette for the confirmation window): sixteen entries whose
-- semantic pairs the recipe projects into manifest text colors.
AlphPuzzleSources.windowTextPalette = {
  bank = 3,
  count = 16,
}

-- The confirmation window prints in the font palette the retail
-- task loads into main BG bank 4 (entry offset 64):
-- NARC_graphic_font member 8, the LoadFontPal1 palette, sixteen
-- entries whose (1,2,15) triple the recipe projects. The generic
-- field font palette (member 7) never supplies it.
AlphPuzzleSources.fontPalette = {
  archive = { alias = "font", symbol = "NARC_graphic_font" },
  memberId = 8,
  count = 16,
}

-- The source sound cues the puzzle voices, by semantic role.
AlphPuzzleSources.audio = {
  select = "SEQ_SE_GS_SEKIBAN_SENTAKU",
  rotate = "SEQ_SE_GS_SEKIBAN_KAITEN",
  reject = "SEQ_SE_DP_BOX01",
  solved = "SEQ_SE_GS_PUZZLETOKU",
  quit = "SEQ_SE_DP_SELECT",
}

-- The clear-pulse palette subset: MAIN_OBJ entries at offset 0x2B
-- (bank 2, entries 11..15), blended toward white over sixteen
-- rising ticks and seventeen falling ticks in the retail task.
AlphPuzzleSources.clearPulse = {
  offset = 0x2B,
  count = 5,
  bank = 2,
  firstIndex = 11,
  rampUpTicks = 16,
  rampDownTicks = 17,
}

return AlphPuzzleSources
