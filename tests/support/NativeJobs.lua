-- Test helper that drives a native session through the job graph verbs:
-- declare a plan's jobs (dependencies first), demand its roots, and poll
-- until they settle. A plan is `{ roots = refs, jobs = { {family, selector,
-- depends, finalize?} } }`; a job with a `finalize` payload is a finalizer
-- and is answered with that payload when poll hands its build out.

local Assert = require("tests.support.Assert")

local NativeJobs = {}

local function refKey(ref)
  local fields = {}
  for field in pairs(ref.selector) do
    fields[#fields + 1] = field
  end
  table.sort(fields)
  local values = { ref.family }
  for _, field in ipairs(fields) do
    values[#values + 1] = field .. "=" .. tostring(ref.selector[field])
  end
  return table.concat(values, "|")
end

-- The plan's jobs ordered so every dependency that is part of the plan comes first.
local function ordered(jobs)
  local byKey = {}
  for _, job in ipairs(jobs) do
    byKey[refKey(job)] = job
  end
  local result, placed = {}, {}
  local function place(job)
    local key = refKey(job)
    if placed[key] then
      return
    end
    placed[key] = true
    for _, dependency in ipairs(job.depends) do
      local known = byKey[refKey(dependency)]
      if known then
        place(known)
      end
    end
    result[#result + 1] = job
  end
  for _, job in ipairs(jobs) do
    place(job)
  end
  return result
end

-- Jobs the plan depends on without declaring them are committed facts of an
-- earlier run (a restored snapshot): declare each with the dependencies its
-- fact records, dependencies first.
local function committedJobs(session, plan)
  local inPlan = {}
  for _, job in ipairs(plan.jobs) do
    inPlan[refKey(job)] = true
  end
  local result, seen = {}, {}
  local function visit(ref)
    local key = refKey(ref)
    if inPlan[key] or seen[key] then
      return
    end
    seen[key] = true
    local lookup = session:lookup(ref)
    if lookup.state ~= "ready" then
      return
    end
    for _, dependency in ipairs(lookup.fact.depends) do
      visit(dependency)
    end
    result[#result + 1] = {
      family = ref.family,
      selector = ref.selector,
      depends = lookup.fact.depends,
      finalizer = false,
    }
  end
  for _, job in ipairs(plan.jobs) do
    for _, dependency in ipairs(job.depends) do
      visit(dependency)
    end
  end
  return result
end

local function declaredJobs(session, plan)
  local declared = committedJobs(session, plan)
  for _, job in ipairs(ordered(plan.jobs)) do
    declared[#declared + 1] = {
      family = job.family,
      selector = job.selector,
      depends = job.depends,
      finalizer = job.finalizer == true or job.finalize ~= nil,
    }
  end
  return declared
end

local function payloads(plan)
  local result = {}
  for _, job in ipairs(plan.jobs) do
    if job.finalize ~= nil then
      result[refKey(job)] = job.finalize
    end
  end
  return result
end

-- Declares the plan's jobs and demands its roots without waiting; committed
-- facts the plan depends on are declared first.
function NativeJobs.demand(session, plan, urgency)
  session:declare(declaredJobs(session, plan))
  session:demand(plan.roots, urgency or "required")
end

-- Polls until every root settled, answering finalizer builds from the plan;
-- returns the settled entries by `family|selector` key.
function NativeJobs.await(session, plan, label, timeoutSeconds)
  local pending, settled, answers = {}, {}, payloads(plan)
  for _, root in ipairs(plan.roots) do
    pending[refKey(root)] = true
  end
  local deadline = love.timer.getTime() + (timeoutSeconds or 15)
  while next(pending) ~= nil do
    local poll = session:poll(4)
    for _, build in ipairs(poll.builds or {}) do
      local payload = answers[refKey(build)]
      Assert.notNil(payload, "a build was handed out for a plan finalizer")
      session:finalize(build, payload)
    end
    for _, entry in ipairs(poll.settled or {}) do
      settled[refKey(entry)] = entry
      pending[refKey(entry)] = nil
    end
    Assert.isTrue(love.timer.getTime() < deadline, (label or "native operation") .. " must settle")
    love.timer.sleep(0.001)
  end
  return settled
end

-- Declares, demands and waits; every root must settle ready.
function NativeJobs.run(session, plan, label, timeoutSeconds)
  NativeJobs.demand(session, plan)
  local settled = NativeJobs.await(session, plan, label, timeoutSeconds)
  for _, entry in pairs(settled) do
    Assert.equal(
      entry.state,
      "ready",
      (label or "native operation must publish its requested outputs")
        .. ": "
        .. tostring(entry.error and entry.error.message or entry.error)
    )
  end
  return settled
end

NativeJobs.refKey = refKey

return NativeJobs
