-- Read access one finalize build gets to the committed results it depends
-- on. Every leaf's result handle opens at most once per build and is
-- dropped with the reader; each fetch is a time-slice checkpoint.

local Checkpoint = require("romdump.src.build.Checkpoint")
local PlanValidation = require("romdump.src.build.plan.PlanValidation")

local FinalizeReader = {}

---@class FinalizeReader.Owner
---@field inventory fun(name: string): table<string, unknown> adopted discovery inventory
---@field bytes fun(path: string): userdata committed bytes of a generated file

-- `leaf` arguments name a family string or a `{family, selector}` reference.
---@param session PortemonRuntimeSession
---@param plan ProductionPlanInstance
---@param owner FinalizeReader.Owner
---@return table<string, function> reader
function FinalizeReader.new(session, plan, owner)
  local handles = {}
  local function handleOf(leaf)
    local ref = type(leaf) == "string" and plan:reference(leaf) or leaf
    local key = PlanValidation.refKey(ref)
    local handle = handles[key]
    if handle == nil then
      Checkpoint.here()
      handle = assert(session:result(ref), "finalize dependency is not committed: " .. key)
      handles[key] = handle
    end
    return handle, ref
  end
  local reader = {}
  -- The whole result; a committed job without a projection reads as an empty table.
  function reader.result(leaf)
    local value = handleOf(leaf):get()
    Checkpoint.here()
    return value or {}
  end
  -- One field of a result, nil when absent along the path.
  function reader.field(leaf, path)
    local value = handleOf(leaf):get(#path > 0 and path or nil)
    Checkpoint.here()
    return value
  end
  function reader.count(leaf, path)
    return handleOf(leaf):count(path ~= nil and #path > 0 and path or nil)
  end
  -- A finalize record value naming one subtree of a result; the native
  -- owner substitutes it when the bundle is emitted.
  function reader.leaf(leaf, path)
    return handleOf(leaf):leaf(#path > 0 and path or nil)
  end
  reader.inventory = owner.inventory
  reader.bytes = owner.bytes
  return reader
end

return FinalizeReader
