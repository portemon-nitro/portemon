-- Pure gesture policies over resolved menu targets. This module owns the
-- policy parameter contract: `validateParams` is the one validator shared
-- by plan admission (MenuSurface) and by execution here, so a target with
-- invalid policy parameters fails at admission, never on first touch.
-- The feature controller owns the capture record between calls and decides
-- what an `activate`
-- event means (domain action, sound, pending transition); this module only
-- maps press/move/release points and the targets resolved under them to at
-- most one semantic event per step. Policies are named on the target:
-- `sameTargetRelease` (default; the release must land on the captured
-- target id carrying the captured semantic identity), `activateOnDown`,
-- `releaseWithinTolerance` (travel past the tolerance on move or release
-- retires the capture; the release target is resolved by the owner within
-- its scope, and a press with no initial target may be captured by passing
-- `scope`/`gestureParams` on the down event), and `drag` (continuous
-- capture emitting `begin` on down, `drag` on move, and `dragEnd` on
-- release, each carrying the captured action, pointer id, and current
-- coordinates for the owner to clamp/project). There is no `custom`
-- policy: owners whose press needs raw routing (a moving circular press
-- target, constrained held motion) keep the raw events themselves and
-- never enter this reducer. Retiring a capture is assigning nil; the
-- owner clears its record when its modal scope or item revision moves
-- under a held press. A capture's `scope`, when the owner supplies one
-- on the down event or target, must match the release scope or the
-- release activates nothing. The release scope is owner-supplied on
-- the up event (`event.scope`) or carried by the resolved target
-- (`target.scope`, as `MenuSurface` targets do from a recipe's `scope`
-- field); the up-event scope is authoritative when both are given.
-- All three functions are pure: they never mutate the capture they are
-- handed (the capture's x/y stay at the press point; later edges carry
-- their own coordinates in the emitted events).

---@class MenuGesture.Target
---@field id string
---@field identity string
---@field action table<string, unknown>
---@field gesture string?
---@field gestureParams table<string, unknown>?
---@field scope string?

---@class MenuGesture.Event
---@field type "activate"|"begin"|"drag"|"dragEnd"
---@field action table<string, unknown>?
---@field pointerId string
---@field x number
---@field y number

---@class MenuGesture.Capture
---@field pointerId string
---@field targetId string?
---@field identity string?
---@field action table<string, unknown>?
---@field gesture string
---@field gestureParams table<string, unknown>?
---@field scope string?
---@field x number
---@field y number

local MenuGesture = {}

local POLICIES = {
  sameTargetRelease = true,
  activateOnDown = true,
  releaseWithinTolerance = true,
  drag = true,
}

---@param value unknown
---@return boolean
local function isFinite(value)
  return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

---@param target MenuGesture.Target
---@return string
local function policyOf(target)
  local gesture = target.gesture or "sameTargetRelease"
  assert(POLICIES[gesture] == true, "menu target names an unknown gesture policy " .. tostring(gesture))
  return gesture
end

---@param params unknown
---@param name string?
---@return table<string, unknown>
local function toleranceParams(params, name)
  local label = name or "release-within-tolerance targets"
  assert(type(params) == "table", label .. " carry gesture params")
  local record = params --[[@as table<string, unknown>]]
  assert(isFinite(record.toleranceX) and record.toleranceX >= 0, label .. " carry a finite toleranceX")
  assert(isFinite(record.toleranceY) and record.toleranceY >= 0, label .. " carry a finite toleranceY")
  -- Detach: later mutation of the caller's params record cannot move a
  -- retained capture's tolerance.
  return { toleranceX = record.toleranceX, toleranceY = record.toleranceY }
end

-- The single policy-parameter validator: admission and execution both
-- call it, so the two can never drift into parallel rule lists. Returns
-- the normalized (detached) params, or nil for policies that carry none.
---@param gesture string?
---@param params unknown
---@param name string?
---@return table<string, unknown>?
function MenuGesture.validateParams(gesture, params, name)
  local policy = gesture or "sameTargetRelease"
  assert(POLICIES[policy] == true, "menu target names an unknown gesture policy " .. tostring(policy))
  if policy == "releaseWithinTolerance" then
    return toleranceParams(params, name)
  end
  assert(params == nil, "menu gesture policy " .. policy .. " carries no gesture params")
  return nil
end

-- Structural equality over plain-data action records: the one
-- comparison capture validity and duplicate-target admission share,
-- so a replaced action under an unchanged id/identity is detected
-- the same way everywhere. Scalars compare by value; nested plain
-- records and arrays recurse; anything else (functions, userdata)
-- compares by identity only.
---@param a unknown
---@param b unknown
---@return boolean
function MenuGesture.actionsEqual(a, b)
  if a == b then
    return true
  end
  if type(a) ~= "table" or type(b) ~= "table" then
    return false
  end
  for key, value in
    pairs(a --[[@as table<string, unknown>]])
  do
    if
      not MenuGesture.actionsEqual(value, (b --[[@as table<string, unknown>]])[key])
    then
      return false
    end
  end
  for key in
    pairs(b --[[@as table<string, unknown>]])
  do
    if
      (a --[[@as table<string, unknown>]])[key] == nil
    then
      return false
    end
  end
  return true
end

---@param gesture unknown
---@return boolean
function MenuGesture.isPolicy(gesture)
  return POLICIES[
    gesture --[[@as string]]
  ] == true
end

---@param capture MenuGesture.Capture?
---@param target MenuGesture.Target?
---@param event { pointerId: string, x: number, y: number, scope: string?, gestureParams: table<string, unknown>? }
---@return MenuGesture.Capture?
---@return MenuGesture.Event[]
function MenuGesture.down(capture, target, event)
  assert(type(event) == "table" and type(event.pointerId) == "string", "menu gesture press needs a pointer id")
  assert(isFinite(event.x) and isFinite(event.y), "menu gesture press needs finite coordinates")
  if capture ~= nil then
    return capture, {}
  end
  if target == nil then
    -- Region-scoped capture (the phone menu pattern): the press starts
    -- in a scope with valid coordinates but no row under it; the owner
    -- resolves the release target within the same scope. Requires the
    -- tolerance policy parameters on the event.
    if event.scope == nil then
      return nil, {}
    end
    assert(type(event.scope) == "string" and event.scope ~= "", "menu gesture press scope must be a nonempty string")
    return {
      pointerId = event.pointerId,
      gesture = "releaseWithinTolerance",
      gestureParams = toleranceParams(event.gestureParams),
      scope = event.scope,
      x = event.x,
      y = event.y,
    }, {}
  end
  local policy = policyOf(target)
  assert(type(target.id) == "string" and target.id ~= "", "menu gesture capture needs the target id")
  assert(type(target.identity) == "string" and target.identity ~= "", "menu gesture capture needs the target identity")
  assert(type(target.action) == "table", "menu gesture capture needs the target action")
  -- Admission already validated these; validating again here keeps raw
  -- (non-plan) targets honest without a second rule list.
  local params = MenuGesture.validateParams(policy, target.gestureParams)
  local nextCapture = {
    pointerId = event.pointerId,
    targetId = target.id,
    identity = target.identity,
    action = target.action,
    gesture = policy,
    gestureParams = params,
    scope = event.scope or target.scope,
    x = event.x,
    y = event.y,
  }
  if policy == "activateOnDown" then
    return nextCapture,
      { { type = "activate", action = target.action, pointerId = event.pointerId, x = event.x, y = event.y } }
  end
  if policy == "drag" then
    return nextCapture,
      { { type = "begin", action = target.action, pointerId = event.pointerId, x = event.x, y = event.y } }
  end
  return nextCapture, {}
end

---@param capture MenuGesture.Capture?
---@param event { pointerId: string, x: number, y: number }
---@return MenuGesture.Capture?
---@return MenuGesture.Event[]
function MenuGesture.move(capture, event)
  assert(type(event) == "table" and type(event.pointerId) == "string", "menu gesture move needs a pointer id")
  if capture == nil or capture.pointerId ~= event.pointerId then
    return capture, {}
  end
  assert(isFinite(event.x) and isFinite(event.y), "menu gesture move needs finite coordinates")
  if capture.gesture == "drag" then
    -- Pure: the capture keeps its press point; the move edge carries
    -- the current coordinates for the owner to project.
    return capture,
      { { type = "drag", action = capture.action, pointerId = event.pointerId, x = event.x, y = event.y } }
  end
  if capture.gesture == "releaseWithinTolerance" then
    -- Travel past the tolerance retires the held press immediately, so
    -- returning inside the window before release cannot resurrect it.
    local params = assert(capture.gestureParams, "release-within-tolerance captures carry gesture params")
    if
      math.abs(event.x - capture.x) > params.toleranceX --[[@as number]]
      or math.abs(event.y - capture.y) > params.toleranceY --[[@as number]]
    then
      return nil, {}
    end
  end
  return capture, {}
end

---@param capture MenuGesture.Capture?
---@param target MenuGesture.Target?
---@param event { pointerId: string, x: number, y: number, scope: string? }
---@return MenuGesture.Capture?
---@return MenuGesture.Event[]
function MenuGesture.up(capture, target, event)
  assert(type(event) == "table" and type(event.pointerId) == "string", "menu gesture release needs a pointer id")
  if capture == nil or capture.pointerId ~= event.pointerId then
    return capture, {}
  end
  assert(isFinite(event.x) and isFinite(event.y), "menu gesture release needs finite coordinates")
  if capture.gesture == "drag" then
    return nil, { { type = "dragEnd", action = capture.action, pointerId = event.pointerId, x = event.x, y = event.y } }
  end
  if capture.gesture == "activateOnDown" then
    return nil, {}
  end
  if event.scope ~= nil then
    assert(type(event.scope) == "string" and event.scope ~= "", "menu gesture release scope must be a nonempty string")
  end
  local releaseScope = event.scope
  if releaseScope == nil and target ~= nil then
    releaseScope = target.scope
  end
  if capture.scope ~= nil and releaseScope ~= capture.scope then
    -- The release left the press's modal/region scope (or no target
    -- resolved inside it): nothing activates across the boundary.
    return nil, {}
  end
  if capture.gesture == "releaseWithinTolerance" then
    if target == nil then
      return nil, {}
    end
    local params = assert(capture.gestureParams, "release-within-tolerance captures carry gesture params")
    if
      math.abs(event.x - capture.x) <= params.toleranceX --[[@as number]]
      and math.abs(event.y - capture.y) <= params.toleranceY --[[@as number]]
    then
      return nil,
        { { type = "activate", action = target.action, pointerId = event.pointerId, x = event.x, y = event.y } }
    end
    return nil, {}
  end
  -- sameTargetRelease: only the captured target id carrying the captured
  -- semantic identity may activate, so a different control sharing the
  -- revision identity, or a reused slot carrying a new entry, never
  -- fires the old press.
  if
    target ~= nil
    and target.id == capture.targetId
    and target.identity == capture.identity
    and (target.gesture or "sameTargetRelease") == capture.gesture
    and MenuGesture.actionsEqual(capture.action, target.action)
  then
    return nil,
      { { type = "activate", action = capture.action, pointerId = event.pointerId, x = event.x, y = event.y } }
  end
  return nil, {}
end

return MenuGesture
