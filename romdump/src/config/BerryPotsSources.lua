-- Producer-side Berry Pots selectors. Source authority: the retail
-- planter application (berry_pots_app.c) loads its art from
-- NARC_a_2_1_6 (a/2/1/6): pane palettes/chars/screens 0..5, the common
-- object palette/char/cells/animation 6..9, the shared plant cells and
-- animation 10/11, and per-berry palette member 12+b / character
-- member 76+b for zero-based berry ordinal b. The growth loader
-- (berry_growth.c) reads sixty-four twelve-byte records from
-- NARC_a_0_6_6 (a/0/6/6): yield multiplier at byte offset 3, interval
-- hours at offset 4, drain per hour at offset 5. Messages are bank 248
-- of the message archive; the shared list-menu tiles ride sbox_gra
-- (a/1/6/5) members 0/1, source tiles 0..26. Member ids are the
-- archives' zero-based members; physical NARC ids never enter the
-- compiler inputs. Berry item keys come from ItemSources (native item
-- 149+b), never from a second catalog here.

local BerryPotsSources = {}

BerryPotsSources.provenance = {
  repo = "retail ROM",
}

BerryPotsSources.archive = {
  alias = "NARC_a_2_1_6",
  symbol = "NARC_a_2_1_6",
  path = "a/2/1/6",
  -- Source screens are 256x256 maps; the visible native portion is the
  -- top 256x192.
  visibleHeight = 192,
  memberCount = 140,
  members = {
    topPalette = 0,
    topCharacter = 1,
    topScreen = 2,
    bottomPalette = 3,
    bottomCharacter = 4,
    bottomScreen = 5,
    commonPalette = 6,
    commonCharacter = 7,
    commonCells = 8,
    commonAnimation = 9,
    plantCells = 10,
    plantAnimation = 11,
    firstPlantPalette = 12,
    firstPlantCharacter = 76,
  },
}

BerryPotsSources.growth = {
  alias = "NARC_a_0_6_6",
  symbol = "NARC_a_0_6_6",
  path = "a/0/6/6",
  memberCount = 64,
  recordBytes = 12,
  multiplierOffset = 3,
  hoursOffset = 4,
  drainOffset = 5,
  firstBerryItemId = 149,
}

BerryPotsSources.berryCount = 64

-- Semantic common clips by source animation sequence, in retail order.
BerryPotsSources.commonSequences = {
  { role = "cancel", sequenceId = 0 },
  { role = "cancelPressed", sequenceId = 1 },
  { role = "cursorShort", sequenceId = 2 },
  { role = "cursorTall", sequenceId = 3 },
  { role = "soil", sequenceId = 4 },
  { role = "seed", sequenceId = 5 },
  { role = "sprout", sequenceId = 6 },
  { role = "growthEffect", sequenceId = 7 },
  { role = "canRest", sequenceId = 8 },
  { role = "canPour", sequenceId = 9 },
}

-- The shared plant sequences every berry renders through.
BerryPotsSources.plantSequences = {
  { role = "growing", sequenceId = 0 },
  { role = "bloom", sequenceId = 1 },
  { role = "ripe", sequenceId = 2 },
}

-- Bank 248 message roles in source index order: message id zero-based
-- is the role's position minus one.
BerryPotsSources.messages = {
  archive = { alias = "messages", symbol = "NARC_msgdata_msg" },
  bank = 248,
  roles = {
    "close",
    "exit",
    "water",
    "plant",
    "fertilize",
    "take",
    "idle",
    "noBerries",
    "noFertilizer",
    "wateringHelp",
    "softSoil",
    "mulchLaid",
    "planted",
    "sprouted",
    "growing",
    "bloom",
    "hasBerries",
    "mulchScattered",
    "berryPlanted",
    "watered",
    "picked",
    "putAway",
    "bagFull",
  },
}

-- The shared touchscreen list-menu tiles (sbox_gra): source tiles
-- 0..26 relative to the character base, never a destination offset.
BerryPotsSources.listMenu = {
  archive = { alias = "sbox_gra", symbol = "NARC_data_sbox_gra" },
  path = "a/1/6/5",
  paletteMember = 0,
  charMember = 1,
  firstTile = 0,
  lastTile = 26,
}

-- The font palette the status window prints in: FontPal1
-- (NARC_graphic_font member 8), sixteen entries.
BerryPotsSources.fontPalette = {
  archive = { alias = "font", symbol = "NARC_graphic_font" },
  memberId = 8,
  count = 16,
}

-- Text ink roles as { foreground, shadow, background } slots in the
-- role's palette member (and bank, where the member carries several):
-- status rides FontPal1 (1,2,15); the close label rides lower pane
-- palette member 3 bank 9 (1,2,0) over a transparent background; the
-- list rows ride the sbox palette member 0, normal (1,2,3) and
-- selected (4,5,6).
BerryPotsSources.textInk = {
  status = {
    archive = "NARC_graphic_font",
    memberId = 8,
    bank = 0,
    foreground = 1,
    shadow = 2,
    background = 15,
  },
  close = {
    archive = "NARC_a_2_1_6",
    memberId = 3,
    bank = 9,
    foreground = 1,
    shadow = 2,
    background = 0,
  },
  listNormal = { archive = "sbox_gra", memberId = 0, bank = 0, foreground = 1, shadow = 2, background = 3 },
  listSelected = { archive = "sbox_gra", memberId = 0, bank = 0, foreground = 4, shadow = 5, background = 6 },
}

-- Every sound cue the planter application plays, by complete source
-- sequence symbol. The secondary planter bank loads through these
-- named sequences' adopted audio plan, never as a bare scene id.
BerryPotsSources.audio = {
  sequences = {
    "SEQ_SE_DP_SELECT",
    "SEQ_SE_DP_DECIDE",
    "SEQ_SE_PL_EFF05",
    "SEQ_SE_GS_KP01",
    "SEQ_SE_GS_MIZU",
    "SEQ_ME_KINOMI",
  },
}

return BerryPotsSources
