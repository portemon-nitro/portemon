-- Stateless paint of one canonical menu visual through a borrowed
-- prepared image lease. Signed offsets apply exactly once at the caller
-- anchor and every pixel passes through the shared exact sampler; this
-- adapter owns no lease, quad, image, or graphics state and performs no
-- acquisition or allocation.

local ImageSampling = require("libs.nds.src.love.ImageSampling")

local PreparedMenuVisual = {}

---@param lease table<string, unknown>
---@return { width: integer, height: integer } lease dimensions
local function leaseDimensions(lease)
  assert(type(lease) == "table" and lease.image ~= nil, "prepared drawing requires a borrowed image lease")
  local image = lease.image --[[@as table<string, unknown>]]
  local width = lease.width
  local height = lease.height
  if type(width) ~= "number" and type(image.getWidth) == "function" then
    width = image.getWidth(image)
  end
  if type(height) ~= "number" and type(image.getHeight) == "function" then
    height = image.getHeight(image)
  end
  assert(
    type(width) == "number"
      and width % 1 == 0
      and width >= 1
      and type(height) == "number"
      and height % 1 == 0
      and height >= 1,
    "prepared drawing requires lease dimensions"
  )
  return {
    width = width --[[@as integer]],
    height = height --[[@as integer]],
  }
end

---@param graphics love.graphics host graphics namespace
---@param visual MenuVisualRecord canonical visual from MenuVisual
---@param lease table<string, unknown> borrowed prepared lease for visual.image
---@param anchor { x: number, y: number } caller anchor the signed offsets apply to
---@param quad love.Quad? caller-owned atlas viewport, required for a region visual
function PreparedMenuVisual.draw(graphics, visual, lease, anchor, quad)
  assert(type(graphics) == "table", "prepared drawing requires its graphics namespace")
  assert(type(visual) == "table", "prepared drawing requires its canonical visual")
  assert(
    type(anchor) == "table" and type(anchor.x) == "number" and type(anchor.y) == "number",
    "prepared drawing requires its anchor"
  )
  assert(
    type(visual.offsetX) == "number" and type(visual.offsetY) == "number",
    "prepared drawing requires explicit signed visual offsets"
  )
  local dimensions = leaseDimensions(lease)
  if visual.region ~= nil then
    assert(quad ~= nil, "a region visual requires its prepared quad")
    local region = visual.region
    assert(
      type(region) == "table"
        and type(region.x) == "number"
        and type(region.y) == "number"
        and type(region.width) == "number"
        and type(region.height) == "number",
      "a region visual carries its atlas region"
    )
    assert(
      region.x >= 0
        and region.y >= 0
        and region.x + region.width <= dimensions.width
        and region.y + region.height <= dimensions.height,
      "a region visual fits inside its borrowed lease"
    )
    assert(
      visual.width == region.width and visual.height == region.height,
      "a region visual size equals its atlas region size"
    )
  else
    assert(
      visual.width == dimensions.width and visual.height == dimensions.height,
      "a full-image visual size equals its borrowed lease size"
    )
  end
  ImageSampling.draw(
    graphics,
    lease --[[@as ImageSamplingHandle]],
    quad,
    anchor.x + visual.offsetX,
    anchor.y + visual.offsetY
  )
end

return PreparedMenuVisual
