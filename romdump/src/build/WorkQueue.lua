-- Time-sliced task queue for main-thread production work. Each task is a
-- coroutine that yields through Checkpoint.here; `run` resumes the
-- strongest-rank task until its slice budget is spent, so no single call
-- holds the frame longer than the budget plus one checkpoint interval.

local Checkpoint = require("romdump.src.build.Checkpoint")

---@class WorkQueue
---@field _clock fun(): number
---@field _lanes table<integer, WorkQueueTask[]> queued tasks by rank
---@field _byKey table<string, WorkQueueTask>
---@field _count integer
---@field _maxRank integer
local WorkQueue = {}
WorkQueue.__index = WorkQueue

---@class WorkQueueTask
---@field key string dedupe key
---@field rank integer 0 is strongest
---@field thread thread
---@field onError fun(message: string)

---@param clock fun(): number seconds
---@return WorkQueue
function WorkQueue.new(clock)
  assert(type(clock) == "function", "work queue requires its clock")
  return setmetatable({ _clock = clock, _lanes = {}, _byKey = {}, _count = 0, _maxRank = 0 }, WorkQueue)
end

---@return integer
function WorkQueue:count()
  return self._count
end

---@param key string
---@return boolean
function WorkQueue:has(key)
  return self._byKey[key] ~= nil
end

-- Queue `body` under a unique key. A body that raises is reported once
-- through `onError` and dropped.
---@param key string
---@param rank integer
---@param body fun()
---@param onError fun(message: string)
function WorkQueue:push(key, rank, body, onError)
  assert(self._byKey[key] == nil, "work queue key is already queued: " .. key)
  local task = { key = key, rank = rank, thread = coroutine.create(body), onError = onError }
  self._byKey[key] = task
  self:_lane(rank)[#self:_lane(rank) + 1] = task
  self._count = self._count + 1
  if rank > self._maxRank then
    self._maxRank = rank
  end
end

---@param rank integer
---@return WorkQueueTask[]
function WorkQueue:_lane(rank)
  local lane = self._lanes[rank]
  if lane == nil then
    lane = {}
    self._lanes[rank] = lane
  end
  return lane
end

-- Move a queued task to a stronger rank; a weaker or equal rank is ignored.
---@param key string
---@param rank integer
function WorkQueue:raise(key, rank)
  local task = self._byKey[key]
  if task == nil or rank >= task.rank then
    return
  end
  local lane = self:_lane(task.rank)
  for index, candidate in ipairs(lane) do
    if candidate == task then
      table.remove(lane, index)
      break
    end
  end
  task.rank = rank
  local target = self:_lane(rank)
  target[#target + 1] = task
end

---@return WorkQueueTask?
function WorkQueue:_head()
  for rank = 0, self._maxRank do
    local lane = self._lanes[rank]
    if lane ~= nil and lane[1] ~= nil then
      return lane[1]
    end
  end
  return nil
end

---@param task WorkQueueTask
function WorkQueue:_finish(task)
  local lane = self:_lane(task.rank)
  for index, candidate in ipairs(lane) do
    if candidate == task then
      table.remove(lane, index)
      break
    end
  end
  self._byKey[task.key] = nil
  self._count = self._count - 1
end

-- Resume tasks, strongest first, until `budget` seconds have passed
-- (nil runs every queued task to completion). At least one task is
-- resumed per call, so a zero budget still makes progress.
---@param budget number?
function WorkQueue:run(budget)
  local deadline = budget ~= nil and self._clock() + budget or nil
  repeat
    local task = self:_head()
    if task == nil then
      return
    end
    Checkpoint.arm(deadline, self._clock)
    local ok, failure = coroutine.resume(task.thread)
    Checkpoint.arm(nil, nil)
    if not ok then
      self:_finish(task)
      task.onError(tostring(failure))
    elseif coroutine.status(task.thread) == "dead" then
      self:_finish(task)
    end
  until deadline ~= nil and self._clock() >= deadline
end

-- Drop every queued task; suspended coroutines become garbage.
function WorkQueue:clear()
  self._lanes, self._byKey, self._count = {}, {}, 0
end

return WorkQueue
