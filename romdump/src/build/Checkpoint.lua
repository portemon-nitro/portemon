-- Cooperative yield point for long builders. The work queue arms it with
-- a deadline while it runs a task; outside the queue it does nothing, so
-- builders stay plain functions.

local Checkpoint = {}

local deadline = nil
local clock = nil

---@param untilTime number? absolute time after which `here` yields; nil never yields
---@param now (fun(): number)? clock the deadline is measured on
function Checkpoint.arm(untilTime, now)
  deadline, clock = untilTime, now
end

-- Yield the running task when its time slice is spent.
function Checkpoint.here()
  if deadline ~= nil and clock ~= nil and clock() >= deadline then
    coroutine.yield()
  end
end

return Checkpoint
