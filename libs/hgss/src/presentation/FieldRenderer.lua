-- Adapts HGSS field presentation state into the frame consumed by
-- the concrete Nintendo DS LÖVE renderer.

local FieldLightProfile = require("libs.assets.src.field.FieldLightProfile")
local GxRenderer = require("libs.nds.src.love.GxRenderer")
local RenderQueue = require("libs.hgss.src.presentation.RenderQueue")
local SplParticleDraw = require("libs.hgss.src.presentation.SplParticleDraw")
local NativeDisplay = require("libs.ui.src.NativeDisplay")

-- Resolves the ceil-allocated physical capture dimensions from the live
-- field viewport. Accepts the viewport record or a bare world rectangle so
-- capture stays viewport-local: a nonzero viewport origin never shifts the
-- source-local image pixels.
---@param viewport table<string, unknown> live field viewport or bare world rectangle
---@return integer captureWidth
---@return integer captureHeight
local function liveCaptureDimensions(viewport)
  local rectangle = viewport.worldViewport or viewport
  assert(
    type(rectangle.width) == "number" and rectangle.width > 0 and rectangle.width < math.huge,
    "transition capture requires a positive finite live viewport width"
  )
  assert(
    type(rectangle.height) == "number" and rectangle.height > 0 and rectangle.height < math.huge,
    "transition capture requires a positive finite live viewport height"
  )
  return math.ceil(rectangle.width), math.ceil(rectangle.height)
end

---@alias FieldRenderer.CaptureLayers { world: GxRenderer.Canvas, objects: GxRenderer.Canvas?, objectCoverage: GxRenderer.Canvas? }

---@alias FieldRenderer.TextInk { r: number, g: number, b: number, a: number? }

---@alias FieldRenderer.TextPalette { foreground: FieldRenderer.TextInk, shadow: FieldRenderer.TextInk, background: FieldRenderer.TextInk }

---@class FieldRenderer.TransitionFrame
---@field blendAlpha number?
---@field wipe { rows: integer[][][], gatesBackgroundOnly: boolean?, gatesFieldOnly: boolean? }? native scanline window; by default everything outside is black, gatesFieldOnly leaves sprites above the cover
---@field sprites {visible: boolean, imageHandle: unknown?, position: {x: number, y: number}, affine: {translateX: number, translateY: number, scaleX: number, scaleY: number, rotation: number}, matrix: number[]?, image: {origin: {x: number, y: number}}, tint: {r: number, g: number, b: number}?, opacity: number?, paletteBlend: integer?}[] | nil
---@field affineValue number?
---@field motionBlur FieldRenderer.MotionBlur?
---@field requiresCurrentFieldLayers boolean? true when the source task consumes fresh world/object planes per tick
---@field whiteFadeAlpha number? source white palette fade within 0..1
---@field screenBrightness number? source engine master-brightness value, -16..16
---@field brightness number|table<string, unknown>? source engine master-brightness value or an opaque native task record
---@field scanlineOffsets integer[]? source HBlank BG0 horizontal offsets, one per native scanline
---@field particleSystem { draw: FieldRenderer.TransitionParticles? }? source particle mode state
---@field background { visible: boolean, imageHandle: love.Image?, scrollX: integer }? wrapping source text BG drawn above the field
---@field blend { brightness: integer? }? source BG0/backdrop brightness blend, -16..16
---@field window { visible: boolean?, x: integer, y: integer, scrollX: integer?, text: string?, palette: FieldRenderer.TextPalette? }? source BG2 text window in tiles
---@class FieldRenderer.TransitionParticles the 3D particle layer of a source task
---@field simulation SplParticleSimulation live emitters and particles
---@field textures table<integer, love.Image> repeat-wrapped drawable by source texture id
---@field textureAlphaUsage table<integer, table<string, unknown>>? compiled per-texture alpha coverage by source texture id
---@field textureFormats table<integer, integer>? raw NSBTX texture formats by source texture id
---@field aboveSprites boolean true when the layer outranks the sprite plane

---@class FieldRenderer.EdgeColorSnapshot observed edge colors by slot plus a presence marker
---@field [integer] integer? observed edge color by slot
---@field _hasEdgeColors boolean? presence marker

---@class FieldRenderer.FogSnapshot observed fog values plus a presence marker
---@field _hasFog boolean? presence marker
---@field enabled boolean? fog switch
---@field blendMode unknown? fog blend mode
---@field color integer? fog color
---@field alpha number? fog alpha
---@field offset number? fog offset
---@field slope number? fog slope
---@field table number[]? fog density values

---@class FieldRenderer.MotionBlur
---@field previous GxRenderer.Canvas
---@field current GxRenderer.Canvas
---@field composite GxRenderer.Canvas
---@field _canvases GxRenderer.Canvas[]
---@field _disposed boolean
---@field dispose fun(self: FieldRenderer.MotionBlur): boolean

---@class FieldRenderer
---@field gxRenderer GxRenderer
---@field stats table<string, unknown>
---@field _ownsRenderer boolean
---@field _queueScratch RenderQueueScratch
---@field _frame table<string, unknown> retained Gx frame record, overwritten every draw
---@field _graphics table<string, function> graphics boundary used for launch-owned plane snapshots
---@field _lightingProfile table<string, unknown>? profile identity of the cached lighting selection
---@field _lightingBucket integer? effective half-second bucket of the cached lighting selection
---@field _lightingRecord table<string, unknown>? cached lighting selection
---@field clearColor number[]?
---@field _geometryToken table<string, unknown>? opaque reuse token for the world geometry stage
---@field _resolveToken table<string, unknown>? opaque reuse token for the world resolve stage
---@field _spriteToken table<string, unknown>? opaque reuse token for the sprite stage
---@field _haveStageSnapshots boolean whether camera and environment snapshots are initialized
---@field _cameraView number[] last observed camera view values
---@field _cameraWorldProjection number[] last observed world projection values
---@field _cameraBillboardProjection number[] last observed billboard projection values
---@field _edgeColors FieldRenderer.EdgeColorSnapshot last observed edge colors by index
---@field _fogSnapshot FieldRenderer.FogSnapshot last observed fog values
---@field _stageClearColor number[]? last observed clear color values
---@field _stageLighting table<string, unknown>? last observed lighting selection identity
---@field _stageCameraZoom unknown last observed camera zoom
---@field _stagePixelScale unknown last observed presentation pixel scale
---@field _stageViewport table<string, number> last observed world viewport rectangle
---@field _stageTranslucencyMode unknown last observed backend translucency mode
---@field _stageSprites table[] last observed ordered sprite identities
---@field _stageSpriteRevs (number|boolean)[] last observed ordered sprite revisions
---@field _particlePass table<string, unknown>? lazily owned exact particle rasterizer
local FieldRenderer = {}
FieldRenderer.__index = FieldRenderer

---@param cached number[]
---@param live number[]|nil
---@return boolean changed whether some value differed (copies the live values when they do)
local function syncMatrixSnapshot(cached, live)
  if type(live) ~= "table" then
    return true
  end
  local changed = false
  for index = 1, 16 do
    if cached[index] ~= live[index] then
      changed = true
    end
  end
  if changed then
    for index = 1, 16 do
      cached[index] = live[index]
    end
  end
  return changed
end

---@param snapshot number[]
---@param live number[]
local function copyMatrixSnapshot(snapshot, live)
  for index = 1, 16 do
    snapshot[index] = live[index]
  end
end

-- Compares the eight edge colors by value and adopts the live values on
-- change. Missing indexes compare as nil on both sides.
---@param snapshot FieldRenderer.EdgeColorSnapshot
---@param live table<integer, integer>|nil
---@return boolean changed
local function syncEdgeColors(snapshot, live)
  if type(live) ~= "table" then
    if snapshot._hasEdgeColors then
      snapshot._hasEdgeColors = nil
      for index = 0, 7 do
        snapshot[index] = nil
      end
      return true
    end
    return false
  end
  local changed = snapshot._hasEdgeColors ~= true
  snapshot._hasEdgeColors = true
  for index = 0, 7 do
    if snapshot[index] ~= live[index] then
      changed = true
      snapshot[index] = live[index]
    end
  end
  return changed
end

-- Compares a fog record by value (scalar fields plus the full density
-- table) and adopts the live values on change.
---@param snapshot FieldRenderer.FogSnapshot
---@param live table<string, unknown>|nil
---@return boolean changed
local function syncFogSnapshot(snapshot, live)
  if type(live) ~= "table" then
    if snapshot._hasFog then
      snapshot._hasFog = nil
      for key, _ in pairs(snapshot) do
        if key ~= "_hasFog" and key ~= "table" then
          snapshot[key] = nil
        end
      end
      snapshot.table = nil
      return true
    end
    return false
  end
  local changed = snapshot._hasFog ~= true
  snapshot._hasFog = true
  for _, key in ipairs({ "enabled", "blendMode", "color", "alpha", "offset", "slope" }) do
    if snapshot[key] ~= live[key] then
      changed = true
      snapshot[key] = live[key]
    end
  end
  local liveTable = type(live.table) == "table" and live.table or nil
  local cachedTable = snapshot.table
  if liveTable == nil then
    if cachedTable ~= nil then
      snapshot.table = nil
      changed = true
    end
  else
    if type(cachedTable) ~= "table" then
      cachedTable = {}
      snapshot.table = cachedTable
      changed = true
    end
    if #cachedTable ~= #liveTable then
      changed = true
    end
    for index = 1, #liveTable do
      if cachedTable[index] ~= liveTable[index] then
        changed = true
      end
      cachedTable[index] = liveTable[index]
    end
    for index = #cachedTable, #liveTable + 1, -1 do
      cachedTable[index] = nil
    end
  end
  return changed
end

-- Selects the active time-of-day lighting record from a runtime render
-- environment: the normalized lighting profile plus the optional
-- presentation time override. Needs only environment state, never scene
-- geometry or map identity. The selection is cached by profile identity
-- plus the effective half-second bucket and reused while both are stable.
---@param renderEnvironment table<string, unknown>
---@return table<string, unknown>?
function FieldRenderer:_selectedLighting(renderEnvironment)
  local profile = renderEnvironment.lighting
  if profile == nil or profile.records == nil then
    return nil
  end
  local timeSeconds = renderEnvironment.fieldTimeSeconds or FieldLightProfile.DEFAULT_TIME_SECONDS
  local bucket = FieldLightProfile.bucket(timeSeconds)
  if self._lightingProfile == profile and self._lightingBucket == bucket then
    return self._lightingRecord
  end
  local record = FieldLightProfile.select(profile, timeSeconds)
  self._lightingProfile = profile
  self._lightingBucket = bucket
  self._lightingRecord = record
  return record
end

---@param opts table<string, unknown>?
---@return FieldRenderer
function FieldRenderer.new(opts)
  opts = opts or {}
  local gxRenderer = opts.gxRenderer
  local ownsRenderer = gxRenderer == nil
  if gxRenderer == nil then
    local backendOpts = {}
    for key, value in pairs(opts) do
      backendOpts[key] = value
    end
    gxRenderer = GxRenderer.new(backendOpts)
  end
  return setmetatable({
    gxRenderer = gxRenderer,
    stats = gxRenderer.stats,
    _ownsRenderer = ownsRenderer,
    clearColor = opts.clearColor,
    _queueScratch = RenderQueue.newScratch(),
    _graphics = opts.graphics or (love and love.graphics),
    _frame = {},
    _lightingProfile = nil,
    _lightingBucket = nil,
    _lightingRecord = nil,
    -- Opaque stage tokens and the dependency snapshots they were minted
    -- from: a token survives only while every pixel-affecting input of
    -- its stage compares equal to these snapshots. Tokens are replaced
    -- (never mutated) on change and dropped on capture or untrusted
    -- draws, so the backend can never hit a stage the field no longer
    -- proves unchanged.
    _geometryToken = nil,
    _resolveToken = nil,
    _spriteToken = nil,
    _haveStageSnapshots = false,
    _cameraView = {},
    _cameraWorldProjection = {},
    _cameraBillboardProjection = {},
    _edgeColors = {},
    _fogSnapshot = {},
    _stageClearColor = nil,
    _stageLighting = nil,
    _stageCameraZoom = nil,
    _stagePixelScale = nil,
    _stageViewport = {},
    _stageTranslucencyMode = nil,
    _stageSprites = {},
    _stageSpriteRevs = {},
    -- Last successful normal world draw's pick facts: copied matrices and
    -- viewport plus host-space actor rects, replaced (never mutated) per
    -- frame. Capture/transition draws never replace these facts.
    _presentedFrameId = 0,
    _presentedFacts = nil,
  }, FieldRenderer)
end

---@param renderEnvironment table<string, unknown> runtime lighting, edge-color, and fog state, plus `postprocess = false` for a scene with edge marking off; a full scene runtime stays structurally valid here
---@param camera table<string, unknown>
---@param worldParts table[][]?
---@param spriteItems table[]?
---@param viewport table<string, unknown>
---@param alpha number
---@param presentationPixelScale integer?
---@param captureLayers boolean? return the world's resolved color and object surfaces
---@param captureOnly boolean? omit presentation output and return only the requested planes
---@param captureSlot FieldRenderer.Capture? reusable launch-owned record; compatible ticks reuse its surfaces in place
---@param retentionInput table<string, unknown>? optional trusted normal-field descriptor with a `lanes` array; only the ordinary world draw supplies it
---@return FieldRenderer.CaptureLayers?
function FieldRenderer:draw(
  renderEnvironment,
  camera,
  worldParts,
  spriteItems,
  viewport,
  alpha,
  presentationPixelScale,
  captureLayers,
  captureOnly,
  captureSlot,
  retentionInput
)
  assert(captureOnly ~= true or captureLayers == true, "capture-only field draws request planes")
  local trustedRetention = retentionInput ~= nil and captureLayers ~= true and captureOnly ~= true
  local viewMatrix = camera:view(alpha)
  local worldProjection = camera:projection()
  local billboardProjection = camera:billboardProjection(renderEnvironment.billboardDepthOffsetTiles)
  local queue
  if trustedRetention then
    queue = RenderQueue.buildInto(
      worldParts or {},
      viewMatrix,
      worldProjection,
      billboardProjection,
      self._queueScratch,
      retentionInput
    )
  else
    queue =
      RenderQueue.buildInto(worldParts or {}, viewMatrix, worldProjection, billboardProjection, self._queueScratch)
  end
  -- The retained Gx frame record is overwritten every draw: no per-frame
  -- frame allocation remains on the steady 3D path. Assigning nil clears
  -- the optional presentation scale on sprite-less frames.
  local frame = self._frame
  frame.lighting = self:_selectedLighting(renderEnvironment)
  frame.edgeColors = renderEnvironment.edgeColors
  frame.fog = renderEnvironment.fog
  -- A scene that turns edge marking off (the trade sequence's send and
  -- receive scenes, or any translucent model) skips the edge/fog/AA resolve.
  frame.postprocess = renderEnvironment.postprocess
  frame.viewMatrix = viewMatrix
  frame.cameraZoom = camera.zoom
  frame.presentationPixelScale = presentationPixelScale
  frame.worldProjection = worldProjection
  frame.billboardProjection = billboardProjection
  frame.clearColor = self.clearColor
  frame.queue = queue
  frame.spriteItems = spriteItems
  frame.viewport = viewport
  frame.captureLayers = captureLayers
  if trustedRetention then
    frame.retention = self:_retentionForFrame(
      renderEnvironment,
      camera,
      spriteItems,
      viewport,
      presentationPixelScale,
      viewMatrix,
      worldProjection,
      billboardProjection
    )
  else
    self:_invalidateStageTokens()
    frame.retention = nil
  end
  local capture
  if captureLayers then
    local graphics = assert(self._graphics, "field plane capture requires the LÖVE graphics boundary")
    local captureWidth, captureHeight = liveCaptureDimensions(viewport)
    if captureSlot ~= nil then
      assert(
        type(captureSlot) == "table" and type(captureSlot._canvases) == "table",
        "reused transition captures stay launch-owned"
      )
      assert(not captureSlot._disposed, "reused transition captures outlive their disposal")
    end
    -- A compatible slot renders straight into its own world canvas and
    -- copies each fresh scratch plane back over it, so the tick allocates
    -- no new surface; any other tick goes through a transient target that
    -- releases afterwards, keeping the slot's record untouched on failure.
    local compatibleSlot = captureSlot ~= nil
      and captureSlot.world ~= nil
      and captureSlot.world:getWidth() == captureWidth
      and captureSlot.world:getHeight() == captureHeight
    local presentationTarget
    if compatibleSlot then
      presentationTarget = assert(captureSlot).world
    else
      presentationTarget = graphics.newCanvas(captureWidth, captureHeight, {
        format = "rgba8",
        readable = true,
        dpiscale = 1,
      })
    end
    local previousCanvas = graphics.getCanvas()
    local previousViewport = frame.viewport
    local previousCaptureLayers = frame.captureLayers
    local ok, result = pcall(function()
      -- Capture through one viewport-local presentation target at the live
      -- dimensions, using the same ordinary projections as the live field.
      -- The world snapshot keeps presentation pixels while the source
      -- transition keeps interpreting native 256x192 commands.
      frame.viewport = {
        worldViewport = { x = 0, y = 0, width = captureWidth, height = captureHeight },
      }
      frame.captureLayers = true
      graphics.setCanvas(presentationTarget)
      local layers = self.gxRenderer:draw(frame)
      return self:_captureLayers(
        assert(layers, "GxRenderer must publish requested field planes"),
        captureWidth,
        captureHeight,
        captureSlot
      )
    end)
    local restored, restoreError = pcall(function()
      graphics.setCanvas(previousCanvas)
      frame.viewport = previousViewport
      frame.captureLayers = previousCaptureLayers
    end)
    if not compatibleSlot then
      presentationTarget:release()
    end
    if not ok then
      -- A failed tick never publishes a partial frame: replacement
      -- canvases already released inside the copy, while a reused slot
      -- keeps its last accepted record.
      error(result, 0)
    end
    if not restored then
      result:dispose()
      error(restoreError, 0)
    end
    capture = result
  end
  frame.captureLayers = nil
  if not captureOnly then
    if capture == nil then
      -- The ordinary path owns no acquired capture planes, so a terminal
      -- raster failure propagates directly with no cleanup to unwind.
      self.gxRenderer:draw(frame)
    else
      local drawOk, drawError = pcall(self.gxRenderer.draw, self.gxRenderer, frame)
      if not drawOk then
        capture:dispose()
        error(drawError, 0)
      end
    end
    if captureLayers ~= true then
      self:_publishPresentedFacts(viewMatrix, worldProjection, viewport)
    end
  end
  return capture
end

---@param renderEnvironment table<string, unknown> runtime field render state
---@param camera table<string, unknown> current source-tick field camera
---@param worldParts table[][]? current field world planes
---@param spriteItems table[]? current field object plane
---@param viewport table<string, unknown> current field viewport
---@param alpha number current field interpolation alpha
---@param presentationPixelScale integer? presentation scale for sprite composition
---@param slot FieldRenderer.Capture? reusable launch-owned record; nil keeps the standalone one-shot path
---@return FieldRenderer.Capture launch-owned presentation-sized planes
function FieldRenderer:captureTransitionLayers(
  renderEnvironment,
  camera,
  worldParts,
  spriteItems,
  viewport,
  alpha,
  presentationPixelScale,
  slot
)
  return assert(
    self:draw(
      renderEnvironment,
      camera,
      worldParts,
      spriteItems,
      viewport,
      alpha,
      presentationPixelScale,
      true,
      true,
      slot
    ),
    "transition tick capture publishes its presentation planes"
  )
end

-- Borrowed read of the last successfully presented normal world frame's
-- pick facts, or nil when no normal frame has presented yet. The returned
-- record is immutable by contract and replaced (never mutated) by the next
-- normal draw: consumers needing stability across frames hold the record
-- itself, which no later draw mutates. View/projection are copied values in
-- column-major order; the viewport is a host-logical copy; actors carry
-- stable actor identity with host-space exact rects and depth.
---@return table<string, unknown>?
function FieldRenderer:presentedFrameFacts()
  return self._presentedFacts
end

---@param items table[]
local function clear(items)
  for index = #items, 1, -1 do
    items[index] = nil
  end
end

-- Drops every retained stage token. Capture, transition, and untrusted
-- draws never claim reuse, and the next trusted draw mints fresh tokens
-- after its own full comparison.
function FieldRenderer:_invalidateStageTokens()
  self._geometryToken = nil
  self._resolveToken = nil
  self._spriteToken = nil
end

-- Compares the ordered sprite lane by item identity plus per-item
-- revision. Items without a numeric revision make the lane unknown:
-- only sprite reuse is disabled, never world geometry or resolve.
---@param spriteItems table[]?
---@return boolean unknown
---@return boolean changed
function FieldRenderer:_syncSpriteLane(spriteItems)
  local count = spriteItems ~= nil and #spriteItems or 0
  if count > 0 then
    for _, item in ipairs(assert(spriteItems)) do
      if type(item.renderRevision) ~= "number" then
        clear(self._stageSprites)
        clear(self._stageSpriteRevs)
        return true, false
      end
    end
  end
  local changed = #self._stageSprites ~= count
  if not changed then
    for index = 1, count do
      local item = assert(spriteItems)[index]
      if self._stageSprites[index] ~= item or self._stageSpriteRevs[index] ~= item.renderRevision then
        changed = true
        break
      end
    end
  end
  clear(self._stageSprites)
  clear(self._stageSpriteRevs)
  if spriteItems ~= nil then
    for index, item in ipairs(spriteItems) do
      self._stageSprites[index] = item
      self._stageSpriteRevs[index] = item.renderRevision
    end
  end
  return false, changed
end

-- Compares the world viewport rectangle and adopts the live values.
-- Dimensions feed the geometry stage (they size the raster targets);
-- the origin additionally feeds sprite picking.
---@param viewport table<string, unknown>
---@return boolean dimsChanged
---@return boolean anyChanged
function FieldRenderer:_syncViewport(viewport)
  local rectangle = viewport.worldViewport or viewport
  assert(
    type(rectangle.x) == "number"
      and type(rectangle.y) == "number"
      and type(rectangle.width) == "number"
      and type(rectangle.height) == "number",
    "stage snapshots need a host-logical world viewport"
  )
  local snapshot = self._stageViewport
  local dimsChanged = snapshot.width ~= rectangle.width or snapshot.height ~= rectangle.height
  local anyChanged = dimsChanged or snapshot.x ~= rectangle.x or snapshot.y ~= rectangle.y
  snapshot.x = rectangle.x
  snapshot.y = rectangle.y
  snapshot.width = rectangle.width
  snapshot.height = rectangle.height
  return dimsChanged, anyChanged
end

-- Compares the clear color by value and adopts the live values.
---@return boolean changed
function FieldRenderer:_syncClearColor()
  local live = self.clearColor
  local snapshot = self._stageClearColor
  if live == nil then
    if snapshot ~= nil then
      self._stageClearColor = nil
      return true
    end
    return false
  end
  if type(snapshot) ~= "table" then
    self._stageClearColor = { live[1], live[2], live[3], live[4] }
    return true
  end
  if snapshot[1] ~= live[1] or snapshot[2] ~= live[2] or snapshot[3] ~= live[3] or snapshot[4] ~= live[4] then
    snapshot[1], snapshot[2], snapshot[3], snapshot[4] = live[1], live[2], live[3], live[4]
    return true
  end
  return false
end

-- Builds the opaque stage tokens for one trusted normal draw from the
-- actual producer identities, revisions, and effective camera and
-- environment values. A new token object is minted only when that
-- stage's inputs changed; unknown lanes publish no keys at all.
---@param renderEnvironment table<string, unknown>
---@param camera table<string, unknown>
---@param spriteItems table[]?
---@param viewport table<string, unknown>
---@param presentationPixelScale integer?
---@param viewMatrix number[]
---@param worldProjection number[]
---@param billboardProjection number[]
---@return table<string, unknown>? retention
function FieldRenderer:_retentionForFrame(
  renderEnvironment,
  camera,
  spriteItems,
  viewport,
  presentationPixelScale,
  viewMatrix,
  worldProjection,
  billboardProjection
)
  local queueFresh, queueStable = RenderQueue.retainedStatus(self._queueScratch)
  local viewChanged = syncMatrixSnapshot(self._cameraView, viewMatrix)
  local worldChanged = syncMatrixSnapshot(self._cameraWorldProjection, worldProjection)
  local billboardChanged = syncMatrixSnapshot(self._cameraBillboardProjection, billboardProjection)
  local cameraChanged = viewChanged or worldChanged or billboardChanged
  local dimsChanged, viewportChanged = self:_syncViewport(viewport)
  local clearChanged = self:_syncClearColor()
  local lighting = self:_selectedLighting(renderEnvironment)
  local lightingChanged = self._stageLighting ~= lighting
  self._stageLighting = lighting
  local translucencyChanged = self._stageTranslucencyMode ~= self.gxRenderer.translucencyMode
  self._stageTranslucencyMode = self.gxRenderer.translucencyMode
  local edgeChanged = syncEdgeColors(self._edgeColors, renderEnvironment.edgeColors)
  local fogChanged = syncFogSnapshot(self._fogSnapshot, renderEnvironment.fog)
  local zoomChanged = self._stageCameraZoom ~= camera.zoom
  self._stageCameraZoom = camera.zoom
  local scaleChanged = self._stagePixelScale ~= presentationPixelScale
  self._stagePixelScale = presentationPixelScale
  local spriteUnknown, spriteLaneChanged = self:_syncSpriteLane(spriteItems)
  local firstObservation = not self._haveStageSnapshots
  self._haveStageSnapshots = true
  if not queueStable then
    return nil
  end
  local worldStageChanged = firstObservation
    or not queueFresh
    or cameraChanged
    or dimsChanged
    or clearChanged
    or lightingChanged
    or translucencyChanged
  local resolveChanged = worldStageChanged or edgeChanged or fogChanged or zoomChanged
  local spriteChanged = worldStageChanged
    or spriteLaneChanged
    or fogChanged
    or lightingChanged
    or scaleChanged
    or viewportChanged
  if worldStageChanged or self._geometryToken == nil then
    self._geometryToken = {}
  end
  if resolveChanged or self._resolveToken == nil then
    self._resolveToken = {}
  end
  local spriteCount = spriteItems ~= nil and #spriteItems or 0
  if spriteUnknown or spriteCount == 0 then
    self._spriteToken = nil
  elseif spriteChanged or self._spriteToken == nil then
    self._spriteToken = {}
  end
  return {
    geometryKey = self._geometryToken,
    resolveKey = self._resolveToken,
    spriteKey = self._spriteToken,
  }
end

-- Publishes one fresh immutable record per successful normal presentation:
-- camera, projection and viewport scalars are always copied into new
-- subrecords (baseline-exact publication identity), while fully identified
-- backend actor facts are reused by reference instead of being recopied.
-- Capture, suppressed, and failed draws never reach it.
---@param viewMatrix number[] camera-owned live view array
---@param worldProjection number[] camera-owned persistent projection array
---@param viewport table<string, unknown> live field viewport
function FieldRenderer:_publishPresentedFacts(viewMatrix, worldProjection, viewport)
  local rectangle = viewport.worldViewport or viewport
  assert(
    type(rectangle.x) == "number"
      and type(rectangle.y) == "number"
      and type(rectangle.width) == "number"
      and type(rectangle.height) == "number",
    "presented frame facts need a host-logical world viewport"
  )
  local view = {}
  copyMatrixSnapshot(view, viewMatrix)
  local projection = {}
  copyMatrixSnapshot(projection, worldProjection)
  local worldViewport = {
    x = rectangle.x,
    y = rectangle.y,
    width = rectangle.width,
    height = rectangle.height,
  }
  local facts = self.gxRenderer:presentedSpriteFacts()
  local actors = facts
  for _, fact in ipairs(facts) do
    if fact.actorId == nil then
      actors = {}
      for _, entry in ipairs(facts) do
        if entry.actorId ~= nil then
          actors[#actors + 1] = entry
        end
      end
      break
    end
  end
  self._presentedFrameId = self._presentedFrameId + 1
  self._presentedFacts = {
    frameId = self._presentedFrameId,
    view = assert(view),
    projection = assert(projection),
    worldViewport = assert(worldViewport),
    actors = actors,
  }
end
-- scaled from the native 256x192 screen to the destination viewport.
---@param self FieldRenderer renderer owning the exact particle rasterizer
---@param graphics table<string, function> host graphics namespace
---@param particles FieldRenderer.TransitionParticles
---@param native { x: number, y: number, scale: number } native screen placement
local function drawTransitionParticles(self, graphics, particles, native)
  local function resolveTexture(_, particle, child)
    return assert(particles.textures[child ~= nil and child.texNo or particle.texNo], "particle texture is uploaded")
  end
  if self._particlePass == nil then
    local BattlePicturePass = require("libs.hgss.src.presentation.BattlePicturePass")
    self._particlePass = BattlePicturePass.new(self._graphics or graphics)
  end
  graphics.push()
  graphics.translate(native.x, native.y)
  graphics.scale(native.scale, native.scale)
  SplParticleDraw.draw(graphics, self._particlePass, particles.simulation, {
    centerX = NativeDisplay.WIDTH / 2,
    centerY = NativeDisplay.HEIGHT / 2,
    resolveTexture = resolveTexture,
    textureAlphaUsage = particles.textureAlphaUsage,
    textureFormats = particles.textureFormats,
  })
  graphics.pop()
end

---@param capture { world: GxRenderer.Canvas, objects: GxRenderer.Canvas? } launch-owned presentation-sized planes
---@param transitionFrame FieldRenderer.TransitionFrame source transition sprites and coefficients
---@param destination { x: number, y: number, width: number, height: number } live field viewport
---@param text { drawTextWithPalette: fun(content: string, x: number, y: number, palette: FieldRenderer.TextPalette) }? field font services, required when the frame shows window text
function FieldRenderer:drawTransition(capture, transitionFrame, destination, text)
  local graphics = assert(self._graphics, "transition field composition requires host graphics")
  assert(capture and capture.world, "transition composition requires its launch-owned world plane")
  local captureWidth = capture.world:getWidth()
  local captureHeight = capture.world:getHeight()
  assert(captureWidth > 0 and captureHeight > 0, "transition composition requires positive capture planes")
  if capture.objects ~= nil then
    assert(
      capture.objects:getWidth() == captureWidth and capture.objects:getHeight() == captureHeight,
      "transition object plane matches the captured world plane"
    )
  end
  assert(
    type(destination) == "table"
      and type(destination.x) == "number"
      and type(destination.y) == "number"
      and type(destination.width) == "number"
      and type(destination.height) == "number"
      and destination.width > 0
      and destination.height > 0,
    "transition destination is a positive live viewport"
  )
  -- Native HBlank offsets, sprite anchors, name-window placement, and the
  -- text band stay in 256x192 source units placed uniformly in the centre
  -- of the live viewport; physical field pixels blit through the
  -- capture-to-destination transform. Wipe spans touching a native edge
  -- extend to the viewport edge so a wide viewport is covered the same
  -- way. Full-field wipe scanlines instead cover the destination height
  -- directly: the stencil is a coverage mask over the captured field, not
  -- aspect-preserving sprite geometry, so a fully open wipe reveals every
  -- destination row on viewports taller than the native aspect.
  local nativeScale = math.min(destination.width / NativeDisplay.WIDTH, destination.height / NativeDisplay.HEIGHT)
  local native = {
    x = destination.x + (destination.width - NativeDisplay.WIDTH * nativeScale) / 2,
    y = destination.y + (destination.height - NativeDisplay.HEIGHT * nativeScale) / 2,
    scale = nativeScale,
  }
  local function nativeSpanX(left, right)
    local x0 = left <= 0 and destination.x or native.x + left * nativeScale
    local x1 = right >= NativeDisplay.WIDTH and destination.x + destination.width or native.x + right * nativeScale
    return x0, x1 - x0
  end
  local captureScaleX = destination.width / captureWidth
  local captureScaleY = destination.height / captureHeight
  local blend = transitionFrame.blendAlpha and transitionFrame.blendAlpha / 16 or 1
  local wipe = transitionFrame.wipe
  assert(blend >= 0 and blend <= 1, "source blend coefficient stays within 0..16")

  graphics.push("all")
  local ok, result = pcall(function()
    graphics.setShader()
    graphics.setBlendMode("alpha", "alphamultiply")
    if wipe ~= nil then
      assert(type(wipe.rows) == "table" and #wipe.rows == NativeDisplay.HEIGHT, "source wipe has native scanlines")
      local rowH = destination.height / NativeDisplay.HEIGHT
      graphics.stencil(function()
        for y, spans in ipairs(wipe.rows) do
          for _, span in ipairs(spans) do
            local left, right = span[1], span[2]
            assert(left >= 0 and right <= NativeDisplay.WIDTH and right >= left, "source wipe span is native bounded")
            if right > left then
              local x, width = nativeSpanX(left, right)
              graphics.rectangle("fill", x, destination.y + (y - 1) * rowH, width, rowH)
            end
          end
        end
      end, "replace", 1, true)
      if not wipe.gatesBackgroundOnly then
        graphics.setColor(0, 0, 0, 1)
        graphics.rectangle("fill", destination.x, destination.y, destination.width, destination.height)
        graphics.setStencilTest("equal", 1)
      end
    end
    if transitionFrame.motionBlur ~= nil then
      local motionBlur = assert(transitionFrame.motionBlur, "encounter motion blur draws while attached")
      assert(not motionBlur._disposed, "disposed encounter motion blur cannot draw")
      local composite = assert(motionBlur.composite, "encounter motion blur draws its composite plane")
      graphics.setBlendMode("replace", "premultiplied")
      graphics.setColor(1, 1, 1, blend)
      graphics.draw(
        composite,
        destination.x,
        destination.y,
        0,
        destination.width / composite:getWidth(),
        destination.height / composite:getHeight()
      )
      graphics.setBlendMode("alpha", "alphamultiply")
    else
      graphics.setColor(1, 1, 1, 1)
      local scanlineOffsets = transitionFrame.scanlineOffsets
      if scanlineOffsets ~= nil then
        assert(
          type(scanlineOffsets) == "table" and #scanlineOffsets == NativeDisplay.HEIGHT,
          "source HBlank transitions carry one horizontal offset per native scanline"
        )
      end
      -- BG0 holds the whole 3D field, map objects included, so its HBlank
      -- scroll moves both captured planes.
      local function drawFieldPlane(plane)
        if scanlineOffsets == nil then
          graphics.draw(plane, destination.x, destination.y, 0, captureScaleX, captureScaleY)
          return
        end
        local imageWidth = captureWidth
        local imageHeight = captureHeight
        local sampleScaleX = imageWidth / NativeDisplay.WIDTH
        local sampleScaleY = imageHeight / NativeDisplay.HEIGHT
        local y = 1
        while y <= NativeDisplay.HEIGHT do
          local offset = scanlineOffsets[y]
          assert(type(offset) == "number" and offset % 1 == 0, "source scanline offsets are integer pixels")
          -- HBlank offsets wrap in native units; the wrapped offset samples
          -- the physical capture at the matching source fraction.
          local wrappedOffset = offset % NativeDisplay.WIDTH
          local endY = y + 1
          while endY <= NativeDisplay.HEIGHT do
            local nextOffset = scanlineOffsets[endY]
            assert(type(nextOffset) == "number" and nextOffset % 1 == 0, "source scanline offsets are integer pixels")
            if nextOffset % NativeDisplay.WIDTH ~= wrappedOffset then
              break
            end
            endY = endY + 1
          end
          local sourceY = (y - 1) * sampleScaleY
          local groupHeight = (endY - y) * sampleScaleY
          local sourceX = wrappedOffset * sampleScaleX
          local firstWidth = imageWidth - sourceX
          local firstQuad = graphics.newQuad(sourceX, sourceY, firstWidth, groupHeight, imageWidth, imageHeight)
          local destinationY = destination.y + (y - 1) * (destination.height / NativeDisplay.HEIGHT)
          graphics.draw(plane, firstQuad, destination.x, destinationY, 0, captureScaleX, captureScaleY)
          if sourceX > 0 then
            local secondQuad = graphics.newQuad(0, sourceY, sourceX, groupHeight, imageWidth, imageHeight)
            graphics.draw(
              plane,
              secondQuad,
              destination.x + firstWidth * captureScaleX,
              destinationY,
              0,
              captureScaleX,
              captureScaleY
            )
          end
          y = endY
        end
      end
      drawFieldPlane(capture.world)
      if capture.objects ~= nil then
        drawFieldPlane(capture.objects)
      end
    end
    local blendBrightness = transitionFrame.blend and transitionFrame.blend.brightness
    if blendBrightness ~= nil then
      -- G2_SetBlendBrightness over the field BG0 and the backdrop.
      assert(blendBrightness >= -16 and blendBrightness <= 16, "source blend brightness stays within -16..16")
      local shade = blendBrightness < 0 and 0 or 1
      graphics.setColor(shade, shade, shade, math.abs(blendBrightness) / 16)
      graphics.rectangle("fill", destination.x, destination.y, destination.width, destination.height)
    end
    local background = transitionFrame.background
    local bandImage = background ~= nil and background.visible and background.imageHandle or nil
    if background ~= nil and bandImage ~= nil then
      if wipe ~= nil then
        graphics.setStencilTest("equal", 1)
      end
      -- Text BGs wrap on hardware: the band repeats at its native period
      -- across the whole viewport.
      local image = bandImage
      local period = image:getWidth() * nativeScale
      local originX = native.x - (background.scrollX % image:getWidth()) * nativeScale
      local firstX = originX - math.ceil((originX - destination.x) / period) * period
      graphics.setColor(1, 1, 1, blend)
      local x = firstX
      while x < destination.x + destination.width do
        graphics.draw(image, x, native.y, 0, nativeScale, nativeScale)
        x = x + period
      end
      if wipe ~= nil and wipe.gatesBackgroundOnly then
        graphics.setStencilTest()
      end
    end
    if wipe ~= nil and wipe.gatesFieldOnly then
      graphics.setStencilTest()
    end
    local particles = transitionFrame.particleSystem and transitionFrame.particleSystem.draw
    if particles ~= nil and not particles.aboveSprites then
      drawTransitionParticles(self, graphics, particles, native)
    end
    for _, sprite in ipairs(transitionFrame.sprites or {}) do
      if sprite.visible then
        assert(sprite.imageHandle ~= nil, "visible source sprites have launch-owned GPU images")
        local x = sprite.position.x / 4096 + sprite.affine.translateX
        local y = sprite.position.y / 4096 + sprite.affine.translateY
        local scaleSpriteX = sprite.affine.scaleX
        local scaleSpriteY = sprite.affine.scaleY
        local rotation = math.rad(sprite.affine.rotation)
        if sprite.matrix ~= nil then
          x = sprite.matrix[1] / 4096
          y = sprite.matrix[2] / 4096
        elseif (transitionFrame.affineValue or 0) ~= 0 then
          local affine = transitionFrame.affineValue / 4096
          scaleSpriteX = scaleSpriteX * affine
          scaleSpriteY = scaleSpriteY * affine
        end
        local tint = sprite.tint or { r = 1, g = 1, b = 1 }
        local opacity = sprite.opacity or 1
        -- A palette blended toward black by n/16 scales every colour.
        local shade = 1 - (sprite.paletteBlend or 0) / 16
        assert(tint.r >= 0 and tint.r <= 1, "transition sprite red tint stays within 0..1")
        assert(tint.g >= 0 and tint.g <= 1, "transition sprite green tint stays within 0..1")
        assert(tint.b >= 0 and tint.b <= 1, "transition sprite blue tint stays within 0..1")
        assert(opacity >= 0 and opacity <= 1, "transition sprite opacity stays within 0..1")
        graphics.setColor(tint.r * shade, tint.g * shade, tint.b * shade, blend * opacity)
        graphics.draw(
          sprite.imageHandle,
          native.x + x * nativeScale,
          native.y + y * nativeScale,
          rotation,
          scaleSpriteX * nativeScale,
          scaleSpriteY * nativeScale,
          -sprite.image.origin.x,
          -sprite.image.origin.y
        )
      end
    end
    if particles ~= nil and particles.aboveSprites then
      drawTransitionParticles(self, graphics, particles, native)
    end
    local window = transitionFrame.window
    if window ~= nil and window.visible and window.text ~= nil then
      assert(text ~= nil, "transition window text draws through the field font services")
      -- A text BG wraps at 256 pixels; the window prints at its tile
      -- origin shifted by the BG2 scroll.
      graphics.push()
      graphics.translate(native.x, native.y)
      graphics.scale(nativeScale, nativeScale)
      local x = (window.x * 8 - (window.scrollX or 0)) % NativeDisplay.WIDTH
      text.drawTextWithPalette(window.text, x, window.y * 8, assert(window.palette, "window text names its colours"))
      graphics.pop()
      graphics.setShader()
    end
    if wipe ~= nil and not wipe.gatesBackgroundOnly then
      graphics.setStencilTest()
    end
    local screenBrightness = transitionFrame.screenBrightness
    local brightness = transitionFrame.brightness
    if type(screenBrightness) ~= "number" and type(brightness) == "number" then
      screenBrightness = brightness --[[@as number]]
    end
    if type(screenBrightness) == "number" then
      -- GX master brightness uses positive values for white and negative
      -- values for black (src/field/encounter_effect.c).
      assert(screenBrightness >= -16 and screenBrightness <= 16, "source master brightness stays within -16..16")
      local alpha = math.abs(screenBrightness) / 16
      if screenBrightness < 0 then
        graphics.setColor(0, 0, 0, alpha)
      else
        graphics.setColor(1, 1, 1, alpha)
      end
      graphics.rectangle("fill", destination.x, destination.y, destination.width, destination.height)
    elseif transitionFrame.whiteFadeAlpha ~= nil then
      local alpha = transitionFrame.whiteFadeAlpha
      assert(alpha >= 0 and alpha <= 1, "source white palette fade stays within 0..1")
      graphics.setColor(1, 1, 1, alpha)
      graphics.rectangle("fill", destination.x, destination.y, destination.width, destination.height)
    end
  end)
  graphics.pop()
  if not ok then
    error(result, 0)
  end
end

---@param seedLayers FieldRenderer.CaptureLayers first previous-frame source planes for the encounter blend
---@return FieldRenderer.MotionBlur transition-owned feedback pair
function FieldRenderer:beginEncounterMotionBlur(seedLayers)
  assert(seedLayers and seedLayers.world, "encounter motion blur requires its first world plane")
  local captureWidth, captureHeight = seedLayers.world:getWidth(), seedLayers.world:getHeight()
  assert(captureWidth > 0 and captureHeight > 0, "encounter motion blur requires positive capture planes")
  if seedLayers.objects ~= nil then
    assert(
      seedLayers.objects:getWidth() == captureWidth and seedLayers.objects:getHeight() == captureHeight,
      "encounter motion blur object plane matches the captured world plane"
    )
  end
  local graphics = assert(self._graphics, "encounter motion blur requires host graphics")
  local motionBlur = {
    _canvases = {},
    _disposed = false,
    dispose = FieldRenderer._disposeCapture,
  }
  local ok, result = pcall(function()
    for _, key in ipairs({ "previous", "current", "composite" }) do
      local canvas = graphics.newCanvas(captureWidth, captureHeight, {
        format = "rgba8",
        readable = true,
        dpiscale = 1,
      })
      motionBlur[key] = canvas
      motionBlur._canvases[#motionBlur._canvases + 1] = canvas
    end
    self:_drawMotionBlurLayers(motionBlur.previous, seedLayers)
    return motionBlur
  end)
  if not ok then
    motionBlur:dispose()
    error(result, 0)
  end
  return result
end

---@param motionBlur FieldRenderer.MotionBlur transition-owned previous and composite canvases
---@param currentLayers FieldRenderer.CaptureLayers source planes rendered after this source tick's mutations
function FieldRenderer:stepEncounterMotionBlur(motionBlur, currentLayers)
  assert(not motionBlur._disposed, "disposed encounter motion blur cannot advance")
  assert(
    currentLayers.world:getWidth() == motionBlur.previous:getWidth()
      and currentLayers.world:getHeight() == motionBlur.previous:getHeight(),
    "motion blur advances only on capture planes matching its feedback dimensions"
  )
  local graphics = assert(self._graphics)
  graphics.push("all")
  local ok, result = pcall(function()
    self:_drawMotionBlurLayers(motionBlur.current, currentLayers)
    graphics.setCanvas(motionBlur.composite)
    graphics.setScissor()
    graphics.setBlendMode("replace", "premultiplied")
    graphics.clear(0, 0, 0, 0)
    graphics.setBlendMode("add", "alphamultiply")
    graphics.setColor(3 / 16, 3 / 16, 3 / 16, 1)
    graphics.draw(motionBlur.current, 0, 0)
    graphics.setColor(15 / 16, 15 / 16, 15 / 16, 1)
    graphics.draw(motionBlur.previous, 0, 0)

    -- The feedback roles swap instead of copying the current frame back
    -- into the previous one: the just-drawn frame becomes the last raw
    -- input for the next tick, and the older frame is redrawn in place.
    motionBlur.previous, motionBlur.current = motionBlur.current, motionBlur.previous
  end)
  graphics.pop()
  if not ok then
    error(result, 0)
  end
end

---@param target GxRenderer.Canvas physical capture-sized feedback output
---@param layers FieldRenderer.CaptureLayers resolved world and object source planes
function FieldRenderer:_drawMotionBlurLayers(target, layers)
  local graphics = assert(self._graphics)
  graphics.push("all")
  local ok, result = pcall(function()
    graphics.setCanvas(target)
    graphics.setScissor()
    graphics.setShader()
    graphics.setBlendMode("replace", "premultiplied")
    graphics.clear(0, 0, 0, 0)
    graphics.setColor(1, 1, 1, 1)
    graphics.draw(layers.world, 0, 0)
    if layers.objects ~= nil then
      graphics.setBlendMode("alpha", "alphamultiply")
      graphics.draw(layers.objects, 0, 0)
    end
  end)
  graphics.pop()
  if not ok then
    error(result, 0)
  end
end

---@class FieldRenderer.Capture
---@field world GxRenderer.Canvas
---@field objects GxRenderer.Canvas?
---@field objectCoverage GxRenderer.Canvas?
---@field _canvases GxRenderer.Canvas[]
---@field _disposed boolean
---@field dispose fun(self: FieldRenderer.Capture): boolean

---@alias FieldRenderer.CapturePlaneKey "world" | "objects" | "objectCoverage"

---@param layers FieldRenderer.CaptureLayers renderer-owned scratch surfaces
---@param captureWidth integer ceil-allocated live viewport width
---@param captureHeight integer ceil-allocated live viewport height
---@param slot FieldRenderer.Capture? reusable launch-owned record or nil for a standalone capture
---@return FieldRenderer.Capture independent surfaces owned by the caller
function FieldRenderer:_captureLayers(layers, captureWidth, captureHeight, slot)
  local graphics = assert(self._graphics, "field plane capture requires the LÖVE graphics boundary")
  assert(
    type(captureWidth) == "number" and captureWidth > 0 and type(captureHeight) == "number" and captureHeight > 0,
    "transition capture copies its planes at positive physical dimensions"
  )
  assert(layers.world ~= nil, "transition capture copies the published world plane")
  local capture
  if slot == nil then
    capture = {
      _canvases = {},
      _disposed = false,
      dispose = FieldRenderer._disposeCapture,
    }
  else
    capture = slot
  end
  -- Replacements allocate before any incompatible surface retires: every
  -- new canvas lands in `fresh` first, ownership commits only after all
  -- planes copied successfully, and a failure releases only the news while
  -- the slot keeps its last accepted record.
  local fresh = {}
  local staged = {}
  local ok, result = pcall(function()
    self:_stagePlane(graphics, capture, staged, fresh, "world", layers.world, captureWidth, captureHeight)
    self:_stagePlane(graphics, capture, staged, fresh, "objects", layers.objects, captureWidth, captureHeight)
    self:_stagePlane(
      graphics,
      capture,
      staged,
      fresh,
      "objectCoverage",
      layers.objectCoverage,
      captureWidth,
      captureHeight
    )
    for _, entry in ipairs(staged) do
      capture[entry.key] = entry.canvas
    end
    local owned = {}
    for _, key in ipairs({ "world", "objects", "objectCoverage" }) do
      local plane = capture[key]
      if plane ~= nil then
        owned[#owned + 1] = plane
      end
    end
    capture._canvases = owned
    for _, entry in ipairs(staged) do
      if entry.previous ~= nil and entry.previous ~= entry.canvas then
        entry.previous:release()
      end
    end
    return capture
  end)
  if not ok then
    for _, canvas in ipairs(fresh) do
      canvas:release()
    end
    error(result, 0)
  end
  return result
end

---@param graphics table<string, function> host graphics boundary
---@param capture { _canvases: GxRenderer.Canvas[] } partial capture accumulating its canvases
---@param staged { key: FieldRenderer.CapturePlaneKey, canvas: GxRenderer.Canvas?, previous: GxRenderer.Canvas? }[] replacements committed after every plane succeeds
---@param fresh GxRenderer.Canvas[] newly allocated surfaces released by the caller on failure
---@param key FieldRenderer.CapturePlaneKey plane key within the record
---@param source GxRenderer.Canvas? renderer-owned scratch plane or nil when absent this tick
---@param targetWidth integer physical capture width
---@param targetHeight integer physical capture height
function FieldRenderer:_stagePlane(graphics, capture, staged, fresh, key, source, targetWidth, targetHeight)
  local existing = capture[key]
  if source == nil then
    if existing ~= nil then
      staged[#staged + 1] = { key = key, canvas = nil, previous = existing }
    end
    return
  end
  if existing ~= nil and existing:getWidth() == targetWidth and existing:getHeight() == targetHeight then
    self:_blitCopy(graphics, source, existing, targetWidth, targetHeight)
    return
  end
  local canvas = graphics.newCanvas(targetWidth, targetHeight, {
    format = "rgba8",
    dpiscale = 1,
  })
  fresh[#fresh + 1] = canvas
  -- Launch-owned transition planes keep the live presentation sampling:
  -- the copy resamples each renderer-owned scratch plane into an
  -- independent physical capture through one GPU blit, so a
  -- default-filtered DPI-following canvas would blur and mis-size the
  -- frozen field behind the effect.
  canvas:setFilter("nearest", "nearest")
  self:_blitCopy(graphics, source, canvas, targetWidth, targetHeight)
  staged[#staged + 1] = { key = key, canvas = canvas, previous = existing }
end

---@param graphics table<string, function> host graphics boundary
---@param source GxRenderer.Canvas renderer-owned scratch plane
---@param destination GxRenderer.Canvas launch-owned physical capture plane
---@param targetWidth integer physical capture width
---@param targetHeight integer physical capture height
function FieldRenderer:_blitCopy(graphics, source, destination, targetWidth, targetHeight)
  assert(
    type(targetWidth) == "number" and targetWidth > 0 and type(targetHeight) == "number" and targetHeight > 0,
    "transition plane copies target positive physical dimensions"
  )
  local previousCanvas = graphics.getCanvas()
  local previousShader = graphics.getShader()
  local previousBlend, previousBlendAlpha = graphics.getBlendMode()
  local red, green, blue, alpha = graphics.getColor()
  local sx, sy, sw, sh = graphics.getScissor()
  local ok, err = pcall(function()
    graphics.setCanvas(destination)
    graphics.setScissor()
    graphics.setShader()
    graphics.setBlendMode("replace", "premultiplied")
    graphics.setColor(1, 1, 1, 1)
    graphics.draw(source, 0, 0, 0, targetWidth / source:getWidth(), targetHeight / source:getHeight())
  end)
  local restored, restoreErr = pcall(function()
    graphics.setCanvas(previousCanvas)
    graphics.setShader(previousShader)
    graphics.setBlendMode(previousBlend, previousBlendAlpha)
    graphics.setColor(red, green, blue, alpha)
    if sx == nil then
      graphics.setScissor()
    else
      graphics.setScissor(sx, sy, sw, sh)
    end
  end)
  if not ok then
    error(err, 0)
  end
  if not restored then
    error(restoreErr, 0)
  end
end

---@param capture FieldRenderer.Capture
---@return boolean true when this call released the canvases
function FieldRenderer._disposeCapture(capture)
  if capture._disposed then
    return false
  end
  capture._disposed = true
  for _, canvas in ipairs(capture._canvases) do
    canvas:release()
  end
  return true
end

function FieldRenderer:release()
  self._presentedFacts = nil
  self:_invalidateStageTokens()
  self._haveStageSnapshots = false
  RenderQueue.clearRetained(self._queueScratch)
  if self._ownsRenderer then
    self.gxRenderer:release()
    self._ownsRenderer = false
  end
  if self._particlePass ~= nil then
    self._particlePass:release()
    self._particlePass = nil
  end
end

return FieldRenderer
