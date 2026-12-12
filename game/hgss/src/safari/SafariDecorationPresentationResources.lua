-- The lazy field-owned Safari decoration preparation leaf: one
-- finite image demand set (the overlay-108 arrangement closure) and
-- the renderer over borrowed owners. At most one active per-open
-- lease exists; preparation advances the shared semantic demand and
-- one scoped pooled image candidate without blocking, and release
-- returns every borrowed image exactly once. Borrowed fonts, window
-- renderer, image pool, filesystem, and derived request service are
-- never released here. The renderer port lives beside the lease
-- because it is built over the candidate's prepared visuals.

local FieldRenderer = require("libs.hgss.src.presentation.FieldRenderer")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local Matrix4 = require("libs.math.src.Matrix4")
local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuPainter = require("libs.hgss.src.ui.MenuPainter")
local MenuSurface = require("libs.ui.src.MenuSurface")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")
local SafariDecorationCache = require("libs.assets.src.SafariDecorationCache")
local SafariObjectModelCache = require("libs.assets.src.SafariObjectModelCache")
local SafariObjectModels = require("libs.hgss.src.presentation.SafariObjectModels")

-- The preview's neutral lighting environment: the retail model
-- view stores the time-of-day fact but draws under the GX default
-- lights with fog off; one white key record over a mid ambient
-- reproduces that unlit-by-band presentation for every object.
local PREVIEW_ENVIRONMENT = (function()
  local function slot(enabled)
    return {
      enabled = enabled,
      colorRgb555 = 0x7FFF,
      vectorFx12 = { 0, 2896, 2896 },
    }
  end
  local fogTable = {}
  for index = 1, 32 do
    fogTable[index] = 0
  end
  local edgeColors = {}
  for index = 0, 7 do
    edgeColors[index] = 0
  end
  return {
    lighting = {
      records = {
        {
          endHalfSeconds = 0,
          lights = { slot(true), slot(true), slot(false), slot(false) },
          diffuseRgb555 = 0x7FFF,
          ambientRgb555 = 0x3DEF,
          specularRgb555 = 0,
          emissionRgb555 = 0,
        },
      },
    },
    edgeColors = edgeColors,
    fog = { enabled = false, color = 0, offset = 0, slope = 0, alpha = 0, table = fogTable },
  }
end)()

-- Native refusal messages by controller error kind (bank 430 ids
-- four through seven in source result order).
local ERROR_MESSAGES = {
  noSpace = 4,
  notOnLand = 5,
  notByWater = 6,
  areaFull = 7,
}

---@param record table<string, unknown>
---@return integer width
---@return integer height
local function recordDims(record)
  local width = assert(record.width, "manifest images carry their width")
  local height = assert(record.height, "manifest images carry their height")
  return width, --[[@as integer]]
    height --[[@as integer]]
end

---@class SafariDecorationPreview
---@field _set table<string, unknown> realized object-model set (pool owner)
---@field _renderer table<string, unknown> shared scene renderer
---@field _canvas love.Canvas native-size model target, created at preparation
---@field _manifestCamera table<string, unknown> authored camera facts
---@field _realizations table<string, table<string, unknown>> per-model preview instances
---@field _released boolean
local Preview = {}
Preview.__index = Preview

---@class SafariDecorationRenderer
---@field _manifest table<string, unknown> borrowed semantic manifest
---@field _prepared table<string, table<string, unknown>> path-keyed prepared visuals
---@field _text0 table<string, unknown> borrowed Font0 renderer
---@field _preview SafariDecorationPreview?
---@field _manifestCamera table<string, unknown>?
---@field _released boolean
local Renderer = {}
Renderer.__index = Renderer

---@param graphics love.graphics
---@param prepared table<string, unknown>
---@param x number
---@param y number
local function drawAt(graphics, prepared, x, y)
  if prepared ~= nil then
    PreparedMenuVisual.drawPrepared(graphics, prepared, { x = x, y = y })
  end
end

---@param self SafariDecorationRenderer
---@param graphics love.graphics
---@param path string
---@param x number
---@param y number
function Renderer:_drawImage(graphics, path, x, y)
  drawAt(graphics, self._prepared[path], x, y)
end

---@param graphics love.graphics
---@param prepared table<string, unknown>
---@param x number
---@param y number
---@param width number
---@param height number
local function drawCursorAt(graphics, prepared, x, y, width, height)
  if prepared == nil then
    return
  end
  graphics.setColor(1, 1, 1, 0.35)
  graphics.rectangle("fill", x, y, width, height)
  graphics.setColor(1, 1, 1, 1)
end

---@param self SafariDecorationRenderer
---@param tokens table<string, unknown>?
---@param x number
---@param y number
function Renderer:_drawTokens(tokens, x, y)
  if tokens == nil then
    return
  end
  self._text0:drawLine(tokens, x, y)
end

---@param self SafariDecorationRenderer
---@param messageId integer
---@param x number
---@param y number
function Renderer:_drawMessage(messageId, x, y)
  self:_drawTokens(self._manifest.messages[messageId], x, y)
end

-- The selected object's name and description windows, its page
-- readout, and the back label, printed from the bank-430 tokens.
---@param self SafariDecorationRenderer
---@param view table<string, unknown> controller view
function Renderer:_drawSubTexts(view)
  local selectedId = view.selectedObjectId
  if type(selectedId) == "number" then
    self:_drawMessage(14 + selectedId, 72, 52)
    self:_drawMessage(38 + selectedId, 16, 150)
  end
  self:_drawMessage(8, 200, 174)
  self._text0:drawText(tostring(view.page + 1) .. "/" .. tostring(view.numPages), 104, 172)
  if view.stage == "message" and view.error ~= nil then
    local messageId = ERROR_MESSAGES[view.error]
    if messageId ~= nil then
      self:_drawMessage(messageId, 16, 132)
    end
  end
  if view.stage == "confirmPlace" and type(selectedId) == "number" then
    self:_drawMessage(0, 16, 12)
  end
end

---@param self SafariDecorationRenderer
---@param graphics love.graphics
---@param view table<string, unknown> committed screen status
---@param plan table<string, unknown> published application plan
function Renderer:drawPair(graphics, view, plan)
  assert(not self._released, "a released decoration renderer draws nothing")
  local controllerView = assert(view.view, "decoration rendering reads the controller view")
  local stage = controllerView.stage
  local screens = self._manifest.screens
  for _, pane in ipairs(plan.panes or {}) do
    if pane.id == "main" then
      local backdrop = assert(screens.backdrop, "the manifest carries the model backdrop")
      local model = assert(screens.model, "the manifest carries the model screen")
      LogicalSurface.draw(graphics, pane.placement, function()
        self:_drawImage(graphics, backdrop.image, 0, 0)
        self:_drawImage(graphics, model.image, 0, 0)
        local preview = self._preview
        if
          preview ~= nil
          and type(controllerView.previewModelKey) == "string"
          and type(controllerView.previewCamera) == "table"
        then
          preview:draw(graphics, controllerView.previewModelKey, controllerView.previewCamera)
        end
      end)
    elseif pane.id == "sub" then
      local record = stage == "confirmPlace" and screens.confirm or screens.list
      record = assert(record, "the manifest carries the sub screen variant")
      LogicalSurface.draw(graphics, pane.placement, function()
        self:_drawImage(graphics, record.image, 0, 0)
        if stage == "selectObject" then
          local cursor = controllerView.cursorPos
          if cursor ~= nil and cursor >= 0 and cursor <= 5 then
            local column, row = cursor % 2, math.floor(cursor / 2)
            drawCursorAt(graphics, self._prepared[record.image], column * 128, 40 + row * 32, 128, 32)
          elseif cursor == 6 then
            drawCursorAt(graphics, self._prepared[record.image], 192, 168, 64, 24)
          end
        end
        self:_drawSubTexts(controllerView)
        local surface = type(plan.content) == "table" and plan.content.menuSurface or nil
        if surface ~= nil and MenuSurface.isPlan(surface) then
          MenuSurface.draw(surface, MenuPainter.new(graphics, {}))
        end
      end)
    end
  end
end

-- One prepared model realization per semantic key, built outside
-- paint; selection only picks among them and advances the picked
-- instance. The shared pool realizes meshes and textures once.
---@param self SafariDecorationPreview
---@param modelKey string
---@return table<string, unknown> realization
function Preview:_realization(modelKey)
  local realization = self._realizations[modelKey]
  if realization == nil then
    realization = SafariObjectModels.instantiate(self._set, modelKey)
    self._realizations[modelKey] = realization
  end
  return realization
end

-- The authored preview camera in runtime units: the manifest's
-- opening angle indices, field-of-view index, and clipping planes
-- converted once from native model units (16 per tile). The
-- per-object entry supplies distance and target; the eye follows
-- the retail camera formula (azimuth around Y, elevation from the
-- negated X angle).
---@param cameraFacts table<string, unknown>
---@param entry table<string, unknown>
---@return table<string, unknown> camera for the shared scene renderer
local function previewCamera(cameraFacts, entry)
  local angle = assert(cameraFacts.angle, "the preview camera carries its angle indices")
  local targetEntry = assert(entry.target, "preview camera entries carry their target")
  local unit = 1 / 16
  local distance = assert(entry.distance) * unit
  local angleX = assert(angle.x) * 2 * math.pi / 65536
  local angleY = assert(angle.y) * 2 * math.pi / 65536
  local horizontal = distance * math.cos(angleX)
  local target = {
    assert(targetEntry.x) * unit,
    assert(targetEntry.y) * unit,
    assert(targetEntry.z) * unit,
  }
  local eye = {
    target[1] + math.sin(angleY) * horizontal,
    target[2] + math.sin(-angleX) * distance,
    target[3] + math.cos(angleY) * horizontal,
  }
  local viewMatrix = Matrix4.lookAt(eye, target, { 0, 1, 0 })
  local fullFov = assert(cameraFacts.fov) * 4 * math.pi / 65536
  local near = assert(cameraFacts.near) * unit
  local far = assert(cameraFacts.far) * unit
  local projectionMatrix = Matrix4.perspective(fullFov, 256 / 192, near, far)
  local function cameraView()
    return viewMatrix
  end
  local function cameraProjection()
    return projectionMatrix
  end
  return {
    far = far,
    zoom = 1,
    view = cameraView,
    projection = cameraProjection,
    billboardProjection = cameraProjection,
  }
end

-- Paints the selected prepared model into the preview target under
-- the authored camera and blits it over the backdrop. Animation
-- advances here exactly once per presented frame, mirroring the
-- retail model view; no GPU object is created during paint (the
-- canvas, renderer, meshes, and instances all pre-exist).
---@param self SafariDecorationPreview
---@param graphics love.graphics
---@param modelKey string
---@param cameraEntry table<string, unknown>
function Preview:draw(graphics, modelKey, cameraEntry)
  assert(not self._released, "a released decoration preview draws nothing")
  local realization = self:_realization(modelKey)
  local items
  local instance = realization.instance
  if instance ~= nil then
    instance:updateFixed()
    instance:evaluatePose()
    items = instance:drawItems(assert(realization.renderMeshesById))
    for _, item in ipairs(items) do
      item.modelKey = modelKey
    end
  else
    items = assert(realization.staticItems)
  end
  local cameraFacts = assert(self._manifestCamera, "the preview borrows its authored camera facts")
  graphics.push("all")
  local callerCanvas = graphics.getCanvas()
  local ok, failure = pcall(function()
    graphics.setCanvas(self._canvas)
    graphics.setScissor()
    graphics.clear(0, 0, 0, 0)
    self._renderer:draw(PREVIEW_ENVIRONMENT, previewCamera(cameraFacts, cameraEntry), { items }, nil, {
      worldViewport = { x = 0, y = 0, width = 256, height = 192 },
      referenceFrame = { x = 0, y = 0, width = 256, height = 192 },
    }, 1)
    graphics.setCanvas(callerCanvas)
    graphics.setColor(1, 1, 1, 1)
    graphics.draw(self._canvas, 0, 0)
  end)
  graphics.pop()
  if not ok then
    error(failure, 0)
  end
end

function Preview:release()
  if self._released then
    return
  end
  self._released = true
  self._canvas:release()
  self._renderer:release()
  self._set.pool:release()
end

-- Realizes the whole compiled object closure on one pool and the
-- native-size preview target; called during lease preparation,
-- never during paint. imageAssets is the borrowed session image owner.
---@param opts { cacheFs: table<string, unknown>, imageAssets: table<string, unknown>?, manifestCamera: table<string, unknown> }
---@return SafariDecorationPreview
local function newPreview(opts)
  local cacheFs = assert(opts.cacheFs, "the decoration preview borrows the version cache")
  local imageAssets = assert(opts.imageAssets, "the decoration preview borrows the shared image owner")
  local manifest = SafariObjectModelCache.loadManifest(cacheFs)
  local set = SafariObjectModels.buildSet(cacheFs, imageAssets, manifest)
  local graphics = love.graphics
  local canvas = graphics.newCanvas(256, 192, { format = "rgba8", readable = true, dpiscale = 1 })
  canvas:setFilter("nearest", "nearest")
  return setmetatable({
    _set = set,
    _renderer = FieldRenderer.new({ clearColor = { 0, 0, 0, 0 }, graphics = graphics }),
    _canvas = canvas,
    _manifestCamera = assert(opts.manifestCamera, "the preview borrows its authored camera facts"),
    _realizations = {},
    _released = false,
  }, Preview)
end

function Renderer:release()
  if self._released then
    return
  end
  self._released = true
  local preview = self._preview
  self._preview = nil
  if preview ~= nil then
    preview:release()
  end
end

---@param opts table<string, unknown>
---@return SafariDecorationRenderer
local function newRenderer(opts)
  return setmetatable({
    _manifest = assert(opts.manifest, "the renderer borrows its manifest"),
    _prepared = assert(opts.prepared, "the renderer borrows its prepared visuals"),
    _text0 = assert(opts.text0, "the renderer borrows its Font0 renderer"),
    _preview = opts.preview,
    _released = false,
  }, Renderer)
end

---@class SafariDecorationPresentationResources
---@field _cacheFs table<string, unknown> borrowed version cache reader
---@field _graphics love.graphics? host graphics namespace
---@field _imagePool table<string, unknown> borrowed session image owner
---@field _modelImages table<string, unknown> borrowed session image owner behind preview models
---@field _modelCacheFs table<string, unknown> borrowed version cache reader over the object-model generation
---@field _derivedAssets table<string, unknown> borrowed semantic cache host
---@field _uiManifest table<string, unknown> borrowed field UI manifest
---@field _text0 table<string, unknown> borrowed Font0 renderer
---@field _text1 table<string, unknown> borrowed Font1 renderer
---@field _text4 table<string, unknown> borrowed Font4 renderer
---@field _window table<string, unknown> borrowed window renderer
---@field _lease table<string, unknown>? the one active per-open lease
---@field _released boolean
local SafariDecorationPresentationResources = {}
SafariDecorationPresentationResources.__index = SafariDecorationPresentationResources

---@param opts table<string, unknown>
---@return SafariDecorationPresentationResources
function SafariDecorationPresentationResources.new(opts)
  assert(type(opts) == "table", "decoration preparation requires its options")
  assert(opts.cacheFs and opts.cacheFs.read, "decoration preparation borrows the version cache")
  assert(type(opts.imagePool) == "table", "decoration preparation borrows the shared image owner")
  assert(type(opts.modelImages) == "table", "decoration preparation borrows the model image owner")
  assert(opts.modelCacheFs and opts.modelCacheFs.read, "decoration preparation borrows the model cache")
  assert(type(opts.derivedAssets) == "table", "decoration preparation borrows the semantic cache host")
  assert(type(opts.uiManifest) == "table", "decoration preparation borrows the field UI manifest")
  assert(type(opts.text0) == "table", "decoration preparation borrows the Font0 renderer")
  assert(type(opts.text1) == "table", "decoration preparation borrows the Font1 renderer")
  assert(type(opts.text4) == "table", "decoration preparation borrows the Font4 renderer")
  assert(type(opts.window) == "table", "decoration preparation borrows the window renderer")
  return setmetatable({
    _cacheFs = opts.cacheFs,
    _graphics = opts.graphics or (love and love.graphics) or nil,
    _imagePool = opts.imagePool,
    _modelImages = opts.modelImages,
    _modelCacheFs = opts.modelCacheFs,
    _derivedAssets = opts.derivedAssets,
    _uiManifest = opts.uiManifest,
    _text0 = opts.text0,
    _text1 = opts.text1,
    _text4 = opts.text4,
    _window = opts.window,
    _lease = nil,
    _released = false,
  }, SafariDecorationPresentationResources)
end

---@param lease table<string, unknown>
---@param field string owned renderer field to release and clear
---@return string? first cleanup failure
local function releaseOwned(lease, field)
  local owned = lease[field]
  if owned == nil then
    return nil
  end
  lease[field] = nil
  local ok, err = pcall(function()
    owned:release()
  end)
  if not ok then
    return tostring(err)
  end
  return nil
end

---@param self SafariDecorationPresentationResources
---@param lease table<string, unknown>
---@return string? first cleanup failure
function SafariDecorationPresentationResources:_releaseLeaseInterests(lease)
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  track(releaseOwned(lease, "_renderer"))
  track(releaseOwned(lease, "_preview"))
  local scope = lease._scope
  lease._scope = nil
  if scope ~= nil then
    local ok, failure = pcall(scope.release, scope)
    if not ok then
      track(tostring(failure))
    elseif failure ~= nil then
      track(tostring(failure))
    end
  end
  lease._manifest = nil
  lease._committed = nil
  return firstFailure
end

---@param self SafariDecorationPresentationResources
---@param lease table<string, unknown>
---@return string? first cleanup failure
function SafariDecorationPresentationResources:_discardLeaseInterests(lease)
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  track(releaseOwned(lease, "_renderer"))
  track(releaseOwned(lease, "_preview"))
  local scope = lease._scope
  if scope ~= nil then
    local ok, failure = pcall(scope.discard, scope)
    if not ok then
      track(tostring(failure))
    elseif failure ~= nil then
      track(tostring(failure))
    end
  end
  return firstFailure
end

---@param owner SafariDecorationPresentationResources
---@param lease table<string, unknown>
---@param primary string preparation failure that triggered cleanup
---@return table<string, unknown> failed outcome carrying both causes
local function failCleanup(owner, lease, primary)
  local cleanup = owner:_discardLeaseInterests(lease)
  if cleanup ~= nil then
    return { kind = "failed", error = primary .. "; release: " .. tostring(cleanup) }
  end
  return { kind = "failed", error = primary }
end

-- Maps every manifest image record by path.
---@param manifest table<string, unknown>
---@return table<string, table<string, unknown>>
local function imageRecordsByPath(manifest)
  local byPath = {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    if type(value.image) == "string" and value.width ~= nil then
      byPath[value.image] = value
      return
    end
    for _, child in pairs(value) do
      visit(child)
    end
  end
  visit(manifest)
  return byPath
end

---@param owner SafariDecorationPresentationResources
---@param lease table<string, unknown>
---@return table<string, unknown> preparation outcome
local function prepareLease(owner, lease)
  if lease._committed ~= nil then
    return { kind = "ready", assets = lease._committed }
  end
  local derived = owner._derivedAssets
  local request =
    assert(derived.requestSafariDecoration, "decoration preparation requests through the semantic cache host")
  local ready, failure = request("required")
  if failure ~= nil then
    return failCleanup(owner, lease, tostring(failure))
  end
  if ready ~= true then
    return { kind = "pending" }
  end
  -- The preview draws real compiled models, so the object-model
  -- closure prepares beside the decoration screens (the two jobs
  -- are one committed generation here, never a paint-time fetch).
  local requestModels = derived.requestSafariObjectModels
  assert(
    type(requestModels) == "function",
    "decoration preparation requests the object models through the semantic cache host"
  )
  local modelsReady, modelsFailure = requestModels("required")
  if modelsFailure ~= nil then
    return failCleanup(owner, lease, tostring(modelsFailure))
  end
  if modelsReady ~= true then
    return { kind = "pending" }
  end
  if lease._manifest == nil then
    local ok, manifest = pcall(SafariDecorationCache.loadManifest, owner._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return failCleanup(owner, lease, "safari decoration manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest
  end
  local manifest = assert(lease._manifest, "prepared leases resolve their manifest before commit")
  local paths = SafariDecorationCache.referencedPaths(manifest)
  local scope = assert(lease._scope, "a live decoration lease owns its image scope")
  local result = scope:prepare(paths, { remaining = 64 })
  if result.kind == "pending" then
    return { kind = "pending" }
  end
  if result.kind == "failed" then
    return { kind = "failed", error = assert(result.error, "a failed preparation names its cause") }
  end
  local candidate = assert(result.candidate, "a ready preparation carries its candidate")
  local rawImages = candidate.images

  local records = imageRecordsByPath(manifest)
  local images = {}
  for path, leaseImage in pairs(rawImages) do
    local record = records[path]
    local image = type(leaseImage) == "table" and leaseImage.image or leaseImage
    local width = record ~= nil and record.width or (type(leaseImage) == "table" and leaseImage.width or nil)
    local height = record ~= nil and record.height or (type(leaseImage) == "table" and leaseImage.height or nil)
    if width == nil or height == nil then
      local imageSource = image --[[@as table<string, unknown>]]
      local getWidth = imageSource.getWidth --[[@as (fun(self: table<string, unknown>): number)?]]
      local getHeight = imageSource.getHeight --[[@as (fun(self: table<string, unknown>): number)?]]
      if type(getWidth) == "function" and type(getHeight) == "function" then
        width = width or getWidth(imageSource)
        height = height or getHeight(imageSource)
      end
    end
    assert(
      type(width) == "number" and type(height) == "number",
      "prepared decoration images carry dimensions at " .. path
    )
    images[path] = { image = image, width = width, height = height }
  end

  local prepared = {}
  for path, record in pairs(records) do
    local width, height = recordDims(record)
    local visual = MenuVisual.visual({
      image = path,
      width = width,
      height = height,
      offsetX = record.offsetX or 0,
      offsetY = record.offsetY or 0,
    })
    prepared[path] = PreparedMenuVisual.prepare(images, visual)
  end

  if lease._preview == nil then
    lease._preview = newPreview({
      cacheFs = owner._modelCacheFs,
      imageAssets = owner._modelImages,
      manifestCamera = manifest.camera,
    })
  end
  local preview = assert(lease._preview, "prepared leases realize their model preview before commit")
  lease._preview = nil
  lease._renderer = newRenderer({
    manifest = manifest,
    prepared = prepared,
    text0 = owner._text0,
    preview = preview,
  })
  local committed = {
    manifest = manifest,
    images = images,
    text0 = owner._text0,
    text1 = owner._text1,
    text4 = owner._text4,
    window = owner._window,
    renderer = lease._renderer,
  }
  local retire = scope:adopt(candidate)
  lease._committed = committed
  local retirementFailure = retire()
  if retirementFailure ~= nil then
    return { kind = "ready", assets = committed, retirementError = retirementFailure }
  end
  return { kind = "ready", assets = committed }
end

-- Acquires the one active per-open lease: preparation resolves the
-- semantic demand, admits the finite decoration image union through
-- one scope, builds the renderer over those borrows, and commits one
-- whole asset bundle.
---@return table<string, unknown> lease with prepare/release
function SafariDecorationPresentationResources:acquire()
  assert(not self._released, "decoration preparation is released")
  assert(self._lease == nil, "one decoration lease owns the presented lifetime")
  local owner = self
  local lease = {
    _owner = owner,
    _released = false,
    _scope = MenuImageScope.new(self._imagePool),
    _manifest = nil,
    _preview = nil,
    _renderer = nil,
    _committed = nil,
  }
  function lease:prepare()
    if self._released then
      return { kind = "failed", error = "decoration lease is released" }
    end
    local ok, outcome = pcall(prepareLease, owner, self)
    if not ok then
      local cleanup = owner:_releaseLeaseInterests(self)
      if cleanup ~= nil then
        return { kind = "failed", error = tostring(outcome) .. "; release: " .. tostring(cleanup) }
      end
      return { kind = "failed", error = tostring(outcome) }
    end
    return outcome
  end
  ---@return string? first cleanup failure
  function lease:release()
    if self._released then
      return nil
    end
    self._released = true
    local failure = nil
    if not owner._released then
      failure = owner:_releaseLeaseInterests(self)
    end
    if owner._lease == self then
      owner._lease = nil
    end
    return failure
  end
  self._lease = lease
  return lease
end

-- Idempotent release of the field lifetime: invalidates the active
-- lease and returns every acquired image lease exactly once. Returns
-- the first cleanup failure, if any.
---@return string? first cleanup failure
function SafariDecorationPresentationResources:release()
  if self._released then
    return nil
  end
  self._released = true
  local lease = self._lease
  self._lease = nil
  if lease ~= nil then
    lease._released = true
    return self:_releaseLeaseInterests(lease)
  end
  return nil
end

return SafariDecorationPresentationResources
