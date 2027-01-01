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

---@class PreparedMenuVisualDrawOptions
---@field rotation number? draw rotation in radians
---@field scaleX number? horizontal scale before flip mirroring
---@field scaleY number? vertical scale before flip mirroring
---@field flipX boolean? mirror horizontally through a negative scale
---@field flipY boolean? mirror vertically through a negative scale
---@field centerX number? draw origin offset x forwarded to the host draw
---@field centerY number? draw origin offset y forwarded to the host draw
---@field tint { [integer]: number, r: number?, g: number?, b: number?, a: number? }? tint as positional {r, g, b, a} or named fields; alpha defaults to 1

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

local DRAW_OPTION_KEYS = {
  rotation = true,
  scaleX = true,
  scaleY = true,
  flipX = true,
  flipY = true,
  centerX = true,
  centerY = true,
  tint = true,
}

---@param value unknown
---@param what string
---@return number
local function requireFiniteNumber(value, what)
  assert(
    type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge,
    what .. " must be a finite number"
  )
  return value --[[@as number]]
end

---@param value number?
---@param key string
---@return number?
local function optionalFinite(value, key)
  if value == nil then
    return nil
  end
  return requireFiniteNumber(value, "a prepared draw option " .. key)
end

---@param tint { [integer]: number, r: number?, g: number?, b: number?, a: number? }
---@return number r
---@return number g
---@return number b
---@return number a
local function tintComponents(tint)
  assert(type(tint) == "table", "a prepared draw tint must be a color record")
  local fields = tint --[[@as table<string|integer, unknown>]]
  local hasNamed = fields.r ~= nil or fields.g ~= nil or fields.b ~= nil or fields.a ~= nil
  local hasPositional = fields[1] ~= nil or fields[2] ~= nil or fields[3] ~= nil or fields[4] ~= nil
  assert(not (hasNamed and hasPositional), "a prepared draw tint mixes positional and named color fields")
  local r, g, b, a
  if hasNamed then
    for key in pairs(fields) do
      assert(
        key == "r" or key == "g" or key == "b" or key == "a",
        "a prepared draw tint carries no unknown field " .. tostring(key)
      )
    end
    r, g, b, a = fields.r, fields.g, fields.b, fields.a
  else
    for key in pairs(fields) do
      assert(
        key == 1 or key == 2 or key == 3 or key == 4,
        "a prepared draw tint carries no unknown field " .. tostring(key)
      )
    end
    r, g, b, a = fields[1], fields[2], fields[3], fields[4]
  end
  assert(r ~= nil and g ~= nil and b ~= nil, "a prepared draw tint requires r, g, and b components")
  return requireFiniteNumber(r, "a prepared draw tint component"),
    requireFiniteNumber(g, "a prepared draw tint component"),
    requireFiniteNumber(b, "a prepared draw tint component"),
    a == nil and 1 or requireFiniteNumber(a, "a prepared draw tint component")
end

-- Resolves validated draw options to the placement arguments forwarded
-- after the anchor: rotation, scaled axes (negated by a flip), and the
-- center origin. A flip boolean is strict; a present tint resolves to
-- its four finite components.
---@param opts PreparedMenuVisualDrawOptions?
---@return number? rotation
---@return number? sx
---@return number? sy
---@return number? ox
---@return number? oy
---@return number? tintR
---@return number? tintG
---@return number? tintB
---@return number? tintA
local function resolvedDrawOptions(opts)
  if opts == nil then
    return nil, nil, nil, nil, nil, nil, nil, nil, nil
  end
  assert(type(opts) == "table", "prepared drawing options must be a record")
  local fields = opts --[[@as table<string, unknown>]]
  for key in pairs(fields) do
    assert(DRAW_OPTION_KEYS[key] == true, "prepared drawing options carry no unknown field " .. tostring(key))
  end
  if fields.flipX ~= nil then
    assert(type(fields.flipX) == "boolean", "a prepared draw flipX must be a boolean")
  end
  if fields.flipY ~= nil then
    assert(type(fields.flipY) == "boolean", "a prepared draw flipY must be a boolean")
  end
  local sx = optionalFinite(opts.scaleX, "scaleX") or 1
  local sy = optionalFinite(opts.scaleY, "scaleY") or 1
  if fields.flipX == true then
    sx = -sx
  end
  if fields.flipY == true then
    sy = -sy
  end
  local tintR, tintG, tintB, tintA
  if fields.tint ~= nil then
    tintR, tintG, tintB, tintA =
      tintComponents(fields.tint --[[@as { [integer]: number, r: number?, g: number?, b: number?, a: number? }]])
  end
  return optionalFinite(opts.rotation, "rotation") or 0,
    sx,
    sy,
    optionalFinite(opts.centerX, "centerX") or 0,
    optionalFinite(opts.centerY, "centerY") or 0,
    tintR,
    tintG,
    tintB,
    tintA
end

---@param graphics love.graphics host graphics namespace
---@param prepared PreparedMenuVisualRecord record built by prepare
---@param anchor { x: number, y: number } caller anchor the signed offsets apply to
---@param opts PreparedMenuVisualDrawOptions? optional placement and tint applied for this one draw
function PreparedMenuVisual.drawPrepared(graphics, prepared, anchor, opts)
  assert(type(graphics) == "table", "prepared drawing requires its graphics namespace")
  assert(
    type(prepared) == "table" and type(prepared.visual) == "table" and type(prepared.lease) == "table",
    "prepared drawing requires a prepared draw record"
  )
  assert(
    type(anchor) == "table" and type(anchor.x) == "number" and type(anchor.y) == "number",
    "prepared drawing requires its anchor"
  )
  local rotation, sx, sy, ox, oy, tintR, tintG, tintB, tintA =
    resolvedDrawOptions(opts --[[@as PreparedMenuVisualDrawOptions?]])
  local visual = prepared.visual --[[@as MenuVisualRecord]]
  local x = anchor.x + visual.offsetX
  local y = anchor.y + visual.offsetY
  local lease = prepared.lease --[[@as ImageSamplingHandle]]
  if tintR == nil then
    if opts == nil then
      ImageSampling.draw(graphics, lease, prepared.quad, x, y)
    else
      ImageSampling.draw(graphics, lease, prepared.quad, x, y, rotation, sx, sy, ox, oy)
    end
    return
  end
  -- A tint spans exactly this draw: capture the caller's color where the
  -- host exposes it, restore it afterwards even when the draw fails
  -- (the draw error still propagates). Hosts without getColor fall back
  -- to restoring opaque white (1, 1, 1, 1).
  assert(type(graphics.setColor) == "function", "a tinted prepared draw requires the host setColor")
  ---@type number?
  local previousR
  ---@type number?
  local previousG
  ---@type number?
  local previousB
  ---@type number?
  local previousA
  if type(graphics.getColor) == "function" then
    previousR, previousG, previousB, previousA = graphics.getColor()
  end
  graphics.setColor(
    assert(tintR, "a prepared draw tint carries its red component"),
    assert(tintG, "a prepared draw tint carries its green component"),
    assert(tintB, "a prepared draw tint carries its blue component"),
    assert(tintA, "a prepared draw tint carries its alpha component")
  )
  local ok, failure = pcall(ImageSampling.draw, graphics, lease, prepared.quad, x, y, rotation, sx, sy, ox, oy)
  local restoreOk, restoreFailure =
    pcall(graphics.setColor, previousR or 1, previousG or 1, previousB or 1, previousA or 1)
  if not ok then
    error(failure, 0)
  end
  if not restoreOk then
    error(restoreFailure, 0)
  end
end

return PreparedMenuVisual
