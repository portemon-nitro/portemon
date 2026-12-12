-- The lazy field-owned card game preparation leaf: one finite image
-- demand set plus the compact prompt renderer over borrowed owners. At
-- most one active per-open lease exists; preparation advances the
-- shared semantic demand and one scoped pooled image candidate without
-- blocking, and release returns every borrowed image exactly once.
-- Borrowed fonts, frame renderer, image pool, filesystem, and derived
-- request service are never released here.

local VoltorbFlipCache = require("libs.assets.src.VoltorbFlipCache")
local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local VoltorbFlipInterface = require("game.hgss.src.voltorbflip.VoltorbFlipInterface")

---@class VoltorbFlipPresentationResources
---@field _cacheFs table<string, unknown> borrowed version cache reader
---@field _graphics love.graphics? host graphics namespace
---@field _imagePool table<string, unknown> borrowed session image owner
---@field _derivedAssets table<string, unknown> borrowed semantic cache host
---@field _uiManifest table<string, unknown> borrowed field UI manifest
---@field _text0 table<string, unknown> borrowed Font0 renderer
---@field _text1 table<string, unknown> borrowed Font1 renderer
---@field _text4 table<string, unknown> borrowed Font4 renderer
---@field _window table<string, unknown> borrowed window renderer
---@field _lease table<string, unknown>? the one active per-open lease
---@field _released boolean
local VoltorbFlipPresentationResources = {}
VoltorbFlipPresentationResources.__index = VoltorbFlipPresentationResources

---@class VoltorbFlipPresentationResources.Options
---@field cacheFs table<string, unknown> borrowed version cache reader
---@field graphics love.graphics? host graphics namespace
---@field imagePool table<string, unknown> borrowed session image owner
---@field derivedAssets table<string, unknown> borrowed semantic cache host
---@field uiManifest table<string, unknown> borrowed field UI manifest
---@field text0 table<string, unknown> borrowed Font0 renderer
---@field text1 table<string, unknown> borrowed Font1 renderer
---@field text4 table<string, unknown> borrowed Font4 renderer
---@field window table<string, unknown> borrowed window renderer
---@field promptShape table<string, unknown>? generated compact prompt shape
---@field effect (fun(sequence: string))? borrowed audio cue sink
---@field audio table<string, unknown>? borrowed audio owner

---@param opts VoltorbFlipPresentationResources.Options
---@return VoltorbFlipPresentationResources
function VoltorbFlipPresentationResources.new(opts)
  assert(type(opts) == "table", "card game preparation requires its options")
  assert(opts.cacheFs and opts.cacheFs.read, "card game preparation borrows the version cache")
  assert(type(opts.imagePool) == "table", "card game preparation borrows the shared image owner")
  assert(type(opts.derivedAssets) == "table", "card game preparation borrows the semantic cache host")
  assert(type(opts.uiManifest) == "table", "card game preparation borrows the field UI manifest")
  assert(type(opts.text0) == "table", "card game preparation borrows the Font0 renderer")
  assert(type(opts.text1) == "table", "card game preparation borrows the Font1 renderer")
  assert(type(opts.text4) == "table", "card game preparation borrows the Font4 renderer")
  assert(type(opts.window) == "table", "card game preparation borrows the window renderer")
  return setmetatable({
    _cacheFs = opts.cacheFs,
    _graphics = opts.graphics or (love and love.graphics) or nil,
    _imagePool = opts.imagePool,
    _derivedAssets = opts.derivedAssets,
    _uiManifest = opts.uiManifest,
    _text0 = opts.text0,
    _text1 = opts.text1,
    _text4 = opts.text4,
    _window = opts.window,
    _lease = nil,
    _released = false,
  }, VoltorbFlipPresentationResources)
end

---@param lease table<string, unknown>
---@param field string owned renderer field to release and clear ("_renderer" or "_prompt")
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

---@param self VoltorbFlipPresentationResources
---@param lease table<string, unknown>
---@return string? first cleanup failure
function VoltorbFlipPresentationResources:_releaseLeaseInterests(lease)
  -- Owned renderers release first so no drawn frame can observe a borrow
  -- the pool already reclaimed; the scope then returns every committed
  -- (or still-candidate) borrow exactly once. Cleanup continues past
  -- individual faults but surfaces the first failure so leaks never hide
  -- silently.
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  track(releaseOwned(lease, "_renderer"))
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
  return firstFailure
end

-- Failure cleanup for a preparation that never published: constructed
-- renderers release first, then the scope discards its candidate so a
-- later prepare starts the finite set fresh. The primary cause stays
-- first and any cleanup fault appends after it.
---@param self VoltorbFlipPresentationResources
---@param lease table<string, unknown>
---@return string? first cleanup failure
function VoltorbFlipPresentationResources:_discardLeaseInterests(lease)
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  track(releaseOwned(lease, "_renderer"))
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

-- Resolves the finite prompt image set once: the compact Yes/No button
-- visuals named by the field UI manifest. The same path union backs the
-- card game and prompt images so each distinct path borrows exactly once.
---@param self VoltorbFlipPresentationResources
---@return string[] promptPaths
---@return string? failure
function VoltorbFlipPresentationResources:_promptPathsFor()
  local section = type(self._uiManifest) == "table" and self._uiManifest.yesNoPrompt or nil
  local shapes = type(section) == "table" and section.shapes or nil
  local compact = type(shapes) == "table" and shapes.compact or nil
  if type(compact) ~= "table" then
    return {}, "card game prompt section is missing from the field UI manifest"
  end
  local seen, promptPaths = {}, {}
  local assets = type(self._uiManifest.assets) == "table" and self._uiManifest.assets or {}
  for _, row in ipairs({ "yes", "no" }) do
    local states = compact[row]
    if type(states) ~= "table" then
      return {}, "card game prompt section carries no " .. row .. " row"
    end
    for _, state in ipairs({ "normal", "selected" }) do
      local visual = states[state]
      local assetId = type(visual) == "table" and visual.asset or nil
      local entry = type(assetId) == "string" and assets[assetId] or nil
      local path = type(entry) == "table" and entry.image or nil
      if type(path) ~= "string" or path == "" then
        return {}, "card game prompt visual carries no image: " .. row .. "." .. state
      end
      if seen[path] == nil then
        seen[path] = true
        promptPaths[#promptPaths + 1] = path
      end
    end
  end
  return promptPaths, nil
end

---@param owner VoltorbFlipPresentationResources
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

---@param owner VoltorbFlipPresentationResources
---@param lease table<string, unknown>
---@return table<string, unknown> preparation outcome
local function prepareLease(owner, lease)
  if lease._committed ~= nil then
    return { kind = "ready", assets = lease._committed }
  end
  local derived = owner._derivedAssets
  local request = assert(derived.requestVoltorbFlip, "card game preparation requests through the semantic cache host")
  local ready, failure = request("required")
  if failure ~= nil then
    return failCleanup(owner, lease, tostring(failure))
  end
  if ready ~= true then
    return { kind = "pending" }
  end
  -- The compact choice prompt is a mandatory collaborator: resolve its
  -- finite button paths before enrolling any image interest so the card
  -- game and prompt share one scoped borrow per distinct path.
  if lease._promptPaths == nil then
    local promptPaths, promptFailure = owner:_promptPathsFor()
    if promptFailure ~= nil then
      return failCleanup(owner, lease, promptFailure)
    end
    lease._promptPaths = promptPaths
  end
  if lease._manifest == nil then
    local ok, manifest = pcall(VoltorbFlipCache.loadManifest, owner._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return failCleanup(owner, lease, "card game manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest
  end
  local manifest = assert(lease._manifest, "prepared leases resolve their manifest before commit")
  local paths = {}
  for _, path in ipairs(VoltorbFlipCache.paths(manifest)) do
    paths[#paths + 1] = path
  end
  for _, path in ipairs(lease._promptPaths or {}) do
    paths[#paths + 1] = path
  end
  local scope = assert(lease._scope, "a live card game lease owns its image scope")
  local result = scope:prepare(paths, { remaining = 64 })
  if result.kind == "pending" then
    return { kind = "pending" }
  end
  if result.kind == "failed" then
    return { kind = "failed", error = assert(result.error, "a failed preparation names its cause") }
  end
  local candidate = assert(result.candidate, "a ready preparation carries its candidate")
  local images = candidate.images
  local YesNoPromptRenderer = require("libs.hgss.src.ui.YesNoPromptRenderer")
  local okPrompt, prompt = pcall(YesNoPromptRenderer.newPrepared, {
    manifest = owner._uiManifest,
    graphics = owner._graphics,
    images = images,
  })
  if not okPrompt then
    return failCleanup(owner, lease, "card game prompt failed: " .. tostring(prompt))
  end
  lease._prompt = prompt
  -- The renderer paints through the one committed bundle itself: the
  -- closure captures the bundle table built below and hands it to the
  -- painter unchanged, so the mandatory font, window, and prompt
  -- collaborators prepared here can never be dropped between lease
  -- and paint.
  local committed = {
    manifest = manifest,
    images = images,
    text0 = owner._text0,
    text1 = owner._text1,
    text4 = owner._text4,
    window = owner._window,
    prompt = prompt,
  }
  local function drawPair(_, graphics, view, plan)
    VoltorbFlipInterface.paint(graphics, committed, view, plan)
  end
  committed.renderer = { drawPair = drawPair }
  lease._renderer = committed.renderer
  local retire = scope:adopt(candidate)
  lease._committed = committed
  local retirementFailure = retire()
  if retirementFailure ~= nil then
    return { kind = "ready", assets = committed, retirementError = retirementFailure }
  end
  return { kind = "ready", assets = committed }
end

-- Acquires the one active per-open lease: preparation resolves the
-- semantic demand, admits the finite card-game-plus-prompt image union
-- through one scope, builds the prompt and renderer over those borrows,
-- and commits one whole asset bundle. A second concurrent acquire is a
-- composition error.
---@return table<string, unknown> lease with prepare/release
function VoltorbFlipPresentationResources:acquire()
  assert(not self._released, "card game preparation is released")
  assert(self._lease == nil, "one card game lease owns the presented lifetime")
  local owner = self
  local lease = {
    _owner = owner,
    _released = false,
    _scope = MenuImageScope.new(self._imagePool),
    _manifest = nil,
    _promptPaths = nil,
    _prompt = nil,
    _renderer = nil,
    _committed = nil,
  }
  function lease:prepare()
    if self._released then
      return { kind = "failed", error = "card game lease is released" }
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
  --- Releases the per-open lease, returning every acquired image lease
  -- exactly once after owned renderers release. Returns the first
  -- cleanup failure, if any, so ordinary-close faults surface instead
  -- of latching a clean release.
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
-- lease, returns every acquired image lease exactly once, and releases
-- only the owned prompt and renderer. Borrowed fonts, frame renderer,
-- image pool, filesystem, and derived request service stay alive.
-- Returns the first cleanup failure, if any.
---@return string? first cleanup failure
function VoltorbFlipPresentationResources:release()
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

return VoltorbFlipPresentationResources
