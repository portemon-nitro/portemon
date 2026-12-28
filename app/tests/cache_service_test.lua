-- CacheService epoch adapter over the native production service: the
-- service is constructed over one injected invocation producer and
-- frozen receipt, reports native accounted statistics, maps observation
-- to the native pending/terminal convention, keeps stale epochs
-- rightless, and hands retirement/import authority to opaque native
-- barriers and verified source handles rather than transport packets.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")

local T = {}

-- A selection whose caller supplies a binding failure never auto-binds the
-- registered source, so the epoch is genuinely source-less even inside a
-- prepared test root where heartgold is registered and warm.
local function sourcelessSelect(service)
  return assert(
    service:select({
      versionId = "heartgold",
      bindingError = Errors.new("ROM_SOURCE_REQUIRED", "no source is bound for this test selection", {
        versionId = "heartgold",
      }),
    }),
    "source-less selection succeeds"
  )
end

-- Native-service composition: the service is constructed over one injected
-- invocation producer and frozen receipt, reports native accounted
-- statistics, maps observation to the native pending/terminal convention,
-- and hands retirement/import authority to opaque native barriers and
-- verified source handles rather than transport packets.
local function nativeReceipt(runtime)
  return {
    luaDigest = "d" .. string.rep("e", 64),
    assetContractSourceDigest = runtime.info().assetContractSourceDigest,
  }
end

local function nativeService()
  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local service = require("app.src.CacheService").new({ producer = producer, receipt = nativeReceipt(runtime) })
  return producer, service
end

local function awaitNativeStatistics(service, epoch)
  Assert.isTrue(
    type(service.statistics) == "function",
    "the cache service reports native job and accounted-memory statistics"
  )
  local deadline = love.timer.getTime() + 30
  while love.timer.getTime() < deadline do
    service:update()
    local ok, statistics = pcall(function()
      return service:statistics(epoch)
    end)
    if ok and type(statistics) == "table" and type(statistics.committedJobs) == "number" then
      return statistics
    end
    love.timer.sleep(0.001)
  end
  error("native statistics never became readable for the selected epoch", 0)
end

function T.native_service_requires_its_producer_and_reports_native_statistics()
  local refused, admitted = pcall(require("app.src.CacheService").new, {})
  Assert.isTrue(not refused or admitted == nil, "the service refuses construction without its injected producer")
  local producer, service = nativeService()
  local ok, err = pcall(function()
    local epoch = assert(service:select({ versionId = "heartgold" }), "native selection succeeds")
    local statistics = awaitNativeStatistics(service, epoch)
    for _, field in ipairs({
      "sourceBytes",
      "indexBytes",
      "residentPackedBytes",
      "preparedBytes",
      "committedJobs",
      "queuedJobs",
      "runningJobs",
    }) do
      Assert.equal(type(statistics[field]), "number", "native statistics carry " .. field)
    end
    Assert.equal(
      service:statistics(epoch).residentPackedBytes,
      statistics.residentPackedBytes,
      "repeated statistics queries reattribute no retained bytes"
    )
    local generationDeadline = love.timer.getTime() + 30
    while type(service:generationId(epoch)) ~= "string" and love.timer.getTime() < generationDeadline do
      service:update()
      love.timer.sleep(0.001)
    end
    Assert.isTrue(
      tostring(service:generationId(epoch)):match("^g:[0-9a-f]+$") ~= nil,
      "selection publishes the native generation identity: " .. tostring(service:generationId(epoch))
    )
    local persistence = assert(service:persistenceStatus(epoch), "the live epoch reports snapshot status")
    Assert.equal(type(persistence.revision), "number", "persistence status is the native snapshot status")
    Assert.isNil(persistence.sequence, "transport sequence fields do not survive the native status")
    Assert.isNil(persistence.observedSequence, "transport observed-sequence fields do not survive")
    service:shutdown()
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

function T.native_service_separates_service_failure_from_request_failure()
  local producer, service = nativeService()
  local ok, err = pcall(function()
    local epoch = sourcelessSelect(service)
    local identityDeadline = love.timer.getTime() + 30
    while service:generationId(epoch) == nil and love.timer.getTime() < identityDeadline do
      service:update()
      love.timer.sleep(0.001)
    end
    Assert.isTrue(
      tostring(service:generationId(epoch)):match("^g:[0-9a-f]+$") ~= nil,
      "selection publishes the native generation identity: " .. tostring(service:generationId(epoch))
    )
    local selector = { requestKind = "milestone", name = "bootstrap", urgency = "required" }
    Assert.notNil(service:request(epoch, selector), "the request registers with the native session")
    local deadline = love.timer.getTime() + 60
    local ready, failure = nil, nil
    while love.timer.getTime() < deadline do
      service:update()
      ready, failure = service:observe(epoch, selector)
      if ready ~= nil then
        break
      end
      love.timer.sleep(0.001)
    end
    Assert.isFalse(
      ready,
      "demand that cannot run without a source fails as a request failure, never as service readiness"
    )
    Assert.notNil(failure, "the request failure carries its cause")
    local failureText = tostring(failure):lower()
    Assert.isTrue(
      failureText:find("source", 1, true) ~= nil
        or failureText:find("rom", 1, true) ~= nil
        or failureText:find("open", 1, true) ~= nil,
      "the causal missing-source error reaches the caller: " .. tostring(failure)
    )
    service:shutdown()
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

function T.native_service_barrier_is_opaque_and_offer_takes_a_verified_source()
  local producer, service = nativeService()
  local ok, err = pcall(function()
    local epoch = assert(service:select({ versionId = "heartgold" }))
    awaitNativeStatistics(service, epoch)
    local readerDeadline = love.timer.getTime() + 30
    while service:getCacheFs(epoch) == nil and love.timer.getTime() < readerDeadline do
      service:update()
      love.timer.sleep(0.001)
    end
    Assert.notNil(service:getCacheFs(epoch), "the selected epoch exposes its native reader")
    local barrier = assert(service:retire(epoch), "retirement returns its physical barrier")
    Assert.isTrue(type(barrier) ~= "number", "the barrier is an opaque native token, not a transport integer")
    local status = service:barrierStatus(epoch, barrier)
    Assert.isTrue(status == "pending" or status == "ready", "the native barrier reports its physical state")
    Assert.isNil(service:getCacheFs(epoch), "retirement revokes the reader immediately")
    local ready, failure = service:observe(epoch, { requestKind = "milestone", name = "bootstrap" })
    Assert.isNil(ready, "a retired epoch grants no observation rights")
    Assert.isNil(failure, "a retired epoch reports no new-epoch failure")

    local NdsBuilder = require("tests.support.NdsBuilder")
    local romBytes, meta = NdsBuilder.build({
      gameCode = "TST1",
      title = "SERVICE OFFER",
      makerCode = "00",
      tree = { files = {} },
    })
    local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
      return string.format("%02x", value:byte())
    end)
    local ticket = producer:beginSource({
      kind = "bytes",
      data = romBytes,
      displayName = "offer.nds",
      format = "nds",
    }, {
      {
        id = "service-offer-fixture",
        label = "Service offer fixture",
        displayName = "Synthetic service offer",
        sha1 = sha1,
        gameCode = meta.gameCode,
        expectedSize = meta.romSize,
      },
    }, "service-offer-fixture")
    local deadline = love.timer.getTime() + 15
    while ticket:status().state ~= "verified" do
      Assert.isTrue(ticket:status().state ~= "failed", "synthetic source admission succeeds")
      Assert.isTrue(love.timer.getTime() < deadline, "synthetic source admission settles")
      love.timer.sleep(0.001)
    end
    local transferred = ticket:takeSource()
    local verified = transferred.source or transferred
    local second = assert(service:select({ versionId = "heartgold" }))
    -- The synthetic source cannot match the selected profile identity, so
    -- the native session truthfully rejects the offer and reports the
    -- mismatch through the boot-source mapping instead of accepting it.
    local offered = service:offerSource(second, verified)
    Assert.isFalse(offered, "a mismatched verified source offer is rejected by the native session")
    Assert.isTrue(service:requestBootSource(second) == true, "the boot gate registers after the offer")
    service:update()
    local bootState = service:bootSourceStatus(second)
    Assert.equal(bootState, "source-required", "the mismatch maps to source-required, never to readiness")
    service:shutdown()
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

function T.stale_epochs_grant_no_rights_and_live_epochs_answer_honestly()
  local producer, service = nativeService()
  local ok, err = pcall(function()
    local epoch = assert(service:select({ versionId = "heartgold" }))
    awaitNativeStatistics(service, epoch)
    Assert.isNil(service:request(999, { requestKind = "milestone", name = "bootstrap", urgency = "required" }))
    local ready, failure = service:observe(999, { requestKind = "milestone", name = "bootstrap" })
    Assert.isNil(ready)
    Assert.isNil(failure)
    Assert.isNil(service:generationId(999))
    Assert.isNil(service:getCacheFs(999))
    Assert.isNil(service:firstPlayReady(999))
    Assert.isFalse(service:firstPlayReady(epoch), "a fresh epoch has not recorded first play")
    local barrier = assert(service:retire(epoch))
    Assert.isTrue(type(barrier) ~= "number", "the barrier is an opaque native token")
    Assert.isNil(service:request(epoch, { requestKind = "milestone", name = "bootstrap", urgency = "required" }))
    local retiredReady = service:observe(epoch, { requestKind = "milestone", name = "bootstrap" })
    Assert.isNil(retiredReady)
    service:shutdown()
    service:shutdown()
    Assert.isNil(service:select({ versionId = "heartgold" }), "a shut-down service selects nothing")
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

function T.duplicate_requests_promote_without_duplicating_demand()
  local producer, service = nativeService()
  local ok, err = pcall(function()
    local epoch = sourcelessSelect(service)
    awaitNativeStatistics(service, epoch)
    local selector = { requestKind = "milestone", name = "bootstrap", urgency = "near" }
    Assert.isTrue(service:request(epoch, selector) == true)
    Assert.isTrue(
      service:request(epoch, { requestKind = "milestone", name = "bootstrap", urgency = "required" }) == true
    )
    local deadline = love.timer.getTime() + 60
    local ready, failure
    while love.timer.getTime() < deadline do
      service:update()
      ready, failure = service:observe(epoch, { requestKind = "milestone", name = "bootstrap" })
      if ready ~= nil then
        break
      end
      love.timer.sleep(0.001)
    end
    Assert.isFalse(ready, "source-less demand fails causally, never reads ready")
    local failureText = tostring(failure):lower()
    Assert.isTrue(
      failureText:find("source", 1, true) ~= nil or failureText:find("rom", 1, true) ~= nil,
      "the causal missing-source error reaches the caller: " .. tostring(failure)
    )
    service:shutdown()
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

function T.invalid_selectors_are_refused_before_registration()
  local producer, service = nativeService()
  local ok, err = pcall(function()
    local epoch = assert(service:select({ versionId = "heartgold" }))
    Assert.throws(function()
      service:request(epoch, { requestKind = "milestone", urgency = "required" })
    end)
    Assert.throws(function()
      service:request(epoch, { requestKind = "milestone", name = "bootstrap", urgency = "whenever" })
    end)
    service:shutdown()
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

function T.boot_gate_is_unknown_before_request_and_source_required_without_a_source()
  local producer, service = nativeService()
  local ok, err = pcall(function()
    local epoch = sourcelessSelect(service)
    awaitNativeStatistics(service, epoch)
    Assert.isNil(service:bootSourceStatus(epoch), "the boot gate is unknown before it is requested")
    Assert.isTrue(service:requestBootSource(epoch) == true)
    local deadline = love.timer.getTime() + 30
    local status
    while love.timer.getTime() < deadline do
      service:update()
      status = service:bootSourceStatus(epoch)
      if status == "source-required" or status == "failed" then
        break
      end
      love.timer.sleep(0.001)
    end
    Assert.isTrue(
      status == "source-required" or status == "failed",
      "a source-less selection cannot pass the boot gate: " .. tostring(status)
    )
    service:shutdown()
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

-- Every live provisioner demand variant routes through the actual
-- service to a registered plan family: an unmapped kind or a missing
-- producer family fails here by name instead of at first consumer use.
function T.every_live_provisioner_demand_kind_routes_to_a_registered_family()
  local producer, service = nativeService()
  local ok, err = pcall(function()
    local epoch = sourcelessSelect(service)
    awaitNativeStatistics(service, epoch)
    local demands = {
      { requestKind = "milestone", name = "bootstrap", urgency = "required" },
      { requestKind = "logical-field", mapId = 0, urgency = "required" },
      { requestKind = "field", mapId = 0, urgency = "required" },
      { requestKind = "cell", matrixMemberId = 0, index = 0, urgency = "required" },
      { requestKind = "portrait", pageId = 0, urgency = "required" },
      { requestKind = "icon-page", pageId = 0, urgency = "required" },
      { requestKind = "audio-bank", bankId = 0, urgency = "required" },
      { requestKind = "battle-scene", sceneKey = "route1", urgency = "required" },
      { requestKind = "pokedex", urgency = "required" },
      { requestKind = "easy-chat", urgency = "required" },
      { requestKind = "battle-effect", effectKey = "effect", urgency = "required" },
      { requestKind = "battle-presentation", urgency = "required" },
      { requestKind = "battle-trainer-picture", trainerSelector = "front:ACE_TRAINER", urgency = "required" },
      { requestKind = "battle-ball", ballSelector = "ball:ITEM_POTION", urgency = "required" },
      { requestKind = "battle-evolution", urgency = "required" },
      { requestKind = "ending", urgency = "required" },
      { requestKind = "startup-walker", urgency = "required" },
      { requestKind = "opening-scene", sceneNumber = 1, urgency = "required" },
      { requestKind = "pokewalker", urgency = "required" },
      { requestKind = "alph-inscription", urgency = "required" },
      { requestKind = "alph-puzzle", urgency = "required" },
      { requestKind = "unown-report", urgency = "required" },
      { requestKind = "berry-pots", urgency = "required" },
      { requestKind = "safari-object-models", urgency = "required" },
      { requestKind = "safari-area-customizer", urgency = "required" },
      { requestKind = "safari-decoration", urgency = "required" },
      { requestKind = "voltorb-flip", urgency = "required" },
      { requestKind = "bug-contest-swap", urgency = "required" },
    }
    local failures = {}
    for _, selector in ipairs(demands) do
      local routed, cause = pcall(function()
        return service:request(epoch, selector)
      end)
      if not routed or cause ~= true then
        failures[#failures + 1] = selector.requestKind .. ": " .. tostring(cause)
      end
    end
    Assert.equal(#failures, 0, "every live demand kind routes: " .. table.concat(failures, "; "))
    service:shutdown()
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

-- Idle after retirement: ordinary service updates observe the retired
-- barrier and drop the retired session/barrier references as soon as
-- settlement is ready, without a new selection; a superseded epoch's
-- barrier mapping is cleaned when the next epoch retires.
function T.retired_epoch_settlement_is_reaped_by_update_without_a_new_selection()
  local producer, service = nativeService()
  local ok, err = pcall(function()
    local epoch = assert(service:select({ versionId = "heartgold" }))
    awaitNativeStatistics(service, epoch)
    local barrier = assert(service:retire(epoch))
    Assert.notNil(service._retired[epoch], "retirement keeps settlement refs until the barrier settles")
    local deadline = love.timer.getTime() + 15
    while service._retired[epoch] ~= nil and love.timer.getTime() < deadline do
      service:update()
      love.timer.sleep(0.001)
    end
    Assert.isNil(service._retired[epoch], "update reaps the settled retired epoch with no new selection")
    Assert.equal(service._barrierEpoch[barrier], epoch, "the reaped epoch keeps only its lightweight barrier record")
    Assert.equal(
      service:barrierStatus(epoch, barrier),
      "ready",
      "a holder still observes the settled barrier after the reaper ran"
    )
    -- A -> B with no C: retiring B supersedes an unobserved barrier
    -- mapping from A without leaking it.
    local second = assert(service:select({ versionId = "heartgold" }))
    awaitNativeStatistics(service, second)
    local secondBarrier = assert(service:retire(second))
    Assert.isNil(service._barrierEpoch[barrier], "a superseded barrier mapping is cleaned")
    Assert.equal(service._barrierEpoch[secondBarrier], second)
    service:shutdown()
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

-- Production order (App.update): the service update runs before the
-- modal waiter polls its barrier. Settlement observed by the
-- background reaper must release the heavy retired session without
-- consuming the waiter's acknowledgement: a still-held barrier keeps
-- reporting its terminal state to every wrapper minted for the epoch,
-- while foreign epochs/tokens stay rightless.
function T.retired_barrier_survives_the_reaper_for_its_holder()
  local producer, service = nativeService()
  local ok, err = pcall(function()
    -- Immediately ready barrier: no physical source work is outstanding.
    local epoch = assert(service:select({ versionId = "heartgold" }))
    awaitNativeStatistics(service, epoch)
    local barrier = assert(service:retire(epoch))
    local waiter = assert(service:quiesce(epoch), "a second wrapper for the same epoch is minted")
    service:update()
    Assert.isNil(service._retired[epoch], "the reaper releases the heavy retired session at settlement")
    Assert.equal(service:barrierStatus(epoch, waiter), "ready", "the waiter observes ready after the reaper")
    Assert.equal(service:barrierStatus(epoch, barrier), "ready", "the retire wrapper also observes ready")
    Assert.isNil(service:barrierStatus(epoch + 1, waiter), "a foreign epoch gains no rights from the record")
    Assert.isNil(service:barrierStatus(epoch, "not-a-barrier"), "a non-barrier token gains no rights")

    -- Delayed-ready barrier: boot-source work is outstanding at
    -- retirement. Repeating the production order (update, then poll)
    -- must never turn the waiter's pending/ready into nil.
    local second = assert(service:select({ versionId = "heartgold" }))
    awaitNativeStatistics(service, second)
    Assert.isTrue(service:requestBootSource(second) == true)
    local secondBarrier = assert(service:retire(second))
    local secondWaiter = assert(service:quiesce(second))
    local deadline = love.timer.getTime() + 15
    local status = nil
    while status ~= "ready" do
      service:update()
      status = service:barrierStatus(second, secondWaiter)
      Assert.isTrue(
        status == "pending" or status == "ready",
        "the waiter reads pending or ready, never nil: " .. tostring(status)
      )
      Assert.isTrue(love.timer.getTime() < deadline, "the delayed barrier settles for its waiter")
      if status ~= "ready" then
        love.timer.sleep(0.001)
      end
    end
    Assert.equal(
      service:barrierStatus(second, secondBarrier),
      "ready",
      "the delayed retire wrapper observes the same settlement"
    )
    service:shutdown()
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

-- A cell (or field) acquisition prefetch missed while walking blocks the
-- caller on the transport until the controller answers instead of raising
-- "is not ready" for a merely pending cell.
function T.cell_and_field_emergency_ensure_blocks_until_the_controller_answers()
  local DerivedAssetProvisioner = require("app.src.DerivedAssetProvisioner")
  local requests, updates, answerAt = {}, 0, 3
  local service = {
    select = function()
      return 1
    end,
    request = function(_, _, selector)
      requests[#requests + 1] = selector
      return 1
    end,
    observe = function()
      if updates >= answerAt then
        return true, nil
      end
      return nil, nil
    end,
    update = function()
      updates = updates + 1
      return { ordinary = 0 }
    end,
  }
  local provisioner = DerivedAssetProvisioner.new({ versionId = "heartgold", service = service })
  local host = provisioner:gameHost()
  local descriptor = { matrixMemberId = 0, index = 201 }
  Assert.isTrue(host.ensureCell(descriptor), "the emergency cell ensure returns once the controller answers")
  Assert.equal(updates, answerAt, "the transport is pumped until the cell answer arrives")
  Assert.equal(requests[1].requestKind, "cell", "the emergency demand names the cell")
  Assert.equal(requests[1].urgency, "required", "the emergency cell demand is required")
  Assert.equal(requests[1].matrixMemberId, 0, "the emergency cell demand carries its matrix member")
  Assert.equal(requests[1].index, 201, "the emergency cell demand carries its index")

  updates = 0
  Assert.isTrue(host.ensureField(48), "the emergency field ensure returns once the controller answers")
  Assert.equal(updates, answerAt, "the transport is pumped until the field answer arrives")
  Assert.equal(requests[#requests].requestKind, "field", "the emergency demand names the field")
  Assert.equal(requests[#requests].mapId, 48, "the emergency field demand carries its map")

  service.observe = function()
    return nil, "producer failed"
  end
  local ok, err = pcall(host.ensureCell, descriptor)
  Assert.isFalse(ok, "a controller failure still raises")
  Assert.equal(err, "producer failed", "the failure carries its cause")
end

return { tests = T }
