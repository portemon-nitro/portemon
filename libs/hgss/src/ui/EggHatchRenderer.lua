-- The egg-hatch renderer's public constructor. The single-pane drawing, prepared
-- visuals, particle port and shared field Yes/No widget interaction live in
-- EggHatchSurface; this module keeps the care presentation's renderer require
-- stable.

local EggHatchSurface = require("libs.hgss.src.ui.EggHatchSurface")

---@class EggHatchRenderer
local EggHatchRenderer = {}

---@param opts table<string, unknown>
---@return EggHatchSurface.Renderer
function EggHatchRenderer.new(opts)
  return EggHatchSurface.newRenderer(opts)
end

return EggHatchRenderer
