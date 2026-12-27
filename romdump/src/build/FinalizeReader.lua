-- Read access one finalize build gets to the committed results it depends
-- on. Every leaf's result handle opens at most once per build and is
-- dropped with the reader; each fetch is a time-slice checkpoint.

local Checkpoint = require("romdump.src.build.Checkpoint")
local PlanValidation = require("romdump.src.build.plan.PlanValidation")

local FinalizeReader = {}

-- Results whose arrays hold thousands of records are read element by
-- element with a checkpoint after each, so one fetch never costs a
-- frame: a whole-result `get` converts everything in one native call.
-- Each layout names the scalar fields and the arrays of one result family
-- (exact name, or the prefix of a family group).
local TRACK_TABLE = {
  scalars = { "metadataSha1" },
  arrays = { "headerPrograms", "programSha1s", "programsUsed", "tracks" },
}
local LAYOUTS = {
  ["battle-global.pictures-tracks"] = TRACK_TABLE,
  ["pokemon-care.hatch-pictures"] = TRACK_TABLE,
  ["ending.mon-tracks"] = TRACK_TABLE,
  ["battle-global.catalog-transitions"] = { scalars = {}, arrays = { "resources" } },
  ["mon-layout"] = {
    scalars = {},
    arrays = { "iconPageIds", "iconPageCombos", "portraitPageIds", "portraitPageCombos" },
  },
}
local MESSAGE_BANK_PREFIX = "battle-global.message-"
local MESSAGE_BANK = { scalars = { "bankEntryCount", "bankSha1", "bankSize" }, arrays = { "entries" } }

---@param family string
---@return { scalars: string[], arrays: string[] }?
local function layoutOf(family)
  if family:sub(1, #MESSAGE_BANK_PREFIX) == MESSAGE_BANK_PREFIX then
    return MESSAGE_BANK
  end
  return LAYOUTS[family]
end

-- The whole result assembled from its layout, a checkpoint per chunk of
-- array elements.
---@param handle PortemonRuntimeResult
---@param layout { scalars: string[], arrays: string[] }
---@return table<string, unknown>
local function readLayout(handle, layout)
  local value = {}
  for _, field in ipairs(layout.scalars) do
    value[field] = handle:get({ field })
  end
  for _, field in ipairs(layout.arrays) do
    local count = handle:count({ field })
    if count > 0 then
      local array = {}
      for index = 1, count do
        array[index] = handle:get({ field, index })
        Checkpoint.here()
      end
      value[field] = array
    else
      value[field] = handle:get({ field })
    end
  end
  return value
end

-- The whole result of one committed job, sliced by its layout when it has one.
---@param handle PortemonRuntimeResult
---@param family string
---@return table<string, unknown>?
function FinalizeReader.readResult(handle, family)
  local layout = layoutOf(family)
  local value
  if layout ~= nil then
    value = readLayout(handle, layout)
  else
    value = handle:get()
  end
  Checkpoint.here()
  return value
end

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
    local handle, ref = handleOf(leaf)
    return FinalizeReader.readResult(handle, ref.family) or {}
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
