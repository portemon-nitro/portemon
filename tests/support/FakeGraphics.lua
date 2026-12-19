-- Shared fake LÖVE graphics namespace for the renderer unit suites. Tracks
-- created images and their release calls, records every draw (with its quad,
-- position, and the color at draw time), the transform stack (translate/
-- scale) and primitive calls (rectangle/polygon/print) as separate lists (plus
-- a detailed `rectangles` record for callers that need the exact mode/rect/
-- color), created shaders (with every `send` call recorded), tracks the
-- transform-stack depth, and holds a full settable state the renderers must
-- restore exactly. Per-draw and per-intersect canvas attribution lives in
-- the parallel `drawCanvases`/`scissorCanvases` logs so the shared records
-- keep their exact shape. failOnQuadCall/failOnDrawCall/failOnImageCall/
-- failOnShaderCall make the Nth construction/draw/image/shader call raise;
-- imageSizes supplies the created image dimensions in creation order. The
-- suites assert exactly the record shapes this helper produces; the real
-- love.graphics object is never touched.

---@alias FakeGraphics.ScissorRect { [1]: number, [2]: number, [3]: number, [4]: number }
---@class FakeGraphics: love.graphics
---@field images table[]
---@field canvases table[]
---@field draws table[]
---@field drawCanvases table[] one boxed `{ canvas = ... }` entry per draw, parallel to draws; boxing keeps alignment when the bound canvas is nil
---@field scissorCanvases table[] one boxed `{ canvas = ... }` entry per intersect call, parallel to scissorIntersections
---@field transforms table[]
---@field primitives string[]
---@field rectangles table[]
---@field shaders table[]
---@field meshes table[]
---@field blendModes table[]
---@field scissorIntersections table[]
---@field pushDepth fun(): integer
---@field newImage fun(data?: table): table
---@field getLineWidth fun(): number
---@field setLineWidth fun(width: number)
local FakeGraphics = {}

-- opts.canvas/shader/blendMode/... seed the settable state so tests can
-- verify exact restoration after a draw. The returned table is structurally
-- a love.graphics subset plus the recording fields; call sites pass it as
-- the renderers' injectable graphics namespace.
---@param opts? { canvas?: any, shader?: any, blendMode?: any, blendAlpha?: any, depthMode?: any, depthWrite?: boolean, wireframe?: boolean, cullMode?: any, color?: number[], scissor?: FakeGraphics.ScissorRect, lineWidth?: number, imageSizes?: table[], failOnCanvasCall?: integer, failOnQuadCall?: integer, failOnDrawCall?: integer, failOnImageCall?: integer, failOnShaderCall?: integer, shaderReturnsNil?: boolean }
---@return FakeGraphics
function FakeGraphics.new(opts)
  opts = opts or {}
  local images = {}
  local canvases = {}
  local shaders = {}
  local meshes = {}
  local blendModes = {}
  local canvasCalls, imageCalls, quadCalls, drawCalls, shaderCalls = 0, 0, 0, 0, 0
  local pushDepth = 0
  local draws = {}
  local drawCanvases = {}
  local scissorCanvases = {}
  local transforms = {}
  local primitives = {}
  local rectangles = {}
  local scissorIntersections = {}
  -- Current logical-to-target transform tracked alongside the recording
  -- lists so transformPoint maps like the real driver; push/pop save and
  -- restore it exactly as the graphics state stack does.
  local currentTransform = { tx = 0, ty = 0, sx = 1, sy = 1 }
  local transformStack = {}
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
    lineWidth = opts.lineWidth or 1,
  }
  return {
    images = images,
    canvases = canvases,
    shaders = shaders,
    meshes = meshes,
    draws = draws,
    drawCanvases = drawCanvases,
    scissorCanvases = scissorCanvases,
    blendModes = blendModes,
    transforms = transforms,
    primitives = primitives,
    rectangles = rectangles,
    scissorIntersections = scissorIntersections,
    pushDepth = function()
      return pushDepth
    end,
    newShader = function(source)
      shaderCalls = shaderCalls + 1
      if opts.failOnShaderCall == shaderCalls then
        error("injected newShader failure")
      end
      if opts.shaderReturnsNil then
        return nil
      end
      local shader = { source = source, released = false, sends = {} }
      shader.send = function(_, name, value)
        -- Like Shader:send, numeric uniform arrays are copied at send
        -- time, so callers may reuse their uniform vectors.
        if type(value) == "table" and type(value[1]) == "number" then
          local copy = {}
          for index, component in ipairs(value) do
            copy[index] = component
          end
          value = copy
        end
        shader.sends[#shader.sends + 1] = { name = name, value = value }
      end
      shader.release = function()
        shader.released = true
      end
      shaders[#shaders + 1] = shader
      return shader
    end,
    newMesh = function(format, vertices, drawMode, usage)
      local mesh = {
        format = format,
        vertices = vertices,
        drawMode = drawMode,
        usage = usage,
        released = false,
        releaseCount = 0,
      }
      function mesh:setVertices(nextVertices)
        self.vertices = nextVertices
      end
      function mesh:setTexture(texture)
        self.texture = texture
      end
      function mesh:release()
        self.released = true
        self.releaseCount = self.releaseCount + 1
      end
      meshes[#meshes + 1] = mesh
      return mesh
    end,
    newImage = function()
      imageCalls = imageCalls + 1
      if opts.failOnImageCall == imageCalls then
        error("injected newImage failure")
      end
      local size = opts.imageSizes and opts.imageSizes[#images + 1] or { 16, 16 }
      local image
      image = {
        released = false,
        releaseCount = 0,
        filters = {},
        setFilter = function(_, min, mag)
          image.filters[#image.filters + 1] = { min = min, mag = mag }
        end,
        replacePixels = function(_, data)
          image.replacedPixels = data
        end,
        setWrap = function(_, horizontal, vertical)
          image.wrap = { horizontal, vertical }
        end,
        getWidth = function()
          return size[1]
        end,
        getHeight = function()
          return size[2]
        end,
        getDimensions = function()
          return size[1], size[2]
        end,
      }
      image.release = function()
        image.released = true
        image.releaseCount = image.releaseCount + 1
      end
      images[#images + 1] = image
      return image
    end,
    newCanvas = function(width, height)
      canvasCalls = canvasCalls + 1
      if opts.failOnCanvasCall == canvasCalls then
        error("injected newCanvas failure")
      end
      local canvas = {
        width = width,
        height = height,
        filters = {},
        released = false,
        releaseCount = 0,
      }
      canvas.setFilter = function(_, min, mag)
        canvas.filters[#canvas.filters + 1] = { min = min, mag = mag }
      end
      canvas.setWrap = function(_, horizontal, vertical)
        canvas.wrap = { horizontal = horizontal, vertical = vertical }
      end
      canvas.getWidth = function()
        return canvas.width
      end
      canvas.getHeight = function()
        return canvas.height
      end
      canvas.release = function()
        canvas.released = true
        canvas.releaseCount = canvas.releaseCount + 1
      end
      canvases[#canvases + 1] = canvas
      return canvas
    end,
    newQuad = function(x, y, w, h, imgW, imgH)
      quadCalls = quadCalls + 1
      if opts.failOnQuadCall == quadCalls then
        error("injected newQuad failure")
      end
      -- The data fields keep the recorded construction arguments;
      -- the real Quad queries ride the metatable, like the real
      -- object's methods, so field iteration sees only the record.
      local quad = { x = x, y = y, w = w, h = h, imgW = imgW, imgH = imgH }
      return setmetatable(quad, {
        __index = {
          getViewport = function(self)
            return self.x, self.y, self.w, self.h
          end,
          getTextureDimensions = function(self)
            return self.imgW, self.imgH
          end,
        },
      })
    end,
    -- push("all") saves the full borrowed state like the real driver;
    -- a bare push() saves only the transform, matching the two stack
    -- modes scopes use.
    push = function(mode)
      pushDepth = pushDepth + 1
      local entry = {
        tx = currentTransform.tx,
        ty = currentTransform.ty,
        sx = currentTransform.sx,
        sy = currentTransform.sy,
      }
      if mode == "all" then
        entry.savedState = {
          canvas = state.canvas,
          shader = state.shader,
          blendMode = state.blendMode,
          blendAlpha = state.blendAlpha,
          depthMode = state.depthMode,
          depthWrite = state.depthWrite,
          wireframe = state.wireframe,
          cullMode = state.cullMode,
          color = { state.color[1], state.color[2], state.color[3], state.color[4] },
          scissor = state.scissor and { state.scissor[1], state.scissor[2], state.scissor[3], state.scissor[4] } or nil,
          lineWidth = state.lineWidth,
        }
      end
      transformStack[#transformStack + 1] = entry
    end,
    pop = function()
      pushDepth = pushDepth - 1
      local saved = transformStack[#transformStack]
      transformStack[#transformStack] = nil
      if saved ~= nil then
        currentTransform = { tx = saved.tx, ty = saved.ty, sx = saved.sx, sy = saved.sy }
        if saved.savedState ~= nil then
          local restored = saved.savedState
          state.canvas = restored.canvas
          state.shader = restored.shader
          state.blendMode = restored.blendMode
          state.blendAlpha = restored.blendAlpha
          state.depthMode = restored.depthMode
          state.depthWrite = restored.depthWrite
          state.wireframe = restored.wireframe
          state.cullMode = restored.cullMode
          state.color = restored.color
          state.scissor = restored.scissor
          state.lineWidth = restored.lineWidth
        end
      end
    end,
    origin = function()
      currentTransform = { tx = 0, ty = 0, sx = 1, sy = 1 }
    end,
    transformPoint = function(x, y)
      return currentTransform.tx + currentTransform.sx * x, currentTransform.ty + currentTransform.sy * y
    end,
    translate = function(x, y)
      transforms[#transforms + 1] = { "translate", x, y }
      currentTransform.tx = currentTransform.tx + currentTransform.sx * x
      currentTransform.ty = currentTransform.ty + currentTransform.sy * y
    end,
    scale = function(x, y)
      transforms[#transforms + 1] = { "scale", x, y }
      currentTransform.sx = currentTransform.sx * x
      currentTransform.sy = currentTransform.sy * (y == nil and x or y)
    end,
    setColor = function(r, g, b, a)
      state.color = { r, g, b, a }
    end,
    clear = function() end,
    getColor = function()
      return state.color[1], state.color[2], state.color[3], state.color[4]
    end,
    draw = function(image, quad, x, y, rotation, sx, sy, ox, oy)
      drawCalls = drawCalls + 1
      if type(quad) == "number" then
        quad, x, y, rotation, sx, sy, ox, oy = nil, quad, x, y, rotation, sx or rotation, sy, ox
      end
      local record = {
        kind = "draw",
        image = image,
        quad = quad,
        x = x,
        y = y,
        rotation = rotation,
        sx = sx,
        sy = sy,
        ox = ox,
        oy = oy,
        color = state.color,
      }
      if type(image) == "table" and image.drawMode ~= nil then
        record.meshTexture = image.texture
        record.meshVertices = image.vertices
      end
      draws[#draws + 1] = record
      -- Attribution goes to the parallel boxed log, never into the shared
      -- record: the box (never nil itself) keeps the log aligned with
      -- draws even when the bound canvas is nil, which a bare `nil`
      -- append could not do.
      drawCanvases[#drawCanvases + 1] = { canvas = state.canvas }
      if opts.failOnDrawCall == drawCalls then
        error("injected draw failure")
      end
    end,
    rectangle = function(mode, x, y, w, h, rx, ry)
      primitives[#primitives + 1] = "rectangle"
      rectangles[#rectangles + 1] = {
        mode = mode,
        x = x,
        y = y,
        w = w,
        h = h,
        rx = rx,
        ry = ry,
        color = { state.color[1], state.color[2], state.color[3], state.color[4] },
        lineWidth = state.lineWidth,
      }
    end,
    getLineWidth = function()
      return state.lineWidth
    end,
    setLineWidth = function(width)
      state.lineWidth = width
    end,
    polygon = function()
      primitives[#primitives + 1] = "polygon"
    end,
    print = function()
      primitives[#primitives + 1] = "print"
    end,
    getCanvas = function()
      return state.canvas
    end,
    setCanvas = function(canvas)
      state.canvas = canvas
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
      blendModes[#blendModes + 1] = { mode, alpha }
    end,
    getDepthMode = function()
      return state.depthMode, state.depthWrite
    end,
    setDepthMode = function(mode, write)
      state.depthMode, state.depthWrite = mode, write
    end,
    isWireframe = function()
      return state.wireframe
    end,
    setWireframe = function(wireframe)
      state.wireframe = wireframe
    end,
    getMeshCullMode = function()
      return state.cullMode
    end,
    setMeshCullMode = function(mode)
      state.cullMode = mode
    end,
    getStencilTest = function()
      return state.stencilMode or "always", state.stencilValue or 0
    end,
    setStencilTest = function(mode, value)
      state.stencilMode, state.stencilValue = mode, value
    end,
    getScissor = function()
      if not state.scissor then
        return nil
      end
      return state.scissor[1], state.scissor[2], state.scissor[3], state.scissor[4]
    end,
    setScissor = function(x, y, w, h)
      if x == nil then
        state.scissor = nil
      else
        state.scissor = { x, y, w, h }
      end
    end,
    intersectScissor = function(x, y, w, h)
      local effective = { x, y, w, h }
      if state.scissor then
        local current = state.scissor
        ---@cast current FakeGraphics.ScissorRect
        local currentX = current[1]
        local currentY = current[2]
        local right = math.min(currentX + current[3], x + w)
        local bottom = math.min(currentY + current[4], y + h)
        effective = {
          math.max(currentX, x),
          math.max(currentY, y),
          math.max(0, right - math.max(currentX, x)),
          math.max(0, bottom - math.max(currentY, y)),
        }
      end
      scissorIntersections[#scissorIntersections + 1] = {
        requested = { x, y, w, h },
        effective = effective,
      }
      scissorCanvases[#scissorCanvases + 1] = { canvas = state.canvas }
      state.scissor = effective
    end,
  }
end

return FakeGraphics
