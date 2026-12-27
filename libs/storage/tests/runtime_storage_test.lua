-- Real native producer and resident-reader composition over synthetic values.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local ResidentCache = require("libs.storage.src.ResidentCache")
local Schema = require("libs.script.src.Schema")

local runtimeModule
local profile
local literal
local T = {}

function T.profile_input_rejects_unknown_fields_and_contract_digest_mismatch()
  local runtime = runtimeModule()
  local producer = runtime.newProducer()
  local bytes = "profile validation fixture"
  local value = literal({ valid = true })

  local extraProfileField = profile(runtime, "d" .. string.rep("1", 64), bytes, value)
  extraProfileField.unexpected = true
  local ok = pcall(function()
    return producer:select(extraProfileField, nil, "interactive")
  end)
  Assert.isTrue(not ok, "profile decoding rejects unknown top-level fields")

  local extraContractField = profile(runtime, "d" .. string.rep("1", 64), bytes, value)
  extraContractField.assetContract.unexpected = true
  ok = pcall(function()
    return producer:select(extraContractField, nil, "interactive")
  end)
  Assert.isTrue(not ok, "profile decoding rejects unknown asset contract fields")

  local mismatchedContractDigest = profile(runtime, "d" .. string.rep("1", 64), bytes, value)
  mismatchedContractDigest.assetContract.sourceDigest = string.rep("0", 64)
  ok = pcall(function()
    return producer:select(mismatchedContractDigest, nil, "interactive")
  end)
  Assert.isTrue(not ok, "profile validation rejects a different compiled asset contract digest")

  local extraFamilyField = profile(runtime, "d" .. string.rep("1", 64), bytes, value)
  extraFamilyField.families[1].unexpected = true
  ok = pcall(function()
    return producer:select(extraFamilyField, nil, "interactive")
  end)
  Assert.isTrue(not ok, "profile decoding rejects unknown family fields")

  producer:shutdown()
end

function T.profile_input_rejects_mixed_structural_keys()
  local runtime = runtimeModule()
  local producer = runtime.newProducer()
  local mixedDefinitions = profile(runtime, "d" .. string.rep("1", 64), "mixed keys", literal({}))
  mixedDefinitions.assetContract.definitions = { [1] = "unexpected", revision = 23 }
  local ok = pcall(function()
    return producer:select(mixedDefinitions, nil, "interactive")
  end)
  Assert.isTrue(not ok, "profile decoding rejects mixed structural keys")
  producer:shutdown()
end

function T.byte_source_rejects_extra_fields()
  local runtime = runtimeModule()
  local producer = runtime.newProducer()
  local extraByteSource = profile(runtime, "d" .. string.rep("1", 64), "extra source field", literal({}))
  extraByteSource.families[1].sources = {
    bytes = "retained bytes",
    unexpected = "not a declared source",
  }
  local ok = pcall(function()
    return producer:select(extraByteSource, nil, "interactive")
  end)
  Assert.isTrue(not ok, "byte source decoding rejects extra source fields")
  producer:shutdown()
end

runtimeModule = function()
  local runtime = require("portemon.runtime")
  Assert.isTrue(type(runtime.newProducer) == "function", "the embedded runtime must expose the native producer factory")
  return runtime
end

profile = function(runtime, luaDigest, bytes, literalValue, names)
  names = names or {}
  return {
    versionId = names.versionId or "runtime-storage-test",
    romSha1 = string.rep("a", 40),
    luaDigest = luaDigest,
    assetContract = {
      revision = DerivedAssetContract.revision,
      scriptApi = Schema.API_VERSION,
      sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
      definitions = NativeAssetContract,
    },
    families = {
      {
        name = names.bytesFamily or "fixture.bytes",
        operation = "emit.bytes",
        sources = { bytes = bytes },
        parameters = {},
        outputs = {
          file = { kind = "file", path = names.bytesPath or "data/generated/runtime-storage/bytes.bin" },
        },
        size = "normal",
      },
      {
        name = names.recordFamily or "fixture.record",
        operation = "emit.lua_data",
        sources = {},
        parameters = { value = literalValue },
        outputs = {
          file = { kind = "file", path = names.recordPath or "data/generated/runtime-storage/record.lua" },
        },
        size = "normal",
      },
    },
  }
end

local function ref(family)
  return { family = family, selector = {} }
end

local function job(family)
  return { family = family, selector = {}, depends = {} }
end

local function awaitReady(session, ticket)
  local deadline = love.timer.getTime() + 15
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      Assert.equal(observation.state, "ready", "synthetic emission must finish successfully")
      return observation
    end
    Assert.isTrue(love.timer.getTime() < deadline, "native emission must finish within the bounded test window")
    love.timer.sleep(0.001)
  end
end

local function awaitActive(session)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = session:status()
    if status.state == "active" then
      return status
    end
    Assert.isTrue(status.state ~= "failed", "snapshot hydration must succeed: " .. tostring(status.error))
    Assert.isTrue(love.timer.getTime() < deadline, "snapshot hydration must finish within the bounded test window")
    love.timer.sleep(0.001)
  end
end

function T.invalid_restore_does_not_replace_active_session()
  local runtime = runtimeModule()
  local producer = runtime.newProducer()
  local current = producer:select(profile(runtime, "d" .. string.rep("a", 64), "current", literal({})), nil, "interactive")
  awaitActive(current)

  local ok = pcall(function()
    producer:select(profile(runtime, "d" .. string.rep("b", 64), "replacement", literal({})), nil, "interactive", {
      omit = { { family = "unknown.family", selector = {} } },
    })
  end)
  Assert.isTrue(not ok, "invalid restore references are rejected")
  Assert.equal(current:status().state, "active", "invalid restore leaves the selected session active")

  producer:shutdown()
end

function T.binding_rejects_unknown_fields_without_replacing_selection()
  local runtime = runtimeModule()
  local producer = runtime.newProducer()
  local current = producer:select(
    profile(runtime, "d" .. string.rep("a", 64), "current", literal({})),
    nil,
    "interactive",
    nil
  )
  awaitActive(current)

  local ok, bindingError = pcall(function()
    return producer:select(
      profile(runtime, "d" .. string.rep("b", 64), "replacement", literal({})),
      {
        kind = "external_path",
        path = love.filesystem.getSaveDirectory() .. "/source-a.nds",
        zipEntry = false,
        unexpected = true,
      },
      "interactive",
      nil
    )
  end)
  Assert.isTrue(
    not ok
      and type(bindingError) == "table"
      and bindingError.code == "INVALID_INPUT"
      and type(bindingError.message) == "string"
      and bindingError.message:match("external path binding has unknown or missing fields") ~= nil,
    "source binding decoding rejects the unknown field on an otherwise valid external binding"
  )

  Assert.equal(current:status().state, "active", "an invalid binding leaves the previous session active")
  local lookupOk = pcall(function()
    current:lookup(ref("fixture.bytes"))
  end)
  Assert.isTrue(lookupOk, "the previous session remains usable after binding rejection")
  producer:shutdown()
end

local function awaitDurable(session, targetRevision)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = session:snapshotStatus()
    if status.durableRevision ~= nil and status.durableRevision >= targetRevision then
      return status
    end
    Assert.isTrue(status.state ~= "failed", "snapshot persistence must succeed: " .. tostring(status.error))
    Assert.isTrue(love.timer.getTime() < deadline, "snapshot rotation must finish within the bounded test window")
    love.timer.sleep(0.001)
  end
end

literal = function(value)
  return value
end

local function produce(runtime, bytes, expected, expectedBytes)
  local luaDigest = "d" .. string.rep("1", 64)
  local producer = runtime.newProducer()
  local selected = producer:select(profile(runtime, luaDigest, bytes, literal(expected)), nil, "interactive")
  awaitActive(selected)
  local ticket = selected:request({
    roots = { ref("fixture.bytes"), ref("fixture.record") },
    jobs = { job("fixture.bytes"), job("fixture.record") },
  }, "required")
  awaitReady(selected, ticket)

  local nativeStore = selected:store()
  local resident = ResidentCache.fromNative(nativeStore)
  local cache = CacheFs.fromStore(resident)
  local byteData = assert(cache:readData("data/generated/runtime-storage/bytes.bin"))
  Assert.equal(byteData:getString(), expectedBytes or bytes, "emit.bytes preserves the supplied binary payload")
  local loaded = assert(cache:loadLua("data/generated/runtime-storage/record.lua"))
  Assert.deepEqual(loaded, expected, "emitted Lua data preserves mixed and sparse literal values")

  local bytesRef = assert(cache:resolveAsset("data/generated/runtime-storage/bytes.bin"))
  local repeatedBytesRef = assert(cache:resolveAsset("data/generated/runtime-storage/bytes.bin"))
  Assert.equal(bytesRef.method, 0, "small synthetic output uses STORE")
  Assert.isTrue(
    repeatedBytesRef.body == bytesRef.body,
    "repeated CacheFs resolution retains the canonical packed Data owner"
  )
  local recordRef = assert(cache:resolveAsset("data/generated/runtime-storage/record.lua"))
  local statistics = selected:statistics()
  Assert.equal(statistics.sourceBytes, 0, "synthetic byte emission acquires no source")
  Assert.equal(statistics.indexBytes, 0, "synthetic byte emission creates no source index")
  Assert.equal(statistics.preparedBytes, 0, "committed output leaves no prepared allocation")
  Assert.equal(statistics.activeLogicalBytes, 0, "STORE output retains no separate logical allocation")
  local expectedResidentBytes = recordRef.body:getSize()
  if bytesRef.body ~= bytes then
    expectedResidentBytes = expectedResidentBytes + bytesRef.body:getSize()
  end
  Assert.equal(
    statistics.residentPackedBytes,
    expectedResidentBytes,
    "resident accounting charges current-session packed capacities: expected "
      .. tostring(expectedResidentBytes)
      .. ", got "
      .. tostring(statistics.residentPackedBytes)
  )
  local channel = love.thread.newChannel()
  channel:push(bytesRef.body)
  local transferred = channel:pop()
  Assert.isTrue(transferred == bytesRef.body, "Channel transport retains the native Data owner")
  local materialized = assert(ResidentCache.readBlob(bytesRef))
  Assert.isTrue(materialized == bytesRef.body, "STORE materialization borrows its packed body")

  local identity = selected:status().identity
  local reused = producer:select(profile(runtime, luaDigest, bytesRef.body, literal(expected)), nil, "interactive")
  awaitActive(reused)
  local reusedTicket = reused:request({
    roots = { ref("fixture.bytes"), ref("fixture.record") },
    jobs = { job("fixture.bytes"), job("fixture.record") },
  }, "required")
  awaitReady(reused, reusedTicket)
  local reusedCache = CacheFs.fromStore(ResidentCache.fromNative(reused:store()))
  local reusedBytes = assert(reusedCache:resolveAsset("data/generated/runtime-storage/bytes.bin"))
  Assert.isTrue(
    reusedBytes.body == bytesRef.body,
    "same-invocation STORE input reuse preserves the original allocation identity"
  )
  Assert.equal(reused:status().identity.generationId, identity.generationId)
  local reusedStatistics = reused:statistics()
  Assert.equal(reusedStatistics.sourceBytes, 0)
  Assert.equal(reusedStatistics.activeLogicalBytes, 0)
  Assert.isTrue(
    reusedStatistics.residentPackedBytes <= statistics.residentPackedBytes,
    "same-invocation input reuse does not charge the shared packed allocation twice"
  )
  producer:shutdown()
  Assert.equal(
    transferred:getString(),
    expectedBytes or bytes,
    "issued Data stays readable after producer shutdown"
  )
  return identity, bytesRef.body, statistics
end

local function selectedIdentity(runtime, selectedProfile, binding)
  local producer = runtime.newProducer()
  local session = producer:select(selectedProfile, binding, "interactive")
  local identity = session:status().identity
  producer:shutdown()
  return identity
end

function T.native_emit_round_trips_values_through_the_resident_reader()
  local runtime = runtimeModule()
  local payload = "G4M2\0\1\0\255"
  local expected = {
    [0] = "zero",
    [7] = "sparse",
    schema = "synthetic",
    ["end"] = "reserved key",
    ["\1key"] = "\0\255\n",
    empty = {},
  }
  expected.large = {}
  for index = 1, 129 do
    expected.large[index] = index * 2
  end

  local identity, issuedBody, firstStatistics = produce(runtime, payload, expected)
  Assert.equal(identity.schema, 3, "the native session reports its detached generation identity")
  Assert.equal(identity.versionId, "runtime-storage-test")
  Assert.equal(identity.romSha1, string.rep("a", 40))
  Assert.isTrue(identity.producerId:match("^p:[0-9a-f]+$") ~= nil)
  Assert.isTrue(identity.generationId:match("^g:[0-9a-f]+$") ~= nil)
  local nextIdentity, nextBody, nextStatistics = produce(runtime, issuedBody, expected, payload)
  Assert.equal(nextIdentity.generationId, identity.generationId)
  Assert.isTrue(nextBody == issuedBody, "cross-invocation Data input reuse preserves its allocation owner")
  Assert.equal(nextStatistics.sourceBytes, 0)
  Assert.equal(nextStatistics.activeLogicalBytes, 0)
  Assert.isTrue(
    nextStatistics.residentPackedBytes <= firstStatistics.residentPackedBytes,
    "cross-invocation borrowed input keeps its original accounting charge"
  )
end

function T.lookup_returns_detached_committed_facts()
  local runtime = runtimeModule()
  local producer = runtime.newProducer()
  local bytesPath = "data/generated/runtime-storage/lookup/bytes.bin"
  local recordPath = "data/generated/runtime-storage/lookup/record.lua"
  local selected = producer:select(
    profile(runtime, "d" .. string.rep("7", 64), "lookup bytes", literal({ value = 7 }), {
      bytesPath = bytesPath,
      recordPath = recordPath,
    }),
    nil,
    "interactive"
  )
  awaitActive(selected)

  local bytesRef = ref("fixture.bytes")
  local absent = selected:lookup(bytesRef)
  Assert.equal(absent.state, "absent", "lookup reports missing jobs as absent")
  Assert.isTrue(absent.fact == nil, "absent jobs expose no fact")

  local ticket = selected:request({
    roots = { bytesRef, ref("fixture.record") },
    jobs = { job("fixture.bytes"), job("fixture.record") },
  }, "required")
  awaitReady(selected, ticket)

  local lookup = selected:lookup(bytesRef)
  Assert.equal(lookup.state, "ready", "committed jobs are immediately queryable")
  Assert.deepEqual(lookup.fact.depends, {}, "fact dependencies are detached from the resident job")
  Assert.deepEqual(lookup.fact.paths, { bytesPath }, "fact paths identify the committed outputs")
  Assert.isTrue(lookup.metadata == nil, "ordinary artifact facts have no discovery metadata")
  lookup.fact.paths[1] = "changed by caller"
  Assert.equal(
    selected:lookup(bytesRef).fact.paths[1],
    bytesPath,
    "mutating detached fact data does not change resident state"
  )

  producer:shutdown()
end

function T.retirement_returns_a_queryable_physical_barrier()
  local runtime = runtimeModule()
  local producer = runtime.newProducer()
  local selected = producer:select(
    profile(runtime, "d" .. string.rep("8", 64), "barrier bytes", literal({})),
    nil,
    "interactive"
  )
  awaitActive(selected)

  local ticket = selected:request({
    roots = { ref("fixture.bytes") },
    jobs = { job("fixture.bytes") },
  }, "required")
  awaitReady(selected, ticket)

  local barrier = selected:retire()
  Assert.isTrue(type(barrier) == "userdata", "retirement returns an opaque physical barrier")
  Assert.equal(selected:barrierStatus(barrier).state, "ready", "the source-free retired session is quiescent")
  Assert.isTrue(not pcall(function()
    selected:barrierStatus(1)
  end), "barrier queries reject forged numeric tokens")
  local quiescence = selected:quiesce()
  Assert.isTrue(type(quiescence) == "userdata", "quiesce remains available after retirement")
  Assert.equal(selected:barrierStatus(quiescence).state, "ready")

  producer:shutdown()
end

function T.source_failures_expose_typed_causes()
  local runtime = runtimeModule()
  local producer = runtime.newProducer()
  local selected = producer:select(profile(runtime, "d" .. string.rep("9", 64), "source bytes", literal({})), nil, "interactive")
  awaitActive(selected)

  local source = selected:checkBootSource()
  Assert.equal(source.state, "failed", "missing bound sources fail an explicit source check")
  Assert.isTrue(type(source.error) == "table", "source failure includes a structured native cause")
  Assert.isTrue(type(source.error.code) == "string", "native cause has a stable category")
  Assert.isTrue(type(source.error.message) == "string", "native cause has a human-readable message")
  Assert.isTrue(source.error.context == nil or type(source.error.context) == "string")

  producer:shutdown()
end

function T.profile_changes_refresh_identity_and_absent_lookup_stays_inert()
  local runtime = runtimeModule()
  local luaDigest = "d" .. string.rep("2", 64)
  local firstBytes = "first"
  local firstProducer = runtime.newProducer()
  local first =
    firstProducer:select(profile(runtime, luaDigest, firstBytes, literal({ value = 1 })), nil, "interactive")
  awaitActive(first)
  local firstIdentity = first:status().identity
  local before = first:statistics()
  local snapshotBefore = first:snapshotStatus()
  Assert.equal(first:lookup(ref("fixture.bytes")).state, "absent", "a valid absent lookup returns no fact")
  Assert.deepEqual(first:statistics(), before, "lookup does not enqueue work or change occupancy")
  Assert.deepEqual(first:snapshotStatus(), snapshotBefore, "lookup performs no snapshot write")

  local invalid = profile(runtime, "d" .. string.rep("3", 64), firstBytes, literal({ value = 2 }))
  invalid.families[2].operation = "unknown.operation"
  Assert.throws(function()
    firstProducer:select(invalid, nil, "interactive")
  end, "a rejected replacement profile leaves the selected session intact")
  Assert.deepEqual(first:status().identity, firstIdentity)

  local cases = {
    { "supplied bytes", profile(runtime, luaDigest, "changed", literal({ value = 1 })) },
    { "literal value", profile(runtime, luaDigest, firstBytes, literal({ value = 2 })) },
    {
      "output path",
      profile(runtime, luaDigest, firstBytes, literal({ value = 1 }), { bytesPath = "data/generated/other/bytes.bin" }),
    },
    {
      "recipe name",
      profile(runtime, luaDigest, firstBytes, literal({ value = 1 }), { bytesFamily = "fixture.renamed" }),
    },
    { "Lua digest", profile(runtime, "d" .. string.rep("4", 64), firstBytes, literal({ value = 1 })) },
  }
  for _, case in ipairs(cases) do
    local changedIdentity = selectedIdentity(runtime, case[2])
    Assert.isTrue(changedIdentity.producerId ~= firstIdentity.producerId, case[1] .. " changes producer identity")
    Assert.isTrue(changedIdentity.generationId ~= firstIdentity.generationId, case[1] .. " changes generation identity")
  end

  local saveDirectory = love.filesystem.getSaveDirectory()
  local bindingA = { kind = "external_path", path = saveDirectory .. "/source-a.nds", zipEntry = false }
  local bindingB = { kind = "external_path", path = saveDirectory .. "/relocated/source-b.nds", zipEntry = false }
  local relocatedA =
    selectedIdentity(runtime, profile(runtime, luaDigest, firstBytes, literal({ value = 1 })), bindingA)
  local relocatedB =
    selectedIdentity(runtime, profile(runtime, luaDigest, firstBytes, literal({ value = 1 })), bindingB)
  Assert.equal(relocatedA.producerId, relocatedB.producerId, "source relocation does not change producer identity")
  Assert.equal(
    relocatedA.generationId,
    relocatedB.generationId,
    "source relocation does not change generation identity"
  )

  first:retire()
  firstProducer:shutdown()
end

function T.complete_and_partial_snapshots_rehydrate_without_a_source()
  local runtime = runtimeModule()
  local payload = string.rep("compressible synthetic bytes\0", 512)
  local expected = { schema = "synthetic", values = { [0] = "zero", [5] = "sparse" } }
  local completeProfile =
    profile(runtime, "d" .. string.rep("5", 64), payload, literal(expected), { versionId = "runtime-storage-complete" })
  local roots = { ref("fixture.bytes"), ref("fixture.record") }
  local producer = runtime.newProducer()
  local session = producer:select(completeProfile, nil, "interactive")
  awaitActive(session)
  local ticket = session:request({ roots = roots, jobs = { job("fixture.bytes"), job("fixture.record") } }, "required")
  awaitReady(session, ticket)
  -- A same-profile snapshot from an earlier run restores already sealed;
  -- resealing conflicts natively, so seal only a not-yet-sealed session.
  if session:status().scopes.sealed ~= true then
    session:sealScopes({ milestones = {}, complete = roots })
  end
  local revision = session:flush()
  awaitDurable(session, revision)

  local resident = ResidentCache.fromNative(session:store())
  local cache = CacheFs.fromStore(resident)
  local packed = assert(cache:resolveAsset("data/generated/runtime-storage/bytes.bin"))
  local repeatedPacked = assert(cache:resolveAsset("data/generated/runtime-storage/bytes.bin"))
  Assert.equal(packed.method, 8, "large compressible output retains a compact DEFLATE body")
  Assert.isTrue(
    repeatedPacked.body == packed.body,
    "repeated CacheFs resolution retains the same compressed Data owner"
  )
  local channel = love.thread.newChannel()
  channel:push(packed.body)
  Assert.isTrue(channel:pop() == packed.body, "Channel transport retains the compressed Data owner")
  local logical = assert(ResidentCache.readBlob(packed))
  Assert.isTrue(logical ~= packed.body, "DEFLATE materialization owns independent logical bytes")
  Assert.equal(logical:getString(), payload)
  producer:shutdown()
  Assert.isTrue(packed.body:getSize() < packed.size, "the packed body remains compact after producer shutdown")
  Assert.equal(logical:getString(), payload, "issued logical Data remains readable after producer shutdown")
  logical:release()

  local warmProducer = runtime.newProducer()
  local warm = warmProducer:select(completeProfile, nil, "interactive")
  awaitActive(warm)
  Assert.equal(warm:status().scopes.complete.state, "ready", "a complete matching snapshot restores its full scope")
  Assert.equal(warm:checkBootSource().state, "not_needed", "a complete warm snapshot needs no source")
  Assert.equal(warm:statistics().sourceBytes, 0, "warm boot opens no source allocation")
  warmProducer:shutdown()

  local omittedProducer = runtime.newProducer()
  local omitted = omittedProducer:select(completeProfile, nil, "interactive", {
    omit = { ref("fixture.bytes") },
  })
  awaitActive(omitted)
  Assert.equal(omitted:lookup(ref("fixture.bytes")).state, "absent", "restore omission prunes the selected fact")
  Assert.equal(omitted:lookup(ref("fixture.record")).state, "ready", "unrelated restored facts remain available")
  omittedProducer:shutdown()

  local partialProfile =
    profile(runtime, "d" .. string.rep("6", 64), payload, literal(expected), { versionId = "runtime-storage-partial" })
  local partialProducer = runtime.newProducer()
  local partial = partialProducer:select(partialProfile, nil, "interactive")
  awaitActive(partial)
  local bytesRoot = ref("fixture.bytes")
  -- The record job is declared (a sealed scope root must be) but never demanded.
  local bytesTicket =
    partial:request({ roots = { bytesRoot }, jobs = { job("fixture.bytes"), job("fixture.record") } }, "required")
  awaitReady(partial, bytesTicket)
  if partial:status().scopes.sealed ~= true then
    partial:sealScopes({ milestones = {}, complete = roots })
  end
  local partialRevision = partial:flush()
  awaitDurable(partial, partialRevision)
  partialProducer:shutdown()

  local restoredProducer = runtime.newProducer()
  local restored = restoredProducer:select(partialProfile, nil, "interactive")
  awaitActive(restored)
  Assert.equal(restored:lookup(bytesRoot).state, "ready", "partial hydration retains its committed byte fact")
  Assert.equal(restored:lookup(ref("fixture.record")).state, "absent", "partial hydration installs no uncommitted fact")
  Assert.equal(restored:checkBootSource().state, "failed", "missing source fails an explicit partial boot check")
  Assert.equal(restored:statistics().sourceBytes, 0, "bytes-only emission does not allocate or invent a source")
  restoredProducer:shutdown()
end

local function detachedCopy(reference, overrides)
  local copy = {}
  for key, value in pairs(reference) do
    copy[key] = value
  end
  for key, value in pairs(overrides) do
    copy[key] = value
  end
  return copy
end

function T.stored_bodies_materialize_through_native_ownership()
  local runtime = runtimeModule()
  local smallPayload = "small stored payload"
  local largePayload = string.rep("compressible synthetic bytes\0", 512)
  local producer = runtime.newProducer()
  local selected = producer:select(
    profile(runtime, "d" .. string.rep("8", 64), smallPayload, literal({}), {
      bytesPath = "data/generated/runtime-storage/materialize/small.bin",
    }),
    nil,
    "interactive"
  )
  awaitActive(selected)
  local ticket = selected:request({
    roots = { ref("fixture.bytes") },
    jobs = { job("fixture.bytes") },
  }, "required")
  awaitReady(selected, ticket)
  local store = assert(selected:store(), "a committed session exposes its store")
  local stored = assert(store:resolveAsset("data/generated/runtime-storage/materialize/small.bin"))
  Assert.equal(stored.method, 0, "the small payload is stored uncompressed")
  Assert.isTrue(type(stored.body.materialize) == "function", "a stored body exposes native materialization")
  local materialized = stored.body:materialize()
  Assert.isTrue(rawequal(materialized, stored.body), "STORE materialization returns the exact receiver")
  local cloned = stored.body:clone()
  Assert.isTrue(rawequal(cloned:materialize(), cloned), "a stored clone materializes to itself")
  cloned:release()
  local tamperedStore = detachedCopy(stored, { method = 8, size = 999999, unsignedCrc32 = 0 })
  Assert.isTrue(
    rawequal(assert(ResidentCache.readBlob(tamperedStore)), stored.body),
    "detached fields cannot override the stored body owner"
  )
  producer:shutdown()

  local largeProducer = runtime.newProducer()
  local large = largeProducer:select(
    profile(runtime, "d" .. string.rep("9", 64), largePayload, literal({}), {
      bytesPath = "data/generated/runtime-storage/materialize/large.bin",
      versionId = "runtime-storage-materialize-large",
    }),
    nil,
    "interactive"
  )
  awaitActive(large)
  local largeTicket = large:request({
    roots = { ref("fixture.bytes") },
    jobs = { job("fixture.bytes") },
  }, "required")
  awaitReady(large, largeTicket)
  local largeStore = assert(large:store(), "a committed session exposes its store")
  local packed = assert(largeStore:resolveAsset("data/generated/runtime-storage/materialize/large.bin"))
  Assert.equal(packed.method, 8, "the large payload is stored compressed")
  local logical = packed.body:materialize()
  Assert.isTrue(not rawequal(logical, packed.body), "DEFLATE materialization returns an independent buffer")
  Assert.isTrue(logical ~= packed.body, "DEFLATE materialization does not share the packed allocation")
  Assert.equal(logical:getString(), largePayload, "DEFLATE materialization returns the logical bytes")
  local logicalAgain = packed.body:materialize()
  Assert.isTrue(logicalAgain ~= logical, "each DEFLATE materialization allocates independently")
  logicalAgain:release()
  local packedClone = packed.body:clone()
  local cloneLogical = packedClone:materialize()
  Assert.equal(cloneLogical:getString(), largePayload, "a compressed clone materializes the same logical bytes")
  cloneLogical:release()
  packedClone:release()
  Assert.isTrue(
    not pcall(function()
      return logical:materialize()
    end),
    "materializing a raw logical buffer is a typed error"
  )
  local tamperedPacked = detachedCopy(packed, { method = 0, size = packed.body:getSize(), unsignedCrc32 = 0 })
  local tamperedLogical = assert(ResidentCache.readBlob(tamperedPacked))
  Assert.equal(
    tamperedLogical:getString(),
    largePayload,
    "detached STORE fields cannot override compressed native ownership"
  )
  tamperedLogical:release()
  logical:release()
  largeProducer:shutdown()
end

function T.native_facade_delegates_without_a_resident_mirror()
  local runtime = runtimeModule()
  local payload = "facade payload"
  local bytesPath = "data/generated/runtime-storage/facade/bytes.bin"
  local recordPath = "data/generated/runtime-storage/facade/record.lua"
  local producer = runtime.newProducer()
  local selected = producer:select(
    profile(runtime, "d" .. string.rep("a", 64), payload, literal({ schema = "facade" }), {
      bytesPath = bytesPath,
      recordPath = recordPath,
    }),
    nil,
    "interactive"
  )
  awaitActive(selected)
  local nativeStore = assert(selected:store(), "an active session exposes its native store")
  local resident = ResidentCache.fromNative(nativeStore)
  Assert.equal(resident.versionId, "runtime-storage-test")
  Assert.equal(resident:sourceId(), nativeStore:sourceId())
  Assert.isTrue(resident.prepare == nil and resident.commit == nil, "the native facade exposes no mutation")
  Assert.deepEqual(resident:paths(""), {}, "an empty native store lists no paths through the facade")
  Assert.isNil(resident:resolveAsset(bytesPath), "an uncommitted path does not resolve through the facade")

  local ticket = selected:request({
    roots = { ref("fixture.bytes"), ref("fixture.record") },
    jobs = { job("fixture.bytes"), job("fixture.record") },
  }, "required")
  awaitReady(selected, ticket)

  Assert.deepEqual(
    resident:paths(""),
    { bytesPath, recordPath },
    "the facade reflects later native commits without rebuilding"
  )
  Assert.deepEqual(
    resident:getDirectoryItems("data/generated/runtime-storage/facade"),
    { "bytes.bin", "record.lua" },
    "directory listings delegate to the native store"
  )
  local resolved = assert(resident:resolveAsset(bytesPath), "a committed path resolves through the facade")
  Assert.equal(resolved.size, #payload)
  Assert.equal(assert(resident:readData(bytesPath)):getString(), payload)
  Assert.isTrue(resident:exists(bytesPath, "file"), "files exist through the facade")
  Assert.isTrue(resident:exists(bytesPath), "existence without a type accepts files")
  Assert.isTrue(
    resident:exists("data/generated/runtime-storage/facade", "directory"),
    "directories exist through the facade"
  )
  Assert.isTrue(
    resident:exists("data/generated/runtime-storage/facade"),
    "existence without a type accepts directories"
  )
  Assert.isFalse(resident:exists(bytesPath, "directory"), "a file is not a directory")
  Assert.isFalse(
    resident:exists("data/generated/runtime-storage/missing.bin", "file"),
    "missing paths do not exist"
  )
  Assert.deepEqual(
    resident:getInfo(bytesPath),
    { path = bytesPath, type = "file", size = #payload },
    "file info delegates to the native store"
  )
  Assert.deepEqual(
    resident:getInfo("data/generated/runtime-storage/facade"),
    { path = "data/generated/runtime-storage/facade", type = "directory", size = 0 },
    "directory info delegates to the native store"
  )
  Assert.isNil(
    resident:getInfo("data/generated/runtime-storage/missing.bin"),
    "missing info stays absent"
  )
  local cache = CacheFs.fromStore(resident)
  Assert.equal(assert(cache:readData(bytesPath)):getString(), payload, "CacheFs reads through the delegating facade")
  Assert.deepEqual(assert(cache:loadLua(recordPath)), { schema = "facade" })

  selected:retire()
  Assert.isNil(resident:resolveAsset(bytesPath), "a retired epoch resolves nothing through the facade")
  Assert.deepEqual(resident:paths(""), {}, "a retired epoch lists nothing through the facade")
  Assert.isFalse(resident:exists(bytesPath, "file"), "a retired epoch exists nowhere through the facade")
  Assert.isNil(resident:getInfo(bytesPath), "a retired epoch reports no info through the facade")

  resident:close()
  resident:close()
  Assert.isNil(resident:resolveAsset(bytesPath), "a closed facade resolves nothing")
  Assert.deepEqual(
    resident:getDirectoryItems("data/generated/runtime-storage/facade"),
    {},
    "a closed facade lists nothing"
  )
  producer:shutdown()
end

local function awaitSettled(session, count)
  local settled = {}
  local deadline = love.timer.getTime() + 15
  while #settled < count do
    local polled = session:poll(0)
    for _, root in ipairs(polled.settled or {}) do
      settled[#settled + 1] = root
    end
    Assert.isTrue(love.timer.getTime() < deadline, "demanded roots must settle within the bounded test window")
    love.timer.sleep(0.001)
  end
  return settled
end

function T.job_graph_verbs_declare_demand_poll_and_result_handle()
  local runtime = runtimeModule()
  local producer = runtime.newProducer()
  local selected = producer:select(
    profile(runtime, "d" .. string.rep("9", 64), "graph verbs", literal({ value = 9 }), {
      versionId = "runtime-storage-graph-verbs",
      bytesPath = "data/generated/runtime-storage/graph/bytes.bin",
      recordPath = "data/generated/runtime-storage/graph/record.lua",
    }),
    nil,
    "interactive"
  )
  awaitActive(selected)

  local first = selected:poll(0)
  Assert.equal(first.state, "active", "poll reports the session state")
  Assert.equal(first.identity.versionId, "runtime-storage-graph-verbs", "the first poll carries the identity")
  Assert.isTrue(selected:poll(0).identity == nil, "later polls omit the identity")
  Assert.isFalse(first.graph, "no graph is known before a declare")
  Assert.isFalse(first.sealed, "no scopes are sealed yet")
  Assert.isFalse(first.sweep.settled, "an unsealed sweep is not settled")
  Assert.isTrue(first.settled == nil and first.builds == nil, "empty lists are omitted")
  Assert.equal(type(first.snapshot.state), "string", "poll embeds the snapshot status")
  Assert.equal(type(first.source.state), "string", "poll embeds the source status")
  Assert.isTrue(selected:result(ref("fixture.bytes")) == nil, "an uncommitted job has no result handle")

  local bad = pcall(function()
    selected:declare({ { family = "fixture.record", selector = {}, depends = { ref("fixture.bytes") } } })
  end)
  Assert.isFalse(bad, "a dependency must be declared first")
  Assert.isFalse(
    pcall(function()
      selected:demand({ ref("fixture.bytes") }, "required")
    end),
    "a refused declare leaves nothing declared"
  )
  selected:declare({
    { family = "fixture.bytes", selector = {}, depends = {} },
    { family = "fixture.record", selector = {}, depends = { ref("fixture.bytes") } },
  })
  Assert.isFalse(
    pcall(function()
      selected:declare({ { family = "fixture.bytes", selector = {}, depends = {}, finalizer = true } })
    end),
    "finalizer is only for emit.bundle families"
  )

  selected:demand({ ref("fixture.record") }, "required")
  selected:demand({ ref("fixture.record") }, "required")
  local settled = awaitSettled(selected, 1)
  Assert.equal(settled[1].family, "fixture.record", "a settled root names its family")
  Assert.deepEqual(settled[1].selector, {}, "a settled root names its selector")
  Assert.equal(settled[1].state, "ready", "the demanded closure built")
  Assert.isTrue(selected:poll(0).settled == nil, "a settled root is reported once")
  Assert.deepEqual(selected:failures(), {}, "nothing failed")

  Assert.isTrue(selected:result(ref("fixture.bytes")) ~= nil, "a committed job has a result handle")
  local handle = selected:result(ref("fixture.record"))
  Assert.isTrue(handle ~= nil and handle:get({ "missing" }) == nil, "an absent path reads as nil")
  Assert.equal(handle:count(), 0, "a result without a projection has no elements")
  Assert.isFalse(
    pcall(function()
      handle:get({ {} })
    end),
    "path keys must be strings or integers"
  )

  Assert.isFalse(
    pcall(function()
      selected:poll(-1)
    end),
    "the build limit is not negative"
  )
  Assert.isFalse(
    pcall(function()
      selected:setSweep("sometimes")
    end),
    "sweep states are off, paused or on"
  )
  Assert.isFalse(
    pcall(function()
      selected:finalize(ref("fixture.undeclared"), { records = {}, references = {} })
    end),
    "only declared jobs take a payload"
  )

  selected:sealScopes({ milestones = {}, complete = { ref("fixture.bytes"), ref("fixture.record") } })
  local sealed = selected:poll(0)
  Assert.isTrue(sealed.graph and sealed.sealed, "sealing completes the graph")
  selected:setSweep("on")
  selected:setSweep("paused")
  selected:setSweep("off")
  producer:shutdown()
end

return { tests = T }
