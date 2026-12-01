-- ice_block_push task implementation: the retail ice block push
-- (src/field_misc_events.c: Task_PushIceBlock and IceBlock_UpdateSlide), one
-- source update per poll. The push sounds its hit when it starts, then the
-- block slides one walked tile at a time to its slide sound: each tile is
-- checked on the update after the block settles, and the walk begins on the
-- next one. The slide stops on a wall or a tile that is not ice; a block that
-- meets another object merges with it instead: both turn north to the merge
-- sound. The task ends two updates after the block settles. The host seam
-- (services.iceBlocks) owns the world reads; the block walks through the
-- actor service with its facing held. Pure domain module: no love dependency.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")
local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")

local IceBlockPushTask = {}

IceBlockPushTask.type = "ice_block_push"
IceBlockPushTask.version = 1

local HIT_SOUND = "SEQ_SE_GS_HYOUKAI_HIT"
local SLIDE_SOUND = "SEQ_SE_GS_HYOUKAI_SUBERU"
local MERGE_SOUND = "SEQ_SE_GS_HYOUKAI_KETUGOU"
-- IceBlock_UpdateSlide steps the block with MOVEMENT_STEP_*.
local STEP = { action = "walk", speed = "normal" }

local function host(ctx)
  local services = assert(ctx.services, "the ice block push requires its services")
  local iceBlocks = services.iceBlocks
  if iceBlocks == nil then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "the ice block push requires its host service", {})
  end
  return iceBlocks --[[@as table<string, unknown>]]
end

local function audio(ctx)
  return assert(ctx.services.audio, "the ice block push plays through the audio service")
end

---@param _ table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown> state
function IceBlockPushTask.create(_, ctx)
  local target = host(ctx):target()
  assert(target ~= nil, "an ice block push starts facing a pushable block")
  audio(ctx):play(HIT_SOUND)
  return {
    block = target.actorId,
    direction = target.direction,
    phase = "wait_player",
    progressTicks = 0,
    mergedWith = nil,
  }
end

local function running(state)
  return { complete = false, state = state }
end

local function endSlide(state, ctx)
  audio(ctx):stop(SLIDE_SOUND)
  state.phase = "wait_block"
  return running(state)
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown>
function IceBlockPushTask.poll(state, ctx)
  assert(type(state) == "table", "the ice block push polls its state")
  if state.cancelled ~= nil then
    error("cancelled ice block pushes never poll again", 0)
  end
  local actors = assert(ctx.services.actors, "the ice block push moves the block through the actor service")
  local phase = state.phase
  if phase == "wait_player" then
    audio(ctx):play(SLIDE_SOUND)
    state.phase = "check"
    return running(state)
  end
  if phase == "check" then
    local check = host(ctx):slideCheck(state.block, state.direction)
    if check.occupied then
      state.mergedWith = check.occupantBlock
      state.phase = "merge"
      return running(state)
    end
    if check.wall or check.notIce then
      return endSlide(state, ctx)
    end
    state.phase = "begin_step"
    return running(state)
  end
  if phase == "begin_step" or phase == "step" then
    local duration = MovementCalibration.actionTicks(STEP)
    if phase == "begin_step" then
      actors:beginScriptedAction(state.block, { action = "walk", direction = state.direction, speed = STEP.speed })
      state.progressTicks = 0
      state.phase = "step"
    end
    state.progressTicks = state.progressTicks + 1
    actors:advanceScriptedAction(state.block, state.progressTicks, duration)
    if state.progressTicks >= duration then
      actors:commitScriptedAction(state.block)
      state.progressTicks = 0
      state.phase = "check"
    end
    return running(state)
  end
  if phase == "merge" then
    audio(ctx):play(MERGE_SOUND)
    if state.mergedWith ~= nil then
      actors:setFacing(state.mergedWith, "north")
    end
    actors:setFacing(state.block, "north")
    return endSlide(state, ctx)
  end
  if phase == "wait_block" then
    state.phase = "finish"
    return running(state)
  end
  assert(phase == "finish", "unknown ice block push phase " .. tostring(phase))
  return { complete = true, state = state }
end

-- A cancelled push stops the block where it stands and silences its slide.
---@param state table<string, unknown>
---@param reason string
---@param ctx table<string, unknown>?
function IceBlockPushTask.cancel(state, reason, ctx)
  assert(type(state) == "table", "the ice block push cancel requires its state")
  if ctx ~= nil and ctx.services ~= nil then
    if state.phase == "step" and ctx.services.actors ~= nil then
      ctx.services.actors:cancelScriptedMovement(state.block)
    end
    if ctx.services.audio ~= nil then
      ctx.services.audio:stop(SLIDE_SOUND)
    end
  end
  state.cancelled = reason
end

---@param state table<string, unknown>
---@return Errors.Error|nil
function IceBlockPushTask.validate(state)
  if type(state) ~= "table" or type(state.block) ~= "string" or type(state.direction) ~= "string" then
    local context = { state = state }
    ---@cast context Errors.Context
    return Errors.new(ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE, "ice block push state names its block", context)
  end
  return nil
end

return IceBlockPushTask
