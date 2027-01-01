-- Native battle-presentation source inventory: the ordinary
-- persistent-scene axes, the exact shared menu/HUD member roles, and the
-- palette formulas behind the lower screen and the BG3 bake. Member
-- selection follows the retail ROM's battle background setup; the main
-- scene is the overlay-12 BG3 recipe, never the overlay-7 effect
-- backgrounds. Pure data and pure functions; no I/O. Never imported by
-- runtime: libs/assets and game packages must not require this module (see
-- tests/architecture/module_boundaries_test.lua).

---@class BattlePresentationSources
local BattlePresentationSources = {}
local BattleSources = require("romdump.src.config.BattleSources")
local MonSources = require("romdump.src.config.MonSources")

-- Version-filesystem NARC symbols behind the two battle archives. The
-- symbols resolve through the version's ROM filesystem; no physical file
-- identity is assumed here or anywhere downstream.
BattlePresentationSources.LOWER_NARC = "NARC_a_0_0_7"
BattlePresentationSources.SCENE_NARC = "NARC_a_0_0_8"

-- Battler-picture attributes follow GetMonPicHeightBySpeciesGenderForm and
-- NARC_ReadPokepicAnimScript in src/pokemon.c. The animation archive is
-- opened as NARC_a_1_8_0 by the battle picture controller. The version
-- filesystem resolves these symbols; member selection remains producer-only.
BattlePresentationSources.PICTURE_HEIGHT_NARC = "NARC_poketool_pokegra_height"
BattlePresentationSources.PICTURE_HEIGHT_OTHER_NARC = "NARC_poketool_pokegra_height_o"
BattlePresentationSources.PICTURE_ANIMATION_NARC = "NARC_a_1_8_0"
BattlePresentationSources.PICTURE_ANIMATION_MEMBER = 0
BattlePresentationSources.PICTURE_ANIMATION_RECORD_SIZE = 89
-- Send-out motion programs live in NARC_a_0_9_0, read by word stream
-- through PokepicAnimManager_StartAnim; out-of-range programs fall back
-- to program zero like the source index guard.
BattlePresentationSources.PICTURE_MOTION_NARC = "NARC_a_0_9_0"
BattlePresentationSources.PICTURE_MOTION_FALLBACK_LIMIT = 143

-- EvolutionScene loads resource 0 from NARC_a_1_1_9 and creates emitter
-- IDs 0 through 12 across its particle phases.
BattlePresentationSources.EVOLUTION_PARTICLES = {
  archiveSymbol = "NARC_a_1_1_9",
  memberId = 0,
  emitterCount = 13,
}

-- EvolutionScene loads these full-screen BG maps and its animated menu
-- cursor. Physical archive/member selection remains producer-only provenance.
BattlePresentationSources.EVOLUTION_GRAPHICS = {
  main = {
    archiveSymbol = "NARC_a_1_1_5",
    characters = 0,
    screen = 1,
    paletteArchiveSymbol = "NARC_a_1_1_5",
    palette = 8,
  },
  sub = {
    archiveSymbol = "NARC_a_2_3_7",
    characters = 16,
    screen = 17,
    paletteArchiveSymbol = "NARC_a_2_3_7",
    palette = 0,
  },
  menu = {
    archiveSymbol = "NARC_a_2_3_7",
    characters = 1,
    screen = 10,
    paletteArchiveSymbol = "NARC_a_2_3_7",
    palette = 15,
  },
  cursor = {
    archiveSymbol = "NARC_a_2_3_7",
    palette = 11,
    characters = 12,
    cell = 13,
    animation = 14,
    sequences = { idle = 1, select = 3 },
  },
}

-- EvolutionScene_PrintMenuOption uses MAKE_TEXT_COLOR(1, 2, 0). Its font
-- palette is loaded to sub BG palette bank 15 before the menu is printed.
BattlePresentationSources.EVOLUTION_MENU_TEXT_PALETTE = {
  archiveSymbol = "NARC_graphic_font",
  memberId = 9,
  destinationBank = 15,
  colorCount = 16,
}

-- Pokepic's shared 4bpp texture atlas uses the shadow entry from the
-- other-pokemon graphics archive. The coordinates are the source UV table
-- in src/pokepic.c; runtime receives the same four regions normalized into
-- the staged 64x64 image.
BattlePresentationSources.POKE_SHADOW = {
  archive = "pokemon_graphics_other",
  characterMember = 259,
  paletteMember = 260,
  depth = 3,
  textureWidth = 256,
  textureHeight = 256,
  textureRowBytes = 0x80,
  sourceRowBytes = 0x50,
  sourceRows = 80,
  copiedRowBytes = 0x28,
  textureOriginByteOffset = 0x5050,
  regions = {
    { size = 0, x = 160, y = 160, width = 64, height = 16 },
    { size = 1, x = 160, y = 160, width = 64, height = 16 },
    { size = 2, x = 160, y = 176, width = 64, height = 16 },
    { size = 3, x = 160, y = 192, width = 64, height = 16 },
  },
}

-- Ordinary persistent backgrounds in source order. The first six are the
-- outdoor recipes whose palettes follow the time of day; the rest use
-- palette variant zero. The last entry is a known source recipe, not a new
-- gameplay region commitment.
BattlePresentationSources.BACKGROUNDS = {
  "general",
  "ocean",
  "city",
  "forest",
  "mountain",
  "snow",
  "building_1",
  "building_2",
  "building_3",
  "cave_1",
  "cave_2",
  "cave_3",
  "will",
  "koga",
  "bruno",
  "karen",
  "lance",
  "distortion_world",
}

BattlePresentationSources.OUTDOOR_BACKGROUNDS = 6

BattlePresentationSources.TIMES = { "day", "evening", "night" }

-- Native Pokepic centers, spawn positions and Z values follow
-- asm/overlay_07.s::ov07_022377DC/F4. Health-box anchors and OBJ/BG
-- priorities follow the single and doubled templates in
-- src/battle/battle_hp_bar.c; drawPriority is separate from Pokepic Z.
-- The runtime catalog contains only normalized semantic values.
BattlePresentationSources.SLOT_GEOMETRY = {
  {
    sideType = 0,
    settledX = 64,
    settledY = 112,
    entryX = 336,
    entryY = 112,
    depth = -512,
    hudX = 192,
    hudY = 116,
    hudPriority = 23,
    hudBgPriority = 0,
  },
  {
    sideType = 1,
    settledX = 192,
    settledY = 50,
    entryX = -80,
    entryY = 50,
    depth = -640,
    hudX = 58,
    hudY = 36,
    hudPriority = 24,
    hudBgPriority = 0,
  },
  {
    sideType = 2,
    settledX = 40,
    settledY = 112,
    entryX = 316,
    entryY = 112,
    depth = -512,
    hudX = 192,
    hudY = 103,
    hudPriority = 28,
    hudBgPriority = 0,
  },
  {
    sideType = 4,
    settledX = 80,
    settledY = 120,
    entryX = 356,
    entryY = 120,
    depth = 0,
    hudX = 198,
    hudY = 132,
    hudPriority = 26,
    hudBgPriority = 0,
  },
  {
    sideType = 3,
    settledX = 216,
    settledY = 50,
    entryX = -60,
    entryY = 50,
    depth = -100,
    hudX = 64,
    hudY = 16,
    hudPriority = 25,
    hudBgPriority = 0,
  },
  {
    sideType = 5,
    settledX = 176,
    settledY = 42,
    entryX = -100,
    entryY = 42,
    depth = -640,
    hudX = 58,
    hudY = 45,
    hudPriority = 27,
    hudBgPriority = 0,
  },
}

-- Character-tile targets normalized from pinned battle_hp_bar.c routines.
-- Tile numbers are relative to each staged OBJ character buffer, not VRAM.
BattlePresentationSources.HUD_PATCH_SPANS = {
  hp = {
    { sideType = 0, spans = { { tile = 39, count = 0 }, { tile = 97, count = 6 } } },
    { sideType = 1, spans = { { tile = 39, count = 1 }, { tile = 96, count = 5 } } },
    { sideType = 2, spans = { { tile = 39, count = 0 }, { tile = 96, count = 6 } } },
    { sideType = 3, spans = { { tile = 39, count = 1 }, { tile = 96, count = 5 } } },
    { sideType = 4, spans = { { tile = 39, count = 0 }, { tile = 96, count = 6 } } },
    { sideType = 5, spans = { { tile = 39, count = 1 }, { tile = 96, count = 5 } } },
  },
  -- Native OBJ character-buffer writes from pinned
  -- battle_hp_bar.c::ov12_0226D450 and ov12_0226D3F0. Tile positions are
  -- byte offsets divided by the 32-byte 4bpp tile size.
  currentHp = {
    { sideType = 0, tile = 104, count = 3 },
    { sideType = 1, tile = 49, count = 3 },
    { sideType = 2, tile = 96, count = 3 },
    { sideType = 3, tile = 49, count = 3 },
    { sideType = 4, tile = 96, count = 3 },
    { sideType = 5, tile = 49, count = 3 },
  },
  maximumHp = {
    { sideType = 0, tile = 108, count = 3 },
    { sideType = 1, tile = 53, count = 3 },
    { sideType = 2, tile = 100, count = 3 },
    { sideType = 3, tile = 53, count = 3 },
    { sideType = 4, tile = 100, count = 3 },
    { sideType = 5, tile = 53, count = 3 },
  },
  experience = { { tile = 51, count = 5 }, { tile = 112, count = 7 } },
  -- Native OBJ character-buffer write tables from battle_hp_bar.c,
  -- normalized from byte offsets to 8x8 4bpp tile indices.
  status = {
    { sideType = 0, tile = 36, count = 3 },
    { sideType = 1, tile = 34, count = 3 },
    { sideType = 2, tile = 35, count = 3 },
    { sideType = 3, tile = 34, count = 3 },
    { sideType = 4, tile = 35, count = 3 },
    { sideType = 5, tile = 34, count = 3 },
  },
  gender = {
    { sideType = 0, spans = { { tile = 83, count = 2 }, { tile = 91, count = 2 } } },
    { sideType = 1, spans = { { tile = 81, count = 2 }, { tile = 89, count = 2 } } },
    { sideType = 2, spans = { { tile = 82, count = 2 }, { tile = 90, count = 2 } } },
    { sideType = 3, spans = { { tile = 81, count = 2 }, { tile = 89, count = 2 } } },
    { sideType = 4, spans = { { tile = 82, count = 2 }, { tile = 90, count = 2 } } },
    { sideType = 5, spans = { { tile = 81, count = 2 }, { tile = 89, count = 2 } } },
  },
  -- Nickname window tiles (sNicknameVramRegions): the 8x2-tile text
  -- window's first columns of each row, then each row's remaining columns.
  nickname = {
    {
      sideType = 0,
      spans = { { tile = 19, count = 5 }, { tile = 27, count = 5 }, { tile = 80, count = 3 }, { tile = 88, count = 3 } },
    },
    {
      sideType = 1,
      spans = { { tile = 17, count = 7 }, { tile = 25, count = 7 }, { tile = 80, count = 1 }, { tile = 88, count = 1 } },
    },
    {
      sideType = 2,
      spans = { { tile = 18, count = 6 }, { tile = 26, count = 6 }, { tile = 80, count = 2 }, { tile = 88, count = 2 } },
    },
    {
      sideType = 3,
      spans = { { tile = 17, count = 7 }, { tile = 25, count = 7 }, { tile = 80, count = 1 }, { tile = 88, count = 1 } },
    },
    {
      sideType = 4,
      spans = { { tile = 18, count = 6 }, { tile = 26, count = 6 }, { tile = 80, count = 2 }, { tile = 88, count = 2 } },
    },
    {
      sideType = 5,
      spans = { { tile = 17, count = 7 }, { tile = 25, count = 7 }, { tile = 80, count = 1 }, { tile = 88, count = 1 } },
    },
  },
  -- Level digit tiles (sLevelVramRegions): three upper-row tiles receive
  -- each digit's top half in their lower rows, three lower-row tiles its
  -- bottom half in their upper rows.
  level = {
    { sideType = 0, spans = { { tile = 85, count = 3 }, { tile = 93, count = 3 } } },
    { sideType = 1, spans = { { tile = 83, count = 3 }, { tile = 91, count = 3 } } },
    { sideType = 2, spans = { { tile = 84, count = 3 }, { tile = 92, count = 3 } } },
    { sideType = 3, spans = { { tile = 83, count = 3 }, { tile = 91, count = 3 } } },
    { sideType = 4, spans = { { tile = 84, count = 3 }, { tile = 92, count = 3 } } },
    { sideType = 5, spans = { { tile = 83, count = 3 }, { tile = 91, count = 3 } } },
  },
  caught = {
    { sideType = 0, tile = 35, count = 1 },
    { sideType = 1, tile = 33, count = 1 },
    { sideType = 2, tile = 34, count = 1 },
    { sideType = 3, tile = 33, count = 1 },
    { sideType = 4, tile = 34, count = 1 },
    { sideType = 5, tile = 33, count = 1 },
  },
  -- Safari ball-counter windows (sBallsLabelVramRegions /
  -- sBallsLeftVramRegions): byte offsets divided by the 32-byte 4bpp
  -- tile size, in upper-left, lower-left, upper-right, lower-right
  -- order. Each window covers thirteen columns on two rows.
  safariLabel = {
    {
      sideType = 6,
      spans = { { tile = 18, count = 6 }, { tile = 26, count = 6 }, { tile = 80, count = 7 }, { tile = 88, count = 7 } },
    },
  },
  safariRemaining = {
    {
      sideType = 6,
      spans = {
        { tile = 34, count = 6 },
        { tile = 42, count = 6 },
        { tile = 96, count = 7 },
        { tile = 104, count = 7 },
      },
    },
  },
  -- Native double-player mode writes from battle_hp_bar.c::ov12_02264C84.
  -- Tiles are normalized from OBJ character byte offsets; component tiles
  -- are relative to gBattleHpBar_RawGraphicComponents.
  playerDoubleMode = {
    {
      sideType = 2,
      gauge = {
        { tile = 38, sourceTile = 66 },
        { tile = 39, sourceTile = 67 },
        { tile = 102, sourceTile = 68 },
        { tile = 103, sourceTile = 38 },
      },
      numbers = {
        { tile = 39, sourceTile = 70 },
        { tile = 103, sourceTile = 71 },
        { tile = 99, sourceTile = 69 },
      },
    },
    {
      sideType = 4,
      gauge = {
        { tile = 38, sourceTile = 66 },
        { tile = 39, sourceTile = 67 },
        { tile = 102, sourceTile = 68 },
        { tile = 103, sourceTile = 38 },
      },
      numbers = {
        { tile = 39, sourceTile = 70 },
        { tile = 103, sourceTile = 71 },
        { tile = 99, sourceTile = 69 },
      },
    },
  },
}

-- The health-box number printer (MessagePrinter_New(14, 2, 15)): digit
-- tiles 0..9 from graphic/font member 5 with raw values 0/1/2 recolored to
-- the HUD palette's background, foreground, and shadow slots.
BattlePresentationSources.HUD_DIGITS = {
  narc = "NARC_graphic_font",
  member = 5,
  foreground = 14,
  shadow = 2,
  background = 15,
}

-- Native battle health-box OBJ tiles from battle_hp_bar_data.h::gBattleHpBar_RawGraphicComponents.
BattlePresentationSources.HUD_COMPONENTS = {
  depth = 3,
  tileCount = 78,
  source = {
    repository = "pret/pokeheartgold",
    revision = "9d8b7591f09b65804da2fb2dfd56f320633e0d36",
    file = "src/battle/battle_hp_bar_data.h",
    symbol = "gBattleHpBar_RawGraphicComponents",
  },
  hex = table.concat({
    "e3eeeeeeee888ee8ee888ee8ee8888e8ee888ee8ee888ee8e3eeeeee32333333eeeeeeee8888e8ee888ee8ee8888e8ee88eeeeee88eeeeeeeeeeeeee33333333",
    "eeeeeeeeeeeeeeee222222224444444444444444eeeeeeeeeeeeeeee33333333eeeeeeeeeeeeeeee252222224644444446444444eeeeeeeeeeeeeeee33333333",
    "eeeeeeeeeeeeeeee552222226644444466444444eeeeeeeeeeeeeeee33333333eeeeeeeeeeeeeeee552522226646444466464444eeeeeeeeeeeeeeee33333333",
    "eeeeeeeeeeeeeeee555522226666444466664444eeeeeeeeeeeeeeee33333333eeeeeeeeeeeeeeee555525226666464466664644eeeeeeeeeeeeeeee33333333",
    "eeeeeeeeeeeeeeee555555226666664466666644eeeeeeeeeeeeeeee33333333eeeeeeeeeeeeeeee555555256666664666666646eeeeeeeeeeeeeeee33333333",
    "eeeeeeeeeeeeeeee555555556666666666666666eeeeeeeeeeeeeeee33333333eeeeeeeeeeeeeeee222222224444444444444444eeeeeeeeeeeeeeee33333333",
    "eeeeeeeeeeeeeeee272222224844444448444444eeeeeeeeeeeeeeee33333333eeeeeeeeeeeeeeee772222228844444488444444eeeeeeeeeeeeeeee33333333",
    "eeeeeeeeeeeeeeee772722228848444488484444eeeeeeeeeeeeeeee33333333eeeeeeeeeeeeeeee777722228888444488884444eeeeeeeeeeeeeeee33333333",
    "eeeeeeeeeeeeeeee777727228888484488884844eeeeeeeeeeeeeeee33333333eeeeeeeeeeeeeeee777777228888884488888844eeeeeeeeeeeeeeee33333333",
    "eeeeeeeeeeeeeeee777777278888884888888848eeeeeeeeeeeeeeee33333333eeeeeeeeeeeeeeee777777778888888888888888eeeeeeeeeeeeeeee33333333",
    "eeeeeeeeeeeeeeee222222224444444444444444eeeeeeeeeeeeeeee33333333eeeeeeeeeeeeeeee292222224a4444444a444444eeeeeeeeeeeeeeee33333333",
    "eeeeeeeeeeeeeeee99222222aa444444aa444444eeeeeeeeeeeeeeee33333333eeeeeeeeeeeeeeee99292222aa4a4444aa4a4444eeeeeeeeeeeeeeee33333333",
    "eeeeeeeeeeeeeeee99992222aaaa4444aaaa4444eeeeeeeeeeeeeeee33333333eeeeeeeeeeeeeeee99992922aaaa4a44aaaa4a44eeeeeeeeeeeeeeee33333333",
    "eeeeeeeeeeeeeeee99999922aaaaaa44aaaaaa44eeeeeeeeeeeeeeee33333333eeeeeeeeeeeeeeee99999929aaaaaa4aaaaaaa4aeeeeeeeeeeeeeeee33333333",
    "eeeeeeeeeeeeeeee99999999aaaaaaaaaaaaaaaaeeeeeeeeeeeeeeee3333333333333333eeeeeeeeeeeeeeee2222222244444444eeeeeeeeeeeeeeee44444444",
    "33333333eeeeeeeeeeeeeeee2b2222224c444444eeeeeeeeeeeeeeee4444444433333333eeeeeeeeeeeeeeeebb222222cc444444eeeeeeeeeeeeeeee44444444",
    "33333333eeeeeeeeeeeeeeeebb2b2222cc4c4444eeeeeeeeeeeeeeee4444444433333333eeeeeeeeeeeeeeeebbbb2222cccc4444eeeeeeeeeeeeeeee44444444",
    "33333333eeeeeeeeeeeeeeeebbbb2b22cccc4c44eeeeeeeeeeeeeeee4444444433333333eeeeeeeeeeeeeeeebbbbbb22cccccc44eeeeeeeeeeeeeeee44444444",
    "33333333eeeeeeeeeeeeeeeebbbbbb2bcccccc4ceeeeeeeeeeeeeeee4444444433333333eeeeeeeeeeeeeeeebbbbbbbbcccccccceeeeeeeeeeeeeeee44444444",
    "ffffffff22222222ffffffff2222222222222222222222222222222222222222ffffffff22222222ffffffff2222222222222222222222222222222222222222",
    "ffffffff22222222ffffffff2222222222222222222222222222222222222222ff888888824844448f4877478248874882484444824877778248878822788788",
    "8888888847444447477747474787484747444447477747474887484778877877888888ff44748828774787f88748872844448728477787284744872877778722",
    "ffccccccc24c4444cf4cbbbbc24c4444c24cbbbbc24ccbccc24ccbcc22bccbcccccccccc4b44b44c4bbb4bbb4bcb4ccb4b44444b4c4bbb4b4c4b444bbcbbbbbb",
    "ccccccff4444cb2cbb4bcbfc44b4cb2cbbbbcc2ccbcccc2c4444cb2cbbbbcb22ff333333324344443f4311113243444432131141323333433243444422131111",
    "3333333341313343413133434131334341313343413133434144444111111111333333ff44443123114131f33143312344443123111131233133332331333322",
    "ffddddddd24d4444df4d9949d24dd94dd24d4444d24d9999d24dd9dd229dd9dddddddddd49444449499999494944444999994949d9dd4d494d4444499d999999",
    "ddddddff4449d92d4949d9fd4949d92d4949d92d4949d92d4944d92d9999d922ffaaaaaaa24a4494af4a9949a24a4444a24a9949a24aa94aa24a4444229a9999",
    "aaaaaaaa4a44944a4999494949a94a4949444449494999494949444999999999aaaaaaff4449a92a4949a9fa4949a92a4949a92a4949a92a4944a92a9999a922",
    "ffffffff22222222ffffffff2222222222222222222222222222222222222222ffffffff22222222ffffffff2222222222222222222222222222222222222222",
    "ffffffff22222222ffffffff22222222222222222222222222222222222222222fee2effe2aaea22aee9a9feee4eee2e4ee2422ee344e42332ee3e2222222222",
    "ffffffffffffffffffffffffafaaf2ff2a222aff2aff2aefa2aa22ef2f2af2efffffffffffffffffffffffffffffffffffffffff2effffff2effffff2eef2e2e",
    "ffffffffffffffffffffffffff2bffffbfbbf2ff2b2b2beff22b22efbfbbf2efffffffffffffffffffffffffffffffffffffffff2effffff2effffff2eef2e2e",
    "ffffffffffffffffffffffffffffffffffffffffffffffefffffffefffffffefffffffffffffffffffffffffffffffffffffffff2effffff2effffff2eef2e2e",
    "e3eeeeeeee888ee8ee888ee8ee8888e8ee888ee8ee888ee8e3eeeeee32333333eeeeeeee8888e8ee888ee8ee8888e8ee88eeeeee88eeeeeeeeeeeeee33333333",
    "3effffffee222222eeffffffee222222ee222222ee2222223e22222223222222ffffffffffffeffeffffeef2ffef2ef2ffee22ffef2ef2ffef22ffff2ff2ffff",
    "eeeeeef38888e8fe888ee8fe8888e8fe88eeeefe88eeeefeeeeeeef3333333ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff",
    "aaaa2aef222a22efff2affefff22ff2fffffffffffffffffffffffffffffffff2eef2e2e2eef2e2eee2eee22222222f2ffffffffffffffffffffffffffffffff",
    "2b222bef2bff2befb2bb22ef2f22f22fffffffffffffffffffffffffffffffff2ee42e2e2ee42e2eee2eee22222222f2ffffffffffffffffffffffffffffffff",
    "ffffffefffffffefffffffefffffff2fffffffffffffffffffffffffffffffff2ee42e2e2ee42e2eee2eee22222222f2ffffffffffffffffffffffffffffffff",
  }, ""),
}

-- The evidenced player arrow: six cells with durations 0, 4, 4, 4, 16, 6.
-- The authored zero opening frame is preserved, never rewritten.
BattlePresentationSources.ARROW_DURATIONS = { 0, 4, 4, 4, 16, 6 }

-- Terrain recipes by native ordinal: the two 4bpp cell members plus the
-- day/evening/night palette members. Every member below lives in the scene
-- archive. The unknown recipe reuses the great-marsh daylight with puddle
-- type-0 cells; it is source data, not a gap.
---@type table<string, { ordinal: integer, type0: integer, type1: integer, day: integer, evening: integer, night: integer, playerChar?: integer, foeChar?: integer }>
BattlePresentationSources.TERRAIN = {
  plain = { ordinal = 0, type0 = 135, type1 = 136, day = 7, evening = 8, night = 9 },
  sand = { ordinal = 1, type0 = 145, type1 = 146, day = 22, evening = 23, night = 24 },
  grass = { ordinal = 2, type0 = 127, type1 = 130, day = 1, evening = 2, night = 3 },
  puddle = { ordinal = 3, type0 = 151, type1 = 152, day = 31, evening = 32, night = 33 },
  mountain = { ordinal = 4, type0 = 139, type1 = 140, day = 13, evening = 14, night = 15 },
  cave = { ordinal = 5, type0 = 149, type1 = 150, day = 28, evening = 29, night = 30 },
  snow = { ordinal = 6, type0 = 141, type1 = 142, day = 16, evening = 17, night = 18 },
  water = { ordinal = 7, type0 = 133, type1 = 134, day = 4, evening = 5, night = 6 },
  ice = { ordinal = 8, type0 = 137, type1 = 138, day = 10, evening = 11, night = 12 },
  building = { ordinal = 9, type0 = 143, type1 = 144, day = 19, evening = 20, night = 21 },
  great_marsh = { ordinal = 10, type0 = 147, type1 = 148, day = 25, evening = 26, night = 27 },
  unknown = { ordinal = 11, type0 = 151, type1 = 148, day = 25, evening = 26, night = 27 },
  will = { ordinal = 12, type0 = 153, type1 = 154, day = 34, evening = 35, night = 36 },
  koga = { ordinal = 13, type0 = 155, type1 = 156, day = 37, evening = 38, night = 39 },
  bruno = { ordinal = 14, type0 = 157, type1 = 158, day = 40, evening = 41, night = 42 },
  karen = { ordinal = 15, type0 = 159, type1 = 160, day = 43, evening = 44, night = 45 },
  lance = { ordinal = 16, type0 = 161, type1 = 162, day = 46, evening = 47, night = 48 },
  distortion_world = { ordinal = 17, type0 = 163, type1 = 164, day = 49, evening = 50, night = 51 },
  -- Frontier facility and distortion terrains in native ordinal order:
  -- the player-side cell member is the even file, the foe-side member
  -- the odd file, and the three palette members follow the time of
  -- day. Normalized semantic values only; no archive identities leak
  -- past this catalog.
  battle_tower = { ordinal = 18, type0 = 165, type1 = 166, day = 52, evening = 53, night = 54 },
  battle_factory = { ordinal = 19, type0 = 167, type1 = 168, day = 55, evening = 56, night = 57 },
  battle_arcade = { ordinal = 20, type0 = 169, type1 = 170, day = 58, evening = 59, night = 60 },
  battle_castle = { ordinal = 21, type0 = 171, type1 = 172, day = 61, evening = 62, night = 63 },
  battle_hall = { ordinal = 22, type0 = 173, type1 = 174, day = 64, evening = 65, night = 66 },
  giratina = { ordinal = 23, type0 = 175, type1 = 176, day = 67, evening = 68, night = 69 },
}

-- The encounter animation's terrain particles (Task_PlayEncounterAnimation
-- in src/battle/battle_controller_opponent.c): the terrain ordinal selects
-- the first SPL member of gBattleEncounterTerrains and the member after it
-- is the second set. Each member's emitter count is sBattleAnimEmitterCounts
-- indexed by member - 5. Frontier terrains past the ordinary scene axes
-- (ordinals 18..23) use the generic member 11.
BattlePresentationSources.ENCOUNTER_PARTICLES = {
  archiveSymbol = "NARC_a_0_2_9",
  firstMemberByOrdinal = {
    [0] = 9,
    23,
    5,
    19,
    13,
    17,
    15,
    7,
    21,
    11,
    25,
    11,
    11,
    11,
    11,
    11,
    11,
    21,
    11,
    11,
    11,
    11,
    11,
    11,
  },
  emitterCountsFromMember5 = { 5, 11, 6, 7, 2, 1, 2, 1, 1, 4, 3, 3, 2, 9, 1, 1, 1, 2, 1, 1, 1, 1 },
}

-- The two SPL members the encounter animation plays for one terrain, in
-- start order, with their required emitter counts.
---@param terrain string terrain key of the scene
---@return { member: integer, emitterCount: integer }[] sets
function BattlePresentationSources.encounterParticleSets(terrain)
  local recipe = assert(BattlePresentationSources.TERRAIN[terrain], "encounter terrain has a recipe")
  local catalog = BattlePresentationSources.ENCOUNTER_PARTICLES
  local first = assert(catalog.firstMemberByOrdinal[recipe.ordinal], "encounter terrain selects a particle member")
  local sets = {}
  for _, member in ipairs({ first, first + 1 }) do
    sets[#sets + 1] = {
      member = member,
      emitterCount = assert(catalog.emitterCountsFromMember5[member - 4], "encounter particle member has a count"),
    }
  end
  return sets
end

-- battle_terrain.c's side-specific character tables indexed by terrain ordinal.
local terrainPlayerCharacters = {
  0x87,
  0x91,
  0x7F,
  0x97,
  0x8B,
  0x95,
  0x8D,
  0x85,
  0x89,
  0x8F,
  0x93,
  0x97,
  0x99,
  0x9B,
  0x9D,
  0x9F,
  0xA1,
  0xA3,
  0xA5,
  0xA7,
  0xA9,
  0xAB,
  0xAD,
  0xAF,
}
local terrainFoeCharacters = {
  0x88,
  0x92,
  0x82,
  0x98,
  0x8C,
  0x96,
  0x8E,
  0x86,
  0x8A,
  0x90,
  0x94,
  0x94,
  0x9A,
  0x9C,
  0x9E,
  0xA0,
  0xA2,
  0xA4,
  0xA6,
  0xA8,
  0xAA,
  0xAC,
  0xAE,
  0xB0,
}
for _, terrain in pairs(BattlePresentationSources.TERRAIN) do
  terrain.playerChar = terrainPlayerCharacters[terrain.ordinal + 1]
  terrain.foeChar = terrainFoeCharacters[terrain.ordinal + 1]
  assert(terrain.playerChar ~= nil and terrain.foeChar ~= nil, "terrain OBJ source tables cover each terrain ordinal")
end

-- Exact shared menu/HUD member roles. All numbers below are zero-based
-- archive members: lower-screen roles live in the lower archive, HUD/arrow
-- and terrain roles in the scene archive. The doubled health-box
-- families follow the retail ROM's double HP bar sprite templates: one
-- animation, cell, and character member per slot, in left/right row
-- order per side.
BattlePresentationSources.ROLES = {
  lowerChars = 28,
  commandScreens = { 36, 41, 43 },
  fightScreens = { 37, 43 },
  targetScreens = { 38, 42, 43 },
  twoOptionScreens = { 39, 43 },
  lowerPalette = 246,
  hudPalette = 71,
  safariHudPalette = 81,
  lowerObjPalette = 72,
  cursorPalette = 80,
  playerHud = { nanr = 189, ncer = 190, ncgr = 191 },
  safariHud = { nanr = 255, ncer = 254, ncgr = 253 },
  enemyHud = { nanr = 186, ncer = 187, ncgr = 188 },
  playerHudDoubleLeft = { nanr = 198, ncer = 199, ncgr = 200 },
  playerHudDoubleRight = { nanr = 201, ncer = 202, ncgr = 203 },
  enemyHudDoubleLeft = { nanr = 192, ncer = 193, ncgr = 194 },
  enemyHudDoubleRight = { nanr = 195, ncer = 196, ncgr = 197 },
  arrow = { nanr = 183, ncer = 184, ncgr = 185 },
  cursor = { nanr = 252, ncer = 251, ncgr = 250 },
  gauges = {
    { ncer = 204, ncgr = 205, nanr = 206 },
    { ncer = 207, ncgr = 208, nanr = 209 },
  },
  backdropScreen = 2,
  terrainCells0 = 128,
  terrainAnim0 = 129,
  terrainCells1 = 131,
  terrainAnim1 = 132,
}

-- Pinned HGSS loads member71 into tags 20006/20007, then terrain, then each
-- active battler's ball palette before the MAIN_OBJ backup and fill. The
-- pinned OBJ allocator reserves banks 14-15 and loads each resource into
-- the first contiguous free bank run. A safari launch's player bar loads
-- member81 into tag 20008 right after its two member71 loads
-- (BattleHpBar_LoadBoxResources), so the safari bank takes the run the
-- terrain palette otherwise owns and terrain, ball, and trainer banks
-- shift one bank later for that launch only.
BattlePresentationSources.MAIN_OBJ_PALETTE_BASE = {
  hud = 0,
  hudAuxiliary = 16,
  safariHud = 32,
  terrain = 32,
  contextualBall = 48,
  trainerSourceIndex = 0,
}

-- Source battle font behind narration. It resolves to an existing generated
-- font at compile time.
BattlePresentationSources.BATTLE_FONT_ID = 1

-- Ordinary single-battle audio roles: symbolic sequence references the
-- adopted audio plan resolves, never hard-coded bank numbers.
BattlePresentationSources.AUDIO_ROLES = {
  wild = "SEQ_GS_VS_NORAPOKE",
  trainer = "SEQ_GS_VS_TRAINER",
  rival = "SEQ_GS_VS_RIVAL",
  select = "SEQ_SE_DP_SELECT",
  gymLeader = "SEQ_GS_VS_GYMREADER",
  rocket = "SEQ_GS_VS_ROCKET",
  suicune = "SEQ_GS_VS_SUICUNE",
  entei = "SEQ_GS_VS_ENTEI",
  raikou = "SEQ_GS_VS_RAIKOU",
  champion = "SEQ_GS_VS_CHAMP",
  kantoWild = "SEQ_GS_VS_NORAPOKE_KANTO",
  kantoTrainer = "SEQ_GS_VS_TRAINER_KANTO",
  kantoGymLeader = "SEQ_GS_VS_GYMREADER_KANTO",
}

-- BattleSetup_GetWildBattleMusic and BattleStartGetMusic select the music
-- column of _020FC40A independently of the transition column. Row positions
-- are producer-only category IDs (zero-based); runtime routes use role keys.
-- Source: asm/unk_020517A4.s and include/constants/sndseq.h at the pinned
-- HeartGold decomp revision above.
BattlePresentationSources.INTRO_MUSIC = {
  inputs = {
    "encounterKind",
    "trainerClass",
    "wildSpecies",
    "battleType",
    "frontierBattle",
    "doubleBattle",
    "tagBattle",
    "wildSetupParameter",
    "firstLivingOpponent",
    "kantoRegion",
  },
  inputTypes = {
    encounterKind = "battle-encounter-kind",
    trainerClass = "battle-trainer-class",
    wildSpecies = "pokemon-species",
    battleType = "battle-type-flags",
    frontierBattle = "boolean",
    doubleBattle = "boolean",
    tagBattle = "boolean",
    wildSetupParameter = "wild-intro-setup-case",
    firstLivingOpponent = "opponent-party-selection",
    kantoRegion = "boolean",
  },
  rows = {
    "SEQ_GS_VS_GYMREADER",
    "SEQ_GS_VS_GYMREADER",
    "SEQ_GS_VS_GYMREADER",
    "SEQ_GS_VS_GYMREADER",
    "SEQ_GS_VS_GYMREADER",
    "SEQ_GS_VS_GYMREADER",
    "SEQ_GS_VS_GYMREADER",
    "SEQ_GS_VS_GYMREADER",
    "SEQ_GS_VS_GYMREADER_KANTO",
    "SEQ_GS_VS_GYMREADER_KANTO",
    "SEQ_GS_VS_GYMREADER_KANTO",
    "SEQ_GS_VS_GYMREADER_KANTO",
    "SEQ_GS_VS_GYMREADER_KANTO",
    "SEQ_GS_VS_GYMREADER_KANTO",
    "SEQ_GS_VS_GYMREADER_KANTO",
    "SEQ_GS_VS_GYMREADER_KANTO",
    "SEQ_GS_VS_GYMREADER",
    "SEQ_GS_VS_GYMREADER",
    "SEQ_GS_VS_GYMREADER",
    "SEQ_GS_VS_GYMREADER",
    "SEQ_GS_VS_CHAMP",
    "SEQ_GS_VS_RIVAL",
    "SEQ_GS_VS_RAIKOU",
    "SEQ_GS_VS_ENTEI",
    "SEQ_GS_VS_SUICUNE",
    "SEQ_GS_VS_HOUOU",
    "SEQ_GS_VS_LUGIA",
    "SEQ_GS_VS_KODAI",
    "SEQ_GS_VS_NORAPOKE_KANTO",
    "SEQ_GS_VS_ROCKET",
    "SEQ_GS_VS_ROCKET",
    "SEQ_GS_VS_ROCKET",
    "SEQ_GS_VS_ROCKET",
    "SEQ_GS_VS_ROCKET",
    "SEQ_GS_VS_ROCKET",
    "SEQ_GS_VS_TRAINER",
    "SEQ_GS_VS_TRAINER",
    "SEQ_GS_VS_TRAINER",
    "SEQ_GS_VS_NORAPOKE",
    "SEQ_GS_BA_BRAIN",
    "SEQ_GS_VS_GYMREADER",
    "SEQ_GS_VS_TRAINER",
    "SEQ_GS_VS_NORAPOKE",
    "SEQ_GS_VS_TRAINER",
    "SEQ_GS_VS_CHAMP",
  },
  roles = {
    SEQ_GS_VS_GYMREADER = "gym-leader",
    SEQ_GS_VS_GYMREADER_KANTO = "kanto-gym-leader",
    SEQ_GS_VS_CHAMP = "champion",
    SEQ_GS_VS_RIVAL = "rival",
    SEQ_GS_VS_RAIKOU = "raikou",
    SEQ_GS_VS_ENTEI = "entei",
    SEQ_GS_VS_SUICUNE = "suicune",
    SEQ_GS_VS_HOUOU = "ho-oh",
    SEQ_GS_VS_LUGIA = "lugia",
    SEQ_GS_VS_KODAI = "special-legendary",
    SEQ_GS_VS_NORAPOKE_KANTO = "kanto-wild",
    SEQ_GS_VS_TRAINER_KANTO = "kanto-trainer",
    SEQ_GS_VS_ROCKET = "rocket",
    SEQ_GS_VS_TRAINER = "trainer",
    SEQ_GS_VS_NORAPOKE = "wild",
    SEQ_GS_BA_BRAIN = "battle-arcade-brain",
  },
  transitionFallbackCategories = { [22] = true, [23] = true, [24] = true, [41] = true, [42] = true },
  kantoOverrides = { "wild/ordinary", "trainer/generic" },
  routeContexts = {
    ["gym-leader"] = { "encounterKind", "trainerClass", "battleType", "frontierBattle", "doubleBattle", "tagBattle" },
    ["kanto-gym-leader"] = { "encounterKind", "trainerClass", "battleType" },
    champion = { "encounterKind", "trainerClass", "battleType", "frontierBattle", "doubleBattle", "tagBattle" },
    rival = { "encounterKind", "trainerClass", "battleType" },
    raikou = {
      "encounterKind",
      "wildSpecies",
      "firstLivingOpponent",
      "wildSetupParameter",
      "battleType",
      "doubleBattle",
    },
    entei = {
      "encounterKind",
      "wildSpecies",
      "firstLivingOpponent",
      "wildSetupParameter",
      "battleType",
      "doubleBattle",
    },
    suicune = {
      "encounterKind",
      "wildSpecies",
      "firstLivingOpponent",
      "wildSetupParameter",
      "battleType",
      "doubleBattle",
    },
    ["ho-oh"] = {
      "encounterKind",
      "wildSpecies",
      "firstLivingOpponent",
      "wildSetupParameter",
      "battleType",
      "doubleBattle",
    },
    lugia = {
      "encounterKind",
      "wildSpecies",
      "firstLivingOpponent",
      "wildSetupParameter",
      "battleType",
      "doubleBattle",
    },
    ["special-legendary"] = {
      "encounterKind",
      "wildSpecies",
      "firstLivingOpponent",
      "wildSetupParameter",
      "battleType",
      "doubleBattle",
    },
    ["kanto-wild"] = {
      "encounterKind",
      "wildSpecies",
      "firstLivingOpponent",
      "wildSetupParameter",
      "battleType",
      "doubleBattle",
      "kantoRegion",
    },
    ["kanto-trainer"] = {
      "encounterKind",
      "trainerClass",
      "battleType",
      "frontierBattle",
      "doubleBattle",
      "tagBattle",
      "kantoRegion",
    },
    rocket = { "encounterKind", "trainerClass", "battleType", "frontierBattle", "doubleBattle", "tagBattle" },
    trainer = {
      "encounterKind",
      "trainerClass",
      "battleType",
      "frontierBattle",
      "doubleBattle",
      "tagBattle",
      "kantoRegion",
    },
    wild = {
      "encounterKind",
      "wildSpecies",
      "firstLivingOpponent",
      "wildSetupParameter",
      "battleType",
      "doubleBattle",
      "kantoRegion",
    },
    ["battle-arcade-brain"] = { "encounterKind", "trainerClass", "battleType", "frontierBattle" },
  },
  selectionRules = {
    trainer = {
      predicate = "battleType-trainer",
      classSource = "selected-opponent-trainer-class",
      categorySource = "NPCTrainerGetBattleIntroAndMusicParam",
      modifiers = { "frontierBattle", "doubleBattle", "tagBattle" },
    },
    wild = {
      predicate = "not-battleType-trainer",
      speciesSource = "first-living-opponent",
      specialSetupCase = "special-wild-transition-parameter",
      modifier = "doubleBattle",
    },
    kantoOverride = {
      predicate = { "kanto-flypoint-flag", "map-region-nonzero" },
      appliesAfterCategorySelection = true,
      routes = { ["wild/ordinary"] = "kanto-wild", ["trainer/generic"] = "kanto-trainer" },
    },
  },
  selectionSound = {
    role = "menu-selection",
    sequenceSymbol = "SEQ_SE_DP_SELECT",
    eventInput = "menuSelectionEvent",
  },
  transitionFallbackIndependent = true,
}

-- BattleInput menu-template selectors from src/battle/battle_input.c and
-- include/constants/battle_menu.h. Selector values are producer-only; only
-- routes with source-established behavior receive semantic catalog keys.
-- Selectors 19/20 are selected in ov12_0225DAD4 when BATTLE_TYPE_BUG_CONTEST
-- is set: byte 0x197 in the controller work record selects initial (zero)
-- versus ordinary (nonzero) menu construction. Their template callbacks are
-- the initial and ordinary main-menu constructors, respectively.
BattlePresentationSources.MENU_ROUTES = {
  ["menu/none"] = { sourceSelector = 0, screenGroup = "none", textSet = "none" },
  ["menu/main/initial"] = { sourceSelector = 1, screenGroup = "command", textSet = "main" },
  ["menu/main/ordinary"] = { sourceSelector = 2, screenGroup = "command", textSet = "main" },
  ["menu/main/context"] = { sourceSelector = 3, screenGroup = "command", textSet = "main" },
  ["menu/main/context-alt"] = { sourceSelector = 4, screenGroup = "command", textSet = "main" },
  ["menu/main/fight-initial"] = { sourceSelector = 5, screenGroup = "command", textSet = "main" },
  ["menu/main/fight"] = { sourceSelector = 6, screenGroup = "command", textSet = "main" },
  ["menu/main/single-initial"] = { sourceSelector = 7, screenGroup = "command", textSet = "main" },
  ["menu/main/single"] = { sourceSelector = 8, screenGroup = "command", textSet = "main" },
  ["menu/bug-contest/initial"] = {
    sourceSelector = 19,
    screenGroup = "command",
    textSet = "main",
    mode = "bug-contest",
    phase = "initial",
  },
  ["menu/bug-contest/ordinary"] = {
    sourceSelector = 20,
    screenGroup = "command",
    textSet = "main",
    mode = "bug-contest",
    phase = "ordinary",
  },
  ["menu/pal-park/initial"] = { sourceSelector = 9, screenGroup = "command", textSet = "pal-park" },
  ["menu/pal-park"] = { sourceSelector = 10, screenGroup = "command", textSet = "pal-park" },
  ["menu/fight"] = { sourceSelector = 11, screenGroup = "fight", textSet = "fight" },
  ["menu/target"] = { sourceSelector = 12, screenGroup = "target", textSet = "target" },
  ["menu/yes-no"] = { sourceSelector = 13, screenGroup = "two-option", textSet = "yes-no" },
  ["menu/keep-forget"] = { sourceSelector = 14, screenGroup = "two-option", textSet = "keep-forget" },
  ["menu/give-up"] = { sourceSelector = 15, screenGroup = "two-option", textSet = "give-up" },
  ["menu/switch-or-flee"] = { sourceSelector = 16, screenGroup = "two-option", textSet = "switch-or-flee" },
  ["menu/switch-or-keep"] = { sourceSelector = 17, screenGroup = "two-option", textSet = "switch-or-keep" },
  ["menu/vs-recorder"] = { sourceSelector = 18, screenGroup = "vs-recorder", textSet = "vs-recorder" },
}

-- Source-selected battle menu assets. Physical member IDs are producer
-- inputs only; these records describe decoded resources and fixed sprite roles.
BattlePresentationSources.MENU_LAYOUT_RESOURCES = {
  frontier = {
    character = { archive = "NARC_a_0_0_7", memberId = 173, kind = "texture" },
    palette = { archive = "NARC_a_0_0_7", memberId = 349, kind = "palette" },
    tilemap = { archive = "NARC_a_0_0_7", memberId = 174, kind = "map" },
    touchPalette = { archive = "NARC_a_0_0_7", memberId = 350, kind = "palette" },
  },
  vsRecorder = {
    tilemap = { archive = "NARC_a_0_0_7", memberId = 40, kind = "map" },
  },
  bugContest = {
    character = { archive = "NARC_a_0_0_8", memberId = 343, kind = "texture" },
    palette = { archive = "NARC_a_0_0_8", memberId = 72, kind = "palette" },
    cell = { archive = "NARC_a_0_0_8", memberId = 344, kind = "cell" },
    animation = { archive = "NARC_a_0_0_8", memberId = 345, kind = "animation" },
  },
}

BattlePresentationSources.BUG_CONTEST_SPRITES = {
  sportBall = { x = 208, y = 16, palette = 5, animation = 0 },
  bugNet = { x = 88, y = 8, palette = 4, animation = 1 },
}

-- Retail battle-bag screen (battle_bag_menu.c BattleBagMenu_LoadBgGraphics):
-- character, screen, button-tilemap screen, and palette members of
-- NARC_a_0_7_7. Page offsets ride the BG position (page 0 at (0,0),
-- page 1 at (0x100,0), page 2 at (0,0x100)); the use-item page repaints
-- two tilemap rects with the pocket palette (retail palette slots 8-11).
-- Fonts print through the shared graphic/font bank; the user frame rides
-- the dialogue frame members exactly like field windows.
BattlePresentationSources.BAG_SCREEN = {
  archive = "NARC_a_0_7_7",
  character = 2,
  screen = 0,
  buttonScreen = 1,
  palette = 3,
  paletteBytes = 0x180,
  font = { archive = "NARC_graphic_font", member = 8 },
}

-- Retail battle-bag window templates and touchscreen hitboxes transcribed
-- from battle_menu_data.s (WindowTemplate is 8 bytes: bgId, left, top,
-- width, height, palette, baseTile u16; hitbox rects are 4 bytes:
-- top, bottom, left, right, terminated by 0xFF). Indices match the Handle
-- input orders exactly. Overlay 8 carries battle_menu_data.o.
BattlePresentationSources.BAG_WINDOWS = {
  cpu = "arm9",
  overlayId = 8,
  message = { address = 0x02225B90, count = 1 },
  useItem = { address = 0x02225B98, count = 4 },
  pocketMenu = { address = 0x02225BB8, count = 5 },
  itemList = { address = 0x02225C10, count = 26 },
  structBytes = 8,
}
BattlePresentationSources.BAG_HITBOXES = {
  cpu = "arm9",
  overlayId = 8,
  pocketMenu = { address = 0x02225B4C, count = 6 },
  itemList = { address = 0x02225B68, count = 9 },
  useItem = { address = 0x02225ADC, count = 2 },
  structBytes = 4,
}

-- Retail battle-bag item entry message ids (sBattleBagItemEntryMsgIds and
-- sBattleBagItemEntryQuantityMsgIds): name and quantity templates per
-- entry slot. Overlay 8 carries battle_menu_data.o; u32 LE each.
BattlePresentationSources.BAG_ITEM_ENTRY_IDS = {
  cpu = "arm9",
  overlayId = 8,
  name = { address = 0x02225BE0, count = 1 },
  quantity = { address = 0x02225BE4, count = 12 },
  structBytes = 4,
}

-- Retail battle-bag item icon spots (battle_bag_menu.c ShowPageSprites
-- family): six center-anchored list positions from sBattleBagItemListIconPos
-- (s32 LE pairs) with the two fixed sprite spots from ShowLastUsedItemIcon
-- (24,178) and ShowUseItemIcon (40,44). Overlay 8 carries
-- battle_menu_data.o. Sprites center on these spots (code_entry.c seats
-- its button sprites at hitbox midpoints through the same ManagedSprite
-- positioning).
BattlePresentationSources.BAG_ICON_POSITIONS = {
  cpu = "arm9",
  overlayId = 8,
  list = { address = 0x02225D74, count = 6 },
  lastUsed = { x = 24, y = 178 },
  useItem = { x = 40, y = 44 },
  structBytes = 8,
}

-- Retail catching-tutorial finger spots (battle_bag_menu.c
-- UpdateTutorialFinger reading sBattleBagTutorialFingerPos[page][0] and
-- sBattleBagTutorialFingerPosY[page][0]): three s32 LE pairs from
-- 0x02225D2C — pocket menu over the balls button, item list over the
-- first cell, use item over USE. Overlay 8 carries battle_menu_data.o.
BattlePresentationSources.BAG_TUTORIAL_FINGER = {
  cpu = "arm9",
  overlayId = 8,
  fingers = { address = 0x02225D2C, count = 3 },
  structBytes = 8,
}

-- Retail catching-tutorial finger art (battle_bag_menu.c
-- BattleFinger_LoadResources from NARC_a_1_6_4): character member 0,
-- palette member 1, cell member 2, animation member 3. The finger
-- centers on its per-page spot while the tutorial auto-plays.
BattlePresentationSources.BATTLE_FINGER = {
  archive = "NARC_a_1_6_4",
  character = 0,
  palette = 1,
  cell = 2,
  animation = 3,
}

-- Retail battle d-pad cursor art (battle_cursor.c
-- BattleCursor_LoadResources from NARC_a_0_0_8): character member 250,
-- palette member 80, cell member 251, animation member 252. Four corner
-- sprites (animations 0-3: top-left, top-right, bottom-left,
-- bottom-right) frame the focused cursor box while the cursor is
-- active; a fifth extra sprite stays hidden on the bag pages.
BattlePresentationSources.BATTLE_CURSOR = {
  archive = "NARC_a_0_0_8",
  character = 250,
  palette = 80,
  cell = 251,
  animation = 252,
}

-- Managed-sprite template slot order behind source sprite-reference
-- operands (manager, unused, then six resource identities). Nitro's
-- signed -1 resource ID means the sprite has no MCEL/MANM.
BattlePresentationSources.MANAGED_SPRITE_TEMPLATE_SLOTS =
  { "character", "palette", "cell", "animation", "multiCell", "multiAnimation" }

-- Sprite-loading input roles recorded under their manager slot and typed
-- identity so later templates and configured actions resolve them.
BattlePresentationSources.MANAGED_SPRITE_SLOT_BY_ROLE = {
  ["sprite-character"] = "character",
  ["sprite-palette"] = "palette",
  ["sprite-cell"] = "cell",
  ["sprite-animation"] = "animation",
}

-- Root display policy behind one feedback member: source
-- MoveAnim_GetDisplayFlags arms for the auxiliary archive members
-- (src/battle/battle_controller_opponent.c). Weather continuations,
-- nightmare, leech seed, wrap, fire spin, clamp, and sand tomb
-- suspend healthbar updates without battler G3 updates; magma storm
-- and whirlpool suspend with G3 updates; every other feedback member
-- (including follower entry/recall) changes neither. Runtime reads
-- only the two named booleans, never member IDs.
BattlePresentationSources.FEEDBACK_DISPLAY_POLICY = {
  [18] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [19] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [20] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [21] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [22] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [31] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [32] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [34] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [35] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [36] = { suspendHealthbarUpdates = true, updateBattlerG3 = true },
  [37] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [38] = { suspendHealthbarUpdates = true, updateBattlerG3 = true },
  [39] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
}

-- Retail battle-bag button faces (battle_bag_menu.c
-- BattleBagMenu_StoreButtonTilemaps cutting NARC_a_0_7_7 member 1,
-- BattleBagMenu_BuildButtonTilemap, BattleBagMenu_GetButtonPalette):
-- per-family atlas rects in tiles with per-frame strides, the pocket
-- icon overlay behind pocket buttons 0-3, and the staged
-- button/frame/bank inventory. Rest frames ride the staged page
-- raster; press frames 1-2 and disabled frame 3 repaint over it.
-- Banks mirror GetButtonPalette: pockets 0, last-used 3, cancels and
-- steppers 2, item cells and USE the pocket bank (pocket + 8), frame 3
-- always bank 5.
BattlePresentationSources.BAG_BUTTON_FACES = {
  archive = "NARC_a_0_7_7",
  character = 2,
  atlasScreen = 1,
  palette = 3,
  families = {
    pocket = {
      buttons = { 0, 1, 2, 3 },
      source = { x = 0, y = 0 },
      w = 16,
      h = 9,
      frames = 3,
      strideY = 9,
      icons = true,
    },
    lastUsed = { buttons = { 4, 15 }, source = { x = 0, y = 27 }, w = 26, h = 5, frames = 4, strideY = 5 },
    cancel = { buttons = { 5, 14, 16 }, source = { x = 0, y = 57 }, w = 5, h = 5, frames = 3, strideX = 5 },
    item = { buttons = { 6, 7, 8, 9, 10, 11 }, source = { x = 16, y = 0 }, w = 16, h = 6, frames = 4, strideY = 6 },
    prevPage = { buttons = { 12 }, source = { x = 0, y = 47 }, w = 5, h = 5, frames = 4, strideX = 5 },
    nextPage = { buttons = { 13 }, source = { x = 0, y = 52 }, w = 5, h = 5, frames = 4, strideX = 5 },
  },
  icons = { source = { x = 20, y = 47 }, w = 4, h = 4, frames = 3, strideX = 4, strideY = 4, atX = 6, atY = 0 },
  staged = {
    { button = 0, frames = { 1, 2 }, banks = { 0 } },
    { button = 1, frames = { 1, 2 }, banks = { 0 } },
    { button = 2, frames = { 1, 2 }, banks = { 0 } },
    { button = 3, frames = { 1, 2 }, banks = { 0 } },
    { button = 4, frames = { 1, 2 }, banks = { 3 } },
    { button = 4, frames = { 3 }, banks = { 5 } },
    { button = 5, frames = { 1, 2 }, banks = { 2 } },
    { button = 6, frames = { 1, 2 }, banks = { 8, 9, 10, 11 } },
    { button = 6, frames = { 3 }, banks = { 5 } },
    { button = 7, frames = { 1, 2 }, banks = { 8, 9, 10, 11 } },
    { button = 7, frames = { 3 }, banks = { 5 } },
    { button = 8, frames = { 1, 2 }, banks = { 8, 9, 10, 11 } },
    { button = 8, frames = { 3 }, banks = { 5 } },
    { button = 9, frames = { 1, 2 }, banks = { 8, 9, 10, 11 } },
    { button = 9, frames = { 3 }, banks = { 5 } },
    { button = 10, frames = { 1, 2 }, banks = { 8, 9, 10, 11 } },
    { button = 10, frames = { 3 }, banks = { 5 } },
    { button = 11, frames = { 1, 2 }, banks = { 8, 9, 10, 11 } },
    { button = 11, frames = { 3 }, banks = { 5 } },
    { button = 12, frames = { 1, 2 }, banks = { 2 } },
    { button = 12, frames = { 3 }, banks = { 5 } },
    { button = 13, frames = { 1, 2 }, banks = { 2 } },
    { button = 13, frames = { 3 }, banks = { 5 } },
    { button = 14, frames = { 1, 2 }, banks = { 2 } },
    { button = 15, frames = { 1, 2 }, banks = { 8, 9, 10, 11 } },
    { button = 16, frames = { 1, 2 }, banks = { 2 } },
  },
}

-- BallThrow loads four G2D resources selected by BallAnim_GetSpriteResource
-- from sBallSpriteResources in battle_anim_data.s.  The table is indexed by
-- ballId - 1 for IDs 1..24; each family advances its member IDs by the
-- source stride shown here.
BattlePresentationSources.PARTY_SCREEN = {
  -- Retail battle-party screen (battle_party_menu.c
  -- BattlePartyMenu_LoadBgGraphics): character member 22 loads to
  -- SUB_BG layer 3, button-tilemap screen members 20 (small buttons)
  -- and 21 (large buttons) are cut into per-frame tilemaps by
  -- StoreButtonTilemaps/StoreLargeButtonTilemaps, and palette member 23
  -- loads the full 256-color SUB_BG palette (0x200 bytes). Page pairs
  -- below transcribe sBattlePartyPageScreenFiles in page order
  -- (party-list, mon-menu, summary, check-moves, move-detail,
  -- restore-pp, learn-move, forget-move, learn-move-contest,
  -- forget-move-contest); LoadPageTilemaps loads each pair to layers 6
  -- and 7. Fonts print through the shared graphic/font bank staged by
  -- TEXT_PALETTES.party; the user frame rides the dialogue frame
  -- members exactly like field windows.
  archive = "NARC_a_0_7_1",
  character = 22,
  buttonSmallScreen = 20,
  buttonLargeScreen = 21,
  palette = 23,
  paletteBytes = 0x200,
  font = { archive = "NARC_graphic_font", member = 7 },
  pages = {
    { key = "party:page/party-list", screens = { 1, 0 } },
    { key = "party:page/mon-menu", screens = { 19, 18 } },
    { key = "party:page/summary", screens = { 5, 4 } },
    { key = "party:page/check-moves", screens = { 3, 2 } },
    { key = "party:page/move-detail", screens = { 7, 6 } },
    { key = "party:page/restore-pp", screens = { 9, 8 } },
    { key = "party:page/learn-move", screens = { 11, 10 } },
    { key = "party:page/forget-move", screens = { 15, 14 } },
    { key = "party:page/learn-move-contest", screens = { 13, 12 } },
    { key = "party:page/forget-move-contest", screens = { 17, 16 } },
  },
}

local ballPictureKeys = {
  "MASTER_BALL",
  "ULTRA_BALL",
  "GREAT_BALL",
  "POKE_BALL",
  "SAFARI_BALL",
  "NET_BALL",
  "DIVE_BALL",
  "NEST_BALL",
  "REPEAT_BALL",
  "TIMER_BALL",
  "LUXURY_BALL",
  "PREMIER_BALL",
  "DUSK_BALL",
  "HEAL_BALL",
  "QUICK_BALL",
  "CHERISH_BALL",
  "FAST_BALL",
  "LEVEL_BALL",
  "LURE_BALL",
  "HEAVY_BALL",
  "LOVE_BALL",
  "FRIEND_BALL",
  "MOON_BALL",
  "SPORT_BALL",
}
local ballPictures = {}
for ballId, itemKey in ipairs(ballPictureKeys) do
  local resourceBase = 259 + (ballId - 1) * 3
  ballPictures[itemKey] = {
    ballId = ballId,
    animationMember = resourceBase,
    cellMember = resourceBase + 1,
    characterMember = resourceBase + 2,
    paletteMember = 83 + ballId - 1,
  }
end

-- Retail battle-party window templates transcribed from
-- asm/battle_menu_data.s (WindowTemplate is 8 bytes: bgId, left, top,
-- width, height, palette, baseTile u16). Counts follow
-- BattlePartyMenu_AddPageWindows exactly: 2 base windows plus 6
-- party-list, 4 mon-menu, 35 summary, 11 check-moves, 17 move-detail,
-- 5 restore-pp, 6 learn-move, 12 forget-move, and 7 contest-forget-move
-- page windows (the learn-move-contest page reuses the learn-move
-- templates per the shared AddPageWindows branch). Source order is the
-- AddWindow order the renderer replays.
BattlePresentationSources.PARTY_WINDOWS = {
  base = {
    { bg = 4, left = 2, top = 21, width = 22, height = 2, palette = 15, baseTile = 0x001F },
    { bg = 4, left = 2, top = 19, width = 27, height = 4, palette = 15, baseTile = 0x001F },
  },
  partyList = {
    { bg = 5, left = 0, top = 0, width = 15, height = 5, palette = 9, baseTile = 0x0085 },
    { bg = 5, left = 16, top = 1, width = 15, height = 5, palette = 9, baseTile = 0x00D0 },
    { bg = 5, left = 0, top = 6, width = 15, height = 5, palette = 9, baseTile = 0x011B },
    { bg = 5, left = 16, top = 7, width = 15, height = 5, palette = 9, baseTile = 0x0166 },
    { bg = 5, left = 0, top = 12, width = 15, height = 5, palette = 9, baseTile = 0x01B1 },
    { bg = 5, left = 16, top = 13, width = 15, height = 5, palette = 9, baseTile = 0x01FC },
  },
  monMenu = {
    { bg = 5, left = 10, top = 4, width = 12, height = 3, palette = 9, baseTile = 0x0001 },
    { bg = 5, left = 11, top = 12, width = 10, height = 3, palette = 9, baseTile = 0x0025 },
    { bg = 5, left = 1, top = 20, width = 11, height = 3, palette = 9, baseTile = 0x0043 },
    { bg = 5, left = 14, top = 20, width = 11, height = 3, palette = 9, baseTile = 0x0064 },
  },
  summary = {
    { bg = 5, left = 5, top = 1, width = 9, height = 2, palette = 13, baseTile = 0x0125 },
    { bg = 5, left = 1, top = 9, width = 11, height = 2, palette = 13, baseTile = 0x0149 },
    { bg = 5, left = 1, top = 11, width = 18, height = 4, palette = 13, baseTile = 0x015F },
    { bg = 5, left = 4, top = 16, width = 12, height = 2, palette = 13, baseTile = 0x01A7 },
    { bg = 5, left = 24, top = 4, width = 7, height = 2, palette = 13, baseTile = 0x01BF },
    { bg = 5, left = 28, top = 7, width = 3, height = 2, palette = 13, baseTile = 0x01CD },
    { bg = 5, left = 28, top = 9, width = 3, height = 2, palette = 13, baseTile = 0x01D3 },
    { bg = 5, left = 28, top = 15, width = 3, height = 2, palette = 13, baseTile = 0x01D9 },
    { bg = 5, left = 28, top = 11, width = 3, height = 2, palette = 13, baseTile = 0x01DF },
    { bg = 5, left = 28, top = 13, width = 3, height = 2, palette = 13, baseTile = 0x01E5 },
    { bg = 5, left = 25, top = 6, width = 6, height = 1, palette = 9, baseTile = 0x01EB },
    { bg = 5, left = 5, top = 4, width = 3, height = 2, palette = 13, baseTile = 0x01F1 },
    { bg = 5, left = 13, top = 6, width = 6, height = 2, palette = 13, baseTile = 0x01F7 },
    { bg = 5, left = 21, top = 4, width = 2, height = 2, palette = 13, baseTile = 0x0085 },
    { bg = 5, left = 21, top = 7, width = 6, height = 2, palette = 13, baseTile = 0x0089 },
    { bg = 5, left = 21, top = 9, width = 6, height = 2, palette = 13, baseTile = 0x0095 },
    { bg = 5, left = 21, top = 15, width = 6, height = 2, palette = 13, baseTile = 0x00A1 },
    { bg = 5, left = 21, top = 11, width = 6, height = 2, palette = 13, baseTile = 0x00AD },
    { bg = 5, left = 21, top = 13, width = 6, height = 2, palette = 13, baseTile = 0x00B9 },
    { bg = 5, left = 1, top = 4, width = 4, height = 2, palette = 13, baseTile = 0x00C5 },
    { bg = 5, left = 1, top = 6, width = 11, height = 2, palette = 13, baseTile = 0x00CD },
    { bg = 5, left = 13, top = 20, width = 11, height = 3, palette = 9, baseTile = 0x00E3 },
    { bg = 5, left = 5, top = 1, width = 9, height = 2, palette = 13, baseTile = 0x0137 },
    { bg = 5, left = 1, top = 9, width = 11, height = 2, palette = 13, baseTile = 0x0261 },
    { bg = 5, left = 1, top = 11, width = 18, height = 4, palette = 13, baseTile = 0x0277 },
    { bg = 5, left = 4, top = 16, width = 12, height = 2, palette = 13, baseTile = 0x02BF },
    { bg = 5, left = 24, top = 4, width = 7, height = 2, palette = 13, baseTile = 0x02D7 },
    { bg = 5, left = 28, top = 7, width = 3, height = 2, palette = 13, baseTile = 0x02E5 },
    { bg = 5, left = 28, top = 9, width = 3, height = 2, palette = 13, baseTile = 0x02EB },
    { bg = 5, left = 28, top = 15, width = 3, height = 2, palette = 13, baseTile = 0x02F1 },
    { bg = 5, left = 28, top = 11, width = 3, height = 2, palette = 13, baseTile = 0x02F7 },
    { bg = 5, left = 28, top = 13, width = 3, height = 2, palette = 13, baseTile = 0x02FD },
    { bg = 5, left = 25, top = 6, width = 6, height = 1, palette = 9, baseTile = 0x0303 },
    { bg = 5, left = 5, top = 4, width = 3, height = 2, palette = 13, baseTile = 0x0309 },
    { bg = 5, left = 13, top = 6, width = 6, height = 2, palette = 13, baseTile = 0x030F },
  },
  checkMoves = {
    { bg = 5, left = 5, top = 1, width = 9, height = 2, palette = 13, baseTile = 0x0125 },
    { bg = 5, left = 1, top = 6, width = 14, height = 5, palette = 9, baseTile = 0x0149 },
    { bg = 5, left = 17, top = 6, width = 14, height = 5, palette = 9, baseTile = 0x018F },
    { bg = 5, left = 1, top = 12, width = 14, height = 5, palette = 9, baseTile = 0x01D5 },
    { bg = 5, left = 17, top = 12, width = 14, height = 5, palette = 9, baseTile = 0x021B },
    { bg = 5, left = 13, top = 20, width = 11, height = 3, palette = 9, baseTile = 0x0104 },
    { bg = 5, left = 5, top = 1, width = 9, height = 2, palette = 13, baseTile = 0x0137 },
    { bg = 5, left = 1, top = 6, width = 14, height = 5, palette = 9, baseTile = 0x0261 },
    { bg = 5, left = 17, top = 6, width = 14, height = 5, palette = 9, baseTile = 0x02A7 },
    { bg = 5, left = 1, top = 12, width = 14, height = 5, palette = 9, baseTile = 0x02ED },
    { bg = 5, left = 17, top = 12, width = 14, height = 5, palette = 9, baseTile = 0x0333 },
  },
  moveDetail = {
    { bg = 4, left = 4, top = 5, width = 11, height = 2, palette = 13, baseTile = 0x009D },
    { bg = 4, left = 23, top = 5, width = 5, height = 2, palette = 13, baseTile = 0x00B7 },
    { bg = 4, left = 10, top = 16, width = 3, height = 2, palette = 13, baseTile = 0x00E1 },
    { bg = 4, left = 10, top = 13, width = 3, height = 2, palette = 13, baseTile = 0x00E7 },
    { bg = 4, left = 16, top = 8, width = 15, height = 10, palette = 13, baseTile = 0x00ED },
    { bg = 4, left = 6, top = 10, width = 8, height = 2, palette = 13, baseTile = 0x019B },
    { bg = 4, left = 5, top = 1, width = 9, height = 2, palette = 13, baseTile = 0x008B },
    { bg = 4, left = 20, top = 5, width = 2, height = 2, palette = 13, baseTile = 0x00B3 },
    { bg = 4, left = 1, top = 16, width = 8, height = 2, palette = 13, baseTile = 0x00C1 },
    { bg = 4, left = 1, top = 13, width = 8, height = 2, palette = 13, baseTile = 0x00D1 },
    { bg = 4, left = 1, top = 8, width = 12, height = 2, palette = 13, baseTile = 0x0183 },
    { bg = 4, left = 4, top = 5, width = 11, height = 2, palette = 13, baseTile = 0x01AB },
    { bg = 4, left = 23, top = 5, width = 5, height = 2, palette = 13, baseTile = 0x01C1 },
    { bg = 4, left = 10, top = 16, width = 3, height = 2, palette = 13, baseTile = 0x01CB },
    { bg = 4, left = 10, top = 13, width = 3, height = 2, palette = 13, baseTile = 0x01D1 },
    { bg = 4, left = 16, top = 8, width = 15, height = 10, palette = 13, baseTile = 0x01D7 },
    { bg = 4, left = 6, top = 10, width = 8, height = 2, palette = 13, baseTile = 0x026D },
  },
  restorePP = {
    { bg = 4, left = 5, top = 1, width = 9, height = 2, palette = 13, baseTile = 0x008B },
    { bg = 4, left = 1, top = 6, width = 14, height = 5, palette = 9, baseTile = 0x009D },
    { bg = 4, left = 17, top = 6, width = 14, height = 5, palette = 9, baseTile = 0x00E3 },
    { bg = 4, left = 1, top = 12, width = 14, height = 5, palette = 9, baseTile = 0x0129 },
    { bg = 4, left = 17, top = 12, width = 14, height = 5, palette = 9, baseTile = 0x016F },
  },
  learnMove = {
    { bg = 4, left = 5, top = 1, width = 9, height = 2, palette = 13, baseTile = 0x0085 },
    { bg = 4, left = 1, top = 6, width = 14, height = 5, palette = 9, baseTile = 0x0097 },
    { bg = 4, left = 17, top = 6, width = 14, height = 5, palette = 9, baseTile = 0x00DD },
    { bg = 4, left = 1, top = 12, width = 14, height = 5, palette = 9, baseTile = 0x0123 },
    { bg = 4, left = 17, top = 12, width = 14, height = 5, palette = 9, baseTile = 0x0169 },
    { bg = 4, left = 9, top = 18, width = 14, height = 5, palette = 9, baseTile = 0x01AF },
  },
  forgetMove = {
    { bg = 5, left = 5, top = 1, width = 9, height = 2, palette = 13, baseTile = 0x0001 },
    { bg = 5, left = 4, top = 5, width = 11, height = 2, palette = 13, baseTile = 0x0013 },
    { bg = 5, left = 20, top = 5, width = 2, height = 2, palette = 13, baseTile = 0x0029 },
    { bg = 5, left = 23, top = 5, width = 5, height = 2, palette = 13, baseTile = 0x002D },
    { bg = 5, left = 1, top = 16, width = 8, height = 2, palette = 13, baseTile = 0x005B },
    { bg = 5, left = 1, top = 13, width = 8, height = 2, palette = 13, baseTile = 0x006B },
    { bg = 5, left = 10, top = 16, width = 3, height = 2, palette = 13, baseTile = 0x007B },
    { bg = 5, left = 10, top = 13, width = 3, height = 2, palette = 13, baseTile = 0x0081 },
    { bg = 5, left = 16, top = 8, width = 15, height = 10, palette = 13, baseTile = 0x0087 },
    { bg = 5, left = 1, top = 8, width = 12, height = 2, palette = 13, baseTile = 0x011D },
    { bg = 5, left = 6, top = 10, width = 8, height = 2, palette = 13, baseTile = 0x0135 },
    { bg = 5, left = 7, top = 20, width = 12, height = 3, palette = 9, baseTile = 0x0037 },
  },
  contestForgetMove = {
    { bg = 5, left = 5, top = 1, width = 9, height = 2, palette = 13, baseTile = 0x0001 },
    { bg = 5, left = 4, top = 8, width = 11, height = 2, palette = 13, baseTile = 0x0013 },
    { bg = 5, left = 20, top = 8, width = 2, height = 2, palette = 13, baseTile = 0x0029 },
    { bg = 5, left = 23, top = 8, width = 5, height = 2, palette = 13, baseTile = 0x002D },
    { bg = 5, left = 2, top = 11, width = 12, height = 2, palette = 13, baseTile = 0x0145 },
    { bg = 5, left = 16, top = 11, width = 15, height = 6, palette = 13, baseTile = 0x015D },
    { bg = 5, left = 7, top = 20, width = 12, height = 3, palette = 9, baseTile = 0x0037 },
  },
}

-- Retail battle-party touchscreen hitboxes transcribed from
-- battle_party_menu.c in source order (rects are top, bottom, left,
-- right bytes; each table ends in TOUCHSCREEN_RECTLIST_END, omitted
-- here, as is the trailing cancel rect the Handle input orders exclude
-- from their DEFINE_GET_PAGE_INPUT counts). Counts follow the page
-- input orders exactly: party-list 6, mon-menu 3, summary 3,
-- check-moves 7, move-detail 4, restore-pp 4, learn-move 6, forget-move
-- 2. The contest learn/forget pages carry no hitbox table of their own:
-- both view modes funnel through HandleLearnMoveInput and
-- HandleForgetMoveInput, so no contest key is staged here.
BattlePresentationSources.PARTY_HITBOXES = {
  partyList = {
    { top = 0, bottom = 47, left = 0, right = 127 },
    { top = 8, bottom = 55, left = 128, right = 255 },
    { top = 48, bottom = 95, left = 0, right = 127 },
    { top = 56, bottom = 103, left = 128, right = 255 },
    { top = 96, bottom = 143, left = 0, right = 127 },
    { top = 104, bottom = 151, left = 128, right = 255 },
  },
  monMenu = {
    { top = 8, bottom = 143, left = 8, right = 247 },
    { top = 152, bottom = 191, left = 0, right = 103 },
    { top = 152, bottom = 191, left = 104, right = 207 },
  },
  summary = {
    { top = 152, bottom = 191, left = 0, right = 39 },
    { top = 152, bottom = 191, left = 40, right = 79 },
    { top = 152, bottom = 191, left = 96, right = 199 },
  },
  checkMoves = {
    { top = 48, bottom = 95, left = 0, right = 127 },
    { top = 48, bottom = 95, left = 128, right = 255 },
    { top = 96, bottom = 143, left = 0, right = 127 },
    { top = 96, bottom = 143, left = 128, right = 255 },
    { top = 152, bottom = 191, left = 0, right = 39 },
    { top = 152, bottom = 191, left = 40, right = 79 },
    { top = 152, bottom = 191, left = 96, right = 199 },
  },
  moveDetail = {
    { top = 152, bottom = 167, left = 88, right = 127 },
    { top = 152, bottom = 167, left = 128, right = 167 },
    { top = 168, bottom = 183, left = 88, right = 127 },
    { top = 168, bottom = 183, left = 128, right = 167 },
  },
  restorePP = {
    { top = 48, bottom = 95, left = 0, right = 127 },
    { top = 48, bottom = 95, left = 128, right = 255 },
    { top = 96, bottom = 143, left = 0, right = 127 },
    { top = 96, bottom = 143, left = 128, right = 255 },
  },
  learnMove = {
    { top = 48, bottom = 95, left = 0, right = 127 },
    { top = 48, bottom = 95, left = 128, right = 255 },
    { top = 96, bottom = 143, left = 0, right = 127 },
    { top = 96, bottom = 143, left = 128, right = 255 },
    { top = 144, bottom = 191, left = 64, right = 191 },
    { top = 0, bottom = 39, left = 184, right = 255 },
  },
  forgetMove = {
    { top = 152, bottom = 191, left = 0, right = 207 },
    { top = 0, bottom = 39, left = 184, right = 255 },
  },
}

-- Retail battle-party button rects transcribed from
-- asm/battle_menu_data.s gBattlePartyButtonRects: 34 entries of
-- {x, y, w, h} tile units in BattlePartyButton order (buttons 0-5 mon
-- slots, 6 cancel, 7 shift, 8-11 menu, 12 prev-mon, 13 next-mon, 14-17
-- move, 18 view-toggle, 19-22 restore-pp move, 23-26 learn-move,
-- 27 new-move, 28-29 forget, 30-33 move-tab). DrawButton repaints the
-- named rect through BuildButtonTilemap.
BattlePresentationSources.PARTY_BUTTON_RECTS = {
  { x = 0, y = 0, w = 16, h = 6 },
  { x = 16, y = 1, w = 16, h = 6 },
  { x = 0, y = 6, w = 16, h = 6 },
  { x = 16, y = 7, w = 16, h = 6 },
  { x = 0, y = 12, w = 16, h = 6 },
  { x = 16, y = 13, w = 16, h = 6 },
  { x = 27, y = 19, w = 5, h = 5 },
  { x = 1, y = 1, w = 30, h = 17 },
  { x = 0, y = 19, w = 13, h = 5 },
  { x = 12, y = 19, w = 13, h = 5 },
  { x = 13, y = 19, w = 13, h = 5 },
  { x = 12, y = 19, w = 13, h = 5 },
  { x = 0, y = 19, w = 5, h = 5 },
  { x = 5, y = 19, w = 5, h = 5 },
  { x = 0, y = 6, w = 16, h = 6 },
  { x = 16, y = 6, w = 16, h = 6 },
  { x = 0, y = 12, w = 16, h = 6 },
  { x = 16, y = 12, w = 16, h = 6 },
  { x = 23, y = 0, w = 9, h = 4 },
  { x = 0, y = 6, w = 16, h = 6 },
  { x = 16, y = 6, w = 16, h = 6 },
  { x = 0, y = 12, w = 16, h = 6 },
  { x = 16, y = 12, w = 16, h = 6 },
  { x = 0, y = 6, w = 16, h = 6 },
  { x = 16, y = 6, w = 16, h = 6 },
  { x = 0, y = 12, w = 16, h = 6 },
  { x = 16, y = 12, w = 16, h = 6 },
  { x = 8, y = 18, w = 16, h = 6 },
  { x = 0, y = 19, w = 26, h = 5 },
  { x = 0, y = 19, w = 26, h = 5 },
  { x = 11, y = 19, w = 5, h = 2 },
  { x = 16, y = 19, w = 5, h = 2 },
  { x = 11, y = 21, w = 5, h = 2 },
  { x = 16, y = 21, w = 5, h = 2 },
}

-- Retail battle-party d-pad cursor boxes transcribed from
-- asm/battle_menu_data.s gBattlePartyPageCursorBoxes for pages 0-7.
-- Each box is {left, top, right, bottom} pixel edges plus the
-- up/down/left/right neighbor indices. Retail names the edge fields
-- width/height, but BattleDpadCursor_SetBoxes feeds them to
-- BattleCursor_SetRect as right/bottom edges, so the staged names say
-- what the values are. A neighbor at or above 0x80 links back through
-- BattleDpadCursor_HasReturnLink instead of moving. Pages 8/9 carry no
-- box table of their own: gBattlePartyPageCursorBoxes points them at
-- the page-6 and page-7 tables, so they alias below instead of
-- duplicating.
BattlePresentationSources.PARTY_CURSOR_BOXES = {
  partyList = {
    { left = 8, top = 8, right = 120, bottom = 40, up = 6, down = 2, leftNeighbor = 6, rightNeighbor = 1 },
    { left = 136, top = 16, right = 248, bottom = 48, up = 4, down = 3, leftNeighbor = 0, rightNeighbor = 2 },
    { left = 8, top = 56, right = 120, bottom = 88, up = 0, down = 4, leftNeighbor = 1, rightNeighbor = 3 },
    { left = 136, top = 64, right = 248, bottom = 96, up = 1, down = 5, leftNeighbor = 2, rightNeighbor = 4 },
    { left = 8, top = 104, right = 120, bottom = 136, up = 2, down = 1, leftNeighbor = 3, rightNeighbor = 5 },
    { left = 136, top = 112, right = 248, bottom = 144, up = 3, down = 6, leftNeighbor = 4, rightNeighbor = 6 },
    { left = 224, top = 160, right = 248, bottom = 184, up = 5, down = 0, leftNeighbor = 5, rightNeighbor = 0 },
  },
  monMenu = {
    { left = 16, top = 16, right = 240, bottom = 136, up = 0, down = 129, leftNeighbor = 0, rightNeighbor = 0 },
    { left = 8, top = 160, right = 96, bottom = 184, up = 0, down = 1, leftNeighbor = 1, rightNeighbor = 2 },
    { left = 112, top = 160, right = 200, bottom = 184, up = 0, down = 2, leftNeighbor = 1, rightNeighbor = 3 },
    { left = 224, top = 160, right = 248, bottom = 184, up = 0, down = 3, leftNeighbor = 2, rightNeighbor = 3 },
  },
  summary = {
    { left = 8, top = 160, right = 32, bottom = 184, up = 0, down = 0, leftNeighbor = 0, rightNeighbor = 1 },
    { left = 48, top = 160, right = 72, bottom = 184, up = 1, down = 1, leftNeighbor = 0, rightNeighbor = 2 },
    { left = 104, top = 160, right = 192, bottom = 184, up = 2, down = 2, leftNeighbor = 1, rightNeighbor = 3 },
    { left = 224, top = 160, right = 248, bottom = 184, up = 3, down = 3, leftNeighbor = 2, rightNeighbor = 3 },
  },
  checkMoves = {
    { left = 8, top = 56, right = 120, bottom = 88, up = 0, down = 2, leftNeighbor = 0, rightNeighbor = 1 },
    { left = 136, top = 56, right = 248, bottom = 88, up = 1, down = 3, leftNeighbor = 0, rightNeighbor = 1 },
    { left = 8, top = 104, right = 120, bottom = 136, up = 0, down = 132, leftNeighbor = 2, rightNeighbor = 3 },
    { left = 136, top = 104, right = 248, bottom = 136, up = 1, down = 135, leftNeighbor = 2, rightNeighbor = 3 },
    { left = 8, top = 160, right = 32, bottom = 184, up = 2, down = 4, leftNeighbor = 4, rightNeighbor = 5 },
    { left = 48, top = 160, right = 72, bottom = 184, up = 2, down = 5, leftNeighbor = 4, rightNeighbor = 6 },
    { left = 104, top = 160, right = 192, bottom = 184, up = 3, down = 6, leftNeighbor = 5, rightNeighbor = 7 },
    { left = 224, top = 160, right = 248, bottom = 184, up = 3, down = 7, leftNeighbor = 6, rightNeighbor = 7 },
  },
  moveDetail = {
    { left = 92, top = 157, right = 124, bottom = 165, up = 0, down = 2, leftNeighbor = 0, rightNeighbor = 1 },
    { left = 132, top = 157, right = 164, bottom = 165, up = 1, down = 3, leftNeighbor = 0, rightNeighbor = 4 },
    { left = 92, top = 173, right = 124, bottom = 181, up = 0, down = 2, leftNeighbor = 2, rightNeighbor = 3 },
    { left = 132, top = 173, right = 164, bottom = 181, up = 1, down = 3, leftNeighbor = 2, rightNeighbor = 4 },
    { left = 224, top = 160, right = 248, bottom = 184, up = 4, down = 4, leftNeighbor = 131, rightNeighbor = 4 },
  },
  restorePP = {
    { left = 8, top = 56, right = 120, bottom = 88, up = 0, down = 2, leftNeighbor = 0, rightNeighbor = 1 },
    { left = 136, top = 56, right = 248, bottom = 88, up = 1, down = 3, leftNeighbor = 0, rightNeighbor = 1 },
    { left = 8, top = 104, right = 120, bottom = 136, up = 0, down = 4, leftNeighbor = 2, rightNeighbor = 3 },
    { left = 136, top = 104, right = 248, bottom = 136, up = 1, down = 4, leftNeighbor = 2, rightNeighbor = 3 },
    { left = 224, top = 160, right = 248, bottom = 184, up = 131, down = 4, leftNeighbor = 4, rightNeighbor = 4 },
  },
  learnMove = {
    { left = 8, top = 56, right = 120, bottom = 88, up = 5, down = 2, leftNeighbor = 0, rightNeighbor = 1 },
    { left = 136, top = 56, right = 248, bottom = 88, up = 5, down = 3, leftNeighbor = 0, rightNeighbor = 1 },
    { left = 8, top = 104, right = 120, bottom = 136, up = 0, down = 4, leftNeighbor = 2, rightNeighbor = 3 },
    { left = 136, top = 104, right = 248, bottom = 136, up = 1, down = 6, leftNeighbor = 2, rightNeighbor = 3 },
    { left = 72, top = 152, right = 184, bottom = 184, up = 2, down = 4, leftNeighbor = 4, rightNeighbor = 6 },
    { left = 192, top = 8, right = 248, bottom = 24, up = 5, down = 129, leftNeighbor = 0, rightNeighbor = 5 },
    { left = 224, top = 160, right = 248, bottom = 184, up = 3, down = 6, leftNeighbor = 4, rightNeighbor = 6 },
  },
  forgetMove = {
    { left = 8, top = 160, right = 200, bottom = 184, up = 1, down = 0, leftNeighbor = 0, rightNeighbor = 2 },
    { left = 192, top = 8, right = 248, bottom = 24, up = 1, down = 130, leftNeighbor = 0, rightNeighbor = 1 },
    { left = 224, top = 160, right = 248, bottom = 184, up = 1, down = 2, leftNeighbor = 0, rightNeighbor = 2 },
  },
}
-- The contest learn/forget pages reuse the learn-move and forget-move
-- cursor tables through gBattlePartyPageCursorBoxes. The aliases share
-- the staged tables above; no box is transcribed twice.
BattlePresentationSources.PARTY_CURSOR_BOXES.learnMoveContest = BattlePresentationSources.PARTY_CURSOR_BOXES.learnMove
BattlePresentationSources.PARTY_CURSOR_BOXES.forgetMoveContest = BattlePresentationSources.PARTY_CURSOR_BOXES.forgetMove

-- Retail battle-party sprite icon positions transcribed from
-- asm/battle_menu_data.s BattlePartyMenuPos pairs (x, y i32 LE) and the
-- fixed Show*Sprites anchors in battle_party_menu.c. The per-page icon
-- lists ride the ShowSpriteAt calls: list mon/status icons from
-- ShowPartyListSprites, type icons from ShowMonTypeIcons per page, and
-- move-type icons from ShowMoveTypeIcons/ShowMoveContestTypeIcons (the
-- learn-move list carries the fifth new-move spot at (88, 176) behind
-- menu->context->move). The fixed anchors are the literal ShowSpriteAt
-- coordinates: the mon icon at (24, 12) on every detail page, the mon
-- menu at (128, 72), the summary held item at (20, 132), the selected
-- move at (136, 48) on move-detail/forget-move but (136, 72) on the
-- contest forget page behind its condition markers, the damage category
-- at (24, 88), and the held-item (+8, +8) and capsule (+16, +8) deltas
-- the list, menu, and detail pages all apply to the mon icon spot.
BattlePresentationSources.PARTY_SPRITE_POSITIONS = {
  listIcons = {
    { x = 16, y = 16 },
    { x = 144, y = 24 },
    { x = 16, y = 64 },
    { x = 144, y = 72 },
    { x = 16, y = 112 },
    { x = 144, y = 120 },
  },
  listStatusIcons = {
    { x = 28, y = 40 },
    { x = 156, y = 48 },
    { x = 28, y = 88 },
    { x = 156, y = 96 },
    { x = 28, y = 136 },
    { x = 156, y = 144 },
  },
  summaryTypes = {
    { x = 130, y = 16 },
    { x = 164, y = 16 },
  },
  checkMovesTypes = {
    { x = 130, y = 16 },
    { x = 164, y = 16 },
  },
  checkMovesMoves = {
    { x = 24, y = 80 },
    { x = 152, y = 80 },
    { x = 24, y = 128 },
    { x = 152, y = 128 },
  },
  moveDetailTypes = {
    { x = 130, y = 16 },
    { x = 164, y = 16 },
  },
  learnMoveTypes = {
    { x = 130, y = 16 },
    { x = 164, y = 16 },
  },
  learnMoveMoves = {
    { x = 24, y = 80 },
    { x = 152, y = 80 },
    { x = 24, y = 128 },
    { x = 152, y = 128 },
    { x = 88, y = 176 },
  },
  forgetMoveTypes = {
    { x = 130, y = 16 },
    { x = 164, y = 16 },
  },
  fixed = {
    monIcon = { x = 24, y = 12 },
    statusIcon = { x = 198, y = 20 },
    monMenuIcon = { x = 128, y = 72 },
    summaryHeldItem = { x = 20, y = 132 },
    moveDetailMoveIcon = { x = 136, y = 48 },
    contestMoveIcon = { x = 136, y = 72 },
    categoryIcon = { x = 24, y = 88 },
    heldItemDelta = { x = 8, y = 8 },
    capsuleDelta = { x = 16, y = 8 },
  },
}
-- Retail battle-party button faces (battle_party_menu.c
-- StoreButtonTilemaps/StoreLargeButtonTilemaps cutting the member-20
-- small-button and member-21 large-button tilemap atlases,
-- GetButtonTilemap, BuildButtonTilemap): per-frame atlas rects in tiles
-- with the mon family carrying a partner variant at x + 16. Buttons
-- follow the BattlePartyButton order (0-5 mon slots, 6 cancel, 7 shift,
-- 8-11 menu, 12 prev-mon, 13 next-mon, 14-17 move, 18 view-toggle,
-- 19-22 restore-pp move, 23-26 learn-move, 27 new-move, 28-29 forget,
-- 30-33 move-tab). Rest, press, and disabled frames repaint over the
-- staged page raster; the egg/fainted/partner/new-move palette
-- overrides in BuildButtonTilemap stay runtime-applied.
BattlePresentationSources.PARTY_BUTTON_FACES = {
  small = { archive = "NARC_a_0_7_1", member = 20, kind = "map" },
  large = { archive = "NARC_a_0_7_1", member = 21, kind = "map" },
  families = {
    mon = {
      atlas = "small",
      w = 16,
      h = 6,
      frames = { { x = 0, y = 0 }, { x = 0, y = 6 }, { x = 0, y = 12 }, { x = 0, y = 18 } },
      partnerFrames = { { x = 16, y = 0 }, { x = 16, y = 6 }, { x = 16, y = 12 }, { x = 16, y = 18 } },
      buttons = { 0, 1, 2, 3, 4, 5 },
    },
    menu = {
      atlas = "small",
      w = 13,
      h = 5,
      frames = { { x = 0, y = 39 }, { x = 0, y = 44 }, { x = 13, y = 39 }, { x = 13, y = 44 } },
      buttons = { 8, 9, 10, 11 },
    },
    prevMon = {
      atlas = "small",
      w = 5,
      h = 5,
      frames = { { x = 0, y = 49 }, { x = 5, y = 49 }, { x = 10, y = 49 }, { x = 15, y = 49 } },
      buttons = { 12 },
    },
    nextMon = {
      atlas = "small",
      w = 5,
      h = 5,
      frames = { { x = 0, y = 54 }, { x = 5, y = 54 }, { x = 10, y = 54 }, { x = 15, y = 54 } },
      buttons = { 13 },
    },
    cancel = {
      atlas = "small",
      w = 5,
      h = 5,
      frames = { { x = 26, y = 24 }, { x = 26, y = 29 }, { x = 26, y = 34 }, { x = 26, y = 39 } },
      buttons = { 6 },
    },
    forget = {
      atlas = "small",
      w = 26,
      h = 5,
      frames = { { x = 0, y = 24 }, { x = 0, y = 29 }, { x = 0, y = 34 } },
      buttons = { 28, 29 },
    },
    viewToggle = {
      atlas = "small",
      w = 9,
      h = 4,
      frames = { { x = 20, y = 49 }, { x = 20, y = 53 }, { x = 20, y = 57 } },
      buttons = { 18 },
    },
    moveTab = {
      atlas = "small",
      w = 5,
      h = 2,
      frames = { { x = 0, y = 59 }, { x = 5, y = 59 }, { x = 10, y = 59 } },
      buttons = { 30, 31, 32, 33 },
    },
    shift = {
      atlas = "large",
      w = 30,
      h = 17,
      frames = { { x = 0, y = 0 }, { x = 0, y = 17 }, { x = 0, y = 34 } },
      buttons = { 7 },
    },
    move = {
      atlas = "large",
      w = 16,
      h = 6,
      frames = { { x = 0, y = 51 }, { x = 16, y = 51 }, { x = 0, y = 57 }, { x = 16, y = 57 } },
      buttons = { 14, 15, 16, 17, 19, 20, 21, 22, 23, 24, 25, 26, 27 },
    },
  },
  staged = {
    { button = 0, frames = { 0, 1, 2, 3 }, variants = { "self", "partner" } },
    { button = 1, frames = { 0, 1, 2, 3 }, variants = { "self", "partner" } },
    { button = 2, frames = { 0, 1, 2, 3 }, variants = { "self", "partner" } },
    { button = 3, frames = { 0, 1, 2, 3 }, variants = { "self", "partner" } },
    { button = 4, frames = { 0, 1, 2, 3 }, variants = { "self", "partner" } },
    { button = 5, frames = { 0, 1, 2, 3 }, variants = { "self", "partner" } },
    { button = 6, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 7, frames = { 0, 1, 2 }, variants = { "self" } },
    { button = 8, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 9, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 10, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 11, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 12, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 13, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 14, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 15, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 16, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 17, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 18, frames = { 0, 1, 2 }, variants = { "self" } },
    { button = 19, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 20, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 21, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 22, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 23, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 24, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 25, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 26, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 27, frames = { 0, 1, 2, 3 }, variants = { "self" } },
    { button = 28, frames = { 0, 1, 2 }, variants = { "self" } },
    { button = 29, frames = { 0, 1, 2 }, variants = { "self" } },
    { button = 30, frames = { 0, 1, 2 }, variants = { "self" } },
    { button = 31, frames = { 0, 1, 2 }, variants = { "self" } },
    { button = 32, frames = { 0, 1, 2 }, variants = { "self" } },
    { button = 33, frames = { 0, 1, 2 }, variants = { "self" } },
  },
}

BattlePresentationSources.BALL_PICTURES = {
  archive = "NARC_a_0_0_8",
  source = {
    symbol = "BallAnim_GetSpriteResource",
    table = "sBallSpriteResources",
    index = "BallAnim_GetBallTableIndex(ballId)",
  },
  -- Each ball's animation member carries two source sequences: the throw
  -- cycle the sprite ticks while it arcs, and the opening animation
  -- BallThrow switches to when the ball lands (its cells and their
  -- durations stage with the ball).
  memberOffsets = {
    animation = 0,
    cell = 1,
    character = 2,
    palette = 0,
  },
  entries = ballPictures,
  -- sBallColors in the overlay-12 data (battle_controller_opponent.c): one
  -- BGR555 word per ball id 0..24, the Pokepic palette-fade target of the
  -- recall and send-out. The address is the retail overlay-12 symbol.
  fadeColors = { cpu = "arm9", overlayId = 12, address = 0x0226D15A, count = 25 },
}

-- The two thrown safari projectiles are not inventory balls: retail
-- BallThrow reads gBallSpriteResources rows 25 and 26 (ball ids 1025
-- mud/rock and 1026 bait through BallAnim_GetBallTableIndex) from the
-- same scene archive. Each row orders its members character, palette,
-- cell, then animation (BallThrow_LoadResources), so mud stages members
-- 336/108/335/334 and bait 339/109/338/337. Their animation members
-- carry the flight sequence (sequence 0, animated while the projectile
-- arcs) and the landed sequence (sequence 1, selected by RunThrowArc
-- step 3).
BattlePresentationSources.SAFARI_PROJECTILES = {
  bait = { animationMember = 337, cellMember = 338, characterMember = 339, paletteMember = 109 },
  mud = { animationMember = 334, cellMember = 335, characterMember = 336, paletteMember = 108 },
}

-- BallSealEffect and BallBurstEffect (src/battle/battle_anim_ball.c) play
-- one SPL member of NARC_a_0_9_5 per ball: gBallAnimSealParticles (the
-- send-out sparkle) and gBallAnimBurstParticles (the opening ball), both in
-- asm/battle_anim_data.s and indexed by ballId - 1. Seal members are ball
-- ids 1..24 and burst members 27..50; the tables carry each member's
-- required emitter count and, for bursts, the one emitter the capture click
-- plays on its own and the opening burst skips.
local sealEmitterCounts = { 5, 4, 3, 3, 3, 4, 3, 4, 3, 5, 4, 3, 3, 3, 4, 4, 3, 3, 3, 3, 3, 3, 3, 3 }
local burstClickEmitters = { 0, 2, 1, 3, 1, 1, 1, 1, 2, 3, 1, 0, 1, 0, 1, 1, 3, 3, 3, 3, 3, 3, 3, 3 }
local burstEmitterCounts = { 5, 5, 5, 5, 5, 6, 5, 5, 5, 7, 6, 5, 5, 5, 6, 6, 5, 5, 5, 5, 5, 5, 5, 5 }
local ballParticles = {}
for ballId, itemKey in ipairs(ballPictureKeys) do
  ballParticles[itemKey] = {
    ballId = ballId,
    sealMember = ballId,
    sealEmitterCount = sealEmitterCounts[ballId],
    burstMember = 26 + ballId,
    burstEmitterCount = burstEmitterCounts[ballId],
    burstClickEmitter = burstClickEmitters[ballId],
  }
end

-- The breakout's mode-1 open plays the generic burst: virtual ball 1027
-- indexes gBallAnimBurstParticles at 1027 - 1000 = 27, whose entry is
-- {resource 52, skipped 255, emitterCount 2} (asm/battle_anim_data.s).
-- One shared member serves every ball; it stages beside the per-ball
-- sets, never as another ball's catch-opening burst or seal.
BattlePresentationSources.BALL_PARTICLES = {
  archive = "NARC_a_0_9_5",
  entries = ballParticles,
  generic = { member = 52, emitterCount = 2 },
  -- Balls whose members draw polygon quads, a draw kind the runtime does
  -- not reproduce; they keep their sprite without particles.
  unrepresented = { CHERISH_BALL = "polygon particle draw kind" },
}

-- Exact battle-menu text selectors from battle_input.c's message-bank
-- constructors. Dynamic mon/move names and other battle dialogue are
-- published by their own source routes, not guessed into this static set.
BattlePresentationSources.MENU_MESSAGE_BANK = "NARC_msgdata_msg"
BattlePresentationSources.MENU_TEXT_FONT_ID = 4
BattlePresentationSources.HUD_MESSAGE_FONT_ID = 0
BattlePresentationSources.RECORDER_FEEDBACK_FONT_ID = 0
BattlePresentationSources.BUG_CONTEST_FONT_ID = 0
-- EvolutionScene text records tokenized into the global message entries.
-- Moved here from BattlePresentationCompiler so the Lua recipe owns the
-- source selection; native implements tokenization only.
BattlePresentationSources.EVOLUTION_MESSAGE_IDS = {
  4,
  915,
  916,
  917,
  918,
  919,
  1181,
  1182,
  1186,
  1187,
  1193,
  1194,
  1195,
  1197,
  1198,
  1199,
  1200,
  1201,
  1202,
}
-- Menu font roles behind semantic coverage identities. Moved here from
-- BattlePresentationCompiler so the Lua recipe owns the selection.
BattlePresentationSources.MENU_FONT_IDS = {
  bugContest = BattlePresentationSources.BUG_CONTEST_FONT_ID,
  recorderFeedback = BattlePresentationSources.RECORDER_FEEDBACK_FONT_ID,
}
-- Source palettes behind each battle text printer, as leading sixteen-color
-- banks: Battle_BattleInit loads graphic/font member 8 into the narration
-- window's palette; health-box names and digits print in the HUD OBJ
-- palette; menu text OBJs select a bank of the seven-bank lower OBJ palette
-- through their palOffset.
BattlePresentationSources.TEXT_PALETTES = {
  narration = { narc = "NARC_graphic_font", member = 8, banks = 1 },
  hud = { narc = "NARC_a_0_0_8", member = 71, banks = 1 },
  menu = { narc = "NARC_a_0_0_8", member = 72, banks = 7 },
  -- Retail battle-bag window palette (battle_bag_menu.c
  -- LoadBgGraphics): the bag screen member's twelve sixteen-color
  -- banks behind MAKE_TEXT_COLOR prints; window templates select the
  -- bank while fonts 4 and 0 ride the existing menu and hud roles.
  bag = { narc = "NARC_a_0_7_7", member = 3, banks = 12 },
  -- Retail battle-party window palette (battle_party_menu.c
  -- BattlePartyMenu_LoadBgGraphics): the screen member's sixteen
  -- sixteen-color banks behind MAKE_TEXT_COLOR prints; every window
  -- template selects its bank (palette 9 for the mon-menu, move, and
  -- button windows, palette 13 for the labels, values, and bars).
  -- SUB_BG bank 13 is then overwritten with the font member plus the
  -- four patched screen slots ("background palette 13: the window
  -- frame palette with two colours from palette 9"): u16 indices
  -- 0x9A/0x9C are colors 154-157 of the screen member, landing on font
  -- slots 7/8 and 3/4 and carrying the gender-symbol colors. The staged
  -- palette mirrors the hardware banks exactly so each window resolves
  -- its ink through its template palette.
  party = {
    banks = 16,
    base = { narc = "NARC_a_0_7_1", member = 23 },
    fontBank = { bank = 13, narc = "NARC_graphic_font", member = 7 },
    patch = {
      archive = "NARC_a_0_7_1",
      member = 23,
      slots = { [3] = 156, [4] = 157, [7] = 154, [8] = 155 },
    },
  },
}
BattlePresentationSources.TRANSITION_MESSAGE_MEMBER = 189
BattlePresentationSources.TRANSITION_MESSAGE_ID = 0
BattlePresentationSources.FRONTIER_TRAINER_MESSAGE_ROUTE = {
  archive = "NARC_msgdata_msg",
  profileVersionZero = 723,
  noProfileVersionZero = 724,
  trainerMessageString = { multiplier = 3, winOffset = 1, lossOffset = 2 },
  mailMessage = { trainerId = 0x2710, battleTypeBit = 13 },
  printerFontId = 1,
}
BattlePresentationSources.FRONTIER_TRAINER_MAIL = {
  source = { file = "src/battle/battle_system.c", symbol = "BattleSystem_PrintTrainerMessage" },
  expander = { file = "src/mail_message.c", symbol = "MailMsg_GetExpandedString" },
  inputs = { "trainerWinOrLossMail", "trainerOutcome" },
  messageBanks = {
    "message-bank/mail-text/a",
    "message-bank/mail-text/b",
    "message-bank/mail-text/c",
    "message-bank/mail-text/d",
    "message-bank/mail-text/e",
  },
  selection = { mailBank = "runtime-mail-bank", message = "runtime-mail-message-number" },
  expansion = "easyChatWordIndices",
  placeholderFields = "easyChatWordIndices",
  easyChatBanks = {
    "message-bank/easy-chat/species",
    "message-bank/easy-chat/moves",
    "message-bank/easy-chat/types",
    "message-bank/easy-chat/abilities",
    "message-bank/easy-chat/trainers",
    "message-bank/easy-chat/people",
    "message-bank/easy-chat/greetings",
    "message-bank/easy-chat/lifestyle",
    "message-bank/easy-chat/feelings",
    "message-bank/easy-chat/tough-words",
    "message-bank/easy-chat/union",
  },
}
BattlePresentationSources.TRANSITION_MESSAGE_SOURCE_ROUTES = {
  trainerName = {
    key = "transition/trainer-name",
    selectors = {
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
      29,
      30,
      31,
      32,
      33,
      40,
      41,
      42,
      43,
      44,
    },
  },
  rivalName = { key = "transition/rival-name", selectors = { 28 } },
}
-- Battle message banks selected by pinned HGSS text loaders. Member values
-- remain build inputs; the manifest uses only these semantic role keys.
BattlePresentationSources.MESSAGE_BANKS = {
  scriptController = 197,
  attackMessage = 3,
  itemFeedback = 5,
  partyResult = 6,
  -- Retail trainer-escape refusal (BattleBagMenu_TryUseItem battleUseFunc
  -- 3 in trainer battles, msg_0040 id 37): a different bank from the bag
  -- feedback bank, staged beside it.
  noStealing = 40,
  frontierTrainerProfileZero = 723,
  frontierTrainerProfileFallback = 724,
  trainerPairLookup = 728,
  tutorialAuthor = 445,
  transitionName = 189,
  speciesPlaceholder = 237,
  movePlaceholder = 750,
  abilityPlaceholder = 720,
  itemPlaceholder = 222,
  typePlaceholder = 735,
  statPlaceholder = 443,
  statusPlaceholder = 44,
  trainerClassPlaceholder = 730,
  trainerNamePlaceholder = 729,
  flavorPlaceholder = 639,
  mailTextA = 294,
  mailTextB = 296,
  mailTextC = 292,
  mailTextD = 293,
  mailTextE = 295,
  easyChatSpecies = 237,
  easyChatMoves = 751,
  easyChatTypes = 735,
  easyChatAbilities = 721,
  easyChatTrainers = 285,
  easyChatPeople = 286,
  easyChatGreetings = 287,
  easyChatLifestyle = 288,
  easyChatFeelings = 289,
  easyChatToughWords = 290,
  easyChatUnion = 291,
}
BattlePresentationSources.MESSAGE_BANK_RESOURCE_KEYS = {
  scriptController = "message-bank/battle-script-controller",
  attackMessage = "message-bank/attack-message",
  itemFeedback = "message-bank/battle-item-feedback",
  partyResult = "message-bank/battle-party-result",
  noStealing = "message-bank/battle-no-stealing",
  frontierTrainerProfileZero = "message-bank/trainer-profile-zero",
  frontierTrainerProfileFallback = "message-bank/trainer-profile-fallback",
  trainerPairLookup = "message-bank/trainer-pair-lookup",
  tutorialAuthor = "message-bank/tutorial-author",
  transitionName = "message-bank/transition-names",
  speciesPlaceholder = "message-bank/species-placeholder",
  movePlaceholder = "message-bank/move-placeholder",
  abilityPlaceholder = "message-bank/ability-placeholder",
  itemPlaceholder = "message-bank/item-placeholder",
  typePlaceholder = "message-bank/type-placeholder",
  statPlaceholder = "message-bank/stat-placeholder",
  statusPlaceholder = "message-bank/status-placeholder",
  trainerClassPlaceholder = "message-bank/trainer-class-placeholder",
  trainerNamePlaceholder = "message-bank/trainer-name-placeholder",
  flavorPlaceholder = "message-bank/flavor-placeholder",
  mailTextA = "message-bank/mail-text/a",
  mailTextB = "message-bank/mail-text/b",
  mailTextC = "message-bank/mail-text/c",
  mailTextD = "message-bank/mail-text/d",
  mailTextE = "message-bank/mail-text/e",
  easyChatSpecies = "message-bank/easy-chat/species",
  easyChatMoves = "message-bank/easy-chat/moves",
  easyChatTypes = "message-bank/easy-chat/types",
  easyChatAbilities = "message-bank/easy-chat/abilities",
  easyChatTrainers = "message-bank/easy-chat/trainers",
  easyChatPeople = "message-bank/easy-chat/people",
  easyChatGreetings = "message-bank/easy-chat/greetings",
  easyChatLifestyle = "message-bank/easy-chat/lifestyle",
  easyChatFeelings = "message-bank/easy-chat/feelings",
  easyChatToughWords = "message-bank/easy-chat/tough-words",
  easyChatUnion = "message-bank/easy-chat/union",
}
BattlePresentationSources.TRAINER_MESSAGE_TABLES = {
  offsetsArchive = "NARC_poketool_trmsg_trtblofs",
  pairsArchive = "NARC_poketool_trmsg_trtbl",
  memberId = 0,
  offsetsResource = "trainer-message-index/offsets",
  pairsResource = "trainer-message-index/pairs",
  offsetSelection = {
    input = "trainerIndex",
    elementStrideBytes = 2,
    valueWidthBytes = 2,
    result = "pair-record-byte-offset",
  },
  pairSelection = {
    inputs = { "trainerIndex", "trainerMessageKind" },
    recordStrideBytes = 4,
    match = "trainer-and-message-kind",
    result = "messageRecordReference",
  },
}
BattlePresentationSources.MESSAGE_ROUTES = {
  captureShake = {
    bank = "scriptController",
    input = "captureShakeCount",
    firstRecord = "battle/capture-shakes/0",
    minimum = 0,
    maximum = 4,
    recordCount = 5,
  },
  metBillPCTransfer = {
    inputs = { "metBill", "pcHasSpace" },
    banks = { "scriptController" },
    cases = {
      { key = "battle/pc-transfer/has-space/someone", metBill = false, pcHasSpace = true },
      { key = "battle/pc-transfer/has-space/bill", metBill = true, pcHasSpace = true },
      { key = "battle/pc-transfer/box-full/someone", metBill = false, pcHasSpace = false },
      { key = "battle/pc-transfer/box-full/bill", metBill = true, pcHasSpace = false },
    },
  },
  frontierTrainerSpeech = {
    inputs = { "trainerIndex", "outcome", "playerProfiles" },
    banks = { "message-bank/trainer-profile-zero", "message-bank/trainer-profile-fallback" },
    profilePredicate = "anyPlayerProfileVersionZero",
    recordFormula = { trainerIndexMultiplier = 3, winOffset = 1, lossOffset = 2 },
    mailExpansion = "frontierTrainerMail",
  },
  trainerPairSpeech = {
    inputs = { "trainerIndex", "trainerMessageKind" },
    selection = {
      lookup = "trainer-message-index",
      matchingFields = { "trainerIndex", "trainerMessageKind" },
      output = "messageRecordReference",
    },
    offsetsResource = "trainer-message-index/offsets",
    pairsResource = "trainer-message-index/pairs",
    bank = "message-bank/trainer-pair-lookup",
    recordSelection = "matching-trainer-and-message-kind",
    semanticKey = "battle/trainer-pair-speech",
  },
  tutorialAuthor = {
    input = "playerGender",
    bank = "tutorialAuthor",
    variants = { malePlayer = "tutorial/author/male-player", femalePlayer = "tutorial/author/female-player" },
    nativeSelection = "playerGender-xor-one",
  },
}
-- Semantic source families and typed operands consumed by the message
-- producer. Native message IDs and source member identities stay in the
-- bank/record tables above; these records describe the source call contracts.
BattlePresentationSources.MESSAGE_SOURCE_ROUTES = {
  scriptLiteral = {
    key = "battle/script-message",
    source = {
      callsite = { file = "files/battledata/script", symbol = "PrintMessage" },
      macro = { file = "asm/macros/btlcmd.inc", symbol = "PrintMessage" },
      handlerTable = { file = "asm/overlay_12_battle_command.s", symbol = "BtlCmd_PrintMessage" },
      command = { file = "src/battle/battle_command.c", symbol = "BtlCmd_PrintMessage" },
      readOperands = { file = "src/battle/battle_command.c", symbol = "InitBattleMsgData" },
      resolveContext = { file = "src/battle/battle_command.c", symbol = "InitBattleMsg" },
    },
    banks = { "message-bank/battle-script-controller" },
    operands = { "messageRecordReference", "messageTagSymbol", "tagTypedParameters" },
    recordSelection = "literal-at-script-callsite",
    placeholderPlan = "battleMessageTags",
    programContext = {
      program = "battle-script",
      context = "battle-message",
      delivery = "message-scope-local",
      record = {
        input = "messageRecordReference",
        bank = "message-bank/battle-script-controller",
        selection = "link-time-record-reference",
      },
      placeholders = {
        tagInput = "messageTagSymbol",
        parametersInput = "tagTypedParameters",
        schemaCatalog = "tagSchemas",
        contextCatalog = "tagInputs",
        placeholderCatalog = "placeholders",
        bufferCatalog = "templateInputs",
        expansionRoute = "battle/message-template",
      },
    },
  },
  scriptGlobal = {
    key = "battle/global-script-message",
    source = {
      callsite = { file = "files/battledata/script", symbol = "PrintGlobalMessage" },
      macro = { file = "asm/macros/btlcmd.inc", symbol = "PrintGlobalMessage" },
      handlerTable = { file = "asm/overlay_12_battle_command.s", symbol = "BtlCmd_PrintGlobalMessage" },
      command = { file = "src/battle/battle_command.c", symbol = "BtlCmd_PrintGlobalMessage" },
      readOperands = { file = "src/battle/battle_command.c", symbol = "InitBattleMsgData" },
      resolveContext = { file = "src/battle/battle_command.c", symbol = "InitBattleMsg" },
      scope = {
        file = "src/battle/battle_command.c",
        symbol = "BtlCmd_PrintGlobalMessage",
        semantic = "global-message",
      },
    },
    banks = { "message-bank/battle-script-controller" },
    operands = { "messageRecordReference", "messageTagSymbol", "tagTypedParameters" },
    recordSelection = "literal-at-script-callsite",
    placeholderPlan = "battleMessageTags",
    programContext = {
      program = "battle-script",
      context = "battle-message",
      delivery = "message-scope-global",
      record = {
        input = "messageRecordReference",
        bank = "message-bank/battle-script-controller",
        selection = "link-time-record-reference",
      },
      placeholders = {
        tagInput = "messageTagSymbol",
        parametersInput = "tagTypedParameters",
        schemaCatalog = "tagSchemas",
        contextCatalog = "tagInputs",
        placeholderCatalog = "placeholders",
        bufferCatalog = "templateInputs",
        expansionRoute = "battle/message-template",
      },
    },
  },
  recorderFeedback = {
    key = "battle/recorder-feedback",
    source = { file = "src/battle/battle_input.c", symbol = "BattleInput_PrintSystemMessage" },
    banks = { "message-bank/battle-script-controller" },
    input = "feedbackKind",
    reachable = { "paused", "corrupted" },
    unreachable = { "battleTooLong" },
  },
  battleCommand = {
    key = "battle/command-message",
    source = { file = "src/battle/battle_command.c", symbol = "Task_GetPokemon" },
    banks = { "message-bank/battle-script-controller" },
    routes = { "captureShake", "metBillPCTransfer" },
  },
  frontierTrainerSpeech = {
    key = "battle/frontier-trainer-speech",
    source = { file = "src/battle/battle_system.c", symbol = "BattleSystem_PrintTrainerMessage" },
    banks = { "message-bank/trainer-profile-zero", "message-bank/trainer-profile-fallback" },
    inputs = { "trainerIndex", "outcome", "playerProfiles", "trainerMail" },
    mailExpansion = "frontierTrainerMail",
    mailCase = "special-trainer-or-frontier-battle-type",
  },
  frontierTrainerMail = {
    key = "battle/frontier-trainer-mail",
    source = { file = "src/battle/battle_system.c", symbol = "BattleSystem_PrintTrainerMessage" },
    expander = { file = "src/mail_message.c", symbol = "MailMsg_GetExpandedString" },
    inputs = { "trainerWinOrLossMail", "trainerOutcome" },
    banks = {
      "message-bank/mail-text/a",
      "message-bank/mail-text/b",
      "message-bank/mail-text/c",
      "message-bank/mail-text/d",
      "message-bank/mail-text/e",
      "message-bank/easy-chat/species",
      "message-bank/easy-chat/moves",
      "message-bank/easy-chat/types",
      "message-bank/easy-chat/abilities",
      "message-bank/easy-chat/trainers",
      "message-bank/easy-chat/people",
      "message-bank/easy-chat/greetings",
      "message-bank/easy-chat/lifestyle",
      "message-bank/easy-chat/feelings",
      "message-bank/easy-chat/tough-words",
      "message-bank/easy-chat/union",
    },
    selection = "runtime-mail-bank-and-message-number",
    placeholders = "easyChatWordIndices",
  },
  trainerPairSpeech = {
    key = "battle/trainer-pair-speech",
    source = { file = "src/trainer_data.c", symbol = "GetTrainerMessageByIdPair" },
    banks = { "message-bank/trainer-pair-lookup" },
    inputs = { "trainerIndex", "trainerMessageKind" },
    resources = { "trainer-message-index/offsets", "trainer-message-index/pairs" },
    selection = "trainer-pair-table-match",
  },
  tutorialAuthor = {
    key = "battle/tutorial-author",
    source = { file = "src/battle/battle_setup.c", symbol = "BattleSetup_New_Tutorial" },
    banks = { "message-bank/tutorial-author" },
    input = "playerGender",
    selection = "gender-xor-one",
  },
  messageTemplate = {
    key = "battle/message-template",
    source = { file = "src/battle/battle_system.c", symbol = "BattleMessage_ExpandPlaceholders" },
    inputs = { "messageRecord", "battleMessageTag", "tagParameters" },
    buffers = "tagSelectedBuffers",
    banks = {
      "message-bank/species-placeholder",
      "message-bank/move-placeholder",
      "message-bank/ability-placeholder",
      "message-bank/item-placeholder",
      "message-bank/type-placeholder",
      "message-bank/stat-placeholder",
      "message-bank/status-placeholder",
      "message-bank/trainer-class-placeholder",
      "message-bank/trainer-name-placeholder",
      "message-bank/flavor-placeholder",
    },
  },
  controllerMessage = {
    key = "battle/controller-message",
    source = { file = "src/battle/battle_system.c", symbol = "BattleSystem_PrintBattleMessage" },
    banks = { "message-bank/battle-script-controller" },
    operands = { "messageRecord", "battleMessageTag", "tagParameters" },
    placeholderPlan = "battleMessageTags",
  },
}
-- Ordered message-buffer operands from BattleSystem_BufferMessage. Symbols
-- stay producer-side; semantic slot names describe which source values are
-- resolved from the script context and which placeholder banks are needed.
BattlePresentationSources.MESSAGE_TAG_DISPATCH = {
  source = "BattleSystem_BufferMessage",
  mask = "low-six-bits",
  tags = "include/constants/message_tags.h",
  unresolvedTag = "GF_ASSERT",
}
BattlePresentationSources.MESSAGE_TAG_SCHEMAS = {
  TAG_NONE = {},
  TAG_NONE_SIDE = {},
  TAG_NICKNAME = { "nickname" },
  TAG_MOVE = { "move" },
  TAG_STAT = { "stat" },
  TAG_ITEM = { "item" },
  TAG_NUMBER = { "number" },
  TAG_NUMBERS = { "numbers" },
  TAG_TRNAME = { "trainerName" },
  TAG_NICKNAME_NICKNAME = { "nickname", "nickname" },
  TAG_NICKNAME_MOVE = { "nickname", "move" },
  TAG_NICKNAME_ABILITY = { "nickname", "ability" },
  TAG_NICKNAME_STAT = { "nickname", "stat" },
  TAG_NICKNAME_TYPE = { "nickname", "type" },
  TAG_NICKNAME_POKE = { "nickname", "species" },
  TAG_NICKNAME_ITEM = { "nickname", "item" },
  TAG_NICKNAME_POFFIN = { "nickname", "poffin" },
  TAG_NICKNAME_NUM = { "nickname", "number" },
  TAG_NICKNAME_TRNAME = { "nickname", "trainerName" },
  TAG_NICKNAME_BOX = { "nickname", "boxName" },
  TAG_MOVE_SIDE = { "move" },
  TAG_MOVE_NICKNAME = { "move", "nickname" },
  TAG_MOVE_MOVE = { "move", "move" },
  TAG_ABILITY_NICKNAME = { "ability", "nickname" },
  TAG_ITEM_MOVE = { "item", "move" },
  TAG_NUMBER_NUMBER = { "number", "number" },
  TAG_TRNAME_TRNAME = { "trainerName", "trainerName" },
  TAG_TRNAME_NICKNAME = { "trainerName", "nickname" },
  TAG_TRNAME_ITEM = { "trainerName", "item" },
  TAG_TRNAME_NUM = { "trainerName", "number" },
  TAG_TRCLASS_TRNAME = { "trainerClass", "trainerName" },
  TAG_NICKNAME_NICKNAME_MOVE = { "nickname", "nickname", "move" },
  TAG_NICKNAME_NICKNAME_ABILITY = { "nickname", "nickname", "ability" },
  TAG_NICKNAME_NICKNAME_ITEM = { "nickname", "nickname", "item" },
  TAG_NICKNAME_MOVE_MOVE = { "nickname", "move", "move" },
  TAG_NICKNAME_MOVE_NUMBER = { "nickname", "move", "number" },
  TAG_NICKNAME_ABILITY_NICKNAME = { "nickname", "ability", "nickname" },
  TAG_NICKNAME_ABILITY_MOVE = { "nickname", "ability", "move" },
  TAG_NICKNAME_ABILITY_ITEM = { "nickname", "ability", "item" },
  TAG_NICKNAME_ABILITY_STAT = { "nickname", "ability", "stat" },
  TAG_NICKNAME_ABILITY_TYPE = { "nickname", "ability", "type" },
  TAG_NICKNAME_ABILITY_STATUS = { "nickname", "ability", "status" },
  TAG_NICKNAME_ABILITY_NUMBER = { "nickname", "ability", "number" },
  TAG_NICKNAME_ITEM_NICKNAME = { "nickname", "item", "nickname" },
  TAG_NICKNAME_ITEM_MOVE = { "nickname", "item", "move" },
  TAG_NICKNAME_ITEM_STAT = { "nickname", "item", "stat" },
  TAG_NICKNAME_ITEM_STATUS = { "nickname", "item", "status" },
  TAG_NICKNAME_BOX_BOX = { "nickname", "boxName", "boxName" },
  TAG_ITEM_NICKNAME_FLAVOR = { "item", "nickname", "flavorPreference" },
  TAG_TRNAME_NICKNAME_NICKNAME = { "trainerName", "nickname", "nickname" },
  TAG_TRCLASS_TRNAME_NICKNAME = { "trainerClass", "trainerName", "nickname" },
  TAG_TRCLASS_TRNAME_ITEM = { "trainerClass", "trainerName", "item" },
  TAG_NICKNAME_ABILITY_NICKNAME_MOVE = { "nickname", "ability", "nickname", "move" },
  TAG_NICKNAME_ABILITY_NICKNAME_ABILITY = { "nickname", "ability", "nickname", "ability" },
  TAG_NICKNAME_ABILITY_NICKNAME_STAT = { "nickname", "ability", "nickname", "stat" },
  TAG_NICKNAME_ITEM_NICKNAME_ITEM = { "nickname", "item", "nickname", "item" },
  TAG_TRNAME_NICKNAME_TRNAME_NICKNAME = { "trainerName", "nickname", "trainerName", "nickname" },
  TAG_TRCLASS_TRNAME_NICKNAME_NICKNAME = { "trainerClass", "trainerName", "nickname", "nickname" },
  TAG_TRCLASS_TRNAME_NICKNAME_TRNAME = { "trainerClass", "trainerName", "nickname", "trainerName" },
  TAG_TRCLASS_TRNAME_TRCLASS_TRNAME = { "trainerClass", "trainerName", "trainerClass", "trainerName" },
  TAG_TRCLASS_TRNAME_NICKNAME_TRCLASS_TRNAME_NICKNAME = {
    "trainerClass",
    "trainerName",
    "nickname",
    "trainerClass",
    "trainerName",
    "nickname",
  },
}
BattlePresentationSources.MESSAGE_TAG_CONTEXT_RESOLVERS = {
  nickname = { source = "ov12_022480C0", input = "battlerCategory", result = "battlerAndPartySlot" },
  species = { source = "ov12_022481E8", input = "battlerCategory", result = "battlerAndSelectedPartySlot" },
  move = {
    source = "GetMoveMessageNo",
    input = "moveSelector",
    result = "moveMessageRecord",
    selectors = { "currentMove", "temporaryMove" },
  },
  item = { source = "ov12_0224810C", input = "itemSourceCategory", result = "selectedBattleItem" },
  ability = { source = "ov12_0224819C", input = "battlerCategory", result = "selectedBattleAbility" },
  stat = { source = "ov12_022481D0", input = "messageTemporaryCategory", result = "messageTemporaryValue" },
  type = { source = "ov12_02248190", input = "messageTemporaryCategory", result = "messageTemporaryValue" },
  status = { source = "ov12_022481DC", input = "messageTemporaryCategory", result = "messageTemporaryValue" },
  number = { source = "ov12_02248184", input = "messageTemporaryCategory", result = "messageTemporaryValue" },
  flavorPreference = { source = "ov12_0224820C", input = "messageTemporaryCategory", result = "messageTemporaryValue" },
  trainerClass = { source = "ov12_02248218", input = "battlerCategory", result = "battlerTrainerClass" },
  trainerName = { source = "ov12_02248220", input = "battlerCategory", result = "battlerTrainerName" },
  boxName = { source = "InitBattleMsg", input = "boxIndex", result = "boxName" },
  numbers = { source = "ov12_02248184", input = "messageTemporaryCategory", result = "messageTemporaryValue" },
  poffin = { source = "ov12_02248200", input = "messageTemporaryCategory", result = "unusedInHGSS" },
}
BattlePresentationSources.MESSAGE_PLACEHOLDER_BANKS = {
  species = "speciesPlaceholder",
  move = "movePlaceholder",
  ability = "abilityPlaceholder",
  item = "itemPlaceholder",
  type = "typePlaceholder",
  stat = "statPlaceholder",
  status = "statusPlaceholder",
  trainerClass = "trainerClassPlaceholder",
  trainerName = "trainerNamePlaceholder",
  flavorPreference = "flavorPlaceholder",
}
BattlePresentationSources.MESSAGE_PLACEHOLDER_SCHEMAS = {
  species = {
    bankRole = "speciesPlaceholder",
    source = "BufferSpeciesName",
    input = "speciesId",
  },
  move = { bankRole = "movePlaceholder", source = "BattleMessage_BufferMove", input = "moveId" },
  ability = { bankRole = "abilityPlaceholder", source = "BattleMessage_BufferAbility", input = "abilityId" },
  item = { bankRole = "itemPlaceholder", source = "BattleMessage_BufferItem", input = "itemId" },
  type = { bankRole = "typePlaceholder", source = "BattleMessage_BufferType", input = "typeId" },
  stat = { bankRole = "statPlaceholder", source = "BattleMessage_BufferStat", input = "battleStatId" },
  status = { bankRole = "statusPlaceholder", source = "BattleMessage_BufferStatus", input = "battleStatusId" },
  trainerClass = {
    bankRole = "trainerClassPlaceholder",
    source = "BattleMessage_BufferTrainerClass",
    input = "trainerClassId",
  },
  trainerName = {
    bankRole = "trainerNamePlaceholder",
    source = "BattleMessage_BufferTrainerName",
    input = "trainerIndex",
  },
  flavorPreference = {
    bankRole = "flavorPlaceholder",
    source = "BattleMessage_BufferFlavorPreference",
    input = "flavorId",
  },
}
BattlePresentationSources.MESSAGE_TEMPLATE_INPUTS = {
  nickname = { source = "BattleMessage_BufferNickname", input = "battlerAndPartySlot", dependency = "partyBoxMon" },
  boxName = { source = "BattleMessage_BufferBoxName", input = "boxIndex", dependency = "saveStorage" },
  number = { source = "BattleMessage_BufferNumber", input = "integer" },
  numbers = { source = "BattleMessage_BufferNumbers", input = "integerAndDigitWidth" },
  poffin = { source = "BattleMessage_BufferPoffin", supported = false, reason = "unused-in-HGSS" },
}
BattlePresentationSources.MESSAGE_TEMPLATE_EXPANSION = {
  source = "BattleMessage_ExpandPlaceholders",
  input = "tagSelectedBuffers",
}
BattlePresentationSources.MESSAGE_RECORDS = {
  ["tutorial/author/male-player"] = { bank = "tutorialAuthor", messageId = 1 },
  ["tutorial/author/female-player"] = { bank = "tutorialAuthor", messageId = 0 },
  ["battle/narration/wild-appeared"] = { bank = "scriptController", messageId = 965 },
  ["battle/narration/wild-appeared-doubles"] = { bank = "scriptController", messageId = 967 },
  ["battle/narration/trainer-challenged"] = { bank = "scriptController", messageId = 969 },
  ["battle/ability/trace"] = { bank = "scriptController", messageId = 679 },
  ["battle/ability/anticipation"] = { bank = "scriptController", messageId = 1106 },
  ["battle/ability/forewarn"] = { bank = "scriptController", messageId = 1109 },
  ["battle/ability/frisk"] = { bank = "scriptController", messageId = 1118 },
  ["battle/ability/drizzle"] = { bank = "scriptController", messageId = 619 },
  ["battle/ability/sand-stream"] = { bank = "scriptController", messageId = 695 },
  ["battle/ability/drought"] = { bank = "scriptController", messageId = 698 },
  ["battle/ability/snow-warning"] = { bank = "scriptController", messageId = 701 },
  ["battle/ability/slow-start"] = { bank = "scriptController", messageId = 1112 },
  ["battle/ability/slow-start-ended"] = { bank = "scriptController", messageId = 1115 },
  ["battle/ability/mold-breaker"] = { bank = "scriptController", messageId = 1087 },
  ["battle/ability/pressure"] = { bank = "scriptController", messageId = 1238 },
  ["battle/ability/intimidate"] = { bank = "scriptController", messageId = 662 },
  ["battle/ability/download"] = { bank = "scriptController", messageId = 622 },
  ["battle/ability/blocked-by-ability"] = { bank = "scriptController", messageId = 727 },
  ["battle/ability/blocked-by-mist"] = { bank = "scriptController", messageId = 273 },
  ["battle/narration/player-sent-out"] = { bank = "scriptController", messageId = 979 },
  ["battle/narration/player-sent-out-doubles"] = { bank = "scriptController", messageId = 978 },
  ["battle/narration/trainer-withdrew"] = { bank = "scriptController", messageId = 989 },
  ["battle/narration/trainer-sent-out"] = { bank = "scriptController", messageId = 972 },
  ["battle/narration/trainer-sent-out-doubles"] = { bank = "scriptController", messageId = 973 },
  ["battle/narration/trainer-pair-challenged"] = { bank = "scriptController", messageId = 992 },
  ["battle/narration/trainer-pair-sent-out"] = { bank = "scriptController", messageId = 991 },
  ["battle/narration/player-withdrew/switch-out"] = { bank = "scriptController", messageId = 984 },
  ["battle/narration/player-withdrew/come-back"] = { bank = "scriptController", messageId = 985 },
  ["battle/narration/player-withdrew/ok"] = { bank = "scriptController", messageId = 986 },
  ["battle/narration/player-withdrew/enough"] = { bank = "scriptController", messageId = 987 },
  ["battle/narration/player-withdrew/good"] = { bank = "scriptController", messageId = 988 },
  ["battle/narration/trainer-used-item"] = { bank = "scriptController", messageId = 858 },
  ["battle/narration/throw-ball"] = { bank = "scriptController", messageId = 857 },
  -- Safari throw scripts: the out-of-balls game over and full-storage
  -- refusal lines, the wild-fled line, and the safari throw question.
  ["battle/narration/safari-out-of-balls"] = { bank = "scriptController", messageId = 850 },
  ["battle/narration/safari-no-room"] = { bank = "scriptController", messageId = 874 },
  ["battle/narration/wild-fled"] = { bank = "scriptController", messageId = 784 },
  -- Safari subscript lines (0227 bait, 0228 mud, 0229 watch): the throw
  -- lines and their residue-chosen reactions.
  ["battle/narration/safari-watching"] = { bank = "scriptController", messageId = 849 },
  ["battle/narration/safari-threw-bait"] = { bank = "scriptController", messageId = 851 },
  ["battle/narration/safari-eating"] = { bank = "scriptController", messageId = 852 },
  ["battle/narration/safari-busy-eating"] = { bank = "scriptController", messageId = 853 },
  ["battle/narration/safari-threw-mud"] = { bank = "scriptController", messageId = 854 },
  ["battle/narration/safari-angry"] = { bank = "scriptController", messageId = 855 },
  ["battle/narration/safari-beside-itself"] = { bank = "scriptController", messageId = 856 },
  ["battle/narration/ball-blocked"] = { bank = "scriptController", messageId = 859 },
  ["battle/narration/no-stealing"] = { bank = "scriptController", messageId = 860 },
  ["battle/child/party-title"] = { bank = "partyResult", messageId = 6 },
  ["battle/child/target-title"] = { bank = "partyResult", messageId = 7 },
  ["battle/child/move-prompt"] = { bank = "partyResult", messageId = 94 },
  ["battle/child/command-prompt"] = { bank = "scriptController", messageId = 921 },
  ["battle/child/safari-command-prompt"] = { bank = "scriptController", messageId = 922 },
  ["battle/child/pal-park-command-prompt"] = { bank = "scriptController", messageId = 1222 },
  ["battle/child/learn-prompt"] = { bank = "scriptController", messageId = 1183 },
  -- Source ReplaceFainted prompt behind the optional Shift exchange
  -- (battledata script subscript_0231, bank 197 message 835): the foe
  -- trainer's incoming mon is named before the Yes/No offer. Runtime
  -- reaches it only through the semantic shiftPrompt route.
  ["battle/prompt/shift-offer"] = { bank = "scriptController", messageId = 835 },
  -- Source ReplaceFainted prompt behind the wild faint offer (same
  -- subscript_0231, bank 197 message 11): "Use next Pokemon?" with No
  -- attempting escape before any reserve enters. Runtime reaches it only
  -- through the semantic useNextPrompt route on wild replacements.
  ["battle/prompt/use-next"] = { bank = "scriptController", messageId = 11 },
  -- Source level-up forget-a-move beats behind Task_GetExp
  -- (battle_command.c, bank 197 messages 1178-1191): the wants/cant
  -- narration precedes the forget question, the which-move line precedes
  -- the party menu, well-then precedes the give-up question, and the
  -- poof/forgot/and beats precede the learned line. The two Yes/No
  -- questions answer through the staged two-option planes.
  ["battle/narration/wants-to-learn"] = { bank = "scriptController", messageId = 1178 },
  ["battle/narration/cant-learn-more"] = { bank = "scriptController", messageId = 1179 },
  ["battle/learn/prompt/forget-another"] = { bank = "scriptController", messageId = 1180 },
  ["battle/narration/which-move"] = { bank = "scriptController", messageId = 1183 },
  ["battle/narration/well-then"] = { bank = "scriptController", messageId = 1184 },
  ["battle/learn/prompt/give-up"] = { bank = "scriptController", messageId = 1185 },
  ["battle/narration/one-two-poof"] = { bank = "scriptController", messageId = 1189 },
  ["battle/narration/forgot-move"] = { bank = "scriptController", messageId = 1190 },
  ["battle/narration/and-dots"] = { bank = "scriptController", messageId = 1191 },
  -- subscript_0097_CurseGhost: TAG_NICKNAME_NICKNAME offsets by the user
  -- side, then the cursed side (BattleSystem_GetMessageIndex).
  ["battle/narration/curse-ghost/own/own"] = { bank = "scriptController", messageId = 417 },
  ["battle/narration/curse-ghost/own/wild"] = { bank = "scriptController", messageId = 418 },
  ["battle/narration/curse-ghost/own/foe"] = { bank = "scriptController", messageId = 419 },
  ["battle/narration/curse-ghost/wild/own"] = { bank = "scriptController", messageId = 420 },
  ["battle/narration/curse-ghost/wild/wild"] = { bank = "scriptController", messageId = 421 },
  ["battle/narration/curse-ghost/foe/own"] = { bank = "scriptController", messageId = 422 },
  ["battle/narration/curse-ghost/foe/foe"] = { bank = "scriptController", messageId = 423 },
  -- subscript_0039_HurtSelfInConfusion (msg 797, TAG_NONE).
  ["battle/narration/confusion-hurt"] = { bank = "scriptController", messageId = 797 },
  -- TryDisobedience subscripts 0254-0258 (TAG_NICKNAME, attacker): only
  -- the player's mons disobey, so each line has one unsided record.
  -- DisobeyNothing picks 828-831 by its Random 3, 0 variant.
  ["battle/narration/disobey/asleep"] = { bank = "scriptController", messageId = 825 },
  ["battle/narration/disobey/orders"] = { bank = "scriptController", messageId = 826 },
  ["battle/narration/disobey/nap"] = { bank = "scriptController", messageId = 827 },
  ["battle/narration/disobey/loafing"] = { bank = "scriptController", messageId = 828 },
  ["battle/narration/disobey/wont-obey"] = { bank = "scriptController", messageId = 829 },
  ["battle/narration/disobey/turned-away"] = { bank = "scriptController", messageId = 830 },
  ["battle/narration/disobey/pretended"] = { bank = "scriptController", messageId = 831 },
  -- subscript_0069_LeechSeed: a Liquid Ooze victim drains its seeder.
  ["battle/narration/residual/liquid-ooze"] = { bank = "scriptController", messageId = 720 },
  -- Source catching-tutorial select prompt on the throwing turn
  -- (battle_controller_opponent.c PRINT_PROMPT: msg_0197_01226 plus the
  -- lesson author's trainer gender), printed at text speed before the
  -- command menu opens.
  ["battle/prompt/tutorial-throw/male-author"] = { bank = "scriptController", messageId = 1226 },
  ["battle/prompt/tutorial-throw/female-author"] = { bank = "scriptController", messageId = 1227 },
  ["battle/narration/trainer-victory"] = { bank = "scriptController", messageId = 839 },
  -- subscript_0004_BattleWin _MULTI_BATTLE_WIN: "Player beat {0} {1} and
  -- {2} {3}!" against two opposing trainers.
  ["battle/narration/trainer-pair-victory"] = { bank = "scriptController", messageId = 953 },
  ["battle/narration/won-money"] = { bank = "scriptController", messageId = 33 },
  -- subscript_0004_BattleWin _PRIZE_MONEY_MOM: msg 33 plus "Sent some to
  -- Mom!" while the battle's savings choice is active.
  ["battle/narration/won-money-sent-to-mom"] = { bank = "scriptController", messageId = 1275 },
  ["battle/narration/defeated-last-mon"] = { bank = "scriptController", messageId = 36 },
  ["battle/narration/wild-lost-money"] = { bank = "scriptController", messageId = 34 },
  ["battle/narration/trainer-lost-money"] = { bank = "scriptController", messageId = 35 },
  ["battle/narration/player-blacked-out"] = { bank = "scriptController", messageId = 37 },
  ["battle/narration/ellipsis"] = { bank = "scriptController", messageId = 38 },
  ["battle/narration/got-away"] = { bank = "scriptController", messageId = 781 },
  ["battle/narration/fled-with-item"] = { bank = "scriptController", messageId = 782 },
  ["battle/narration/fled-run-away"] = { bank = "scriptController", messageId = 783 },
  ["battle/narration/cannot-escape"] = { bank = "scriptController", messageId = 42 },
  ["battle/narration/player-sent-out/foe-weak"] = { bank = "scriptController", messageId = 982 },
  ["battle/narration/player-sent-out/foe-hurt"] = { bank = "scriptController", messageId = 983 },
  ["battle/narration/player-sent-out/go-for-it"] = { bank = "scriptController", messageId = 981 },
  ["battle/narration/player-sent-out/in-charge"] = { bank = "scriptController", messageId = 980 },
  ["battle/narration/critical-hit"] = { bank = "scriptController", messageId = 774 },
  ["battle/narration/recoil/own"] = { bank = "scriptController", messageId = 279 },
  ["battle/narration/recoil/wild"] = { bank = "scriptController", messageId = 280 },
  ["battle/narration/recoil/foe"] = { bank = "scriptController", messageId = 281 },
  ["battle/narration/drained/own"] = { bank = "scriptController", messageId = 82 },
  ["battle/narration/drained/wild"] = { bank = "scriptController", messageId = 83 },
  ["battle/narration/drained/foe"] = { bank = "scriptController", messageId = 84 },
  ["battle/narration/multi-hit"] = { bank = "scriptController", messageId = 46 },
  ["battle/narration/move-failed"] = { bank = "scriptController", messageId = 796 },
  ["battle/narration/no-target"] = { bank = "scriptController", messageId = 1234 },
  ["battle/narration/super-effective"] = { bank = "scriptController", messageId = 780 },
  ["battle/narration/not-very-effective"] = { bank = "scriptController", messageId = 779 },
  ["battle/narration/fainted/own"] = { bank = "scriptController", messageId = 30 },
  ["battle/narration/fainted/wild"] = { bank = "scriptController", messageId = 31 },
  ["battle/narration/fainted/foe"] = { bank = "scriptController", messageId = 32 },
  ["battle/narration/missed/own"] = { bank = "scriptController", messageId = 12 },
  ["battle/narration/missed/wild"] = { bank = "scriptController", messageId = 13 },
  ["battle/narration/missed/foe"] = { bank = "scriptController", messageId = 14 },
  ["battle/narration/avoided/own"] = { bank = "scriptController", messageId = 24 },
  ["battle/narration/avoided/wild"] = { bank = "scriptController", messageId = 25 },
  ["battle/narration/avoided/foe"] = { bank = "scriptController", messageId = 26 },
  ["battle/narration/immune/own"] = { bank = "scriptController", messageId = 27 },
  ["battle/narration/immune/wild"] = { bank = "scriptController", messageId = 28 },
  ["battle/narration/immune/foe"] = { bank = "scriptController", messageId = 29 },
  ["battle/narration/protected/own"] = { bank = "scriptController", messageId = 15 },
  ["battle/narration/protected/wild"] = { bank = "scriptController", messageId = 16 },
  ["battle/narration/protected/foe"] = { bank = "scriptController", messageId = 17 },
  ["battle/narration/experience"] = { bank = "scriptController", messageId = 1 },
  ["battle/narration/experience/boosted"] = { bank = "scriptController", messageId = 2 },
  ["battle/narration/level-up"] = { bank = "scriptController", messageId = 3 },
  ["battle/level-up/stat-name"] = { bank = "scriptController", messageId = 947 },
  ["battle/level-up/stat-delta"] = { bank = "scriptController", messageId = 948 },
  ["battle/level-up/stat-total"] = { bank = "scriptController", messageId = 949 },
  ["battle/narration/learn-move"] = { bank = "scriptController", messageId = 4 },
  ["battle/narration/gotcha"] = { bank = "scriptController", messageId = 867 },
  ["battle/narration/caught-nickname-question"] = { bank = "scriptController", messageId = 868 },
  ["battle/narration/bag-used-item"] = { bank = "scriptController", messageId = 1206 },
  ["battle/narration/bag-stat-up"] = { bank = "scriptController", messageId = 1203 },
  ["battle/narration/bag-woke-up"] = { bank = "scriptController", messageId = 1210 },
  ["battle/narration/bag-cured-poison"] = { bank = "scriptController", messageId = 1207 },
  ["battle/narration/bag-cured-paralysis"] = { bank = "scriptController", messageId = 1208 },
  ["battle/narration/bag-healed-burn"] = { bank = "scriptController", messageId = 1209 },
  ["battle/narration/bag-thawed"] = { bank = "scriptController", messageId = 1211 },
  ["battle/narration/bag-snapped-out"] = { bank = "scriptController", messageId = 1212 },
  ["battle/narration/bag-restored-hp"] = { bank = "scriptController", messageId = 1214 },
  ["battle/narration/bag-guard-spec"] = { bank = "scriptController", messageId = 1204 },
  ["battle/narration/bag-getting-pumped"] = { bank = "scriptController", messageId = 1205 },
  ["battle/narration/item-could-not-be-used"] = { bank = "scriptController", messageId = 593 },
  ["battle/narration/no-running-from-trainer"] = { bank = "scriptController", messageId = 793 },
  ["battle/narration/cant-escape"] = { bank = "scriptController", messageId = 794 },
  ["battle/narration/ability-prevents-escape"] = { bank = "scriptController", messageId = 39 },
  ["battle/narration/wild-ability-prevents-escape"] = { bank = "scriptController", messageId = 40 },
  ["battle/narration/item-no-effect"] = { bank = "itemFeedback", messageId = 34 },
  ["battle/narration/pp-restored"] = { bank = "partyResult", messageId = 87 },
  -- Retail battle bag screen labels (battle_bag_menu.c PrintPocketMenuPage
  -- and PrintPocketName): pocket names and the last-used/USE buttons from
  -- msg 0005. Producer-only bank/member selection; runtime resolves text.
  ["battle/bag/pocket/hp-pp"] = { bank = "itemFeedback", messageId = 0 },
  ["battle/bag/pocket/restore"] = { bank = "itemFeedback", messageId = 1 },
  ["battle/bag/pocket/status"] = { bank = "itemFeedback", messageId = 2 },
  ["battle/bag/pocket/healers"] = { bank = "itemFeedback", messageId = 3 },
  ["battle/bag/pocket/battle-items"] = { bank = "itemFeedback", messageId = 6 },
  ["battle/bag/pocket/balls"] = { bank = "itemFeedback", messageId = 7 },
  ["battle/bag/last-used"] = { bank = "itemFeedback", messageId = 8 },
  ["battle/bag/use"] = { bank = "itemFeedback", messageId = 31 },
  ["battle/bag/list-pocket/hp-pp"] = { bank = "itemFeedback", messageId = 22 },
  ["battle/bag/list-pocket/restore"] = { bank = "itemFeedback", messageId = 23 },
  ["battle/bag/list-pocket/status"] = { bank = "itemFeedback", messageId = 24 },
  ["battle/bag/list-pocket/healers"] = { bank = "itemFeedback", messageId = 25 },
  ["battle/bag/list-pocket/balls"] = { bank = "itemFeedback", messageId = 26 },
  ["battle/bag/list-pocket/battle-items"] = { bank = "itemFeedback", messageId = 27 },
  -- Retail battle bag page number (BattleBagMenu_PrintPageNumber): the
  -- slash and the last/current counters from msg 0005.
  ["battle/bag/page/slash"] = { bank = "itemFeedback", messageId = 28 },
  ["battle/bag/page/last"] = { bank = "itemFeedback", messageId = 29 },
  ["battle/bag/page/current"] = { bank = "itemFeedback", messageId = 30 },
  -- Retail battle bag failure messages (BattleBagMenu_TryUseItem):
  -- doubles aim, full PC, embargo, and hidden-foe blocks from msg 0005.
  -- ballBlocked[2] is the second hidden-foe block (msg 48).
  ["battle/bag/message/no-aim-doubles"] = { bank = "itemFeedback", messageId = 44 },
  ["battle/bag/message/no-room"] = { bank = "itemFeedback", messageId = 45 },
  ["battle/bag/message/embargo"] = { bank = "itemFeedback", messageId = 46 },
  ["battle/bag/message/no-aim-hidden"] = { bank = "itemFeedback", messageId = 47 },
  ["battle/bag/message/no-aim-hidden-foe"] = { bank = "itemFeedback", messageId = 48 },
  -- Retail trainer-escape refusal (TryUseItem battleUseFunc 3, msg 0040
  -- id 37): Oak's rebuke naming the player, from its own bank.
  ["battle/bag/message/no-stealing"] = { bank = "noStealing", messageId = 37 },
  -- Retail battle party screen prompts and buttons (battle_party_menu.c):
  -- choose/use prompts, SHIFT/SUMMARY/CHECK MOVES, FORGET/CANCEL, and
  -- the HM refusal from msg 0006. Titles 6/7/94 already stage as child keys.
  ["battle/party/prompt/choose"] = { bank = "partyResult", messageId = 6 },
  ["battle/party/prompt/use"] = { bank = "partyResult", messageId = 7 },
  ["battle/party/button/shift"] = { bank = "partyResult", messageId = 15 },
  ["battle/party/button/summary"] = { bank = "partyResult", messageId = 18 },
  ["battle/party/button/check-moves"] = { bank = "partyResult", messageId = 19 },
  ["battle/party/button/forget"] = { bank = "partyResult", messageId = 58 },
  ["battle/party/button/cancel"] = { bank = "partyResult", messageId = 59 },
  ["battle/party/message/hm-forget"] = { bank = "partyResult", messageId = 60 },
  -- Retail party selection refusals (BattlePartyMenu_HandlePartyListInput
  -- and TryUseItemOnMon paths) from msg 0006.
  ["battle/party/message/already-in-battle"] = { bank = "partyResult", messageId = 76 },
  ["battle/party/message/no-energy"] = { bank = "partyResult", messageId = 77 },
  ["battle/party/message/cant-switch-out"] = { bank = "partyResult", messageId = 78 },
  ["battle/party/message/egg"] = { bank = "partyResult", messageId = 79 },
  ["battle/party/message/cant-switch-foe"] = { bank = "partyResult", messageId = 80 },
  ["battle/party/message/no-effect"] = { bank = "partyResult", messageId = 81 },
  ["battle/party/message/already-selected"] = { bank = "partyResult", messageId = 93 },
  ["battle/party/message/embargo"] = { bank = "partyResult", messageId = 95 },
  -- Retail party summary/move words painted on the wrapper rows
  -- (battle_party_menu.c PrintMonName/PrintAbilityName/PrintHeldItemName
  -- and the PrintLevelAndNextExp/PrintHPStat/DEFINE_PRINT_STAT families):
  -- the full msg 0006 label and value set the paired summary, move-list,
  -- and move-detail rows resolve. Mon names index the roster slot through
  -- sBattlePartyMonNameMsgIds (0x02224FF4) and move names index the held
  -- move slot through sBattlePartyMoveNameMsgIds (0x02224FE0). Msg 47
  -- stays unstaged (no party-menu printer reads it) and msg 57 stays
  -- unstaged (contest-forget only: PrintContestForgetMovePage, never a
  -- battle wrapper page).
  ["battle/party/stat/hp"] = { bank = "partyResult", messageId = 28 },
  ["battle/party/stat/hp-current"] = { bank = "partyResult", messageId = 29 },
  ["battle/party/stat/hp-max"] = { bank = "partyResult", messageId = 30 },
  ["battle/party/stat/hp-slash"] = { bank = "partyResult", messageId = 31 },
  ["battle/party/stat/attack"] = { bank = "partyResult", messageId = 32 },
  ["battle/party/stat/attack-value"] = { bank = "partyResult", messageId = 33 },
  ["battle/party/stat/defense"] = { bank = "partyResult", messageId = 34 },
  ["battle/party/stat/defense-value"] = { bank = "partyResult", messageId = 35 },
  ["battle/party/stat/sp-attack"] = { bank = "partyResult", messageId = 36 },
  ["battle/party/stat/sp-attack-value"] = { bank = "partyResult", messageId = 37 },
  ["battle/party/stat/sp-defense"] = { bank = "partyResult", messageId = 38 },
  ["battle/party/stat/sp-defense-value"] = { bank = "partyResult", messageId = 39 },
  ["battle/party/stat/speed"] = { bank = "partyResult", messageId = 40 },
  ["battle/party/stat/speed-value"] = { bank = "partyResult", messageId = 41 },
  ["battle/party/stat/level"] = { bank = "partyResult", messageId = 23 },
  ["battle/party/stat/level-value"] = { bank = "partyResult", messageId = 24 },
  ["battle/party/stat/exp"] = { bank = "partyResult", messageId = 25 },
  ["battle/party/stat/exp-value"] = { bank = "partyResult", messageId = 26 },
  ["battle/party/mon-name/0"] = { bank = "partyResult", messageId = 0 },
  ["battle/party/mon-name/1"] = { bank = "partyResult", messageId = 1 },
  ["battle/party/mon-name/2"] = { bank = "partyResult", messageId = 2 },
  ["battle/party/mon-name/3"] = { bank = "partyResult", messageId = 3 },
  ["battle/party/mon-name/4"] = { bank = "partyResult", messageId = 4 },
  ["battle/party/mon-name/5"] = { bank = "partyResult", messageId = 5 },
  ["battle/party/gender/male"] = { bank = "partyResult", messageId = 16 },
  ["battle/party/gender/female"] = { bank = "partyResult", messageId = 17 },
  ["battle/party/ability/name"] = { bank = "partyResult", messageId = 8 },
  ["battle/party/item/name"] = { bank = "partyResult", messageId = 9 },
  ["battle/party/item/none"] = { bank = "partyResult", messageId = 20 },
  ["battle/party/move/pp"] = { bank = "partyResult", messageId = 43 },
  ["battle/party/move/pp-label"] = { bank = "partyResult", messageId = 14 },
  ["battle/party/move/pp-current"] = { bank = "partyResult", messageId = 44 },
  ["battle/party/move/pp-max"] = { bank = "partyResult", messageId = 45 },
  ["battle/party/move/pp-slash"] = { bank = "partyResult", messageId = 46 },
  ["battle/party/move/power"] = { bank = "partyResult", messageId = 48 },
  ["battle/party/move/power-value"] = { bank = "partyResult", messageId = 49 },
  ["battle/party/move/no-value"] = { bank = "partyResult", messageId = 50 },
  ["battle/party/move/accuracy"] = { bank = "partyResult", messageId = 51 },
  ["battle/party/move/accuracy-value"] = { bank = "partyResult", messageId = 52 },
  ["battle/party/move/category"] = { bank = "partyResult", messageId = 53 },
  ["battle/party/move/category-physical"] = { bank = "partyResult", messageId = 54 },
  ["battle/party/move/category-status"] = { bank = "partyResult", messageId = 55 },
  ["battle/party/move/category-special"] = { bank = "partyResult", messageId = 56 },
  ["battle/party/move-name/0"] = { bank = "partyResult", messageId = 61 },
  ["battle/party/move-name/1"] = { bank = "partyResult", messageId = 64 },
  ["battle/party/move-name/2"] = { bank = "partyResult", messageId = 67 },
  ["battle/party/move-name/3"] = { bank = "partyResult", messageId = 70 },
  ["battle/party/move-name/4"] = { bank = "partyResult", messageId = 73 },
  ["battle/narration/transformed"] = { bank = "scriptController", messageId = 345 },
  ["battle/narration/form-change"] = { bank = "scriptController", messageId = 721 },
  -- Marking moves voice their subscript lines: lock-on takes aim (msg 378)
  -- while foresight, odor sleuth, and miracle eye identify (msg 432).
  ["battle/narration/identified"] = { bank = "scriptController", messageId = 432 },
  ["battle/narration/aimed"] = { bank = "scriptController", messageId = 378 },
  ["battle/narration/foretold/own"] = { bank = "scriptController", messageId = 472 },
  ["battle/narration/foretold/wild"] = { bank = "scriptController", messageId = 473 },
  ["battle/narration/foretold/foe"] = { bank = "scriptController", messageId = 474 },
  ["battle/narration/did-not-learn"] = { bank = "scriptController", messageId = 10 },
  ["battle/narration/charged/own"] = { bank = "scriptController", messageId = 487 },
  ["battle/narration/charged/wild"] = { bank = "scriptController", messageId = 488 },
  ["battle/narration/charged/foe"] = { bank = "scriptController", messageId = 489 },
  -- Semi-invulnerable charge strikes voice their own move-script line on
  -- the setup turn (msg_0197_00211 onward), not the generic Charge
  -- subscript line 487 that only the status move CHARGE prints. Each
  -- triple follows the own/wild/foe bank layout beside the generic one.
  ["battle/narration/charged/RAZOR_WIND/own"] = { bank = "scriptController", messageId = 211 },
  ["battle/narration/charged/RAZOR_WIND/wild"] = { bank = "scriptController", messageId = 212 },
  ["battle/narration/charged/RAZOR_WIND/foe"] = { bank = "scriptController", messageId = 213 },
  ["battle/narration/charged/SOLAR_BEAM/own"] = { bank = "scriptController", messageId = 214 },
  ["battle/narration/charged/SOLAR_BEAM/wild"] = { bank = "scriptController", messageId = 215 },
  ["battle/narration/charged/SOLAR_BEAM/foe"] = { bank = "scriptController", messageId = 216 },
  ["battle/narration/charged/SKULL_BASH/own"] = { bank = "scriptController", messageId = 217 },
  ["battle/narration/charged/SKULL_BASH/wild"] = { bank = "scriptController", messageId = 218 },
  ["battle/narration/charged/SKULL_BASH/foe"] = { bank = "scriptController", messageId = 219 },
  ["battle/narration/charged/SKY_ATTACK/own"] = { bank = "scriptController", messageId = 220 },
  ["battle/narration/charged/SKY_ATTACK/wild"] = { bank = "scriptController", messageId = 221 },
  ["battle/narration/charged/SKY_ATTACK/foe"] = { bank = "scriptController", messageId = 222 },
  ["battle/narration/charged/FLY/own"] = { bank = "scriptController", messageId = 223 },
  ["battle/narration/charged/FLY/wild"] = { bank = "scriptController", messageId = 224 },
  ["battle/narration/charged/FLY/foe"] = { bank = "scriptController", messageId = 225 },
  ["battle/narration/charged/DIG/own"] = { bank = "scriptController", messageId = 226 },
  ["battle/narration/charged/DIG/wild"] = { bank = "scriptController", messageId = 227 },
  ["battle/narration/charged/DIG/foe"] = { bank = "scriptController", messageId = 228 },
  ["battle/narration/charged/DIVE/own"] = { bank = "scriptController", messageId = 229 },
  ["battle/narration/charged/DIVE/wild"] = { bank = "scriptController", messageId = 230 },
  ["battle/narration/charged/DIVE/foe"] = { bank = "scriptController", messageId = 231 },
  ["battle/narration/charged/BOUNCE/own"] = { bank = "scriptController", messageId = 232 },
  ["battle/narration/charged/BOUNCE/wild"] = { bank = "scriptController", messageId = 233 },
  ["battle/narration/charged/BOUNCE/foe"] = { bank = "scriptController", messageId = 234 },
  ["battle/narration/charged/SHADOW_FORCE/own"] = { bank = "scriptController", messageId = 1082 },
  ["battle/narration/charged/SHADOW_FORCE/wild"] = { bank = "scriptController", messageId = 1083 },
  ["battle/narration/charged/SHADOW_FORCE/foe"] = { bank = "scriptController", messageId = 1084 },
  -- subscript_0232_TightenFocus (msg 497, TAG_NICKNAME) and
  -- subscript_0146_Snatch (msg 580, TAG_NICKNAME_NICKNAME).
  ["battle/narration/focus-preparation"] = { bank = "scriptController", messageId = 497 },
  ["battle/narration/snatch-interception"] = { bank = "scriptController", messageId = 580 },
  ["battle/narration/substitute-broke/own"] = { bank = "scriptController", messageId = 357 },
  ["battle/narration/substitute-broke/wild"] = { bank = "scriptController", messageId = 358 },
  ["battle/narration/substitute-broke/foe"] = { bank = "scriptController", messageId = 359 },
  ["battle/narration/sketched/own"] = { bank = "scriptController", messageId = 385 },
  ["battle/narration/sketched/wild"] = { bank = "scriptController", messageId = 386 },
  ["battle/narration/sketched/foe"] = { bank = "scriptController", messageId = 387 },
  ["battle/narration/mimicked/own"] = { bank = "scriptController", messageId = 836 },
  ["battle/narration/mimicked/wild"] = { bank = "scriptController", messageId = 837 },
  ["battle/narration/mimicked/foe"] = { bank = "scriptController", messageId = 838 },
  ["battle/narration/bide-release"] = { bank = "scriptController", messageId = 335 },
  ["battle/narration/bide-release/wild"] = { bank = "scriptController", messageId = 336 },
  ["battle/narration/bide-release/foe"] = { bank = "scriptController", messageId = 337 },
}
-- Status-move refusals named by their source subscripts: already
-- asleep (0055/0018/0031...), ability prevention (subscript_0018 msg
-- 329-331 and subscript_0141 msg 734-736), Uproar prevention (msg
-- 323-328), Safeguard (msg 200-202), and full-health Rest (msg 187-189).
local STATUS_REFUSAL_RECORDS = {
  ["already-asleep"] = { own = 57, wild = 58, foe = 59 },
  ["status-stayed-awake"] = { own = 329, wild = 330, foe = 331 },
  ["cant-sleep-uproar"] = { own = 323, wild = 324, foe = 325 },
  ["uproar-kept-awake"] = { own = 326, wild = 327, foe = 328 },
  ["safeguard-protected"] = { own = 200, wild = 201, foe = 202 },
  ["rest-hp-full"] = { own = 187, wild = 188, foe = 189 },
  ["yawn-ineffective"] = { own = 734, wild = 735, foe = 736 },
}
for route, variants in pairs(STATUS_REFUSAL_RECORDS) do
  for side, messageId in pairs(variants) do
    BattlePresentationSources.MESSAGE_RECORDS["battle/narration/" .. route .. "/" .. side] = {
      bank = "scriptController",
      messageId = messageId,
    }
  end
end
-- subscript_0055_Rest wording: a healthy user went to sleep, while a
-- cured prior condition slept and became healthy; both then restore HP.
local REST_VARIANT_RECORDS = {
  ["rest-sleep"] = { own = 205, wild = 206, foe = 207 },
  ["rest-healed"] = { own = 208, wild = 209, foe = 210 },
  ["regained-health"] = { own = 184, wild = 185, foe = 186 },
}
for route, variants in pairs(REST_VARIANT_RECORDS) do
  for side, messageId in pairs(variants) do
    BattlePresentationSources.MESSAGE_RECORDS["battle/narration/" .. route .. "/" .. side] = {
      bank = "scriptController",
      messageId = messageId,
    }
  end
end
-- subscript_0141_Yawn prints msg 545-551 by attacker and target sides
-- (own/wild/foe); the source pairs never mix wild and foe battlers.
local YAWN_DROWSY_RECORDS = {
  ["own/own"] = 545,
  ["own/wild"] = 546,
  ["own/foe"] = 547,
  ["wild/own"] = 548,
  ["wild/wild"] = 549,
  ["foe/own"] = 550,
  ["foe/foe"] = 551,
}
for route, messageId in pairs(YAWN_DROWSY_RECORDS) do
  BattlePresentationSources.MESSAGE_RECORDS["battle/narration/yawn-drowsy/" .. route] = {
    bank = "scriptController",
    messageId = messageId,
  }
end
-- subscript_0083_CheckDestinyBondGrudge prints msg 391-397 by fainted
-- user and taken-down attacker sides, then msg 568-570 by the side of
-- the attacker whose move Grudge emptied.
local DESTINY_BOND_RECORDS = {
  ["own/own"] = 391,
  ["own/wild"] = 392,
  ["own/foe"] = 393,
  ["wild/own"] = 394,
  ["wild/wild"] = 395,
  ["foe/own"] = 396,
  ["foe/foe"] = 397,
}
for route, messageId in pairs(DESTINY_BOND_RECORDS) do
  BattlePresentationSources.MESSAGE_RECORDS["battle/narration/destiny-bond/" .. route] = {
    bank = "scriptController",
    messageId = messageId,
  }
end
for side, messageId in pairs({ own = 568, wild = 569, foe = 570 }) do
  BattlePresentationSources.MESSAGE_RECORDS["battle/narration/grudge/" .. side] = {
    bank = "scriptController",
    messageId = messageId,
  }
end
local STATUS_VARIANT_RECORDS = {
  sleep = { own = 47, wild = 48, foe = 49 },
  poison = { own = 63, wild = 64, foe = 65 },
  toxic = { own = 79, wild = 80, foe = 81 },
  burn = { own = 85, wild = 86, foe = 87 },
  freeze = { own = 101, wild = 102, foe = 103 },
  paralysis = { own = 120, wild = 121, foe = 122 },
  confusion = { own = 156, wild = 157, foe = 158 },
}
for status, variants in pairs(STATUS_VARIANT_RECORDS) do
  for side, messageId in pairs(variants) do
    BattlePresentationSources.MESSAGE_RECORDS["battle/narration/status/" .. status .. "/" .. side] = {
      bank = "scriptController",
      messageId = messageId,
    }
  end
end
-- Residual damage lines (files/battledata/script/subscript: Poison,
-- Burn, subscript_0059_Bind msg 262 names the binding move,
-- subscript_0069_LeechSeed msg 296, subscript_0094_Nightmare msg 414,
-- subscript_0098_CurseDamage msg 424).
local RESIDUAL_VARIANT_RECORDS = {
  poison = { own = 73, wild = 74, foe = 75 },
  toxic = { own = 73, wild = 74, foe = 75 },
  burn = { own = 95, wild = 96, foe = 97 },
  bind = { own = 262, wild = 263, foe = 264 },
  leechseed = { own = 296, wild = 297, foe = 298 },
  nightmare = { own = 414, wild = 415, foe = 416 },
  curse = { own = 424, wild = 425, foe = 426 },
  -- subscript_0104_WeatherContinue msg 285 (hail and sandstorm alike).
  weather = { own = 285, wild = 286, foe = 287 },
  -- subscript_0215_HeldItemLoseHPMessage msg 1132-1134.
  ["held-item"] = { own = 1132, wild = 1133, foe = 1134 },
}
-- Actions refused before they start (subscript_0015_Flinched msg 181,
-- the recharge turn msg 360, subscript_0071_Disabled msg 609 and
-- subscript_0133_MoveFailTaunted msg 613 name the refused move).
local BLOCKED_VARIANT_RECORDS = {
  flinch = { own = 181, wild = 182, foe = 183 },
  recharge = { own = 360, wild = 361, foe = 362 },
  -- subscript_0108_ImmobilizedByLove (msg 172).
  infatuation = { own = 172, wild = 173, foe = 174 },
  disable = { own = 609, wild = 610, foe = 611 },
  taunt = { own = 613, wild = 614, foe = 615 },
}
-- Effects ending at turn end (battle_controller_player.c field and
-- battler condition updates over their *End subscripts). Battler lines
-- vary own/wild/foe, side lines own/foe, field lines carry no side.
local EXPIRE_VARIANT_RECORDS = {
  bind = { own = 265, wild = 266, foe = 267 },
  uproar = { own = 314, wild = 315, foe = 316 },
  encore = { own = 375, wild = 376, foe = 377 },
  confusion = { own = 153, wild = 154, foe = 155 },
  perishsong = { own = 439, wild = 440, foe = 441 },
  magnetrise = { own = 1039, wild = 1040, foe = 1041 },
  healblock = { own = 1060, wild = 1061, foe = 1062 },
  embargo = { own = 1138, wild = 1139, foe = 1140 },
  reflect = { own = 288, foe = 289 },
  lightscreen = { own = 288, foe = 289 },
  mist = { own = 288, foe = 289 },
  safeguard = { own = 203, foe = 204 },
  tailwind = { own = 1232, foe = 1233 },
  luckychant = { own = 1085, foe = 1086 },
}
local WISH_EXPIRE_VARIANTS = {
  -- subscript_0136_WishHeal lines: the healed occupant regained
  -- health, a full one hears it is full, and a Heal Blocked one hears
  -- the block. Identifiers follow the battle message bank like the
  -- neighboring per-effect records.
  healed = { own = 184, wild = 185, foe = 186 },
  full = { own = 187, wild = 188, foe = 189 },
  blocked = { own = 1054, wild = 1055, foe = 1056 },
}
for outcome, variants in pairs(WISH_EXPIRE_VARIANTS) do
  for side, messageId in pairs(variants) do
    BattlePresentationSources.MESSAGE_RECORDS["battle/narration/expire/wish-" .. outcome .. "/" .. side] = {
      bank = "scriptController",
      messageId = messageId,
    }
  end
end
for effect, variants in pairs(EXPIRE_VARIANT_RECORDS) do
  for side, messageId in pairs(variants) do
    BattlePresentationSources.MESSAGE_RECORDS["battle/narration/expire/" .. effect .. "/" .. side] = {
      bank = "scriptController",
      messageId = messageId,
    }
  end
end
for effect, messageId in pairs({ raindance = 803, sunnyday = 809, gravity = 1004, trickroom = 1076 }) do
  BattlePresentationSources.MESSAGE_RECORDS["battle/narration/expire/" .. effect] = {
    bank = "scriptController",
    messageId = messageId,
  }
end
for action, variants in pairs(BLOCKED_VARIANT_RECORDS) do
  for side, messageId in pairs(variants) do
    BattlePresentationSources.MESSAGE_RECORDS["battle/narration/blocked/" .. action .. "/" .. side] = {
      bank = "scriptController",
      messageId = messageId,
    }
  end
end
-- subscript_0073_EncoreStart: "{0} received an encore!" (msg 372-374).
local ENCORED_VARIANT_RECORDS = {
  own = 372,
  wild = 373,
  foe = 374,
}
for side, messageId in pairs(ENCORED_VARIANT_RECORDS) do
  BattlePresentationSources.MESSAGE_RECORDS["battle/narration/encored/" .. side] = {
    bank = "scriptController",
    messageId = messageId,
  }
end
for condition, variants in pairs(RESIDUAL_VARIANT_RECORDS) do
  for side, messageId in pairs(variants) do
    BattlePresentationSources.MESSAGE_RECORDS["battle/narration/residual/" .. condition .. "/" .. side] = {
      bank = "scriptController",
      messageId = messageId,
    }
  end
end
-- subscript_0263_BadDreams msg 1121-1127: the sleeping victim and the
-- opposing Bad Dreams holder vary by their own side classes.
local BAD_DREAMS_RECORDS = {
  ["own/own"] = 1121,
  ["own/wild"] = 1122,
  ["own/foe"] = 1123,
  ["wild/own"] = 1124,
  ["wild/wild"] = 1125,
  ["foe/own"] = 1126,
  ["foe/foe"] = 1127,
}
for route, messageId in pairs(BAD_DREAMS_RECORDS) do
  BattlePresentationSources.MESSAGE_RECORDS["battle/ability/bad-dreams/" .. route] = {
    bank = "scriptController",
    messageId = messageId,
  }
end
-- Held-item residual activation lines name the holder and its item,
-- varying by the holder's side class (HeldItemHeal, HeldItemCure*,
-- HeldItemRaiseCritrate, HeldItemRestorePP, HeldItemRestoreStatdown,
-- HeldItemGradualRestoreHP, PowerHerb, and HeldItemAccuracyUp
-- subscripts).
local HELD_ITEM_ACTIVATION_RECORDS = {
  pumped = { own = 597, wild = 598, foe = 599 },
  healed = { own = 899, wild = 900, foe = 901 },
  ["pp-restored"] = { own = 902, wild = 903, foe = 904 },
  ["status-restored"] = { own = 905, wild = 906, foe = 907 },
  ["gradual-heal"] = { own = 908, wild = 909, foe = 910 },
  charged = { own = 1251, wild = 1252, foe = 1253 },
  ["accuracy-boosted"] = { own = 1157, wild = 1158, foe = 1159 },
  ["cured-paralysis"] = { own = 875, wild = 876, foe = 877 },
  ["cured-poison"] = { own = 878, wild = 879, foe = 880 },
  ["cured-burn"] = { own = 881, wild = 882, foe = 883 },
  thawed = { own = 884, wild = 885, foe = 886 },
  ["woke-up"] = { own = 887, wild = 888, foe = 889 },
  ["confusion-cured"] = { own = 890, wild = 891, foe = 892 },
  ["cure-all"] = { own = 896, wild = 897, foe = 898 },
}
for route, variants in pairs(HELD_ITEM_ACTIVATION_RECORDS) do
  for side, messageId in pairs(variants) do
    BattlePresentationSources.MESSAGE_RECORDS["battle/narration/held-item/" .. route .. "/" .. side] = {
      bank = "scriptController",
      messageId = messageId,
    }
  end
end
-- subscript_0264_SuperEffectiveBerries prints the sideless weakened-power
-- line (msg 1131) naming the berry and the weakened move.
BattlePresentationSources.MESSAGE_RECORDS["battle/narration/held-item/weakened"] = {
  bank = "scriptController",
  messageId = 1131,
}
-- subscript_0266_HeldItemRecoilWhenHit msg 1160-1166 names the hurt
-- battler and the berry holder by their side classes; the wild/foe and
-- foe/wild pairings never meet in play and reuse the unmarked-holder
-- variants of their hurt side.
local HELD_ITEM_RECOIL_RECORDS = {
  ["own/own"] = 1160,
  ["own/wild"] = 1161,
  ["own/foe"] = 1162,
  ["wild/own"] = 1163,
  ["wild/wild"] = 1164,
  ["wild/foe"] = 1163,
  ["foe/own"] = 1165,
  ["foe/foe"] = 1166,
  ["foe/wild"] = 1165,
}
for route, messageId in pairs(HELD_ITEM_RECOIL_RECORDS) do
  BattlePresentationSources.MESSAGE_RECORDS["battle/narration/held-item/recoil-when-hit/" .. route] = {
    bank = "scriptController",
    messageId = messageId,
  }
end
local STATUS_GATE_RECORDS = {
  ["asleep/own"] = 299,
  ["asleep/wild"] = 300,
  ["asleep/foe"] = 301,
  ["paralysis/wild"] = 131,
  ["paralysis/foe"] = 132,
  ["paralysis/own"] = 130,
  ["freeze/wild"] = 112,
  ["freeze/foe"] = 113,
  ["freeze/own"] = 111,
  ["woke/own"] = 302,
  ["woke/wild"] = 303,
  ["woke/foe"] = 304,
  -- subscript_0019_WakeUp under an active Uproar (msg 305-307).
  ["woke-uproar/own"] = 305,
  ["woke-uproar/wild"] = 306,
  ["woke-uproar/foe"] = 307,
  ["thawed/own"] = 114,
  ["thawed/wild"] = 115,
  ["thawed/foe"] = 116,
  -- subscript_0038_Confused (msg 150).
  ["confused/own"] = 150,
  ["confused/wild"] = 151,
  ["confused/foe"] = 152,
  -- subscript_0107_Infatuated (msg 165): TAG_NICKNAME_NICKNAME offsets by
  -- the infatuated side, then the lover's side.
  ["infatuated/own/own"] = 165,
  ["infatuated/own/wild"] = 166,
  ["infatuated/own/foe"] = 167,
  ["infatuated/wild/own"] = 168,
  ["infatuated/wild/wild"] = 169,
  ["infatuated/foe/own"] = 170,
  ["infatuated/foe/foe"] = 171,
}
for route, messageId in pairs(STATUS_GATE_RECORDS) do
  BattlePresentationSources.MESSAGE_RECORDS["battle/narration/status-gate/" .. route] = {
    bank = "scriptController",
    messageId = messageId,
  }
end
local CURED_RECORDS = {
  ["thawed/own"] = 114,
  ["thawed/wild"] = 115,
  ["thawed/foe"] = 116,
  ["paralysis-healed/own"] = 136,
  ["paralysis-healed/wild"] = 137,
  ["paralysis-healed/foe"] = 138,
  ["confusion-cured/own"] = 153,
  ["confusion-cured/wild"] = 154,
  ["confusion-cured/foe"] = 155,
}
for route, messageId in pairs(CURED_RECORDS) do
  BattlePresentationSources.MESSAGE_RECORDS["battle/narration/cured/" .. route] = {
    bank = "scriptController",
    messageId = messageId,
  }
end
for classId, classKey in pairs(BattleSources.trainerClassKeys) do
  BattlePresentationSources.MESSAGE_RECORDS["battle/trainer-class/" .. classKey] = {
    bank = "trainerClassPlaceholder",
    messageId = classId,
  }
end
local ATTACK_MESSAGE_OFFSETS = { own = 0, wild = 1, foe = 2 }
for moveId, moveKey in pairs(MonSources.moveKeys) do
  if moveId > 0 then
    for side, offset in pairs(ATTACK_MESSAGE_OFFSETS) do
      BattlePresentationSources.MESSAGE_RECORDS["battle/move-use/" .. moveKey .. "/" .. side] = {
        bank = "attackMessage",
        messageId = moveId * 3 + offset,
      }
    end
  end
end
local STAT_PLACEHOLDER_IDS = {
  hp = 0,
  attack = 1,
  defense = 2,
  speed = 3,
  specialAttack = 4,
  specialDefense = 5,
  accuracy = 6,
  evasion = 7,
}
for statKey, statId in pairs(STAT_PLACEHOLDER_IDS) do
  BattlePresentationSources.MESSAGE_RECORDS["battle/stat/" .. statKey] = {
    bank = "statPlaceholder",
    messageId = statId,
  }
end
local STAGE_MESSAGE_IDS = {
  ["up/normal"] = { own = 750, wild = 751, foe = 752 },
  ["up/sharp"] = { own = 753, wild = 754, foe = 755 },
  ["down/normal"] = { own = 762, wild = 763, foe = 764 },
  ["down/harsh"] = { own = 765, wild = 766, foe = 767 },
  ["max-up"] = { own = 142, wild = 143, foe = 144 },
  ["max-down"] = { own = 145, wild = 146, foe = 147 },
}
for action, variants in pairs(STAGE_MESSAGE_IDS) do
  for side, messageId in pairs(variants) do
    BattlePresentationSources.MESSAGE_RECORDS["battle/narration/stage/" .. action .. "/" .. side] = {
      bank = "scriptController",
      messageId = messageId,
    }
  end
end
local ITEM_STAGE_MESSAGE_IDS = {
  normal = { own = 756, wild = 757, foe = 758 },
  sharp = { own = 759, wild = 760, foe = 761 },
}
for strength, variants in pairs(ITEM_STAGE_MESSAGE_IDS) do
  for side, messageId in pairs(variants) do
    BattlePresentationSources.MESSAGE_RECORDS["battle/narration/trainer-stat-raised/" .. strength .. "/" .. side] = {
      bank = "scriptController",
      messageId = messageId,
    }
  end
end
-- Front trainer portraits follow GetTrainerPicFileIds with battlerPosition
-- 2 in pokemon.c. Keep the physical member formula here; published keys
-- are trainer:<semantic class key> and never expose class/member numbers.
BattlePresentationSources.TRAINER_PICTURES = {
  source = {
    file = "src/pokemon.c",
    symbol = "GetTrainerPicFileIds",
  },
  backpicSource = {
    file = "src/pokemon.c",
    symbol = "TrainerClassToBackpicID",
  },
  frontArchive = "NARC_a_0_5_8",
  backArchive = "NARC_a_0_0_6",
  frontClasses = BattleSources.trainerClassKeys,
  -- CreateTrainerPicSprite loads a second bank for the Castle Valet portrait.
  frontPaletteBanks = { CASTLE_VALET = 2 },
  backClasses = { PKMN_TRAINER_ETHAN = 0, PKMN_TRAINER_LYRA = 1 },
  throwOffsets = {
    source = { file = "asm/battle_controller_opponent_data.s", symbol = "gBallThrowOffsets" },
    [0] = {
      { x = 0, y = 128 },
      { x = -34, y = 4 },
      { x = -28, y = -11 },
      { x = 50, y = -12 },
      { x = 32767, y = 32767 },
      { x = 32767, y = 32767 },
    },
    [1] = {
      { x = 0, y = 128 },
      { x = -34, y = 4 },
      { x = -28, y = -11 },
      { x = 50, y = -12 },
      { x = 50, y = -12 },
      { x = 32767, y = 32767 },
    },
  },
  membersPerClass = 5,
  memberOffsets = { character = 0, palette = 1, cell = 2, animation = 3, auxiliary = 4 },
  outputPrefix = "trainer:",
}
BattlePresentationSources.MENU_MESSAGES = {
  ["battle/bide-release"] = 335,
  ["battle/bide-release/wild"] = 336,
  ["battle/bide-release/foe"] = 337,
  ["battle/capture-shakes/0"] = 863,
  ["battle/capture-shakes/1"] = 864,
  ["battle/capture-shakes/2"] = 865,
  ["battle/capture-shakes/3"] = 866,
  ["battle/capture-shakes/4"] = 867,
  ["battle/pc-transfer/has-space/someone"] = 1174,
  ["battle/pc-transfer/has-space/bill"] = 1175,
  ["battle/pc-transfer/box-full/someone"] = 1176,
  ["battle/pc-transfer/box-full/bill"] = 1177,
  ["label/fight"] = 924,
  ["label/bag"] = 925,
  ["label/pokemon"] = 926,
  ["label/run"] = 927,
  ["label/cancel"] = 928,
  ["label/move-cancel"] = 929,
  ["label/target-cancel"] = 930,
  ["label/safari-ball"] = 931,
  ["label/safari-bait"] = 932,
  ["label/safari-mud"] = 933,
  ["label/pp"] = 937,
  ["label/pp-max"] = 938,
  ["label/yes"] = 940,
  ["label/no"] = 941,
  ["label/target-gender-male"] = 962,
  ["label/target-gender-female"] = 963,
  ["label/target-gender-unknown"] = 964,
  ["template/mon-male-level"] = 944,
  ["template/mon-female-level"] = 945,
  ["template/mon-neutral-level"] = 946,
  ["label/pal-park-ball"] = 1223,
  ["label/recorder-stop"] = 1260,
  ["status/recorder-0"] = 1261,
  ["status/recorder-1"] = 1262,
  ["status/recorder-2"] = 1263,
  ["status/recorder-3"] = 1264,
  ["status/recorder-4"] = 1265,
  ["status/recorder-5"] = 1266,
  ["label/bug-contest-ball"] = 1270,
  ["template/bug-contest-remaining-balls"] = 1271,
  ["label/forget-move"] = 1181,
  ["label/keep-move"] = 1182,
  ["prompt/give-up"] = 1186,
  ["prompt/keep-battling"] = 1187,
  ["label/safari-balls"] = 950,
  ["status/safari-balls-remaining"] = 951,
  ["label/switch"] = 1215,
  ["label/keep-battling-switch"] = 1216,
  ["label/use-next-mon"] = 1217,
  ["label/flee"] = 1218,
  ["label/pal-park-balls"] = 1220,
  ["status/pal-park-balls-remaining"] = 1221,
  ["label/bug-contest-gender-male"] = 1272,
  ["label/bug-contest-gender-female"] = 1273,
  ["template/bug-contest-level"] = 1274,
}

-- Message choices whose branches are source-visible at battle-menu callsites.
-- Message IDs stay here as producer inputs; the compiler emits only semantic
-- keys and placeholder requirements.
BattlePresentationSources.MENU_MODE_RULES = {
  standard = {
    labels = { fight = "label/fight", bag = "label/bag", pokemon = "label/pokemon" },
    dynamicFields = {},
  },
  safari = {
    labels = { fight = "label/safari-ball", bag = "label/safari-bait", pokemon = "label/safari-mud" },
    dynamicFields = {},
  },
  ["pal-park"] = {
    labels = { fight = "label/pal-park-ball", bag = "label/safari-bait", pokemon = "label/safari-mud" },
    dynamicFields = {},
  },
  ["bug-contest"] = {
    labels = { fight = "label/fight", bag = "label/bug-contest-ball", pokemon = "label/pokemon" },
    dynamicFields = { "caughtPokemonGender", "caughtPokemonLevel", "remainingBalls" },
  },
}

BattlePresentationSources.MENU_MESSAGE_ROUTES = {
  ["menu/bug-contest-level"] = {
    template = "template/bug-contest-level",
    inputs = { "caughtPokemonLevel" },
  },
  ["menu/bug-contest-caught-gender"] = {
    variants = { "label/bug-contest-gender-male", "label/bug-contest-gender-female" },
    inputs = { "caughtPokemonGender" },
  },
  ["menu/bug-contest-remaining-balls"] = {
    template = "template/bug-contest-remaining-balls",
    inputs = { "remainingBalls" },
  },
  ["menu/give-up-move"] = {
    templates = { "prompt/give-up", "prompt/keep-battling" },
    inputs = { "moveName" },
  },
  ["menu/vs-recorder-feedback"] = {
    variants = {
      "status/recorder-0",
      "status/recorder-1",
      "status/recorder-2",
      "status/recorder-3",
    },
    inputs = { "playbackStatus" },
    branches = {
      paused = { "status/recorder-0", "status/recorder-1" },
      corrupted = { "status/recorder-2", "status/recorder-3" },
    },
  },
}

-- Battle menu renderers consume these values from live battle state. Their
-- referenced icon and type visuals are owned by the mon and bag catalogs.
BattlePresentationSources.MENU_RUNTIME_CONTEXTS = {
  bugContest = {
    inputs = {
      "caughtPokemonSpecies",
      "caughtPokemonForm",
      "caughtPokemonGender",
      "caughtPokemonLevel",
      "remainingSafariBalls",
    },
    assetRoles = { "pokemonIcon" },
  },
  targetSelection = {
    inputs = {
      "targetCandidates",
      "selectedTarget",
      "targetHitMask",
      "nickname",
      "gender",
      "species",
      "form",
      "hpCondition",
      "statusAnimation",
    },
    assetRoles = { "pokemonIcon", "battleCondition" },
  },
  moveSelection = {
    inputs = { "moveIds", "currentPP", "maximumPP" },
    assetRoles = { "moveTypeIcon" },
  },
  frontierLayout = {
    inputs = { "frontierBattle" },
    assetRoles = { "frontierMenuLayout" },
  },
}

-- Typed semantic inputs read by the pinned battle-menu constructors and
-- their direct callers. These records complement the compact runtime index:
-- they preserve the source data needed to render dynamic rows without
-- exposing NARC identities or packed battle flags.
BattlePresentationSources.MENU_CONTEXTS = {
  main = {
    inputs = {
      mode = { type = "enum", values = { "standard", "safari", "pal-park", "bug-contest" } },
      cancelRun = { type = "boolean" },
      frontier = { type = "boolean" },
    },
    modes = { "standard", "safari", "pal-park", "bug-contest" },
  },
  bugContest = {
    caughtPokemon = {
      optional = true,
      fields = {
        species = "species",
        form = "form",
        gender = { type = "enum", values = { "male", "female", "genderless" } },
        level = "integer",
      },
      absentSpecies = "species/none",
    },
    remainingSafariBalls = "integer",
    sprites = "bugContest",
  },
  frontier = {
    input = "isFrontier",
    predicate = "BattleSystem_IsInFrontier",
    overrides = "frontier",
  },
  moveSelection = {
    slotCount = 4,
    slots = {
      move = "move",
      currentPP = "integer",
      maximumPP = "integer",
      derived = { moveName = "move-name", moveType = "move-type", typeIcon = "move-type-icon" },
      emptyMove = "move/none",
    },
  },
  targetSelection = {
    slotCount = 4,
    order = "targetOrder",
    hitMask = "targetHitMask",
    visibility = { candidateFlag = "hide", requiredValue = true, hitRequired = true },
    candidate = {
      battler = "battler",
      gender = "gender",
      selectedPartyMon = "party-index",
      hp = "integer",
      maximumHP = "integer",
      status = "battle-status",
      nickname = "box-mon-nickname",
      species = "species",
      form = "form",
    },
    iconAssetRoles = { "pokemonIcon", "battleCondition" },
  },
  vsRecorder = {
    sourceSelector = 18,
    inputs = { playbackStatus = { type = "enum", values = { "paused", "corrupted" } } },
    screenRole = "vsRecorder",
    stopMessage = "label/recorder-stop",
    feedbackRoute = "menu/vs-recorder-feedback",
  },
}

-- BattleInput_PrintSystemMessage accepts an index from ov12_0223BFFC.
-- Pinned callers pass 0 for recorder pause and 1 for an invalid recorded
-- action/exit path. Index 2 (battle too long) has no pinned caller.
BattlePresentationSources.RECORDER_FEEDBACK_SOURCE_FLAGS = { [0] = "paused", [1] = "corrupted" }
BattlePresentationSources.RECORDER_FEEDBACK_UNREACHABLE_FLAGS = { [2] = "battleTooLong" }

---@param sourceFlag integer source-only BattleInput_PrintSystemMessage index
---@return string|nil semantic feedback route
function BattlePresentationSources.recorderFeedbackRoute(sourceFlag)
  return BattlePresentationSources.RECORDER_FEEDBACK_SOURCE_FLAGS[sourceFlag]
end

local TRANSITION_TERRAIN_KEYS = {
  plain = true,
  sand = true,
  grass = true,
  puddle = true,
  mountain = true,
  cave = true,
  snow = true,
  water = true,
  ice = true,
  building = true,
  great_marsh = true,
  unknown = true,
  will = true,
  koga = true,
  bruno = true,
  karen = true,
  lance = true,
  distortion_world = true,
  battle_tower = true,
  battle_factory = true,
  battle_arcade = true,
  battle_castle = true,
  battle_hall = true,
  giratina = true,
}

local TRANSITION_TIME_KEYS = { morning = true, day = true, evening = true, night = true, late = true }

---@param mode "standard"|"safari"|"pal-park"|"bug-contest"
---@param isFrontier boolean
---@param cancelRun boolean
---@return { key: string, layoutVariant: string, labels: table<string, string>, dynamicFields: string[] }
function BattlePresentationSources.menuDisplay(mode, isFrontier, cancelRun)
  local sourceRule = assert(BattlePresentationSources.MENU_MODE_RULES[mode], "menu mode is source-defined")
  assert(type(isFrontier) == "boolean", "Frontier state is explicit")
  assert(type(cancelRun) == "boolean", "cancel/run display state is explicit")
  local labels = {}
  for key, messageKey in pairs(sourceRule.labels) do
    labels[key] = messageKey
  end
  labels.run = cancelRun and "label/cancel" or "label/run"
  local dynamicFields = {}
  for index, field in ipairs(sourceRule.dynamicFields) do
    dynamicFields[index] = field
  end
  return {
    key = "menu/main/" .. mode,
    layoutVariant = isFrontier and "frontier" or "standard",
    labels = labels,
    dynamicFields = dynamicFields,
  }
end

-- The fallback formula is source logic from ov01_021F0D20. These inputs
-- choose a native table selector; callers keep that integer in provenance.
BattlePresentationSources.TRANSITION_FALLBACK = {
  terrainOffset = { cave = 4, water = 2 },
  offsetTimes = { "night", "late" },
  trainerOffset = 6,
}

---@param terrain string semantic source terrain
---@param timeOfDay string source time of day
---@param isTrainer boolean trainer battle bit
---@return integer|nil native fallback selector; nil for an unknown source axis
function BattlePresentationSources.transitionFallbackSelector(terrain, timeOfDay, isTrainer)
  if TRANSITION_TERRAIN_KEYS[terrain] ~= true or TRANSITION_TIME_KEYS[timeOfDay] ~= true then
    return nil
  end
  if type(isTrainer) ~= "boolean" then
    return nil
  end
  local selector = BattlePresentationSources.TRANSITION_FALLBACK.terrainOffset[terrain] or 0
  if timeOfDay == "night" or timeOfDay == "late" then
    selector = selector + 1
  end
  if isTrainer then
    selector = selector + BattlePresentationSources.TRANSITION_FALLBACK.trainerOffset
  end
  return selector
end

-- The source initializes four SUB BG layers at the origin. Menu payloads use
-- 32x32 tile maps; the visible touch surface is 256x192.
BattlePresentationSources.MENU_LAYOUT = {
  width = 256,
  height = 192,
  tilemapWidth = 32,
  tilemapHeight = 32,
  layers = {
    { key = "menu/background-0", index = 0, x = 0, y = 0 },
    { key = "menu/background-1", index = 1, x = 0, y = 0 },
    { key = "menu/background-2", index = 2, x = 0, y = 0 },
    { key = "menu/background-3", index = 3, x = 0, y = 0 },
  },
}

-- Shared lower-screen backdrop member whose bank-zero color 1 pulses while
-- the battle command touch menu is open.
BattlePresentationSources.MENU_PULSE_SCREEN = 43

-- Button feedback is applied to the selected source screen buffer by
-- battle_input.c::ov12_02268EE4. Rectangles are inclusive 8x8 tile bounds;
-- offsets are raw 16-bit screen-entry increments for idle, selected, and
-- pressed feedback. The runtime receives only generated patch images.
BattlePresentationSources.MENU_FEEDBACK = {
  command = {
    screenIndex = 1,
    states = { selected = 192, pressed = 384 },
    buttons = {
      { id = "fight", left = 2, top = 4, right = 29, bottom = 15 },
      { id = "bag", left = 0, top = 17, right = 9, bottom = 23 },
      { id = "pokemon", left = 22, top = 17, right = 31, bottom = 23 },
      { id = "run", left = 11, top = 18, right = 20, bottom = 23 },
    },
  },
  moves = {
    screenIndex = 1,
    states = { selected = 192, pressed = 384 },
    buttons = {
      { id = "move:0", left = 0, top = 2, right = 15, bottom = 9 },
      { id = "move:1", left = 16, top = 2, right = 31, bottom = 9 },
      { id = "move:2", left = 0, top = 10, right = 15, bottom = 17 },
      { id = "move:3", left = 16, top = 10, right = 31, bottom = 17 },
      { id = "cancel", left = 1, top = 18, right = 30, bottom = 23 },
    },
  },
  target = {
    screenIndex = 1,
    states = { selected = 192, pressed = 384 },
    buttons = {
      { id = "target:0", left = 0, top = 10, right = 14, bottom = 17 },
      { id = "target:1", left = 17, top = 0, right = 31, bottom = 9 },
      { id = "target:2", left = 17, top = 10, right = 31, bottom = 17 },
      { id = "target:3", left = 0, top = 0, right = 14, bottom = 9 },
      { id = "cancel", left = 1, top = 18, right = 30, bottom = 23 },
    },
  },
  twoOption = {
    screenIndex = 1,
    states = { selected = 5, pressed = 10 },
    buttons = {
      { id = "yes", left = 0, top = 4, right = 31, bottom = 11 },
      { id = "cancel", left = 0, top = 13, right = 31, bottom = 20 },
    },
  },
}

-- Fight-menu move buttons (BattleInput_CreateFightMenuObjects): each move
-- loads its type palette (overlay_06.c sMoveTypePalettes, an 18-entry
-- pointer table discovered in ARM9 overlay 6) over lower palette bank
-- 8 + slot; the first empty slot onward copies the blank button tiles
-- (sEmptyMoveButtonsScreenOffsets over sEmptyMoveButtonsTouchscreenRect)
-- and loads lower bank 14 into the slot's bank.
BattlePresentationSources.MOVE_BUTTONS = {
  typePalettes = { cpu = "arm9", overlayId = 6, count = 18 },
  firstBank = 8,
  emptyBank = 14,
  empty = {
    { offset = 0x22F, left = 0, top = 3, right = 15, bottom = 9 },
    { offset = 0x22C, left = 16, top = 3, right = 31, bottom = 9 },
    { offset = 0x229, left = 0, top = 11, right = 15, bottom = 17 },
    { offset = 0x226, left = 16, top = 11, right = 31, bottom = 17 },
  },
}

-- Target-menu buttons a move range does not hit
-- (BattleInput_SetEmptyTargetButton): the blank tiles at
-- sEmptyTargetButtonsScreenOffsets over sEmptyTargetButtonsTouchscreenRect
-- with lower bank 14 loaded into the button's bank, while the frame
-- screen above fills the same rectangle with the clear tile (the last
-- character of the 0x6000-byte lower block, palette 0).
-- BattleInput_DrawTargetLinkTiles writes tile 676 into the frame screen
-- between linked hit buttons.
BattlePresentationSources.TARGET_BUTTONS = {
  buttonScreenIndex = 1,
  frameScreenIndex = 2,
  emptyBank = 14,
  clearTile = 0x6000 / 0x20 - 1,
  empty = {
    { id = "target:0", bank = 6, offset = 0x238, left = 0, top = 11, right = 14, bottom = 17 },
    { id = "target:1", bank = 12, offset = 0x235, left = 17, top = 1, right = 31, bottom = 9 },
    { id = "target:2", bank = 13, offset = 0x232, left = 17, top = 11, right = 31, bottom = 17 },
    { id = "target:3", bank = 5, offset = 0x23B, left = 0, top = 1, right = 14, bottom = 9 },
  },
  linkTile = 676,
  links = {
    { id = "target:0+target:2", left = 15, top = 12, right = 16, bottom = 16 },
    { id = "target:0+target:3", left = 2, top = 10, right = 12, bottom = 10 },
    { id = "target:1+target:2", left = 19, top = 10, right = 29, bottom = 10 },
    { id = "target:1+target:3", left = 15, top = 3, right = 16, bottom = 7 },
  },
}

-- Physical lower BG planes receiving each menu's screen buffers: the
-- sBattleMenuTemplates screenBufferIds slot is the plane BattleInput_ChangeMenu
-- loads (SUB_0 + slot). Order matches each ordinary menu's role members.
BattlePresentationSources.MENU_PLANES = {
  command = { 0, 1, 2 },
  moves = { 0, 2 },
  target = { 0, 1, 2 },
  twoOption = { 0, 2 },
}

-- Per-composition screen-buffer template ids and per-plane priorities
-- pinned by the battle-input menu composition (sBattleMenuTemplates);
-- the fourth plane stays unused. Order matches each menu's role members.
BattlePresentationSources.MENU_TEMPLATES = {
  command = { templates = { 1, 2, 0 }, priorities = { 2, 3, 3 } },
  moves = { templates = { 3, 0 }, priorities = { 2, 3 } },
  target = { templates = { 4, 5, 0 }, priorities = { 2, 1, 3 } },
  twoOption = { templates = { 6, 0 }, priorities = { 2, 3 } },
}

-- Optional source message route fields and their normalized names.
BattlePresentationSources.MESSAGE_SOURCE_ROUTE_FIELDS = {
  programContext = "programContext",
  placeholderPlan = "placeholderPlan",
  mailExpansion = "expansion",
  mailCase = "selectionCase",
  placeholders = "placeholderInputs",
  buffers = "bufferPlan",
  selection = "selection",
  recordSelection = "recordSelection",
  resources = "resources",
  routes = "routes",
  reachable = "reachableCases",
  unresolved = "unresolvedCases",
}

-- Transition resource-set kinds never stage BG maps.
BattlePresentationSources.TRANSITION_SET_KINDS = { palette = true, texture = true, cell = true, animation = true }

BattlePresentationSources.TRANSITION_INTERNAL_KINDS =
  { palette = "palette", character = "texture", cell = "cell", animation = "animation" }

BattlePresentationSources.TRANSITION_KIND_BY_ROLE = {
  palette = "palette",
  character = "texture",
  characters = "texture",
  cell = "cell",
  animation = "animation",
  map = "map",
  maps = "map",
}

-- NARC-109 loads whose complete resource-kind/member tuples are source-
-- confirmed by overlay_01_021EFB38.s and overlays 114/117. These tuples are
-- producer-only; runtime descriptors use semantic resource keys and hashes.
BattlePresentationSources.TRANSITION_ARCHIVE = "NARC_a_1_0_9"

-- Transition resource-set traversal order behind one semantic route: each
-- group stages its route resources under `<set>/<resource>` keys. Sets
-- never stage BG maps.
BattlePresentationSources.TRANSITION_ROUTE_GROUPS = {
  "sprite",
  "record",
  "fixedSprite",
  "extraSprite",
  "opponent",
  "nameplate",
  "spriteVariants",
  "background",
  "nameWindow",
  "sceneAssets",
  "wildCellOrders",
}

-- Context inputs by semantic route family, matched by key prefix.
BattlePresentationSources.TRANSITION_FAMILY_CONTEXT = {
  { prefix = "^fallback/", inputs = { "battleType", "terrain", "timeOfDay" } },
  { prefix = "^wild/", inputs = { "wildSpecies", "battleType" } },
  { prefix = "^trainer/", inputs = { "trainerClass", "battleType" } },
}
BattlePresentationSources.TRANSITION_SELECTOR_FAMILIES = {}
local function assignTransitionFamily(first, last, family)
  for selector = first, last do
    BattlePresentationSources.TRANSITION_SELECTOR_FAMILIES[selector] = family
  end
end
assignTransitionFamily(0, 5, "overlay-120")
assignTransitionFamily(6, 11, "overlay-119")
assignTransitionFamily(12, 33, "overlay-115")
assignTransitionFamily(34, 36, "overlay-116")
assignTransitionFamily(37, 38, "overlay-114")
assignTransitionFamily(39, 44, "overlay-117")
assignTransitionFamily(45, 45, "overlay-118")
assignTransitionFamily(46, 46, "overlay-120")

-- Semantic edges before callback dispatch. The native table slot and class
-- ordinal are provenance; callers resolve these symbolic route keys.
BattlePresentationSources.TRANSITION_PRESELECTION = {
  trainerClasses = {
    LEADER_FALKNER = "trainer/falkner",
    LEADER_BUGSY = "trainer/bugsy",
    LEADER_WHITNEY = "trainer/whitney",
    LEADER_MORTY = "trainer/morty",
    LEADER_JASMINE = "trainer/jasmine",
    LEADER_CHUCK = "trainer/chuck",
    LEADER_PRYCE = "trainer/pryce",
    LEADER_CLAIR = "trainer/clair",
    LEADER_BROCK = "trainer/brock",
    LEADER_MISTY = "trainer/misty",
    LEADER_LT_SURGE = "trainer/lt-surge",
    LEADER_ERIKA = "trainer/erika",
    LEADER_JANINE = "trainer/janine",
    LEADER_SABRINA = "trainer/sabrina",
    LEADER_BLAINE = "trainer/blaine",
    LEADER_BLUE = "trainer/blue",
    ELITE_FOUR_WILL = "trainer/will",
    ELITE_FOUR_KOGA = "trainer/koga",
    ELITE_FOUR_BRUNO = "trainer/bruno",
    ELITE_FOUR_KAREN = "trainer/karen",
    CHAMPION = "trainer/lance",
    RIVAL = "trainer/rival-or-passerby",
    PASSERBY = "trainer/rival-or-passerby",
    EXECUTIVE_ARCHER = "trainer/archer",
    EXECUTIVE_ARIANA = "trainer/ariana",
    EXECUTIVE_PROTON = "trainer/proton",
    EXECUTIVE_PETREL = "trainer/petrel",
    ROCKET_BOSS = "trainer/rocket-boss",
    TEAM_ROCKET = "trainer/team-rocket",
    TEAM_ROCKET_F = "trainer/team-rocket",
    KIMONO_GIRL = "trainer/kimono-girl",
    PKMN_TRAINER_RED = "trainer/red",
  },
  wildSpecies = {
    RAIKOU = "wild/raikou",
    ENTEI = "wild/entei",
    SUICUNE = "wild/suicune",
    HO_OH = "wild/ho-oh",
    LUGIA = "wild/lugia",
    GROUDON = "wild/hoenn-legendary-trio",
    KYOGRE = "wild/hoenn-legendary-trio",
    RAYQUAZA = "wild/hoenn-legendary-trio",
    MEWTWO = "wild/kanto-legendary-trio",
    LATIOS = "wild/kanto-legendary-trio",
    LATIAS = "wild/kanto-legendary-trio",
  },
  callInputs = {
    trainerBit = 0x01,
    doublesBit = 0x02,
    specialBattleBit = 0x80,
    alternateTrainerTransitionBit = 0x04,
    wildSecondArgument = 0x6d,
    genericFrontierTrainerCategory = 39,
    fallbackCategories = { 22, 23, 24, 41, 42 },
    fallback = { terrain = { water = 2, cave = 4 }, lateOrNight = 1, trainer = 6 },
  },
  selectionRules = {
    trainer = {
      input = "trainerClass",
      specialBattleBit = 0x80,
      specialBattle = { preserveCategory = 39, doublesCategory = 37, defaultCategory = 35 },
      preserveCategories = { 29, 30, 31, 32, 33, 34, 43, 44 },
      doublesCategory = 37,
      alternateTransitionBit = 0x04,
      alternateCategory = 36,
      otherwise = "trainerCategory",
    },
    wild = {
      input = "firstLivingPokemonSpecies",
      fallbackWhenSecondArgumentEquals = 0x6d,
      fallbackCategory = 42,
      doublesCategoryWhenCategoryAtLeast = { threshold = 42, category = 38 },
      otherwise = "wildSpeciesCategory",
    },
  },
  trainerCategoryByKey = {
    ["trainer/falkner"] = 0,
    ["trainer/bugsy"] = 1,
    ["trainer/whitney"] = 2,
    ["trainer/morty"] = 3,
    ["trainer/jasmine"] = 4,
    ["trainer/chuck"] = 5,
    ["trainer/pryce"] = 6,
    ["trainer/clair"] = 7,
    ["trainer/brock"] = 8,
    ["trainer/misty"] = 9,
    ["trainer/lt-surge"] = 10,
    ["trainer/erika"] = 11,
    ["trainer/janine"] = 12,
    ["trainer/sabrina"] = 13,
    ["trainer/blaine"] = 14,
    ["trainer/blue"] = 15,
    ["trainer/will"] = 16,
    ["trainer/koga"] = 17,
    ["trainer/bruno"] = 18,
    ["trainer/karen"] = 19,
    ["trainer/lance"] = 20,
    ["trainer/rival-or-passerby"] = 21,
    ["trainer/team-rocket"] = 29,
    ["trainer/petrel"] = 30,
    ["trainer/proton"] = 31,
    ["trainer/archer"] = 32,
    ["trainer/ariana"] = 33,
    ["trainer/rocket-boss"] = 34,
    ["trainer/kimono-girl"] = 43,
    ["trainer/red"] = 44,
  },
  wildCategoryByKey = {
    ["wild/raikou"] = 22,
    ["wild/entei"] = 23,
    ["wild/suicune"] = 24,
    ["wild/ho-oh"] = 25,
    ["wild/lugia"] = 26,
    ["wild/hoenn-legendary-trio"] = 27,
    ["wild/kanto-legendary-trio"] = 28,
  },
  categoryRoutes = {
    [0] = "trainer/falkner",
    [1] = "trainer/bugsy",
    [2] = "trainer/whitney",
    [3] = "trainer/morty",
    [4] = "trainer/jasmine",
    [5] = "trainer/chuck",
    [6] = "trainer/pryce",
    [7] = "trainer/clair",
    [8] = "trainer/brock",
    [9] = "trainer/misty",
    [10] = "trainer/lt-surge",
    [11] = "trainer/erika",
    [12] = "trainer/janine",
    [13] = "trainer/sabrina",
    [14] = "trainer/blaine",
    [15] = "trainer/blue",
    [16] = "trainer/will",
    [17] = "trainer/koga",
    [18] = "trainer/bruno",
    [19] = "trainer/karen",
    [20] = "trainer/lance",
    [21] = "trainer/rival-or-passerby",
    [22] = { fallback = true },
    [23] = { fallback = true },
    [24] = { fallback = true },
    [25] = "wild/ho-oh",
    [26] = "wild/lugia",
    [27] = "wild/special-legendary",
    [28] = "wild/special-legendary",
    [29] = "trainer/team-rocket",
    [30] = "trainer/petrel",
    [31] = "trainer/proton",
    [32] = "trainer/archer",
    [33] = "trainer/ariana",
    [34] = "trainer/rocket-boss",
    [35] = "trainer/generic",
    [36] = "trainer/generic",
    [37] = "wild/generic",
    [38] = "wild/generic",
    [39] = "trainer/generic",
    [40] = "wild/generic",
    [41] = { fallback = true },
    [42] = { fallback = true },
    [43] = "trainer/kimono-girl",
    [44] = "trainer/red",
  },
}

-- Transition selector roles retain the caller context and payload branches
-- proven by the pinned callback table and overlay consumers. These are build
-- inputs; runtime descriptors use semantic transition keys.
BattlePresentationSources.TRANSITION_SELECTOR_ROUTES = {}
local function addTransitionRoute(selector, route)
  route.family = BattlePresentationSources.TRANSITION_SELECTOR_FAMILIES[selector]
  BattlePresentationSources.TRANSITION_SELECTOR_ROUTES[selector] = route
end

local fallbackRoles = {
  [0] = "plain-wild-fallback",
  [1] = "plain-wild-fallback",
  [2] = "water-wild-fallback",
  [3] = "water-wild-fallback",
  [4] = "cave-wild-fallback",
  [5] = "cave-wild-fallback",
  [6] = "plain-trainer-fallback",
  [7] = "plain-trainer-fallback",
  [8] = "water-trainer-fallback",
  [9] = "water-trainer-fallback",
  [10] = "cave-trainer-fallback",
  [11] = "cave-trainer-fallback",
}
local fallbackContexts = {
  [0] = { terrain = "plain", timeOfDay = "day", isTrainer = false },
  [1] = { terrain = "plain", timeOfDay = "late", isTrainer = false },
  [2] = { terrain = "water", timeOfDay = "day", isTrainer = false },
  [3] = { terrain = "water", timeOfDay = "late", isTrainer = false },
  [4] = { terrain = "cave", timeOfDay = "day", isTrainer = false },
  [5] = { terrain = "cave", timeOfDay = "late", isTrainer = false },
  [6] = { terrain = "plain", timeOfDay = "day", isTrainer = true },
  [7] = { terrain = "plain", timeOfDay = "late", isTrainer = true },
  [8] = { terrain = "water", timeOfDay = "day", isTrainer = true },
  [9] = { terrain = "water", timeOfDay = "late", isTrainer = true },
  [10] = { terrain = "cave", timeOfDay = "day", isTrainer = true },
  [11] = { terrain = "cave", timeOfDay = "late", isTrainer = true },
}

-- EncounterEffectCellGrid order data from
-- pokeheartgold/asm/encounter_effect_wild_data.s.
BattlePresentationSources.WILD_CELL_GRID_ORDERS = {
  rows = {
    7,
    6,
    5,
    4,
    3,
    2,
    1,
    0,
    8,
    9,
    10,
    11,
    12,
    13,
    14,
    15,
    23,
    22,
    21,
    20,
    19,
    18,
    17,
    16,
  },
  rowsReverse = {
    0,
    1,
    2,
    3,
    4,
    5,
    6,
    7,
    15,
    14,
    13,
    12,
    11,
    10,
    9,
    8,
    16,
    17,
    18,
    19,
    20,
    21,
    22,
    23,
  },
  diagonalsA = {
    0,
    2,
    9,
    16,
    4,
    11,
    18,
    25,
    32,
    6,
    13,
    20,
    27,
    34,
    41,
    15,
    22,
    29,
    36,
    43,
    31,
    38,
    45,
    47,
  },
  diagonalsB = {
    1,
    8,
    3,
    10,
    17,
    24,
    5,
    12,
    19,
    26,
    33,
    40,
    7,
    14,
    21,
    28,
    35,
    42,
    23,
    30,
    37,
    44,
    39,
    46,
  },
}

for selector = 0, 11 do
  local context = fallbackContexts[selector]
  local route = {
    key = string.format(
      "fallback/%s/%s/%s",
      context.terrain,
      context.timeOfDay,
      context.isTrainer and "trainer" or "wild"
    ),
    role = fallbackRoles[selector],
    context = context,
  }
  if selector <= 5 then
    route.sceneAssets = {
      palette = 0xa0,
      characters = { 0xa1, 0xa4 },
      maps = { 0xa2, 0xa5 },
      transitionBackground = { palette = 0xa6, character = 0xa7, map = 0xa8 },
    }
    if selector <= 5 then
      route.wildCellOrders = "wild-cell-orders"
    end
  elseif selector == 7 or selector == 9 then
    route.sprite = { palette = 0, character = 7, cell = 9, animation = 8 }
  else
    route.sprite = { palette = 0, character = 4, cell = 6, animation = 5 }
  end
  addTransitionRoute(selector, route)
end

local standardTrainerRecordIds = {
  0x3f,
  0x43,
  0x47,
  0x4b,
  0x4f,
  0x53,
  0x57,
  0x5b,
  0x5f,
  0x63,
  0x67,
  0x6b,
  0x6f,
  0x73,
  0x77,
  0x7b,
}
local gymLeaderBackgrounds = {
  { 21, 20, 22 },
  { 24, 23, 25 },
  { 27, 26, 28 },
  { 30, 29, 31 },
  { 33, 32, 34 },
  { 36, 35, 37 },
  { 39, 38, 40 },
  { 42, 41, 43 },
  { 21, 20, 22 },
  { 24, 23, 25 },
  { 27, 26, 28 },
  { 30, 29, 31 },
  { 33, 32, 34 },
  { 36, 35, 37 },
  { 39, 38, 40 },
  { 42, 41, 43 },
  { 45, 44, 46 },
}
-- GymLeaderIntroParams.trainerId: the trainer whose name the band prints.
local gymLeaderTrainerIds = { 20, 21, 30, 31, 33, 34, 32, 35, 253, 254, 255, 256, 257, 258, 259, 261 }
for selector = 12, 27 do
  local member = standardTrainerRecordIds[selector - 11]
  local trainerKeys = {
    "falkner",
    "bugsy",
    "whitney",
    "morty",
    "jasmine",
    "chuck",
    "pryce",
    "clair",
    "brock",
    "misty",
    "lt-surge",
    "erika",
    "janine",
    "sabrina",
    "blaine",
    "blue",
  }
  addTransitionRoute(selector, {
    key = "trainer/" .. trainerKeys[selector - 11],
    role = "trainer-transition",
    messageRoute = "transition/trainer-name",
    record = { palette = member, character = member + 1, cell = member + 2, animation = member + 3 },
    fixedSprite = { palette = 0x3b, character = 0x3c, cell = 0x3d, animation = 0x3e },
    background = {
      palette = gymLeaderBackgrounds[selector - 11][1],
      character = gymLeaderBackgrounds[selector - 11][2],
      map = gymLeaderBackgrounds[selector - 11][3],
    },
    task = { kind = "overlay115-gym-rival-intro", parameters = { endXFx32 = 876544 } },
    trainerId = gymLeaderTrainerIds[selector - 11],
    nameWindow = { palette = 0x10 },
  })
end
addTransitionRoute(28, {
  key = "trainer/rival-or-passerby",
  role = "rival-transition",
  record = { palette = 0x7f, character = 0x80, cell = 0x81, animation = 0x82 },
  fixedSprite = { palette = 0x3b, character = 0x3c, cell = 0x3d, animation = 0x3e },
  background = { palette = 0x2d, character = 0x2c, map = 0x2e },
  task = { kind = "overlay115-gym-rival-intro", parameters = { endXFx32 = 876544 } },
  nameWindow = { palette = 0x10 },
  messageRoute = "transition/rival-name",
  message = { archive = "NARC_msgdata_msg", member = 189, stringId = 0, name = "rival" },
})

local eliteTrainerRoutes = {
  { key = "will", trainerId = 0xf5, opponent = 131, nameplatePalette = 0x2f, shakeTicks = 32 },
  { key = "koga", trainerId = 0xf7, opponent = 135, nameplatePalette = 0x33, shakeTicks = 32 },
  { key = "bruno", trainerId = 0x1a2, opponent = 139, nameplatePalette = 0x34, shakeTicks = 32 },
  { key = "karen", trainerId = 0xf6, opponent = 143, nameplatePalette = 0x35, shakeTicks = 32 },
  { key = "lance", trainerId = 0xf4, opponent = 147, nameplatePalette = 0x36, shakeTicks = 9 },
}
for selector = 29, 33 do
  local source = eliteTrainerRoutes[selector - 28]
  addTransitionRoute(selector, {
    key = "trainer/" .. source.key,
    role = "trainer-intro",
    trainer = { key = source.key },
    messageRoute = "transition/trainer-name",
    context = { playerGender = true },
    spriteVariants = {
      male = { palette = 0xcf, character = 0xd0, cell = 0xd1, animation = 0xd2 },
      female = { palette = 0xd3, character = 0xd4, cell = 0xd5, animation = 0xd6 },
    },
    opponent = {
      palette = source.opponent,
      character = source.opponent + 1,
      cell = source.opponent + 2,
      animation = source.opponent + 3,
    },
    nameplate = {
      palette = source.nameplatePalette,
      character = 0x30,
      cell = 0x31,
      animation = 0x32,
    },
    fixedSprite = { palette = 0x3b, character = 0x3c, cell = 0x3d, animation = 0x3e },
    particles = { intro = 0x97, followup = 0x98 },
    particleMembers = { 0x97, 0x98 },
    task = { kind = "overlay115-elite-intro", parameters = { shakeTicks = source.shakeTicks } },
    trainerId = source.trainerId,
    nameWindow = { palette = 0x10 },
    message = { archive = "NARC_msgdata_msg", member = 189, name = "trainer" },
  })
end

addTransitionRoute(34, {
  key = "wild/special-legendary",
  role = "camera-and-fade-transition",
  task = {
    kind = "field-camera-pose-sequence",
    parameters = {
      poses = {
        { distanceFx32 = 2731713, angleXRaw = 54786, angleYRaw = 0, perspectiveRaw = 1473, waitTicks = 4 },
        { distanceFx32 = 2731713, angleXRaw = 52994, angleYRaw = 65280, perspectiveRaw = 1537, waitTicks = 4 },
        { distanceFx32 = 2731713, angleXRaw = 58882, angleYRaw = 4096, perspectiveRaw = 1681, waitTicks = 4 },
        { distanceFx32 = 2731713, angleXRaw = 54786, angleYRaw = 2560, perspectiveRaw = 1809, waitTicks = 3 },
        { distanceFx32 = 2731713, angleXRaw = 57602, angleYRaw = 61440, perspectiveRaw = 1920, waitTicks = 3 },
        { distanceFx32 = 2731713, angleXRaw = 50690, angleYRaw = 0, perspectiveRaw = 1873, waitTicks = 3 },
        { distanceFx32 = 2731713, angleXRaw = 57346, angleYRaw = 61440, perspectiveRaw = 2048, waitTicks = 3 },
        { distanceFx32 = 2731713, angleXRaw = 54786, angleYRaw = 0, perspectiveRaw = 2050, waitTicks = 3 },
        { distanceFx32 = 2731713, angleXRaw = 53250, angleYRaw = 4096, perspectiveRaw = 2048, waitTicks = 3 },
        { distanceFx32 = 2731713, angleXRaw = 55554, angleYRaw = 62720, perspectiveRaw = 1873, waitTicks = 3 },
        { distanceFx32 = 2731713, angleXRaw = 53250, angleYRaw = 2560, perspectiveRaw = 1217, waitTicks = 2 },
        { distanceFx32 = 2731713, angleXRaw = 57346, angleYRaw = 61440, perspectiveRaw = 961, waitTicks = 2 },
        { distanceFx32 = 2731713, angleXRaw = 53250, angleYRaw = 61440, perspectiveRaw = 1616, waitTicks = 1 },
        { distanceFx32 = 2731713, angleXRaw = 57346, angleYRaw = 40960, perspectiveRaw = 577, waitTicks = 1 },
        { distanceFx32 = 2731713, angleXRaw = 57762, angleYRaw = 1280, perspectiveRaw = 1280, waitTicks = 1 },
        { distanceFx32 = 2731713, angleXRaw = 54786, angleYRaw = 0, perspectiveRaw = 577, waitTicks = 1 },
      },
      fadeTicks = 10,
      graphicsMode = { mode = 3, bank = 15 },
    },
  },
})
local cameraDistanceTasks = {
  [35] = { key = "wild/ho-oh", distanceDeltaFx32 = -2703360, fadeTicks = 60 },
  [36] = { key = "wild/lugia", distanceDeltaFx32 = -2252800, fadeTicks = 13 },
}
for selector, source in pairs(cameraDistanceTasks) do
  addTransitionRoute(selector, {
    key = source.key,
    role = "camera-and-fade-transition",
    task = {
      kind = "field-camera-perspective-distance-fade",
      parameters = {
        perspectiveDeltaRaw = 0x100,
        perspectiveTicks = 40,
        waitTicks = 5,
        distanceDeltaFx32 = source.distanceDeltaFx32,
        distanceVelocityFx32 = 2048,
        distanceTicks = 8,
        fadeTicks = source.fadeTicks,
        graphicsMode = { mode = 5, bank = 13 },
      },
    },
  })
end
addTransitionRoute(37, {
  key = "trainer/generic",
  role = "generic-trainer-transition",
  sprite = { palette = 0, character = 7, cell = 9, animation = 8 },
})
addTransitionRoute(38, {
  key = "wild/generic",
  role = "generic-wild-transition",
  sprite = { palette = 0, character = 4, cell = 6, animation = 5 },
})
addTransitionRoute(39, {
  key = "trainer/team-rocket",
  role = "trainer-transition",
  sprite = { palette = 3, character = 0x9c, cell = 0x9e, animation = 0x9d },
})
local rocketTrainerRecordIds = { 0xde, 0xe2, 0xe6, 0xea, 0xee }
for selector = 40, 44 do
  local member = rocketTrainerRecordIds[selector - 39]
  local rocketTrainerKeys = { "petrel", "proton", "archer", "ariana", "rocket-boss" }
  addTransitionRoute(selector, {
    key = "trainer/" .. rocketTrainerKeys[selector - 39],
    role = "trainer-transition",
    messageRoute = "transition/trainer-name",
    record = { palette = member, character = member + 1, cell = member + 2, animation = member + 3 },
    background = { palette = 0xd7, character = 0xd8, maps = { 0xd9, 0xda, 0xdd } },
    nameWindow = { palette = 0x10 },
    message = { archive = "NARC_msgdata_msg", member = 189, stringId = 0, name = "trainer" },
  })
end
addTransitionRoute(45, {
  key = "trainer/kimono-girl",
  role = "background-transition",
  background = { palette = 0xa6, character = 0xa7, map = 0xa8 },
})
addTransitionRoute(46, {
  key = "trainer/red",
  role = "red-trainer-transition",
  trainer = { key = "red", transitionRecord = 46 },
  sprite = { palette = 1, character = 10, cell = 12, animation = 11 },
  background = { palette = 0xa6, character = 0xa7, map = 0xa8 },
})
BattlePresentationSources.TRANSITION_RESOURCE_SETS = {
  {
    key = "transition/sprite-set/a",
    resources = {
      { key = "palette", kind = "palette", member = 0 },
      { key = "characters", kind = "texture", member = 7 },
      { key = "cells", kind = "cell", member = 9 },
      { key = "animation", kind = "animation", member = 8 },
    },
  },
  {
    key = "transition/sprite-set/b",
    resources = {
      { key = "palette", kind = "palette", member = 0 },
      { key = "characters", kind = "texture", member = 4 },
      { key = "cells", kind = "cell", member = 6 },
      { key = "animation", kind = "animation", member = 5 },
    },
  },
  {
    key = "transition/sprite-set/c",
    resources = {
      { key = "palette", kind = "palette", member = 3 },
      { key = "characters", kind = "texture", member = 156 },
      { key = "cells", kind = "cell", member = 158 },
      { key = "animation", kind = "animation", member = 157 },
    },
  },
}

-- Decoder-supported transition payloads established by native loader calls.
-- Member IDs and selector numbers are build provenance; runtime resource keys
-- are content-addressed after decoding.
BattlePresentationSources.TRANSITION_TYPED_RESOURCES = {}
-- Overlay 115's Elite Four callbacks load these whole members as intro and
-- follow-up particle programs.
BattlePresentationSources.TRANSITION_PARTICLE_MEMBERS = { 0x97, 0x98 }
-- Overlay 120's selector 46 callback resolves to Red's fixed resource tuple.
BattlePresentationSources.TRANSITION_INTERNAL_RESOURCES = {
  sprite = { palette = 1, character = 10, cell = 12, animation = 11 },
}
local function addTransitionResource(memberId, kind, selectors)
  BattlePresentationSources.TRANSITION_TYPED_RESOURCES[#BattlePresentationSources.TRANSITION_TYPED_RESOURCES + 1] = {
    memberId = memberId,
    kind = kind,
    selectors = selectors,
  }
end
local function addTransitionQuartet(palette, character, cell, animation, selectors)
  addTransitionResource(palette, "palette", selectors)
  addTransitionResource(character, "texture", selectors)
  addTransitionResource(cell, "cell", selectors)
  addTransitionResource(animation, "animation", selectors)
end

-- EncounterEffect_LoadSpriteResources(narc, ..., plttMember, plttCount, char,
-- cell, anim, ...): the count of one palette is not a member identity.
addTransitionQuartet(0, 7, 9, 8, { 9, 37 })
addTransitionQuartet(0, 4, 6, 5, { 38, 6, 8, 10, 11 })
addTransitionQuartet(3, 156, 158, 157, { 39 })
addTransitionResource(0, "palette", { 6, 7, 8, 10, 11 })
addTransitionResource(7, "texture", { 7 })
addTransitionResource(9, "cell", { 7 })
addTransitionResource(8, "animation", { 7 })
addTransitionResource(4, "texture", { 6, 8, 10, 11 })
addTransitionResource(6, "cell", { 6, 8, 10, 11 })
addTransitionResource(5, "animation", { 6, 8, 10, 11 })

addTransitionResource(
  0x10,
  "palette",
  { 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33 }
)
addTransitionQuartet(
  0x3b,
  0x3c,
  0x3d,
  0x3e,
  { 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33 }
)
for selector = 12, 28 do
  local first = 0x3f + (selector - 12) * 4
  addTransitionQuartet(first, first + 1, first + 2, first + 3, { selector })
end
for selector = 12, 28 do
  local background = gymLeaderBackgrounds[selector - 11]
  addTransitionResource(background[1], "palette", { selector })
  addTransitionResource(background[2], "texture", { selector })
  addTransitionResource(background[3], "map", { selector })
end
for selector = 29, 33 do
  addTransitionQuartet(0xcf, 0xd0, 0xd1, 0xd2, { selector })
  addTransitionQuartet(0xd3, 0xd4, 0xd5, 0xd6, { selector })
end
for selector = 29, 33 do
  local opponent = 131 + (selector - 29) * 4
  addTransitionQuartet(opponent, opponent + 1, opponent + 2, opponent + 3, { selector })
end
-- The second overlay-115 sprite loader takes a record-selected palette byte
-- followed by fixed character, cell, and animation members. Its helper's
-- parameter order establishes the resource kinds; the five callback records
-- supply palette members 0x2f and 0x33..0x36.
addTransitionResource(0x30, "texture", { 29, 30, 31, 32, 33 })
addTransitionResource(0x31, "cell", { 29, 30, 31, 32, 33 })
addTransitionResource(0x32, "animation", { 29, 30, 31, 32, 33 })
for selector, paletteMember in ipairs({ 0x2f, 0x33, 0x34, 0x35, 0x36 }) do
  addTransitionResource(paletteMember, "palette", { selector + 28 })
end

addTransitionResource(0xd7, "palette", { 40, 41, 42, 43, 44 })
addTransitionResource(0x9c, "texture", { 39 })
addTransitionResource(0x9e, "cell", { 39 })
addTransitionResource(0x9d, "animation", { 39 })
for selector = 40, 44 do
  local first = 0xde + (selector - 40) * 4
  addTransitionQuartet(first, first + 1, first + 2, first + 3, { selector })
end
addTransitionResource(0xd8, "texture", { 40, 41, 42, 43, 44 })
addTransitionResource(0xd9, "map", { 40, 41, 42, 43, 44 })
addTransitionResource(0xda, "map", { 40, 41, 42, 43, 44 })
addTransitionResource(0xdd, "map", { 40, 41, 42, 43, 44 })
addTransitionResource(0x10, "palette", { 40, 41, 42, 43, 44 })

-- The first overlay-120 callback group uses distinct sprite and BG paths.
for _, selector in ipairs({ 0, 1, 2, 3, 4, 5 }) do
  addTransitionResource(0xa0, "palette", { selector })
  addTransitionResource(0xa1, "texture", { selector })
  addTransitionResource(0xa2, "map", { selector })
  addTransitionResource(0xa4, "texture", { selector })
  addTransitionResource(0xa5, "map", { selector })
  addTransitionResource(0xa6, "palette", { selector })
  addTransitionResource(0xa7, "texture", { selector })
  addTransitionResource(0xa8, "map", { selector })
end
-- The Red callback's asynchronous helper uploads the same typed background
-- members used by the first overlay-120 family before its child tasks run.
addTransitionResource(0xa0, "palette", { 46 })
addTransitionResource(0xa1, "texture", { 46 })
addTransitionResource(0xa4, "texture", { 46 })
addTransitionResource(0xa2, "map", { 46 })
addTransitionResource(0xa5, "map", { 46 })
addTransitionResource(0xa6, "palette", { 45 })
addTransitionResource(0xa7, "texture", { 45 })
addTransitionResource(0xa8, "map", { 45 })
addTransitionQuartet(1, 10, 12, 11, { 46 })

-- The retail lower load keeps the first 0x6000 bytes of the shared
-- 1024-tile lower characters: 384 tiles of 64 bytes in 8bpp terms, read
-- here as the staged 4bpp run's leading 384 tiles.
BattlePresentationSources.LOWER_USED_TILES = 384

-- Height-member formulas follow the species switch in
-- GetMonPicHeightBySpeciesGenderForm (src/pokemon.c); the mon source catalog
-- owns the single implementation.
---@param speciesId integer source species identity
---@param speciesKey string semantic species key
---@param form integer normalized runtime form
---@param facing integer 0 for back or 2 for front
---@param gender string "male" or "female"
---@return string archiveSymbol
---@return integer memberId
function BattlePresentationSources.pictureHeightSource(speciesId, speciesKey, form, facing, gender)
  assert(MonSources.speciesKeys[speciesId] == speciesKey, "picture height names the same species key")
  local symbol, memberId = MonSources.pictureHeightIds(speciesId, gender, facing, form)
  if symbol == MonSources.PICTURE_HEIGHT_OTHER_NARC then
    return BattlePresentationSources.PICTURE_HEIGHT_OTHER_NARC, memberId
  end
  return BattlePresentationSources.PICTURE_HEIGHT_NARC, memberId
end

local backgroundIndex = {}
for index, background in ipairs(BattlePresentationSources.BACKGROUNDS) do
  backgroundIndex[background] = index - 1
end

local timeIndex = {}
for index, time in ipairs(BattlePresentationSources.TIMES) do
  timeIndex[time] = index - 1
end

---@param background string
---@return integer|nil zero-based source background identity
function BattlePresentationSources.backgroundId(background)
  return backgroundIndex[background]
end

---@param background string
---@return boolean true for the outdoor recipes whose palettes follow the time
function BattlePresentationSources.isOutdoor(background)
  local id = backgroundIndex[background]
  return id ~= nil and id < BattlePresentationSources.OUTDOOR_BACKGROUNDS
end

---@param background string
---@param time string
---@return integer|nil palette variant, or nil for an unknown axis
function BattlePresentationSources.paletteVariant(background, time)
  if backgroundIndex[background] == nil or timeIndex[time] == nil then
    return nil
  end
  if not BattlePresentationSources.isOutdoor(background) then
    return 0
  end
  return timeIndex[time]
end

---@param backgroundId integer zero-based source background identity
---@param variant integer palette variant
---@return integer base palette member
function BattlePresentationSources.basePaletteMember(backgroundId, variant)
  return 176 + 3 * backgroundId + variant
end

---@param backgroundId integer zero-based source background identity
---@return integer base character member
function BattlePresentationSources.baseCharMember(backgroundId)
  return backgroundId + 3
end

---@param backgroundId integer zero-based source background identity
---@return integer base lower palette member
function BattlePresentationSources.lowerBasePaletteMember(backgroundId)
  if backgroundId == 17 then
    return 288
  end
  return 247 + backgroundId
end

---@param backgroundId integer zero-based source background identity
---@return integer touch lower palette member
function BattlePresentationSources.lowerTouchPaletteMember(backgroundId)
  if backgroundId == 17 then
    return 289
  end
  return 271 + backgroundId
end

---@param background string
---@param terrain string
---@param time string
---@return string canonical semantic scene key
function BattlePresentationSources.sceneKey(background, terrain, time)
  return background .. "/" .. terrain .. "/" .. time
end

---@param key string
---@return { background: string, terrain: string, time: string }|nil
function BattlePresentationSources.parseSceneKey(key)
  if type(key) ~= "string" then
    return nil
  end
  local background, terrain, time = key:match("^([^/]+)/([^/]+)/([^/]+)$")
  if background == nil or terrain == nil or time == nil then
    return nil
  end
  if backgroundIndex[background] == nil then
    return nil
  end
  if BattlePresentationSources.TERRAIN[terrain] == nil then
    return nil
  end
  if timeIndex[time] == nil then
    return nil
  end
  return { background = background, terrain = terrain, time = time }
end

---@param key string
---@return boolean
function BattlePresentationSources.validateSceneKey(key)
  return BattlePresentationSources.parseSceneKey(key) ~= nil
end

-- Every ordinary role/variant resolves to a complete recipe: the background
-- and terrain axes are fully inventoried, every role member is a
-- non-negative integer, and the palette formulas stay inside the evidenced
-- member ranges.
---@return boolean
function BattlePresentationSources.validate()
  if #BattlePresentationSources.BACKGROUNDS ~= 18 then
    return false
  end
  local ordinals = {}
  local terrainCount = 0
  for _, record in pairs(BattlePresentationSources.TERRAIN) do
    terrainCount = terrainCount + 1
    if type(record.ordinal) ~= "number" or ordinals[record.ordinal] then
      return false
    end
    ordinals[record.ordinal] = true
    for _, field in ipairs({ "type0", "type1", "day", "evening", "night" }) do
      if type(record[field]) ~= "number" or record[field] < 0 then
        return false
      end
    end
  end
  if terrainCount ~= 24 then
    return false
  end
  if #BattlePresentationSources.SLOT_GEOMETRY ~= 6 then
    return false
  end
  local sideTypes = {}
  for _, row in ipairs(BattlePresentationSources.SLOT_GEOMETRY) do
    if type(row.sideType) ~= "number" or row.sideType ~= math.floor(row.sideType) or sideTypes[row.sideType] then
      return false
    end
    sideTypes[row.sideType] = true
    for _, field in ipairs({
      "settledX",
      "settledY",
      "entryX",
      "entryY",
      "depth",
      "hudX",
      "hudY",
      "hudPriority",
      "hudBgPriority",
    }) do
      if type(row[field]) ~= "number" or row[field] ~= math.floor(row[field]) then
        return false
      end
    end
    if row.hudPriority < 0 or row.hudPriority > 31 or row.hudBgPriority < 0 or row.hudBgPriority > 3 then
      return false
    end
  end
  for _, sideType in ipairs({ 0, 1, 2, 3, 4, 5 }) do
    if not sideTypes[sideType] then
      return false
    end
  end
  local patchSpans = BattlePresentationSources.HUD_PATCH_SPANS
  if type(patchSpans) ~= "table" or type(patchSpans.hp) ~= "table" or #patchSpans.hp ~= 6 then
    return false
  end
  local patchSideTypes = {}
  for _, record in ipairs(patchSpans.hp) do
    if
      type(record.sideType) ~= "number"
      or record.sideType ~= math.floor(record.sideType)
      or patchSideTypes[record.sideType]
      or not sideTypes[record.sideType]
      or type(record.spans) ~= "table"
      or #record.spans ~= 2
    then
      return false
    end
    patchSideTypes[record.sideType] = true
    local count = 0
    for _, span in ipairs(record.spans) do
      if
        type(span.tile) ~= "number"
        or span.tile ~= math.floor(span.tile)
        or span.tile < 0
        or span.tile > 1023
        or type(span.count) ~= "number"
        or span.count ~= math.floor(span.count)
        or span.count < 0
        or span.count > 12
        or span.tile + span.count > 1024
      then
        return false
      end
      count = count + span.count
    end
    if count ~= 6 then
      return false
    end
  end
  for _, sideType in ipairs({ 0, 1, 2, 3, 4, 5 }) do
    if not patchSideTypes[sideType] then
      return false
    end
  end
  if type(patchSpans.experience) ~= "table" or #patchSpans.experience ~= 2 then
    return false
  end
  local experienceCount = 0
  for _, span in ipairs(patchSpans.experience) do
    if
      type(span.tile) ~= "number"
      or span.tile ~= math.floor(span.tile)
      or span.tile < 0
      or span.tile > 1023
      or type(span.count) ~= "number"
      or span.count ~= math.floor(span.count)
      or span.count < 0
      or span.count > 12
      or span.tile + span.count > 1024
    then
      return false
    end
    experienceCount = experienceCount + span.count
  end
  if experienceCount ~= 12 then
    return false
  end
  for category, expectedCounts in pairs({
    currentHp = { 3 },
    maximumHp = { 3 },
    status = { 3 },
    gender = { 2, 2 },
    level = { 3, 3 },
    caught = { 1 },
  }) do
    local records = patchSpans[category]
    if type(records) ~= "table" or #records ~= 6 then
      return false
    end
    local covered = {}
    for _, record in ipairs(records) do
      if
        type(record.sideType) ~= "number"
        or record.sideType ~= math.floor(record.sideType)
        or record.sideType < 0
        or record.sideType > 5
        or covered[record.sideType]
        or not sideTypes[record.sideType]
      then
        return false
      end
      covered[record.sideType] = true
      local spans = record.spans or { record }
      if type(spans) ~= "table" or #spans ~= #expectedCounts then
        return false
      end
      for index, span in ipairs(spans) do
        if
          type(span.tile) ~= "number"
          or span.tile ~= math.floor(span.tile)
          or span.tile < 0
          or span.tile > 1023
          or type(span.count) ~= "number"
          or span.count ~= math.floor(span.count)
          or span.count < 1
          or span.count > 12
          or span.tile + span.count > 1024
          or span.count ~= expectedCounts[index]
        then
          return false
        end
      end
    end
    for _, sideType in ipairs({ 0, 1, 2, 3, 4, 5 }) do
      if not covered[sideType] then
        return false
      end
    end
  end
  if type(patchSpans.playerDoubleMode) ~= "table" or #patchSpans.playerDoubleMode ~= 2 then
    return false
  end
  local doubleModeSides = {}
  for _, record in ipairs(patchSpans.playerDoubleMode) do
    if
      (record.sideType ~= 2 and record.sideType ~= 4)
      or doubleModeSides[record.sideType]
      or type(record.gauge) ~= "table"
      or #record.gauge ~= 4
      or type(record.numbers) ~= "table"
      or #record.numbers ~= 3
    then
      return false
    end
    doubleModeSides[record.sideType] = true
    for _, mode in ipairs({ record.gauge, record.numbers }) do
      local destinations = {}
      for _, patch in ipairs(mode) do
        if
          type(patch.tile) ~= "number"
          or patch.tile ~= math.floor(patch.tile)
          or patch.tile < 0
          or patch.tile > 1023
          or destinations[patch.tile]
          or type(patch.sourceTile) ~= "number"
          or patch.sourceTile ~= math.floor(patch.sourceTile)
          or patch.sourceTile < 0
          or patch.sourceTile >= BattlePresentationSources.HUD_COMPONENTS.tileCount
        then
          return false
        end
        destinations[patch.tile] = true
      end
    end
  end
  if not doubleModeSides[2] or not doubleModeSides[4] then
    return false
  end
  local hudComponents = BattlePresentationSources.HUD_COMPONENTS
  if
    type(hudComponents) ~= "table"
    or hudComponents.depth ~= 3
    or hudComponents.tileCount ~= 78
    or type(hudComponents.hex) ~= "string"
    or #hudComponents.hex ~= hudComponents.tileCount * 64
    or hudComponents.hex:find("[^0-9a-f]") ~= nil
  then
    return false
  end
  for ordinal = 0, 23 do
    if not ordinals[ordinal] then
      return false
    end
  end
  local roles = BattlePresentationSources.ROLES
  local function member(value)
    return type(value) == "number" and value >= 0
  end
  for _, field in ipairs({
    "lowerChars",
    "lowerPalette",
    "hudPalette",
    "lowerObjPalette",
    "backdropScreen",
    "terrainCells0",
    "terrainAnim0",
    "terrainCells1",
    "terrainAnim1",
  }) do
    if not member(roles[field]) then
      return false
    end
  end
  for _, field in ipairs({ "commandScreens", "fightScreens", "targetScreens", "twoOptionScreens" }) do
    if type(roles[field]) ~= "table" or #roles[field] == 0 then
      return false
    end
    for _, id in ipairs(roles[field]) do
      if not member(id) then
        return false
      end
    end
  end
  for _, field in ipairs({
    "playerHud",
    "enemyHud",
    "playerHudDoubleLeft",
    "playerHudDoubleRight",
    "enemyHudDoubleLeft",
    "enemyHudDoubleRight",
    "arrow",
    "cursor",
  }) do
    local role = roles[field]
    if type(role) ~= "table" or not member(role.nanr) or not member(role.ncer) or not member(role.ncgr) then
      return false
    end
  end
  if type(roles.gauges) ~= "table" or #roles.gauges ~= 2 then
    return false
  end
  for _, family in ipairs(roles.gauges) do
    if not member(family.ncer) or not member(family.ncgr) or not member(family.nanr) then
      return false
    end
  end
  return true
end

local function sourceMessageResources(bankRoles)
  local resources = {}
  for _, bankRole in ipairs(bankRoles) do
    resources[#resources + 1] = {
      archive = "NARC_msgdata_msg",
      memberId = BattlePresentationSources.MESSAGE_BANKS[bankRole],
      format = "HGSS_MSG_BANK",
      bankRole = bankRole,
      key = BattlePresentationSources.MESSAGE_BANK_RESOURCE_KEYS[bankRole],
    }
  end
  return resources
end

local frontierMailBankRoles = {
  "mailTextA",
  "mailTextB",
  "mailTextC",
  "mailTextD",
  "mailTextE",
  "easyChatSpecies",
  "easyChatMoves",
  "easyChatTypes",
  "easyChatAbilities",
  "easyChatTrainers",
  "easyChatPeople",
  "easyChatGreetings",
  "easyChatLifestyle",
  "easyChatFeelings",
  "easyChatToughWords",
  "easyChatUnion",
}
BattlePresentationSources.FRONTIER_TRAINER_MAIL.sourceResources = sourceMessageResources(frontierMailBankRoles)
BattlePresentationSources.MESSAGE_SOURCE_ROUTES.frontierTrainerMail.sourceResources =
  BattlePresentationSources.FRONTIER_TRAINER_MAIL.sourceResources

---@return { key: string, kind: "menu-route"|"message-route"|"transition-route", sourceRouteKey: string, selection: { route: string }}[] source-derived non-animation roots
function BattlePresentationSources.listSemanticRoots()
  local roots = {}
  local rootsByKey = {}
  local function addRoot(key, kind, sourceRouteKey)
    local prior = rootsByKey[key]
    if prior ~= nil then
      assert(prior.kind == kind, "semantic root kind agrees across source aliases")
      return
    end
    local root = {
      key = key,
      kind = kind,
      sourceRouteKey = sourceRouteKey,
      selection = { route = sourceRouteKey },
    }
    rootsByKey[key] = root
    roots[#roots + 1] = root
  end

  for routeKey in pairs(BattlePresentationSources.MENU_ROUTES) do
    addRoot(routeKey, "menu-route", routeKey)
  end
  for routeKey, route in pairs(BattlePresentationSources.MESSAGE_SOURCE_ROUTES) do
    addRoot(route.key, "message-route", routeKey)
  end
  for routeKey in pairs(BattlePresentationSources.MENU_MESSAGE_ROUTES) do
    addRoot(routeKey, "message-route", routeKey)
  end
  for routeKey, route in pairs(BattlePresentationSources.TRANSITION_SELECTOR_ROUTES) do
    addRoot("transition/" .. route.key, "transition-route", route.key)
  end
  for routeKey, route in pairs(BattlePresentationSources.TRANSITION_MESSAGE_SOURCE_ROUTES) do
    addRoot(route.key, "message-route", routeKey)
  end

  table.sort(roots, function(left, right)
    return left.key < right.key
  end)
  return roots
end

-- Menu text sets: the message entries, routes, and fonts each menu text
-- set draws, with the mode-rule labels folded into the main and
-- pal-park sets. Builds fresh tables per call.
function BattlePresentationSources.MENU_TEXT_SETS()
  local textSets = {
    none = { entries = {}, routes = {}, fonts = {} },
    main = { entries = { "label/cancel", "label/run" }, routes = {}, fonts = { "menu" } },
    ["pal-park"] = { entries = {}, routes = {}, fonts = { "menu" } },
    fight = {
      entries = { "label/pp", "label/pp-max", "label/move-cancel" },
      routes = { "menu/give-up-move" },
      fonts = { "menu" },
    },
    target = {
      entries = {
        "label/target-cancel",
        "label/target-gender-male",
        "label/target-gender-female",
        "label/target-gender-unknown",
      },
      routes = {},
      fonts = { "menu" },
    },
    ["yes-no"] = { entries = { "label/yes", "label/no" }, routes = {}, fonts = { "menu" } },
    ["keep-forget"] = { entries = { "label/keep-move", "label/forget-move" }, routes = {}, fonts = { "menu" } },
    ["give-up"] = { entries = {}, routes = { "menu/give-up-move" }, fonts = { "menu" } },
    ["switch-or-flee"] = {
      entries = { "label/switch", "label/use-next-mon", "label/flee" },
      routes = {},
      fonts = { "menu" },
    },
    ["switch-or-keep"] = {
      entries = { "label/switch", "label/keep-battling-switch" },
      routes = {},
      fonts = { "menu" },
    },
    ["vs-recorder"] = {
      entries = { "label/recorder-stop" },
      routes = { "menu/vs-recorder-feedback" },
      fonts = { "menu", "recorderFeedback" },
    },
  }
  for _, rule in pairs(BattlePresentationSources.MENU_MODE_RULES) do
    for _, key in pairs(rule.labels) do
      textSets.main.entries[#textSets.main.entries + 1] = key
    end
  end
  for _, key in pairs(BattlePresentationSources.MENU_MODE_RULES["pal-park"].labels) do
    textSets["pal-park"].entries[#textSets["pal-park"].entries + 1] = key
  end
  return textSets
end

return BattlePresentationSources
