-- Owns a nonblocking field-move effect for the lifetime of its script instance.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")

local FieldMoveEffectWaitTask = {}

FieldMoveEffectWaitTask.type = "field_move_effect_wait"
FieldMoveEffectWaitTask.version = 1

---@param args table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown>
function FieldMoveEffectWaitTask.create(args, ctx)
  assert(type(args.effect) == "number" and args.effect % 1 == 0, "effect waits identify a field effect")
  assert(
    type(args.doneVariable) == "string" and args.doneVariable ~= "",
    "effect waits identify their completion variable"
  )
  local services = assert(ctx.services, "field effect waits need script services")
  local cue = assert(services.fieldMoveCue, "field effect waits need the cue owner")
  local world = assert(services.world, "field effect waits need the script world")
  world:setVar(args.doneVariable, 0)
  return { id = cue:startEffect(args.effect), doneVariable = args.doneVariable }
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown>
function FieldMoveEffectWaitTask.poll(state, ctx)
  local cue = assert(ctx.services and ctx.services.fieldMoveCue, "field effect waits need the cue owner")
  if cue:isEffectPending(state.id) then
    return { complete = false, state = state }
  end
  return { complete = true, state = state, result = nil }
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
function FieldMoveEffectWaitTask.onComplete(state, ctx)
  local world = assert(ctx.services and ctx.services.world, "field effect completion needs the script world")
  world:setVar(assert(state.doneVariable), 1)
end

---@param state table<string, unknown>
---@param _ string
---@param ctx table<string, unknown>
function FieldMoveEffectWaitTask.cancel(state, _, ctx)
  local cue = assert(ctx.services and ctx.services.fieldMoveCue, "field effect cancellation needs the cue owner")
  cue:cancelEffect(state.id)
end

---@param state table<string, unknown>
---@return Errors.Error|nil
function FieldMoveEffectWaitTask.validate(state)
  if
    type(state) ~= "table"
    or type(state.id) ~= "number"
    or state.id % 1 ~= 0
    or state.id < 1
    or type(state.doneVariable) ~= "string"
    or state.doneVariable == ""
  then
    local context = { state = state }
    ---@cast context Errors.Context
    return Errors.new(ScriptErrors.SCRIPT_TASK_UNSERIALIZABLE, "field effect wait needs a request identity", context)
  end
  return nil
end

return FieldMoveEffectWaitTask
