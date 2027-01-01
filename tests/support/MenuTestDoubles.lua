-- Shared doubles for menu consumers, so new menus stop hand-building
-- the same fakes. `graphics()` is a recording love.graphics subset
-- (dot-called like the real namespace) whose quads satisfy the
-- PreparedMenuVisual companion checks; `imagePool()` mirrors the
-- MenuImageScope pool contract (request/poll/acquire/cancel/release,
-- lease image/width/height/path) with true-once release;
-- `fontRenderer()` mirrors the borrowed-font contract PreparedMenuText
-- reads (fontDef/lineWidth/prepareLineQuads, plus palette draws);
-- `measurement()` is the minimal valid DisplayContext measurement the
-- application presentation session accepts. Bad arguments assert;
-- recorded calls are read back through the introspection surfaces.

local ScreenTopology = require("libs.ui.src.ScreenTopology")

local MenuTestDoubles = {}

---@param value unknown
---@param what string
local function assertFiniteNumber(value, what)
  assert(
    type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge,
    what .. " is a finite number"
  )
end

---@param value unknown
---@param what string
local function assertPositiveInteger(value, what)
  assert(
    type(value) == "number" and value % 1 == 0 and value >= 1 and value < math.huge,
    what .. " is a positive integer"
  )
end

---@param path unknown
---@param what string
local function assertPath(path, what)
  assert(type(path) == "string" and path ~= "", what .. " path is a non-empty string")
end

-- Recording graphics namespace. Methods are plain dot-called fields
-- like love.graphics; introspection is `calls(name)` (the list of
-- packed argument tables, in call order), `count(name)`, and
-- `reset()`, which clears every log and restores default state.
-- Created quads are also listed on `.quads` by identity.
---@return table graphics
function MenuTestDoubles.graphics()
  ---@type table<string, table[]>
  local logs = {}
  local quads = {}
  local color = { 1, 1, 1, 1 }
  local shader = nil
  local depth = 0

  ---@param name string
  ---@param call table
  ---@return table call
  local function record(name, call)
    local list = logs[name]
    if list == nil then
      list = {}
      logs[name] = list
    end
    list[#list + 1] = call
    return call
  end

  ---@param ... unknown
  ---@return table packed arguments with `_n` arg count (trailing nils included)
  local function pack(...)
    local call = { ... }
    call._n = select("#", ...)
    return call
  end

  local graphics = {
    quads = quads,
  }

  ---@param r number
  ---@param g number
  ---@param b number
  ---@param a number?
  function graphics.setColor(r, g, b, a)
    assertFiniteNumber(r, "setColor red")
    assertFiniteNumber(g, "setColor green")
    assertFiniteNumber(b, "setColor blue")
    if a ~= nil then
      assertFiniteNumber(a, "setColor alpha")
    end
    record("setColor", pack(r, g, b, a))
    color = { r, g, b, a or 1 }
  end

  ---@return number red
  ---@return number green
  ---@return number blue
  ---@return number alpha
  function graphics.getColor()
    record("getColor", pack())
    return color[1], color[2], color[3], color[4]
  end

  ---@param nextShader table?
  function graphics.setShader(nextShader)
    assert(nextShader == nil or type(nextShader) == "table", "setShader takes a shader table or nil")
    record("setShader", pack(nextShader))
    shader = nextShader
  end

  ---@return table?
  function graphics.getShader()
    record("getShader", pack())
    return shader
  end

  ---@param source string
  ---@return table shader
  function graphics.newShader(source)
    assert(type(source) == "string" and source ~= "", "newShader takes a shader source string")
    record("newShader", pack(source))
    local fakeShader = {
      source = source,
      sends = {},
      released = false,
      releaseCount = 0,
    }
    ---@param first unknown shader when colon-called, else the uniform name
    ---@param second unknown uniform name when colon-called, else the value
    ---@param third unknown uniform value when colon-called
    function fakeShader.send(first, second, third)
      local name, value = first, second
      if first == fakeShader then
        name, value = second, third
      end
      assert(type(name) == "string", "shader sends name a uniform")
      fakeShader.sends[#fakeShader.sends + 1] = { name = name, value = value }
    end
    ---@return boolean
    function fakeShader.hasUniform()
      return false
    end
    function fakeShader.release()
      fakeShader.released = true
      fakeShader.releaseCount = fakeShader.releaseCount + 1
    end
    return fakeShader
  end

  ---@param x number
  ---@param y number
  ---@param w number
  ---@param h number
  ---@param imgW number
  ---@param imgH number
  ---@return table quad
  function graphics.newQuad(x, y, w, h, imgW, imgH)
    assertFiniteNumber(x, "newQuad x")
    assertFiniteNumber(y, "newQuad y")
    assertFiniteNumber(w, "newQuad width")
    assertFiniteNumber(h, "newQuad height")
    assertFiniteNumber(imgW, "newQuad texture width")
    assertFiniteNumber(imgH, "newQuad texture height")
    assert(w > 0 and h > 0, "newQuad width and height are positive")
    assert(imgW > 0 and imgH > 0, "newQuad texture dimensions are positive")
    record("newQuad", pack(x, y, w, h, imgW, imgH))
    local quad = {
      x = x,
      y = y,
      w = w,
      h = h,
      imgW = imgW,
      imgH = imgH,
      releaseCount = 0,
      released = false,
    }
    ---@return number
    ---@return number
    ---@return number
    ---@return number
    function quad.getViewport()
      return x, y, w, h
    end
    ---@return number
    ---@return number
    function quad.getTextureDimensions()
      return imgW, imgH
    end
    function quad.release()
      quad.released = true
      quad.releaseCount = quad.releaseCount + 1
    end
    quads[#quads + 1] = quad
    return quad
  end

  ---@param ... unknown draw arguments, recorded verbatim
  function graphics.draw(...)
    record("draw", pack(...))
  end

  ---@param mode string
  ---@param x number
  ---@param y number
  ---@param w number
  ---@param h number
  ---@param ... unknown corner radii etc., recorded verbatim
  function graphics.rectangle(mode, x, y, w, h, ...)
    assert(type(mode) == "string" and mode ~= "", "rectangle takes a mode string")
    assertFiniteNumber(x, "rectangle x")
    assertFiniteNumber(y, "rectangle y")
    assertFiniteNumber(w, "rectangle width")
    assertFiniteNumber(h, "rectangle height")
    record("rectangle", pack(mode, x, y, w, h, ...))
  end

  ---@param x number
  ---@param y number
  ---@param w number
  ---@param h number
  function graphics.intersectScissor(x, y, w, h)
    assertFiniteNumber(x, "intersectScissor x")
    assertFiniteNumber(y, "intersectScissor y")
    assertFiniteNumber(w, "intersectScissor width")
    assertFiniteNumber(h, "intersectScissor height")
    record("intersectScissor", pack(x, y, w, h))
  end

  ---@param mode string?
  function graphics.push(mode)
    assert(mode == nil or mode == "all" or mode == "transform", "push takes no mode, 'all', or 'transform'")
    record("push", pack(mode))
    depth = depth + 1
  end

  function graphics.pop()
    assert(depth > 0, "pop balances an earlier push")
    record("pop", pack())
    depth = depth - 1
  end

  ---@param x number
  ---@param y number
  function graphics.translate(x, y)
    assertFiniteNumber(x, "translate x")
    assertFiniteNumber(y, "translate y")
    record("translate", pack(x, y))
  end

  ---@param x number
  ---@param y number?
  function graphics.scale(x, y)
    assertFiniteNumber(x, "scale x")
    if y ~= nil then
      assertFiniteNumber(y, "scale y")
    end
    record("scale", pack(x, y))
  end

  function graphics.origin()
    record("origin", pack())
  end

  ---@param name unknown method name (a leading self is tolerated)
  ---@param maybeName unknown method name when colon-called
  ---@return table[] call argument tables in call order
  function graphics.calls(name, maybeName)
    local methodName = maybeName or name
    assert(type(methodName) == "string", "calls names a graphics method")
    return logs[methodName] or {}
  end

  ---@param name unknown method name (a leading self is tolerated)
  ---@param maybeName unknown method name when colon-called
  ---@return integer
  function graphics.count(name, maybeName)
    local methodName = maybeName or name
    assert(type(methodName) == "string", "count names a graphics method")
    local list = logs[methodName]
    return list and #list or 0
  end

  ---@param self unknown tolerated leading self when colon-called
  function graphics.reset(self)
    if self ~= graphics and self ~= nil then
      assert(false, "reset takes no arguments")
    end
    for _, list in pairs(logs) do
      for index = #list, 1, -1 do
        list[index] = nil
      end
    end
    for index = #quads, 1, -1 do
      quads[index] = nil
    end
    color = { 1, 1, 1, 1 }
    shader = nil
    depth = 0
  end

  return graphics
end

-- Fake pool for the MenuImageScope contract. `sizes` optionally maps
-- paths to `{ width = ..., height = ... }`; unregistered paths use
-- 256x192. Introspection lists live on the pool: `.requests`
-- (`{ path, sampler, priority, token }` per request), `.leases`
-- (every acquired lease), `.released` (successfully released leases,
-- first release only), and `.cancelled` (dropped tokens).
---@class MenuTestDoubles.Pool
---@field requests table[]
---@field leases table[]
---@field released table[]
---@field cancelled table[]
---@field _sizes table<string, { width: integer, height: integer }>
---@field _byToken table<table, { state: string, token: table }>
---@field _fail table<string, string>
---@field _nextId integer
local Pool = {}
Pool.__index = Pool

---@param width integer
---@param height integer
---@return { width: integer, height: integer }
local function checkedSize(width, height)
  assertPositiveInteger(width, "image width")
  assertPositiveInteger(height, "image height")
  return { width = width, height = height }
end

---@param width integer
---@param height integer
---@return table image
local function fakePoolImage(width, height)
  local image = {
    filters = {},
    released = false,
    releaseCount = 0,
  }
  ---@param min string
  ---@param mag string
  function image.setFilter(_self, min, mag)
    image.filters[#image.filters + 1] = { min = min, mag = mag }
  end
  ---@param horizontal string
  ---@param vertical string
  function image.setWrap(_self, horizontal, vertical)
    image.wrap = { horizontal = horizontal, vertical = vertical }
  end
  ---@return integer
  function image.getWidth()
    return width
  end
  ---@return integer
  function image.getHeight()
    return height
  end
  ---@return integer
  ---@return integer
  function image.getDimensions()
    return width, height
  end
  function image.release()
    image.released = true
    image.releaseCount = image.releaseCount + 1
  end
  return image
end

---@param sizes {[string]: { width: integer, height: integer }?}?
---@return MenuTestDoubles.Pool
function MenuTestDoubles.imagePool(sizes)
  assert(sizes == nil or type(sizes) == "table", "image pool sizes are a path-to-size map")
  local registered = {}
  if sizes ~= nil then
    for path, size in pairs(sizes) do
      assertPath(path, "registered image")
      assert(type(size) == "table", "registered size for " .. path .. " is a record")
      registered[path] = checkedSize(size.width, size.height)
    end
  end
  return setmetatable({
    requests = {},
    leases = {},
    released = {},
    cancelled = {},
    _sizes = registered,
    _byToken = {},
    _fail = {},
    _nextId = 0,
  }, Pool)
end

---@param self MenuTestDoubles.Pool
---@param path string
---@param width integer
---@param height integer
function Pool:register(path, width, height)
  assertPath(path, "registered image")
  self._sizes[path] = checkedSize(width, height)
end

---@param self MenuTestDoubles.Pool
---@param path string
---@param message string? failure message, or nil to clear the failure
function Pool:failPath(path, message)
  assertPath(path, "failed image")
  if message ~= nil then
    assert(type(message) == "string" and message ~= "", "a configured failure carries a message")
    self._fail[path] = message
  else
    self._fail[path] = nil
  end
end

---@param self MenuTestDoubles.Pool
---@param path string
---@param sampler table<string, string>
---@param priority string?
---@return table token
function Pool:request(path, sampler, priority)
  assertPath(path, "requested image")
  assert(
    type(sampler) == "table" and type(sampler.wrapX) == "string" and type(sampler.wrapY) == "string",
    "image requests carry an immutable sampler"
  )
  assert(priority == nil or type(priority) == "string", "image request priority is a string")
  self._nextId = self._nextId + 1
  local token = {
    id = self._nextId,
    path = path,
    sampler = sampler,
    priority = priority or "demand",
  }
  self._byToken[token] = { state = "staged", token = token }
  self.requests[#self.requests + 1] = { path = path, sampler = sampler, priority = token.priority, token = token }
  return token
end

---@param self MenuTestDoubles.Pool
---@param token table
---@return { state: string, token: table }
local function stagedRecord(self, token)
  local record = self._byToken[token]
  assert(record ~= nil, "unknown or consumed image token")
  return record
end

---@param self MenuTestDoubles.Pool
---@param token table
---@return string status "ready" or "failed"
---@return string? failure message when failed
function Pool:poll(token)
  local record = stagedRecord(self, token)
  assert(record.state == "staged", "polling a settled image token is rejected")
  local message = self._fail[token.path]
  if message ~= nil then
    record.state = "failed"
    return "failed", message
  end
  return "ready"
end

---@param self MenuTestDoubles.Pool
---@param token table
---@return table lease
function Pool:acquire(token)
  local record = stagedRecord(self, token)
  assert(record.state == "staged", "image request is not ready: " .. record.state)
  self._byToken[token] = nil
  local size = self._sizes[token.path] or { width = 256, height = 192 }
  local lease = {
    image = fakePoolImage(size.width, size.height),
    width = size.width,
    height = size.height,
    path = token.path,
    kind = "rgba8",
    sampler = token.sampler,
    _pool = self,
    _released = false,
  }
  self.leases[#self.leases + 1] = lease
  return lease
end

---@param self MenuTestDoubles.Pool
---@param token table
---@return boolean
function Pool:cancel(token)
  if self._byToken[token] == nil then
    return false
  end
  self._byToken[token] = nil
  self.cancelled[#self.cancelled + 1] = token
  return true
end

---@param self MenuTestDoubles.Pool
---@param lease table
---@return boolean true on the first release, false on repeat
function Pool:release(lease)
  assert(type(lease) == "table" and lease._pool == self, "image lease belongs to another pool")
  if lease._released then
    return false
  end
  lease._released = true
  self.released[#self.released + 1] = lease
  return true
end

-- Fake borrowed font renderer. Default charmap is printable ASCII
-- (codes 1..95) unless `opts.charmap` supplies one; glyphs carry
-- `opts.advance` (default 8). Prepared and palette-drawn lines are
-- recorded on `.preparedLines` and `.drawnLines`.
---@param opts { advance: number?, lineHeight: integer?, letterSpacing: number?, charmap: table<string, integer>? }?
---@return table font
function MenuTestDoubles.fontRenderer(opts)
  assert(opts == nil or type(opts) == "table", "font options are a record")
  if opts ~= nil then
    for key in pairs(opts) do
      assert(
        key == "advance" or key == "lineHeight" or key == "letterSpacing" or key == "charmap",
        "unknown font option " .. tostring(key)
      )
    end
  end
  local options = opts or {}
  local advance = options.advance or 8
  if options.advance ~= nil then
    assertFiniteNumber(advance, "glyph advance")
    assert(advance > 0, "glyph advance is positive")
  end
  local lineHeight = options.lineHeight or 16
  if options.lineHeight ~= nil then
    assertPositiveInteger(lineHeight, "font line height")
  end
  local letterSpacing = options.letterSpacing or 0
  if options.letterSpacing ~= nil then
    assertFiniteNumber(letterSpacing, "font letter spacing")
  end

  ---@type table<string, integer>
  local charmap = {}
  if options.charmap ~= nil then
    assert(type(options.charmap) == "table", "font charmap is a record")
    for char, code in pairs(options.charmap) do
      assert(type(char) == "string" and char ~= "", "charmap keys are characters")
      assertPositiveInteger(code, "charmap code for " .. char)
      charmap[char] = code
    end
  else
    for codepoint = 32, 126 do
      charmap[string.char(codepoint)] = codepoint - 31
    end
  end
  ---@type table<integer, { advance: number }>
  local glyphs = {}
  for _, code in pairs(charmap) do
    glyphs[code] = { advance = advance }
  end

  local font = {
    fontDef = {
      glyphs = glyphs,
      charmap = charmap,
      letterSpacing = letterSpacing,
      lineHeight = lineHeight,
    },
    preparedLines = {},
    drawnLines = {},
    released = false,
  }

  ---@param tokens table[]
  ---@return number width
  function font.lineWidth(_self, tokens)
    assert(type(tokens) == "table", "lineWidth takes token records")
    local width = 0
    for _, token in ipairs(tokens) do
      assert(type(token) == "table", "lineWidth takes token records")
      if token.kind == "glyph" then
        local glyph = glyphs[token.code]
        assert(glyph ~= nil, "lineWidth has no glyph for code " .. tostring(token.code))
        width = width + glyph.advance + letterSpacing
      end
    end
    return width
  end

  ---@param tokens table[]
  ---@return boolean
  function font.prepareLineQuads(_self, tokens)
    assert(type(tokens) == "table", "prepareLineQuads takes token records")
    font.preparedLines[#font.preparedLines + 1] = tokens
    return true
  end

  ---@param tokens table[]
  ---@param x number
  ---@param y number
  ---@param palette table?
  ---@return boolean
  function font.drawLineWithPalette(_self, tokens, x, y, palette)
    assert(type(tokens) == "table", "drawLineWithPalette takes token records")
    assertFiniteNumber(x, "drawLineWithPalette x")
    assertFiniteNumber(y, "drawLineWithPalette y")
    assert(palette == nil or type(palette) == "table", "drawLineWithPalette palette is a table")
    font.drawnLines[#font.drawnLines + 1] = { tokens = tokens, x = x, y = y, palette = palette }
    return true
  end

  function font.release()
    font.released = true
  end

  return font
end

-- Minimal valid host measurement: one world touch surface filling
-- the window, as the presentation fixtures build it. Shallow
-- overrides may set `width`, `height`, `pixelRatio`, `signature`,
-- `topology` (used as-is instead of building one), `touch`, `role`,
-- or `id`; the surface rectangle follows width/height unless a
-- topology override replaces it. Unknown overrides assert.
---@param overrides { width: number?, height: number?, pixelRatio: number?, signature: string?, topology: table?, touch: boolean?, role: string?, id: string? }?
---@return table measurement
function MenuTestDoubles.measurement(overrides)
  assert(overrides == nil or type(overrides) == "table", "measurement overrides are a record")
  if overrides ~= nil then
    for key in pairs(overrides) do
      assert(
        key == "width"
          or key == "height"
          or key == "pixelRatio"
          or key == "signature"
          or key == "topology"
          or key == "touch"
          or key == "role"
          or key == "id",
        "unknown measurement override " .. tostring(key)
      )
    end
  end
  local options = overrides or {}
  local width = options.width or 256
  local height = options.height or 192
  if options.width ~= nil then
    assertFiniteNumber(width, "measurement width")
    assert(width > 0, "measurement width is positive")
  end
  if options.height ~= nil then
    assertFiniteNumber(height, "measurement height")
    assert(height > 0, "measurement height is positive")
  end
  local pixelRatio = options.pixelRatio or 1
  if options.pixelRatio ~= nil then
    assertFiniteNumber(pixelRatio, "measurement pixel ratio")
    assert(pixelRatio > 0, "measurement pixel ratio is positive")
  end
  if options.signature ~= nil then
    assert(type(options.signature) == "string" and options.signature ~= "", "measurement signature is a string")
  end
  if options.touch ~= nil then
    assert(type(options.touch) == "boolean", "measurement touch flag is a boolean")
  end
  if options.id ~= nil then
    assert(type(options.id) == "string" and options.id ~= "", "measurement surface id is a string")
  end
  if options.role ~= nil then
    assert(options.role == "world" or options.role == "auxiliary", "measurement surface role is world or auxiliary")
  end
  if options.topology ~= nil then
    assert(
      type(options.topology) == "table" and type(options.topology.surfaces) == "table",
      "measurement topology carries surfaces"
    )
  end

  local topology = options.topology
    or ScreenTopology.oneDisplay({
      id = options.id or "main",
      rect = { x = 0, y = 0, width = width, height = height },
      role = options.role or "world",
      touch = options.touch == true,
    })
  return {
    width = width,
    height = height,
    topology = topology,
    pixelRatio = pixelRatio,
    signature = options.signature or ("stub:" .. width .. "x" .. height),
  }
end

return MenuTestDoubles
