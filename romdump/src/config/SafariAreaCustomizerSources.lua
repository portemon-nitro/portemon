-- Producer-side Safari area customizer resource selectors. Source
-- authority: the retail overlay-108 application
-- (SafariAreaCustomizer_LoadBgGraphics and its sprite resources) over
-- archive a/1/6/6 (NARC_a_1_6_6) plus message bank 429. Member ids are
-- the archive's zero-based members; physical NARC ids never enter the
-- compiler inputs.

local SafariAreaCustomizerSources = {}

SafariAreaCustomizerSources.provenance = {
  repo = "retail ROM",
}

SafariAreaCustomizerSources.archive = {
  alias = "NARC_a_1_6_6",
  symbol = "NARC_a_1_6_6",
  path = "a/1/6/6",
  members = {
    -- BG palettes: member 0 feeds the SUB screen, member 5 the MAIN
    -- screen and the page strip.
    subPalette = 0,
    mainPalette = 5,
    -- BG characters: member 1 is the SUB character set, member 6 the
    -- MAIN/SUB shared set behind the main and page screens.
    subChar = 1,
    mainChar = 6,
    -- BG screens: 2 is the sub screen with objects unlocked, 3 without;
    -- 4 is the second SUB layer (SUB_2); 7 is the main screen, 8 the
    -- page strip, 9 the select frame, 10 the second MAIN layer (MAIN_2).
    subUnlockedScreen = 2,
    subLockedScreen = 3,
    subAltScreen = 4,
    mainScreen = 7,
    pageScreen = 8,
    selectFrameScreen = 9,
    mainAltScreen = 10,
    -- Unmanaged cursor sprite companions (templates 0/2/4/5).
    cursorPalette = 11,
    cursorChar = 12,
    cursorCells = 13,
    cursorAnimation = 14,
    -- Area sprite companions: palette member 15, cell/animation 16/17,
    -- and one character member per area type starting at 18.
    areaPalette = 15,
    areaCells = 16,
    areaAnimation = 17,
    firstAreaChar = 18,
  },
}

-- The twelve cursor/page-arrow animation sequences of the unmanaged
-- sprite bank (MoveCursor anims 0..3, page-arrow anims 4..7).
SafariAreaCustomizerSources.cursorSequences = { 0, 1, 2, 3, 4, 5, 6, 7 }

-- The shared touchscreen list-menu graphics behind the slot menu
-- (TouchscreenListMenuSpawner over data/sbox_gra): palette member 0
-- bank 0 and the frame-tile character member 1, the same pair the
-- Mailbox and Pokegear menus draw with.
SafariAreaCustomizerSources.listMenu = {
  archive = { alias = "sbox_gra" },
  palette = 0,
  char = 1,
}

-- Every sound cue the application plays, by complete source sequence
-- symbol: its own cursor/page/swap effects plus the shared
-- confirmation prompt's decision cue, which the prompt plays through
-- the same effect callback. The prompt's navigation cue is SELECT,
-- already listed. The application entry loads no music sequence.
SafariAreaCustomizerSources.audio = {
  sequences = {
    "SEQ_SE_DP_SELECT",
    "SEQ_SE_DP_BUTTON3",
    "SEQ_SE_DP_SELECT5",
    "SEQ_SE_DP_SYU02",
    "SEQ_SE_DP_BUTTON9",
  },
}

SafariAreaCustomizerSources.messages = {
  archive = { alias = "messages", symbol = "NARC_msgdata_msg" },
  bank = 429,
  -- Window texts 0..3, category labels 4..8, the page template 9, the
  -- object-type labels printed beside the counts 10..14, the count
  -- template 15, and the twelve area names 16..27.
  messageIds = {
    0,
    1,
    2,
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    11,
    12,
    13,
    14,
    15,
    16,
    17,
    18,
    19,
    20,
    21,
    22,
    23,
    24,
    25,
    26,
    27,
  },
}

return SafariAreaCustomizerSources
