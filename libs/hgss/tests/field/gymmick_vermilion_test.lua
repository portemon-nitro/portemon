-- The Vermilion Gym trash-can mechanism over the field's own owners: the
-- source switch placement over its neighbour table, the switch verdicts,
-- the blocking gate task (stoppers slide, then the gate's own animation set
-- is removed or restored), and the settled open gates a reload restores.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldObjectActor = require("libs.hgss.src.actors.FieldObjectActor")
local GymMechanismState = require("libs.hgss.src.field.GymMechanismState")
local MapProps = require("libs.hgss.src.world.MapProps")
local ModelDefinition = require("libs.hgss.src.presentation.ModelDefinition")
local ModelInstance = require("libs.hgss.src.presentation.ModelInstance")
local VermilionGym = require("libs.hgss.src.field.gymmick.VermilionGym")

local T = {}

local MAP_ID = 365

-- Actors whose scripted walks the test drives: a walk commits one tile in
-- its direction unless the stopper already stands at its travel limit.
local function newActors()
  local actors = { byId = {}, begun = {} }
  local function addStopper(objectEventId, x, westLimit, eastLimit)
    local id = FieldObjectActor.actorId(MAP_ID, objectEventId)
    local actor = {
      id = id,
      x = x,
      westLimit = westLimit,
      eastLimit = eastLimit,
      moving = false,
      pendingX = nil,
    }
    actors.byId[id] = actor
    return actor
  end
  -- Gate 0's triplet (stop_4..6) opens west,west,east; gate 1's (stop..3)
  -- the same. Limits leave two tiles of travel each way.
  for _, objectEventId in ipairs({ 0, 1, 2, 3, 4, 5 }) do
    addStopper(objectEventId, 10, 8, 12)
  end
  function actors:getById(actorId)
    return self.byId[actorId]
  end
  function actors:beginScriptedAction(actorId, action)
    local actor = assert(self.byId[actorId])
    Assert.equal(action.action, "walk")
    self.begun[actorId] = (self.begun[actorId] or 0) + 1
    local dx = action.direction == "west" and -1 or action.direction == "east" and 1 or 0
    local dest = actor.x + dx
    if dest < actor.westLimit then
      dest = actor.westLimit
    end
    if dest > actor.eastLimit then
      dest = actor.eastLimit
    end
    actor.pendingX = dest
    actor.moving = true
    actor.direction = action.direction
    actor.speed = action.speed
  end
  function actors:advanceScriptedAction(_, _, _)
  end
  function actors:commitScriptedAction(actorId)
    local actor = assert(self.byId[actorId])
    actor.x = assert(actor.pendingX)
    actor.pendingX = nil
    actor.moving = false
  end
  function actors:isScriptedMoving(actorId)
    local actor = self.byId[actorId]
    return actor ~= nil and actor.moving
  end
  function actors:cancelScriptedMovement(actorId)
    local actor = self.byId[actorId]
    if actor ~= nil then
      actor.pendingX = nil
      actor.moving = false
    end
  end
  function actors:getPosition(actorId)
    local actor = assert(self.byId[actorId])
    return { fieldX = actor.x, fieldZ = 0 }
  end
  return actors
end

local function stopperId(objectEventId)
  return FieldObjectActor.actorId(MAP_ID, objectEventId)
end

local function clip(id, name, kind, frameCount)
  return {
    id = id,
    name = name,
    category = "material",
    kind = kind,
    frameCount = frameCount,
    tracks = { { target = "surface" } },
    semanticNames = {},
    compiled = {},
  }
end

local function instanceFor(key, clips)
  return ModelInstance.new(ModelDefinition.new({
    key = key,
    nodes = { { index = 0 } },
    meshes = { { id = 0, nodeIndex = 0, materialIndex = 0 } },
    materials = { {
      id = 0,
      name = "surface",
      alphaMode = "opaque",
      baseColor = { r = 255, g = 255, b = 255, a = 255 },
      polygonAlpha = 255,
    } },
    animations = clips,
  }))
end

local function attachmentIds(prop)
  local instance = prop and prop.instance
  if instance == nil then
    return {}
  end
  local out = {}
  for _, category in ipairs({ "joint", "material" }) do
    for _, handle in ipairs(instance.animationState:attachments(category)) do
      out[#out + 1] = handle.clip.id
    end
  end
  table.sort(out)
  return out
end

local function newHost()
  local host = {}
  local gate0 = instanceFor("indoor:199:gate0", {
    clip("gate0.texsrt", "barrier", "texsrt", 6),
    clip("gate0.pattern", "barrier", "pattern", 6),
  })
  local gate1 = instanceFor("indoor:200:gate1", {
    clip("gate1.texsrt", "barrier", "texsrt", 6),
  })
  local props = MapProps.new({
    placements = {
      { placementIndex = 1, modelKey = "indoor:199:aaaa" },
      { placementIndex = 2, modelKey = "indoor:200:bbbb" },
    },
    instances = { [1] = gate0, [2] = gate1 },
    doorTiles = {},
  })
  host.gate0Prop = assert(props:prop(1))
  host.gate1Prop = assert(props:prop(2))
  -- The loaded gym presents its gates animated, like the source load.
  host.gate0Prop:playAll("barrier")
  host.gate1Prop:playAll("barrier")
  host.runtimeMap = { mapProps = props }
  host.actors = newActors()
  host.sounds = {}
  host.audio = {
    play = function(_, sequence)
      host.sounds[#host.sounds + 1] = sequence
    end,
  }
  return host
end

local function newLeaf(host, switches, gates)
  local state = GymMechanismState.restore({
    schema = GymMechanismState.SCHEMA,
    kind = "vermilion",
    data = { switches = switches or { 6, 11 }, gates = gates or { false, false } },
  })
  local leaf = VermilionGym.new({
    state = state,
    actors = host.actors,
    audio = host.audio,
    mapId = MAP_ID,
    runtimeMap = host.runtimeMap,
  })
  return leaf, state
end

local function runToComplete(leaf, maxTicks)
  for _ = 1, maxTicks or 200 do
    if leaf:isComplete() then
      return
    end
    leaf:updateFixed()
  end
  Assert.isTrue(leaf:isComplete(), "the gate task completes")
end

function T.the_placement_draws_a_can_and_one_of_its_source_neighbours()
  local draws = { 0, 0, 6, 3, 14, 1, 4, 0 }
  local index = 0
  local function randomInt(maxExclusive)
    index = index + 1
    local value = draws[index]
    Assert.isTrue(value ~= nil and value < maxExclusive, "the draw fits its range")
    return value
  end
  local pairs = {}
  for _ = 1, 4 do
    local first, second = VermilionGym.placeSwitches(randomInt)
    pairs[#pairs + 1] = { first, second }
  end
  Assert.deepEqual(pairs, {
    { 0, 1 },
    { 6, 11 },
    { 14, 13 },
    { 4, 3 },
  }, "the second switch is always the drawn neighbour of the first")
end

function T.the_switch_verdicts_follow_the_source_gate_states()
  local leaf = newLeaf(newHost(), { 6, 11 }, { false, false })
  Assert.equal(leaf:switchCheck(6), 1, "the first switch can answers 1 before any gate opens")
  Assert.equal(leaf:switchCheck(11), 0, "the second switch is inert until the first gate opens")
  Assert.equal(leaf:switchCheck(0), 0, "any other can answers 0")

  local halfOpen = newLeaf(newHost(), { 6, 11 }, { true, false })
  Assert.equal(halfOpen:switchCheck(11), 2, "with gate 0 open the second switch answers 2")
  Assert.equal(halfOpen:switchCheck(6), 3, "with gate 0 open any other can answers 3 (relock)")
  Assert.equal(halfOpen:switchCheck(0), 3)

  local solved = newLeaf(newHost(), { 6, 11 }, { true, true })
  Assert.equal(solved:switchCheck(6), 4, "with both gates open every can answers 4")
  Assert.equal(solved:switchCheck(11), 4)
end

function T.opening_a_gate_slides_its_stoppers_then_removes_its_animations()
  local host = newHost()
  local leaf, state = newLeaf(host, { 6, 11 }, { false, false })
  leaf:beginGateAction(0, false)
  Assert.deepEqual(state:vermilionGates(), { true, false }, "the gate bit commits at action start")
  runToComplete(leaf)
  Assert.equal(host.actors.byId[stopperId(3)].x, 8, "gate 0's first stopper slid west to its limit")
  Assert.equal(host.actors.byId[stopperId(4)].x, 8, "gate 0's second stopper slid west to its limit")
  Assert.equal(host.actors.byId[stopperId(5)].x, 12, "gate 0's third stopper slid east to its limit")
  Assert.equal(host.actors.byId[stopperId(0)].x, 10, "gate 1's stoppers never moved")
  Assert.deepEqual(host.sounds, { "SEQ_SE_DP_UG_020" }, "the gate change plays the source sound once")
  Assert.deepEqual(attachmentIds(host.gate0Prop), {}, "opening removes every animation from gate 0")
  Assert.deepEqual(
    attachmentIds(host.gate1Prop),
    { "gate1.texsrt" },
    "gate 1 keeps its animation"
  )
end

function T.relocking_slides_the_stoppers_back_and_restores_the_animations()
  local host = newHost()
  local leaf, state = newLeaf(host, { 6, 11 }, { true, false })
  host.gate0Prop:stopAll()
  for _, objectEventId in ipairs({ 3, 4, 5 }) do
    host.actors.byId[stopperId(objectEventId)].x = host.actors.byId[stopperId(objectEventId)].westLimit
  end
  leaf:beginGateAction(0, true)
  Assert.deepEqual(state:vermilionGates(), { false, false }, "the relock commits its gate bit at action start")
  runToComplete(leaf)
  Assert.equal(host.actors.byId[stopperId(3)].x, 12, "the relock slides the stoppers east")
  Assert.equal(host.actors.byId[stopperId(5)].x, 8, "the relock slides the third stopper west")
  Assert.deepEqual(
    attachmentIds(host.gate0Prop),
    { "gate0.pattern", "gate0.texsrt" },
    "closing restores the gate's whole animation record"
  )
end

function T.a_second_gate_action_starts_after_the_first_completes()
  local host = newHost()
  local leaf, state = newLeaf(host, { 6, 11 }, { false, false })
  leaf:beginGateAction(0, false)
  runToComplete(leaf)
  leaf:beginGateAction(1, false)
  runToComplete(leaf)
  Assert.deepEqual(state:vermilionGates(), { true, true }, "both gates open in sequence on one leaf")
  Assert.equal(host.actors.byId[stopperId(0)].x, 8, "gate 1's stoppers slid")
  Assert.equal(host.actors.byId[stopperId(2)].x, 12)
  Assert.deepEqual(attachmentIds(host.gate1Prop), {}, "opening removes gate 1's animations")
end

function T.invalid_lock_actions_are_refused_before_any_state_commits()
  local host = newHost()
  local leaf, state = newLeaf(host)
  Assert.throws(function()
    leaf:beginGateAction(1, true)
  end, "relocking the second gate is the source assertion")
  Assert.throws(function()
    leaf:beginGateAction(2, false)
  end, "a lock outside the pair is refused")
  Assert.deepEqual(state:vermilionGates(), { false, false }, "no gate bit committed")
  Assert.isTrue(leaf:isComplete(), "no task started")
end

function T.a_missing_stopper_faults_the_gate_task_at_its_find_phase()
  local host = newHost()
  host.actors.byId[stopperId(4)] = nil
  local leaf = newLeaf(host)
  leaf:beginGateAction(0, false)
  Assert.throws(function()
    leaf:updateFixed()
  end, "the find phase names the missing stopper")
end

function T.cancelling_mid_gate_releases_the_stoppers_and_keeps_the_gate_bit()
  local host = newHost()
  local leaf, state = newLeaf(host)
  leaf:beginGateAction(0, false)
  leaf:updateFixed()
  leaf:updateFixed()
  leaf:cancel("test")
  Assert.isTrue(leaf:isComplete(), "a cancelled gate task is complete")
  for _, objectEventId in ipairs({ 3, 4, 5 }) do
    Assert.isFalse(host.actors.byId[stopperId(objectEventId)].moving, "no stopper keeps moving")
  end
  Assert.deepEqual(state:vermilionGates(), { true, false }, "the committed gate bit stays committed")
  leaf:dispose()
end

function T.a_second_gate_action_cannot_start_over_a_running_one()
  local host = newHost()
  local leaf = newLeaf(host)
  leaf:beginGateAction(0, false)
  Assert.throws(function()
    leaf:beginGateAction(1, false)
  end, "one gate task owns the field at a time")
end

function T.the_settled_restore_removes_only_open_gates_animations()
  local host = newHost()
  VermilionGym.restoreSettled(host.runtimeMap, { true, false })
  Assert.deepEqual(attachmentIds(host.gate0Prop), {}, "an open gate loads with no animations")
  Assert.deepEqual(attachmentIds(host.gate1Prop), { "gate1.texsrt" }, "a closed gate keeps its animation")
  VermilionGym.restoreSettled(host.runtimeMap, { true, true })
  Assert.deepEqual(attachmentIds(host.gate1Prop), {}, "both open gates load cleared")
  -- A headless map settles without faulting.
  VermilionGym.restoreSettled(nil, { true, true })
  VermilionGym.restoreSettled({}, { true, true })
end

-- The source task spends one tick per state: find, open stoppers, wait
-- (delay 1, back to open), open stoppers, wait (delay 2), open gate, end.
-- A stopper whose held step the actor owner refuses is already settled for
-- that wait, exactly like a blocked held movement in the source.
function T.a_blocked_gate_task_takes_the_source_seven_ticks_and_resumes_after_end()
  local host = newHost()
  host.actors.beginScriptedAction = function()
    error(Errors.new(
      FieldErrors.FIELD_COORDINATES_OUT_OF_COVERAGE,
      "scripted actor step has no physical destination",
      {}
    ))
  end
  local leaf, state = newLeaf(host, { 6, 11 }, { false, false })
  leaf:beginGateAction(0, false)
  Assert.deepEqual(state:vermilionGates(), { true, false }, "the gate bit commits at action start")
  local ticks, gateTick = 0, nil
  while not leaf:isComplete() and ticks < 20 do
    ticks = ticks + 1
    leaf:updateFixed()
    if gateTick == nil and #host.sounds > 0 then
      gateTick = ticks
    end
  end
  Assert.equal(ticks, 7, "the blocked gate task spends exactly the source seven ticks")
  Assert.equal(gateTick, 6, "the gate animation and its sound land on tick 6, before the end tick")
  Assert.deepEqual(host.sounds, { "SEQ_SE_DP_UG_020" }, "the gate change plays the source sound once")
  Assert.deepEqual(attachmentIds(host.gate0Prop), {}, "opening removes every animation from gate 0")

  leaf:beginGateAction(1, false)
  runToComplete(leaf)
  Assert.deepEqual(state:vermilionGates(), { true, true }, "the next gate action resumes after the end tick")
end

-- Only the actor owner's no-physical-destination refusal settles a stopper;
-- a programming fault inside the owner still faults the task instead of
-- being swallowed as a settle.
function T.a_programming_fault_from_the_actor_owner_still_faults_the_gate_task()
  local host = newHost()
  host.actors.beginScriptedAction = function()
    assert(false, "actor owner programming fault")
  end
  local leaf = newLeaf(host)
  leaf:beginGateAction(0, false)
  leaf:updateFixed()
  Assert.throws(function()
    leaf:updateFixed()
  end, "a programming fault is not a settled stopper")
  Assert.isFalse(leaf:isComplete(), "the faulted task does not complete")
end

-- Relocking mirrors the source close gate: every registered clip is
-- re-added by its index, in definition order, without first stopping the
-- prop or collapsing clips that share a name.
function T.relocking_replays_each_gate_clip_by_index_without_stopping_the_prop()
  local host = newHost()
  local prop = {
    instance = {
      definition = {
        animations = {
          { id = "gate0.a", name = "barrier" },
          { id = "gate0.b", name = "barrier" },
          { id = "gate0.c", name = "latch" },
        },
      },
    },
    played = {},
    playAllNames = {},
    stopAllCalls = 0,
  }
  prop.play = function(_, animation)
    prop.played[#prop.played + 1] = animation
    return {}
  end
  prop.playAll = function(_, name)
    prop.playAllNames[#prop.playAllNames + 1] = name
    return {}
  end
  prop.stopAll = function()
    prop.stopAllCalls = prop.stopAllCalls + 1
  end
  local runtimeMap = {
    mapProps = {
      placements = { { placementIndex = 1, modelKey = "indoor:199:aaaa" } },
      prop = function()
        return prop
      end,
    },
  }
  local state = GymMechanismState.restore({
    schema = GymMechanismState.SCHEMA,
    kind = "vermilion",
    data = { switches = { 6, 11 }, gates = { true, false } },
  })
  local leaf = VermilionGym.new({
    state = state,
    actors = host.actors,
    audio = host.audio,
    mapId = MAP_ID,
    runtimeMap = runtimeMap,
  })
  leaf:beginGateAction(0, true)
  runToComplete(leaf)
  Assert.deepEqual(prop.played, { "gate0.a", "gate0.b", "gate0.c" }, "each clip plays by its own id in definition order")
  Assert.deepEqual(prop.playAllNames, {}, "no clip is replayed through a shared name")
  Assert.equal(prop.stopAllCalls, 0, "closing does not stop the prop first")
end

return { tests = T }
