-- Time-sliced production work: tasks yield through the checkpoint once
-- their slice budget is spent, run strongest rank first, report a raised
-- error once, and are dropped on clear.

local Assert = require("tests.support.Assert")
local Checkpoint = require("romdump.src.build.Checkpoint")
local WorkQueue = require("romdump.src.build.WorkQueue")

local T = {}

local function steppingClock()
  local now = 0
  return function()
    now = now + 1
    return now
  end
end

function T.checkpoint_is_a_no_op_outside_the_queue()
  Checkpoint.here()
  Assert.isTrue(true, "a checkpoint outside a queued task returns")
end

function T.a_task_runs_to_completion_without_a_budget()
  local queue = WorkQueue.new(steppingClock())
  local steps = 0
  queue:push("a", 0, function()
    for _ = 1, 10 do
      steps = steps + 1
      Checkpoint.here()
    end
  end, error)
  queue:run(nil)
  Assert.equal(steps, 10, "an unlimited run never suspends the task")
  Assert.equal(queue:count(), 0, "a finished task leaves the queue")
end

function T.a_budgeted_run_suspends_at_a_checkpoint_and_resumes_later()
  local queue = WorkQueue.new(steppingClock())
  local steps = 0
  queue:push("a", 0, function()
    for _ = 1, 10 do
      steps = steps + 1
      Checkpoint.here()
    end
  end, error)
  queue:run(3)
  Assert.isTrue(steps > 0 and steps < 10, "the task stops at a checkpoint once its budget is spent")
  Assert.equal(queue:count(), 1, "the suspended task stays queued")
  for _ = 1, 20 do
    queue:run(3)
  end
  Assert.equal(steps, 10, "later runs finish the task")
  Assert.equal(queue:count(), 0, "the finished task leaves the queue")
end

function T.a_zero_budget_still_makes_progress()
  local queue = WorkQueue.new(steppingClock())
  local steps = 0
  queue:push("a", 0, function()
    for _ = 1, 3 do
      steps = steps + 1
      Checkpoint.here()
    end
  end, error)
  queue:run(0)
  Assert.isTrue(steps >= 1, "a run resumes at least one task")
end

function T.the_strongest_rank_runs_first_and_raise_promotes_a_queued_task()
  local queue = WorkQueue.new(steppingClock())
  local order = {}
  for _, entry in ipairs({ { "weak", 2 }, { "mid", 1 }, { "strong", 0 } }) do
    queue:push(entry[1], entry[2], function()
      order[#order + 1] = entry[1]
    end, error)
  end
  queue:raise("weak", 0)
  queue:raise("mid", 2)
  queue:run(nil)
  Assert.deepEqual(
    order,
    { "strong", "weak", "mid" },
    "tasks run by rank, a raise promotes and a weaker rank is ignored"
  )
end

function T.a_raised_error_is_reported_once_and_the_task_is_dropped()
  local queue = WorkQueue.new(steppingClock())
  local messages = {}
  queue:push("boom", 0, function()
    error("task boom", 0)
  end, function(message)
    messages[#messages + 1] = message
  end)
  local survivor = false
  queue:push("ok", 1, function()
    survivor = true
  end, error)
  queue:run(nil)
  Assert.equal(#messages, 1, "the error is reported once")
  Assert.isTrue(messages[1]:find("task boom", 1, true) ~= nil, "the report carries the message")
  Assert.isTrue(survivor, "the queue keeps running other tasks")
  Assert.equal(queue:count(), 0, "the failed task is dropped")
end

function T.clear_drops_suspended_tasks_and_frees_their_keys()
  local queue = WorkQueue.new(steppingClock())
  queue:push("a", 0, function()
    while true do
      Checkpoint.here()
    end
  end, error)
  queue:run(2)
  queue:clear()
  Assert.equal(queue:count(), 0, "clear drops every task")
  Assert.isFalse(queue:has("a"), "a cleared key can be queued again")
  queue:push("a", 0, function() end, error)
  Assert.equal(queue:count(), 1, "the key is reusable")
  Assert.throws(function()
    queue:push("a", 0, function() end, error)
  end, "a duplicate key is a programming error")
end

return { tests = T }
