-- Minimal discovery inventories that satisfy every dependency the
-- production plan derives from them: enough ids and audio sequences for
-- each fixed bank and cue the plan names, one map, one cell, one page.

local ProductionInventories = {}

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
  sequences[#sequences + 1] = { sequenceId = 2, symbol = "SEQ_SE_DP_SELECT", bankId = 1 }
  sequences[#sequences + 1] = { sequenceId = 1603, symbol = "SEQ_SE_DP_BAG_004B", bankId = 1 }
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
