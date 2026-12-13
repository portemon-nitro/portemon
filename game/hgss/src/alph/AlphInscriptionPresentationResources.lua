-- The lazy field-owned Alph inscription preparation leaf: one finite
-- image demand set (the legend screen) plus the overlay renderer over
-- borrowed owners. At most one active per-open lease exists;
-- preparation advances the shared semantic demand and one scoped pooled
-- image candidate without blocking, and release returns every borrowed
-- image exactly once. Borrowed fonts, image pool, filesystem, and
-- derived request service are never released here.

local AlphInscriptionCache = require("libs.assets.src.AlphInscriptionCache")
local AlphInscriptionSurface = require("game.hgss.src.alph.AlphInscriptionSurface")
local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")

---@class AlphInscriptionPresentationResources
---@field _cacheFs table<string, unknown> borrowed version cache reader
---@field _graphics love.graphics? host graphics namespace
---@field _imagePool table<string, unknown> borrowed session image owner
---@field _derivedAssets table<string, unknown> borrowed semantic cache host
---@field _text3 table<string, unknown> borrowed Font3 renderer
---@field _lease table<string, unknown>? the one active per-open lease
---@field _released boolean
local AlphInscriptionPresentationResources = {}
AlphInscriptionPresentationResources.__index = AlphInscriptionPresentationResources

---@class AlphInscriptionPresentationResources.Options
---@field cacheFs table<string, unknown> borrowed version cache reader
---@field graphics love.graphics? host graphics namespace
---@field imagePool table<string, unknown> borrowed session image owner
---@field derivedAssets table<string, unknown> borrowed semantic cache host
---@field text3 table<string, unknown> borrowed Font3 renderer

---@param opts AlphInscriptionPresentationResources.Options
---@return AlphInscriptionPresentationResources
function AlphInscriptionPresentationResources.new(opts)
  assert(type(opts) == "table", "inscription preparation requires its options")
  assert(opts.cacheFs and opts.cacheFs.read, "inscription preparation borrows the version cache")
  assert(type(opts.imagePool) == "table", "inscription preparation borrows the shared image owner")
  assert(type(opts.derivedAssets) == "table", "inscription preparation borrows the semantic cache host")
  assert(type(opts.text3) == "table", "inscription preparation borrows the Font3 renderer")
  return setmetatable({
    _cacheFs = opts.cacheFs,
    _graphics = opts.graphics or (love and love.graphics) or nil,
    _imagePool = opts.imagePool,
    _derivedAssets = opts.derivedAssets,
    _text3 = opts.text3,
    _lease = nil,
    _released = false,
  }, AlphInscriptionPresentationResources)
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
    if not ok then
      firstFailure = firstFailure or tostring(failure)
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

---@param owner AlphInscriptionPresentationResources
---@param lease table<string, unknown>
---@return table<string, unknown> preparation outcome
local function prepareLease(owner, lease)
  if lease._committed ~= nil then
    return { kind = "ready", assets = lease._committed }
  end
  local derived = owner._derivedAssets
  local request =
    assert(derived.requestAlphInscription, "inscription preparation requests through the semantic cache host")
  local ready, failure = request("required")
  if failure ~= nil then
    return failCleanup(lease, tostring(failure))
  end
  if ready ~= true then
    return { kind = "pending" }
  end
  if lease._manifest == nil then
    local ok, manifest = pcall(AlphInscriptionCache.loadManifest, owner._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return failCleanup(lease, "alph inscription manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest
  end
  local manifest = assert(lease._manifest, "prepared leases resolve their manifest before commit")
  local paths = AlphInscriptionCache.referencedPaths(manifest)
  local scope = assert(lease._scope, "a live inscription lease owns its image scope")
  local result = scope:prepare(paths, { remaining = 64 })
  if result.kind == "pending" then
    return { kind = "pending" }
  end
  if result.kind == "failed" then
    return { kind = "failed", error = assert(result.error, "a failed preparation names its cause") }
  end
  local candidate = assert(result.candidate, "a ready preparation carries its candidate")
  local rawImages = candidate.images

  -- Normalized lease records: the manifest owns dimensions, so prepared
  -- visuals bind against either a pool lease or a bare host image.
  local screenRecord = assert(manifest.screen, "the inscription manifest carries its screen")
  local screenWidth = assert(screenRecord.width, "inscription screen carries its width")
  local screenHeight = assert(screenRecord.height, "inscription screen carries its height")
  local images = {}
  for path, leaseImage in pairs(rawImages) do
    local image = type(leaseImage) == "table" and leaseImage.image or leaseImage
    images[path] = { image = image, width = screenWidth, height = screenHeight }
  end
  local visual = MenuVisual.visual({
    image = screenRecord.image,
    width = screenRecord.width,
    height = screenRecord.height,
    offsetX = screenRecord.offsetX or 0,
    offsetY = screenRecord.offsetY or 0,
  })
  local prepared = PreparedMenuVisual.prepare(images, visual)

  -- The finite clue lines materialize their font-3 glyph quads here, at
  -- admission, so no paint ever allocates glyph geometry.
  for clueId = 0, 3 do
    local tokens = assert(manifest.messages[clueId], "inscription messages publish every authored clue")
    owner._text3:prepareLineQuads(tokens)
  end

  local okRenderer, renderer =
    pcall(AlphInscriptionSurface.newRenderer, { manifest = manifest, screenPrepared = prepared, text3 = owner._text3 })
  if not okRenderer then
    return failCleanup(lease, "alph inscription renderer failed: " .. tostring(renderer))
  end
  lease._renderer = renderer
  local committed = {
    manifest = manifest,
    images = images,
    text3 = owner._text3,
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
-- semantic demand, admits the finite screen image through one scope,
-- builds the overlay renderer over that borrow, and commits one whole
-- asset bundle. A second concurrent acquire is a composition error.
---@return table<string, unknown> lease with prepare/release
function AlphInscriptionPresentationResources:acquire()
  assert(not self._released, "inscription preparation is released")
  assert(self._lease == nil, "one inscription lease owns the presented lifetime")
  local owner = self
  local lease = {
    _owner = owner,
    _released = false,
    _scope = MenuImageScope.new(self._imagePool),
    _manifest = nil,
    _renderer = nil,
    _committed = nil,
  }
  function lease:prepare()
    if self._released then
      return { kind = "failed", error = "inscription lease is released" }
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
  --- Releases the per-open lease, returning every acquired image lease
  -- exactly once after the owned renderer releases. Returns the first
  -- cleanup failure, if any.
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
-- lease and returns every acquired image lease exactly once, releasing
-- only the owned renderer. Borrowed fonts, image pool, filesystem, and
-- derived request service stay alive.
---@return string? first cleanup failure
function AlphInscriptionPresentationResources:release()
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

return AlphInscriptionPresentationResources
