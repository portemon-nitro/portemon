-- field_move_cue_wait task implementation: blocks the script until the
-- field-move cue service reports its started blocking cue (cut-in or
-- follower gesture) finished. State is empty and therefore trivially
-- serializable: a save made while waiting resumes polling the live cue.
-- Pure domain module: no love dependency.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")

local FieldMoveCueWaitTask = {}

FieldMoveCueWaitTask.type = "field_move_cue_wait"
FieldMoveCueWaitTask.version = 2

---@param _ table<string, unknown>
---@param args table<string, unknown>
---@return table<string, unknown> state
function FieldMoveCueWaitTask.create(args, _)
  assert(type(args.id) == "number" and args.id % 1 == 0 and args.id > 0, "cue wait requires a request identity")
  return { id = args.id }
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown>
function FieldMoveCueWaitTask.poll(state, ctx)
  local cue = ctx.services and ctx.services.fieldMoveCue --[[@as RuntimeFieldMoveCue]]
  assert(cue and cue.isBlockingCueFinished, "field-move cue wait requires the cue service")
  if cue:isBlockingCueFinished(state.id) then
    return { complete = true, state = state, result = nil }
  end
  return { complete = false, state = state }
end

---@param state table<string, unknown>
---@param reason string
---@param ctx table<string, unknown>
function FieldMoveCueWaitTask.cancel(state, reason, ctx)
  state.cancelled = reason
  local cue = ctx.services and ctx.services.fieldMoveCue --[[@as RuntimeFieldMoveCue]]
  assert(cue and cue.cancelBlockingCue, "field-move cue cancellation requires the cue service")
  cue:cancelBlockingCue(state.id)
end

---@param state table<string, unknown>
---@return Errors.Error|nil
function FieldMoveCueWaitTask.validate(state)
  if type(state) ~= "table" then
    local context = { state = state }
    ---@cast context Errors.Context
    return Errors.new(ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE, "field-move cue wait state must be a table", context)
  end
  if type(state.id) ~= "number" or state.id % 1 ~= 0 or state.id < 1 then
    local context = { state = state }
    ---@cast context Errors.Context
    return Errors.new(ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE, "field-move cue wait needs a request identity", context)
  end
  return nil
end

return FieldMoveCueWaitTask
