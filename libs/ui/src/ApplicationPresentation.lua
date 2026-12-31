-- Per-open presentation snapshot and pointer lifetime for one
-- application. The session owns layout publication, classification
-- hysteresis, and one content pointer capture; leaf controllers own
-- selection, actions, and results. Candidates are built and validated
-- before they replace the published plan, so a resolver failure never
-- clears semantic state. Structural geometry/resolver changes invalidate
-- a held press and queue an ordered pointer_cancel; repeated equivalent
-- resolutions preserve capture. Render callbacks borrow their resources
-- and never release them.

local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local PixelScale = require("libs.ui.src.PixelScale")

---@class ApplicationPresentation.Capture
---@field kind string content press
---@field pointerId string
---@field pane table<string, unknown>? the captured content pane

---@class ApplicationPresentation
---@field _interfaces table<string, fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan> copied resolver set
---@field _plan ApplicationPlan? the published plan
---@field _configuration string? the last published classification
---@field _capture ApplicationPresentation.Capture? the one held content press
---@field _cancelled table<string, boolean> pointer ids whose remaining up must be dropped
---@field _pendingCancel string? pointer id owed a pointer_cancel before the next mapped batch
---@field _resolver (fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan)? the published plan's resolver
---@field _signature string? measurement signature behind the published plan
---@field _epoch integer publication stamp; prepared closures bind to it
---@field _disposed boolean
local ApplicationPresentation = {}
ApplicationPresentation.__index = ApplicationPresentation

---@class ApplicationFrameGeometry
---@field placement LayoutGeometry.Placement
---@field contentBox LayoutGeometry.Rect

---@class ApplicationPlan
---@field panes { id: string, placement: LayoutGeometry.Placement, interactive: boolean }[]
---@field frames ApplicationFrameGeometry[]
---@field content table<string, unknown> application-owned logical geometry/payload
---@field inputKey string stable input-geometry identity
---@field render fun(resources: table<string, unknown>, view: table<string, unknown>, plan: ApplicationPlan)
---@field mapInput fun(event: table<string, unknown>, view: table<string, unknown>, plan: ApplicationPlan): table<string, unknown>?

local CASE_KEYS = { "dualDisplay", "nativeLike", "wide", "tall" }

---@param placement LayoutGeometry.Placement
---@param what string
local function assertUsablePlacement(placement, what)
  LayoutGeometry.validatePlacement(placement, what)
  -- Explicit fractional records prove their own consistency above and must
  -- never pass the strict integer lane; legacy pixel records keep it.
  if placement.pixelMode == nil and (placement.pixelScale ~= nil or placement.pixelRatio ~= nil) then
    PixelScale.assertPlacement(placement)
  end
  local width, height = placement.logicalWidth, placement.logicalHeight
  if
    not (type(width) == "number" and width > 0 and width < math.huge)
    or not (type(height) == "number" and height > 0 and height < math.huge)
  then
    error(what .. " needs finite positive logical dimensions", 0)
  end
end

---@param plan ApplicationPlan
local function assertValidPlan(plan)
  assert(type(plan) == "table", "a resolver must return a complete plan")
  assert(type(plan.panes) == "table", "the plan needs its panes")
  for index, pane in ipairs(plan.panes) do
    if type(pane) ~= "table" then
      error("plan.panes[" .. index .. "] must be a record", 0)
    end
    assert(type(pane.id) == "string" and pane.id ~= "", "a pane needs its semantic id")
    for earlier = 1, index - 1 do
      if plan.panes[earlier].id == pane.id then
        error("duplicate pane id " .. pane.id, 0)
      end
    end
    assert(type(pane.interactive) == "boolean", "a pane needs its interaction flag")
    assert(type(pane.placement) == "table", "a pane needs its placement")
    assertUsablePlacement(pane.placement, "pane placement")
  end
  assert(type(plan.frames) == "table", "the plan needs its frames")
  for index, frame in ipairs(plan.frames) do
    if type(frame) ~= "table" then
      error("plan.frames[" .. index .. "] must be a record", 0)
    end
    assert(type(frame.placement) == "table", "a frame needs its placement")
    assertUsablePlacement(frame.placement, "frame placement")
    assert(type(frame.contentBox) == "table", "a frame needs its content box")
  end
  assert(type(plan.content) == "table", "the plan needs its content")
  assert(type(plan.inputKey) == "string", "the plan needs its input key")
  assert(type(plan.render) == "function", "the plan needs its render callback")
  assert(type(plan.mapInput) == "function", "the plan needs its input mapper")
end

---@param key string
---@param what string
local function assertKnownCase(key, what)
  for _, case in ipairs(CASE_KEYS) do
    if key == case then
      return
    end
  end
  assert(false, "unknown " .. what .. " case " .. tostring(key))
end

-- Composes the one effective resolver set behind a session: the bound
-- screen defaults are copied, then an optional per-case override replaces
-- whole render/input pairs. Neither input table is mutated, and a bad key
-- or non-function fails before the session publishes anything.
---@param defaults table<string, fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan> the bound screen resolvers
---@param overrides table<string, fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan>? optional per-case replacements
---@return ApplicationPresentation
function ApplicationPresentation.new(defaults, overrides)
  assert(type(defaults) == "table", "the session requires its interface set")
  local copied = {}
  for _, key in ipairs(CASE_KEYS) do
    assert(type(defaults[key]) == "function", "the interface set needs its " .. key .. " resolver")
    copied[key] = defaults[key]
  end
  for key in pairs(defaults) do
    assertKnownCase(key, "interface")
  end
  if overrides ~= nil then
    assert(type(overrides) == "table", "the interface overrides must be a record")
    for key, fn in pairs(overrides) do
      assertKnownCase(key, "interface override")
      assert(type(fn) == "function", "the interface override for " .. tostring(key) .. " must be a function")
      copied[key] = fn
    end
  end
  return setmetatable({
    _interfaces = copied,
    _plan = nil,
    _configuration = nil,
    _capture = nil,
    _cancelled = {},
    _pendingCancel = nil,
    _resolver = nil,
    _signature = nil,
    _epoch = 0,
    _disposed = false,
  }, ApplicationPresentation)
end

---@class ApplicationPresentation.InactivePlanOptions
---@field content table<string, unknown>? application-owned content for the inactive plan
---@field render (fun(resources: table<string, unknown>, view: table<string, unknown>, plan: ApplicationPlan))? render callback override
---@field mapInput (fun(event: table<string, unknown>, view: table<string, unknown>, plan: ApplicationPlan): table<string, unknown>?)? input mapper override

local function noopRender(_, _, _) end

---@return nil
local function noopMapInput(_, _, _)
  return nil
end

-- The standard inactive plan: no panes and no frames, so pointer input
-- never reaches leaf content, while semantic events still flow through
-- the session. The default render and input mapper are stable noops;
-- callers may supply their own content and callbacks.
---@param inputKey string stable input-geometry identity
---@param options ApplicationPresentation.InactivePlanOptions?
---@return ApplicationPlan
function ApplicationPresentation.inactivePlan(inputKey, options)
  assert(type(inputKey) == "string", "an inactive plan needs its input key")
  assert(options == nil or type(options) == "table", "inactive plan options must be a record")
  local content = {}
  local render = noopRender
  local mapInput = noopMapInput
  if options ~= nil then
    for key in pairs(options) do
      assert(key == "content" or key == "render" or key == "mapInput", "unknown inactive plan option " .. tostring(key))
    end
    if options.content ~= nil then
      assert(type(options.content) == "table", "an inactive plan needs its content record")
      content = options.content
    end
    if options.render ~= nil then
      assert(type(options.render) == "function", "an inactive plan needs its render callback")
      render = options.render
    end
    if options.mapInput ~= nil then
      assert(type(options.mapInput) == "function", "an inactive plan needs its input mapper")
      mapInput = options.mapInput
    end
  end
  return {
    panes = {},
    frames = {},
    content = content,
    inputKey = inputKey,
    render = render,
    mapInput = mapInput,
  }
end

---@param a LayoutGeometry.Placement
---@param b LayoutGeometry.Placement
---@return boolean true when both placements hit-test and render identically
local function placementsEqual(a, b)
  local aFrame, bFrame = a.frame, b.frame
  if aFrame.x ~= bFrame.x or aFrame.y ~= bFrame.y or aFrame.width ~= bFrame.width or aFrame.height ~= bFrame.height then
    return false
  end
  local aOrigin = a.origin or aFrame
  local bOrigin = b.origin or bFrame
  if aOrigin.x ~= bOrigin.x or aOrigin.y ~= bOrigin.y then
    return false
  end
  if a.scale ~= b.scale then
    return false
  end
  -- The same host frame at a different policy, ratio, or physical scale
  -- paints and inverts differently: a mode-only commit must re-resolve.
  if a.pixelMode ~= b.pixelMode or a.pixelRatio ~= b.pixelRatio or a.pixelScale ~= b.pixelScale then
    return false
  end
  if a.logicalWidth ~= b.logicalWidth or a.logicalHeight ~= b.logicalHeight then
    return false
  end
  local aClip = a.clipRect or aFrame
  local bClip = b.clipRect or bFrame
  return aClip.x == bClip.x and aClip.y == bClip.y and aClip.width == bClip.width and aClip.height == bClip.height
end

---@param candidate ApplicationPlan
---@param candidateResolver fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan
---@param published ApplicationPlan
---@param publishedResolver fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan
---@return boolean true when the candidate preserves the published capture identity
local function plansEqual(candidate, candidateResolver, published, publishedResolver)
  if candidateResolver ~= publishedResolver then
    return false
  end
  if candidate.render ~= published.render then
    return false
  end
  if candidate.mapInput ~= published.mapInput then
    return false
  end
  if candidate.inputKey ~= published.inputKey then
    return false
  end
  if #candidate.panes ~= #published.panes then
    return false
  end
  for index, pane in ipairs(candidate.panes) do
    local other = published.panes[index]
    if pane.id ~= other.id or pane.interactive ~= other.interactive then
      return false
    end
    if not placementsEqual(pane.placement, other.placement) then
      return false
    end
  end
  if #candidate.frames ~= #published.frames then
    return false
  end
  for index, frame in ipairs(candidate.frames) do
    local other = published.frames[index]
    if not placementsEqual(frame.placement, other.placement) then
      return false
    end
    local aBox, bBox = frame.contentBox, other.contentBox
    if aBox.x ~= bBox.x or aBox.y ~= bBox.y or aBox.width ~= bBox.width or aBox.height ~= bBox.height then
      return false
    end
  end
  return true
end

-- Builds and validates one candidate without touching published state.
---@param self ApplicationPresentation
---@param measurement DisplayMeasurement
---@param view table<string, unknown>
---@return ApplicationPlan candidate
---@return string configuration
---@return function resolver
---@return boolean dropCapture
local function prepareCandidate(self, measurement, view)
  assert(not self._disposed, "a disposed session prepares nothing")
  assert(type(measurement) == "table", "preparation requires fresh host facts")
  assert(type(view) == "table", "preparation requires the current semantic snapshot")
  local configuration = ApplicationLayout.classify(measurement, self._configuration)
  local selection = ApplicationLayout.selectSurfaces(measurement)
  local context = {
    measurement = measurement,
    configuration = configuration,
    primary = selection.primary,
    secondary = selection.secondary,
    nativeLikeInterface = self._interfaces.nativeLike,
  }
  local resolver = self._interfaces[configuration]
  if resolver == nil then
    error("the interface set needs its " .. configuration .. " resolver", 0)
  end
  local candidate = resolver(context, view)
  assertValidPlan(candidate)
  local previous = self._plan
  local identityChanged = previous ~= nil and not plansEqual(candidate, resolver, previous, self._resolver or resolver)
  local externalReflow = false
  if previous ~= nil then
    local signatureChanged = self._signature ~= nil and measurement.signature ~= self._signature
    local configurationChanged = self._configuration ~= nil and configuration ~= self._configuration
    local resolverChanged = self._resolver ~= nil and resolver ~= self._resolver
    externalReflow = signatureChanged or configurationChanged or resolverChanged
  end
  return candidate, configuration, resolver, identityChanged or externalReflow
end

-- Installs one prepared candidate bound to the publication stamp it was
-- prepared under. Any structural change drops the held content gesture;
-- equivalent adoptions preserve content capture.
---@param self ApplicationPresentation
---@param epoch integer publication stamp the candidate was prepared under
---@param candidate ApplicationPlan prepared candidate
---@param configuration string classification the candidate was prepared under
---@param resolver fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan selected resolver
---@param signature string? measurement signature behind the prepared candidate
---@param dropCapture boolean true when structural change retires the held capture
---@return ApplicationPlan
local function adoptCandidate(self, epoch, candidate, configuration, resolver, signature, dropCapture)
  assert(not self._disposed, "a disposed session adopts nothing")
  assert(epoch == self._epoch, "a stale prepared adoption is rejected")
  if dropCapture then
    local capture = self._capture
    self._capture = nil
    if capture ~= nil and capture.kind == "content" then
      self._pendingCancel = capture.pointerId
    end
    self._cancelled = {}
  end
  self._plan = candidate
  self._configuration = configuration
  self._resolver = resolver
  self._signature = signature
  self._epoch = epoch + 1
  return candidate
end

-- Prepares a complete candidate against fresh host facts without
-- advancing gameplay or touching published state: classify with
-- hysteresis, build the context, run the selected case function, and
-- validate the candidate. Resolver failure propagates with the
-- previous plan, capture, and pending cancellation intact. The
-- returned adoption closure is synchronous and single-use: it is
-- bound to this session's publication stamp, so adopting twice,
-- after another publication, or after disposal fails before any
-- mutation. Adoption performs only the already-decided assignments
-- and the existing capture-retirement transition; no user code runs
-- at adoption. Never copies GPU objects, never renders.
---@param measurement DisplayMeasurement
---@param view table<string, unknown> the current semantic snapshot for content
---@return ApplicationPlan the prepared candidate
---@return fun(): ApplicationPlan adopt installs the candidate and returns it
function ApplicationPresentation:prepare(measurement, view)
  local candidate, configuration, resolver, dropCapture = prepareCandidate(self, measurement, view)
  local epoch = self._epoch
  local adopted = false
  local function adopt()
    assert(not adopted, "a prepared adoption is single-use")
    local plan = adoptCandidate(self, epoch, candidate, configuration, resolver, measurement.signature, dropCapture)
    adopted = true
    return plan
  end
  return candidate, adopt
end

-- Resolves a complete plan against fresh host facts without advancing
-- gameplay: prepare the candidate, then adopt it in the same call. A
-- geometry or resolver change drops any held content capture and queues
-- pointer_cancel when a content press was held; resolver failure
-- propagates with the previous plan intact. Never copies GPU objects,
-- never renders.
---@param measurement DisplayMeasurement
---@param view table<string, unknown> the current semantic snapshot for content
---@return ApplicationPlan
function ApplicationPresentation:resolve(measurement, view)
  local candidate, configuration, resolver, dropCapture = prepareCandidate(self, measurement, view)
  return adoptCandidate(self, self._epoch, candidate, configuration, resolver, measurement.signature, dropCapture)
end

---@return ApplicationPlan the published plan
function ApplicationPresentation:plan()
  return assert(self._plan, "the session publishes no plan before its first resolution")
end

---@param event table<string, unknown>
---@return table<string, unknown> a copy; the input batch is never mutated
local function copyEvent(event)
  local copy = {}
  for key, value in pairs(event) do
    copy[key] = value
  end
  return copy
end

-- Maps one ordered batch through the published plan: the topmost
-- interactive pane inverts once, the leaf mapper turns logical input into
-- app events, and capture/cancellation keep stale releases from
-- activating. pointer_cancel
-- bypasses the leaf mapper so an override cannot erase the contract.
---@param events table<string, unknown>[]
---@param view table<string, unknown>
---@return table<string, unknown>[]
function ApplicationPresentation:mapInput(events, view)
  assert(not self._disposed, "a disposed session maps nothing")
  local plan = self:plan()
  assert(type(events) == "table", "input mapping requires the event batch")
  local out = {}
  if self._pendingCancel ~= nil then
    out[#out + 1] = { type = "pointer_cancel", pointerId = self._pendingCancel }
    self._cancelled[self._pendingCancel] = true
    self._pendingCancel = nil
  end
  for _, event in ipairs(events) do
    assert(type(event) == "table" and type(event.type) == "string", "input events need a type")
    local eventType = event.type
    if eventType == "pointer_cancel" then
      out[#out + 1] = copyEvent(event)
    elseif eventType == "pointer_down" and type(event.x) == "number" and type(event.y) == "number" then
      self:_mapDown(plan, view, event, out)
    elseif eventType == "pointer_down" then
      self:_mapOutsideDown(plan, view, event, out)
    elseif eventType == "pointer_move" and type(event.x) == "number" and type(event.y) == "number" then
      self:_mapMove(plan, view, event, out)
    elseif eventType == "pointer_up" and type(event.x) == "number" and type(event.y) == "number" then
      self:_mapUp(plan, view, event, out)
    elseif eventType == "pointer_up" then
      self:_dropUp(event)
    elseif eventType == "pointer_scroll" then
      local mapped = plan.mapInput(copyEvent(event), view, plan)
      if mapped ~= nil then
        out[#out + 1] = mapped
      end
    else
      out[#out + 1] = copyEvent(event)
    end
  end
  return out
end

---@param plan ApplicationPlan
---@param hostX number
---@param hostY number
---@return table<string, unknown>? pane the topmost interactive hit
---@return number? logicalX
---@return number? logicalY
local function hitPane(plan, hostX, hostY)
  for index = #plan.panes, 1, -1 do
    local pane = plan.panes[index]
    if pane.interactive then
      local x, y = LayoutGeometry.hostToLogical(pane.placement, hostX, hostY)
      if x ~= nil then
        return pane, x, y
      end
    end
  end
  return nil
end

---@param plan ApplicationPlan
---@param hostX number
---@param hostY number
---@return boolean true when the host point lands on a visible frame or pane
local function hitApplicationRegion(plan, hostX, hostY)
  for _, frame in ipairs(plan.frames) do
    if LayoutGeometry.hostToLogical(frame.placement, hostX, hostY) ~= nil then
      return true
    end
  end
  for _, pane in ipairs(plan.panes) do
    if LayoutGeometry.hostToLogical(pane.placement, hostX, hostY) ~= nil then
      return true
    end
  end
  return false
end

---@param plan ApplicationPlan
---@param view table<string, unknown>
---@param event table<string, unknown>
---@param out table<string, unknown>[]
function ApplicationPresentation:_mapDown(plan, view, event, out)
  local pointerId = event.pointerId
  if self._capture ~= nil then
    return
  end
  if self._cancelled[pointerId] ~= nil then
    self._cancelled[pointerId] = nil
  end
  local pane, hitX, hitY = hitPane(plan, event.x, event.y)
  if pane == nil then
    -- Decorative frame borders and noninteractive panes are visible
    -- application interior: the press is consumed with no leaf event and
    -- no capture. Only a press outside every frame and pane reaches the
    -- leaf as outside.
    if hitApplicationRegion(plan, event.x, event.y) then
      return
    end
    local mapped = plan.mapInput({ type = "pointer_down", pointerId = pointerId, outside = true }, view, plan)
    if mapped ~= nil then
      out[#out + 1] = mapped
    end
    return
  end
  self._capture = { kind = "content", pointerId = pointerId, pane = pane }
  local logical = copyEvent(event)
  logical.x = hitX
  logical.y = hitY
  logical.paneId = pane.id
  local mapped = plan.mapInput(logical, view, plan)
  if mapped ~= nil then
    out[#out + 1] = mapped
  end
end

---@param plan ApplicationPlan
---@param view table<string, unknown>
---@param event table<string, unknown>
---@param out table<string, unknown>[]
function ApplicationPresentation:_mapOutsideDown(plan, view, event, out)
  if self._capture ~= nil then
    return
  end
  local mapped = plan.mapInput({ type = "pointer_down", pointerId = event.pointerId, outside = true }, view, plan)
  if mapped ~= nil then
    out[#out + 1] = mapped
  end
end

---@param plan ApplicationPlan
---@param view table<string, unknown>
---@param event table<string, unknown>
---@param out table<string, unknown>[]
function ApplicationPresentation:_mapMove(plan, view, event, out)
  local capture = self._capture
  local pointerId = event.pointerId
  if capture ~= nil and capture.pointerId == pointerId then
    local pane = assert(capture.pane, "a content capture holds its pane")
    local x, y = LayoutGeometry.hostToLogical(pane.placement, event.x, event.y)
    if x == nil then
      out[#out + 1] = { type = "pointer_cancel", pointerId = pointerId }
      self._capture = nil
      self._cancelled[pointerId] = true
      return
    end
    local logical = copyEvent(event)
    logical.x = x
    logical.y = y
    logical.paneId = pane.id
    local mapped = plan.mapInput(logical, view, plan)
    if mapped ~= nil then
      out[#out + 1] = mapped
    end
    return
  end
  if self._cancelled[pointerId] ~= nil then
    return
  end
  if capture ~= nil then
    return
  end
  local pane, hitX, hitY = hitPane(plan, event.x, event.y)
  if pane == nil then
    return
  end
  local logical = copyEvent(event)
  logical.x = hitX
  logical.y = hitY
  logical.paneId = pane.id
  local mapped = plan.mapInput(logical, view, plan)
  if mapped ~= nil then
    out[#out + 1] = mapped
  end
end

---@param plan ApplicationPlan
---@param view table<string, unknown>
---@param event table<string, unknown>
---@param out table<string, unknown>[]
function ApplicationPresentation:_mapUp(plan, view, event, out)
  local capture = self._capture
  local pointerId = event.pointerId
  if capture ~= nil and capture.pointerId == pointerId then
    self._capture = nil
    local pane = assert(capture.pane, "a content capture holds its pane")
    local x, y = LayoutGeometry.hostToLogical(pane.placement, event.x, event.y)
    if x == nil then
      out[#out + 1] = { type = "pointer_cancel", pointerId = pointerId }
      self._cancelled[pointerId] = true
      return
    end
    local logical = copyEvent(event)
    logical.x = x
    logical.y = y
    logical.paneId = pane.id
    local mapped = plan.mapInput(logical, view, plan)
    if mapped ~= nil then
      out[#out + 1] = mapped
    end
    return
  end
  self:_dropUp(event)
end

---@param event table<string, unknown>
function ApplicationPresentation:_dropUp(event)
  if self._cancelled[event.pointerId] ~= nil then
    self._cancelled[event.pointerId] = nil
  end
end

-- Invalidates any held press before a later release can activate
-- something: focus loss drops capture and queues cancellation for a held
-- content press. Physical input clearing stays with FieldInput.
function ApplicationPresentation:cancelPointers()
  local capture = self._capture
  self._capture = nil
  if capture ~= nil and capture.kind == "content" then
    self._pendingCancel = capture.pointerId
  end
end

-- Discards captures and the published plan exactly once.
function ApplicationPresentation:dispose()
  self._capture = nil
  self._cancelled = {}
  self._pendingCancel = nil
  self._plan = nil
  self._configuration = nil
  self._resolver = nil
  self._signature = nil
  self._epoch = self._epoch + 1
  self._disposed = true
end

-- Draws the published plan with borrowed graphics by invoking only the
-- leaf render callback. The plan is already validated and published by
-- resolve; drawing performs no contract checks and offers no failure
-- cleanup. Fade coverage is transition metadata and never paints here;
-- settled pixels outside panes remain whatever the host already rendered.
-- A render failure is terminal and propagates immediately, leaving the
-- pushed scope unpopped for the host to observe.
---@param graphics love.graphics
---@param resources table<string, unknown> borrowed application resource record
---@param view table<string, unknown>
---@param plan ApplicationPlan the already-resolved published plan
function ApplicationPresentation.draw(graphics, resources, view, plan)
  graphics.push("all")
  plan.render(resources, view, plan)
  graphics.pop()
end

return ApplicationPresentation
