-- Per-open menu interaction owner over one admitted MenuSurface plan.
--
-- One instance belongs to one open menu (one screen instance's lifetime).
-- It owns the mechanics every consumer otherwise reimplements: pointer
-- capture (one pointer, wrong-pointer rejection, cancellation), plan
-- replacement checked against the bound executable command set,
-- one-edge pointer-to-command dispatch, focus retention against the
-- published graph, semantic activation without synthesized
-- coordinates, drag destination resolution, and one exclusive
-- caller-clock feedback sequence (latched payload, prepared
-- schedule, input gate) with input gating.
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
-- whole scope: plan, capture, feedback, and focus. `preparePublish`
-- runs every fallible admission check (and resolves retained focus)
-- before the caller adopts anything; its single-use adoption is
-- bound to the publication epoch it prepared in -- adopting after a
-- later publication or command binding rejects before changing
-- anything -- and otherwise only assigns, so a rejected candidate
-- never reaches this owner and the retained plan, capture, and
-- feedback stay admitted. The command binding is immutable for the
-- per-open lifetime: it binds once, and no rebind can invalidate a
-- plan admitted under it.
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
local MenuTimeline = require("libs.ui.src.MenuTimeline")

---@class MenuInteraction.Options
---@field destination (fun(x: number, y: number, plan: MenuSurface.Plan): table<string, unknown>|false|nil)? injected drop resolver over admitted geometry
---@field commands table<string, MenuSurface.CommandSpec>? screen-owned executable command set this interaction dispatches

---@class MenuInteraction.Event
---@field type "activate"|"begin"|"move"|"end"|"cancel"
---@field action table<string, unknown>
---@field targetId string
---@field identity string
---@field destination table<string, unknown>|false|nil
---@field x number?
---@field y number?
---@field pointerId string?
---@field result unknown? bound handler outcome (pointer dispatch activate/begin edges)

---@class MenuInteraction.Feedback
---@field start integer
---@field duration integer
---@field onComplete (fun(payload: unknown))?
---@field gateInput boolean
---@field payload unknown the latched command payload completion and paint read
---@field schedule MenuTimeline.Prepared? admitted stage schedule for phase sampling

---@class MenuInteraction
---@field private _plan MenuSurface.Plan?
---@field private _capture MenuGesture.Capture?
---@field private _focusId string?
---@field private _destination (fun(x: number, y: number, plan: MenuSurface.Plan): table<string, unknown>|false|nil)?
---@field private _feedback MenuInteraction.Feedback?
---@field private _commands table<string, MenuSurface.CommandSpec>?
---@field private _commandContract table<string, { gestures: table<string, boolean>|false, draggedCancels: boolean }>?
---@field private _activeAllowedKinds table<string, boolean>? stage allowlist from the last accepted publication, nil for no stage restriction
---@field private _publicationEpoch integer advances on every adoption and binding, staling prepared candidates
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
      assert(key == "destination" or key == "commands", "menu interaction options name unknown field " .. tostring(key))
    end
    assert(
      opts.destination == nil or type(opts.destination) == "function",
      "menu interaction destination must resolve drops"
    )
  end
  local self = setmetatable({
    _plan = nil,
    _capture = nil,
    _focusId = nil,
    _destination = opts ~= nil and opts.destination or nil,
    _feedback = nil,
    _commands = nil,
    _commandContract = nil,
    _activeAllowedKinds = nil,
    _publicationEpoch = 0,
  }, MenuInteraction)
  if opts ~= nil and opts.commands ~= nil then
    self:bindCommands(opts.commands --[[@as table<string, MenuSurface.CommandSpec>]])
  end
  return self
end

-- Binds the screen-owned executable command set this interaction
-- dispatches pointer, keyboard, focused, and semantic activations
-- through. The same definitions were given to `MenuSurface.build`,
-- whose admitted plan contract publication checks against this set:
-- a plan whose kinds, gesture support, or dragged-release policy
-- the binding does not cover is refused before adoption, leaving the
-- retained plan, capture, and feedback intact.
---@param commands table<string, MenuSurface.CommandSpec>
function MenuInteraction:bindCommands(commands)
  assert(self._commands == nil, "menu command binding is immutable for the per-open lifetime")
  self._commandContract = MenuSurface.checkCommands(commands)
  -- Detach the admitted set: mutating the caller's definition table
  -- after binding cannot rewrite the handlers dispatch will run.
  local detached = {}
  for kind, spec in pairs(commands) do
    local gestures = nil
    if spec.gestures ~= nil then
      gestures = {}
      for gesture in pairs(spec.gestures) do
        gestures[gesture] = true
      end
    end
    detached[kind] = {
      gestures = gestures,
      validate = spec.validate,
      draggedCancels = spec.draggedCancels,
      execute = spec.execute,
    }
  end
  self._commands = detached
  -- Binding stales any candidate prepared before it existed: its
  -- admission checks ran against a different (or no) executable set.
  self._publicationEpoch = self._publicationEpoch + 1
end

---@return boolean true when an executable command set is bound
function MenuInteraction:hasCommands()
  return self._commands ~= nil
end

-- Normalizes a stage allowlist (an array of bound kinds, or nil for no
-- stage restriction) into a lookup set. The allowlist is stage
-- eligibility, explicitly separate from the list of visible controls:
-- an override may omit or relocate controls, but it cannot add a
-- command the current stage does not admit.
---@param allowedKinds string[]?
---@return table<string, boolean>?
local function normalizeAllowedKinds(allowedKinds)
  if allowedKinds == nil then
    return nil
  end
  assert(type(allowedKinds) == "table", "menu stage scope must be a kind array")
  local set = {}
  for index, kind in ipairs(allowedKinds) do
    assert(type(kind) == "string" and kind ~= "", "menu stage scope names nonempty kinds")
    assert(set[kind] == nil, "menu stage scope names kind " .. tostring(kind) .. " twice")
    set[kind] = true
    assert(index >= 1, "menu stage scope is a dense array")
  end
  for key in pairs(allowedKinds) do
    assert(type(key) == "number" and key % 1 == 0 and key >= 1, "menu stage scope is a dense array")
  end
  return set
end

---@param left table<string, boolean>?
---@param right table<string, boolean>?
---@return boolean
local function allowedSetsEqual(left, right)
  if left == nil or right == nil then
    return left == nil and right == nil
  end
  for kind in pairs(left) do
    if right[kind] ~= true then
      return false
    end
  end
  for kind in pairs(right) do
    if left[kind] ~= true then
      return false
    end
  end
  return true
end

-- Validates every activatable target of a plan against the bound
-- executable set: the target's kind must be bound, its gesture must
-- be supported, its frozen payload must pass the binding's validator,
-- and (when a stage scope is given) its kind must belong to the
-- current stage. Geometry-only plans (built without command
-- admission, as host geometry overrides are) are checked this way
-- directly; contract-bearing plans are checked this way too, so a
-- candidate built under a weaker validator with matching metadata
-- cannot pass preparation only to fail on first touch. A plan with
-- no activatable targets stays a legal paint-only publication under
-- any scope.
---@param plan MenuSurface.Plan
---@param allowedSet table<string, boolean>?
function MenuInteraction:_validateActivatableTargets(plan, allowedSet)
  local commands =
    assert(self._commands, "menu interaction publication needs the command set the plan was admitted under")
  local bound = assert(self._commandContract)
  for _, target in ipairs(MenuSurface.targets(plan)) do
    if target.touchable == true or target.focusable == true then
      local action = target.action --[[@as table<string, unknown>]]
      local kind = action.kind --[[@as string]]
      if allowedSet ~= nil then
        assert(
          allowedSet[kind] == true,
          "menu control " .. tostring(target.id) .. " names kind " .. tostring(kind) .. " outside the current stage"
        )
      end
      local spec = commands[kind]
      assert(
        spec ~= nil,
        "menu geometry-only control " .. tostring(target.id) .. " names unbound command kind " .. tostring(kind)
      )
      local entry = bound[kind]
      if entry ~= nil and entry.gestures ~= false then
        local gesture = target.gesture or "sameTargetRelease"
        assert(
          entry.gestures[
            gesture --[[@as string]]
          ] == true,
          "menu geometry-only control "
            .. tostring(target.id)
            .. " command "
            .. kind
            .. " does not support gesture "
            .. tostring(gesture)
        )
      end
      if spec.validate ~= nil then
        spec.validate(action, target.id --[[@as string]])
      end
    end
  end
end

---@param plan MenuSurface.Plan
---@param allowedSet table<string, boolean>?
function MenuInteraction:_checkCommandContract(plan, allowedSet)
  local contract = MenuSurface.commandContract(plan)
  if contract == nil then
    -- A geometry-only plan carries no admitted contract to compare:
    -- validate its activatable targets directly against the bound
    -- executable set instead. Unbound interactions (paint-only or
    -- legacy event consumers) admit it unchecked, as before.
    if self._commands ~= nil then
      self:_validateActivatableTargets(plan, allowedSet)
    end
    return
  end
  assert(self._commands ~= nil, "menu interaction publication needs the command set the plan was admitted under")
  local bound = assert(self._commandContract)
  for kind, entry in pairs(contract) do
    local boundEntry = bound[kind]
    assert(boundEntry ~= nil, "menu interaction command binding does not cover admitted kind " .. kind)
    assert(
      boundEntry.draggedCancels == entry.draggedCancels,
      "menu interaction command binding " .. kind .. " disagrees with the admitted dragged-release policy"
    )
    if entry.gestures == false then
      assert(
        boundEntry.gestures == false,
        "menu interaction command binding " .. kind .. " disagrees on gesture support"
      )
    else
      assert(
        boundEntry.gestures ~= false,
        "menu interaction command binding " .. kind .. " disagrees on gesture support"
      )
      for gesture in pairs(entry.gestures) do
        assert(
          boundEntry.gestures[gesture] == true,
          "menu interaction command binding " .. kind .. " does not support admitted gesture " .. gesture
        )
      end
      for gesture in pairs(boundEntry.gestures) do
        assert(
          entry.gestures[gesture] == true,
          "menu interaction command binding " .. kind .. " exceeds admitted gesture " .. gesture
        )
      end
    end
  end
  if allowedSet ~= nil then
    for kind in pairs(contract) do
      assert(allowedSet[kind] == true, "menu interaction command " .. kind .. " is outside the current stage")
    end
  end
  -- The bound validators are the executable authority: a candidate
  -- built under a weaker validator with matching metadata still
  -- proves every activatable payload against the bound set here, so
  -- malformed controls reject before adoption instead of on first
  -- touch. Plan-specific validators ran at build; they stay
  -- additional constraints, never replacements.
  self:_validateActivatableTargets(plan, allowedSet)
end

-- Executes one already-admitted normalized edge through the bound
-- command set: the payload validator runs at the dispatch boundary,
-- then the kind's executable handler runs with the frozen action,
-- the input origin, and the normalized event. Every caller of this
-- private dispatch has already passed its own gate/scope boundary
-- (pointer-down gating, semantic activation, or the public direct
-- route below), so no public caller can opt out of admission by
-- handing an event record to a direct call. Unbound interactions
-- assert: routes that execute must name a binding.
---@param action table<string, unknown>
---@param origin string
---@param event MenuInteraction.Event?
---@return unknown? the handler outcome
function MenuInteraction:_executeAdmitted(action, origin, event)
  local commands = assert(self._commands, "menu command execution needs a bound command set")
  local spec = commands[
    action.kind --[[@as string]]
  ]
  assert(spec ~= nil, "menu command execution names unbound kind " .. tostring(action.kind))
  assert(type(spec.execute) == "function", "menu command " .. tostring(action.kind) .. " needs an executable handler")
  if spec.validate ~= nil then
    spec.validate(action, event ~= nil and event.targetId or "")
  end
  return spec.execute(action, origin, event)
end

-- The public direct route (keyboard/semantic callers whose selection
-- is domain state rather than a plan target): checked like every
-- other ordinary route. It refuses while feedback gates input
-- (returning nil, executing nothing) and, when a stage scope is
-- active, must name a kind the current stage admits; otherwise, when
-- a bound plan with a contract is published, it must name a kind
-- that plan's contract admits. There is
-- no event argument: supplying one cannot bypass the gate or scope.
---@param action table<string, unknown>
---@param origin string
---@return unknown? the handler outcome
function MenuInteraction:executeCommand(action, origin)
  assert(type(action) == "table" and type(action.kind) == "string", "menu command execution needs a kinded action")
  if self:inputGated() then
    return nil
  end
  local kind = action.kind --[[@as string]]
  if self._activeAllowedKinds ~= nil then
    -- Stage eligibility is explicit, not inferred from visible
    -- targets: some direct keyboard operations legitimately have no
    -- visible plate, so the scope rides the publication, not the
    -- target list.
    assert(self._activeAllowedKinds[kind] == true, "menu command execution names a kind outside the current stage")
  elseif self._plan ~= nil then
    -- Scope is the published plan's admitted contract: a kind the
    -- current stage's plan does not admit (for example a quantity
    -- command during browse) is rejected before its handler runs.
    -- Payload-versus-live-domain validation stays with the handler,
    -- whose domain state is fresher than a retained plan.
    local contract = MenuSurface.commandContract(self._plan)
    if contract ~= nil then
      assert(contract[kind] ~= nil, "menu command execution names a kind the published plan does not admit")
    end
  end
  return self:_executeAdmitted(action, origin, nil)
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

-- Resolves retained focus against a candidate graph without
-- mutating anything: a focus id the graph no longer carries falls
-- back to the first focusable target in declaration order, and to no
-- focus when the graph is empty. Publication preparation computes
-- this fact so adoption itself only assigns.
---@param plan MenuSurface.Plan?
---@return string?
function MenuInteraction:_resolvedFocus(plan)
  local focusId = self._focusId
  if focusId == nil or plan == nil then
    return nil
  end
  local graph = MenuSurface.focusGraph(plan)
  if graph[focusId] ~= nil then
    return focusId
  end
  for _, target in ipairs(MenuSurface.targets(plan)) do
    if target.focusable == true then
      return target.id
    end
  end
  return nil
end

-- Prepares one admitted plan for publication: every fallible check
-- (genuine plan, command-contract admission under the bound set and
-- the given stage scope) and the resolved focus
-- fact run here, before the caller adopts anything else, so a
-- rejected candidate leaves the retained plan, capture, and feedback
-- exactly as they were. The returned adoption is single-use and
-- bound to the publication epoch at preparation: adopting after any
-- later publication or command binding committed rejects before
-- changing anything, exactly like the host session's stale-candidate
-- rule. A live adoption performs only assignments, composing with
-- the host session's own prepare/adopt pair into one atomic
-- publication. `opts.allowedKinds` is the current stage allowlist
-- (an array of bound kinds, or nil for no stage restriction): an
-- override may omit or relocate controls, but it cannot add a
-- command the stage does not admit, and direct execution is checked
-- against the last accepted scope.
---@param plan MenuSurface.Plan?
---@param opts { allowedKinds: string[]?, focusId: string? }?
---@return fun(): MenuSurface.Plan?
function MenuInteraction:preparePublish(plan, opts)
  assert(opts == nil or type(opts) == "table", "menu publication options must be a record")
  if opts ~= nil then
    for key in pairs(opts) do
      assert(key == "allowedKinds" or key == "focusId", "menu publication options name unknown field " .. tostring(key))
    end
    if opts.focusId ~= nil then
      assert(type(opts.focusId) == "string" and opts.focusId ~= "", "menu publication focus names a nonempty target id")
    end
  end
  local allowedSet = normalizeAllowedKinds(opts ~= nil and opts.allowedKinds or nil)
  if allowedSet ~= nil and self._commands ~= nil then
    local bound = assert(self._commandContract)
    for kind in pairs(allowedSet) do
      assert(bound[kind] ~= nil, "menu stage scope names unbound command kind " .. tostring(kind))
    end
  end
  ---@type string?
  local resolvedFocus = nil
  if plan ~= nil then
    self:_requirePlan(plan)
    if plan == self._plan and allowedSetsEqual(allowedSet, self._activeAllowedKinds) then
      -- Already admitted under the identical binding and scope: the
      -- retained plan stays authoritatively checked, so preparation
      -- only resolves focus.
    else
      self:_checkCommandContract(plan --[[@as MenuSurface.Plan]], allowedSet)
    end
    if opts ~= nil and opts.focusId ~= nil then
      local graph = MenuSurface.focusGraph(plan --[[@as MenuSurface.Plan]])
      assert(graph[opts.focusId] ~= nil, "menu publication focus names a graph node")
      resolvedFocus = opts.focusId
    else
      resolvedFocus = self:_resolvedFocus(plan --[[@as MenuSurface.Plan]])
    end
  else
    allowedSet = nil
  end
  local epoch = self._publicationEpoch
  local adopted = false
  local function adopt()
    assert(not adopted, "a prepared menu publication is single-use")
    assert(epoch == self._publicationEpoch, "a stale prepared menu publication is rejected")
    adopted = true
    self._publicationEpoch = epoch + 1
    if plan == nil then
      self._plan = nil
      self._focusId = nil
      self._feedback = nil
      self._activeAllowedKinds = nil
      self:invalidate()
      return nil
    end
    self._activeAllowedKinds = allowedSet
    self._plan = plan
    self._focusId = resolvedFocus
    return plan
  end
  return adopt
end

-- Publishes an admitted plan, always replacing the retained one.
-- Capture is not touched here: the next pointer edge validates the
-- frozen source against this plan. A nil plan retires the whole scope
-- (plan, capture, feedback, focus, stage scope), so absence is a real
-- publication state rather than a retained stale scope.
---@param plan MenuSurface.Plan?
---@param opts { allowedKinds: string[]?, focusId: string? }?
---@return MenuSurface.Plan?
function MenuInteraction:publish(plan, opts)
  return self:preparePublish(plan, opts)()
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

-- Executes a normalized pointer event through the bound command set
-- when one is bound; unbound interactions report the event without
-- executing, leaving the dispatch to the legacy event consumer.
---@param event MenuInteraction.Event
---@return unknown?
function MenuInteraction:_executeBound(event)
  if self._commands == nil then
    return nil
  end
  return self:_executeAdmitted(event.action, "pointer", event)
end

-- The one normal edge-to-command dispatch: one logical pointer edge
-- (`down`/`move`/`up`/`cancel`, with the host `dragged` flag on
-- release) enters, and at most one outcome leaves — `activate`,
-- `begin`, `move`, `end`, or `cancel` — or nil when the edge was
-- consumed without a semantic event. Activation and drag-begin
-- edges execute the bound command here; a begin handler returning
-- false retires the capture immediately. An activate-on-down edge
-- completes its press at activation: no capture is held afterward,
-- so no terminal cleanup state exists for a caller to forget. The
-- host session guarantees one down per physical contact; a release
-- a modal owner consumes or drops therefore cannot suppress the
-- next click from the same (stable mouse) pointer id. A
-- release-policy command whose binding declares `draggedCancels`
-- rejects a host-dragged release as a cancel instead of activating;
-- other bindings keep their source behavior and receive the release
-- normally. Drag move/end edges stay domain-owned outcomes
-- (custody commits never execute here).
---@param event { type: "down"|"move"|"up"|"cancel", pointerId: string, x: number?, y: number?, dragged: boolean? }
---@return MenuInteraction.Event?
function MenuInteraction:pointer(event)
  assert(type(event) == "table", "menu interaction pointer dispatch needs one logical edge")
  assert(type(event.pointerId) == "string", "menu interaction pointer dispatch needs a pointer id")
  if event.type == "cancel" then
    return self:pointerCancel(event.pointerId)[1]
  end
  if event.type == "down" then
    assert(isFinite(event.x) and isFinite(event.y), "menu interaction press needs finite coordinates")
    local outcome = self:pointerDown({ pointerId = event.pointerId, x = event.x, y = event.y })[1]
    if outcome == nil then
      return nil
    end
    if outcome.type == "activate" then
      self._capture = nil
      outcome.result = self:_executeBound(outcome)
      return outcome
    end
    if outcome.type == "begin" then
      outcome.result = self:_executeBound(outcome)
      if outcome.result == false then
        self._capture = nil
      end
      return outcome
    end
    return nil
  end
  if event.type == "move" then
    assert(isFinite(event.x) and isFinite(event.y), "menu interaction move needs finite coordinates")
    return self:pointerMove({ pointerId = event.pointerId, x = event.x, y = event.y })[1]
  end
  assert(event.type == "up", "menu interaction pointer dispatch names a logical edge")
  assert(isFinite(event.x) and isFinite(event.y), "menu interaction release needs finite coordinates")
  local capture = self._capture
  if
    capture ~= nil
    and capture.pointerId == event.pointerId
    and event.dragged == true
    and self._commandContract ~= nil
    and capture.action ~= nil
  then
    local kind = capture.action.kind --[[@as string]]
    local entry = self._commandContract[kind]
    if entry ~= nil and entry.draggedCancels == true then
      return self:pointerCancel(event.pointerId)[1]
    end
  end
  local outcome = self:pointerUp({ pointerId = event.pointerId, x = event.x, y = event.y })[1]
  if outcome == nil then
    return nil
  end
  if outcome.type == "activate" then
    outcome.result = self:_executeBound(outcome)
  end
  return outcome
end

-- Canonical semantic activation: the same dispatch keyboard, pointer,
-- and automation use, with no synthesized coordinates. The target must
-- exist in the published plan and declare an activation-capable policy
-- (drag sources are not semantically activatable).
---@param target table<string, unknown>
---@param origin string
---@return MenuInteraction.Event[]
function MenuInteraction:_activateTarget(target, origin)
  assert(target.gesture ~= "drag", "drag-only menu targets are not semantically activatable")
  assert(
    target.touchable == true or target.focusable == true,
    "menu targets without press or focus admission are not semantically activatable"
  )
  local event = {
    type = "activate",
    action = copyAction(target.action --[[@as table<string, unknown>]]),
    targetId = target.id,
    identity = target.identity,
  }
  if self._commands ~= nil then
    self:_executeAdmitted(event.action, origin, event)
  end
  return { event }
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
  return self:_activateTarget(target, "semantic")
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
  return self:_activateTarget(target, "semantic")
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

-- Moves focus one direction over the published graph and reports
-- the change as one outcome: prior id, new id, direction, and
-- whether focus actually moved — the caller supplies its source cue
-- exactly when `moved` is true, never on a dead edge. With no
-- retained focus, the first focusable target takes focus (reported
-- as a move from nil when one exists). Stateful source navigators
-- (the PC grid) stay sole owners of their cursor and do not route
-- through here.
---@param direction string
---@return { previousId: string?, id: string?, direction: string, moved: boolean }
function MenuInteraction:focusChange(direction)
  assert(
    direction == "up" or direction == "down" or direction == "left" or direction == "right",
    "menu interaction focus needs a direction"
  )
  local previousId = self._focusId
  if self:inputGated() then
    return { previousId = previousId, id = previousId, direction = direction, moved = false }
  end
  local plan = assert(self._plan, "menu interaction focus needs a published plan")
  local graph = MenuSurface.focusGraph(plan)
  if self._focusId == nil or graph[self._focusId] == nil then
    for _, target in ipairs(MenuSurface.targets(plan)) do
      if target.focusable == true then
        self._focusId = target.id
        return { previousId = previousId, id = target.id, direction = direction, moved = true }
      end
    end
    return { previousId = previousId, id = nil, direction = direction, moved = false }
  end
  local nextId = FocusGraph.move(graph, self._focusId, direction) --[[@as string]]
  self._focusId = nextId
  return { previousId = previousId, id = nextId, direction = direction, moved = nextId ~= previousId }
end

---@param direction string
---@return string? the focused id after the move
function MenuInteraction:moveFocus(direction)
  return self:focusChange(direction).id
end

---@return MenuInteraction.Event[]
function MenuInteraction:activateFocused()
  if self._focusId == nil then
    return {}
  end
  if self:inputGated() then
    return {}
  end
  local plan = assert(self._plan, "menu interaction activation needs a published plan")
  local target =
    assert(MenuSurface.targetById(plan, self._focusId), "menu interaction activation names a published target")
  return self:_activateTarget(target, "focused")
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
---@param opts { onComplete: (fun(payload: unknown))?, gateInput: boolean?, payload: unknown, schedule: MenuTimeline.Prepared? }?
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
  if opts ~= nil and opts.schedule ~= nil then
    assert(
      MenuTimeline.total(opts.schedule) == duration,
      "menu feedback duration must equal its prepared schedule total"
    )
  end
  -- The payload is latched detached: mutating the caller's record
  -- (or a sampled copy) after arming cannot redirect completion.
  local payload = opts ~= nil and opts.payload or nil
  self._feedback = {
    start = now --[[@as integer]],
    duration = duration --[[@as integer]],
    onComplete = opts ~= nil and opts.onComplete or nil,
    gateInput = opts ~= nil and opts.gateInput == true or false,
    payload = type(payload) == "table" and copyAction(payload --[[@as table<string, unknown>]]) or payload,
    schedule = opts ~= nil and opts.schedule or nil,
  }
end

---@param now integer
---@return { elapsed: integer, progress: number, active: boolean, payload: unknown, phase: string? }?
function MenuInteraction:sampleFeedback(now)
  local feedback = self._feedback
  if feedback == nil then
    return nil
  end
  assert(type(now) == "number" and now % 1 == 0 and now >= 0, "menu feedback sampling needs its clock")
  local elapsed = math.max(0, now - feedback.start)
  local phase = nil
  if feedback.schedule ~= nil then
    phase = MenuTimeline.phase(feedback.schedule, math.min(elapsed, feedback.duration))
  end
  local payload = feedback.payload
  return {
    elapsed = elapsed,
    progress = math.min(1, elapsed / feedback.duration),
    active = elapsed < feedback.duration,
    payload = type(payload) == "table" and copyAction(payload --[[@as table<string, unknown>]]) or payload,
    phase = phase,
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
    feedback.onComplete(feedback.payload)
  end
  return true
end

---@return boolean true while the pending feedback gates input
function MenuInteraction:inputGated()
  local feedback = self._feedback
  return feedback ~= nil and feedback.gateInput == true or false
end

return MenuInteraction
