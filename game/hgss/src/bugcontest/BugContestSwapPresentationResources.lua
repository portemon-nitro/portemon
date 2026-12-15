-- The lazy per-open preparation leaf for the catch comparison
-- application: one finite image demand set (the compiled overlay 111
-- bundle plus the shared prompt atlas) prepared through one scoped
-- borrow over the session image pool, with the prompt renderer and
-- every prepared visual built before adoption. Preparation advances
-- without blocking; release returns every borrow exactly once.
-- Borrowed fonts, frame renderer, image pool, filesystem, and
-- derived request service are never released here.

local BugContestSwapCache = require("libs.assets.src.BugContestSwapCache")
local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")

---@class BugContestSwapPresentationResources
---@field _cacheFs table<string, unknown> borrowed version cache reader
---@field _graphics love.graphics? host graphics namespace
---@field _imagePool table<string, unknown> borrowed session image owner
---@field _derivedAssets table<string, unknown> borrowed semantic cache host
---@field _uiManifest table<string, unknown> borrowed field UI manifest
---@field _text0 table<string, unknown> borrowed Font0 renderer
---@field _text1 table<string, unknown> borrowed Font1 renderer
---@field _window table<string, unknown> borrowed window renderer
---@field _audio table<string, unknown>? borrowed audio owner
---@field _effect (fun(sequence: string))? borrowed audio cue sink
---@field _monIconProvider table<string, unknown>? borrowed mon icon service
---@field _lease table<string, unknown>? the one active per-open lease
---@field _released boolean
local BugContestSwapPresentationResources = {}
BugContestSwapPresentationResources.__index = BugContestSwapPresentationResources

---@class BugContestSwapPresentationResources.Options
---@field cacheFs table<string, unknown> borrowed version cache reader
---@field graphics love.graphics? host graphics namespace
---@field imagePool table<string, unknown> borrowed session image owner
---@field derivedAssets table<string, unknown> borrowed semantic cache host
---@field uiManifest table<string, unknown> borrowed field UI manifest
---@field text0 table<string, unknown> borrowed Font0 renderer
---@field text1 table<string, unknown> borrowed Font1 renderer
---@field window table<string, unknown> borrowed window renderer
---@field audio table<string, unknown>? borrowed audio owner
---@field effect (fun(sequence: string))? borrowed audio cue sink
---@field monIconProvider table<string, unknown>? borrowed mon icon service

---@param opts BugContestSwapPresentationResources.Options
---@return BugContestSwapPresentationResources
function BugContestSwapPresentationResources.new(opts)
  assert(type(opts) == "table", "catch comparison preparation requires its options")
  assert(opts.cacheFs and opts.cacheFs.read, "catch comparison preparation borrows the version cache")
  assert(type(opts.imagePool) == "table", "catch comparison preparation borrows the shared image owner")
  assert(type(opts.derivedAssets) == "table", "catch comparison preparation borrows the semantic cache host")
  assert(
    type(opts.derivedAssets.requestBugContestSwap) == "function",
    "catch comparison preparation requests through the semantic cache host"
  )
  assert(type(opts.uiManifest) == "table", "catch comparison preparation borrows the field UI manifest")
  assert(type(opts.text0) == "table", "catch comparison preparation borrows the Font0 renderer")
  assert(type(opts.text1) == "table", "catch comparison preparation borrows the Font1 renderer")
  assert(type(opts.window) == "table", "catch comparison preparation borrows the window renderer")
  return setmetatable({
    _cacheFs = opts.cacheFs,
    _graphics = opts.graphics or (love and love.graphics) or nil,
    _imagePool = opts.imagePool,
    _derivedAssets = opts.derivedAssets,
    _uiManifest = opts.uiManifest,
    _text0 = opts.text0,
    _text1 = opts.text1,
    _window = opts.window,
    _audio = opts.audio,
    _effect = opts.effect,
    _monIconProvider = opts.monIconProvider,
    _lease = nil,
    _released = false,
  }, BugContestSwapPresentationResources)
end

local function noopRender() end

---@param lease table<string, unknown>
---@param field string owned renderer field to release and clear
---@return string? first cleanup failure
local function releaseOwned(lease, field)
  local owned = lease[field]
  if owned == nil then
    return nil
  end
  lease[field] = nil
  if type(owned.release) ~= "function" then
    return nil
  end
  local ok, err = pcall(function()
    owned:release()
  end)
  if not ok then
    return tostring(err)
  end
  return nil
end

-- Lease release: the owned prompt renderer releases first so no
-- drawn frame can observe a borrow the pool already reclaimed; the
-- scope then returns every committed (or still-candidate) borrow
-- exactly once.
---@param self BugContestSwapPresentationResources
---@param lease table<string, unknown>
---@return string? first cleanup failure
function BugContestSwapPresentationResources:_releaseLeaseInterests(lease)
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  track(releaseOwned(lease, "_prompt"))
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
  lease._promptPaths = nil
  lease._request = nil
  return firstFailure
end

-- Failure cleanup for a preparation that never published: the owned
-- prompt releases first, then the scope discards its candidate so a
-- later prepare starts the finite set fresh.
---@param self BugContestSwapPresentationResources
---@param lease table<string, unknown>
---@return string? first cleanup failure
function BugContestSwapPresentationResources:_discardLeaseInterests(lease)
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  track(releaseOwned(lease, "_prompt"))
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

-- Resolves the finite prompt image set once: the compact Yes/No
-- button visuals named by the field UI manifest. They join the same
-- scoped borrow union as the compiled bundle images.
---@param self BugContestSwapPresentationResources
---@return string[] promptPaths
---@return string? failure
function BugContestSwapPresentationResources:_promptPathsFor()
  local section = type(self._uiManifest) == "table" and self._uiManifest.yesNoPrompt or nil
  local shapes = type(section) == "table" and section.shapes or nil
  local compact = type(shapes) == "table" and shapes.compact or nil
  if type(compact) ~= "table" then
    return {}, "catch comparison prompt section is missing from the field UI manifest"
  end
  local seen, promptPaths = {}, {}
  local assets = type(self._uiManifest) == "table" and self._uiManifest.assets or {}
  for _, row in ipairs({ "yes", "no" }) do
    local states = compact[row]
    if type(states) ~= "table" then
      return {}, "catch comparison prompt section carries no " .. row .. " row"
    end
    for _, state in ipairs({ "normal", "selected" }) do
      local visual = states[state]
      local assetId = type(visual) == "table" and visual.asset or nil
      local entry = type(assetId) == "string" and assets[assetId] or nil
      local path = type(entry) == "table" and entry.image or nil
      if type(path) ~= "string" or path == "" then
        return {}, "catch comparison prompt visual carries no image: " .. row .. "." .. state
      end
      if seen[path] == nil then
        seen[path] = true
        promptPaths[#promptPaths + 1] = path
      end
    end
  end
  return promptPaths, nil
end

-- Normalizes one pool lease into the sampling record prepared
-- visuals and the prompt renderer bind against: the lease's own
-- surface when it carries one, else its image with manifest-record
-- dimensions.
---@param lease table<string, unknown>
---@param record table<string, unknown>?
---@return table<string, unknown> normalized lease
local function normalizeLease(lease, record)
  local image = lease.image or lease
  local width = lease.width
  local height = lease.height
  if width == nil and type(record) == "table" then
    width = record.width
  end
  if height == nil and type(record) == "table" then
    height = record.height
  end
  if (width == nil or height == nil) and type(image) == "userdata" then
    local okWidth, imageWidth = pcall(function()
      return image:getWidth()
    end)
    local okHeight, imageHeight = pcall(function()
      return image:getHeight()
    end)
    if okWidth then
      width = imageWidth
    end
    if okHeight then
      height = imageHeight
    end
  end
  return {
    image = image,
    palette = lease.palette,
    kind = lease.kind,
    width = width,
    height = height,
  }
end

---@param owner BugContestSwapPresentationResources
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

-- Builds one prepared visual per manifest image record over the
-- normalized lease map, keyed by image path.
---@param images table<string, table<string, unknown>> normalized leases by path
---@param manifest table<string, unknown>
---@return table<string, unknown> prepared visuals by path
local function buildPreparedVisuals(images, manifest)
  local prepared = {}
  local function prepareRecord(record)
    if type(record) ~= "table" or type(record.path) ~= "string" then
      return
    end
    if prepared[record.path] ~= nil then
      return
    end
    local origin = type(record.origin) == "table" and record.origin or { x = 0, y = 0 }
    local visual = MenuVisual.visual({
      image = record.path,
      width = record.width,
      height = record.height,
      offsetX = origin.x or 0,
      offsetY = origin.y or 0,
    })
    prepared[record.path] = PreparedMenuVisual.prepare(images, visual)
  end
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    if type(value.path) == "string" then
      prepareRecord(value)
      return
    end
    for _, child in pairs(value) do
      visit(child)
    end
  end
  visit(manifest)
  return prepared
end

---@param owner BugContestSwapPresentationResources
---@param lease table<string, unknown>
---@return table<string, unknown> preparation outcome
local function prepareLease(owner, lease)
  if lease._committed ~= nil then
    return { kind = "ready", assets = lease._committed }
  end
  local ready, failure = owner._derivedAssets.requestBugContestSwap("required")
  if failure ~= nil then
    return failCleanup(owner, lease, tostring(failure))
  end
  if ready ~= true then
    return { kind = "pending" }
  end
  if lease._promptPaths == nil then
    local promptPaths, promptFailure = owner:_promptPathsFor()
    if promptFailure ~= nil then
      return failCleanup(owner, lease, promptFailure)
    end
    lease._promptPaths = promptPaths
  end
  if lease._manifest == nil then
    local ok, manifest = pcall(BugContestSwapCache.loadManifest, owner._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return failCleanup(owner, lease, "catch comparison manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest
  end
  local manifest = assert(lease._manifest, "prepared leases resolve their manifest before commit")
  local paths = {}
  local seenPaths = {}
  for _, path in ipairs(BugContestSwapCache.paths(manifest)) do
    seenPaths[path] = true
    paths[#paths + 1] = path
  end
  for _, path in ipairs(lease._promptPaths or {}) do
    if not seenPaths[path] then
      seenPaths[path] = true
      paths[#paths + 1] = path
    end
  end
  local scope = assert(lease._scope, "a live catch comparison lease owns its image scope")
  local result = scope:prepare(paths, { remaining = 64 })
  if result.kind == "pending" then
    return { kind = "pending" }
  end
  if result.kind == "failed" then
    return { kind = "failed", error = assert(result.error, "a failed preparation names its cause") }
  end
  local candidate = assert(result.candidate, "a ready preparation carries its candidate")
  local images = candidate.images
  local recordsByPath = {}
  local function collectRecords(value)
    if type(value) ~= "table" then
      return
    end
    if type(value.path) == "string" then
      recordsByPath[value.path] = value
      return
    end
    for _, child in pairs(value) do
      collectRecords(child)
    end
  end
  collectRecords(manifest)
  local normalized = {}
  for path, poolLease in pairs(images) do
    normalized[path] = normalizeLease(poolLease, recordsByPath[path])
  end
  local YesNoPromptRenderer = require("libs.hgss.src.ui.YesNoPromptRenderer")
  local okPrompt, prompt = pcall(YesNoPromptRenderer.newPrepared, {
    manifest = owner._uiManifest,
    graphics = owner._graphics,
    images = normalized,
  })
  if not okPrompt then
    return failCleanup(owner, lease, "catch comparison prompt failed: " .. tostring(prompt))
  end
  lease._prompt = prompt
  local okPrepared, preparedVisuals = pcall(buildPreparedVisuals, normalized, manifest)
  if not okPrepared then
    return failCleanup(owner, lease, "catch comparison visuals failed: " .. tostring(preparedVisuals))
  end
  local committed = {
    manifest = manifest,
    images = images,
    preparedVisuals = preparedVisuals,
    screens = manifest.screens,
    animations = manifest.animations,
    hpBar = manifest.hpBar,
    panelWindows = manifest.panelWindows,
    messages = manifest.messages,
    palette = manifest.palette,
    prompt = prompt,
    text0 = owner._text0,
    text1 = owner._text1,
    window = owner._window,
    renderer = { draw = noopRender, drawPair = noopRender },
  }
  local retire = scope:adopt(candidate)
  lease._committed = committed
  local retirementFailure = retire()
  if retirementFailure ~= nil then
    return { kind = "ready", assets = committed, retirementError = retirementFailure }
  end
  return { kind = "ready", assets = committed }
end

-- Acquires the one active per-open lease for one immutable choice
-- request: preparation resolves the semantic demand, admits the
-- finite bundle-plus-prompt image union through one scope, builds
-- the prompt and prepared visuals over those borrows, and commits
-- one whole asset bundle. A second concurrent acquire is a
-- composition error, and a lease never outlives its request.
---@param request table<string, unknown> detached canonical choice request
---@return table<string, unknown> lease with prepare/release
function BugContestSwapPresentationResources:acquire(request)
  assert(not self._released, "catch comparison preparation is released")
  assert(self._lease == nil, "one catch comparison lease owns the presented lifetime")
  assert(type(request) == "table", "catch comparison leases acquire for their choice request")
  assert(
    type(request.sessionId) == "string" and request.sessionId ~= "",
    "catch comparison requests carry their session"
  )
  assert(type(request.choiceId) == "string" and request.choiceId ~= "", "catch comparison requests carry their choice")
  assert(type(request.new) == "table", "catch comparison requests carry their new catch")
  assert(
    request.previous == nil or type(request.previous) == "table",
    "catch comparison requests carry at most one previous catch"
  )
  local owner = self
  local lease = {
    _owner = owner,
    _request = request,
    _released = false,
    _scope = MenuImageScope.new(self._imagePool),
    _manifest = nil,
    _promptPaths = nil,
    _prompt = nil,
    _committed = nil,
  }
  function lease:prepare()
    if self._released then
      return { kind = "failed", error = "catch comparison lease is released" }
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
-- lease, returns every acquired image lease exactly once, and
-- releases only the owned prompt renderer. Borrowed fonts, frame
-- renderer, image pool, filesystem, and derived request service stay
-- alive. Returns the first cleanup failure, if any.
---@return string? first cleanup failure
function BugContestSwapPresentationResources:release()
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

return BugContestSwapPresentationResources
