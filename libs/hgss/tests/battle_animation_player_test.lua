-- Owner tests for the battle-private animation player: admission,
-- control flow, waits, lifecycle, and failure containment at the
-- injectable-collaborator boundary. Recorder doubles stand in for the
-- task bodies the effect lane supplies; no test here claims native
-- callback coverage.

local Assert = require("tests.support.Assert")
local BattleAnimationPlayer = require("libs.hgss.src.presentation.BattleAnimationPlayer")

local T = {}

local function collaborators()
  local log = {
    created = {},
    spawnArgs = {},
    steps = {},
    cancelled = {},
    disposed = {},
    played = {},
    stopped = {},
    acquired = {},
    released = {},
  }
  local audio = { done = {} }
  function audio.play(name)
    log.played[#log.played + 1] = name
  end
  function audio.stop(name)
    log.stopped[#log.stopped + 1] = name
  end
  function audio.setEffectPan(_pan) end
  function audio.isFinished(name)
    return audio.done[name] == true
  end
  local tasks = {}
  function tasks.create(kind, args, _context, _services)
    log.created[#log.created + 1] = kind
    log.spawnArgs[#log.spawnArgs + 1] = { kind = kind, args = args }
    local task = { _state = "running" }
    function task.stepSourceTick(_tick)
      log.steps[#log.steps + 1] = kind
    end
    function task.status()
      return task._state
    end
    function task.finish()
      task._state = "complete"
    end
    function task.cancel(_reason)
      task._state = "cancelled"
      log.cancelled[#log.cancelled + 1] = kind
    end
    function task.dispose()
      log.disposed[#log.disposed + 1] = kind
    end
    return task
  end
  local resources = {}
  function resources.resolve(key)
    log.acquired[#log.acquired + 1] = key
    return { key = key, lease = key }
  end
  function resources.release(lease)
    log.released[#log.released + 1] = lease
    return true
  end
  return { audio = audio, tasks = tasks, resources = resources, log = log }
end

local function packet(launchId)
  return { launchId = launchId or "owner-probe", packetId = 1, events = {}, before = {}, after = {} }
end

local function startNew(program, parts)
  local helpers = parts or collaborators()
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = player:start(packet(), program)
  return player, handle, helpers
end

local function programOf(instructions)
  return { entry = "main", instructions = instructions, subprograms = {}, taskKinds = {} }
end

function T.admission_refuses_malformed_programs_without_raising()
  local helpers = collaborators()
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  Assert.isNil(player:start(packet(), nil), "no program never admits")
  Assert.isNil(player:start(nil, programOf({ { op = "reset-blend-alpha" } })), "no playback never admits")
  Assert.isNil(
    player:start({ launchId = "", packetId = 1 }, programOf({ { op = "reset-blend-alpha" } })),
    "empty launch identity never admits"
  )
  Assert.isNil(
    player:start(packet(), { entry = "main", instructions = {}, subprograms = {}, taskKinds = {} }),
    "empty streams never admit"
  )
  local _, unknownReason = player:start(packet(), programOf({ { op = "no-such-operation" } }))
  Assert.isTrue(
    type(unknownReason) == "string" and unknownReason ~= "",
    "refused admission names its cause instead of returning silence"
  )
  Assert.isNil(player:start(packet(), programOf({ { op = "no-such-operation" } })), "unknown operations never admit")
  Assert.isNil(
    player:start(packet(), programOf({ { op = "schedule-battle-task" } })),
    "task spawns without a kind never admit"
  )
  Assert.isNil(
    player:start(packet(), programOf({ { op = "branch-on-parameter", values = { 1, 2 }, branchTarget = 99 } })),
    "destinations past the stream end never admit"
  )
  local wrapped, wrapReason = player:start(
    packet(),
    programOf({ { op = "reserve-loop-slot", values = { 0 }, branchTarget = 1, resumeTarget = 1 } })
  )
  Assert.notNil(wrapped, "empty loops admit and wrap their unsigned counter: " .. tostring(wrapReason))
end

function T.opening_origin_playback_admits_without_a_packet_identity()
  local helpers = collaborators()
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  -- Opening calls happen before the first delivery, so they carry no
  -- per-launch packet identity: the packet number stays an optional
  -- diagnostic and must never be fabricated for opening feedback.
  local opening = {
    launchId = "owner-probe",
    identity = {
      launchId = "owner-probe",
      origin = "opening",
      combatant = 1,
      activation = 1,
      entryStage = "before-cry",
      ordinal = 1,
    },
  }
  local program = programOf({ { op = "reset-blend-alpha" } })
  local handle, refusal = player:start(opening, program)
  Assert.notNil(handle, "opening playback admits with no packet identity: " .. tostring(refusal))
  for _, bad in ipairs({ 0, -1, 1.5, "1", true }) do
    local refused, cause = player:start({ launchId = "owner-probe", packetId = bad }, program)
    Assert.isNil(refused, "a present packet identity stays a positive integer")
    Assert.isTrue(type(cause) == "string" and cause ~= "", "a present malformed packet names its cause")
  end
end

function T.fresh_occurrences_default_all_systems_to_perspective_projection()
  local player, handle = startNew(programOf({ { op = "reset-blend-alpha" } }))
  Assert.notNil(handle, "the probe occurrence admits")
  local occurrence = player._occurrences[#player._occurrences]
  Assert.notNil(occurrence, "the admitted occurrence is retained")
  for slot = 0, 15 do
    Assert.equal(
      occurrence.particles.perspective[slot],
      1,
      "logical system " .. slot .. " requests perspective projection until explicitly set"
    )
  end
end

function T.tick_waits_count_exact_source_ticks()
  local player, handle, helpers = startNew(programOf({
    { op = "interpreter-wait", values = { 2 } },
    { op = "play-sound", sound = "counted-cue" },
    { op = "reset-blend-alpha" },
  }))
  Assert.equal(player:status(handle), "preparing", "admitted occurrences open preparing")
  player:stepSourceTick({ tick = 1 })
  Assert.equal(#helpers.log.played, 0, "the native delay holds its first tick")
  player:stepSourceTick({ tick = 2 })
  Assert.equal(#helpers.log.played, 0, "the native delay holds its second tick")
  player:stepSourceTick({ tick = 3 })
  Assert.equal(#helpers.log.played, 0, "the native delay holds its third tick")
  player:stepSourceTick({ tick = 4 })
  Assert.equal(#helpers.log.played, 0, "the native delay holds its fourth tick")
  player:stepSourceTick({ tick = 5 })
  Assert.equal(#helpers.log.played, 1, "a two-frame wait releases on its fifth tick")
  helpers.audio.done["counted-cue"] = true
  player:stepSourceTick({ tick = 6 })
  Assert.equal(player:status(handle), "complete", "the released stream completes")
end

function T.zero_waits_continue_in_the_same_quantum()
  local function trace(instructions)
    local player, handle = startNew(programOf(instructions))
    local statuses = {}
    for _ = 1, 3 do
      player:stepSourceTick({ tick = 1 })
      statuses[#statuses + 1] = player:status(handle)
    end
    return statuses
  end
  Assert.deepEqual(
    trace({
      { op = "interpreter-wait", values = { 0 } },
      { op = "reset-blend-alpha" },
    }),
    trace({
      { op = "reset-blend-alpha" },
    }),
    "zero waits add no host frame"
  )
end

function T.branches_read_scratch_and_calls_return()
  local player, handle = startNew(programOf({
    { op = "set-parameter", values = { 0, 7 } },
    { op = "branch-on-parameter", values = { 0, 7 }, branchTarget = 4 },
    { op = "set-parameter", values = { 1, 100 } },
    {
      op = "call-subprogram",
      branchTarget = 6,
      returnTarget = 5,
      cursorRule = "call-first-free-subprogram-slot; all-slots-busy-redispatch-count-word",
    },
    { op = "reset-blend-alpha" },
    { op = "set-parameter", values = { 1, 9 } },
    { op = "return-subprogram" },
  }))
  for _ = 1, 5 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "taken branches and calls run to completion")
end

function T.untaken_branches_fall_through()
  local player, handle = startNew(programOf({
    { op = "branch-on-parameter", values = { 0, 7 }, branchTarget = 3 },
    { op = "reset-blend-alpha" },
    { op = "reset-blend-alpha" },
  }))
  player:stepSourceTick({ tick = 1 })
  player:stepSourceTick({ tick = 2 })
  Assert.equal(player:status(handle), "complete", "zeroed scratch falls through the comparison")
end

function T.loops_execute_bounded_bodies_inline()
  local seen = {}
  local helpers = collaborators()
  function helpers.tasks.create(kind, _args, _context, _services)
    local task = { _state = "complete" }
    function task.stepSourceTick(_tick)
      seen[#seen + 1] = kind
    end
    function task.status()
      return task._state
    end
    function task.cancel(_reason) end
    function task.dispose() end
    return task
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      { op = "reserve-loop-slot", values = { 3 }, branchTarget = 2, resumeTarget = 2 },
      {
        op = "schedule-battle-task",
        taskKind = "battle-background-blend-transition",
        taskInputRule = "loop-rule",
        values = { 1 },
      },
      { op = "advance-loop-slot" },
      { op = "reset-blend-alpha" },
    })
  ))
  for _ = 1, 5 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "bounded loops run to completion")
  Assert.equal(#seen, 3, "loop tasks step once each at the task phase, never inline")
end

function T.self_directed_branches_fail_instead_of_hanging()
  local player, handle = startNew(programOf({
    { op = "branch-on-parameter", values = { 0, 0 }, branchTarget = 1 },
    { op = "reset-blend-alpha" },
  }))
  Assert.notNil(handle, "the cyclic program admits its handle")
  for _ = 1, 200 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "failed" then
      break
    end
  end
  Assert.equal(player:status(handle), "failed", "zero-time cycles fail with provenance")
  local fault = player:failure(handle)
  Assert.notNil(fault, "the cycle carries its failure detail")
  Assert.equal(fault.op, "branch-on-parameter", "the detail names the cycling operation")
  Assert.equal(fault.launchId, "owner-probe", "the detail carries the playback identity")
end

function T.call_depth_beyond_three_slots_fails()
  local player, handle = startNew(programOf({
    {
      op = "call-subprogram",
      branchTarget = 1,
      returnTarget = 2,
      cursorRule = "call-first-free-subprogram-slot; all-slots-busy-redispatch-count-word",
    },
    { op = "reset-blend-alpha" },
  }))
  for _ = 1, 5 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "failed" then
      break
    end
  end
  Assert.equal(player:status(handle), "failed", "call saturation fails instead of redispatching words")
end

function T.return_without_a_call_falls_through()
  local player, handle = startNew(programOf({
    { op = "return-subprogram" },
    { op = "reset-blend-alpha" },
  }))
  player:stepSourceTick({ tick = 1 })
  player:stepSourceTick({ tick = 2 })
  Assert.equal(player:status(handle), "complete", "empty returns fall through")
end

function T.source_assertions_terminate_the_stream()
  -- A tripped native source assertion ends the occurrence instead of
  -- failing it: retail Invalid55 never advances (silent assert without
  -- comm state, or reset with it), yet retail programs that reach one
  -- play on and their battles continue, so the occurrence drains through
  -- the stream-end boundary and completes. The trip stays journaled with
  -- instruction provenance instead of passing silently.
  local player, handle = startNew(programOf({
    { op = "source-assertion", target = 3 },
    { op = "reset-blend-alpha" },
  }))
  for _ = 1, 5 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "tripped source assertions terminate past the stream end")
  Assert.isNil(player:failure(handle), "terminated assertions carry no failure")
end

function T.battle_phase_waits_release_without_background_work()
  -- Native op19/20 poll the background-switch task state (bgSwitchState == 2
  -- / == 0, battle_anim_system.c WaitForBackgroundLoaded/Switch): with no
  -- unretired raw work the awaited switch phase already passed, so the
  -- occurrence advances through the same drain a battler-effects wait uses
  -- instead of failing on a condition the packet never carries.
  for _, values in ipairs({ { 2 }, { 0 } }) do
    local player, handle = startNew(programOf({
      { op = "wait-for-battle-phase", values = values },
      { op = "reset-blend-alpha" },
    }))
    for _ = 1, 5 do
      player:stepSourceTick({ tick = 1 })
      if player:status(handle) == "complete" then
        break
      end
    end
    Assert.equal(
      player:status(handle),
      "complete",
      "background waits advance with no background work pending: " .. tostring(values[1])
    )
    Assert.isNil(player:failure(handle), "released background waits carry no failure")
  end
end

function T.effects_waits_release_while_unrelated_raw_tasks_run()
  -- Native opcode 50 (WaitForParticles) polls only the active SPL
  -- emitter count: a stuck raw task never holds the wait, and the
  -- stream end keeps that raw work under its own legitimate ownership
  -- instead of abandoning it past the wait.
  local player, handle, helpers = startNew(programOf({
    {
      op = "schedule-battle-task",
      taskKind = "battle-background-blend-transition",
      taskInputRule = "raw-rule",
      values = { 1 },
    },
    { op = "wait-for-battler-effects" },
    { op = "play-sound", sound = "downstream-cue" },
    { op = "reset-blend-alpha" },
  }))
  for _ = 1, 30 do
    player:stepSourceTick({ tick = 1 })
  end
  Assert.deepEqual(
    helpers.log.played,
    { "downstream-cue" },
    "the effects wait releases with no particle work even while raw work runs"
  )
  Assert.equal(player:status(handle), "waiting", "the stuck raw task still holds the stream end")
  Assert.isNil(player:failure(handle), "the released wait carries no failure")
  Assert.equal(#helpers.log.disposed, 0, "the running raw task retires nothing")
end

-- Plants one live emitter in the occurrence particle registry through the
-- fake task factory: the native wait polls the active-list length, so the
-- emitter holds the wait from creation until it leaves the list.
-- Returns a holder the test drives to drain the emitter.
---@param helpers table collaborator bundle behind the player
---@return { simulation: table<string, unknown>?, runtime: table<string, unknown>? } holder carrying the planted emitter
local function plantEmitter(helpers)
  local holder = {}
  local factory = helpers.tasks.create
  function helpers.tasks.create(kind, args, context, services)
    local task = factory(kind, args, context, services)
    if kind == "battler-effect-continuation" and holder.runtime == nil and type(context) == "table" then
      local registry = context.particles
      if type(registry) == "table" and type(registry.systems) == "table" then
        holder.runtime = { particles = { { age = 0, life = 100 } } }
        holder.simulation = { emitters = { holder.runtime } }
        registry.systems[0] = { simulation = holder.simulation }
      end
    end
    return task
  end
  return holder
end

-- Drains the holder's planted emitter the way emitter retirement does:
-- the runtime leaves the simulation's active list.
---@param holder { simulation: table<string, unknown>?, runtime: table<string, unknown>? } planted emitter holder
local function drainEmitter(holder)
  local simulation = holder.simulation
  local runtime = holder.runtime
  assert(type(simulation) == "table", "the emitter plants before the wait polls")
  for index, live in
    ipairs(simulation.emitters --[[@as table<string, unknown>[] ]])
  do
    if live == runtime then
      table.remove(simulation.emitters, index)
      holder.runtime = nil
      return
    end
  end
  error("the planted emitter leaves its simulation exactly once")
end

function T.effects_waits_fail_stuck_particle_work_loudly()
  -- A particle emitter that never drains holds its own wait past the
  -- long watchdog instead of releasing the occurrence silently; raw
  -- tasks never join this condition.
  local helpers = collaborators()
  plantEmitter(helpers)
  local player, handle = startNew(
    programOf({
      {
        op = "create-parameterized-battler-effect",
        taskKind = "battler-effect-continuation",
        actionProfile = "particle-emitter-default",
        emitter = 0,
        systemIndex = 0,
      },
      { op = "wait-for-battler-effects" },
      { op = "reset-blend-alpha" },
    }),
    helpers
  )
  for _ = 1, 950 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "failed" then
      break
    end
  end
  Assert.equal(
    player:status(handle),
    "failed",
    "a battler-effects wait over stuck emitters fails instead of escaping silently"
  )
  Assert.notNil(player:failure(handle), "the stuck effects wait carries its failure detail")
end

function T.effects_waits_release_long_lived_particles_without_failing()
  -- A real emitter living past the old short horizon still releases
  -- its wait once it drains: the watchdog never changes valid source
  -- timing.
  local helpers = collaborators()
  local holder = plantEmitter(helpers)
  local ticks = 0
  local factory = helpers.tasks.create
  function helpers.tasks.create(kind, args, context, services)
    local task = factory(kind, args, context, services)
    local stepped = task.stepSourceTick
    function task.stepSourceTick(tick)
      stepped(tick)
      -- The fake task body retires the planted emitter the way emitter
      -- retirement does: the runtime leaves the active list at tick 25,
      -- and the bookkeeping task retires just after, as a drained
      -- emitter task does.
      ticks = ticks + 1
      if ticks == 25 then
        drainEmitter(holder)
      end
      if ticks >= 27 then
        task._state = "complete"
      end
    end
    return task
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      {
        op = "create-parameterized-battler-effect",
        taskKind = "battler-effect-continuation",
        actionProfile = "particle-emitter-default",
        emitter = 0,
        systemIndex = 0,
      },
      { op = "wait-for-battler-effects" },
      { op = "reset-blend-alpha" },
    })
  ))
  for _ = 1, 40 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "the drained emitter releases its wait")
  Assert.isNil(player:failure(handle), "the long-lived emitter carries no failure")
end

function T.effects_waits_follow_emitter_counts_not_task_records()
  -- Native opcode 50 polls ParticleSystem_GetActiveEmitterCount: a
  -- retired bookkeeping task with a live emitter still holds the wait,
  -- while a lingering non-emitter particle task past emitter drain does
  -- not.
  local helpers = collaborators()
  local holder = plantEmitter(helpers)
  local factory = helpers.tasks.create
  function helpers.tasks.create(kind, args, context, services)
    local task = factory(kind, args, context, services)
    function task.stepSourceTick(_tick) end
    function task.status()
      -- The bookkeeping task retires immediately while its emitter
      -- stays live.
      return "complete"
    end
    return task
  end
  local player, handle = startNew(
    programOf({
      {
        op = "create-parameterized-battler-effect",
        taskKind = "battler-effect-continuation",
        actionProfile = "particle-emitter-default",
        emitter = 0,
        systemIndex = 0,
      },
      { op = "wait-for-battler-effects" },
      { op = "reset-blend-alpha" },
    }),
    helpers
  )
  for _ = 1, 10 do
    player:stepSourceTick({ tick = 1 })
  end
  Assert.equal(player:status(handle), "waiting", "a live emitter holds the wait past its retired task")
  drainEmitter(holder)
  for _ = 1, 5 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "the drained emitter releases the wait")
end

function T.effects_waits_release_while_particle_group_tasks_linger()
  -- A still-running particle-group task with no live emitter never
  -- holds the wait: the condition follows the emitter count, not the
  -- task count. The default fake tasks plant no emitters, so the wait
  -- releases while the task still holds the stream end.
  local player, handle, helpers = startNew(programOf({
    {
      op = "create-parameterized-battler-effect",
      taskKind = "battler-effect-continuation",
      actionProfile = "particle-emitter-default",
      emitter = 0,
      systemIndex = 0,
    },
    { op = "wait-for-battler-effects" },
    { op = "play-sound", sound = "downstream-cue" },
    { op = "reset-blend-alpha" },
  }))
  for _ = 1, 10 do
    player:stepSourceTick({ tick = 1 })
  end
  Assert.deepEqual(
    helpers.log.played,
    { "downstream-cue" },
    "the wait releases with no live emitter even while its task runs"
  )
  Assert.equal(player:status(handle), "waiting", "the lingering particle task still holds the stream end")
end

function T.stream_end_with_unfinished_voices_escapes_to_completion()
  local helpers = collaborators()
  function helpers.audio.isFinished(_name)
    return false
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      { op = "play-sound", sound = "lingering-cue" },
    })
  ))
  for _ = 1, 300 do
    player:stepSourceTick({ tick = 1 })
    local status = player:status(handle)
    if status == "complete" or status == "failed" then
      break
    end
  end
  Assert.equal(
    player:status(handle),
    "complete",
    "native End escapes past 90 SE ticks into cleanup instead of failing"
  )
  Assert.isNil(player:failure(handle), "the escaped stream end carries no failure")
end

function T.background_phase_waits_track_switch_state_not_raw_tasks()
  -- Native op19/20 poll bgSwitchState (loaded == 2, complete == 0):
  -- only the background-switch task's own state joins either
  -- condition. The long-running alternating-scroll raw task and the
  -- stuck palette fade never hold either wait, and the switch owns
  -- its own timing with no completion horizon.
  local helpers = collaborators()
  function helpers.tasks.create(kind, _args, _context, _services)
    helpers.log.created[#helpers.log.created + 1] = kind
    local task = { _state = "running", _steps = 0 }
    function task.stepSourceTick(_tick)
      helpers.log.steps[#helpers.log.steps + 1] = kind
      task._steps = task._steps + 1
      if kind == "battle-background-resource-load" and task._steps >= 3 then
        task._state = "complete"
      end
    end
    function task.backgroundSwitchState()
      if kind ~= "battle-background-resource-load" then
        return nil
      end
      if task._steps >= 3 then
        return 0
      elseif task._steps >= 1 then
        return 2
      end
      return 1
    end
    function task.status()
      return task._state
    end
    function task.cancel(_reason)
      task._state = "cancelled"
    end
    function task.dispose()
      helpers.log.disposed[#helpers.log.disposed + 1] = kind
    end
    return task
  end
  local function startPhase(values)
    local player = assert(BattleAnimationPlayer.new({
      scene = {},
      audio = helpers.audio,
      resources = helpers.resources,
      tasks = helpers.tasks,
      services = { onNativeFrame = function() end },
    }))
    return player,
      assert(player:start(
        packet(),
        programOf({
          {
            op = "schedule-battle-task",
            taskKind = "battle-background-resource-load",
            taskInputRule = "raw-rule",
            values = { 1 },
          },
          {
            op = "schedule-battle-task",
            taskKind = "battle-background-alternating-scroll-transition",
            taskInputRule = "raw-rule",
            values = { 1 },
          },
          {
            op = "schedule-battle-task",
            taskKind = "battle-palette-fade",
            taskInputRule = "raw-rule",
            values = { 1 },
          },
          { op = "wait-for-battle-phase", values = values },
          { op = "play-sound", sound = "downstream-cue" },
          { op = "reset-blend-alpha" },
        })
      ))
  end
  local loadedPlayer, loadedHandle = startPhase({ 2 })
  local completePlayer, completeHandle = startPhase({ 0 })
  for _ = 1, 12 do
    loadedPlayer:stepSourceTick({ tick = 1 })
    completePlayer:stepSourceTick({ tick = 1 })
  end
  Assert.deepEqual(
    helpers.log.played,
    { "downstream-cue", "downstream-cue" },
    "both phases release once their own switch work drains despite the stuck raw task"
  )
  Assert.equal(loadedPlayer:status(loadedHandle), "waiting", "the stuck raw task holds the loaded stream end")
  Assert.equal(completePlayer:status(completeHandle), "waiting", "the stuck raw task holds the complete stream end")
end

function T.non_background_visual_spawns_keep_their_existing_arguments()
  local player, _, helpers = startNew(programOf({
    { op = "set-parameter", values = { 7, 2 } },
    {
      op = "start-visual-task",
      taskKind = "battle-background-blend-transition",
      values = { 1 },
    },
  }))
  player:stepSourceTick({ tick = 1 })
  Assert.deepEqual(
    helpers.log.spawnArgs,
    { { kind = "battle-background-blend-transition", args = { values = { 1 } } } },
    "a non-background task keeps its original args without a scratch-7 field"
  )
end

function T.parameterized_emitter_spawns_carry_their_script_config()
  local config = {
    zMode = 0,
    battlerOrder = 2,
    positionMode = 16,
    axisMode = 10,
    flags = 0,
    cameraMode = 0,
  }
  local player, _, helpers = startNew(programOf({
    {
      op = "create-parameterized-battler-effect",
      taskKind = "battler-effect-continuation",
      actionProfile = "particle-emitter-battler-class-camera-position",
      systemIndex = 0,
      emitter = 3,
      emitterConfig = config,
    },
  }))
  player:stepSourceTick({ tick = 1 })
  Assert.deepEqual(helpers.log.spawnArgs, {
    {
      kind = "battler-effect-continuation",
      args = {
        actionProfile = "particle-emitter-battler-class-camera-position",
        systemIndex = 0,
        emitter = 3,
        continuationSlot = nil,
        emitterConfig = config,
        emitterOffset = nil,
      },
    },
  }, "configured emitter spawns carry their script config words")
end

function T.missing_context_reads_fail_before_side_effects()
  local ops = {
    { op = "wait-for-confirm-input", values = { 1 } },
    { op = "branch-on-battle-flag", values = { 2 }, branchTarget = 2, alternateTarget = 1 },
    { op = "show-pokemon-picture", values = { 0, 0 } },
  }
  for _, op in ipairs(ops) do
    local player, handle = startNew(programOf({ op }))
    Assert.notNil(handle, "context reads admit their handle")
    player:stepSourceTick({ tick = 1 })
    Assert.equal(player:status(handle), "failed", tostring(op.op) .. " fails on missing playback detail")
    Assert.notNil(player:failure(handle), tostring(op.op) .. " carries its failure detail")
  end
end

function T.counter_waits_track_the_general_group_only()
  -- The interpreter-counter wait observes only the general group: a
  -- pending uncounted raw task never parks it, while the stream end
  -- still drains that same raw task before completing.
  local helpers = collaborators()
  function helpers.tasks.create(kind, args, _context, _services)
    helpers.log.created[#helpers.log.created + 1] = kind
    helpers.log.spawnArgs[#helpers.log.spawnArgs + 1] = { kind = kind, args = args }
    local task = { _state = "running" }
    function task.stepSourceTick(_tick)
      helpers.log.steps[#helpers.log.steps + 1] = kind
      task._state = "complete"
    end
    function task.status()
      return task._state
    end
    function task.finish()
      task._state = "complete"
    end
    function task.cancel(_reason)
      task._state = "cancelled"
      helpers.log.cancelled[#helpers.log.cancelled + 1] = kind
    end
    function task.dispose()
      helpers.log.disposed[#helpers.log.disposed + 1] = kind
    end
    return task
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      {
        op = "schedule-battle-task",
        taskKind = "battle-background-blend-transition",
        taskInputRule = "raw-rule",
        values = { 1 },
      },
      {
        op = "wait-interpreter-counter",
        branchTarget = 2,
        cursorRule = "pending-redispatch-current-opcode; zero-advances-past-current-opcode",
      },
      { op = "reset-blend-alpha" },
    })
  ))
  player:stepSourceTick({ tick = 1 })
  Assert.equal(#helpers.log.created, 1, "the raw task still constructs")
  for _ = 1, 5 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "the drained raw task releases the stream end")
  Assert.isNil(player:failure(handle), "the drained stream end carries no failure")
end

function T.cancel_and_dispose_stay_silent_and_exact()
  local player, handle, helpers = startNew(programOf({
    {
      op = "schedule-battle-task",
      taskKind = "battle-background-blend-transition",
      taskInputRule = "owned-rule",
      values = { 1 },
    },
    { op = "reset-blend-alpha" },
  }))
  player:stepSourceTick({ tick = 1 })
  player:cancel(handle, "withdrawn")
  Assert.equal(player:status(handle), "cancelled", "cancellation lands on cancelled")
  player:cancel(handle, "repeated")
  player:dispose()
  player:dispose()
  Assert.equal(player:status(handle), "cancelled", "terminal phases never move again")
  Assert.equal(#helpers.log.cancelled, 1, "owned tasks cancel exactly once")
  Assert.equal(#helpers.log.disposed, 1, "owned tasks dispose exactly once")
  Assert.isNil(player:failure(handle), "cancelled occurrences carry no failure")
end

function T.occurrences_step_in_stable_admission_order()
  local order = {}
  local helpers = collaborators()
  function helpers.tasks.create(kind, _args, _context, _services)
    local task = { _state = "running" }
    function task.stepSourceTick(_tick)
      order[#order + 1] = kind
    end
    function task.status()
      return task._state
    end
    function task.cancel(_reason)
      task._state = "cancelled"
    end
    function task.dispose() end
    return task
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local first = assert(player:start(
    packet("first"),
    programOf({
      {
        op = "schedule-battle-task",
        taskKind = "battle-background-blend-transition",
        taskInputRule = "first-rule",
        values = { 1 },
      },
      { op = "interpreter-wait", values = { 5 } },
    })
  ))
  local second = assert(player:start(
    packet("second"),
    programOf({
      { op = "schedule-battle-task", taskKind = "battle-palette-fade", taskInputRule = "second-rule", values = { 1 } },
      { op = "interpreter-wait", values = { 5 } },
    })
  ))
  player:stepSourceTick({ tick = 1 })
  player:stepSourceTick({ tick = 2 })
  Assert.deepEqual(
    order,
    { "battle-background-blend-transition", "battle-palette-fade" },
    "admission order decides stepping"
  )
  Assert.equal(player:status(first), "waiting", "the first occurrence keeps its own phase")
  Assert.equal(player:status(second), "waiting", "the second occurrence keeps its own phase")
  player:cancel(first, "stale")
  player:stepSourceTick({ tick = 3 })
  Assert.deepEqual(
    order,
    { "battle-background-blend-transition", "battle-palette-fade", "battle-palette-fade" },
    "cancelled occurrences never step again"
  )
end

function T.reads_never_advance_the_clock()
  local player, handle = startNew(programOf({
    { op = "interpreter-wait", values = { 1 } },
    { op = "reset-blend-alpha" },
  }))
  player:stepSourceTick({ tick = 1 })
  local first = player:status(handle)
  for _ = 1, 10 do
    Assert.equal(player:status(handle), first, "status reads stay side-effect free")
  end
  Assert.isNil(player:status({ id = 99999 }), "unknown handles report nothing")
  Assert.isNil(player:failure(handle), "waiting occurrences carry no failure")
end

function T.construction_failures_release_every_acquisition_once()
  local attempts = 0
  local helpers = collaborators()
  function helpers.tasks.create(_kind, _args, _context, _services)
    attempts = attempts + 1
    if attempts == 1 then
      error("synthetic child construction failure")
    end
    local task = { _state = "running" }
    function task.stepSourceTick(_tick) end
    function task.status()
      return task._state
    end
    function task.cancel(_reason)
      task._state = "cancelled"
    end
    function task.dispose() end
    return task
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      { op = "set-parameter", values = { 0, 7 } },
      { op = "wait-for-sound", values = { 90 } },
      {
        op = "schedule-battle-task",
        taskKind = "battle-background-blend-transition",
        taskInputRule = "failing-rule",
        values = { 1 },
      },
      { op = "reset-blend-alpha" },
    })
  ))
  for _ = 1, 5 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "failed" then
      break
    end
  end
  Assert.equal(player:status(handle), "failed", "the failing construction fails the occurrence")
  local fault = player:failure(handle)
  Assert.notNil(fault, "failure carries occurrence and instruction detail")
  Assert.equal(fault.op, "schedule-battle-task", "the detail names the failing instruction")
  Assert.equal(#helpers.log.played, 0, "the sound wait invents no voice")
  Assert.equal(#helpers.log.stopped, 0, "unstaged voices stop nothing")
  Assert.equal(#helpers.log.acquired, 0, "the staged voice stages no holder lease")
  Assert.equal(#helpers.log.released, 0, "unstaged voices release nothing")
end

function T.task_step_failures_fail_the_occurrence()
  local helpers = collaborators()
  function helpers.tasks.create(_kind, _args, _context, _services)
    local task = { _state = "running" }
    function task.stepSourceTick(_tick)
      error("synthetic task execution failure")
    end
    function task.status()
      return task._state
    end
    function task.cancel(_reason)
      task._state = "cancelled"
    end
    function task.dispose() end
    return task
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      {
        op = "schedule-battle-task",
        taskKind = "battle-background-blend-transition",
        taskInputRule = "doomed-rule",
        values = { 1 },
      },
      { op = "interpreter-wait", values = { 5 } },
    })
  ))
  player:stepSourceTick({ tick = 1 })
  player:stepSourceTick({ tick = 2 })
  Assert.equal(player:status(handle), "failed", "task execution failures fail loudly")
end

function T.unknown_task_states_fail_closed()
  local helpers = collaborators()
  function helpers.tasks.create(_kind, _args, _context, _services)
    local task = {}
    function task.stepSourceTick(_tick) end
    function task.status()
      return "melted"
    end
    function task.cancel(_reason) end
    function task.dispose() end
    return task
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      {
        op = "schedule-battle-task",
        taskKind = "battle-background-blend-transition",
        taskInputRule = "weird-rule",
        values = { 1 },
      },
      { op = "interpreter-wait", values = { 5 } },
    })
  ))
  player:stepSourceTick({ tick = 1 })
  player:stepSourceTick({ tick = 2 })
  Assert.equal(player:status(handle), "failed", "unknown task states fail closed")
end

function T.malformed_factory_products_fail_admission_work()
  local helpers = collaborators()
  function helpers.tasks.create(_kind, _args, _context, _services)
    return {}
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      {
        op = "schedule-battle-task",
        taskKind = "battle-background-blend-transition",
        taskInputRule = "hollow-rule",
        values = { 1 },
      },
    })
  ))
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "failed", "hollow tasks fail instead of running")
end

function T.resource_failures_fail_before_side_effects()
  local helpers = collaborators()
  function helpers.resources.resolve(_key)
    error("synthetic resource failure")
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      {
        op = "create-battler-effect",
        taskKind = "battle-particle-emitter-battler-path",
        resource = "battle/particle-emitter/probe-effect",
        systemIndex = 0,
      },
      { op = "reset-blend-alpha" },
    })
  ))
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "failed", "resource staging failures fail loudly")
  Assert.equal(#helpers.log.played, 0, "failed staging starts no voice")
  Assert.equal(#helpers.log.created, 0, "failed staging constructs no child")
end

function T.stuck_voices_escape_to_completion_like_native_end()
  local helpers = collaborators()
  helpers.audio.done = {}
  function helpers.audio.isFinished(_name)
    return false
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      { op = "play-sound", sound = "stuck-cue" },
      { op = "wait-for-sound", values = { 90 } },
      { op = "reset-blend-alpha" },
    })
  ))
  for _ = 1, 300 do
    player:stepSourceTick({ tick = 1 })
    local status = player:status(handle)
    if status == "complete" or status == "failed" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "native escapes past the stuck SE into cleanup, never failure")
  Assert.isNil(player:failure(handle), "the escaped voice carries no failure")
  Assert.equal(#helpers.log.played, 1, "the wait reuses the already playing voice")
end

function T.particle_creation_parks_without_reacquiring_across_ticks()
  local player, handle, helpers = startNew(programOf({
    {
      op = "create-battler-effect",
      taskKind = "battle-particle-emitter-battler-path",
      resource = "battle/particle-emitter/probe-effect",
      systemIndex = 0,
    },
    { op = "play-sound", sound = "after-create-cue" },
    { op = "reset-blend-alpha" },
  }))
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "the fresh creation parks on its staging wait")
  Assert.equal(#helpers.log.acquired, 1, "the first visit stages exactly one dependency")
  Assert.equal(#helpers.log.created, 1, "the first visit constructs exactly one child")
  for _ = 1, 3 do
    Assert.equal(player:status(handle), "waiting", "status reads hold the parked phase")
    Assert.isNil(player:failure(handle), "parked occurrences carry no failure")
  end
  Assert.equal(#helpers.log.acquired, 1, "status reads stage nothing more")
  Assert.equal(#helpers.log.created, 1, "status reads construct nothing more")
  player:stepSourceTick({ tick = 2 })
  player:stepSourceTick({ tick = 3 })
  player:stepSourceTick({ tick = 4 })
  Assert.equal(#helpers.log.acquired, 1, "parked ticks never restage the dependency")
  Assert.equal(#helpers.log.created, 1, "parked ticks never reconstruct the child")
  Assert.equal(#helpers.log.played, 0, "the two-tick load delay holds through the fourth tick")
  player:stepSourceTick({ tick = 5 })
  Assert.equal(#helpers.log.played, 1, "the stream advances past the drained wait in source order")
  Assert.equal(player:status(handle), "waiting", "the still-playing voice holds the stream end")
  Assert.equal(#helpers.log.disposed, 0, "the loaded particle system stays owned while the occurrence runs")
end

function T.particle_creation_repeats_once_per_loop_visit()
  local helpers = collaborators()
  function helpers.tasks.create(kind, _args, _context, _services)
    helpers.log.created[#helpers.log.created + 1] = kind
    local task = { _state = "running" }
    function task.stepSourceTick(_tick)
      task._state = "complete"
    end
    function task.status()
      return task._state
    end
    function task.cancel(_reason)
      task._state = "cancelled"
      helpers.log.cancelled[#helpers.log.cancelled + 1] = kind
    end
    function task.dispose()
      helpers.log.disposed[#helpers.log.disposed + 1] = kind
    end
    return task
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      { op = "reserve-loop-slot", values = { 2 }, branchTarget = 2, resumeTarget = 2 },
      {
        op = "create-battler-effect",
        taskKind = "battle-particle-emitter-battler-path",
        resource = "battle/particle-emitter/loop-effect",
        systemIndex = 0,
      },
      { op = "advance-loop-slot" },
      { op = "reset-blend-alpha" },
    })
  ))
  for _ = 1, 10 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "both loop visits drain to completion")
  Assert.equal(#helpers.log.acquired, 2, "each real loop visit stages exactly once")
  Assert.equal(#helpers.log.created, 2, "each real loop visit constructs exactly once")
  Assert.equal(#helpers.log.released, 2, "each staged lease releases exactly once")
end

function T.parked_creation_cancels_and_fails_without_leaking()
  local player, handle, helpers = startNew(programOf({
    {
      op = "create-battler-effect",
      taskKind = "battle-particle-emitter-battler-path",
      resource = "battle/particle-emitter/cancel-effect",
      systemIndex = 0,
    },
    { op = "reset-blend-alpha" },
  }))
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "the creation parks before cancellation")
  local second = assert(player:start(
    packet("second-occurrence"),
    programOf({
      { op = "reset-blend-alpha" },
    })
  ))
  player:cancel(handle, "withdrawn")
  Assert.equal(player:status(handle), "cancelled", "cancellation lands on cancelled")
  player:cancel(handle, "repeated")
  player:stepSourceTick({ tick = 2 })
  player:stepSourceTick({ tick = 3 })
  Assert.equal(player:status(handle), "cancelled", "terminal phases never move again")
  Assert.equal(#helpers.log.acquired, 1, "the cancelled visit staged exactly once")
  Assert.equal(#helpers.log.created, 1, "the cancelled visit constructed exactly once")
  Assert.equal(#helpers.log.released, 1, "the cancelled lease releases exactly once")
  Assert.equal(#helpers.log.cancelled, 1, "the cancelled child cancels exactly once")
  Assert.equal(#helpers.log.disposed, 1, "the cancelled child disposes exactly once")
  Assert.equal(player:status(second), "complete", "the independent occurrence still runs normally")

  local throwing = collaborators()
  function throwing.resources.resolve(_key)
    error("synthetic staging failure")
  end
  local failPlayer = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = throwing.audio,
    resources = throwing.resources,
    tasks = throwing.tasks,
    services = { onNativeFrame = function() end },
  }))
  local failed = assert(failPlayer:start(
    packet(),
    programOf({
      {
        op = "create-battler-effect",
        taskKind = "battle-particle-emitter-battler-path",
        resource = "battle/particle-emitter/failing-effect",
        systemIndex = 0,
      },
      { op = "reset-blend-alpha" },
    })
  ))
  failPlayer:stepSourceTick({ tick = 1 })
  Assert.equal(failPlayer:status(failed), "failed", "a throwing stage fails the occurrence")
  Assert.equal(#throwing.log.created, 0, "failed staging constructs no child")
  local fault = failPlayer:failure(failed)
  Assert.notNil(fault, "the failure carries its provenance")
  Assert.equal(fault.op, "create-battler-effect", "the detail names the failing instruction")

  local exploding = collaborators()
  function exploding.tasks.create(_kind, _args, _context, _services)
    error("synthetic child construction failure")
  end
  local burstPlayer = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = exploding.audio,
    resources = exploding.resources,
    tasks = exploding.tasks,
    services = { onNativeFrame = function() end },
  }))
  local burst = assert(burstPlayer:start(
    packet(),
    programOf({
      {
        op = "create-battler-effect",
        taskKind = "battle-particle-emitter-battler-path",
        resource = "battle/particle-emitter/burst-effect",
        systemIndex = 0,
      },
      { op = "reset-blend-alpha" },
    })
  ))
  burstPlayer:stepSourceTick({ tick = 1 })
  Assert.equal(burstPlayer:status(burst), "failed", "a throwing construction fails the occurrence")
  Assert.equal(#exploding.log.acquired, 1, "the failed visit staged once before constructing")
  Assert.equal(#exploding.log.released, 1, "the earlier lease releases exactly once")

  local hollow = collaborators()
  function hollow.resources.resolve(_key)
    return nil
  end
  local hollowPlayer = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = hollow.audio,
    resources = hollow.resources,
    tasks = hollow.tasks,
    services = { onNativeFrame = function() end },
  }))
  local hollowHandle = assert(hollowPlayer:start(
    packet(),
    programOf({
      {
        op = "create-battler-effect",
        taskKind = "battle-particle-emitter-battler-path",
        resource = "battle/particle-emitter/hollow-effect",
        systemIndex = 0,
      },
      { op = "reset-blend-alpha" },
    })
  ))
  hollowPlayer:stepSourceTick({ tick = 1 })
  Assert.equal(hollowPlayer:status(hollowHandle), "failed", "an empty stage fails instead of registering")
  Assert.equal(#hollow.log.created, 0, "an empty stage constructs no child")
  Assert.equal(#hollow.log.released, 0, "nothing acquired means nothing released")
end

local function sideBattler(slot, sideType, combatant, activation)
  return { combatant = combatant or 1, activation = activation or 1, slot = slot, sideType = sideType }
end

local function sidePacket(attacker, targets)
  return {
    launchId = "side-branch-probe",
    packetId = 7,
    event = { sequence = 1, effectKey = "side-branch-probe" },
    visualSeed = 11,
    topology = { attacker = attacker, defender = targets[1], targets = targets },
  }
end

local function startWithSides(program, attacker, targets)
  local helpers = collaborators()
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(sidePacket(attacker, targets), program))
  return player, handle, helpers
end

-- SetSEPan and PanSweepSE convert their pans by the battler sides before
-- the effect players or the sweep task see them.
function T.effect_pan_and_pan_sweeps_convert_by_battler_sides()
  local player, handle, helpers = startWithSides(
    programOf({
      { op = "set-effect-pan", values = { 45 } },
      {
        op = "submit-sound-action",
        sound = "sweep-cue",
        taskKind = "positioned-sound-motion",
        panConversion = "converted-step",
        values = { -117, 117, -39, 1 },
      },
    }),
    sideBattler("solo-enemy", 1, 3, 9),
    { sideBattler("solo-player", 0, 1, 7) }
  )
  local pans = {}
  function helpers.audio.setEffectPan(pan)
    pans[#pans + 1] = pan
  end
  player:stepSourceTick({ tick = 1 })
  Assert.deepEqual(pans, { -45 }, "an enemy attacker on a player defender mirrors the effect pan")
  Assert.deepEqual(
    helpers.log.spawnArgs[1].args.sourcePan,
    { startPan = 117, endPan = -117, panStep = -39, interval = 1 },
    "the sweep mirrors its endpoints and steps toward the end pan"
  )
  Assert.isTrue(player:status(handle) ~= "failed", "the conversions keep the occurrence running")
end

function T.positioned_sound_pan_follows_both_battler_sides()
  local cases = {
    { 0, 1, 45, 45 },
    { 1, 0, 45, -45 },
    { 0, 2, 45, -45 },
    { 1, 3, -45, 45 },
  }
  for _, case in ipairs(cases) do
    local parts = collaborators()
    local pans = {}
    function parts.audio.play(_, pan)
      pans[#pans + 1] = pan
    end
    local player = assert(BattleAnimationPlayer.new({
      scene = {},
      audio = parts.audio,
      resources = parts.resources,
      tasks = parts.tasks,
      services = { onNativeFrame = function() end },
    }))
    local handle = assert(
      player:start(
        sidePacket(sideBattler(nil, case[1]), { sideBattler(nil, case[2], 2, 2) }),
        programOf({ { op = "play-positioned-sound", sound = "pan-probe", values = { case[3] } } })
      )
    )
    player:stepSourceTick({ tick = 1 })
    Assert.equal(player:status(handle), "waiting", "the positioned sound starts")
    Assert.equal(pans[1], case[4], "the source side combination resolves the sound pan")
  end
end

function T.animation_cry_carries_source_parameters_and_attacker()
  local parts = collaborators()
  local voice = nil
  function parts.audio.play(_, detail)
    voice = detail
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = parts.audio,
    resources = parts.resources,
    tasks = parts.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(
    player:start(
      sidePacket(sideBattler("solo-enemy", 1, 3, 9), { sideBattler("solo-player", 0, 1, 7) }),
      programOf({ { op = "play-cry", values = { 5, 45, 127 } } })
    )
  )
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "the animation owns its cry")
  Assert.notNil(voice, "the source cry is sent with its battler and voice parameters")
  Assert.equal(voice.kind, "cry", "the source cue addresses the cry player")
  Assert.equal(voice.combatant, 3, "the attacker voices its own cry")
  Assert.equal(voice.pattern, 5, "the script selects the cry pattern")
  Assert.equal(voice.pan, -45, "the source side conversion applies to cry pan")
  Assert.equal(voice.volume, 127, "the script's volume reaches the voice")
end

function T.side_equality_takes_the_equal_target_on_matching_sides()
  local player, handle, helpers = startWithSides(
    programOf({
      { op = "branch-on-side-equality", values = {}, branchTarget = 4, alternateTarget = 2 },
      { op = "play-sound", sound = "cross-side-cue" },
      { op = "skip-words", target = 5 },
      { op = "play-sound", sound = "equal-side-cue" },
    }),
    sideBattler("solo-player", 0),
    { sideBattler("player-side-slot-2", 4, 5, 8) }
  )
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "matching sides take the equal branch without failing")
  Assert.deepEqual(helpers.log.played, { "equal-side-cue" }, "the equal-side path sounds")
end

function T.side_equality_falls_through_on_opposite_sides()
  local player, handle, helpers = startWithSides(
    programOf({
      { op = "branch-on-side-equality", values = {}, branchTarget = 4, alternateTarget = 2 },
      { op = "play-sound", sound = "cross-side-cue" },
      { op = "skip-words", target = 5 },
      { op = "play-sound", sound = "equal-side-cue" },
    }),
    sideBattler("solo-player", 0),
    { sideBattler("solo-enemy", 1, 2, 9) }
  )
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "opposite sides take the alternate branch without failing")
  Assert.deepEqual(helpers.log.played, { "cross-side-cue" }, "the cross-side path sounds")
end

function T.side_predicate_selector_zero_reads_the_attacker_side()
  local player, handle, helpers = startWithSides(
    programOf({
      { op = "branch-on-side-predicate", values = { 0 }, branchTarget = 4, alternateTarget = 2 },
      { op = "play-sound", sound = "user-player-cue" },
      { op = "skip-words", target = 5 },
      { op = "play-sound", sound = "user-foe-cue" },
    }),
    sideBattler("solo-enemy", 1, 2, 9),
    { sideBattler("solo-player", 0) }
  )
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "selector zero follows the attacker without failing")
  Assert.deepEqual(helpers.log.played, { "user-foe-cue" }, "a foe-side user takes the special branch")
end

function T.side_predicate_other_selectors_read_the_single_target_side()
  local player, handle, helpers = startWithSides(
    programOf({
      { op = "branch-on-side-predicate", values = { 1 }, branchTarget = 4, alternateTarget = 2 },
      { op = "play-sound", sound = "target-player-cue" },
      { op = "skip-words", target = 5 },
      { op = "play-sound", sound = "target-foe-cue" },
    }),
    sideBattler("solo-player", 0),
    { sideBattler("solo-enemy", 1, 2, 9) }
  )
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "a nonzero selector follows the target without failing")
  Assert.deepEqual(helpers.log.played, { "target-foe-cue" }, "a foe-side target takes the special branch")
end

-- The native run keeps one defender even across a spread: the side
-- branches read that frozen defender and never a later recipient.
function T.side_branches_read_the_frozen_defender_and_fail_without_topology()
  local spread = {
    sideBattler("player-side-slot-2", 4, 2, 9),
    sideBattler("enemy-side-slot-1", 3, 4, 10),
  }
  local player, handle, helpers = startWithSides(
    programOf({
      { op = "branch-on-side-equality", values = {}, branchTarget = 4, alternateTarget = 2 },
      { op = "play-sound", sound = "cross-side-cue" },
      { op = "skip-words", target = 5 },
      { op = "play-sound", sound = "equal-side-cue" },
    }),
    sideBattler("player-side-slot-1", 2),
    spread
  )
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "a spread branches on its frozen defender")
  Assert.deepEqual(helpers.log.played, { "equal-side-cue" }, "the same-side defender takes the equal branch")

  local bare, bareHandle = startNew(programOf({
    { op = "branch-on-side-equality", values = {}, branchTarget = 2, alternateTarget = 2 },
    { op = "reset-blend-alpha" },
  }))
  bare:stepSourceTick({ tick = 1 })
  Assert.equal(bare:status(bareHandle), "failed", "equality without topology stays loud")

  local barePredicate, barePredicateHandle = startNew(programOf({
    { op = "branch-on-side-predicate", values = { 0 }, branchTarget = 2, alternateTarget = 2 },
    { op = "reset-blend-alpha" },
  }))
  barePredicate:stepSourceTick({ tick = 1 })
  Assert.equal(barePredicate:status(barePredicateHandle), "failed", "predicates without topology stay loud")
end

function T.side_predicate_selector_zero_ignores_spread_targets()
  local player, handle, helpers = startWithSides(
    programOf({
      { op = "branch-on-side-predicate", values = { 0 }, branchTarget = 4, alternateTarget = 2 },
      { op = "play-sound", sound = "user-player-cue" },
      { op = "skip-words", target = 5 },
      { op = "play-sound", sound = "user-foe-cue" },
    }),
    sideBattler("player-side-slot-1", 2),
    {
      sideBattler("enemy-side-slot-1", 3, 2, 9),
      sideBattler("enemy-side-slot-2", 5, 4, 10),
    }
  )
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "selector zero needs only the attacker")
  Assert.deepEqual(helpers.log.played, { "user-player-cue" }, "a player-side user takes the ordinary branch")
end

function T.side_classes_follow_side_type_parity_without_slot_names()
  local player, handle, helpers = startWithSides(
    programOf({
      { op = "branch-on-side-equality", values = {}, branchTarget = 4, alternateTarget = 2 },
      { op = "play-sound", sound = "cross-side-cue" },
      { op = "skip-words", target = 5 },
      { op = "play-sound", sound = "equal-side-cue" },
    }),
    { combatant = 1, activation = 1, sideType = 1 },
    { { combatant = 2, activation = 2, sideType = 3 } }
  )
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "odd side types share the foe-side class without slot names")
  Assert.deepEqual(helpers.log.played, { "equal-side-cue" }, "the foe-side pair takes the equal branch")
end

-- Opcode 87 jumps while the occurrence attacker is the mon walking
-- behind the player (BattleAnimScriptCmd_JumpIfAttackerActive reads
-- the frozen attackerActive context flag): the flag set takes the
-- branch target, the flag clear takes the alternate, and a missing
-- flag stays loud. The pictured scene state stays present in every
-- case so only the flag can select the arm.
local function startAttackerActive(program, attacker, active)
  local helpers = collaborators()
  local scene = {}
  function scene.pictureState(_, activation)
    if
      type(activation) == "table"
      and activation.combatant == attacker.combatant
      and activation.activation == attacker.activation
    then
      return {}
    end
    return nil
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = scene,
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local packet = sidePacket(attacker, {})
  packet.context = { attackerActive = active }
  local handle = assert(player:start(packet, program))
  return player, handle, helpers
end

local function attackerActiveProgram()
  return programOf({
    { op = "branch-on-battle-flag", values = { 2 }, branchTarget = 4, alternateTarget = 2 },
    { op = "play-sound", sound = "left-cue" },
    { op = "skip-words", target = 5 },
    { op = "play-sound", sound = "active-cue" },
  })
end

function T.attacker_active_branches_follow_the_active_flag()
  local attacker = sideBattler("player-side-slot-1", 2, 1, 7)
  local present, presentHandle, presentHelpers = startAttackerActive(attackerActiveProgram(), attacker, true)
  present:stepSourceTick({ tick = 1 })
  Assert.equal(present:status(presentHandle), "waiting", "an active attacker keeps playing")
  Assert.deepEqual(presentHelpers.log.played, { "active-cue" }, "the active attacker takes the branch target")

  local gone, goneHandle, goneHelpers = startAttackerActive(attackerActiveProgram(), attacker, false)
  gone:stepSourceTick({ tick = 1 })
  Assert.equal(gone:status(goneHandle), "waiting", "an inactive attacker keeps playing")
  Assert.deepEqual(goneHelpers.log.played, { "left-cue" }, "the inactive attacker falls through even while pictured")

  local bare, bareHandle = startNew(programOf({
    { op = "branch-on-battle-flag", values = { 2 }, branchTarget = 2, alternateTarget = 2 },
    { op = "reset-blend-alpha" },
  }))
  bare:stepSourceTick({ tick = 1 })
  Assert.equal(bare:status(bareHandle), "failed", "attacker-active branches without the active flag stay loud")
end

-- The two-arm dispatch behind opcode 13 reads bit 0 of the frozen
-- animation variant (BattleAnimScriptCmd_JumpByVariantBit0 in
-- src/battle/battle_anim_system.c): bit clear takes the first script
-- word (the compiler-lowered alternateTarget), bit set takes the
-- second word (the branchTarget). The move phase fact stays direct in
-- every probe so only the variant can select the arm.
local function playbackWithVariant(variant)
  return {
    launchId = "flag-probe",
    packetId = 1,
    event = {
      sequence = 1,
      effectKey = "FLY",
      move = { selected = "FLY", executed = "FLY", phase = "direct" },
    },
    context = { animationVariant = variant },
    visualSeed = 1,
  }
end

local function flagProgram()
  return programOf({
    { op = "branch-on-battle-flag", values = { 1 }, branchTarget = 4, alternateTarget = 2 },
    { op = "play-sound", sound = "charge-half" },
    { op = "skip-words", target = 5 },
    { op = "play-sound", sound = "strike-half" },
  })
end

local function startFlagged(program, playback)
  local helpers = collaborators()
  helpers.audio.done["charge-half"] = true
  helpers.audio.done["strike-half"] = true
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(playback, program))
  for _ = 1, 3 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" or player:status(handle) == "failed" then
      break
    end
  end
  return player, handle, helpers
end

function T.battle_flag_variant_zero_advances_to_the_first_half()
  local player, handle, helpers = startFlagged(flagProgram(), playbackWithVariant(0))
  Assert.equal(player:status(handle), "complete", "variant zero completes through the first half")
  Assert.deepEqual(helpers.log.played, { "charge-half" }, "variant zero plays only the first half")
  Assert.equal(#helpers.log.created, 0, "the branch constructs no child")
end

function T.battle_flag_variant_one_jumps_to_the_second_half()
  local player, handle, helpers = startFlagged(flagProgram(), playbackWithVariant(1))
  Assert.equal(player:status(handle), "complete", "variant one completes through the second half")
  Assert.deepEqual(helpers.log.played, { "strike-half" }, "variant one plays only the second half")
  Assert.equal(#helpers.log.created, 0, "the branch constructs no child")
end

-- The six-arm weather dispatch names clear, rain, sand, sun, hail, and
-- other: an effective weather outside the five named arms (fog rides
-- the field condition without matching a weather mask) takes the
-- final other arm instead of failing the occurrence.
function T.weather_branch_maps_unknown_weather_to_the_other_case()
  local helpers = collaborators()
  helpers.audio.done["other-cue"] = true
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start({
    launchId = "weather-probe",
    packetId = 1,
    context = { effectiveWeather = "fog" },
    visualSeed = 1,
  }, programOf({
    {
      op = "branch-on-weather-condition",
      branchCases = {
        { condition = "clear", target = 2 },
        { condition = "rain", target = 4 },
        { condition = "sand", target = 6 },
        { condition = "sun", target = 8 },
        { condition = "hail", target = 10 },
        { condition = "other", target = 12 },
      },
    },
    { op = "play-sound", sound = "clear-cue" },
    { op = "skip-words", target = 13 },
    { op = "play-sound", sound = "rain-cue" },
    { op = "skip-words", target = 13 },
    { op = "play-sound", sound = "sand-cue" },
    { op = "skip-words", target = 13 },
    { op = "play-sound", sound = "sun-cue" },
    { op = "skip-words", target = 13 },
    { op = "play-sound", sound = "hail-cue" },
    { op = "skip-words", target = 13 },
    { op = "play-sound", sound = "other-cue" },
    { op = "reset-blend-alpha" },
  })))
  for _ = 1, 3 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" or player:status(handle) == "failed" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "fog completes through the other arm")
  Assert.deepEqual(helpers.log.played, { "other-cue" }, "fog plays only the other arm")
end

-- Serial completed occurrences leave no retained records: five hundred
-- one-shot visuals run through the real cue player and the real
-- animation player, each retiring once at its completion observation, so
-- the live array stays bounded and retired handles answer nothing.
function T.serial_completed_occurrences_leave_no_retained_records()
  local BattleTimeline = require("game.hgss.src.battle.BattleTimeline")
  local BattlePresentationModel = require("game.hgss.src.battle.BattlePresentationModel")
  local helpers = collaborators()
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local started = {}
  local retired = {}
  local effects = {
    start = function(cue)
      local handle = player:start({
        launchId = cue.launchId,
        packetId = cue.packetId,
        event = cue.event,
        visualSeed = cue.visualSeed,
      }, {
        entry = "main",
        instructions = {
          { op = "interpreter-wait", values = { 1 } },
          { op = "reset-blend-alpha" },
        },
        subprograms = {},
        taskKinds = {},
      })
      if handle ~= nil then
        started[#started + 1] = handle
      end
      return handle
    end,
    status = function(handle)
      return player:status(handle)
    end,
    cancel = function(handle, reason)
      player:cancel(handle, reason)
    end,
    retire = function(handle)
      retired[#retired + 1] = handle
      if type(player.retire) == "function" then
        return player:retire(handle)
      end
      return true
    end,
  }
  local ManifestFixture = require("tests.support.BattlePresentationManifestFixture")
  local timeline = BattleTimeline.new({
    encounterFadeColor = "white",
    effects = effects,
    slotGeometry = ManifestFixture.manifest().battlefield.slots,
    messageText = function(_, key)
      return key
    end,
  })
  local function timelineView(foeHp)
    return {
      own = {
        {
          combatant = 1,
          side = 1,
          controller = "alpha",
          active = true,
          position = 1,
          activation = 1,
          hp = 52,
          maxHp = 52,
          species = "EEVEE",
          form = 0,
          name = "LEAD",
          level = 20,
          moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
        },
      },
      foes = {
        {
          combatant = 2,
          side = 2,
          controller = "beta",
          active = true,
          position = 2,
          activation = 2,
          hp = foeHp,
          maxHp = 57,
          species = "EEVEE",
          form = 0,
          name = "FOE",
          level = 20,
        },
      },
    }
  end
  local function serialStrike(sequence, actionId, foeHp)
    return {
      sequence = sequence,
      kind = "struck",
      cause = { key = "TACKLE", kind = "move" },
      audience = "public",
      actionId = actionId,
      effectKey = "TACKLE",
      actors = { { combatant = 1 } },
      targets = { { combatant = 2 } },
      move = { selected = "TACKLE", executed = "TACKLE", phase = "direct" },
      payload = { target = 2, damage = 14, hitIndex = sequence },
      observation = { hp = { [1] = 52, [2] = foeHp } },
      after = { hp = { [1] = 52, [2] = foeHp } },
      visualSeed = sequence * 3 + 1,
      -- Each serial strike is its own source call cycle: the producer
      -- execution moment admits the visual the lifecycle then drains.
      presentation = {
        context = {},
        execution = {
          selectedMove = "TACKLE",
          executedMove = "TACKLE",
          moment = "use",
          branch = "default",
          attacker = { combatant = 1, activation = 1 },
          defender = { combatant = 2, activation = 2 },
          targets = { { combatant = 2, activation = 2 } },
          damage = -14,
          power = 35,
          friendship = 70,
          hitOrdinal = 1,
          hitCount = 1,
          hitCycle = 1,
        },
      },
    }
  end
  timeline:reset(timelineView(57))
  local total = 500
  local maxLive = 0
  local drainTicks = {}
  for index = 1, total do
    local packet = BattlePresentationModel.packet(
      timelineView(57),
      { events = { serialStrike(index, 5000 + index, 43) } },
      timelineView(43),
      { launchId = "serial-probe", packetId = index }
    )
    Assert.isTrue(timeline:present(packet), "serial packet admits: " .. tostring(index))
    local ticks = 0
    while not timeline:settled() and ticks < 6000 do
      ticks = ticks + 1
      timeline:update(1 / 30, function(_)
        return true
      end)
      player:stepSourceTick({ tick = ticks })
      local live = #player._occurrences
      if live > maxLive then
        maxLive = live
      end
    end
    drainTicks[index] = ticks
    Assert.isTrue(timeline:settled(), "serial cue drains: " .. tostring(index))
  end
  Assert.equal(#started, total, "every serial visual starts exactly once")
  Assert.equal(#retired, total, "every serial visual retires once at consumption")
  Assert.equal(#player._occurrences, 0, "no occurrence records rest at the end")
  local indexed = 0
  for _ in pairs(player._byId) do
    indexed = indexed + 1
  end
  Assert.equal(indexed, 0, "no handle index entries rest at the end")
  Assert.isTrue(maxLive <= 2, "per-tick visits stay bounded, saw " .. tostring(maxLive))
  Assert.isNil(player:status(started[1]), "the first retired handle answers nothing")
  Assert.isNil(player:status(started[total]), "the last retired handle answers nothing")
  Assert.equal(started[1].id, 1, "handle identities open at one")
  Assert.equal(started[total].id, total, "handle identities never reuse across the run")
  Assert.isTrue(drainTicks[total] <= drainTicks[1], "later cues cost no more ticks than the first")
  Assert.deepEqual(timeline:diagnostics(), {}, "no diagnostics across the run")
end

function T.battle_flag_other_operands_and_malformed_variants_fail_loud()
  local cases = {
    { values = { 2 }, playback = playbackWithVariant(0), name = "values {2} without the active flag" },
    { values = { 1 }, playback = { launchId = "flag-probe", packetId = 1 }, name = "missing context" },
    {
      values = { 1 },
      playback = { launchId = "flag-probe", packetId = 1, context = {} },
      name = "missing variant",
    },
    { values = { 1 }, playback = playbackWithVariant("1"), name = "string variant" },
    { values = { 1 }, playback = playbackWithVariant(true), name = "boolean variant" },
    { values = {}, playback = playbackWithVariant(0), name = "empty values" },
    { values = { 1, 2 }, playback = playbackWithVariant(0), name = "two values" },
  }
  for _, case in ipairs(cases) do
    local program = programOf({
      { op = "branch-on-battle-flag", values = case.values, branchTarget = 3, alternateTarget = 2 },
      { op = "play-sound", sound = "charge-half" },
      { op = "play-sound", sound = "strike-half" },
    })
    local player, handle, helpers = startFlagged(program, case.playback)
    Assert.equal(player:status(handle), "failed", case.name .. " fails instead of guessing a battle context")
    local fault = player:failure(handle)
    Assert.notNil(fault, case.name .. " carries its failure provenance")
    Assert.equal(fault.op, "branch-on-battle-flag", case.name .. " names the failing instruction")
    Assert.equal(#helpers.log.created, 0, case.name .. " constructs no child")
    Assert.equal(#helpers.log.acquired, 0, case.name .. " stages no lease")
  end
end

-- The opcode-71 interpreter-state branch (native ov07_0221D214 at
-- pret/pokeheartgold asm/overlay_07.s, comparing the ov07_0221BFC0
-- contest-mode indicator against one) reads the indicator retail
-- zero-initializes at interpreter construction, so the ==1 arm never
-- matches and the occurrence falls through to the battle half.
-- Compiler-faithful shape: values {1}, branchTarget at the ==1 arm,
-- alternateTarget at the fall-through arm.
function T.interpreter_state_contest_indicator_falls_through_to_the_battle_half()
  local helpers = collaborators()
  helpers.audio.done["battle-half"] = true
  helpers.audio.done["contest-half"] = true
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    playbackWithVariant(0),
    programOf({
      { op = "branch-on-interpreter-state", values = { 1 }, branchTarget = 4, alternateTarget = 2 },
      { op = "play-sound", sound = "battle-half" },
      { op = "skip-words", target = 5 },
      { op = "play-sound", sound = "contest-half" },
    })
  ))
  for _ = 1, 3 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" or player:status(handle) == "failed" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "the zeroed contest indicator completes through the battle half")
  Assert.deepEqual(helpers.log.played, { "battle-half" }, "the fall-through plays only the battle half")
end

function T.carved_out_context_families_stay_loud_on_any_variant()
  -- Compiler-faithful shapes (see BattleAnimationCompiler lowering): the
  -- no-values interpreter-state form never admits through the strict
  -- program schema, while every remaining admitted context branch fails
  -- at its handler with provenance even when the animation variant is
  -- well-formed. The admitted opcode-71 interpreter-state form is not
  -- carved out: its contest-mode indicator is retail zero-initialized,
  -- so it falls through (see the test above).
  local refused = programOf({
    { op = "branch-on-interpreter-state", branchTarget = 2 },
    { op = "reset-blend-alpha" },
  })
  local helpers = collaborators()
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  Assert.isNil(player:start(playbackWithVariant(0), refused), "the no-values interpreter-state form never admits")
  local ops = {
    {
      op = "branch-on-side-mask",
      branchCases = { { sideMask = 3, target = 2 }, { otherwise = true, target = 2 } },
    },
    {
      op = "branch-on-picture-state",
      values = { 0 },
      branchTarget = 2,
      alternateTarget = nil,
    },
  }
  for _, probe in ipairs(ops) do
    local instruction = { op = probe.op, branchTarget = probe.branchTarget, alternateTarget = probe.alternateTarget }
    if probe.values ~= nil then
      instruction.values = probe.values
    end
    if probe.branchCases ~= nil then
      instruction.branchCases = probe.branchCases
    end
    local player, handle, helpers = startFlagged(programOf({ instruction }), playbackWithVariant(0))
    Assert.equal(player:status(handle), "failed", probe.op .. " stays loud even with a well-formed variant")
    local fault = player:failure(handle)
    Assert.notNil(fault, probe.op .. " carries its failure provenance")
    Assert.equal(fault.op, probe.op, probe.op .. " names the failing instruction")
    Assert.equal(#helpers.log.created, 0, probe.op .. " constructs no child")
  end
end

function T.stream_end_holds_uncounted_tasks_then_retires_everything_once()
  -- Uncounted raw work holds the stream end instead of leaking past
  -- it: completion retires every owned record, voice, and lease exactly
  -- once.
  local helpers = collaborators()
  local finishesAt = { [1] = 3 }
  local ticks = 0
  function helpers.tasks.create(kind, args, _context, _services)
    helpers.log.created[#helpers.log.created + 1] = kind
    local id = #helpers.log.created
    local task = { _state = "running" }
    function task.stepSourceTick(_tick)
      ticks = ticks + 1
      helpers.log.steps[#helpers.log.steps + 1] = kind
      if ticks >= (finishesAt[id] or 1) then
        task._state = "complete"
      end
    end
    function task.status()
      return task._state
    end
    function task.cancel(_reason)
      task._state = "cancelled"
      helpers.log.cancelled[#helpers.log.cancelled + 1] = kind
    end
    function task.dispose()
      helpers.log.disposed[#helpers.log.disposed + 1] = kind
    end
    return task
  end
  function helpers.audio.isFinished(_name)
    return true
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      {
        op = "schedule-battle-task",
        taskKind = "battle-background-blend-transition",
        taskInputRule = "tail-rule",
        values = { 1 },
      },
      { op = "reset-blend-alpha" },
    })
  ))
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "the live tail holds the stream end")
  player:stepSourceTick({ tick = 2 })
  Assert.equal(player:status(handle), "waiting", "the tail still holds the stream end")
  for _ = 1, 6 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "the drained tail releases the stream end")
  Assert.equal(#helpers.log.disposed, 1, "the tail task disposes exactly once")
  Assert.equal(#helpers.log.cancelled, 0, "completion cancels nothing")
  Assert.isTrue(player:retire(handle), "the terminal occurrence retires")
  Assert.isTrue(not player:retire(handle), "retirement never repeats")
end

function T.effects_waits_stay_parked_until_every_particle_task_drains()
  -- Two overlapping emitters: the first drain must not release a wait
  -- that still names a live emitter. The wait reads live emitters,
  -- never the particle bookkeeping records.
  local helpers = collaborators()
  function helpers.tasks.create(kind, _args, _context, _services)
    helpers.log.created[#helpers.log.created + 1] = kind
    local task = { _state = "running" }
    function task.stepSourceTick(_tick) end
    function task.status()
      return task._state
    end
    function task.cancel(_reason)
      task._state = "cancelled"
    end
    function task.dispose()
      helpers.log.disposed[#helpers.log.disposed + 1] = kind
    end
    return task
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      {
        op = "create-parameterized-battler-effect",
        taskKind = "battler-effect-continuation",
        actionProfile = "particle-emitter-default",
        emitter = 0,
        systemIndex = 0,
      },
      {
        op = "create-parameterized-battler-effect",
        taskKind = "battler-effect-continuation",
        actionProfile = "particle-emitter-default",
        emitter = 1,
        systemIndex = 0,
      },
      { op = "wait-for-battler-effects" },
      { op = "reset-blend-alpha" },
    })
  ))
  local occurrence = player._occurrences[#player._occurrences]
  occurrence.particles.systems[0] = { simulation = { emitters = { {}, {} } } }
  for tick = 1, 2 do
    player:stepSourceTick({ tick = tick })
    Assert.equal(player:status(handle), "waiting", "the live emitters hold the wait on tick " .. tick)
  end
  occurrence.particles.systems[0].simulation.emitters = { {} }
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "the first drain does not release the wait")
  occurrence.particles.systems[0].simulation.emitters = {}
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "the drained wait opens the stream end")
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "complete", "the drained emitters release the wait and the stream end")
  Assert.equal(#helpers.log.disposed, 2, "completion disposes each particle record once")
end

function T.sound_waits_create_no_sound_and_escape_stuck_voices()
  -- A wait with no pending sound work advances without playing
  -- anything; a stuck voice holds only until the source 90-tick escape
  -- releases past the wait, and the stream end escapes to completion.
  local played = {}
  local helpers = collaborators()
  function helpers.audio.play(name)
    played[#played + 1] = name
  end
  function helpers.audio.isFinished(_name)
    return false
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      { op = "wait-for-sound", values = { 90 } },
      { op = "play-sound", sound = "after-wait-cue" },
    })
  ))
  player:stepSourceTick({ tick = 1 })
  Assert.deepEqual(played, { "after-wait-cue" }, "the empty wait invents no voice")
  local stuck = assert(player:start(
    packet(),
    programOf({
      { op = "play-sound", sound = "stuck-cue" },
      { op = "wait-for-sound", values = { 90 } },
      { op = "play-sound", sound = "downstream-cue" },
    })
  ))
  for tick = 1, 95 do
    player:stepSourceTick({ tick = tick })
  end
  Assert.isTrue(
    #played >= 3 and played[#played] == "downstream-cue",
    "the stuck voice escapes past the wait instead of parking forever"
  )
  for _ = 1, 200 do
    player:stepSourceTick({ tick = 1 })
    local status = player:status(stuck)
    if status == "complete" or status == "failed" then
      break
    end
  end
  Assert.equal(player:status(stuck), "complete", "the stuck stream end escapes to native completion")
  Assert.isNil(player:failure(stuck), "the escaped stream end carries no failure")
end

function T.sound_waits_drain_every_unfinished_voice_before_releasing()
  -- Native WaitForSoundTasks holds until the global SE-playing
  -- condition clears: the newest voice finishing first must not
  -- release the wait while an earlier started SE still plays.
  local helpers = collaborators()
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      { op = "play-sound", sound = "long-cue" },
      { op = "play-sound", sound = "short-cue" },
      { op = "wait-for-sound", values = { 90 } },
      { op = "play-sound", sound = "downstream-cue" },
      { op = "reset-blend-alpha" },
    })
  ))
  player:stepSourceTick({ tick = 1 })
  Assert.deepEqual(helpers.log.played, { "long-cue", "short-cue" }, "both voices start before the wait")
  -- The downstream cue finishes at once when played: only the two
  -- awaited voices may hold the wait and the stream end.
  helpers.audio.done["downstream-cue"] = true
  helpers.audio.done["short-cue"] = true
  for _ = 1, 5 do
    player:stepSourceTick({ tick = 2 })
  end
  Assert.deepEqual(
    helpers.log.played,
    { "long-cue", "short-cue" },
    "the finished newest voice never releases the wait past the still-playing first voice"
  )
  Assert.equal(player:status(handle), "waiting", "the first voice still holds the wait")
  helpers.audio.done["long-cue"] = true
  for _ = 1, 5 do
    player:stepSourceTick({ tick = 3 })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.deepEqual(
    helpers.log.played,
    { "long-cue", "short-cue", "downstream-cue" },
    "the drained voices release the wait in source order"
  )
  Assert.equal(player:status(handle), "complete", "the drained voices complete the stream")
end

function T.overlapping_occurrences_retire_cancelled_work_without_touching_survivors()
  -- A cancelled long occurrence disposes its live tail exactly once
  -- while a short overlapping occurrence still completes on its own.
  local helpers = collaborators()
  local ticks = 0
  function helpers.tasks.create(kind, _args, _context, _services)
    helpers.log.created[#helpers.log.created + 1] = kind
    local task = { _state = "running" }
    function task.stepSourceTick(_tick)
      ticks = ticks + 1
      helpers.log.steps[#helpers.log.steps + 1] = kind
      if kind == "battle-palette-fade" then
        task._state = "complete"
      end
    end
    function task.status()
      return task._state
    end
    function task.cancel(_reason)
      task._state = "cancelled"
      helpers.log.cancelled[#helpers.log.cancelled + 1] = kind
    end
    function task.dispose()
      helpers.log.disposed[#helpers.log.disposed + 1] = kind
    end
    return task
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local function spawn(kind)
    return assert(player:start(
      packet(),
      programOf({
        { op = "schedule-battle-task", taskKind = kind, taskInputRule = "tail-rule", values = { 1 } },
        { op = "reset-blend-alpha" },
      })
    ))
  end
  local long = spawn("battle-background-blend-transition")
  local short = spawn("battle-palette-fade")
  player:stepSourceTick({ tick = 1 })
  player:cancel(long, "withdrawn")
  for _ = 1, 8 do
    player:stepSourceTick({ tick = 1 })
    if player:status(short) == "complete" then
      break
    end
  end
  Assert.equal(player:status(long), "cancelled", "the withdrawn occurrence stays cancelled")
  Assert.equal(player:status(short), "complete", "the survivor completes on its own")
  Assert.equal(#helpers.log.disposed, 2, "both tails dispose exactly once")
  Assert.equal(#helpers.log.cancelled, 1, "only the withdrawn tail cancels")
end

function T.variant_branch_reads_the_packet_animation_variant()
  local function run(variant)
    local helpers = collaborators()
    helpers.audio.done["fallthrough-cue"] = true
    helpers.audio.done["taken-cue"] = true
    local player = assert(BattleAnimationPlayer.new({
      scene = {},
      audio = helpers.audio,
      resources = helpers.resources,
      tasks = helpers.tasks,
      services = { onNativeFrame = function() end },
    }))
    local playback = { launchId = "variant-probe", packetId = 1, context = { animationVariant = variant } }
    local handle = assert(player:start(playback, programOf({
      { op = "branch-on-battle-field", values = { 3 }, branchTarget = 4 },
      { op = "play-sound", sound = "fallthrough-cue" },
      { op = "skip-words", target = 5 },
      { op = "play-sound", sound = "taken-cue" },
      { op = "reset-blend-alpha" },
    })))
    for _ = 1, 3 do
      player:stepSourceTick({ tick = 1 })
      if player:status(handle) == "complete" or player:status(handle) == "failed" then
        break
      end
    end
    Assert.equal(player:status(handle), "complete", "variant " .. tostring(variant) .. " completes: " .. tostring(player:failure(handle)))
    return helpers.log.played
  end
  Assert.deepEqual(run(3), { "taken-cue" }, "an equal animation variant takes the branch")
  Assert.deepEqual(run(4), { "fallthrough-cue" }, "an unequal animation variant falls through")
end

function T.confirm_input_wait_polls_the_tick_combo_fact()
  local helpers = collaborators()
  helpers.audio.done["after-combo"] = true
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(packet(), programOf({
    { op = "wait-for-confirm-input", values = { 1 } },
    { op = "play-sound", sound = "after-combo" },
  })))
  player:stepSourceTick({ tick = 1, confirmComboPressed = false })
  Assert.equal(player:status(handle), "waiting", "an unpressed combo parks the wait")
  Assert.equal(#helpers.log.played, 0, "the stream holds behind the combo wait")
  player:stepSourceTick({ tick = 1, confirmComboPressed = true })
  Assert.deepEqual(helpers.log.played, { "after-combo" }, "the polled combo releases the wait")

  local bare, bareHandle = startNew(programOf({
    { op = "wait-for-confirm-input", values = { 1 } },
    { op = "reset-blend-alpha" },
  }))
  local _ = bareHandle
  bare:stepSourceTick({ tick = 1 })
  Assert.equal(bare:status(bareHandle), "failed", "a tick without the combo fact fails closed")
end

function T.context_field_01_branch_falls_through_like_the_zeroed_retail_field()
  local player, handle = startNew(programOf({
    { op = "branch-on-interpreter-state", values = {} },
    { op = "reset-blend-alpha" },
  }))
  Assert.notNil(handle, "the opcode-33 producer shape admits")
  player:stepSourceTick({ tick = 1 })
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "complete", "the field-01 branch falls through and the stream completes")
end

function T.flag_branches_honor_the_lowered_alternate_target()
  local helpers = collaborators()
  helpers.audio.done["alternate-cue"] = true
  helpers.audio.done["branch-cue"] = true
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(playbackWithVariant(0), programOf({
    { op = "branch-on-battle-flag", values = { 1 }, branchTarget = 5, alternateTarget = 3 },
    { op = "play-sound", sound = "skipped-cue" },
    { op = "play-sound", sound = "alternate-cue" },
    { op = "skip-words", target = 6 },
    { op = "play-sound", sound = "branch-cue" },
    { op = "reset-blend-alpha" },
  })))
  for _ = 1, 3 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.deepEqual(helpers.log.played, { "alternate-cue" }, "the charge arm jumps to its lowered alternate target")
end

function T.callfunc_words_load_the_scratch_slots_before_spawn()
  local function branchAfter(first)
    return programOf({
      first,
      { op = "branch-on-parameter", values = { 0, 7 }, branchTarget = 4 },
      { op = "play-sound", sound = "missed-cue" },
      { op = "play-sound", sound = "loaded-cue" },
    })
  end
  local cases = {
    {
      name = "replace-parameters-and-call",
      first = {
        op = "replace-parameters-and-call",
        callback = "battle-background-blend-transition",
        values = { 7, 8 },
      },
    },
    {
      name = "invoke-battle-animation-callback",
      first = {
        op = "invoke-battle-animation-callback",
        callback = "pokemon-picture-scale-position-transition",
        taskKind = "pokemon-picture-scale-position-transition",
        taskContext = "pokemon-picture",
        parameters = {},
        args = { 7, 8 },
      },
    },
    {
      name = "create-configured-sprite",
      first = {
        op = "create-configured-sprite",
        taskKind = "sprite-offset-animate",
        taskContext = "battle-sprite",
        parameters = { offsetX = 0, offsetY = 0 },
        resourceKeys = {
          character = "probe/character",
          palette = "probe/palette",
          cell = "probe/cell",
          animation = "probe/animation",
        },
        args = { 7 },
      },
    },
  }
  for _, case in ipairs(cases) do
    local helpers = collaborators()
    helpers.audio.done["loaded-cue"] = true
    helpers.audio.done["missed-cue"] = true
    function helpers.tasks.create(kind, _args, _context, _services)
      helpers.log.created[#helpers.log.created + 1] = kind
      local task = { _state = "running" }
      function task.stepSourceTick(_tick)
        task._state = "complete"
      end
      function task.status()
        return task._state
      end
      function task.cancel(_reason)
        task._state = "cancelled"
      end
      function task.dispose() end
      return task
    end
    local player = assert(BattleAnimationPlayer.new({
      scene = {},
      audio = helpers.audio,
      resources = helpers.resources,
      tasks = helpers.tasks,
      services = { onNativeFrame = function() end },
    }))
    local handle = assert(player:start(packet(), branchAfter(case.first)))
    for _ = 1, 4 do
      player:stepSourceTick({ tick = 1 })
      if player:status(handle) == "complete" or player:status(handle) == "failed" then
        break
      end
    end
    Assert.equal(player:status(handle), "complete", case.name .. " completes: " .. tostring(player:failure(handle)))
    Assert.deepEqual(helpers.log.played, { "loaded-cue" }, case.name .. " loads slot zero before the later branch reads it")
  end
end

function T.stream_end_holds_for_live_particle_emitters()
  local player, handle = startNew(programOf({ { op = "reset-blend-alpha" } }))
  local occurrence = player._occurrences[#player._occurrences]
  occurrence.particles.systems[0] = { simulation = { emitters = { {} } } }
  player:stepSourceTick({ tick = 1 })
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "a live emitter holds the stream end")
  occurrence.particles.systems[0].simulation.emitters = {}
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "complete", "the drained emitters release the stream end")
end

function T.stream_end_escape_completes_like_the_native_cleanup()
  local helpers = collaborators()
  function helpers.audio.isFinished(_name)
    return false
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(packet(), programOf({
    { op = "play-sound", sound = "endless-cue" },
    { op = "reset-blend-alpha" },
  })))
  for _ = 1, 200 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" or player:status(handle) == "failed" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "the 90-tick stream-end escape completes natively")
  Assert.deepEqual(helpers.log.stopped, {}, "completion past the escape leaves the long voice ringing")
end

function T.shape_invalid_spawned_task_is_disposed_before_failure()
  local helpers = collaborators()
  local disposed = 0
  function helpers.tasks.create(_kind, _args, _context, _services)
    return {
      dispose = function()
        disposed = disposed + 1
      end,
    }
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(packet(), programOf({
    { op = "schedule-battle-task", taskKind = "battle-background-blend-transition", values = { 1 } },
    { op = "reset-blend-alpha" },
  })))
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "failed", "a shape-invalid task fails the occurrence")
  Assert.equal(disposed, 1, "the invalid task is disposed exactly once")
end

function T.one_frame_sound_task_counts_in_the_sound_group()
  local helpers = collaborators()
  helpers.audio.done["after-wait"] = true
  function helpers.tasks.create(kind, _args, _context, _services)
    helpers.log.created[#helpers.log.created + 1] = kind
    local task = { _state = "running" }
    function task.stepSourceTick(_tick)
      task._state = "complete"
    end
    function task.status()
      return task._state
    end
    function task.cancel(_reason)
      task._state = "cancelled"
    end
    function task.dispose() end
    return task
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(packet(), programOf({
    {
      op = "invoke-battle-animation-callback",
      callback = "battle-visual-one-frame-sound-task",
      taskKind = "battle-visual-one-frame-sound-task",
      taskContext = "pokemon-picture",
      parameters = {},
    },
    { op = "wait-for-sound", values = { 90 } },
    { op = "play-sound", sound = "after-wait" },
  })))
  player:stepSourceTick({ tick = 1 })
  Assert.equal(#helpers.log.played, 0, "the sound-task wait holds behind the one-frame sound task")
  player:stepSourceTick({ tick = 1 })
  Assert.equal(#helpers.log.played, 0, "the second one-frame tick still holds the sound wait")
  player:stepSourceTick({ tick = 1 })
  Assert.deepEqual(helpers.log.played, { "after-wait" }, "the drained sound task releases the wait")
end

function T.one_frame_uncounted_task_stays_out_of_the_general_group()
  local helpers = collaborators()
  helpers.audio.done["after-wait"] = true
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(packet(), programOf({
    {
      op = "invoke-battle-animation-callback",
      callback = "battle-visual-one-frame-uncounted-task",
      taskKind = "battle-visual-one-frame-uncounted-task",
      taskContext = "pokemon-picture",
      parameters = {},
    },
    {
      op = "wait-interpreter-counter",
      cursorRule = "pending-redispatch-current-opcode; zero-advances-past-current-opcode",
      branchTarget = 2,
    },
    { op = "play-sound", sound = "after-wait" },
  })))
  player:stepSourceTick({ tick = 1 })
  Assert.deepEqual(helpers.log.played, { "after-wait" }, "the uncounted task never holds the general counter wait")
end

function T.configured_sprite_tasks_hold_the_interpreter_counter_wait()
  local helpers = collaborators()
  local steps = 0
  function helpers.tasks.create(kind, _args, _context, _services)
    helpers.log.created[#helpers.log.created + 1] = kind
    local task = { _state = "running" }
    function task.stepSourceTick(_tick)
      steps = steps + 1
      if steps >= 5 then
        task._state = "complete"
      end
    end
    function task.status()
      return task._state
    end
    function task.cancel(_reason)
      task._state = "cancelled"
    end
    function task.dispose() end
    return task
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(packet(), programOf({
    {
      op = "create-configured-sprite",
      taskKind = "sprite-offset-animate",
      taskContext = "battle-sprite",
      parameters = { offsetX = 0, offsetY = 0 },
      resourceKeys = {
        character = "probe/character",
        palette = "probe/palette",
        cell = "probe/cell",
        animation = "probe/animation",
      },
      args = { 7 },
    },
    {
      op = "wait-interpreter-counter",
      cursorRule = "pending-redispatch-current-opcode; zero-advances-past-current-opcode",
      branchTarget = 2,
    },
    { op = "play-sound", sound = "after-wait" },
  })))
  for tick = 1, 6 do
    player:stepSourceTick({ tick = 1 })
    Assert.deepEqual(helpers.log.played, {}, "the counter wait stays parked through tick " .. tick)
  end
  player:stepSourceTick({ tick = 1 })
  Assert.deepEqual(
    helpers.log.played,
    { "after-wait" },
    "the marker plays on the tick after the five-step sprite task retires"
  )
  player:dispose()
end

function T.stream_end_ignores_the_open_particle_record_once_emitters_drain()
  local helpers = collaborators()
  function helpers.tasks.create(kind, _args, _context, _services)
    helpers.log.created[#helpers.log.created + 1] = kind
    local task = { _state = "running" }
    function task.stepSourceTick(_tick) end
    function task.status()
      return task._state
    end
    function task.cancel(_reason)
      task._state = "cancelled"
      helpers.log.cancelled[#helpers.log.cancelled + 1] = kind
    end
    function task.dispose()
      helpers.log.disposed[#helpers.log.disposed + 1] = kind
    end
    return task
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(packet(), programOf({
    {
      op = "create-parameterized-battler-effect",
      taskKind = "battler-effect-continuation",
      actionProfile = "particle-emitter-default",
      emitter = 0,
      systemIndex = 0,
    },
    { op = "reset-blend-alpha" },
  })))
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "waiting", "the stream end opens its verify phase")
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "complete", "no live emitter holds the stream end past its verify tick")
  Assert.deepEqual(helpers.log.disposed, { "battler-effect-continuation" }, "the open particle record disposes exactly once")
  Assert.deepEqual(helpers.log.cancelled, {}, "completion cancels nothing")
end

function T.sound_task_voices_hold_stream_end_until_they_finish()
  local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
  local helpers = collaborators()
  local playTicks = {}
  local tickNo = 0
  function helpers.audio.play(name)
    helpers.log.played[#helpers.log.played + 1] = name
    playTicks[#playTicks + 1] = tickNo
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = BattleEffectTasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    sidePacket(sideBattler("solo-player", 0), { sideBattler("solo-enemy", 1, 3, 3) }),
    programOf({
    {
      op = "submit-sound-action",
      sound = "repeat-cue",
      taskKind = "repeated-sound-playback",
      values = { 0, 2, 3 },
    },
    { op = "reset-blend-alpha" },
  })))
  for tick = 1, 9 do
    tickNo = tick
    player:stepSourceTick({ tick = 1 })
  end
  Assert.deepEqual(playTicks, { 2, 5, 8 }, "repeats land every interval-plus-one ticks after the spawn tick")
  Assert.equal(player:status(handle), "waiting", "the unfinished task voice holds the stream end")
  helpers.audio.done["repeat-cue"] = true
  player:stepSourceTick({ tick = 1 })
  Assert.equal(player:status(handle), "complete", "the finished voice releases the stream end")
  Assert.deepEqual(helpers.log.stopped, {}, "completion leaves the finished voice ringing")
end

function T.stop_sound_reaches_sound_task_voices()
  local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
  local helpers = collaborators()
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = BattleEffectTasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    sidePacket(sideBattler("solo-player", 0), { sideBattler("solo-enemy", 1, 3, 3) }),
    programOf({
    {
      op = "submit-sound-action",
      sound = "repeat-cue",
      taskKind = "repeated-sound-playback",
      values = { 0, 0, 1 },
    },
    { op = "interpreter-wait", values = { 5 } },
    { op = "stop-sound", sound = "repeat-cue" },
  })))
  for _ = 1, 30 do
    player:stepSourceTick({ tick = 1 })
    if #helpers.log.stopped > 0 then
      break
    end
  end
  Assert.deepEqual(helpers.log.played, { "repeat-cue" }, "the sound task played once")
  Assert.deepEqual(helpers.log.stopped, { "repeat-cue" }, "stopping the sequence silences the task-started voice once")
  player:dispose()
end

return { tests = T }
