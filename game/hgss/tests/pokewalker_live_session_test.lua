-- Live walker transfers: a bound session borrows the field's mon service
-- and walker state, moves ownership in memory only, and leaves durability
-- to the ordinary field save. Discarding unsaved play rolls the companion
-- back with the whole saved record; the ordinary capture publishes it like
-- every other domain bucket. Unrelated field owners are inert doubles, the
-- established component pattern; the mon service, walker state, save
-- coordinator capture, and store are production code.

local Assert = require("tests.support.Assert")
local EncounterSave = require("libs.hgss.src.save.EncounterSave")
local FieldSaveCoordinator = require("game.hgss.src.field.FieldSaveCoordinator")
local Fixture = require("tests.support.PokewalkerFixture")
local FollowingMonState = require("libs.hgss.src.save.FollowingMonState")
local PokeathlonSave = require("libs.hgss.src.save.PokeathlonSave")
local BerryPotsSave = require("libs.hgss.src.save.BerryPotsSave")
local SafariZone = require("libs.hgss.src.field.SafariZone")
local SafariZoneSave = require("libs.hgss.src.save.SafariZoneSave")
local BattleFrontierRecords = require("libs.hgss.src.save.BattleFrontierRecords")

local T = {}

local function inert(captured, methods)
  local owner = { _captured = captured or {} }
  function owner:capture()
    return Fixture.copy(self._captured)
  end
  for name, method in pairs(methods or {}) do
    owner[name] = method
  end
  return owner
end

-- The capture gates consult these two owners beyond capture(): the Day
-- Care hatch claim and the gym mechanism stability predicate.
local function stableDaycare()
  return inert({}, {
    activeHatch = function()
      return nil
    end,
  })
end

local function stableGymMechanism()
  return inert({}, {
    isStableForSave = function()
      return true
    end,
  })
end

-- An empty script scheduler double for the capture-time script snapshot:
-- no live environments, instances, or tasks, with the initial counters.
local function emptyScheduler()
  return {
    liveInstances = function()
      return {}
    end,
    environments = function()
      return {}
    end,
    tasks = function()
      return {}
    end,
    counters = function()
      return { nextEnvironmentId = 1, nextInstanceId = 1, nextTaskId = 1 }
    end,
  }
end

local function liveRuntime(world, monService, walkerState, saveId, services)
  return {
    saveId = saveId or world.saveId,
    versionId = "heartgold",
    savePublished = true,
    monService = monService,
    pokewalkerState = walkerState,
    battleCoordinator = {
      activeBattle = function()
        return nil
      end,
      hasLaunch = function()
        return false
      end,
    },
    pokegearState = inert(),
    session = {
      tick = 0,
      player = { motion = "idle", fieldX = 1, fieldZ = 2, worldY = 0, surfaceId = 0, facing = "south" },
      currentMap = { mapId = 60, terrainDependencyHash = "terrain-heartgold", effectiveWeatherId = 1 },
      mapEntryController = {
        isActive = function()
          return false
        end,
      },
    },
    scripts = {
      worldState = inert({ flags = {}, variables = {}, objects = {}, rng = { state = 1, calls = 0 } }),
      scheduler = emptyScheduler(),
    },
    actors = inert({}, {
      captureObjects = function()
        return {}
      end,
    }),
    playTime = {
      seconds = function()
        return 0
      end,
    },
    playerData = {},
    fieldTravel = inert({ lastHealSpawn = "SPAWN_NEW_BARK" }),
    fashionCase = inert(),
    auxiliaryFieldUi = inert({ requested = "shown", state = "shown" }),
    bagService = services ~= nil and services.bag or inert(),
    martService = inert(),
    sysInfo = inert(),
    hallOfFame = inert(),
    mailbox = inert(),
    photoAlbum = inert(),
    safariZone = SafariZone.new({ saved = SafariZoneSave.initial(1) }),
    pokeathlonSave = PokeathlonSave.restore(PokeathlonSave.initial()),
    fieldPoison = inert({ steps = 0 }),
    fieldFriendship = inert({ steps = 0 }),
    daycare = stableDaycare(),
    battlePoints = inert(),
    battleFrontierRecords = inert(BattleFrontierRecords.new():bucket(), {
      bucket = function(self)
        return Fixture.copy(self._captured)
      end,
    }),
    roamerState = inert(EncounterSave.initial()),
    dexKnowledge = services ~= nil and services.dex or {
      bucket = function()
        return {}
      end,
    },
    gameStats = {
      bucket = function()
        return {}
      end,
    },
    easyChatState = inert(),
    gymMechanism = stableGymMechanism(),
    followingMonState = FollowingMonState.restore(nil),
    berryPots = inert(BerryPotsSave.initial()),
  }
end

local function openLive(world, monService, walkerState, overrides)
  local opts = {
    monService = monService,
    pokewalkerState = walkerState,
    stepSource = world.source,
    courses = world.courses,
    saveId = world.saveId,
    versionId = "heartgold",
    bagService = Fixture.makeBagService(world.context, world.record.bag),
    dexKnowledge = Fixture.makeDexKnowledge(world.context, world.record.pokedex),
    receiptContext = {
      catalog = world.context.monCatalog,
      profile = Fixture.copy(Fixture.PROFILE),
      game = "heartgold",
      language = "english",
      charmap = world.context.charmap,
    },
    dateProvider = world.context.dateProvider,
    storyEligible = function()
      return true
    end,
    nationalDex = function()
      return false
    end,
  }
  for key, value in pairs(overrides or {}) do
    opts[key] = value
  end
  return Fixture.sessionModule().openLive(opts)
end

local function captureRecord(runtime)
  local coordinator = FieldSaveCoordinator.new(runtime)
  local record, reason = coordinator:capture(true)
  assert(record ~= nil, reason)
  return record
end

local function liveWorld(total)
  local world = Fixture.newWorld({ total = total or 0 })
  local service = Fixture.makeMonService(world.context, world.record.mons)
  local state = Fixture.stateModule().restore(world.record.pokewalker)
  local bag = Fixture.makeBagService(world.context, world.record.bag)
  local dex = Fixture.makeDexKnowledge(world.context, world.record.pokedex)
  return world, service, state, bag, dex
end

local function stageLiveRewards(state, rewards)
  local bucket = state:capture()
  Assert.notNil(bucket.active, "live reward staging needs an away companion")
  for key, value in pairs(rewards) do
    bucket.active[key] = Fixture.copy(value)
  end
  state:replace(bucket)
end

function T.live_departure_and_recall_move_ownership_without_store_writes()
  local world, service, state = liveWorld(100)
  local session = openLive(world, service, state)
  Assert.equal(session:view().mode, "live", "a live session reports its persistence mode")

  local departed = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "live departure succeeds against borrowed owners")
  Assert.isNil(service:boxMon(0, 0), "the live box releases the departed mon immediately")
  Assert.equal(state:capture().active.mon.personality, world.boxedMon.personality, "the live bucket owns the mon")
  Assert.equal(world.wrappedStore.saves, 0, "live departure writes nothing to the store")

  world.source.total = 121
  local refreshed = session:refresh()
  Assert.isTrue(refreshed.ok, "live refresh reconciles in memory")
  Assert.equal(session:view().active.steps, 21, "twenty-one new steps credit")
  Assert.equal(session:view().active.watts, 1, "Watts derive live")
  Assert.equal(session:view().active.remainder, 1, "the remainder derives live")
  Assert.equal(world.wrappedStore.saves, 0, "live refresh still writes nothing")

  local recalled = session:recall(session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(recalled.ok, "live recall succeeds")
  Assert.equal(recalled.result.steps, 21, "live recall settles the in-memory stroll")
  Assert.notNil(service:boxMon(0, 0), "the live box owns the returned mon again")
  Assert.isNil(state:capture().active, "the live bucket clears on recall")
  Assert.equal(world.wrappedStore.saves, 0, "live recall writes nothing either")
  session:close()
end

function T.live_stale_box_revision_refuses_without_touching_either_owner()
  local world, service, state = liveWorld(0)
  local session = openLive(world, service, state)
  local view = session:view()

  local intruder = Fixture.makeMon(world.catalog, "EEVEE", 5, "OTHER")
  local preparation = assert(
    service:preparePcChanges(
      { partyRevision = service:partyRevision(), boxRevision = service:boxRevision() },
      { boxUpdates = { { box = 0, slot = 5, mon = intruder } } }
    )
  )
  preparation.publish()

  local refused = session:depart(0, 0, 0, view.revision, { observation = world.source:snapshot() })
  Assert.isFalse(refused.ok, "a box that moved under the picker refuses departure")
  Assert.equal(refused.reason, "stale", "the refusal names staleness")
  Assert.isNil(state:capture().active, "the walker bucket is unchanged")
  Assert.notNil(service:boxMon(0, 0), "the selected mon never moved")
  session:close()
end

-- A view taken after the box moved under an open session reports the
-- current box revision but must not re-baseline the tracked picker
-- snapshot: departing with the pre-mutation revision still refuses stale.
function T.view_after_an_external_box_change_does_not_rebaseline_departure()
  local world, service, state = liveWorld(0)
  local session = openLive(world, service, state)
  local view = session:view()

  local intruder = Fixture.makeMon(world.catalog, "EEVEE", 5, "OTHER")
  local preparation = assert(
    service:preparePcChanges(
      { partyRevision = service:partyRevision(), boxRevision = service:boxRevision() },
      { boxUpdates = { { box = 0, slot = 5, mon = intruder } } }
    )
  )
  preparation.publish()

  local refreshed = session:view()
  Assert.equal(refreshed.boxRevision, service:boxRevision(), "the view reports the current box revision")
  Assert.equal(refreshed.revision, view.revision, "reading a view moves no session revision")

  local refused = session:depart(0, 0, 0, view.revision, { observation = world.source:snapshot() })
  Assert.isFalse(refused.ok, "a view after the external change does not clear staleness")
  Assert.equal(refused.reason, "stale", "the refusal names staleness")
  Assert.isNil(state:capture().active, "the walker bucket is unchanged")
  Assert.notNil(service:boxMon(0, 0), "the selected mon never moved")
  Assert.equal(service:boxMon(0, 5).personality, intruder.personality, "the external box change is preserved")
  session:close()
end

function T.view_after_an_external_box_change_does_not_rebaseline_recall()
  local world, service, state = liveWorld(0)
  local session = openLive(world, service, state)
  local departed = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "live departure succeeds")
  local revision = departed.view.revision

  local intruder = Fixture.makeMon(world.catalog, "EEVEE", 5, "OTHER")
  local preparation = assert(
    service:preparePcChanges(
      { partyRevision = service:partyRevision(), boxRevision = service:boxRevision() },
      { boxUpdates = { { box = 0, slot = 5, mon = intruder } } }
    )
  )
  preparation.publish()

  session:view()
  local refused = session:recall(revision, { observation = world.source:snapshot() })
  Assert.isFalse(refused.ok, "a view after the external change does not clear recall staleness")
  Assert.equal(refused.reason, "stale", "the refusal names staleness")
  Assert.equal(state:capture().active.mon.personality, world.boxedMon.personality, "the companion stays away")
  Assert.isNil(service:boxMon(0, 0), "no copy returns to the departed slot")
  Assert.equal(service:boxMon(0, 5).personality, intruder.personality, "the external box change is preserved")
  session:close()
end

-- The live candidate validates once, while it is staged; adoption after
-- the prepared box publication runs no further validation, so a second
-- validation pass can neither be needed nor fail between the adoptions.
function T.live_commit_validates_the_candidate_once_before_publishing()
  local world, service, state = liveWorld(0)
  local session = openLive(world, service, state)
  local view = session:view()

  local State = Fixture.stateModule()
  local original = State.validateBucket
  local calls = 0
  State.validateBucket = function(bucket)
    calls = calls + 1
    if calls > 1 then
      error("bucket validation must not run again during live adoption", 0)
    end
    return original(bucket)
  end
  local ok, result = pcall(function()
    return session:depart(0, 0, 0, view.revision, { observation = world.source:snapshot() })
  end)
  State.validateBucket = original

  Assert.isTrue(ok, "live adoption has no validation failure path: " .. tostring(result))
  Assert.isTrue(result.ok, "live departure succeeds with the candidate validated once")
  Assert.equal(calls, 1, "the candidate is validated once, before publication")
  Assert.isNil(service:boxMon(0, 0), "the live box released the departed mon")
  Assert.equal(state:capture().active.mon.personality, world.boxedMon.personality, "the live bucket owns the mon")
  session:close()
end

function T.ordinary_capture_publishes_the_live_stroll_and_discard_rolls_it_back()
  local world, service, state = liveWorld(50)
  local baseline = world:reload()
  local runtime = liveRuntime(world, service, state)

  local session = openLive(world, service, state)
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "live departure succeeds"
  )
  session:close()

  local record = captureRecord(runtime)
  Assert.notNil(record.pokewalker, "ordinary capture carries the walker bucket")
  Assert.equal(record.pokewalker.active.mon.personality, world.boxedMon.personality, "the captured bucket owns the mon")
  local capturedBoxes = record.mons.boxes.boxes[1]
  Assert.isFalse(capturedBoxes.slots[1], "the captured PC releases the departed slot")

  world.store:save(record)
  local reloaded = world:reload()
  Assert.notNil(reloaded.pokewalker.active, "the saved stroll survives reload")

  -- Crash/discard: owners rebuilt from the pre-departure baseline lose the
  -- stroll together with every other unsaved change.
  local restoredService = Fixture.makeMonService(world.context, baseline.mons)
  local restoredState = Fixture.stateModule().restore(baseline.pokewalker)
  Assert.isNil(restoredState:capture().active, "discard restores the prior empty stroll")
  Assert.notNil(restoredService:boxMon(0, 0), "discard restores the boxed mon")
  world.source.total = 90
  local restored = openLive(world, restoredService, restoredState)
  Assert.isTrue(
    restored:depart(0, 0, 0, restored:view().revision, { observation = world.source:snapshot() }).ok,
    "the restored timeline can depart again"
  )
  Assert.equal(restored:view().active.steps, 0, "steps observed before the new departure never credit")
  Assert.equal(restored:view().active.checkpoint.total, 90, "the new checkpoint freezes the current sample")
  restored:close()

  -- The saved timeline instead credits the restored checkpoint exactly once.
  local savedService = Fixture.makeMonService(world.context, reloaded.mons)
  local savedState = Fixture.stateModule().restore(reloaded.pokewalker)
  local saved = openLive(world, savedService, savedState)
  saved:refresh()
  Assert.equal(saved:view().active.steps, 40, "the saved timeline credits from its restored checkpoint")
  saved:refresh()
  Assert.equal(saved:view().active.steps, 40, "the same ledger sample credits the restored timeline once")
  saved:close()
end

function T.ordinary_save_failure_preserves_durable_and_live_owners()
  local world, service, state = liveWorld(0)
  local runtime = liveRuntime(world, service, state)
  local session = openLive(world, service, state)
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "live departure succeeds"
  )
  session:close()

  local before = world:reload()
  local record = captureRecord(runtime)
  world.wrappedStore.failSave = true
  local ok = pcall(function()
    return world.wrappedStore:save(record)
  end)
  Assert.isFalse(ok, "the injected ordinary-save failure surfaces")
  Assert.deepEqual(world:reload(), before, "the durable record is unchanged after the failed save")
  Assert.notNil(state:capture().active, "the live bucket keeps the companion after the failed save")
  Assert.isNil(service:boxMon(0, 0), "the live box keeps its adopted state")

  world.wrappedStore.failSave = false
  world.wrappedStore:save(record)
  Assert.notNil(world:reload().pokewalker.active, "the retried ordinary save publishes the stroll")
end

function T.unpublished_new_game_enters_the_walker_without_publishing()
  local world, service, state = liveWorld(10)
  local reservedId = world.store:reserve()
  local runtime = liveRuntime(world, service, state, reservedId)
  runtime.savePublished = false

  local session = openLive(world, service, state, { saveId = reservedId })
  local departed = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "an unpublished eligible field can depart")
  session:close()
  Assert.equal(world.wrappedStore.saves, 0, "entering the walker publishes nothing")

  local record = captureRecord(runtime)
  world.store:publishFirst(record)
  local listed = world.store:load(reservedId)
  Assert.notNil(listed.pokewalker.active, "the first ordinary publication carries the stroll")
end

function T.live_receive_and_recall_transfer_through_borrowed_owners()
  local world, service, state, bag, dex = liveWorld(0)
  local session = openLive(world, service, state, { bagService = bag, dexKnowledge = dex })
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "live departure succeeds"
  )
  stageLiveRewards(state, {
    watts = 37,
    items = { "POTION", "ETHER" },
    catches = { Fixture.catchRecord(5, 555), Fixture.catchRecord(6, 777) },
  })

  local received = Fixture.receiveGifts(session, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(received.ok, "live receive gifts succeeds: " .. tostring(received.reason))
  Assert.equal(bag:quantity("POTION"), 1, "the borrowed Bag gains the retained potion")
  Assert.equal(bag:quantity("ETHER"), 1, "the borrowed Bag gains the retained ether")
  Assert.isTrue(dex:isCaught("CHIKORITA"), "the borrowed Dex registers the first catch")
  Assert.isTrue(dex:isCaught("PICHU"), "the borrowed Dex registers the second catch")
  local caught = service:boxMon(0, 0)
  Assert.notNil(caught, "the received catch lands in the original box")
  Assert.equal(caught.species, "CHIKORITA", "the first retained catch is stored first")
  Assert.equal(caught.met.location, 233, "the live catch carries the receipt location")
  local active = state:capture().active
  Assert.notNil(active, "live receive gifts keeps the companion away")
  Assert.equal(active.watts, 0, "the received balance leaves the live stroll")
  Assert.deepEqual(active.items, {}, "the live carry empties on receipt")
  Assert.deepEqual(active.catches, {}, "the live catches empty on receipt")
  Assert.equal(world.wrappedStore.saves, 0, "live receipt writes nothing to the store")

  -- The ordinary field capture carries the borrowed owners as they stand.
  local runtime = liveRuntime(world, service, state, world.saveId, { bag = bag, dex = dex })
  local captured = captureRecord(runtime)
  Assert.equal(Fixture.bagQuantity(world.context, captured, "POTION"), 1, "the field capture carries the received item")
  Assert.isTrue(Fixture.dexCaught(world.context, captured, "PICHU"), "the field capture carries the Dex registration")
  Assert.notNil(captured.pokewalker.active, "the field capture keeps the stroll away")

  stageLiveRewards(state, { watts = 20, items = { "POTION" }, catches = {} })
  local recalled = session:recall(session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(recalled.ok, "live recall succeeds: " .. tostring(recalled.reason))
  Assert.equal(recalled.result.destination.box, 0, "the companion returns toward its original box")
  Assert.equal(recalled.result.destination.slot, 4, "the occupied catch slot is never reused")
  Assert.equal(service:boxMon(0, 4).personality, world.boxedMon.personality, "the settled companion is stored")
  Assert.equal(bag:quantity("POTION"), 2, "the recall receipt stacks the second potion")
  Assert.equal(state:capture().lifetimeWatts, 57, "both receipts bank their net balances once")
  Assert.isNil(state:capture().active, "live recall clears the stroll")
  Assert.equal(world.wrappedStore.saves, 0, "live recall writes nothing either")
  session:close()

  local finalRecord = captureRecord(runtime)
  world.store:save(finalRecord)
  local reloaded = world:reload()
  Assert.equal(Fixture.bagQuantity(world.context, reloaded, "POTION"), 2, "the saved record restores the received Bag")
  Assert.isTrue(Fixture.dexCaught(world.context, reloaded, "CHIKORITA"), "the saved record restores the Dex")
  Assert.isNil(reloaded.pokewalker.active, "the saved record restores the ended stroll")
end

function T.live_durable_bucket_publications_notify_the_host()
  local world, service, state = liveWorld(0)
  local commits = 0
  local session = openLive(world, service, state, {
    onLiveCommit = function()
      commits = commits + 1
    end,
  })
  local function bump(label, action)
    local before = commits
    local result = action()
    Assert.isTrue(result == nil or result.ok, label .. " succeeds: " .. tostring(result and result.reason))
    Assert.equal(commits, before + 1, label .. " notifies the field host")
  end
  bump("granting an event course", function()
    return session:grantEventCourse(21, session:view().revision)
  end)
  bump("live departure", function()
    return session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  end)
  world.source.total = 100
  bump("stepped refresh", function()
    return session:refresh()
  end)
  bump("starting an activity", function()
    return session:beginActivity("dowsing", session:view().revision)
  end)
  local activityId = session:view().active.activity.id
  bump("abandoning an activity", function()
    return session:applyActivity(activityId, { kind = "abandon" }, session:view().revision)
  end)
  bump("live recall", function()
    return session:recall(session:view().revision, { observation = world.source:snapshot() })
  end)
  bump("live erase with nobody away", function()
    return session:eraseRecords(session:view().revision)
  end)
  session:close()

  local second = openLive(world, service, state, {
    onLiveCommit = function()
      commits = commits + 1
    end,
  })
  Assert.isTrue(
    second:depart(0, 1, 0, second:view().revision, { observation = world.source:snapshot() }).ok,
    "second live departure succeeds"
  )
  world.source.total = 200
  Assert.isTrue(second:refresh().ok, "second stroll credits steps")
  Assert.isTrue(second:beginActivity("dowsing", second:view().revision).ok, "second activity starts")
  local closeBefore = commits
  second:close()
  Assert.equal(commits, closeBefore + 1, "closing a live attempt abandons it durably through the host")
end

function T.live_capacity_and_bag_failures_change_no_borrowed_owner()
  local world, service, state, bag, dex = liveWorld(0)
  local session = openLive(world, service, state, { bagService = bag, dexKnowledge = dex })
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "live departure succeeds"
  )
  stageLiveRewards(state, {
    watts = 5,
    items = { "POTION" },
    catches = { Fixture.catchRecord(5, 555), Fixture.catchRecord(6, 777) },
  })

  local stale = Fixture.receiveGifts(session, session:view().revision + 1, { observation = world.source:snapshot() })
  Assert.isFalse(stale.ok, "a stale live receipt revision is refused")
  Assert.equal(stale.reason, "stale", "the refusal names staleness")
  Assert.equal(bag:quantity("POTION"), 0, "the stale receipt touches no Bag")

  -- Fill every box but the departed slot through the real PC staging.
  local updates = {}
  for box = 0, service:boxCount() - 1 do
    for slot = 0, 29 do
      if box ~= 0 or slot ~= 0 then
        updates[#updates + 1] = { box = box, slot = slot, mon = Fixture.copy(world.secondBoxed) }
      end
    end
  end
  local fill = assert(
    service:preparePcChanges(
      { partyRevision = service:partyRevision(), boxRevision = service:boxRevision() },
      { boxUpdates = updates }
    )
  )
  fill.publish()
  session:close()

  local blocked = openLive(world, service, state, { bagService = bag, dexKnowledge = dex })
  local dexRevision = dex:revision()
  local bucketBefore = state:capture()
  local refused = Fixture.receiveGifts(blocked, blocked:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(refused.ok, "one free slot cannot hold both retained catches")
  Assert.equal(refused.reason, "storage_full", "the refusal names full storage")
  Assert.equal(bag:quantity("POTION"), 0, "the capacity refusal touches no Bag")
  Assert.equal(dex:revision(), dexRevision, "the capacity refusal touches no Dex")
  Assert.deepEqual(state:capture(), bucketBefore, "the capacity refusal keeps every retained reward")
  Assert.equal(world.wrappedStore.saves, 0, "the refusal writes nothing")
  blocked:close()

  local freeing = assert(
    service:preparePcChanges(
      { partyRevision = service:partyRevision(), boxRevision = service:boxRevision() },
      { boxUpdates = { { box = 0, slot = 1, mon = false }, { box = 0, slot = 2, mon = false } } }
    )
  )
  freeing.publish()
  local retry = openLive(world, service, state, { bagService = bag, dexKnowledge = dex })
  Assert.isTrue(
    Fixture.receiveGifts(retry, retry:view().revision, { observation = world.source:snapshot() }).ok,
    "the live receipt succeeds once every catch fits"
  )
  Assert.equal(bag:quantity("POTION"), 1, "the retried receipt transfers once")
  retry:close()
end

function T.live_bag_full_refusal_keeps_the_stroll_and_dex_untouched()
  local world, service, state = liveWorld(0)
  local stuffedBag = Fixture.copy(world.record.bag)
  stuffedBag.pockets.medicine = { { item = "POTION", quantity = 999 } }
  local bag = Fixture.makeBagService(world.context, stuffedBag)
  local dex = Fixture.makeDexKnowledge(world.context, world.record.pokedex)
  local session = openLive(world, service, state, { bagService = bag, dexKnowledge = dex })
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "live departure succeeds"
  )
  stageLiveRewards(state, {
    watts = 5,
    items = { "POTION" },
    catches = { Fixture.catchRecord(5, 555) },
  })
  local dexRevision = dex:revision()
  local bucketBefore = state:capture()

  local refused = Fixture.receiveGifts(session, session:view().revision, { observation = world.source:snapshot() })
  Assert.isFalse(refused.ok, "a full Bag refuses the live receipt")
  Assert.equal(refused.reason, "bag_full", "the refusal names the full Bag")
  Assert.equal(dex:revision(), dexRevision, "the refused receipt registers no Dex facts")
  Assert.deepEqual(state:capture(), bucketBefore, "the refused receipt keeps every retained reward")
  Assert.isNil(service:boxMon(0, 0), "the refused receipt stores no catch")
  session:close()

  Assert.isTrue(bag:take("POTION", 998), "the player-side fix frees stack room")
  local retry = openLive(world, service, state, { bagService = bag, dexKnowledge = dex })
  Assert.isTrue(
    Fixture.receiveGifts(retry, retry:view().revision, { observation = world.source:snapshot() }).ok,
    "the live receipt succeeds once the Bag admits the item"
  )
  Assert.equal(bag:quantity("POTION"), 2, "the retried stack gains the retained potion")
  Assert.isTrue(dex:isCaught("CHIKORITA"), "the retried receipt registers the catch")
  retry:close()
end

return { tests = T }
