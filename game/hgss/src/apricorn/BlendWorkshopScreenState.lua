-- Per-open blend workshop application child: owns the semantic
-- controller, one MenuInteraction binding, one ApplicationPresentation
-- session, coherent two-phase plan publication and host lifecycle. Any
-- failed candidate or measurement propagates while the last accepted
-- view, plan and interaction binding stay intact.

local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local BlendWorkshopController = require("libs.hgss.src.ui.BlendWorkshopController")
local BlendWorkshopInterface = require("game.hgss.src.apricorn.BlendWorkshopInterface")
local BlendWorkshopMenuSurface = require("libs.hgss.src.ui.BlendWorkshopMenuSurface")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local MenuSurface = require("libs.ui.src.MenuSurface")

local function copyPublic(value)
  if type(value) ~= "table" then
    return value
  end
  local copy = {}
  for key, child in pairs(value) do
    copy[key] = copyPublic(child)
  end
  return copy
end

local function projectedView(baseView, focusId)
  local view = {}
  for key, value in pairs(baseView) do
    view[key] = value
  end
  view.focusId = focusId
  return view
end

local function assertHostRole(candidate, open)
  local expected = open and BlendWorkshopInterface.INPUT_KEY or BlendWorkshopInterface.INACTIVE_INPUT_KEY
  assert(
    candidate.inputKey == expected,
    "blend workshop candidate presents " .. tostring(candidate.inputKey) .. " instead of application role " .. expected
  )
  if open then
    assert(#candidate.panes <= 1, "the blend workshop presents at most one interactive pane")
    for _, pane in ipairs(candidate.panes) do
      assert(
        pane.id == BlendWorkshopInterface.PANE_NATIVE.id,
        "blend workshop pane id must be " .. BlendWorkshopInterface.PANE_NATIVE.id
      )
      assert(pane.interactive == true, "the blend workshop pane is interactive")
    end
  else
    assert(#candidate.panes == 0, "a closed blend workshop presents no pane")
  end
end

local function raiseWithCleanup(primary, failures)
  if #failures == 0 then
    error(primary, 0)
  end
  local messages = {}
  for _, failure in ipairs(failures) do
    messages[#messages + 1] = tostring(failure)
  end
  error(tostring(primary) .. "; cleanup: " .. table.concat(messages, "; "), 0)
end

---@class BlendWorkshopScreenState
---@field private _controller BlendWorkshopController
---@field private _presentation ApplicationPresentation
---@field private _menuInteraction MenuInteraction
---@field private _measureDisplay fun(): DisplayMeasurement
---@field private _publishedView table<string, unknown>?
---@field private _publishedOpen boolean?
---@field private _publishedMeasurementSignature string?
---@field private _lastMeasured DisplayMeasurement?
---@field private _projectionBase table<string, unknown>?
---@field private _projectionFocus string?
---@field private _projectionView table<string, unknown>?
---@field private _disposed boolean
local BlendWorkshopScreenState = {}
BlendWorkshopScreenState.__index = BlendWorkshopScreenState

---@class BlendWorkshopScreenState.Options
---@field service table<string, unknown>
---@field monService table<string, unknown>
---@field profile table<string, unknown>
---@field measureDisplay fun(): DisplayMeasurement
---@field effect (fun(sequence: string))?
---@field standOfferIndex integer?
---@field overrides table<string, fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan>?

---@param opts BlendWorkshopScreenState.Options
---@return BlendWorkshopScreenState
function BlendWorkshopScreenState.new(opts)
  assert(type(opts) == "table", "blend workshop screen options must be a record")
  assert(type(opts.service) == "table", "blend workshop screen requires its mart service")
  assert(type(opts.monService) == "table", "blend workshop screen requires its mon service")
  assert(type(opts.profile) == "table", "blend workshop screen requires its live profile")
  assert(type(opts.measureDisplay) == "function", "blend workshop screen requires display measurement")
  assert(opts.effect == nil or type(opts.effect) == "function", "blend workshop screen effect must be a function")
  assert(
    opts.standOfferIndex == nil
      or (type(opts.standOfferIndex) == "number" and opts.standOfferIndex % 1 == 0 and opts.standOfferIndex >= 0),
    "blend workshop stand offer must be a nonnegative integer"
  )
  assert(opts.overrides == nil or type(opts.overrides) == "table", "blend workshop overrides must be a record")
  local menuInteraction = MenuInteraction.new()
  local controller
  local constructed, buildErr = pcall(function()
    controller = BlendWorkshopController.new({
      service = opts.service,
      monService = opts.monService,
      profile = opts.profile,
      effect = opts.effect,
      menuInteraction = menuInteraction,
      standOfferIndex = opts.standOfferIndex,
    })
  end)
  if not constructed then
    local failures = {}
    local okMenu, menuErr = pcall(menuInteraction.publish, menuInteraction, nil)
    if not okMenu then
      failures[#failures + 1] = menuErr
    end
    if controller ~= nil then
      local okCtl, ctlErr = pcall(controller.dispose, controller)
      if not okCtl then
        failures[#failures + 1] = ctlErr
      end
    end
    raiseWithCleanup(buildErr, failures)
  end
  assert(controller ~= nil, "blend workshop controller constructs")
  local presentation
  local presentationReady, presentationErr = pcall(function()
    presentation =
      ApplicationPresentation.new(BlendWorkshopInterface.defaults(controller:menuCommands()), opts.overrides)
  end)
  if not presentationReady then
    local failures = {}
    local okMenu, menuErr = pcall(menuInteraction.publish, menuInteraction, nil)
    if not okMenu then
      failures[#failures + 1] = menuErr
    end
    local okCtl, ctlErr = pcall(controller.dispose, controller)
    if not okCtl then
      failures[#failures + 1] = ctlErr
    end
    raiseWithCleanup(presentationErr, failures)
  end
  assert(presentation ~= nil, "blend workshop presentation constructs")
  local self = setmetatable({
    _controller = controller,
    _presentation = presentation,
    _menuInteraction = menuInteraction,
    _measureDisplay = opts.measureDisplay,
    _publishedView = nil,
    _publishedOpen = nil,
    _publishedMeasurementSignature = nil,
    _lastMeasured = nil,
    _projectionBase = nil,
    _projectionFocus = nil,
    _projectionView = nil,
    _disposed = false,
  }, BlendWorkshopScreenState)
  local resolved, resolveErr = pcall(function()
    local measured = self:_measured()
    self:_publish(measured, self:_statusData())
  end)
  if not resolved then
    self._disposed = true
    local failures = {}
    local okMenu, menuErr = pcall(menuInteraction.publish, menuInteraction, nil)
    if not okMenu then
      failures[#failures + 1] = menuErr
    end
    local okPres, presErr = pcall(presentation.dispose, presentation)
    if not okPres then
      failures[#failures + 1] = presErr
    end
    local okCtl, ctlErr = pcall(controller.dispose, controller)
    if not okCtl then
      failures[#failures + 1] = ctlErr
    end
    raiseWithCleanup(resolveErr, failures)
  end
  return self
end

---@return DisplayMeasurement
function BlendWorkshopScreenState:_measured()
  return assert(self._measureDisplay(), "blend workshop display measurement is available")
end

-- The semantic controller view stays focus-free; focus is projected from
-- the interaction that owns it and reused while base and focus agree.
---@param baseView table<string, unknown>
---@param focusId string?
---@return table<string, unknown>
function BlendWorkshopScreenState:_projectedView(baseView, focusId)
  if self._projectionView ~= nil and self._projectionBase == baseView and self._projectionFocus == focusId then
    return self._projectionView
  end
  local view = projectedView(baseView, focusId)
  self._projectionBase = baseView
  self._projectionFocus = focusId
  self._projectionView = view
  return view
end

---@return { open: boolean, view: table<string, unknown>, base: table<string, unknown> }
function BlendWorkshopScreenState:_statusData()
  local open = self._controller:isOpen()
  local baseView = self._controller:status()
  local view = self:_projectedView(baseView, self._menuInteraction:focusId())
  return {
    open = open,
    view = view,
    base = baseView,
  }
end

-- True while the interaction owns an accepted live menu scope, including
-- zero-pane geometry; an inactive or closed scope admits no command.
---@return boolean
function BlendWorkshopScreenState:_presentationActive()
  local plan = self._presentation:plan()
  return plan.content ~= nil and plan.content.menuSurface ~= nil and self._menuInteraction:plan() ~= nil
end

-- Prepares and validates the complete host candidate, its application role
-- and menu token before either published side changes; then adopts the
-- host, adopts the prepared menu focus and records the matching accepted
-- markers with no fallible work between. A stage transition selects its
-- default focus as a candidate policy without mutating the outgoing scope.
---@param measured DisplayMeasurement
---@param statusData { open: boolean, view: table<string, unknown>, base: table<string, unknown> }
---@return ApplicationPlan
function BlendWorkshopScreenState:_publish(measured, statusData)
  local previousPublished = self._publishedView
  local stageChanged = statusData.open == true
    and (previousPublished == nil or previousPublished.stage ~= statusData.view.stage)
  local selectionStatus = statusData
  if stageChanged and statusData.view.focusId ~= nil then
    selectionStatus = {
      open = true,
      view = projectedView(statusData.view, nil),
      base = statusData.base,
    }
  end
  local candidate, adopt = self._presentation:prepare(measured, selectionStatus)
  assertHostRole(candidate, statusData.open)
  local token = candidate.content ~= nil and candidate.content.menuSurface or nil
  local adoptMenu
  ---@type string?
  local effectiveFocus = nil
  if statusData.open == true then
    assert(token ~= nil and MenuSurface.isPlan(token), "a live workshop candidate carries its genuine menu surface")
    local stage = assert(statusData.view.stage, "a live workshop view names its stage")
    local content = candidate.content
    ---@type string?
    local declaredFocus = type(content) == "table" and content.focusId --[[@as string?]] or nil
    if declaredFocus ~= nil then
      effectiveFocus = declaredFocus
    else
      effectiveFocus = BlendWorkshopMenuSurface.effectiveFocusId(selectionStatus.view, assert(token))
    end
    adoptMenu = self._menuInteraction:preparePublish(token, {
      allowedKinds = BlendWorkshopMenuSurface.stageKinds(stage),
      focusId = effectiveFocus,
    })
  else
    assert(token == nil, "a closed workshop candidate carries no menu surface")
    adoptMenu = self._menuInteraction:preparePublish(nil)
  end
  adopt()
  adoptMenu()
  local acceptedView = self:_projectedView(statusData.base, statusData.open == true and effectiveFocus or nil)
  self._publishedView = acceptedView
  self._publishedOpen = statusData.open
  self._publishedMeasurementSignature = measured.signature
  self._lastMeasured = measured
  if statusData.open == true and previousPublished ~= nil and previousPublished.stage ~= acceptedView.stage then
    self:cancelPointerCapture()
  end
  return candidate
end

---@param measured DisplayMeasurement
---@param statusData { open: boolean, view: table<string, unknown>, base: table<string, unknown> }
function BlendWorkshopScreenState:_publishIfChanged(measured, statusData)
  if
    self._publishedView ~= statusData.view
    or self._publishedOpen ~= statusData.open
    or self._publishedMeasurementSignature ~= measured.signature
  then
    self:_publish(measured, statusData)
  end
end

---@param uiEvents table[]
function BlendWorkshopScreenState:updateFixed(uiEvents)
  assert(not self._disposed, "a disposed blend workshop cannot update")
  assert(type(uiEvents) == "table", "blend workshop input must be an event list")
  if self._controller:isClosed() then
    return
  end
  local measured = self:_measured()
  local before = self:_statusData()
  self:_publishIfChanged(measured, before)
  if not self:_presentationActive() then
    return
  end
  local mapped = self._presentation:mapInput(uiEvents, before)
  if #self._presentation:plan().panes == 0 then
    local visibleSafe = {}
    for _, event in ipairs(mapped) do
      if event.type == "cancel" or event.type == "pointer_cancel" then
        visibleSafe[#visibleSafe + 1] = event
      end
    end
    mapped = visibleSafe
  end
  self._controller:step(mapped)
  local after = self:_statusData()
  self:_publishIfChanged(measured, after)
end

---@param uiEvents table[]
function BlendWorkshopScreenState:step(uiEvents)
  self:updateFixed(uiEvents)
end

---@return table<string, unknown>
function BlendWorkshopScreenState:status()
  assert(not self._disposed, "a disposed blend workshop has no status")
  local statusData = self:_statusData()
  if self._publishedView ~= statusData.view or self._publishedOpen ~= statusData.open then
    local measured = assert(self._lastMeasured, "workshop status republishes against the last measured display")
    self:_publish(measured, statusData)
  end
  return {
    open = statusData.open,
    view = copyPublic(assert(self._publishedView, "workshop status carries its accepted view")),
    presentation = self._presentation:plan(),
  }
end

---@return table<string, unknown>?
function BlendWorkshopScreenState:takeResult()
  assert(not self._disposed, "a disposed blend workshop has no result")
  return self._controller:takeResult()
end

---@return nil
function BlendWorkshopScreenState:takeIntent()
  assert(not self._disposed, "a disposed blend workshop has no intent")
  return nil
end

function BlendWorkshopScreenState:cancelPointerCapture()
  assert(not self._disposed, "a disposed blend workshop has no pointer capture")
  self._presentation:cancelPointers()
  self._controller:cancelPointerCapture()
end

function BlendWorkshopScreenState:dispose()
  if self._disposed then
    return nil
  end
  self._disposed = true
  self._publishedView = nil
  self._publishedOpen = nil
  self._publishedMeasurementSignature = nil
  self._lastMeasured = nil
  self._projectionBase = nil
  self._projectionFocus = nil
  self._projectionView = nil
  local firstFailure = nil
  local function track(fn)
    local ok, err = pcall(fn)
    if not ok and firstFailure == nil then
      firstFailure = err
    end
  end
  track(function()
    self._menuInteraction:publish(nil)
  end)
  track(function()
    self._presentation:dispose()
  end)
  track(function()
    self._controller:dispose()
  end)
  if firstFailure ~= nil then
    error(firstFailure, 0)
  end
  return nil
end

return BlendWorkshopScreenState
