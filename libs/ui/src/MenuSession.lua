-- One generic owner composing an ApplicationPresentation host session
-- with a MenuInteraction, so screens stop hand-rolling the publish
-- sequence: prepare the host candidate, resolve and validate its menu
-- token, prepare the menu publication, then adopt both sides with no
-- fallible work between the adoptions. A resolver or preparation
-- failure leaves the previous host/menu pair published intact. The
-- optional memo key lets a caller reuse a published plan while
-- status and measurement stay coherent under that key; the
-- caller alone guarantees that coherence, and a memo hit resyncs
-- the menu scope onto the remembered plan without re-resolving
-- the host candidate.

local MenuSurface = require("libs.ui.src.MenuSurface")

---@class MenuSession.Options
---@field presentation ApplicationPresentation the owned host presentation session
---@field interaction MenuInteraction the owned per-open menu interaction
---@field tokenOf fun(plan: ApplicationPlan): MenuSurface.Plan? extracts the menu token from a host candidate
---@field stageKinds (fun(view: table<string, unknown>): string[]?)? resolves the stage allowlist
---@field focusId (fun(view: table<string, unknown>): string?)? resolves the desired focus id
---@field requireToken boolean? when true, a candidate without a token is refused instead of retiring the menu scope

---@class MenuSession.PublishOptions
---@field memoKey string? caller-coherent reuse key; a hit returns the remembered plan untouched
---@field onPublish (fun(plan: ApplicationPlan))? runs after both sides adopt, before the retirement closure

---@class MenuSession.ReadyOutcome
---@field kind "ready"
---@field assets table<string, unknown> the ready bundle record
---@field adopt fun(): (fun(): string?)? adopts the bundle and returns the previous-bundle retirement closure, or nil

---@class MenuSession
---@field _presentation ApplicationPresentation
---@field _interaction MenuInteraction
---@field _tokenOf fun(plan: ApplicationPlan): MenuSurface.Plan?
---@field _stageKinds (fun(view: table<string, unknown>): string[]?)?
---@field _focusId (fun(view: table<string, unknown>): string?)?
---@field _requireToken boolean
---@field _memoKey string?
---@field _memoPlan ApplicationPlan?
---@field _disposed boolean
local MenuSession = {}
MenuSession.__index = MenuSession

---@param opts MenuSession.PublishOptions?
---@return string?, (fun(plan: ApplicationPlan))?
local function publishOptionsOf(opts)
  assert(opts == nil or type(opts) == "table", "menu session publication options must be a record")
  if opts == nil then
    return nil, nil
  end
  for key in pairs(opts) do
    assert(
      key == "memoKey" or key == "onPublish",
      "menu session publication options name unknown field " .. tostring(key)
    )
  end
  assert(
    opts.memoKey == nil or (type(opts.memoKey) == "string" and opts.memoKey ~= ""),
    "menu session memo key must be a nonempty string"
  )
  assert(opts.onPublish == nil or type(opts.onPublish) == "function", "menu session onPublish must be a callback")
  return opts.memoKey, opts.onPublish
end

---@param self MenuSession
---@param memoKey string?
---@param plan ApplicationPlan
local function remember(self, memoKey, plan)
  if memoKey == nil then
    self._memoKey = nil
    self._memoPlan = nil
  else
    self._memoKey = memoKey
    self._memoPlan = plan
  end
end

-- Prepares one coherent host/menu candidate pair without adopting
-- anything: build and validate the host candidate, resolve and
-- validate its menu token, compute the stage scope and the in-graph
-- focus id, then prepare the menu publication. When the token is nil
-- and no menu scope is live, no menu adoption is prepared; when a
-- scope is live, a nil token prepares its retirement.
---@param self MenuSession
---@param measurement DisplayMeasurement
---@param status table<string, unknown>
---@return fun(): ApplicationPlan adoptHost
---@return (fun(): MenuSurface.Plan?)? adoptMenu
local function preparePair(self, measurement, status)
  local candidate, adoptHost = self._presentation:prepare(measurement, status)
  local token = self._tokenOf(candidate)
  if token ~= nil then
    assert(MenuSurface.isPlan(token), "menu session candidates carry a genuine menu surface token")
  end
  if self._requireToken then
    assert(token ~= nil, "menu session candidates require their menu surface token")
  end
  ---@type table<string, unknown>
  local view = (status.view or status) --[[@as table<string, unknown>]]
  ---@type string[]?
  local allowedKinds = nil
  if self._stageKinds ~= nil then
    allowedKinds = self._stageKinds(view)
    assert(allowedKinds == nil or type(allowedKinds) == "table", "menu session stage kinds must be a kind array")
  end
  ---@type string?
  local publishFocusId = nil
  if token ~= nil and self._focusId ~= nil then
    local resolvedFocusId = self._focusId(view)
    if resolvedFocusId ~= nil then
      assert(
        type(resolvedFocusId) == "string" and resolvedFocusId ~= "",
        "menu session focus must name a nonempty target id"
      )
      -- An absent focus id is skipped here, never asserted: focus
      -- retention in the interaction still applies to its own focus.
      if MenuSurface.focusGraph(token)[resolvedFocusId] ~= nil then
        publishFocusId = resolvedFocusId
      end
    end
  end
  ---@type (fun(): MenuSurface.Plan?)?
  local adoptMenu = nil
  if token ~= nil or self._interaction:plan() ~= nil then
    adoptMenu = self._interaction:preparePublish(token, { allowedKinds = allowedKinds, focusId = publishFocusId })
  end
  return adoptHost, adoptMenu
end

---@param outcome unknown
---@return MenuSession.ReadyOutcome
local function validateOutcome(outcome)
  assert(type(outcome) == "table", "menu session asset publication needs its ready outcome record")
  for key in
    pairs(outcome --[[@as table<string, unknown>]])
  do
    assert(
      key == "kind" or key == "assets" or key == "adopt",
      "menu session ready outcome names unknown field " .. tostring(key)
    )
  end
  local record = outcome --[[@as table<string, unknown>]]
  assert(record.kind == "ready", "menu session asset publication needs a ready outcome")
  assert(type(record.assets) == "table", "menu session ready outcome needs its assets record")
  assert(type(record.adopt) == "function", "menu session ready outcome needs its adopt callback")
  return outcome --[[@as MenuSession.ReadyOutcome]]
end

---@param opts MenuSession.Options
---@return MenuSession
function MenuSession.new(opts)
  assert(type(opts) == "table", "menu session options must be a record")
  for key in pairs(opts) do
    assert(
      key == "presentation"
        or key == "interaction"
        or key == "tokenOf"
        or key == "stageKinds"
        or key == "focusId"
        or key == "requireToken",
      "menu session options name unknown field " .. tostring(key)
    )
  end
  assert(type(opts.presentation) == "table", "menu session needs its presentation session")
  assert(type(opts.presentation.prepare) == "function", "menu session presentation must prepare candidates")
  assert(type(opts.presentation.plan) == "function", "menu session presentation must publish plans")
  assert(type(opts.presentation.dispose) == "function", "menu session presentation must dispose")
  assert(type(opts.interaction) == "table", "menu session needs its menu interaction")
  assert(type(opts.interaction.preparePublish) == "function", "menu session interaction must prepare publications")
  assert(type(opts.interaction.plan) == "function", "menu session interaction must read its plan")
  assert(type(opts.interaction.publish) == "function", "menu session interaction must publish and retire plans")
  assert(type(opts.tokenOf) == "function", "menu session needs its token resolver")
  assert(opts.stageKinds == nil or type(opts.stageKinds) == "function", "menu session stage kinds must resolve stages")
  assert(opts.focusId == nil or type(opts.focusId) == "function", "menu session focus must resolve focus ids")
  assert(opts.requireToken == nil or type(opts.requireToken) == "boolean", "menu session requireToken must be a flag")
  return setmetatable({
    _presentation = opts.presentation,
    _interaction = opts.interaction,
    _tokenOf = opts.tokenOf,
    _stageKinds = opts.stageKinds,
    _focusId = opts.focusId,
    _requireToken = opts.requireToken == true,
    _memoKey = nil,
    _memoPlan = nil,
    _disposed = false,
  }, MenuSession)
end

-- Prepares (never adopts) the interaction resync onto the
-- remembered memo plan: every fallible step — token extraction
-- and genuineness, stage-scope and focus resolution, and the
-- interaction's own publication admission — runs here, so the
-- caller adopts the bundle and the menu in either order with no
-- failure able to split them. The interaction's prepare path owns
-- the same-plan fast path (identical token under an identical
-- scope skips revalidation), so a changed stage scope is always
-- re-admitted, never skipped by a weaker session-side check.
-- This is what lets a memo hit follow an excursion that published
-- nil into the interaction.
---@param self MenuSession
---@param status table<string, unknown>
---@return (fun(): MenuSurface.Plan?)? adoptMenu
local function prepareMemoMenu(self, status)
  local memoPlan = assert(self._memoPlan, "menu session memo resync needs the remembered plan")
  local token = self._tokenOf(memoPlan)
  if token == nil then
    if self._interaction:plan() ~= nil then
      return self._interaction:preparePublish(nil)
    end
    return nil
  end
  assert(MenuSurface.isPlan(token), "menu session candidates carry a genuine menu surface token")
  ---@type table<string, unknown>
  local view = (status.view or status) --[[@as table<string, unknown>]]
  ---@type string[]?
  local allowedKinds = nil
  if self._stageKinds ~= nil then
    allowedKinds = self._stageKinds(view)
    assert(allowedKinds == nil or type(allowedKinds) == "table", "menu session stage kinds must be a kind array")
  end
  ---@type string?
  local desiredFocusId = nil
  if self._focusId ~= nil then
    local resolvedFocusId = self._focusId(view)
    if resolvedFocusId ~= nil then
      assert(
        type(resolvedFocusId) == "string" and resolvedFocusId ~= "",
        "menu session focus must name a nonempty target id"
      )
      if MenuSurface.focusGraph(token)[resolvedFocusId] ~= nil then
        desiredFocusId = resolvedFocusId --[[@as string]]
      end
    end
  end
  return self._interaction:preparePublish(token, { allowedKinds = allowedKinds, focusId = desiredFocusId })
end

-- Publishes one coherent host/menu pair for the measurement and
-- status. A memo key equal to the remembered key, with a remembered
-- plan, returns that plan after resyncing the menu scope onto it:
-- the caller guarantees status and measurement stay coherent under
-- the key. Otherwise the host candidate and the menu token validate
-- before either side adopts, and no fallible work runs between the
-- two adoptions, so a failure leaves the previous pair published.
---@param measurement DisplayMeasurement
---@param status table<string, unknown>
---@param opts MenuSession.PublishOptions?
---@return ApplicationPlan
function MenuSession:publish(measurement, status, opts)
  local memoKey, onPublish = publishOptionsOf(opts)
  if memoKey ~= nil and memoKey == self._memoKey and self._memoPlan ~= nil then
    local memoPlan = self._memoPlan --[[@as ApplicationPlan]]
    local adoptMenu = prepareMemoMenu(self, status)
    if adoptMenu ~= nil then
      adoptMenu()
    end
    if onPublish ~= nil then
      onPublish(memoPlan)
    end
    return memoPlan
  end
  local adoptHost, adoptMenu = preparePair(self, measurement, status)
  adoptHost()
  if adoptMenu ~= nil then
    adoptMenu()
  end
  local plan = self._presentation:plan()
  if onPublish ~= nil then
    onPublish(plan)
  end
  remember(self, memoKey, plan)
  return plan
end

-- Publishes one coherent host/menu pair together with a ready asset
-- bundle. The outcome shape and the exact assets identity between
-- status and outcome validate loudly before anything prepares;
-- host and menu preparation then runs exactly as in `publish`
-- (a memo hit prepares the menu resync with the same admission
-- semantics), the bundle adopts, both sides adopt with no
-- fallible work between them, `onPublish` exposes the new
-- snapshot to its owner, and only then does the previous bundle
-- retire (its failure errors after adoption, before memoization,
-- with the new snapshot already published). When preparation
-- fails before adoption, this session neither adopts nor discards
-- the outcome: the caller who produced it owns its discard. A
-- memo hit adopts the outcome and the prepared resync in the same
-- order and returns the remembered plan.
---@param measurement DisplayMeasurement
---@param status table<string, unknown>
---@param outcome MenuSession.ReadyOutcome
---@param opts MenuSession.PublishOptions?
---@return ApplicationPlan
function MenuSession:publishWithAssets(measurement, status, outcome, opts)
  local ready = validateOutcome(outcome)
  assert(type(status) == "table", "menu session asset publication needs its status record")
  local statusRecord = status --[[@as table<string, unknown>]]
  assert(
    statusRecord.assets == ready.assets,
    "menu session asset publication needs the status to carry the outcome's exact assets"
  )
  local memoKey, onPublish = publishOptionsOf(opts)
  if memoKey ~= nil and memoKey == self._memoKey and self._memoPlan ~= nil then
    local memoPlan = self._memoPlan --[[@as ApplicationPlan]]
    local adoptMenu = prepareMemoMenu(self, status)
    local retire = ready.adopt()
    if adoptMenu ~= nil then
      adoptMenu()
    end
    if onPublish ~= nil then
      onPublish(memoPlan)
    end
    local failure = retire and retire() or nil
    if failure ~= nil then
      error(failure, 0)
    end
    return memoPlan
  end
  local adoptHost, adoptMenu = preparePair(self, measurement, status)
  local retire = ready.adopt()
  adoptHost()
  if adoptMenu ~= nil then
    adoptMenu()
  end
  local plan = self._presentation:plan()
  if onPublish ~= nil then
    onPublish(plan)
  end
  local failure = retire and retire() or nil
  if failure ~= nil then
    error(failure, 0)
  end
  remember(self, memoKey, plan)
  return plan
end

-- Forgets the remembered memo plan so the next publish resolves fresh.
function MenuSession:clearMemo()
  self._memoKey = nil
  self._memoPlan = nil
end

-- Retires the menu scope and disposes the presentation exactly once.
-- Both cleanups are attempted, the first failure is collected, and
-- it is rethrown at the end only when one occurred.
function MenuSession:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self._memoKey = nil
  self._memoPlan = nil
  local failure = nil
  local function track(ok, err)
    if not ok and failure == nil then
      failure = tostring(err)
    elseif ok and err ~= nil and failure == nil then
      failure = tostring(err)
    end
  end
  track(pcall(self._interaction.publish, self._interaction, nil))
  track(pcall(self._presentation.dispose, self._presentation))
  if failure ~= nil then
    error(failure, 0)
  end
end

return MenuSession
