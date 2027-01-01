-- Closed normalized battle-animation operation inventory for the
-- battle-private interpreter. Every entry of the native dispatch table
-- (asm/battle_anim_data.s sBattleAnimScriptCmdTable, 88 entries) has a
-- C03 normalization rule in romdump; this module gives each normalized
-- operation its execution disposition. It owns no state: the player
-- builds one capability facade per occurrence and this module drives the
-- program counter, scratch values, loop/call stacks, waits, voices,
-- leases, and task construction through that facade.
-- Native step loop: src/battle/battle_anim_system.c
-- BattleAnimSystem_ExecuteCommands runs immediate instructions in one
-- quantum until a delay parks it; waits re-dispatch their own operation
-- while pending (WaitForTasks, WaitForSoundTasks, WaitForParticles) and
-- End completes only after particles, both task counters, and voices
-- drain (with the 90-tick voice escape).

---@class BattleAnimationExec player capability facade behind one occurrence
---@field advance fun() move to the next instruction in stream order
---@field jump fun(target: unknown) move to a validated instruction index
---@field park fun(wait: table<string, unknown>): string yield the source quantum on a named wait
---@field wait fun(): table<string, unknown>? current parked wait, when present
---@field setWait fun(wait: table<string, unknown>) replace the parked wait
---@field clearWait fun() drop the parked wait after its condition releases
---@field fail fun(reason: string) tear down and fail the occurrence with provenance
---@field spawn fun(kind: unknown, group: string, args: table<string, unknown>): table<string, unknown>? construct and own one factory task
---@field lease fun(key: unknown): table<string, unknown>? stage one launch-owned resource lease
---@field recordCreatedSprite fun(slot: unknown, resourceKeys: unknown): boolean record one script-created sprite's resource keys by slot
---@field createdSpriteKeys fun(): table<integer, table<string, unknown>>? script-created sprite resource keys by slot, when carried
---@field play fun(key: unknown, extra: unknown?): string? start and own one voice
---@field playCry fun(values: table<integer, integer>): string? start and own one cry voice
---@field stopSound fun(sound: unknown) stop every owned unfinished voice behind one sound
---@field voiceFinished fun(key: string): boolean? true once the owned voice needs no further wait
---@field unfinishedVoice fun(): string? most recent unfinished owned sound voice, when present
---@field unfinishedCry fun(): string? most recent unfinished owned cry voice, when present
---@field cryFinished fun(): boolean? true once owned cry voices need no further wait
---@field count fun(group: string): integer owned unretired tasks behind one native counter
---@field unretiredKinds fun(): table<integer, { kind: unknown, group: string }> kinds and groups behind every unretired owned task
---@field backgroundSwitchState fun(): integer? latest background-switch state (1 switching, 2 loaded, 0 complete), nil when no switch spawned
---@field tickConfirmCombo boolean? host-polled L+R+X combo fact for the current source tick, absent when the host carries no button-combo seam
---@field getParam fun(slot: integer): integer read one scratch parameter
---@field setParam fun(slot: integer, value: integer) write one scratch parameter
---@field zeroParams fun() clear the ten-slot scratch context
---@field callDepth fun(): integer current subprogram nesting depth
---@field pushCall fun(target: integer) push one validated return destination
---@field popCall fun(): integer? pop one return destination, when present
---@field loopBegin fun(count: integer, start: integer): boolean claim one free loop slot
---@field loopAdvance fun(): string advance the innermost active loop
---@field loopStart fun(): integer rewind destination behind the innermost active loop
---@field writePlane fun(engine: string, plane: string, patch: table<string, unknown>): boolean persist one animation plane binding
---@field writeCompositor fun(engine: string, patch: table<string, unknown>): boolean persist one animation compositor record
---@field writePicture fun(activation: table<string, unknown>, patch: table<string, unknown>): boolean persist one picture write
---@field restorePicture fun(activation: table<string, unknown>): boolean restore one persisted picture snapshot
---@field writeBlend fun(eva: integer, evb: integer): boolean move the main-screen sprite-blend coefficients
---@field setSpriteDrawFlag fun(slot: integer, draw: boolean): boolean record one battler-sprite draw flag
---@field setSpriteDrawPriority fun(slot: integer, drawPriority: integer): boolean record one battler-sprite list draw priority
---@field startSpriteDraw fun(loopIndex: integer, slot: integer): boolean start one battler-sprite draw loop
---@field stopSpriteDraw fun(loopIndex: integer): boolean stop one battler-sprite draw loop
---@field pictureState fun(activation: table<string, unknown>): table<string, unknown>? read one activation's presentation state
---@field stopSpriteFollow fun(slot: integer): boolean record one stopped sprite-follow binding
---@field setSpriteManager fun(name: string, present: boolean): boolean record one sprite-manager lifetime transition
---@field activationFor fun(selector: integer): table<string, unknown>? resolve one battler identity
---@field contestMode fun(): integer retail-zeroed contest-mode indicator behind opcode-71 branches
---@field battleContext? fun(): table<string, unknown>? admitted occurrence battle context behind context-selected branches, when carried
---@field topology fun(): table<string, unknown>? event-time semantic slots behind pair selection, when carried
---@field eventIdentity fun(): table<string, unknown>? event identity behind pair diagnostics, when carried
---@field note fun(entry: table<string, unknown>) journal one visual intent under ownership

local MonCache = require("libs.assets.src.MonCache")

---@class BattleAnimationCommands
local BattleAnimationCommands = {}

-- Operations that yield the source quantum while pending. A static
-- control cycle is only a zero-time cycle when no operation on the cycle
-- can park: loop-slot rewinds are bounded by their admitted count, so
-- only conditional and call edges participate in cycle detection.
BattleAnimationCommands.WAIT_CLASS_OPS = {
  ["wait-interpreter-counter"] = true,
  ["interpreter-wait"] = true,
  ["wait-for-sound"] = true,
  ["wait-for-battler-effects"] = true,
  ["wait-for-cry"] = true,
  ["wait-for-confirm-input"] = true,
  ["wait-for-battle-phase"] = true,
}

---@param count integer instruction count under admission
---@param target unknown branch destination under validation
---@return boolean inside true for a validated instruction index
local function validTarget(count, target)
  return type(target) == "number" and target % 1 == 0 and target >= 1 and target <= count + 1
end

-- Validates one instruction beyond the shared program shape: every
-- control destination must land on an instruction boundary (or the
-- stream-end boundary), and every task-spawning operation must name the
-- task kind the factory constructs. Structural failures return false so
-- the player can refuse admission without raising.
---@param instruction table<string, unknown> normalized instruction under admission
---@param index integer one-based instruction position under validation
---@param count integer instruction count bounding control destinations
---@return boolean admitted
---@return string? reason structural rejection cause under diagnosis
function BattleAnimationCommands.admit(instruction, index, count)
  local _ = index
  if type(instruction) ~= "table" then
    return false, "instruction is not a record"
  end
  local op = instruction.op
  if type(op) ~= "string" then
    return false, "instruction carries no operation"
  end
  for _, field in ipairs({ "target", "branchTarget", "alternateTarget", "returnTarget", "resumeTarget" }) do
    local target = instruction[field]
    if target ~= nil and not validTarget(count, target) then
      return false, field .. " leaves the instruction stream"
    end
  end
  local cases = instruction.branchCases
  if cases ~= nil then
    if type(cases) ~= "table" then
      return false, "branch cases are not a record"
    end
    for caseIndex, case in ipairs(cases) do
      if type(case) ~= "table" or not validTarget(count, case.target) then
        return false, "branch case " .. caseIndex .. " leaves the instruction stream"
      end
    end
  end
  for _, rule in ipairs({ "taskInputRule", "taskStartRule" }) do
    local value = instruction[rule]
    if value ~= nil and (type(value) ~= "string" or value == "") then
      return false, rule .. " is not a passthrough rule string"
    end
  end
  if op == "branch-on-parameter" then
    local values = instruction.values
    if type(values) ~= "table" or #values ~= 2 then
      return false, "parameter branches carry their slot and expected value"
    end
    if type(values[1]) ~= "number" or values[1] % 1 ~= 0 or values[1] < 0 or values[1] > 9 then
      return false, "parameter branches address the ten-slot scratch context"
    end
  end
  if op == "reserve-loop-slot" then
    local values = instruction.values
    if type(values) ~= "table" or type(values[1]) ~= "number" or values[1] % 1 ~= 0 or values[1] < 0 then
      return false, "loop slots reserve an unsigned iteration count"
    end
  end
  local spawnersRequiringKind = {
    ["schedule-battle-task"] = true,
    ["start-visual-task"] = true,
    ["start-sprite-effect"] = true,
    ["submit-sound-action"] = true,
    ["submit-battle-action"] = true,
    ["start-battler-effect"] = true,
    ["create-parameterized-battler-effect"] = true,
    ["create-battler-effect"] = true,
    ["create-configured-sprite"] = true,
  }
  if spawnersRequiringKind[op] and (type(instruction.taskKind) ~= "string" or instruction.taskKind == "") then
    return false, op .. " names no task kind"
  end
  if op == "replace-parameters-and-call" then
    if type(instruction.callback) ~= "string" or instruction.callback == "" then
      return false, "parameter calls name their semantic callback"
    end
  end
  for _, soundOp in ipairs({ "play-sound", "stop-sound", "play-positioned-sound" }) do
    if op == soundOp and (type(instruction.sound) ~= "string" or instruction.sound == "") then
      return false, soundOp .. " names no sound"
    end
  end
  for _, resourceOp in ipairs({
    "load-battle-background",
    "load-managed-sprite-resources",
    "load-sprite-character",
    "load-sprite-palette",
    "load-sprite-cell",
    "load-sprite-animation",
    "create-managed-sprite",
  }) do
    if op == resourceOp and type(instruction.resourceKeys) ~= "table" then
      return false, resourceOp .. " stages no semantic resources"
    end
  end
  if op == "show-pokemon-picture" then
    local values = instruction.values
    if type(values) ~= "table" or #values ~= 2 then
      return false, "picture shows carry their battler selector and mode"
    end
    if values[2] == 1 and (type(instruction.taskKind) ~= "string" or instruction.taskKind == "") then
      return false, "animated picture shows name their picture task kind"
    end
  end
  for _, waitOp in ipairs({ "wait-for-cry", "wait-for-confirm-input", "wait-for-battle-phase" }) do
    if op == waitOp and (type(instruction.values) ~= "table" or #instruction.values < 1) then
      return false, waitOp .. " carries no wait operand"
    end
  end
  return true, nil
end

---@param instructions table<integer, table<string, unknown>> normalized stream under analysis
---@param index integer one-based instruction position
---@return integer[] static successor positions excluding bounded loop rewinds
local function successors(instructions, index)
  local instruction = instructions[index]
  local next = {}
  local count = #instructions
  local function link(target)
    if validTarget(count, target) and target <= count then
      next[#next + 1] = target
    end
  end
  local op = instruction.op
  if op == "source-assertion" then
    return next
  end
  -- End is terminal: it never falls through to the following arm.
  local isJump = op == "skip-words" or op == "reset-battle-presentation"
  if op ~= "call-subprogram" and not isJump then
    link(index + 1)
  end
  if isJump then
    link(instruction.target)
  else
    link(instruction.branchTarget)
    link(instruction.alternateTarget)
    link(instruction.returnTarget)
    link(instruction.resumeTarget)
  end
  if type(instruction.branchCases) == "table" then
    for _, case in ipairs(instruction.branchCases) do
      if type(case) == "table" then
        link(case.target)
      end
    end
  end
  return next
end

-- Detects a static zero-time control cycle: a control-flow cycle whose
-- operations can never park the source quantum. Conditional self-loops
-- and branch/call rings without a wait-class operation would spin inside
-- one native ExecuteCommands quantum forever, so they are malformed
-- data. Bounded loop-slot rewinds never participate: their admitted
-- count guarantees termination.
---@param instructions table<integer, table<string, unknown>> normalized stream under analysis
---@return table<string, unknown>? fault zero-time cycle provenance when malformed
function BattleAnimationCommands.checkCycles(instructions)
  local color = {}
  local stack = {}
  local function visit(node)
    color[node] = "open"
    stack[#stack + 1] = node
    for _, nextNode in ipairs(successors(instructions, node)) do
      if color[nextNode] == "open" then
        local cycle = {}
        local inside = false
        for _, frame in ipairs(stack) do
          if frame == nextNode then
            inside = true
          end
          if inside then
            cycle[#cycle + 1] = frame
          end
        end
        local parks = false
        for _, frame in ipairs(cycle) do
          if BattleAnimationCommands.WAIT_CLASS_OPS[instructions[frame].op] then
            parks = true
            break
          end
        end
        if not parks then
          return {
            index = nextNode,
            op = instructions[nextNode].op,
            reason = "zero-time control cycle without a source yield",
          }
        end
      elseif color[nextNode] == nil then
        local fault = visit(nextNode)
        if fault ~= nil then
          return fault
        end
      end
    end
    stack[#stack] = nil
    color[node] = "closed"
    return nil
  end
  for index = 1, #instructions do
    if color[index] == nil then
      local fault = visit(index)
      if fault ~= nil then
        return fault
      end
    end
  end
  return nil
end

local function executeTickWait(exec, instruction, index)
  local wait = exec.wait()
  if wait ~= nil and wait.kind == "tick" and wait.index == index then
    wait.remaining = wait.remaining - 1
    if wait.remaining <= 0 then
      exec.clearWait()
      exec.advance()
      return "continue"
    end
    return exec.park(wait)
  end
  local values = instruction.values --[[@as table<integer, integer>]]
  if values[1] <= 0 then
    exec.advance()
    return "continue"
  end
  -- A positive Wait(N) issued at T resumes its chain at T+N+2: the
  -- parking tick plus N decrements and one runner-only switch tick.
  return exec.park({ kind = "tick", index = index, remaining = values[1] + 2 })
end

local function executeStagingWait(exec, instruction, index)
  local _ = instruction
  local wait = exec.wait()
  if wait ~= nil and wait.kind == "staging" and wait.index == index then
    wait.remaining = wait.remaining - 1
    if wait.remaining <= 0 then
      exec.clearWait()
      exec.advance()
      return "continue"
    end
    return exec.park(wait)
  end
  -- Native LoadParticleSystem sets delay = 2 behind the WaitDelay
  -- runner (battle_anim_system.c): like Wait(2) the next instruction
  -- executes four source ticks after the staging tick.
  return exec.park({ kind = "staging", index = index, remaining = 4 })
end

-- Native WaitForSoundTasks (battle_anim_system.c): while the sound-task
-- counter is nonzero the script holds without consuming the SE escape
-- budget; otherwise an actually playing SE holds until it stops or the
-- 90-tick escape releases past the wait. The command creates no sound:
-- with no pending task and no unfinished voice it advances at once.
local function executeSoundWait(exec, instruction, index)
  local values = instruction.values --[[@as table<integer, integer>?]]
  local escape = 90
  if type(values) == "table" and type(values[1]) == "number" and values[1] > 0 then
    escape = values[1]
  end
  if exec.count("sound") ~= 0 then
    local wait = exec.wait()
    if wait == nil or wait.kind ~= "sound-tasks" or wait.index ~= index then
      local parked = { kind = "sound-tasks", index = index }
      exec.setWait(parked)
      return exec.park(parked)
    end
    return exec.park(wait)
  end
  local voice = exec.unfinishedVoice()
  if voice == nil then
    local wait = exec.wait()
    if wait ~= nil and (wait.kind == "sound-tasks" or wait.kind == "voice") and wait.index == index then
      exec.clearWait()
    end
    exec.advance()
    return "continue"
  end
  local wait = exec.wait()
  if wait == nil or wait.kind ~= "voice" or wait.voice ~= voice or wait.index ~= index then
    -- A newly started voice joins the same wait without resetting the
    -- native 90-tick escape budget behind the earlier voices.
    local parked = 0
    if wait ~= nil and wait.kind == "voice" and wait.index == index and type(wait.parked) == "number" then
      parked = wait.parked
    end
    local fresh = { kind = "voice", index = index, voice = voice, parked = parked }
    exec.setWait(fresh)
    return exec.park(fresh)
  end
  local finished = exec.voiceFinished(voice)
  if finished == nil then
    return "done"
  end
  if finished then
    -- One finished voice never releases the wait while an earlier
    -- started SE still plays: native WaitForSoundTasks holds until the
    -- global SE-playing condition clears, so the next unfinished voice
    -- parks on the same wait instead of advancing the script.
    local parked = wait.parked
    if type(parked) ~= "number" then
      parked = 0
    end
    local following = exec.unfinishedVoice()
    if following == nil then
      exec.clearWait()
      exec.advance()
      return "continue"
    end
    exec.setWait({ kind = "voice", index = index, voice = following, parked = parked })
    return exec.park(exec.wait())
  end
  wait.parked = wait.parked + 1
  if wait.parked > escape then
    exec.clearWait()
    exec.advance()
    return "continue"
  end
  return exec.park(wait)
end

---@type table<string, fun(exec: BattleAnimationExec, instruction: table<string, unknown>, index: integer): string>
local Handlers = {}

function Handlers.noop(exec, instruction, index)
  local _ = instruction
  local _ = index
  exec.advance()
  return "continue"
end

local function handleInterpreterWait(exec, instruction, index)
  return executeTickWait(exec, instruction, index)
end
Handlers["interpreter-wait"] = handleInterpreterWait

local function handleWaitInterpreterCounter(exec, instruction, index)
  local _ = instruction
  local _ = index
  if exec.count("general") == 0 then
    exec.advance()
    return "continue"
  end
  return exec.park({ kind = "counter", index = index })
end
Handlers["wait-interpreter-counter"] = handleWaitInterpreterCounter

local function handleWaitForSound(exec, instruction, index)
  return executeSoundWait(exec, instruction, index)
end
Handlers["wait-for-sound"] = handleWaitForSound

-- Native opcode 50 (WaitForParticles) polls the active SPL emitter
-- count across particle systems: unrelated background and sprite work
-- runs under its own ownership and never holds or releases this wait.
-- The long watchdog only fails a genuinely stuck emitter instead of
-- changing valid source timing.
local PARTICLE_ESCAPE_TICKS = 900

local function handleWaitForBattlerEffects(exec, instruction, index)
  local _ = instruction
  local function released(wait)
    if wait ~= nil and wait.kind == "effects" and wait.index == index then
      exec.clearWait()
    end
  end
  -- Native opcode 50 releases once no SPL emitter stays active across
  -- the occurrence's particle systems: task records never join this
  -- condition, so a retired bookkeeping task with a live emitter still
  -- holds the wait while a lingering non-emitter particle task past
  -- emitter drain does not. Raw visual tasks never join this condition.
  if exec.activeParticleEmitters() == 0 then
    released(exec.wait())
    exec.advance()
    return "continue"
  end
  local wait = exec.wait()
  if wait == nil or wait.kind ~= "effects" or wait.index ~= index then
    local parked = { kind = "effects", index = index, parked = 0 }
    exec.setWait(parked)
    return exec.park(parked)
  end
  wait.parked = wait.parked + 1
  if wait.parked > PARTICLE_ESCAPE_TICKS then
    exec.fail("battler-effects wait never drained its particle emitters: " .. exec.describeParticleEmitters())
    return "done"
  end
  return exec.park(wait)
end
Handlers["wait-for-battler-effects"] = handleWaitForBattlerEffects

local function handleWaitForCry(exec, instruction, index)
  if exec.unfinishedCry() == nil then
    exec.jump(instruction.alternateTarget)
    return "continue"
  end
  local finished = exec.cryFinished()
  if finished == nil then
    return "done"
  end
  if finished then
    exec.jump(instruction.alternateTarget)
    return "continue"
  end
  exec.jump(instruction.branchTarget)
  return exec.park({ kind = "cry", index = index })
end
Handlers["wait-for-cry"] = handleWaitForCry

local function handleWaitForConfirmInput(exec, instruction, index)
  local _ = instruction
  -- Native WaitForButtonCombo (battle_anim_system.c) polls L and R
  -- held with X newly pressed once per source tick and advances on
  -- the match. The host polls that fact onto the tick quantum; a
  -- tick without the fact fails closed instead of guessing.
  if exec.tickConfirmCombo == nil then
    exec.fail("confirm-input waits need a host-polled button-combo fact the tick does not carry")
    return "done"
  end
  if exec.tickConfirmCombo == true then
    local wait = exec.wait()
    if wait ~= nil and wait.kind == "confirm-input" and wait.index == index then
      exec.clearWait()
    end
    exec.advance()
    return "continue"
  end
  return exec.park({ kind = "confirm-input", index = index })
end
Handlers["wait-for-confirm-input"] = handleWaitForConfirmInput

local function handleWaitForBattlePhase(exec, instruction, index)
  local values = instruction.values --[[@as table<integer, integer>?]]
  local requested = type(values) == "table" and values[1] or 0
  local function released(wait)
    if wait ~= nil and wait.kind == "background" and wait.index == index then
      exec.clearWait()
    end
  end
  -- Native op19 polls bgSwitchState == 2 (loaded) while op20 polls == 0
  -- (complete, battle_anim_system.c): only the occurrence's own
  -- background-switch task joins either condition, so the wave,
  -- shake, and sliding-background tasks never hold the wait. With no
  -- switch task spawned yet, both phases already passed. The switch
  -- owns its own timing, so the wait parks without a completion
  -- horizon instead of failing valid work.
  local switchState = exec.backgroundSwitchState()
  local pending = false
  if switchState ~= nil then
    if requested == 2 then
      pending = switchState ~= 2
    else
      pending = switchState ~= 0
    end
  end
  if not pending then
    released(exec.wait())
    exec.advance()
    return "continue"
  end
  local wait = exec.wait()
  if wait == nil or wait.kind ~= "background" or wait.index ~= index then
    local parked = { kind = "background", index = index }
    exec.setWait(parked)
    return exec.park(parked)
  end
  return exec.park(wait)
end
Handlers["wait-for-battle-phase"] = handleWaitForBattlePhase

local function handleSetParameter(exec, instruction, index)
  local _ = index
  local values = instruction.values --[[@as table<integer, integer>]]
  if values[1] >= 0 and values[1] < 10 then
    exec.setParam(values[1], values[2])
  end
  exec.advance()
  return "continue"
end
Handlers["set-parameter"] = handleSetParameter

local function handleClearParameters(exec, instruction, index)
  local _ = instruction
  local _ = index
  exec.zeroParams()
  exec.advance()
  return "continue"
end
Handlers["clear-parameters"] = handleClearParameters

local function handleBranchOnParameter(exec, instruction, index)
  local _ = index
  local values = instruction.values --[[@as table<integer, integer>]]
  if exec.getParam(values[1]) == values[2] then
    exec.jump(instruction.branchTarget)
  else
    exec.advance()
  end
  return "continue"
end
Handlers["branch-on-parameter"] = handleBranchOnParameter

-- Forward dispatch for the attacker-active branch below: the
-- battle-flag dispatcher is registered before the topology reader it
-- needs, so the local is declared before either definition.
local branchOnAttackerActive

local function failContextField(exec, name)
  exec.fail(name .. " reads a battle context field the playback packet does not carry")
  return "done"
end

local function handleBranchOnInterpreterState(exec, instruction, index)
  local _ = index
  -- Opcode 71 compares the contest-mode indicator against one
  -- (ov07_0221D214 at pret/pokeheartgold asm/overlay_07.s): the indicator
  -- reads the retail-zeroed construction value with no contest host to set
  -- it, so the ==1 arm stays dead and the occurrence takes the
  -- compiler-lowered alternate (fall-through battle) arm. Any other operand
  -- still fails closed with provenance instead of guessing a taken arm.
  local values = instruction.values --[[@as table<integer, integer>?]]
  if type(values) == "table" and #values == 0 then
    -- Opcode 33 (JumpIfContextField01): the producer lowers only the
    -- fall-through arm because the native field is never written by
    -- InitMoveAnimData (stack residue in retail), so the taken arm
    -- has no compiled destination. Fall through like the zeroed
    -- retail paths the shipped scripts were authored against.
    exec.advance()
    return "continue"
  end
  if type(values) ~= "table" or values[1] ~= 1 then
    return failContextField(exec, "interpreter-state branches")
  end
  if exec.contestMode() == 1 then
    exec.jump(instruction.branchTarget)
  else
    exec.jump(instruction.alternateTarget)
  end
  return "continue"
end
Handlers["branch-on-interpreter-state"] = handleBranchOnInterpreterState

local function handleBranchOnBattleField(exec, instruction, index)
  local _ = index
  -- Opcode 14 (JumpIfVariantEqual, battle_anim_system.c) compares the
  -- script word against context->moveAnimVariant, which the launch
  -- packet carries as animationVariant.
  local values = instruction.values --[[@as table<integer, integer>?]]
  local context = type(exec.battleContext) == "function" and exec.battleContext() or nil
  local variant = type(context) == "table" and context.animationVariant or nil
  if type(values) ~= "table" or type(values[1]) ~= "number" or type(variant) ~= "number" then
    return failContextField(exec, "battle-field branches")
  end
  if variant == values[1] then
    exec.jump(instruction.branchTarget)
  else
    exec.advance()
  end
  return "continue"
end
Handlers["branch-on-battle-field"] = handleBranchOnBattleField

-- Two-arm dispatch behind native opcode 13
-- (BattleAnimScriptCmd_JumpByVariantBit0 in
-- src/battle/battle_anim_system.c): the handler tests bit 0 of the
-- frozen animation variant the launch packet carries as
-- animationVariant and reads the first script word (the
-- compiler-lowered alternateTarget) when the bit is clear, the
-- second word (the branchTarget) when the bit is set. Opcode 87
-- (JumpIfAttackerActive) dispatches separately on the frozen
-- attacker-active flag below. Any other operand, or a missing or
-- non-numeric variant, fails closed with provenance instead of
-- guessing a presentation path.
local function handleBranchOnBattleFlag(exec, instruction, index)
  local _ = index
  local values = instruction.values --[[@as table<integer, integer>?]]
  if type(values) == "table" and #values == 1 and values[1] == 2 then
    return branchOnAttackerActive(exec, instruction)
  end
  if type(values) == "table" and #values == 1 and values[1] == 1 then
    local context = type(exec.battleContext) == "function" and exec.battleContext() or nil
    local variant = type(context) == "table" and context.animationVariant or nil
    if type(variant) ~= "number" then
      return failContextField(exec, "battle-flag branches")
    end
    if math.floor(variant) % 2 == 1 then
      exec.jump(instruction.branchTarget)
    elseif instruction.alternateTarget ~= nil then
      exec.jump(instruction.alternateTarget)
    else
      exec.advance()
    end
    return "continue"
  end
  return failContextField(exec, "battle-flag branches")
end
Handlers["branch-on-battle-flag"] = handleBranchOnBattleFlag

local function handleBranchOnSideMask(exec, instruction, index)
  local _ = instruction
  local _ = index
  return failContextField(exec, "side-mask branches")
end
Handlers["branch-on-side-mask"] = handleBranchOnSideMask

-- Weather selection behind the six-arm conditional: an explicit
-- no-field-conditions flag selects clear, the effective weather selects
-- its own arm, and any other condition selects the final arm.
local function handleBranchOnWeatherCondition(exec, instruction, index)
  local _ = index
  local context = nil
  if type(exec.battleContext) == "function" then
    local ok, resolved = pcall(exec.battleContext)
    if ok and type(resolved) == "table" then
      context = resolved --[[@as table<string, unknown>]]
    end
  end
  if type(context) ~= "table" then
    return failContextField(exec, "weather selection branches")
  end
  local selected = "other"
  if context.noFieldConditions == true then
    selected = "clear"
  elseif type(context.effectiveWeather) == "string" and context.effectiveWeather ~= "none" then
    -- Only the five masked weathers own an arm; any other effective
    -- weather (fog rides the field condition without matching a
    -- mask) walks to the final other arm, as the source loop does.
    local named = context.effectiveWeather --[[@as string]]
    if named == "rain" or named == "sand" or named == "sun" or named == "hail" then
      selected = named
    end
  end
  local cases = instruction.branchCases --[[@as table<integer, table<string, unknown>>?]]
  if type(cases) ~= "table" then
    exec.fail("weather selection branches carry no named selections")
    return "done"
  end
  for _, case in ipairs(cases) do
    if type(case) == "table" and case.condition == selected then
      exec.jump(case.target)
      return "continue"
    end
  end
  return failContextField(exec, "weather selection branches")
end
Handlers["branch-on-weather-condition"] = handleBranchOnWeatherCondition

-- Native side classes behind ov07_0223192C: an even native battler
-- position (the player side) reads class 3, an odd position (the foe
-- side) reads class 4. The locked event topology already carries the
-- native sideType 0..5 per battler, so the class follows sideType
-- parity; the semantic slot name covers records that carry no type.
local PLAYER_SIDE_SLOTS = {
  ["solo-player"] = true,
  ["player-side-slot-1"] = true,
  ["player-side-slot-2"] = true,
}
local ENEMY_SIDE_SLOTS = {
  ["solo-enemy"] = true,
  ["enemy-side-slot-1"] = true,
  ["enemy-side-slot-2"] = true,
}

---@param record table<string, unknown>? topology battler entry under classification
---@return string? side native side class: "player" (class 3) or "enemy" (class 4)
local function sideClassOf(record)
  if type(record) ~= "table" then
    return nil
  end
  local sideType = record.sideType
  if sideType ~= nil then
    if type(sideType) == "number" and sideType % 1 == 0 and sideType >= 0 and sideType <= 5 then
      if sideType % 2 == 0 then
        return "player"
      end
      return "enemy"
    end
    return nil
  end
  if PLAYER_SIDE_SLOTS[record.slot] then
    return "player"
  end
  if ENEMY_SIDE_SLOTS[record.slot] then
    return "enemy"
  end
  return nil
end

---@param exec BattleAnimationExec player capability facade behind one occurrence
---@return table<string, unknown>? topology event-time semantic slots behind side branches, when carried
local function lockedTopology(exec)
  if type(exec.topology) ~= "function" then
    return nil
  end
  local ok, resolved = pcall(exec.topology)
  if ok and type(resolved) == "table" then
    return resolved --[[@as table<string, unknown>]]
  end
  return nil
end

-- Opcode 87 jumps while the occurrence attacker is the mon walking
-- behind the player (BattleAnimScriptCmd_JumpIfAttackerActive reads
-- context->attackerActive, set at admission from the follow slot
-- against the attacker's party slot). The launch packet carries
-- that frozen boolean; a missing or non-boolean flag fails closed
-- instead of guessing a taken arm.
---@param exec BattleAnimationExec occurrence facade behind the branch
---@param instruction table<string, unknown> branch instruction under evaluation
---@return string "continue" behind the taken edge
local function handleBranchOnAttackerActive(exec, instruction)
  local context = type(exec.battleContext) == "function" and exec.battleContext() or nil
  local active = nil
  if type(context) == "table" then
    active = (context --[[@as table<string, unknown>]]).attackerActive
  end
  if type(active) ~= "boolean" then
    return failContextField(exec, "attacker-active branches")
  end
  if active then
    exec.jump(instruction.branchTarget)
  elseif instruction.alternateTarget ~= nil then
    exec.jump(instruction.alternateTarget)
  else
    exec.advance()
  end
  return "continue"
end
branchOnAttackerActive = handleBranchOnAttackerActive

local function handleBranchOnSidePredicate(exec, instruction, index)
  local _ = index
  local values = instruction.values --[[@as table<integer, integer>?]]
  if type(values) ~= "table" or type(values[1]) ~= "number" then
    exec.fail("side-predicate branches carry no side selector")
    return "done"
  end
  -- ov07_0221D174 tests the attacker side on selector zero and the
  -- target side on any other selector, then takes its special branch
  -- target only on the enemy side class.
  local topology = lockedTopology(exec)
  local side = nil ---@type string?
  if type(topology) == "table" then
    local role = values[1] == 0 and topology.attacker or topology.defender
    side = sideClassOf(role --[[@as table<string, unknown>?]])
  end
  if side == nil then
    exec.fail("side-predicate branches read a battle side the playback packet does not carry")
    return "done"
  end
  if side == "enemy" then
    exec.jump(instruction.branchTarget)
  else
    exec.jump(instruction.alternateTarget)
  end
  return "continue"
end
Handlers["branch-on-side-predicate"] = handleBranchOnSidePredicate

local function handleBranchOnSideEquality(exec, instruction, index)
  local _ = index
  -- ov07_0221D270 compares the attacker side class against the target
  -- side class: equal sides take the count-derived branch target,
  -- mixed sides fall through to the alternate target.
  local topology = lockedTopology(exec)
  local attackerSide = sideClassOf(type(topology) == "table" and topology.attacker or nil)
  local targetSide = sideClassOf(type(topology) == "table" and topology.defender or nil)
  if attackerSide == nil or targetSide == nil then
    exec.fail("side-equality branches read a battle side the playback packet does not carry")
    return "done"
  end
  if attackerSide == targetSide then
    exec.jump(instruction.branchTarget)
  else
    exec.jump(instruction.alternateTarget)
  end
  return "continue"
end
Handlers["branch-on-side-equality"] = handleBranchOnSideEquality

local function handleBranchOnPictureState(exec, instruction, index)
  local _ = instruction
  local _ = index
  return failContextField(exec, "picture-state branches")
end
Handlers["branch-on-picture-state"] = handleBranchOnPictureState

local function handleCallSubprogram(exec, instruction, index)
  local _ = index
  if exec.callDepth() >= 3 then
    exec.fail("subprogram calls exceed the three native return slots")
    return "done"
  end
  exec.pushCall(instruction.returnTarget)
  exec.jump(instruction.branchTarget)
  return "continue"
end
Handlers["call-subprogram"] = handleCallSubprogram

local function handleReturnSubprogram(exec, instruction, index)
  local _ = instruction
  local _ = index
  local target = exec.popCall()
  if target ~= nil then
    exec.jump(target)
  else
    exec.advance()
  end
  return "continue"
end
Handlers["return-subprogram"] = handleReturnSubprogram

local function handleReserveLoopSlot(exec, instruction, index)
  local _ = index
  local values = instruction.values --[[@as table<integer, integer>]]
  if not exec.loopBegin(values[1], instruction.branchTarget) then
    exec.fail("loop slots are saturated")
    return "done"
  end
  exec.jump(instruction.branchTarget)
  return "continue"
end
Handlers["reserve-loop-slot"] = handleReserveLoopSlot

local function handleAdvanceLoopSlot(exec, instruction, index)
  local _ = index
  local _ = instruction
  local outcome = exec.loopAdvance()
  if outcome == "rewound" then
    exec.jump(exec.loopStart())
  else
    exec.advance()
  end
  return "continue"
end
Handlers["advance-loop-slot"] = handleAdvanceLoopSlot

local function handleSkipWords(exec, instruction, index)
  local _ = index
  exec.jump(instruction.target)
  return "continue"
end
Handlers["skip-words"] = handleSkipWords

local function handleSourceAssertion(exec, instruction, index)
  -- A dispatched native source assertion terminates the occurrence past
  -- the stream end instead of failing it. Retail Invalid55 never advances
  -- past itself, yet the retail programs that contain one play and their
  -- battles complete, so failing the occurrence would stop battles retail
  -- finishes: the occurrence drains through the normal stream-end boundary
  -- and completes without inventing playback for words past the trip. The
  -- trip is journaled with instruction provenance instead of passing
  -- silently; a malformed assertion without a stream-end target still
  -- fails closed.
  if type(instruction.target) ~= "number" then
    exec.fail("the native source assertion tripped")
    return "done"
  end
  exec.note({ op = "source-assertion", index = index })
  exec.jump(instruction.target)
  return "continue"
end
Handlers["source-assertion"] = handleSourceAssertion

local function handleResetBattlePresentation(exec, _, index)
  -- End is terminal at its program counter: no following arm ever runs.
  -- The first poll parks one source invocation; later polls drain
  -- particle, visual, sound and voice work before completing.
  exec.note({ op = "reset-battle-presentation", index = index })
  exec.finishStream()
  return "continue"
end
Handlers["reset-battle-presentation"] = handleResetBattlePresentation

local function noteVisual(exec, instruction, index)
  exec.note({ op = instruction.op, index = index })
  exec.advance()
  return "continue"
end

local function handlePlaySound(exec, instruction, index)
  if exec.play(instruction.sound) == nil then
    return "done"
  end
  exec.note({ op = "play-sound", index = index, sound = instruction.sound })
  exec.advance()
  return "continue"
end
Handlers["play-sound"] = handlePlaySound

local function handleStopSound(exec, instruction, index)
  exec.stopSound(instruction.sound)
  exec.note({ op = "stop-sound", index = index, sound = instruction.sound })
  exec.advance()
  return "continue"
end
Handlers["stop-sound"] = handleStopSound

-- Native BattleAnimSystem_ConvertPan: the script pan mirrors by the
-- attacker and defender sides, then again in contests.
local function sourcePan(exec, pan)
  local topology = lockedTopology(exec)
  local attacker = sideClassOf(type(topology) == "table" and topology.attacker or nil)
  local defender = sideClassOf(type(topology) == "table" and topology.defender or nil)
  if attacker == nil or defender == nil then
    exec.fail("positioned voices require attacker and defender sides")
    return nil
  end
  if
    (attacker == "enemy" and defender == "player")
    or (attacker == "player" and defender == "player" and pan > 0)
    or (attacker == "enemy" and defender == "enemy" and pan < 0)
  then
    pan = -pan
  end
  if exec.contestMode() == 1 then
    pan = -pan
  end
  return pan
end

local function handlePlayPositionedSound(exec, instruction, index)
  local values = instruction.values --[[@as table<integer, integer>]]
  local pan = sourcePan(exec, values[1])
  if pan == nil then
    return "done"
  end
  if exec.play(instruction.sound, pan) == nil then
    return "done"
  end
  exec.note({ op = "play-positioned-sound", index = index, sound = instruction.sound })
  exec.advance()
  return "continue"
end
Handlers["play-positioned-sound"] = handlePlayPositionedSound

-- Native SetSEPan: every SE player takes the converted pan.
local function handleSetEffectPan(exec, instruction, index)
  local values = instruction.values --[[@as table<integer, integer>]]
  local pan = sourcePan(exec, values[1])
  if pan == nil or not exec.setEffectPan(pan) then
    return "done"
  end
  exec.note({ op = "set-effect-pan", index = index })
  exec.advance()
  return "continue"
end
Handlers["set-effect-pan"] = handleSetEffectPan

local function handlePlayCry(exec, instruction, index)
  local values = instruction.values --[[@as table<integer, integer>]]
  local pan = sourcePan(exec, values[2])
  if pan == nil or exec.playCry({ values[1], pan, values[3] }) == nil then
    return "done"
  end
  exec.note({ op = "play-cry", index = index })
  exec.advance()
  return "continue"
end
Handlers["play-cry"] = handlePlayCry

local function spawnRaw(exec, instruction, index, group)
  local args = {
    values = instruction.values,
    parameters = instruction.parameters,
    taskInputRule = instruction.taskInputRule,
    taskStartRule = instruction.taskStartRule,
    updateKind = instruction.updateKind,
    mode = instruction.mode,
    resourceKeys = instruction.resourceKeys,
    runtimeSelection = instruction.runtimeSelection,
    backgroundResourceSets = instruction.backgroundResourceSets,
  }
  local createdSprites = type(exec.createdSpriteKeys) == "function" and exec.createdSpriteKeys() or nil
  if type(createdSprites) == "table" and next(createdSprites) ~= nil then
    args.createdSpriteKeys = createdSprites
  end
  if instruction.taskKind == "battle-background-resource-load" then
    args.screenFlipArg = exec.getParam(7)
  end
  if
    instruction.taskKind == "battle-background-resource-load"
    or instruction.taskKind == "battle-presentation-resource-cleanup"
  then
    -- The native switch snapshots all ten script arguments at spawn
    -- (NewSwitchWork): fade color, blend mode, scroll registers,
    -- and both flip selectors read from the copy, never live scratch.
    local snapshot = {}
    for slot = 0, 9 do
      snapshot[slot + 1] = exec.getParam(slot) or 0
    end
    args.switchParams = snapshot
    args.switchFunc = instruction.switchFunc
    args.switchFadeWait = instruction.switchFadeWait
    args.restoreFadeWait = instruction.restoreFadeWait
    args.paletteCycle = instruction.paletteCycle
  end
  local record = exec.spawn(instruction.taskKind, group, args)
  if record == nil then
    return "done"
  end
  exec.note({ op = instruction.op, index = index, task = instruction.taskKind })
  exec.advance()
  return "continue"
end

local function handleScheduleBattleTask(exec, instruction, index)
  return spawnRaw(exec, instruction, index, "raw")
end
Handlers["schedule-battle-task"] = handleScheduleBattleTask

-- Resource staging helpers behind the visual task opcode stay outside
-- the visual counter: their completion is observed through the
-- background loaded/switch state, never the interpreter counter. Every
-- other visual transition counts like native visual work.
local UNCOUNTED_VISUAL_TASK_KINDS = {
  ["battle-background-resource-load"] = true,
  ["battle-presentation-resource-cleanup"] = true,
  ["battle-visual-one-frame-uncounted-task"] = true,
}

local function handleStartVisualTask(exec, instruction, index)
  if instruction.taskKind == "battle-visual-one-frame-sound-task" then
    return spawnRaw(exec, instruction, index, "sound")
  end
  if UNCOUNTED_VISUAL_TASK_KINDS[instruction.taskKind] == true then
    return spawnRaw(exec, instruction, index, "raw")
  end
  return spawnRaw(exec, instruction, index, "general")
end
Handlers["start-visual-task"] = handleStartVisualTask

-- StartBattlerSpriteDraw roles (resolveSpriteEffectMode's semantic
-- names) and the battler types their draw-priority switch reads
-- (include/constants/battle.h). Odd types are enemy-side rows.
local SPRITE_DRAW_ROLES = {
  ["first-battler-class-priority-gate"] = 0,
  ["second-battler-class-priority-forward"] = 1,
  ["first-battler-class-priority-alternate"] = 2,
  ["second-battler-class-priority-reverse"] = 3,
}
local PLAYER_SIDE_SLOT_1 = 2
local ENEMY_SIDE_SLOT_1 = 3
local PLAYER_SIDE_SLOT_2 = 4
local ENEMY_SIDE_SLOT_2 = 5
-- Native ManagedSprite_SetDrawPriority values the opcode writes: 1 is
-- in front of 255 in the battler sprite list.
local SPRITE_DRAW_FRONT_PRIORITY = 1
local SPRITE_DRAW_BACK_PRIORITY = 255

---@param battler table<string, unknown>? event-time battler binding
---@return number? source battler type, nil when unaddressed
local function battlerTypeOf(battler)
  if type(battler) ~= "table" or type(battler.sideType) ~= "number" then
    return nil
  end
  return battler.sideType
end

---@param topology table<string, unknown> event-time topology
---@return boolean doubles true while the source battle keeps the doubles rows
local function isDoubleBattle(topology)
  local battlers = topology.sourceBattlers
  if type(battlers) == "table" then
    for _, candidate in ipairs(battlers) do
      if type(candidate) == "table" and type(candidate.sideType) == "number" and candidate.sideType >= 2 then
        return true
      end
    end
  end
  for _, battler in ipairs({ topology.attacker, topology.defender }) do
    local sideType = battlerTypeOf(battler)
    if sideType ~= nil and sideType >= 2 then
      return true
    end
  end
  return false
end

---@param topology table<string, unknown> event-time topology
---@param role integer source battler role 0..3
---@return table<string, unknown>? role battler, nil when the role is unaddressed
local function roleBattler(topology, role)
  if role == 0 then
    return type(topology.attacker) == "table" and topology.attacker or nil
  end
  if role == 1 then
    return type(topology.defender) == "table" and topology.defender or nil
  end
  local partner = role == 2 and topology.attackerPartner or role == 3 and topology.defenderPartner or nil
  return type(partner) == "table" and partner or nil
end

-- Resolves the native per-role draw priority and the role-0/2 hide
-- branch. Roles 1 and 3 keep their flag and only rewrite priority; a
-- battler type outside the source switch writes no priority at all.
---@param role integer source battler role 0..3
---@param attackerType number? attacker battler type
---@param defenderType number? defender battler type
---@return integer? priority, boolean hide
local function spriteDrawPriority(role, attackerType, defenderType)
  if role == 0 or role == 2 then
    local front = role == 0 and (attackerType == ENEMY_SIDE_SLOT_1 or attackerType == PLAYER_SIDE_SLOT_2)
      or role == 2 and (attackerType == ENEMY_SIDE_SLOT_2 or attackerType == PLAYER_SIDE_SLOT_1)
    if front then
      return SPRITE_DRAW_FRONT_PRIORITY, false
    end
    return SPRITE_DRAW_BACK_PRIORITY, true
  end
  if role == 1 then
    if defenderType == PLAYER_SIDE_SLOT_1 then
      return SPRITE_DRAW_BACK_PRIORITY, false
    elseif defenderType == ENEMY_SIDE_SLOT_1 or defenderType == PLAYER_SIDE_SLOT_2 then
      return SPRITE_DRAW_FRONT_PRIORITY, false
    elseif defenderType == ENEMY_SIDE_SLOT_2 then
      return SPRITE_DRAW_BACK_PRIORITY, false
    end
    return nil, false
  end
  if role == 3 then
    if defenderType == PLAYER_SIDE_SLOT_1 or defenderType == ENEMY_SIDE_SLOT_2 then
      return SPRITE_DRAW_FRONT_PRIORITY, false
    elseif defenderType == ENEMY_SIDE_SLOT_1 or defenderType == PLAYER_SIDE_SLOT_2 then
      return SPRITE_DRAW_BACK_PRIORITY, false
    end
    return nil, false
  end
  return nil, false
end

---@param exec BattleAnimationExec occurrence facade behind the sprite write
---@param battler table<string, unknown>? role battler behind the vanish gate
---@return boolean vanished true while the role picture is hidden
local function rolePictureVanished(exec, battler)
  if type(battler) ~= "table" or type(battler.combatant) ~= "number" then
    return false
  end
  local state = exec.pictureState({ combatant = battler.combatant, activation = battler.activation })
  return type(state) == "table" and state.vanished == true
end

local function handleStartSpriteEffect(exec, instruction, index)
  -- Native StartBattlerSpriteDraw clears the copy's draw flag
  -- unconditionally. Only the doubles branch re-shows it (unless the
  -- role's picture is vanished), writes the per-role draw priority, and
  -- creates the draw task that finally paints the shared sprite
  -- manager; in singles the copy therefore stays hidden.
  local role = SPRITE_DRAW_ROLES[instruction.mode]
  if role == nil then
    exec.fail("sprite draw effect has no source role for mode " .. tostring(instruction.mode))
    return "done"
  end
  local values = instruction.values --[[@as table<integer, integer>]]
  local loopIndex, slot = values[1], values[2]
  if
    type(loopIndex) ~= "number"
    or loopIndex % 1 ~= 0
    or loopIndex < 0
    or type(slot) ~= "number"
    or slot % 1 ~= 0
    or slot < 0
  then
    exec.fail("sprite draw effects carry a draw slot and a sprite slot")
    return "done"
  end
  if not exec.setSpriteDrawFlag(slot, false) then
    return "done"
  end
  local topology = exec.topology()
  if type(topology) ~= "table" then
    exec.fail("sprite draw effects read the event-time battler topology")
    return "done"
  end
  if isDoubleBattle(topology) then
    local vanished = rolePictureVanished(exec, roleBattler(topology, role))
    local priority, hide = spriteDrawPriority(role, battlerTypeOf(topology.attacker), battlerTypeOf(topology.defender))
    local draw = not vanished and not hide
    if not exec.setSpriteDrawFlag(slot, draw) then
      return "done"
    end
    if priority ~= nil and not exec.setSpriteDrawPriority(slot, priority) then
      return "done"
    end
    if not exec.startSpriteDraw(loopIndex, slot) then
      return "done"
    end
  end
  exec.note({ op = "start-sprite-effect", index = index, mode = instruction.mode, slot = slot })
  exec.advance()
  return "continue"
end
Handlers["start-sprite-effect"] = handleStartSpriteEffect

-- Native BattleAnimSystem_GetPanStep: the step magnitude toward the end pan.
local function panStepToward(startPan, endPan, step)
  if startPan < endPan then
    return math.abs(step)
  elseif startPan > endPan then
    return -math.abs(step)
  end
  return 0
end

-- Converts one sound action's source operands the way its native
-- command does before the task starts (PanSweepSE, PanSweepSERaw,
-- PanSweepSEConverted, RepeatSE, and DelayedSE in battle_anim_system.c).
local function soundActionPan(exec, instruction)
  local values = instruction.values --[[@as table<integer, integer>]]
  local kind = instruction.taskKind
  if kind == "positioned-sound-motion" then
    local startPan, endPan, step = values[1], values[2], values[3]
    local conversion = instruction.panConversion
    if conversion == "converted-step" or conversion == "converted" then
      local convertedStartPan = sourcePan(exec, startPan)
      local convertedEndPan = sourcePan(exec, endPan)
      if convertedStartPan == nil or convertedEndPan == nil then
        return nil
      end
      startPan = convertedStartPan --[[@as integer]]
      endPan = convertedEndPan --[[@as integer]]
      if conversion == "converted-step" then
        step = panStepToward(startPan, endPan, step) --[[@as integer]]
      else
        local convertedStep = sourcePan(exec, step)
        if convertedStep == nil then
          return nil
        end
        step = convertedStep --[[@as integer]]
      end
    elseif conversion ~= "raw" then
      exec.fail("pan sweeps name their native pan conversion")
      return nil
    end
    if step == nil then
      return nil
    end
    return { startPan = startPan, endPan = endPan, panStep = step, interval = values[4] }
  end
  local pan = sourcePan(exec, values[1])
  if pan == nil then
    return nil
  end
  if kind == "repeated-sound-playback" then
    return { pan = pan, interval = values[2], repeatCount = values[3] }
  end
  return { pan = pan, interval = values[2] }
end

local function handleSubmitSoundAction(exec, instruction, index)
  local sourcePanOperands = soundActionPan(exec, instruction)
  if sourcePanOperands == nil then
    return "done"
  end
  local record = exec.spawn(instruction.taskKind, "sound", {
    sound = instruction.sound,
    sourcePan = sourcePanOperands,
  })
  if record == nil then
    return "done"
  end
  exec.note({ op = "submit-sound-action", index = index, task = instruction.taskKind })
  exec.advance()
  return "continue"
end
Handlers["submit-sound-action"] = handleSubmitSoundAction

local function handleSubmitBattleAction(exec, instruction, index)
  local record = exec.spawn(instruction.taskKind, "general", { values = instruction.values })
  if record == nil then
    return "done"
  end
  exec.note({ op = "submit-battle-action", index = index, task = instruction.taskKind })
  exec.advance()
  return "continue"
end
Handlers["submit-battle-action"] = handleSubmitBattleAction

local function handleStartBattlerEffect(exec, instruction, index)
  local record = exec.spawn(instruction.taskKind, "general", { values = instruction.values })
  if record == nil then
    return "done"
  end
  exec.note({ op = "start-battler-effect", index = index, task = instruction.taskKind })
  exec.advance()
  return "continue"
end
Handlers["start-battler-effect"] = handleStartBattlerEffect

-- CallFunc and CreateSpriteWithFunc copy their script words into the
-- ten scratch slots and zero the tail before invoking (battle_anim_
-- system.c); the loaded values persist for later SetArg/JumpIfArgEqual
-- reads in the same program. Absent words carry nothing to load.
---@param exec BattleAnimationExec occurrence facade behind the spawn
---@param words unknown candidate script words behind the invocation
---@param subject string failure subject behind the spawn
---@return boolean loaded true when the scratch context now holds the invocation words
local function loadScratchWords(exec, words, subject)
  if words == nil then
    return true
  end
  if type(words) ~= "table" then
    exec.fail(subject .. " carry their script words as an array")
    return false
  end
  for argIndex, value in ipairs(words) do
    if type(value) ~= "number" or value % 1 ~= 0 then
      exec.fail(subject .. " carry integer script words")
      return false
    end
    exec.setParam(argIndex - 1, value --[[@as integer]])
  end
  for slot = #words, 9 do
    exec.setParam(slot, 0)
  end
  return true
end

local function handleInvokeBattleAnimationCallback(exec, instruction, index)
  -- The object-window backdrop reads its graphic and target selections
  -- from the runtime animation args (BattleAnimObjWindowBg_InitParams
  -- reads Arg0/Arg1); the compiler stages every graphic row, and the
  -- task selects by the live args. Script words carried on the
  -- invocation load the scratch context exactly like CallFunc (later
  -- words zeroed like the zero-initialized interpreter); without them
  -- the args default to zero.
  local spawnArgs = {
    callback = instruction.callback,
    taskContext = instruction.taskContext,
    battlerTarget = instruction.battlerTarget,
    parameters = instruction.parameters,
    resourceKeys = instruction.resourceKeys,
    runtimeSelection = instruction.runtimeSelection,
  }
  if not loadScratchWords(exec, instruction.args, "callback invocations") then
    return "done"
  end
  if instruction.taskKind == "battle-sprite-panel-slide" then
    spawnArgs.graphic = exec.getParam(0)
    spawnArgs.target = exec.getParam(1)
  end
  -- The one-frame marker kinds count by their native task kind, not by
  -- the invoking opcode: sound tasks feed WaitForSoundTasks, uncounted
  -- tasks feed no counter (battle_anim_funcs.c OneFrame*Task).
  local group = "general"
  if instruction.taskKind == "battle-visual-one-frame-sound-task" then
    group = "sound"
  elseif instruction.taskKind == "battle-visual-one-frame-uncounted-task" then
    group = "raw"
  end
  local record = exec.spawn(instruction.taskKind, group, spawnArgs)
  if record == nil then
    return "done"
  end
  exec.note({ op = "invoke-battle-animation-callback", index = index, task = instruction.taskKind })
  exec.advance()
  return "continue"
end
Handlers["invoke-battle-animation-callback"] = handleInvokeBattleAnimationCallback

local function handleReplaceParametersAndCall(exec, instruction, index)
  if not loadScratchWords(exec, instruction.values, "parameter replacements") then
    return "done"
  end
  local record = exec.spawn(instruction.callback, "general", { values = instruction.values })
  if record == nil then
    return "done"
  end
  exec.note({ op = "replace-parameters-and-call", index = index, task = instruction.callback })
  exec.advance()
  return "continue"
end
Handlers["replace-parameters-and-call"] = handleReplaceParametersAndCall

-- Names the effect behind a position-pair diagnostic: the admitted
-- event effect key when the occurrence carries one, otherwise the
-- normalized program identity already recorded on the failure detail.
---@param exec BattleAnimationExec player capability facade behind one occurrence
---@return string effect identity behind pair diagnostics
local function pairEffectName(exec)
  if type(exec.eventIdentity) == "function" then
    local ok, event = pcall(exec.eventIdentity)
    if ok and type(event) == "table" and type(event.effectKey) == "string" then
      return event.effectKey
    end
  end
  return "unknown effect"
end

-- LoadParticleSystem: stages the system for the occurrence and waits the
-- source two-tick load delay. The system task owns the simulation until the
-- script frees it or the occurrence ends.
local function handleCreateBattlerEffect(exec, instruction, index)
  local parked = exec.wait()
  if parked ~= nil and parked.kind == "staging" and parked.index == index then
    return executeStagingWait(exec, instruction, index)
  end
  if exec.lease(instruction.resource) == nil then
    return "done"
  end
  local record = exec.spawn(instruction.taskKind, "system", {
    systemIndex = instruction.systemIndex,
    resource = instruction.resource,
  })
  if record == nil then
    return "done"
  end
  exec.note({ op = "create-battler-effect", index = index, task = instruction.taskKind })
  return executeStagingWait(exec, instruction, index)
end
Handlers["create-battler-effect"] = handleCreateBattlerEffect

-- The attacker/defender slot pair a position-pair emitter selection keys on.
---@param exec BattleAnimationExec player capability facade behind one occurrence
---@return string|nil pairKey attacker and target slots, nil after failing the occurrence
local function emitterPairKey(exec)
  local topology = nil
  if type(exec.topology) == "function" then
    local ok, resolved = pcall(exec.topology)
    if ok and type(resolved) == "table" then
      topology = resolved --[[@as table<string, unknown>]]
    end
  end
  if type(topology) ~= "table" then
    exec.fail("runtime-selected particle emitters need an emitter topology the packet does not carry")
    return nil
  end
  local attacker = topology.attacker --[[@as table<string, unknown>?]]
  if type(attacker) ~= "table" or type(attacker.slot) ~= "string" then
    exec.fail("runtime-selected particle emitters need an attacker slot the packet does not carry")
    return nil
  end
  local target = topology.defender --[[@as table<string, unknown>?]]
  if type(target) ~= "table" or type(target.slot) ~= "string" then
    exec.fail("runtime-selected particle emitters need a target slot the packet does not carry")
    return nil
  end
  return attacker.slot .. "/" .. target.slot
end

-- CreateEmitter variants: adds one emitter of the loaded system. Source
-- creation runs no delay, so the script continues in the same quantum.
local function handleCreateParameterizedBattlerEffect(exec, instruction, index)
  local ordinal = instruction.emitter
  if instruction.emitterCases ~= nil then
    local pairKey = emitterPairKey(exec)
    if pairKey == nil then
      return "done"
    end
    local effectName = pairEffectName(exec)
    local selected = instruction.emitterCases[pairKey]
    if selected == nil then
      exec.fail("native position pair " .. pairKey .. " for effect " .. effectName .. " has no published emitter")
      return "done"
    end
    if selected == "source-assert" then
      exec.fail("native position pair " .. pairKey .. " for effect " .. effectName .. " is a source assertion")
      return "done"
    end
    ordinal = selected
  end
  if type(ordinal) ~= "number" then
    exec.fail("parameterized battler effects stage a source emitter ordinal")
    return "done"
  end
  local record = exec.spawn(instruction.taskKind, "particle", {
    actionProfile = instruction.actionProfile,
    systemIndex = instruction.systemIndex,
    emitter = ordinal,
    continuationSlot = instruction.continuationSlot,
    emitterConfig = instruction.emitterConfig,
    emitterOffset = instruction.emitterOffset,
    typeOffsets = instruction.typeOffsets,
    cameraAngles = instruction.cameraAngles,
    fieldScripts = instruction.fieldScripts,
    scriptVectors = instruction.scriptVectors,
    scriptPosition = instruction.scriptPosition,
    scriptTarget = instruction.scriptTarget,
  })
  if record == nil then
    return "done"
  end
  exec.note({ op = "create-parameterized-battler-effect", index = index, task = instruction.taskKind })
  exec.advance()
  return "continue"
end
Handlers["create-parameterized-battler-effect"] = handleCreateParameterizedBattlerEffect

local function handleCreateConfiguredSprite(exec, instruction, index)
  -- The spawned task owns every role in the semantic map: the
  -- interpreter forwards the map unchanged and stages nothing
  -- itself, so each occurrence lease has exactly one owner. The raw
  -- script words load the scratch context first, like the native
  -- CreateSpriteWithFunc args copy.
  if not loadScratchWords(exec, instruction.args, "configured sprite creations") then
    return "done"
  end
  -- The native sprite functions create counted tasks, so the spawn
  -- joins the general group the interpreter-counter wait polls.
  local record = exec.spawn(instruction.taskKind, "general", {
    taskContext = instruction.taskContext,
    parameters = instruction.parameters,
    resourceKeys = instruction.resourceKeys,
  })
  if record == nil then
    return "done"
  end
  exec.note({ op = "create-configured-sprite", index = index, task = instruction.taskKind })
  exec.advance()
  return "continue"
end
Handlers["create-configured-sprite"] = handleCreateConfiguredSprite

-- FreeParticleSystem: releases one loaded system and its emitters.
local function handleDestroyBattlerEffect(exec, instruction, index)
  local system = exec.particles().systems[instruction.values[1]]
  if system == nil then
    exec.fail("a particle system is freed before it is loaded")
    return "done"
  end
  system:free()
  return noteVisual(exec, instruction, index)
end
Handlers["destroy-battler-effect"] = handleDestroyBattlerEffect

-- Resolves the attacker activation behind attacker-owned picture
-- operations (Change/RestoreBattlerPic always address the attacker): a
-- missing topology fails closed instead of guessing a battler.
---@param exec BattleAnimationExec player capability facade behind one occurrence
---@return table<string, unknown>? attacker activation, nil after failing the occurrence
local function attackerActivation(exec)
  local identity = exec.activationFor(0)
  if identity == nil then
    exec.fail("attacker picture operations need a battler topology the packet does not carry")
    return nil
  end
  return identity
end

-- Resolves the defender activation behind the compiled opposing-battler
-- set: the native ROLE_DEFENDER bit collects through
-- BattleAnimUtil_CollectPicsByFlags to the actual defender, never to
-- the slot directly across from the attacker, so a diagonal doubles
-- target vanishes itself. The frozen topology names the defender
-- outright; unaddressed topologies fall back to the first event
-- target, which every admission leads with its defender.
---@param exec BattleAnimationExec player capability facade behind one occurrence
---@return table<string, unknown>? defender activation, nil when unaddressed
local function opposingActivationFor(exec)
  local topology = nil
  if type(exec.topology) == "function" then
    local ok, resolved = pcall(exec.topology)
    if ok and type(resolved) == "table" then
      topology = resolved
    end
  end
  if type(topology) == "table" then
    local defender = topology.defender
    if type(defender) == "table" and type(defender.combatant) == "number" then
      return { combatant = defender.combatant, activation = defender.activation }
    end
  end
  return exec.activationFor(1)
end

-- Partner/across derivation behind the vanish role sets, mirroring
-- BattleAnimUtil_GetPartnerBattler / GetOpposingBattlerType over the
-- ordered source battlers (derivation first, the frozen partner
-- binding as fallback). Solo bases have no partner.
local VanishRoles = {}
VanishRoles.partnerSideType = { [2] = 4, [4] = 2, [3] = 5, [5] = 3 }
VanishRoles.opposingSideType = { [0] = 1, [1] = 0, [2] = 3, [3] = 2, [4] = 5, [5] = 4 }

---@param topology table<string, unknown>? occurrence topology
---@param base table<string, unknown>? base battler record
---@param partnerField string topology partner binding name
---@return table<string, unknown>? partner battler record
function VanishRoles.partner(topology, base, partnerField)
  if type(topology) ~= "table" then
    return nil
  end
  if type(base) == "table" and type(base.sideType) == "number" then
    local wanted = VanishRoles.partnerSideType[
      base.sideType --[[@as integer]]
    ]
    local sources = topology.sourceBattlers
    if wanted ~= nil and type(sources) == "table" then
      for _, candidate in ipairs(sources) do
        if type(candidate) == "table" and candidate.sideType == wanted and type(candidate.combatant) == "number" then
          return candidate --[[@as table<string, unknown>]]
        end
      end
    end
  end
  local partner = topology[partnerField]
  if type(partner) == "table" and type(partner.combatant) == "number" then
    return partner --[[@as table<string, unknown>]]
  end
  return nil
end

---@param topology table<string, unknown>? occurrence topology
---@param attacker table<string, unknown>? attacker battler record
---@return table<string, unknown>? across battler record
function VanishRoles.opposing(topology, attacker)
  if type(topology) ~= "table" or type(attacker) ~= "table" or type(attacker.sideType) ~= "number" then
    return nil
  end
  local wanted = VanishRoles.opposingSideType[
    attacker.sideType --[[@as integer]]
  ]
  local sources = topology.sourceBattlers
  if wanted == nil or type(sources) ~= "table" then
    return nil
  end
  for _, candidate in ipairs(sources) do
    if type(candidate) == "table" and candidate.sideType == wanted and type(candidate.combatant) == "number" then
      return candidate --[[@as table<string, unknown>]]
    end
  end
  return nil
end

-- Collects the activations behind one vanished picture write by the
-- native role bits: active names the attacker, the paired sets name
-- that side's partner, opposing names the actual defender, and the
-- all/other sets collect attacker (all only), its partner, the
-- across foe, and that foe's partner. An unresolvable named set
-- fails closed instead of vanishing the wrong picture.
---@param exec BattleAnimationExec player capability facade behind one occurrence
---@param pictureSets table<integer, string> producer picture sets behind the write
---@return table<integer, table<string, unknown>>? activations behind the write, nil after failing
local function vanishActivations(exec, pictureSets)
  local topology = exec.topology()
  local identities = {}
  local seen = {}
  local function add(identity)
    if type(identity) ~= "table" or type(identity.combatant) ~= "number" then
      return false
    end
    local key = tostring(identity.combatant) .. ":" .. tostring(identity.activation)
    if seen[key] == true then
      return true
    end
    seen[key] = true
    identities[#identities + 1] = {
      combatant = identity.combatant,
      activation = identity.activation,
      semiInvulnerable = identity.semiInvulnerable == true or identity.hidden == true or nil,
    }
    return true
  end
  local function addRecord(record)
    if type(record) ~= "table" then
      return false
    end
    return add({ combatant = record.combatant, activation = record.activation })
  end
  local attacker = type(topology) == "table" and topology.attacker or nil
  local defenderRecord = type(topology) == "table" and topology.defender or nil
  if type(defenderRecord) ~= "table" then
    local targets = type(topology) == "table" and topology.targets or nil
    defenderRecord = type(targets) == "table" and targets[1] or nil
  end
  local attackerPartner = VanishRoles.partner(topology, attacker, "attackerPartner")
  local across = VanishRoles.opposing(topology, attacker) or defenderRecord
  local acrossPartner = VanishRoles.partner(topology, across, "defenderPartner")
  -- Partner sets collect zero pictures when the base side fields no
  -- partner (the native doubles gate), so a write naming only partner
  -- sets whose bases resolved completes empty instead of failing.
  local pairOnly = #pictureSets >= 1
  for _, set in ipairs(pictureSets) do
    if set == "active-battler-pair-when-enabled" then
      if type(attacker) ~= "table" or type(attacker.combatant) ~= "number" then
        pairOnly = false
      end
    elseif set == "opposing-battler-pair-when-enabled" then
      if type(defenderRecord) ~= "table" or type(defenderRecord.combatant) ~= "number" then
        pairOnly = false
      end
    else
      pairOnly = false
    end
    if set == "all-battler-positions" then
      if not add(exec.activationFor(0)) then
        exec.fail("vanished pictures need an attacker the packet does not carry")
        return nil
      end
      addRecord(attackerPartner)
      addRecord(across)
      addRecord(acrossPartner)
    elseif set == "other-battler-positions" then
      addRecord(attackerPartner)
      addRecord(across)
      addRecord(acrossPartner)
    elseif set == "active-battler" then
      if not add(exec.activationFor(0)) then
        exec.fail("vanished pictures need an attacker the packet does not carry")
        return nil
      end
    elseif set == "active-battler-pair-when-enabled" then
      addRecord(attackerPartner)
    elseif set == "opposing-battler" then
      local opposing = opposingActivationFor(exec)
      if opposing == nil or not add(opposing) then
        exec.fail("vanished pictures need an event target the packet does not carry")
        return nil
      end
    elseif set == "opposing-battler-pair-when-enabled" then
      addRecord(VanishRoles.partner(topology, defenderRecord, "defenderPartner"))
    else
      exec.fail("vanished pictures name an unknown picture set " .. tostring(set))
      return nil
    end
  end
  if #identities == 0 and not pairOnly then
    exec.fail("vanished pictures resolve no battler activation")
    return nil
  end
  return identities
end

-- BattleAnimSystem_GetBasePriority: the BG priority the animation system
-- gives its effect layer and the 3D layer.
local BASE_BG_PRIORITY = 1

local function handleShowPokemonPicture(exec, instruction, index)
  local values = instruction.values --[[@as table<integer, integer>]]
  local identity = exec.activationFor(values[1])
  if identity == nil then
    exec.fail("picture shows need a battler topology the packet does not carry")
    return "done"
  end
  -- Native CopyBattlerToBg loads the battler's first picture frame and
  -- base palette into the effect BG layer (BG2), scrolls it so the
  -- picture sits over the battler's settled pokepic, and raises BG2 to
  -- the base priority; mode one also binds the layer to follow the
  -- pokepic. The plane binding names the copied battler for the
  -- composition consumer and drops an earlier clear.
  if
    not exec.writePlane("main", "bg2", {
      picture = { combatant = identity.combatant, activation = identity.activation },
      follow = values[2] == 1,
      cleared = false,
    })
  then
    return "done"
  end
  if not exec.writeCompositor("main", { priority = { transition = BASE_BG_PRIORITY } }) then
    return "done"
  end
  if values[2] == 1 then
    local record = exec.spawn(instruction.taskKind, "raw", {
      battlerSelector = values[1],
      mode = values[2],
      activation = identity,
    })
    if record == nil then
      return "done"
    end
  end
  exec.note({ op = "show-pokemon-picture", index = index, activation = identity })
  exec.advance()
  return "continue"
end
Handlers["show-pokemon-picture"] = handleShowPokemonPicture

local function handleCreatePokemonSprite(exec, instruction, index)
  if instruction.taskKind ~= nil then
    local record = exec.spawn(instruction.taskKind, "raw", {
      operation = "create",
      values = instruction.values,
      battlerTarget = instruction.battlerTarget,
      spriteSlot = instruction.spriteSlot,
      follow = instruction.values[1] ~= 0,
      runtimeSelection = instruction.runtimeSelection,
    })
    if record == nil then
      return "done"
    end
  end
  exec.note({ op = "create-pokemon-sprite", index = index, battlerTarget = instruction.battlerTarget })
  exec.advance()
  return "continue"
end
Handlers["create-pokemon-sprite"] = handleCreatePokemonSprite

-- Whether the frozen topology marks this battler semi-invulnerable
-- (mid-Fly, Dig, Dive, or Shadow Force): a reveal must not show it.
---@param exec BattleAnimationExec player capability facade behind one occurrence
---@param identity table<string, unknown> battler identity behind the write
---@return boolean semiInvulnerable true while the battler is semi-invulnerable
local function identitySemiInvulnerable(exec, identity)
  if identity.semiInvulnerable == true or identity.hidden == true then
    return true
  end
  local topology = exec.topology()
  if type(topology) ~= "table" then
    return false
  end
  local records = {}
  for _, field in ipairs({ "attacker", "defender", "attackerPartner", "defenderPartner" }) do
    if type(topology[field]) == "table" then
      records[#records + 1] = topology[field]
    end
  end
  if type(topology.targets) == "table" then
    for _, target in ipairs(topology.targets) do
      records[#records + 1] = target
    end
  end
  if type(topology.sourceBattlers) == "table" then
    for _, source in ipairs(topology.sourceBattlers) do
      records[#records + 1] = source
    end
  end
  for _, record in ipairs(records) do
    if
      type(record) == "table"
      and record.combatant == identity.combatant
      and (identity.activation == nil or record.activation == identity.activation)
      and (record.semiInvulnerable == true or record.hidden == true)
    then
      return true
    end
  end
  return false
end

local function handleSetPokemonPictureVanished(exec, instruction, index)
  if type(instruction.vanished) ~= "boolean" then
    exec.fail("vanished pictures carry a visibility flag")
    return "done"
  end
  if type(instruction.pictureSets) ~= "table" then
    exec.fail("vanished pictures name their picture sets")
    return "done"
  end
  local identities = vanishActivations(exec, instruction.pictureSets)
  if identities == nil then
    return "done"
  end
  for _, identity in ipairs(identities) do
    if instruction.vanished == false and identitySemiInvulnerable(exec, identity) then
      -- skipped: revealing a semi-invulnerable battler would show it
      -- mid-flight; vanishing it stays allowed.
    elseif not exec.writePicture(identity, { vanished = instruction.vanished }) then
      return "done"
    end
  end
  exec.note({
    op = "set-pokemon-picture-vanished",
    index = index,
    vanished = instruction.vanished,
    pictureSets = instruction.pictureSets,
  })
  exec.advance()
  return "continue"
end
Handlers["set-pokemon-picture-vanished"] = handleSetPokemonPictureVanished

local function handleSetBlendAlpha(exec, instruction, index)
  -- Native SetSubScreenBlend drives the sub-screen blend registers
  -- with absolute plane masks: first target BG0, second target BG1
  -- (battle_anim_system.c), written through the same consumed blend
  -- contract the ordinary menu defaults ride, so the renderer needs
  -- no side channel.
  local values = instruction.values --[[@as table<integer, integer>]]
  if type(values[1]) ~= "number" or type(values[2]) ~= "number" then
    exec.fail("sub-screen blends carry two blend coefficients")
    return "done"
  end
  local patch = {
    blend = { mode = "alpha", eva = values[1], evb = values[2], evy = 0 },
    firstTarget = { menu = true },
    secondTarget = { window = true },
  }
  if not exec.writeCompositor("sub", patch) then
    return "done"
  end
  exec.note({ op = "set-blend-alpha", index = index })
  exec.advance()
  return "continue"
end
Handlers["set-blend-alpha"] = handleSetBlendAlpha

local function handleResetBlendAlpha(exec, instruction, index)
  -- The retail reset restores blend hardware inline when the script
  -- stream reaches it; the held sprite-blend overlay drops here the
  -- same way so facts fall back to base alpha. The journal entry stays
  -- for observability.
  exec.resetBlendCoefficients()
  return noteVisual(exec, instruction, index)
end
Handlers["reset-blend-alpha"] = handleResetBlendAlpha

local function handleSetBackgroundComponent(exec, instruction, index)
  -- Native SetBgScroll selects its scroll register by component: 0/1
  -- drive the delta registers, 2/3 the position register. Components
  -- outside the source switch have no effect in retail either, so they
  -- journal the intent and advance instead of failing.
  local values = instruction.values --[[@as table<integer, integer>]]
  local component, value = values[1], values[2]
  if type(component) ~= "number" or type(value) ~= "number" then
    exec.fail("background components carry a component and a value")
    return "done"
  end
  local patch = nil ---@type table<string, integer>?
  if component == 0 then
    patch = { bgScrollDx = value }
  elseif component == 1 then
    patch = { bgScrollDy = value }
  elseif component == 2 or component == 3 then
    patch = { bgScrollX = value }
  end
  if patch ~= nil then
    if not exec.writeCompositor("main", patch) then
      return "done"
    end
  end
  exec.note({ op = "set-background-component", index = index })
  exec.advance()
  return "continue"
end
Handlers["set-background-component"] = handleSetBackgroundComponent

local function handleClearBackgroundPlane(exec, _, index)
  -- Native ClearBattlerBg zeroes the effect BG layer's (BG2) character
  -- data and stops its follow binding: the plane binding records the
  -- clear for the composition consumer in the same quantum the source
  -- program clears it. The battlefield layer (BG3) keeps its own VRAM.
  if not exec.writePlane("main", "bg2", { cleared = true }) then
    return "done"
  end
  exec.note({ op = "clear-background-plane", index = index })
  exec.advance()
  return "continue"
end
Handlers["clear-background-plane"] = handleClearBackgroundPlane

local function handleGrayscaleMainBackgroundFadeBuffer(exec, _, index)
  -- BattleAnimFunc_SetBgPaletteGrayscale with a nonzero operand converts
  -- the MAIN_BG palette buffer to grayscale.
  if not exec.writeCompositor("main", { paletteGrayscale = true }) then
    return "done"
  end
  exec.note({ op = "grayscale-main-background-fade-buffer", index = index })
  exec.advance()
  return "continue"
end
Handlers["grayscale-main-background-fade-buffer"] = handleGrayscaleMainBackgroundFadeBuffer

local function handleRestoreMainBackgroundFromGrayscale(exec, _, index)
  -- The zero-operand branch of BattleAnimFunc_SetBgPaletteGrayscale
  -- restores the MAIN_BG palette from the unfaded buffer. The scene
  -- consumer re-derives palette pixels from source art, so clearing the
  -- grayscale flag is the pixel-affecting restore.
  if not exec.writeCompositor("main", { paletteGrayscale = false }) then
    return "done"
  end
  exec.note({ op = "restore-main-background-from-grayscale", index = index })
  exec.advance()
  return "continue"
end
Handlers["restore-main-background-from-grayscale"] = handleRestoreMainBackgroundFromGrayscale

local function handleSubmitPresentationLayout(exec, instruction, index)
  -- Native ChangeBattlerPic always addresses the attacker picture: the
  -- selector records which picture variant displays until the update
  -- restores the base snapshot.
  local values = instruction.values --[[@as table<integer, integer>]]
  if type(values[1]) ~= "number" then
    exec.fail("presentation layouts carry their picture selector")
    return "done"
  end
  local identity = attackerActivation(exec)
  if identity == nil then
    return "done"
  end
  local patch ---@type table<string, unknown>
  if values[1] == 0 then
    -- The other-mon layout loads the defender's mon into the
    -- attacker picture in the attacker's facing; the staged
    -- selector rides the frozen attacker binding.
    local topology = exec.topology()
    local attacker = type(topology) == "table" and topology.attacker or nil
    local selector = type(attacker) == "table" and attacker.otherPortraitSelector or nil
    if type(selector) ~= "string" or selector == "" then
      exec.fail("other-mon layouts carry their staged portrait selector")
      return "done"
    end
    patch = { portraitSelector = selector }
  elseif values[1] == 2 then
    -- The substitute layout loads the doll portrait for the
    -- attacker's side: enemy side types are odd, player side types
    -- even, matching the native battler-type enemy bit.
    local topology = exec.topology()
    local attacker = type(topology) == "table" and topology.attacker or nil
    local sideType = type(attacker) == "table" and attacker.sideType or nil
    local slot = type(attacker) == "table" and attacker.slot or nil
    local back = nil ---@type boolean?
    if type(sideType) == "number" then
      back = sideType % 2 == 0
    elseif slot == "solo-player" or slot == "player-side-slot-1" or slot == "player-side-slot-2" then
      back = true
    elseif slot == "solo-enemy" or slot == "enemy-side-slot-1" or slot == "enemy-side-slot-2" then
      back = false
    end
    if back == nil then
      exec.fail("substitute layouts name the attacker side")
      return "done"
    end
    patch = { portraitSelector = MonCache.substituteDollSelector(back) }
  else
    patch = { layoutMode = values[1] }
  end
  if not exec.writePicture(identity, patch) then
    return "done"
  end
  exec.note({ op = "submit-presentation-layout", index = index })
  exec.advance()
  return "continue"
end
Handlers["submit-presentation-layout"] = handleSubmitPresentationLayout

local function handleSubmitPresentationUpdate(exec, _, index)
  local identity = attackerActivation(exec)
  if identity == nil then
    return "done"
  end
  if not exec.restorePicture(identity) then
    return "done"
  end
  exec.note({ op = "submit-presentation-update", index = index })
  exec.advance()
  return "continue"
end
Handlers["submit-presentation-update"] = handleSubmitPresentationUpdate

local function drawSlot(instruction)
  local values = instruction.values --[[@as table<integer, integer>]]
  if type(values[1]) ~= "number" or values[1] % 1 ~= 0 or values[1] < 0 then
    return nil
  end
  return values[1]
end

local function handleSetManagedSpriteDrawFlag(exec, instruction, index)
  -- Native SetBattlerSpriteVisible flips one system-global battler
  -- sprite draw flag by source slot.
  local slot = drawSlot(instruction)
  if slot == nil or type(instruction.values[2]) ~= "number" then
    exec.fail("managed sprite draw flags carry a slot and a flag")
    return "done"
  end
  if not exec.setSpriteDrawFlag(slot, instruction.values[2] ~= 0) then
    return "done"
  end
  exec.note({ op = "set-managed-sprite-draw-flag", index = index })
  exec.advance()
  return "continue"
end
Handlers["set-managed-sprite-draw-flag"] = handleSetManagedSpriteDrawFlag

-- Schema-reserved operations no producer route emits: they fail closed
-- with their identity instead of succeeding silently, so a future
-- producer must lower them to a real effect before they can run.
local function handleUnloweredOperation(exec, instruction, index)
  exec.fail("operation " .. tostring(instruction.op) .. " has no producer lowering")
  local _ = index
  return "done"
end

local function handleSetSpriteDrawFlag(exec, instruction, index)
  local _ = instruction
  return handleUnloweredOperation(exec, instruction, index)
end
Handlers["set-sprite-draw-flag"] = handleSetSpriteDrawFlag

local function handleClearSpriteSlot(exec, instruction, index)
  local _ = instruction
  return handleUnloweredOperation(exec, instruction, index)
end
Handlers["clear-sprite-slot"] = handleClearSpriteSlot

local function handleClearEffectSlot(exec, instruction, index)
  -- Native StopBattlerSpriteDraw deactivates one draw task by its
  -- source loop index while the sprite and its draw flag stay alive.
  local loopIndex = drawSlot(instruction)
  if loopIndex == nil then
    exec.fail("effect slot clears carry a source loop slot")
    return "done"
  end
  if not exec.stopSpriteDraw(loopIndex) then
    return "done"
  end
  exec.note({ op = "clear-effect-slot", index = index })
  exec.advance()
  return "continue"
end
Handlers["clear-effect-slot"] = handleClearEffectSlot

local function handleDestroyEffectSlot(exec, instruction, index)
  -- Native StopFollowTask frees the follow binding of one battler
  -- sprite slot while the sprite itself stays alive.
  local slot = drawSlot(instruction)
  if slot == nil then
    exec.fail("effect slot destroys carry a source slot")
    return "done"
  end
  if not exec.stopSpriteFollow(slot) then
    return "done"
  end
  exec.note({ op = "destroy-effect-slot", index = index })
  exec.advance()
  return "continue"
end
Handlers["destroy-effect-slot"] = handleDestroyEffectSlot

local function handleDeleteManagedSprite(exec, instruction, index)
  if instruction.taskKind ~= nil then
    local record = exec.spawn(instruction.taskKind, "raw", {
      operation = "delete",
      spriteSlot = instruction.values[1],
    })
    if record == nil then
      return "done"
    end
  end
  return noteVisual(exec, instruction, index)
end
Handlers["delete-managed-sprite"] = handleDeleteManagedSprite

local function handleDisposeSpriteManager(exec, instruction, index)
  local values = instruction.values --[[@as table<integer, integer>]]
  if type(values[1]) ~= "number" or values[1] % 1 ~= 0 or values[1] < 0 then
    exec.fail("sprite manager disposals carry a manager index")
    return "done"
  end
  if not exec.setSpriteManager("manager-" .. tostring(values[1]), false) then
    return "done"
  end
  exec.note({ op = "dispose-sprite-manager", index = index })
  exec.advance()
  return "continue"
end
Handlers["dispose-sprite-manager"] = handleDisposeSpriteManager

local function handleDisposeSharedSpriteManager(exec, instruction, index)
  local _ = instruction
  if not exec.setSpriteManager("battler-sprite-manager", false) then
    return "done"
  end
  exec.note({ op = "dispose-shared-sprite-manager", index = index })
  exec.advance()
  return "continue"
end
Handlers["dispose-shared-sprite-manager"] = handleDisposeSharedSpriteManager

local function handleCreateManagedSpriteManager(exec, instruction, index)
  local _ = instruction
  if not exec.setSpriteManager("battler-sprite-manager", true) then
    return "done"
  end
  exec.note({ op = "create-managed-sprite-manager", index = index })
  exec.advance()
  return "continue"
end
Handlers["create-managed-sprite-manager"] = handleCreateManagedSpriteManager

local function handleCreateSpriteManager(exec, instruction, index)
  local values = instruction.values --[[@as table<integer, integer>]]
  if type(values[1]) ~= "number" or values[1] % 1 ~= 0 or values[1] < 0 then
    exec.fail("sprite manager creations carry a manager index")
    return "done"
  end
  if not exec.setSpriteManager("manager-" .. tostring(values[1]), true) then
    return "done"
  end
  exec.note({ op = "create-sprite-manager", index = index })
  exec.advance()
  return "continue"
end
Handlers["create-sprite-manager"] = handleCreateSpriteManager

local function handleClearPokemonPicture(exec, instruction, index)
  local _ = instruction
  return handleUnloweredOperation(exec, instruction, index)
end
Handlers["clear-pokemon-picture"] = handleClearPokemonPicture

local function handleStartBrightnessTransition(exec, instruction, index)
  -- Native BrightnessFlash initializes the all-screen brightness data
  -- for a step count: both engines record the flash length in the same
  -- quantum the source program requests it.
  local values = instruction.values --[[@as table<integer, integer>]]
  if type(values[1]) ~= "number" then
    exec.fail("brightness transitions carry a step count")
    return "done"
  end
  if not exec.writeCompositor("main", { brightnessSteps = values[1] }) then
    return "done"
  end
  if not exec.writeCompositor("sub", { brightnessSteps = values[1] }) then
    return "done"
  end
  exec.note({ op = "start-brightness-transition", index = index })
  exec.advance()
  return "continue"
end
Handlers["start-brightness-transition"] = handleStartBrightnessTransition

-- SetParticlePerspective: selects the emitter placement column of one system.
local function handleSetBattlerStateByte(exec, instruction, index)
  exec.particles().perspective[instruction.values[1]] = instruction.values[2]
  return noteVisual(exec, instruction, index)
end
Handlers["set-battler-state-byte"] = handleSetBattlerStateByte

-- SetParticleFlipY: flips the particle camera of one system.
local function handleSetBattlerEffectByte(exec, instruction, index)
  exec.particles().flipY[instruction.values[1]] = instruction.values[2]
  return noteVisual(exec, instruction, index)
end
Handlers["set-battler-effect-byte"] = handleSetBattlerEffectByte

local function stageResourceKeys(exec, instruction, index)
  for _, key in pairs(instruction.resourceKeys) do
    if exec.lease(key) == nil then
      return "done"
    end
  end
  exec.note({ op = instruction.op, index = index })
  exec.advance()
  return "continue"
end

local function handleLoadBattleBackground(exec, instruction, index)
  return stageResourceKeys(exec, instruction, index)
end
Handlers["load-battle-background"] = handleLoadBattleBackground

local function handleLoadManagedSpriteResources(exec, instruction, index)
  return stageResourceKeys(exec, instruction, index)
end
Handlers["load-managed-sprite-resources"] = handleLoadManagedSpriteResources

local function handleLoadSpriteCharacter(exec, instruction, index)
  return stageResourceKeys(exec, instruction, index)
end
Handlers["load-sprite-character"] = handleLoadSpriteCharacter

local function handleLoadSpritePalette(exec, instruction, index)
  return stageResourceKeys(exec, instruction, index)
end
Handlers["load-sprite-palette"] = handleLoadSpritePalette

local function handleLoadSpriteCell(exec, instruction, index)
  return stageResourceKeys(exec, instruction, index)
end
Handlers["load-sprite-cell"] = handleLoadSpriteCell

local function handleLoadSpriteAnimation(exec, instruction, index)
  return stageResourceKeys(exec, instruction, index)
end
Handlers["load-sprite-animation"] = handleLoadSpriteAnimation

local function handleCreateManagedSprite(exec, instruction, index)
  local values = instruction.values --[[@as table<integer, integer>?]]
  local slot = type(values) == "table" and values[2] or nil
  if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 then
    exec.fail("created sprites carry a sprite slot")
    return "done"
  end
  if type(exec.recordCreatedSprite) == "function" then
    if not exec.recordCreatedSprite(slot, instruction.resourceKeys) then
      return "done"
    end
  end
  return stageResourceKeys(exec, instruction, index)
end
Handlers["create-managed-sprite"] = handleCreateManagedSprite

-- Executes one instruction through the player facade. Returns continue
-- while the immediate chain may proceed in the same source quantum,
-- park when the instruction yields the quantum to a later source tick,
-- and done when the occurrence reached a terminal state.
---@param exec BattleAnimationExec player capability facade for one occurrence
---@param instruction table<string, unknown> normalized instruction under execution
--- Dispositions are the strings continue, park, and done.
---@param index integer one-based instruction position under provenance
---@return string
function BattleAnimationCommands.execute(exec, instruction, index)
  local handler = Handlers[instruction.op]
  if handler == nil then
    exec.fail("unknown normalized operation " .. tostring(instruction.op))
    return "done"
  end
  return handler(exec, instruction, index)
end

return BattleAnimationCommands
