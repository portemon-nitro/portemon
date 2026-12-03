-- Renders the generated HGSS title through the existing Nitro model renderer.
-- The scene owns two independent transforms: the sourced camera (a fixed
-- projection with axis-stepped waypoints advanced on the source title tick)
-- and the host composition (the safe-area stage, accent placement and draw
-- offsets). Presentation offsets never alter the sourced camera track.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local StartupAssetCache = require("libs.assets.src.StartupAssetCache")
local DisplayContext = require("libs.ui.src.DisplayContext")
local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local FieldRenderer = require("libs.hgss.src.presentation.FieldRenderer")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local GpuAssetPool = require("libs.hgss.src.presentation.GpuAssetPool")
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
local ModelDefinition = require("libs.hgss.src.presentation.ModelDefinition")
local ModelInstance = require("libs.hgss.src.presentation.ModelInstance")
local SceneDescriptor = require("libs.hgss.src.presentation.SceneDescriptor")
local SynchronousWait = require("libs.hgss.src.presentation.SynchronousWait")
local Matrix4 = require("libs.math.src.Matrix4")

---@class HgssTitleScene
---@field versionId string
---@field cacheFs table<string, function>
---@field graphics table<string, function>
---@field decoded table<string, unknown> borrowed selected decoded CPU owner
---@field displayContext DisplayContext
---@field width number
---@field height number
---@field tick integer
---@field promptFrame integer
---@field cameraPos number[]? sourced camera position, snap-initialized to the end pose
---@field cameraPointIndex integer? active waypoint, 1-based
---@field cameraWait integer? remaining hold ticks before the active waypoint steps
---@field canvasWidth number? live 3D target width
---@field canvasHeight number? live 3D target height
---@field images love.Image[]
---@field canvas love.Canvas?
---@field pool GpuAssetPool?
---@field imageAssets ImageAssetPool? title-owned shared image owner the pool borrows from
---@field renderer FieldRenderer?
---@field legend ModelInstance?
---@field sparkle ModelInstance?
---@field proceedRequested boolean latched accepted title input; the prompt holds steady instead of flashing
---@field bundle table<string, unknown>
---@field sourceEnvironment table<string, unknown>?
---@field surfaces table<string, love.Image>?
---@field disposed boolean
---@field layout table<string, unknown>?
---@field projectionAspect number? live 3D lens aspect; wide follows its target, otherwise source 4:3
---@field pixelRatio number? framebuffer pixels per host unit behind the blend mask
---@field blendShader love.Shader? title-local horizontal alpha mask for the 2D layers
---@field textRenderer FieldTextRenderer? ROM field font behind the start prompt
local HgssTitleScene = {}
HgssTitleScene.__index = HgssTitleScene

local WIDTH, HEIGHT = 256, 192
-- The source Nitro half-angle index 0xB60 converts to a narrow vertical
-- field of view of about 32 degrees, not the 42 degrees a generic
-- presentation default would assume.
local HALF_ANGLE_INDEX = 0xB60
-- The sourced title object translation the legendary and the sparkle share
-- (title_screen.c TitleScreen_Load3DObjects): source (30, 95, 0) carried in
-- the same /16 world units the title camera adopts below.
local TITLE_OBJECT_PLACEMENT = Matrix4.translate(30 / 16, 95 / 16, 0)
-- The source (0, 0.5) clip pair cannot reach a host depth projection: a
-- zero near plane is not representable. The runtime maps it onto a stable
-- positive range that contains the whole camera script instead. Every
-- scripted eye stays hundreds of units from the title target, so the near
-- plane keeps close geometry while the far plane preserves the
-- model-visible depth equivalent.
local GPU_NEAR, GPU_FAR = 1, 5000
-- Bounded 3D target heights per stage class; widths derive from the stage
-- aspect and stay under the canvas cap below. The target never tracks the
-- host window: a full-window canvas would break the field-memory budget.
local CANVAS_HEIGHT_NATIVE = 192
-- Single-screen cinematic targets: fullscreen legendary backdrops at
-- bounded resolutions. Wide derives its width from the live stage aspect
-- (960x540 at 16:9); 4:3 keeps the fixed source-shaped 768x576 target.
-- Tall keeps its source roles but renders the upper 3D at the same
-- 540-line height so it no longer looks out of place next to them.
local CANVAS_HEIGHT_WIDE_SINGLE = 540
local CANVAS_HEIGHT_TALL_SINGLE = 540
local CANVAS_HEIGHT_NATIVE_SINGLE = 576
local CANVAS_WIDTH_NATIVE_SINGLE = 768
local CANVAS_MAX_WIDTH, CANVAS_MAX_HEIGHT = 1024, 576
-- Title-local horizontal blend mask: left 2D artwork stays opaque through
-- fadeStart, then fades to transparent by fadeEnd using screen-relative
-- fractions so the transition survives asset resizes. Color and reveal
-- stay in the draw color; the shader only carries the spatial mask.
local BLEND_SHADER_CODE = [[
extern number fadeStart;
extern number fadeEnd;
extern number boundsX;
extern number boundsWidth;
vec4 effect(vec4 color, Image tex, vec2 texture_coords, vec2 screen_coords) {
  vec4 px = Texel(tex, texture_coords);
  number xFrac = (screen_coords.x - boundsX) / boundsWidth;
  number m = 1.0 - smoothstep(fadeStart, fadeEnd, xFrac);
  px.a *= m;
  return px * color;
}
]]
-- Suggested initial blend regions from the task, as fractions of screen width.
local FADE_WIDE_START, FADE_WIDE_END = 0.27, 0.45
local FADE_NATIVE_START, FADE_NATIVE_END = 0.27, 0.55
local EDITION_COLORS = {
  heartgold = { 0.79, 0.40, 0.19 },
  soulsilver = { 0.38, 0.65, 0.88 },
}
local TITLE_ENVIRONMENT = {
  edgeColors = { [0] = 0, [1] = 0, [2] = 0, [3] = 0, [4] = 0, [5] = 0, [6] = 0, [7] = 0 },
  fog = {
    enabled = false,
    color = 0,
    offset = 0,
    slope = 0,
    alpha = 0,
    table = {
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
    },
  },
}

-- The constant title lighting profile, matching the compiled title record:
-- exactly two enabled neutral-white lights pointing straight up (the
-- normalized retail title vectors) over four slots, with a white diffuse
-- key, a mid ambient floor and specular/emission off. Production bundles
-- always carry this record after strict validation; the built-in copy keeps
-- synthetic scenes without a compiled record rendering lit instead of
-- falling back to an unlit renderer default.
local WHITE_RGB555 = 31 + 31 * 32 + 31 * 1024
local AMBIENT_RGB555 = 10 + 10 * 32 + 10 * 1024
local FX12_ONE = 4096
local function titleLightSlot(enabled, x, y, z)
  return {
    enabled = enabled,
    colorRgb555 = enabled and WHITE_RGB555 or 0,
    color = enabled and { 1, 1, 1 } or { 0, 0, 0 },
    vectorFx12 = { x, y, z },
    direction = { x / FX12_ONE, y / FX12_ONE, z / FX12_ONE },
  }
end
local DEFAULT_TITLE_LIGHTING = {
  records = {
    {
      endHalfSeconds = 43200,
      lights = {
        titleLightSlot(true, 0, FX12_ONE, 0),
        titleLightSlot(true, 0, FX12_ONE, 0),
        titleLightSlot(false, 0, 0, 0),
        titleLightSlot(false, 0, 0, 0),
      },
      diffuseRgb555 = WHITE_RGB555,
      ambientRgb555 = AMBIENT_RGB555,
      specularRgb555 = 0,
      emissionRgb555 = 0,
    },
  },
}

local function copyWithAnimations(descriptor, clips)
  local copy = {}
  for key, value in pairs(descriptor) do
    copy[key] = value
  end
  copy.animations = {}
  local seen = {}
  for _, clip in ipairs(descriptor.animations) do
    copy.animations[#copy.animations + 1] = clip
    seen[clip.id] = true
  end
  for _, clip in pairs(clips) do
    if not seen[clip.id] then
      copy.animations[#copy.animations + 1] = clip
      seen[clip.id] = true
    end
  end
  return copy
end

-- Private staged-work sentinel: the build coroutine yields it while the
-- preparation worker or the shared image owner is still busy. It consumes no
-- work budget; only a realized stage yields 1.
local TITLE_BUILD_WAIT = {}

-- One generated title surface as a GPU image. Material textures do not go
-- through here: they borrow from the title's shared image owner, which
-- classifies them on the preparation worker.
---@param self HgssTitleScene
---@param path string generated image path
---@param width integer? expected source width
---@param height integer? expected source height
---@param filter "linear"|"nearest"? sampling filter, nearest by default
---@return love.Image image
local function ownedImage(self, path, width, height, filter)
  local bytes = assert(self.cacheFs:read(path), "generated title image is missing: " .. path)
  local image = ImageDerivative.imageFromBytes(bytes, path, self.graphics)
  if filter == "linear" then
    image:setFilter("linear", "linear")
  else
    image:setFilter("nearest", "nearest")
  end
  if width ~= nil then
    assert(image:getWidth() == width and image:getHeight() == height, "generated title surface dimensions changed")
  end
  self.images[#self.images + 1] = image
  return image
end

-- Resolve one material texture through the title's shared image owner. The
-- owner classifies on the preparation worker, so the staged build yields its
-- frame budget while a texture is still cold; the first title frame then binds
-- an already-borrowed handle. After the build completed every drawable texture
-- is already pooled, so a wait that still has to yield there is a programming
-- error and fails loudly instead of decoding a bank on the render thread.
---@param self HgssTitleScene
---@param path string|ModelAsset.TextureReference? material texture reference
---@param materialId integer material whose sampler wrap applies
---@param wraps table<number, { x: string, y: string }>
---@return GpuAssetPool.SamplingHandle? stable sampling handle, nil for an untextured material
local function resolveMaterialImage(self, path, materialId, wraps)
  if path == nil then
    return nil
  end
  local wrap = assert(wraps[materialId], "title material has no sampler wrap")
  return self.pool:sharedImage(path, wrap.x, wrap.y, function()
    coroutine["yield"](TITLE_BUILD_WAIT)
  end)
end

-- One title stage: its geometry and its material textures come from the
-- presentation worker, so this only realizes upload packets into LÖVE meshes
-- and borrows prepared textures, charging one work unit per realized stage so
-- the staged build spreads across frames instead of stalling one.
---@param self HgssTitleScene
---@param descriptor table<string, unknown> staged model descriptor
---@param clips table<string, unknown> staged animation channels
---@param key string model key
---@param await fun(kind: string, path: string): table<string, unknown>
---@return ModelInstance
local function buildModel(self, descriptor, clips, key, await)
  local definition = ModelDefinition.fromNitroDescriptor(copyWithAnimations(descriptor, clips), { key = key })
  local meshes = {}
  for _, mesh in ipairs(definition.meshes) do
    local lease
    local realizedOk, resource = pcall(self.pool.preparedMesh, self.pool, mesh.geometry, function(kind, path)
      lease = await(kind, path)
      return lease
    end)
    self:_returnLease(lease)
    if not realizedOk then
      error(resource, 0)
    end
    mesh.center = resource.center
    meshes[mesh.id] = resource.mesh
    coroutine["yield"](1)
  end
  local wraps = SceneDescriptor.wrapByMaterial(descriptor.materials)
  local function resolveImage(path, materialId)
    return resolveMaterialImage(self, path, materialId, wraps)
  end
  -- Resolve every texture this stage can draw before the title reports ready.
  -- A pattern animation selects any of a material's compiled variants, so the
  -- base texture and every variant are borrowed here.
  for materialIndex = 0, #definition.materials - 1 do
    local material = definition.materials[materialIndex + 1]
    resolveImage(material.texture, materialIndex)
    coroutine["yield"](1)
    for _, variant in ipairs(material.variants or {}) do
      resolveImage(variant.texture, materialIndex)
      coroutine["yield"](1)
    end
  end
  local instance = ModelInstance.new(definition, { transform = TITLE_OBJECT_PLACEMENT, resolveImage = resolveImage })
  instance.renderMeshesById = meshes
  for _, clip in pairs(clips) do
    local boundClip = assert(definition:animation(clip.id), "title definition dropped a validated animation channel")
    local binding = definition:binding(boundClip)
    if next(binding.map) ~= nil then
      instance:play(clip.id, { loopMode = "loop" })
    else
      -- An unbound title material channel plays nothing: retail soulsilver's
      -- sparkle pattern targets a material its untextured mesh does not
      -- carry. Both title scenes (legend and sparkle) may skip such
      -- channels; anything else binding nothing is a corrupt composition.
      local isTitleScene = key == "startup-title:" .. self.versionId
        or key == "startup-title-sparkle:" .. self.versionId
      assert(
        isTitleScene and clip.category == "material" and (clip.kind == "color" or clip.kind == "pattern"),
        "title animation channel has no model binding: " .. clip.id
      )
    end
  end
  instance:evaluatePose()
  return instance
end

local function drawItems(instance)
  local items = instance:drawItems(instance.renderMeshesById)
  for _, item in ipairs(items) do
    item.worldSpace = true
  end
  return items
end

-- First-render state snaps to the sourced end pose with the first waypoint
-- wait loaded; the camera never interpolates toward its destination.
local function initCameraState(self)
  local camera = self.bundle.timeline.camera
  self.cameraPos = { camera.endPosition[1], camera.endPosition[2], camera.endPosition[3] }
  self.cameraPointIndex = 1
  local first = camera.points[1]
  self.cameraWait = math.max(0, math.floor(first.durationSeconds * camera.movement.waitFramesPerSecond + 0.5))
end

-- The sourced stepping rule: hold the pose for the waypoint wait, then move
-- each axis toward the waypoint by the sourced increment per tick, snapping
-- a component that reaches the point. A component closer than one increment
-- snaps directly so hostile spacings cannot oscillate around the target.
local function advanceCamera(self)
  if self.cameraPos == nil or self.cameraPointIndex == nil or self.cameraWait == nil then
    initCameraState(self)
  end
  local camera = self.bundle.timeline.camera
  if self.cameraWait > 0 then
    self.cameraWait = self.cameraWait - 1
    return
  end
  local point = camera.points[self.cameraPointIndex]
  local step = camera.movement.unitsPerFrame
  local tolerance = camera.movement.tolerance
  for axis = 1, 3 do
    local goal = point.position[axis]
    local diff = goal - self.cameraPos[axis]
    if math.abs(diff) <= tolerance or math.abs(diff) <= step then
      self.cameraPos[axis] = goal
    else
      self.cameraPos[axis] = self.cameraPos[axis] + (diff > 0 and step or -step)
    end
  end
  local reached = true
  for axis = 1, 3 do
    if math.abs(point.position[axis] - self.cameraPos[axis]) > tolerance then
      reached = false
      break
    end
  end
  if reached then
    self.cameraPointIndex = self.cameraPointIndex % #camera.points + 1
    local nextPoint = camera.points[self.cameraPointIndex]
    self.cameraWait = math.max(0, math.floor(nextPoint.durationSeconds * camera.movement.waitFramesPerSecond + 0.5))
  end
end

-- The 2D title layer fades in after the sourced delay and completes after
-- the sourced transition; before the delay the layer draws fully
-- transparent rather than popping in.
local function revealAlpha(self)
  local reveal = self.bundle.timeline.titleReveal
  if reveal == nil then
    return 1
  end
  if self.tick < reveal.delayFrames then
    return 0
  end
  if self.tick >= reveal.delayFrames + reveal.durationFrames then
    return 1
  end
  return (self.tick - reveal.delayFrames + 1) / reveal.durationFrames
end

-- The sourced glow breathes rise/hold/fall over its full cycle and rests at
-- zero through the pause; the 2D overlay tone follows it.
local function glowLevel(self)
  local glow = self.bundle.timeline.glow
  if glow == nil then
    return 0
  end
  local cycle = glow.fadeInSteps + glow.fadeOutSteps + glow.pauseFrames
  local phase = self.tick % cycle
  if phase < glow.fadeInSteps then
    return phase / glow.fadeInSteps
  end
  if phase < glow.fadeInSteps + glow.fadeOutSteps then
    return (glow.fadeInSteps + glow.fadeOutSteps - phase) / glow.fadeOutSteps
  end
  return 0
end

-- The start prompt stays hidden through its opening delay, then flashes
-- visible/hidden over its cycle. Visibility is a pure function of the title
-- tick, never of menu readiness.
local function promptVisible(self)
  local flash = self.bundle.prompt.flash
  local elapsed = self.tick - flash.initialDelayFrames
  if elapsed < 0 then
    return false
  end
  if self.proceedRequested then
    return true
  end
  return (elapsed % flash.cycleFrames) < flash.visibleFrames
end

-- The start prompt never scales past 2x no matter how tall its strip
-- gets: bitmap glyphs beyond that read as shouting on big displays.
local MAX_PROMPT_SCALE = 2

local function pulseShade(self)
  -- The retail glow breathes toward RGB(12, 12, 12) rather than black
  -- (TitleScreenAnim_RunTopScreenGlow), so the pulse stops short of
  -- half-dark: same sourced frequency, shallower floor.
  return 1 - 0.3 * glowLevel(self)
end

local function overlayTone(self)
  return pulseShade(self), revealAlpha(self)
end

-- The construction body, resumed by an owning build task: it loads the
-- validated title bundle, allocates the pools and renderers, and realizes the
-- two model stages one mesh at a time. Geometry CPU work, texture
-- classification, and upload packing already ran on the preparation worker, so
-- an advance here only uploads prepared packets on this thread.
---@param self HgssTitleScene
---@param await fun(kind: string, path: string): table<string, unknown>
---@param queue table<string, unknown> session preparation worker the title borrows
---@param decoded table<string, unknown> session decoded owner the borrowed leases return through
local function buildScene(self, await, queue, decoded)
  local bundle = StartupAssetCache.loadTitle(self.cacheFs, self.versionId)
  assert(bundle, "validated title assets are unavailable")
  self.bundle = bundle
  -- The title owns its texture cache, borrowing the session preparation worker
  -- so no second worker thread runs beside it. Material textures are borrowed
  -- through this owner, which is why their decode never lands on a draw.
  self.imageAssets = ImageAssetPool.new(self.cacheFs, {
    graphics = self.graphics,
    queue = queue,
    decoded = decoded,
  })
  self.pool = GpuAssetPool.new(self.cacheFs, {
    graphics = self.graphics,
    imageAssets = self.imageAssets,
    assetPreparation = queue,
    decoded = decoded,
  })
  self.renderer = FieldRenderer.new({ clearColor = { 0, 0, 0, 0 }, graphics = self.graphics })
  -- The start prompt prints with the ROM field font (font 0, the printer the
  -- decomp selects). The title milestone always carries the font beside the
  -- bundle, so a missing font fails loudly here instead of falling back to a
  -- wrong system look.
  self.textRenderer = FieldTextRenderer.new({ cacheFs = self.cacheFs, graphics = self.graphics })
  self.legend = buildModel(self, bundle.model, bundle.clips, "startup-title:" .. self.versionId, await)
  self.sparkle =
    buildModel(self, bundle.sparkle.model, bundle.sparkle.clips, "startup-title-sparkle:" .. self.versionId, await)
  self.surfaces = {}
  for role, surface in pairs(bundle.surfaces) do
    -- Enlarged 2D title surfaces use linear filtering for the smooth
    -- cinematic blend; 3D model textures keep nearest filtering via their own
    -- resolveImage path.
    self.surfaces[role] = ownedImage(self, surface.image, WIDTH, HEIGHT, "linear")
  end
  self.sourceEnvironment = {
    lighting = bundle.lighting,
    edgeColors = TITLE_ENVIRONMENT.edgeColors,
    fog = TITLE_ENVIRONMENT.fog,
  }
  initCameraState(self)
  self:resize(self.width, self.height)
  assert(self.canvas ~= nil, "title canvas allocation failed")
end

-- Return one preparation lease the build took out of the selected queue after
-- its upload consumed the shared payload: the kernel borrow and its idle trim
-- belong to the caller, never to the shared queue or a scene cache.
---@param lease table<string, unknown>?
function HgssTitleScene:_returnLease(lease)
  if lease == nil then
    return
  end
  local decoded = assert(self.decoded, "a title preparation lease needs the selected decoded owner")
  decoded:returnLease(lease)
  decoded:trim()
end

-- A title build in progress. The build owns the growing scene until a
-- completed scene is transferred or the task is cancelled/failed; `advance`
-- executes bounded main-thread work (one realized stage per unit) and yields
-- without charging a unit while the preparation worker is still busy, while
-- `finish` is the explicitly blocking path for synchronous callers.
---@class HgssTitleScene.Build
---@field _scene HgssTitleScene
---@field _thread thread
---@field _state string "active", "ready", "transferred", "released", or "failed"
---@field _queue table<string, unknown> borrowed preparation queue
---@field _token integer? preparation token the resumed coroutine is waiting on
---@field _finishing boolean the explicit synchronous caller blocks instead of yielding
---@field _result HgssTitleScene?
---@field _failed unknown?
local TitleBuild = {}
TitleBuild.__index = TitleBuild

---@param build HgssTitleScene.Build
---@param err unknown
local function failBuild(build, err)
  if build._state == "active" then
    build._state = "failed"
    local token = build._token
    build._token = nil
    if token ~= nil then
      -- Cancellation must not mask the original failure (the queue may
      -- already be gone when unwinding through layered releases).
      pcall(build._queue.cancel, build._queue, token)
    end
    build._scene:dispose()
  end
  build._failed = err
  error(err, 0)
end

---@param maxWorkUnits integer main-thread work budget for this advance
---@return integer consumed work units within the caller budget
function TitleBuild:advance(maxWorkUnits)
  if self._failed ~= nil then
    error(self._failed, 0)
  end
  assert(self._state == "active" or self._state == "ready", "title build is no longer active")
  assert(
    type(maxWorkUnits) == "number" and maxWorkUnits >= 0 and maxWorkUnits % 1 == 0,
    "title build advance requires non-negative integer work units"
  )
  if self._state == "ready" or maxWorkUnits == 0 then
    return 0
  end
  local consumed = 0
  while consumed < maxWorkUnits and self._state == "active" do
    local ok, yielded = coroutine.resume(self._thread)
    if not ok then
      failBuild(self, yielded)
    end
    if coroutine.status(self._thread) == "dead" then
      self._result = assert(yielded, "title build returned no scene")
      self._state = "ready"
    elseif yielded == TITLE_BUILD_WAIT then
      break
    else
      assert(yielded == 1, "title build yielded an invalid work unit")
      consumed = consumed + 1
    end
  end
  return consumed
end

---@return boolean
function TitleBuild:isReady()
  return self._state == "ready"
end

---@return HgssTitleScene
function TitleBuild:takeResult()
  if self._failed ~= nil then
    error(self._failed, 0)
  end
  assert(self._state == "ready", "title build result is not ready")
  local scene = assert(self._result)
  self._result = nil
  self._state = "transferred"
  return scene
end

-- Finish the build synchronously: the outstanding preparation request blocks
-- instead of yielding a frame. Only explicit synchronous owners call this;
-- the launcher advances the build across frames. A texture the shared image
-- owner still owes yields without charging a work unit, so an empty advance
-- sleeps for the worker instead of hot-polling it.
---@return HgssTitleScene
function TitleBuild:finish()
  if self._failed ~= nil then
    error(self._failed, 0)
  end
  self._finishing = true
  while self._state == "active" do
    if self:advance(1) == 0 then
      SynchronousWait.block()
    end
  end
  return self:takeResult()
end

-- Release a build that will never be transferred: drop pending interest in the
-- outstanding preparation and dispose everything the construction already
-- created. After transfer the scene owns its own disposal, so this is a no-op.
function TitleBuild:release()
  if self._state == "transferred" or self._state == "released" or self._state == "failed" then
    return
  end
  self._state = "released"
  self._result = nil
  local token = self._token
  self._token = nil
  if token ~= nil then
    pcall(self._queue.cancel, self._queue, token)
  end
  self._scene:dispose()
end

-- Begin one resumable title build. The worker prepares the title model banks
-- and classifies its material textures, and this build realizes those prepared
-- packets and borrows the textures across as many frames as the caller grants.
-- The caller keeps ownership of `options.assetPreparation` for its whole
-- lifetime.
---@param options { versionId: string, cacheFs: table<string, unknown>, width: number, height: number, graphics?: table<string, unknown>, displayContext?: DisplayContext, assetPreparation: table<string, unknown>, decoded: table<string, unknown> }
---@return HgssTitleScene.Build
function HgssTitleScene.begin(options)
  assert(type(options) == "table", "title scene requires composition options")
  assert(options.versionId == "heartgold" or options.versionId == "soulsilver", "title scene edition is invalid")
  assert(options.cacheFs and type(options.cacheFs.loadLua) == "function", "title scene requires generated cache access")
  local queue = assert(options.assetPreparation, "title scene requires the presentation preparation queue")
  local decoded = assert(options.decoded, "title scene requires the selected decoded CPU owner")
  local graphics = options.graphics or love.graphics
  local displayContext = options.displayContext or DisplayContext.new({ graphics = graphics })
  local self = setmetatable({
    versionId = options.versionId,
    cacheFs = options.cacheFs,
    graphics = graphics,
    decoded = decoded,
    displayContext = displayContext,
    width = options.width,
    height = options.height,
    tick = 0,
    promptFrame = 0,
    proceedRequested = false,
    cameraPos = nil,
    cameraPointIndex = nil,
    cameraWait = nil,
    canvasWidth = nil,
    canvasHeight = nil,
    images = {},
    canvas = nil,
    pool = nil,
    imageAssets = nil,
    renderer = nil,
    legend = nil,
    sparkle = nil,
    sourceEnvironment = nil,
    disposed = false,
    layout = nil,
    projectionAspect = 4 / 3,
    pixelRatio = 1,
    blendShader = nil,
    textRenderer = nil,
  }, HgssTitleScene)
  ---@cast self HgssTitleScene
  local build ---@type HgssTitleScene.Build
  -- One prepared bank per title model file, realized mesh by mesh; a pending
  -- worker request yields the frame budget instead of blocking it, and the
  -- explicit synchronous entry blocks in `finish`. The build owns the token
  -- from the request until the queue consumed it -- a take or a wait that
  -- returned a payload -- so its failure unwind can cancel it exactly once.
  local function awaitPrepared(kind, path)
    local token = queue:request(kind, path, "prefetch")
    -- The staged title build blocks on this bank: the ready-payload ceiling must
    -- never keep the frontier queued behind speculative siblings.
    queue:promote(token, "demand")
    build._token = token
    while true do
      local status, failure = queue:poll(token)
      if status == "ready" then
        local payload = queue:take(token)
        build._token = nil
        return payload
      end
      if status == "failed" then
        error("title asset " .. tostring(path) .. " (" .. kind .. ") failed: " .. tostring(failure), 0)
      end
      if build._finishing then
        local waitOk, payload = pcall(queue.wait, queue, token)
        if not waitOk then
          error(payload, 0)
        end
        build._token = nil
        return payload
      end
      coroutine["yield"](TITLE_BUILD_WAIT)
    end
  end
  build = setmetatable({
    _scene = self,
    _thread = coroutine.create(function()
      buildScene(self, awaitPrepared, queue, decoded)
      return self
    end),
    _state = "active",
    _queue = queue,
    _token = nil,
    _finishing = false,
    _result = nil,
    _failed = nil,
  }, TitleBuild)
  return build
end

---@param options { versionId: string, cacheFs: table<string, unknown>, width: number, height: number, graphics?: table<string, unknown>, displayContext?: DisplayContext, assetPreparation: table<string, unknown>, decoded: table<string, unknown> }
---@return HgssTitleScene
function HgssTitleScene.new(options)
  return HgssTitleScene.begin(options):finish()
end

-- Records the single accepted title input. The latched flag only holds the
-- start prompt steady for the white-fade handoff; camera, lighting and
-- model animation keep advancing on the source tick.
function HgssTitleScene:beginProceed()
  assert(not self.disposed, "disposed title cannot proceed")
  self.proceedRequested = true
end

function HgssTitleScene:updateFixed()
  assert(not self.disposed, "disposed title cannot advance")
  self.tick = self.tick + 1
  self.promptFrame = math.max(0, self.tick - self.bundle.prompt.flash.initialDelayFrames)
  advanceCamera(self)
  self.legend:updateFixed()
  self.sparkle:updateFixed()
  self.legend:evaluatePose()
  self.sparkle:evaluatePose()
end

function HgssTitleScene:_camera()
  if self.cameraPos == nil then
    initCameraState(self)
  end
  local camera = self.bundle.timeline.camera
  -- The sourced title lens keeps its vertical half-angle; widescreen
  -- cinematic targets widen the horizontal field by using the live target
  -- aspect, while 4:3/tall/dual retain the fixed source 4:3 projection.
  -- View animation (eye waypoints) never changes: only the projection
  -- aspect widens, revealing more horizontal space without stretching.
  local aspect = self.projectionAspect or (4 / 3)
  local halfAngle = (HALF_ANGLE_INDEX / 65536) * (2 * math.pi)
  -- View-space only. Source timeline coordinates remain unchanged.
  local unit = 1 / 16
  local eyeSource = assert(self.cameraPos)
  local eye = { eyeSource[1] * unit, eyeSource[2] * unit, eyeSource[3] * unit }
  local target = { camera.target[1] * unit, camera.target[2] * unit, camera.target[3] * unit }
  local viewMatrix = Matrix4.lookAt(eye, target, { 0, 1, 0 })
  local projectionMatrix = Matrix4.perspective(2 * halfAngle, aspect, GPU_NEAR, GPU_FAR)
  local function cameraView()
    return viewMatrix
  end
  local function cameraProjection()
    return projectionMatrix
  end
  return {
    far = GPU_FAR,
    zoom = 1,
    view = cameraView,
    projection = cameraProjection,
    billboardProjection = cameraProjection,
  }
end

function HgssTitleScene:_drawModel()
  local graphics = self.graphics
  graphics.push("all")
  local ok, failure = pcall(function()
    graphics.setCanvas(self.canvas)
    graphics.setScissor()
    graphics.clear(0, 0, 0, 0)
    local environment = self.sourceEnvironment
    if environment == nil then
      environment = {
        lighting = self.bundle.lighting or DEFAULT_TITLE_LIGHTING,
        edgeColors = TITLE_ENVIRONMENT.edgeColors,
        fog = TITLE_ENVIRONMENT.fog,
      }
    end
    local camera = self:_camera()
    local canvasWidth = self.canvasWidth or WIDTH
    local canvasHeight = self.canvasHeight or HEIGHT
    self.renderer:draw(environment, camera, { drawItems(self.legend), drawItems(self.sparkle) }, nil, {
      worldViewport = { x = 0, y = 0, width = canvasWidth, height = canvasHeight },
      referenceFrame = { x = 0, y = 0, width = canvasWidth, height = canvasHeight },
    }, 1)
  end)
  graphics.pop()
  if not ok then
    error(failure, 0)
  end
end

-- Draws the bounded 3D target over the stage with cover composition: the
-- image keeps the sourced projection aspect and any overflow crops against
-- the stage clip below the stage top, never over the accent strip. A
-- sub-pixel cover excess from canvas rounding fits exactly instead, so
-- neighboring art rects stay strictly disjoint.
local function drawStageCanvas(self, stage)
  local graphics = self.graphics
  local canvasWidth = assert(self.canvasWidth, "title canvas dimensions are missing")
  local canvasHeight = assert(self.canvasHeight, "title canvas dimensions are missing")
  local scaleX, scaleY = stage.width / canvasWidth, stage.height / canvasHeight
  local scale = math.max(scaleX, scaleY)
  local drawnWidth, drawnHeight = canvasWidth * scale, canvasHeight * scale
  local x, y, sx, sy = stage.x + (stage.width - drawnWidth) / 2, stage.y, scale, scale
  if drawnWidth - stage.width < 1 and drawnHeight - stage.height < 1 then
    x, y, sx, sy = stage.x, stage.y, scaleX, scaleY
    drawnWidth, drawnHeight = stage.width, stage.height
  end
  LogicalSurface.clip(graphics, stage, function()
    graphics.setColor(1, 1, 1, 1)
    graphics.draw(self.canvas, x, y, 0, sx, sy)
  end)
  return { x = x, y = y, width = drawnWidth, height = drawnHeight }
end

-- Cinematic 3D placement: cover the fade-anchored stage while centering
-- the legendary in the unobstructed region right of the background.
-- Centering in the fade-anchored stage alone leaves the legendary too
-- close to (or under) the left 2D artwork; the visible center sits
-- between fadeEnd and the right edge. The draw stays clamped so it still
-- covers the whole stage, with overflow cropped against the stage clip.
local function drawCinematicCanvas(self, composition, stage)
  local graphics = self.graphics
  local canvasWidth = assert(self.canvasWidth, "title canvas dimensions are missing")
  local canvasHeight = assert(self.canvasHeight, "title canvas dimensions are missing")
  local bounds = assert(composition.bounds, "cinematic composition has drawable bounds")
  local fadeEnd = assert(composition.fadeEnd, "cinematic composition has its fade end")
  local scaleX, scaleY = stage.width / canvasWidth, stage.height / canvasHeight
  local scale = math.max(scaleX, scaleY)
  local drawnWidth, drawnHeight = canvasWidth * scale, canvasHeight * scale
  local y, sx, sy = stage.y, scale, scale
  local x
  if drawnWidth - stage.width < 1 and drawnHeight - stage.height < 1 then
    x, y, sx, sy = stage.x, stage.y, scaleX, scaleY
    drawnWidth, drawnHeight = stage.width, stage.height
  else
    local visibleCenter = bounds.x + bounds.width * (fadeEnd + 1) / 2
    x = visibleCenter - drawnWidth / 2
    -- Keep the stage fully covered: clamp the shifted draw inside the
    -- cover interval so no backdrop seam opens on either edge.
    if drawnWidth >= stage.width then
      x = math.min(stage.x, math.max(stage.x + stage.width - drawnWidth, x))
    else
      x = stage.x + (stage.width - drawnWidth) / 2
    end
    if drawnHeight >= stage.height then
      y = math.min(stage.y, math.max(stage.y + stage.height - drawnHeight, y))
    end
  end
  LogicalSurface.clip(graphics, stage, function()
    graphics.setColor(1, 1, 1, 1)
    graphics.draw(self.canvas, x, y, 0, sx, sy)
  end)
  return { x = x, y = y, width = drawnWidth, height = drawnHeight }
end

local function drawOverlaySurface(self, clip, image, x, y, scale)
  local graphics = self.graphics
  local shade, alpha = overlayTone(self)
  LogicalSurface.clip(graphics, clip, function()
    graphics.setColor(shade, shade, shade, alpha)
    graphics.draw(image, x, y, 0, scale, scale)
  end)
end

-- Single-screen stages (native-like and wide) keep the sourced 4:3 model
-- target regardless of host shape: the host only cover-composes the fixed
-- target into the 3D stage below the accent strip.
local function stageComposition(safe, canvasHeight)
  local accentScale = 1
  while accentScale > 0.25 and (WIDTH * accentScale > safe.width or HEIGHT * accentScale > safe.height * 0.35) do
    accentScale = accentScale / 2
  end
  local stripHeight = HEIGHT * accentScale
  if safe.height - stripHeight < 1 then
    stripHeight = math.max(0, safe.height - 1)
  end
  local stage = { x = safe.x, y = safe.y + stripHeight, width = safe.width, height = safe.height - stripHeight }
  local accentWidth = WIDTH * accentScale
  local accent = {
    clip = { x = safe.x, y = safe.y, width = safe.width, height = stripHeight },
    x = safe.x + (safe.width - accentWidth) / 2,
    y = safe.y + (stripHeight - HEIGHT * accentScale) / 2,
    scale = accentScale,
  }
  local boundedHeight = math.min(canvasHeight, CANVAS_MAX_HEIGHT)
  local canvasWidth = math.min(CANVAS_MAX_WIDTH, math.max(1, math.floor(boundedHeight * 4 / 3)))
  return {
    stage = stage,
    accent = accent,
    canvasWidth = canvasWidth,
    canvasHeight = boundedHeight,
  }
end

-- Tall host: upper 2D edition art over the top half, the lower 3D cover
-- below it, and the upper art at the largest fitting integer scale
-- vertically centered inside its half. The model
-- target stays the fixed sourced 4:3 shape; only the upper stage rect
-- adapts to the host.
local function tallComposition(safe)
  local upper = { x = safe.x, y = safe.y, width = safe.width, height = safe.height / 2 }
  local lower = { x = safe.x, y = safe.y + safe.height / 2, width = safe.width, height = safe.height / 2 }
  -- Only the tall upper stage consumes these dimensions; the dual
  -- auxiliary reuses this shape record for its 2D lower half while the
  -- principal stage keeps its own bounded target.
  local canvasHeight = math.min(CANVAS_HEIGHT_TALL_SINGLE, CANVAS_MAX_HEIGHT)
  local canvasWidth = math.min(CANVAS_MAX_WIDTH, math.max(1, math.floor(canvasHeight * 4 / 3)))
  local integer = math.floor(math.min(lower.width / WIDTH, lower.height / HEIGHT))
  local artScale, artWidth, artHeight
  if integer >= 1 then
    artScale, artWidth, artHeight = integer, WIDTH * integer, HEIGHT * integer
  else
    artScale = math.min(lower.width / WIDTH, lower.height / HEIGHT)
    artWidth, artHeight = WIDTH * artScale, HEIGHT * artScale
  end
  return {
    upper = upper,
    lower = lower,
    art = {
      scale = artScale,
      x = lower.x + (lower.width - artWidth) / 2,
      y = lower.y + (lower.height - artHeight) / 2,
      width = artWidth,
      height = artHeight,
    },
    canvasWidth = canvasWidth,
    canvasHeight = canvasHeight,
  }
end

function HgssTitleScene:_drawSingleStage(composition)
  drawStageCanvas(self, composition.bounds)
  local accent = composition.accent
  if accent ~= nil and accent.clip.height > 0 then
    drawOverlaySurface(self, accent.clip, assert(self.surfaces).subscreenLower, accent.x, accent.y, accent.scale)
  end
end

-- Ensures the title-local horizontal blend shader exists. The shader only
-- carries the spatial mask; reveal and glow stay in the draw color so
-- overlay-phase tests keep observing their sourced schedule via getColor.
local function ensureBlendShader(self)
  if self.blendShader ~= nil then
    return self.blendShader
  end
  local ok, shader = pcall(self.graphics.newShader, BLEND_SHADER_CODE)
  if not ok or shader == nil then
    return nil
  end
  self.blendShader = shader
  return shader
end

-- Single-screen cinematic composition: fullscreen 3D legendary backdrop
-- with the 2D burst left and the text logo middle-left, blended into the
-- 3D on the right. Geometry derives from the live safe bounds, never
-- from hardcoded window dimensions.
local function cinematicComposition(safe, configuration)
  local bounds = { x = safe.x, y = safe.y, width = safe.width, height = safe.height }
  local canvasWidth, canvasHeight, fadeStart, fadeEnd
  local logoScale, lowerScale
  if configuration == "wide" then
    local aspect = safe.width / safe.height
    canvasHeight = math.min(CANVAS_HEIGHT_WIDE_SINGLE, CANVAS_MAX_HEIGHT)
    canvasWidth = math.max(1, math.floor(canvasHeight * aspect + 0.5))
    if canvasWidth > CANVAS_MAX_WIDTH then
      canvasWidth = CANVAS_MAX_WIDTH
      canvasHeight = math.max(1, math.floor(canvasWidth / aspect + 0.5))
    end
    fadeStart, fadeEnd = FADE_WIDE_START, FADE_WIDE_END
    logoScale = safe.height / HEIGHT
    -- Compact text hugs the left edge inside the left third so the
    -- legendary clears it; the full-height burst behind it avoids a
    -- horizontal seam.
    lowerScale = logoScale * 0.47
  else
    canvasWidth, canvasHeight = CANVAS_WIDTH_NATIVE_SINGLE, CANVAS_HEIGHT_NATIVE_SINGLE
    fadeStart, fadeEnd = FADE_NATIVE_START, FADE_NATIVE_END
    -- Full-height burst avoids a horizontal seam; the compact text
    -- keeps the branding inside the left third on 4:3 too.
    logoScale = safe.height / HEIGHT
    lowerScale = logoScale * 0.40
  end
  local logoWidth, logoHeight = WIDTH * logoScale, HEIGHT * logoScale
  -- The burst's bright core (image center) sits at 20% width, under
  -- the text logo near the N, with the glow spilling right into the
  -- transition. The cropped left edge stays behind the opaque
  -- branding, so no seam shows.
  local logo = {
    x = safe.x + safe.width * 0.20 - logoWidth / 2,
    y = safe.y,
    scale = logoScale,
    width = logoWidth,
    height = logoHeight,
  }
  local lowerWidth, lowerHeight = WIDTH * lowerScale, HEIGHT * lowerScale
  local lower = {
    x = safe.x + safe.width * 0.01,
    y = safe.y + (safe.height - lowerHeight) / 2,
    scale = lowerScale,
    width = lowerWidth,
    height = lowerHeight,
  }
  -- The 3D scene begins at the fade instead of running fullscreen
  -- behind the logo: its left edge hides under the opaque 2D art at
  -- fadeStart and the blend reveals it through the transition. Cover
  -- into the right sub-region centers the legendary in the unobstructed
  -- area right of fadeEnd, clear of the left logo.
  local stage3D = {
    x = safe.x + safe.width * fadeStart,
    y = safe.y,
    width = safe.width * (1 - fadeStart),
    height = safe.height,
  }
  return {
    configuration = configuration,
    bounds = bounds,
    stageWidth = bounds.width,
    stageHeight = bounds.height,
    canvasWidth = canvasWidth,
    canvasHeight = canvasHeight,
    logo = logo,
    lower = lower,
    fadeStart = fadeStart,
    fadeEnd = fadeEnd,
    stage3D = stage3D,
    stageShift = (stage3D.x + stage3D.width / 2) - (bounds.x + bounds.width / 2),
    lowerPanel = false,
  }
end

local function editionBackdrop(versionId)
  local tint = EDITION_COLORS[versionId] or { 0.38, 0.65, 0.88 }
  return { tint[1] * 0.12, tint[2] * 0.12, tint[3] * 0.18, 1 }
end

function HgssTitleScene:_drawCinematicSingle(composition)
  local graphics = self.graphics
  local surfaces = assert(self.surfaces)
  local bounds = assert(composition.bounds, "cinematic composition has drawable bounds")
  -- Opaque edition-tinted backdrop behind the transparent 3D target so
  -- uncovered canvas regions never show black bands or checker.
  local backdrop = editionBackdrop(self.versionId)
  LogicalSurface.clip(graphics, bounds, function()
    graphics.setColor(backdrop[1], backdrop[2], backdrop[3], 1)
    graphics.rectangle("fill", bounds.x, bounds.y, bounds.width, bounds.height)
  end)
  drawCinematicCanvas(self, composition, assert(composition.stage3D, "cinematic composition has a 3D stage"))
  local shader = ensureBlendShader(self)
  local pixelRatio = self.pixelRatio or 1
  -- Unlike overlayTone, the cinematic blend skips the sourced reveal
  -- fade (alpha stays 1): fading the fullscreen backdrop in over the
  -- first second reads as a bug, while the glow pulse stays.
  local shade, alpha = pulseShade(self), 1
  local function drawBlended(image, geom)
    LogicalSurface.clip(graphics, bounds, function()
      if shader ~= nil then
        graphics.setShader(shader)
        shader:send("fadeStart", composition.fadeStart)
        shader:send("fadeEnd", composition.fadeEnd)
        shader:send("boundsX", bounds.x * pixelRatio)
        shader:send("boundsWidth", bounds.width * pixelRatio)
      end
      graphics.setColor(shade, shade, shade, alpha)
      graphics.draw(image, geom.x, geom.y, 0, geom.scale, geom.scale)
      if shader ~= nil then
        graphics.setShader()
      end
    end)
  end
  -- Burst background first, text logo above to preserve readability;
  -- both share the same horizontal mask so the right side exposes the
  -- unobstructed legendary.
  drawBlended(surfaces.editionLogo, composition.logo)
  drawBlended(surfaces.subscreenLower, composition.lower)
end

function HgssTitleScene:_drawTall()
  local composition = self.layout.composition
  local graphics = self.graphics
  local surfaces = assert(self.surfaces)
  -- Swapped halves: the animated 3D legendary plays on the bottom,
  -- the 2D edition art sits on top. Both halves are equal-sized, so
  -- the lower-computed art remaps to the upper half by the half offset.
  local upper, lower = composition.upper, composition.lower
  drawStageCanvas(self, lower)
  local logoScale = math.max(upper.width / WIDTH, upper.height / HEIGHT)
  local logoWidth, logoHeight = WIDTH * logoScale, HEIGHT * logoScale
  local art = composition.art
  local artY = art.y - (lower.y - upper.y)
  LogicalSurface.clip(graphics, upper, function()
    local shade, alpha = overlayTone(self)
    graphics.setColor(shade, shade, shade, alpha)
    graphics.draw(
      surfaces.editionLogo,
      upper.x + (upper.width - logoWidth) / 2,
      upper.y + (upper.height - logoHeight) / 2,
      0,
      logoScale,
      logoScale
    )
    graphics.setColor(shade, shade, shade, alpha)
    graphics.draw(surfaces.subscreenLower, art.x, artY, 0, art.scale, art.scale)
  end)
end

function HgssTitleScene:_drawDual()
  local composition = self.layout.composition
  local graphics = self.graphics
  local surfaces = assert(self.surfaces)
  self:_drawSingleStage(composition.principal)
  local auxiliary = composition.auxiliary
  local lower = auxiliary.lower
  local logoScale = math.max(lower.width / WIDTH, lower.height / HEIGHT)
  local logoWidth, logoHeight = WIDTH * logoScale, HEIGHT * logoScale
  local art = auxiliary.art
  LogicalSurface.clip(graphics, lower, function()
    local shade, alpha = overlayTone(self)
    graphics.setColor(shade, shade, shade, alpha)
    graphics.draw(
      surfaces.editionLogo,
      lower.x + (lower.width - logoWidth) / 2,
      lower.y + (lower.height - logoHeight) / 2,
      0,
      logoScale,
      logoScale
    )
    graphics.setColor(shade, shade, shade, alpha)
    graphics.draw(surfaces.subscreenLower, art.x, art.y, 0, art.scale, art.scale)
  end)
end

function HgssTitleScene:_drawUi(status)
  local graphics = self.graphics
  graphics.push("all")
  -- The prompt tint is the compiled retail text-palette RGB per edition
  -- (src/title_screen.c): HeartGold RGB(27, 8, 0), SoulSilver
  -- RGB(0, 28, 31). The shadow index matches the foreground index, so a
  -- shadow pass reuses this same RGB.
  if promptVisible(self) then
    local rect = assert(self.layout.prompt)
    local renderer = assert(self.textRenderer, "title prompt prints with the ROM font")
    local lineHeight = assert(renderer.fontDef.lineHeight, "ROM font carries its line height")
    -- Integer scale of the decomp strip so the bitmap glyphs stay
    -- crisp, capped small; the line centers in the full-width strip
    -- exactly as the retail centered window does on the top screen.
    local scale = math.min(MAX_PROMPT_SCALE, math.max(1, math.floor(rect.height / lineHeight)))
    local promptText = assert(self.bundle.prompt.text, "title prompt carries its extracted text")
    local promptTokens = assert(self.bundle.prompt.tokens, "title prompt carries its extracted tokens")
    local alignment = assert(self.bundle.prompt.alignment, "title prompt keeps its extracted alignment")
    assert(alignment == "center", "title prompt alignment stays retail-centered")
    local textWidth = renderer:textWidth(promptText) * scale
    local fg = assert(self.bundle.prompt.color.foregroundRgb, "title prompt ink is missing")
    local sh = assert(self.bundle.prompt.color.shadowRgb, "title prompt shadow is missing")
    local function byte(channel)
      return math.floor(channel * 255 + 0.5)
    end
    local palette = {
      foreground = { r = byte(fg[1]), g = byte(fg[2]), b = byte(fg[3]) },
      shadow = { r = byte(sh[1]), g = byte(sh[2]), b = byte(sh[3]) },
      background = { r = 0, g = 0, b = 0, a = 0 },
    }
    graphics.push()
    graphics.translate(rect.x + (rect.width - textWidth) / 2, rect.y)
    graphics.scale(scale, scale)
    renderer:drawLineWithPalette(promptTokens, 0, 0, palette)
    graphics.pop()
  end
  -- While the menu stages the title holds its art and prompt with no
  -- staging copy: only a genuine failure earns a line below.
  if status and status.titleError ~= nil then
    graphics.setColor(1, 0.65, 0.5, 1)
    graphics.printf("Title unavailable — Esc to return", 24, self.height - 30, math.max(1, self.width - 48), "center")
  elseif status and (status.menuError ~= nil or status.error ~= nil) then
    graphics.setColor(1, 0.65, 0.5, 1)
    graphics.printf(
      "Menu unavailable — press R to retry",
      24,
      self.height - 30,
      math.max(1, self.width - 48),
      "center"
    )
  end
  graphics.pop()
end

function HgssTitleScene:draw(status)
  if self.disposed then
    return
  end
  self:_drawModel()
  local composition = self.layout.composition
  if composition.configuration == "dualDisplay" then
    self:_drawDual()
  elseif composition.configuration == "tall" then
    self:_drawTall()
  else
    self:_drawCinematicSingle(composition)
  end
  self:_drawUi(status)
end

-- Rebuilds the bounded 3D target transactionally: the new canvas swaps in
-- only after a successful allocation, so a failed resize keeps the last
-- drawable scene. Source tick, camera and animation state never reset.
-- A failed rebuild keeps the previous canvas and reports nothing: resize
-- has no error channel back through the running state, and the cover draw
-- below keeps the stale target filling the new stage.
local function rebuildCanvas(self, width, height)
  if self.canvas ~= nil and self.canvasWidth == width and self.canvasHeight == height then
    return true
  end
  local ok, canvas = pcall(self.graphics.newCanvas, width, height, {
    format = "rgba8",
    readable = true,
    dpiscale = 1,
  })
  if not ok then
    return false
  end
  if self.canvas ~= nil then
    self.canvas:release()
  end
  self.canvas = canvas
  self.canvasWidth, self.canvasHeight = width, height
  return true
end

function HgssTitleScene:resize(width, height)
  assert(width > 0 and height > 0, "title dimensions must be positive")
  self.width, self.height = width, height
  local measurement = self.displayContext:measure(width, height)
  local configuration = ApplicationLayout.classify(measurement, self.layout and self.layout.configuration)
  local selected = ApplicationLayout.selectSurfaces(measurement)
  local primary = selected.primary.usableBounds
  local secondary = selected.secondary and selected.secondary.usableBounds or nil
  local main = primary
  if configuration == "dualDisplay" and secondary == nil then
    configuration = "nativeLike"
  end
  if configuration == "wide" or configuration == "tall" then
    main = primary
  end
  assert(main ~= nil, "title display has no unoccupied safe area")
  self.pixelRatio = measurement.pixelRatio or 1
  -- Decomp reference (pokeheartgold src/title_screen.c,
  -- sTouchToStartWindow = { GF_BG_LYR_MAIN_3, 0, 18, 32, 2 }): the
  -- prompt is a full-width strip at tile rows 18-19 of the 256x192
  -- top screen, centered, over the lower 3D exactly as retail.
  local function promptStrip(topScreen)
    return {
      x = topScreen.x,
      y = topScreen.y + topScreen.height * 144 / 192,
      width = topScreen.width,
      height = topScreen.height * 16 / 192,
    }
  end
  local composition
  if configuration == "dualDisplay" then
    local principal = stageComposition(primary, CANVAS_HEIGHT_NATIVE)
    local auxiliary = tallComposition(assert(secondary))
    composition = {
      configuration = configuration,
      bounds = principal.stage,
      stageWidth = principal.stage.width,
      stageHeight = principal.stage.height,
      principal = {
        configuration = configuration,
        bounds = principal.stage,
        stageWidth = principal.stage.width,
        stageHeight = principal.stage.height,
        accent = principal.accent,
      },
      auxiliary = auxiliary,
      accent = principal.accent,
      lowerPanel = false,
    }
    rebuildCanvas(self, principal.canvasWidth, principal.canvasHeight)
    self.projectionAspect = 4 / 3
  elseif configuration == "tall" then
    local tall = tallComposition(main)
    composition = {
      configuration = configuration,
      bounds = { x = main.x, y = main.y, width = main.width, height = main.height },
      stageWidth = main.width,
      stageHeight = main.height,
      upper = tall.upper,
      lower = tall.lower,
      art = tall.art,
      lowerPanel = true,
    }
    rebuildCanvas(self, tall.canvasWidth, tall.canvasHeight)
    self.projectionAspect = 4 / 3
  else
    local staged = cinematicComposition(main, configuration)
    composition = staged
    if configuration == "wide" then
      self.projectionAspect = staged.canvasWidth / staged.canvasHeight
    else
      self.projectionAspect = 4 / 3
    end
    rebuildCanvas(self, staged.canvasWidth, staged.canvasHeight)
  end
  -- The prompt strip always maps the decomp top-screen window onto the
  -- 3D stage: the full single screen for cinematic, the lower half for
  -- tall (the legendary plays on the bottom there), and the world
  -- (upper) surface for genuine dual display.
  local prompt
  if configuration == "tall" then
    prompt = promptStrip(assert(composition.lower, "tall composition stages 3D in its lower half"))
  else
    prompt = promptStrip(main)
  end
  self.layout = {
    configuration = configuration,
    composition = composition,
    primary = primary,
    secondary = secondary,
    main = main,
    prompt = prompt,
    safe = main,
  }
end

function HgssTitleScene:dispose()
  if self.disposed then
    return
  end
  self.disposed = true
  local images, pool, imageAssets, renderer, canvas, shader, textRenderer =
    self.images, self.pool, self.imageAssets, self.renderer, self.canvas, self.blendShader, self.textRenderer
  self.images, self.pool, self.imageAssets, self.renderer, self.canvas, self.blendShader, self.textRenderer =
    {}, nil, nil, nil, nil, nil, nil
  self.legend, self.sparkle, self.surfaces, self.bundle, self.sourceEnvironment = nil, nil, nil, nil, nil
  for _, image in ipairs(images) do
    image:release()
  end
  if canvas ~= nil then
    canvas:release()
  end
  if pool ~= nil then
    pool:release()
  end
  if imageAssets ~= nil then
    -- Every lease is back at the owner, so disposal reclaims the classified
    -- textures the title borrowed.
    imageAssets:dispose()
  end
  if renderer ~= nil then
    renderer:release()
  end
  if shader ~= nil then
    shader:release()
  end
  if textRenderer ~= nil then
    textRenderer:release()
  end
end

return HgssTitleScene
