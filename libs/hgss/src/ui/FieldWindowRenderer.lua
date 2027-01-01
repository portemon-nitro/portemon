-- Shared static HGSS user-frame presentation primitive: the generated
-- dialogue frame-strip image, its lazily built per-frame tile quads, and
-- the content-background fill behind a supplied content box. The frame
-- tiles are composed by the audited DrawFrameAndWindow2 tilemap owned by
-- FieldDialogueTheme. Ordinary windows sample the original strip; the
-- application border samples a keyed copy whose menu-overlapping fill
-- is transparent, drawing whole source tiles on a shared target grid so
-- ornaments stay complete and every joint stays aligned. Exterior rims
-- and margins paint exactly as authored. This primitive owns no modal, controller, cursor, or text lifecycle;
-- callers supply the frame index (or nil for fill only), the content box,
-- and the background color. Construction is failure-safe: a missing frame
-- strip is a typed error and a quad failure after the image was created
-- releases the acquired image before rethrowing.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local ImageSampling = require("libs.nds.src.love.ImageSampling")
local FieldDialogueTheme = require("libs.hgss.src.ui.FieldDialogueTheme")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")

---@class FieldWindowRenderer
---@field _manifest table<string, unknown> the runtime-validated generated field-UI manifest
---@field _graphics love.graphics
---@field _pool table<string, unknown>? the borrowed shared image owner; nil keeps eager construction
---@field _stripLease table<string, unknown>? the installed frame-strip lease returned on release
---@field _frameImage love.Image?
---@field _applicationFrameImage love.Image? keyed copy, built lazily on first application draw
---@field _frameBytes string? retained strip bytes backing the lazy keyed build
---@field _frameQuadCache table<integer, love.Quad[]>|nil per-frame tile quads, built lazily
---@field _standardFrameQuads love.Quad[]? standard Yes/No frame tile quads, built lazily
---@field _frameClipCache table<integer, love.Quad[]>|nil per-frame keyed application quads, built lazily
---@field _placementCache table<string, table<string, table[]>> application border placements by content-box geometry
---@field _placementCount integer geometries held by the placement cache
---@field _released boolean
local FieldWindowRenderer = {}
FieldWindowRenderer.__index = FieldWindowRenderer

-- The symmetric application tile set: the left source columns and edge
-- rows, mirrored right. Any other strip tile in an application placement
-- is drift between the theme tilemap and this renderer.
local TILE_SIZE = FieldDialogueTheme.frameTileSize
-- Distinct application window geometries retained before the placement
-- cache resets; animated boxes would otherwise grow it without bound.
local PLACEMENT_CACHE_LIMIT = 64
local CAP_OVERLAP = FieldDialogueTheme.applicationFrameCapOverlap
local FRAME_TILES = FieldDialogueTheme.applicationFrameTiles
-- The application tile set mirrors the theme's addressed tiles. Any other
-- strip tile in an application placement is drift between the theme
-- tilemap and this renderer.
local APPLICATION_TILES = {
  [FRAME_TILES.topOuter] = true,
  [FRAME_TILES.topSpan] = true,
  [FRAME_TILES.sideOuter] = true,
  [FRAME_TILES.bottomOuter] = true,
  [FRAME_TILES.bottomSpan] = true,
}

-- Near-white texels read as window-interior fill: the generated frame
-- strip bakes its background white, while border inks stay well clear.
local WHITE_THRESHOLD = 250 / 255

-- Clears the edge-connected white of one 8x8 tile in place: white
-- 4-connected to the keying window boundary is fill showing field or
-- content, while isolated interior white (scaled highlights, dither dots)
-- is decoration and stays opaque. With no window the whole tile is the
-- window.

---@param imageData love.ImageData
---@param x0 integer tile left edge in image space
---@param y0 integer tile top edge in image space
---@param region { x: integer, y: integer, w: integer, h: integer }? tile-local keying window; the whole tile when omitted
function FieldWindowRenderer.clearEdgeWhite(imageData, x0, y0, region)
  assert(imageData and imageData.getPixel and imageData.setPixel, "clearEdgeWhite requires ImageData")
  local window = region or { x = 0, y = 0, w = TILE_SIZE, h = TILE_SIZE }
  assert(
    window.x >= 0
      and window.y >= 0
      and window.w >= 1
      and window.h >= 1
      and window.x + window.w <= TILE_SIZE
      and window.y + window.h <= TILE_SIZE,
    "clearEdgeWhite requires a window inside its tile"
  )
  local function isFill(x, y)
    local r, g, b, a = imageData:getPixel(x, y)
    return a > 0.5 and r >= WHITE_THRESHOLD and g >= WHITE_THRESHOLD and b >= WHITE_THRESHOLD
  end
  local left, top = x0 + window.x, y0 + window.y
  local right, bottom = left + window.w - 1, top + window.h - 1
  local stack = {}
  local function seed(x, y)
    if isFill(x, y) then
      stack[#stack + 1] = { x = x, y = y }
    end
  end
  for x = left, right do
    seed(x, top)
    seed(x, bottom)
  end
  for y = top, bottom do
    seed(left, y)
    seed(right, y)
  end
  local seen = {}
  while #stack > 0 do
    local at = stack[#stack]
    stack[#stack] = nil
    local key = at.x * 4096 + at.y
    if not seen[key] and at.x >= left and at.x <= right and at.y >= top and at.y <= bottom and isFill(at.x, at.y) then
      seen[key] = true
      imageData:setPixel(at.x, at.y, 1, 1, 1, 0)
      stack[#stack + 1] = { x = at.x + 1, y = at.y }
      stack[#stack + 1] = { x = at.x - 1, y = at.y }
      stack[#stack + 1] = { x = at.x, y = at.y + 1 }
      stack[#stack + 1] = { x = at.x, y = at.y - 1 }
    end
  end
end

-- Menu-overlap windows per application tile, tile-local: the inner
-- side column sits fully over content, so its fill clears throughout;
-- each cap clears only its content-facing row. Exterior tiles and rows
-- keep every texel, decorative rims included. The windows are
-- placement-geometry facts: every instance of these tiles shares the
-- same content overlap whatever the body size.
-- Menu-overlap windows per application span tile, tile-local: each cap
-- clears only its content-facing overlap row. Sides sit fully exterior so
-- they keep every texel. The windows are placement-geometry facts: every
-- instance of these tiles shares the same content overlap whatever the
-- body size.
local MENU_OVERLAP_TILE_WINDOWS = {
  [FRAME_TILES.bottomSpan] = { x = 0, y = 0, w = TILE_SIZE, h = CAP_OVERLAP },
  [FRAME_TILES.topSpan] = { x = 0, y = TILE_SIZE - CAP_OVERLAP, w = TILE_SIZE, h = CAP_OVERLAP },
}

-- Keys one strip copy for application frames: edge-connected white
-- clears only inside the menu-overlap windows, so content shows through
-- the frame exactly where the frame covers it while exterior rims and
-- margins paint as authored.
---@param imageData love.ImageData
---@param frames { count: integer, frameTiles: table<integer, { x: integer, y: integer, width: integer, height: integer }> }
function FieldWindowRenderer.keyApplicationCopy(imageData, frames)
  assert(imageData and imageData.getPixel and imageData.setPixel, "keyApplicationCopy requires ImageData")
  assert(type(frames) == "table" and type(frames.count) == "number" and type(frames.frameTiles) == "table")
  for frameIndex = 0, frames.count - 1 do
    local rect = assert(frames.frameTiles[frameIndex])
    for tile, window in pairs(MENU_OVERLAP_TILE_WINDOWS) do
      FieldWindowRenderer.clearEdgeWhite(imageData, rect.x + tile * 8, rect.y, window)
    end
  end
end

-- The frame strip samples point-filtered and clamped, matching the eager
-- construction below, so pooled leases draw identically.
local POOLED_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }

-- Borrows the frame strip from the shared image owner, yielding to the
-- worker until the chrome resolves. A missing strip fails loudly without
-- publishing a half-built renderer.
---@param pool table<string, unknown>
---@param path string
---@return table<string, unknown> lease
local function acquirePinned(pool, path)
  local token = pool:request(path, POOLED_SAMPLER, "demand")
  local stalled = 0
  while true do
    local status, failure = pool:poll(token)
    if status == "ready" then
      return pool:acquire(token)
    end
    if status == "failed" then
      error("dialogue frame strip missing at " .. path .. ": " .. tostring(failure), 0)
    end
    assert(status == "pending", "window preparation reports pending or ready")
    stalled = stalled + 1
    if stalled > 10000 then
      error("dialogue frame strip stalled at " .. path, 0)
    end
    local timer = love and love.timer
    if timer ~= nil and timer.sleep ~= nil then
      timer.sleep(0.001)
    end
  end
end

---@param opts { cacheFs: CacheFs, manifest: table<string, unknown>, graphics?: love.graphics, imagePool?: table<string, unknown> }
---@return FieldWindowRenderer
function FieldWindowRenderer.new(opts)
  assert(
    type(opts) == "table" and opts.cacheFs and opts.cacheFs.read,
    "FieldWindowRenderer requires a CacheFs-shaped object"
  )
  local graphics = opts.graphics
  if graphics == nil then
    graphics = assert(love.graphics)
  end
  assert(graphics and graphics.newImage and graphics.newQuad, "FieldWindowRenderer requires love.graphics")
  local manifest = opts.manifest
  assert(type(manifest) == "table", "FieldWindowRenderer requires the runtime-validated field-UI manifest")
  local frameAsset = assert(
    manifest.assets[FieldUiAssetCache.ASSET.DIALOGUE_FRAME_TILES],
    "the field-UI manifest must carry the dialogue frame strip asset"
  )
  local frameImagePath = assert(frameAsset.image, "the dialogue frame strip asset must name an image path")
  assert(manifest.dialogueFrames, "the field-UI manifest must carry dialogue frames")
  local self = setmetatable({
    _manifest = manifest,
    _graphics = graphics,
    _pool = opts.imagePool,
    _stripLease = nil,
    _frameImage = nil,
    _applicationFrameImage = nil,
    _frameBytes = nil,
    _frameQuadCache = nil,
    _standardFrameQuads = nil,
    _frameClipCache = nil,
    _placementCache = {},
    _placementCount = 0,
    _released = false,
  }, FieldWindowRenderer)
  local frameData = opts.cacheFs:read(frameImagePath)
  if not frameData then
    self:release()
    Errors.raise(
      FieldErrors.FIELD_UI_FRAME_ATLAS_MISSING,
      "dialogue frame strip missing at " .. frameImagePath,
      { path = frameImagePath }
    )
  end
  frameData = assert(frameData)
  local pool = opts.imagePool
  if pool ~= nil then
    assert(type(pool.request) == "function", "the shared image owner carries pooled requests")
    assert(type(pool.poll) == "function", "the shared image owner carries pooled readiness")
    assert(type(pool.acquire) == "function", "the shared image owner carries pooled borrows")
    assert(type(pool.release) == "function", "the shared image owner carries pooled returns")
  end
  local ok, err = pcall(function()
    if pool ~= nil then
      -- The strip pixels borrow the shared owner while the retained bytes
      -- below still back the lazily keyed application copy: the keyed copy
      -- is a renderer-derived variant, not the source image.
      local lease = acquirePinned(pool, frameImagePath)
      self._stripLease = lease
      local image = assert(lease.image, "shared leases carry their resolved image")
      image:setFilter("nearest", "nearest")
      self._frameImage = image
      self._frameBytes = frameData
      return
    end
    local image = ImageDerivative.imageFromBytes(frameData, frameImagePath, graphics)
    self._frameImage = image
    self._frameImage:setFilter("nearest", "nearest")
    self._frameBytes = frameData
  end)
  if not ok then
    self:release()
    error(err)
  end
  return self
end

-- Builds the keyed application copy on first application use: the strip
-- bytes decoded again with menu-overlapping fill transparent, never at
-- construction so dialogue-only callers never pay for frames they never
-- decorate. Failures leave dialogue rendering untouched.
---@param self FieldWindowRenderer
local function ensureKeyed(self)
  if self._applicationFrameImage ~= nil then
    return
  end
  local frameBytes = assert(self._frameBytes, "the window renderer owns no retained frame bytes")
  local manifest = assert(self._manifest, "the window renderer owns no manifest")
  local asset = assert(manifest.assets[FieldUiAssetCache.ASSET.DIALOGUE_FRAME_TILES])
  local graphics = assert(self._graphics, "the window renderer owns no graphics")
  local keyedData = ImageDerivative.imageDataFromBytes(frameBytes, assert(asset.image))
  local keyedImage
  local ok, err = pcall(function()
    FieldWindowRenderer.keyApplicationCopy(keyedData, assert(manifest.dialogueFrames))
    keyedImage = graphics.newImage(keyedData)
  end)
  keyedData:release()
  if not ok then
    error(err, 0)
  end
  keyedImage:setFilter("nearest", "nearest")
  self._applicationFrameImage = keyedImage
end

-- The keyed whole-tile quad for one application band tile: every piece
-- samples its complete source tile, so ornaments stay whole and each
-- band paints its own art exactly once. Whole tiles on the shared target
-- grid keep every joint aligned by construction. Unknown frame indexes
-- and off-tilemap tiles fail loudly so theme/renderer contract drift
-- never draws the wrong art silently.
---@param frameIndex integer generated frame index
---@param tile integer strip tile identity, one of the application tile set
---@return love.Quad
function FieldWindowRenderer:clipQuad(frameIndex, tile)
  assert(APPLICATION_TILES[tile], "application frame carries no tile " .. tostring(tile))
  local frames = assert(self._manifest.dialogueFrames, "the field-UI manifest must carry dialogue frames")
  local rect = frames.frameTiles[frameIndex]
  assert(rect ~= nil, "dialogue frame index " .. tostring(frameIndex) .. " is outside the generated frame set")
  ensureKeyed(self)
  local lg = assert(self._graphics)
  local image = assert(self._applicationFrameImage, "the window renderer owns no keyed frame strip")
  local atlasWidth, atlasHeight = image:getWidth(), image:getHeight()
  local cache = self._frameClipCache or {}
  self._frameClipCache = cache
  local quads = cache[frameIndex]
  if quads == nil then
    quads = {}
    cache[frameIndex] = quads
  end
  local quad = quads[tile]
  if quad == nil then
    quad = lg.newQuad(rect.x + tile * TILE_SIZE, rect.y, TILE_SIZE, TILE_SIZE, atlasWidth, atlasHeight)
    quads[tile] = quad
  end
  return quad
end

-- The 18 tile quads of one frame: each 8x8 tile of the strip row named by
-- the manifest rect. Built lazily per frame index and cached, so a caller
-- that only ever shows one frame never materializes the other rows.
---@param frameIndex integer
---@return love.Quad[]
function FieldWindowRenderer:frameQuads(frameIndex)
  local frames = assert(self._manifest.dialogueFrames, "the field-UI manifest must carry dialogue frames")
  local rect = frames.frameTiles[frameIndex]
  assert(rect ~= nil, "dialogue frame index " .. tostring(frameIndex) .. " is outside the generated frame set")
  local lg = assert(self._graphics)
  local image = assert(self._frameImage, "the window renderer owns no frame strip")
  local atlasWidth, atlasHeight = image:getWidth(), image:getHeight()
  local cache = self._frameQuadCache or {}
  local quads = cache[frameIndex]
  if quads == nil then
    quads = {}
    for tile = 0, rect.width / TILE_SIZE - 1 do
      quads[tile] = lg.newQuad(rect.x + tile * TILE_SIZE, rect.y, TILE_SIZE, TILE_SIZE, atlasWidth, atlasHeight)
    end
    cache[frameIndex] = quads
  end
  self._frameQuadCache = cache
  return quads
end

-- Warms the lazily built tile quads at preparation time so painting a
-- window never constructs quads. With no indices, every frame index the
-- manifest publishes (0 through `count - 1`) warms; otherwise each given
-- index warms through the same per-frame cache painting uses.
---@param frameIndices integer[]? dense frame indices to warm; nil warms every published frame
---@return integer warmed number of frame entries warmed
function FieldWindowRenderer:prepareFrames(frameIndices)
  assert(not self._released, "the window renderer is released")
  local frames = assert(self._manifest.dialogueFrames, "the field-UI manifest must carry dialogue frames")
  local indices = frameIndices
  if indices == nil then
    local count = frames.count
    assert(
      type(count) == "number" and count % 1 == 0 and count >= 1,
      "the field-UI manifest dialogue frames carry a published count"
    )
    indices = {}
    for frameIndex = 0, count - 1 do
      indices[#indices + 1] = frameIndex
    end
  else
    assert(type(indices) == "table", "frame preparation requires a dense frame index array")
    local seen = 0
    for key in pairs(indices) do
      seen = seen + 1
      assert(
        type(key) == "number" and key % 1 == 0 and key >= 1 and key <= #indices,
        "frame preparation indices are dense"
      )
    end
    assert(seen == #indices and seen > 0, "frame preparation indices are nonempty and dense")
    for position = 1, #indices do
      local frameIndex = indices[position]
      assert(
        type(frameIndex) == "number" and frameIndex % 1 == 0 and frameIndex >= 0,
        "frame preparation indices are nonnegative integers"
      )
    end
  end
  for _, frameIndex in ipairs(indices) do
    self:frameQuads(frameIndex)
  end
  return #indices
end

-- Returns the immutable generated palette for the selected dialogue frame.
---@param frameIndex integer
---@return { [integer]: { r: integer, g: integer, b: integer } }
function FieldWindowRenderer:framePalette(frameIndex)
  local frames = assert(self._manifest.dialogueFrames, "the field-UI manifest must carry dialogue frames")
  assert(
    frames.frameTiles[frameIndex] ~= nil,
    "dialogue frame index " .. tostring(frameIndex) .. " is outside the generated frame set"
  )
  return assert(frames.palettes[frameIndex], "dialogue frame palette is missing")
end

-- Returns the generated palette for the fixed standard Yes/No frame.
---@return { [integer]: { r: integer, g: integer, b: integer } }
function FieldWindowRenderer:standardFramePalette()
  local frames = assert(self._manifest.dialogueFrames, "the field-UI manifest must carry dialogue frames")
  return assert(frames.standardFrame.palette, "standard Yes/No frame palette is missing")
end

-- Draws the application border around the content box from the selected
-- frame row: one exterior side column per side plus the bottom and top
-- caps, sampling whole keyed source tiles with no artwork rotation. The
-- sides reuse the outer source column and each cap its own source edge
-- row; whole tiles on the shared target grid keep every joint aligned
-- while ornaments stay complete and each band paints once. The frame
-- draws after content, so transparent texels reveal it. Never fills the
-- content box or the surrounding host area; callers own the LogicalSurface
-- placement. No graphics transform is borrowed.
---@param box { x: number, y: number, width: number, height: number } content box in the caller's reference space
---@param frameIndex integer generated frame index
function FieldWindowRenderer:drawApplicationFrame(box, frameIndex)
  assert(
    type(box) == "table" and box.x and box.y and box.width and box.height,
    "drawApplicationFrame requires the content box"
  )
  ---@cast box FieldDialogueTheme.Rect
  local lg = assert(self._graphics)
  local frames = assert(self._manifest.dialogueFrames)
  assert(
    frames.frameTiles[frameIndex] ~= nil,
    "dialogue frame index " .. tostring(frameIndex) .. " is outside the generated frame set"
  )
  ensureKeyed(self)
  local keyedImage = assert(self._applicationFrameImage, "the window renderer owns no keyed frame strip")
  -- Placements depend only on the box geometry; windows redraw the same
  -- boxes every frame, so each geometry builds once. The cache resets
  -- whole once it holds more geometries than any screen shows at once.
  local geometry = box.x .. ":" .. box.y .. ":" .. box.width .. ":" .. box.height
  local groups = self._placementCache[geometry]
  if groups == nil then
    groups = FieldDialogueTheme.applicationFrameTilePlacements(box)
    if self._placementCount >= PLACEMENT_CACHE_LIMIT then
      self._placementCache = {}
      self._placementCount = 0
    end
    self._placementCache[geometry] = groups
    self._placementCount = self._placementCount + 1
  end
  lg.setColor(1, 1, 1, 1)
  for _, placement in ipairs(groups.sides) do
    local quad = self:clipQuad(frameIndex, placement.tile)
    if placement.flipX then
      lg.draw(keyedImage, quad, placement.x + TILE_SIZE, placement.y, 0, -1, 1)
    else
      lg.draw(keyedImage, quad, placement.x, placement.y)
    end
  end
  for _, placement in ipairs(groups.bottom) do
    local quad = self:clipQuad(frameIndex, placement.tile)
    if placement.flipX then
      lg.draw(keyedImage, quad, placement.x + TILE_SIZE, placement.y, 0, -1, 1)
    else
      lg.draw(keyedImage, quad, placement.x, placement.y)
    end
  end
  for _, placement in ipairs(groups.top) do
    local quad = self:clipQuad(frameIndex, placement.tile)
    if placement.flipX then
      lg.draw(keyedImage, quad, placement.x + TILE_SIZE, placement.y, 0, -1, 1)
    else
      lg.draw(keyedImage, quad, placement.x, placement.y)
    end
  end
end

-- Draws the content fill and a preselected tile composition.
---@param self FieldWindowRenderer
---@param box FieldDialogueTheme.Rect
---@param backgroundColor number[] { r, g, b, a }
---@param quads table<integer, love.Quad>
---@param placements { tile: integer, x: number, y: number, spanX?: number, spanY?: number }[]
local function drawWindowWithQuads(self, box, backgroundColor, quads, placements)
  local lg = assert(self._graphics)
  lg.setColor(backgroundColor[1], backgroundColor[2], backgroundColor[3], backgroundColor[4] or 1)
  lg.rectangle("fill", box.x, box.y, box.width, box.height)
  local image = assert(self._frameImage)
  -- The pooled strip borrow draws through the shared exact sampler;
  -- the eager RGBA-direct strip keeps its raw draw. The lazily keyed
  -- application copy below is a renderer-derived variant, never a
  -- lease, so its draws stay raw by construction.
  local stripLease = self._stripLease
  lg.setColor(1, 1, 1, 1)
  for _, placement in ipairs(placements) do
    local tile = assert(quads[placement.tile])
    for row = 0, (placement.spanY or 1) - 1 do
      for col = 0, (placement.spanX or 1) - 1 do
        if stripLease ~= nil then
          ImageSampling.draw(lg, stripLease, tile, placement.x + col * TILE_SIZE, placement.y + row * TILE_SIZE)
        else
          lg.draw(image, tile, placement.x + col * TILE_SIZE, placement.y + row * TILE_SIZE)
        end
      end
    end
  end
end

-- DrawFrameAndWindow1 lays its nine Gfx1 tiles out as a three-by-three
-- frame: corners, repeated top/bottom edges, and repeated side edges. The
-- center remains the content fill, unlike the distinct Gfx2 user-frame map.
local function standardFrameTilePlacements(box)
  assert(box.width % TILE_SIZE == 0 and box.height % TILE_SIZE == 0, "standard window dimensions must be tile aligned")
  local right = box.x + box.width
  local bottom = box.y + box.height
  return {
    { tile = 0, x = box.x - TILE_SIZE, y = box.y - TILE_SIZE },
    { tile = 1, x = box.x, y = box.y - TILE_SIZE, spanX = box.width / TILE_SIZE },
    { tile = 2, x = right, y = box.y - TILE_SIZE },
    { tile = 3, x = box.x - TILE_SIZE, y = box.y, spanY = box.height / TILE_SIZE },
    { tile = 5, x = right, y = box.y, spanY = box.height / TILE_SIZE },
    { tile = 6, x = box.x - TILE_SIZE, y = bottom },
    { tile = 7, x = box.x, y = bottom, spanX = box.width / TILE_SIZE },
    { tile = 8, x = right, y = bottom },
  }
end

-- Draws the fixed standard Yes/No window from its generated semantic rect.
---@param box { x: number, y: number, width: number, height: number } content box in the caller's reference space
---@param backgroundColor number[] { r, g, b, a } content fill color
function FieldWindowRenderer:drawStandardWindow(box, backgroundColor)
  assert(
    type(box) == "table" and box.x and box.y and box.width and box.height,
    "drawStandardWindow requires the content box"
  )
  ---@cast box FieldDialogueTheme.Rect
  assert(
    type(backgroundColor) == "table" and backgroundColor[1] and backgroundColor[2] and backgroundColor[3],
    "drawStandardWindow requires the background color"
  )
  local frames = assert(self._manifest.dialogueFrames, "the field-UI manifest must carry dialogue frames")
  local rect = assert(frames.standardFrame.frameTiles, "standard Yes/No frame tiles are missing")
  assert(rect.width == 72 and rect.height == 8, "standard Yes/No frame must be a 72x8 strip")
  local quads = self._standardFrameQuads
  if quads == nil then
    local lg = assert(self._graphics)
    local image = assert(self._frameImage, "the window renderer owns no frame strip")
    quads = {}
    for tile = 0, rect.width / TILE_SIZE - 1 do
      quads[tile] =
        lg.newQuad(rect.x + tile * TILE_SIZE, rect.y, TILE_SIZE, TILE_SIZE, image:getWidth(), image:getHeight())
    end
    self._standardFrameQuads = quads
  end
  drawWindowWithQuads(self, box, backgroundColor, quads, standardFrameTilePlacements(box))
end

function FieldWindowRenderer:drawWindow(box, frameIndex, backgroundColor)
  assert(type(box) == "table" and box.x and box.y and box.width and box.height, "drawWindow requires the content box")
  ---@cast box FieldDialogueTheme.Rect
  assert(
    type(backgroundColor) == "table" and backgroundColor[1] and backgroundColor[2] and backgroundColor[3],
    "drawWindow requires the background color"
  )
  if frameIndex == nil then
    local lg = assert(self._graphics)
    lg.setColor(backgroundColor[1], backgroundColor[2], backgroundColor[3], backgroundColor[4] or 1)
    lg.rectangle("fill", box.x, box.y, box.width, box.height)
    return
  end
  local quads = self:frameQuads(frameIndex)
  drawWindowWithQuads(self, box, backgroundColor, quads, FieldDialogueTheme.frameTilePlacements(box))
end

-- Captures one window's draw at preparation time: the color copy, the
-- tile placements for the box, and the frame's tile quads all resolve
-- now, so the returned draw only paints (and fails loudly once the
-- renderer is released instead of painting through freed art).
---@param box { x: number, y: number, width: number, height: number } content box in the caller's reference space
---@param frameIndex integer generated frame index
---@param backgroundColor number[] { r, g, b, a } content fill color
---@return fun() draw the prepared window paint
function FieldWindowRenderer:preparedWindow(box, frameIndex, backgroundColor)
  assert(not self._released, "the window renderer is released")
  assert(
    type(box) == "table" and box.x and box.y and box.width and box.height,
    "preparedWindow requires the content box"
  )
  ---@cast box FieldDialogueTheme.Rect
  assert(
    type(backgroundColor) == "table" and backgroundColor[1] and backgroundColor[2] and backgroundColor[3],
    "preparedWindow requires the background color"
  )
  assert(type(frameIndex) == "number", "preparedWindow requires a frame index")
  local copiedBox = { x = box.x, y = box.y, width = box.width, height = box.height }
  local copiedColor = { backgroundColor[1], backgroundColor[2], backgroundColor[3], backgroundColor[4] }
  local quads = self:frameQuads(frameIndex)
  local placements = FieldDialogueTheme.frameTilePlacements(copiedBox)
  local function drawPreparedWindow()
    assert(not self._released, "the window renderer is released")
    drawWindowWithQuads(self, copiedBox, copiedColor, quads, placements)
  end
  return drawPreparedWindow
end

function FieldWindowRenderer:release()
  local pool = self._pool
  self._pool = nil
  local stripLease = self._stripLease
  self._stripLease = nil
  if pool ~= nil and stripLease ~= nil then
    pool:release(stripLease)
  elseif self._frameImage and self._frameImage.release then
    self._frameImage:release()
  end
  if self._applicationFrameImage and self._applicationFrameImage.release then
    self._applicationFrameImage:release()
  end
  self._frameImage = nil
  self._applicationFrameImage = nil
  self._frameBytes = nil
  self._frameQuadCache = nil
  self._standardFrameQuads = nil
  self._frameClipCache = nil
  self._released = true
end

return FieldWindowRenderer
