-- Per-open menu interaction owner over one admitted MenuSurface plan.
--
-- One instance belongs to one open menu (one screen instance's lifetime).
-- It owns the mechanics every consumer otherwise reimplements: pointer
-- capture (one pointer, wrong-pointer rejection, cancellation), plan
-- replacement, focus retention against the published graph, semantic
-- activation without synthesized coordinates, drag destination
-- resolution, and one exclusive caller-clock feedback sequence with
-- input gating.
--
-- Publication and capture lifetime are independent facts. `publish`
-- always replaces the admitted plan with the one it is handed (the
-- screen's retained plan is the same token painters read); capture
-- validity is decided at the next pointer edge by comparing the frozen
-- source descriptor -- target id plus the target's `identity` validity
-- stamp -- against the current plan. A focus-, panel-, or paint-only
-- replacement therefore keeps a held capture, while removal of the
-- source or an identity change turns the next move/release into an
-- observable `cancel` instead of a commit. `publish(nil)` retires the
-- whole scope: plan, capture, feedback, and focus. Leaf owners build
-- and validate their candidate before publishing, so a rejected build
-- never reaches this owner and the retained plan stays admitted.
--
-- Normalized events returned by the pointer/activation methods carry
-- the frozen source descriptor on every edge:
--   activate  { action, targetId, identity, x?, y?, pointerId? }
--   begin     { action, targetId, identity, x, y, pointerId }
--   move      { action, targetId, identity, x, y, pointerId }
--   end       { ..., destination = <resolved destination or nil> }
--   cancel    { action, targetId, identity, pointerId }
-- The destination rides separately from the source: `end` keeps the
-- source descriptor and carries whatever the destination resolver
-- admitted (nil when nothing admitted the drop). Domain callbacks
-- decide commits; this module never touches game state.

local FocusGraph = require("libs.ui.src.FocusGraph")
local MenuGesture = require("libs.ui.src.MenuGesture")
local MenuSurface = require("libs.ui.src.MenuSurface")

---@class MenuInteraction.Options
---@field destination (fun(x: number, y: number, plan: MenuSurface.Plan): table<string, unknown>|false|nil)? injected drop resolver over admitted geometry

---@class MenuInteraction.Event
---@field type "activate"|"begin"|"move"|"end"|"cancel"
---@field action table<string, unknown>
---@field targetId string
---@field identity string
---@field destination table<string, unknown>|false|nil
---@field x number?
---@field y number?
---@field pointerId string?

---@class MenuInteraction.Feedback
---@field start integer
---@field duration integer
---@field onComplete (fun())?
---@field gateInput boolean

---@class MenuInteraction
---@field private _plan MenuSurface.Plan?
---@field private _capture MenuGesture.Capture?
---@field private _focusId string?
---@field private _destination (fun(x: number, y: number, plan: MenuSurface.Plan): table<string, unknown>|false|nil)?
---@field private _feedback MenuInteraction.Feedback?
local MenuInteraction = {}
MenuInteraction.__index = MenuInteraction

---@param value unknown
---@return boolean
local function isFinite(value)
  return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

-- Detached copy of an admitted action record at the event boundary:
-- callers may scribble on returned events, and the held capture must
-- keep describing its frozen source on every later edge.
---@param action table<string, unknown>
---@return table<string, unknown>
local function copyAction(action)
  local copy = {}
  for key, value in pairs(action) do
    if type(value) == "table" then
      copy[key] = copyAction(value --[[@as table<string, unknown>]])
    else
      copy[key] = value
    end
  end
  return copy
end

---@param opts MenuInteraction.Options?
---@return MenuInteraction
function MenuInteraction.new(opts)
  assert(opts == nil or type(opts) == "table", "menu interaction options must be a record")
  if opts ~= nil then
    for key in pairs(opts) do
      assert(key == "destination", "menu interaction options name unknown field " .. tostring(key))
    end
    assert(
      opts.destination == nil or type(opts.destination) == "function",
      "menu interaction destination must resolve drops"
    )
  end
  return setmetatable({
    _plan = nil,
    _capture = nil,
    _focusId = nil,
    _destination = opts ~= nil and opts.destination or nil,
    _feedback = nil,
  }, MenuInteraction)
end

---@return MenuSurface.Plan? the retained admitted plan
function MenuInteraction:plan()
  return self._plan
end

---@return boolean
function MenuInteraction:captureActive()
  return self._capture ~= nil
end

---@param plan unknown
---@return MenuSurface.Plan
function MenuInteraction:_requirePlan(plan)
  assert(MenuSurface.isPlan(plan), "menu interaction plans must be produced by MenuSurface.build")
  return plan --[[@as MenuSurface.Plan]]
end

-- Reconciles retained focus against a freshly published graph: a focus
-- id the graph no longer carries falls back to the first focusable target
-- in declaration order, and to no focus when the graph is empty.
---@param plan MenuSurface.Plan
function MenuInteraction:_reconcileFocus(plan)
  local focusId = self._focusId
  if focusId == nil then
    return
  end
  local graph = MenuSurface.focusGraph(plan)
  if graph[focusId] ~= nil then
    return
  end
  for _, target in ipairs(MenuSurface.targets(plan)) do
    if target.focusable == true then
      self._focusId = target.id
      return
    end
  end
  self._focusId = nil
end

---@param plan MenuSurface.Plan
function MenuInteraction:_swapPlan(plan)
  self._plan = plan
  self:_reconcileFocus(plan)
end

-- Publishes an admitted plan, always replacing the retained one.
-- Capture is not touched here: the next pointer edge validates the
-- frozen source against this plan. A nil plan retires the whole scope
-- (plan, capture, feedback, focus), so absence is a real publication
-- state rather than a retained stale scope.
---@param plan MenuSurface.Plan?
---@return MenuSurface.Plan?
function MenuInteraction:publish(plan)
  if plan == nil then
    self._plan = nil
    self._focusId = nil
    self._feedback = nil
    self:invalidate()
    return nil
  end
  self:_requirePlan(plan)
  if plan == self._plan then
    return plan
  end
  self:_swapPlan(plan --[[@as MenuSurface.Plan]])
  return plan
end

---@param capture MenuGesture.Capture
---@return MenuInteraction.Event
local function cancelEvent(capture)
  assert(
    capture.action ~= nil and capture.targetId ~= nil and capture.identity ~= nil,
    "menu captures carry a source descriptor"
  )
  return {
    type = "cancel",
    action = copyAction(capture.action --[[@as table<string, unknown>]]),
    targetId = capture.targetId,
    identity = capture.identity,
    pointerId = capture.pointerId,
  }
end

-- Retires the held capture, returning its cancel event. Feedback is
-- not touched: pointer loss and feedback lifetime are separate facts
-- (scope loss, which retires both, is `publish(nil)`).
---@param capture MenuGesture.Capture?
---@return MenuInteraction.Event[]
function MenuInteraction:_retireCapture(capture)
  if capture == nil then
    return {}
  end
  self._capture = nil
  return { cancelEvent(capture) }
end

---@return MenuInteraction.Event[] a cancel event when a capture was held
function MenuInteraction:invalidate()
  return self:_retireCapture(self._capture)
end

-- The frozen source descriptor carried by every edge: the capture's
-- own id/identity/action on every edge, detached at the boundary.
-- The destination rides separately and is resolved by the owner.
---@param capture MenuGesture.Capture
---@param eventType string
---@param gestureEvent MenuGesture.Event
---@param destination table<string, unknown>|false|nil
---@return MenuInteraction.Event
local function sourceEvent(capture, eventType, gestureEvent, destination)
  assert(
    capture.action ~= nil and capture.targetId ~= nil and capture.identity ~= nil,
    "menu captures carry a source descriptor"
  )
  return {
    type = eventType,
    action = copyAction(capture.action --[[@as table<string, unknown>]]),
    targetId = capture.targetId,
    identity = capture.identity,
    destination = destination,
    x = gestureEvent.x,
    y = gestureEvent.y,
    pointerId = gestureEvent.pointerId,
  }
end

-- A held capture is stale when the current plan no longer declares its
-- source id, or declares it under a different identity stamp. For
-- release-policy captures the frozen semantic action and gesture
-- policy are part of that validity: the same id and identity carrying
-- a changed action can never complete the old press. A held drag is
-- the deliberate exception: its frozen source identity alone keeps
-- it valid, because carrying legitimately disables the source and
-- changes new-press eligibility and payload under it while the
-- domain owner validates the original custody source. Source
-- validity is identity existence in the by-id lookup only: a declared
-- but disabled source keeps a held drag valid without granting any
-- new input.
---@param capture MenuGesture.Capture
---@return boolean
function MenuInteraction:_captureStale(capture)
  assert(capture.targetId ~= nil, "shared menu captures carry a source id")
  local plan = self._plan
  if plan == nil then
    return true
  end
  local target = MenuSurface.targetById(plan, capture.targetId --[[@as string]])
  if target == nil then
    return true
  end
  if target.identity ~= capture.identity then
    return true
  end
  if capture.gesture == "drag" then
    return false
  end
  return (target.gesture or "sameTargetRelease") ~= capture.gesture
    or not MenuGesture.actionsEqual(capture.action, target.action)
end

---@param event { pointerId: string, x: number, y: number }
---@return MenuInteraction.Event[]
function MenuInteraction:pointerDown(event)
  assert(type(event) == "table" and type(event.pointerId) == "string", "menu interaction press needs a pointer id")
  assert(isFinite(event.x) and isFinite(event.y), "menu interaction press needs finite coordinates")
  if self._capture ~= nil then
    return {}
  end
  if self:inputGated() then
    return {}
  end
  local plan = assert(self._plan, "menu interaction presses need a published plan")
  local target = MenuSurface.hitTest(plan, event.x, event.y)
  if target == nil then
    -- A miss starts no shared capture: region/tolerance routing is a
    -- raw `MenuGesture` concern for specialized owners, never
    -- synthesized here.
    return {}
  end
  local capture, events = MenuGesture.down(nil, target, { pointerId = event.pointerId, x = event.x, y = event.y })
  self._capture = capture
  local out = {}
  if capture ~= nil then
    for _, gestureEvent in ipairs(events) do
      out[#out + 1] = sourceEvent(capture, gestureEvent.type, gestureEvent, nil)
    end
  end
  return out
end

---@param event { pointerId: string, x: number, y: number }
---@return MenuInteraction.Event[]
function MenuInteraction:pointerMove(event)
  assert(type(event) == "table" and type(event.pointerId) == "string", "menu interaction move needs a pointer id")
  local capture = self._capture
  if capture ~= nil and capture.pointerId == event.pointerId and self:_captureStale(capture) then
    return self:_retireCapture(capture)
  end
  local nextCapture, events = MenuGesture.move(capture, { pointerId = event.pointerId, x = event.x, y = event.y })
  self._capture = nextCapture
  local out = {}
  if nextCapture ~= nil then
    for _, gestureEvent in ipairs(events) do
      local eventType = gestureEvent.type == "drag" and "move" or gestureEvent.type
      out[#out + 1] = sourceEvent(nextCapture, eventType, gestureEvent, nil)
    end
  end
  return out
end

---@param x number
---@param y number
---@return table<string, unknown>|false|nil
function MenuInteraction:_resolveDestination(x, y)
  local plan = assert(self._plan, "menu interaction drops need a published plan")
  if self._destination ~= nil then
    return self._destination(x, y, plan)
  end
  -- Default admission is the declared drop geometry only: a press-only
  -- target never accepts a drop by accident.
  return MenuSurface.dropTest(plan, x, y)
end

---@param event { pointerId: string, x: number, y: number }
---@return MenuInteraction.Event[]
function MenuInteraction:pointerUp(event)
  assert(type(event) == "table" and type(event.pointerId) == "string", "menu interaction release needs a pointer id")
  local capture = self._capture
  if capture == nil or capture.pointerId ~= event.pointerId then
    return {}
  end
  assert(isFinite(event.x) and isFinite(event.y), "menu interaction release needs finite coordinates")
  if self:_captureStale(capture) then
    return self:_retireCapture(capture)
  end
  local plan = assert(self._plan, "menu interaction releases need a published plan")
  local target = nil
  local destination = nil
  if capture.gesture == "drag" then
    -- Drops resolve against destination admission, never press hit
    -- testing: the injected resolver (or admitted drop rects) decides,
    -- and no press hit test is needed for a drag release.
    destination = self:_resolveDestination(event.x, event.y)
  else
    target = MenuSurface.hitTest(plan, event.x, event.y)
  end
  local released, events = MenuGesture.up(capture, target, { pointerId = event.pointerId, x = event.x, y = event.y })
  self._capture = released
  local out = {}
  for _, gestureEvent in ipairs(events) do
    if gestureEvent.type == "dragEnd" then
      out[#out + 1] = sourceEvent(capture, "end", gestureEvent, destination)
    else
      out[#out + 1] = sourceEvent(capture, gestureEvent.type, gestureEvent, nil)
    end
  end
  return out
end

---@param pointerId string?
---@return MenuInteraction.Event[]
function MenuInteraction:pointerCancel(pointerId)
  local capture = self._capture
  if capture == nil then
    return {}
  end
  if pointerId ~= nil and pointerId ~= capture.pointerId then
    return {}
  end
  return self:_retireCapture(capture)
end

-- Canonical semantic activation: the same dispatch keyboard, pointer,
-- and automation use, with no synthesized coordinates. The target must
-- exist in the published plan and declare an activation-capable policy
-- (drag sources are not semantically activatable).
---@param target table<string, unknown>
---@return MenuInteraction.Event[]
function MenuInteraction:_activateTarget(target)
  assert(target.gesture ~= "drag", "drag-only menu targets are not semantically activatable")
  assert(
    target.touchable == true or target.focusable == true,
    "menu targets without press or focus admission are not semantically activatable"
  )
  return {
    {
      type = "activate",
      action = copyAction(target.action --[[@as table<string, unknown>]]),
      targetId = target.id,
      identity = target.identity,
    },
  }
end

---@param id string
---@return MenuInteraction.Event[]
function MenuInteraction:activateId(id)
  if self:inputGated() then
    return {}
  end
  local plan = assert(self._plan, "menu interaction activation needs a published plan")
  assert(type(id) == "string" and id ~= "", "menu interaction activation needs a target id")
  local target = assert(MenuSurface.targetById(plan, id), "menu interaction activation names a published target")
  return self:_activateTarget(target)
end

---@param action table<string, unknown>
---@return MenuInteraction.Event[]
function MenuInteraction:activateAction(action)
  if self:inputGated() then
    return {}
  end
  local plan = assert(self._plan, "menu interaction activation needs a published plan")
  local target =
    assert(MenuSurface.targetForAction(plan, action), "menu interaction activation names a published action")
  return self:_activateTarget(target)
end

---@return string?
function MenuInteraction:focusId()
  return self._focusId
end

---@param id string?
function MenuInteraction:setFocus(id)
  if id == nil then
    self._focusId = nil
    return
  end
  local plan = assert(self._plan, "menu interaction focus needs a published plan")
  assert(MenuSurface.focusGraph(plan)[id] ~= nil, "menu interaction focus names a graph node")
  self._focusId = id
end

-- Moves focus one direction over the published graph. With no retained
-- focus, the first focusable target takes focus. Stateful source
-- navigators (the PC grid) stay sole owners of their cursor and do not
-- route through here.
---@param direction string
---@return string? the focused id after the move
function MenuInteraction:moveFocus(direction)
  assert(
    direction == "up" or direction == "down" or direction == "left" or direction == "right",
    "menu interaction focus needs a direction"
  )
  if self:inputGated() then
    return self._focusId
  end
  local plan = assert(self._plan, "menu interaction focus needs a published plan")
  local graph = MenuSurface.focusGraph(plan)
  if self._focusId == nil or graph[self._focusId] == nil then
    for _, target in ipairs(MenuSurface.targets(plan)) do
      if target.focusable == true then
        self._focusId = target.id
        return self._focusId
      end
    end
    return nil
  end
  local nextId = FocusGraph.move(graph, self._focusId, direction) --[[@as string]]
  self._focusId = nextId
  return nextId
end

---@return MenuInteraction.Event[]
function MenuInteraction:activateFocused()
  if self._focusId == nil then
    return {}
  end
  return self:activateId(self._focusId)
end

-- The one exclusive caller-clock feedback sequence: a pending press
-- animation that, with `gateInput`, blocks every new activation route
-- at this boundary -- pointer-down, semantic activation, and focus
-- navigation alike -- and fires its completion exactly once.
-- Cancellation and releases of already-held captures stay routable
-- while gated, so no required drag cleanup is ever dropped. There is
-- no multi-key scheduler -- consumers arm at most one pending action,
-- and the sequence owns gating, elapsed sampling, completion, and
-- cancellation together, so cancelling the sequence can never leave
-- input gated behind a dead timer. Scope loss (`publish(nil)`) and
-- `cancelFeedback()` retire it silently with no completion.
---@param now integer
---@param duration integer
---@param opts { onComplete: (fun())?, gateInput: boolean? }?
function MenuInteraction:beginFeedback(now, duration, opts)
  assert(type(now) == "number" and now % 1 == 0 and now >= 0, "menu feedback needs a nonnegative integer clock")
  assert(
    type(duration) == "number" and duration % 1 == 0 and duration > 0,
    "menu feedback needs a positive integer duration"
  )
  assert(opts == nil or type(opts) == "table", "menu feedback options must be a record")
  assert(self._feedback == nil, "menu feedback is exclusive: one pending sequence at a time")
  if opts ~= nil and opts.gateInput == true then
    -- Arming a blocking sequence over a live capture would strand it
    -- behind the gate: the caller retires the capture first (and
    -- consumes its cancel event) so no held press or drag is lost.
    assert(self._capture == nil, "menu feedback that gates input must retire any held capture first")
  end
  self._feedback = {
    start = now --[[@as integer]],
    duration = duration --[[@as integer]],
    onComplete = opts ~= nil and opts.onComplete or nil,
    gateInput = opts ~= nil and opts.gateInput == true or false,
  }
end

---@param now integer
---@return { elapsed: integer, progress: number, active: boolean }?
function MenuInteraction:sampleFeedback(now)
  local feedback = self._feedback
  if feedback == nil then
    return nil
  end
  assert(type(now) == "number" and now % 1 == 0 and now >= 0, "menu feedback sampling needs its clock")
  local elapsed = math.max(0, now - feedback.start)
  return {
    elapsed = elapsed,
    progress = math.min(1, elapsed / feedback.duration),
    active = elapsed < feedback.duration,
  }
end

---@return boolean
function MenuInteraction:feedbackActive()
  return self._feedback ~= nil
end

-- Retires the pending sequence without completion (scope loss).
function MenuInteraction:cancelFeedback()
  self._feedback = nil
end

-- Advances the pending sequence to `now`. The slot is retired before
-- the completion callback runs, so a callback may arm the next
-- sequence or cancel safely. Returns true exactly when completion ran.
---@param now integer
---@return boolean completed
function MenuInteraction:advanceFeedback(now)
  assert(type(now) == "number" and now % 1 == 0 and now >= 0, "menu feedback needs a nonnegative integer clock")
  local feedback = self._feedback
  if feedback == nil or now - feedback.start < feedback.duration then
    return false
  end
  self._feedback = nil
  if feedback.onComplete ~= nil then
    feedback.onComplete()
  end
  return true
end

---@return boolean true while the pending feedback gates input
function MenuInteraction:inputGated()
  local feedback = self._feedback
  return feedback ~= nil and feedback.gateInput == true or false
end

return MenuInteraction
