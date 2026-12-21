-- Blocks a field script while the juice stand feeding screen is open.
-- The stand launch reports whether any serving was drunk (one result
-- write of 1 or 0) so the stand script charges its price exactly once,
-- and only when juice was actually used.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")

local JuiceStandTask = {}
JuiceStandTask.type = "juice_stand"
JuiceStandTask.version = 1

---@class JuiceStandHost
---@field openJuiceStand fun(self: JuiceStandHost, juiceIndex: integer): table<string, unknown>
---@field activeHandle fun(self: JuiceStandHost): table<string, unknown>?
---@field step fun(self: JuiceStandHost, handle: table<string, unknown>, events: table[])
---@field result fun(self: JuiceStandHost, handle: table<string, unknown>): table<string, unknown>?
---@field close fun(self: JuiceStandHost, handle: table<string, unknown>)
---@field cancel fun(self: JuiceStandHost, reason: string)

---@param ctx table<string, unknown>
---@return JuiceStandHost
local function hostFor(ctx)
  local services = ctx.services
  local host = services ~= nil and services.kurtBoxHost or nil
  if host == nil or type(host.openJuiceStand) ~= "function" then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "juice stand task requires its host", {})
  end
  return host --[[@as JuiceStandHost]]
end

---@param state unknown
---@return boolean
local function validState(state)
  if type(state) ~= "table" or type(state.completed) ~= "boolean" then
    return false
  end
  if type(state.juiceIndex) ~= "number" or state.juiceIndex % 1 ~= 0 or state.juiceIndex < 0 then
    return false
  end
  for key in pairs(state) do
    if key ~= "completed" and key ~= "juiceIndex" then
      return false
    end
  end
  return true
end

---@param spec table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown>
function JuiceStandTask.create(spec, ctx)
  assert(type(spec) == "table", "juice stand task receives a request record")
  local juiceIndex = spec.juiceIndex
  assert(
    type(juiceIndex) == "number" and juiceIndex % 1 == 0 and juiceIndex >= 0,
    "juice stand launch carries its offer index"
  )
  hostFor(ctx):openJuiceStand(juiceIndex)
  return { completed = false, juiceIndex = juiceIndex }
end

---@param state table<string, unknown>
---@param ctx table<string, unknown>
---@return table<string, unknown>
function JuiceStandTask.poll(state, ctx)
  assert(validState(state), "juice stand task state is serializable and closed")
  local host = hostFor(ctx)
  if state.completed then
    return { complete = true, state = state }
  end
  local handle = host:activeHandle()
  if handle == nil then
    handle = host:openJuiceStand(state.juiceIndex)
  end
  local input = ctx.input or {}
  local events = input.uiEvents or {}
  assert(type(events) == "table", "juice stand task receives normalized scheduler UI events")
  host:step(handle, events)
  local result = host:result(handle)
  if result == nil then
    return { complete = false, state = state }
  end
  assert(result.kind == "closed", "juice stand resumes the source script after closing")
  local used = result.juiceUsed == true and 1 or 0
  host:close(handle)
  state.completed = true
  return { complete = true, state = state, result = used }
end

---@param state table<string, unknown>
---@param reason string
---@param ctx table<string, unknown>
function JuiceStandTask.cancel(state, reason, ctx)
  assert(validState(state), "juice stand cancellation receives valid task state")
  if not state.completed then
    hostFor(ctx):cancel(reason)
  end
  state.completed = true
end

---@param state unknown
---@return boolean
function JuiceStandTask.validate(state)
  return validState(state)
end

return JuiceStandTask
