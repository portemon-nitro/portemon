-- Minimal discovery inventories that satisfy every dependency the
-- production plan derives from them: enough ids and audio sequences for
-- each fixed bank and cue the plan names, one map, one cell, one page.

local ProductionInventories = {}

-- Producer sources whose screens declare the cues they play.
local CUE_SOURCES = {
  "AlphPuzzleSources",
  "BerryPotsSources",
  "BugContestSwapSources",
  "SafariAreaCustomizerSources",
  "SafariDecorationSources",
  "UnownReportSources",
  "VoltorbFlipSources",
}

-- Sequence ids and banks of the declared screen and radio cues start past
-- every id the fixed symbols below use.
local CUE_SEQUENCE_BASE = 5000
local CUE_BANK_BASE = 100

---@param sequences table[] appended in place, one distinct bank per new symbol
local function appendDeclaredCues(sequences)
  local known, symbols = {}, {}
  for _, record in ipairs(sequences) do
    known[record.symbol] = true
  end
  local function add(symbol)
    if not known[symbol] then
      known[symbol] = true
      symbols[#symbols + 1] = symbol
    end
  end
  for _, name in ipairs(CUE_SOURCES) do
    local audio = require("romdump.src.config." .. name).audio
    for _, symbol in pairs(audio.sequences or audio) do
      add(symbol)
    end
  end
  for _, symbol in pairs(assert(require("romdump.src.config.PokegearSources").radioAudioRecords("heartgold"))) do
    add(symbol)
  end
  table.sort(symbols)
  for index, symbol in ipairs(symbols) do
    sequences[#sequences + 1] = {
      sequenceId = CUE_SEQUENCE_BASE + index,
      symbol = symbol,
      bankId = CUE_BANK_BASE + index,
    }
  end
end

local function range(last)
  local ids = {}
  for id = 0, last do
    ids[#ids + 1] = id
  end
  return ids
end

---@return table<string, unknown> sourcePlan
function ProductionInventories.sourcePlan()
  local sequences = {}
  for _, symbol in ipairs({
    "SEQ_GS_STARTING",
    "SEQ_GS_STARTING2",
    "SEQ_SE_DP_BOWA2",
    "SEQ_SE_DP_SELECT",
    "SEQ_SE_GS_HERO_SHUKUSHOU",
    "SEQ_GS_TITLE",
    "SEQ_GS_POKEMON_THEME",
    "SEQ_SE_DP_BUTTON9",
    "SEQ_SE_DP_CUSTOM06",
    "SEQ_SE_GS_GEARCANCEL",
    "SEQ_SE_DP_BAG_004",
    "SEQ_SE_GS_BUTTON01",
    "SEQ_SE_GS_ZKN03",
    "SEQ_SE_GS_ZKN04",
    "SEQ_SE_GS_ZKN_BUTTON8",
    "SEQ_SE_GS_ZUKAN06",
    "SEQ_SE_DP_Z_SEARCH",
    "SEQ_SE_GS_ZUKAN01",
    "SEQ_SE_GS_ZUKAN02",
    "SEQ_SE_GS_ZUKAN03",
    "SEQ_SE_GS_ZUKAN04",
    "SEQ_SE_GS_RAKKA01",
  }) do
    sequences[#sequences + 1] = { sequenceId = symbol, symbol = symbol, bankId = 1 }
  end
  sequences[#sequences + 1] = { sequenceId = 2, symbol = "SEQ_PV", bankId = 3 }
  sequences[#sequences + 1] = { sequenceId = 1603, symbol = "SEQ_SE_DP_BAG_004B", bankId = 1 }
  appendDeclaredCues(sequences)
  return {
    audioBankIds = range(800),
    audioSequences = sequences,
    scriptMemberIds = { 0 },
    cells = { { matrixMemberId = 0, index = 0 } },
    mapIds = { 0 },
    messageBankIds = range(1000),
    mapCells = { { mapId = 0, cells = { { matrixMemberId = 0, index = 0 } } } },
    cellIndex = {},
  }
end

---@return table<string, unknown> monLayout
function ProductionInventories.monLayout()
  return { iconPageIds = { 0 }, portraitPageIds = { 0 } }
end

return ProductionInventories
