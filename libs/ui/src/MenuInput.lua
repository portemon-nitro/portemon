-- Pure scanning of one ordered mapped-input batch for menu key edges.
-- A fresh edge is a key/menu event (`confirm`, `cancel`, `navigate`,
-- `button`, or `menu`) whose `repeat` flag is not true; touch, pointer,
-- held, and every other event are ignored. Helpers never mutate the
-- batch or its events and return references to the caller's events.
-- Callers own activation, feedback, and modality: this module only
-- selects edges.

---@class MenuInput.Event
---@field type string
---@field direction string?
---@field button string?
---@field phase string?
---@field pointerId string|integer?
---@field x number?
---@field y number?
---@field source string?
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

---@param events unknown
---@param label string
---@return MenuInput.Event[]
local function checkEvents(events, label)
  assert(type(events) == "table", label .. " must be an ordered event array")
  return events --[[@as MenuInput.Event[] ]]
end

---@param event unknown
---@param index integer
---@return MenuInput.Event
local function checkEvent(event, index)
  assert(type(event) == "table" and type(event.type) == "string", "menu input event " .. index .. " needs a type")
  return event --[[@as MenuInput.Event]]
end

-- Rank map for a dense, distinct list of nonempty strings: the value is
-- the 1-based position, so an earlier entry outranks a later one.
---@param value unknown
---@param label string
---@return table<string, integer>
local function checkStringList(value, label)
  assert(type(value) == "table", label .. " must be a nonempty string array")
  local list = value --[[@as table<integer, unknown>]]
  local count = 0
  for key in pairs(list) do
    assert(type(key) == "number" and key % 1 == 0 and key >= 1, label .. " must be a dense array")
    count = count + 1
  end
  assert(count == #list and count > 0, label .. " must be a nonempty dense array")
  local ranks = {}
  for index, entry in ipairs(list) do
    assert(type(entry) == "string" and entry ~= "", label .. " entries must be nonempty strings")
    assert(ranks[entry] == nil, label .. " repeats " .. entry)
    ranks[entry] = index
  end
  return ranks
end

-- Iterator over the batch's fresh key edges in source order:
-- `for event in MenuInput.eachFreshEdge(events) do ... end`. The
-- iterator owns only its cursor; ending the loop early (return/break)
-- is the caller's to use, and the batch is left untouched.
---@param events MenuInput.Event[]
---@return fun(): MenuInput.Event?
function MenuInput.eachFreshEdge(events)
  local list = checkEvents(events, "menu input events")
  local index = 0
  return function()
    while index < #list do
      index = index + 1
      local event = checkEvent(list[index], index)
      if isFreshKeyEvent(event) then
        return event
      end
    end
    return nil
  end
end

-- The batch's fresh key edges as a new list, in source order. The list
-- is fresh; its elements reference the caller's event records.
---@param events MenuInput.Event[]
---@return MenuInput.Event[]
function MenuInput.freshEdges(events)
  local fresh = {}
  for event in MenuInput.eachFreshEdge(events) do
    fresh[#fresh + 1] = event
  end
  return fresh
end

-- The primary fresh edge under a caller-supplied priority: `priority`
-- lists event types from most to least preferred, and `directions`
-- optionally restricts which `navigate` directions are eligible (nil
-- admits every direction). Ties within one priority rank keep source
-- order. `anyPress` reports whether any fresh key edge was seen at
-- all, including edges the priority or direction filter excludes, so
-- callers can switch modality on presses they do not act on.
---@param events MenuInput.Event[]
---@param priority string[]
---@param directions string[]?
---@return MenuInput.Event? selected
---@return boolean anyPress
function MenuInput.primary(events, priority, directions)
  local list = checkEvents(events, "menu input events")
  local ranks = checkStringList(priority, "menu input priority")
  for kind in pairs(ranks) do
    assert(KEY_TYPES[kind] == true, "menu input priority names unknown key type " .. kind)
  end
  local allowedDirections = nil
  if directions ~= nil then
    allowedDirections = checkStringList(directions, "menu input directions")
  end

  local selected, selectedRank, anyPress = nil, nil, false
  for index, rawEvent in ipairs(list) do
    local event = checkEvent(rawEvent, index)
    if isFreshKeyEvent(event) then
      anyPress = true
      local rank = ranks[event.type]
      if rank ~= nil and (selectedRank == nil or rank < selectedRank) then
        local eligible = event.type ~= "navigate"
          or allowedDirections == nil
          or (event.direction ~= nil and allowedDirections[event.direction] ~= nil)
        if eligible then
          selected, selectedRank = event, rank
        end
      end
    end
  end
  return selected, anyPress
end

return MenuInput
