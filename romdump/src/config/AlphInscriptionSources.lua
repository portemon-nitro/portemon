-- Producer-side Ruins of Alph inscription selectors. Source authority:
-- Task_OpenAlphHiddenRoom (src/field/script_field_effects.c) loads palette
-- member 15, character member 16, and screen member 17 from
-- NARC_demo_legend (a/1/7/4) onto MAIN_1 and prints message bank 198 in
-- font 3 inside the tile window at (9,10) sized 14x2 tiles. Member ids
-- are the archive's zero-based members; physical NARC ids never enter
-- the compiler inputs.

local AlphInscriptionSources = {}

AlphInscriptionSources.provenance = {
  repo = "retail ROM",
}

AlphInscriptionSources.archive = {
  alias = "NARC_demo_legend",
  symbol = "NARC_demo_legend",
  path = "a/1/7/4",
  members = {
    palette = 15,
    character = 16,
    screen = 17,
  },
}

-- The native text window (tile (9,10), 14x2 tiles) and its source colors
-- MAKE_TEXT_COLOR(15, 14, 9): foreground, shadow, and window fill palette
-- slots of legend palette member 15.
AlphInscriptionSources.window = {
  x = 72,
  y = 80,
  width = 112,
  height = 16,
  fillIndex = 9,
  foregroundIndex = 15,
  shadowIndex = 14,
  backgroundIndex = 9,
}

AlphInscriptionSources.messages = {
  archive = { alias = "messages", symbol = "NARC_msgdata_msg" },
  bank = 198,
  messageIds = { 0, 1, 2, 3 },
}

return AlphInscriptionSources
