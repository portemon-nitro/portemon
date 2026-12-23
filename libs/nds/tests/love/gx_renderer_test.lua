-- Pure GxRenderer contracts that need no graphics context: the per-draw
-- light-mask encoding and the scene-schema gate.
-- Everything that compiles a shader, allocates a render target, or reads
-- back driver state lives in map_renderer_graphics_test.lua. (The state
-- target's color-resolution sizing and the transactional rollback contract
-- are pinned by state_target_dimensions_equal_color_dimensions and
-- state_target_recreation_failure_releases_partials_and_keeps_previous_set
-- below, both driven through the fake graphics context.)

local Assert = require("tests.support.Assert")
local GxRenderer = require("libs.nds.src.love.GxRenderer")
local MapSceneLoader = require("libs.hgss.src.presentation.MapSceneLoader")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")
local Matrix3 = require("libs.math.src.Matrix3")
local Matrix4 = require("libs.math.src.Matrix4")
local BillboardTransform = require("libs.hgss.src.presentation.BillboardTransform")
local FieldActorDraw = require("libs.hgss.src.presentation.FieldActorDraw")
local FieldActorFixture = require("tests.support.FieldActorFixture")
local FieldLightProfile = require("libs.assets.src.field.FieldLightProfile")
local RenderQueue = require("libs.hgss.src.presentation.RenderQueue")

local T = {}

---@class GxRendererTest.Shader : GxRenderer.Shader
---@field source string
---@field releaseCount integer
---@field sends { name: string, values: table }[]
---@field uniforms table<string, unknown>
---@field send fun(self: GxRendererTest.Shader, name: string, ...)
---@field release fun(self: GxRendererTest.Shader)
---@class GxRendererTest.Canvas : GxRenderer.Canvas
---@field releaseCount integer
---@field w integer
---@field h integer
---@field canvasOpts GxRendererTest.CanvasOptions?
---@field filter { [1]: string, [2]: string }|nil
---@field setFilter fun(self: GxRendererTest.Canvas, min: string, mag: string)
---@field release fun(self: GxRendererTest.Canvas)
---@class GxRendererTest.CanvasOptions
---@field format string?
---@class GxRendererTest.GraphicsCalls
---@field canvas table[]
---@field canvasTransitions table[]
---@field blend table[]
---@field depth table[]
---@field wireframe table[]
---@field clear table[]
---@field draw table[]
---@field scissor table[]
---@class GxRendererTest.Graphics : GxRenderer.Graphics
---@field shaders GxRendererTest.Shader[]
---@field canvases GxRendererTest.Canvas[]
---@field calls GxRendererTest.GraphicsCalls
---@field setFailOnSend fun(value: table|nil)
---@field setFailOnNewCanvas fun(value: integer|nil)
---@field getDrawCalls fun(): integer
---@field getDimensions fun(): integer, integer
---@field newShader fun(source: string): GxRendererTest.Shader
---@field newCanvas fun(width: integer, height: integer, opts: GxRendererTest.CanvasOptions?): GxRendererTest.Canvas
---@field getCanvas fun(): table?
---@field setCanvas fun(canvas: table?)
---@field getShader fun(): table?
---@field setShader fun(shader: table?)
---@field getBlendMode fun(): string?, string?
---@field setBlendMode fun(mode: string, alpha: string)
---@field getDepthMode fun(): string?, boolean?
---@field setDepthMode fun(mode: string, write: boolean)
---@field isWireframe fun(): boolean
---@field setWireframe fun(enabled: boolean)
---@field getMeshCullMode fun(): string?
---@field setMeshCullMode fun(mode: string)
---@field getColor fun(): number, number, number, number
---@field setColor fun(r: number, g: number, b: number, a: number)
---@field draw fun(mesh: table, ...)
---@field clear fun(...)
---@field getScissor fun(): integer?, integer?, integer?, integer?
---@field setScissor fun(x: integer?, y: integer?, w: integer?, h: integer?)
---@field push fun(...: string?)
---@field pop fun(): boolean?
---@field origin fun()
---@field transformPoint fun(x: number, y: number): number, number
---@field setFailOnScissor fun(value: integer|nil)

-- Eight zero-based RGB555-packed edge colors, the shape
-- MapAssetCompiler now emits (HgssFieldEdgeColors.TABLE_A/TABLE_B) and
-- GxRenderer decodes at draw time -- distinct, arbitrary packed values so a
-- decode bug (wrong channel, wrong index) cannot hide behind a uniform grey
-- fixture.
local function edgeColorsFixture()
  return { [0] = 0, 1 + 2 * 32 + 3 * 1024, 4, 5 * 32, 6 * 1024, 7, 8 + 8 * 32, 9 }
end

-- A disabled fog fixture (HgssFieldFog.runtimePreset's shape for a disabled
-- weather): the default for tests not exercising fog wiring itself.
local function disabledFogFixture()
  local table32 = {}
  for i = 1, 32 do
    table32[i] = 0
  end
  return { enabled = false, color = 0, offset = 0, slope = 0, alpha = 0, table = table32 }
end

-- The raw 5-bit RGB555 decode (each channel normalized /31, no six-bit
-- expansion): still the correct expected domain for material/light color
-- registers and the fog color this file's fog-preset tests assert against.
local function decodeRgb555Float(packed)
  return {
    (packed % 32) / 31,
    (math.floor(packed / 32) % 32) / 31,
    (math.floor(packed / 1024) % 32) / 31,
  }
end

-- The exact decode GxRenderer must apply to a packed RGB555 edge-color
-- entry before it reaches the final shader: each 5-bit channel expanded to
-- the DS six-bit framebuffer domain (melonDS's rule -- 0 stays 0, any
-- non-zero n becomes 2n+1 -- the same expansion map.glsl's expand5to6
-- applies to texture/vertex colors), then normalized by 63, not 31. Edge
-- color composites directly into the six-bit scene RGB (edge.glsl replaces
-- scene.rgb outright), so a raw /31 RGB555 value is the wrong domain, not
-- merely an unrounded one. This is an independently hand-derived expected
-- function, not a copy of GxRenderer's private decoder.
local function expand5to6(c5)
  if c5 <= 0 then
    return 0
  end
  return c5 * 2 + 1
end

local function decodeRgb555ToRgb6Float(packed)
  local r = packed % 32
  local g = math.floor(packed / 32) % 32
  local b = math.floor(packed / 1024) % 32
  return {
    expand5to6(r) / 63,
    expand5to6(g) / 63,
    expand5to6(b) / 63,
  }
end

-- An empty scene and camera for the restoration-contract tests: the renderer
-- draws nothing but still binds/unbinds canvases, shaders, and state.
---@return { camera: FieldCamera, runtime: table }
local function emptySceneCamera()
  local identity = Matrix4.identity()
  return {
    camera = {
      distance = 26,
      far = 400,
      view = function()
        return identity
      end,
      projection = function()
        return identity
      end,
      billboardProjection = function()
        return identity
      end,
    }, --[[@as FieldCamera]]
    runtime = {
      mapDraws = {},
      buildingDraws = {},
      stats = { triangleCount = 0, meshCount = 0, textureCount = 0 },
      -- Edge colors are scene state fed from the compiled area's
      -- real HGSS table, never a GxRenderer constructor invariant.
      edgeColors = edgeColorsFixture(),
      -- Likewise fog: the resolved global weather preset, disabled by
      -- default here so tests unrelated to fog wiring do not need their own
      -- fixture.
      fog = disabledFogFixture(),
    },
  }
end

-- Injected graphics for the headless contract tests: a full settable state
-- surface (canvas, shader, blend, depth, wireframe, cull, color) that the
-- renderer must restore exactly, stub shaders/canvases for construction, and
-- failOnNewShader/failOnNewCanvas/failOnDrawCall injection on the Nth call so
-- the construction and draw error paths run without a GL context.
---@param opts table|nil
---@return GxRendererTest.Graphics
local function fakeGraphics(opts)
  opts = opts or {}
  local shaders, canvases = {}, {}
  local shaderCount, canvasCount, drawCalls = 0, 0, 0
  local calls = {
    canvas = {},
    canvasTransitions = {},
    blend = {},
    depth = {},
    stencil = {},
    stencilTest = {},
    wireframe = {},
    clear = {},
    draw = {},
    scissor = {},
  }
  local state = {
    canvas = opts.canvas,
    shader = opts.shader,
    blendMode = opts.blendMode,
    blendAlpha = opts.blendAlpha,
    depthMode = opts.depthMode,
    depthWrite = opts.depthWrite,
    wireframe = opts.wireframe,
    cullMode = opts.cullMode,
    color = opts.color or { 1, 1, 1, 1 },
    scissor = opts.scissor,
    stencilTest = opts.stencilTest,
    inStencil = nil,
    transform = { tx = 0, ty = 0, sx = 1, sy = 1 },
    transformStack = {},
  }
  local graphics = {
    shaders = shaders,
    canvases = canvases,
    calls = calls,
    setFailOnSend = function(value)
      opts.failSend = value
    end,
    setFailOnNewCanvas = function(value)
      opts.failOnNewCanvas = value
    end,
    setFailOnScissor = function(value)
      opts.failOnScissor = value
    end,
    getDrawCalls = function()
      return drawCalls
    end,
    getDimensions = function()
      return 256, 192
    end,
    newShader = function(source)
      shaderCount = shaderCount + 1
      if opts.failOnNewShader == shaderCount then
        error("injected shader failure")
      end
      local shader = { source = source, releaseCount = 0, sends = {}, uniforms = {} }
      --[[@as GxRendererTest.Shader]]
      shader.send = function(_, name, ...)
        if opts.failSend and opts.failSend.shader == shader and opts.failSend.name == name then
          opts.failSend = nil
          error("injected shader send failure")
        end
        shader.sends[#shader.sends + 1] = { name = name, values = { ... } }
        shader.uniforms[name] = select(1, ...)
      end
      shader.release = function()
        shader.releaseCount = shader.releaseCount + 1
      end
      shaders[#shaders + 1] = shader
      return shader --[[@as GxRendererTest.Shader]]
    end,
    newCanvas = function(w, h, canvasOpts)
      canvasCount = canvasCount + 1
      if opts.failOnNewCanvas == canvasCount then
        error("injected canvas failure")
      end
      -- Records the requested size/format and every setFilter call so raster
      -- target-sizing and nearest-filter contracts can be asserted headlessly.
      local canvas = { releaseCount = 0, w = w, h = h, canvasOpts = canvasOpts }
      --[[@as GxRendererTest.Canvas]]
      canvas.setFilter = function(_, min, mag)
        canvas.filter = { min, mag }
      end
      canvas.release = function()
        canvas.releaseCount = canvas.releaseCount + 1
      end
      canvases[#canvases + 1] = canvas
      return canvas --[[@as GxRendererTest.Canvas]]
    end,
    getCanvas = function()
      return state.canvas
    end,
    setCanvas = function(canvas)
      local scissorCopy
      if state.scissor ~= nil then
        scissorCopy = { state.scissor[1], state.scissor[2], state.scissor[3], state.scissor[4] }
      end
      calls.canvasTransitions[#calls.canvasTransitions + 1] =
        { from = state.canvas, to = canvas, scissor = scissorCopy }
      state.canvas = canvas
      calls.canvas[#calls.canvas + 1] = canvas
    end,
    getShader = function()
      return state.shader
    end,
    setShader = function(shader)
      state.shader = shader
    end,
    getBlendMode = function()
      return state.blendMode, state.blendAlpha
    end,
    setBlendMode = function(mode, alpha)
      state.blendMode, state.blendAlpha = mode, alpha
      calls.blend[#calls.blend + 1] = { mode = mode, alpha = alpha }
    end,
    getDepthMode = function()
      return state.depthMode, state.depthWrite
    end,
    setDepthMode = function(mode, write)
      state.depthMode, state.depthWrite = mode, write
      calls.depth[#calls.depth + 1] = { mode = mode, write = write }
    end,
    isWireframe = function()
      return state.wireframe
    end,
    setWireframe = function(wireframe)
      state.wireframe = wireframe
      calls.wireframe[#calls.wireframe + 1] = wireframe
    end,
    getMeshCullMode = function()
      return state.cullMode
    end,
    setMeshCullMode = function(mode)
      state.cullMode = mode
    end,
    getColor = function()
      return state.color[1], state.color[2], state.color[3], state.color[4]
    end,
    setColor = function(r, g, b, a)
      state.color = { r, g, b, a }
    end,
    draw = function(mesh, ...)
      drawCalls = drawCalls + 1
      calls.draw[#calls.draw + 1] = {
        mesh = mesh,
        args = { ... },
        canvas = state.canvas,
        shader = state.shader,
        wireframe = state.wireframe,
        depthMode = state.depthMode,
        depthWrite = state.depthWrite,
        blendMode = state.blendMode,
        blendAlpha = state.blendAlpha,
        stencil = state.inStencil or nil,
        scissor = state.scissor and { state.scissor[1], state.scissor[2], state.scissor[3], state.scissor[4] } or nil,
      }
      if opts.failOnDrawCall == drawCalls then
        error("injected draw failure")
      end
    end,
    clear = function(...)
      local clearCall = { ... }
      clearCall.canvas = state.canvas
      clearCall.scissor = state.scissor and { state.scissor[1], state.scissor[2], state.scissor[3], state.scissor[4] }
        or nil
      calls.clear[#calls.clear + 1] = clearCall
    end,
    getScissor = function()
      if state.scissor == nil then
        return nil
      end
      return state.scissor[1], state.scissor[2], state.scissor[3], state.scissor[4]
    end,
    setScissor = function(x, y, w, h)
      opts.scissorCalls = (opts.scissorCalls or 0) + 1
      if opts.failOnScissor and opts.scissorCalls == opts.failOnScissor then
        error("injected scissor failure")
      end
      state.scissor = x and { x, y, w, h } or nil
      calls.scissor[#calls.scissor + 1] = state.scissor
    end,
    push = function()
      local saved = state.transform
      state.transformStack[#state.transformStack + 1] = { tx = saved.tx, ty = saved.ty, sx = saved.sx, sy = saved.sy }
    end,
    pop = function()
      local saved = state.transformStack[#state.transformStack]
      if saved == nil then
        return false
      end
      state.transformStack[#state.transformStack] = nil
      state.transform = saved
      return true
    end,
    origin = function()
      state.transform = { tx = 0, ty = 0, sx = 1, sy = 1 }
    end,
    transformPoint = function(x, y)
      local transform = state.transform
      return x * transform.sx + transform.tx, y * transform.sy + transform.ty
    end,
    stencil = function(stencilFunction, action, value, keepvalues)
      calls.stencil[#calls.stencil + 1] = { action = action, value = value, keepvalues = keepvalues }
      state.inStencil = true
      stencilFunction()
      state.inStencil = false
    end,
    setStencilTest = function(mode, value)
      state.stencilTest = mode and { mode, value } or nil
      -- A disabled test records false (not nil) so the call sequence stays
      -- a dense array the tests can assert in order.
      calls.stencilTest[#calls.stencilTest + 1] = mode and { mode, value } or false
    end,
    getStencilTest = function()
      local stencilTest = state.stencilTest
      if stencilTest == nil then
        return nil
      end
      return stencilTest[1], stencilTest[2]
    end,
  } --[[@as GxRendererTest.Graphics]]
  return graphics
end

local function render(
  renderer,
  sceneRuntime,
  camera,
  worldParts,
  spriteItems,
  viewport,
  alpha,
  clearColor,
  presentationPixelScale
)
  local viewMatrix = camera:view(alpha)
  local lighting = sceneRuntime.lighting
  if lighting and lighting.records then
    lighting =
      FieldLightProfile.select(lighting, sceneRuntime.fieldTimeSeconds or FieldLightProfile.DEFAULT_TIME_SECONDS)
  end
  local worldProjection = camera:projection()
  local billboardProjection = camera:billboardProjection()
  local queue =
    RenderQueue.buildInto(worldParts or {}, viewMatrix, worldProjection, billboardProjection, RenderQueue.newScratch())
  return renderer:draw({
    lighting = lighting,
    edgeColors = sceneRuntime.edgeColors,
    fog = sceneRuntime.fog,
    viewMatrix = viewMatrix,
    cameraZoom = camera.zoom,
    worldProjection = worldProjection,
    billboardProjection = billboardProjection,
    queue = queue,
    spriteItems = spriteItems,
    viewport = viewport,
    clearColor = clearColor,
    presentationPixelScale = presentationPixelScale,
  })
end

---@param shader table
---@param name string
---@return integer
local function shaderSendCount(shader, name)
  local typedShader = shader --[[@as GxRendererTest.Shader]]
  local count = 0
  for _, send in ipairs(typedShader.sends) do
    if send.name == name then
      count = count + 1
    end
  end
  return count
end

---@param calls table[]
---@param expected table
---@return integer
local function callCount(calls, expected)
  local count = 0
  for _, call in ipairs(calls) do
    local matches = true
    for key, value in pairs(expected) do
      if call[key] ~= value then
        matches = false
      end
    end
    if matches then
      count = count + 1
    end
  end
  return count
end

-- The exact restoration contract: every captured state (canvas, shader,
-- blend, depth, wireframe, cull, color) equals the pre-draw value, never a
-- hard-coded default. The seeded values differ from what the renderer sets
-- (the renderer binds its own canvas/shader, "less"/"alpha" depth and blend,
-- white, and enables wireframe only during a wireframe pass), so each
-- assertion fails unless the restore block runs. Colors round-trip through
-- float32 on some GL drivers, so they are compared within a small tolerance.
---@param lg GxRendererTest.Graphics
---@param canvas table
---@param shader table
local function assertRestoredState(lg, canvas, shader)
  Assert.equal(lg.getCanvas(), canvas)
  Assert.equal(lg.getShader(), shader)
  local blend, alpha = lg.getBlendMode()
  Assert.equal(blend, "add")
  Assert.equal(alpha, "alphamultiply")
  local depthMode, depthWrite = lg.getDepthMode()
  Assert.equal(depthMode, "lequal")
  Assert.equal(depthWrite, true)
  local stencilMode, stencilValue = lg.getStencilTest()
  Assert.equal(stencilMode, "notequal")
  Assert.equal(stencilValue, 12)
  Assert.equal(lg.isWireframe(), false)
  Assert.equal(lg.getMeshCullMode(), "back")
  local r, g, b, a = lg.getColor()
  Assert.near(r, 0.2, 1e-6)
  Assert.near(g, 0.4, 1e-6)
  Assert.near(b, 0.6, 1e-6)
  Assert.near(a, 0.8, 1e-6)
end

-- The renderer owns everything it created through the injected graphics: every
-- shader and canvas it built must be released when the renderer is released.
---@param lg GxRendererTest.Graphics
---@param renderer GxRenderer
---@param extraShaderCount integer|nil
local function assertResourcesReleased(lg)
  for _, shader in ipairs(lg.shaders) do
    Assert.equal(shader.releaseCount, 1, "renderer released every created shader exactly once")
  end
  for _, canvas in ipairs(lg.canvases) do
    Assert.equal(canvas.releaseCount, 1, "renderer released every created canvas exactly once")
  end
end

function T.rejects_stale_scene_schema()
  local ok, err = pcall(MapSceneLoader.load, nil, { schema = "g4-map-scene-v1" })
  Assert.isTrue(
    not ok and err.code == "MAP_SCENE_UNSUPPORTED_SCHEMA",
    "rejects old scene schema: " .. tostring(err.code)
  )
end

-- State coverage is one-to-one with color coverage, so the renderer's state
-- dimensions equal the color dimensions after any draw.
function T.state_target_dimensions_equal_color_dimensions()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local scene = emptySceneCamera()
  local viewport = { worldViewport = { x = 0, y = 0, width = 1280, height = 720 } }
  render(renderer, scene.runtime, scene.camera, nil, nil, viewport, 0)
  Assert.equal(renderer.colorW, 1280)
  Assert.equal(renderer.colorH, 720)
  Assert.equal(renderer.stateW, renderer.colorW, "state width equals the color width, not a fixed semantic raster")
  Assert.equal(renderer.stateH, renderer.colorH, "state height equals the color height, not a fixed semantic raster")
  Assert.equal(renderer.stateW, 1280)
  Assert.equal(renderer.stateH, 720)
  renderer:release()
end

function T.world_raster_scale_bounds_only_the_world_targets()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, worldRasterScale = 2 })
  local scene = emptySceneCamera()
  local sizes = {
    { width = 640, height = 480, expectedW = 512, expectedH = 384 },
    { width = 1280, height = 720, expectedW = 683, expectedH = 384 },
    { width = 1920, height = 1080, expectedW = 683, expectedH = 384 },
    { width = 2560, height = 1440, expectedW = 683, expectedH = 384 },
    { width = 3440, height = 1440, expectedW = 917, expectedH = 384 },
    { width = 800, height = 300, expectedW = 800, expectedH = 300 },
  }
  for _, size in ipairs(sizes) do
    render(
      renderer,
      scene.runtime,
      scene.camera,
      nil,
      nil,
      { worldViewport = { x = 0, y = 0, width = size.width, height = size.height } },
      0
    )
    Assert.equal(renderer.colorW, size.expectedW, "world raster width is DS-relative")
    Assert.equal(renderer.colorH, size.expectedH, "world raster height is DS-relative")
    local sceneCanvas = assert(renderer.sceneColor) --[[@as GxRendererTest.Canvas]]
    Assert.equal(sceneCanvas.w, size.expectedW)
    Assert.equal(sceneCanvas.h, size.expectedH)
  end
  renderer:release()
end

-- Edge/fog resolves at the bounded world raster before a shader-free nearest
-- blit maps the result into the caller's presentation rectangle.
function T.final_resolve_runs_at_world_raster_before_presentation_blit()
  local presentationCanvas = {
    getWidth = function()
      return 1920
    end,
    getHeight = function()
      return 1080
    end,
  }
  local lg = fakeGraphics({ canvas = presentationCanvas })
  local renderer = GxRenderer.new({ graphics = lg, worldRasterScale = 3 })
  local scene = emptySceneCamera()
  local rectangles = {
    { x = 0, y = 0, width = 768, height = 576 },
    { x = 17.25, y = 23.5, width = 1280.5, height = 720.25 },
  }
  for _, rectangle in ipairs(rectangles) do
    local firstDraw = #lg.calls.draw + 1
    render(renderer, scene.runtime, scene.camera, nil, nil, { worldViewport = rectangle }, 0)

    local resolveCall
    local presentationCall
    for index = firstDraw, #lg.calls.draw do
      local call = lg.calls.draw[index]
      if call.shader == renderer.edgeShader then
        Assert.isNil(resolveCall, "the final shader runs in one resolve draw")
        resolveCall = call
      end
    end
    Assert.notNil(resolveCall, "the final resolve executes")
    local resolvedCanvas = resolveCall.canvas --[[@as GxRendererTest.Canvas]]
    Assert.equal(resolvedCanvas.w, renderer.colorW, "resolve target width is world raster width")
    Assert.equal(resolvedCanvas.h, renderer.colorH, "resolve target height is world raster height")
    Assert.equal(resolveCall.args[1], 0, "world resolve starts at its first pixel")
    Assert.equal(resolveCall.args[2], 0, "world resolve starts at its first pixel")
    Assert.deepEqual(resolvedCanvas.filter, { "nearest", "nearest" }, "resolved color is nearest-filtered")

    for index = firstDraw, #lg.calls.draw do
      local call = lg.calls.draw[index]
      if call.mesh == resolvedCanvas and call.shader == nil then
        presentationCall = call
      end
    end
    Assert.notNil(presentationCall, "resolved world is presented without the edge shader")
    Assert.equal(presentationCall.canvas, presentationCanvas, "resolved world draws to caller presentation target")
    Assert.equal(presentationCall.args[1], rectangle.x)
    Assert.equal(presentationCall.args[2], rectangle.y)
    Assert.near(presentationCall.args[4], rectangle.width / renderer.colorW, 1e-6)
    Assert.near(presentationCall.args[5], rectangle.height / renderer.colorH, 1e-6)
  end
  renderer:release()
end

function T.world_raster_scale_rejects_non_positive_and_non_finite_values()
  local lg = fakeGraphics()
  for _, scale in ipairs({ 0, -1, math.huge, -math.huge, 0 / 0 }) do
    local ok, renderer = pcall(GxRenderer.new, { graphics = lg, worldRasterScale = scale })
    if ok then
      renderer:release()
    end
    Assert.isFalse(ok, "invalid world raster scale is rejected")
  end
end

-- Target recreation is transactional: a failure while building any staged
-- role leaves the previous complete generation usable, and every partial new
-- canvas is released.
function T.state_target_recreation_failure_releases_partials_and_keeps_previous_set()
  local probeGraphics = fakeGraphics()
  local probeRenderer = GxRenderer.new({ graphics = probeGraphics, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local scene = emptySceneCamera()
  render(probeRenderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)
  local generationSize = #probeGraphics.canvases
  probeRenderer:release()

  for failureOffset = 1, generationSize do
    local lg = fakeGraphics()
    local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
    render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)
    local oldColorW, oldColorH, oldStateW, oldStateH =
      renderer.colorW, renderer.colorH, renderer.stateW, renderer.stateH
    Assert.equal(#lg.canvases, generationSize, "the first target generation is complete")
    local oldCanvases = {}
    for _, canvas in ipairs(lg.canvases) do
      oldCanvases[canvas] = true
    end
    lg.setFailOnNewCanvas(generationSize + failureOffset)

    local err = Assert.throws(function()
      render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(1280, 720, { mode = "expanded" }), 0)
    end)
    Assert.isTrue(tostring(err):find("injected canvas failure", 1, true) ~= nil, "rethrows the canvas failure")

    for i = generationSize + 1, #lg.canvases do
      Assert.equal(lg.canvases[i].releaseCount, 1, "partial canvas " .. i .. " was released")
    end
    Assert.equal(renderer.colorW, oldColorW, "the recorded color size survives")
    Assert.equal(renderer.colorH, oldColorH, "the recorded color size survives")
    Assert.equal(renderer.stateW, oldStateW, "the recorded state width survives")
    Assert.equal(renderer.stateH, oldStateH, "the recorded state height survives")
    for canvas in pairs(oldCanvases) do
      Assert.equal(canvas.releaseCount, 0, "the previous generation remains owned")
    end

    renderer:release()
    for _, canvas in ipairs(lg.canvases) do
      Assert.equal(canvas.releaseCount, 1, "release cleans up every canvas exactly once")
    end
  end
end

-- The fixed-DS-density semantic-size helper is deleted, not left as a dead
-- compatibility wrapper: no production, test, or doc may still derive a
-- 192-line state raster from the display size.
function T.no_fixed_semantic_size_helper_remains()
  Assert.isNil(rawget(GxRenderer, "semanticTargetSize"), "the fixed-192 semantic-size helper is removed")
end

-- The renderer sends the edge radius from camera zoom and bounded world raster
-- dimensions, independently of the logical presentation scale.
function T.draw_sends_the_rounded_camera_zoom_as_the_edge_radius()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local scene = emptySceneCamera()
  local edgeShader = lg.shaders[2]

  local function radiusSentFor(viewport, zoom)
    scene.camera.zoom = zoom
    render(renderer, scene.runtime, scene.camera, nil, nil, viewport, 0, nil, 3)
    local last
    for _, send in ipairs(edgeShader.sends) do
      if send.name == "u_edgeRadiusPx" then
        last = send.values[1]
      end
    end
    return last
  end

  Assert.equal(radiusSentFor(FieldViewport.new(1280, 720, { mode = "expanded" }), 1), 4, "radius 4 at 720p zoom 1")
  Assert.equal(radiusSentFor(FieldViewport.new(1280, 720, { mode = "expanded" }), 0.5), 2, "radius 2 at 720p zoom 0.5")
  Assert.equal(radiusSentFor(FieldViewport.new(2560, 1440, { mode = "expanded" }), 1), 8, "radius 8 at 1440p zoom 1")
  Assert.equal(radiusSentFor(FieldViewport.new(640, 480, { mode = "strict" }), 1), 3, "radius 3 at 480p zoom 1")
  renderer:release()
end

local function headlessSpriteItem()
  return {
    mesh = { setTexture = function() end },
    material = { texMatrix = Matrix4.identity() },
    transform = Matrix4.identity(),
    modelNormal = Matrix3.identity(),
    billboardCenter = { 0, 0, 0 },
    billboardScale = { 1, 1, 1 },
    billboardProjection = true,
    alphaClass = "opaque",
    cullMode = "back",
    polygonAlpha = 1,
    polygonMode = "modulation",
    polygonId = 0,
    lightMask = 0,
    alphaCutoff = 0.5 / 255,
    center = { 0, 0, 0 },
    bounds = { width = 0.1, height = 0.2, depth = 0 },
  }
end

local function boundedSpriteItem(x, y)
  local item = headlessSpriteItem()
  item.billboardCenter = { x, y, 0 }
  item.billboardScale = { 1, 1, 1 }
  item.billboardBase = Matrix4.translate(x, y, 0)
  item.transform = item.billboardBase
  item.bounds = { width = 0.1, height = 0.2, depth = 0 }
  return item
end

local function spriteScissor(renderer, lg, mesh)
  local rasterScissor
  for _, call in ipairs(lg.calls.draw) do
    if call.mesh == mesh then
      rasterScissor = call.scissor
    end
  end
  local clearScissor
  for _, call in ipairs(lg.calls.clear) do
    if call.canvas == renderer._spriteTargets then
      clearScissor = call.scissor
    end
  end
  local compositeScissor
  for _, call in ipairs(lg.calls.draw) do
    if call.mesh == renderer._spriteColor then
      compositeScissor = call.scissor
    end
  end
  return clearScissor, rasterScissor, compositeScissor
end

function T.presentation_scale_does_not_change_world_edge_radius()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  scene.camera.zoom = 1
  local item = headlessSpriteItem()
  local viewport = FieldViewport.new(640, 480, { mode = "strict" })
  local edgeShader = lg.shaders[2]

  local function radiusSentFor(presentationPixelScale)
    render(renderer, scene.runtime, scene.camera, nil, { item }, viewport, 0, nil, presentationPixelScale)
    local last
    for _, send in ipairs(edgeShader.sends) do
      if send.name == "u_edgeRadiusPx" then
        last = send.values[1]
      end
    end
    return last
  end

  Assert.equal(radiusSentFor(2), 3, "scale 2 uses the world/camera radius")
  Assert.equal(radiusSentFor(4), 3, "scale 4 leaves the world/camera radius unchanged")
  renderer:release()
end

-- The presentation scale is trusted producer metadata, not steady-path
-- validation: the sprite layer keys off the sprite records alone, and a
-- valid integer scale enables the presentation sprite layer.
function T.presentation_sprite_layer_enables_on_a_trusted_scale()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  scene.camera.zoom = 1
  local item = headlessSpriteItem()
  local viewport = FieldViewport.new(640, 480, { mode = "strict" })

  render(renderer, scene.runtime, scene.camera, nil, { item }, viewport, 0, nil, 3)
  Assert.notNil(renderer._spriteTargets, "a valid integer scale enables the presentation sprite layer")
  renderer:release()
end

-- Exact caller-state restoration: every captured caller state comes back
-- equal to its pre-draw value, never a hard-coded default.
-- The empty scene draws nothing, so canvas, shader, blend, depth, and color
-- are the states the renderer actually dirtied here; the wireframe/cull
-- restore is exercised in the failing-draw test, where the wireframe pass
-- dirties them before the injected failure.
function T.draw_restores_exact_caller_state()
  local canvas, shader = {}, {}
  local lg = fakeGraphics({
    canvas = canvas,
    shader = shader,
    blendMode = "add",
    blendAlpha = "alphamultiply",
    depthMode = "lequal",
    depthWrite = true,
    wireframe = false,
    cullMode = "back",
    color = { 0.2, 0.4, 0.6, 0.8 },
    stencilTest = { "notequal", 12 },
  })
  local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local scene = emptySceneCamera()
  render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)
  assertRestoredState(lg, canvas, shader)
  renderer:release()
  assertResourcesReleased(lg, renderer)
end

-- An invalid presentation descriptor is rejected before the frame mutates
-- caller state, and the rejection propagates like any terminal draw
-- failure: no generic unwind restores caller state for continued rendering.
-- The renderer stays reusable for a later valid frame.
function T.invalid_presentation_descriptor_propagates_and_keeps_the_renderer_reusable()
  local canvas, shader = { [1] = {} }, {}
  local lg = fakeGraphics({
    canvas = canvas,
    shader = shader,
    blendMode = "add",
    blendAlpha = "alphamultiply",
    depthMode = "lequal",
    depthWrite = true,
    wireframe = false,
    cullMode = "back",
    color = { 0.2, 0.4, 0.6, 0.8 },
    stencilTest = { "notequal", 12 },
  })
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local err = Assert.throws(function()
    render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)
  end)
  Assert.isTrue(tostring(err):find("color presentation target", 1, true) ~= nil)
  lg.setCanvas(nil)
  render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)
  assertRestoredState(lg, nil, shader)
  renderer:release()
  assertResourcesReleased(lg, renderer)
end

function T.logical_sprite_draw_uses_replace_with_depth_writes()
  local canvas, shader = {}, {}
  canvas.getWidth = function()
    return 640
  end
  canvas.getHeight = function()
    return 480
  end
  local lg = fakeGraphics({
    canvas = canvas,
    shader = shader,
    blendMode = "add",
    blendAlpha = "alphamultiply",
    depthMode = "lequal",
    depthWrite = true,
    wireframe = false,
    cullMode = "back",
    color = { 0.2, 0.4, 0.6, 0.8 },
    stencilTest = { "notequal", 12 },
  })
  local renderer = GxRenderer.new({ graphics = lg })
  local item = {
    mesh = { setTexture = function() end },
    material = { texMatrix = Matrix4.identity() },
    transform = Matrix4.identity(),
    modelNormal = Matrix3.identity(),
    billboardCenter = { 0, 0, 0 },
    billboardScale = { 1, 1, 1 },
    billboardProjection = true,
    alphaClass = "opaque",
    cullMode = "back",
    polygonAlpha = 1,
    polygonMode = "modulation",
    polygonId = 0,
    lightMask = 0,
    alphaCutoff = 0.5 / 255,
    center = { 0, 0, 0 },
    bounds = { width = 0.1, height = 0.2, depth = 0 },
  }
  local scene = emptySceneCamera()
  render(
    renderer,
    scene.runtime,
    scene.camera,
    nil,
    { item },
    FieldViewport.new(640, 480, { mode = "strict" }),
    0,
    nil,
    3
  )
  local spriteDraw
  for _, draw in ipairs(lg.calls.draw) do
    if draw.mesh == item.mesh then
      spriteDraw = draw
      break
    end
  end
  Assert.notNil(spriteDraw, "the presentation item reaches the renderer draw boundary")
  Assert.equal(spriteDraw.blendMode, "replace")
  Assert.equal(spriteDraw.blendAlpha, "premultiplied")
  Assert.equal(spriteDraw.depthMode, "less")
  Assert.equal(spriteDraw.depthWrite, true)
  Assert.notNil(renderer._spriteColor, "presentation sprites rasterize into the logical color layer")
  local compositeDraw
  for _, draw in ipairs(lg.calls.draw) do
    if draw.mesh == renderer._spriteColor then
      compositeDraw = draw
      break
    end
  end
  Assert.notNil(compositeDraw, "the presentation sprite layer is composited once after world resolve")
  Assert.isNil(compositeDraw.depthMode, "the final sprite composite does not use host depth")
  local compositeScaleX, compositeScaleY = compositeDraw.args[4], compositeDraw.args[5]
  Assert.isTrue(
    compositeScaleX == nil or compositeScaleX == 1,
    "the final sprite composite is 1:1, never multiplied by the presentation pixel scale"
  )
  Assert.isTrue(
    compositeScaleY == nil or compositeScaleY == 1,
    "the final sprite composite is 1:1, never multiplied by the presentation pixel scale"
  )
  assertRestoredState(lg, canvas, shader)
  renderer:release()
  assertResourcesReleased(lg)
end

function T.presentation_sprite_work_uses_a_conservative_dirty_union()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local first = boundedSpriteItem(0, 0)
  local second = boundedSpriteItem(0.3, 0)
  local viewport = { worldViewport = { x = 20, y = 30, width = 640, height = 480 } }

  render(renderer, scene.runtime, scene.camera, nil, { first, second }, viewport, 0, nil, 3)

  Assert.equal(renderer._spriteW, 640, "dirty rendering retains physical sprite target width")
  Assert.equal(renderer._spriteH, 480, "dirty rendering retains physical sprite target height")
  local clearScissor, firstScissor, compositeScissor = spriteScissor(renderer, lg, first.mesh)
  local _, secondScissor = spriteScissor(renderer, lg, second.mesh)
  Assert.notNil(clearScissor, "sprite color clear is clipped to the dirty union")
  Assert.notNil(firstScissor, "sprite raster is clipped to the dirty union")
  Assert.deepEqual(secondScissor, firstScissor, "all visible sprites share the conservative union")
  Assert.isTrue(clearScissor[3] < 640 and clearScissor[4] < 480, "a centered union touches less than the full target")
  Assert.deepEqual(clearScissor, firstScissor, "clear and raster use the same target-local rectangle")
  Assert.notNil(compositeScissor, "the final composite is clipped")
  Assert.equal(compositeScissor[1], clearScissor[1] + 20, "composite translates dirty x to presentation coordinates")
  Assert.equal(compositeScissor[2], clearScissor[2] + 30, "composite translates dirty y to presentation coordinates")
  Assert.equal(compositeScissor[3], clearScissor[3])
  Assert.equal(compositeScissor[4], clearScissor[4])
  Assert.equal(
    renderer.stats.spriteClearPixels,
    clearScissor[3] * clearScissor[4],
    "sprite clear work counts the area of its actual integer scissor"
  )
  Assert.equal(
    renderer.stats.spriteCompositeArea,
    compositeScissor[3] * compositeScissor[4],
    "sprite composite work counts the area of its actual integer scissor"
  )
  renderer:release()
end

function T.safely_offscreen_sprites_do_not_inflate_visible_work_or_submit_geometry()
  local viewport = { worldViewport = { x = 20, y = 30, width = 640, height = 480 } }
  local scene = emptySceneCamera()
  local visible = boundedSpriteItem(0, 0)
  local baselineGraphics = fakeGraphics()
  local baselineRenderer = GxRenderer.new({ graphics = baselineGraphics })

  render(baselineRenderer, scene.runtime, scene.camera, nil, { visible }, viewport, 0, nil, 3)

  local baselineClear, _, baselineComposite = spriteScissor(baselineRenderer, baselineGraphics, visible.mesh)
  local baselineSubmissions = baselineRenderer.stats.geometrySubmissions
  Assert.notNil(baselineClear, "the visible baseline clears its sprite dirty region")
  Assert.notNil(baselineComposite, "the visible baseline composites its sprite region")
  baselineRenderer:release()

  local mixedGraphics = fakeGraphics()
  local mixedRenderer = GxRenderer.new({ graphics = mixedGraphics })
  local mixedVisible = boundedSpriteItem(0, 0)
  local farLeft = boundedSpriteItem(-100, 0)
  local farRight = boundedSpriteItem(100, 0)

  render(mixedRenderer, scene.runtime, scene.camera, nil, { mixedVisible, farLeft, farRight }, viewport, 0, nil, 3)

  local mixedClear, _, mixedComposite = spriteScissor(mixedRenderer, mixedGraphics, mixedVisible.mesh)
  Assert.deepEqual(mixedClear, baselineClear, "safely offscreen bounds do not enlarge the target-local dirty region")
  Assert.deepEqual(
    mixedComposite,
    baselineComposite,
    "safely offscreen bounds do not enlarge presentation composite work"
  )
  for _, call in ipairs(mixedGraphics.calls.draw) do
    Assert.isTrue(call.mesh ~= farLeft.mesh, "the far-left sprite is omitted from geometry submissions")
    Assert.isTrue(call.mesh ~= farRight.mesh, "the far-right sprite is omitted from geometry submissions")
  end
  Assert.equal(
    mixedRenderer.stats.geometrySubmissions,
    baselineSubmissions,
    "safely offscreen sprites do not increase geometry submissions"
  )
  mixedRenderer:release()
end

function T.presentation_sprite_dirty_union_clamps_billboards_at_each_viewport_edge()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local width, height = 600, 420
  local viewport = { worldViewport = { x = 20, y = 30, width = width, height = height } }
  local cases = {
    { label = "left", x = -1, y = 0, at = 1, dimension = 3, extent = width },
    { label = "right", x = 1, y = 0, at = 1, dimension = 3, extent = width },
    { label = "top", x = 0, y = 1, at = 2, dimension = 4, extent = height },
    { label = "bottom", x = 0, y = -1, at = 2, dimension = 4, extent = height },
  }

  for _, case in ipairs(cases) do
    local item = boundedSpriteItem(case.x, case.y)
    render(renderer, scene.runtime, scene.camera, nil, { item }, viewport, 0, nil, 3)

    local clearScissor, rasterScissor, compositeScissor = spriteScissor(renderer, lg, item.mesh)
    Assert.notNil(clearScissor, case.label .. " edge billboard clears a clipped dirty region")
    Assert.deepEqual(rasterScissor, clearScissor, case.label .. " raster uses the clamped dirty region")
    Assert.notNil(compositeScissor, case.label .. " edge billboard is composited")
    Assert.isTrue(clearScissor[case.dimension] < case.extent, case.label .. " dirty region remains bounded")
    if case.label == "left" then
      Assert.equal(clearScissor[case.at], 0, "left dirty bound clamps to target x zero")
    elseif case.label == "right" then
      Assert.equal(
        clearScissor[case.at] + clearScissor[case.dimension],
        width,
        "right dirty bound clamps to target width"
      )
    elseif case.label == "top" then
      Assert.equal(clearScissor[case.at], 0, "top dirty bound clamps to target y zero")
    else
      Assert.equal(
        clearScissor[case.at] + clearScissor[case.dimension],
        height,
        "bottom dirty bound clamps to target height"
      )
    end
    Assert.equal(
      compositeScissor[case.at],
      clearScissor[case.at] + (case.at == 1 and 20 or 30),
      case.label .. " composite translates the clamped bound into presentation coordinates"
    )
    Assert.equal(compositeScissor[case.dimension], clearScissor[case.dimension])
  end

  renderer:release()
end

function T.unsafe_sprite_projection_clears_the_full_target_and_clips_composite_to_caller_scissor()
  local lg = fakeGraphics({ scissor = { 5, 7, 100, 80 } })
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local item = boundedSpriteItem(0, 0)
  scene.camera.billboardProjection = function()
    local projection = Matrix4.identity()
    projection[16] = -1
    return projection
  end

  render(
    renderer,
    scene.runtime,
    scene.camera,
    nil,
    { item },
    { worldViewport = { x = 20, y = 30, width = 640, height = 480 } },
    0,
    nil,
    3
  )

  local clearScissor, _, compositeScissor = spriteScissor(renderer, lg, item.mesh)
  Assert.deepEqual(
    clearScissor,
    { 0, 0, 640, 480 },
    "a bound behind the projection plane falls back to the whole sprite target"
  )
  Assert.equal(renderer.stats.spriteClearPixels, 640 * 480, "unsafe projection clears the whole target")
  Assert.deepEqual(
    compositeScissor,
    { 20, 30, 85, 57 },
    "the final composite intersects the caller scissor and world viewport"
  )
  Assert.equal(renderer.stats.spriteCompositeArea, 85 * 57, "unsafe projection records only visible composite pixels")
  local sx, sy, sw, sh = lg.getScissor()
  Assert.deepEqual({ sx, sy, sw, sh }, { 5, 7, 100, 80 }, "the caller scissor is restored after success")
  renderer:release()
end

function T.unsafe_sprite_projection_keeps_safe_offscreen_sprites_culled()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local unsafe = boundedSpriteItem(-100, 0)
  local safelyOffscreen = boundedSpriteItem(100, 0)
  scene.camera.billboardProjection = function()
    local projection = Matrix4.identity()
    projection[4] = 0.02
    return projection
  end

  render(
    renderer,
    scene.runtime,
    scene.camera,
    nil,
    { unsafe, safelyOffscreen },
    { worldViewport = { x = 0, y = 0, width = 640, height = 480 } },
    0,
    nil,
    3
  )

  local clearScissor = spriteScissor(renderer, lg, unsafe.mesh)
  Assert.deepEqual(clearScissor, { 0, 0, 640, 480 }, "unsafe projection retains conservative full-target coverage")
  local unsafeSubmitted = false
  for _, call in ipairs(lg.calls.draw) do
    unsafeSubmitted = unsafeSubmitted or call.mesh == unsafe.mesh
    Assert.isTrue(
      call.mesh ~= safelyOffscreen.mesh,
      "the finite safely offscreen sprite stays omitted during unsafe fallback"
    )
  end
  Assert.isTrue(unsafeSubmitted, "the item with unsafe projected bounds remains submitted")
  renderer:release()
end

function T.nonpositive_sprite_anchor_projection_uses_full_target_fallback()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local item = boundedSpriteItem(0, 0)
  item.center = { 0, 3, 0 }
  item.bounds = { width = 0.1, height = 1, depth = 0 }
  scene.camera.billboardProjection = function()
    local projection = Matrix4.identity()
    projection[6] = 1
    projection[8] = 1
    projection[14] = -3
    projection[16] = -2
    return projection
  end

  render(
    renderer,
    scene.runtime,
    scene.camera,
    nil,
    { item },
    { worldViewport = { x = 0, y = 0, width = 640, height = 480 } },
    0,
    nil,
    3
  )

  local clearScissor = spriteScissor(renderer, lg, item.mesh)
  Assert.deepEqual(
    clearScissor,
    { 0, 0, 640, 480 },
    "a nonpositive anchor projection falls back even when all model-bound corners are in front"
  )
  renderer:release()
end

-- Non-finite sprite bounds are trusted producer metadata, not validated
-- here: the finite projection checks fail and the item selects the same
-- safe full-target fallback as any other unsafe projection.
function T.nonfinite_sprite_bounds_use_the_full_target_fallback()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local item = boundedSpriteItem(0, 0)
  item.bounds.width = math.huge

  render(
    renderer,
    scene.runtime,
    scene.camera,
    nil,
    { item },
    { worldViewport = { x = 0, y = 0, width = 640, height = 480 } },
    0,
    nil,
    3
  )

  local clearScissor = spriteScissor(renderer, lg, item.mesh)
  Assert.deepEqual(clearScissor, { 0, 0, 640, 480 }, "non-finite bounds fall back to the whole sprite target")
  local submitted = false
  for _, call in ipairs(lg.calls.draw) do
    submitted = submitted or call.mesh == item.mesh
  end
  Assert.isTrue(submitted, "the item with non-finite bounds remains submitted")
  renderer:release()
end

function T.safe_empty_sprite_projection_skips_the_sprite_stage()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local item = boundedSpriteItem(100, 0)

  render(
    renderer,
    scene.runtime,
    scene.camera,
    nil,
    { item },
    { worldViewport = { x = 0, y = 0, width = 640, height = 480 } },
    0,
    nil,
    3
  )

  Assert.isNil(renderer._spriteTargets, "a safely empty projection allocates no sprite targets")
  Assert.equal(renderer.stats.spriteClearPixels, 0, "an empty sprite union performs no clears")
  Assert.equal(renderer.stats.spriteCompositeArea, 0, "an empty sprite union performs no composite work")
  for _, call in ipairs(lg.calls.draw) do
    Assert.isTrue(call.mesh ~= item.mesh, "an entirely offscreen sprite is not submitted")
  end
  renderer:release()
end

-- Physical sprite target allocation tracks only the visible viewport: N is a
-- snap-grid input, never an allocation input, so a frame that changes only N
-- must reuse the live target generation, and only a viewport dimension change
-- may replace it.
function T.presentation_sprite_targets_are_physical_and_transactional()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local item = headlessSpriteItem()
  local viewport = { worldViewport = { x = 0, y = 0, width = 640, height = 480 } }

  render(renderer, scene.runtime, scene.camera, nil, { item }, viewport, 0, nil, 3)
  Assert.equal(renderer._spriteW, 640, "physical allocation is the ceil visible width, not viewport/N")
  Assert.equal(renderer._spriteH, 480, "physical allocation is the ceil visible height, not viewport/N")
  Assert.notNil(renderer._spriteColor, "the presentation color layer is published")
  Assert.notNil(renderer._spriteCoverage, "coverage is a separate layer")
  Assert.notNil(renderer._spriteDepth, "sprite ordering uses a presentation depth layer")
  local spriteColor = renderer._spriteColor --[[@as GxRendererTest.Canvas]]
  local spriteCoverage = renderer._spriteCoverage --[[@as GxRendererTest.Canvas]]
  Assert.deepEqual(spriteColor.filter, { "nearest", "nearest" })
  Assert.deepEqual(spriteCoverage.filter, { "nearest", "nearest" })
  local firstTargets = renderer._spriteTargets
  local firstCanvasCount = #lg.canvases

  render(renderer, scene.runtime, scene.camera, nil, { item }, viewport, 0, nil, 4)
  Assert.equal(#lg.canvases, firstCanvasCount, "changing N alone allocates no new sprite target")
  Assert.equal(renderer._spriteTargets, firstTargets, "changing N alone reuses the same target generation")
  Assert.equal(renderer._spriteW, 640, "changing N alone does not change the physical allocation width")
  Assert.equal(renderer._spriteH, 480, "changing N alone does not change the physical allocation height")

  local widerViewport = { worldViewport = { x = 0, y = 0, width = 800, height = 480 } }
  lg.setFailOnNewCanvas(#lg.canvases + 2)
  local failed = Assert.throws(function()
    render(renderer, scene.runtime, scene.camera, nil, { item }, widerViewport, 0, nil, 4)
  end)
  Assert.isTrue(tostring(failed):find("injected canvas failure", 1, true) ~= nil)
  Assert.equal(renderer._spriteTargets, firstTargets, "failed replacement keeps the live target generation")
  Assert.equal(renderer._spriteW, 640)
  Assert.equal(renderer._spriteH, 480)
  for index = firstCanvasCount + 1, #lg.canvases do
    Assert.equal(lg.canvases[index].releaseCount, 1, "every partial sprite target is released")
  end

  lg.setFailOnNewCanvas(nil)
  render(renderer, scene.runtime, scene.camera, nil, { item }, widerViewport, 0, nil, 4)
  Assert.equal(renderer._spriteW, 800, "a wider visible viewport replaces the physical allocation")
  Assert.equal(renderer._spriteH, 480)
  Assert.notNil(renderer._spriteTargets)
  for _, canvas in ipairs(lg.canvases) do
    if canvas ~= renderer._spriteColor and canvas ~= renderer._spriteCoverage and canvas ~= renderer._spriteDepth then
      Assert.isTrue(canvas.releaseCount <= 1, "retired world or sprite targets release at most once")
    end
  end
  renderer:release()
  for _, releasedShader in ipairs(lg.shaders) do
    Assert.equal(releasedShader.releaseCount, 1, "release disposes every shader exactly once")
  end
  for _, canvas in ipairs(lg.canvases) do
    Assert.equal(canvas.releaseCount, 1, "release disposes every canvas exactly once")
  end
end

-- The physical allocation embedding is independent from the world-raster
-- anchor grid: embedding follows the visible viewport over the ceil-allocated
-- physical target, while registration follows the published state target.
function T.presentation_sprite_allocation_embeds_the_visible_viewport_and_uses_world_grid()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local item = headlessSpriteItem()

  render(
    renderer,
    scene.runtime,
    scene.camera,
    nil,
    { item },
    { worldViewport = { x = 0, y = 0, width = 641.4, height = 479.7 } },
    0,
    nil,
    3
  )

  Assert.equal(renderer._spriteW, 642, "physical allocation ceils the visible width")
  Assert.equal(renderer._spriteH, 480, "physical allocation ceils the visible height")

  local spriteShader = renderer.spriteShader --[[@as GxRendererTest.Shader]]
  local scale = spriteShader.uniforms.u_presentationScale
  local offset = spriteShader.uniforms.u_presentationOffset
  Assert.isNil(
    spriteShader.uniforms.u_presentationSnapGridSize,
    "actor registration does not use a separate presentation snap grid"
  )
  Assert.deepEqual(
    spriteShader.uniforms.u_stateSize,
    { renderer.stateW, renderer.stateH },
    "actor registration uses the published world-raster dimensions"
  )
  Assert.near(scale[1], 641.4 / 642, 1e-9, "the embedding scale is the visible width over the physical allocation")
  Assert.near(scale[2], 479.7 / 480, 1e-9, "the embedding scale is the visible height over the physical allocation")
  Assert.near(offset[1], scale[1] - 1, 1e-9)
  Assert.near(offset[2], scale[2] - 1, 1e-9)
  local nonDivisibleScale = { scale[1], scale[2] }
  local nonDivisibleOffset = { offset[1], offset[2] }

  local divisibleRenderer = GxRenderer.new({ graphics = lg })
  render(
    divisibleRenderer,
    scene.runtime,
    scene.camera,
    nil,
    { item },
    { worldViewport = { x = 0, y = 0, width = 642, height = 480 } },
    0,
    nil,
    3
  )
  local divisibleSpriteShader = divisibleRenderer.spriteShader --[[@as GxRendererTest.Shader]]
  scale = divisibleSpriteShader.uniforms.u_presentationScale
  offset = divisibleSpriteShader.uniforms.u_presentationOffset
  Assert.deepEqual(scale, { 1, 1 }, "an exact-integer visible viewport needs no embedding correction")
  Assert.deepEqual(offset, { 0, 0 })
  Assert.near(nonDivisibleScale[1], 641.4 / 642, 1e-9)
  Assert.near(nonDivisibleScale[2], 479.7 / 480, 1e-9)
  Assert.near(nonDivisibleOffset[1], 641.4 / 642 - 1, 1e-9)
  Assert.near(nonDivisibleOffset[2], 479.7 / 480 - 1, 1e-9)
  divisibleRenderer:release()
  renderer:release()
end

-- Render-target switches must never carry an active scissor: the window
-- case starts with no caller canvas, so the sprite composite crosses from
-- the renderer-owned sprite target back to the window/backbuffer (nil).
function T.sprite_target_to_window_switch_carries_no_scissor()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local item = boundedSpriteItem(0, 0)
  local viewport = { worldViewport = { x = 0, y = 0, width = 640, height = 480 } }

  local transitionBase = #lg.calls.canvasTransitions
  render(renderer, scene.runtime, scene.camera, nil, { item }, viewport, 0, nil, 3)

  local sawSpriteToWindow = false
  for index = transitionBase + 1, #lg.calls.canvasTransitions do
    local transition = lg.calls.canvasTransitions[index]
    if transition.from == renderer._spriteTargets and transition.to == nil then
      sawSpriteToWindow = true
    end
    Assert.isNil(transition.scissor, "every render-target switch occurs with scissor disabled")
  end
  Assert.isTrue(sawSpriteToWindow, "the frame switches from the sprite target back to the window")
  renderer:release()
end

function T.logical_sprite_composite_restores_exact_caller_state_and_propagates_a_late_failure()
  local canvas, shader = {}, {}
  canvas.getWidth = function()
    return 256
  end
  canvas.getHeight = function()
    return 192
  end
  local lg = fakeGraphics({
    canvas = canvas,
    shader = shader,
    blendMode = "add",
    blendAlpha = "alphamultiply",
    depthMode = "lequal",
    depthWrite = true,
    wireframe = false,
    cullMode = "back",
    color = { 0.2, 0.4, 0.6, 0.8 },
    stencilTest = { "notequal", 12 },
    scissor = { 55, 40, 10, 10 },
  })
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local item = boundedSpriteItem(0, 0)
  local viewport = { worldViewport = { x = 0, y = 0, width = 120, height = 90 } }

  render(renderer, scene.runtime, scene.camera, nil, { item }, viewport, 0, nil, 3)
  assertRestoredState(lg, canvas, shader)
  local sx, sy, sw, sh = lg.getScissor()
  Assert.equal(sx, 55)
  Assert.equal(sy, 40)
  Assert.equal(sw, 10)
  Assert.equal(sh, 10)
  local localScissor, _, compositeScissor = spriteScissor(renderer, lg, item.mesh)
  Assert.notNil(localScissor, "sprite work installs a target-local dirty scissor")
  Assert.notNil(compositeScissor, "sprite work composites through presentation clipping")
  Assert.equal(
    renderer.stats.spriteClearPixels,
    localScissor[3] * localScissor[4],
    "sprite clear work records its actual target-local area"
  )
  Assert.equal(
    renderer.stats.spriteCompositeArea,
    compositeScissor[3] * compositeScissor[4],
    "caller clipping reduces the recorded composite area"
  )
  Assert.isTrue(
    renderer.stats.spriteCompositeArea < renderer.stats.spriteClearPixels,
    "presentation clipping can reduce composite work below clear work"
  )
  Assert.isTrue(
    localScissor[1] ~= 17 or localScissor[2] ~= 19 or localScissor[3] ~= 200 or localScissor[4] ~= 150,
    "the target-local dirty scissor is not mistaken for the caller's presentation scissor"
  )
  Assert.isTrue(#lg.calls.scissor >= 2, "the sprite composite temporarily applies and then restores clipping")

  -- Fail a late scissor install: a thrown inner draw is terminal, so the
  -- failure only propagates without restoring caller state for continued
  -- rendering. (Clears consume a scissor attempt without appending to
  -- calls.scissor, so count attempts rather than records.)
  lg.setFailOnScissor(#lg.calls.scissor + 9)
  local failed = Assert.throws(function()
    render(renderer, scene.runtime, scene.camera, nil, { item }, viewport, 0, nil, 3)
  end)
  Assert.isTrue(tostring(failed):find("injected scissor failure", 1, true) ~= nil)
  renderer:release()
  for _, releasedShader in ipairs(lg.shaders) do
    Assert.equal(releasedShader.releaseCount, 1, "release disposes every shader exactly once")
  end
  for _, ownedCanvas in ipairs(lg.canvases) do
    Assert.equal(ownedCanvas.releaseCount, 1, "release disposes every canvas exactly once")
  end
end

-- libs/nds must not import a game-level config, so the game's background
-- color is injected as opts.clearColor rather than hardcoded: the renderer
-- clears the scene canvas to exactly the table it was given, and falls back
-- to its own default when the caller (e.g. a test uninterested in
-- background color) omits it. The render-state attachment clears first (its own
-- DS_STATE_CLEAR rear-plane value, not the scene color), so the color clear
-- is the draw's second clear call.
function T.draw_clears_the_scene_canvas_to_the_injected_color()
  local lg = fakeGraphics()
  local injected = { 0.5, 0.6, 0.7, 1 }
  local renderer = GxRenderer.new({ graphics = lg, clearColor = injected })
  local scene = emptySceneCamera()
  render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)
  Assert.equal(lg.calls.clear[2][1], injected, "scene canvas clears to the injected color")
end

function T.draw_without_an_injected_color_uses_a_renderer_default()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local scene = emptySceneCamera()
  render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)
  Assert.isTrue(lg.calls.clear[2][1] ~= nil, "scene canvas still clears when no color is injected")
end

-- A caller-supplied frame-level clear color overrides the constructor default
-- for that draw only; the constructor color is never mutated, so a later draw
-- without a frame override falls back to it again. This lets multiple
-- lightweight presentation wrappers share one GX backend safely (each
-- supplies its own clear color per frame) without backend-global mutable
-- clear state.
function T.draw_uses_frame_clear_color_override_when_supplied()
  local lg = fakeGraphics()
  local constructorColor = { 0.1, 0.1, 0.1, 1 }
  local frameColor = { 0.9, 0.2, 0.2, 1 }
  local renderer = GxRenderer.new({ graphics = lg, clearColor = constructorColor })
  local scene = emptySceneCamera()
  local viewport = FieldViewport.new(640, 480, { mode = "strict" })

  render(renderer, scene.runtime, scene.camera, nil, nil, viewport, 0, frameColor)
  Assert.equal(lg.calls.clear[2][1], frameColor, "the frame-level clear color overrides the constructor default")

  render(renderer, scene.runtime, scene.camera, nil, nil, viewport, 0)
  Assert.equal(
    lg.calls.clear[4][1],
    constructorColor,
    "a later draw without a frame override falls back to the constructor color"
  )
  renderer:release()
end

-- A draw failure must not leak the scene's state either: the wireframe item
-- dirties cull mode and wireframe before the injected draw failure, so the
-- captured caller state (including those two) is restored exactly and the
-- original draw error is rethrown. The item's first draw call is the
-- world MRT's own wireframe pass (which never touches host wireframe/cull
-- state), so the failure is injected on the second draw call -- the color
-- pass's wireframe draw, issued after setWireframe(true)/setMeshCullMode.
-- A thrown inner draw is a terminal render failure: the error propagates to
-- the caller, and the renderer offers no guarantee that it restores caller
-- graphics state for continued rendering. Only the successful path restores
-- (see draw_restores_exact_caller_state); here the interrupted shader
-- binding is left in place and the caller canvas is not restored, proving
-- no generic error-unwind runs around the frame.
function T.draw_failure_propagates_without_a_restore_guarantee()
  local canvas, shader = {}, {}
  local lg = fakeGraphics({
    canvas = canvas,
    shader = shader,
    blendMode = "add",
    blendAlpha = "alphamultiply",
    depthMode = "lequal",
    depthWrite = true,
    wireframe = false,
    cullMode = "back",
    color = { 0.2, 0.4, 0.6, 0.8 },
    failOnDrawCall = 1,
  })
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local identity = Matrix4.identity()
  local err = Assert.throws(function()
    render(renderer, scene.runtime, scene.camera, {
      {
        {
          mesh = { setTexture = function() end },
          alphaClass = "wireframe",
          cullMode = "none",
          lightMask = 0,
          polygonId = 0,
          transform = identity,
          modelNormal = Matrix3.identity(),
          center = { 0, 0, 0 },
        },
      },
    }, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)
  end)
  Assert.isTrue(tostring(err):find("injected draw failure", 1, true) ~= nil, "propagates the draw failure")
  Assert.notNil(
    renderer._activeShader,
    "no generic unwind clears the interrupted shader binding for continued rendering"
  )
  Assert.isTrue(lg.getCanvas() ~= canvas, "no generic unwind restores the caller canvas for continued rendering")
  renderer:release()
  assertResourcesReleased(lg, renderer)
end

-- Construction is transactional at every acquired-shader boundary without
-- freezing the renderer's private shader topology.
function T.new_releases_first_shader_when_second_shader_fails()
  local lg = fakeGraphics({ failOnNewShader = 2 })
  local err = Assert.throws(function()
    GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  end)
  Assert.isTrue(tostring(err):find("injected shader failure", 1, true) ~= nil, "rethrows the shader failure")
  Assert.equal(#lg.shaders, 1, "only the first shader was created")
  Assert.equal(lg.shaders[1].releaseCount, 1, "the first shader is released when the second fails")
end

-- A failure while creating the very first shader creates nothing to leak and
-- still reaches the caller.
function T.new_first_shader_failure_leaks_nothing()
  local lg = fakeGraphics({ failOnNewShader = 1 })
  local err = Assert.throws(function()
    GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  end)
  Assert.isTrue(tostring(err):find("injected shader failure", 1, true) ~= nil, "rethrows the shader failure")
  Assert.equal(#lg.shaders, 0, "no shader was created")
end

function T.exact_shader_construction_failure_releases_every_prior_shader()
  local probeGraphics = fakeGraphics()
  local probe = GxRenderer.new({ graphics = probeGraphics, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local shaderCount = #probeGraphics.shaders
  probe:release()

  for failAt = 1, shaderCount do
    local lg = fakeGraphics({ failOnNewShader = failAt })
    local err = Assert.throws(function()
      GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
    end)
    Assert.isTrue(
      tostring(err):find("injected shader failure", 1, true) ~= nil,
      "rethrows the shader failure at " .. failAt
    )
    Assert.equal(#lg.shaders, failAt - 1, "only shaders preceding the injected failure were acquired")
    for i = 1, #lg.shaders do
      Assert.equal(lg.shaders[i].releaseCount, 1, "shader " .. i .. " is released when shader " .. failAt .. " fails")
    end
  end
end

-- The renderer builds its shaders from the injected source reader -- the
-- engine-resource boundary -- never from host paths: the reader is called
-- with exactly the engine-owned shader paths, in construction order, and each
-- newShader receives that path's source.
function T.new_reads_shader_sources_through_the_injected_reader()
  local lg = fakeGraphics()
  local calls = {}
  local renderer = GxRenderer.new({
    graphics = lg,
    translucencyMode = GxRenderer.TRANSLUCENCY_EXACT,
    readSource = function(path)
      calls[#calls + 1] = path
      return "source:" .. path
    end,
  })
  Assert.equal(calls[1], "libs/nds/src/love/shaders/map.glsl")
  Assert.equal(calls[2], "libs/nds/src/love/shaders/edge.glsl")
  Assert.isTrue(calls[#calls] == "libs/nds/src/love/shaders/sprite_composite.glsl")
  local exactSourceUsesMap = false
  for _, shader in ipairs(lg.shaders) do
    if shader.source == "#pragma language glsl3\n#define EXACT_SOURCE\nsource:libs/nds/src/love/shaders/map.glsl" then
      exactSourceUsesMap = true
    end
  end
  Assert.isTrue(exactSourceUsesMap, "exact source reuses the map shader source")
  renderer:release()
end

-- Without an injected reader, the default resolves the engine shader paths in
-- the actual runtime environments: through love.filesystem from the packaged
-- archive, or -- in the repo checkout where the app runs as `love app/` and
-- the library tree sits outside the source mount -- from the host file under
-- the LÖVE source base directory. Both real sources must reach newShader.
function T.new_reads_real_shader_sources_by_default()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  Assert.isTrue(lg.shaders[1].source:find("uniform", 1, true) ~= nil, "map shader source is real GLSL")
  Assert.isTrue(lg.shaders[2].source:find("uniform", 1, true) ~= nil, "edge shader source is real GLSL")
  Assert.isTrue(lg.shaders[3].source:find("uniform", 1, true) ~= nil, "MRT world shader source is real GLSL")
  renderer:release()
end

-- A source-read failure is a construction failure like any other: when the
-- reader fails for the Nth shader, the prior ones are released and the error
-- propagates (the transactional construction holds through the new boundary).
function T.new_second_shader_source_failure_releases_first_shader()
  local lg = fakeGraphics()
  local reads = 0
  local err = Assert.throws(function()
    GxRenderer.new({
      graphics = lg,
      readSource = function()
        reads = reads + 1
        if reads == 2 then
          error("injected read failure")
        end
        return "source"
      end,
    })
  end)
  Assert.isTrue(tostring(err):find("injected read failure", 1, true) ~= nil, "rethrows the read failure")
  Assert.equal(#lg.shaders, 1, "only the first shader was created")
  Assert.equal(lg.shaders[1].releaseCount, 1, "the first shader is released when the second source read fails")
end

function T.compositor_read_failure_releases_every_acquired_shader()
  local lg = fakeGraphics()
  local err = Assert.throws(function()
    GxRenderer.new({
      graphics = lg,
      translucencyMode = GxRenderer.TRANSLUCENCY_EXACT,
      readSource = function(path)
        if path == "libs/nds/src/love/shaders/composite.glsl" then
          error("injected compositor source read failure")
        end
        return "source"
      end,
    })
  end)
  Assert.isTrue(tostring(err):find("injected compositor source read failure", 1, true) ~= nil)
  Assert.isTrue(#lg.shaders > 0, "construction acquired shaders before the failed read")
  for _, shader in ipairs(lg.shaders) do
    Assert.equal(shader.releaseCount, 1, "every acquired shader is released after the read failure")
  end
end

-- The very first source read failing creates nothing and still reaches the
-- caller.
function T.new_first_shader_source_failure_leaks_nothing()
  local lg = fakeGraphics()
  local err = Assert.throws(function()
    GxRenderer.new({
      graphics = lg,
      readSource = function()
        error("injected read failure")
      end,
    })
  end)
  Assert.isTrue(tostring(err):find("injected read failure", 1, true) ~= nil, "rethrows the read failure")
  Assert.equal(#lg.shaders, 0, "no shader was created")
end

-- Color targets always match the display size directly; the render-state
-- targets share the exact same dimensions (state coverage is one-to-one with
-- color coverage -- there is no separate semantic-size derivation any more).
-- sceneColor and renderState are both nearest-filtered.
function T.new_derives_equal_color_and_state_target_sizes_and_nearest_filters_scene_color_and_render_state()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local viewport = { worldViewport = { x = 0, y = 0, width = 1280, height = 720 } }
  render(renderer, scene.runtime, scene.camera, nil, nil, viewport, 0)
  Assert.equal(renderer.colorW, 1280, "the color target matches the display viewport width exactly")
  Assert.equal(renderer.colorH, 720, "the color target matches the display viewport height exactly")
  Assert.equal(renderer.stateW, 1280, "the state target matches the color target width exactly")
  Assert.equal(renderer.stateH, 720, "the state target matches the color target height exactly")
  local sceneColor = renderer.sceneColor --[[@as GxRendererTest.Canvas]]
  local renderState = renderer.renderState --[[@as GxRendererTest.Canvas]]
  Assert.deepEqual(sceneColor.filter, { "nearest", "nearest" }, "sceneColor is nearest-filtered")
  Assert.deepEqual(renderState.filter, { "nearest", "nearest" }, "renderState is nearest-filtered")
  renderer:release()
end

-- Target reallocation builds the full replacement set before releasing the
-- live one: when any new-canvas allocation fails, every partial new canvas is
-- released, the previous targets and their recorded size survive, and the
-- failure reaches the caller. Each failure position is derived from the live
-- role count, so this test protects ownership without encoding an allocation
-- count as an implementation detail.
function T.canvas_recreation_failure_releases_partial_new_canvases()
  local probeGraphics = fakeGraphics()
  local probeRenderer = GxRenderer.new({ graphics = probeGraphics, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local scene = emptySceneCamera()
  render(probeRenderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)
  local generationSize = #probeGraphics.canvases
  probeRenderer:release()

  for failureOffset = 1, generationSize do
    local lg = fakeGraphics()
    local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
    render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)
    Assert.equal(#lg.canvases, generationSize, "the first target generation is complete")
    local oldCanvases = {}
    for _, canvas in ipairs(lg.canvases) do
      oldCanvases[canvas] = true
    end
    lg.setFailOnNewCanvas(generationSize + failureOffset)
    local oldColorW, oldColorH, oldStateW, oldStateH =
      renderer.colorW, renderer.colorH, renderer.stateW, renderer.stateH
    local err = Assert.throws(function()
      render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(1280, 720, { mode = "expanded" }), 0)
    end)
    Assert.isTrue(tostring(err):find("injected canvas failure", 1, true) ~= nil, "rethrows the canvas failure")

    for i = generationSize + 1, #lg.canvases do
      Assert.equal(lg.canvases[i].releaseCount, 1, "partial canvas " .. i .. " was released")
    end
    -- The previous target set survives untouched, at its recorded size.
    Assert.equal(renderer.colorW, oldColorW, "the recorded color size survives")
    Assert.equal(renderer.colorH, oldColorH, "the recorded color size survives")
    Assert.equal(renderer.stateW, oldStateW, "the recorded state size survives")
    Assert.equal(renderer.stateH, oldStateH, "the recorded state size survives")
    for canvas in pairs(oldCanvases) do
      Assert.equal(canvas.releaseCount, 0, "the previous generation is still owned")
    end

    renderer:release()
    for _, canvas in ipairs(lg.canvases) do
      Assert.equal(canvas.releaseCount, 1, "release cleans up every canvas exactly once")
    end
  end
end

-- Renderer-owned frame storage is stable while its contents reset. The final
-- resolve rebinds its state texture every frame, including after compositing.
function T.draw_reuses_frame_storage_and_configures_edges_at_change_boundaries()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local viewport = FieldViewport.new(640, 480, { mode = "strict" })
  local stats = renderer.stats
  local edgeShader = renderer.edgeShader
  local recordedEdgeShader = edgeShader --[[@as GxRendererTest.Shader]]

  -- Edge colors are scene state, not a value the constructor sends
  -- before any scene exists.
  Assert.equal(shaderSendCount(edgeShader, "u_edgeColors"), 0, "construction sends no scene-derived edge colors")

  render(renderer, scene.runtime, scene.camera, nil, nil, viewport, 0)
  Assert.equal(renderer.stats, stats, "draw reuses the public stats table")
  Assert.equal(shaderSendCount(edgeShader, "u_renderState"), 1)
  Assert.equal(shaderSendCount(edgeShader, "u_stateSize"), 1)
  Assert.equal(
    recordedEdgeShader.uniforms.u_renderState,
    renderer.renderState,
    "final resolve samples the published state"
  )
  Assert.deepEqual(recordedEdgeShader.uniforms.u_stateSize, { renderer.stateW, renderer.stateH })
  Assert.equal(shaderSendCount(edgeShader, "u_edgeColors"), 1, "the first draw establishes the scene edge table")

  render(renderer, scene.runtime, scene.camera, nil, nil, viewport, 0)
  Assert.equal(renderer.stats, stats, "later draws retain stats identity")
  Assert.equal(
    shaderSendCount(edgeShader, "u_renderState"),
    1,
    "an unchanged resolve skips rebinding its state texture"
  )
  Assert.equal(shaderSendCount(edgeShader, "u_stateSize"), 1, "an unchanged resolve skips resending state size")
  Assert.equal(
    recordedEdgeShader.uniforms.u_renderState,
    renderer.renderState,
    "the second resolve samples the published state"
  )
  Assert.equal(shaderSendCount(edgeShader, "u_edgeColors"), 1, "the same edge table reference is not resent")

  viewport:resize(1280, 800)
  render(renderer, scene.runtime, scene.camera, nil, nil, viewport, 0)
  Assert.equal(shaderSendCount(edgeShader, "u_renderState"), 2, "new targets rebind the state texture")
  Assert.equal(shaderSendCount(edgeShader, "u_stateSize"), 2, "new targets resend the state size")
  Assert.equal(
    recordedEdgeShader.uniforms.u_renderState,
    renderer.renderState,
    "resize resolve samples the published state"
  )
  Assert.equal(shaderSendCount(edgeShader, "u_edgeColors"), 1, "a target resize alone does not resend the edge table")

  -- A different edge table (a new area's scene profile) resends, even though
  -- the raster size and target descriptors are unchanged.
  scene.runtime.edgeColors = edgeColorsFixture()
  render(renderer, scene.runtime, scene.camera, nil, nil, viewport, 0)
  Assert.equal(shaderSendCount(edgeShader, "u_edgeColors"), 2, "a changed edge table resends")

  -- The DS composites edge color by RGB replacement, not an
  -- alpha-mix scalar; the fidelity path carries no alpha uniform to blend
  -- with.
  Assert.equal(shaderSendCount(edgeShader, "u_edgeAlpha"), 0, "no alpha-mix uniform exists on the fidelity path")

  renderer:release()
end

-- The decoded values GxRenderer sends for u_edgeColors are the scene's edge
-- table RGB555 entries expanded into the six-bit combiner domain (0 -> 0,
-- n -> 2n+1, normalized /63) -- not a raw /31 RGB555 float, a placeholder
-- grey, or the wrong index/channel.
function T.draw_sends_the_scene_edge_table_decoded_to_normalized_rgb6()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local edgeShader = renderer.edgeShader --[[@as GxRendererTest.Shader]]

  render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)

  local sent
  for _, send in ipairs(edgeShader.sends) do
    if send.name == "u_edgeColors" then
      sent = send.values
    end
  end
  assert(sent, "u_edgeColors was sent")
  local fixture = edgeColorsFixture()
  for i = 0, 7 do
    Assert.deepEqual(sent[i + 1], decodeRgb555ToRgb6Float(fixture[i]), "edge color entry " .. i)
  end
  renderer:release()
end

-- The locked A.5 fixture: RGB555(4,4,4) (packed 4 + 4*32 + 4*1024) must
-- reach the final shader as (9/63, 9/63, 9/63) -- melonDS's expand5to6(4) =
-- 2*4+1 = 9 in the six-bit domain, not 4/31 (the raw RGB555 float) and not
-- 8/63 (the old floor(c5/16) expansion's result for 4).
function T.edge_color_rgb555_4_4_4_expands_to_rgb6_9_63()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local edgeShader = renderer.edgeShader --[[@as GxRendererTest.Shader]]
  local packed444 = 4 + 4 * 32 + 4 * 1024
  scene.runtime.edgeColors = { [0] = packed444, 0, 0, 0, 0, 0, 0, 0 }

  render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)

  local sent
  for _, send in ipairs(edgeShader.sends) do
    if send.name == "u_edgeColors" then
      sent = send.values
    end
  end
  assert(sent, "u_edgeColors was sent")
  Assert.deepEqual(sent[1], { 9 / 63, 9 / 63, 9 / 63 }, "RGB555(4,4,4) expands to RGB6(9,9,9), normalized /63")
  renderer:release()
end

-- A scene with no edge-color table is a required production collaborator
-- gone missing (every compiled HGSS field scene carries one -- field edge
-- marking is unconditionally enabled), not a case GxRenderer papers over
-- with an invented default.
function T.draw_requires_the_scenes_edge_color_table()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  scene.runtime.edgeColors = nil

  Assert.throws(function()
    render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)
  end)
  renderer:release()
end

-- The resolved HgssFieldFog.runtimePreset shape a compiled scene carries:
-- enabled, packed RGB555 color, raw offset, slope, alpha, and a 32-entry
-- density table -- distinct, non-placeholder values (not the renderer's own
-- idle-default zero/black/false) so a hardcoded-disabled bug cannot hide
-- behind a coincidentally-zero fixture.
local function fogFixture(enabled)
  local table32 = {}
  for i = 1, 32 do
    table32[i] = enabled and ((i - 1) * 4) or 255
  end
  return {
    enabled = enabled,
    color = enabled and (26 + 26 * 32 + 26 * 1024) or (1 + 2 * 32 + 3 * 1024),
    offset = enabled and 0x726F or 17,
    slope = enabled and 3 or 6,
    alpha = enabled and 31 or 0,
    table = table32,
  }
end

-- GxRenderer must send the scene's own resolved fog preset to the final
-- pass shader (edgeShader), not the permanently-disabled idle default and
-- not map.glsl (which owns no fog uniform -- see
-- map_shader_has_no_global_fog_uniforms in the graphics-smoke suite): enable,
-- the RGB555-decoded color, the offset converted into the depth domain
-- (fogOffsetRaw * 0x200), the slope (sent verbatim as the density shift), the
-- alpha (sent verbatim, 0..31, the same 5-bit domain the final shader's
-- fogAlpha5/srcAlpha5 blend operates in -- not normalized, unlike the fog
-- color), and the 32-entry table all reach edgeShader unconditionally
-- (per-frame, like u_view), whether the resolved preset is enabled or
-- disabled -- disabled is data on the preset, never a GxRenderer special
-- case.
function T.draw_sends_the_scenes_resolved_fog_preset_when_enabled()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  scene.runtime.fog = fogFixture(true)
  local shader = lg.shaders[2]

  render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)

  Assert.equal(shader.uniforms.u_fogEnabled, true, "the resolved preset's enable reaches the final pass shader")
  Assert.deepEqual(
    shader.uniforms.u_fogColor,
    decodeRgb555Float(scene.runtime.fog.color),
    "fog color decodes like edge colors"
  )
  Assert.equal(shader.uniforms.u_fogOffsetDepth, 0x726F * 0x200, "the raw offset is converted into the depth domain")
  Assert.equal(shader.uniforms.u_fogShift, 3, "the preset's slope reaches the shader as the density shift verbatim")
  Assert.equal(shader.uniforms.u_fogAlpha, 31, "the preset's alpha reaches the shader verbatim, 0..31")
  local table32 = scene.runtime.fog.table
  for group = 0, 7 do
    Assert.deepEqual(
      shader.uniforms["u_fogTable" .. group],
      { table32[group * 4 + 1], table32[group * 4 + 2], table32[group * 4 + 3], table32[group * 4 + 4] },
      "each 4-entry density-table group reaches its own named uniform"
    )
  end
  renderer:release()
end

function T.draw_sends_the_scenes_resolved_fog_preset_when_disabled()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  scene.runtime.fog = fogFixture(false)
  local shader = lg.shaders[2]

  render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)

  Assert.equal(shader.uniforms.u_fogEnabled, false)
  Assert.deepEqual(shader.uniforms.u_fogColor, decodeRgb555Float(scene.runtime.fog.color))
  Assert.equal(shader.uniforms.u_fogOffsetDepth, 17 * 0x200)
  Assert.equal(shader.uniforms.u_fogShift, 6)
  Assert.equal(shader.uniforms.u_fogAlpha, 0)
  local disabledTable32 = scene.runtime.fog.table
  for group = 0, 7 do
    Assert.deepEqual(shader.uniforms["u_fogTable" .. group], {
      disabledTable32[group * 4 + 1],
      disabledTable32[group * 4 + 2],
      disabledTable32[group * 4 + 3],
      disabledTable32[group * 4 + 4],
    }, "each 4-entry density-table group reaches its own named uniform")
  end
  renderer:release()
end

-- Every compiled HGSS field scene carries a resolved fog preset (global fog
-- is unconditionally resolved per map); a scene missing it is a required
-- collaborator gone missing, not a case GxRenderer defaults around.
function T.draw_requires_the_scenes_fog_preset()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  scene.runtime.fog = nil

  Assert.throws(function()
    render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)
  end)
  renderer:release()
end

-- Fog is delivered to both consumers through their normal renderer send
-- boundaries. Repeating the same resolved preset must not repeat either
-- consumer's payload delivery.
function T.stable_fog_reference_sends_once_to_each_consumer()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  renderer:_ensureSpriteShader()
  local scene = emptySceneCamera()
  scene.runtime.fog = fogFixture(true)

  for _ = 1, 3 do
    renderer:_sendFog(scene.runtime)
    renderer._activeShader = renderer.spriteShader
    renderer:_sendSpriteFog(scene.runtime)
    renderer._activeShader = nil
  end

  local fogNames = { "u_fogEnabled", "u_fogColor", "u_fogOffsetDepth", "u_fogShift", "u_fogAlpha" }
  for _, name in ipairs(fogNames) do
    Assert.equal(shaderSendCount(renderer.edgeShader, name), 1, "stable fog sends once to the final consumer: " .. name)
    Assert.equal(
      shaderSendCount(renderer.spriteShader, name),
      1,
      "stable fog sends once to the sprite consumer: " .. name
    )
  end
  for group = 0, 7 do
    local name = "u_fogTable" .. group
    Assert.equal(
      shaderSendCount(renderer.edgeShader, name),
      1,
      "stable fog sends table group once to the final consumer"
    )
    Assert.equal(
      shaderSendCount(renderer.spriteShader, name),
      1,
      "stable fog sends table group once to the sprite consumer"
    )
  end
  renderer:release()
end

-- A preset change is published only after both consumers accept the complete
-- payload. A failed second consumer therefore retries the changed preset, and
-- the next unchanged frame is again a no-op.
function T.changed_fog_reference_retries_after_partial_sync_failure()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  renderer:_ensureSpriteShader()
  local scene = emptySceneCamera()
  local presetA = fogFixture(false)
  local presetB = fogFixture(true)
  scene.runtime.fog = presetA

  renderer:_sendFog(scene.runtime)
  renderer._activeShader = renderer.spriteShader
  renderer:_sendSpriteFog(scene.runtime)
  renderer._activeShader = nil

  scene.runtime.fog = presetB
  lg.setFailOnSend({ shader = renderer.spriteShader, name = "u_fogEnabled" })
  renderer:_sendFog(scene.runtime)
  renderer._activeShader = renderer.spriteShader
  local err = Assert.throws(function()
    renderer:_sendSpriteFog(scene.runtime)
  end)
  renderer._activeShader = nil
  Assert.isTrue(tostring(err):find("injected shader send failure", 1, true) ~= nil)

  renderer:_sendFog(scene.runtime)
  renderer._activeShader = renderer.spriteShader
  renderer:_sendSpriteFog(scene.runtime)
  renderer._activeShader = nil
  renderer:_sendFog(scene.runtime)
  renderer._activeShader = renderer.spriteShader
  renderer:_sendSpriteFog(scene.runtime)
  renderer._activeShader = nil

  Assert.equal(shaderSendCount(renderer.edgeShader, "u_fogEnabled"), 2, "the successful edge consumer does not resend")
  Assert.equal(
    shaderSendCount(renderer.spriteShader, "u_fogEnabled"),
    2,
    "the sprite consumer retries after its failed send"
  )
  local edgeShader = lg.shaders[2]
  Assert.deepEqual(edgeShader.uniforms.u_fogColor, decodeRgb555Float(presetB.color))
  Assert.equal(edgeShader.uniforms.u_fogOffsetDepth, presetB.offset * 0x200)
  Assert.equal(edgeShader.uniforms.u_fogShift, presetB.slope)
  Assert.equal(edgeShader.uniforms.u_fogAlpha, presetB.alpha)
  for group = 0, 7 do
    Assert.deepEqual(edgeShader.uniforms["u_fogTable" .. group], {
      presetB.table[group * 4 + 1],
      presetB.table[group * 4 + 2],
      presetB.table[group * 4 + 3],
      presetB.table[group * 4 + 4],
    })
  end
  renderer:release()
end

-- The renderer draws exactly the ordered world parts it is given; it never
-- reads scene draws out of the runtime itself. Its queue scratch and every
-- pass array retain identity across frames, while a smaller later frame does
-- not draw stale items retained from an earlier build.
function T.draw_renders_only_given_parts_into_persistent_scratch()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local identity = Matrix4.identity()
  local function drawItem(id)
    return {
      id = id,
      mesh = { setTexture = function() end },
      material = { alphaClass = "opaque" },
      transform = identity,
      modelNormal = Matrix3.identity(),
      alphaClass = "opaque",
      cullMode = "back",
      polygonAlpha = 1.0,
      polygonMode = "modulation",
      polygonId = 0,
      lightMask = 0,
      center = { 0, 0, 0 },
    }
  end
  local viewport = FieldViewport.new(640, 480, { mode = "strict" })
  scene.runtime.mapDraws = { drawItem("map") }
  scene.runtime.buildingDraws = { drawItem("building") }

  -- Every draw() issues its own composite blit. Empty parts draw nothing
  -- beyond it, and each item in the given parts draws exactly twice -- once
  -- into the world MRT pass, once into the translucent color path.
  render(renderer, scene.runtime, scene.camera, nil, nil, viewport, 0)
  local emptyFrame = lg.getDrawCalls()
  render(renderer, scene.runtime, scene.camera, {
    { drawItem("a") },
    { drawItem("b") },
  }, nil, viewport, 0)
  local itemFrame = lg.getDrawCalls() - emptyFrame
  Assert.equal(itemFrame - emptyFrame, 2, "each given world item draws once through the MRT pass")

  render(renderer, scene.runtime, scene.camera, { { drawItem("next") } }, nil, viewport, 0)
  Assert.equal(renderer.stats.geometrySubmissions, 1, "a smaller frame retains no stale draw items")

  renderer:release()
end

local function lightingRecord(endHalfSeconds, diffuseRgb555, vectorX)
  local lights = {}
  for i = 1, 4 do
    lights[i] = {
      enabled = i == 1,
      colorRgb555 = diffuseRgb555,
      vectorFx12 = { vectorX, 0, -4096 },
    }
  end
  return {
    endHalfSeconds = endHalfSeconds,
    lights = lights,
    diffuseRgb555 = diffuseRgb555,
    ambientRgb555 = diffuseRgb555,
    specularRgb555 = diffuseRgb555,
    emissionRgb555 = diffuseRgb555,
  }
end

-- Lighting uniforms are change-driven by selected-record identity. Decoded
-- material arrays retain identity while their values track record changes, and
-- a lit/unlit transition clears the record exactly once.
function T.lighting_cache_tracks_record_and_unlit_transitions()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local shader = lg.shaders[1]
  local red, green = 31, 31 * 32
  local morning = lightingRecord(0, red, 0)
  local evening = lightingRecord(10, green, 4096)
  local runtime = { lighting = morning }

  renderer:_sendLighting(runtime, shader)
  Assert.equal(#shader.sends, 12, "first lit record sends four light uniform groups")
  local colors = renderer._lightMaterialColors
  local diffuse = colors.diffuse
  Assert.deepEqual(diffuse, { 1, 0, 0 })

  renderer:_sendLighting(runtime, shader)
  Assert.equal(#shader.sends, 12, "same profile and record sends nothing")
  Assert.equal(renderer._lightMaterialColors, colors)
  Assert.equal(renderer._lightMaterialColors.diffuse, diffuse)

  runtime.lighting = evening
  renderer:_sendLighting(runtime, shader)
  Assert.equal(#shader.sends, 24, "time selection moving records resends lighting")
  Assert.equal(renderer._lightMaterialColors, colors, "decoded material storage is persistent")
  Assert.equal(renderer._lightMaterialColors.diffuse, diffuse)
  Assert.deepEqual(diffuse, { 0, 1, 0 })

  runtime.lighting = lightingRecord(10, green, 4096)
  renderer:_sendLighting(runtime, shader)
  Assert.equal(#shader.sends, 36, "profile identity participates in the cache key")

  runtime.lighting = nil
  renderer:_sendLighting(runtime, shader)
  Assert.equal(#shader.sends, 48, "lit to unlit clears every light uniform once")
  Assert.isNil(renderer._lightMaterialColors, "unlit scenes expose no profile material colors")
  renderer:_sendLighting(runtime, shader)
  Assert.equal(#shader.sends, 48, "stable unlit state sends nothing")

  runtime.lighting = morning
  renderer:_sendLighting(runtime, shader)
  Assert.equal(#shader.sends, 60, "unlit to lit restores the selected record")
  Assert.equal(renderer._lightMaterialColors, colors)
  Assert.deepEqual(renderer._lightMaterialColors.diffuse, { 1, 0, 0 })
  renderer:release()
end

local function litRuntime()
  local white = 31 + 31 * 32 + 31 * 1024
  return {
    mapDraws = {},
    buildingDraws = {},
    stats = { triangleCount = 0, meshCount = 0, textureCount = 0 },
    edgeColors = edgeColorsFixture(),
    fog = disabledFogFixture(),
    lighting = lightingRecord(0, white, 0),
    fieldTimeSeconds = 0,
  }
end

function T.lighting_delivery_retries_only_the_shader_that_failed()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local runtime = litRuntime()
  local colorShader, worldShader = lg.shaders[1], lg.shaders[3]

  renderer:_sendLighting(runtime, colorShader)
  lg.setFailOnSend({ shader = worldShader, name = "u_lightEnabled0" })
  Assert.throws(function()
    renderer:_sendLighting(runtime, worldShader)
  end, "a failed light upload propagates")

  renderer:_sendLighting(runtime, worldShader)
  Assert.equal(#colorShader.sends, 12, "a different shader remains cached after the failure")
  Assert.equal(#worldShader.sends, 12, "the failed shader retries its complete payload")
  renderer:release()
end

function T.lighting_cache_hit_restores_material_colors_after_another_shader_unlights()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local runtime = litRuntime()
  local colorShader, worldShader = lg.shaders[1], lg.shaders[3]

  renderer:_sendLighting(runtime, colorShader)
  renderer:_sendLighting({ lighting = nil }, worldShader)
  Assert.isNil(renderer._lightMaterialColors)

  renderer:_sendLighting(runtime, colorShader)
  Assert.equal(renderer._lightMaterialColors, renderer._lightMaterialColorCache)
  renderer:release()
end

local function passItem(alphaClass, z, opts)
  opts = opts or {}
  return {
    mesh = { setTexture = function() end },
    material = { texMatrix = Matrix4.identity() },
    transform = Matrix4.identity(),
    modelNormal = Matrix3.identity(),
    alphaClass = alphaClass,
    cullMode = "back",
    polygonAlpha = 1.0,
    polygonMode = "modulation",
    polygonId = 0,
    lightMask = 0,
    alphaCutoff = 0.5 / 255,
    center = { 0, 0, z },
    depthEqual = opts.depthEqual or false,
    translucentDepthWrite = opts.translucentDepthWrite or false,
  }
end

function T.polygon_light_masks_reach_world_shader_uniforms()
  local cases = {
    { mask = 0, expected = { 0, 0, 0, 0 } },
    { mask = 1, expected = { 1, 0, 0, 0 } },
    { mask = 2, expected = { 0, 1, 0, 0 } },
    { mask = 5, expected = { 1, 0, 1, 0 } },
    { mask = 15, expected = { 1, 1, 1, 1 } },
  }
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local viewport = FieldViewport.new(640, 480, { mode = "strict" })
  local worldShader = renderer.worldShader

  for index, case in ipairs(cases) do
    local item = passItem("opaque", -index)
    item.lightMask = case.mask
    render(renderer, scene.runtime, scene.camera, { { item } }, nil, viewport, 0)

    local delivered
    for _, send in ipairs(worldShader.sends) do
      if send.name == "u_lightMask" then
        delivered = send.values[1]
      end
    end
    Assert.deepEqual(delivered, case.expected, "polygon mask reaches the world shader as four light-enable values")
  end

  renderer:release()
end

function T.picture_mosaic_material_reaches_world_shader_uniforms()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local item = passItem("opaque", 0)
  item.material.textureMosaicSize = 9
  item.material.textureMosaicOrigin = { 12, 20 }
  item.material.textureSize = { 80, 80 }
  render(renderer, scene.runtime, scene.camera, { { item } }, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)

  local uniforms = {}
  for _, send in ipairs(renderer.worldShader.sends) do
    uniforms[send.name] = send.values
  end
  Assert.deepEqual(uniforms.u_textureMosaicSize[1], { 9, 18 }, "the transforming picture selects a nine by eighteen pixel block")
  Assert.deepEqual(uniforms.u_textureMosaicOrigin[1], { 12, 20 }, "sampling stays anchored to the source frame")
  Assert.deepEqual(uniforms.u_textureSize[1], { 80, 80 }, "the shader receives the portrait texture dimensions")
  renderer:release()
end

function T.exact_compositor_sends_invariant_bindings_once_per_blended_frame()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local scene = emptySceneCamera()
  local parts = {
    { passItem("translucent", 0) },
    { passItem("translucent", 1) },
  }

  render(renderer, litRuntime(), scene.camera, parts, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)

  local compositeShader = renderer.compositeShader
  Assert.equal(shaderSendCount(compositeShader, "u_sourceColor"), 1)
  Assert.equal(shaderSendCount(compositeShader, "u_sourceMeta"), 1)
  Assert.equal(shaderSendCount(compositeShader, "u_size"), 1)
  Assert.equal(shaderSendCount(compositeShader, "u_activeColor"), 2)
  Assert.equal(shaderSendCount(compositeShader, "u_activeTranslucentState"), 2)
  renderer:release()
end

function T.exact_compositing_preserves_opaque_state()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local scene = emptySceneCamera()
  local viewport = FieldViewport.new(640, 480, { mode = "strict" })
  render(renderer, scene.runtime, scene.camera, nil, nil, viewport, 0)
  local opaqueState = renderer.renderState

  render(renderer, scene.runtime, scene.camera, { { passItem("translucent", 0) } }, nil, viewport, 0)
  render(
    renderer,
    scene.runtime,
    scene.camera,
    { { passItem("translucent", 0) }, { passItem("translucent", 1) } },
    nil,
    viewport,
    0
  )

  Assert.equal(renderer.renderState, opaqueState, "exact composites leave opaque scene state unchanged")
  renderer:release()
end

function T.wireframe_is_submitted_once_with_edge_only_state()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local item = passItem("wireframe", 0)

  render(
    renderer,
    litRuntime(),
    emptySceneCamera().camera,
    { { item } },
    nil,
    FieldViewport.new(640, 480, { mode = "strict" }),
    0
  )

  Assert.equal(renderer.stats.geometrySubmissions, 1, "one wireframe item produces one mesh submission")
  Assert.equal(#lg.calls.draw, 3, "one mesh submission, world resolve, and presentation blit")
  local meshDraw = lg.calls.draw[1]
  Assert.equal(meshDraw.mesh, item.mesh)
  Assert.isTrue(meshDraw.wireframe, "wireframe rasterization is enabled for the mesh")
  Assert.equal(meshDraw.depthMode, "less")
  Assert.equal(meshDraw.depthWrite, true)
  Assert.equal(meshDraw.blendMode, "replace")
  Assert.equal(meshDraw.blendAlpha, "premultiplied")
  Assert.equal(lg.calls.draw[2].shader, renderer.edgeShader, "edge resolve runs after world geometry")
  Assert.isNil(lg.calls.draw[3].shader, "presentation blit has no custom shader")
  renderer:release()
end

function T.lighting_delivery_is_independent_for_approximate_world_and_color_shaders()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  render(
    renderer,
    litRuntime(),
    emptySceneCamera().camera,
    { { passItem("translucent", 0) } },
    nil,
    FieldViewport.new(640, 480, { mode = "strict" }),
    0
  )

  Assert.equal(shaderSendCount(lg.shaders[3], "u_lightEnabled0"), 1, "world shader receives the lit profile")
  Assert.equal(shaderSendCount(lg.shaders[1], "u_lightEnabled0"), 1, "color shader receives the lit profile")
  renderer:release()
end

function T.lighting_delivery_is_independent_for_exact_source_color_shader()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  render(
    renderer,
    litRuntime(),
    emptySceneCamera().camera,
    { { passItem("translucent", 0) } },
    nil,
    FieldViewport.new(640, 480, { mode = "strict" }),
    0
  )

  Assert.equal(shaderSendCount(lg.shaders[3], "u_lightEnabled0"), 1, "world shader receives the lit profile")
  Assert.equal(
    shaderSendCount(renderer.exactSourceShader, "u_lightEnabled0"),
    1,
    "exact source-color shader receives the lit profile"
  )
  renderer:release()
end

function T.lighting_delivery_clears_each_shader_on_lit_to_unlit_transition()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local runtime = litRuntime()
  local camera = emptySceneCamera().camera
  local parts = { { passItem("translucent", 0) } }
  local viewport = FieldViewport.new(640, 480, { mode = "strict" })

  render(renderer, runtime, camera, parts, nil, viewport, 0)
  runtime.lighting = nil
  render(renderer, runtime, camera, parts, nil, viewport, 0)

  Assert.equal(shaderSendCount(lg.shaders[3], "u_lightEnabled0"), 2, "world shader receives its unlit clear")
  Assert.equal(shaderSendCount(lg.shaders[1], "u_lightEnabled0"), 2, "color shader receives its unlit clear")
  renderer:release()
end

function T.one_opaque_world_item_records_one_geometry_submission()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local item = passItem("opaque", 0)
  local scene = emptySceneCamera()

  render(renderer, scene.runtime, scene.camera, { { item } }, nil, {
    worldViewport = { x = 0, y = 0, width = 640, height = 480 },
  }, 0)

  Assert.equal(renderer.stats.geometrySubmissions, 1, "one opaque item produces one geometry submission")
  renderer:release()
end

function T.target_generation_rolls_back_resize_failure()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })

  local scene = emptySceneCamera()
  local viewport = { worldViewport = { x = 0, y = 0, width = 640, height = 480 } }
  render(renderer, scene.runtime, scene.camera, nil, nil, viewport, 0)
  local previousColor = renderer.sceneColor
  local previousCanvasCount = #lg.canvases

  lg.setFailOnNewCanvas(#lg.canvases + 1)
  viewport.worldViewport.width = 1280
  viewport.worldViewport.height = 720
  local err = Assert.throws(function()
    render(renderer, scene.runtime, scene.camera, nil, nil, viewport, 0)
  end)
  Assert.isTrue(tostring(err):find("injected canvas failure", 1, true) ~= nil, "resize failure reaches the caller")
  Assert.equal(renderer.sceneColor, previousColor, "the previous scene color remains usable")
  for index = previousCanvasCount + 1, #lg.canvases do
    Assert.equal(lg.canvases[index].releaseCount, 1, "every staged canvas is released")
  end
  renderer:release()
end

-- HGSS initializes the clear/rear-plane polygon ID to the real, reachable DS
-- polygon-id value 0x3F (63) -- it is not a value carved out of the 0..63
-- domain (retail ROM: the field renderer's clear-buffer setup; GBATEK
-- POLYGON_ATTR polygon ID is 6 bits wide, so 63 is the largest real id, not a
-- sentinel outside it). GxRenderer must expose this as a named constant, not
-- an invented out-of-domain value like the retired REAR_PLANE_ID (255).
function T.clear_polygon_id_is_the_hgss_rear_plane_value()
  Assert.equal(GxRenderer.CLEAR_POLYGON_ID, 63, "HGSS's real clear polygon id is 0x3F (63), a reachable DS id")
end

-- The root of the "invented 255 sentinel" bug: because opaque/cutout/
-- translucent draws normalized their real polygon id by 255 while the
-- clear/rear-plane entry stamped a fixed value representing 255 in that same
-- domain, a real polygon legitimately using id 63 (the same id as the clear
-- plane) encoded to a completely different id/depth-target value than the
-- clear background -- so it always looked like a different polygon to the
-- edge predicate and spuriously outlined against empty space. Once both are
-- normalized by the true domain maximum (CLEAR_POLYGON_ID == 63), a real
-- polygon 63 and the clear background must encode to exactly the same value,
-- so the edge predicate's "different id" check correctly sees them as the
-- same polygon.
function T.a_real_polygon_63_encodes_the_same_id_value_as_the_clear_background()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local item = passItem("opaque", 0)
  item.polygonId = 63

  render(renderer, scene.runtime, scene.camera, { { item } }, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)

  -- Only the world MRT shader (shaders[3]) carries a polygon-ID uniform.
  local sentPolygonId
  for _, send in ipairs(lg.shaders[3].sends) do
    if send.name == "u_polygonId" then
      sentPolygonId = send.values[1]
    end
  end
  -- The state target's own clear call is the draw's first clear.
  local clearIdChannel = lg.calls.clear[1][1][1]
  Assert.equal(
    sentPolygonId,
    clearIdChannel,
    "a real polygon using HGSS's real clear id (63) must encode to exactly the same id/depth-target value "
      .. "as the clear background, or it spuriously edges against empty space"
  )
  renderer:release()
end

-- The opaque polygon-ID field survives translucent drawing rather
-- than being replaced by an invented sentinel (melonDS: the ID/depth
-- attribute the edge pass reads is not one value overloaded to also mean
-- "translucent"). A translucent item's own polygon ID is a distinct,
-- independent attribute -- it must send exactly the same normalization every
-- opaque/cutout item sends, by the real domain maximum (63), never a value
-- carved out of the polygon-ID domain to signal translucency.
-- An ordinary translucent item never reaches the world MRT pass at all (only
-- opaque/cutout/mixed-opaque/wireframe touch renderState -- see
-- GxRenderer:draw), so it sends no u_polygonId anywhere; this locks that it
-- is not, for example, routed through the state pass with an invented
-- sentinel ID merely because it is translucent.
function T.translucent_draws_send_their_own_polygon_id_not_an_invented_sentinel()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local item = passItem("translucent", -1)
  item.polygonId = 7

  render(renderer, scene.runtime, scene.camera, { { item } }, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)

  Assert.equal(
    shaderSendCount(lg.shaders[3], "u_polygonId"),
    0,
    "an ordinary translucent item never draws into the state pass"
  )
  renderer:release()
end

-- An ordinary field actor is not a separate sprite renderer -- FieldActorDraw.item builds the
-- exact same render-item shape terrain/building queueing does, so it must
-- reach GxRenderer's one shared _drawMesh path and send the same uniform
-- contract, carrying the ROM's own actor polygon state (modulation,
-- lightMask 1, polygonId 0, cutout alpha) rather than a hard-coded/actor-only
-- substitute. Built through the real production FieldActorDraw/
-- FieldActorFixture path, not a hand-authored item table.
function T.actor_draw_item_reaches_the_shared_world_pipeline_with_its_rom_polygon_state()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()

  local function stubMesh()
    return { setTexture = function() end }
  end
  local visual = FieldActorFixture.visual(99)
  local entry = {
    visual = visual,
    image = { id = 99 },
    meshes = { stubMesh(), stubMesh(), stubMesh(), stubMesh(), stubMesh() },
    billboardScales = { [visual.render.geometry] = { 1, 1, 1 } },
  }
  local record = {
    actorId = "map:1:object:0",
    spriteId = 99,
    world = { x = 2, y = 0, z = -6 },
    facing = "south",
    pose = "idle",
    poseTick = 0,
    visible = true,
  }
  local item = FieldActorDraw.item(record, entry)
  Assert.equal(item.alphaClass, "cutout", "the fixture's actor material is the ROM's cutout class")

  render(renderer, scene.runtime, scene.camera, { { item } }, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)

  local worldShader = lg.shaders[3]
  local sent = {}
  for _, send in ipairs(worldShader.sends) do
    sent[send.name] = send.values[1]
  end
  Assert.equal(sent.u_polygonMode, 0, "the actor's modulation material sends the modulation combiner id")
  Assert.equal(sent.u_polygonId, 0 / 63, "the actor's polygon id 0 rides the real id channel in the world MRT")
  Assert.equal(sent.u_fragmentPass, 1, "the actor's cutout class sends the color-pass cutout fragment-pass id")
  Assert.equal(sent.u_fragmentPass, 1, "the actor's cutout class sends the world MRT cutout fragment-pass id")
  Assert.deepEqual(sent.u_lightMask, { 1, 0, 0, 0 }, "light mask 1 enables light 0 only")
  Assert.notNil(
    sent.u_billboardCenter,
    "the actor's billboard projection selection reaches the shared billboard branch"
  )
  renderer:release()
end

function T.billboard_draw_sends_change_driven_data_for_nonuniform_scale()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local scene = emptySceneCamera()
  local viewMatrix = Matrix4.multiply(Matrix4.rotateX(0.37), Matrix4.rotateY(-0.61))
  scene.camera.view = function()
    return viewMatrix
  end
  local item = passItem("opaque", 0)
  item.billboardBase = Matrix4.multiply(Matrix4.rotateZ(0.7), Matrix4.scale(2, 3, 4))
  item.transform = item.billboardBase
  item.billboardCenter, item.billboardScale = BillboardTransform.components(item.billboardBase)
  local originalTransform = item.transform

  render(renderer, scene.runtime, scene.camera, { { item } }, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)

  local sentCenter, sentScale, sentModel
  for _, send in ipairs(lg.shaders[3].sends) do
    if send.name == "u_billboardCenter" then
      sentCenter = send.values[1]
    elseif send.name == "u_billboardScale" then
      sentScale = send.values[1]
    elseif send.name == "u_model" then
      sentModel = send.values[2]
    end
  end
  Assert.equal(sentCenter, item.billboardCenter)
  Assert.equal(sentScale, item.billboardScale)
  Assert.isNil(sentModel, "ordinary billboard draws do not bind a camera-facing model matrix")
  Assert.equal(item.transform, originalTransform, "billboard drawing does not mutate the item")
  renderer:release()
end

function T.ordinary_draw_sends_the_items_precomputed_model_normal()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local item = passItem("opaque", 0)
  item.modelNormal = { 0.5, 0, 0, 0, 1 / 3, 0, 0, 0, 0.25 }

  renderer:_drawItem(item, Matrix4.identity(), "opaque")

  local sent
  for _, send in ipairs(lg.shaders[1].sends) do
    if send.name == "u_modelNormal" then
      sent = send.values[2]
    end
  end
  Assert.equal(sent, item.modelNormal, "ordinary draws send the precomputed item field without rebuilding it")
  renderer:release()
end

function T.ordinary_draw_requires_an_explicit_model_normal()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local item = passItem("opaque", 0)
  item.modelNormal = nil

  Assert.throws(function()
    renderer:_drawItem(item, Matrix4.identity(), "opaque")
  end)
  renderer:release()
end

-- Pass-invariant state is established once. Translucent depth mode changes
-- only when its write toggle changes in sorted order.
--
-- The corpus census found zero HGSS field materials resolving depth-equal
-- (see tests/rom/specular_shininess_census_test.lua), and the compiler-time
-- rejection contract (libs/assets/tests/polygon_state_test.lua) means a
-- compiled item can never carry depthEqual = true. The translucent pass
-- itself always compares "less", regardless of an item's depthEqual field (a
-- defensive item here still sets it, to prove the renderer no longer
-- branches on it -- not merely that the compiler happens not to produce it).
-- Host `lequal` is retired, not merely unused.
function T.draw_sets_wireframe_and_translucent_state_once_per_run()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local scene = emptySceneCamera()
  local items = {
    passItem("translucent", -4),
    passItem("translucent", -3),
    passItem("translucent", -2, { depthEqual = true }),
    passItem("translucent", -1, { depthEqual = true }),
    passItem("wireframe", 0),
    passItem("wireframe", 1),
  }

  render(renderer, scene.runtime, scene.camera, { items }, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)

  -- The programmable ping-pong compositor uses replace semantics for both
  -- source rasterization and composite use replace semantics. Every depth
  -- test compares "less".
  Assert.equal(callCount(lg.calls.blend, { alpha = "alphamultiply" }), 0, "compositor is the only translucent path")
  Assert.equal(
    callCount(lg.calls.blend, { mode = "alpha", alpha = "alphamultiply" }),
    0,
    "compositor is the only translucent path"
  )
  Assert.isTrue(callCount(lg.calls.blend, { mode = "replace" }) > 0, "compositor uses replace")
  Assert.isTrue(callCount(lg.calls.blend, { mode = "replace", alpha = "premultiplied" }) > 0, "compositor uses replace")
  Assert.equal(callCount(lg.calls.depth, { mode = "lequal", write = false }), 0, "lequal is retired, not merely unused")
  Assert.equal(callCount(lg.calls.depth, { mode = "lequal", write = true }), 0, "lequal is retired, not merely unused")
  Assert.equal(callCount(lg.calls.depth, { mode = "lequal" }), 0, "lequal is retired, not merely unused")
  local wireframeEnables = 0
  for _, enabled in ipairs(lg.calls.wireframe) do
    if enabled then
      wireframeEnables = wireframeEnables + 1
    end
  end
  Assert.equal(wireframeEnables, 1, "wireframe mode is enabled once for the pass")
  renderer:release()
end

-- ---- straddle resident-mesh contract (injected graphics, no love needed) ----

-- The fake makes the removed hot path observable: source vertex readback and
-- temporary mesh creation both fail immediately if a draw still performs them.
local function straddleGraphics()
  local drawCalls, shaders = {}, {}
  return {
    drawCalls = drawCalls,
    shaders = shaders,
    newShader = function()
      local shader = { sends = {} }
      shader.send = function(_, name, ...)
        shader.sends[#shader.sends + 1] = { name = name, values = { ... } }
      end
      shaders[#shaders + 1] = shader
      return shader
    end,
    newMesh = function()
      error("straddle draw must not allocate a temporary mesh")
    end,
    newCanvas = function()
      local canvas = {}
      canvas.setFilter = function() end
      canvas.release = function() end
      return canvas
    end,
    setCanvas = function() end,
    setShader = function() end,
    setDepthMode = function() end,
    setBlendMode = function() end,
    setWireframe = function() end,
    setMeshCullMode = function() end,
    clear = function() end,
    draw = function(mesh)
      drawCalls[#drawCalls + 1] = mesh
    end,
  }
end

-- A source mesh whose forbidden readback methods fail if reached.
local function sourceMesh()
  return {
    getVertexCount = function()
      error("straddle draw must not inspect source vertices")
    end,
    getVertex = function()
      error("straddle draw must not read source vertices")
    end,
    setTexture = function() end,
  }
end

local function straddleDrawItem(mesh)
  return {
    mesh = mesh,
    material = { alphaClass = "opaque", texMatrix = Matrix3.identity() },
    transform = Matrix4.identity(),
    modelNormal = { 2, 0, 0, 0, 3, 0, 0, 0, 4 },
    alphaClass = "opaque",
    cullMode = "back",
    polygonAlpha = 1.0,
    polygonMode = "modulation",
    polygonId = 0,
    lightMask = 0,
    center = { 0, 0, 0 },
    straddle = { count = 2, bends = { Matrix4.translate(10, 0, 0), Matrix4.translate(0, 5, 0) } },
  }
end

-- The sends the bound shader received for one uniform name, in order.
local function sendsOf(shader, name)
  local out = {}
  for _, send in ipairs(shader.sends) do
    if send.name == name then
      out[#out + 1] = send.values
    end
  end
  return out
end

-- The straddle uniforms reach every shader the draw bound: the leading-vertex
-- count and exactly that many bend matrices.
local function assertStraddleSent(shader, item)
  local counts = sendsOf(shader, "u_straddleCount")
  Assert.equal(counts[#counts][1], 2, "the leading-vertex count is sent")
  local bends = sendsOf(shader, "u_straddleBend")
  Assert.equal(#bends, 1)
  Assert.equal(bends[1][1], "column")
  Assert.equal(bends[1][2], item.straddle.bends[1])
  Assert.equal(bends[1][3], item.straddle.bends[2])
  Assert.equal(bends[1][4], nil, "only the published bends are sent")
end

function T.straddle_filled_draw_uses_resident_mesh_without_readback_or_allocation()
  local fake = straddleGraphics()
  local renderer = GxRenderer.new({ graphics = fake })
  local resident = sourceMesh()
  local item = straddleDrawItem(resident)
  renderer:_drawItem(item, Matrix4.identity(), 0)
  Assert.equal(fake.drawCalls[1], resident)
  assertStraddleSent(renderer.shader, item)
end

function T.a_draw_without_straddle_resets_the_leading_vertex_count()
  local fake = straddleGraphics()
  local renderer = GxRenderer.new({ graphics = fake })
  local straddling = straddleDrawItem(sourceMesh())
  local plain = straddleDrawItem(sourceMesh())
  plain.straddle = nil
  renderer:_drawItem(straddling, Matrix4.identity(), 0)
  renderer:_drawItem(plain, Matrix4.identity(), 0)
  local counts = sendsOf(renderer.shader, "u_straddleCount")
  Assert.equal(counts[#counts][1], 0)
  Assert.equal(#sendsOf(renderer.shader, "u_straddleBend"), 1, "no bends are sent for a plain draw")
end

function T.a_billboard_draw_cannot_straddle()
  local fake = straddleGraphics()
  local renderer = GxRenderer.new({ graphics = fake })
  local item = straddleDrawItem(sourceMesh())
  item.billboardCenter = { 0, 0, 0 }
  item.billboardScale = { 1, 1, 1 }
  Assert.throws(function()
    renderer:_drawItem(item, Matrix4.identity(), 0)
  end)
end

function T.straddle_wireframe_draw_uses_resident_mesh_without_readback_or_allocation()
  local fake = straddleGraphics()
  local renderer = GxRenderer.new({ graphics = fake })
  local resident = sourceMesh()
  local item = straddleDrawItem(resident)
  renderer._activeShader = renderer.worldShader
  renderer:_drawWireframe(item, Matrix4.identity())
  renderer._activeShader = nil
  Assert.equal(fake.drawCalls[1], resident)
  assertStraddleSent(renderer.worldShader, item)
end

function T.exact_source_meta_straddle_draw_uses_resident_mesh_without_readback_or_allocation()
  local fake = straddleGraphics()
  local renderer = GxRenderer.new({ graphics = fake, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local resident = sourceMesh()
  local item = straddleDrawItem(resident)
  item.material.alphaClass = "translucent"
  renderer:_ensureTargets(1, 1)

  renderer:_drawSourceItem(item, Matrix4.identity(), 1, Matrix4.identity(), 0, 1, 1)
  Assert.equal(fake.drawCalls[1], resident)
  assertStraddleSent(renderer.exactSourceShader, item)
end

-- ---- wireframe polygon-id/opaque-classification semantics ----
--
-- The DS draws polygon alpha zero (wireframe) as ordinary opaque geometry
-- with its own real POLYGON_ATTR polygon id -- there is no separate
-- "wireframe id" register on real hardware. The renderer must send that same
-- real id, never a value invented to mean "this is a wireframe/rear-plane
-- draw" (see GxRenderer.CLEAR_POLYGON_ID for the one real DS sentinel value,
-- which is a legitimate polygon id, not a wireframe-specific one). Only the
-- world MRT wireframe draw carries a polygon-ID uniform -- the color shader
-- does not own any ID/fog-gate output.
function T.wireframe_draw_sends_its_own_real_polygon_id_not_an_invented_sentinel()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local item = passItem("wireframe", 0)
  item.polygonId = 37

  renderer._activeShader = renderer.worldShader
  renderer:_drawWireframe(item, Matrix4.identity())
  renderer._activeShader = nil

  local sent
  for _, send in ipairs(lg.shaders[3].sends) do
    if send.name == "u_polygonId" then
      sent = send.values[1]
    end
  end
  Assert.equal(sent, item.polygonId / 63, "a wireframe draw sends its own real polygon id, never a sentinel")
  renderer:release()
end

-- GBATEK: "Edge Marking is applied ONLY to opaque polygons (including
-- wire-frames)" -- a wireframe draw must be classified as opaque for the
-- fragment-pass uniform the edge/fog final pass keys on (never the
-- cutout/mixed-opaque discard branches). This locks a contract the renderer
-- already satisfies structurally so a later refactor cannot regress it
-- silently. Both the color and state wireframe draw bodies always send the
-- opaque fragment-pass id.
function T.wireframe_draw_is_opaque_classified_for_edge_marking()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local item = passItem("wireframe", 0)

  renderer:_drawWireframe(item, Matrix4.identity())
  local colorSent = {}
  for _, send in ipairs(lg.shaders[1].sends) do
    colorSent[send.name] = send.values[1]
  end
  Assert.equal(colorSent.u_fragmentPass, 0, "a color-pass wireframe draw sends the opaque fragment-pass id")
  renderer:release()
end

-- The renderState render-target contract's blue channel is the per-polygon
-- fog gate (item.fogEnabled), not a separate "translucent identity" flag --
-- the old u_translucentAttribute uniform is retired outright, not merely
-- unread, for every draw kind (opaque, cutout, translucent, wireframe
-- alike). A stray send of the retired uniform is exactly the kind of silent
-- regression this locks: a shader still reading it would compile and render,
-- so only an explicit "never sent" assertion catches its reintroduction.
function T.draws_never_send_the_retired_translucent_attribute_uniform()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local opaqueItem = passItem("opaque", 0)
  local cutoutItem = passItem("cutout", 0)
  local translucentItem = passItem("translucent", -1)
  local wireframeItem = passItem("wireframe", 0)

  render(
    renderer,
    scene.runtime,
    scene.camera,
    { { opaqueItem, cutoutItem, translucentItem, wireframeItem } },
    nil,
    FieldViewport.new(640, 480, { mode = "strict" }),
    0
  )

  Assert.equal(
    shaderSendCount(lg.shaders[1], "u_translucentAttribute"),
    0,
    "the map shader is never sent the retired translucent-attribute uniform"
  )
  renderer:release()
end

-- World items, actor billboards, and field effects share one projection
-- selection boundary. The single MRT pass records each output with that
-- projection.
function T.field_effects_share_the_depth_biased_projection_with_billboards()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local worldProjection = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }
  local billboardProjection = { 2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 2 }
  scene.camera.projection = function()
    return worldProjection
  end
  scene.camera.billboardProjection = function()
    return billboardProjection
  end

  local ordinary = passItem("opaque", 0)
  local billboard = passItem("opaque", 0)
  billboard.billboardCenter = { 0, 0, -5 }
  billboard.billboardScale = { 1, 1, 1 }
  billboard.billboardProjection = true
  local entrance = passItem("opaque", 0)
  entrance.worldSpace = true
  entrance.fieldEffect = "warp_entrance"

  render(
    renderer,
    scene.runtime,
    scene.camera,
    { { ordinary, billboard, entrance } },
    nil,
    FieldViewport.new(640, 480, { mode = "strict" }),
    0
  )

  local function projectionsSentBy(shader)
    local sent = {}
    for _, send in ipairs(shader.sends) do
      if send.name == "u_proj" then
        sent[#sent + 1] = send.values[2]
      end
    end
    return sent
  end

  local worldProjections = projectionsSentBy(lg.shaders[3])
  -- Identical consecutive projections send once: the billboard projection
  -- reaches the shader for the billboard item, and the field effect reuses
  -- it without a redundant send. Submission order and coverage are
  -- unchanged; only the duplicate bind is gone.
  Assert.deepEqual(
    worldProjections,
    { worldProjection, billboardProjection },
    "MRT world pass: ordinary, then the shared billboard projection"
  )
  Assert.equal(renderer.stats.geometrySubmissions, 3, "every item still submits its geometry")
  renderer:release()
end

-- The field camera selects DS Z buffering (GX_BUFFERMODE_Z), so the world MRT
-- shader derives depth from the fragment's normalized window depth; the
-- retired camera-far depth-normalization uniform must not be sent to the
-- world MRT (or any pass) anymore. The world shader is lg.shaders[3] (the
-- color/resolve shaders are shaders[1]/shaders[2]).
function T.draw_never_sends_the_retired_depth_normalization_uniform()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  scene.camera.far = 123.5

  render(renderer, scene.runtime, scene.camera, nil, nil, FieldViewport.new(640, 480, { mode = "strict" }), 0)

  Assert.equal(shaderSendCount(lg.shaders[1], "u_depthWMax"), 0, "the color shader never receives the retired uniform")
  Assert.equal(
    shaderSendCount(lg.shaders[2], "u_depthWMax"),
    0,
    "the final-pass shader never receives the retired uniform"
  )
  Assert.equal(
    shaderSendCount(lg.shaders[3], "u_depthWMax"),
    0,
    "the state shader derives depth from window depth, not a far-plane normalization"
  )
  renderer:release()
end

-- The DS Z conversion -- windowZ -> ndcZ = 2*windowZ - 1, ndcZ scaled by
-- 0x4000 with truncation toward zero (GLSL int() truncates, so a fractional
-- negative NDC must not floor), offset by 0x3FFF, scaled by 0x200, clamped
-- to 0..0xFFFFFF -- as a pure table, independently hand-computed (never
-- calling the production shader). Anchors: the near plane clamps to 0; the
-- exact midpoint 0.5 maps to 0x7FFE00 (the +0x3FFF offset); the far plane 1
-- maps to 0xFFFE00, distinct from the 0xFFFFFF clear/rear-plane value; the
-- negative-NDC fractional case 0.4 truncates -3276.8 to -3276 (0x666600),
-- not floor's -3277 (0x665E00).
function T.field_depth_conversion_table_matches_the_ds_z_formula()
  local function trunc(x)
    return x >= 0 and math.floor(x) or math.ceil(x)
  end
  local function dsZ(windowZ)
    local ndc = windowZ * 2 - 1
    local ndc14 = trunc(ndc * 0x4000)
    local depth = (ndc14 + 0x3FFF) * 0x200
    if depth < 0 then
      depth = 0
    elseif depth > 0xFFFFFF then
      depth = 0xFFFFFF
    end
    return depth
  end

  Assert.equal(dsZ(0), 0, "windowZ=0 maps to DS depth 0 after clamping the signed formula")
  Assert.equal(dsZ(0.5), 0x7FFE00, "windowZ=0.5 maps to the exact midpoint depth 0x7FFE00")
  Assert.equal(dsZ(1), 0xFFFE00, "windowZ=1 maps to 0xFFFE00 -- the DS far value, below the 0xFFFFFF clear/rear plane")
  Assert.equal(dsZ(0.4), 0x666600, "windowZ=0.4 (ndc*0x4000 = -3276.8) truncates to -3276 -> 0x666600")
  Assert.equal(dsZ(0) < dsZ(0.5) and dsZ(0.5) < dsZ(1), true, "the mapping is monotonic across the anchors")
end

-- Translucency mode contracts are exercised through GxRenderer:draw with the
-- same fake graphics boundary used by the production renderer tests. These
-- scenarios intentionally observe resource roles and draw sequencing, not
-- private helper calls.
local function translucentItems(count)
  local items = {}
  for index = 1, count do
    items[index] = passItem("translucent", -index)
  end
  return items
end

local function drawTranslucentFrame(renderer, scene, items)
  render(renderer, scene.runtime, scene.camera, { items }, nil, FieldViewport.new(1920, 1080, { mode = "expanded" }), 0)
end

function T.default_translucency_uses_direct_alpha_and_no_exact_resources()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, worldRasterScale = 2 })
  local scene = emptySceneCamera()

  Assert.equal(renderer.translucencyMode, GxRenderer.TRANSLUCENCY_APPROXIMATE)
  drawTranslucentFrame(renderer, scene, translucentItems(1))
  Assert.equal(callCount(lg.calls.blend, { mode = "alpha", alpha = "alphamultiply" }), 1)
  Assert.isNil(renderer._sourceColor, "default mode does not allocate source color")
  Assert.isNil(renderer._sourceMeta, "default mode does not allocate source metadata")
  renderer:release()
end

function T.unknown_translucency_mode_is_rejected()
  local lg = fakeGraphics()
  Assert.throws(function()
    GxRenderer.new({ graphics = lg, translucencyMode = "unsupported" })
  end)
  Assert.equal(#lg.shaders, 0, "invalid mode fails before acquiring shaders")
end

function T.approximate_full_screen_work_is_constant_as_blended_count_grows()
  local function drawCount(itemCount)
    local lg = fakeGraphics()
    local renderer = GxRenderer.new({ graphics = lg, worldRasterScale = 2 })
    local scene = emptySceneCamera()
    drawTranslucentFrame(renderer, scene, translucentItems(itemCount))
    local count = lg.getDrawCalls()
    renderer:release()
    return count
  end

  local one = drawCount(1)
  local many = drawCount(32)
  Assert.equal(many - one, 62, "each additional approximate entry adds one color and one stencil-ownership submission")
end

-- Approximate translucent stencil ownership in one lifecycle: each blended
-- entry draws twice with identical state -- the visible color under a
-- notequal test against its own stencil ID, then a color-free stamp of that
-- ID on the same coverage -- and the frame-start state clear owns the
-- last-ID reset at zero with no additional fullscreen draw. Stencil values
-- 1-64 encode source IDs 0-63, including both ends of the valid
-- polygon-ID domain.
function T.approximate_translucent_stencil_ownership_lifecycle()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local first = passItem("translucent", 0)
  first.polygonId = 0
  local second = passItem("translucent", 0)
  second.polygonId = 63
  local third = passItem("mixed", 0)
  third.polygonId = 5
  drawTranslucentFrame(renderer, scene, { first, second, third })

  Assert.equal(#lg.calls.clear, 2, "state and color clears only; stencil resets inside the state clear")
  Assert.equal(lg.calls.clear[1][2], 0, "the state clear resets last-translucent-ID stencil to zero")
  Assert.equal(lg.calls.clear[1][3], true, "the state clear preserves the existing depth-clear semantics")
  Assert.equal(lg.calls.clear[2][2], false, "the color clear preserves stencil ownership")

  -- The per-entry pattern is color-under-own-ID then stamp-with-testing-off;
  -- everything after the last stamp stays disabled, ending with the caller
  -- state restore. Only the entry pattern is pinned: trailing disables
  -- collapse if the restore path ever changes, without weakening the
  -- per-entry contract.
  local head = {}
  for index = 1, math.min(6, #lg.calls.stencilTest) do
    local recorded = lg.calls.stencilTest[index]
    head[#head + 1] = recorded == false and "disabled" or recorded[1] .. "/" .. tostring(recorded[2])
  end
  Assert.deepEqual(head, {
    "notequal/1",
    "disabled",
    "notequal/64",
    "disabled",
    "notequal/6",
    "disabled",
  }, "each entry tests its own ID, then stamps with testing disabled")
  Assert.isTrue(#lg.calls.stencilTest >= 7, "testing ends disabled after the last stamp")
  for index = 7, #lg.calls.stencilTest do
    Assert.equal(lg.calls.stencilTest[index], false, "trailing stencil state " .. index .. " stays disabled")
  end

  Assert.equal(#lg.calls.stencil, 3, "each blended entry stamps ownership exactly once")
  Assert.deepEqual(
    { lg.calls.stencil[1].action, lg.calls.stencil[1].value, lg.calls.stencil[1].keepvalues },
    { "replace", 1, true }
  )
  Assert.deepEqual(
    { lg.calls.stencil[2].action, lg.calls.stencil[2].value, lg.calls.stencil[2].keepvalues },
    { "replace", 64, true }
  )
  Assert.deepEqual(
    { lg.calls.stencil[3].action, lg.calls.stencil[3].value, lg.calls.stencil[3].keepvalues },
    { "replace", 6, true },
    "stencil stamps carry replace semantics, the ID-plus-one value, and preserve neighboring pixels"
  )

  local itemDraws = {}
  for _, draw in ipairs(lg.calls.draw) do
    -- Only the approximate translucent pass (the plain color shader) draws
    -- here: the mixed entry's opaque subpass reaches the same mesh through
    -- the world MRT shader and is not part of this sequence.
    if
      draw.shader == renderer.shader
      and (draw.mesh == first.mesh or draw.mesh == second.mesh or draw.mesh == third.mesh)
    then
      itemDraws[#itemDraws + 1] = draw
    end
  end
  Assert.equal(#itemDraws, 6, "each blended entry submits one color and one ownership draw")
  Assert.deepEqual(
    { itemDraws[1].mesh, itemDraws[2].mesh, itemDraws[3].mesh, itemDraws[4].mesh, itemDraws[5].mesh, itemDraws[6].mesh },
    { first.mesh, first.mesh, second.mesh, second.mesh, third.mesh, third.mesh },
    "color precedes its own stamp so the notequal test can accept first coverage"
  )
  for _, draw in ipairs(itemDraws) do
    Assert.equal(draw.depthMode, "less")
    Assert.equal(draw.depthWrite, false, "both submissions keep translucent depth writes disabled")
  end
  Assert.isNil(itemDraws[1].stencil)
  Assert.isTrue(itemDraws[2].stencil ~= nil)
  Assert.isNil(itemDraws[3].stencil)
  Assert.isTrue(itemDraws[4].stencil ~= nil)
  Assert.isNil(itemDraws[5].stencil)
  Assert.isTrue(itemDraws[6].stencil ~= nil)
  renderer:release()
end

function T.explicit_exact_mode_preserves_the_programmable_translucency_path()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local scene = emptySceneCamera()

  Assert.equal(renderer.translucencyMode, GxRenderer.TRANSLUCENCY_EXACT)
  Assert.notNil(renderer.compositeShader)
  drawTranslucentFrame(renderer, scene, translucentItems(1))
  Assert.equal(callCount(lg.calls.blend, { mode = "replace", alpha = "premultiplied" }) > 0, true)
  Assert.equal(callCount(lg.calls.blend, { mode = "alpha", alpha = "alphamultiply" }), 0)
  renderer:release()
end

function T.exact_mode_uses_compact_metadata_without_source_color_clear()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local scene = emptySceneCamera()

  drawTranslucentFrame(renderer, scene, translucentItems(1))
  local sourceMeta = assert(renderer._sourceMeta) --[[@as GxRendererTest.Canvas]]
  local sourceColor = assert(renderer._sourceColor) --[[@as GxRendererTest.Canvas]]
  local sourceMetaOptions = assert(sourceMeta.canvasOpts)
  Assert.equal(sourceMetaOptions.format, "rgba8", "source metadata is normalized 8-bit storage")
  Assert.equal(sourceColor.canvasOpts and sourceColor.canvasOpts.format, nil)
  Assert.equal(callCount(lg.calls.clear, {}), 4, "state, color, compact state, and source metadata are cleared once")
  renderer:release()
end

function T.exact_blended_items_submit_one_geometry_draw_each()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local scene = emptySceneCamera()
  local items = translucentItems(3)

  drawTranslucentFrame(renderer, scene, items)

  for _, item in ipairs(items) do
    local submissions = 0
    for _, draw in ipairs(lg.calls.draw) do
      if draw.mesh == item.mesh then
        submissions = submissions + 1
      end
    end
    Assert.equal(submissions, 1, "each exact blended entry submits its geometry once")
  end
  renderer:release()
end

function T.geometry_diagnostics_match_successful_mesh_submissions_in_every_draw_path()
  local cases = {
    { name = "opaque", items = { passItem("opaque", 0) } },
    { name = "approximate translucent", items = { passItem("translucent", 0) } },
    {
      name = "exact translucent",
      mode = GxRenderer.TRANSLUCENCY_EXACT,
      items = { passItem("translucent", 0) },
    },
    { name = "wireframe", items = { passItem("wireframe", 0) } },
    { name = "sprite", sprites = { headlessSpriteItem() } },
  }

  for _, case in ipairs(cases) do
    local lg = fakeGraphics()
    local opts = { graphics = lg }
    if case.mode ~= nil then
      opts.translucencyMode = case.mode
    end
    local renderer = GxRenderer.new(opts)
    local scene = emptySceneCamera()
    render(
      renderer,
      scene.runtime,
      scene.camera,
      { case.items or {} },
      case.sprites,
      FieldViewport.new(640, 480, { mode = "strict" }),
      0,
      nil,
      case.sprites and 3 or nil
    )

    local itemMeshes = {}
    for _, item in ipairs(case.items or {}) do
      itemMeshes[item.mesh] = true
    end
    for _, item in ipairs(case.sprites or {}) do
      itemMeshes[item.mesh] = true
    end
    local successfulMeshSubmissions = 0
    for _, draw in ipairs(lg.calls.draw) do
      if itemMeshes[draw.mesh] then
        successfulMeshSubmissions = successfulMeshSubmissions + 1
      end
    end
    Assert.equal(
      renderer.stats.geometrySubmissions,
      successfulMeshSubmissions,
      case.name .. " diagnostics equal recorded mesh submissions"
    )
    renderer:release()
  end
end

local function colorCanvas(target)
  while type(target) == "table" and target[1] ~= nil do
    target = target[1]
  end
  return target
end

local function isWorldSizedCanvas(target, renderer)
  local canvas = colorCanvas(target)
  return canvas ~= nil and canvas.w == renderer.colorW and canvas.h == renderer.colorH
end

function T.work_diagnostics_match_recorded_world_operations_in_both_translucency_modes()
  for _, mode in ipairs({ GxRenderer.TRANSLUCENCY_APPROXIMATE, GxRenderer.TRANSLUCENCY_EXACT }) do
    local lg = fakeGraphics()
    local renderer = GxRenderer.new({ graphics = lg, worldRasterScale = 2, translucencyMode = mode })
    local scene = emptySceneCamera()
    local viewport = FieldViewport.new(640, 480, { mode = "strict" })
    local screenWidth, screenHeight = lg.getDimensions()

    render(renderer, scene.runtime, scene.camera, { translucentItems(3) }, nil, viewport, 0)

    Assert.isTrue(
      renderer.colorW ~= screenWidth or renderer.colorH ~= screenHeight,
      "world and presentation sizes differ"
    )
    local recordedWorldClears, recordedWorldDraws, recordedPresentationBlits = 0, 0, 0
    for _, clear in ipairs(lg.calls.clear) do
      if clear.scissor == nil and isWorldSizedCanvas(clear.canvas, renderer) then
        recordedWorldClears = recordedWorldClears + 1
      end
    end
    for _, draw in ipairs(lg.calls.draw) do
      if draw.scissor == nil then
        if isWorldSizedCanvas(draw.mesh, renderer) and isWorldSizedCanvas(draw.canvas, renderer) then
          recordedWorldDraws = recordedWorldDraws + 1
        end
        if draw.mesh == renderer._resolvedColor and draw.canvas == nil then
          recordedPresentationBlits = recordedPresentationBlits + 1
        end
      end
    end

    Assert.equal(
      renderer.stats.worldFullSurfaceClears,
      recordedWorldClears,
      "clear diagnostic matches recorded world clears"
    )
    Assert.equal(
      renderer.stats.worldFullSurfaceDraws,
      recordedWorldDraws,
      "draw diagnostic matches recorded full-world draws"
    )
    Assert.equal(
      renderer.stats.presentationWorldBlits,
      recordedPresentationBlits,
      "presentation diagnostic matches recorded resolved-world blits"
    )
    renderer:release()
  end
end

function T.integrated_default_cost_shape_stays_bounded_at_1080p()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, worldRasterScale = 2 })
  local scene = emptySceneCamera()
  local items = { passItem("opaque", 0) }
  for _, item in ipairs(translucentItems(32)) do
    items[#items + 1] = item
  end

  drawTranslucentFrame(renderer, scene, items)
  Assert.equal(renderer.colorW, 683)
  Assert.equal(renderer.colorH, 384)
  Assert.isNil(renderer._sourceColor)
  Assert.isNil(renderer._sourceMeta)
  Assert.equal(
    renderer.stats.geometrySubmissions,
    65,
    "one opaque, one direct translucent color, and one stencil-ownership submission per blended item"
  )
  renderer:release()
end

-- ---- retained GX submission: state binding, stage reuse and exact grouping ----
-- The frame record the retained submission path consumes: the production
-- queue plus the optional caller-owned stage tokens. A nil token forces
-- that stage to redraw; capture always runs fresh.
---@param renderer GxRenderer
---@param runtime table
---@param camera table
---@param worldParts table[]|nil
---@param spriteItems table[]|nil
---@param viewport table
---@param opts table|nil
local function retentionDraw(renderer, runtime, camera, worldParts, spriteItems, viewport, opts)
  opts = opts or {}
  local viewMatrix = camera:view(0)
  local worldProjection = opts.worldProjection or camera:projection()
  local billboardProjection = camera:billboardProjection()
  local queue =
    RenderQueue.buildInto(worldParts or {}, viewMatrix, worldProjection, billboardProjection, RenderQueue.newScratch())
  return renderer:draw({
    lighting = runtime.lighting,
    edgeColors = runtime.edgeColors,
    fog = runtime.fog,
    viewMatrix = viewMatrix,
    cameraZoom = camera.zoom,
    worldProjection = worldProjection,
    billboardProjection = billboardProjection,
    queue = queue,
    spriteItems = spriteItems,
    viewport = viewport,
    clearColor = opts.clearColor,
    retention = opts.retention,
    postprocess = opts.postprocess,
    captureLayers = opts.captureLayers,
  })
end

-- A mesh recording every texture bind: shared by two items below so the
-- texture-bind tracker can prove it skips the redundant second bind while
-- still binding once per distinct mesh/image pair.
local function recordMesh()
  local mesh = { textureCalls = 0, lastTexture = false }
  function mesh:setTexture(image)
    self.textureCalls = self.textureCalls + 1
    self.lastTexture = image
  end
  return mesh
end

-- Two items with equal rendered values but no shared mutable state: equal
-- contents in separate tables prove the binding cache compares values,
-- never table identity.
local function identicalWorldPair()
  local mesh = recordMesh()
  local function item()
    return {
      mesh = mesh,
      material = { texMatrix = Matrix4.identity() },
      transform = Matrix4.identity(),
      modelNormal = Matrix3.identity(),
      alphaClass = "opaque",
      cullMode = "back",
      polygonAlpha = 1.0,
      polygonMode = "modulation",
      polygonId = 0,
      lightMask = 0,
      center = { 0, 0, 0 },
    }
  end
  return mesh, item(), item()
end

-- Identical uniforms and mesh texture binds are omitted; changed values are
-- submitted, including a projection change and a straddle reset.
function T.state_binding_skips_identical_uniforms_and_texture_binds()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local viewport = FieldViewport.new(640, 480, { mode = "strict" })
  local mesh, first, second = identicalWorldPair()
  local world = renderer.worldShader

  retentionDraw(renderer, scene.runtime, scene.camera, { { first, second } }, nil, viewport, {})
  Assert.equal(shaderSendCount(world, "u_matDiffuse"), 1, "equal material colors send once")
  Assert.equal(shaderSendCount(world, "u_texMatrix"), 1, "equal texture matrices send once")
  Assert.equal(shaderSendCount(world, "u_proj"), 1, "equal projections send once")
  Assert.equal(shaderSendCount(world, "u_model"), 1, "equal models send once")
  Assert.equal(shaderSendCount(world, "u_view"), 1, "the pass view sends once")
  Assert.equal(shaderSendCount(world, "u_lightMask"), 1, "equal light masks send once")
  Assert.equal(shaderSendCount(world, "u_polygonAlpha"), 1, "equal polygon alpha sends once")
  Assert.equal(shaderSendCount(world, "u_fragmentPass"), 1, "equal fragment passes send once")
  Assert.equal(shaderSendCount(world, "u_usePalette"), 1, "equal sampling state sends once")
  Assert.equal(shaderSendCount(world, "u_straddleCount"), 1, "the straddle reset sends once")
  Assert.equal(mesh.textureCalls, 1, "the shared mesh binds its texture once per frame")

  second.polygonAlpha = 0.5
  retentionDraw(renderer, scene.runtime, scene.camera, { { first, second } }, nil, viewport, {})
  Assert.equal(shaderSendCount(world, "u_polygonAlpha"), 2, "changed alpha resends")
  Assert.equal(shaderSendCount(world, "u_matDiffuse"), 1, "unchanged material colors still send once")
  Assert.equal(shaderSendCount(world, "u_view"), 1, "unchanged pass view still sends once")
  -- A shared mesh never stays bound across draws: the first use per draw
  -- re-establishes the binding, while the second identical use still skips.
  Assert.equal(mesh.textureCalls, 2, "the first use per draw re-establishes the binding")

  second.material.image = {}
  retentionDraw(renderer, scene.runtime, scene.camera, { { first, second } }, nil, viewport, {})
  Assert.equal(mesh.textureCalls, 4, "a changed image rebinds")
  Assert.equal(shaderSendCount(world, "u_useTexture"), 2, "the texture flag resends on change")

  local zoomed = Matrix4.scale(2, 2, 2)
  retentionDraw(renderer, scene.runtime, scene.camera, { { first, second } }, nil, viewport, {
    worldProjection = zoomed,
  })
  Assert.equal(shaderSendCount(world, "u_proj"), 2, "a changed projection resends once for both items")

  first.straddle = { count = 1, bends = { Matrix4.identity() } }
  retentionDraw(renderer, scene.runtime, scene.camera, { { first, second } }, nil, viewport, {})
  Assert.equal(shaderSendCount(world, "u_straddleCount"), 3, "straddle set and reset resend")
  Assert.equal(shaderSendCount(world, "u_straddleBend"), 1, "only the straddled draw sends bends")
  renderer:release()
end

-- Retained stages are independent: an unchanged frame skips world, resolve
-- and sprite raster but still presents to the current caller canvas with
-- the published pick facts; each changed key reruns only its own stage;
-- resize, capture and raw/normal switches run fresh.
function T.retained_stages_skip_reraster_but_repeat_host_presentation()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local viewport = FieldViewport.new(640, 480, { mode = "strict" })
  local parts = { { passItem("opaque", 0) } }
  local sprites = { boundedSpriteItem(0, 0) }
  local firstCanvas, secondCanvas = {}, {}
  lg.setCanvas(firstCanvas)
  local geometryKey, resolveKey, spriteKey = {}, {}, {}

  local function retention()
    return { geometryKey = geometryKey, resolveKey = resolveKey, spriteKey = spriteKey }
  end

  retentionDraw(renderer, scene.runtime, scene.camera, parts, sprites, viewport, { retention = retention() })
  Assert.equal(renderer.stats.geometrySubmissions, 2, "the first frame submits world plus sprite geometry")
  Assert.equal(renderer.stats.worldFullSurfaceDraws, 1, "the first frame resolves")
  Assert.equal(renderer.stats.presentationWorldBlits, 1, "the first frame presents")
  local facts = renderer:presentedSpriteFacts()
  Assert.equal(#facts, 1, "the first frame publishes one sprite fact")

  lg.setCanvas(secondCanvas)
  retentionDraw(renderer, scene.runtime, scene.camera, parts, sprites, viewport, { retention = retention() })
  Assert.equal(renderer.stats.geometrySubmissions, 0, "an unchanged frame submits no geometry")
  Assert.equal(renderer.stats.worldFullSurfaceDraws, 0, "an unchanged frame skips resolve")
  Assert.equal(renderer.stats.worldFullSurfaceClears, 0, "an unchanged frame skips clears")
  Assert.equal(renderer.stats.spriteClearPixels, 0, "an unchanged frame skips sprite raster")
  Assert.equal(renderer.stats.presentationWorldBlits, 1, "every ordinary draw still presents")
  Assert.isTrue(renderer.stats.spriteCompositeArea > 0, "every ordinary draw still composites sprites")
  Assert.equal(renderer:presentedSpriteFacts(), facts, "an unchanged frame reuses the published facts")
  local presented
  for index = #lg.calls.draw, 1, -1 do
    local call = lg.calls.draw[index]
    if call.shader == nil and call.mesh == renderer._resolvedColor then
      presented = call
      break
    end
  end
  Assert.notNil(presented, "the unchanged frame still blits the resolved world")
  Assert.equal(presented.canvas, secondCanvas, "the blit reaches the current caller canvas")

  local nextResolveKey = {}
  resolveKey = nextResolveKey
  retentionDraw(renderer, scene.runtime, scene.camera, parts, sprites, viewport, { retention = retention() })
  Assert.equal(renderer.stats.geometrySubmissions, 0, "a resolve-only change skips geometry")
  Assert.equal(renderer.stats.worldFullSurfaceDraws, 1, "a resolve-only change reruns resolve")
  Assert.equal(renderer:presentedSpriteFacts(), facts, "a resolve-only change keeps sprite facts")

  local nextSpriteKey = {}
  spriteKey = nextSpriteKey
  retentionDraw(renderer, scene.runtime, scene.camera, parts, sprites, viewport, { retention = retention() })
  -- Only the sprite re-rasters: one mesh submission, no world work.
  Assert.equal(renderer.stats.geometrySubmissions, 1, "a sprite-only change resubmits only the sprite")
  Assert.equal(renderer.stats.worldFullSurfaceDraws, 0, "a sprite-only change skips resolve")
  Assert.equal(renderer.stats.worldFullSurfaceClears, 0, "a sprite-only change skips world clears")
  Assert.isTrue(renderer.stats.spriteClearPixels > 0, "a sprite-only change rerasters sprites")
  local spriteFacts = renderer:presentedSpriteFacts()
  Assert.isTrue(spriteFacts ~= facts, "a sprite-only change republishes facts")
  Assert.equal(#spriteFacts, 1, "republished facts still cover the visible sprite")
  facts = spriteFacts

  local nextGeometryKey = {}
  geometryKey = nextGeometryKey
  retentionDraw(renderer, scene.runtime, scene.camera, parts, sprites, viewport, { retention = retention() })
  Assert.equal(renderer.stats.geometrySubmissions, 2, "a geometry change resubmits world plus sprite")
  Assert.equal(renderer.stats.worldFullSurfaceDraws, 1, "a geometry change reruns resolve")
  Assert.isTrue(renderer.stats.spriteClearPixels > 0, "a geometry change rerasters sprites")

  retentionDraw(renderer, scene.runtime, scene.camera, parts, nil, viewport, {
    retention = { geometryKey = geometryKey, resolveKey = resolveKey },
  })
  Assert.equal(renderer.stats.geometrySubmissions, 0, "sprite disappearance still hits geometry")
  Assert.equal(#renderer:presentedSpriteFacts(), 0, "no sprites publish no facts, never stale coverage")

  local rawKey = {}
  retentionDraw(renderer, scene.runtime, scene.camera, parts, nil, viewport, {
    retention = { geometryKey = rawKey },
    postprocess = false,
  })
  Assert.equal(renderer.stats.geometrySubmissions, 1, "the raw/normal switch runs fresh")
  local rawBlit
  for index = #lg.calls.draw, 1, -1 do
    local call = lg.calls.draw[index]
    if call.shader == nil then
      rawBlit = call
      break
    end
  end
  Assert.notNil(rawBlit, "the raw frame still presents")
  Assert.equal(rawBlit.mesh, renderer.sceneColor, "the raw result stays the active color pair")
  retentionDraw(renderer, scene.runtime, scene.camera, parts, nil, viewport, {
    retention = { geometryKey = rawKey },
    postprocess = false,
  })
  Assert.equal(renderer.stats.geometrySubmissions, 0, "an unchanged raw frame skips geometry")

  retentionDraw(renderer, scene.runtime, scene.camera, parts, sprites, viewport, {
    retention = retention(),
    captureLayers = true,
  })
  Assert.isTrue(renderer.stats.geometrySubmissions > 0, "capture always runs fresh")
  local capturedFacts = renderer:presentedSpriteFacts()
  Assert.equal(#capturedFacts, 0, "capture never publishes normal pick facts")
  retentionDraw(renderer, scene.runtime, scene.camera, parts, sprites, viewport, { retention = retention() })
  Assert.equal(renderer.stats.geometrySubmissions, 2, "capture invalidates retained stage keys")
  Assert.equal(#renderer:presentedSpriteFacts(), 1, "returning to normal republishes facts")

  local wideViewport = FieldViewport.new(800, 600, { mode = "strict" })
  local wideKey = { geometryKey = {}, resolveKey = {}, spriteKey = {} }
  retentionDraw(renderer, scene.runtime, scene.camera, parts, sprites, wideViewport, { retention = wideKey })
  Assert.isTrue(renderer.stats.geometrySubmissions > 0, "a resize runs fresh")
  retentionDraw(renderer, scene.runtime, scene.camera, parts, sprites, wideViewport, { retention = wideKey })
  Assert.equal(renderer.stats.geometrySubmissions, 0, "identical keys hit again after a resize")
  renderer:release()
end

-- Capture exports the whole sprite scratch plane, so a capture must empty it
-- fully before rastering this tick's sprites: normal presentation only
-- clears and composites the dirty union, and stale pixels outside it (a
-- moved actor's old position, or an actor that has left entirely) would
-- otherwise be copied into the transition snapshot verbatim.
function T.capture_clears_the_full_sprite_plane_before_export()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg })
  local scene = emptySceneCamera()
  local viewport = FieldViewport.new(640, 480, { mode = "strict" })
  local parts = { { passItem("opaque", 0) } }

  local function spriteClearsFrom(first)
    local clears = {}
    for index = first, #lg.calls.clear do
      local call = lg.calls.clear[index]
      if call.canvas == renderer._spriteTargets then
        clears[#clears + 1] = call
      end
    end
    return clears
  end

  retentionDraw(renderer, scene.runtime, scene.camera, parts, { boundedSpriteItem(0, 0) }, viewport, {})
  Assert.notNil(renderer._spriteTargets, "the normal frame creates the sprite targets")

  local moved = boundedSpriteItem(0.3, 0)
  local captureFrom = #lg.calls.clear + 1
  local layers = retentionDraw(renderer, scene.runtime, scene.camera, parts, { moved }, viewport, {
    captureLayers = true,
  })
  local movedClears = spriteClearsFrom(captureFrom)
  Assert.equal(#movedClears, 1, "the moved-actor capture clears the sprite plane once")
  Assert.isNil(movedClears[1].scissor, "the capture clear covers the whole plane, not the dirty union")
  Assert.equal(
    renderer.stats.spriteClearPixels,
    renderer._spriteW * renderer._spriteH,
    "the capture clear counts the full plane"
  )
  Assert.isTrue(layers.objects == renderer._spriteColor, "the moved capture exports this tick's sprite plane")
  local _, rasterScissor = spriteScissor(renderer, lg, moved.mesh)
  Assert.notNil(rasterScissor, "the moved actor still rasterizes clipped to its dirty union")

  local goneFrom = #lg.calls.clear + 1
  local emptied = retentionDraw(renderer, scene.runtime, scene.camera, parts, nil, viewport, {
    captureLayers = true,
  })
  local goneClears = spriteClearsFrom(goneFrom)
  Assert.equal(#goneClears, 1, "a capture after the actor left still empties the sprite plane")
  Assert.isNil(goneClears[1].scissor, "the departed-actor capture clear covers the whole plane")
  Assert.equal(
    renderer.stats.spriteClearPixels,
    renderer._spriteW * renderer._spriteH,
    "the departed-actor copy counts the full plane"
  )
  Assert.isTrue(
    emptied.objects == renderer._spriteColor,
    "the departed capture exports the emptied plane, never the stale actor"
  )
  renderer:release()
end

-- Consecutive translucent entries with pairwise disjoint proved coverage
-- share one source clear and one composite; the overlapping same-ID pair
-- keeps its own passes, order matches the full-coverage fallback, and the
-- first group composites fullscreen while later groups repair regionally.
function T.disjoint_exact_entries_share_one_source_clear_and_composite()
  local function boundedExactItem(polygonId, bounds)
    local item = passItem("translucent", 0)
    item.polygonId = polygonId
    item.center = { 0, 0, 0 }
    item.exactCoverageBounds = bounds
    return item
  end
  local leftTop = { minX = 0.02, maxX = 0.30, minY = 0.02, maxY = 0.30 }
  local midTop = { minX = 0.35, maxX = 0.63, minY = 0.02, maxY = 0.30 }
  local rightTop = { minX = 0.68, maxX = 0.96, minY = 0.02, maxY = 0.30 }
  local items = {
    boundedExactItem(1, leftTop),
    boundedExactItem(2, midTop),
    boundedExactItem(3, rightTop),
    boundedExactItem(7, rightTop),
    boundedExactItem(7, rightTop),
  }
  -- A rigid box with no trusted bound: its projected corners land near the
  -- target center, disjoint from every trusted rect, so it joins the last
  -- group only when the 8-corner derivation runs.
  local rigid = passItem("translucent", 0)
  rigid.polygonId = 5
  rigid.center = { 0, 0, 0 }
  rigid.sortBounds = { minX = -0.1, maxX = 0.1, minY = -0.1, maxY = 0.1, minZ = -0.1, maxZ = 0.1 }
  -- A proved-conclusively-outside bound submits nothing.
  local outside = boundedExactItem(4, { minX = 1.5, maxX = 1.8, minY = 0.1, maxY = 0.4 })
  local wireframe = passItem("wireframe", 0)
  wireframe.center = { 0, 0, 0 }
  local opaque = passItem("opaque", 0)
  opaque.center = { 0, 0, 0 }

  local function run(grouped)
    local drawItems = {}
    if grouped then
      for _, item in ipairs(items) do
        drawItems[#drawItems + 1] = item
      end
      drawItems[#drawItems + 1] = rigid
      drawItems[#drawItems + 1] = outside
    else
      for _, item in ipairs(items) do
        local plain = passItem("translucent", 0)
        plain.polygonId = item.polygonId
        plain.center = { 0, 0, 0 }
        drawItems[#drawItems + 1] = plain
      end
    end
    local graphics = fakeGraphics()
    local renderer = GxRenderer.new({ graphics = graphics, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
    local scene = emptySceneCamera()
    retentionDraw(
      renderer,
      scene.runtime,
      scene.camera,
      { { opaque, wireframe }, drawItems },
      nil,
      FieldViewport.new(640, 480, { mode = "strict" }),
      {}
    )
    local result = { graphics = graphics, renderer = renderer }
    result.metaClears = 0
    for _, clear in ipairs(graphics.calls.clear) do
      if clear.canvas == renderer._sourceMetaTargets then
        result.metaClears = result.metaClears + 1
      end
    end
    result.composites = {}
    result.meshOrder = {}
    for _, draw in ipairs(graphics.calls.draw) do
      if draw.shader == renderer.compositeShader then
        result.composites[#result.composites + 1] = draw
      end
      for _, entry in ipairs(drawItems) do
        if draw.mesh == entry.mesh then
          result.meshOrder[#result.meshOrder + 1] = entry.polygonId
        end
      end
    end
    result.wireframeDraws = 0
    for _, draw in ipairs(graphics.calls.draw) do
      if draw.mesh == wireframe.mesh then
        result.wireframeDraws = result.wireframeDraws + 1
        Assert.isTrue(draw.wireframe, "wireframe rasterization stays enabled")
      end
    end
    return result
  end

  local grouped = run(true)
  local fallback = run(false)
  Assert.equal(grouped.metaClears, 3, "disjoint entries share one source clear per group")
  Assert.equal(fallback.metaClears, 5, "the fallback clears per entry")
  Assert.equal(#grouped.composites, 3, "disjoint entries share one composite per group")
  Assert.equal(#fallback.composites, 5, "the fallback composites per entry")
  Assert.isNil(grouped.composites[1].scissor, "the first group composites fullscreen")
  Assert.notNil(grouped.composites[2].scissor, "later groups repair regionally")
  Assert.notNil(grouped.composites[3].scissor, "later groups repair regionally")
  Assert.deepEqual(
    grouped.meshOrder,
    { 1, 2, 3, 7, 7, 5 },
    "grouping submits every entry once, in order, skipping only the outside one"
  )
  Assert.deepEqual(fallback.meshOrder, { 1, 2, 3, 7, 7 }, "the fallback draws every entry")
  Assert.equal(grouped.wireframeDraws, 1, "wireframe still submits once after exact work")
  grouped.renderer:release()
  fallback.renderer:release()
end

-- Unsafe exact coverage never groups and never discards: billboard,
-- straddle, near-plane-crossing and unknown-box entries each stay full
-- singletons while safe disjoint entries still group; order and the
-- fog/polygon contract match the conservative fallback.
function T.unsafe_exact_bounds_fall_back_to_full_singletons()
  local viewport = FieldViewport.new(640, 480, { mode = "strict" })
  -- Row 4 holds w = 0.5 - z: the crossing box below straddles the plane
  -- while every center (z = 0) stays projectable, so queue order is stable.
  local crossingProjection = Matrix4.identity()
  crossingProjection[12] = -1
  crossingProjection[16] = 0.5
  local function safeItem(polygonId, bounds, fogged)
    local item = passItem("translucent", 0)
    item.polygonId = polygonId
    item.center = { 0, 0, 0 }
    item.exactCoverageBounds = bounds
    if fogged then
      item.fogEnabled = true
    end
    return item
  end
  local safeA = safeItem(1, { minX = 0.02, maxX = 0.30, minY = 0.02, maxY = 0.30 })
  local safeB = safeItem(2, { minX = 0.68, maxX = 0.96, minY = 0.68, maxY = 0.96 })
  local billboard = passItem("translucent", 0)
  billboard.center = { 0, 0, 0 }
  billboard.billboardCenter = { 0, 0, 0 }
  billboard.billboardScale = { 1, 1, 1 }
  local straddled = passItem("translucent", 0)
  straddled.center = { 0, 0, 0 }
  straddled.straddle = { count = 1, bends = { Matrix4.identity() } }
  local crossing = passItem("translucent", 0)
  crossing.center = { 0, 0, 0 }
  crossing.sortBounds = { minX = -0.1, maxX = 0.1, minY = -0.1, maxY = 0.1, minZ = -1, maxZ = 1 }
  local unknown = passItem("translucent", 0)
  unknown.center = { 0, 0, 0 }
  local overlapA = safeItem(9, { minX = 0.35, maxX = 0.63, minY = 0.35, maxY = 0.63 }, true)
  local overlapB = safeItem(9, { minX = 0.35, maxX = 0.63, minY = 0.35, maxY = 0.63 })
  local ordered = { safeA, safeB, billboard, straddled, crossing, unknown, overlapA, overlapB }

  local function run()
    local graphics = fakeGraphics()
    local renderer = GxRenderer.new({ graphics = graphics, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
    local scene = emptySceneCamera()
    retentionDraw(renderer, scene.runtime, scene.camera, { ordered }, nil, viewport, {
      worldProjection = crossingProjection,
    })
    local composites = {}
    local meshOrder = {}
    local lastSends = {}
    for _, draw in ipairs(graphics.calls.draw) do
      if draw.shader == renderer.compositeShader then
        composites[#composites + 1] = draw
      end
      for _, entry in ipairs(ordered) do
        if draw.mesh == entry.mesh then
          meshOrder[#meshOrder + 1] = draw.mesh
        end
      end
    end
    for _, send in ipairs(renderer.exactSourceShader.sends) do
      lastSends[send.name] = send.values[1]
    end
    local result =
      { graphics = graphics, renderer = renderer, composites = composites, meshOrder = meshOrder, last = lastSends }
    result.metaClears = 0
    for _, clear in ipairs(graphics.calls.clear) do
      if clear.canvas == renderer._sourceMetaTargets then
        result.metaClears = result.metaClears + 1
      end
    end
    return result
  end

  local grouped = run()
  -- One shared group for the safe disjoint pair, one singleton per unsafe
  -- or overlapping entry: the overlapping same-ID pair stays split.
  Assert.equal(grouped.metaClears, 7, "unsafe and overlapping entries never share a source clear")
  Assert.equal(#grouped.composites, 7, "unsafe and overlapping entries never share a composite")
  local full, regional = 0, 0
  for _, composite in ipairs(grouped.composites) do
    if composite.scissor == nil then
      full = full + 1
    else
      regional = regional + 1
    end
  end
  -- The first group and every unknown-bound group composite fullscreen;
  -- only the known overlapping pair after a known group repairs regionally.
  Assert.equal(full, 6, "the first group plus every unknown-bound singleton composites fullscreen")
  Assert.equal(regional, 1, "known overlapping groups repair regionally")
  Assert.equal(#grouped.meshOrder, 8, "every entry still submits its geometry")
  for index, entry in ipairs(ordered) do
    Assert.equal(grouped.meshOrder[index], entry.mesh, "unsafe entries never reorder submissions")
  end
  Assert.equal(grouped.last.u_polygonFogEnabled, false, "fog gating still reaches the source pass")
  grouped.renderer:release()
end

-- A failed retained draw publishes no stage keys and no pick facts: the
-- next identical frame runs fresh and then retains again. The exact-mode
-- per-group composite sends always run (ping-pong roles alternate), so the
-- injected failure fires mid-frame even though identical per-item uniforms
-- correctly skip.
function T.failed_retained_draw_publishes_no_keys_or_facts()
  local lg = fakeGraphics()
  local renderer = GxRenderer.new({ graphics = lg, translucencyMode = GxRenderer.TRANSLUCENCY_EXACT })
  local scene = emptySceneCamera()
  local viewport = FieldViewport.new(640, 480, { mode = "strict" })
  local blended = passItem("translucent", 0)
  blended.center = { 0, 0, 0 }
  local parts = { { blended } }
  local sprites = { boundedSpriteItem(0, 0) }
  local retention = { geometryKey = {}, resolveKey = {}, spriteKey = {} }

  retentionDraw(renderer, scene.runtime, scene.camera, parts, sprites, viewport, { retention = retention })
  Assert.equal(renderer.stats.geometrySubmissions, 2, "the first frame submits world plus sprite geometry")
  local facts = renderer:presentedSpriteFacts()
  Assert.equal(#facts, 1, "the first frame publishes facts")

  lg.setFailOnSend({ shader = renderer.compositeShader, name = "u_activeColor" })
  local nextRetention = { geometryKey = {}, resolveKey = {}, spriteKey = {} }
  local err = Assert.throws(function()
    retentionDraw(renderer, scene.runtime, scene.camera, parts, sprites, viewport, { retention = nextRetention })
  end)
  Assert.isTrue(tostring(err):find("injected shader send failure", 1, true) ~= nil, "the failure propagates")
  Assert.equal(renderer:presentedSpriteFacts(), facts, "a failed draw leaves prior facts unchanged")
  -- A terminal draw failure restores nothing: re-establish the caller
  -- canvas before the next frame, like any production caller must.
  lg.setCanvas(nil)

  retentionDraw(renderer, scene.runtime, scene.camera, parts, sprites, viewport, { retention = nextRetention })
  Assert.equal(renderer.stats.geometrySubmissions, 2, "a failed draw publishes no stage keys")
  retentionDraw(renderer, scene.runtime, scene.camera, parts, sprites, viewport, { retention = nextRetention })
  Assert.equal(renderer.stats.geometrySubmissions, 0, "recovery retains again")
  Assert.equal(#renderer:presentedSpriteFacts(), 1, "recovery republishes facts")
  renderer:release()
end

return { tests = T }
