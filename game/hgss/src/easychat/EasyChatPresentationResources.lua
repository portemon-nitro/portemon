-- The lazy field-owned Easy Chat preparation leaf: one finite image
-- demand set plus the compact prompt renderer over borrowed owners. At
-- most one active per-open lease exists; preparation advances the shared
-- semantic demand and the pooled image demand without blocking, and
-- release returns every acquired lease exactly once. Borrowed fonts,
-- frame renderer, image pool, filesystem, and derived request service
-- are never released here.

local EasyChatCache = require("libs.assets.src.EasyChatCache")

local POOLED_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }

---@class EasyChatPresentationResources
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
local EasyChatPresentationResources = {}
EasyChatPresentationResources.__index = EasyChatPresentationResources

---@class EasyChatPresentationResources.Options
---@field cacheFs table<string, unknown> borrowed version cache reader
---@field graphics love.graphics? host graphics namespace
---@field imagePool table<string, unknown> borrowed session image owner
---@field derivedAssets table<string, unknown> borrowed semantic cache host
---@field uiManifest table<string, unknown> borrowed field UI manifest
---@field text0 table<string, unknown> borrowed Font0 renderer
---@field text1 table<string, unknown> borrowed Font1 renderer
---@field text4 table<string, unknown> borrowed Font4 renderer
---@field window table<string, unknown> borrowed window renderer

---@param opts EasyChatPresentationResources.Options
---@return EasyChatPresentationResources
function EasyChatPresentationResources.new(opts)
  assert(type(opts) == "table", "editor preparation requires its options")
  assert(opts.cacheFs and opts.cacheFs.read, "editor preparation borrows the version cache")
  assert(type(opts.imagePool) == "table", "editor preparation borrows the shared image owner")
  assert(type(opts.derivedAssets) == "table", "editor preparation borrows the semantic cache host")
  assert(type(opts.uiManifest) == "table", "editor preparation borrows the field UI manifest")
  assert(type(opts.text0) == "table", "editor preparation borrows the Font0 renderer")
  assert(type(opts.text1) == "table", "editor preparation borrows the Font1 renderer")
  assert(type(opts.text4) == "table", "editor preparation borrows the Font4 renderer")
  assert(type(opts.window) == "table", "editor preparation borrows the window renderer")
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
  }, EasyChatPresentationResources)
end

---@param self EasyChatPresentationResources
---@param lease table<string, unknown>
---@return string? first cleanup failure
function EasyChatPresentationResources:_releaseLeaseInterests(lease)
  -- Owned renderers release first so no drawn frame can observe a borrow
  -- the pool already reclaimed; pooled borrows return through the real
  -- pool:release(lease) contract exactly once each, then only outstanding
  -- (never consumed) tokens cancel. Cleanup continues past individual
  -- faults but surfaces the first failure so leaks never hide silently.
  local firstFailure = nil
  local function track(ok, err)
    if not ok and firstFailure == nil then
      firstFailure = tostring(err)
    end
  end
  if lease._renderer ~= nil then
    local renderer = lease._renderer
    lease._renderer = nil
    track(pcall(renderer.release, renderer))
  end
  if lease._prompt ~= nil then
    local prompt = lease._prompt
    lease._prompt = nil
    track(pcall(prompt.release, prompt))
  end
  local pool = self._imagePool
  for path, acquired in pairs(lease._acquired or {}) do
    lease._acquired[path] = nil
    if acquired ~= nil then
      track(pcall(pool.release, pool, acquired))
    end
  end
  for _, token in ipairs(lease._pendingTokens or {}) do
    track(pcall(pool.cancel, pool, token))
  end
  lease._pendingTokens = {}
  lease._manifest = nil
  lease._committed = nil
  lease._tokens = {}
  lease._promptPaths = nil
  return firstFailure
end

-- Resolves the finite prompt image set once: the compact Yes/No button
-- visuals named by the field UI manifest. The same token map backs the
-- editor and prompt images so the manifest is traversed a single time.
---@param self EasyChatPresentationResources
---@return string[] promptPaths
---@return string? failure
function EasyChatPresentationResources:_promptPathsFor()
  local section = type(self._uiManifest) == "table" and self._uiManifest.yesNoPrompt or nil
  local shapes = type(section) == "table" and section.shapes or nil
  local compact = type(shapes) == "table" and shapes.compact or nil
  if type(compact) ~= "table" then
    return {}, "easy chat prompt section is missing from the field UI manifest"
  end
  local seen, promptPaths = {}, {}
  local assets = type(self._uiManifest.assets) == "table" and self._uiManifest.assets or {}
  for _, row in ipairs({ "yes", "no" }) do
    local states = compact[row]
    if type(states) ~= "table" then
      return {}, "easy chat prompt section carries no " .. row .. " row"
    end
    for _, state in ipairs({ "normal", "selected" }) do
      local visual = states[state]
      local assetId = type(visual) == "table" and visual.asset or nil
      local entry = type(assetId) == "string" and assets[assetId] or nil
      local path = type(entry) == "table" and entry.image or nil
      if type(path) ~= "string" or path == "" then
        return {}, "easy chat prompt visual carries no image: " .. row .. "." .. state
      end
      if seen[path] == nil then
        seen[path] = true
        promptPaths[#promptPaths + 1] = path
      end
    end
  end
  return promptPaths, nil
end

---@param owner EasyChatPresentationResources
---@param lease table<string, unknown>
---@param primary string preparation failure that triggered cleanup
---@return table<string, unknown> failed outcome carrying both causes
local function failCleanup(owner, lease, primary)
  local cleanup = owner:_releaseLeaseInterests(lease)
  if cleanup ~= nil then
    return { kind = "failed", error = primary .. "; release: " .. tostring(cleanup) }
  end
  return { kind = "failed", error = primary }
end

---@param owner EasyChatPresentationResources
---@param lease table<string, unknown>
---@return table<string, unknown> preparation outcome
local function prepareLease(owner, lease)
  if lease._committed ~= nil then
    return { kind = "ready", assets = lease._committed }
  end
  local derived = owner._derivedAssets
  local request = assert(derived.requestEasyChat, "editor preparation requests through the semantic cache host")
  local ready, failure = request("required")
  if failure ~= nil then
    return failCleanup(owner, lease, tostring(failure))
  end
  if ready ~= true then
    return { kind = "pending" }
  end
  -- The compact choice prompt is a mandatory collaborator: resolve its
  -- finite button paths before enrolling any image interest so each
  -- token has exactly one consumption path. Editor paths acquire into
  -- the renderer image set; prompt-only paths stay pending interests
  -- and the prompt constructor owns its independent borrows.
  if lease._promptPaths == nil then
    local promptPaths, promptFailure = owner:_promptPathsFor()
    if promptFailure ~= nil then
      return failCleanup(owner, lease, promptFailure)
    end
    lease._promptPaths = promptPaths
  end
  if lease._manifest == nil then
    local ok, manifest = pcall(EasyChatCache.loadManifest, owner._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return failCleanup(owner, lease, "easy chat manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest
    local promptOnly = {}
    for _, path in ipairs(lease._promptPaths or {}) do
      promptOnly[path] = true
    end
    lease._promptOnly = promptOnly
    local editorPaths = EasyChatCache.referencedPaths(manifest)
    local pool = owner._imagePool
    for _, path in ipairs(editorPaths) do
      if lease._tokens[path] == nil then
        local okRequest, token = pcall(pool.request, pool, path, POOLED_SAMPLER, "demand")
        if not okRequest then
          return failCleanup(owner, lease, "easy chat image request failed: " .. tostring(token))
        end
        lease._tokens[path] = token
        lease._pendingTokens[#lease._pendingTokens + 1] = token
      end
      promptOnly[path] = nil
    end
    for _, path in ipairs(lease._promptPaths or {}) do
      if lease._tokens[path] == nil then
        local okRequest, token = pcall(pool.request, pool, path, POOLED_SAMPLER, "demand")
        if not okRequest then
          return failCleanup(owner, lease, "easy chat prompt request failed: " .. tostring(token))
        end
        lease._tokens[path] = token
        lease._pendingTokens[#lease._pendingTokens + 1] = token
      end
    end
  end
  local pool = owner._imagePool
  local promptOnly = lease._promptOnly or {}
  local images = {}
  -- Poll every editor interest before acquiring any: a still-pending image
  -- never leaves a partially acquired set behind, so a pending close
  -- cancels its tokens with nothing to release and the acquire set stays
  -- order-independent.
  for path, token in pairs(lease._tokens) do
    if promptOnly[path] ~= true then
      if lease._acquired[path] == nil then
        local status, pollFailure = pool:poll(token)
        if status == "failed" then
          return failCleanup(owner, lease, "easy chat image is missing: " .. tostring(pollFailure))
        end
        if status ~= "ready" then
          return { kind = "pending" }
        end
      end
    end
  end
  for path, token in pairs(lease._tokens) do
    if promptOnly[path] ~= true then
      if lease._acquired[path] == nil then
        local okAcquire, acquired = pcall(pool.acquire, pool, token)
        if not okAcquire then
          return failCleanup(owner, lease, "easy chat image acquire failed: " .. tostring(acquired))
        end
        if acquired == nil then
          return failCleanup(owner, lease, "easy chat image acquire failed: missing handle at " .. path)
        end
        lease._acquired[path] = acquired
        for index, pending in ipairs(lease._pendingTokens) do
          if pending == token then
            table.remove(lease._pendingTokens, index)
            break
          end
        end
      end
      images[path] = lease._acquired[path]
    end
  end
  local manifest = assert(lease._manifest, "prepared leases resolve their manifest before commit")
  -- A field UI manifest without the prompt section fails instead of
  -- publishing a renderer that cannot draw choice rows. Prompt-only
  -- interests poll for readiness here but are never acquired: the
  -- prompt constructor owns its independent borrows below, identically on
  -- the first-poll-ready and delayed-ready paths. Shared paths reuse the
  -- already-acquired editor borrow as their readiness proof and never
  -- re-poll a consumed token.
  if lease._prompt == nil then
    for _, path in ipairs(lease._promptPaths or {}) do
      if promptOnly[path] ~= true then
        if lease._acquired[path] == nil then
          return failCleanup(owner, lease, "easy chat prompt image is missing: shared path never acquired at " .. path)
        end
      else
        local token = assert(lease._tokens[path], "prompt interests resolve their token")
        local status, pollFailure = pool:poll(token)
        if status == "failed" then
          return failCleanup(owner, lease, "easy chat prompt image is missing: " .. tostring(pollFailure))
        end
        if status ~= "ready" then
          return { kind = "pending" }
        end
      end
    end
    local YesNoPromptRenderer = require("libs.hgss.src.ui.YesNoPromptRenderer")
    local okPrompt, prompt = pcall(YesNoPromptRenderer.new, {
      cacheFs = owner._cacheFs,
      manifest = owner._uiManifest,
      graphics = owner._graphics,
      imagePool = owner._imagePool,
    })
    if not okPrompt then
      return failCleanup(owner, lease, "easy chat prompt failed: " .. tostring(prompt))
    end
    lease._prompt = prompt
    -- The prompt owns its independent borrows now: settle the temporary
    -- readiness-only interests immediately so no pending token outlives
    -- its consumer and the ordinary close cancels nothing it never used.
    -- A thrown cancellation is a preparation failure: retain the failed
    -- ticket for the remaining cleanup instead of committing an
    -- inconsistent state. A false return only means the pool already
    -- dropped the ticket, so bookkeeping still clears.
    for path in pairs(promptOnly) do
      local token = lease._tokens[path]
      if token ~= nil then
        local okCancel, cancelled = pcall(pool.cancel, pool, token)
        if not okCancel then
          return failCleanup(owner, lease, "easy chat prompt cancel failed: " .. tostring(cancelled))
        end
        lease._tokens[path] = nil
        for index = #lease._pendingTokens, 1, -1 do
          if lease._pendingTokens[index] == token then
            table.remove(lease._pendingTokens, index)
            break
          end
        end
      end
    end
    lease._promptOnly = {}
  end
  local EasyChatRenderer = require("libs.hgss.src.ui.EasyChatRenderer")
  local okRenderer, renderer = pcall(EasyChatRenderer.new, {
    manifest = manifest,
    images = images,
    graphics = owner._graphics,
    text0 = owner._text0,
    text1 = owner._text1,
    text4 = owner._text4,
    window = owner._window,
    prompt = lease._prompt,
  })
  if not okRenderer then
    return failCleanup(owner, lease, "easy chat renderer failed: " .. tostring(renderer))
  end
  lease._renderer = renderer
  local committed = {
    manifest = manifest,
    images = images,
    text0 = owner._text0,
    text1 = owner._text1,
    text4 = owner._text4,
    window = owner._window,
    prompt = lease._prompt,
    renderer = renderer,
  }
  lease._committed = committed
  return { kind = "ready", assets = committed }
end

-- Acquires the one active per-open lease: preparation polls the exact
-- easy-chat closure, admits its bounded referenced images through the
-- existing pool, and commits one whole asset bundle. A second concurrent
-- acquire is a composition error.
---@return table<string, unknown> lease with prepare/release
function EasyChatPresentationResources:acquire()
  assert(not self._released, "editor preparation is released")
  assert(self._lease == nil, "one editor lease owns the presented lifetime")
  local owner = self
  local lease = {
    _owner = owner,
    _released = false,
    _manifest = nil,
    _tokens = {},
    _pendingTokens = {},
    _acquired = {},
    _prompt = nil,
    _promptPaths = nil,
    _promptOnly = nil,
    _renderer = nil,
    _committed = nil,
  }
  function lease:prepare()
    if self._released then
      return { kind = "failed", error = "editor lease is released" }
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
-- only the owned prompt and renderer. Borrowed fonts, frame renderer, image pool,
-- filesystem, and derived request service stay alive. Returns the first
-- cleanup failure, if any.
---@return string? first cleanup failure
function EasyChatPresentationResources:release()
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

return EasyChatPresentationResources
