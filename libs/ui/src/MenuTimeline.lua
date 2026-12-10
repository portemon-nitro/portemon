-- Pure fixed-tick stage arithmetic for named feedback phases. The caller
-- owns the elapsed tick count and any pending action; this module only maps
-- an elapsed count to the current stage name and advances by one tick.
-- Schedules are static: `prepare` admits one once and `phase`/`advance`
-- accept the prepared record without revalidating the stage list; raw
-- stage arrays stay valid inputs for one-off callers.

---@class MenuTimeline.Stage
---@field name string
---@field ticks number

---@class MenuTimeline.Prepared
---@field preparedMenuTimeline true
---@field stages MenuTimeline.Stage[]
---@field total integer

local MenuTimeline = {}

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

---@param stages MenuTimeline.Stage[]|MenuTimeline.Prepared
---@return MenuTimeline.Stage[]
---@return integer
local function admittedStages(stages)
  if type(stages) == "table" and stages.preparedMenuTimeline == true then
    local prepared = stages --[[@as MenuTimeline.Prepared]]
    return prepared.stages, prepared.total
  end
  local list = stages --[[@as MenuTimeline.Stage[]|table<integer, unknown>]]
  local total = checkStages(list)
  return list, total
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
  return { preparedMenuTimeline = true, stages = copy, total = total }
end

---@param stages MenuTimeline.Stage[]|MenuTimeline.Prepared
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
  for _, stage in ipairs(admitted) do
    boundary = boundary + stage.ticks
    if value < boundary then
      return stage.name
    end
  end
  return nil
end

---@param stages MenuTimeline.Stage[]|MenuTimeline.Prepared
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
