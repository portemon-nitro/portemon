-- Producer-side Unown Report selectors. Source authority: the
-- overlay-113 report task (src/application/unown_report.c) loads
-- its graphics from NARC_a_2_3_9 (a/2/3/9): the sprite palette,
-- character, cell, and animation members 0..3 for the book and
-- arrow sprites; SUB palette 4, character 6, base screen 8 and
-- overlay screens 10/12/14; MAIN palette 5, character 7, base
-- screen 9 and overlay screens 11/13/15. Its sprite resources
-- resolve through the resdat lists (char bin 6, palette bin 7,
-- cell bin 5, animation bin 4, header bin 73) -- list ids, never
-- graphics members; the archive's own members 0..3 are the sprite
-- palette/character/cell/animation sets those lists name. Form
-- icons are the shared static mon icons: character member
-- GetMonIconNaixEx(Unown, form) from the poke-icon archive with
-- the static cell (2) and animation (1) members and the palette
-- the retail task selects for every form. Messages come from
-- bank 1. Member ids are the archive's zero-based members;
-- physical NARC ids never enter the compiler inputs.

local UnownReportSources = {}

UnownReportSources.provenance = {
  repo = "retail ROM",
}

UnownReportSources.archive = {
  alias = "NARC_a_2_3_9",
  symbol = "NARC_a_2_3_9",
  path = "a/2/3/9",
  members = {
    spritePalette = 0,
    spriteCharacter = 1,
    spriteCells = 2,
    spriteAnim = 3,
    subPalette = 4,
    mainPalette = 5,
    subCharacter = 6,
    mainCharacter = 7,
    subBaseScreen = 8,
    mainBaseScreen = 9,
    subCoverScreen = 10,
    mainCoverScreen = 11,
    subFormsScreen = 12,
    mainFormsScreen = 13,
    subInfoScreen = 14,
    mainInfoScreen = 15,
  },
}

-- The shared static mon-icon archive members the report loads:
-- palette bank 0 (GetMonIconPlttNaix), static animation 1
-- (GetMonIconStaticAnimNaix), static cells 2
-- (GetMonIconStaticCellNaix). Character members come from
-- GetMonIconNaixEx(SPECIES_UNOWN, FALSE, form) per form.
UnownReportSources.icons = {
  archive = { alias = "pokemon_icons", symbol = "NARC_poketool_icongra_poke_icon" },
  paletteMember = 0,
  animMember = 1,
  cellMember = 2,
}

-- Every Report window prints in the LoadFontPal1 palette the
-- retail task loads on both panes: NARC_graphic_font member 8,
-- sixteen entries whose body/inscription (1,2,0), title (7,15,0),
-- and footer (15,2,0) triples the recipe projects. The generic
-- field font palette (member 7) never supplies them.
UnownReportSources.fontPalette = {
  archive = { alias = "font", symbol = "NARC_graphic_font" },
  memberId = 8,
  count = 16,
}

UnownReportSources.messages = {
  archive = { alias = "messages", symbol = "NARC_msgdata_msg" },
  bank = 1,
  messageIds = {
    0,
    1,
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
  },
}

-- The source sound cues the book voices, by semantic role.
UnownReportSources.audio = {
  select = "SEQ_SE_DP_SELECT",
  decide = "SEQ_SE_DP_DECIDE",
}

return UnownReportSources
