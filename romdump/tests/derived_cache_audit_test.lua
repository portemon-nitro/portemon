-- The generation audit proves one exact generation usable: every job in the
-- complete canonical inventory must carry a committed artifact fact for that
-- generation and pass its family validator. Markers alone prove nothing,
-- expected membership is never inferred from published entries, and the
-- full-build attestation is published only after the audit passes, so it is
-- never consulted here. The walk is read-only.

local Assert = require("tests.support.Assert")
local ArtifactJobs = require("romdump.src.build.ArtifactJobs")
local ArtifactState = require("romdump.src.build.ArtifactState")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local DerivedCacheAudit = require("romdump.src.DerivedCacheAudit")
local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
local FieldCameraCache = require("libs.assets.src.field.FieldCameraCache")
local FieldCellCache = require("libs.assets.src.field.FieldCellCache")
local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
local FieldMessageFixture = require("tests.support.FieldMessageFixture")
local ItemCache = require("libs.assets.src.ItemCache")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local MonCache = require("libs.assets.src.MonCache")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local NativeGxFormat = require("libs.assets.src.model.NativeGxFormat")
local RuntimeReadyGeometryFixture = require("tests.support.RuntimeReadyGeometryFixture")

local T = {}

local IDENTITY = {
  versionId = "heartgold",
  generationId = "current-generation",
  producerId = "audit-producer",
}

-- The smallest well-formed inventory the walk accepts: no cells, no maps,
-- no members, no banks, no pages, so the first global job decides.
local function minimalPlans()
  return {
    indexBundle = { index = { matrices = {} } },
    scriptPlan = { generationKey = string.rep("e", 40), members = {}, resources = {} },
    messageBankIds = {},
    audioBankIds = {},
    scriptMemberIds = {},
    iconPageIds = {},
    portraitPageIds = {},
    mapDataIds = {},
    mapIds = {},
  }
end

local function newFacts(identity)
  return ArtifactState.new((identity or IDENTITY).generationId)
end

local function commitFact(facts, kind, key, marker)
  ArtifactState.commitFact(facts, {
    kind = kind,
    key = key,
    marker = marker or ("marker-" .. kind .. "-" .. key),
    dependencies = {},
    ownedRoots = {},
    sharedPaths = {},
    files = {},
  })
end

-- Completion markers without committed facts never read as usable, no matter
-- how many families left them behind.
local function publishedMarkers()
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  for _, path in ipairs({
    FieldActorCache.markerPath(),
    FieldCameraCache.markerPath(),
    FieldCellCache.indexMarkerPath(),
    MonCache.markerPath(),
    ItemCache.markerPath(),
    FieldMapDataCache.spawnIndexMarkerPath(),
  }) do
    cache:write(path, "complete")
  end
  cache:writeLua(MapAssetCache.worldPath(), { maps = { { id = 7 } } })
  return cache
end

local function snapshot(backend)
  local copy = {}
  for path, data in pairs(backend.files) do
    copy[path] = data
  end
  return copy
end

function T.availability_requires_an_identity_and_an_inventory()
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  Assert.isFalse(pcall(DerivedCacheAudit.isAvailable, cache))
  Assert.isFalse(pcall(DerivedCacheAudit.isAvailable, cache, newFacts(), IDENTITY))
end

-- Without any committed fact the walk refuses the first canonical job and
-- writes nothing.
function T.an_empty_cache_is_unavailable_and_names_its_first_job()
  local backend = FakeCache.new()
  local cache = CacheFs.forVersion("heartgold", backend)
  local before = snapshot(backend)
  local available, reason = DerivedCacheAudit.isAvailable(cache, newFacts(), IDENTITY, minimalPlans())
  Assert.isFalse(available)
  Assert.isTrue(
    reason ~= nil and reason:find("actors:global", 1, true) ~= nil,
    "the failure names the first exact job, got: " .. tostring(reason)
  )
  Assert.deepEqual(snapshot(backend), before, "a read-only audit performs no writes")
end

function T.markers_alone_never_prove_usability()
  local cache = publishedMarkers()
  local available, reason = DerivedCacheAudit.isAvailable(cache, newFacts(), IDENTITY, minimalPlans())
  Assert.isFalse(available, "markers without committed facts must not read usable")
  Assert.isTrue(reason ~= nil and reason ~= "", "a refused proof names its cause")
end

-- A malformed inventory is unavailable data, not a programming fault that
-- escapes the read-only boundary.
function T.a_malformed_inventory_is_unavailable()
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  local available, reason = DerivedCacheAudit.isAvailable(cache, newFacts(), IDENTITY, {})
  Assert.isFalse(available)
  Assert.isTrue(reason ~= nil and reason ~= "", "a refused proof names its cause")
end

-- A declared leaf without a committed fact refuses that exact leaf and writes
-- nothing; a present-but-rejected payload still refuses the same leaf; a fully
-- committed and validated inventory passes even with a mismatching attestation
-- on disk, which the walk never consults.
function T.a_missing_declared_leaf_is_unavailable_read_only_and_repairable()
  local generationId = "leaf-repair-generation"
  local identity = { versionId = "heartgold", generationId = generationId, producerId = "audit-producer" }
  local facts = newFacts(identity)
  local plans = minimalPlans()
  plans.messageBankIds = { 4 }
  local jobs = assert(ArtifactJobs.completeJobs(plans))
  local target = assert(jobs[#jobs], "the canonical inventory has a last declared leaf")
  local backend = FakeCache.new()
  local cache = CacheFs.forVersion("heartgold", backend)
  for _, job in ipairs(jobs) do
    if job.jobKey ~= target.jobKey then
      commitFact(facts, job.kind, job.key)
    end
  end
  local realValidate = ArtifactJobs.validate
  local function withValidator(stub, fn)
    ArtifactJobs.validate = stub
    local ok, first, second = pcall(fn)
    ArtifactJobs.validate = realValidate
    if not ok then
      error(first, 0)
    end
    return first, second
  end
  local before = snapshot(backend)
  local available, reason = withValidator(function()
    return true
  end, function()
    return DerivedCacheAudit.isAvailable(cache, facts, identity, plans)
  end)
  Assert.isFalse(available)
  Assert.isTrue(
    reason ~= nil and reason:find(target.jobKey, 1, true) ~= nil,
    "the refusal names the missing leaf, got: " .. tostring(reason)
  )
  Assert.deepEqual(snapshot(backend), before, "a read-only audit performs no writes")

  commitFact(facts, target.kind, target.key)
  local stillUnavailable, payloadReason = withValidator(function(_, _, kind, key)
    if kind == target.kind and key == target.key then
      return false
    end
    return true
  end, function()
    return DerivedCacheAudit.isAvailable(cache, facts, identity, plans)
  end)
  Assert.isFalse(stillUnavailable)
  Assert.isTrue(
    payloadReason ~= nil and payloadReason:find(target.jobKey, 1, true) ~= nil,
    "the refusal names the invalid leaf, got: " .. tostring(payloadReason)
  )
  local accepted = withValidator(function()
    return true
  end, function()
    return DerivedCacheAudit.isAvailable(cache, facts, identity, plans)
  end)
  Assert.isTrue(accepted, "a fully committed and validated inventory is usable")
end

-- The explicit audit stays deeper than ordinary reuse: every fact is current
-- so ordinary reuse would trust each job, yet one unusable payload still fails
-- the diagnostic without repairing anything.
function T.a_committed_fact_with_an_unusable_payload_still_fails_the_explicit_audit()
  local generationId = "trusted-but-damaged-generation"
  local identity = { versionId = "heartgold", generationId = generationId, producerId = "audit-producer" }
  local facts = newFacts(identity)
  local plans = minimalPlans()
  local jobs = assert(ArtifactJobs.completeJobs(plans))
  local target = assert(jobs[1], "the canonical inventory is never empty")
  local backend = FakeCache.new()
  local cache = CacheFs.forVersion("heartgold", backend)
  for _, job in ipairs(jobs) do
    commitFact(facts, job.kind, job.key)
  end
  local realValidate = ArtifactJobs.validate
  ArtifactJobs.validate = function(_, _, kind, key)
    if kind == target.kind and key == target.key then
      return false
    end
    return true
  end
  local before = snapshot(backend)
  local ok, available, reason = pcall(DerivedCacheAudit.isAvailable, cache, facts, identity, plans)
  ArtifactJobs.validate = realValidate
  Assert.isTrue(ok, "the explicit audit resolves: " .. tostring(available))
  Assert.isFalse(available, "the explicit audit still detects the damaged payload")
  Assert.isTrue(
    reason ~= nil and reason:find(target.jobKey, 1, true) ~= nil,
    "the refusal names the damaged leaf, got: " .. tostring(reason)
  )
  Assert.deepEqual(snapshot(backend), before, "a read-only audit performs no writes")
end

-- The explicit audit validates real published payload semantics, not just
-- facts: a message bank that is missing or unreadable behind a committed fact
-- fails the walk until its exact payload is restored.
function T.a_corrupt_real_payload_fails_the_explicit_audit()
  local generationId = "real-payload-generation"
  local identity = { versionId = "heartgold", generationId = generationId, producerId = "audit-producer" }
  local facts = newFacts(identity)
  local plans = minimalPlans()
  plans.messageBankIds = { 4 }
  local jobs = assert(ArtifactJobs.completeJobs(plans))
  local target
  for _, job in ipairs(jobs) do
    if job.kind == "message-bank" and job.key == "4" then
      target = job
    end
  end
  assert(target, "the canonical inventory carries the demanded bank")
  local backend = FakeCache.new()
  local cache = CacheFs.forVersion("heartgold", backend)
  for _, job in ipairs(jobs) do
    commitFact(facts, job.kind, job.key)
  end
  local realValidate = ArtifactJobs.validate
  local function audit()
    ArtifactJobs.validate = function(cacheFs, factMap, kind, key, sessionPlans, expectedIdentity)
      if kind == target.kind and key == target.key then
        return realValidate(cacheFs, factMap, kind, key, sessionPlans, expectedIdentity)
      end
      return true
    end
    local ok, available, reason = pcall(DerivedCacheAudit.isAvailable, cache, facts, identity, plans)
    ArtifactJobs.validate = realValidate
    Assert.isTrue(ok, "the explicit audit resolves: " .. tostring(available))
    return available, reason
  end

  local available, reason = audit()
  Assert.isFalse(available, "a missing real payload fails the audit")
  Assert.isTrue(
    reason ~= nil and reason:find(target.jobKey, 1, true) ~= nil,
    "the refusal names the missing payload, got: " .. tostring(reason)
  )

  cache:write(FieldMessageCache.bankPath(4), "return {")
  local corrupt, corruptReason = audit()
  Assert.isFalse(corrupt, "a corrupt real payload fails the audit")
  Assert.isTrue(
    corruptReason ~= nil and corruptReason:find(target.jobKey, 1, true) ~= nil,
    "the refusal names the corrupt payload, got: " .. tostring(corruptReason)
  )

  FieldMessageFixture.write(cache, 4, { { FieldMessageFixture.glyph(0x0141, "first"), FieldMessageFixture.eos() } })
  local restored = audit()
  Assert.isTrue(restored, "the restored real payload makes the job usable")
end

-- The supplemental binary pass is deliberately narrow: it validates the
-- three native families, treats an ordinary missing/unreadable result as a
-- failure, and never reads unrelated scripts or PCM already covered by the
-- authoritative family walk.
function T.binary_validation_filters_before_reading_and_honors_false_results()
  local facts = newFacts()
  local plans = minimalPlans()
  for _, job in ipairs(assert(ArtifactJobs.completeJobs(plans))) do
    commitFact(facts, job.kind, job.key)
  end
  local valid = assert(love.data.newByteData(RasterImageFormat.encode(1, 1, string.char(255, 0, 0, 255))))
  local reads = {}
  local cache = {
    loadLua = function() end,
    getDirectoryItems = function()
      return { "valid.g4im", "missing.g4tx", "unrelated.lua" }
    end,
    getInfo = function(_, path)
      return { type = "file" }
    end,
    resolveAsset = function(_, path)
      return { method = path == "missing.g4tx" and 8 or 0 }
    end,
    readData = function(_, path)
      reads[#reads + 1] = path
      if path == "unrelated.lua" then
        error("the supplemental binary pass must not read unrelated payloads", 0)
      end
      if path == "missing.g4tx" then
        return nil
      end
      return valid
    end,
  }
  local realValidate = ArtifactJobs.validate
  ArtifactJobs.validate = function()
    return true
  end
  local ok, available, reason = pcall(DerivedCacheAudit.isAvailable, cache, facts, IDENTITY, plans)
  ArtifactJobs.validate = realValidate
  Assert.isTrue(ok, "the explicit audit resolves a normal validation failure: " .. tostring(available))
  Assert.isFalse(available, "a listed but unreadable binary member fails the audit")
  Assert.isTrue(
    reason ~= nil and reason:find("missing.g4tx", 1, true) ~= nil,
    "the refusal names the missing binary member: " .. tostring(reason)
  )
  Assert.deepEqual(reads, { "valid.g4im", "missing.g4tx" }, "only relevant binary members are read")
end

-- The explicit audit applies the same semantic geometry checks as producer
-- and selected-source preparation, names the offending member, and still
-- leaves unrelated payloads untouched.
function T.binary_validation_rejects_invalid_prepared_geometry_without_reading_unrelated_members()
  local facts = newFacts()
  local plans = minimalPlans()
  for _, job in ipairs(assert(ArtifactJobs.completeJobs(plans))) do
    commitFact(facts, job.kind, job.key)
  end
  local packets = RuntimeReadyGeometryFixture.dynamic()
  local draws = {}
  local bounds = { "minX", "maxX", "minY", "maxY", "minZ", "maxZ", "centerX", "centerY", "centerZ" }
  for index, packet in ipairs(packets.draws) do
    local draw = {}
    for key, value in pairs(packet) do
      draw[key] = value
    end
    draw.indexWidth = packet.indexType == "uint16" and 2 or 4
    draws[index] = draw
  end
  local encoded = NativeGxFormat.encode({ draws = draws })
  RuntimeReadyGeometryFixture.release(packets)
  local vertexOffset = NativeGxFormat.HEADER_SIZE + NativeGxFormat.DRAW_RECORD_SIZE * #draws
  encoded = encoded:sub(1, vertexOffset + 48) .. string.char(0, 0, 64, 64) .. encoded:sub(vertexOffset + 53)
  local payload = assert(love.data.newByteData(encoded))
  local geometryOk, geometryFailure = pcall(NativeGxFormat.view, payload)
  Assert.isFalse(
    geometryOk,
    "the malformed geometry fixture is rejected before the audit: " .. tostring(geometryFailure)
  )
  local reads = {}
  local cache = {
    loadLua = function() end,
    getDirectoryItems = function()
      return { "bad.g4gx", "unrelated.lua" }
    end,
    getInfo = function()
      return { type = "file" }
    end,
    resolveAsset = function()
      return { method = 0 }
    end,
    readData = function(_, path)
      reads[#reads + 1] = path
      if path == "unrelated.lua" then
        error("unrelated payload read", 0)
      end
      return payload
    end,
  }
  local realValidate = ArtifactJobs.validate
  ArtifactJobs.validate = function()
    return true
  end
  local ok, available, reason = pcall(DerivedCacheAudit.isAvailable, cache, facts, IDENTITY, plans)
  ArtifactJobs.validate = realValidate
  Assert.isTrue(ok, "the audit resolves invalid geometry as unavailable: " .. tostring(available))
  Assert.isFalse(available, "invalid prepared geometry fails the explicit audit")
  Assert.isTrue(
    reason ~= nil and reason:find("bad.g4gx", 1, true) ~= nil and reason:find("color source", 1, true) ~= nil,
    "the refusal names both the member and semantic failure: " .. tostring(reason)
  )
  Assert.deepEqual(reads, { "bad.g4gx" }, "the supplemental pass reads only the native member")
end

return { tests = T }
