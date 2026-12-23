-- Mon page layout policy for producer recipes: representative
-- selections and page geometry, extracted from the retired mon
-- presentation compiler. Pure policy data only.

local MonCache = require("libs.assets.src.MonCache")
local MonSources = require("romdump.src.config.MonSources")

local MonLayoutPolicy = {}

local ICON_REPRESENTATIVES = {
  MonCache.iconSelector("CHIKORITA", 0, false),
  MonCache.iconSelector("CYNDAQUIL", 0, false),
  MonCache.iconSelector("TOTODILE", 0, false),
  MonCache.iconSelector("CHIKORITA", 0, true),
  MonCache.iconSelector("UNOWN", 1, false),
  MonCache.iconSelector("ROTOM", 5, false),
}

-- The bounded page layout proves the same front selectors plus one true
-- back portrait per starter: back pixels address visible, separately
-- planned visuals, never aliased front slots.
local PLAN_PORTRAIT_REPRESENTATIVES = {
  MonCache.portraitSelector("CHIKORITA", 0, "male", false),
  MonCache.portraitSelector("CYNDAQUIL", 0, "male", false),
  MonCache.portraitSelector("TOTODILE", 0, "male", false),
  MonCache.portraitSelector("CHIKORITA", 0, "female", false),
  MonCache.portraitSelector("TOTODILE", 0, "male", true),
  MonCache.portraitSelector("UNOWN", 5, "male", false),
  MonCache.portraitSelector("ROTOM", 1, "female", false),
  MonCache.portraitSelector("CHIKORITA", 0, "male", false, "back"),
  MonCache.portraitSelector("CYNDAQUIL", 0, "male", false, "back"),
  MonCache.portraitSelector("TOTODILE", 0, "male", false, "back"),
}

local ICON_CELL = 32
local PORTRAIT_CELL = 80

-- Bounded presentation pages: at most sixteen distinct two-frame visuals
-- share one page, laid out in eight columns by four rows of frame cells.
-- Icons use 32x32 frame cells (256x128 pages); portraits use 80x80 frame
-- cells (640x320 pages). A final partial page keeps the same dimensions
-- with unused cells transparent.
local VISUALS_PER_PAGE = 16
local ICON_PAGE_WIDTH = 256
local ICON_PAGE_HEIGHT = 128
local PORTRAIT_PAGE_WIDTH = 640
local PORTRAIT_PAGE_HEIGHT = 320

function MonLayoutPolicy.layoutPolicy()
  return {
    iconRepresentatives = { unpack(ICON_REPRESENTATIVES) },
    portraitRepresentatives = { unpack(PLAN_PORTRAIT_REPRESENTATIVES) },
    iconPage = { width = ICON_PAGE_WIDTH, height = ICON_PAGE_HEIGHT, cell = ICON_CELL },
    portraitPage = { width = PORTRAIT_PAGE_WIDTH, height = PORTRAIT_PAGE_HEIGHT, cell = PORTRAIT_CELL },
    visualsPerPage = VISUALS_PER_PAGE,
    spinda = {
      spotRows = MonSources.SPINDA_SPOT_ROWS,
      secondFrameXOffset = MonSources.SPINDA_SECOND_FRAME_X_OFFSET,
    },
  }
end

return MonLayoutPolicy
