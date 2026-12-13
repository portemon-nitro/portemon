-- Renders the modal dialogue box from a resolved
-- DialoguePresentationLayout.Presentation: the host resolves policy and
-- fitting through DialoguePresentationLayout.compute before draw(), so field
-- play and compact hosts such as Oak share this renderer. It owns HGSS
-- frame, glyph text, and continue-cursor drawing, not viewport selection or
-- host-scale policy. It owns the
-- frame strip image (or borrows the caller's shared window primitive) and
-- builds frame quads lazily per frame index; the
-- shared FieldTextRenderer (owned by FieldState) draws the glyph text. It
-- draws after the 3D world pass and restores every graphics state it
-- touches (canvas, shader, scissor, blend, depth, color). Presentation-only
-- by design: FieldFontLoader owns runtime font definitions and the generated
-- manifest owns frame rects. Construction is failure-safe: a missing frame
-- strip is a typed error, a quad failure after the images were created
-- releases the acquired images before rethrowing, and draw() balances its
-- transform push even when drawing raises. The runtime-validated manifest is
-- injected explicitly; this renderer never reloads it from the cache.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Errors = require("libs.errors.src.Errors")
local ImageSampling = require("libs.nds.src.love.ImageSampling")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldDialogueTheme = require("libs.hgss.src.ui.FieldDialogueTheme")
local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local FieldWindowRenderer = require("libs.hgss.src.ui.FieldWindowRenderer")

---@class FieldDialogueRenderer
---@field _theme FieldDialogueTheme
---@field _graphics love.graphics
---@field _text FieldDialogueRenderer.TextRenderer the shared glyph atlas/line drawing collaborator
---@field _fontFor fun(fontId: integer): FieldDialogueRenderer.TextRenderer? borrowed per-font renderer factory for source font-selected prints
---@field _fonts table<integer, FieldDialogueRenderer.TextRenderer> resolved borrowed font renderers by font ID
---@field _manifest table<string, unknown> the generated field-UI manifest
---@field _focusIndicatorEnabled boolean whether the source focus indicator is composed
---@field _window FieldWindowRenderer? shared user-frame image/quads plus content fill
---@field _ownsWindow boolean whether this renderer owns (and releases) its window primitive
---@field _pool table<string, unknown>? borrowed shared image owner behind the continuation cursor
---@field _cursorLease table<string, unknown>? installed cursor borrow returned on release
---@field _cursorImage love.Image?
---@field _cursorQuadCache table<integer, table<integer, love.Quad>>|nil
local FieldDialogueRenderer = {}
FieldDialogueRenderer.__index = FieldDialogueRenderer

---@alias FieldDialogueRenderer.Layout DialoguePresentationLayout.Presentation

---@class FieldDialogueRenderer.TextRenderer
---@field fontDef FieldFontDef
---@field _atlas love.Image?
---@field drawLine fun(self: FieldDialogueRenderer.TextRenderer, tokens: MessageToken[], x: number, y: number)
---@field drawFocusIndicator fun(self: FieldDialogueRenderer.TextRenderer, field: integer, x: number, y: number, palette: { [integer]: { r: integer, g: integer, b: integer } })
---@field windowBackgroundColor fun(self: FieldDialogueRenderer.TextRenderer): number[]

-- opts.cacheFs: version-scoped private cache holding the generated field-UI
-- class (frame strip G4IM rasters); opts.manifest: the already-validated generated
-- field-UI manifest the runtime loaded once (FieldRuntime.uiManifest);
-- opts.text: the shared FieldTextRenderer (FieldState owns exactly one);
-- opts.graphics: injectable LÖVE graphics namespace so tests can record draw
-- calls; LÖVE itself remains an allowed presentation-layer dependency (the
-- Generated raster bytes enter through the shared image adapter); opts.theme:
-- geometry record.

-- Dialogue visuals sample point-filtered and clamped, matching the
-- direct construction below, so pooled borrows draw identically.
local POOLED_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }

-- Borrows one generated visual through the shared owner, waiting out its
-- classification without blocking the field longer than the bounded stall
-- budget. Failures name their path instead of drawing a blank visual.
---@param pool table<string, unknown>
---@param token integer shared-owner request token behind the borrow
---@param path string generated visual path behind diagnostics
---@param what string visual role behind diagnostics
---@return table<string, unknown> borrow resolving the immutable visual
local function acquireReady(pool, token, path, what)
  local stalled = 0
  while true do
    local status, failure = pool:poll(token)
    if status == "ready" then
      return pool:acquire(token)
    end
    if status == "failed" then
      error(what .. " missing at " .. path .. ": " .. tostring(failure), 0)
    end
    assert(status == "pending", "dialogue preparation reports pending or ready")
    stalled = stalled + 1
    if stalled > 10000 then
      error(what .. " stalled at " .. path, 0)
    end
    local timer = love and love.timer
    if timer ~= nil and timer.sleep ~= nil then
      timer.sleep(0.001)
    end
  end
end

---@param opts { cacheFs: CacheFs, manifest: table<string, unknown>, text: unknown, theme?: FieldDialogueTheme, graphics?: unknown, drawFocusIndicator?: boolean, windowRenderer?: FieldWindowRenderer, imagePool?: table<string, unknown>, fontFor?: fun(fontId: integer): FieldDialogueRenderer.TextRenderer? }
---@return FieldDialogueRenderer
function FieldDialogueRenderer.new(opts)
  assert(
    type(opts) == "table" and opts.cacheFs and opts.cacheFs.read,
    "FieldDialogueRenderer requires a CacheFs-shaped object"
  )
  local theme = opts.theme or FieldDialogueTheme
  local graphics = opts.graphics
  if graphics == nil then
    graphics = assert(love.graphics)
  end
  assert(graphics and graphics.newImage and graphics.newQuad, "FieldDialogueRenderer requires love.graphics")
  ---@cast graphics love.graphics
  local text = opts.text
  assert(
    text and type(text.drawLine) == "function" and type(text.drawFocusIndicator) == "function",
    "FieldDialogueRenderer requires the shared FieldTextRenderer"
  )
  ---@cast text FieldDialogueRenderer.TextRenderer
  local cacheFs = opts.cacheFs
  local manifest = opts.manifest
  assert(type(manifest) == "table", "FieldDialogueRenderer requires the runtime-validated field-UI manifest")

  -- The generated field-UI class is a required renderer asset: the window
  -- primitive resolves the frame strip named by the manifest, and the cursor
  -- below resolves the continuation atlas. The runtime boot already validated
  -- the full manifest, so the renderer only resolves what it draws.

  -- An injected window renderer is borrowed: the caller owns its atlas
  -- lifetime and this renderer never releases it. Without an injection the
  -- renderer constructs and owns its own primitive exactly as before.
  local borrowedWindow = opts.windowRenderer
  if borrowedWindow ~= nil then
    assert(
      type(borrowedWindow) == "table"
        and type(borrowedWindow.drawWindow) == "function"
        and type(borrowedWindow.framePalette) == "function",
      "FieldDialogueRenderer requires a borrowed window renderer with the shared frame interface"
    )
  end
  local fontFor = opts.fontFor
  assert(fontFor == nil or type(fontFor) == "function", "FieldDialogueRenderer font factory must be a function")
  local self = setmetatable({
    _theme = theme,
    _graphics = graphics,
    _text = text,
    _fontFor = fontFor,
    _fonts = {},
    _manifest = manifest,
    _focusIndicatorEnabled = opts.drawFocusIndicator ~= false,
    _window = nil,
    _ownsWindow = borrowedWindow == nil,
    _pool = opts.imagePool,
    _cursorLease = nil,
    _cursorImage = nil,
    _cursorQuadCache = nil,
  }, FieldDialogueRenderer)

  if borrowedWindow ~= nil then
    self._window = borrowedWindow
  else
    local windowOk, windowErr = pcall(function()
      self._window = FieldWindowRenderer.new({
        cacheFs = cacheFs,
        manifest = manifest,
        graphics = graphics,
        imagePool = opts.imagePool,
      })
    end)
    if not windowOk then
      self:release()
      error(windowErr)
    end
  end
  local cursor = assert(manifest.dialogueFrames.continueCursor)
  local cursorAsset = assert(manifest.assets[cursor.asset])
  local cursorPath = assert(cursorAsset.image)
  -- A missing cursor is the existing named construction failure in every
  -- branch: the pooled borrow below never substitutes another image.
  local cursorData = cacheFs:read(cursorPath)
  if not cursorData then
    self:release()
    Errors.raise(
      FieldErrors.FIELD_UI_CONTINUE_CURSOR_MISSING,
      "dialogue continuation cursor missing at " .. cursorPath,
      { path = cursorPath }
    )
  end
  cursorData = assert(cursorData)
  local pool = opts.imagePool
  local cursorOk, cursorErr = pcall(function()
    if pool ~= nil then
      -- The continuation cursor borrows the shared owner as an installed
      -- lease; quads stay renderer-owned geometry over the borrowed image.
      local token = pool:request(cursorPath, POOLED_SAMPLER, "demand")
      local lease = acquireReady(pool, token, cursorPath, "dialogue continuation cursor")
      self._cursorLease = lease
      self._cursorImage = assert(lease.image, "shared borrows carry their resolved image")
      self._cursorImage:setFilter("nearest", "nearest")
    else
      self._cursorImage = ImageDerivative.imageFromBytes(cursorData, cursorPath, graphics)
      self._cursorImage:setFilter("nearest", "nearest")
    end
    self._cursorQuadCache = {}
    for style, styleEntry in pairs(cursor.styles) do
      local phases = assert(styleEntry).phases
      local quads = {}
      for phase = 0, 2 do
        local rect = assert(phases[phase])
        quads[phase] = graphics.newQuad(rect.x, rect.y, rect.width, rect.height, cursorAsset.width, cursorAsset.height)
      end
      self._cursorQuadCache[style] = quads
    end
  end)
  if not cursorOk then
    self:release()
    error(cursorErr)
  end
  return self
end

-- The glyph renderer for this print's source font: the shared font for
-- ordinary prints, the borrowed factory renderer (resolved once) for a
-- font-selected print such as the Unown-font message. A selected font the
-- factory cannot supply fails loudly rather than drawing in the wrong font.
---@param status FieldDialogueController.Status
---@return FieldDialogueRenderer.TextRenderer
function FieldDialogueRenderer:_textFor(status)
  local fontId = status.fontId
  if fontId == nil then
    return self._text
  end
  local resolved = self._fonts[fontId]
  if resolved ~= nil then
    return resolved
  end
  assert(self._fontFor ~= nil, "dialogue print selects font " .. tostring(fontId) .. " but no font factory is composed")
  local supplied = self._fontFor(fontId)
  assert(
    type(supplied) == "table" and type(supplied.drawLine) == "function",
    "dialogue font factory must return a text renderer for font " .. tostring(fontId)
  )
  resolved = supplied --[[@as FieldDialogueRenderer.TextRenderer]]
  self._fonts[fontId] = resolved
  return resolved
end

-- Draws the player's selected HGSS user-frame through the shared window
-- primitive: the content-background fill plus the strip row named by the
-- manifest rect for the status frame index, composed by the audited
-- DrawFrameAndWindow2 tilemap around the content box. A status without a
-- frame index (a host that carries no player options) draws the fill with no
-- frame tiles rather than inventing one.
---@param status FieldDialogueController.Status
---@param layout FieldDialogueRenderer.Layout
function FieldDialogueRenderer:_drawFrame(status, layout)
  local background = self:_textFor(status):windowBackgroundColor()
  assert(self._window, "dialogue renderer owns no window primitive"):drawWindow(
    layout.box,
    status.frameIndex,
    background
  )
end

-- Draws the generated continuation phase while the controller waits at a
-- boundary. Timing and phase selection belong to the controller.

---@param status FieldDialogueController.Status
---@param layout FieldDialogueRenderer.Layout
function FieldDialogueRenderer:_drawCursor(status, layout)
  if not status.waiting or status.cursorPhase == nil then
    return
  end
  local lg = assert(self._graphics)
  local frameIndex = status.frameIndex
  if frameIndex == nil then
    return
  end
  assert(self._manifest.dialogueFrames.continueCursor)
  local quads = assert(self._cursorQuadCache)[frameIndex]
  local quad = assert(quads)[status.cursorPhase]
  local placement = assert(layout.cursor, "dialogue layout must supply a cursor rectangle")
  lg.setColor(1, 1, 1, 1)
  local cursorLease = self._cursorLease
  if cursorLease ~= nil then
    ImageSampling.draw(lg, cursorLease, quad, placement.x, placement.y)
    return
  end
  lg.draw(assert(self._cursorImage), quad, placement.x, placement.y)
end

-- Draws the source screen-focus indicator (the YESNO printer control
-- graphic) once, when the reveal has reached a focus_indicator token: the
-- last visible control in source order wins. Placement is window-relative,
-- not a text-cursor advance: the right edge of the content window, without
-- subtracting the text inset. The indicator and the continuation cursor are
-- distinct source concepts and never suppress each other.

---@param status FieldDialogueController.Status
---@param layout FieldDialogueRenderer.Layout
function FieldDialogueRenderer:_drawFocusIndicator(status, layout)
  if not self._focusIndicatorEnabled then
    return
  end
  local lines = status.scrollLines or status.visibleLines
  local tokensByLine = {}
  for _, line in ipairs(lines) do
    tokensByLine[#tokensByLine + 1] = line.tokens or line
  end
  local field = FieldTextRenderer.lastVisibleFocusField(tokensByLine)
  if field ~= nil then
    local frameIndex = assert(status.frameIndex, "focus indicator dialogue has no frame index")
    self:_textFor(status):drawFocusIndicator(
      field,
      layout.box.x + layout.box.width - FieldFontCache.FOCUS_FRAME_WIDTH,
      layout.box.y,
      assert(self._window):framePalette(frameIndex)
    )
  end
end

-- Draws the dialogue from a resolved host presentation. No-op (and no state
-- touched) when the controller is closed, this renderer is disposed, or the
-- resolved placement is not visible.
-- Restores canvas, shader, scissor, blend, depth, wireframe, cull, and color
-- afterwards so the HUD and host overlays draw normally. The presentation
-- origin/scale bottom-centers the 256x48 strip inside the host bounds; every
-- host resolves it through DialoguePresentationLayout.compute and hands it
-- here, so this renderer owns no host policy or scale derivation.

---@param controller FieldDialogueController
---@param presentation DialoguePresentationLayout.Presentation?
function FieldDialogueRenderer:draw(controller, presentation)
  -- Inactive (closed) is a pure no-op and requires no presentation; an
  -- inactive draw must not touch graphics state or validate parameters.
  -- The presentation is only required for the active path.
  if not controller or not controller:isModal() or not self._window then
    return
  end
  local layout = assert(presentation, "FieldDialogueRenderer:draw requires a resolved dialogue presentation")
  if layout.visible == false then
    return
  end
  local placement =
    assert(layout.placement, "FieldDialogueRenderer:draw requires a resolved dialogue presentation placement")
  local lg = assert(self._graphics)
  local status = controller:status()
  -- The transformed strip and its visible host region arrive resolved with
  -- the presentation: source text geometry never carries host fields, and
  -- input-free dialogue keeps its existing layout and timing.
  -- Everything draws in reference-canvas coordinates under one
  -- translate(origin) + scale transform; the theme never returns
  -- screen-mapped rects, so nothing is scaled twice.
  LogicalSurface.draw(lg, placement, function()
    self:_drawFrame(status, layout)
    -- Scrolling lines travel above the content origin, so text always
    -- draws under the text-window clip; the frame, focus indicator, and
    -- continuation cursor stay outside it.
    LogicalSurface.clip(lg, layout.text, function()
      local lines = status.scrollLines or status.visibleLines
      local scrollOffset = status.scrollLines and status.scrollOffsetY or 0
      local lineY = layout.text.y - scrollOffset
      for _, line in ipairs(lines) do
        local tokens = line.tokens or line
        self:_textFor(status):drawLine(tokens, layout.text.x, lineY)
        lineY = lineY + status.lineHeight + status.lineSpacing
      end
    end)
    self:_drawFocusIndicator(status, layout)
    self:_drawCursor(status, layout)
  end)
end

function FieldDialogueRenderer:release()
  if self._ownsWindow and self._window ~= nil then
    self._window:release()
  end
  if self._window ~= nil then
    self._window = nil
  end
  local pool = self._pool
  self._pool = nil
  local lease = self._cursorLease
  self._cursorLease = nil
  if pool ~= nil then
    if lease ~= nil then
      pool:release(lease)
    end
  elseif self._cursorImage and self._cursorImage.release then
    self._cursorImage:release()
  end
  self._cursorImage = nil
  self._cursorQuadCache = nil
end

return FieldDialogueRenderer
