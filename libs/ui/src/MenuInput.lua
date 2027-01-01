-- Pure scanning of one ordered mapped-input batch for menu key edges.
-- A fresh edge is a key/menu event (`confirm`, `cancel`, `navigate`,
-- `button`, or `menu`) whose `repeat` flag is not true; touch, pointer,
-- held, and every other event are ignored. The iterator never mutates
-- the batch or its events and returns references to the caller's
-- events. Callers own activation, feedback, and modality: this module
-- only selects edges. No selection, priority, or repeat policy lives
-- here — consumers that need one own it beside their input handling.

---@class MenuInput.Event
---@field type string
---@field direction string?
---@field button string?
---@field ["repeat"] boolean?
---@field [string] unknown

local MenuInput = {}

local KEY_TYPES = {
  confirm = true,
  cancel = true,
  navigate = true,
  button = true,
  menu = true,
}

---@param event MenuInput.Event
---@return boolean
local function isFreshKeyEvent(event)
  return KEY_TYPES[event.type] == true and event["repeat"] ~= true
end

-- Iterator over the batch's fresh key edges in source order:
-- `for event in MenuInput.eachFreshEdge(events) do ... end`. The
-- iterator owns only its cursor; ending the loop early (return/break)
-- is the caller's to use, and the batch is left untouched.
---@param events MenuInput.Event[]
---@return fun(): MenuInput.Event?
function MenuInput.eachFreshEdge(events)
  assert(type(events) == "table", "menu input events must be an ordered event array")
  local list = events --[[@as MenuInput.Event[] ]]
  local index = 0
  local function nextFreshEdge()
    while index < #list do
      index = index + 1
      local event = list[index]
      assert(type(event) == "table" and type(event.type) == "string", "menu input event " .. index .. " needs a type")
      if isFreshKeyEvent(event) then
        return event
      end
    end
    return nil
  end
  return nextFreshEdge
end

return MenuInput
