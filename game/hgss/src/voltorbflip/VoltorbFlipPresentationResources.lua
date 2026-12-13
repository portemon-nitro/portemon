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
  track(releaseOwned(lease, "_continuationCursor"))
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
  lease._cursorSpec = nil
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
  track(releaseOwned(lease, "_continuationCursor"))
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

-- Resolves the shared continuation-cursor atlas from the field UI
-- manifest: its pooled path, source cycle and timing, native
-- placement, and every frame style's three phase rects. A missing or
-- malformed cursor is a named preparation failure, never a ready
-- bundle without the arrow.
---@class VoltorbFlipPresentationResources.ContinuationSpec
---@field path string pooled cursor atlas path
---@field cycle integer[] source phase cycle
---@field framePrinterTicks integer fixed ticks per cursor phase
---@field placement { x: number, y: number, width: number, height: number } native placement
---@field atlasWidth number cursor atlas width
---@field atlasHeight number cursor atlas height
---@field styleCount integer frame styles carried by the manifest
---@field styles table<integer, { phases: table<integer, { x: number, y: number, width: number, height: number }> }> phase rects by zero-based style
---@param self VoltorbFlipPresentationResources
---@return VoltorbFlipPresentationResources.ContinuationSpec? spec
---@return string? failure
function VoltorbFlipPresentationResources:_continuationSpecFor()
  local frames = type(self._uiManifest) == "table" and self._uiManifest.dialogueFrames or nil
  local cursor = type(frames) == "table" and frames.continueCursor or nil
  if type(cursor) ~= "table" then
    return nil, "card game continuation cursor is missing from the field UI manifest"
  end
  local assets = type(self._uiManifest.assets) == "table" and self._uiManifest.assets or {}
  local entry = type(cursor.asset) == "string" and assets[cursor.asset] or nil
  local path = type(entry) == "table" and entry.image or nil
  local atlasWidth = type(entry) == "table" and entry.width or nil
  local atlasHeight = type(entry) == "table" and entry.height or nil
  if
    type(path) ~= "string"
    or path == ""
    or type(atlasWidth) ~= "number"
    or type(atlasHeight) ~= "number"
    or atlasWidth <= 0
    or atlasHeight <= 0
  then
    return nil, "card game continuation cursor asset is missing from the field UI manifest"
  end
  local cycle = cursor.cycle
  if type(cycle) ~= "table" or #cycle == 0 then
    return nil, "card game continuation cursor carries no phase cycle"
  end
  local cycleCopy = {}
  for index = 1, #cycle do
    local phase = cycle[index]
    if type(phase) ~= "number" or phase % 1 ~= 0 or phase < 0 or phase > 2 then
      return nil, "card game continuation cursor cycle names an unknown phase"
    end
    cycleCopy[index] = phase
  end
  local framePrinterTicks = cursor.framePrinterTicks
  if type(framePrinterTicks) ~= "number" or framePrinterTicks % 1 ~= 0 or framePrinterTicks <= 0 then
    return nil, "card game continuation cursor carries no phase timing"
  end
  local placement = cursor.placement
  if
    type(placement) ~= "table"
    or type(placement.x) ~= "number"
    or type(placement.y) ~= "number"
    or type(placement.width) ~= "number"
    or type(placement.height) ~= "number"
    or placement.width <= 0
    or placement.height <= 0
  then
    return nil, "card game continuation cursor carries no placement"
  end
  local styles = cursor.styles
  if type(styles) ~= "table" then
    return nil, "card game continuation cursor carries no frame styles"
  end
  local styleCount = 0
  for style in pairs(styles) do
    if type(style) ~= "number" or style % 1 ~= 0 or style < 0 then
      return nil, "card game continuation cursor carries an unknown frame style"
    end
    styleCount = styleCount + 1
  end
  if styleCount == 0 then
    return nil, "card game continuation cursor carries no frame styles"
  end
  local stylesCopy = {}
  for style = 0, styleCount - 1 do
    local styleEntry = styles[style]
    local phases = type(styleEntry) == "table" and styleEntry.phases or nil
    if type(phases) ~= "table" then
      return nil, "card game continuation cursor style " .. style .. " is missing"
    end
    local phasesCopy = {}
    for phase = 0, 2 do
      local rect = phases[phase]
      if
        type(rect) ~= "table"
        or type(rect.x) ~= "number"
        or type(rect.y) ~= "number"
        or type(rect.width) ~= "number"
        or type(rect.height) ~= "number"
        or rect.x < 0
        or rect.y < 0
        or rect.width <= 0
        or rect.height <= 0
        or rect.x + rect.width > atlasWidth
        or rect.y + rect.height > atlasHeight
      then
        return nil, "card game continuation cursor style " .. style .. " phase " .. phase .. " is invalid"
      end
      phasesCopy[phase] = { x = rect.x, y = rect.y, width = rect.width, height = rect.height }
    end
    stylesCopy[style] = { phases = phasesCopy }
  end
  return {
    path = path,
    cycle = cycleCopy,
    framePrinterTicks = framePrinterTicks,
    placement = { x = placement.x, y = placement.y, width = placement.width, height = placement.height },
    atlasWidth = atlasWidth,
    atlasHeight = atlasHeight,
    styleCount = styleCount,
    styles = stylesCopy,
  },
    nil
end

-- The prepared continuation cursor over its pooled atlas borrow: one
-- record carries the source cycle, timing, and placement plus every
-- style/phase quad built before commit. Releasing drains the quads
-- exactly once and never touches the borrowed image.
---@param spec VoltorbFlipPresentationResources.ContinuationSpec
---@return table<string, unknown> cursor record
local function newContinuationCursor(spec)
  local cursor = {
    path = spec.path,
    cycle = spec.cycle,
    framePrinterTicks = spec.framePrinterTicks,
    placement = spec.placement,
    quads = {},
  }
  ---@param self table<string, unknown>
  function cursor:release()
    local byStyle = self.quads --[[@as table<integer, table<integer, unknown>>]]
    local built = {}
    for _, phases in pairs(byStyle) do
      for phase, quad in pairs(phases) do
        phases[phase] = nil
        built[#built + 1] = quad
      end
    end
    self.quads = {}
    local firstFailure = nil
    for _, quad in ipairs(built) do
      local release = type(quad) == "table" and quad.release or nil
      if release == nil and type(quad) == "userdata" then
        local ok, value = pcall(function()
          local hostQuad = quad --[[@as love.Quad]]
          return hostQuad.release
        end)
        if ok then
          release = value
        end
      end
      if type(release) == "function" then
        local ok, failure = pcall(function()
          quad:release()
        end)
        if not ok and firstFailure == nil then
          firstFailure = tostring(failure)
        end
      end
    end
    if firstFailure ~= nil then
      error(firstFailure, 0)
    end
  end
  return cursor
end

-- Builds every style/phase quad over the borrowed cursor atlas. The
-- record joins the lease before construction starts, so a failure
-- after N quads unwinds exactly those N through lease cleanup.
---@param graphics table<string, unknown>?
---@param spec VoltorbFlipPresentationResources.ContinuationSpec
---@param cursor table<string, unknown>
local function buildContinuationCursorQuads(graphics, spec, cursor)
  assert(graphics ~= nil and type(graphics.newQuad) == "function", "the continuation cursor requires host graphics")
  local byStyle = cursor.quads --[[@as table<integer, table<integer, unknown>>]]
  for style = 0, spec.styleCount - 1 do
    local phases = {}
    byStyle[style] = phases
    for phase = 0, 2 do
      local rect = spec.styles[style].phases[phase]
      phases[phase] = graphics.newQuad(rect.x, rect.y, rect.width, rect.height, spec.atlasWidth, spec.atlasHeight)
    end
  end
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
  if lease._cursorSpec == nil then
    local cursorSpec, cursorFailure = owner:_continuationSpecFor()
    if cursorFailure ~= nil or cursorSpec == nil then
      return failCleanup(owner, lease, assert(cursorFailure, "a missing continuation cursor names its cause"))
    end
    lease._cursorSpec = cursorSpec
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
  local cursorSpec = assert(lease._cursorSpec, "prepared leases resolve their continuation cursor before commit")
  paths[#paths + 1] = cursorSpec.path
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
  -- The continuation cursor quads join the lease before construction
  -- so a partial build unwinds through the same cleanup, and only a
  -- complete quad set reaches the committed bundle below.
  local continuationCursor = newContinuationCursor(cursorSpec)
  lease._continuationCursor = continuationCursor
  local okCursor, cursorConstruction =
    pcall(buildContinuationCursorQuads, owner._graphics, cursorSpec, continuationCursor)
  if not okCursor then
    return failCleanup(owner, lease, "card game continuation cursor failed: " .. tostring(cursorConstruction))
  end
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
    continuationCursor = continuationCursor,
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
    _cursorSpec = nil,
    _continuationCursor = nil,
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
