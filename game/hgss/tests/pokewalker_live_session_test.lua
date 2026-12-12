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
local SafariZone = require("libs.hgss.src.field.SafariZone")
local SafariZoneSave = require("libs.hgss.src.save.SafariZoneSave")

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

local function liveRuntime(world, monService, walkerState, saveId)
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
    playTime = { seconds = function()
      return 0
    end },
    playerData = {},
    fieldTravel = inert({ lastHealSpawn = "SPAWN_NEW_BARK" }),
    fashionCase = inert(),
    auxiliaryFieldUi = inert({ requested = "shown", state = "shown" }),
    bagService = inert(),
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
    roamerState = inert(EncounterSave.initial()),
    dexKnowledge = { bucket = function()
      return {}
    end },
    gameStats = { bucket = function()
      return {}
    end },
    easyChatState = inert(),
    gymMechanism = stableGymMechanism(),
    followingMonState = FollowingMonState.restore(nil),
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
  return world, service, state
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
  local preparation = assert(service:preparePcChanges(
    { partyRevision = service:partyRevision(), boxRevision = service:boxRevision() },
    { boxUpdates = { { box = 0, slot = 5, mon = intruder } } }
  ))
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
  local preparation = assert(service:preparePcChanges(
    { partyRevision = service:partyRevision(), boxRevision = service:boxRevision() },
    { boxUpdates = { { box = 0, slot = 5, mon = intruder } } }
  ))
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
  local preparation = assert(service:preparePcChanges(
    { partyRevision = service:partyRevision(), boxRevision = service:boxRevision() },
    { boxUpdates = { { box = 0, slot = 5, mon = intruder } } }
  ))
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
  Assert.isTrue(session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok, "live departure succeeds")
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
  Assert.isTrue(restored:depart(0, 0, 0, restored:view().revision, { observation = world.source:snapshot() }).ok, "the restored timeline can depart again")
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
  Assert.isTrue(session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok, "live departure succeeds")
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

return { tests = T }
