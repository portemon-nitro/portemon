-- Prepared New Game field-entry ownership tests. While the Oak intro plays,
-- the actual opening map is staged through the authoritative map loader and
-- retained without starting field simulation; at the handoff the transfer
-- moves the identical loader and queue into the field runtime exactly once.

local Assert = require("tests.support.Assert")
local CollisionFixture = require("tests.support.CollisionFixture")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local PreparedFieldEntry = require("game.hgss.src.field.PreparedFieldEntry")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")

local T = {}

local BEDROOM_SYMBOL = "MAP_NEW_BARK_PLAYER_HOUSE_2F"
local BEDROOM_ID = 5
local OPENING = { mapSymbol = BEDROOM_SYMBOL, fieldX = 6, fieldZ = 6, facing = "south" }

-- The synthesized bedroom record carries the current field-map schema with a
-- minimal valid render environment: the loader validates generated field
-- records before staging, so a stale or environment-less record never
-- reaches the scene build.
local function bedroomField(mapId, symbol)
  local density = {}
  for i = 1, 32 do
    density[i] = 0
  end
  return {
    schema = FieldMapDataCache.FIELD_SCHEMA,
    initScripts = {},
    mapId = mapId,
    mapSymbol = symbol,
    cameraType = 3,
    transitionEnvironment = "building",
    fieldUse = {
      flyAllowed = false,
      teleportAllowed = false,
      escapeAllowed = false,
      alphFlashRoom = false,
      alphEscapeRopeRoom = false,
      icePathB2F = false,
      cave = false,
      unionOrColosseum = false,
      bikeAllowed = true,
    },
    events = { background = {}, objects = {}, warps = {}, coordinates = {} },
    music = { day = "SEQ_X", night = "SEQ_X", flagOverrides = {}, traversalOverrides = {} },
    soundplates = {},
    renderEnvironment = {
      lighting = { records = { { endHalfSeconds = 0 } } },
      edgeColors = { [0] = 0, 0, 0, 0, 0, 0, 0, 0 },
      weatherId = 0,
      fog = { enabled = false, color = 0, offset = 0, slope = 0, alpha = 0, table = density },
    },
  }
end

local function bedroomFixture(outdoor)
  local files = {}
  local world = {
    schema = MapAssetCache.WORLD_SCHEMA,
    maps = {},
    byId = {},
    bySymbol = {},
    analysis = { mapHeaderCount = 1, excluded = {} },
  }
  local symbol = BEDROOM_SYMBOL
  local mapId = BEDROOM_ID
  local scene = {
    schema = MapAssetCache.SCENE_SCHEMA,
    mapId = mapId,
    mapSymbol = symbol,
    cameraType = 3,
    type = outdoor and "outdoor" or "indoor",
    neighbors = {},
    buildingInstances = {},
    terrainAnimations = { textureSrt = false },
    collision = { file = string.format("data/generated/maps/%04d/collision.g4collision", mapId) },
    matrix = { width = 1, height = 1, x = 0, z = 0, worldOriginX = 96, worldOriginZ = 192 },
  }
  files[string.format("data/generated/maps/%04d/scene.lua", mapId)] = scene
  files[string.format("data/generated/maps/%04d/terrain.lua", mapId)] = {
    schema = "g4-terrain-surfaces-v1",
    source = { bdhcSha1 = "central-bedroom" },
    plates = {},
  }
  files[scene.collision.file] = CollisionFixture.asset(32, 32)
  files[string.format("data/generated/field/maps/%04d/field.lua", mapId)] = bedroomField(mapId, symbol)
  world.maps[1] = {
    id = mapId,
    symbol = symbol,
    mapSection = "NEW_BARK_TOWN",
    mapSectionNativeId = 126,
    followMode = "ALLOW",
    outgoingCalls = true,
    incomingCalls = true,
    momCallIntroParam = 10,
    worldOriginX = 96,
    worldOriginZ = 192,
    cameraType = 3,
  }
  world.byId[mapId] = 1
  world.bySymbol[symbol] = mapId
  world.maps[1].matrix = { memberId = 0 }
  files[MapAssetCache.worldPath()] = world
  files[require("libs.assets.src.field.FieldCellCache").indexPath()] =
    { schema = require("libs.assets.src.field.FieldCellCache").INDEX_SCHEMA, matrices = {} }
  local collisionPath = scene.collision.file
  local collisionBytes = assert(love.data.newByteData(assert(files[collisionPath])))
  local packedCollision = require("tests.support.CompressedCacheFixture").blob(
    { generationId = "bedroom" },
    collisionPath,
    assert(files[collisionPath])
  )
  if packedCollision.body ~= collisionBytes then
    collisionBytes:release()
  end
  local cache = {
    versionId = "heartgold",
    loadLua = function(_, path)
      return files[path]
    end,
    read = function(_, path)
      return files[path]
    end,
    -- Runtime collision loads resolve the resident reference and borrow its
    -- exact bytes; the fixture answers its own collision payload.
    resolveAsset = function(_, path)
      if path ~= collisionPath then
        return nil
      end
      return {
        path = collisionPath,
        sourceId = "fixture:bedroom",
        contentId = "bedroom\0" .. collisionPath,
        size = packedCollision.size,
        method = packedCollision.method,
        body = packedCollision.body,
        unsignedCrc32 = packedCollision.unsignedCrc32,
        compressedSha256 = packedCollision.compressedSha256,
      }
    end,
  }
  return cache
end

-- Scripted derived-asset host: plain function fields following the loader
-- convention (dot calls, no receiver). Each demand answers ready, pending,
-- or failed according to the script.
local function derivedHost(script)
  script = script or {}
  local calls = {}
  local host = {}
  local function answer(kind, id, urgency)
    calls[#calls + 1] = { kind = kind, id = id, urgency = urgency }
    local verdict = script[kind]
    if verdict == nil then
      return true
    end
    if verdict == "pending" then
      return false
    end
    return false, verdict
  end
  function host.requestField(id, urgency)
    return answer("field", id, urgency)
  end
  function host.requestLogicalField(id, urgency)
    return answer("logical", id, urgency)
  end
  function host.ensureField(_)
    return true
  end
  function host.ensureLogicalField(_)
    return true
  end
  function host.requestCell(descriptor, urgency)
    return answer("cell", descriptor, urgency)
  end
  host.calls = calls
  return host
end

-- Controllable staged scene build. Pending until the test marks it ready;
-- the scene runtime release is recorded on the shared order log.
local function stagedSceneLoader(log)
  local builds = {}
  local loader = {}
  function loader.begin(_, scene, _)
    local build = { scene = scene, advances = 0, released = false, taken = false, ready = false }
    builds[#builds + 1] = build
    local task = {}
    function task:advance(workUnits)
      build.advances = build.advances + (workUnits or 0)
      return 0
    end
    function task:isReady()
      return build.ready
    end
    function task:takeResult()
      assert(build.ready, "staged scene result is not ready")
      build.taken = true
      return {
        scene = scene,
        release = function()
          build.released = true
          log[#log + 1] = "scene"
        end,
      }
    end
    function task:finish()
      build.ready = true
      return task:takeResult()
    end
    function task:release()
      build.released = true
    end
    build.task = task
    build.makeReady = function()
      build.ready = true
    end
    return task
  end
  -- Outdoor destinations load the environment shell instead of beginning a
  -- staged scene task; physical geometry defers to the coverage window.
  function loader.loadEnvironment(scene)
    return {
      scene = scene,
      release = function()
        log[#log + 1] = "environment"
      end,
    }
  end
  return loader, builds
end

local function fakeQueue(log)
  local queue = { releases = 0 }
  function queue:release()
    self.releases = self.releases + 1
    log[#log + 1] = "queue"
  end
  function queue:acquireSource(reference)
    local data = require("libs.storage.src.ResidentCache").readBlob(reference)
    return {
      value = data,
      release = function()
        if reference.method == 8 then
          data:release()
        end
      end,
    }
  end
  return queue
end

local function fakeDecoded()
  local decoded = {}
  function decoded:returnLease()
    return true
  end
  function decoded:trim() end
  return decoded
end

local function stagedEntry(log, hostScript, extra, savedTarget)
  local sceneLoader, builds = stagedSceneLoader(log)
  local host = derivedHost(hostScript)
  local queue = fakeQueue(log)
  local outdoor = savedTarget ~= nil and savedTarget.outdoor == true
  local cacheFs = bedroomFixture(outdoor)
  local assetRuntime = { cacheFs = cacheFs, decoded = fakeDecoded(), preparationQueue = queue }
  local options = {
    versionId = "heartgold",
    derivedAssets = host,
    cacheFs = cacheFs,
    assetRuntime = assetRuntime,
    sceneLoader = sceneLoader,
    acquireSource = function(reference)
      local data = require("libs.storage.src.ResidentCache").readBlob(reference)
      return {
        value = data,
        release = function()
          if reference.method == 8 then
            data:release()
          end
        end,
      }
    end,
  }
  if savedTarget ~= nil then
    local target = { mapId = savedTarget.mapId, fieldX = savedTarget.fieldX, fieldZ = savedTarget.fieldZ }
    options.savedTarget = target
  else
    options.location = OPENING
  end
  if extra ~= nil then
    for key, value in pairs(extra) do
      options[key] = value
    end
  end
  local entry = PreparedFieldEntry.new(options)
  return entry, builds, host, queue
end

local function pollUntilReady(entry, builds, limit)
  for _ = 1, (limit or 10) do
    if #builds > 0 then
      builds[1].makeReady()
    end
    local ready, failure = entry:poll()
    Assert.isNil(failure, "preparation must not fail while polling to ready: " .. tostring(failure))
    if ready then
      return true
    end
  end
  return entry:isReady()
end

function T.staging_advances_the_bedroom_and_reports_readiness_once()
  local log = {}
  local entry, builds = stagedEntry(log)
  Assert.isFalse(entry:isReady(), "a fresh entry is not ready")
  local ready, failure = entry:poll()
  Assert.isNil(failure, "the first poll must not fail: " .. tostring(failure))
  Assert.isFalse(ready, "the staged scene stays pending until it completes")
  Assert.equal(#builds, 1, "the first poll starts exactly one staged scene build")
  Assert.isTrue(pollUntilReady(entry, builds), "repeated polls complete the staged bedroom")
  Assert.isTrue(entry:isReady(), "the entry reports ready once")
  local readyAgain, failureAgain = entry:poll()
  Assert.isTrue(readyAgain, "readiness observation is idempotent")
  Assert.isNil(failureAgain)
  Assert.equal(#builds, 1, "ready polls never rebuild the map")
  entry:dispose()
end

function T.derived_location_demand_precedes_the_scene_build()
  local log = {}
  local entry, builds, host = stagedEntry(log, { field = "pending" })
  local ready, failure = entry:poll()
  Assert.isFalse(ready, "a pending derived closure keeps preparation pending")
  Assert.isNil(failure, "pending demand is not a failure")
  Assert.equal(#builds, 0, "no scene build starts before the derived closure is ready")
  local demanded = false
  for _, call in ipairs(host.calls) do
    if call.kind == "field" and call.id == BEDROOM_ID then
      demanded = true
    end
  end
  Assert.isTrue(demanded, "the entry demands the bedroom closure first")
  entry:dispose()
end

function T.derived_failure_is_terminal_and_releases_owned_resources()
  local log = {}
  local entry, builds, _, queue = stagedEntry(log, { field = "bedroom bank missing" })
  local ready, failure = entry:poll()
  Assert.isFalse(ready, "a failed derived closure never reports ready")
  Assert.equal(failure, "bedroom bank missing", "the derived cause surfaces")
  Assert.equal(#builds, 0, "a failed demand starts no scene build")
  local readyAgain, failureAgain = entry:poll()
  Assert.isFalse(readyAgain, "the failure is sticky")
  Assert.equal(failureAgain, "bedroom bank missing", "the same cause surfaces again")
  Assert.equal(queue.releases, 0, "the borrowed selected queue is never released by the entry")
  entry:dispose()
  Assert.equal(queue.releases, 0, "dispose releases no selected owner")
end

function T.take_transfers_the_prepared_loader_and_borrowed_queue_exactly_once()
  local log = {}
  local entry, builds, _, queue = stagedEntry(log)
  Assert.isTrue(pollUntilReady(entry, builds), "the bedroom must stage to ready")
  local transfer = entry:take()
  Assert.equal(transfer.versionId, "heartgold", "the transfer carries the version identity")
  Assert.equal(transfer.location.mapSymbol, BEDROOM_SYMBOL, "the transfer carries the map identity")
  local claimed = transfer:claim({ versionId = "heartgold", mapSymbol = BEDROOM_SYMBOL })
  Assert.isTrue(claimed.assetPreparation == queue, "the claim moves the identical queue")
  local resident = claimed.mapLoader:get(BEDROOM_ID)
  Assert.notNil(resident, "the claimed loader already holds the staged bedroom")
  Assert.equal(resident.mapSymbol, BEDROOM_SYMBOL, "the resident entry is the staged map")
  local okTake = pcall(function()
    return entry:take()
  end)
  Assert.isFalse(okTake, "a second take is a programmer error")
  local okClaim = pcall(function()
    return transfer:claim({ versionId = "heartgold", mapSymbol = BEDROOM_SYMBOL })
  end)
  Assert.isFalse(okClaim, "a second claim is a programmer error")
  transfer:dispose()
end

function T.claim_rejects_version_and_map_mismatch()
  local log = {}
  local entry, builds = stagedEntry(log)
  Assert.isTrue(pollUntilReady(entry, builds), "the bedroom must stage to ready")
  local transfer = entry:take()
  local okVersion = pcall(function()
    return transfer:claim({ versionId = "soulsilver", mapSymbol = BEDROOM_SYMBOL })
  end)
  Assert.isFalse(okVersion, "a version mismatch is rejected, never rebuilt")
  local okMap = pcall(function()
    return transfer:claim({ versionId = "heartgold", mapSymbol = "MAP_OTHER_PLACE" })
  end)
  Assert.isFalse(okMap, "a map mismatch is rejected, never rebuilt")
  transfer:dispose()
end

function T.dispose_before_take_releases_the_loader_then_the_queue()
  local log = {}
  local entry, builds, _, queue = stagedEntry(log)
  Assert.isTrue(pollUntilReady(entry, builds), "the bedroom must stage to ready")
  entry:dispose()
  Assert.deepEqual(log, { "scene" }, "dispose releases the entry-owned loader exactly once")
  Assert.equal(queue.releases, 0, "the selected queue stays alive for its owner")
  entry:dispose()
  Assert.deepEqual(log, { "scene" }, "a repeated dispose releases nothing again")
end

function T.dispose_after_take_releases_no_transferred_resources()
  local log = {}
  local entry, builds, _, queue = stagedEntry(log)
  Assert.isTrue(pollUntilReady(entry, builds), "the bedroom must stage to ready")
  local transfer = entry:take()
  entry:dispose()
  Assert.equal(#log, 0, "disposing after take releases no transferred resources")
  Assert.equal(queue.releases, 0, "the queue stays alive for the runtime claim")
  local claimed = transfer:claim({ versionId = "heartgold", mapSymbol = BEDROOM_SYMBOL })
  Assert.isTrue(claimed.mapLoader:get(BEDROOM_ID) ~= nil, "the transfer survives entry disposal")
  transfer:dispose()
end

function T.prepared_transfer_moves_the_shared_image_owner_exactly_once()
  local log = {}
  local pool = SharedImagePoolFake.new()
  local entry, builds, _, queue = stagedEntry(log, nil, { imageAssets = pool })
  Assert.isTrue(pollUntilReady(entry, builds), "the bedroom must stage to ready")
  local uploadsBeforeClaim = pool.uploads
  local transfer = entry:take()
  local claimed = transfer:claim({ versionId = "heartgold", mapSymbol = BEDROOM_SYMBOL })
  Assert.isTrue(claimed.assetPreparation == queue, "the claim still moves the identical queue")
  Assert.equal(claimed.imageAssets, pool, "the claim moves the identical shared image owner, never a copy")
  Assert.equal(
    pool.uploads,
    uploadsBeforeClaim,
    "claiming the prepared bedroom reuses its staged images without a fresh upload"
  )
  local resident = claimed.mapLoader:get(BEDROOM_ID)
  Assert.notNil(resident, "the claimed loader already holds the staged bedroom")
  Assert.equal(resident.mapSymbol, BEDROOM_SYMBOL, "the resident entry is the staged map")
  local okClaim = pcall(function()
    return transfer:claim({ versionId = "heartgold", mapSymbol = BEDROOM_SYMBOL })
  end)
  Assert.isFalse(okClaim, "a second claim is a programmer error")
  transfer:dispose()
  pool:dispose()
end

local SAVED_TARGET = { mapId = BEDROOM_ID, fieldX = 96, fieldZ = 192 }

function T.saved_target_requires_exactly_one_entry_target()
  local log = {}
  local sceneLoader = stagedSceneLoader(log)
  local cacheFs = bedroomFixture(false)
  local assetRuntime = { cacheFs = cacheFs, decoded = fakeDecoded(), preparationQueue = fakeQueue(log) }
  Assert.throws(function()
    PreparedFieldEntry.new({
      versionId = "heartgold",
      cacheFs = cacheFs,
      derivedAssets = derivedHost(),
      assetRuntime = assetRuntime,
      sceneLoader = sceneLoader,
    })
  end, "neither target is a programmer error")
  Assert.throws(function()
    PreparedFieldEntry.new({
      versionId = "heartgold",
      cacheFs = cacheFs,
      derivedAssets = derivedHost(),
      location = OPENING,
      savedTarget = SAVED_TARGET,
      assetRuntime = assetRuntime,
      sceneLoader = sceneLoader,
    })
  end, "both targets is a programmer error")
end

function T.saved_target_stages_by_map_id_and_transfers_without_coverage_indoors()
  local log = {}
  local entry, builds, host = stagedEntry(log, nil, nil, SAVED_TARGET)
  Assert.isFalse(entry:isReady(), "a fresh saved entry is not ready")
  local ready, failure = entry:poll()
  Assert.isNil(failure, "the first poll must not fail: " .. tostring(failure))
  Assert.isFalse(ready, "the staged scene stays pending until it completes")
  Assert.equal(#builds, 1, "the first poll starts exactly one staged scene build")
  Assert.isTrue(pollUntilReady(entry, builds, 20), "repeated polls complete the staged destination")
  local demanded = false
  for _, call in ipairs(host.calls) do
    if call.kind == "field" and call.id == BEDROOM_ID then
      demanded = true
    end
  end
  Assert.isTrue(demanded, "the saved entry demands its destination closure")
  local transfer = entry:take()
  Assert.notNil(transfer.savedTarget, "the transfer carries the saved target")
  Assert.equal(transfer.savedTarget.mapId, BEDROOM_ID, "the transfer carries the saved map identity")
  Assert.isNil(transfer.location, "a saved transfer carries no opening location")
  local claimed = transfer:claim({ versionId = "heartgold", mapId = BEDROOM_ID, fieldX = 96, fieldZ = 192 })
  Assert.isNil(claimed.coverage, "an indoor destination stages no physical coverage")
  local resident = claimed.mapLoader:get(BEDROOM_ID)
  Assert.notNil(resident, "the claimed loader already holds the staged destination")
  transfer:dispose()
end

function T.saved_claim_rejects_map_and_position_mismatch()
  local log = {}
  local entry, builds = stagedEntry(log, nil, nil, SAVED_TARGET)
  Assert.isTrue(pollUntilReady(entry, builds, 20), "the destination must stage to ready")
  local transfer = entry:take()
  Assert.isFalse(
    pcall(function()
      return transfer:claim({ versionId = "soulsilver", mapId = BEDROOM_ID, fieldX = 96, fieldZ = 192 })
    end),
    "a version mismatch is rejected, never rebuilt"
  )
  Assert.isFalse(
    pcall(function()
      return transfer:claim({ versionId = "heartgold", mapId = BEDROOM_ID + 1, fieldX = 96, fieldZ = 192 })
    end),
    "a saved map mismatch is rejected, never rebuilt"
  )
  Assert.isFalse(
    pcall(function()
      return transfer:claim({ versionId = "heartgold", mapId = BEDROOM_ID, fieldX = 97, fieldZ = 192 })
    end),
    "a saved position mismatch is rejected, never rebuilt"
  )
  Assert.isFalse(
    pcall(function()
      return transfer:claim({ versionId = "heartgold", mapSymbol = BEDROOM_SYMBOL })
    end),
    "an opening identity never claims a saved transfer"
  )
  transfer:dispose()
end

function T.saved_outdoor_destination_stages_physical_coverage()
  -- The coverage engine itself is a tested collaborator; here it is a
  -- controllable staged task so the test proves the entry's staging and
  -- transfer plumbing: beginPhysicalCoverage is driven in bounded units
  -- and its result moves into the transfer exactly once.
  local FieldCoverage = require("libs.hgss.src.world.FieldCoverage")
  local originalBegin = FieldCoverage.begin
  local coverageCalls = {}
  local stagedCoverage = { released = false }
  function stagedCoverage:release()
    self.released = true
  end
  local coverageTask = { advances = 0, ready = false }
  function coverageTask:advance(workUnits)
    self.advances = self.advances + (workUnits or 0)
    self.ready = true
    return 0
  end
  function coverageTask:isReady()
    return self.ready
  end
  function coverageTask:takeResult()
    assert(self.ready, "staged coverage result is not ready")
    return stagedCoverage
  end
  function coverageTask:release() end
  rawset(FieldCoverage, "begin", function(options)
    coverageCalls[#coverageCalls + 1] = options
    return coverageTask
  end)
  local ok, err = pcall(function()
    local log = {}
    local target = { mapId = BEDROOM_ID, fieldX = 96, fieldZ = 192, outdoor = true }
    local entry, builds = stagedEntry(log, nil, nil, target)
    Assert.isTrue(pollUntilReady(entry, builds, 40), "the outdoor destination must stage scene and coverage")
    Assert.isTrue(#coverageCalls == 1, "exactly one physical coverage stages for the outdoor destination")
    Assert.equal(coverageCalls[1].anchorX, 3, "the coverage anchors at the saved position")
    Assert.equal(coverageCalls[1].anchorZ, 6, "the coverage anchors at the saved position")
    Assert.isTrue(coverageTask.advances > 0, "coverage staging advances in bounded work units")
    local transfer = entry:take()
    local claimed = transfer:claim({ versionId = "heartgold", mapId = BEDROOM_ID, fieldX = 96, fieldZ = 192 })
    Assert.isTrue(claimed.coverage == stagedCoverage, "the transfer moves the staged coverage, never a copy")
    Assert.isTrue(
      claimed.mapLoader:get(BEDROOM_ID) ~= nil,
      "the claimed loader already holds the staged outdoor destination"
    )
    transfer:dispose()
    claimed.coverage:release()
    Assert.isTrue(stagedCoverage.released, "the runtime-owned coverage releases exactly once")
  end)
  rawset(FieldCoverage, "begin", originalBegin)
  if not ok then
    error(err, 0)
  end
end

function T.saved_demand_failure_is_terminal()
  local log = {}
  local entry, builds = stagedEntry(log, { field = "saved bank missing" }, nil, SAVED_TARGET)
  local ready, failure = entry:poll()
  Assert.isFalse(ready, "a failed saved demand never reports ready")
  Assert.equal(failure, "saved bank missing", "the derived cause surfaces")
  Assert.equal(#builds, 0, "a failed demand starts no scene build")
  local readyAgain, failureAgain = entry:poll()
  Assert.isFalse(readyAgain, "the failure is sticky")
  Assert.equal(failureAgain, "saved bank missing", "the same cause surfaces again")
  Assert.isFalse(
    pcall(function()
      return entry:take()
    end),
    "a failed entry is never taken"
  )
  entry:dispose()
end

-- Unclaimed outdoor transfer teardown releases resident coverage before the
-- loader: coverage leases must return before the loader releases its scenes,
-- exactly once, and a claimed transfer never releases live resources. The
-- entry-owned image owner (production path) disposes last; the test fixture
-- adopts its pool, so only coverage-before-loader is asserted here while
-- the production order is fixed in transfer:dispose.
function T.unclaimed_outdoor_transfer_releases_coverage_before_loader_and_pool()
  local FieldCoverage = require("libs.hgss.src.world.FieldCoverage")
  local originalBegin = FieldCoverage.begin
  local order = {}
  local stagedCoverage = {}
  function stagedCoverage:release()
    order[#order + 1] = "coverage"
  end
  local coverageTask = { advances = 0, ready = false }
  function coverageTask:advance(workUnits)
    self.advances = self.advances + (workUnits or 0)
    self.ready = true
    return 0
  end
  function coverageTask:isReady()
    return self.ready
  end
  function coverageTask:takeResult()
    assert(self.ready, "staged coverage result is not ready")
    return stagedCoverage
  end
  function coverageTask:release()
    order[#order + 1] = "coverage-task"
  end
  rawset(FieldCoverage, "begin", function(_)
    return coverageTask
  end)
  local ok, err = pcall(function()
    local log = {}
    local target = { mapId = BEDROOM_ID, fieldX = 96, fieldZ = 192, outdoor = true }
    local entry, builds = stagedEntry(log, nil, nil, target)
    Assert.isTrue(pollUntilReady(entry, builds, 40), "the outdoor destination must stage scene and coverage")
    local transfer = entry:take()
    local loader = transfer._mapLoader
    local loaderRelease = loader.release
    function loader:release(...)
      order[#order + 1] = "loader"
      return loaderRelease(self, ...)
    end
    transfer:dispose()
    Assert.deepEqual(
      order,
      { "coverage", "loader" },
      "unclaimed coverage releases before the loader, exactly once each"
    )
    Assert.isTrue(transfer._coverage == nil, "dispose clears the unclaimed coverage")
    Assert.isTrue(transfer._mapLoader == nil, "dispose clears the unclaimed loader")
    -- A claimed transfer owns nothing after claim: dispose is a no-op.
    local log2 = {}
    local entry2, builds2 = stagedEntry(log2, nil, nil, target)
    Assert.isTrue(pollUntilReady(entry2, builds2, 40), "the second outdoor destination must stage")
    local transfer2 = entry2:take()
    local claimed = transfer2:claim({ versionId = "heartgold", mapId = BEDROOM_ID, fieldX = 96, fieldZ = 192 })
    transfer2:dispose()
    Assert.isTrue(claimed.coverage ~= nil, "claim moves the staged coverage to the runtime")
    claimed.coverage:release()
  end)
  rawset(FieldCoverage, "begin", originalBegin)
  if not ok then
    error(err, 0)
  end
end

-- Cancelling while the staged scene task is still pending releases the task
-- before its loader/image owner: no acquisition strands across the retry,
-- no late publication occurs, and the next Continue stages cleanly.
function T.dispose_while_map_task_pending_releases_the_task()
  local log = {}
  local entry, builds = stagedEntry(log)
  local ready, failure = entry:poll()
  Assert.isNil(failure, "the first poll must not fail")
  Assert.isFalse(ready, "the staged scene stays pending until marked ready")
  Assert.equal(#builds, 1, "the first poll starts exactly one staged scene task")
  local task = builds[1].task
  Assert.isFalse(builds[1].released, "the pending task owns its acquisitions until released")
  entry:dispose()
  Assert.isTrue(builds[1].released, "cancelling mid-staging releases the pending task")
  Assert.equal(task, builds[1].task, "the released task is the outstanding staged load")
  -- A second entry (the retry) stages cleanly with no late publication from
  -- the discarded task.
  local log2 = {}
  local retry, builds2 = stagedEntry(log2)
  Assert.isTrue(pollUntilReady(retry, builds2), "the next Continue stages cleanly after cancellation")
  retry:dispose()
end

return { tests = T }
