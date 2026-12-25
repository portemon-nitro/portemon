-- Curated source selectors for the catch comparison presentation: the
-- overlay 111 archive member roles, the panel sprite sequences, the
-- health-bar tile bases, the message bank, the
-- text ink roles, and the audio cue closure. Retail authority:
-- bug_contest_swap_mon.c LoadBgGfx/LoadSpriteGfx and DrawHpBar over
-- the a/1/7/3 archive. Runtime records
-- never carry archive member ids; every value here is a producer-side
-- source fact.

local BugContestSwapSources = {}

BugContestSwapSources.provenance = {
  repo = "retail ROM",
}

BugContestSwapSources.versions = { heartgold = true, soulsilver = true }

-- The comparison archive (NARC_a_1_7_3, a/1/7/3): background palette
-- and characters shared by both engines, the main and sub screen maps,
-- the panel-window characters, and the object palette, characters,
-- cells, and animations. Member 9 is the initially blank icon set the
-- overlay overwrites from the shared icon archive; it never compiles.
BugContestSwapSources.archive = {
  alias = "NARC_a_1_7_3",
  symbol = "NARC_a_1_7_3",
  members = {
    backgroundPalette = 0,
    backgroundChar = 1,
    mainScreen = 2,
    subScreen = 3,
    panelChar = 4,
    objectPalette = 5,
    objectChar = 6,
    cells = 7,
    animation = 8,
  },
  -- Source screens are 256x256 maps; the visible native portion is the
  -- top 256x192.
  visibleHeight = 192,
  -- Sprite sequences: 0 is the panel frame, 1 the choice cursor under
  -- palette override bank 1. The cell bank header selects OBJ mapping
  -- 1 (tile indices count in 64-byte units); the compiler refuses a
  -- declaration that disagrees with the decoded bank header.
  panelSequenceId = 0,
  cursorSequenceId = 1,
  cursorPaletteBank = 1,
  cellMapping = 1,
}

-- Health-bar tiles on the panel-window character set (DrawHpBar): six
-- 8px tiles per panel filled from a color base tile (green 1, yellow
-- 10, red 19) plus the 0..8 partial fill within the current tile.
-- Entries are BG tilemap values: the panel character set loads at BG
-- tileStart 1 (LoadBgGfx), so entry N is member tile N-1.
BugContestSwapSources.hpBar = {
  bases = { green = 1, yellow = 10, red = 19 },
  fills = 8,
  tilesPerBar = 6,
}

-- Bank 29 of the message archive carries the comparison text: the
-- caught, choice, and kept messages, the species format, and the
-- male/female/genderless labels.
BugContestSwapSources.messages = {
  archive = { alias = "messages", symbol = "NARC_msgdata_msg" },
  bank = 29,
  firstId = 0,
  lastId = 7,
}

-- Text ink roles over the shared font palette (graphic_font member 7,
-- loaded at BG palette slot 15): the message printer at (1, 2, 15),
-- the panel windows at (1, 2, 0), and the gender labels at the source
-- male (7, 8, 0) and female (3, 4, 0) colors. Entries name
-- { foreground, shadow, background } slots in the role's font palette.
-- Background slot 0 is the hardware transparent index, so the panel
-- roles lower it to transparent runtime ink over the panel chrome.
BugContestSwapSources.textInk = {
  main = { archive = "NARC_graphic_font", member = 7, foreground = 1, shadow = 2, background = 15 },
  panel = { archive = "NARC_graphic_font", member = 7, foreground = 1, shadow = 2, background = 0 },
  panelMale = { archive = "NARC_graphic_font", member = 7, foreground = 7, shadow = 8, background = 0 },
  panelFemale = { archive = "NARC_graphic_font", member = 7, foreground = 3, shadow = 4, background = 0 },
}

-- The native number printer font (message_printer.c loads
-- NARC_graphic_font member 5): consecutive 8x8 digit cells, the slash
-- glyph at tile 10 (8px wide) and the level glyph at tile 11 (16px
-- wide). The printer draws a prefix at the window origin and begins
-- the three-digit right-aligned field 16 pixels later, even for the
-- narrower slash; current HP prints the unprefixed field at its origin.
BugContestSwapSources.numeric = {
  archive = "NARC_graphic_font",
  member = 5,
  digitWidth = 8,
  digitHeight = 8,
  slashTile = 10,
  slashWidth = 8,
  levelTile = 11,
  levelWidth = 16,
  prefixAdvance = 16,
  fieldCells = 3,
}

-- Every sound cue the overlay plays, by complete source sequence
-- symbol: the acknowledgement select cue and the choice prompt's
-- decision cue.
BugContestSwapSources.audio = {
  sequences = {
    "SEQ_SE_DP_SELECT",
    "SEQ_SE_DP_BUTTON9",
  },
}

return BugContestSwapSources
