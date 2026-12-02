-- Presented-frame picking consumes the renderer's copied view/projection, world
-- viewport, and actor facts from the last successfully presented normal world
-- frame. Until that publication exists, an ordinary world tap has no stable
-- target and must produce no route. The accessor is instance-callable
-- (`renderer:presentedFrameFacts()`), returning nil until a normal frame has
-- been presented; asserting its presence here pins the publication seam the
-- field gesture owner will consume.

local Assert = require("tests.support.Assert")
local FieldRenderer = require("libs.hgss.src.presentation.FieldRenderer")

local T = {}

function T.renderer_publishes_copied_presented_frame_facts()
  Assert.notNil(
    FieldRenderer.presentedFrameFacts,
    "the renderer must publish copied presented-frame facts for picking"
  )
end

return { tests = T }
