-- The concrete party-screen application: the per-open wrapper binding
-- the native fixed-tick controller to one presentation session. Each tick
-- resolves a complete plan against fresh display facts, maps one ordered
-- batch, advances the controller once, then resolves again for the
-- resulting snapshot without advancing semantic clocks. Geometry lives in
-- the session, never in the host; a measurement change cancels held
-- presses through both owners. Construction is failure-safe: a failed
-- session or controller releases whatever the open acquired. Missing
-- production capabilities fail at construction, never on first draw.
-- Intents and completions forward to the controller; only the final close
-- record translates for the host.

local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local MenuSurface = require("libs.ui.src.MenuSurface")
local PartyScreenController = require("libs.hgss.src.ui.PartyScreenController")
local PartyScreenInterface = require("game.hgss.src.field.PartyScreenInterface")
local PartyScreenLayout = require("libs.hgss.src.ui.PartyScreenLayout")
local PartyScreenModel = require("libs.hgss.src.ui.PartyScreenModel")
local PartyMenuSurface = require("libs.hgss.src.ui.PartyMenuSurface")

---@class PartyScreenState
---@field _manifest table<string, unknown> the validated party presentation manifest
---@field _policy table<string, unknown> the injected action policy
---@field _promptShape table<string, unknown> the yes/no prompt shape for confirmations
---@field _context string the named party context for this open
---@field _targetPromptKey ("giveTarget"|"useTarget"|"teachTarget")? the lower prompt for item target contexts
---@field _item { key: string, bagRevision: integer }? the pending item for give continuation and target contexts
---@field _measureDisplay fun(): DisplayMeasurement the live display facts
---@field _prepareIcons fun(iconKeys: string[]): boolean, string?
---@field _cancelIconPreparation fun()
---@field _preparationState "pending"|"ready"|"failed"
---@field _preparationError string?
---@field _preparedKeys string?
---@field _preparationReleased boolean
---@field _revealPhase "opening"|"interactive"? the post-preparation lifecycle; nil while icons are not ready
---@field _revealFirst integer the completed steps of the first-pane leg (0..6)
---@field _revealSecond integer the completed steps of the second-pane leg (0..6)
---@field _settleTicks integer gated interactive ticks remaining before input forwards
---@field _detailOverlay boolean the wrapper-owned host toggle for the one-display detail overlay; never persisted, never native state
---@field _controller PartyScreenController
---@field _menuInteraction MenuInteraction the one per-open interaction the screen publishes admitted menu tokens into
---@field _session ApplicationPresentation the per-open presentation session
---@field _signature string? the measurement signature behind the accepted plan
---@field _menuKey string? the spec fingerprint behind the accepted menu token, nil outside the menu scope
---@field _acceptedCancellable boolean? the cancel permission behind the accepted plan
---@field _disposed boolean
local PartyScreenState = {}
PartyScreenState.__index = PartyScreenState

-- The fallback browse policy when a screen injects no action policy: only locally completable branches stay reachable. Switch reorders through the delayed swap; Quit dismisses back to browse while root cancel closes. Summary, held-item, mail, and field-move branches arrive with their owning flows, never as silent no-ops.
---@param service HgssMonService
---@param labels table<string, unknown>?
---@return table<string, unknown> the browse action policy
local function productionPolicy(service, labels)
  local function text(key, fallback)
    if type(labels) == "table" and type(labels[key]) == "string" then
      return labels[key]
    end
    return fallback
  end
  local function menuFor(_, _)
    local entries = {}
    if service:partyCount() >= 2 then
      entries[#entries + 1] = { kind = "switch", label = text("switch", "SWITCH") }
    end
    entries[#entries + 1] = { kind = "quit", label = text("quit", "QUIT") }
    return entries
  end
  local function unreachable(submenuKind)
    error("party composition offers no " .. tostring(submenuKind) .. " submenus", 2)
  end
  local function submenuFor(_, menuKind)
    unreachable(menuKind)
    return {}
  end
  local function evaluateTarget(_, _)
    return { compatible = true }
  end
  return { menuFor = menuFor, submenuFor = submenuFor, evaluateTarget = evaluateTarget }
end

---@param manifest table<string, unknown>?
---@return table<string, unknown>? display labels or nil without a manifest
local function manifestLabels(manifest)
  if type(manifest) ~= "table" then
    return nil
  end
  local text = manifest.text
  if type(text) ~= "table" then
    return nil
  end
  local labels = text.labels
  if type(labels) ~= "table" then
    return nil
  end
  return labels
end

---@class PartyScreenState.Options
---@field service HgssMonService the live mon service
---@field manifest table<string, unknown> the validated party presentation manifest
---@field actionPolicy table<string, unknown>? the action policy (defaults to the production browse policy)
---@field uiManifest table<string, unknown>? the field-UI manifest carrying the yes/no prompt shape
---@field selectionOnly boolean? true to show a picker without wiring a live reorder callback (pick contexts only)
---@field isEligible (fun(slot: integer): boolean)? slot eligibility predicate (defaults to every slot)
---@field canCancel boolean? false blocks cancel at the input boundary (defaults to true)
---@field context string? the named party context (defaults to browse)
---@field targetPromptKey ("giveTarget"|"useTarget"|"teachTarget")? the lower prompt for item target contexts
---@field compatStamp table<integer, string>? per-slot target compat stamps for item target contexts
---@field item { key: string, bagRevision: integer }? the pending item for give continuation and target contexts
---@field measureDisplay fun(): DisplayMeasurement the current display facts
---@field initialFocus integer|"cancel"? the opening cursor (defaults to the nearest selectable node)
---@field initialMessage { templateKey: "giveHeldItem"|"switchHeldResult", displayName: string, itemNames: string[] }? Party-owned held-item result on entry
---@field resume { slot: integer }? resumption of a flow-owned dialogue: the controller emits a continue intent for the slot once interactive (browse returns to browse, teach targets return to the target pick)
---@field overrides table<string, unknown>? per-case function overrides for this application
---@field prepareIcons fun(iconKeys: string[]): boolean, string? required icon preparation collaborator
---@field cancelIconPreparation fun() required preparation release collaborator
---@field effect fun(sequence: string)? the borrowed Party semantic sound boundary forwarded to the native controller

---@param opts PartyScreenState.Options
---@return PartyScreenState
function PartyScreenState.new(opts)
  assert(type(opts) == "table", "the party screen requires options")
  local service = assert(opts.service, "the party screen requires the live mon service")
  assert(type(opts.measureDisplay) == "function", "the party screen requires the display facts")
  assert(type(opts.prepareIcons) == "function", "the party screen requires its icon preparation")
  assert(type(opts.cancelIconPreparation) == "function", "the party screen requires its preparation release")
  if opts.effect ~= nil then
    assert(type(opts.effect) == "function", "the party sound boundary is a function")
  end
  assert(
    type(service.partyCount) == "function" and service:partyCount() > 0,
    "the party screen requires a non-empty party"
  )
  local manifest = assert(opts.manifest, "the party screen requires the validated party manifest")
  assert(type(manifest) == "table", "the party screen requires the validated party manifest")
  -- The modal take confirmation binds the generated prompt shape; a
  -- missing definition fails the open instead of falling back.
  local promptShape
  if opts.uiManifest ~= nil then
    local promptSection = assert(opts.uiManifest.yesNoPrompt, "the field-UI manifest carries the prompt section")
    assert(type(promptSection) == "table", "the field-UI manifest carries the prompt section")
    local promptShapes = assert(promptSection.shapes, "the prompt section carries its shape map")
    promptShape = assert(promptShapes.compact, "the field-UI manifest carries the compact prompt shape")
  end
  local context = opts.context or "browse"
  assert(
    context == "browse"
      or context == "pick"
      or context == "item_target"
      or context == "give_target"
      or context == "give_resume"
      or context == "daycare_store"
      or context == "npc_trade"
      or context == "revive_all",
    "the party screen requires a named context"
  )
  local targetPromptKey = opts.targetPromptKey
  if context == "give_target" then
    assert(targetPromptKey == "giveTarget", "give targets require the Give prompt")
  elseif context == "item_target" then
    assert(
      targetPromptKey == "useTarget" or targetPromptKey == "teachTarget",
      "item targets require the Use or Teach prompt"
    )
  else
    assert(targetPromptKey == nil, "only target contexts carry a target prompt")
  end
  local selectionOnly = opts.selectionOnly == true
  local isEligible = opts.isEligible
  assert(isEligible == nil or type(isEligible) == "function", "slot eligibility arrives as a predicate")
  local compatStamp = opts.compatStamp
  assert(compatStamp == nil or type(compatStamp) == "table", "compat stamps arrive as a record")
  local canCancel = opts.canCancel
  if canCancel == nil then
    canCancel = true
  end
  assert(type(canCancel) == "boolean", "cancel permission must be a boolean")
  local menuInteraction = MenuInteraction.new()
  local self = setmetatable({
    _manifest = manifest,
    _policy = opts.actionPolicy or productionPolicy(service, manifestLabels(manifest)),
    _promptShape = promptShape,
    _context = context,
    _targetPromptKey = targetPromptKey,
    _item = opts.item,
    _measureDisplay = opts.measureDisplay,
    _prepareIcons = opts.prepareIcons,
    _cancelIconPreparation = opts.cancelIconPreparation,
    _preparationState = "pending",
    _preparationError = nil,
    _preparedKeys = nil,
    _preparationReleased = false,
    _revealPhase = nil,
    _revealFirst = 0,
    _revealSecond = 0,
    _settleTicks = 0,
    _detailOverlay = false,
    _menuInteraction = menuInteraction,
    _signature = nil,
    _menuKey = nil,
    _acceptedCancellable = nil,
    _disposed = false,
  }, PartyScreenState)
  local function refreshModel()
    return PartyScreenModel.build(service, { isEligible = isEligible, compatStamp = compatStamp })
  end
  local swapPort = nil
  if not selectionOnly then
    local function partyRevision()
      return service:partyRevision()
    end
    local function swapPartyMons(a, b)
      service:swapPartyMons(a, b)
    end
    swapPort = {
      partyRevision = partyRevision,
      swapPartyMons = swapPartyMons,
    }
  end
  local wrapper = self
  local function resolveLayout()
    return wrapper:resolveLayout()
  end
  local controller
  local session
  local built, buildErr = pcall(function()
    -- The controller is built first (its layout resolver is lazy) so
    -- its executable chooseEntry handlers are the bindings the
    -- production menu plans admit under.
    controller = PartyScreenController.new({
      context = context,
      initialFocus = opts.initialFocus,
      initialMessage = opts.initialMessage,
      resume = opts.resume,
      allowCancel = canCancel,
      model = {
        refresh = refreshModel,
      },
      layout = resolveLayout,
      swap = swapPort,
      actionPolicy = self._policy,
      promptShape = self._promptShape,
      item = self._item,
      effect = opts.effect,
      menuInteraction = menuInteraction,
    })
    session = ApplicationPresentation.new(
      PartyScreenInterface.defaults(manifest, assert(controller):menuCommands()),
      opts.overrides
    )
  end)
  if not built then
    if session ~= nil then
      session:dispose()
    end
    if controller ~= nil then
      controller:dispose()
    end
    error(buildErr, 0)
  end
  self._controller = assert(controller, "the party screen requires its native controller")
  self._session = assert(session, "the party screen requires its presentation session")
  local resolveOk, resolveErr = pcall(function()
    self:_resolveSession(self:_measured(), self:_view())
  end)
  if not resolveOk then
    self._controller:dispose()
    self._session:dispose()
    error(resolveErr, 0)
  end
  return self
end

---@return DisplayMeasurement
function PartyScreenState:_measured()
  local measurement = self._measureDisplay()
  return assert(measurement, "the party screen requires current display facts")
end

-- The icon keys behind the current facts: occupied slots only, in slot
-- order. Facts come from the controller-owned projection, never a
-- second model. Read-only: preparation advances on update, never on
-- status/draw.
---@return string[] keys
---@return string joined
function PartyScreenState:_currentIconKeys()
  local controller = assert(self._controller, "the party screen keeps its controller")
  local facts = controller:refreshFacts()
  local keys = {}
  for _, slot in ipairs(assert(facts.slots, "party facts carry six slot records")) do
    if slot.occupied and type(slot.iconKey) == "string" then
      keys[#keys + 1] = slot.iconKey
    end
  end
  return keys, table.concat(keys, "\0")
end

-- The resolved layout for the preparation wait screen, measured against
-- the current display facts. Ready draws resolve through the session
-- plan instead; this layout only places the wait/failure copy.
---@return PartyScreenLayoutResolved
function PartyScreenState:_layout()
  local measurement = self:_measured()
  return PartyScreenLayout.resolve({
    manifest = self._manifest,
    width = measurement.width,
    height = measurement.height,
    cancellable = self._controller:cancellable(),
  })
end

---@return table<string, unknown> the controller snapshot plus the wrapper-owned host overlay flag and reveal progress for resolvers and renderers
function PartyScreenState:_view()
  ---@type table<string, unknown>
  local view = {}
  for key, value in pairs(self._controller:status()) do
    view[key] = value
  end
  view.detailOverlay = self._detailOverlay == true
  if self._targetPromptKey ~= nil then
    view.targetPromptKey = self._targetPromptKey
  end
  if self._revealPhase ~= nil then
    view.phase = self._revealPhase
    if self._revealPhase == "opening" then
      view.opening = { subStep = self._revealFirst, mainStep = self._revealSecond }
    end
  end
  return view
end

-- The canonical logical content the controller hits against: the current
-- plan's content, never a separately computed host layout.
---@return table<string, unknown>
function PartyScreenState:resolveLayout()
  local plan = self._session:plan()
  return assert(plan.content, "the party plan carries its canonical content")
end

-- Re-resolves host placement without advancing icon preparation or the Party clock.
-- A pending/failed wait record is not a semantic view: re-resolve from the
-- canonical controller snapshot so placement never inherits wait metadata.
---@param view table<string, unknown>?
---@return table<string, unknown> current presentation plan
function PartyScreenState:refreshPresentation(view)
  assert(not self._disposed, "a disposed party wrapper refreshes nothing")
  if type(view) == "table" and view.preparationState ~= nil and view.preparationState ~= "ready" then
    return self:_resolveSession(self:_measured(), self:_view())
  end
  return self:_resolveSession(self:_measured(), view or self:_view())
end

-- The published plan is the native-like one-display shape exactly when
-- it carries only the interaction pane, optionally followed by the
-- noninteractive host overlay: content-only, or content plus overlay.
-- Any detail pane marks a paired composition, and any other pane
-- identity marks a custom override; neither is a toggle target.
---@param plan table<string, unknown>
---@return boolean
local function isNativeLikePlan(plan)
  local panes = plan.panes
  if type(panes) ~= "table" then
    return false
  end
  if #panes == 1 then
    local only = panes[1]
    return only.id == "content" and only.interactive == true
  end
  if #panes == 2 then
    local first = panes[1]
    local second = panes[2]
    return first.id == "content"
      and first.interactive == true
      and second.id == "overlay"
      and second.interactive == false
  end
  return false
end

-- Whether the menu facts behind the accepted plan moved since its
-- publication. The accepted spec fingerprint (owned here, committed
-- only when a candidate adopts) is the one comparison; the pure
-- PartyMenuSurface.key derives it from the view. A rejected candidate
-- leaves the accepted key untouched, so the next tick retries.
---@param view table<string, unknown>
---@return boolean
function PartyScreenState:_menuChanged(view)
  local spec = PartyMenuSurface.specFromStatus(view)
  return PartyMenuSurface.key(spec) ~= self._menuKey
end

-- The cancel permission a view resolves its content with: an explicit
-- boolean rides the view, anything else takes the controller default.
---@param view table<string, unknown>
---@return boolean
local function cancellableOf(view)
  local cancellable = view.cancellable
  if type(cancellable) == "boolean" then
    return cancellable
  end
  return true
end

-- Resolves and publishes one plan through the presentation session as
-- one coherent adoption: prepare the host candidate, validate the
-- menu token against the logical scope, adopt the host plan, publish
-- the identical token into the stable interaction, then commit the
-- accepted facts. A candidate that fails preparation or validation
-- changes neither the accepted pair nor any accepted marker, and a
-- held press or feedback sequence survives it. Only a successfully
-- adopted measurement change retires the controller's pointer capture
-- (the session already queued its own cancellation at adoption).
---@param measurement DisplayMeasurement
---@param view table<string, unknown>
---@return table<string, unknown>
function PartyScreenState:_resolveSession(measurement, view)
  local spec = PartyMenuSurface.specFromStatus(view)
  local candidate, adopt = self._session:prepare(measurement, view)
  local token = candidate.content.menuSurface
  if spec ~= nil then
    assert(MenuSurface.isPlan(token), "an open party menu requires its admitted menu surface")
  elseif token ~= nil then
    assert(MenuSurface.isPlan(token), "a published party menu surface must be admitted")
  end
  local signatureChanged = self._signature ~= nil and measurement.signature ~= self._signature
  -- Validate the menu candidate before either side adopts: a
  -- contract rejection then retains the host/menu pair untouched.
  -- Scope exit is the one tokenless publication: outside the menu
  -- scope the interaction already holds no plan, and republishing
  -- nil would pointlessly retire feedback/focus it does not hold.
  local retiring = token == nil and self._menuInteraction:plan() ~= nil
  ---@type (fun(): MenuSurface.Plan?)?
  local adoptMenu = nil
  if token ~= nil or retiring then
    adoptMenu = self._menuInteraction:preparePublish(token --[[@as MenuSurface.Plan?]])
  end
  adopt()
  if adoptMenu ~= nil then
    adoptMenu()
  end
  self._menuKey = PartyMenuSurface.key(spec)
  self._signature = measurement.signature
  self._acceptedCancellable = cancellableOf(view)
  if signatureChanged then
    self._controller:cancelPointerCapture()
  end
  return candidate
end

-- One fixed tick: cancel stale presses across measurement changes,
-- map once through the published plan, advance the controller once, and
-- republish only when the visible plan inputs demand it. The published
-- plan is reused while the host signature, the native-like shape, and
-- overlay visibility still match; a host menu toggle publishes the
-- changed hit geometry once before the remaining batch maps, never as a
-- redundant pre-toggle plan plus a second publish. pointer_cancel flows
-- in batch order; the controller absorbs it without changing selection.
---@param uiInput table[]
function PartyScreenState:updateFixed(uiInput)
  assert(not self._disposed, "a disposed party wrapper steps nothing")
  local keys, joined = self:_currentIconKeys()
  if self._preparedKeys ~= joined then
    self._preparedKeys = joined
    self._preparationState = "pending"
    self._preparationError = nil
  end
  if self._preparationState == "pending" then
    local ready, failure = self._prepareIcons(keys)
    if failure ~= nil then
      self._preparationState = "failed"
      self._preparationError = tostring(failure)
    elseif ready then
      self._preparationState = "ready"
      self._preparationError = nil
    end
  end
  if self._preparationState ~= "ready" then
    -- While waiting the screen stays cancellable but discards every other
    -- activation: held input must never replay once readiness arrives.
    local cancellations = {}
    for _, event in ipairs(assert(uiInput, "the party input must be an event list")) do
      assert(type(event) == "table" and type(event.type) == "string", "party events need a type")
      if event.type == "cancel" then
        cancellations[#cancellations + 1] = event
      end
    end
    if #cancellations > 0 then
      self._controller:updateFixed(cancellations)
    end
    return
  end
  -- The opening reveal runs before any controller input: the ready tick
  -- publishes fully covered panes, the next twelve fixed ticks clear the
  -- first pane then the second one step per tick, the following tick
  -- hands over to the interactive phase, and one settling tick after the
  -- handover still drops its batch so the batch completing the reveal and
  -- the batch arriving on the first interactive tick can never act or
  -- replay. Every gated batch is validated and discarded, never queued.
  if self._revealPhase == nil then
    self._revealPhase = "opening"
    self._revealFirst = 0
    self._revealSecond = 0
    self._settleTicks = 0
  elseif self._revealPhase == "opening" then
    if self._revealFirst < 6 then
      self._revealFirst = self._revealFirst + 1
    elseif self._revealSecond < 6 then
      self._revealSecond = self._revealSecond + 1
    else
      self._revealPhase = "interactive"
      self._settleTicks = 2
    end
  end
  if self._revealPhase == "opening" or self._settleTicks > 0 then
    for _, event in ipairs(assert(uiInput, "the party input must be an event list")) do
      assert(type(event) == "table" and type(event.type) == "string", "party events need a type")
    end
    if self._settleTicks > 0 then
      self._settleTicks = self._settleTicks - 1
    end
    local measurement = self:_measured()
    self:_resolveSession(measurement, self:_view())
    return
  end
  local session = self._session
  local measurement = self:_measured()
  local raw = assert(uiInput, "the party input must be an event list")
  -- Any accepted fact stale against the live snapshot republishes
  -- before input maps: a new measurement signature, a moved menu spec,
  -- a changed cancel permission, or a host-overlay shape the accepted
  -- plan does not show. A rejected candidate aborts the tick with the
  -- accepted pair intact, and the next tick retries the same check.
  local preView = self:_view()
  local published = session:plan()
  local overlayStale = isNativeLikePlan(published) and (#published.panes == 2) ~= (self._detailOverlay == true)
  if
    (measurement.signature ~= nil and measurement.signature ~= self._signature)
    or cancellableOf(preView) ~= self._acceptedCancellable
    or overlayStale
    or self:_menuChanged(preView)
  then
    self:_resolveSession(measurement, preView)
  end
  local remaining = raw
  local toggled = false
  if isNativeLikePlan(session:plan()) then
    -- The host toggle consumes its own events in order: each menu press
    -- flips host visibility only and never reaches the native controller,
    -- while every other event keeps its order in the forwarded batch.
    local kept = {}
    for _, event in ipairs(raw) do
      assert(type(event) == "table" and type(event.type) == "string", "party events need a type")
      if event.type == "menu" then
        self._detailOverlay = not self._detailOverlay
        toggled = true
      else
        kept[#kept + 1] = event
      end
    end
    if toggled then
      remaining = kept
    end
  end
  if toggled then
    -- The changed hit geometry publishes once before the remaining batch
    -- maps; there is no redundant pre-toggle publish on this path.
    self:_resolveSession(measurement, self:_view())
  end
  -- The plan carries placement and cancel permission, and its menu
  -- surface is built from the controller's menu facts, so a permission
  -- change or a menu-fact change across the controller tick republishes:
  -- cursor, prompt, swap, and icon-clock facts reach draw through the
  -- fresh view, but menu navigation, pointer hits, and menu paint all
  -- read the surface from the published plan.
  local mapped = session:mapInput(remaining, self:_view())
  self._controller:updateFixed(mapped)
  local endView = self:_view()
  if self._controller:cancellable() ~= self._acceptedCancellable or self:_menuChanged(endView) then
    self:_resolveSession(measurement, endView)
  end
end

-- The presentation snapshot: the preparation wait plus its resolved plan
-- while icons are not ready, the controller status plus presentation=plan
-- and readiness once they are, presentation=plan remaining the single
-- host-facing layout authority. Read-only: status never advances
-- preparation. Fresh tables per call.
---@return table<string, unknown>
function PartyScreenState:status()
  if self._preparationState ~= "ready" then
    return {
      open = true,
      preparationState = self._preparationState,
      preparationError = self._preparationError,
      layout = self:_layout(),
      presentation = self._session:plan(),
    }
  end
  local status = self:_view()
  if not status.open then
    return status
  end
  status.manifest = self._manifest
  status.presentation = self._session:plan()
  status.preparationState = "ready"
  return status
end

-- Forwards the one-shot intent to the flow that completes it.
---@return table<string, unknown>?
function PartyScreenState:takeIntent()
  return self._controller:takeIntent()
end

-- Forwards the flow's outcome into the waiting controller. A silent
-- outcome restores a menu between ticks, so a changed signature
-- republishes here: no later tick compares against the unrestored
-- facts, and the published surface must already match the controller.
---@param outcome table<string, unknown>
function PartyScreenState:completeAction(outcome)
  self._controller:completeAction(outcome)
  local view = self:_view()
  if self:_menuChanged(view) then
    self:_resolveSession(self:_measured(), view)
  end
end

-- The host result contract: the final close record translates to the
-- host close and releases the preparation interest exactly once;
-- selection records pass through for target-context owners.
---@return table<string, unknown>?
function PartyScreenState:takeResult()
  local result = self._controller:takeResult()
  if result == nil then
    return nil
  end
  if result.kind == "closed" then
    self:_releasePreparation()
    return { kind = "close" }
  end
  return result
end

-- Cancels a held press through both owners: the session drops its capture
-- and the controller releases its own, so a stale release never activates.
function PartyScreenState:cancelPointerCapture()
  self._session:cancelPointers()
  self._controller:cancelPointerCapture()
end

-- Releases the preparation interest exactly once across close and
-- disposal: a late readiness arrival cannot reopen or draw the screen.
function PartyScreenState:_releasePreparation()
  if not self._preparationReleased then
    self._preparationReleased = true
    self._cancelIconPreparation()
  end
end

-- Idempotent release of the logical lifetime: the session and controller
-- release exactly once, a pending result is discarded and no close is
-- reported after disposal.
function PartyScreenState:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self:_releasePreparation()
  self._menuInteraction:publish(nil)
  self._session:dispose()
  self._controller:dispose()
end

return PartyScreenState
