-- Drives a synthetic native session with the production plan's own graph
-- walk and finalizer builders, without the coordinator: declare a root's
-- closure, demand it, and answer the builds the session hands out until
-- the root settles.

local Assert = require("tests.support.Assert")
local FinalizeReader = require("romdump.src.build.FinalizeReader")
local refKey = require("romdump.src.build.plan.PlanValidation").refKey

local ProductionDrive = {}

-- Poll until every demanded root settled ready; a failure or a timeout fails the test.
function ProductionDrive.awaitSettled(session, refs)
  local pending = {}
  for _, ref in ipairs(refs) do
    pending[refKey(ref)] = true
  end
  local deadline = love.timer.getTime() + 15
  while next(pending) ~= nil do
    local poll = session:poll(0)
    for _, entry in ipairs(poll.settled or {}) do
      Assert.equal(
        entry.state,
        "ready",
        "native operation must publish its requested outputs: "
          .. tostring(entry.error and entry.error.message or entry.error)
      )
      pending[refKey(entry)] = nil
    end
    Assert.isTrue(love.timer.getTime() < deadline, "native operation must settle")
    love.timer.sleep(0.001)
  end
end

-- Declare the closure of `root` and drive it to ready: the plan's
-- finalizers are built from the committed results as the session hands
-- their builds out.
function ProductionDrive.driveRoot(session, plan, root)
  local walk = plan:declarations({ root }, {})
  while true do
    local batch, state, inventory = walk(100)
    Assert.isTrue(state ~= "blocked", "the closure needs no further inventory: " .. tostring(inventory))
    if #batch > 0 then
      session:declare(batch)
    end
    if state == "done" then
      break
    end
  end
  session:demand({ root }, "required")
  local owner = {
    inventory = function(name)
      return assert(plan.adopted[name], "inventory is adopted: " .. name)
    end,
  }
  local deadline = love.timer.getTime() + 30
  while true do
    local poll = session:poll(4)
    for _, build in ipairs(poll.builds or {}) do
      session:finalize(build, plan:finalize(build, FinalizeReader.new(session, plan, owner)))
    end
    for _, entry in ipairs(poll.settled or {}) do
      if refKey(entry) == refKey(root) then
        Assert.equal(
          entry.state,
          "ready",
          "native root must publish: " .. tostring(entry.error and entry.error.message or entry.error)
        )
        return
      end
    end
    Assert.isTrue(love.timer.getTime() < deadline, "native root must settle")
    love.timer.sleep(0.001)
  end
end

function ProductionDrive.closureJobs(plan, root)
  local jobs = {}
  local walk = plan:declarations({ root }, {})
  while true do
    local batch, state = walk(1000)
    for _, job in ipairs(batch) do
      jobs[#jobs + 1] = job
    end
    if state == "done" then
      return jobs
    end
  end
end

-- The closure of `root` as one legacy request plan for sessions driven
-- through `session:request`.
function ProductionDrive.requestPlan(plan, root)
  return { roots = { root }, jobs = ProductionDrive.closureJobs(plan, root) }
end

return ProductionDrive
