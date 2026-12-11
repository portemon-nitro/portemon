-- Preparation and paint of one canonical menu visual through a
-- borrowed prepared image lease. `prepare` binds a visual to the
-- lease the candidate image map holds for its logical path and
-- verifies the draw companions (a region visual's quad viewport
-- and texture dimensions, a full-image visual's absent quad) while
-- the candidate is still
-- being built; `drawPrepared` then paints that record with no
-- revalidation or allocation. Signed offsets apply exactly once at
-- the caller anchor. This adapter owns no lease, quad, image, or
-- graphics state and performs no acquisition. One inherited
-- exception: the shared exact sampler lazily creates its cached
-- shader and normalizes filters on first use, so the first paint
-- through it may do that one-time work; this adapter itself never
-- creates images, quads, or shaders.

local ImageSampling = require("libs.nds.src.love.ImageSampling")

---@class PreparedMenuVisualRecord
---@field visual MenuVisualRecord canonical visual
---@field lease table<string, unknown> borrowed prepared lease for visual.image
---@field quad love.Quad? caller-owned atlas viewport, present exactly for region visuals

local PreparedMenuVisual = {}

---@param lease table<string, unknown>
---@return integer width
---@return integer height
local function leaseDimensions(lease)
  assert(type(lease) == "table" and lease.image ~= nil, "prepared drawing requires a borrowed image lease")
  local width = lease.width
  local height = lease.height
  assert(
    type(width) == "number"
      and width % 1 == 0
      and width >= 1
      and type(height) == "number"
      and height % 1 == 0
      and height >= 1,
    "prepared drawing requires lease dimensions"
  )
  return width, --[[@as integer]]
    height --[[@as integer]]
end

---@param quad love.Quad
---@return number x
---@return number y
---@return number width
---@return number height
---@return number textureWidth
---@return number textureHeight
local function quadViewportAndTextureDimensions(quad)
  assert(type(quad) == "table" or type(quad) == "userdata", "a region visual requires its prepared quad")
  assert(
    type(quad.getViewport) == "function" and type(quad.getTextureDimensions) == "function",
    "a region visual quad exposes the real Quad viewport and texture-dimension queries"
  )
  local loveQuad = quad --[[@as love.Quad]]
  local x, y, width, height = loveQuad:getViewport()
  local textureWidth, textureHeight = loveQuad:getTextureDimensions()
  return x, y, width, height, textureWidth, textureHeight
end

---@param visual MenuVisualRecord
---@param lease table<string, unknown>
---@param quad love.Quad?
local function checkCompanions(visual, lease, quad)
  local width, height = leaseDimensions(lease)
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
      region.x >= 0 and region.y >= 0 and region.x + region.width <= width and region.y + region.height <= height,
      "a region visual fits inside its borrowed lease"
    )
    assert(
      visual.width == region.width and visual.height == region.height,
      "a region visual size equals its atlas region size"
    )
    local viewportX, viewportY, viewportWidth, viewportHeight, textureWidth, textureHeight =
      quadViewportAndTextureDimensions(quad)
    assert(
      viewportX == region.x
        and viewportY == region.y
        and viewportWidth == region.width
        and viewportHeight == region.height,
      "a region visual quad matches its atlas region"
    )
    -- The viewport alone does not pin sampling: UV normalization uses
    -- the texture dimensions the quad was constructed for, so a quad
    -- built for a different texture size samples the wrong portion
    -- even with the right viewport.
    assert(
      textureWidth == width and textureHeight == height,
      "a region visual quad was built for its borrowed lease texture size"
    )
  else
    assert(quad == nil, "a full-image visual carries no quad")
    assert(visual.width == width and visual.height == height, "a full-image visual size equals its borrowed lease size")
  end
end

-- Binds one canonical visual to its actual draw companions: the lease
-- is resolved from the prepared image map by the visual's own logical
-- path, never supplied independently, and the quad (region visuals
-- only) must reproduce the canonical region. Call during preparation,
-- before adoption.
---@param images table<string, table<string, unknown>> prepared candidate image map, path to borrowed lease
---@param visual MenuVisualRecord canonical visual from MenuVisual
---@param quad love.Quad? caller-owned atlas viewport, required for a region visual and forbidden otherwise
---@return PreparedMenuVisualRecord prepared draw record
function PreparedMenuVisual.prepare(images, visual, quad)
  assert(type(images) == "table", "prepared drawing requires its prepared image map")
  assert(type(visual) == "table", "prepared drawing requires its canonical visual")
  local path = visual.image
  assert(type(path) == "string" and path ~= "", "prepared drawing requires its canonical visual image path")
  local lease = images[path]
  assert(lease ~= nil, "prepared drawing requires a borrowed lease for " .. path)
  checkCompanions(visual, lease, quad)
  return { visual = visual, lease = lease, quad = quad }
end

---@param graphics love.graphics host graphics namespace
---@param prepared PreparedMenuVisualRecord record built by prepare
---@param anchor { x: number, y: number } caller anchor the signed offsets apply to
function PreparedMenuVisual.drawPrepared(graphics, prepared, anchor)
  assert(type(graphics) == "table", "prepared drawing requires its graphics namespace")
  assert(
    type(prepared) == "table" and type(prepared.visual) == "table" and type(prepared.lease) == "table",
    "prepared drawing requires a prepared draw record"
  )
  assert(
    type(anchor) == "table" and type(anchor.x) == "number" and type(anchor.y) == "number",
    "prepared drawing requires its anchor"
  )
  local visual = prepared.visual --[[@as MenuVisualRecord]]
  ImageSampling.draw(
    graphics,
    prepared.lease --[[@as ImageSamplingHandle]],
    prepared.quad,
    anchor.x + visual.offsetX,
    anchor.y + visual.offsetY
  )
end

return PreparedMenuVisual
