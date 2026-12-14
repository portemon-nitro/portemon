-- The lazy field-owned Unown Report preparation leaf: one finite
-- image demand set (both panes and overlays, the book and arrow
-- clips, every form icon) plus the book renderer over borrowed
-- owners. At most one active per-open lease exists; preparation
-- advances the shared semantic demand and one scoped pooled image
-- candidate without blocking, and release returns every borrowed
-- image exactly once. Borrowed fonts, image pool, filesystem, and
-- derived request service are never released here.

local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")
local UnownReportCache = require("libs.assets.src.UnownReportCache")
local UnownReportSurface = require("game.hgss.src.alph.UnownReportSurface")

---@class UnownReportPresentationResources
---@field _cacheFs table<string, unknown> borrowed version cache reader
---@field _graphics love.graphics? host graphics namespace
---@field _imagePool table<string, unknown> borrowed session image owner
---@field _derivedAssets table<string, unknown> borrowed semantic cache host
---@field _text0 table<string, unknown> borrowed Font0 renderer
---@field _text3 table<string, unknown> borrowed Font3 renderer
---@field _text4 table<string, unknown> borrowed Font4 renderer
---@field _lease table<string, unknown>? the one active per-open lease
---@field _released boolean
local UnownReportPresentationResources = {}
UnownReportPresentationResources.__index = UnownReportPresentationResources

---@class UnownReportPresentationResources.Options
---@field cacheFs table<string, unknown> borrowed version cache reader
---@field graphics love.graphics? host graphics namespace
---@field imagePool table<string, unknown> borrowed session image owner
---@field derivedAssets table<string, unknown> borrowed semantic cache host
---@field text0 table<string, unknown> borrowed Font0 renderer
---@field text3 table<string, unknown> borrowed Font3 renderer
---@field text4 table<string, unknown> borrowed Font4 renderer

---@param opts UnownReportPresentationResources.Options
---@return UnownReportPresentationResources
function UnownReportPresentationResources.new(opts)
  assert(type(opts) == "table", "report preparation requires its options")
  assert(opts.cacheFs and opts.cacheFs.read, "report preparation borrows the version cache")
  assert(type(opts.imagePool) == "table", "report preparation borrows the shared image owner")
  assert(type(opts.derivedAssets) == "table", "report preparation borrows the semantic cache host")
  assert(type(opts.text0) == "table", "report preparation borrows the Font0 renderer")
  assert(type(opts.text3) == "table", "report preparation borrows the Font3 renderer")
  assert(type(opts.text4) == "table", "report preparation borrows the Font4 renderer")
  return setmetatable({
    _cacheFs = opts.cacheFs,
    _graphics = opts.graphics or (love and love.graphics) or nil,
    _imagePool = opts.imagePool,
    _derivedAssets = opts.derivedAssets,
    _text0 = opts.text0,
    _text3 = opts.text3,
    _text4 = opts.text4,
    _lease = nil,
    _released = false,
  }, UnownReportPresentationResources)
end

---@param lease table<string, unknown>
---@return string? first cleanup failure
local function releaseLeaseInterests(lease)
  local firstFailure = nil
  local renderer = lease._renderer
  lease._renderer = nil
  if renderer ~= nil then
    local ok, failure = pcall(renderer.release, renderer)
    if not ok then
      firstFailure = tostring(failure)
    elseif failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  local scope = lease._scope
  lease._scope = nil
  if scope ~= nil then
    local ok, failure = pcall(scope.release, scope)
    if not ok and firstFailure == nil then
      firstFailure = tostring(failure)
    elseif failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  lease._manifest = nil
  lease._committed = nil
  return firstFailure
end

---@param lease table<string, unknown>
---@return string? first cleanup failure
local function discardLeaseInterests(lease)
  local firstFailure = nil
  local renderer = lease._renderer
  lease._renderer = nil
  if renderer ~= nil then
    local ok, failure = pcall(renderer.release, renderer)
    if not ok then
      firstFailure = tostring(failure)
    end
  end
  local scope = lease._scope
  if scope ~= nil then
    local ok, failure = pcall(scope.discard, scope)
    if not ok then
      firstFailure = firstFailure or tostring(failure)
    elseif failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  return firstFailure
end

---@param lease table<string, unknown>
---@param primary string preparation failure that triggered cleanup
---@return table<string, unknown> failed outcome carrying both causes
local function failCleanup(lease, primary)
  local cleanup = discardLeaseInterests(lease)
  if cleanup ~= nil then
    return { kind = "failed", error = primary .. "; release: " .. tostring(cleanup) }
  end
  return { kind = "failed", error = primary }
end

-- The actual raster dimensions per manifest image path.
---@param manifest table<string, unknown>
---@return table<string, { width: integer, height: integer }>
local function imageDimensions(manifest)
  local dims = {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    if type(value.image) == "string" and type(value.width) == "number" and type(value.height) == "number" then
      local current = dims[value.image]
      if current == nil or value.width * value.height > current.width * current.height then
        dims[value.image] = { width = value.width, height = value.height }
      end
    end
    for _, child in pairs(value) do
      visit(child)
    end
  end
  visit(manifest)
  return dims
end

---@param owner UnownReportPresentationResources
---@param lease table<string, unknown>
---@return table<string, unknown> preparation outcome
local function prepareLease(owner, lease)
  if lease._committed ~= nil then
    return { kind = "ready", assets = lease._committed }
  end
  local derived = owner._derivedAssets
  local request = assert(derived.requestUnownReport, "report preparation requests through the semantic cache host")
  local ready, failure = request("required")
  if failure ~= nil then
    return failCleanup(lease, tostring(failure))
  end
  if ready ~= true then
    return { kind = "pending" }
  end
  if lease._manifest == nil then
    local ok, manifest = pcall(UnownReportCache.loadManifest, owner._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return failCleanup(lease, "unown report manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest
  end
  local manifest = assert(lease._manifest, "prepared leases resolve their manifest before commit")
  local paths = UnownReportCache.referencedPaths(manifest)
  local scope = assert(lease._scope, "a live report lease owns its image scope")
  local result = scope:prepare(paths, { remaining = 64 })
  if result.kind == "pending" then
    return { kind = "pending" }
  end
  if result.kind == "failed" then
    return { kind = "failed", error = assert(result.error, "a failed preparation names its cause") }
  end
  local candidate = assert(result.candidate, "a ready preparation carries its candidate")
  local rawImages = candidate.images

  -- Normalized lease records: the manifest owns dimensions, so
  -- prepared visuals bind against either a pool lease or a bare
  -- host image.
  local dims = imageDimensions(manifest)
  local images = {}
  for path, leaseImage in pairs(rawImages) do
    local image = type(leaseImage) == "table" and leaseImage.image or leaseImage
    local recordDims = assert(dims[path], "report leases resolve their manifest dimensions: " .. path)
    images[path] = { image = image, width = recordDims.width, height = recordDims.height }
  end

  local prepared = {}
  local function prepareRecord(record)
    if prepared[record.image] ~= nil then
      return
    end
    local visual = MenuVisual.visual({
      image = record.image,
      width = assert(record.width, "report visuals carry their width"),
      height = assert(record.height, "report visuals carry their height"),
      offsetX = 0,
      offsetY = 0,
    })
    prepared[record.image] = PreparedMenuVisual.prepare(images, visual)
  end
  local backgrounds = assert(manifest.backgrounds, "the report manifest carries its panes")
  for _, role in ipairs({ "main", "mainCover", "mainForms", "mainInfo", "sub", "subCover", "subForms", "subInfo" }) do
    prepareRecord(assert(backgrounds[role], "report panes publish: " .. role))
  end
  local clips = assert(manifest.clips, "the report manifest carries its clips")
  for _, group in ipairs({ clips.book, clips.previous, clips.next }) do
    for _, clip in pairs(assert(group, "report clip groups publish")) do
      for _, frame in ipairs(assert(clip.frames, "report clips carry their frames")) do
        prepareRecord(frame)
      end
    end
  end
  for form = 0, 27 do
    prepareRecord(assert(manifest.icons[form], "report icons publish every form"))
  end

  -- The finite book lines materialize their glyph quads here, at
  -- admission, so no paint ever allocates glyph geometry: every
  -- bank-1 message in its source font, the signed cover name, the
  -- cover count template, and one footer expansion per spread.
  local messages = assert(manifest.messages, "the report manifest carries its messages")
  local projection = assert(lease._projection, "report leases snapshot their projection")
  local fontDef0 = assert(owner._text0.fontDef, "report body text borrows the Font0 definition")
  for messageId, tokens in pairs(messages) do
    local font = messageId == 0 and owner._text4 or messageId == 15 and owner._text3 or owner._text0
    font:prepareLineQuads(tokens)
  end
  owner._text0:prepareLineQuads(UnownReportSurface.glyphTokens(projection.playerName, fontDef0))
  owner._text0:prepareLineQuads(
    UnownReportSurface.formatTemplate(
      assert(messages[4], "the cover count template publishes"),
      { string.format("%2d", projection.count) },
      fontDef0
    )
  )
  for page = 0, projection.total - 1 do
    owner._text0:prepareLineQuads(
      UnownReportSurface.formatTemplate(
        assert(messages[5], "the page footer publishes"),
        { tostring(page + 1), tostring(projection.total) },
        fontDef0
      )
    )
  end

  local okRenderer, renderer = pcall(UnownReportSurface.newRenderer, {
    manifest = manifest,
    prepared = prepared,
    text0 = owner._text0,
    text3 = owner._text3,
    text4 = owner._text4,
  })
  if not okRenderer then
    return failCleanup(lease, "unown report renderer failed: " .. tostring(renderer))
  end
  lease._renderer = renderer
  local committed = {
    manifest = manifest,
    images = images,
    text0 = owner._text0,
    text3 = owner._text3,
    text4 = owner._text4,
    renderer = renderer,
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
-- semantic demand, admits the finite book art through one scope,
-- builds the renderer over those borrows, and commits one whole
-- asset bundle. A second concurrent acquire is a composition
-- error.
---@param projection table<string, unknown> detached snapshot the lease will draw
---@return table<string, unknown> lease with prepare/release
function UnownReportPresentationResources:acquire(projection)
  assert(not self._released, "report preparation is released")
  assert(self._lease == nil, "one report lease owns the presented lifetime")
  assert(type(projection) == "table", "report leases snapshot their projection")
  local owner = self
  local lease = {
    _owner = owner,
    _projection = projection,
    _released = false,
    _scope = MenuImageScope.new(self._imagePool),
    _manifest = nil,
    _renderer = nil,
    _committed = nil,
  }
  function lease:prepare()
    if self._released then
      return { kind = "failed", error = "report lease is released" }
    end
    local ok, outcome = pcall(prepareLease, owner, self)
    if not ok then
      local cleanup = releaseLeaseInterests(self)
      if cleanup ~= nil then
        return { kind = "failed", error = tostring(outcome) .. "; release: " .. tostring(cleanup) }
      end
      return { kind = "failed", error = tostring(outcome) }
    end
    return outcome
  end
  --- Releases the per-open lease, returning every acquired image
  -- lease exactly once after the owned renderer releases. Returns
  -- the first cleanup failure, if any.
  ---@return string? first cleanup failure
  function lease:release()
    if self._released then
      return nil
    end
    self._released = true
    local failure = nil
    if not owner._released then
      failure = releaseLeaseInterests(self)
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
-- lease and returns every acquired image lease exactly once,
-- releasing only the owned renderer. Borrowed fonts, image pool,
-- filesystem, and derived request service stay alive.
---@return string? first cleanup failure
function UnownReportPresentationResources:release()
  if self._released then
    return nil
  end
  self._released = true
  local lease = self._lease
  self._lease = nil
  if lease ~= nil then
    lease._released = true
    return releaseLeaseInterests(lease)
  end
  return nil
end

return UnownReportPresentationResources
