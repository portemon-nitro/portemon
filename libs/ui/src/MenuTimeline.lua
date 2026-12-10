-- Pure fixed-tick stage arithmetic for named feedback phases. The caller
-- owns the elapsed tick count and any pending action; this module only maps
-- an elapsed count to the current stage name and advances by one tick.
-- Schedules are static: `prepare` admits one once, and `phase`/`advance`
-- accept only the prepared record -- there is no raw-array path.

---@class MenuTimeline.Stage
---@field name string
---@field ticks number

---@class MenuTimeline.Prepared
-- Opaque admitted schedule token; query it through this module.

local MenuTimeline = {}

-- The admitted stages live only in this weak side table, so consumers
-- cannot depend on (or mutate) the schedule representation.
local preparedByToken = setmetatable({}, { __mode = "k" })

---@param value unknown
---@return boolean
local function isInteger(value)
  if type(value) ~= "number" then
    return false
  end
  local number = value --[[@as number]]
  return number == number and number > -math.huge and number < math.huge and number % 1 == 0
end

---@param stages unknown
---@return integer totalTicks
local function checkStages(stages)
  assert(type(stages) == "table", "timeline stages are required")
  local stageList = stages --[[@as MenuTimeline.Stage[]|table<integer, unknown>]]
  local count = 0
  for key in pairs(stageList) do
    assert(type(key) == "number" and key % 1 == 0 and key >= 1, "timeline stages must be a dense array")
    count = count + 1
  end
  assert(count == #stageList, "timeline stages must be a dense array")
  assert(count > 0, "timeline stages must be nonempty")
  local total = 0
  for index = 1, count do
    local stage = stageList[index]
    assert(type(stage) == "table", "timeline stage " .. index .. " must be a record")
    for key in pairs(stage) do
      assert(key == "name" or key == "ticks", "timeline stage " .. index .. " has unknown field " .. tostring(key))
    end
    local record = stage --[[@as MenuTimeline.Stage]]
    assert(type(record.name) == "string" and record.name ~= "", "timeline stage " .. index .. " needs a nonempty name")
    assert(
      isInteger(record.ticks) and record.ticks > 0,
      "timeline stage " .. index .. " needs a positive integer tick count"
    )
    total = total + record.ticks
  end
  return total
end

---@param elapsed unknown
---@param total integer
---@param allowTotal boolean
local function checkElapsed(elapsed, total, allowTotal)
  assert(isInteger(elapsed), "timeline elapsed must be an integer tick count")
  local value = elapsed --[[@as number]]
  local limit = allowTotal and total or total - 1
  assert(value >= 0 and value <= limit, "timeline elapsed is outside the stage schedule")
end

---@param stages unknown
---@return MenuTimeline.Prepared
---@return integer
local function admittedStages(stages)
  assert(type(stages) == "table", "timeline stages must be prepared once with prepare")
  local state = preparedByToken[stages]
  assert(state ~= nil, "timeline stages must be prepared once with prepare")
  local record = state --[[@as { stages: MenuTimeline.Stage[], total: integer }]]
  return stages, --[[@as MenuTimeline.Prepared]]
    record.total
end

---@param stages MenuTimeline.Stage[]
---@return MenuTimeline.Prepared
function MenuTimeline.prepare(stages)
  local total = checkStages(stages)
  local list = stages --[[@as MenuTimeline.Stage[]|table<integer, unknown>]]
  local copy = {}
  for index, stage in ipairs(list) do
    copy[index] = { name = stage.name, ticks = stage.ticks }
  end
  local token = {}
  preparedByToken[token] = { stages = copy, total = total }
  return token --[[@as MenuTimeline.Prepared]]
end

-- Total tick count of an admitted schedule: the one duration a
-- schedule costs, so consumers never re-derive it from stage literals.
---@param stages MenuTimeline.Prepared
---@return integer
function MenuTimeline.total(stages)
  local _, total = admittedStages(stages)
  return total
end

---@param stages MenuTimeline.Prepared
---@param elapsed number
---@return string? the stage containing elapsed, or nil at the finished boundary
function MenuTimeline.phase(stages, elapsed)
  local admitted, total = admittedStages(stages)
  checkElapsed(elapsed, total, true)
  local value = elapsed --[[@as number]]
  if value == total then
    return nil
  end
  local boundary = 0
  local state = preparedByToken[admitted]
  for _, stage in ipairs(state.stages) do
    boundary = boundary + stage.ticks
    if value < boundary then
      return stage.name
    end
  end
  return nil
end

---@param stages MenuTimeline.Prepared
---@param elapsed number
---@return integer nextElapsed
---@return boolean completed true exactly when nextElapsed reaches the total tick count
function MenuTimeline.advance(stages, elapsed)
  local _, total = admittedStages(stages)
  checkElapsed(elapsed, total, false)
  local nextElapsedValue = elapsed + 1
  local nextElapsed = nextElapsedValue --[[@as integer]]
  return nextElapsed, nextElapsed == total
end

return MenuTimeline
