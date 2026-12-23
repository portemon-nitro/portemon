-- Explicit-audit contract for DerivedCacheAudit: against a real native
-- session with no discovered inventory the audit fails without requesting
-- work or writing anything, and against a controlled synthetic session
-- boundary a missing fact and a malformed binary payload each fail the
-- proof with the same no-request/no-write discipline. The synthetic
-- boundary fakes only the audit's declared inputs (session lookups and
-- the resident reader); composition through the real session is proven
-- by the first two tests.

local Assert = require("tests.support.Assert")

local T = {}

local function receipt(runtime)
  return {
    luaDigest = "d" .. string.rep("e", 64),
    assetContractSourceDigest = runtime.info().assetContractSourceDigest,
  }
end

local function awaitIdentity(coordinator)
  local deadline = love.timer.getTime() + 30
  while true do
    coordinator:update(love.timer.getTime(), false)
    local identity = coordinator:identity()
    if identity ~= nil and identity.generationId ~= nil then
      return identity
    end
    Assert.isTrue(love.timer.getTime() < deadline, "native profile activation must settle")
    love.timer.sleep(0.001)
  end
end

local function awaitReader(coordinator)
  local deadline = love.timer.getTime() + 30
  while true do
    coordinator:update(love.timer.getTime(), false)
    local reader = coordinator:reader()
    if reader ~= nil then
      return reader
    end
    Assert.isTrue(love.timer.getTime() < deadline, "the native store must become readable")
    love.timer.sleep(0.001)
  end
end

function T.audit_missing_discovery_fails_without_requests_or_writes()
  local DerivedCacheAudit = require("romdump.src.DerivedCacheAudit")
  local ProductionSession = require("romdump.src.build.ProductionSession")
  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local ok, err = pcall(function()
    local coordinator = assert(ProductionSession.new({
      producer = producer,
      receipt = receipt(runtime),
      versionId = "heartgold",
      mode = "batch",
      binding = nil,
      readOnly = true,
    }))
    local identity = awaitIdentity(coordinator)
    local reader = awaitReader(coordinator)
    local before = coordinator.session:snapshotStatus()
    local beforeStats = coordinator.session:statistics()
    local available, reason = DerivedCacheAudit.isAvailable(reader, coordinator.session, identity, coordinator.plan)
    Assert.equal(available, false, "an undiscovered inventory cannot be audited as available")
    Assert.isTrue(
      tostring(reason):find("missing", 1, true) ~= nil,
      "the audit names the missing discovery: " .. tostring(reason)
    )
    local after = coordinator.session:snapshotStatus()
    Assert.equal(after.revision, before.revision, "the audit advances no snapshot revision")
    Assert.equal(after.durableRevision, before.durableRevision, "the audit persists nothing")
    local afterStats = coordinator.session:statistics()
    Assert.equal(afterStats.queuedJobs, beforeStats.queuedJobs, "the audit queues no work")
    Assert.equal(afterStats.committedJobs, beforeStats.committedJobs, "the audit commits no work")
    coordinator:close()
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

function T.audit_identity_mismatch_fails_without_mutation()
  local DerivedCacheAudit = require("romdump.src.DerivedCacheAudit")
  local ProductionSession = require("romdump.src.build.ProductionSession")
  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local ok, err = pcall(function()
    local coordinator = assert(ProductionSession.new({
      producer = producer,
      receipt = receipt(runtime),
      versionId = "heartgold",
      mode = "batch",
      binding = nil,
      readOnly = true,
    }))
    awaitIdentity(coordinator)
    local reader = awaitReader(coordinator)
    local before = coordinator.session:snapshotStatus()
    local available, reason = DerivedCacheAudit.isAvailable(reader, coordinator.session, {
      generationId = "g:" .. string.rep("0", 64),
    }, coordinator.plan)
    Assert.equal(available, false, "a foreign generation identity must not audit as available")
    Assert.isTrue(
      tostring(reason):find("identity", 1, true) ~= nil,
      "the audit names the identity mismatch: " .. tostring(reason)
    )
    local after = coordinator.session:snapshotStatus()
    Assert.equal(after.revision, before.revision, "a rejected audit advances no snapshot revision")
    Assert.equal(after.durableRevision, before.durableRevision, "a rejected audit persists nothing")
    coordinator:close()
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

local function syntheticBoundary(lookupState, files)
  local calls = {}
  local session = {}
  function session:status()
    calls[#calls + 1] = "status"
    return { identity = { generationId = "g:synthetic" } }
  end
  function session:lookup(_)
    calls[#calls + 1] = "lookup"
    if lookupState == "ready" then
      return { state = "ready", fact = { paths = {}, depends = {} } }
    end
    return { state = "absent" }
  end
  local plan = {}
  function plan:scopes()
    return { complete = { { family = "script-summary", selector = {} } } }
  end
  function plan:validate(_, _)
    return true
  end
  local cacheFs = {}
  function cacheFs:getDirectoryItems(_)
    local names = {}
    for name in pairs(files) do
      names[#names + 1] = name
    end
    return names
  end
  function cacheFs:getInfo(_)
    return { type = "file" }
  end
  function cacheFs:resolveAsset(path)
    if files[path] ~= nil then
      return { method = 0 }
    end
    return nil
  end
  function cacheFs:readData(path)
    return love.filesystem.newFileData(files[path], path)
  end
  function cacheFs:loadLua(_)
    return nil
  end
  return session, cacheFs, plan, calls
end

function T.audit_missing_fact_fails_closed_at_the_synthetic_boundary()
  local DerivedCacheAudit = require("romdump.src.DerivedCacheAudit")
  local session, cacheFs, plan, calls = syntheticBoundary("absent", {})
  local available, reason = DerivedCacheAudit.isAvailable(cacheFs, session, { generationId = "g:synthetic" }, plan)
  Assert.equal(available, false, "a missing committed fact must fail the audit")
  Assert.isTrue(
    tostring(reason):find("no committed native fact", 1, true) ~= nil,
    "the audit names the missing fact: " .. tostring(reason)
  )
  for _, call in ipairs(calls) do
    Assert.isTrue(
      call == "status" or call == "lookup",
      "the audit only reads session state at its boundary, never requests or writes: " .. call
    )
  end
end

function T.audit_malformed_binary_payload_fails_the_proof()
  local DerivedCacheAudit = require("romdump.src.DerivedCacheAudit")
  local session, cacheFs, plan, calls = syntheticBoundary("ready", { ["bad.g4im"] = "not a raster payload" })
  local available, reason = DerivedCacheAudit.isAvailable(cacheFs, session, { generationId = "g:synthetic" }, plan)
  Assert.equal(available, false, "a malformed generated payload must fail the audit")
  Assert.isTrue(
    tostring(reason):find("binary", 1, true) ~= nil,
    "the audit names the binary validation failure: " .. tostring(reason)
  )
  for _, call in ipairs(calls) do
    Assert.isTrue(
      call == "status" or call == "lookup",
      "the audit only reads session state at its boundary, never requests or writes: " .. call
    )
  end
end

return { tests = T }
