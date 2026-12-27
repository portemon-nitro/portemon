-- Headless cache preparation through the shared production coordinator.
-- prepareVersion drives exactly the declared closure for one version and
-- buildVersions prepares the complete scope per version in sequence, both
-- over the one invocation producer. Success requiring durability flushes
-- the native snapshot and waits for its durable revision before any
-- success is claimed. A matching warm snapshot hydrates with no source
-- bound; only genuine new work may require the registered source. A
-- targeted scope never attests complete unless the native scopes prove
-- it, and this builder runs no implicit sweep for targeted requirements.

local Errors = require("libs.errors.src.Errors")
local GameVersion = require("romdump.src.source.GameVersion")
local PlanValidation = require("romdump.src.build.plan.PlanValidation")
local ProductionPlan = require("romdump.src.build.ProductionPlan")
local ProductionSession = require("romdump.src.build.ProductionSession")

local CacheBuilder = {}

local SCOPES = {
  bootstrap = true,
  ["new-game-intro"] = true,
  ["field-planning"] = true,
  ["field-runtime"] = true,
  complete = true,
}

---@class CacheBuilder.Requirement
---@field scope string|nil closed scope word when the requirement names a milestone scope
---@field kind string|nil canonical job kind when the requirement names a job
---@field key string|nil canonical job key when the requirement names a job
---@field jobKey string|nil canonical kind:key identity when the requirement names a job
---@field ref table<string, unknown>|nil plan reference when the requirement names a job

local function requirementRef(kind, key)
  if key:match("^0[0-9]+$") ~= nil then
    return nil
  end
  return PlanValidation.requirementRef(kind, key)
end

---@param text string
---@return CacheBuilder.Requirement|nil entry
---@return Errors.Error|string|nil err
function CacheBuilder.parseRequirement(text)
  if type(text) ~= "string" or text == "" then
    return nil, Errors.new("INVALID_CACHE_REQUIREMENT", "cache requirement must be a non-empty string", {})
  end
  if SCOPES[text] then
    return { scope = text }
  end
  if text:find("%s") ~= nil then
    return nil, Errors.new("INVALID_CACHE_REQUIREMENT", "unknown cache requirement: " .. text, { requirement = text })
  end
  local kind, key = text:match("^([^:]+):(.+)$")
  if kind == nil then
    return nil, Errors.new("INVALID_CACHE_REQUIREMENT", "unknown cache requirement: " .. text, { requirement = text })
  end
  if key:match("^0[0-9]+$") ~= nil then
    return nil, Errors.new("INVALID_CACHE_REQUIREMENT", "unknown cache requirement: " .. text, { requirement = text })
  end
  local ref = requirementRef(kind, key)
  if ref == nil then
    return nil, Errors.new("INVALID_CACHE_REQUIREMENT", "unknown cache requirement: " .. text, { requirement = text })
  end
  return { kind = kind, key = key, jobKey = kind .. ":" .. key, ref = ref }
end

---@param requirements string[]
---@return string[]|nil ordered
---@return CacheBuilder.Requirement[]|nil parsed
---@return Errors.Error|string|nil err
local function parseRequirements(requirements)
  if type(requirements) ~= "table" or #requirements == 0 then
    return nil, nil, Errors.new("INVALID_CACHE_REQUIREMENT", "preparation requires at least one requirement", {})
  end
  local seen, ordered, parsed = {}, {}, {}
  for _, text in ipairs(requirements) do
    local entry, err = CacheBuilder.parseRequirement(text)
    if entry == nil then
      return nil, nil, err
    end
    if not seen[text] then
      seen[text] = true
      ordered[#ordered + 1] = text
      parsed[#parsed + 1] = entry
    end
  end
  return ordered, parsed, nil
end

---@param versionId string
---@return Errors.Error|string|nil err
local function checkVersion(versionId)
  if type(versionId) ~= "string" or GameVersion.VERSIONS[versionId] == nil then
    return Errors.new("UNSUPPORTED_VERSION", "unsupported version: " .. tostring(versionId), { versionId = versionId })
  end
  return nil
end

---@param rebuild string[]|nil
---@param parsed CacheBuilder.Requirement[]
---@param ordered string[]
---@param dev boolean|nil
---@return CacheBuilder.Requirement[]|nil jobs
---@return Errors.Error|string|nil err
local function checkRebuild(rebuild, parsed, ordered, dev)
  if rebuild == nil or #rebuild == 0 then
    return {}
  end
  if dev ~= true then
    return nil, Errors.new("INVALID_REBUILD", "explicit rebuild requires development mode", {})
  end
  local exhaustive = false
  local required = {}
  for index, _ in ipairs(ordered) do
    local entry = parsed[index]
    if entry.scope == "complete" then
      exhaustive = true
    elseif entry.jobKey ~= nil then
      required[entry.jobKey] = true
    end
  end
  local jobs = {}
  local seenRebuild = {}
  for _, text in ipairs(rebuild) do
    local entry, err = CacheBuilder.parseRequirement(text)
    if entry == nil then
      return nil, err
    end
    if entry.scope ~= nil or entry.jobKey == nil then
      return nil, Errors.new("INVALID_REBUILD", "rebuild accepts only a canonical job: " .. text, { job = text })
    end
    local jobKey = assert(entry.jobKey, "parsed requirements are scopes or canonical jobs")
    if not exhaustive and not required[jobKey] then
      return nil, Errors.new("INVALID_REBUILD", "rebuild job is not in the requested scope: " .. text, { job = text })
    end
    if not seenRebuild[jobKey] then
      seenRebuild[jobKey] = true
      jobs[#jobs + 1] = entry
    end
  end
  return jobs
end

local COMPLETE_PUMP_DEADLINE_SECONDS = 7200

local function pumpUntil(coordinator, settled)
  local deadline = love.timer.getTime() + COMPLETE_PUMP_DEADLINE_SECONDS
  while true do
    coordinator:update(love.timer.getTime(), true)
    if settled() then
      return true
    end
    if coordinator:state() == "failed" then
      return false
    end
    if love.timer.getTime() >= deadline then
      return false
    end
    love.timer.sleep(0.001)
  end
end

-- Drive snapshot persistence to the revision current when the
-- requested scopes settled. A native flush deduplicates an in-flight
-- write by returning its older writing revision, so the return value
-- is never the target: after any earlier write settles below the
-- target, a fresh flush captures the target cut and the wait repeats
-- until that revision (or a later one) is durable.
---@param coordinator ProductionSession
---@return integer? target the durable revision proven, or nil on failure/timeout
local function driveDurable(coordinator)
  local initial = coordinator.session:snapshotStatus()
  if initial == nil then
    return nil
  end
  local target = initial.revision or 0
  if initial.durableRevision ~= nil and initial.durableRevision >= target then
    return target
  end
  coordinator.session:flush()
  local deadline = love.timer.getTime() + COMPLETE_PUMP_DEADLINE_SECONDS
  while true do
    coordinator:update(love.timer.getTime(), true)
    local snapshot = coordinator.session:snapshotStatus()
    if snapshot == nil or snapshot.state == "failed" then
      return nil
    end
    if snapshot.durableRevision ~= nil and snapshot.durableRevision >= target then
      return target
    end
    if snapshot.state == "dirty" then
      coordinator.session:flush()
    end
    if love.timer.getTime() >= deadline then
      return nil
    end
    love.timer.sleep(0.001)
  end
end

local function failureText(cause)
  if type(cause) == "table" then
    local text = cause.message or cause.code
    if text == nil then
      local nested = cause.error or cause.cause or cause.reason
      if type(nested) == "table" then
        text = nested.message or nested.code
      elseif nested ~= nil then
        text = nested
      end
    end
    if text ~= nil then
      return tostring(text)
    end
    return "production failure (no causal message)"
  end
  return tostring(cause)
end

local function refKeyOf(ref)
  local fields = {}
  for field in pairs(ref.selector or {}) do
    fields[#fields + 1] = field
  end
  table.sort(fields)
  local parts = { ref.family }
  for _, field in ipairs(fields) do
    parts[#parts + 1] = field .. "=" .. tostring(ref.selector[field])
  end
  return table.concat(parts, "|")
end

---@param coordinator ProductionSession
---@param parsed CacheBuilder.Requirement[]
---@param exhaustive boolean
---@param keepGoing boolean|nil keep sweeping past failures until the sweep settles
---@return table<string, unknown> outcome
local function driveRequirements(coordinator, parsed, exhaustive, keepGoing)
  local entries = {}
  local failures = {}
  local planned = 0
  local completeRequested = exhaustive
  local handles = {}
  for index, entry in ipairs(parsed) do
    if entry.scope == "complete" then
      completeRequested = true
      coordinator:enableSweep()
      entries[index] = { entry = entry, completeScope = true }
      planned = planned + 1
    elseif entry.scope ~= nil then
      local handle = coordinator:request("milestone", entry.scope, "required")
      entries[index] = { entry = entry, handle = handle }
      handles[#handles + 1] = { index = index, handle = handle }
      planned = planned + 1
    else
      local ref = assert(entry.ref, "parsed job requirements carry their plan reference")
      local handle = coordinator:request(ref.family, ref.selector, "required")
      entries[index] = { entry = entry, handle = handle }
      handles[#handles + 1] = { index = index, handle = handle }
      planned = planned + 1
    end
  end

  local function allHandlesTerminal()
    for _, slot in ipairs(handles) do
      local observation = coordinator:observe(slot.handle)
      if observation.state == "pending" then
        return false
      end
    end
    if completeRequested then
      if keepGoing then
        -- Keep-going: do not settle on the first failure. The sweep
        -- runs until every root has been attempted (or the native
        -- session settles terminally), so the report can list each
        -- failed job with its own cause in one run.
        if coordinator:state() == "failed" then
          return true
        end
        if coordinator:sweepFailure() ~= nil then
          return true
        end
        if not coordinator:sweepSettled() then
          return false
        end
      elseif coordinator:sweepFailure() ~= nil then
        -- A sweep failure settles the complete request with its cause
        -- even when the native scope never leaves pending (its root
        -- definition may never have submitted).
        return true
      end
      local status = coordinator.session:status()
      local complete = status ~= nil and status.scopes ~= nil and status.scopes.complete or nil
      if complete == nil or complete.state == "pending" then
        return false
      end
    end
    return true
  end

  pumpUntil(coordinator, function()
    return allHandlesTerminal()
  end)

  local successful, failed = 0, 0
  for index, slot in ipairs(entries) do
    if slot.completeScope then
      local status = coordinator.session:status()
      local complete = status ~= nil and status.scopes ~= nil and status.scopes.complete or nil
      local sweepFailure = coordinator:sweepFailure()
      if complete ~= nil and complete.state == "ready" and sweepFailure == nil then
        successful = successful + 1
        slot.ready = true
      else
        failed = failed + 1
        local failedRoots = coordinator:failedRoots()
        if #failedRoots > 0 then
          for _, failure in ipairs(failedRoots) do
            -- A job that failed because a dependency failed is reported
            -- through that dependency's own entry.
            if failure.cause == nil then
              failures[#failures + 1] = "complete: " .. refKeyOf(failure) .. ": " .. failureText(failure.failure)
            end
          end
        else
          local cause = sweepFailure or (complete ~= nil and complete.error or nil)
          failures[#failures + 1] = "complete: " .. failureText(cause or "complete scope did not become ready")
        end
      end
    elseif slot.handle ~= nil then
      local observation = coordinator:observe(slot.handle)
      if observation.state == "ready" then
        successful = successful + 1
        slot.ready = true
      else
        failed = failed + 1
        failures[#failures + 1] = failureText(observation.error or "requested work did not become ready")
      end
    end
    entries[index] = slot
  end
  local source = coordinator:sourceStatus()
  if failed > 0 and source ~= nil and source.error ~= nil then
    failures[#failures + 1] = "source: " .. failureText(source.error)
  end
  local status = coordinator.session:status()
  local completeState = status ~= nil and status.scopes ~= nil and status.scopes.complete or nil
  local completeReady = completeState ~= nil and completeState.state == "ready"
  return {
    planned = planned,
    successful = successful,
    failed = failed,
    failures = failures,
    complete = completeReady,
  }
end

---@param versionId string
---@param options table<string, unknown> { producer, receipt, requirements, rebuild?, allowCompileExclusions?, keepGoing?, dev?, log? }
---@return table<string, unknown>|nil report
---@return Errors.Error|string|nil err
function CacheBuilder.prepareVersion(versionId, options)
  options = options or {}
  local log = options.log or print
  local versionErr = checkVersion(versionId)
  if versionErr ~= nil then
    return nil, versionErr
  end
  if options.producer == nil or options.receipt == nil then
    return nil,
      Errors.new(
        "PRODUCER_RECEIPT_REQUIRED",
        "cache preparation requires the invocation producer and its frozen launch receipt",
        { versionId = versionId }
      )
  end
  local ordered, parsed, requirementsErr = parseRequirements(options.requirements)
  if ordered == nil or parsed == nil then
    return nil, requirementsErr
  end
  local rebuildJobs, rebuildErr = checkRebuild(options.rebuild, parsed, ordered, options.dev)
  if rebuildJobs == nil then
    return nil, rebuildErr
  end
  local exhaustive = false
  for _, entry in ipairs(parsed) do
    if entry.scope == "complete" then
      exhaustive = true
    end
  end

  local RomArchive = require("romdump.src.source.RomArchive")
  local binding, bindingError = RomArchive.sourceSelection(versionId)
  local restore
  if rebuildJobs ~= nil and #rebuildJobs > 0 then
    local plan = ProductionPlan.create(versionId)
    local omit, seen = {}, {}
    for _, entry in ipairs(rebuildJobs) do
      local ref = assert(entry.ref, "rebuild jobs carry their plan reference")
      for _, omitRef in ipairs(plan:forcedRebuildRefs(ref)) do
        local key = omitRef.family
        for field, value in pairs(omitRef.selector) do
          key = key .. "|" .. field .. "=" .. tostring(value)
        end
        if not seen[key] then
          seen[key] = true
          omit[#omit + 1] = omitRef
        end
      end
    end
    restore = { omit = omit }
  end

  local coordinator, coordinatorErr = ProductionSession.new({
    producer = options.producer,
    receipt = options.receipt,
    versionId = versionId,
    mode = "batch",
    binding = binding,
    bindingError = bindingError,
    restore = restore,
  })
  if coordinator == nil then
    return nil, coordinatorErr
  end

  local ok, outcomeOrCause = pcall(function()
    local active = pumpUntil(coordinator, function()
      return coordinator:identity() ~= nil
    end)
    local status = coordinator.session:status()
    if not active or (status ~= nil and status.state == "failed") then
      local cause = status ~= nil and status.error or nil
      Errors.raise("CACHE_PREPARATION_FAILED", "cache preparation session failed", {
        versionId = versionId,
        cause = failureText(cause or "native session did not activate"),
      })
    end
    local outcome = driveRequirements(coordinator, parsed, exhaustive, options.keepGoing == true)
    -- Durability is part of success: drive the flush until the
    -- revision current at settle time is durable. A failed write
    -- settles the wait immediately so the check below raises with
    -- the snapshot's causal error instead of pumping to the deadline.
    local revision = driveDurable(coordinator)
    local snapshot = coordinator.session:snapshotStatus()
    if revision == nil or snapshot == nil or snapshot.durableRevision == nil or snapshot.durableRevision < revision then
      Errors.raise("CACHE_PERSISTENCE_FAILED", "cache preparation snapshot was not persisted", {
        versionId = versionId,
        cause = failureText(snapshot ~= nil and snapshot.error or nil),
      })
    end
    outcome.sequence = revision
    outcome.native = coordinator.session:statistics()
    return outcome
  end)
  coordinator:close()
  if not ok then
    if Errors.is(outcomeOrCause) then
      return nil, outcomeOrCause
    end
    error(outcomeOrCause, 0)
  end
  local outcome = outcomeOrCause
  if outcome.failed > 0 and options.allowCompileExclusions ~= true then
    return nil,
      Errors.new("CACHE_PREPARATION_FAILED", "cache preparation failed", {
        versionId = versionId,
        failures = outcome.failures,
      })
  end
  local requestedReady = outcome.failed == 0
  local report = {
    requestedReady = requestedReady,
    complete = outcome.complete == true and requestedReady,
    sequence = outcome.sequence,
    exclusions = {},
    failures = outcome.failures,
    counts = {
      planned = outcome.planned,
      successful = outcome.successful,
      failed = outcome.failed,
      cancelled = 0,
      excluded = 0,
    },
    native = outcome.native,
  }
  if requestedReady and outcome.complete then
    log(string.format("build-cache: %s complete (%d jobs)", versionId, outcome.successful))
  elseif requestedReady then
    log(string.format("build-cache: %s prepared (%d jobs)", versionId, outcome.successful))
  end
  return report
end

---@param versionIds string[]
---@param options { producer?: unknown, receipt?: table<string, string>, allowCompileExclusions?: boolean, keepGoing?: boolean, dev?: boolean, log?: fun(line: string) }|nil
---@return table<string, unknown>|nil report, string|nil err
function CacheBuilder.buildVersions(versionIds, options)
  options = options or {}
  local log = options.log or print
  if #versionIds == 0 then
    log("build: no ready version to compile")
    return nil, "no ready version to compile"
  end
  if options.producer == nil or options.receipt == nil then
    return nil, "cache preparation requires the invocation producer and its frozen launch receipt"
  end
  local reports = {}
  local allOk = true
  for _, version in ipairs(versionIds) do
    local report, err = CacheBuilder.prepareVersion(version, {
      producer = options.producer,
      receipt = options.receipt,
      requirements = { "complete" },
      allowCompileExclusions = options.allowCompileExclusions,
      keepGoing = options.keepGoing,
      dev = options.dev,
      log = log,
    })
    if report == nil then
      allOk = false
      log("build-cache: " .. version .. " failed: " .. Errors.format(err))
    else
      reports[#reports + 1] = report
      if report.complete ~= true then
        allOk = false
      end
    end
  end
  if not allOk then
    return nil, "cache preparation failed"
  end
  return { published = true, complete = true, exclusionCount = 0, versions = reports }
end

return CacheBuilder
