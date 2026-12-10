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
-- whole scope: plan, capture, feedback, and focus. `publishWith`
-- memoizes only the build (a rejected build leaves the retained plan
-- and capture untouched); its key is never a lifetime.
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
---@field private _buildKey unknown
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
    _buildKey = nil,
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
    self._buildKey = nil
    self._focusId = nil
    self._feedback = nil
    self:invalidate()
    return nil
  end
  self:_requirePlan(plan)
  if plan == self._plan then
    return plan
  end
  self._buildKey = nil
  self:_swapPlan(plan --[[@as MenuSurface.Plan]])
  return plan
end

-- Build-memoizing publication: buildFn runs only when the key moved
-- since the last publishWith. The candidate is built before anything
-- swaps, so a rejected build propagates with the retained plan and
-- capture intact. The key memoizes construction cost only; it has no
-- lifetime semantics for capture or feedback.
---@param key unknown
---@param buildFn fun(): MenuSurface.Plan
---@return MenuSurface.Plan
function MenuInteraction:publishWith(key, buildFn)
  assert(key ~= nil, "menu interaction publication needs an explicit build key")
  assert(type(buildFn) == "function", "menu interaction publication needs its builder")
  if self._plan ~= nil and key == self._buildKey then
    return self._plan
  end
  local candidate = self:_requirePlan(buildFn())
  self:_swapPlan(candidate)
  self._buildKey = key
  return candidate
end

---@param capture MenuGesture.Capture
---@return MenuInteraction.Event
local function cancelEvent(capture)
  return {
    type = "cancel",
    action = capture.action or {},
    targetId = capture.targetId or "",
    identity = capture.identity or "",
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
  local capture = self._capture
  self._capture = nil
  if capture == nil then
    return {}
  end
  return { cancelEvent(capture) }
end

-- The frozen source descriptor carried by every edge: the capture's
-- own id/identity/action, never the target resolved under a later
-- point. Region-scoped captures (no source target) fall back to the
-- release target `fallback` names, which is the target their gesture
-- policy activates.
---@param capture MenuGesture.Capture
---@param eventType string
---@param gestureEvent MenuGesture.Event
---@param fallback MenuSurface.Target?
---@param destination table<string, unknown>|false|nil
---@return MenuInteraction.Event
local function sourceEvent(capture, eventType, gestureEvent, fallback, destination)
  local hasSource = capture.targetId ~= nil
  return {
    type = eventType,
    action = gestureEvent.action or capture.action or (fallback ~= nil and fallback.action) or {},
    targetId = hasSource and capture.targetId or (fallback ~= nil and fallback.id) or "",
    identity = hasSource and capture.identity or (fallback ~= nil and fallback.identity) or "",
    destination = destination,
    x = gestureEvent.x,
    y = gestureEvent.y,
    pointerId = gestureEvent.pointerId,
  }
end

-- A held capture is stale when the current plan no longer carries its
-- source id, or carries it under a different identity stamp (or a
-- different scope than the press took). Region-scoped tolerance
-- captures carry no source target; the gesture reducer guards those.
---@param capture MenuGesture.Capture
---@return boolean
function MenuInteraction:_captureStale(capture)
  if capture.targetId == nil then
    return false
  end
  local plan = self._plan
  if plan == nil then
    return true
  end
  local target = MenuSurface.targetById(plan, capture.targetId)
  if target == nil then
    return true
  end
  if target.identity ~= capture.identity then
    return true
  end
  if capture.scope ~= nil and target.scope ~= capture.scope then
    return true
  end
  return false
end

---@param event { pointerId: string, x: number, y: number, scope: string?, gestureParams: table<string, unknown>? }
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
  local capture, events = MenuGesture.down(nil, target, event)
  self._capture = capture
  local out = {}
  if capture ~= nil then
    for _, gestureEvent in ipairs(events) do
      out[#out + 1] = sourceEvent(capture, gestureEvent.type, gestureEvent, target, nil)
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
  local nextCapture, events = MenuGesture.move(capture, event)
  self._capture = nextCapture
  local out = {}
  if nextCapture ~= nil then
    for _, gestureEvent in ipairs(events) do
      local eventType = gestureEvent.type == "drag" and "move" or gestureEvent.type
      out[#out + 1] = sourceEvent(nextCapture, eventType, gestureEvent, nil, nil)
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

---@param event { pointerId: string, x: number, y: number, scope: string? }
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
  local target = MenuSurface.hitTest(plan, event.x, event.y)
  local releaseTarget = target
  local destination = nil
  if capture.gesture == "drag" then
    -- Drops resolve against destination admission, never press hit
    -- testing: the injected resolver (or admitted drop rects) decides.
    destination = self:_resolveDestination(event.x, event.y)
    releaseTarget = destination or target
  end
  local released, events = MenuGesture.up(capture, releaseTarget, event)
  self._capture = released
  local out = {}
  for _, gestureEvent in ipairs(events) do
    if gestureEvent.type == "dragEnd" then
      out[#out + 1] = sourceEvent(capture, "end", gestureEvent, target, destination)
    else
      out[#out + 1] = sourceEvent(capture, gestureEvent.type, gestureEvent, target, nil)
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

-- Routes one raw pointer batch through the pointer methods. The handler
-- receives each normalized event (and each non-pointer event untouched);
-- returning false stops the batch (a semantic transition consumed it),
-- returning "invalidate" additionally cancels any held capture and stops.
-- Remaining events are dropped, never replayed against new scope.
---@param events table<string, unknown>[]
---@param handler fun(event: MenuInteraction.Event|table<string, unknown>): boolean|string?
---@return MenuInteraction.Event[] events emitted before the batch stopped
function MenuInteraction:dispatchPointerBatch(events, handler)
  assert(type(events) == "table", "menu interaction batches are event lists")
  assert(type(handler) == "function", "menu interaction batches need their handler")
  local emitted = {}
  local function route(list)
    for _, event in ipairs(list) do
      emitted[#emitted + 1] = event
      local verdict = handler(event)
      if verdict == "invalidate" then
        self:invalidate()
        return false
      end
      if verdict == false then
        return false
      end
    end
    return true
  end
  for _, event in ipairs(events) do
    assert(type(event) == "table" and type(event.type) == "string", "menu interaction batch events need a type")
    local list = nil
    if event.type == "pointer_down" then
      list = self:pointerDown(event)
    elseif event.type == "pointer_move" then
      list = self:pointerMove(event)
    elseif event.type == "pointer_up" then
      list = self:pointerUp(event)
    elseif event.type == "pointer_cancel" then
      list = self:pointerCancel(event.pointerId --[[@as string?]])
    end
    if list ~= nil then
      if not route(list) then
        return emitted
      end
    else
      local verdict = handler(event)
      if verdict == "invalidate" then
        self:invalidate()
        return emitted
      end
      if verdict == false then
        return emitted
      end
    end
  end
  return emitted
end

-- Canonical semantic activation: the same dispatch keyboard, pointer,
-- and automation use, with no synthesized coordinates. The target must
-- exist in the published plan and declare an activation-capable policy
-- (drag sources are not semantically activatable).
---@param target table<string, unknown>
---@return MenuInteraction.Event[]
function MenuInteraction:_activateTarget(target)
  assert(target.gesture ~= "drag", "drag-only menu targets are not semantically activatable")
  return {
    {
      type = "activate",
      action = target.action,
      targetId = target.id,
      identity = target.identity,
    },
  }
end

---@param id string
---@return MenuInteraction.Event[]
function MenuInteraction:activateId(id)
  local plan = assert(self._plan, "menu interaction activation needs a published plan")
  assert(type(id) == "string" and id ~= "", "menu interaction activation needs a target id")
  local target = assert(MenuSurface.targetById(plan, id), "menu interaction activation names a published target")
  return self:_activateTarget(target)
end

---@param action table<string, unknown>
---@return MenuInteraction.Event[]
function MenuInteraction:activateAction(action)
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
-- animation that gates pointer-down and fires its completion exactly
-- once. There is no multi-key scheduler -- consumers arm at most one
-- pending action, and the sequence owns gating, elapsed sampling,
-- completion, and cancellation together, so cancelling the sequence
-- can never leave input gated behind a dead timer. Scope loss
-- (`publish(nil)`) and `cancelFeedback()` retire it silently with no
-- completion.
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
