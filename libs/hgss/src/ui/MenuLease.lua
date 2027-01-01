-- The generic per-open menu lease: one borrowed pool and graphics
-- host fund one bundle scope and one prepared-text owner for the
-- lifetime of an open menu, so features stop copying the
-- acquire/prepare/adopt/discard/release boilerplate of a single
-- staged candidate. Hooks bind once at acquire; the feature
-- supplies semantic demand, a manifest loader, a renderer builder,
-- a visual selection, declarative text specs, and builders for
-- its extra per-open assets — never the owners themselves.
-- Preparation advances demand, loads its manifest and builds its
-- renderer once, admits one declared visual selection through the
-- scope, prepares the declared text specs through the lease's own
-- text owner, and composes the committed assets record with the
-- exact scope and text products; an equivalent re-preparation
-- reuses the committed record itself. Every hook failure publishes
-- a failed outcome with the staged candidate discarded and the
-- committed generation untouched, and release returns the owned
-- renderer and every borrowed image exactly once. Borrowed pool
-- and graphics are never released here.

local MenuVisualBundle = require("libs.hgss.src.ui.MenuVisualBundle")
local PreparedMenuText = require("libs.hgss.src.ui.PreparedMenuText")

---@class MenuLeaseRendererContext
---@field manifest table<string, unknown>?
---@field projection unknown
---@field committedAssets table<string, unknown>?

-- The assets context deliberately carries no projection: the
-- builder runs only when the visual or text product changed, so
-- anything it derives must be invariant over projections that
-- produce those same products. Projection-varying data belongs
-- in the selection or the text specs, which are re-read per
-- preparation.
---@class MenuLeaseAssetsContext
---@field manifest table<string, unknown>?
---@field visuals PreparedMenuVisualTree
---@field texts PreparedMenuText.View
---@field renderer table<string, unknown>?

---@class MenuLeaseHooks
---@field demand? fun(projection: unknown): (boolean, string?)
---@field loadManifest? fun(): table<string, unknown>
---@field buildRenderer? fun(ctx: MenuLeaseRendererContext): table<string, unknown>?
---@field selection fun(manifest: table<string, unknown>?, projection: unknown, committedAssets: table<string, unknown>?): table<string, unknown>
---@field textSpecs? fun(manifest: table<string, unknown>?, projection: unknown): PreparedMenuText.Spec[]
---@field buildAssets fun(ctx: MenuLeaseAssetsContext): table<string, unknown>

---@class MenuLeaseStage
---@field candidate MenuVisualBundleCandidate
---@field assets table<string, unknown>
---@field texts PreparedMenuText.View

---@class MenuLeaseLease
---@field _owner MenuLease
---@field _released boolean
---@field _hooks MenuLeaseHooks
---@field _scope MenuVisualBundleScope
---@field _textOwner PreparedMenuText
---@field _manifest table<string, unknown>?
---@field _renderer table<string, unknown>?
---@field _rendererBuilt boolean
---@field _stage MenuLeaseStage?
---@field _committedAssets table<string, unknown>?
---@field prepare fun(self: MenuLeaseLease, projection: unknown, allowance: MenuVisualBundleAllowance): table<string, unknown>
---@field discard fun(self: MenuLeaseLease): string?
---@field release fun(self: MenuLeaseLease): string?
---@field committed fun(self: MenuLeaseLease): table<string, unknown>?

---@class MenuLease
---@field _pool table<string, unknown> borrowed session image owner
---@field _graphics love.graphics borrowed graphics host
---@field _lease MenuLeaseLease? the one active per-open lease
---@field _released boolean
---@field acquire fun(self: MenuLease, hooks: MenuLeaseHooks): MenuLeaseLease
---@field release fun(self: MenuLease): string?

local MenuLease = {}
MenuLease.__index = MenuLease

local Lease = {}
Lease.__index = Lease

---@param lease MenuLeaseLease
---@return string? first cleanup failure
local function releaseLeaseInterests(lease)
  local firstFailure = nil
  local renderer = lease._renderer
  lease._renderer = nil
  lease._rendererBuilt = false
  if renderer ~= nil then
    local ok, failure = pcall(renderer.release, renderer)
    if not ok then
      firstFailure = tostring(failure)
    elseif failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  local scope = lease._scope
  lease._scope = nil --[[@as MenuVisualBundleScope]]
  if scope ~= nil then
    local ok, failure = pcall(scope.release, scope)
    if not ok and firstFailure == nil then
      firstFailure = tostring(failure)
    elseif failure ~= nil and firstFailure == nil then
      firstFailure = tostring(failure)
    end
  end
  lease._stage = nil
  lease._manifest = nil
  lease._committedAssets = nil
  lease._textOwner = nil --[[@as PreparedMenuText]]
  return firstFailure
end

-- Drops only the staged candidate: committed visuals, the stable
-- renderer, and the text cache stay exactly as published.
---@param lease MenuLeaseLease
---@return string? first cleanup failure
local function discardStage(lease)
  lease._stage = nil
  local scope = lease._scope
  if scope == nil then
    return nil
  end
  local ok, failure = pcall(scope.discard, scope)
  if not ok then
    return tostring(failure)
  end
  if failure ~= nil then
    return tostring(failure)
  end
  return nil
end

---@param lease MenuLeaseLease
---@param primary string preparation failure that triggered cleanup
---@return table<string, unknown> failed outcome carrying both causes
local function failStage(lease, primary)
  local cleanup = discardStage(lease)
  if cleanup ~= nil then
    return { kind = "failed", error = primary .. "; discard: " .. tostring(cleanup) }
  end
  return { kind = "failed", error = primary }
end

---@param hooks unknown
---@return MenuLeaseHooks
local function admitHooks(hooks)
  assert(type(hooks) == "table", "menu lease preparation requires its hooks")
  local record = hooks --[[@as table<string, unknown>]]
  assert(type(record.demand) == "function" or record.demand == nil, "menu lease demand is a function")
  assert(
    type(record.loadManifest) == "function" or record.loadManifest == nil,
    "menu lease manifest loading is a function"
  )
  assert(
    type(record.buildRenderer) == "function" or record.buildRenderer == nil,
    "menu lease renderer building is a function"
  )
  assert(type(record.selection) == "function", "menu lease preparation requires its selection hook")
  assert(record.texts == nil, "menu lease texts hook is removed: declare textSpecs instead")
  assert(type(record.textSpecs) == "function" or record.textSpecs == nil, "menu lease text specs are a function")
  assert(type(record.buildAssets) == "function", "menu lease preparation requires its asset builder")
  return hooks --[[@as MenuLeaseHooks]]
end

---@param lease MenuLeaseLease
---@param projection unknown
---@param allowance MenuVisualBundleAllowance
---@return table<string, unknown> preparation outcome
local function prepareLease(lease, projection, allowance)
  local hooks = lease._hooks
  -- A new preparation supersedes any staged candidate before the
  -- semantic gate: even a pending return must not leave the previous
  -- adoption closure looking current.
  lease._stage = nil

  if hooks.demand ~= nil then
    local demand = hooks.demand --[[@as fun(projection: unknown): (boolean, string?)]]
    local okDemand, ready, failure = pcall(demand, projection)
    if not okDemand then
      return failStage(lease, tostring(ready))
    end
    if failure ~= nil then
      return failStage(lease, tostring(failure))
    end
    if ready ~= true then
      return { kind = "pending" }
    end
  end

  if lease._manifest == nil and hooks.loadManifest ~= nil then
    local loadManifest = hooks.loadManifest --[[@as fun(): table<string, unknown>]]
    local okManifest, manifest = pcall(loadManifest)
    if not okManifest or type(manifest) ~= "table" then
      return failStage(lease, "menu lease manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest --[[@as table<string, unknown>]]
  end
  local manifest = lease._manifest

  if not lease._rendererBuilt and hooks.buildRenderer ~= nil then
    local buildRenderer = hooks.buildRenderer --[[@as fun(ctx: MenuLeaseRendererContext): table<string, unknown>?]]
    local okRenderer, renderer = pcall(buildRenderer, {
      manifest = manifest,
      projection = projection,
      committedAssets = lease._committedAssets,
    })
    if not okRenderer then
      return failStage(lease, "menu lease renderer failed: " .. tostring(renderer))
    end
    local built = renderer --[[@as unknown]]
    if built ~= nil then
      local valid = (type(built) == "table" or type(built) == "userdata")
        and type((built --[[@as table<string, unknown>]]).release) == "function"
      if not valid then
        return failStage(lease, "menu lease renderer failed: the renderer does not meet the release contract")
      end
    end
    lease._renderer = built --[[@as table<string, unknown>?]]
    lease._rendererBuilt = true
  end

  local selectionHook = hooks.selection
  local okSelection, selection = pcall(selectionHook, manifest, projection, lease._committedAssets)
  if not okSelection then
    return failStage(lease, tostring(selection))
  end
  assert(type(selection) == "table", "menu lease selection publishes its bundle selection")

  local scope = assert(lease._scope, "a live menu lease owns its bundle scope")
  local result = scope:prepare(selection --[[@as table<string, unknown>]], allowance)
  if result.kind == "pending" then
    return { kind = "pending" }
  end
  if result.kind == "failed" then
    return { kind = "failed", error = assert(result.error, "a failed preparation names its cause") }
  end
  local candidate = assert(result.candidate, "a ready preparation carries its candidate")
  local visuals = assert(result.assets, "a ready preparation carries its prepared tree")

  -- The lease alone prepares text: the feature declares specs and
  -- the lease's text owner builds (or reuses) the candidate. Text
  -- preparation is synchronous, so a failure discards the staged
  -- visual candidate whole and reports failed — never pending.
  local candidateTexts
  if hooks.textSpecs ~= nil then
    local textSpecsHook = assert(hooks.textSpecs, "menu lease text specs hook")
    local textOwner = assert(lease._textOwner, "a live menu lease owns its text owner")
    local okSpecs, specs = pcall(textSpecsHook, manifest, projection)
    if not okSpecs then
      return failStage(lease, tostring(specs))
    end
    local specList = specs --[[@as PreparedMenuText.Spec[] ]]
    local okTexts, texts = pcall(function()
      return textOwner:prepareCandidate(specList)
    end)
    if not okTexts then
      return failStage(lease, tostring(texts))
    end
    candidateTexts = texts --[[@as PreparedMenuText.View]]
  else
    local textOwner = assert(lease._textOwner, "a live menu lease owns its text owner")
    candidateTexts = textOwner:committed()
  end

  -- Equivalent preparations retain the committed assets record
  -- itself: only a changed visual tree or text view allocates one.
  local assets = lease._committedAssets
  if assets == nil or assets.visuals ~= visuals or assets.texts ~= candidateTexts then
    local built = nil
    do
      local okAssets, builtAssets = pcall(hooks.buildAssets, {
        manifest = manifest,
        visuals = visuals,
        texts = candidateTexts,
        renderer = lease._renderer,
      })
      if not okAssets then
        return failStage(lease, tostring(builtAssets))
      end
      built = builtAssets --[[@as unknown]]
    end
    assert(type(built) == "table", "menu lease asset builder publishes its assets table")
    assets = built --[[@as table<string, unknown>]]
    -- The lease assembles the canonical envelope itself: whatever
    -- the builder placed under visuals/texts is replaced by the
    -- exact owner products of this candidate, so the committed
    -- record can never point at foreign or stale products.
    assets.visuals = visuals
    assets.texts = candidateTexts
  end
  local committedAssets = assets --[[@as table<string, unknown>]]
  local adoptedStage = false
  local stage = {
    candidate = candidate,
    assets = committedAssets,
    texts = candidateTexts,
  }
  lease._stage = stage
  local textOwner = assert(lease._textOwner, "a live menu lease owns its text owner")
  ---@return fun(): string?
  local function adopt()
    assert(not adoptedStage, "a menu lease candidate adopts exactly once")
    assert(lease._stage == stage, "a superseded or discarded menu lease candidate cannot be adopted")
    adoptedStage = true
    -- Visuals and text commit as one transaction: nothing fallible
    -- runs between the scope adoption and the text adoption, so a
    -- failure cannot publish one half without the other.
    local retire = scope:adopt(stage.candidate)
    textOwner:adopt(stage.texts)
    lease._stage = nil
    lease._committedAssets = stage.assets
    return retire
  end
  return { kind = "ready", assets = committedAssets, adopt = adopt }
end

---@param opts { pool: table<string, unknown>, graphics: love.graphics }
---@return MenuLease
function MenuLease.new(opts)
  assert(type(opts) == "table", "menu lease preparation requires its options")
  assert(type(opts.pool) == "table", "menu leases borrow the shared image owner")
  assert(
    type(opts.graphics) == "table" and type(opts.graphics.newQuad) == "function",
    "menu leases borrow their graphics host"
  )
  return setmetatable({
    _pool = opts.pool,
    _graphics = opts.graphics,
    _lease = nil,
    _released = false,
  }, MenuLease)
end

-- Acquires the one active per-open lease: one bundle scope and one
-- prepared-text owner serve every preparation of the open, under
-- the hooks bound here for the whole lifetime.
---@param hooks MenuLeaseHooks
---@return MenuLeaseLease
function MenuLease:acquire(hooks)
  assert(not self._released, "menu lease preparation is released")
  assert(self._lease == nil, "one menu lease owns the presented lifetime")
  local admittedHooks = admitHooks(hooks)
  local scope = MenuVisualBundle.new(self._pool, self._graphics)
  local lease = setmetatable({
    _owner = self,
    _released = false,
    _hooks = admittedHooks,
    _scope = scope,
    _textOwner = PreparedMenuText.new(),
    _manifest = nil,
    _renderer = nil,
    _rendererBuilt = false,
    _stage = nil,
    _committedAssets = nil,
  }, Lease) --[[@as MenuLeaseLease]]
  self._lease = lease
  return lease
end

-- Idempotent release of the owner lifetime: invalidates the active
-- lease and returns every acquired image lease exactly once,
-- releasing only the owned renderer. The borrowed image pool and
-- graphics host stay alive.
---@return string? first cleanup failure
function MenuLease:release()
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

---@param projection unknown
---@param allowance MenuVisualBundleAllowance image-admission budget only; text preparation is synchronous
---@return table<string, unknown> preparation outcome
function Lease:prepare(projection, allowance)
  if self._released then
    return { kind = "failed", error = "menu lease is released" }
  end
  assert(
    type(allowance) == "table"
      and type(allowance.remaining) == "number"
      and allowance.remaining >= 0
      and allowance.remaining % 1 == 0,
    "menu lease preparation requires the caller's shared allowance"
  )
  local ok, outcome = pcall(prepareLease, self, projection, allowance)
  if not ok then
    return failStage(self, tostring(outcome))
  end
  return outcome --[[@as table<string, unknown>]]
end

---@return table<string, unknown>? the last adopted assets record
function Lease:committed()
  return self._committedAssets
end

--- Drops only the staged candidate, keeping the committed
-- generation and the stable renderer.
---@return string? first cleanup failure
function Lease:discard()
  if self._released then
    return nil
  end
  return discardStage(self)
end

--- Releases the per-open lease, returning every acquired image
-- lease exactly once after the owned renderer releases.
---@return string? first cleanup failure
function Lease:release()
  if self._released then
    return nil
  end
  self._released = true
  local failure = nil
  local owner = self._owner
  if not owner._released then
    failure = releaseLeaseInterests(self)
  end
  if owner._lease == self then
    owner._lease = nil
  end
  return failure
end

return MenuLease
