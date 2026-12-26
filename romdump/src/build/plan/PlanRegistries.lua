-- Production family registries: leaf-name tables, scope tables, and the
-- leaf/prerequisite reference builders over the shared FAMILIES registry.

local ApricornBoxSources = require("romdump.src.config.ApricornBoxSources")
local BagSources = require("romdump.src.config.BagSources")
local PcSources = require("romdump.src.config.PcSources")
local PokegearSources = require("romdump.src.config.PokegearSources")
local FieldEntrySources = require("romdump.src.config.FieldEntrySources")
local FieldMoveCutInBannerSources = require("romdump.src.config.FieldMoveCutInBannerSources")
local ItemSources = require("romdump.src.config.ItemSources")
local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
local EndingSources = require("romdump.src.config.EndingSources")
local StarterChoiceSources = require("romdump.src.config.StarterChoiceSources")
local StartupSources = require("romdump.src.config.StartupSources")

local function sortedKeysOf(set)
  local keys = {}
  for key in pairs(set) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  return keys
end

local FAMILIES = {
  ["world-catalog"] = true,
  ["field-cell-index"] = true,
  ["field-camera"] = true,
  ["field-weather"] = true,
  ["field-effects"] = true,
  ["field-emotes"] = true,
  ["follower-interactions"] = true,
  ["field-ui"] = true,
  ["field-ui-start-menu-main"] = true,
  ["field-ui-start-menu-sub"] = true,
  ["field-ui-start-menu-icons"] = true,
  ["field-ui-start-menu-ringing"] = true,
  ["field-ui-start-menu-caller-bubble"] = true,
  ["field-ui-trainer-card"] = true,
  ["field-ui-yes-no-yes-normal"] = true,
  ["field-ui-yes-no-yes-selected"] = true,
  ["field-ui-yes-no-no-normal"] = true,
  ["field-ui-yes-no-no-selected"] = true,
  ["field-ui-signpost-tiles"] = true,
  ["field-ui-signpost-wayfinding"] = true,
  ["field-ui-dialogue-frame-tiles"] = true,
  ["field-ui-dialogue-continue-cursor"] = true,
  ["field-ui-naming-page-lower"] = true,
  ["field-ui-naming-page-upper"] = true,
  ["field-ui-naming-page-symbols"] = true,
  ["field-ui-naming-control-upper"] = true,
  ["field-ui-naming-control-lower"] = true,
  ["field-ui-naming-control-symbols"] = true,
  ["field-ui-naming-control-back"] = true,
  ["field-ui-naming-control-ok"] = true,
  ["field-ui-naming-control-backing"] = true,
  ["field-ui-naming-control-upper-selected"] = true,
  ["field-ui-naming-control-lower-selected"] = true,
  ["field-ui-naming-control-symbols-selected"] = true,
  ["field-ui-naming-slot-normal"] = true,
  ["field-ui-naming-control-back-pressed"] = true,
  ["field-ui-naming-control-ok-pressed"] = true,
  ["field-ui-naming-cursor-keyboard"] = true,
  ["field-ui-naming-cursor-home-upper"] = true,
  ["field-ui-naming-cursor-home-lower"] = true,
  ["field-ui-naming-cursor-home-symbols"] = true,
  ["field-ui-naming-cursor-home-back"] = true,
  ["field-ui-naming-cursor-home-ok"] = true,
  ["field-ui-naming-slot-selected"] = true,
  ["field-ui-naming-subject-male"] = true,
  ["field-ui-naming-subject-female"] = true,
  ["field-ui-naming-subject-rival"] = true,
  ["field-ui-naming-pokemon-gender-male"] = true,
  ["field-ui-naming-pokemon-gender-female"] = true,
  ["field-ui-naming-pokemon-subject"] = true,
  ["field-ui-input-glyphs"] = true,
  ["field-ui-options-selection-overlay"] = true,
  ["field-ui-options-header-background"] = true,
  ["field-ui-options-footer-background"] = true,
  ["field-ui-options-preview-background"] = true,
  ["field-ui-options-row-odd"] = true,
  ["field-ui-options-row-even"] = true,
  ["field-ui-options-row-frame"] = true,
  ["field-ui-options-chrome"] = true,
  ["field-ui-options-labels"] = true,
  ["field-entry"] = true,
  ["field-move-cut-in-banner"] = true,
  ["field-font"] = true,
  intro = true,
  ["new-game-init"] = true,
  actors = true,
  ["starter-choice"] = true,
  ["mon-catalog"] = true,
  ["mon-layout"] = true,
  ["mon-icon-page"] = true,
  ["mon-portrait-page"] = true,
  ["mon-summary"] = true,
  ["mon-icon-visual"] = true,
  ["mon-portrait-visual"] = true,
  ["mon-icon-page.pack"] = true,
  ["mon-portrait-page.pack"] = true,
  items = true,
  ["battle-data"] = true,
  trainers = true,
  encounters = true,
  ["battle-presentation"] = true,
  ["battle-trainer-picture"] = true,
  ["battle-ball"] = true,
  ["battle-evolution"] = true,
  ["battle-scene"] = true,
  ["battle-effect"] = true,
  bag = true,
  ["move-icons"] = true,
  ["apricorn-box"] = true,
  ending = true,
  mart = true,
  bank = true,
  ["alph-inscription"] = true,
  ["alph-puzzle"] = true,
  ["berry-pots"] = true,
  ["bug-contest-swap"] = true,
  ["unown-report"] = true,
  ["voltorb-flip"] = true,
  ["safari-object-models"] = true,
  ["safari-area-customizer"] = true,
  ["safari-decoration"] = true,
  ["pokewalker"] = true,
  ["pokewalker.icon-fingerprint"] = true,
  party = true,
  pc = true,
  pokegear = true,
  ["easy-chat-data"] = true,
  ["easy-chat"] = true,
  ["pokedex-data"] = true,
  pokedex = true,
  summary = true,
  ["pokemon-care"] = true,
  spawns = true,
  ["message-bank"] = true,
  ["message-summary"] = true,
  ["audio-bank"] = true,
  ["audio-catalog"] = true,
  ["audio-summary"] = true,
  ["script-member"] = true,
  ["script-summary"] = true,
  ["map-data"] = true,
  ["field-cell"] = true,
  map = true,
  ["source-plan"] = true,
  ["startup-loader"] = true,
  ["startup-title"] = true,
  ["opening-scene"] = true,
}

-- Mart is a two-phase Lua recipe: leaf families project the compact
-- facts the emit.bundle root finalizer consumes.
local MART_LEAF_NAMES = {
  "mart.upper-items",
  "mart.upper-legacy",
  "mart.lower-quantity",
  "mart.lower-confirm",
  "mart.browse-0-overlay",
  "mart.browse-1-overlay",
  "mart.browse-2-overlay",
  "mart.browse-3-overlay",
  "mart.browse-4-overlay",
  "mart.browse-5-overlay",
  "mart.browse-6-overlay",
  "mart.browse-0",
  "mart.browse-1",
  "mart.browse-2",
  "mart.browse-3",
  "mart.browse-4",
  "mart.browse-5",
  "mart.browse-6",
  "mart.focus-item",
  "mart.focus-cancel",
  "mart.control-pagePrevious-normal",
  "mart.control-pagePrevious-selected",
  "mart.control-pageNext-normal",
  "mart.control-pageNext-selected",
  "mart.control-cancel-normal",
  "mart.control-cancel-selected",
  "mart.control-increment-normal",
  "mart.control-increment-selected",
  "mart.control-decrement-normal",
  "mart.control-decrement-selected",
  "mart.control-confirm-normal",
  "mart.control-confirm-selected",
  "mart.control-quantityCancel-normal",
  "mart.control-quantityCancel-selected",
  "mart.animation-selection-entry",
  "mart.animation-increment",
  "mart.animation-decrement",
  "mart.metrics-upper",
  "mart.metrics-lower",
  "mart.palette",
  "mart.messages",
  "mart.messages-seals",
  "mart.messages-decorations",
  "mart.source-facts",
}
local MART_REQUIRED_NAMES = {
  "mart.browse-0",
  "mart.browse-1",
  "mart.browse-2",
  "mart.browse-3",
  "mart.browse-4",
  "mart.browse-5",
  "mart.browse-6",
  "mart.focus-item",
  "mart.focus-cancel",
  "mart.control-pagePrevious-normal",
  "mart.control-pagePrevious-selected",
  "mart.control-pageNext-normal",
  "mart.control-pageNext-selected",
  "mart.control-cancel-normal",
  "mart.control-cancel-selected",
  "mart.control-increment-normal",
  "mart.control-increment-selected",
  "mart.control-decrement-normal",
  "mart.control-decrement-selected",
  "mart.control-confirm-normal",
  "mart.control-confirm-selected",
  "mart.control-quantityCancel-normal",
  "mart.control-quantityCancel-selected",
  "mart.animation-selection-entry",
  "mart.animation-increment",
  "mart.animation-decrement",
  "mart.metrics-upper",
  "mart.metrics-lower",
  "mart.palette",
  "mart.messages",
  "mart.messages-seals",
  "mart.messages-decorations",
  "mart.source-facts",
}
for _, martLeafName in ipairs(MART_LEAF_NAMES) do
  FAMILIES[martLeafName] = true
end

-- Party is a two-phase Lua recipe: leaf families project the compact
-- facts the emit.bundle root finalizer consumes. Screen leaves publish
-- no typed projection (their sizes ride the metrics leaf), so they are
-- not required results but remain finalizer dependencies.
local PARTY_LEAF_NAMES = {
  "party.backdrop-main",
  "party.backdrop-sub",
  "party.detail-sub",
  "party.metrics-screens",
  "party.panel-first-normal",
  "party.panel-first-fainted",
  "party.panel-first-selected",
  "party.panel-first-selectedFainted",
  "party.panel-first-switchSelection",
  "party.panel-rest-normal",
  "party.panel-rest-fainted",
  "party.panel-rest-selected",
  "party.panel-rest-selectedFainted",
  "party.panel-rest-switchSelection",
  "party.panel-aux",
  "party.hp-green",
  "party.hp-yellow",
  "party.hp-red",
  "party.ball-0",
  "party.ball-1",
  "party.cursor-0",
  "party.cursor-1",
  "party.cursor-2",
  "party.cursor-3",
  "party.button-0",
  "party.button-1",
  "party.button-2",
  "party.button-3",
  "party.held-0",
  "party.held-1",
  "party.held-2",
  "party.status-paralysis",
  "party.status-freeze",
  "party.status-sleep",
  "party.status-poison",
  "party.status-burn",
  "party.status-faint",
  "party.feedback",
  "party.icon-metadata",
  "party.palette-text",
  "party.palette-message-role",
  "party.context-standard-raised",
  "party.context-standard-selected",
  "party.context-standard-pressed",
  "party.context-cancel-raised",
  "party.context-cancel-selected",
  "party.context-cancel-pressed",
  "party.digit-0",
  "party.digit-1",
  "party.digit-2",
  "party.digit-3",
  "party.digit-4",
  "party.digit-5",
  "party.digit-6",
  "party.digit-7",
  "party.digit-8",
  "party.digit-9",
  "party.slash",
  "party.level",
  "party.leaf",
  "party.crown",
  "party.decoration",
  "party.messages",
  "party.source-facts",
}
local PARTY_REQUIRED_NAMES = {
  "party.metrics-screens",
  "party.hp-green",
  "party.hp-yellow",
  "party.hp-red",
  "party.ball-0",
  "party.ball-1",
  "party.cursor-0",
  "party.cursor-1",
  "party.cursor-2",
  "party.cursor-3",
  "party.button-0",
  "party.button-1",
  "party.button-2",
  "party.button-3",
  "party.held-0",
  "party.held-1",
  "party.held-2",
  "party.status-paralysis",
  "party.status-freeze",
  "party.status-sleep",
  "party.status-poison",
  "party.status-burn",
  "party.status-faint",
  "party.feedback",
  "party.icon-metadata",
  "party.palette-text",
  "party.palette-message-role",
  "party.context-standard-raised",
  "party.context-standard-selected",
  "party.context-standard-pressed",
  "party.context-cancel-raised",
  "party.context-cancel-selected",
  "party.context-cancel-pressed",
  "party.digit-0",
  "party.digit-1",
  "party.digit-2",
  "party.digit-3",
  "party.digit-4",
  "party.digit-5",
  "party.digit-6",
  "party.digit-7",
  "party.digit-8",
  "party.digit-9",
  "party.slash",
  "party.level",
  "party.leaf",
  "party.crown",
  "party.decoration",
  "party.messages",
  "party.source-facts",
}
for _, partyLeafName in ipairs(PARTY_LEAF_NAMES) do
  FAMILIES[partyLeafName] = true
end

-- Bank is a two-phase Lua recipe with no prerequisites beyond its own
-- leaves: leaf families project the layer size, atlas rects, message
-- words and source hashes the emit.bundle root finalizer consumes.
-- Screen and sprite leaves publish no consumed projection (the pack
-- result carries the frame rects), so they are not required results
-- but remain finalizer dependencies.
local BANK_SPRITE_NAMES = {
  "bank.sprite-pad-1",
  "bank.sprite-pad-2",
  "bank.sprite-pad-0",
  "bank.sprite-pad-3",
  "bank.sprite-digit-1",
  "bank.sprite-digit-2",
  "bank.sprite-digit-3",
  "bank.sprite-digit-4",
  "bank.sprite-digit-5",
  "bank.sprite-digit-6",
  "bank.sprite-digit-7",
  "bank.sprite-digit-8",
  "bank.sprite-digit-9",
  "bank.sprite-digit-10",
}
local BANK_LEAF_NAMES = {
  "bank.layer",
  "bank.metrics-layer",
  "bank.sprite-pad-1",
  "bank.sprite-pad-2",
  "bank.sprite-pad-0",
  "bank.sprite-pad-3",
  "bank.sprite-digit-1",
  "bank.sprite-digit-2",
  "bank.sprite-digit-3",
  "bank.sprite-digit-4",
  "bank.sprite-digit-5",
  "bank.sprite-digit-6",
  "bank.sprite-digit-7",
  "bank.sprite-digit-8",
  "bank.sprite-digit-9",
  "bank.sprite-digit-10",
  "bank.pack-atlas",
  "bank.messages",
  "bank.source-facts",
}
local ALPH_INSCRIPTION_LEAF_NAMES = {
  "alph-inscription.screen",
  "alph-inscription.metrics",
  "alph-inscription.palette",
  "alph-inscription.messages",
}
local ALPH_INSCRIPTION_REQUIRED_NAMES = ALPH_INSCRIPTION_LEAF_NAMES
local SAFARI_AREA_CUSTOMIZER_LEAF_NAMES = {}
for _, role in ipairs({ "main", "mainAlt", "locked", "unlocked", "subAlt", "page", "selectFrame" }) do
  SAFARI_AREA_CUSTOMIZER_LEAF_NAMES[#SAFARI_AREA_CUSTOMIZER_LEAF_NAMES + 1] = "safari-area-customizer.screen-" .. role
end
for areaType = 0, 11 do
  SAFARI_AREA_CUSTOMIZER_LEAF_NAMES[#SAFARI_AREA_CUSTOMIZER_LEAF_NAMES + 1] = "safari-area-customizer.area-" .. areaType
end
for _, sequenceId in ipairs(require("romdump.src.config.SafariAreaCustomizerSources").cursorSequences) do
  SAFARI_AREA_CUSTOMIZER_LEAF_NAMES[#SAFARI_AREA_CUSTOMIZER_LEAF_NAMES + 1] = "safari-area-customizer.cursor-"
    .. sequenceId
end
SAFARI_AREA_CUSTOMIZER_LEAF_NAMES[#SAFARI_AREA_CUSTOMIZER_LEAF_NAMES + 1] = "safari-area-customizer.list-menu-tiles"
SAFARI_AREA_CUSTOMIZER_LEAF_NAMES[#SAFARI_AREA_CUSTOMIZER_LEAF_NAMES + 1] = "safari-area-customizer.list-menu-palette"
SAFARI_AREA_CUSTOMIZER_LEAF_NAMES[#SAFARI_AREA_CUSTOMIZER_LEAF_NAMES + 1] = "safari-area-customizer.messages"
local SAFARI_AREA_CUSTOMIZER_REQUIRED_NAMES = SAFARI_AREA_CUSTOMIZER_LEAF_NAMES
local SAFARI_DECORATION_LEAF_NAMES = {}
for _, role in ipairs({ "model", "backdrop", "list", "confirm", "listFrame" }) do
  SAFARI_DECORATION_LEAF_NAMES[#SAFARI_DECORATION_LEAF_NAMES + 1] = "safari-decoration.screen-" .. role
end
for _, sequenceId in ipairs(require("romdump.src.config.SafariDecorationSources").spriteSequences) do
  SAFARI_DECORATION_LEAF_NAMES[#SAFARI_DECORATION_LEAF_NAMES + 1] = "safari-decoration.sprite-" .. sequenceId
end
SAFARI_DECORATION_LEAF_NAMES[#SAFARI_DECORATION_LEAF_NAMES + 1] = "safari-decoration.messages"
local SAFARI_DECORATION_REQUIRED_NAMES = SAFARI_DECORATION_LEAF_NAMES
local ALPH_PUZZLE_LEAF_NAMES = {}
for _, role in ipairs({ "main", "sub", "subOverlay", "hover" }) do
  ALPH_PUZZLE_LEAF_NAMES[#ALPH_PUZZLE_LEAF_NAMES + 1] = "alph-puzzle.screen-" .. role
end
for puzzleId = 0, 3 do
  for sequenceId = 0, 15 do
    ALPH_PUZZLE_LEAF_NAMES[#ALPH_PUZZLE_LEAF_NAMES + 1] = "alph-puzzle.tile-" .. puzzleId .. "-" .. sequenceId
  end
end
for sequenceId = 0, 3 do
  ALPH_PUZZLE_LEAF_NAMES[#ALPH_PUZZLE_LEAF_NAMES + 1] = "alph-puzzle.cursor-" .. sequenceId
end
ALPH_PUZZLE_LEAF_NAMES[#ALPH_PUZZLE_LEAF_NAMES + 1] = "alph-puzzle.palette-pulse"
ALPH_PUZZLE_LEAF_NAMES[#ALPH_PUZZLE_LEAF_NAMES + 1] = "alph-puzzle.palette-window"
ALPH_PUZZLE_LEAF_NAMES[#ALPH_PUZZLE_LEAF_NAMES + 1] = "alph-puzzle.palette-font"
ALPH_PUZZLE_LEAF_NAMES[#ALPH_PUZZLE_LEAF_NAMES + 1] = "alph-puzzle.messages"
local ALPH_PUZZLE_REQUIRED_NAMES = ALPH_PUZZLE_LEAF_NAMES
local BERRY_POTS_LEAF_NAMES = {}
local function berryPotsLeafName(name)
  BERRY_POTS_LEAF_NAMES[#BERRY_POTS_LEAF_NAMES + 1] = name
end
berryPotsLeafName("berry-pots.screen-top")
berryPotsLeafName("berry-pots.screen-bottom")
for _, clip in ipairs(require("romdump.src.config.BerryPotsSources").commonSequences) do
  berryPotsLeafName("berry-pots.common-" .. clip.role)
end
for ordinal = 0, require("romdump.src.config.BerryPotsSources").berryCount - 1 do
  for _, clip in ipairs(require("romdump.src.config.BerryPotsSources").plantSequences) do
    berryPotsLeafName("berry-pots.plant-" .. ordinal .. "-" .. clip.role)
  end
end
for tileId = require("romdump.src.config.BerryPotsSources").listMenu.firstTile, require("romdump.src.config.BerryPotsSources").listMenu.lastTile do
  berryPotsLeafName("berry-pots.list-tile-" .. tileId)
end
berryPotsLeafName("berry-pots.palette-font")
berryPotsLeafName("berry-pots.palette-lower")
berryPotsLeafName("berry-pots.palette-sbox")
berryPotsLeafName("berry-pots.messages")
berryPotsLeafName("berry-pots.growth")
local BERRY_POTS_REQUIRED_NAMES = BERRY_POTS_LEAF_NAMES
local BUG_CONTEST_SWAP_LEAF_NAMES = {
  "bug-contest-swap.screen-main",
  "bug-contest-swap.screen-sub",
  "bug-contest-swap.animation-panel",
  "bug-contest-swap.animation-cursor",
}
local bugHpRoles = {}
for role in pairs(require("romdump.src.config.BugContestSwapSources").hpBar.bases) do
  bugHpRoles[#bugHpRoles + 1] = role
end
table.sort(bugHpRoles)
for _, role in ipairs(bugHpRoles) do
  for fill = 0, require("romdump.src.config.BugContestSwapSources").hpBar.fills do
    BUG_CONTEST_SWAP_LEAF_NAMES[#BUG_CONTEST_SWAP_LEAF_NAMES + 1] = "bug-contest-swap.hp-" .. role .. "-" .. fill
  end
end
for digit = 0, 9 do
  BUG_CONTEST_SWAP_LEAF_NAMES[#BUG_CONTEST_SWAP_LEAF_NAMES + 1] = "bug-contest-swap.glyph-digit-" .. digit
end
BUG_CONTEST_SWAP_LEAF_NAMES[#BUG_CONTEST_SWAP_LEAF_NAMES + 1] = "bug-contest-swap.glyph-slash"
BUG_CONTEST_SWAP_LEAF_NAMES[#BUG_CONTEST_SWAP_LEAF_NAMES + 1] = "bug-contest-swap.glyph-level"
for _, role in ipairs({ "main", "panel", "panelMale", "panelFemale" }) do
  BUG_CONTEST_SWAP_LEAF_NAMES[#BUG_CONTEST_SWAP_LEAF_NAMES + 1] = "bug-contest-swap.palette-" .. role
end
BUG_CONTEST_SWAP_LEAF_NAMES[#BUG_CONTEST_SWAP_LEAF_NAMES + 1] = "bug-contest-swap.messages"
local BUG_CONTEST_SWAP_REQUIRED_NAMES = BUG_CONTEST_SWAP_LEAF_NAMES
local UNOWN_REPORT_LEAF_NAMES = {}
for _, role in ipairs({ "main", "mainCover", "mainForms", "mainInfo", "sub", "subCover", "subForms", "subInfo" }) do
  UNOWN_REPORT_LEAF_NAMES[#UNOWN_REPORT_LEAF_NAMES + 1] = "unown-report.screen-" .. role
end
for sequenceId = 0, 1 do
  UNOWN_REPORT_LEAF_NAMES[#UNOWN_REPORT_LEAF_NAMES + 1] = "unown-report.book-" .. sequenceId
end
for sequenceId = 2, 4 do
  UNOWN_REPORT_LEAF_NAMES[#UNOWN_REPORT_LEAF_NAMES + 1] = "unown-report.prev-" .. sequenceId
end
for sequenceId = 5, 7 do
  UNOWN_REPORT_LEAF_NAMES[#UNOWN_REPORT_LEAF_NAMES + 1] = "unown-report.next-" .. sequenceId
end
for form = 0, 27 do
  UNOWN_REPORT_LEAF_NAMES[#UNOWN_REPORT_LEAF_NAMES + 1] = "unown-report.icon-" .. form
end
UNOWN_REPORT_LEAF_NAMES[#UNOWN_REPORT_LEAF_NAMES + 1] = "unown-report.palette-font"
UNOWN_REPORT_LEAF_NAMES[#UNOWN_REPORT_LEAF_NAMES + 1] = "unown-report.messages"
local UNOWN_REPORT_REQUIRED_NAMES = UNOWN_REPORT_LEAF_NAMES
local VOLTORB_FLIP_LEAF_NAMES = {}
for _, role in ipairs({ "board", "coins", "hint", "howToPlay", "memoTutorial" }) do
  VOLTORB_FLIP_LEAF_NAMES[#VOLTORB_FLIP_LEAF_NAMES + 1] = "voltorb-flip.screen-" .. role
end
do
  local animations = require("romdump.src.config.VoltorbFlipSources").animations
  for sequenceId = animations.mainFirstSequenceId, animations.mainLastSequenceId do
    VOLTORB_FLIP_LEAF_NAMES[#VOLTORB_FLIP_LEAF_NAMES + 1] = "voltorb-flip.animation-main-" .. sequenceId
  end
  for _, bank in ipairs(animations.cursorPaletteBanks) do
    for _, sequenceId in ipairs(animations.cursorSequences) do
      VOLTORB_FLIP_LEAF_NAMES[#VOLTORB_FLIP_LEAF_NAMES + 1] = "voltorb-flip.animation-cursor-"
        .. bank
        .. "-"
        .. sequenceId
    end
  end
  VOLTORB_FLIP_LEAF_NAMES[#VOLTORB_FLIP_LEAF_NAMES + 1] = "voltorb-flip.animation-sub-0"
end
for _, name in ipairs({
  "voltorb-flip.card-back",
  "voltorb-flip.card-edge",
  "voltorb-flip.card-back-angle",
}) do
  VOLTORB_FLIP_LEAF_NAMES[#VOLTORB_FLIP_LEAF_NAMES + 1] = name
end
for face = 0, 3 do
  VOLTORB_FLIP_LEAF_NAMES[#VOLTORB_FLIP_LEAF_NAMES + 1] = "voltorb-flip.card-face-" .. face .. "-angle"
  VOLTORB_FLIP_LEAF_NAMES[#VOLTORB_FLIP_LEAF_NAMES + 1] = "voltorb-flip.card-face-" .. face .. "-front"
end
for role in pairs(require("romdump.src.config.VoltorbFlipSources").tiles.memo) do
  VOLTORB_FLIP_LEAF_NAMES[#VOLTORB_FLIP_LEAF_NAMES + 1] = "voltorb-flip.memo-" .. role
end
for digit = 0, 9 do
  VOLTORB_FLIP_LEAF_NAMES[#VOLTORB_FLIP_LEAF_NAMES + 1] = "voltorb-flip.points-digit-" .. digit
end
for digit = 0, 5 do
  VOLTORB_FLIP_LEAF_NAMES[#VOLTORB_FLIP_LEAF_NAMES + 1] = "voltorb-flip.voltorb-digit-" .. digit
end
for tileId = require("romdump.src.config.VoltorbFlipSources").listMenu.firstTile, require("romdump.src.config.VoltorbFlipSources").listMenu.lastTile do
  VOLTORB_FLIP_LEAF_NAMES[#VOLTORB_FLIP_LEAF_NAMES + 1] = "voltorb-flip.list-tile-" .. tileId
end
for digit = 0, 9 do
  VOLTORB_FLIP_LEAF_NAMES[#VOLTORB_FLIP_LEAF_NAMES + 1] = "voltorb-flip.coin-digit-" .. digit
end
for role in pairs(require("romdump.src.config.VoltorbFlipSources").textInk) do
  VOLTORB_FLIP_LEAF_NAMES[#VOLTORB_FLIP_LEAF_NAMES + 1] = "voltorb-flip.palette-" .. role
end
VOLTORB_FLIP_LEAF_NAMES[#VOLTORB_FLIP_LEAF_NAMES + 1] = "voltorb-flip.messages"
local VOLTORB_FLIP_REQUIRED_NAMES = VOLTORB_FLIP_LEAF_NAMES
for _, voltorbLeafName in ipairs(VOLTORB_FLIP_LEAF_NAMES) do
  FAMILIES[voltorbLeafName] = true
end
local SAFARI_OBJECT_MODEL_LEAF_NAMES = {}
do
  local safariKeys = {}
  for key in pairs(require("romdump.src.config.SafariDecorationSources").buildModels) do
    safariKeys[#safariKeys + 1] = key
  end
  table.sort(safariKeys)
  for _, key in ipairs(safariKeys) do
    SAFARI_OBJECT_MODEL_LEAF_NAMES[#SAFARI_OBJECT_MODEL_LEAF_NAMES + 1] = "safari-object-model." .. key
  end
end
local SAFARI_OBJECT_MODEL_REQUIRED_NAMES = SAFARI_OBJECT_MODEL_LEAF_NAMES
for _, safariLeafName in ipairs(SAFARI_OBJECT_MODEL_LEAF_NAMES) do
  FAMILIES[safariLeafName] = true
end
local POKEWALKER_LEAF_NAMES = {}
do
  local walker = require("romdump.src.config.PokewalkerSources").ENTRIES.heartgold
  local function add(name)
    POKEWALKER_LEAF_NAMES[#POKEWALKER_LEAF_NAMES + 1] = name
  end
  add("pokewalker.course-words")
  add("pokewalker.route-pointers")
  for routeIndex = 0, walker.routeImageCount - 1 do
    add("pokewalker.route-" .. routeIndex)
  end
  for _, raster in ipairs(walker.lcdRasters) do
    add("pokewalker.lcd-" .. raster.key)
  end
  for _, mask in ipairs(walker.lcdMasks) do
    if not mask.zeroColumns then
      add("pokewalker.lcd-mask-" .. mask.key)
    end
  end
  add("pokewalker.score-pointers")
  add("pokewalker.score-sizes")
  for scoreId = 0, walker.scoreCount - 1 do
    add("pokewalker.score-body-" .. scoreId)
  end
  add("pokewalker.font-bytes")
  for chunk = 0, math.ceil(walker.walkerIconMemberCount / 90) - 1 do
    add("pokewalker.flip-" .. chunk)
  end
  add("pokewalker.course-text")
  local referenced = {}
  local MonSources = require("romdump.src.config.MonSources")
  for speciesId = 0, MonSources.MAX_SPECIES do
    for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
      referenced[MonSources.iconNaix(speciesId, false, form) - 7] = true
    end
    if speciesId >= 1 then
      referenced[MonSources.iconNaix(speciesId, true, 0) - 7] = true
    end
  end
  local referencedSorted = {}
  for memberId in pairs(referenced) do
    referencedSorted[#referencedSorted + 1] = memberId
  end
  table.sort(referencedSorted)
  for _, memberId in ipairs(referencedSorted) do
    add("pokewalker.icon-" .. memberId)
  end
end
local POKEWALKER_REQUIRED_NAMES = POKEWALKER_LEAF_NAMES
for _, walkerLeafName in ipairs(POKEWALKER_LEAF_NAMES) do
  FAMILIES[walkerLeafName] = true
end
for _, unownLeafName in ipairs(UNOWN_REPORT_LEAF_NAMES) do
  FAMILIES[unownLeafName] = true
end
for _, bugLeafName in ipairs(BUG_CONTEST_SWAP_LEAF_NAMES) do
  FAMILIES[bugLeafName] = true
end
for _, berryLeafName in ipairs(BERRY_POTS_LEAF_NAMES) do
  FAMILIES[berryLeafName] = true
end
for _, alphPuzzleLeafName in ipairs(ALPH_PUZZLE_LEAF_NAMES) do
  FAMILIES[alphPuzzleLeafName] = true
end
for _, alphLeafName in ipairs(ALPH_INSCRIPTION_LEAF_NAMES) do
  FAMILIES[alphLeafName] = true
end
for _, safariLeafName in ipairs(SAFARI_AREA_CUSTOMIZER_LEAF_NAMES) do
  FAMILIES[safariLeafName] = true
end
for _, safariLeafName in ipairs(SAFARI_DECORATION_LEAF_NAMES) do
  FAMILIES[safariLeafName] = true
end

local BANK_REQUIRED_NAMES = {
  "bank.metrics-layer",
  "bank.pack-atlas",
  "bank.messages",
  "bank.source-facts",
}
for _, bankLeafName in ipairs(BANK_LEAF_NAMES) do
  FAMILIES[bankLeafName] = true
end

-- Summary is a two-phase Lua recipe over the mon catalog/layout
-- projections: leaf names derive from the Mons recipe owner, and
-- every leaf publishes a consumed projection.
local SUMMARY_LEAF_NAMES = require("romdump.src.build.recipes.Mons").summaryLeafNames()
for _, summaryLeafName in ipairs(SUMMARY_LEAF_NAMES) do
  FAMILIES[summaryLeafName] = true
end

local function summaryLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(SUMMARY_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

-- Easy-chat presentation is a two-phase Lua recipe over generic
-- leaves: leaf names derive from the Menus recipe owner, and every
-- leaf publishes a consumed projection. The semantic data root is a
-- plain native family (hgss.easy_chat_data) over the mon-catalog edge.
local EASY_CHAT_LEAF_NAMES = require("romdump.src.build.recipes.Menus").easyChatLeafNames()
for _, easyChatLeafName in ipairs(EASY_CHAT_LEAF_NAMES) do
  FAMILIES[easyChatLeafName] = true
end

-- Pokedex presentation is a two-phase Lua recipe over generic leaves:
-- leaf names derive from the Menus recipe owner, and every leaf
-- publishes a consumed projection. The semantic data root is a plain
-- native family (hgss.pokedex_data) over the mon-catalog edge.
local POKEDEX_LEAF_NAMES = require("romdump.src.build.recipes.Menus").pokedexLeafNames()
for _, pokedexLeafName in ipairs(POKEDEX_LEAF_NAMES) do
  FAMILIES[pokedexLeafName] = true
end

local function pokedexSpindaSelector(name)
  local gender, shinyTag = name:match("^pokedex%.spinda%-(%w+)%-(%w+)$")
  assert(gender ~= nil, "pokedex spinda leaf name is malformed: " .. name)
  local PokedexSources = require("romdump.src.config.PokedexSources")
  local MonSources = require("romdump.src.config.MonSources")
  local spec = PokedexSources.spinda
  local ids = MonSources.portraitIds(spec.speciesId, gender, spec.facing, shinyTag == "shiny", spec.form)
  return {
    archiveId = ids.narc == "pokemon_graphics_other" and 1 or 0,
    characterMemberId = ids.charMemberId,
    paletteMemberId = ids.palMemberId,
  }
end

local function pokedexLeafRef(plan, name)
  if name:sub(1, 15) == "pokedex.spinda-" then
    return plan:reference(name, pokedexSpindaSelector(name))
  end
  return plan:reference(name)
end

local function pokedexLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(POKEDEX_LEAF_NAMES) do
    refs[#refs + 1] = pokedexLeafRef(plan, name)
  end
  return refs
end

local function pokedexPrerequisiteRefs(plan)
  -- Baseline presentation edges, exactly: the data root, shared mon
  -- layout/font families, and the buildable fixed text banks. There
  -- is no source-plan gate on this root.
  local PokedexSources = require("romdump.src.config.PokedexSources")
  local deps = {
    { kind = "pokedex-data", key = "global" },
    { kind = "mon-layout", key = "global" },
    { kind = "field-font", key = "global" },
  }
  for _, bankId in ipairs(PokedexSources.messageBankIds()) do
    if not PokedexSources.unbuildableMessageBanks[bankId] then
      deps[#deps + 1] = { kind = "message-bank", key = tostring(bankId) }
    end
  end
  table.sort(deps, function(left, right)
    if left.kind == right.kind then
      return left.key < right.key
    end
    return left.kind < right.kind
  end)
  local refs = {}
  for _, dep in ipairs(deps) do
    if dep.kind == "message-bank" then
      refs[#refs + 1] = plan:reference("message-bank", { bankId = tonumber(dep.key) })
    else
      refs[#refs + 1] = plan:reference(dep.kind)
    end
  end
  return refs
end

local function easyChatLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(EASY_CHAT_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

-- Apricorn-box is a two-phase Lua recipe behind the source-plan gate:
-- leaf families render the panes/tiles/rows/cursor and project the
-- facts the emit.bundle root finalizer consumes. Every leaf publishes
-- a consumed projection, so every leaf is a required result.
local APRICORN_LEAF_NAMES = {
  "apricorn.pane-upper",
  "apricorn.pane-lower",
  "apricorn.quantity-panel",
  "apricorn.action-menu-tiles",
  "apricorn.row-1",
  "apricorn.row-2",
  "apricorn.row-3",
  "apricorn.row-4",
  "apricorn.row-5",
  "apricorn.row-6",
  "apricorn.row-7",
  "apricorn.row-metadata",
  "apricorn.cursor",
  "apricorn.palette-close",
  "apricorn.source-facts",
}
local APRICORN_REQUIRED_NAMES = APRICORN_LEAF_NAMES
for _, apricornLeafName in ipairs(APRICORN_LEAF_NAMES) do
  FAMILIES[apricornLeafName] = true
end

-- Move-icons is a two-phase Lua recipe with no prerequisites beyond its
-- own leaves: one cell leaf per semantic icon projects its geometry and
-- the source-facts leaf projects the member hashes the emit.bundle root
-- finalizer consumes. Every leaf publishes a consumed projection, so
-- every leaf is a required result.
local MOVE_ICON_LEAF_NAMES = {
  "move-icons.type-normal",
  "move-icons.type-fighting",
  "move-icons.type-flying",
  "move-icons.type-poison",
  "move-icons.type-ground",
  "move-icons.type-rock",
  "move-icons.type-bug",
  "move-icons.type-ghost",
  "move-icons.type-steel",
  "move-icons.type-mystery",
  "move-icons.type-fire",
  "move-icons.type-water",
  "move-icons.type-grass",
  "move-icons.type-electric",
  "move-icons.type-psychic",
  "move-icons.type-ice",
  "move-icons.type-dragon",
  "move-icons.type-dark",
  "move-icons.category-physical",
  "move-icons.category-special",
  "move-icons.category-status",
  "move-icons.source-facts",
}
local MOVE_ICON_REQUIRED_NAMES = MOVE_ICON_LEAF_NAMES
for _, moveIconLeafName in ipairs(MOVE_ICON_LEAF_NAMES) do
  FAMILIES[moveIconLeafName] = true
end

-- Pokemon-care is a two-phase Lua recipe: the native catalog leaf and the
-- hatch/trade/reminder presentation leaves project the facts (catalog
-- table, screen geometry, frame timings, emitter records, message words,
-- picture-height bytes, balloon descriptor) the emit.bundle root finalizer
-- consumes. Every leaf publishes a consumed projection, so every leaf is
-- a required result. Leaf names are generated by the Items recipe owner
-- from the same source tables (version-independent identities).
local CARE_LEAF_NAMES_CACHE = {}
local function careLeafNamesFor(versionId)
  local cached = CARE_LEAF_NAMES_CACHE[versionId]
  if cached == nil then
    local Items = require("romdump.src.build.recipes.Items")
    cached = Items.careLeafNames({ id = versionId })
    CARE_LEAF_NAMES_CACHE[versionId] = cached
  end
  return cached
end
local CARE_REQUIRED_NAMES = careLeafNamesFor("heartgold")
for _, careLeafName in ipairs(CARE_REQUIRED_NAMES) do
  FAMILIES[careLeafName] = true
end

local FOLLOWER_INTERACTIONS_LEAF_NAME = "follower-interactions.catalog"
FAMILIES[FOLLOWER_INTERACTIONS_LEAF_NAME] = true

local ACTORS_LEAF_NAME = "actors.visuals"
FAMILIES[ACTORS_LEAF_NAME] = true

local NEW_GAME_INIT_LEAF_NAME = "new-game-init.source"
FAMILIES[NEW_GAME_INIT_LEAF_NAME] = true

local STARTUP_LOADER_LEAF_NAME = "startup-loader.visuals"
FAMILIES[STARTUP_LOADER_LEAF_NAME] = true

local INTRO_LEAF_NAMES = {
  "intro.source-facts",
  "intro.background",
  "intro.oak",
  "intro.male",
  "intro.female",
  "intro.gender-selector-tone",
  "intro.shrink_male",
  "intro.shrink_female",
  "intro.gender_male",
  "intro.gender_female",
  "intro.naming_male",
  "intro.naming_male.metadata",
  "intro.naming_female",
  "intro.naming_female.metadata",
  "intro.ball_open",
  "intro.marill_appear",
  "intro.marill",
}
for _, introLeafName in ipairs(INTRO_LEAF_NAMES) do
  FAMILIES[introLeafName] = true
end

local function introLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(INTRO_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local ENDING_LEAF_NAMES = EndingSources.leafNames()
for _, endingLeafName in ipairs(ENDING_LEAF_NAMES) do
  FAMILIES[endingLeafName] = true
end

local function endingLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(ENDING_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local STARTER_CHOICE_LEAF_NAMES = StarterChoiceSources.leafNames()
for _, starterLeafName in ipairs(STARTER_CHOICE_LEAF_NAMES) do
  FAMILIES[starterLeafName] = true
end

local function starterChoiceLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(STARTER_CHOICE_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local STARTUP_TITLE_LEAF_NAMES = StartupSources.titleLeafNames()
for _, startupTitleLeafName in ipairs(STARTUP_TITLE_LEAF_NAMES) do
  FAMILIES[startupTitleLeafName] = true
end

local function startupTitleLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(STARTUP_TITLE_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

-- Opening scenes keep the single {sceneNumber} selector family; each
-- scene's leaves are singleton families from the frozen opening
-- selections, so a request names only the selected scene's leaves.
local OpeningMovieSources = require("romdump.src.config.OpeningMovieSources")
local OPENING_SCENE_LEAF_NAMES = {}
for sceneNumber = 1, 5 do
  local names = OpeningMovieSources.leafNames(sceneNumber)
  OPENING_SCENE_LEAF_NAMES[sceneNumber] = names
  for _, openingLeafName in ipairs(names) do
    FAMILIES[openingLeafName] = true
  end
end

local function openingSceneLeafRefs(plan, selector)
  local names = OPENING_SCENE_LEAF_NAMES[selector.sceneNumber]
  assert(names ~= nil, "unknown opening-scene scene")
  local refs = {}
  for _, name in ipairs(names) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function careLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(careLeafNamesFor(plan.version.id)) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

-- Field-entry is a two-phase Lua recipe with no prerequisites beyond its
-- own leaves and no source-plan gate: banner tiles/palette leaves and
-- the source-facts leaves project the facts the emit.bundle root
-- finalizer consumes. Preview screen leaves publish no consumed
-- projection (their dimensions are the cache contract geometry), so
-- they are not required results but remain finalizer dependencies.
local FIELD_ENTRY_LEAF_NAMES = {}
local FIELD_ENTRY_REQUIRED_NAMES = {}
for style = 0, FieldEntrySources.BANNER_STYLE_COUNT - 1 do
  FIELD_ENTRY_LEAF_NAMES[#FIELD_ENTRY_LEAF_NAMES + 1] = "field-entry.banner-" .. style
  FIELD_ENTRY_REQUIRED_NAMES[#FIELD_ENTRY_REQUIRED_NAMES + 1] = "field-entry.banner-" .. style
  FIELD_ENTRY_LEAF_NAMES[#FIELD_ENTRY_LEAF_NAMES + 1] = "field-entry.banner-palette-" .. style
  FIELD_ENTRY_REQUIRED_NAMES[#FIELD_ENTRY_REQUIRED_NAMES + 1] = "field-entry.banner-palette-" .. style
end
for position = 1, #FieldEntrySources.uniqueBases() do
  FIELD_ENTRY_LEAF_NAMES[#FIELD_ENTRY_LEAF_NAMES + 1] = "field-entry.preview-" .. (position - 1)
end
for _, factLeafName in ipairs({
  "field-entry.source-facts-area",
  "field-entry.source-facts-previews-1",
  "field-entry.source-facts-previews-2",
}) do
  FIELD_ENTRY_LEAF_NAMES[#FIELD_ENTRY_LEAF_NAMES + 1] = factLeafName
  FIELD_ENTRY_REQUIRED_NAMES[#FIELD_ENTRY_REQUIRED_NAMES + 1] = factLeafName
end
for _, fieldEntryLeafName in ipairs(FIELD_ENTRY_LEAF_NAMES) do
  FAMILIES[fieldEntryLeafName] = true
end

-- Cut-in banner is a two-phase Lua recipe with no prerequisites beyond
-- its own leaves and no source-plan gate: scroll animation leaves and
-- the source-facts leaf project the facts the emit.bundle root
-- finalizer consumes. The banner screen leaf publishes no consumed
-- projection (its dimensions are the cache contract geometry), so it
-- is not a required result but remains a finalizer dependency.
local CUT_IN_BANNER_LEAF_NAMES = { "field-move-cut-in-banner.banner" }
local CUT_IN_BANNER_REQUIRED_NAMES = {}
for rowIndex = 1, #FieldMoveCutInBannerSources.SCROLL_SPRITES do
  local name = string.format("field-move-cut-in-banner.scroll-%02d", rowIndex)
  CUT_IN_BANNER_LEAF_NAMES[#CUT_IN_BANNER_LEAF_NAMES + 1] = name
  CUT_IN_BANNER_REQUIRED_NAMES[#CUT_IN_BANNER_REQUIRED_NAMES + 1] = name
end
CUT_IN_BANNER_LEAF_NAMES[#CUT_IN_BANNER_LEAF_NAMES + 1] = "field-move-cut-in-banner.source-facts"
CUT_IN_BANNER_REQUIRED_NAMES[#CUT_IN_BANNER_REQUIRED_NAMES + 1] = "field-move-cut-in-banner.source-facts"
for _, cutInBannerLeafName in ipairs(CUT_IN_BANNER_LEAF_NAMES) do
  FAMILIES[cutInBannerLeafName] = true
end

-- Field-font is a two-phase Lua recipe with no prerequisites beyond its
-- own per-font leaves and no source-plan gate: each leaf projects the
-- definition, charmap, palette and source facts the emit.bundle root
-- finalizer consumes, so every leaf is a required result.
local FIELD_FONT_LEAF_NAMES = {}
for _, fontId in ipairs(FieldFontCache.REQUIRED_FONT_IDS) do
  FIELD_FONT_LEAF_NAMES[#FIELD_FONT_LEAF_NAMES + 1] = "field-font.font-" .. fontId
end
for _, fieldFontLeafName in ipairs(FIELD_FONT_LEAF_NAMES) do
  FAMILIES[fieldFontLeafName] = true
end

local function fieldFontLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(FIELD_FONT_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

-- Field-effects is a two-phase Lua recipe with no prerequisites beyond
-- its own leaves and no source-plan gate: model, pattern, building,
-- sprite render and source-facts leaves project the facts the
-- emit.bundle root finalizer consumes. Leaf names are generated by the
-- Field recipe owner from the FieldEffects config (version-dependent
-- only for the heartgold Ho-Oh leaf screens).
local FIELD_EFFECTS_LEAF_NAMES_CACHE = {}
local function fieldEffectsLeafNamesFor(versionId)
  local cached = FIELD_EFFECTS_LEAF_NAMES_CACHE[versionId]
  if cached == nil then
    local Field = require("romdump.src.build.recipes.Field")
    cached = Field.fieldEffectsLeafNames(versionId)
    FIELD_EFFECTS_LEAF_NAMES_CACHE[versionId] = cached
  end
  return cached
end
for _, fieldEffectsVersionId in ipairs({ "heartgold", "soulsilver" }) do
  for _, fieldEffectsLeafName in ipairs(fieldEffectsLeafNamesFor(fieldEffectsVersionId)) do
    FAMILIES[fieldEffectsLeafName] = true
  end
end

local function fieldEffectsLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(fieldEffectsLeafNamesFor(plan.version.id)) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

-- Field-ui is a two-phase Lua recipe with no prerequisites beyond its
-- own leaves and no source-plan gate: screen, animation, metadata,
-- palette, message-entries, pack and source-facts leaves project the
-- facts the emit.bundle root finalizer consumes. Compose leaves
-- publish no consumed projection (their geometry is contract-fixed),
-- so they are not required results but remain finalizer dependencies.
local FIELD_UI_LEAF_NAMES = {}
local FIELD_UI_REQUIRED_NAMES = {}
local function fieldUiLeaf(name, required)
  FIELD_UI_LEAF_NAMES[#FIELD_UI_LEAF_NAMES + 1] = name
  if required then
    FIELD_UI_REQUIRED_NAMES[#FIELD_UI_REQUIRED_NAMES + 1] = name
  end
end
fieldUiLeaf("field-ui-naming-base", true)
for _, page in ipairs({ "lower", "upper", "symbols" }) do
  fieldUiLeaf("field-ui-naming-page-" .. page, false)
end
for _, name in ipairs({
  "field-ui-naming-control-upper",
  "field-ui-naming-control-lower",
  "field-ui-naming-control-symbols",
  "field-ui-naming-control-back",
  "field-ui-naming-control-ok",
  "field-ui-naming-control-backing",
  "field-ui-naming-control-upper-selected",
  "field-ui-naming-control-lower-selected",
  "field-ui-naming-control-symbols-selected",
  "field-ui-naming-slot-normal",
}) do
  fieldUiLeaf(name, true)
end
for _, name in ipairs({
  "field-ui-naming-control-back-pressed",
  "field-ui-naming-control-ok-pressed",
  "field-ui-naming-cursor-keyboard",
  "field-ui-naming-cursor-home-upper",
  "field-ui-naming-cursor-home-lower",
  "field-ui-naming-cursor-home-symbols",
  "field-ui-naming-cursor-home-back",
  "field-ui-naming-cursor-home-ok",
  "field-ui-naming-slot-selected",
  "field-ui-naming-subject-male",
  "field-ui-naming-subject-female",
  "field-ui-naming-subject-rival",
  "field-ui-naming-pokemon-gender-male",
  "field-ui-naming-pokemon-gender-female",
}) do
  fieldUiLeaf(name, true)
end
fieldUiLeaf("field-ui-naming-pokemon-subject", true)
fieldUiLeaf("field-ui-input-glyph-face-a", false)
fieldUiLeaf("field-ui-input-glyph-face-b", false)
for _, symbol in ipairs({ "x", "y", "psCross", "psCircle", "psSquare", "psTriangle" }) do
  fieldUiLeaf("field-ui-input-glyph-symbol-" .. symbol, false)
end
for _, key in ipairs({ "keyTab", "keyEscape", "keyReturn", "keyY", "keyU" }) do
  fieldUiLeaf("field-ui-input-glyph-key-" .. key, false)
end
fieldUiLeaf("field-ui-input-glyphs", false)
fieldUiLeaf("field-ui-start-menu-main", true)
fieldUiLeaf("field-ui-start-menu-sub", true)
for _, name in ipairs({
  "field-ui-start-menu-caller-bubble-left",
  "field-ui-start-menu-caller-bubble-right",
  "field-ui-start-menu-caller-bubble-top",
  "field-ui-start-menu-caller-bubble-bottom",
}) do
  fieldUiLeaf(name, false)
end
fieldUiLeaf("field-ui-start-menu-caller-bubble", false)
fieldUiLeaf("field-ui-start-menu-caller-bubble-palette", true)
do
  local spriteRowIndex = 0
  for _, row in ipairs(FieldUiAssets.startMenu.iconRows) do
    if row.art == "sprite" then
      spriteRowIndex = spriteRowIndex + 1
      local variants = { "normal", "selected" }
      if row.femaleChar then
        variants[#variants + 1] = "female-normal"
        variants[#variants + 1] = "female-selected"
      end
      for _, suffix in ipairs(variants) do
        fieldUiLeaf("field-ui-start-menu-icon-" .. spriteRowIndex .. "-" .. suffix, true)
      end
    end
  end
  for _, suffix in ipairs({ "button-off", "button-on", "indicator-off", "indicator-on" }) do
    fieldUiLeaf("field-ui-start-menu-shoes-" .. suffix, true)
  end
  for tabIndex = 1, #FieldUiAssets.startMenu.registeredItems do
    fieldUiLeaf("field-ui-start-menu-icon-tab-" .. tabIndex, true)
  end
end
fieldUiLeaf("field-ui-start-menu-icon-palette", false)
fieldUiLeaf("field-ui-start-menu-icon-shake-metadata", true)
fieldUiLeaf("field-ui-start-menu-icons", true)
fieldUiLeaf("field-ui-start-menu-ringing", true)
fieldUiLeaf("field-ui-signpost-tiles", false)
fieldUiLeaf("field-ui-signpost-wayfinding", false)
fieldUiLeaf("field-ui-signpost-palette", true)
fieldUiLeaf("field-ui-dialogue-frame-tiles", false)
fieldUiLeaf("field-ui-dialogue-continue-cursor", false)
for frame = 0, FieldUiAssets.dialogueFrames.frameCount - 1 do
  fieldUiLeaf("field-ui-dialogue-frame-palette-" .. frame, true)
end
fieldUiLeaf("field-ui-dialogue-standard-palette", true)
fieldUiLeaf("field-ui-trainer-card", true)
for _, suffix in ipairs({ "yes-normal", "yes-selected", "no-normal", "no-selected" }) do
  fieldUiLeaf("field-ui-yes-no-" .. suffix, true)
end
fieldUiLeaf("field-ui-options-selection-overlay", false)
fieldUiLeaf("field-ui-options-header-background", true)
fieldUiLeaf("field-ui-options-footer-background", true)
fieldUiLeaf("field-ui-options-preview-background", true)
for _, plate in ipairs({ "odd", "even", "frame" }) do
  local rowCount = plate == "frame" and 9 or 3
  for rowIndex = 1, rowCount do
    fieldUiLeaf("field-ui-options-row-" .. plate .. "-row-" .. rowIndex, false)
  end
  fieldUiLeaf("field-ui-options-row-" .. plate .. "-stack", false)
  fieldUiLeaf("field-ui-options-row-" .. plate, false)
end
fieldUiLeaf("field-ui-options-chrome-resdat", false)
for slot = 0, 9 do
  fieldUiLeaf("field-ui-options-chrome-seq-" .. slot, true)
end
fieldUiLeaf("field-ui-options-chrome", true)
fieldUiLeaf("field-ui-options-labels", true)
for _, group in ipairs({
  "naming",
  "start-menu",
  "dialogue",
  "signposts",
  "trainer",
  "yes-no",
  "options",
  "input-glyphs",
}) do
  fieldUiLeaf("field-ui-source-facts-" .. group, true)
end
for _, fieldUiLeafName in ipairs(FIELD_UI_LEAF_NAMES) do
  FAMILIES[fieldUiLeafName] = true
end

local function fieldUiLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(FIELD_UI_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function fieldUiRequiredRef(plan, name)
  return plan:reference(name)
end

-- Battle trainer pictures are demand-scoped singleton recipes: the
-- battle-trainer-picture emit.bundle root keeps its
-- {side, classKey} selector, and each selected picture's frames/palette
-- leaves are singleton families generated by the Battle recipe owner
-- from the same frozen class tables. Leaf names are version-independent
-- identities.
local TRAINER_PICTURE_ROWS_CACHE = nil
local function trainerPictureRows()
  if TRAINER_PICTURE_ROWS_CACHE == nil then
    local Battle = require("romdump.src.build.recipes.Battle")
    TRAINER_PICTURE_ROWS_CACHE = Battle.trainerPictureClassRows()
  end
  return TRAINER_PICTURE_ROWS_CACHE
end
for _, trainerPictureRow in ipairs(trainerPictureRows()) do
  FAMILIES[trainerPictureRow.framesFamily] = true
  FAMILIES[trainerPictureRow.paletteFamily] = true
end

local function trainerPictureLeafRefs(plan, selector)
  local found
  for _, row in ipairs(trainerPictureRows()) do
    if row.side == selector.side and row.classKey == selector.classKey then
      found = row
      break
    end
  end
  assert(found ~= nil, "unknown battle-trainer-picture class")
  return plan:reference(found.framesFamily), plan:reference(found.paletteFamily)
end

-- Battle balls follow the same demand-scoped singleton shape: the
-- battle-ball emit.bundle root keeps its {itemKey} selector, and each
-- selected ball's throw/opening/palette (plus particle) leaves and the
-- shared fade-color leaf are singleton families generated by the
-- Battle recipe owner from the same frozen ball tables.
local BALL_ROWS_CACHE = nil
local function ballRows()
  if BALL_ROWS_CACHE == nil then
    local Battle = require("romdump.src.build.recipes.Battle")
    BALL_ROWS_CACHE = Battle.ballRows()
  end
  return BALL_ROWS_CACHE
end
for _, ballRow in ipairs(ballRows()) do
  FAMILIES[ballRow.throwFamily] = true
  FAMILIES[ballRow.openingFamily] = true
  FAMILIES[ballRow.paletteFamily] = true
  if ballRow.represented then
    FAMILIES[ballRow.sealFamily] = true
    FAMILIES[ballRow.burstFamily] = true
    FAMILIES[ballRow.genericFamily] = true
  end
end
FAMILIES["battle-ball.fade-colors"] = true

local function ballLeafRefs(plan, selector)
  local found
  for _, row in ipairs(ballRows()) do
    if row.itemKey == selector.itemKey then
      found = row
      break
    end
  end
  assert(found ~= nil, "unknown battle-ball item")
  local refs = {
    plan:reference(found.throwFamily),
    plan:reference(found.openingFamily),
    plan:reference(found.paletteFamily),
    plan:reference("battle-ball.fade-colors"),
  }
  if found.represented then
    refs[#refs + 1] = plan:reference(found.sealFamily)
    refs[#refs + 1] = plan:reference(found.burstFamily)
    refs[#refs + 1] = plan:reference(found.genericFamily)
  end
  return refs
end

-- Battle evolution follows the demand-scoped singleton shape: the
-- battle-evolution emit.bundle root keeps its {} selector, and its
-- generic leaves are singleton families generated by the Battle recipe
-- owner from the frozen EVOLUTION_* tables.
local EVOLUTION_LEAF_NAMES_CACHE = nil
local function evolutionLeafNames()
  if EVOLUTION_LEAF_NAMES_CACHE == nil then
    local Battle = require("romdump.src.build.recipes.Battle")
    EVOLUTION_LEAF_NAMES_CACHE = Battle.EVOLUTION_LEAF_NAMES
  end
  return EVOLUTION_LEAF_NAMES_CACHE
end
for _, evolutionLeafName in ipairs(evolutionLeafNames()) do
  FAMILIES[evolutionLeafName] = true
end

FAMILIES["battle-scene.program"] = true

local function battleSceneLeafRefs(plan, selector)
  local BattlePresentationSources = require("romdump.src.config.BattlePresentationSources")
  assert(BattlePresentationSources.validateSceneKey(selector.sceneKey), "unknown battle-scene key")
  return {
    plan:reference("battle-presentation"),
    plan:reference("battle-scene.program", { sceneKey = selector.sceneKey }),
  }
end

FAMILIES["battle-effect.program"] = true

local function battleEffectLeafRefs(plan, selector)
  local BattleAnimationSources = require("romdump.src.config.BattleAnimationSources")
  assert(BattleAnimationSources.resolveSemanticRoute(selector.effectKey) ~= nil, "unknown battle-effect key")
  return {
    plan:reference("battle-presentation"),
    plan:reference("battle-effect.program", { effectKey = selector.effectKey }),
  }
end

local function battleGlobalLeafNames()
  local BattleGlobal = require("romdump.src.build.recipes.BattleGlobal")
  return BattleGlobal.leafNames()
end

for _, battleGlobalLeafName in ipairs(battleGlobalLeafNames()) do
  FAMILIES[battleGlobalLeafName] = true
end

local function battleGlobalLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(battleGlobalLeafNames()) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function evolutionLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(evolutionLeafNames()) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

-- Every scene a battle can start in: the background's own terrain, any
-- terrain the player can stand on, and night only where the sky shows.
local STANDING_TERRAINS = { "ice", "grass", "sand", "snow", "great_marsh", "cave", "water" }
local BACKGROUND_TERRAINS = {
  general = "plain",
  ocean = "water",
  city = "building",
  forest = "grass",
  building_1 = "building",
  building_2 = "building",
  building_3 = "building",
  cave_1 = "cave",
  cave_2 = "cave",
  cave_3 = "cave",
}

---@return string[]
local function battleSceneKeys()
  local BattlePresentationSources = require("romdump.src.config.BattlePresentationSources")
  local keys = {}
  for index, background in ipairs(BattlePresentationSources.BACKGROUNDS) do
    local terrains = { BACKGROUND_TERRAINS[background] or background }
    for _, terrain in ipairs(STANDING_TERRAINS) do
      if terrain ~= terrains[1] then
        terrains[#terrains + 1] = terrain
      end
    end
    local outdoor = index <= BattlePresentationSources.OUTDOOR_BACKGROUNDS
    for _, terrain in ipairs(terrains) do
      for _, time in ipairs(outdoor and BattlePresentationSources.TIMES or { "day" }) do
        keys[#keys + 1] = BattlePresentationSources.sceneKey(background, terrain, time)
      end
    end
  end
  return keys
end

local COMPLETE_STATIC = {
  "world-catalog",
  "field-cell-index",
  "field-camera",
  "field-weather",
  "field-effects",
  "field-emotes",
  "field-ui",
  "field-ui-start-menu-main",
  "field-ui-start-menu-sub",
  "field-ui-start-menu-icons",
  "field-ui-start-menu-ringing",
  "field-ui-start-menu-caller-bubble",
  "field-ui-trainer-card",
  "field-ui-yes-no-yes-normal",
  "field-ui-yes-no-yes-selected",
  "field-ui-yes-no-no-normal",
  "field-ui-yes-no-no-selected",
  "field-ui-signpost-tiles",
  "field-ui-signpost-wayfinding",
  "field-ui-dialogue-frame-tiles",
  "field-ui-dialogue-continue-cursor",
  "field-ui-naming-page-lower",
  "field-ui-naming-page-upper",
  "field-ui-naming-page-symbols",
  "field-ui-naming-control-upper",
  "field-ui-naming-control-lower",
  "field-ui-naming-control-symbols",
  "field-ui-naming-control-back",
  "field-ui-naming-control-ok",
  "field-ui-naming-control-backing",
  "field-ui-naming-control-upper-selected",
  "field-ui-naming-control-lower-selected",
  "field-ui-naming-control-symbols-selected",
  "field-ui-naming-slot-normal",
  "field-ui-naming-control-back-pressed",
  "field-ui-naming-control-ok-pressed",
  "field-ui-naming-cursor-keyboard",
  "field-ui-naming-cursor-home-upper",
  "field-ui-naming-cursor-home-lower",
  "field-ui-naming-cursor-home-symbols",
  "field-ui-naming-cursor-home-back",
  "field-ui-naming-cursor-home-ok",
  "field-ui-naming-slot-selected",
  "field-ui-naming-subject-male",
  "field-ui-naming-subject-female",
  "field-ui-naming-subject-rival",
  "field-ui-naming-pokemon-gender-male",
  "field-ui-naming-pokemon-gender-female",
  "field-ui-naming-pokemon-subject",
  "field-ui-input-glyphs",
  "field-ui-options-selection-overlay",
  "field-ui-options-header-background",
  "field-ui-options-footer-background",
  "field-ui-options-preview-background",
  "field-ui-options-row-odd",
  "field-ui-options-row-even",
  "field-ui-options-row-frame",
  "field-ui-options-chrome",
  "field-ui-options-labels",
  "field-entry",
  "field-move-cut-in-banner",
  "field-font",
  "intro",
  "new-game-init",
  "actors",
  "starter-choice",
  "items",
  "follower-interactions",
  "bag",
  "move-icons",
  "apricorn-box",
  "ending",
  "party",
  "pc",
  "pokegear",
  "pokedex-data",
  "pokedex",
  "easy-chat-data",
  "easy-chat",
  "mart",
  "bank",
  "summary",
  "spawns",
  "mon-catalog",
  "mon-layout",
  "mon-summary",
  "pokemon-care",
  "audio-catalog",
  "startup-loader",
  "startup-title",
  "opening-scene:1",
  "opening-scene:2",
  "opening-scene:3",
  "opening-scene:4",
  "opening-scene:5",
  "safari-area-customizer",
  "safari-decoration",
  "safari-object-models",
  "voltorb-flip",
  "berry-pots",
  "alph-inscription",
  "alph-puzzle",
  "unown-report",
  "bug-contest-swap",
  "pokewalker",
  "battle-data",
  "trainers",
  "encounters",
  "battle-presentation",
  "battle-evolution",
  "message-summary",
  "audio-summary",
  "script-summary",
}

local FIELD_RUNTIME = {
  "world-catalog",
  "field-cell-index",
  "field-camera",
  "field-weather",
  "field-effects",
  "field-emotes",
  "field-ui",
  "field-ui-start-menu-main",
  "field-ui-start-menu-sub",
  "field-ui-start-menu-icons",
  "field-ui-start-menu-ringing",
  "field-ui-start-menu-caller-bubble",
  "field-ui-trainer-card",
  "field-ui-yes-no-yes-normal",
  "field-ui-yes-no-yes-selected",
  "field-ui-yes-no-no-normal",
  "field-ui-yes-no-no-selected",
  "field-ui-signpost-tiles",
  "field-ui-signpost-wayfinding",
  "field-ui-dialogue-frame-tiles",
  "field-ui-dialogue-continue-cursor",
  "field-ui-naming-page-lower",
  "field-ui-naming-page-upper",
  "field-ui-naming-page-symbols",
  "field-ui-naming-control-upper",
  "field-ui-naming-control-lower",
  "field-ui-naming-control-symbols",
  "field-ui-naming-control-back",
  "field-ui-naming-control-ok",
  "field-ui-naming-control-backing",
  "field-ui-naming-control-upper-selected",
  "field-ui-naming-control-lower-selected",
  "field-ui-naming-control-symbols-selected",
  "field-ui-naming-slot-normal",
  "field-ui-naming-control-back-pressed",
  "field-ui-naming-control-ok-pressed",
  "field-ui-naming-cursor-keyboard",
  "field-ui-naming-cursor-home-upper",
  "field-ui-naming-cursor-home-lower",
  "field-ui-naming-cursor-home-symbols",
  "field-ui-naming-cursor-home-back",
  "field-ui-naming-cursor-home-ok",
  "field-ui-naming-slot-selected",
  "field-ui-naming-subject-male",
  "field-ui-naming-subject-female",
  "field-ui-naming-subject-rival",
  "field-ui-naming-pokemon-gender-male",
  "field-ui-naming-pokemon-gender-female",
  "field-ui-naming-pokemon-subject",
  "field-ui-input-glyphs",
  "field-ui-options-selection-overlay",
  "field-ui-options-header-background",
  "field-ui-options-footer-background",
  "field-ui-options-preview-background",
  "field-ui-options-row-odd",
  "field-ui-options-row-even",
  "field-ui-options-row-frame",
  "field-ui-options-chrome",
  "field-ui-options-labels",
  "field-entry",
  "field-move-cut-in-banner",
  "field-font",
  "actors",
  "mon-catalog",
  "pokemon-care",
  "mon-layout",
  "items",
  "follower-interactions",
  "battle-data",
  "trainers",
  "encounters",
  "bag",
  "move-icons",
  "apricorn-box",
  "party",
  "pc",
  "pokegear",
  "pokedex-data",
  "easy-chat-data",
  "mart",
  "bank",
  "summary",
  "spawns",
  "starter-choice",
  "message-bank:196",
  "message-bank:40",
  "message-bank:46",
  "message-bank:265",
  "message-bank:279",
  "message-bank:202",
  "message-bank:723",
  "message-bank:730",
  "message-bank:731",
  "message-bank:738",
  "audio-bank:750",
  "audio-bank:700",
  "audio-bank:758",
  "audio-catalog",
  "script-summary",
}

local MART_AUDIO_SEQUENCES = { "SEQ_SE_DP_SELECT", "SEQ_SE_GS_GEARCANCEL", "SEQ_SE_DP_BAG_004", 1603 }

local EASY_CHAT_AUDIO_SEQUENCES = { "SEQ_SE_DP_SELECT", "SEQ_SE_DP_BUTTON9", "SEQ_SE_DP_CUSTOM06" }

local function easyChatPrerequisiteRefs(plan)
  -- The presentation scope waits for the data root fact plus the
  -- shared field UI/font families, and its fixed editor cues resolve
  -- through the adopted audio index to their banks (baseline edges).
  local source = assert(plan.adopted["source-plan"], "easy-chat source inventory is not adopted")
  local banks, seen = {}, {}
  for _, reference in ipairs(EASY_CHAT_AUDIO_SEQUENCES) do
    local found
    for _, record in ipairs(source.audioSequences) do
      if record.sequenceId == reference or record.symbol == reference then
        found = record
        break
      end
    end
    assert(found ~= nil, "easy-chat audio reference has no adopted sequence: " .. tostring(reference))
    if not seen[found.bankId] then
      seen[found.bankId] = true
      banks[#banks + 1] = found.bankId
    end
  end
  table.sort(banks)
  local refs = {
    plan:reference("easy-chat-data"),
    plan:reference("field-ui"),
    plan:reference("field-font"),
    plan:reference("audio-catalog"),
  }
  for _, bankId in ipairs(banks) do
    refs[#refs + 1] = plan:reference("audio-bank", { bankId = bankId })
  end
  return refs
end

local function martPrerequisiteRefs(plan)
  -- The mart catalog references the item catalog, and its feedback
  -- sounds resolve through the adopted audio index to their banks.
  local source = assert(plan.adopted["source-plan"], "mart source inventory is not adopted")
  local banks, seen = {}, {}
  for _, reference in ipairs(MART_AUDIO_SEQUENCES) do
    local found
    for _, record in ipairs(source.audioSequences) do
      if record.sequenceId == reference or record.symbol == reference then
        found = record
        break
      end
    end
    assert(found ~= nil, "mart audio reference has no adopted sequence: " .. tostring(reference))
    if not seen[found.bankId] then
      seen[found.bankId] = true
      banks[#banks + 1] = found.bankId
    end
  end
  table.sort(banks)
  local refs = { plan:reference("items"), plan:reference("audio-catalog") }
  for _, bankId in ipairs(banks) do
    refs[#refs + 1] = plan:reference("audio-bank", { bankId = bankId })
  end
  return refs
end

-- Bag is a two-phase Lua recipe with deps None (no source-plan gate):
-- leaf families render the pane/sprite surfaces and project the facts
-- (sizes, visuals, clip timing, message words, source hashes, hero
-- descriptors) the emit.bundle root finalizer consumes. Every leaf
-- publishes a consumed projection, so every leaf is a required result.
local BAG_LEAF_NAMES = {}
for _, spec in ipairs(BagSources.screenRoles) do
  if spec.upper then
    BAG_LEAF_NAMES[#BAG_LEAF_NAMES + 1] = "bag." .. spec.role
  end
end
for _, state in ipairs(BagSources.hero.states) do
  local pocket = state.pocket
  BAG_LEAF_NAMES[#BAG_LEAF_NAMES + 1] = "bag.overlay-sale-" .. pocket
  BAG_LEAF_NAMES[#BAG_LEAF_NAMES + 1] = "bag.overlay-action-" .. pocket
  BAG_LEAF_NAMES[#BAG_LEAF_NAMES + 1] = "bag.overlay-quantity-" .. pocket
  for count = 0, 4 do
    BAG_LEAF_NAMES[#BAG_LEAF_NAMES + 1] = "bag.move-" .. pocket .. "-" .. count
  end
  BAG_LEAF_NAMES[#BAG_LEAF_NAMES + 1] = "bag.move-marker-" .. pocket .. "-low"
  BAG_LEAF_NAMES[#BAG_LEAF_NAMES + 1] = "bag.move-marker-" .. pocket .. "-high"
  BAG_LEAF_NAMES[#BAG_LEAF_NAMES + 1] = "bag.browse-base-" .. pocket
  for row = 0, 2 do
    BAG_LEAF_NAMES[#BAG_LEAF_NAMES + 1] = "bag.browse-row-" .. pocket .. "-" .. row
  end
  BAG_LEAF_NAMES[#BAG_LEAF_NAMES + 1] = "bag.tabs-" .. pocket
  if pocket == "items" or pocket == "berries" then
    BAG_LEAF_NAMES[#BAG_LEAF_NAMES + 1] = "bag.tabs-single-" .. pocket
  end
end
for _, name in ipairs({
  "bag.sprite-action-face",
  "bag.sprite-quantity-confirm",
  "bag.sprite-quantity-cancel",
  "bag.sprite-focus-tabs",
  "bag.sprite-focus-items",
  "bag.sprite-focus-cancel",
  "bag.sprite-focus-actions",
  "bag.sprite-action-face-selected",
  "bag.sprite-cancel-face-selected-base",
  "bag.sprite-cancel-face-selected",
  "bag.sprite-quantity-confirm-selected",
  "bag.sprite-quantity-cancel-selected",
  "bag.sprite-move-cursor-original",
  "bag.sprite-move-cursor-candidate",
  "bag.sprite-quantity-increment-normal",
  "bag.sprite-quantity-increment-pressed",
  "bag.sprite-quantity-decrement-normal",
  "bag.sprite-quantity-decrement-pressed",
  "bag.clip-selection-entry",
  "bag.clip-move-unchanged",
  "bag.clip-move-changed",
  "bag.animation-metadata",
  "bag.registration-slot-1",
  "bag.registration-slot-2",
  "bag.messages",
  "bag.messages-40",
  "bag.source-facts",
  "bag.hero-male",
  "bag.hero-female",
}) do
  BAG_LEAF_NAMES[#BAG_LEAF_NAMES + 1] = name
end
local BAG_REQUIRED_NAMES = BAG_LEAF_NAMES
for _, bagLeafName in ipairs(BAG_LEAF_NAMES) do
  FAMILIES[bagLeafName] = true
end

local function bagLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(BAG_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

-- PC is a two-phase Lua recipe: screen/tile leaves publish no consumed
-- projection (sizes ride the metrics leaf and static tile geometry), so
-- only the projecting leaves are required results; every leaf remains a
-- finalizer dependency. The baseline field-font/items/mon-catalog plan
-- edges are preserved exactly and there is no source-plan gate.
local PC_LEAF_NAMES = {}
local PC_REQUIRED_NAMES = {}
local function pcLeaf(name, required)
  PC_LEAF_NAMES[#PC_LEAF_NAMES + 1] = name
  if required then
    PC_REQUIRED_NAMES[#PC_REQUIRED_NAMES + 1] = name
  end
end
for _, role in ipairs(PcSources.storageUiRoles) do
  pcLeaf("pc.screen-storage-" .. role, false)
end
pcLeaf("pc.screen-storage-base", false)
for _, wallpaperId in ipairs(PcSources.wallpaperIds) do
  pcLeaf("pc.screen-wallpaper-" .. wallpaperId, false)
end
for _, stationeryType in ipairs(PcSources.stationeryTypes) do
  pcLeaf("pc.screen-stationery-" .. stationeryType, false)
end
pcLeaf("pc.screen-mailbox-main", false)
for _, role in ipairs(PcSources.mailboxLoaderRoles.ov103_021ECC1C) do
  if role.screen ~= nil and role.palette ~= nil and role.role ~= PcSources.mailboxBackground.role then
    pcLeaf("pc.screen-mailbox-" .. role.role, false)
  end
end
for _, button in ipairs(PcSources.storageYesNo.buttons) do
  pcLeaf("pc.screen-yesno-" .. button.key, false)
end
for _, background in ipairs(PcSources.photoAlbumBackgrounds) do
  pcLeaf("pc.screen-photo-" .. background.role, false)
end
pcLeaf("pc.screen-photo-capture-viewfinder", true)
pcLeaf("pc.screen-photo-viewer", true)
pcLeaf("pc.photo-icon-blank", true)
for _, pcIconId in ipairs({ 0, 1, 4, 5, 6, 7, 8, 9 }) do
  pcLeaf("pc.photo-icon-" .. pcIconId, true)
end
for page = 0, 2 do
  pcLeaf("pc.photo-pageart-" .. page, true)
end
pcLeaf("pc.screen-photo-capture-idle-choice", true)
pcLeaf("pc.photo-data", true)
for _, pair in ipairs({
  { mapId = 51, param = 294 },
  { mapId = 52, param = 32 },
  { mapId = 56, param = 246 },
  { mapId = 59, param = 252 },
  { mapId = 59, param = 253 },
  { mapId = 67, param = 22 },
  { mapId = 75, param = 90 },
  { mapId = 199, param = 131 },
  { mapId = 280, param = 184 },
}) do
  pcLeaf("pc.photo-prop-" .. pair.mapId .. "-" .. pair.param, true)
end
pcLeaf("pc.metrics-screens", true)
for _, styleName in ipairs(sortedKeysOf(PcSources.storageWindowFrames.styles)) do
  for bank = 0, PcSources.storageWindowFrames.paletteBankCount - 1 do
    pcLeaf("pc.tiles-window-frame-" .. styleName .. "-" .. bank, false)
  end
end
for _, role in ipairs(sortedKeysOf(PcSources.storageInfoGlyphs.tiles)) do
  pcLeaf("pc.tiles-info-" .. role, false)
end
for bit = 0, PcSources.storagePanelMarkings.count - 1 do
  pcLeaf("pc.tiles-panel-marking-" .. bit .. "-clear", false)
  pcLeaf("pc.tiles-panel-marking-" .. bit .. "-set", false)
end
for bit = 0, PcSources.storageMarkings.count - 1 do
  pcLeaf("pc.tiles-marking-" .. bit .. "-clear", false)
  pcLeaf("pc.tiles-marking-" .. bit .. "-set", false)
end
for _, roleName in ipairs(PcSources.storagePlateRoleOrder) do
  for _, part in ipairs({ "left", "middle", "right" }) do
    pcLeaf("pc.tiles-plate-" .. roleName .. "-" .. part, true)
  end
end
pcLeaf("pc.tiles-wallpaper-gap", true)
for logicalId = 0, PcSources.storageWallpaperSwatches.count - 1 do
  pcLeaf("pc.box-thumbnail-" .. logicalId, false)
  pcLeaf("pc.swatch-art-" .. logicalId, true)
end
pcLeaf("pc.box-thumbnail-locked", false)
pcLeaf("pc.swatch-art-locked", true)
for _, side in ipairs(sortedKeysOf(PcSources.storageArrows.animations)) do
  pcLeaf("pc.sprite-arrow-" .. side, true)
end
for _, role in ipairs(sortedKeysOf(PcSources.storageTrayAnimations)) do
  pcLeaf("pc.sprite-tray-" .. role, true)
end
for _, pose in ipairs(sortedKeysOf(PcSources.storageCursorAnimations)) do
  pcLeaf("pc.sprite-cursor-" .. pose, true)
end
-- Mailbox sprite templates reference animations 0..5 (cursor 4/5, page
-- arrows 0/1, static quit target 2, undrawn 3); all are compiled.
for animationId = 0, 5 do
  pcLeaf("pc.mailbox-animation-" .. animationId, true)
end
for animationId = 0, PcSources.photoAlbumExpectations.animationCount - 1 do
  pcLeaf("pc.photo-animation-" .. animationId, true)
end
for _, stationeryType in ipairs(PcSources.stationeryTypes) do
  pcLeaf("pc.stationery-write-bg-" .. stationeryType, false)
  pcLeaf("pc.stationery-backdrop-" .. stationeryType, true)
  pcLeaf("pc.stationery-highlights-" .. stationeryType, true)
end
pcLeaf("pc.palette-labels-member4", true)
pcLeaf("pc.palette-labels-member65", true)
pcLeaf("pc.palette-labels-member69", true)
pcLeaf("pc.palette-item-panel-fill", true)
for _, wallpaperId in ipairs(PcSources.wallpaperIds) do
  pcLeaf("pc.palette-wallpaper-name-" .. wallpaperId, true)
end
pcLeaf("pc.palette-swatches", true)
pcLeaf("pc.palette-thumbnail-dots", true)
pcLeaf("pc.palette-list-menu", true)
pcLeaf("pc.list-menu-tiles", true)
do
  local bankIds = {
    PcSources.mailText.albumBank,
    PcSources.mailText.landmarkBank,
    PcSources.mailText.storageBanks[1],
    PcSources.mailText.storageBanks[2],
    PcSources.mailText.mailboxBank,
    PcSources.mailText.mailViewBank,
    PcSources.mailText.partyMailBank,
  }
  table.sort(bankIds)
  for _, bankId in ipairs(bankIds) do
    pcLeaf("pc.messages-" .. bankId, true)
  end
end
for _, key in ipairs({ "storage", "mailbox", "stationery", "photoAlbum", "font", "touch_subwindow" }) do
  pcLeaf("pc.source-facts-" .. key, true)
end
pcLeaf("pc.source-facts-messages", true)
pcLeaf("pc.source-facts-list-menu", true)
for _, pcLeafName in ipairs(PC_LEAF_NAMES) do
  FAMILIES[pcLeafName] = true
end

local function pcLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(PC_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function pcPrerequisiteRefs(plan)
  return {
    plan:reference("field-font"),
    plan:reference("items"),
    plan:reference("mon-catalog"),
  }
end

-- Pokégear is a two-phase Lua recipe: screen leaves publish no
-- consumed projection (sizes ride the per-archive metrics leaves), so
-- only the projecting leaves are required results; every leaf remains
-- a finalizer dependency. There are no baseline plan edges and no
-- source-plan gate.
local POKEGEAR_LEAF_NAMES = {}
local POKEGEAR_REQUIRED_NAMES = {}
local function pokegearLeaf(name, required)
  POKEGEAR_LEAF_NAMES[#POKEGEAR_LEAF_NAMES + 1] = name
  if required then
    POKEGEAR_REQUIRED_NAMES[#POKEGEAR_REQUIRED_NAMES + 1] = name
  end
end
local POKEGEAR_SCREEN_ROLES = {
  "shell-foreground",
  "shell-information",
  "configure-foreground",
  "configure-patch",
  "phone-foreground",
  "phone-upper",
  "phone-foreground-dim",
  "phone-foreground-dim-choice",
  "phone-dim-shell-foreground",
  "radio-main",
  "radio-second",
  "radio-upper",
  "map-foreground",
}
for _, skin in ipairs(PokegearSources.skins) do
  for _, role in ipairs(POKEGEAR_SCREEN_ROLES) do
    pokegearLeaf("pokegear.screen-" .. role .. "-skin" .. skin, false)
  end
  for _, plane in ipairs(PokegearSources.mapPlanes) do
    pokegearLeaf("pokegear.screen-map-" .. plane.role .. "-skin" .. skin, false)
  end
end
for _, role in ipairs(PokegearSources.flyRoleOrder) do
  pokegearLeaf("pokegear.screen-fly-" .. role, false)
end
for _, archiveKey in ipairs({ "shell", "map", "configure", "phone", "radio" }) do
  pokegearLeaf("pokegear.metrics-" .. archiveKey, true)
end
for _, skin in ipairs(PokegearSources.skins) do
  pokegearLeaf("pokegear.palette-phone-list-skin" .. skin, true)
  pokegearLeaf("pokegear.palette-phone-tooltip-skin" .. skin, true)
  pokegearLeaf("pokegear.palette-phone-window-skin" .. skin, true)
  pokegearLeaf("pokegear.palette-map-text-upper-skin" .. skin, true)
  pokegearLeaf("pokegear.palette-map-text-lower-skin" .. skin, true)
end
pokegearLeaf("pokegear.palette-fly-text-upper", true)
pokegearLeaf("pokegear.palette-fly-text-lower", true)
pokegearLeaf("pokegear.palette-map-word", true)
pokegearLeaf("pokegear.palette-fly-menu", true)
pokegearLeaf("pokegear.tiles-fly-menu", true)
for _, setName in ipairs(PokegearSources.mapSpriteOrder) do
  pokegearLeaf("pokegear.animation-map-sprite-" .. setName, true)
end
for _, setName in ipairs(PokegearSources.configureSpriteOrder) do
  pokegearLeaf("pokegear.animation-configure-sprite-" .. setName, true)
end
for _, setName in ipairs(PokegearSources.phoneSpriteOrder) do
  pokegearLeaf("pokegear.animation-phone-sprite-" .. setName, true)
  pokegearLeaf("pokegear.animation-phone-sprite-dim-" .. setName, true)
end
pokegearLeaf("pokegear.animation-shell-cursor-flat", true)
for _, skin in ipairs(PokegearSources.skins) do
  pokegearLeaf("pokegear.animation-shell-cursor-skin" .. skin, true)
end
for _, archiveKey in ipairs({ "shell", "map", "configure", "phone", "radio" }) do
  pokegearLeaf("pokegear.source-facts-" .. archiveKey, true)
end
pokegearLeaf("pokegear.source-facts-sprites", true)
pokegearLeaf("pokegear.source-facts-phonebook", true)
pokegearLeaf("pokegear.phonebook", true)
for _, setName in ipairs(PokegearSources.spriteBindingOrder) do
  pokegearLeaf("pokegear.resdat-" .. setName, true)
end
for _, pokegearLeafName in ipairs(POKEGEAR_LEAF_NAMES) do
  FAMILIES[pokegearLeafName] = true
end

local function pokegearLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(POKEGEAR_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function martLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(MART_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local PARTY_AUDIO_SEQUENCES = {
  "SEQ_SE_DP_POKELIST_001",
  "SEQ_SE_GS_GEARCANCEL",
  "SEQ_SE_DP_SELECT",
  "SEQ_SE_DP_CUSTOM06",
  "SEQ_SE_DP_KAIFUKU",
}

local function partyLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(PARTY_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function voltorbFlipLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(VOLTORB_FLIP_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function unownReportLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(UNOWN_REPORT_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function pokewalkerLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(POKEWALKER_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function safariObjectModelLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(SAFARI_OBJECT_MODEL_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function bugContestSwapLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(BUG_CONTEST_SWAP_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function berryPotsLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(BERRY_POTS_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function alphPuzzleLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(ALPH_PUZZLE_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function safariAreaCustomizerLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(SAFARI_AREA_CUSTOMIZER_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function safariDecorationLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(SAFARI_DECORATION_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function alphInscriptionLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(ALPH_INSCRIPTION_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function bankLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(BANK_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function bankSpriteRefs(plan)
  local refs = {}
  for _, name in ipairs(BANK_SPRITE_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function fieldEntryLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(FIELD_ENTRY_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function cutInBannerLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(CUT_IN_BANNER_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function moveIconsLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(MOVE_ICON_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function apricornLeafRefs(plan)
  local refs = {}
  for _, name in ipairs(APRICORN_LEAF_NAMES) do
    refs[#refs + 1] = plan:reference(name)
  end
  return refs
end

local function apricornPrerequisiteRefs(plan)
  -- Labels resolve through bank 21 while the confirm plural names
  -- resolve through the item plural bank 224.
  return {
    plan:reference("message-bank", { bankId = ApricornBoxSources.messages.bankId }),
    plan:reference("message-bank", { bankId = ItemSources.messageBanks.namePlural }),
  }
end

local function partyPrerequisiteRefs(plan)
  -- Baseline dependenciesParty resolves its feedback sequences through
  -- the adopted audio index and silently skips symbols the adopted
  -- inventory does not carry.
  local source = assert(plan.adopted["source-plan"], "party source inventory is not adopted")
  local banks, seen = {}, {}
  for _, reference in ipairs(PARTY_AUDIO_SEQUENCES) do
    local found
    for _, record in ipairs(source.audioSequences) do
      if record.symbol == reference then
        found = record
        break
      end
    end
    if found ~= nil and not seen[found.bankId] then
      seen[found.bankId] = true
      banks[#banks + 1] = found.bankId
    end
  end
  table.sort(banks)
  local refs = { plan:reference("audio-catalog") }
  for _, bankId in ipairs(banks) do
    refs[#refs + 1] = plan:reference("audio-bank", { bankId = bankId })
  end
  return refs
end

-- Forced-rebuild omit construction: the root plus its own configured
-- presentation leaves, never shared prerequisites (mon/item/message/
-- domain roots and the prerequisite builders above stay out). Native
-- reverse-dependent pruning handles any other root depending on an
-- omitted leaf. Roots without presentation leaves omit only themselves.
local function forcedRebuildRefs(plan, ref)
  local rootRef = plan:reference(ref.family, ref.selector)
  local family, selector = rootRef.family, rootRef.selector
  local leaves = {}
  if family == "summary" then
    leaves = summaryLeafRefs(plan)
  elseif family == "mart" then
    leaves = martLeafRefs(plan)
  elseif family == "party" then
    leaves = partyLeafRefs(plan)
  elseif family == "pc" then
    leaves = pcLeafRefs(plan)
  elseif family == "apricorn-box" then
    leaves = apricornLeafRefs(plan)
  elseif family == "easy-chat" then
    leaves = easyChatLeafRefs(plan)
  elseif family == "pokedex" then
    leaves = pokedexLeafRefs(plan)
  elseif family == "bag" then
    leaves = bagLeafRefs(plan)
  elseif family == "bank" then
    leaves = bankLeafRefs(plan)
  elseif family == "alph-inscription" then
    leaves = alphInscriptionLeafRefs(plan)
  elseif family == "alph-puzzle" then
    leaves = alphPuzzleLeafRefs(plan)
  elseif family == "berry-pots" then
    leaves = berryPotsLeafRefs(plan)
  elseif family == "bug-contest-swap" then
    leaves = bugContestSwapLeafRefs(plan)
  elseif family == "unown-report" then
    leaves = unownReportLeafRefs(plan)
  elseif family == "voltorb-flip" then
    leaves = voltorbFlipLeafRefs(plan)
  elseif family == "safari-object-models" then
    leaves = safariObjectModelLeafRefs(plan)
  elseif family == "safari-area-customizer" then
    leaves = safariAreaCustomizerLeafRefs(plan)
  elseif family == "safari-decoration" then
    leaves = safariDecorationLeafRefs(plan)
  elseif family == "pokewalker" then
    leaves = pokewalkerLeafRefs(plan)
  elseif family == "pokegear" then
    leaves = pokegearLeafRefs(plan)
  elseif family == "move-icons" then
    leaves = moveIconsLeafRefs(plan)
  elseif family == "pokemon-care" then
    leaves = careLeafRefs(plan)
  elseif family == "field-entry" then
    leaves = fieldEntryLeafRefs(plan)
  elseif family == "field-move-cut-in-banner" then
    leaves = cutInBannerLeafRefs(plan)
  elseif family == "field-font" then
    leaves = fieldFontLeafRefs(plan)
  elseif family == "field-weather" then
    leaves = {}
  elseif family == "field-effects" then
    leaves = fieldEffectsLeafRefs(plan)
  elseif family == "field-ui" then
    leaves = fieldUiLeafRefs(plan)
  elseif family == "intro" then
    leaves = introLeafRefs(plan)
  elseif family == "ending" then
    leaves = endingLeafRefs(plan)
  elseif family == "starter-choice" then
    leaves = starterChoiceLeafRefs(plan)
  elseif family == "startup-title" then
    leaves = startupTitleLeafRefs(plan)
  elseif family == "opening-scene" then
    leaves = openingSceneLeafRefs(plan, selector)
  elseif family == "battle-trainer-picture" then
    local framesRef, paletteRef = trainerPictureLeafRefs(plan, selector)
    leaves = { framesRef, paletteRef }
  elseif family == "battle-ball" then
    leaves = ballLeafRefs(plan, selector)
  elseif family == "battle-evolution" then
    leaves = evolutionLeafRefs(plan)
  elseif family == "battle-presentation" then
    leaves = battleGlobalLeafRefs(plan)
  elseif family == "battle-scene" then
    -- battle-presentation is a shared prerequisite of this root, not
    -- an own leaf; only the selected-scene program leaf is owned.
    leaves = { plan:reference("battle-scene.program", { sceneKey = selector.sceneKey }) }
  elseif family == "battle-effect" then
    leaves = { plan:reference("battle-effect.program", { effectKey = selector.effectKey }) }
  elseif family == "mon-icon-page" or family == "mon-portrait-page" then
    leaves = { plan:reference(family .. ".pack", { pageId = selector.pageId }) }
  elseif family == "actors" then
    leaves = { plan:reference(ACTORS_LEAF_NAME) }
  elseif family == "follower-interactions" then
    leaves = { plan:reference(FOLLOWER_INTERACTIONS_LEAF_NAME) }
  elseif family == "new-game-init" then
    leaves = { plan:reference(NEW_GAME_INIT_LEAF_NAME) }
  elseif family == "startup-loader" then
    leaves = { plan:reference(STARTUP_LOADER_LEAF_NAME) }
  end
  local function refIdentity(candidate)
    local fields = {}
    for field in pairs(candidate.selector) do
      fields[#fields + 1] = field
    end
    table.sort(fields)
    local key = candidate.family
    for _, field in ipairs(fields) do
      key = key .. "|" .. field .. "=" .. tostring(candidate.selector[field])
    end
    return key
  end
  local refs = { rootRef }
  local seen = { [refIdentity(rootRef)] = true }
  for _, leaf in ipairs(leaves) do
    local key = refIdentity(leaf)
    if not seen[key] then
      seen[key] = true
      refs[#refs + 1] = leaf
    end
  end
  return refs
end

return {
  FAMILIES = FAMILIES,
  MART_REQUIRED_NAMES = MART_REQUIRED_NAMES,
  PARTY_REQUIRED_NAMES = PARTY_REQUIRED_NAMES,
  BANK_REQUIRED_NAMES = BANK_REQUIRED_NAMES,
  ALPH_INSCRIPTION_REQUIRED_NAMES = ALPH_INSCRIPTION_REQUIRED_NAMES,
  ALPH_PUZZLE_REQUIRED_NAMES = ALPH_PUZZLE_REQUIRED_NAMES,
  BERRY_POTS_REQUIRED_NAMES = BERRY_POTS_REQUIRED_NAMES,
  BUG_CONTEST_SWAP_REQUIRED_NAMES = BUG_CONTEST_SWAP_REQUIRED_NAMES,
  UNOWN_REPORT_REQUIRED_NAMES = UNOWN_REPORT_REQUIRED_NAMES,
  VOLTORB_FLIP_REQUIRED_NAMES = VOLTORB_FLIP_REQUIRED_NAMES,
  SAFARI_OBJECT_MODEL_REQUIRED_NAMES = SAFARI_OBJECT_MODEL_REQUIRED_NAMES,
  SAFARI_AREA_CUSTOMIZER_REQUIRED_NAMES = SAFARI_AREA_CUSTOMIZER_REQUIRED_NAMES,
  SAFARI_DECORATION_REQUIRED_NAMES = SAFARI_DECORATION_REQUIRED_NAMES,
  POKEWALKER_REQUIRED_NAMES = POKEWALKER_REQUIRED_NAMES,
  SUMMARY_LEAF_NAMES = SUMMARY_LEAF_NAMES,
  summaryLeafRefs = summaryLeafRefs,
  EASY_CHAT_LEAF_NAMES = EASY_CHAT_LEAF_NAMES,
  pokedexLeafRefs = pokedexLeafRefs,
  pokedexPrerequisiteRefs = pokedexPrerequisiteRefs,
  easyChatLeafRefs = easyChatLeafRefs,
  APRICORN_REQUIRED_NAMES = APRICORN_REQUIRED_NAMES,
  MOVE_ICON_REQUIRED_NAMES = MOVE_ICON_REQUIRED_NAMES,
  careLeafNamesFor = careLeafNamesFor,
  careLeafRefs = careLeafRefs,
  FIELD_ENTRY_REQUIRED_NAMES = FIELD_ENTRY_REQUIRED_NAMES,
  CUT_IN_BANNER_REQUIRED_NAMES = CUT_IN_BANNER_REQUIRED_NAMES,
  FIELD_FONT_LEAF_NAMES = FIELD_FONT_LEAF_NAMES,
  fieldFontLeafRefs = fieldFontLeafRefs,
  fieldEffectsLeafNamesFor = fieldEffectsLeafNamesFor,
  fieldEffectsLeafRefs = fieldEffectsLeafRefs,
  FIELD_UI_REQUIRED_NAMES = FIELD_UI_REQUIRED_NAMES,
  fieldUiLeafRefs = fieldUiLeafRefs,
  fieldUiRequiredRef = fieldUiRequiredRef,
  trainerPictureLeafRefs = trainerPictureLeafRefs,
  ballRows = ballRows,
  ballLeafRefs = ballLeafRefs,
  evolutionLeafRefs = evolutionLeafRefs,
  battleSceneLeafRefs = battleSceneLeafRefs,
  battleEffectLeafRefs = battleEffectLeafRefs,
  battleGlobalLeafRefs = battleGlobalLeafRefs,
  COMPLETE_STATIC = COMPLETE_STATIC,
  battleSceneKeys = battleSceneKeys,
  FIELD_RUNTIME = FIELD_RUNTIME,
  easyChatPrerequisiteRefs = easyChatPrerequisiteRefs,
  martPrerequisiteRefs = martPrerequisiteRefs,
  BAG_REQUIRED_NAMES = BAG_REQUIRED_NAMES,
  bagLeafRefs = bagLeafRefs,
  PC_REQUIRED_NAMES = PC_REQUIRED_NAMES,
  pcLeafRefs = pcLeafRefs,
  pcPrerequisiteRefs = pcPrerequisiteRefs,
  POKEGEAR_REQUIRED_NAMES = POKEGEAR_REQUIRED_NAMES,
  pokegearLeafRefs = pokegearLeafRefs,
  martLeafRefs = martLeafRefs,
  partyLeafRefs = partyLeafRefs,
  bankLeafRefs = bankLeafRefs,
  alphInscriptionLeafRefs = alphInscriptionLeafRefs,
  alphPuzzleLeafRefs = alphPuzzleLeafRefs,
  berryPotsLeafRefs = berryPotsLeafRefs,
  bugContestSwapLeafRefs = bugContestSwapLeafRefs,
  unownReportLeafRefs = unownReportLeafRefs,
  voltorbFlipLeafRefs = voltorbFlipLeafRefs,
  safariObjectModelLeafRefs = safariObjectModelLeafRefs,
  safariAreaCustomizerLeafRefs = safariAreaCustomizerLeafRefs,
  safariDecorationLeafRefs = safariDecorationLeafRefs,
  pokewalkerLeafRefs = pokewalkerLeafRefs,
  bankSpriteRefs = bankSpriteRefs,
  fieldEntryLeafRefs = fieldEntryLeafRefs,
  cutInBannerLeafRefs = cutInBannerLeafRefs,
  moveIconsLeafRefs = moveIconsLeafRefs,
  apricornLeafRefs = apricornLeafRefs,
  apricornPrerequisiteRefs = apricornPrerequisiteRefs,
  partyPrerequisiteRefs = partyPrerequisiteRefs,
  FOLLOWER_INTERACTIONS_LEAF_NAME = FOLLOWER_INTERACTIONS_LEAF_NAME,
  ACTORS_LEAF_NAME = ACTORS_LEAF_NAME,
  NEW_GAME_INIT_LEAF_NAME = NEW_GAME_INIT_LEAF_NAME,
  STARTUP_LOADER_LEAF_NAME = STARTUP_LOADER_LEAF_NAME,
  INTRO_LEAF_NAMES = INTRO_LEAF_NAMES,
  introLeafRefs = introLeafRefs,
  ENDING_LEAF_NAMES = ENDING_LEAF_NAMES,
  endingLeafRefs = endingLeafRefs,
  STARTER_CHOICE_LEAF_NAMES = STARTER_CHOICE_LEAF_NAMES,
  starterChoiceLeafRefs = starterChoiceLeafRefs,
  STARTUP_TITLE_LEAF_NAMES = STARTUP_TITLE_LEAF_NAMES,
  startupTitleLeafRefs = startupTitleLeafRefs,
  OPENING_SCENE_LEAF_NAMES = OPENING_SCENE_LEAF_NAMES,
  openingSceneLeafRefs = openingSceneLeafRefs,
  forcedRebuildRefs = forcedRebuildRefs,
}
