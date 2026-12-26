-- Producer-side Safari decoration resource selectors. Source
-- authority: the retail object-arrangement application
-- (SafariDecoration_LoadBgGraphics and its model view) over archive
-- a/2/2/3 for the 2D screens, the build-model archive a/0/4/0 and
-- model-info archive a/1/0/7 for the preview and field models, the
-- animation archive a/1/0/6, and message bank 430. Member ids are
-- the archives' zero-based members; physical NARC ids never enter
-- the compiler inputs. Object unlock groups live in the one neutral
-- catalog both this producer and the runtime read; this catalog owns
-- source selection, the build-model identity per semantic key, and
-- the authored preview camera table.

local SafariDecorationSources = {}

SafariDecorationSources.provenance = {
  repo = "retail ROM",
}

SafariDecorationSources.archive = {
  alias = "NARC_a_2_2_3",
  symbol = "NARC_a_2_2_3",
  path = "a/2/2/3",
  members = {
    -- BG palettes: member 0 feeds the MAIN screens, member 4 the SUB
    -- screens.
    mainPalette = 0,
    subPalette = 4,
    -- BG characters: member 1 is the MAIN character set, member 5
    -- the SUB character set.
    mainChar = 1,
    subChar = 5,
    -- BG screens: 2 is the main model backdrop, 3 the second main
    -- layer, 6 the object list screen, 7 the confirmation screen,
    -- and 8 the list-frame screen copied per cell.
    modelScreen = 2,
    backdropScreen = 3,
    listScreen = 6,
    confirmScreen = 7,
    listFrameScreen = 8,
    -- Sprite companions behind the cursor, back button, and page
    -- arrows (palette 9, characters 10, cells 11, animations 12).
    spritePalette = 9,
    spriteChar = 10,
    spriteCells = 11,
    spriteAnimation = 12,
  },
}

-- Unmanaged sprite animation sequences: 0-1 list cursor (cell /
-- back row), 2-4 back button states, 5-10 page arrows (enabled,
-- scroll-pressed, disabled per direction).
SafariDecorationSources.spriteSequences = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }

-- Every sound cue the application plays, by complete source sequence
-- symbol: its own move/select/refusal/page effects plus the shared
-- confirmation prompt's decision cue, which the prompt plays through
-- the same effect callback. The prompt's navigation cue is SELECT,
-- already listed. The application entry loads no music sequence.
SafariDecorationSources.audio = {
  sequences = {
    "SEQ_SE_DP_BUTTON3",
    "SEQ_SE_DP_SELECT",
    "SEQ_SE_DP_BOX03",
    "SEQ_SE_DP_SELECT5",
    "SEQ_SE_DP_BUTTON9",
  },
}

SafariDecorationSources.messages = {
  archive = { alias = "messages", symbol = "NARC_msgdata_msg" },
  bank = 430,
  -- Place messages 0..3, placement errors 4..7, the back label 8,
  -- the page template 12, the twenty-four object names 14..37, and
  -- the twenty-four descriptions 38..61.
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
    12,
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
    28,
    29,
    30,
    31,
    32,
    33,
    34,
    35,
    36,
    37,
    38,
    39,
    40,
    41,
    42,
    43,
    44,
    45,
    46,
    47,
    48,
    49,
    50,
    51,
    52,
    53,
    54,
    55,
    56,
    57,
    58,
    59,
    60,
    61,
  },
}

-- The build-model archive (a/0/4/0) and its zero-based members per
-- semantic model key, including the female variants the gendered
-- layouts select. Model-info members share the build-model identity
-- in a/1/0/7; animation members live in a/1/0/6.
SafariDecorationSources.modelArchive = {
  alias = "NARC_a_0_4_0",
  symbol = "NARC_a_0_4_0",
}
SafariDecorationSources.modelInfoArchive = {
  alias = "NARC_a_1_0_7",
  symbol = "NARC_a_1_0_7",
}
SafariDecorationSources.animationArchive = {
  alias = "NARC_a_1_0_6",
  symbol = "NARC_a_1_0_6",
}

-- One build-model identity per placed-object native id, in native id
-- order; the female variant exists only where the source layout is
-- gendered. `buildModels` below maps these same keys to archive members.
SafariDecorationSources.objects = {
  { modelKey = "saf_go01" },
  { modelKey = "saf_go02" },
  { modelKey = "saf_go03" },
  { modelKey = "saf_to01" },
  { modelKey = "saf_to02" },
  { modelKey = "saf_to03" },
  { modelKey = "saf_ro01" },
  { modelKey = "saf_ro02" },
  { modelKey = "saf_ro03" },
  { modelKey = "saf_wo01" },
  { modelKey = "saf_wo02" },
  { modelKey = "saf_wo03" },
  { modelKey = "saf_eo01" },
  { modelKey = "saf_eo02" },
  { modelKey = "saf_eo03" },
  { modelKey = "saf_eo04" },
  { modelKey = "saf_eo05" },
  { modelKey = "saf_eo06" },
  { modelKey = "saf_eo07m", femaleModelKey = "saf_eo07f" },
  { modelKey = "saf_eo08m", femaleModelKey = "saf_eo08f" },
  { modelKey = "saf_eo09" },
  { modelKey = "saf_eo10" },
  { modelKey = "saf_eo11" },
  { modelKey = "saf_eo12" },
}

SafariDecorationSources.buildModels = {
  saf_go01 = 189,
  saf_go02 = 190,
  saf_go03 = 191,
  saf_to01 = 192,
  saf_to02 = 193,
  saf_to03 = 194,
  saf_ro01 = 195,
  saf_ro02 = 196,
  saf_ro03 = 197,
  saf_wo01 = 198,
  saf_wo02 = 199,
  saf_wo03 = 200,
  saf_eo01 = 201,
  saf_eo02 = 202,
  saf_eo03 = 203,
  saf_eo04 = 204,
  saf_eo05 = 205,
  saf_eo06 = 206,
  saf_eo07m = 207,
  saf_eo07f = 208,
  saf_eo08m = 209,
  saf_eo08f = 210,
  saf_eo09 = 211,
  saf_eo10 = 212,
  saf_eo11 = 213,
  saf_eo12 = 214,
}

-- The authored preview camera (the application's camera table):
-- opening distance, field of view, and clipping, plus one
-- distance/target entry per object identity.
SafariDecorationSources.camera = {
  distance = 347,
  -- The authored opening angle indices over the full circle: X is
  -- the elevation index the retail camera negates for its eye
  -- height, Y the azimuth (dead ahead).
  angleXIndex = 0xDD62,
  angleYIndex = 0,
  fov = 0x5C1,
  near = 100,
  far = 1200,
  objects = {
    { distance = 277, target = { x = 0, y = -1, z = 0 } },
    { distance = 327, target = { x = 0, y = 20, z = 20 } },
    { distance = 327, target = { x = 0, y = 20, z = 20 } },
    { distance = 400, target = { x = 0, y = -5, z = 0 } },
    { distance = 297, target = { x = 0, y = 0, z = 0 } },
    { distance = 285, target = { x = 0, y = -5, z = 0 } },
    { distance = 347, target = { x = 0, y = 0, z = 0 } },
    { distance = 377, target = { x = 0, y = 0, z = 0 } },
    { distance = 377, target = { x = 0, y = 0, z = 0 } },
    { distance = 347, target = { x = 0, y = -7, z = 0 } },
    { distance = 264, target = { x = 0, y = -3, z = 10 } },
    { distance = 348, target = { x = 0, y = -3, z = 0 } },
    { distance = 261, target = { x = 0, y = -6, z = 0 } },
    { distance = 237, target = { x = 0, y = 0, z = 0 } },
    { distance = 237, target = { x = 0, y = 0, z = 0 } },
    { distance = 247, target = { x = 0, y = 0, z = 0 } },
    { distance = 283, target = { x = 0, y = -13, z = 0 } },
    { distance = 342, target = { x = 0, y = 6, z = 0 } },
    { distance = 393, target = { x = 0, y = -2, z = 0 } },
    { distance = 420, target = { x = 7, y = 5, z = -1 } },
    { distance = 315, target = { x = 1, y = 10, z = 0 } },
    { distance = 378, target = { x = 0, y = 6, z = 0 } },
    { distance = 378, target = { x = 0, y = 6, z = 0 } },
    { distance = 347, target = { x = 0, y = 2, z = 0 } },
  },
}

return SafariDecorationSources
