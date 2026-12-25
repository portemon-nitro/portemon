-- Field runtime battle ownership: explicit launches run the application
-- lifetime to commit and return, failed battles fault loudly instead of
-- resuming the story, prepared encounters are consumed exactly once, and
-- only one battle runs at a time. Most of the suite drives the runtime
-- through a focused composition fake; the two boot witnesses below
-- construct the real cache-backed runtime and prove field boot serves live
-- encounters and launches generated trainers through public behavior before
-- any field step or launch can ask for battle work.

local Assert = require("tests.support.Assert")
local GameStats = require("libs.hgss.src.mons.GameStats")
local FieldRuntimeFixture = require("tests.support.FieldRuntimeFixture")
local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldOverworldLifecycle = require("libs.hgss.src.field.FieldOverworldLifecycle")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldBattleCoordinator = require("game.hgss.src.field.FieldBattleCoordinator")
local GameVersion = require("romdump.src.source.GameVersion")
local PlayTime = require("libs.hgss.src.save.PlayTime")
local RomImporter = require("romdump.src.source.RomImporter")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local ScenarioFactory = require("libs.hgss.src.battle.HgssBattleScenarioFactory")
local SessionFixture = require("libs.battle.tests.session_fixture")

local T = {}

local function headlessPort(record)
  return {
    enter = function(_)
      record.enters = record.enters + 1
      return true
    end,
    -- The five-operation port delivers detached packets; the fake
    -- unwraps their ordered events so kernel-event probes keep reading
    -- the same payloads.
    present = function(packet)
      for _, event in ipairs(packet.events) do
        record.frames[#record.frames + 1] = event
      end
    end,
    ready = function()
      return true
    end,
    leave = function(_)
      record.leaves = record.leaves + 1
      return true
    end,
    dispose = function()
      record.disposed = record.disposed + 1
    end,
  }
end

local function fakeRuntime(overrides)
  local battleFlags = {}
  local runtime = FieldRuntimeFixture.withApricornDateOwner(setmetatable({
    fontDef = { glyphs = { [0] = { advance = 8 } }, charmap = CatalogFixture.CHARMAP, lineHeight = 16 },
    battleRuntime = nil,
    _battleLaunch = nil,
    _battleReceipts = {},
    overworld = FieldOverworldLifecycle.new(),
    battlePresentation = nil,
    pendingEncounterId = nil,
    pendingEncounter = nil,
    _lastBattleResult = nil,
    _encounters = nil,
    _launchCounter = nil,
    monService = {
      partyRevision = function()
        return 7
      end,
      boxHasSpace = function()
        return true
      end,
    },
    pokegearState = {
      readPhone = function()
        return { contacts = {}, triggers = {} }
      end,
    },
    session = {
      setBattleActive = function(_, active)
        battleFlags[#battleFlags + 1] = active
      end,
    },
    scripts = {
      worldState = {
        rng = {
          nextRaw = function()
            return 0
          end,
        },
      },
    },
    eventState = {
      isFlagSet = function()
        return false
      end,
    },
    localClock = {
      nowLocal = function()
        return { year = 2026, month = 10, day = 9, hour = 12 }
      end,
    },
    -- Presented launches read the player narration pace and the profile
    -- gender; production boot always composes both, so the composition
    -- fake carries them too.
    playerData = { options = { textSpeed = "mid", textFrame = 0 }, profile = CatalogFixture.profile() },
  }, FieldRuntime))
  for key, value in pairs(overrides or {}) do
    runtime[key] = value
  end
  -- Production boot always owns live game stats, and the committed-step
  -- player doubles here walk rather than ride.
  runtime.gameStats = runtime.gameStats or GameStats.new({ species = { CHIKORITA = true } })
  runtime.actors.dispose = runtime.actors.dispose or function() end
  local player = runtime.player
  if player ~= nil and player.takeBikedSteps == nil then
    function player.takeBikedSteps()
      return 0
    end
  end
  local coordinator = FieldBattleCoordinator.new(runtime)
  for _, key in ipairs({
    "battleRuntime",
    "battlePresentation",
    "_battleLaunch",
    "_battleReceipt",
    "_lastBattleResult",
    "_battlePresentationFactory",
    "_battlePresentationBindingId",
    "_battlePresentationWithdrawn",
  }) do
    coordinator[key] = runtime[key]
    runtime[key] = nil
  end
  runtime.battleCoordinator = coordinator
  return runtime, battleFlags
end

local function wildScenario()
  return ScenarioFactory.fromEncounter({ species = "TOTODILE", level = 4 }, {})
end

---@param record table full mon-domain record under test preparation
---@return table the same record striking with a single known move
local function tackleOnly(record)
  record.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  return record
end

---@param species string
---@param level integer
---@param seed integer
---@return table full mon-domain record
local function foeRecord(species, level, seed)
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(seed, catalog)
  return tackleOnly(factory:createNormal(CatalogFixture.normalRequest({ species = species, level = level })))
end

---@return table party owner holding one fixed lead
local function newPartyOwner(lead, catalog)
  local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
  catalog = catalog or CatalogFixture.makeCatalog()
  local owner = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0x22222222):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
    mapSection = 7,
    date = CatalogFixture.metDate(),
  })
  Assert.isTrue(
    owner:addMon(lead or foeRecord("CHIKORITA", 5, 0x33333333)),
    "the owned lifetime needs its live party lead"
  )
  return owner
end

local function catalogWithTrick()
  local Catalog = require("libs.mons.src.MonCatalog")
  local root = CatalogFixture.buildAssetRoot()
  local trick = {}
  for key, value in pairs(root.moves.TACKLE) do
    trick[key] = value
  end
  trick.nativeId = 271
  trick.name = "Trick"
  root.moves.TRICK = trick
  return Catalog.new(root, CatalogFixture.makeItemCatalog())
end

local function wildRequest(id)
  return { id = id or "launch-field-1", kind = "wild", payload = { species = "TOTODILE", level = 4 } }
end

local function driveToSettled(runtime, battle, firstMoveSlot, laterMoveSlot)
  local ticks = 0
  local submittedAction = false
  while battle:status().phase ~= "complete" and battle:status().phase ~= "failed" and ticks < 200 do
    runtime:updateBattle()
    battle = runtime.battleCoordinator:activeBattle() or battle
    local current = battle:status()
    if current.phase == "running" and current.request ~= nil then
      local choices = {}
      for _, actor in ipairs(current.request.actors) do
        local moveSlot = submittedAction and laterMoveSlot or firstMoveSlot
        choices[#choices + 1] = SessionFixture.attackChoice(actor, moveSlot or 0, SessionFixture.positionTarget(2))
      end
      local accepted, err = battle:submit(SessionFixture.replyFor(current.request, choices))
      Assert.isTrue(accepted, "field-driven decisions answer: " .. tostring(err))
      submittedAction = true
    end
    ticks = ticks + 1
  end
  return battle:status()
end

function T.startBattle_commits_trick_held_item_exchange_to_the_party()
  local catalog = catalogWithTrick()
  local playerFactory = CatalogFixture.makeFactory(0x33333333, catalog)
  local player = playerFactory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA", level = 5 }))
  player.moves = {
    { move = "TRICK", pp = 10, ppUps = 0 },
    { move = "TACKLE", pp = 35, ppUps = 0 },
  }
  player.heldItem = "SITRUS_BERRY"
  local party = newPartyOwner(player, catalog)
  local runtime = fakeRuntime({ monService = party })
  local foe = foeRecord("TOTODILE", 4, 0x5EED0004)
  foe.heldItem = "CHERI_BERRY"
  local request = { id = "launch-trick-items", kind = "wild", payload = { species = "TOTODILE", level = 4, mon = foe } }
  local scenario = ScenarioFactory.fromEncounter(request.payload, {
    party = party,
    player = { trainerId = 99, trainerName = "MINT", language = "french", trainerClassKey = "PKMN_TRAINER_ETHAN" },
  })
  local portRecord = { enters = 0, frames = {}, leaves = 0, disposed = 0 }
  local battle =
    runtime:startBattle({ request = request, scenario = scenario, presentation = headlessPort(portRecord) })

  local finished = driveToSettled(runtime, battle, 0, 1)

  Assert.equal(finished.phase, "complete")
  local swapped = false
  for _, event in ipairs(portRecord.frames) do
    if event.kind == "item-intent" and event.cause.key == "TRICK" then
      swapped = true
    end
  end
  Assert.isTrue(swapped, "the production move path executes Trick")
  Assert.equal(party:partyMon(0).heldItem, "CHERI_BERRY", "BattleRuntime commits the received held item")
end

function T.startBattle_runs_the_owned_lifetime_to_commit_and_return()
  local party = newPartyOwner()
  local runtime, battleFlags = fakeRuntime({ monService = party })
  local portRecord = { enters = 0, frames = {}, leaves = 0, disposed = 0 }
  local foe = foeRecord("TOTODILE", 4, 0x5EED0004)
  local request = { id = "launch-field-1", kind = "wild", payload = { species = "TOTODILE", level = 4, mon = foe } }
  -- The lifetime now runs through knockout rewards under the corrected
  -- battle laws, so the scenario carries the same detached player
  -- identity the resolution suites use.
  local scenario = ScenarioFactory.fromEncounter(request.payload, {
    party = party,
    player = { trainerId = 99, trainerName = "MINT", language = "french", trainerClassKey = "PKMN_TRAINER_ETHAN" },
  })
  local battle = runtime:startBattle({
    request = request,
    scenario = scenario,
    presentation = headlessPort(portRecord),
  })
  Assert.isTrue(battleFlags[1], "launch freezes player input")
  local finished = driveToSettled(runtime, battle)
  Assert.equal(finished.phase, "complete")
  Assert.notNil(finished.outcomeReceipt)
  Assert.isTrue(finished.outcomeReceipt.committed)
  Assert.isNil(runtime.battleCoordinator:activeBattle(), "settlement releases the owned lifetime")
  Assert.isFalse(battleFlags[#battleFlags], "return releases player input")
  Assert.notNil(runtime:lastBattleResult(), "completion records its outcome words")
  Assert.equal(portRecord.disposed, 1)
end

function T.presented_battle_scenario_receives_the_captured_map_terrain()
  local runtime = fakeRuntime()
  local request = wildRequest("launch-terrain")
  local scenario = wildScenario()
  scenario.environment.weather = "rain"
  runtime.battleCoordinator._battleLaunch = {
    request = request,
    environment = { terrain = "grass" },
  }

  local battle = runtime:startBattle({ request = request, scenario = scenario })

  Assert.equal(battle._scenario.environment.terrain, "grass", "battle rules use the launch's map terrain")
  Assert.equal(battle._scenario.environment.weather, "rain", "encounter weather remains in the scenario")
  Assert.isNil(scenario.environment.terrain, "launch terrain does not mutate the caller's scenario")
end

function T.startBattle_rejects_a_second_launch_and_failed_battles_fault()
  local runtime = fakeRuntime()
  runtime:startBattle({ request = wildRequest("launch-a"), scenario = wildScenario() })
  Assert.isTrue(not pcall(runtime.startBattle, runtime, {
    request = wildRequest("launch-b"),
    scenario = wildScenario(),
  }), "only one battle runs at a time")

  local failedRuntime = fakeRuntime()
  local broken = failedRuntime:startBattle({
    request = wildRequest("launch-broken"),
    scenario = { format = "wild-single" },
  })
  Assert.notNil(broken)
  local ok, failure
  for _ = 1, 10 do
    ok, failure = pcall(failedRuntime.updateBattle, failedRuntime)
    if not ok then
      break
    end
  end
  Assert.equal(broken:status().phase, "failed")
  Assert.isNil(failedRuntime.battleCoordinator:activeBattle(), "failures release the owned lifetime")
  Assert.isFalse(ok, "failed battles reach LÖVE's callback error handler")
  Assert.notNil(failure)
end

function T.host_launch_issues_unique_identities_and_reports_status()
  local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
  local ItemFixture = require("libs.items.tests.item_fixture")
  local ScriptRng = require("libs.hgss.src.script.ScriptRng")
  local runtime = fakeRuntime({
    monService = newPartyOwner(),
    versionId = "heartgold",
    monLanguage = "english",
    monCatalog = CatalogFixture.makeCatalog(),
    itemCatalog = ItemFixture.makeCatalog(),
    cacheFs = {
      loadLua = function(_)
        return { schema = FieldFontCache.SCHEMA, charmap = CatalogFixture.CHARMAP }
      end,
    },
    playerData = { profile = CatalogFixture.profile() },
    session = {
      setBattleActive = function() end,
      currentMap = { mapId = 16, mapSectionNativeId = 77 },
    },
    scripts = { worldState = { rng = ScriptRng.new(1234) } },
    localClock = {
      nowLocal = function()
        return { year = 2026, month = 10, day = 9, hour = 12 }
      end,
    },
  })
  local first = runtime:launchBattle({ kind = "wild", details = { species = "TOTODILE", level = 4 } })
  local secondLaunchFails = not pcall(runtime.launchBattle, runtime, {
    kind = "wild",
    details = { species = "TOTODILE", level = 4 },
  })
  Assert.isTrue(secondLaunchFails, "a running battle refuses its successor")
  Assert.isTrue(type(first) == "string" and first ~= "")
  local status = runtime:battleStatus(first)
  Assert.notNil(status)
  Assert.equal(status.phase, "leaving")
  Assert.isNil(runtime:battleStatus("no-such-launch"))
  for _ = 1, 10 do
    runtime.overworld:updateFixed()
    runtime:updateBattle()
  end
  local running = runtime:battleStatus(first)
  Assert.isTrue(running.phase == "active" or running.phase == "entering" or running.phase == "running")
end

function T.host_launch_identities_are_unique_across_runtime_instances()
  local firstRuntime = fakeRuntime()
  local secondRuntime = fakeRuntime()
  local first = firstRuntime:launchBattle({ kind = "wild", details = {} })
  local second = secondRuntime:launchBattle({ kind = "wild", details = {} })
  Assert.isTrue(first ~= second, "a later runtime cannot reuse a process-wide receipt identity")
end

function T.host_status_waits_for_the_native_lifecycle_boundary_by_outcome()
  local successful = { "win", "capture", "flee" }
  local absentOutcomes = { "loss", "draw" }

  -- The source's own numeric outcome word the settled generic word projects to.
  local nativeOutcomes = { win = 1, loss = 2, draw = 3, capture = 4, flee = 5 }

  local function runtimeFor(result)
    local phase = "absent"
    local overworld = {
      phase = function()
        return phase
      end,
      requestRestore = function()
        phase = "restoring"
      end,
      updateFixed = function()
        if phase == "restoring" then
          phase = "present"
        end
      end,
    }
    local runtime = fakeRuntime({ overworld = overworld })
    runtime.battleCoordinator._battleLaunch = { launchId = "matrix-" .. result, phase = "active" }
    runtime.battleCoordinator.battleRuntime = {
      update = function() end,
      dispose = function() end,
      status = function()
        return {
          phase = "complete",
          result = result,
          sourceResult = 1,
          nativeOutcome = nativeOutcomes[result],
          outcomeReceipt = { committed = true },
        }
      end,
    }
    return runtime, overworld
  end

  for _, result in ipairs(absentOutcomes) do
    local runtime = runtimeFor(result)
    runtime:updateBattle()
    local status = runtime:battleStatus("matrix-" .. result)
    Assert.isTrue(status.committed, result .. " publishes after disposal while absent")
    Assert.equal(status.result, result)
  end

  for _, result in ipairs(successful) do
    local runtime, overworld = runtimeFor(result)
    runtime:updateBattle()
    local pending = runtime:battleStatus("matrix-" .. result)
    Assert.isFalse(pending.committed, result .. " remains pending while restore is in progress")
    overworld:updateFixed()
    runtime:updateBattle()
    local complete = runtime:battleStatus("matrix-" .. result)
    Assert.isTrue(complete.committed, result .. " publishes only after restore")
    Assert.equal(complete.result, result)
  end
end

function T.host_application_failure_never_publishes_a_battle_result()
  local runtime = fakeRuntime({ overworld = {
    phase = function()
      return "absent"
    end,
  } })
  runtime.battleCoordinator._battleLaunch = { launchId = "matrix-failure", phase = "active" }
  runtime.battleCoordinator.battleRuntime = {
    update = function() end,
    dispose = function() end,
    status = function()
      return { phase = "failed", error = "battle application failed" }
    end,
  }
  local ok, failure = pcall(runtime.updateBattle, runtime)
  local status = runtime:battleStatus("matrix-failure")
  Assert.isFalse(status.committed, "a failure has no committed battle result")
  Assert.notNil(status.error, "the task host retains the application failure")
  Assert.isFalse(ok, "the battle application failure reaches LÖVE's callback error handler")
  Assert.equal(tostring(failure), "battle application failed")
end

function T.complete_battle_without_committed_receipt_fails_in_both_field_modes()
  local function runtimeFor(presented)
    local disposed = 0
    local runtime = fakeRuntime({
      battleRuntime = {
        update = function() end,
        dispose = function()
          disposed = disposed + 1
        end,
        status = function()
          return { phase = "complete", result = "win", sourceResult = 1 }
        end,
      },
      session = {
        setBattleActive = function() end,
        setForegroundHold = function() end,
      },
    })
    runtime.battleCoordinator._battleLaunch = {
      launchId = "uncommitted-" .. tostring(presented),
      phase = "active",
      presented = presented,
      request = { id = "uncommitted-" .. tostring(presented) },
    }
    return runtime, function()
      return disposed
    end
  end

  local headless, headlessDisposals = runtimeFor(false)
  local headlessOk = pcall(headless.updateBattle, headless)
  Assert.isFalse(headlessOk, "headless completion without a receipt raises")
  Assert.equal(headlessDisposals(), 1, "headless failure disposes the battle once")
  Assert.isNil(headless.battleCoordinator:activeBattle(), "headless failure releases the battle owner")
  Assert.notNil(headless.battleCoordinator._battleReceipt, "headless failure remains visible to its caller")
  Assert.isNil(headless.battleCoordinator._battleLaunch, "headless failure releases the launch")

  local direct, directDisposals = runtimeFor(false)
  direct.battleCoordinator._battleLaunch = nil
  Assert.isFalse(pcall(direct.updateBattle, direct), "a direct headless battle also requires commitment")
  Assert.equal(directDisposals(), 1, "direct failure disposes the battle once")

  local presented = runtimeFor(true)
  local presentedOk, presentedErr = pcall(presented.updateBattle, presented)
  Assert.isFalse(presentedOk, "presented completion without a receipt raises")
  Assert.isTrue(
    tostring(presentedErr):find("without a committed outcome receipt", 1, true) ~= nil,
    "the presented failure names its cause: " .. tostring(presentedErr)
  )
end

-- Presented launch failures fault the runtime with their original cause:
-- a reported battle failure, an unaccepted completion, and a construction
-- failure under cover each raise instead of parking a failed launch.
function T.presented_failures_fault_with_their_original_cause()
  local function presentedRuntime(launch, battle)
    local runtime = fakeRuntime({
      session = {
        setBattleActive = function() end,
        setForegroundHold = function() end,
      },
      overworld = {
        phase = function()
          return "absent"
        end,
      },
    })
    runtime.battleCoordinator._battleLaunch = launch
    runtime.battleCoordinator.battleRuntime = battle
    return runtime
  end
  local function assertRaises(runtime, cause, label)
    local ok, err = pcall(runtime.updateBattle, runtime)
    Assert.isFalse(ok, label .. " faults the runtime")
    Assert.isTrue(tostring(err):find(cause, 1, true) ~= nil, label .. " keeps its cause: " .. tostring(err))
  end

  assertRaises(
    presentedRuntime({ launchId = "reported#1", phase = "active", presented = true, request = { id = "reported#1" } }, {
      update = function() end,
      dispose = function() end,
      status = function()
        return { phase = "failed", error = "the wild battle collapsed" }
      end,
    }),
    "the wild battle collapsed",
    "a reported battle failure"
  )
  assertRaises(
    presentedRuntime(
      { launchId = "unaccepted#1", phase = "active", presented = true, request = { id = "unaccepted#1" } },
      {
        update = function() end,
        dispose = function() end,
        status = function()
          return { phase = "complete", result = "win", sourceResult = 1 }
        end,
      }
    ),
    "without a committed outcome receipt",
    "an unaccepted completion"
  )
  local constructing = presentedRuntime({
    launchId = "construction#1",
    phase = "leaving",
    presented = true,
    request = { id = "construction#1", kind = "wild", payload = {} },
  }, nil)
  constructing.buildBattleScenario = function()
    error("probe-construction-boom", 0)
  end
  assertRaises(constructing, "probe-construction-boom", "a construction failure")
end

function T.prepared_encounters_are_consumed_exactly_once()
  local prepared = {
    id = 11,
    mons = { { mon = { species = "TOTODILE", level = 4 }, source = nil } },
    format = "wild-single",
    environment = { weather = "none" },
  }
  local consumed = {}
  local service = {
    attempt = function(_, _, _)
      return { kind = "prepared", attemptId = 11, encounter = prepared }
    end,
    consume = function(_, attemptId)
      consumed[#consumed + 1] = attemptId
      return prepared
    end,
  }
  local runtime = fakeRuntime({ _encounters = service, runtimeMap = { mapId = 11, mapSectionNativeId = 7 } })
  local result = runtime:attemptEncounter({ method = "grass" })
  Assert.equal(result.kind, "prepared")
  Assert.equal(runtime.pendingEncounterId, 11)
  Assert.isTrue(runtime:cancelPendingEncounter(), "a held preparation releases")
  Assert.deepEqual(consumed, { 11 }, "release consumes without rerolling")
  Assert.isNil(runtime.pendingEncounterId)
  Assert.isFalse(runtime:cancelPendingEncounter(), "release without a hold reports itself")

  runtime:attemptEncounter({ method = "grass" })
  local caughtReads = {}
  runtime.dexKnowledge = {
    isCaught = function(_, species)
      caughtReads[#caughtReads + 1] = species
      return false
    end,
    prepareChanges = function()
      error("this launch resolves no dex changes", 2)
    end,
  }
  local battle = runtime:startBattle({
    request = { id = "launch-pending", kind = "wild", payload = { species = "TOTODILE", level = 4 } },
  })
  Assert.equal(#caughtReads, 1, "the launch reads the wild species' caught flag once")
  Assert.deepEqual(consumed, { 11, 11 }, "launch consumes the held preparation")
  Assert.isNil(runtime.pendingEncounterId)
  Assert.equal(battle:status().phase, "preparing")
end

function T.attempts_wait_while_a_battle_or_preparation_owns_the_field()
  local attempts = 0
  local service = {
    attempt = function()
      attempts = attempts + 1
      return { kind = "miss", reason = "no_opportunity" }
    end,
  }
  local runtime = fakeRuntime({ _encounters = service, runtimeMap = { mapId = 11, mapSectionNativeId = 7 } })
  runtime:attemptEncounter({})
  Assert.equal(attempts, 1)
  runtime.pendingEncounterId = 9
  runtime.pendingEncounter = {}
  runtime:attemptEncounter({})
  Assert.equal(attempts, 1, "a held preparation skips further attempts")
  runtime.pendingEncounterId = nil
  runtime.pendingEncounter = nil
  runtime.battleCoordinator.battleRuntime = {}
  runtime:attemptEncounter({})
  Assert.equal(attempts, 1, "an active battle skips attempts")
  runtime.battleCoordinator.battleRuntime = nil
  runtime.battleCoordinator._battleLaunch = { launchId = "launch-covering", phase = "covering" }
  runtime:attemptEncounter({})
  Assert.equal(attempts, 1, "an in-progress launch skips attempts without sampling")
  runtime.battleCoordinator._battleLaunch = nil
  Assert.isNil(fakeRuntime()._encounters, "an absent service attempts nothing")
  local quiet = fakeRuntime()
  Assert.isNil(quiet:attemptEncounter({}), "an absent service attempts nothing")
end

function T.committed_steps_resolve_their_map_table_member()
  local seen = {}
  local service = {
    attempt = function(_, context, _)
      seen[#seen + 1] = context
      return { kind = "miss", reason = "no_opportunity" }
    end,
  }
  local runtime = fakeRuntime({
    _encounters = service,
    player = { fieldX = 665, fieldZ = 404 },
    playerData = { profile = {} },
    session = {
      setBattleActive = function() end,
      tick = 7,
      takeCommittedStep = function()
        return { serial = 1, fieldX = 665, fieldZ = 404 }
      end,
      mapEntryController = {
        isActive = function()
          return false
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      currentMap = {
        mapId = 16,
        mapSectionNativeId = 77,
        coordinateOrigin = { x = 0, z = 0 },
        collision = {
          containsLocal = function()
            return true
          end,
          getLocal = function()
            return { behavior = 2 }
          end,
        },
        fieldData = { wildEncounterMemberId = 1 },
      },
    },
  })
  runtime:_consumeCommittedStep()
  Assert.equal(#seen, 1, "the committed step attempts once")
  Assert.equal(seen[1].mapId, 1, "the attempt resolves the map's table member, not its map identity")
end

-- The arrival tile selects the encounter method from terrain and travel
-- mode: source encounter land (tall grass and cave floors alike) walks
-- the grass tables, surfable encounter water surfs them only while
-- surfing, and standing water, dry ineligible tiles, or an unreadable
-- arrival never rolls. Cave floors are land: walking them must not be
-- silently suppressed while walking onto water must never read grass.
local function arrivalMapWithBehavior(cell)
  return {
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function()
        return cell.behavior ~= nil
      end,
      getLocal = function()
        return { behavior = cell.behavior }
      end,
    },
  }
end

local function walkingRuntime()
  return fakeRuntime({ playerAvatar = nil })
end

local function surfingRuntime()
  return fakeRuntime({
    playerAvatar = {
      status = function()
        return { durableState = "surfing" }
      end,
    },
  })
end

function T.walking_steps_use_grass_on_land_and_never_on_water()
  local runtime = walkingRuntime()
  local player = { fieldX = 665, fieldZ = 404 }
  local land = { 2, 3, 5, 8, 11, 37, 114, 119, 123, 166, 167 }
  for _, behavior in ipairs(land) do
    local cell = { behavior = behavior }
    Assert.equal(
      runtime:_stepEncounterMethod(arrivalMapWithBehavior(cell), player),
      "grass",
      "walking behavior " .. behavior .. " walks the grass tables"
    )
  end
  local water = { 16, 18, 21, 42 }
  for _, behavior in ipairs(water) do
    local cell = { behavior = behavior }
    Assert.isNil(
      runtime:_stepEncounterMethod(arrivalMapWithBehavior(cell), player),
      "walking behavior " .. behavior .. " never reads grass"
    )
  end
  for _, behavior in ipairs({ 0, 1, 4, 32, 105, 255 }) do
    local cell = { behavior = behavior }
    Assert.isNil(
      runtime:_stepEncounterMethod(arrivalMapWithBehavior(cell), player),
      "ineligible behavior " .. behavior .. " attempts nothing on foot"
    )
  end
  Assert.isNil(
    runtime:_stepEncounterMethod(arrivalMapWithBehavior({ behavior = nil }), player),
    "an unreadable arrival attempts nothing on foot"
  )
end

function T.surfing_steps_use_surf_only_on_encounter_water()
  local runtime = surfingRuntime()
  local player = { fieldX = 665, fieldZ = 404 }
  for _, behavior in ipairs({ 16, 18, 21, 42 }) do
    local cell = { behavior = behavior }
    Assert.equal(
      runtime:_stepEncounterMethod(arrivalMapWithBehavior(cell), player),
      "surf",
      "surfing behavior " .. behavior .. " surfs the water tables"
    )
  end
  for _, behavior in ipairs({ 2, 3, 8, 17, 1 }) do
    local cell = { behavior = behavior }
    Assert.isNil(
      runtime:_stepEncounterMethod(arrivalMapWithBehavior(cell), player),
      "surfing behavior " .. behavior .. " attempts no encounter"
    )
  end
end

-- A committed cave-floor step reaches the encounter service through the
-- grass method exactly once; stepping onto water on foot never draws an
-- opportunity, and a held preparation or a modal field consumes the step
-- without a second draw.
local function steppingRuntime(overrides)
  local base = {
    _encounters = overrides.service,
    player = { fieldX = 665, fieldZ = 404 },
    playerData = { profile = {} },
    session = {
      setBattleActive = function() end,
      tick = 7,
      takeCommittedStep = function()
        return { serial = 1, fieldX = 665, fieldZ = 404 }
      end,
      mapEntryController = {
        isActive = function()
          return (overrides.mapEntry or false)
        end,
      },
      dialogue = {
        isModal = function()
          return (overrides.modal or false)
        end,
      },
      currentMap = {
        mapId = 16,
        mapSectionNativeId = 77,
        coordinateOrigin = { x = 0, z = 0 },
        collision = {
          containsLocal = function()
            return true
          end,
          getLocal = function()
            return { behavior = overrides.behavior }
          end,
        },
        fieldData = { wildEncounterMemberId = 1 },
      },
    },
  }
  if overrides.pending == true then
    base.pendingEncounterId = 9
    base.pendingEncounter = {}
  end
  return fakeRuntime(base)
end

function T.cave_floor_steps_attempt_the_grass_tables_once()
  local seen = {}
  local service = {
    attempt = function(_, context, _)
      seen[#seen + 1] = context
      return { kind = "miss", reason = "no_opportunity" }
    end,
  }
  steppingRuntime({ service = service, behavior = 8 }):_consumeCommittedStep()
  Assert.equal(#seen, 1, "the cave-floor step attempts once")
  Assert.equal(seen[1].method, "grass", "cave floors walk the grass tables")
  Assert.equal(seen[1].mapId, 1, "the cave attempt keeps the map table member")
end

function T.water_modal_and_held_steps_draw_no_opportunity()
  local draws = 0
  local service = {
    attempt = function()
      draws = draws + 1
      return { kind = "miss", reason = "no_opportunity" }
    end,
    noteStep = function() end,
  }
  steppingRuntime({ service = service, behavior = 16 }):_consumeCommittedStep()
  Assert.equal(draws, 0, "stepping onto water on foot draws nothing")
  steppingRuntime({ service = service, behavior = 8, modal = true }):_consumeCommittedStep()
  Assert.equal(draws, 0, "a modal field draws nothing")
  steppingRuntime({ service = service, behavior = 8, mapEntry = true }):_consumeCommittedStep()
  Assert.equal(draws, 0, "a map entry draws nothing")
  steppingRuntime({ service = service, behavior = 8, pending = true }):_consumeCommittedStep()
  Assert.equal(draws, 0, "a held preparation draws nothing further")
  steppingRuntime({ service = service, behavior = 2 }):_consumeCommittedStep()
  Assert.equal(draws, 1, "the next eligible step draws exactly once")
end

-- A bare species/level foe records the live native section and the host
-- clock date instead of the numeric map identity and a fixed placeholder.
function T.descriptor_foes_record_the_live_section_and_clock_date()
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
  local ItemFixture = require("libs.items.tests.item_fixture")
  local ScriptRng = require("libs.hgss.src.script.ScriptRng")
  local runtime = fakeRuntime({
    versionId = "heartgold",
    monLanguage = "english",
    monCatalog = CatalogFixture.makeCatalog(),
    itemCatalog = ItemFixture.makeCatalog(),
    cacheFs = {
      loadLua = function(_)
        return { schema = FieldFontCache.SCHEMA, charmap = CatalogFixture.CHARMAP }
      end,
    },
    playerData = { profile = CatalogFixture.profile() },
    session = {
      setBattleActive = function() end,
      currentMap = { mapId = 16, mapSectionNativeId = 77 },
    },
    scripts = { worldState = { rng = ScriptRng.new(1234) } },
    localClock = {
      nowLocal = function()
        return { year = 2026, month = 10, day = 9, hour = 12 }
      end,
    },
  })
  local foe = runtime:_materializeDescriptorFoe({ species = "TOTODILE", level = 4 })
  Assert.notNil(foe, "the descriptor materializes through its composed catalogs")
  local met = assert(foe.met, "materialized foes carry their origin record")
  Assert.equal(met.location, 77, "the foe records the native section, not the numeric map identity")
  Assert.deepEqual(
    { year = met.date.year, month = met.date.month, day = met.date.day },
    { year = 2026, month = 10, day = 9 },
    "the foe records the host clock date, not a placeholder"
  )
  Assert.equal(met.terrain, 0, "neutral terrain stays until a sourced mapping exists")
  Assert.equal(foe.species, "TOTODILE")
  Assert.equal(met.level, 4)
end

-- A bare species/level wild launch (no prepared encounter behind it)
-- still stamps the wild species' Pokedex caught flag onto the scenario
-- environment, so the Repeat Ball reads it like a prepared launch.
function T.bare_wild_launches_stamp_the_caught_flag()
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
  local ItemFixture = require("libs.items.tests.item_fixture")
  local ScriptRng = require("libs.hgss.src.script.ScriptRng")
  local runtime = fakeRuntime({
    versionId = "heartgold",
    monLanguage = "english",
    monCatalog = CatalogFixture.makeCatalog(),
    itemCatalog = ItemFixture.makeCatalog(),
    cacheFs = {
      loadLua = function(_)
        return { schema = FieldFontCache.SCHEMA, charmap = CatalogFixture.CHARMAP }
      end,
    },
    dexKnowledge = {
      isCaught = function(_, species)
        return species == "TOTODILE"
      end,
    },
    playerData = { profile = CatalogFixture.profile() },
    session = {
      setBattleActive = function() end,
      currentMap = { mapId = 16, mapSectionNativeId = 77 },
    },
    scripts = { worldState = { rng = ScriptRng.new(1234) } },
    localClock = {
      nowLocal = function()
        return { year = 2026, month = 10, day = 9, hour = 12 }
      end,
    },
  })
  local scenario = runtime:buildBattleScenario({
    id = "bare-caught",
    kind = "wild",
    payload = { species = "TOTODILE", level = 4 },
  })
  local environment = scenario.environment
  Assert.isTrue(type(environment) == "table", "the bare wild scenario carries its environment")
  local caught = environment.caughtSpecies
  Assert.isTrue(type(caught) == "table", "the bare wild scenario stamps the caught flags")
  Assert.isTrue(caught.TOTODILE == true, "the caught wild species rides the scenario environment")
end

-- Ordinary step attempts keep their encounter-table lookup while the
-- prepared mon records the live section and host clock date. Direct
-- service use without that context keeps its neutral record.
function T.field_attempts_keep_their_lookup_while_recording_live_provenance()
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local EncounterFixture = require("libs.hgss.tests.encounter_fixture")
  local Errors = require("libs.errors.src.Errors")
  local ItemFixture = require("libs.items.tests.item_fixture")
  local ScriptRng = require("libs.hgss.src.script.ScriptRng")

  local function liveService()
    local Catalog = EncounterFixture.requirePresent(
      "libs.hgss.src.encounters.HgssEncounterCatalog",
      "validated encounter-table lookup owns ordered slots"
    )
    local Service = EncounterFixture.requirePresent(
      "libs.hgss.src.encounters.HgssEncounterService",
      "encounter opportunity and retained preparation"
    )
    local WildMonFactory = EncounterFixture.requirePresent(
      "libs.hgss.src.encounters.WildMonFactory",
      "source wild identity and held-item generation"
    )
    local monCatalog = CatalogFixture.makeCatalog()
    return Service.new({
      catalog = Catalog.new(EncounterFixture.vectorCatalog()),
      wildFactory = WildMonFactory.new({
        catalog = monCatalog,
        items = ItemFixture.makeCatalog(),
        charmap = CatalogFixture.CHARMAP,
        games = CatalogFixture.GAMES,
        languages = CatalogFixture.LANGUAGES,
        game = "soulsilver",
        language = "english",
      }),
      levelOf = EncounterFixture.levelProvider(monCatalog),
    })
  end

  local function attemptContext()
    return {
      eventId = 1,
      mapId = 11,
      method = "grass",
      movement = "step",
      modifiers = EncounterFixture.modifiers(),
      environment = { weather = "none" },
      timeOfDay = "day",
      playerProfile = CatalogFixture.profile(),
    }
  end

  local function liveField(seed)
    local service = liveService()
    local worldRng = ScriptRng.new(seed)
    local runtime = fakeRuntime({
      _encounters = service,
      playerData = { profile = CatalogFixture.profile() },
      session = {
        setBattleActive = function() end,
        currentMap = { mapId = 16, mapSectionNativeId = 77 },
      },
      scripts = { worldState = { rng = worldRng } },
      localClock = {
        nowLocal = function()
          return { year = 2026, month = 10, day = 9, hour = 12 }
        end,
      },
    })
    return runtime, service, worldRng
  end

  local runtime, service, _ = liveField(2)
  -- Past the native entry grace without drawing: the notification
  -- counts steps while the world stream stays untouched.
  service:noteStep()
  service:noteStep()
  service:noteStep()
  local context = attemptContext()
  local result = runtime:attemptEncounter(context)
  Assert.notNil(result, "the field attempt answers through its composed service")
  Assert.equal(result.kind, "prepared", "the eligible step prepares its encounter")
  local prepared = assert(result.encounter, "prepared attempts carry their encounter")
  local fieldMon = assert(prepared.mons[1].mon, "the encounter carries its wild mon")
  Assert.equal(prepared.provenance.mapId, 11, "selection still reads table 11")
  Assert.equal(fieldMon.met.location, 77, "the prepared mon records the native section, not the table member")
  Assert.deepEqual(
    { year = fieldMon.met.date.year, month = fieldMon.met.date.month, day = fieldMon.met.date.day },
    { year = 2026, month = 10, day = 9 },
    "the prepared mon records the host clock date, not a placeholder"
  )
  Assert.equal(fieldMon.met.terrain, 0, "neutral terrain stays until a sourced mapping exists")
  Assert.equal(context.mapId, 11, "the lookup identity rides through unchanged")
  Assert.isNil(context.met, "the field stages its own copy instead of mutating the caller")

  local authoredRuntime, authoredService, _ = liveField(2)
  authoredService:noteStep()
  authoredService:noteStep()
  authoredService:noteStep()
  local authored = attemptContext()
  authored.met = { location = 5, date = { year = 2024, month = 2, day = 29 } }
  local authoredResult = authoredRuntime:attemptEncounter(authored)
  Assert.equal(authoredResult.kind, "prepared", "an authored record still prepares")
  local authoredMon = assert(authoredResult.encounter.mons[1].mon, "the encounter carries its wild mon")
  Assert.equal(authoredMon.met.location, 5, "an explicitly supplied record is never overwritten")
  Assert.deepEqual({
    year = authoredMon.met.date.year,
    month = authoredMon.met.date.month,
    day = authoredMon.met.date.day,
  }, { year = 2024, month = 2, day = 29 }, "an explicitly supplied date is never overwritten")

  local rejectedRuntime, _, rejectedRng = liveField(2)
  local rejected = attemptContext()
  rejected.met = { location = -1, date = { year = 2026, month = 10, day = 9 } }
  local drawsBefore = rejectedRng:serialize().calls
  local failure = Assert.throws(function()
    rejectedRuntime:attemptEncounter(rejected)
  end, "an invalid supplied record fails")
  Assert.isTrue(Errors.is(failure), "rejection uses the structured error path")
  Assert.equal(assert(failure).code, "ENCOUNTER_INVALID_INPUT", "rejection names its contract")
  Assert.equal(rejectedRng:serialize().calls, drawsBefore, "rejected input consumes no draws")
  Assert.isNil(rejectedRuntime.pendingEncounterId, "rejected input holds no preparation")

  local headless = liveService()
  headless:noteStep()
  headless:noteStep()
  headless:noteStep()
  local headlessRng = ScriptRng.new(2)
  local headlessStream = {
    nextU16 = function(_, _, _)
      return headlessRng:nextRaw() % 65536
    end,
  }
  local headlessResult = headless:attempt(attemptContext(), headlessStream)
  Assert.equal(headlessResult.kind, "prepared", "the same draws prepare without field context")
  local headlessMon = assert(headlessResult.encounter.mons[1].mon, "the encounter carries its wild mon")
  Assert.equal(headlessMon.species, fieldMon.species, "the lookup selects the same species")
  Assert.equal(headlessMon.personality, fieldMon.personality, "identical draws generate the identical mon")
  Assert.equal(headlessMon.met.location, 11, "callers without context keep the neutral record")
  Assert.deepEqual({
    year = headlessMon.met.date.year,
    month = headlessMon.met.date.month,
    day = headlessMon.met.date.day,
  }, { year = 2000, month = 1, day = 1 }, "callers without context keep the neutral date")
end

-- Committed steps name the native movement-roll facts: the avatar pace and
-- the very-tall-grass arrival reach the encounter attempt untouched.
function T.committed_steps_name_the_movement_roll_facts()
  local cases = {
    { name = "walking", behavior = 2, avatar = nil, speed = nil, locomotion = "walk", veryTallGrass = false },
    { name = "running", behavior = 2, avatar = nil, speed = "run", locomotion = "run", veryTallGrass = false },
    {
      name = "cycling",
      behavior = 2,
      avatar = "cycling",
      speed = nil,
      locomotion = "cycle",
      veryTallGrass = false,
    },
    {
      name = "surfing",
      behavior = 16,
      avatar = "surfing",
      speed = nil,
      locomotion = "surf",
      veryTallGrass = false,
    },
    {
      name = "very tall grass",
      behavior = 3,
      avatar = nil,
      speed = nil,
      locomotion = "walk",
      veryTallGrass = true,
    },
  }
  for _, case in ipairs(cases) do
    local avatar = nil
    if case.avatar ~= nil then
      local durable = case.avatar
      avatar = {
        status = function()
          return { durableState = durable }
        end,
      }
    end
    local player = { fieldX = 5, fieldZ = 7, facing = "south" }
    if case.speed ~= nil then
      local speed = case.speed
      player.movementTransaction = function()
        return { speed = speed }
      end
    end
    local runtime = fakeRuntime({
      _encounters = {},
      overworld = nil,
      player = player,
      playerAvatar = avatar,
      session = {
        tick = 41,
        takeCommittedStep = function()
          return { serial = 1, fieldX = 5, fieldZ = 7 }
        end,
        mapEntryController = {
          isActive = function()
            return false
          end,
        },
        dialogue = {
          isModal = function()
            return false
          end,
        },
        currentMap = { fieldData = { wildEncounterMemberId = 11 } },
      },
    })
    local behavior = case.behavior
    runtime.arrivalBehavior = function()
      return behavior
    end
    local captured = nil
    runtime.attemptEncounter = function(_, context)
      captured = context
      return nil
    end
    runtime:_consumeCommittedStep()
    local context = assert(captured, case.name .. " admits its committed step to an attempt")
    Assert.equal(context.movement, "step", case.name .. " attempts read as steps")
    Assert.equal(
      context.method,
      case.behavior == 16 and "surf" or "grass",
      case.name .. " resolves its encounter method"
    )
    Assert.equal(context.mapId, 11, case.name .. " keeps the table member lookup")
    Assert.equal(context.modifiers.locomotion, case.locomotion, case.name .. " names its pace")
    Assert.equal(context.modifiers.veryTallGrass, case.veryTallGrass, case.name .. " names its grass fact")
    Assert.equal(context.modifiers.facing, "south", case.name .. " names its step facing")
  end
end

-- Steps outside encounter tiles never attempt, but they still count
-- toward the entry grace through the step notification.
function T.non_encounter_steps_advance_grace_without_attempting()
  local reached = false
  local notified = 0
  local runtime = fakeRuntime({
    _encounters = {
      noteStep = function(self)
        notified = notified + 1
      end,
    },
    overworld = nil,
    player = { fieldX = 5, fieldZ = 7, facing = "south" },
    playerAvatar = nil,
    session = {
      tick = 41,
      takeCommittedStep = function()
        return { serial = 1, fieldX = 5, fieldZ = 7 }
      end,
      mapEntryController = {
        isActive = function()
          return false
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      currentMap = { fieldData = { wildEncounterMemberId = 11 } },
    },
  })
  runtime.arrivalBehavior = function()
    return 0
  end
  runtime.attemptEncounter = function()
    reached = true
    return nil
  end
  runtime:_consumeCommittedStep()
  Assert.isFalse(reached, "ordinary ground never attempts")
  Assert.equal(notified, 1, "ordinary ground still counts toward the entry grace")
end

-- Map entries reset the step-driven encounter counters through the
-- runtime lifecycle owner; an absent service tolerates the call.
function T.map_entries_reset_the_encounter_step_counters()
  local resets = 0
  local runtime = fakeRuntime({
    _encounters = {
      resetStepCounters = function()
        resets = resets + 1
      end,
    },
  })
  runtime:resetEncounterStepCounters()
  Assert.equal(resets, 1, "entry resets the encounter counters")
  local bare = fakeRuntime({ _encounters = nil })
  bare:resetEncounterStepCounters()
end

-- Committed steps derive the live party lead facts: the slot-0 ability
-- maps onto the encounter vocabulary, egg leads map to no ability, and the
-- first alive mon rides beside the lead for repel and friendship.
local function leadStepRuntime(overrides)
  local seen = {}
  local service = {
    attempt = function(_, context, _)
      seen[#seen + 1] = context
      return { kind = "miss", reason = "no_opportunity" }
    end,
    noteStep = function() end,
  }
  local base = {
    _encounters = service,
    player = { fieldX = 5, fieldZ = 7, facing = "south" },
    session = {
      tick = 41,
      takeCommittedStep = function()
        return { serial = 1, fieldX = 5, fieldZ = 7 }
      end,
      mapEntryController = {
        isActive = function()
          return false
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      currentMap = { fieldData = { wildEncounterMemberId = 11 }, effectiveWeatherId = 5 },
    },
  }
  for key, value in pairs(overrides or {}) do
    base[key] = value
  end
  local runtime = fakeRuntime(base)
  runtime.arrivalBehavior = function()
    return 2
  end
  local captured = nil
  runtime.attemptEncounter = function(_, context)
    captured = context
    return nil
  end
  return runtime, seen, function()
    return captured
  end
end

---@param values integer[] raw draws to answer in order
---@return { nextRaw: fun(): integer, calls: integer } world stream stand-in with its live draw count
local function rawTokens(values)
  local stream = { calls = 0 }
  function stream.nextRaw()
    stream.calls = stream.calls + 1
    local value = values[stream.calls]
    if value == nil then
      error("the step drew beyond its supplied raw values", 0)
    end
    return value
  end
  return stream
end

function T.scenarios_carry_the_follower_slot_for_send_outs()
  local party = newPartyOwner()
  local request = { id = "launch-follow", kind = "wild", payload = { species = "TOTODILE", level = 4 } }
  local followingMon = {
    isActive = function()
      return true
    end,
  }
  -- Production boot always composes the mon catalog, and the wild factory
  -- resolves a bare species descriptor through it, so the composition fake
  -- carries it too.
  local monCatalog = CatalogFixture.makeCatalog()
  local runtime = fakeRuntime({ monService = party, followingMon = followingMon, monCatalog = monCatalog })
  local scenario = runtime:buildBattleScenario(request)
  Assert.equal(scenario.followMonSlot, 0, "the live follower slot rides the scenario so send-outs skip its ball")
  runtime.followingMon = {
    isActive = function()
      return false
    end,
  }
  local absent = runtime:buildBattleScenario(request)
  Assert.isNil(absent.followMonSlot, "no follower out means send-outs keep their ball")
  local slotless = fakeRuntime({
    monService = {
      partyCount = function()
        return 1
      end,
    },
    monCatalog = monCatalog,
  })
  Assert.isNil(
    slotless:buildBattleScenario(request).followMonSlot,
    "a party without a lead slot never lends a follower slot"
  )
end

-- Battle launches stamp the live native map section onto the scenario so
-- location-gated battle mechanics (friendship bonuses) resolve mid-battle.
-- Maps without a section stamp nothing and keep the historical behavior.
function T.scenarios_carry_the_launch_map_section_for_friendship()
  local party = newPartyOwner()
  local request = { id = "launch-section", kind = "wild", payload = { species = "TOTODILE", level = 4 } }
  local monCatalog = CatalogFixture.makeCatalog()
  local runtime = fakeRuntime({
    monService = party,
    monCatalog = monCatalog,
    session = { currentMap = { mapId = 16, mapSectionNativeId = 77 } },
  })
  Assert.equal(runtime:buildBattleScenario(request).location, 77, "the live section rides the scenario")
  local sectionless = fakeRuntime({
    monService = party,
    monCatalog = monCatalog,
    session = { currentMap = { mapId = 16 } },
  })
  Assert.isNil(sectionless:buildBattleScenario(request).location, "a sectionless map stamps no location")
end

-- The third raw byte of a trainer launch selects the source's BATTLE_TYPE_11
-- branch: a loss or a draw heals the published party and returns the field
-- before the authored script continues, exactly once. Without the byte the
-- authored script owns both, and an ordinary continuing battle keeps its
-- restored field path.
function T.trainer_launch_heal_byte_heals_and_restores_on_a_defeat()
  for _, resultWord in ipairs({ "loss", "draw" }) do
    local healed = 0
    local resets = 0
    local runtime = fakeRuntime({
      _encounters = {
        resetStepCounters = function()
          resets = resets + 1
        end,
      },
      monService = {
        partyRevision = function()
          return 7
        end,
        healParty = function()
          healed = healed + 1
        end,
      },
    })
    local coordinator = runtime.battleCoordinator
    coordinator:launchBattle({ kind = "trainer", details = { trainer = 700, trainer2 = 0, healOnLoss = 1 } })
    local launch = assert(coordinator._battleLaunch, "the launch owns its record")
    Assert.isTrue(launch.sourceHealOnLoss, "the third raw byte reaches the launch record")
    Assert.isNil(launch.sourceFollowSlot, "an absent fourth byte selects no follow send-out")
    runtime.overworld:updateFixed() -- the field is absent when the battle starts
    launch.phase = "active"
    coordinator.battleRuntime = {
      update = function() end,
      status = function()
        return { phase = "complete" }
      end,
      dispose = function() end,
    }
    runtime.acceptCommittedBattleStatus = function(_, _, _, _)
      return {
        result = resultWord,
        sourceResult = 0,
        nativeOutcome = resultWord == "loss" and 2 or 3,
        successful = false,
        receipt = { rewards = {} },
      }
    end
    coordinator:updateBattle()
    Assert.equal(healed, 1, "the " .. resultWord .. " heals the canonical party exactly once")
    Assert.equal(runtime.overworld:phase(), "restoring", "the field return precedes the authored continuation")
    Assert.equal(runtime:lastBattleResult().result, resultWord, "the settled receipt names the source result")
    Assert.equal(coordinator._battleLaunch, launch, "the script keeps its launch until the field returns")

    runtime.overworld:updateFixed()
    coordinator:updateBattle()
    Assert.isNil(coordinator._battleLaunch, "the returned field releases the launch")
    Assert.equal(coordinator._battleReceipt, launch, "the committed receipt names the launch")
    Assert.equal(healed, 1, "the heal never repeats across the return ticks")
    -- src/encounter.c::Task_StartEncounter clears both step counters after
    -- every battle, before it reads the result.
    Assert.equal(resets, 1, "the settled " .. resultWord .. " clears the encounter step counters once")
  end

  local ordinaryHealed = 0
  local ordinary = fakeRuntime({
    monService = {
      partyRevision = function()
        return 7
      end,
      healParty = function()
        ordinaryHealed = ordinaryHealed + 1
      end,
    },
  })
  local plainCoordinator = ordinary.battleCoordinator
  plainCoordinator:launchBattle({ kind = "trainer", details = { trainer = 700, trainer2 = 0, healOnLoss = 0 } })
  local plainLaunch = assert(plainCoordinator._battleLaunch, "the ordinary launch owns its record")
  Assert.isFalse(plainLaunch.sourceHealOnLoss, "a zero heal byte leaves the branch off")
  plainLaunch.phase = "active"
  plainCoordinator.battleRuntime = {
    update = function() end,
    status = function()
      return { phase = "complete" }
    end,
    dispose = function() end,
  }
  ordinary.acceptCommittedBattleStatus = function()
    return {
      result = "loss",
      sourceResult = 0,
      nativeOutcome = 2,
      successful = false,
      receipt = { rewards = {} },
    }
  end
  plainCoordinator:updateBattle()
  Assert.equal(ordinaryHealed, 0, "an ordinary authored defeat leaves its healing to the source script")
  Assert.isNil(plainCoordinator._battleLaunch, "an ordinary authored defeat returns control at once")
end

function T.committed_steps_name_the_live_party_lead_facts()
  local EncounterFixture = require("libs.hgss.tests.encounter_fixture")
  local RoamerState = EncounterFixture.requirePresent(
    "libs.hgss.src.encounters.HgssRoamerState",
    "stable roaming state owns the live repel counter"
  )
  local refs = EncounterFixture.refs()
  local roamers = RoamerState.new({ records = {}, species = refs.species, maps = refs.maps, repelSteps = 5 })
  -- A hand-built slot-0 record: the adapter reads the raw domain fields
  -- and maps the upper-case ability onto the encounter vocabulary.
  local lead = {
    species = "TOTODILE",
    ability = "INTIMIDATE",
    isEgg = false,
    personality = 12345,
    heldItem = "CLEANSE_TAG",
    friendship = 200,
    met = { level = 10 },
    experience = 0,
  }
  local monService = {
    partyCount = function()
      return 1
    end,
    partyMon = function(_, slot)
      assert(slot == 0, "the lead reads slot zero")
      return lead
    end,
    leadAliveSlot = function()
      return 0
    end,
  }
  local catalog = {
    species = function(_)
      return { genderRatio = 31 }
    end,
  }
  local runtime, _, captured = leadStepRuntime({
    monService = monService,
    monCatalog = catalog,
    roamerState = roamers,
    followingMon = {
      isActive = function()
        return true
      end,
    },
  })
  runtime:_consumeCommittedStep()
  local context = assert(captured(), "the committed step attempts with lead facts")
  Assert.equal(context.modifiers.leadAbility, "intimidate", "the slot-0 ability maps onto the encounter vocabulary")
  Assert.equal(context.modifiers.leadNature, 20, "the lead nature derives from the personality")
  Assert.equal(context.modifiers.leadGender, "male", "the lead gender derives from the catalog ratio")
  Assert.equal(context.lead, lead, "the slot-0 record rides as the lead")
  Assert.equal(context.firstAlive, lead, "the single-mon party leads its alive facts")
  Assert.equal(context.modifiers.repel, true, "an armed counter reads active")
  Assert.equal(context.modifiers.repelSteps, 4, "the committed step ticks the field-owned counter first")
  Assert.equal(roamers:repelSteps(), 4, "the step decrements the owned counter exactly once")
  Assert.equal(context.modifiers.followActive, true, "an active follower with an alive mon reads active")
  Assert.equal(context.environment.weather, "snow", "snow weather names its effect")
end

-- The fishing attempt carries the first alive mon (not the fainted
-- slot-0 lead) as its friendship source, gated on an active follower:
-- FieldSystem_PerformFishEncounterCheck reads
-- GetFirstAliveMonInParty_CrashIfNone for the bite bonus behind
-- FollowMon_IsActive.
function T.fishing_attempts_source_friendship_from_the_first_alive_mon()
  local faintedLead = {
    species = "TOTODILE",
    ability = "NONE",
    isEgg = false,
    personality = 12345,
    heldItem = "NONE",
    friendship = 0,
    mood = -20,
    met = { level = 10 },
    experience = 0,
  }
  local conscious = {
    species = "CHIKORITA",
    ability = "NONE",
    isEgg = false,
    personality = 6789,
    heldItem = "NONE",
    friendship = 250,
    mood = 30,
    met = { level = 8 },
    experience = 0,
  }
  local function fishingRuntime(followActive)
    local monService = {
      partyCount = function()
        return 2
      end,
      partyMon = function(_, slot)
        return slot == 0 and faintedLead or conscious
      end,
      leadAliveSlot = function()
        return 1
      end,
    }
    return leadStepRuntime({
      monService = monService,
      followingMon = {
        isActive = function()
          return followActive
        end,
      },
      playerData = { profile = {} },
    })
  end

  local runtime, _, captured = fishingRuntime(true)
  runtime:attemptFishingEncounter("old_rod")
  local context = assert(captured(), "the fishing attempt reaches the encounter service")
  Assert.equal(context.method, "fish")
  Assert.equal(context.lead, faintedLead, "the slot-0 record still rides as the lead")
  Assert.equal(context.firstAlive, conscious, "the conscious mon behind the fainted lead is first alive")
  Assert.equal(context.firstAlive.friendship, 250, "the bite bonus reads the first alive friendship")
  Assert.equal(context.modifiers.followActive, true, "an active follower arms the bonus")
  Assert.equal(context.modifiers.repel, false, "fishing never reads repel")

  local loneRuntime, _, loneCaptured = fishingRuntime(false)
  loneRuntime:attemptFishingEncounter("old_rod")
  local loneContext = assert(loneCaptured(), "the lone fishing attempt reaches the service")
  Assert.equal(loneContext.modifiers.followActive, false, "no follower, no bite bonus")
end

function T.committed_steps_map_magnet_pull_and_static_onto_the_vocabulary()
  local cases = { MAGNET_PULL = "magnet_pull", STATIC = "static" }
  for ability, expected in pairs(cases) do
    local lead = {
      species = "TOTODILE",
      ability = ability,
      isEgg = false,
      personality = 12345,
      heldItem = "NONE",
      friendship = 70,
      met = { level = 10 },
      experience = 0,
    }
    local monService = {
      partyCount = function()
        return 1
      end,
      partyMon = function(_, slot)
        assert(slot == 0, "the lead reads slot zero")
        return lead
      end,
      leadAliveSlot = function()
        return 0
      end,
    }
    local catalog = {
      species = function(_)
        return { genderRatio = 31 }
      end,
    }
    local runtime, _, captured = leadStepRuntime({ monService = monService, monCatalog = catalog })
    runtime:_consumeCommittedStep()
    local context = assert(captured(), "the committed step attempts with lead facts")
    Assert.equal(
      context.modifiers.leadAbility,
      expected,
      "the slot-0 ability " .. ability .. " maps onto the encounter vocabulary"
    )
  end
end

-- Composed encounters resolve slot types through the live mon catalog:
-- with no electric vector slot behind a static lead the passed gate
-- falls through to the normal roll, but the consumed gate draw proves
-- the production provider is active (without one the gate draws nothing).
function T.composed_encounters_coerce_through_the_live_mon_catalog()
  local EncounterFixture = require("libs.hgss.tests.encounter_fixture")
  local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
  local ItemFixture = require("libs.items.tests.item_fixture")
  local RoamerState = EncounterFixture.requirePresent(
    "libs.hgss.src.encounters.HgssRoamerState",
    "stable roaming state owns the live repel counter"
  )
  local cacheFs = {
    loadLua = function(_)
      return { schema = FieldFontCache.SCHEMA, charmap = CatalogFixture.CHARMAP }
    end,
  }
  local refs = EncounterFixture.refs()
  local roamers = RoamerState.new({ records = {}, species = refs.species, maps = refs.maps, repelSteps = 0 })
  local runtime = fakeRuntime({
    cacheFs = cacheFs,
    monCatalog = CatalogFixture.makeCatalog(),
    itemCatalog = ItemFixture.makeCatalog(),
    roamerState = roamers,
    versionId = "soulsilver",
    monLanguage = "english",
  })
  runtime:composeEncounters(EncounterFixture.vectorCatalog())
  local service = assert(runtime._encounters, "composition installs the encounter service")
  service:noteStep()
  service:noteStep()
  service:noteStep()
  local stream = EncounterFixture.spyStream(3)
  -- Seed 3 draws: movement 15, opportunity 46, gate 54250 even, then the
  -- normal slot roll 64452 answers slot 4 (roll 52 opens the fourth land
  -- interval) at fixed level 6.
  local context = EncounterFixture.context({ lead = EncounterFixture.mon("TOTODILE", 10, 11) })
  context.modifiers = EncounterFixture.modifiers({ leadAbility = "static" })
  local result = service:attempt(context, stream)
  Assert.equal(result.kind, "prepared")
  local mon = assert(result.encounter.mons[1].mon, "the encounter carries its wild mon")
  Assert.equal(mon.species, "TOTODILE")
  Assert.equal(mon.met.level, 6)
  Assert.deepEqual(stream:labels(), {
    "movement",
    "opportunity",
    "slot_coerce",
    "slot",
    "personality_low",
    "personality_high",
    "iv_first",
    "iv_second",
    "held_item",
  })
end

-- Sweet scent stages the standing tile's live music and swarm facts:
-- natively the scripted check applies the radio-sound replacement and the
-- land swarm, unlike rock smash and headbutt which roll their slots raw.
-- Steps on a map without an encounter bank never attempt: the native
-- step check sits behind the map-level wild-encounter gate, so the
-- ENCDATA_NA member counts grace without consulting any table.
function T.steps_without_an_encounter_bank_count_grace_without_attempting()
  local attempts = 0
  local noted = 0
  local service = {
    attempt = function()
      attempts = attempts + 1
      return { kind = "miss", reason = "no_opportunity" }
    end,
    noteStep = function()
      noted = noted + 1
    end,
  }
  local runtime = fakeRuntime({
    _encounters = service,
    player = { fieldX = 665, fieldZ = 404 },
    playerData = { profile = {} },
    session = {
      setBattleActive = function() end,
      tick = 7,
      takeCommittedStep = function()
        return { serial = 1, fieldX = 665, fieldZ = 404 }
      end,
      mapEntryController = {
        isActive = function()
          return false
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      currentMap = {
        mapId = 16,
        mapSectionNativeId = 77,
        coordinateOrigin = { x = 0, z = 0 },
        collision = {
          containsLocal = function()
            return true
          end,
          getLocal = function()
            return { behavior = 2 }
          end,
        },
        fieldData = { wildEncounterMemberId = 255 },
      },
    },
  })
  runtime:_consumeCommittedStep()
  Assert.equal(attempts, 0, "the sentinel member attempts nothing")
  Assert.equal(noted, 1, "the sentinel step still counts toward entry grace")
end

function T.sweet_scent_carries_the_live_radio_and_swarm_facts()
  local Music = require("game.hgss.src.pokegear.radio.Music")
  local RadioAudioFixture = require("tests.support.RadioAudioFixture")
  local seen = {}
  local service = {
    attempt = function(_, context, _)
      seen[#seen + 1] = context
      return { kind = "miss", reason = "no_opportunity" }
    end,
  }
  local runtime = fakeRuntime({
    _encounters = service,
    pokegearCatalog = { radioAudio = RadioAudioFixture.binding() },
    player = { fieldX = 665, fieldZ = 404 },
    audio = {
      currentRadioSequence = function()
        return RadioAudioFixture.sequenceIdFor(Music.HOENN_SEQUENCE)
      end,
      currentRadioSymbol = function()
        return RadioAudioFixture.canonicalFor(Music.HOENN_SEQUENCE)
      end,
    },
    roamerState = {
      isSwarmActive = function()
        return true
      end,
    },
    pokegearState = {
      readDailyIdentity = function()
        return { outbreakSeed = 7 }
      end,
    },
    currentOutbreak = function()
      return {
        seed = 7,
        mapId = 16,
        mapSymbol = "MAP_TEST",
        sectionEntry = 77,
        memberId = 11,
        methods = { { method = "land", species = "CHIKORITA" } },
      }
    end,
    session = {
      tick = 9,
      currentMap = {
        mapId = 16,
        mapSectionNativeId = 77,
        coordinateOrigin = { x = 0, z = 0 },
        collision = {
          containsLocal = function()
            return true
          end,
          getLocal = function()
            return { behavior = 2 }
          end,
        },
        fieldData = { wildEncounterMemberId = 11 },
      },
    },
  })
  local result = runtime:attemptSweetScentEncounter()
  Assert.equal(assert(result).kind, "miss", "the capture service misses without a rate")
  local context = assert(seen[1], "sweet scent attempts over the standing tile")
  Assert.equal(context.method, "grass")
  Assert.equal(context.modifiers.sweetScent, true)
  Assert.equal(context.modifiers.radio, "hoenn", "sweet scent stages the live music replacement")
  Assert.equal(context.modifiers.swarm, true, "sweet scent stages the live swarm")
end

function T.sweet_scent_and_fishing_admit_only_the_selected_outbreak_method()
  local seen = {}
  local service = {
    attempt = function(_, context, _)
      seen[#seen + 1] = context
      return { kind = "miss", reason = "no_opportunity" }
    end,
  }
  local event = {
    seed = 7,
    mapId = 16,
    mapSymbol = "MAP_TEST",
    sectionEntry = 77,
    memberId = 11,
    methods = { { method = "land", species = "CHIKORITA" } },
  }
  local runtime = fakeRuntime({
    _encounters = service,
    player = { fieldX = 665, fieldZ = 404 },
    currentOutbreak = function()
      return event
    end,
    session = {
      tick = 9,
      currentMap = {
        mapId = 16,
        mapSymbol = "MAP_TEST",
        mapSectionNativeId = 77,
        coordinateOrigin = { x = 0, z = 0 },
        collision = {
          containsLocal = function()
            return true
          end,
          getLocal = function()
            return { behavior = 2 }
          end,
        },
        fieldData = { wildEncounterMemberId = 11 },
      },
    },
  })
  runtime:attemptSweetScentEncounter()
  Assert.equal(seen[1].modifiers.swarm, true, "sweet scent admits the selected land replacement on grass")

  event.methods = { { method = "surf", species = "TOTODILE" } }
  runtime:attemptSweetScentEncounter()
  Assert.equal(seen[2].modifiers.swarm, false, "grass sweet scent never admits a selected surf replacement")

  event.methods = { { method = "old_rod", species = "SHEDINJA" } }
  runtime:attemptFishingEncounter("old_rod")
  Assert.equal(seen[3].modifiers.swarm, true, "fishing admits the selected applicable rod")
  runtime:attemptFishingEncounter("good_rod")
  Assert.equal(seen[4].modifiers.swarm, false, "fishing never admits a rod outside the selected event's options")
end

local function contestLiveFlagState()
  local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
  local liveFlag = assert(FieldScriptSymbols.flagsByName.FLAG_UNK_996)
  local state = { live = false }
  state.eventState = {
    isFlagSet = function(_, flagId)
      return state.live and flagId == liveFlag
    end,
  }
  return state
end

-- Inside a live contest hunt the scent routes to the contest
-- generation: the session's own source slots, the live-hunt context,
-- with no ordinary land, swarm, or radio replacement staged. Without
-- the live flag the scent stays on the ordinary field route.
function T.sweet_scent_inside_a_live_contest_hunt_reads_the_session_slots()
  local seen = {}
  local service = {
    attempt = function(_, context, _)
      seen[#seen + 1] = context
      return { kind = "miss", reason = "no_opportunity" }
    end,
  }
  local contestSlots = { { species = "EEVEE", lvlmin = 5, lvlmax = 5, rate = 100, score = 40 } }
  local flagState = contestLiveFlagState()
  local runtime = fakeRuntime({
    _encounters = service,
    eventState = flagState.eventState,
    player = { fieldX = 665, fieldZ = 404 },
    bugContest = {
      canHunt = function()
        return true
      end,
      encounterSlots = function()
        return contestSlots
      end,
    },
    session = {
      tick = 9,
      currentMap = {
        mapId = 487,
        mapSymbol = "MAP_NATIONAL_PARK_BUG_CATCHING_CONTEST",
        mapSectionNativeId = 207,
        coordinateOrigin = { x = 0, z = 0 },
        collision = {
          containsLocal = function()
            return true
          end,
          getLocal = function()
            return { behavior = 2 }
          end,
        },
        fieldData = { wildEncounterMemberId = 24 },
      },
    },
  })
  runtime:attemptSweetScentEncounter()
  Assert.equal(seen[1].method, "grass", "without the live flag the scent stays on the ordinary route")

  flagState.live = true
  local result = runtime:attemptSweetScentEncounter()
  Assert.equal(assert(result).kind, "miss", "the contest scent attempt reaches the encounter service")
  local context = assert(seen[2], "the live scent attempts over the standing tile")
  Assert.equal(context.method, "bug_contest", "the standing scent routes to the contest context inside a hunt")
  Assert.equal(context.movement, "field_move", "the scent rides the forced field-move route the service stages")
  Assert.equal(context.modifiers.sweetScent, true, "the scent exemption rides the contest attempt")
  Assert.equal(context.modifiers.radio, "none", "no radio replacement stages inside a hunt")
  Assert.equal(context.modifiers.swarm, false, "no swarm replacement stages inside a hunt")
  Assert.equal(
    assert(context.modifiers.bugContest).slots,
    contestSlots,
    "the attempt carries the session contest slots"
  )
end

-- A committed grass step inside a live hunt likewise reads the
-- session slots under the contest method, and the same step without
-- the live flag keeps the ordinary land encounter.
function T.committed_step_inside_a_live_contest_hunt_reads_the_session_slots()
  local seen = {}
  local service = {
    attempt = function(_, context, _)
      seen[#seen + 1] = context
      return { kind = "miss", reason = "no_opportunity" }
    end,
  }
  local contestSlots = { { species = "EEVEE", lvlmin = 5, lvlmax = 12, rate = 80, score = 40 } }
  local flagState = contestLiveFlagState()
  local runtime = fakeRuntime({
    _encounters = service,
    eventState = flagState.eventState,
    player = { fieldX = 665, fieldZ = 404 },
    playerData = { profile = {} },
    bugContest = {
      canHunt = function()
        return true
      end,
      encounterSlots = function()
        return contestSlots
      end,
    },
    session = {
      setBattleActive = function() end,
      tick = 7,
      takeCommittedStep = function()
        return { serial = 1, fieldX = 665, fieldZ = 404 }
      end,
      mapEntryController = {
        isActive = function()
          return false
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      currentMap = {
        mapId = 487,
        mapSectionNativeId = 207,
        coordinateOrigin = { x = 0, z = 0 },
        collision = {
          containsLocal = function()
            return true
          end,
          getLocal = function()
            return { behavior = 2 }
          end,
        },
        fieldData = { wildEncounterMemberId = 24 },
      },
    },
  })
  runtime:_consumeCommittedStep()
  Assert.equal(seen[1].method, "grass", "without the live flag the step keeps the ordinary land encounter")

  flagState.live = true
  runtime._currentRadioEffect = function()
    return "march"
  end
  runtime:_consumeCommittedStep()
  local context = assert(seen[2], "the live step attempts once")
  Assert.equal(context.method, "bug_contest", "the committed step routes to the contest context inside a hunt")
  Assert.equal(context.modifiers.bugContest.slots, contestSlots, "the step carries the session contest slots")
  Assert.equal(
    context.modifiers.radio,
    "march",
    "the live march rate stages inside a hunt; species replacements never reach contest slots"
  )
  Assert.equal(context.modifiers.swarm, false, "no swarm replacement stages inside a hunt")

  -- The hunt follows the live flag off the contest map too: the
  -- native step check selects contest generation from the flag
  -- alone, on whatever map the player stands on.
  runtime.session.currentMap.mapId = 11
  runtime.session.currentMap.mapSymbol = nil
  runtime:_consumeCommittedStep()
  local offMap = assert(seen[3], "the off-map step attempts once")
  Assert.equal(offMap.method, "bug_contest", "an off-map step inside a live hunt still routes to the contest context")
  Assert.equal(offMap.modifiers.bugContest.slots, contestSlots, "the off-map step carries the session contest slots")
end

-- Producer-prepared encounters for the admission lanes: the real
-- encounter service owns the prepared record shape (the method rides
-- `provenance`, never a top-level field), so admission is proven
-- against the canonical producer contract on both launch lanes.
local function producerContestEncounter()
  local EncounterFixture = require("libs.hgss.tests.encounter_fixture")
  local ItemFixture = require("libs.items.tests.item_fixture")
  local Catalog = require("libs.hgss.src.encounters.HgssEncounterCatalog")
  local Service = require("libs.hgss.src.encounters.HgssEncounterService")
  local WildMonFactory = require("libs.hgss.src.encounters.WildMonFactory")
  local monCatalog = CatalogFixture.makeCatalog()
  local service = Service.new({
    catalog = Catalog.new(EncounterFixture.vectorCatalog()),
    wildFactory = WildMonFactory.new({
      catalog = monCatalog,
      items = ItemFixture.makeCatalog(),
      charmap = CatalogFixture.CHARMAP,
      games = CatalogFixture.GAMES,
      languages = CatalogFixture.LANGUAGES,
      game = "soulsilver",
      language = "english",
    }),
    levelOf = EncounterFixture.levelProvider(monCatalog),
  })
  local slots = {}
  for index = 1, 10 do
    slots[index] = { species = "EEVEE", lvlmin = 5, lvlmax = 5, rate = 100 - index * 10, score = 40 }
  end
  local context = EncounterFixture.context({ method = "bug_contest", movement = "field_move" })
  context.modifiers = EncounterFixture.modifiers({ bugContest = { slots = slots } })
  local result = service:attempt(context, EncounterFixture.spyStream(4242))
  Assert.equal(result.kind, "prepared", "the producer prepares the forced contest encounter")
  return assert(result.encounter, "the producer encounter rides the attempt")
end

local function producerGrassEncounter()
  local EncounterFixture = require("libs.hgss.tests.encounter_fixture")
  local ItemFixture = require("libs.items.tests.item_fixture")
  local Catalog = require("libs.hgss.src.encounters.HgssEncounterCatalog")
  local Service = require("libs.hgss.src.encounters.HgssEncounterService")
  local WildMonFactory = require("libs.hgss.src.encounters.WildMonFactory")
  local monCatalog = CatalogFixture.makeCatalog()
  local service = Service.new({
    catalog = Catalog.new(EncounterFixture.vectorCatalog()),
    wildFactory = WildMonFactory.new({
      catalog = monCatalog,
      items = ItemFixture.makeCatalog(),
      charmap = CatalogFixture.CHARMAP,
      games = CatalogFixture.GAMES,
      languages = CatalogFixture.LANGUAGES,
      game = "soulsilver",
      language = "english",
    }),
    levelOf = EncounterFixture.levelProvider(monCatalog),
  })
  EncounterFixture.pastGrace(service)
  local result = service:attempt(EncounterFixture.context(), EncounterFixture.spyStream(0))
  Assert.equal(result.kind, "prepared", "the producer prepares the ordinary grass encounter")
  return assert(result.encounter, "the producer encounter rides the attempt")
end

-- Admission of a producer-prepared contest encounter freezes the
-- admitted session context and a detached held-catch snapshot into
-- the launch payload on both the step and forced launch lanes; an
-- ordinary producer encounter carries no contest context, and a
-- contest encounter outside the live hunt refuses instead of falling
-- through to an ordinary capture.
function T.contest_step_admission_freezes_the_session_context_and_held_snapshot()
  local flagState = contestLiveFlagState()
  local heldSnapshot = { species = "PICHU", level = 5, personality = 4242 }
  local admitted = { mode = "contest", sessionId = "contest-session-1", ballsRemainingBefore = 18 }
  local runtime = fakeRuntime({
    monCatalog = CatalogFixture.makeCatalog(),
    eventState = flagState.eventState,
    bugContest = {
      canHunt = function()
        return flagState.live
      end,
      admitBattle = function()
        return admitted
      end,
      heldMon = function()
        return heldSnapshot
      end,
    },
  })
  local launches = {}
  runtime.battleCoordinator = {
    nextLaunchIdentity = function()
      return "wild#1"
    end,
    clearReceipt = function() end,
    launchPresentedBattle = function(_, launchId, request, method)
      launches[#launches + 1] = { launchId = launchId, request = request, method = method }
    end,
    launchBattle = function(_, spec)
      launches[#launches + 1] = { request = { payload = spec.details } }
      return "wild#1"
    end,
  }
  flagState.live = true
  local contestEncounter = producerContestEncounter()
  Assert.equal(contestEncounter.provenance.method, "bug_contest", "the producer records the contest method")
  runtime:_admitStepEncounter(contestEncounter, "grass", nil)
  local launched = assert(launches[1], "the contest encounter reaches the presented launch")
  Assert.deepEqual(launched.request.payload.captureContext, admitted, "the step launch carries the admitted context")
  Assert.deepEqual(launched.request.payload.contestHeldMon, heldSnapshot, "the step launch freezes the held snapshot")
  Assert.isFalse(
    rawequal(launched.request.payload.contestHeldMon, heldSnapshot),
    "the frozen held snapshot is detached from the session record"
  )

  -- The forced (Sweet Scent) lane admits the same prepared record.
  launches = {}
  runtime.pendingEncounter = producerContestEncounter()
  runtime:launchBattle({
    kind = "wild",
    details = { species = "EEVEE", level = 5, attemptId = runtime.pendingEncounter.id },
  })
  local forced = assert(launches[1], "the forced contest launch reaches the battle host")
  Assert.deepEqual(forced.request.payload.captureContext, admitted, "the forced launch carries the admitted context")
  Assert.deepEqual(forced.request.payload.contestHeldMon, heldSnapshot, "the forced launch freezes the held snapshot")
  runtime.pendingEncounter = nil

  -- An ordinary producer encounter never acquires a contest context,
  -- even while the hunt flag stands.
  launches = {}
  runtime:_admitStepEncounter(producerGrassEncounter(), "grass", nil)
  Assert.isNil(assert(launches[1]).request.payload.captureContext, "an ordinary admission carries no contest context")
  Assert.isNil(assert(launches[1]).request.payload.contestHeldMon, "an ordinary admission freezes no held snapshot")

  -- A contest-prepared encounter outside the live hunt refuses its
  -- admission rather than launching as an ordinary capture.
  flagState.live = false
  launches = {}
  Assert.throws(function()
    runtime:_admitStepEncounter(producerContestEncounter(), "grass", nil)
  end, "a stale contest admission refuses")
  Assert.equal(#launches, 0, "the stale contest encounter never launches")
end

-- Inside a live safari visit the same scent routes to the native
-- safari generation (the source sweet-scent check reads the safari
-- system flag): the visit's own area slots for the standing tile,
-- with the scent exemption kept and no ordinary replacements staged.
function T.sweet_scent_inside_a_safari_visit_reads_the_visit_slots()
  local seen = {}
  local service = {
    attempt = function(_, context, _)
      seen[#seen + 1] = context
      return { kind = "miss", reason = "no_opportunity" }
    end,
  }
  local slotArgs = {}
  local safariSlots = { { species = "EEVEE", level = 5, minLevel = 5, maxLevel = 5 } }
  local runtime = fakeRuntime({
    _encounters = service,
    player = { fieldX = 665, fieldZ = 404 },
    safariZone = {
      isActive = function()
        return true
      end,
      areaIndexAt = function(_, x, z)
        return x + z
      end,
      encounterSlots = function(_, areaIndex, method, time)
        slotArgs[#slotArgs + 1] = { areaIndex = areaIndex, method = method, time = time }
        return safariSlots
      end,
    },
    session = {
      tick = 9,
      currentMap = {
        mapId = 357,
        mapSectionNativeId = 77,
        coordinateOrigin = { x = 0, z = 0 },
        collision = {
          containsLocal = function()
            return true
          end,
          getLocal = function()
            return { behavior = 2 }
          end,
        },
        fieldData = { wildEncounterMemberId = 255 },
      },
    },
  })
  local result = runtime:attemptSweetScentEncounter()
  Assert.equal(assert(result).kind, "miss", "the safari scent attempt reaches the encounter service")
  local context = assert(seen[1], "sweet scent attempts over the standing tile")
  Assert.equal(context.method, "safari", "the standing scent routes to the safari context inside a visit")
  Assert.equal(context.movement, "field_move", "the scent rides the forced field-move route the service stages")
  Assert.equal(
    assert(context.modifiers.safari).tileMethod,
    "grass",
    "the scent names the standing land tile kind for the level reseat"
  )
  Assert.equal(context.modifiers.sweetScent, true, "the scent exemption rides the safari attempt")
  Assert.equal(context.modifiers.radio, "none", "no radio replacement stages inside the visit")
  Assert.equal(context.modifiers.swarm, false, "no swarm replacement stages inside the visit")
  Assert.equal(assert(context.modifiers.safari).slots, safariSlots, "the attempt carries the visit area slots")
  Assert.deepEqual(
    slotArgs,
    { { areaIndex = 1069, method = "land", time = "day" } },
    "slots read for the standing area"
  )
end

function T.committed_steps_read_inactive_repel_without_a_party()
  local runtime, _, captured = leadStepRuntime({})
  runtime:_consumeCommittedStep()
  local context = assert(captured(), "the committed step attempts without lead facts")
  Assert.isNil(context.lead, "no party means no lead")
  Assert.isNil(context.firstAlive, "no party means no alive mon")
  Assert.isNil(context.modifiers.leadAbility, "no party means no ability")
  Assert.equal(context.modifiers.repel, false, "no roamer state reads inactive")
  Assert.equal(context.modifiers.repelSteps, 0, "no roamer state reads spent")
  Assert.equal(context.modifiers.followActive, false, "no follower reads inactive")
  Assert.equal(context.environment.weather, "snow", "weather derives without a party")
end

-- The step that spends the last repel step claims the step with the
-- source wear-off scene (std_repel_wore_off 2022): the counter reads
-- spent and no encounter attempt runs for that step.
function T.repel_wearing_off_claims_the_step_with_the_source_scene()
  local EncounterFixture = require("libs.hgss.tests.encounter_fixture")
  local RoamerState = EncounterFixture.requirePresent(
    "libs.hgss.src.encounters.HgssRoamerState",
    "stable roaming state owns the live repel counter"
  )
  local refs = EncounterFixture.refs()
  local roamers = RoamerState.new({ records = {}, species = refs.species, maps = refs.maps, repelSteps = 1 })
  local started = {}
  local runtime, _, captured = leadStepRuntime({
    roamerState = roamers,
    scripts = {
      client = {
        startSceneScript = function(_, scriptId, tick)
          started[#started + 1] = { scriptId = scriptId, tick = tick }
          return "scene-1"
        end,
      },
      worldState = {
        rng = {
          nextRaw = function()
            return 0
          end,
        },
      },
    },
  })
  runtime:_consumeCommittedStep()
  Assert.equal(roamers:repelSteps(), 0, "the wearing step spends the counter")
  Assert.equal(#started, 1, "the wearing step starts exactly one scene")
  Assert.equal(started[1].scriptId, "common.repel_wore_off", "wear-off runs the source scene")
  Assert.isNil(captured(), "a claimed step attempts no encounter")
end

-- A live counter ticks without claiming: the scene stays down and the
-- step attempts its encounter with the decremented counter.
function T.live_repel_ticks_without_claiming_the_scene()
  local EncounterFixture = require("libs.hgss.tests.encounter_fixture")
  local RoamerState = EncounterFixture.requirePresent(
    "libs.hgss.src.encounters.HgssRoamerState",
    "stable roaming state owns the live repel counter"
  )
  local refs = EncounterFixture.refs()
  local roamers = RoamerState.new({ records = {}, species = refs.species, maps = refs.maps, repelSteps = 5 })
  local started = {}
  local runtime, _, captured = leadStepRuntime({
    roamerState = roamers,
    scripts = {
      client = {
        startSceneScript = function(_, scriptId, tick)
          started[#started + 1] = { scriptId = scriptId, tick = tick }
          return "scene-1"
        end,
      },
      worldState = {
        rng = {
          nextRaw = function()
            return 0
          end,
        },
      },
    },
  })
  runtime:_consumeCommittedStep()
  Assert.equal(roamers:repelSteps(), 4, "a live counter ticks once")
  Assert.equal(#started, 0, "a live counter starts no scene")
  local context = assert(captured(), "a live step still attempts its encounter")
  Assert.equal(context.modifiers.repelSteps, 4)
end

-- Field moves carry the slot-0 lead for deterrence and generation but
-- never arm repel: the scripted path leaves suppression to the lead
-- ability alone.
function T.field_moves_carry_the_lead_without_repel()
  local lead = {
    species = "TOTODILE",
    ability = "INTIMIDATE",
    isEgg = false,
    personality = 12345,
    heldItem = "NONE",
    friendship = 70,
    met = { level = 12 },
    experience = 0,
  }
  local monService = {
    partyCount = function()
      return 1
    end,
    partyMon = function()
      return lead
    end,
    leadAliveSlot = function()
      return 0
    end,
  }
  local seen = {}
  local service = {
    attempt = function(_, context, _)
      seen[#seen + 1] = context
      return { kind = "miss", reason = "no_opportunity" }
    end,
  }
  local runtime = fakeRuntime({
    _encounters = service,
    monService = monService,
    session = {
      tick = 9,
      currentMap = { mapId = 16, mapSectionNativeId = 77, fieldData = { wildEncounterMemberId = 11 } },
    },
  })
  runtime:attemptFieldMoveEncounter("rock_smash", {})
  local context = assert(seen[1], "the field move attempts with lead facts")
  Assert.equal(context.method, "rock_smash")
  Assert.equal(context.movement, "field_move")
  Assert.equal(context.modifiers.leadAbility, "intimidate")
  Assert.equal(context.modifiers.repel, false, "field moves never arm repel")
  Assert.isNil(context.modifiers.repelSteps, "field moves count no repel")
  Assert.equal(context.lead, lead, "the slot-0 record rides as the lead")
  Assert.isNil(context.firstAlive, "field moves need no alive facts")
  Assert.equal(context.environment.weather, "none", "a map without snow reads none")
end

function T.egg_leads_arrive_without_an_ability() -- An egg slot-0 lead maps to no ability while the record still rides
  -- for its level.
  local lead = {
    species = "TOTODILE",
    ability = "INTIMIDATE",
    isEgg = true,
    personality = 12345,
    heldItem = "NONE",
    friendship = 70,
    met = { level = 5 },
    experience = 0,
  }
  local monService = {
    partyCount = function()
      return 1
    end,
    partyMon = function()
      return lead
    end,
    leadAliveSlot = function()
      return 0
    end,
  }
  local runtime, _, captured = leadStepRuntime({ monService = monService })
  runtime:_consumeCommittedStep()
  local context = assert(captured(), "the committed step attempts with egg facts")
  Assert.equal(context.lead, lead, "the slot-0 egg still rides as the lead")
  Assert.isNil(context.modifiers.leadAbility, "an egg lead maps to no ability")
end

-- The token-guarded per-launch factory binding: one owner, monotonic
-- identities, and stale unbinds never detach a replacement.
function T.battle_presentation_binding_rejects_stale_teardown()
  local runtime = fakeRuntime()
  local first = runtime:bindBattlePresentation(function(_)
    return headlessPort({ enters = 0, frames = {}, leaves = 0, disposed = 0 })
  end)
  Assert.isTrue(type(first) == "number", "binding issues an identity")
  Assert.isTrue(not pcall(runtime.bindBattlePresentation, runtime, function(_) end), "one binding owns the lifetime")
  runtime:unbindBattlePresentation(first + 1)
  Assert.notNil(runtime.battleCoordinator._battlePresentationFactory, "a stale unbind never drops the owner")
  runtime:unbindBattlePresentation(first)
  Assert.isNil(runtime.battleCoordinator._battlePresentationFactory, "the matching unbind releases")
  runtime:unbindBattlePresentation(first)
  local second = runtime:bindBattlePresentation(function(_)
    return headlessPort({ enters = 0, frames = {}, leaves = 0, disposed = 0 })
  end)
  Assert.isTrue(second ~= first, "identities never recycle across bindings")
end

function T.disposed_field_ignores_retained_battle_callbacks()
  local runtime = fakeRuntime()
  local sessionCalls = 0
  local retainedHost
  runtime.session = {
    dispose = function() end,
    setBattleActive = function()
      sessionCalls = sessionCalls + 1
    end,
    setForegroundHold = function()
      sessionCalls = sessionCalls + 1
    end,
  }
  runtime.input = { clearAll = function() end }
  runtime.menuComposer = { releaseModalHosts = function() end }
  runtime.battleCoordinator._captureLaunchEnvironment = function()
    return { terrain = "plain", time = "day", hour = 12 }
  end
  runtime.battleCoordinator._battleMusicRole = function()
    return nil
  end
  runtime:bindBattlePresentation(function(descriptor)
    retainedHost = descriptor.host
    return {}
  end)

  local launchId = runtime:launchBattle({ kind = "wild", details = {} })
  Assert.isTrue(type(retainedHost) == "table", "the admitted launch gives the screen its callbacks")
  Assert.equal(retainedHost.status().phase, "covering", "the host observes the live launch")
  local callsBeforeDispose = sessionCalls

  runtime:dispose()

  Assert.isNil(retainedHost.status(), "a retained screen loses its launch after field disposal")
  local accepted, submitFailure = retainedHost.submit({})
  Assert.isFalse(accepted, "a disposed launch cannot accept a screen reply")
  Assert.notNil(submitFailure, "the stale reply has the existing rejection shape")
  Assert.isFalse(retainedHost.recoveryInput({ pressedAction = true }), "a disposed launch cannot accept recovery input")
  retainedHost.notify("cover-complete")
  retainedHost.advance()
  Assert.isNil(runtime:battleStatus(launchId), "stale callbacks publish no battle result")
  Assert.isNil(runtime:lastBattleResult(), "stale callbacks publish no latest result")
  Assert.equal(sessionCalls, callsBeforeDispose, "stale callbacks never reacquire disposed field state")
end

-- A factory failure fails the admission loudly with no partial claim:
-- no launch record, no input hold, no music claim, and no battle.
function T.presented_admission_fails_closed_without_a_port()
  local holds = {}
  local runtime = fakeRuntime({
    playerData = { options = { textSpeed = "mid", textFrame = 0 }, profile = CatalogFixture.profile() },
    session = {
      setBattleActive = function(_, active)
        holds[#holds + 1] = active
      end,
      setForegroundHold = function(_, _)
        error("no hold may precede a constructed port", 2)
      end,
      currentMap = { mapId = 61, fieldData = { battleBackground = "general" } },
    },
    input = {
      clearAll = function()
        error("no input may clear before a constructed port", 2)
      end,
    },
    player = { fieldX = 1, fieldZ = 2, surfaceId = 0 },
  })
  runtime:bindBattlePresentation(function(_)
    error("composition lost its screen", 0)
  end)
  local ok, err = pcall(runtime.launchBattle, runtime, {
    kind = "wild",
    details = { species = "TOTODILE", level = 4 },
  })
  Assert.isFalse(ok, "admission without a port fails loudly")
  Assert.isTrue(tostring(err):find("admission failed", 1) ~= nil, "the failure names the admission")
  Assert.isNil(runtime.battleCoordinator._battleLaunch, "no launch record impersonates a battle")
  Assert.isNil(runtime.battleCoordinator:activeBattle(), "no battle constructs without a port")
  Assert.deepEqual(holds, {}, "no input hold precedes a constructed port")
end

-- The source selector chooses wild music even when a planning manifest
-- has no staged role table; the launch demand then stages that exact track.
function T.presented_wild_launch_selects_music_without_manifest_roles()
  local descriptor
  local runtime = fakeRuntime({
    versionId = "heartgold",
    cacheFs = {
      versionId = "heartgold",
      loadLua = function()
        return {}
      end,
    },
    session = {
      setBattleActive = function() end,
      setForegroundHold = function() end,
    },
    input = { clearAll = function() end },
  })
  runtime.battleCoordinator._captureLaunchEnvironment = function()
    return { sceneKey = "general/plain/day" }
  end
  runtime.battleCoordinator._captureTransitionContext = function()
    return {}
  end
  runtime:bindBattlePresentation(function(launchDescriptor)
    descriptor = launchDescriptor
    return {}
  end)

  runtime:launchBattle({ kind = "wild", details = { species = "CATERPIE" } })

  Assert.equal(descriptor.musicRole, "SEQ_GS_VS_NORAPOKE", "ordinary wild battles select their source track")
end

-- Launch environments resolve from compiled map facts and live avatar
-- state without consuming randomness: surfing overrides to ocean,
-- standing behavior selects terrain ahead of the background default,
-- indoor backgrounds pin day, and explicit request overrides ride along.
local function environmentRuntime(overrides)
  local base = {
    session = { currentMap = { mapId = 33, fieldData = { battleBackground = "general" } } },
    player = { fieldX = 5, fieldZ = 6, surfaceId = 0 },
    playerAvatar = {
      status = function()
        return { durableState = "walking" }
      end,
    },
    localClock = {
      nowLocal = function()
        return { hour = 12 }
      end,
    },
  }
  for key, value in pairs(overrides or {}) do
    base[key] = value
  end
  return fakeRuntime(base)
end

function T.launch_environments_resolve_from_compiled_facts()
  local runtime = environmentRuntime()
  local environment = runtime.battleCoordinator:_captureLaunchEnvironment({ kind = "wild", payload = {} }, "grass")
  Assert.equal(environment.background, "general", "the compiled background resolves")
  Assert.equal(environment.terrain, "plain", "general defaults to plain without a behavior")
  Assert.equal(environment.time, "day", "midday reads day")
  Assert.equal(environment.sceneKey, "general/plain/day", "the scene key joins its facts")
  Assert.equal(environment.method, "grass", "the step method rides along")
end

function T.launch_environments_apply_the_surfing_override()
  local runtime = environmentRuntime({
    playerAvatar = {
      status = function()
        return { durableState = "surfing" }
      end,
    },
  })
  local environment = runtime.battleCoordinator:_captureLaunchEnvironment({ kind = "wild", payload = {} }, "surf")
  Assert.equal(environment.background, "ocean", "surfing overrides to ocean")
  Assert.equal(environment.sceneKey, "ocean/water/day", "surfing water selects its scene")
end

function T.launch_environments_pin_indoor_time_and_keep_overrides()
  local runtime = environmentRuntime({
    session = { currentMap = { mapId = 61, fieldData = { battleBackground = "building_1" } } },
    localClock = {
      nowLocal = function()
        return { hour = 22 }
      end,
    },
  })
  local environment = runtime.battleCoordinator:_captureLaunchEnvironment({
    kind = "trainer",
    payload = { trainer = "rival", environment = { weather = "none" } },
  }, nil)
  Assert.equal(environment.background, "building_1", "interiors resolve their background")
  Assert.equal(environment.time, "day", "indoor backgrounds pin day")
  Assert.equal(environment.terrain, "building", "buildings default to building")
  Assert.deepEqual(environment.sourceEnvironment, { weather = "none" }, "explicit overrides ride untouched")
end

function T.launch_environments_reject_unknown_scenes_loudly()
  local runtime = environmentRuntime({
    session = { currentMap = { mapId = 7, fieldData = { battleBackground = "moon" } } },
  })
  local ok, err = pcall(
    runtime.battleCoordinator._captureLaunchEnvironment,
    runtime.battleCoordinator,
    { kind = "wild", payload = {} },
    "grass"
  )
  Assert.isFalse(ok, "an unmapped background fails the launch")
  Assert.isTrue(tostring(err):find("unknown scene context", 1) ~= nil, "the failure names the scene")
end

-- The standing metatile behavior selects the battle terrain ahead of the
-- compiled map background default, in native standing-tile precedence
-- (retail ROM behavior): ice, tall
-- and very tall grass, sand, snow, marsh mud, cave floor, then the native
-- surfable-water flag set. Every classified scene key passes the staged
-- scene parser instead of falling back to the background default.
local function standingMap(background, behavior)
  return {
    mapId = 33,
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function()
        return true
      end,
      getLocal = function()
        return { behavior = behavior }
      end,
    },
    fieldData = { battleBackground = background },
  }
end

-- The next encounter's battle scene stages ahead of time: with a presented
-- battle bound, a field update queues the scene the player's committed tile
-- would launch at near urgency, so the shared battle catalog behind it
-- builds before any encounter holds the field. An unchanged tile asks
-- nothing new; a tile that changes the scene asks again.
function T.field_updates_prefetch_the_encounter_scene_at_near_urgency()
  local requests = {}
  local runtime = environmentRuntime({
    derivedAssets = {
      requestBattleScene = function(sceneKey, urgency)
        requests[#requests + 1] = sceneKey .. "@" .. urgency
        return false
      end,
    },
  })
  local coordinator = runtime.battleCoordinator
  coordinator:prefetchEncounterScene()
  Assert.deepEqual(requests, {}, "a headless field without a presented battle prefetches nothing")
  runtime:bindBattlePresentation(function(_)
    error("no launch is admitted by a prefetch", 0)
  end)
  coordinator:prefetchEncounterScene()
  coordinator:prefetchEncounterScene()
  Assert.deepEqual(requests, { "general/plain/day@near" }, "the committed tile queues its scene once")
  runtime.session = { currentMap = standingMap("general", 2) }
  runtime.player = { fieldX = 6, fieldZ = 6, surfaceId = 0 }
  coordinator:prefetchEncounterScene()
  Assert.deepEqual(
    requests,
    { "general/plain/day@near", "general/grass/day@near" },
    "stepping into tall grass queues the grass scene"
  )
  Assert.isNil(coordinator:activeBattle(), "prefetching never launches a battle")
end

function T.standing_tile_behavior_selects_terrain_before_background_default()
  local cases = {
    { behavior = 32, terrain = "ice" },
    { behavior = 2, terrain = "grass" },
    { behavior = 3, terrain = "grass" },
    { behavior = 33, terrain = "sand" },
    { behavior = 168, terrain = "snow" },
    { behavior = 164, terrain = "great_marsh" },
    { behavior = 8, terrain = "cave" },
    { behavior = 16, terrain = "water" },
    { behavior = 17, terrain = "water" },
    { behavior = 18, terrain = "water" },
    { behavior = 19, terrain = "water" },
    { behavior = 20, terrain = "water" },
    { behavior = 21, terrain = "water" },
    { behavior = 25, terrain = "water" },
    { behavior = 42, terrain = "water" },
    { behavior = 80, terrain = "water" },
    { behavior = 81, terrain = "water" },
    { behavior = 82, terrain = "water" },
    { behavior = 83, terrain = "water" },
    { behavior = 115, terrain = "water" },
    { behavior = 120, terrain = "water" },
    { behavior = 124, terrain = "water" },
  }
  for _, case in ipairs(cases) do
    local runtime = environmentRuntime({
      session = { currentMap = standingMap("general", case.behavior) },
    })
    local environment = runtime.battleCoordinator:_captureLaunchEnvironment({ kind = "wild", payload = {} }, "grass")
    Assert.equal(environment.behavior, case.behavior, "the launch reports its standing behavior")
    Assert.equal(environment.background, "general", "the compiled background resolves")
    Assert.equal(
      environment.terrain,
      case.terrain,
      "standing behavior " .. case.behavior .. " selects " .. case.terrain
    )
    Assert.equal(environment.sceneKey, "general/" .. case.terrain .. "/day", "the classified tile joins its scene")
    Assert.notNil(
      BattlePresentationCache.parseSceneKey(environment.sceneKey),
      "the classified scene passes the staged scene parser"
    )
  end
  -- An explicit class beats the compiled background default: ice on a
  -- forest map reads ice, not the forest grass default.
  local forestRuntime = environmentRuntime({
    session = { currentMap = standingMap("forest", 32) },
  })
  local forest = forestRuntime.battleCoordinator:_captureLaunchEnvironment({ kind = "wild", payload = {} }, "grass")
  Assert.equal(forest.terrain, "ice", "the standing tile overrides the background default")
  Assert.equal(forest.sceneKey, "forest/ice/day", "the override joins its scene")
  Assert.notNil(
    BattlePresentationCache.parseSceneKey(forest.sceneKey),
    "the override scene passes the staged scene parser"
  )
end

-- Committed money adopts into the live wallet exactly once: the live profile
-- keeps its identity (scripts, mart, and the run gate borrow it, so a later
-- award must land in the saved record), and a second observation changes
-- nothing.
function T.committed_money_adopts_into_the_live_wallet_once()
  local runtime = fakeRuntime({
    playerData = { profile = { money = 3000 } },
  })
  local launch = {}
  local liveProfile = runtime.playerData.profile
  runtime.battleCoordinator:adoptCommittedPlayerMoney(launch, { player = { profile = { money = 2928 } } })
  Assert.equal(runtime.playerData.profile, liveProfile, "adoption mutates the borrowed live profile in place")
  Assert.equal(runtime.playerData.profile.money, 2928, "the debit reaches the live wallet")
  runtime.playerData.profile.money = 2928
  runtime.battleCoordinator:adoptCommittedPlayerMoney(launch, { player = { profile = { money = 2000 } } })
  Assert.equal(runtime.playerData.profile.money, 2928, "a second observation publishes nothing")
  local untouched = fakeRuntime({ playerData = { profile = { money = 3000 } } })
  untouched.battleCoordinator:adoptCommittedPlayerMoney({}, {})
  Assert.equal(untouched.playerData.profile.money, 3000, "a receipt without a candidate changes nothing")
end

-- A failed screen faults the runtime with its original error on the next
-- launch pump, before or after commitment; repeats keep the first cause
-- and stale identities are ignored.
function T.screen_failures_fault_the_runtime_with_the_first_cause()
  for _, phase in ipairs({ "active", "terminal" }) do
    local runtime = fakeRuntime({
      battleRuntime = {
        update = function() end,
        dispose = function() end,
        status = function()
          return { phase = "running" }
        end,
      },
    })
    local launchId = "screen-fail-" .. phase
    runtime.battleCoordinator._battleLaunch =
      { launchId = launchId, phase = phase, presented = true, request = { id = launchId } }
    runtime.battleCoordinator:_presentedNotify("stale#0", "screen-failed", "stale probe failure")
    runtime.battleCoordinator:_presentedNotify(launchId, "screen-failed", "probe screen failure")
    runtime.battleCoordinator:_presentedNotify(launchId, "screen-failed", "second probe failure")
    local ok, err = pcall(runtime.updateBattle, runtime)
    Assert.isFalse(ok, "a failed screen faults the runtime at " .. phase)
    Assert.equal(err, "probe screen failure", "the fault carries the first screen error at " .. phase)
  end
end

local function readyVersions()
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  return versions
end

local function validEntry(versionId)
  local entry = {
    saveId = "save-00000001",
    versionId = versionId,
    location = {
      mapSymbol = "MAP_NEW_BARK_PLAYER_HOUSE_2F",
      fieldX = 6,
      fieldZ = 6,
      facing = "south",
    },
    playerData = {
      profile = {
        name = "GOLD",
        gender = 0,
        trainerId = 1,
        money = 3000,
        coins = 0,
        badges = {},
        nationalDex = false,
        runningShoes = false,
        runningShoesLock = false,
        rivalName = "Silver",
      },
      options = { textSpeed = "mid", textFrame = 0 },
    },
    fieldTravel = { lastHealSpawn = "SPAWN_NEW_BARK" },
    fashionCase = require("libs.hgss.src.save.FashionCaseState").empty(),
    sysInfo = require("libs.hgss.src.save.SysInfoState").empty(),
    daycare = require("libs.hgss.src.save.DaycareState").initial(),
    fieldPoison = require("libs.hgss.src.save.FieldPoisonSave").initial(),
    fieldFriendship = require("libs.hgss.src.save.FieldFriendshipSave").initial(),
    playTime = PlayTime.new(),
    worldState = FieldEventState.new(),
    mons = require("tests.support.MonBucket").emptyForVersion(versionId),
    bag = require("libs.hgss.src.save.BagSave").empty(),
    mart = require("libs.hgss.src.save.MartSave").empty(),
    mailbox = require("libs.hgss.src.save.Mailbox").new():capture(),
    photoAlbum = require("libs.hgss.src.save.PhotoAlbum").new():capture(),
    safari = require("libs.hgss.src.save.SafariZoneSave").initial(1),
    pokeathlon = require("libs.hgss.src.save.PokeathlonSave").initial(),
    berryPots = require("libs.hgss.src.save.BerryPotsSave").initial(),
  }
  return entry
end

-- The smallest generated trainer identity in canonical order, so the
-- witness resolves whatever the prepared cache actually carries instead
-- of freezing one numeric identity into the suite.
local function firstTrainerKey(compiled)
  assert(type(compiled) == "table" and type(compiled.trainers) == "table", "generated trainers carry their records")
  local keys = {}
  for key in pairs(compiled.trainers) do
    keys[#keys + 1] = key
  end
  Assert.isTrue(#keys > 0, "generated trainers name at least one identity")
  table.sort(keys, function(left, right)
    return tostring(left) < tostring(right)
  end)
  return keys[1]
end

local function requireVersions(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("production battle boot needs a ready versioned cache", 0)
  end
  return versions
end

---@param versionId string
---@return table<string, unknown> headless runtime options over the produced corpus
local function runtimeOptions(versionId)
  local Fixture = require("tests.support.FieldStatePresentationFixture")
  local AssetPreparationQueue = require("libs.hgss.src.presentation.AssetPreparationQueue")
  local ResidentAssetCache = require("libs.hgss.src.field.ResidentAssetCache")
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local decoded = ResidentAssetCache.new({
    idleByteLimit = 64 * 1024 * 1024,
    release = function(value)
      value:release()
    end,
  })
  return {
    presentation = false,
    derivedAssets = Fixture.iconHost().derivedAssets,
    cacheFs = cacheFs,
    assetRuntime = {
      cacheFs = cacheFs,
      decoded = decoded,
      preparationQueue = AssetPreparationQueue.new(cacheFs, { decoded = decoded }),
    },
  }
end

-- A production boot reaches the real encounter service: an attempt on the
-- boot interior answers through composed generated data instead of the
-- absent-service nil. The interior table exists with zeroed rates, so the
-- composed service reports the zero-rate miss.
function T.boot_composes_the_live_encounter_service(context)
  local versions = requireVersions(context)
  for _, versionId in ipairs(versions) do
    local runtime = FieldRuntime.new(validEntry(versionId), runtimeOptions(versionId))
    local ok, err = xpcall(function()
      local attemptArgs = {
        eventId = 1,
        mapId = runtime.runtimeMap.mapId,
        method = "grass",
        movement = "step",
        modifiers = {},
        environment = {},
        timeOfDay = "day",
      }
      -- Past the native entry grace: the first steps refuse before any
      -- draw, and the refusal draws nothing from the world stream.
      for _ = 1, 3 do
        runtime:attemptEncounter(attemptArgs)
      end
      local result = runtime:attemptEncounter(attemptArgs)
      Assert.notNil(result, "production boot composes the live encounter service")
      Assert.equal(result.kind, "none", "a zero-rate interior table misses without an encounter")
      Assert.equal(result.reason, "no_opportunity", "zeroed rates miss instead of faulting")
    end, debug.traceback)
    local closeOk, closeErr = pcall(function()
      runtime:dispose()
    end)
    if ok and not closeOk then
      ok, err = false, closeErr
    end
    if not ok then
      error(err, 0)
    end
  end
end

-- A production boot launches a generated trainer identity through the
-- public battle seam: the numeric payload resolves through the composed
-- catalog and materializer into an owned battle lifetime that reports its
-- launch identity, with no caller-side scenario assembly. Production
-- scenarios fail loudly without conscious party members (and a native
-- double needs two openers), so the boot witness stocks two battle-eligible
-- members through the live mon service before the public launch; the
-- witness needs successful materialization and lifetime start, not a win.
function T.boot_resolves_a_generated_trainer_identity(context)
  local versions = requireVersions(context)
  for _, versionId in ipairs(versions) do
    local runtime = FieldRuntime.new(validEntry(versionId), runtimeOptions(versionId))
    local battle = nil
    local ok, err = xpcall(function()
      Assert.isTrue(
        runtime.monService:giveMon({ species = "CHIKORITA", level = 5 }),
        "the boot battle needs its first battle-eligible party member"
      )
      Assert.isTrue(
        runtime.monService:giveMon({ species = "CHIKORITA", level = 6 }),
        "the boot battle needs its second battle-eligible party member"
      )
      local compiled = BattleDataCache.loadTrainers(GeneratedCacheFixture.reader(versionId))
      local key = firstTrainerKey(compiled)
      -- The smallest generated identity is a rival template, which resolves
      -- its display name from the saved profile's rival name (non-rival
      -- templates ignore it).
      battle = runtime:startBattle({
        request = {
          id = "launch-boot-trainer",
          kind = "trainer",
          payload = { trainer = key },
        },
      })
      Assert.notNil(battle, "the public launch owns its battle lifetime")
      Assert.isTrue(runtime.battleCoordinator:activeBattle() == battle, "the launch publishes the owned lifetime")
      local launched = battle:status()
      Assert.isTrue(
        launched.phase == "preparing" or launched.phase == "entering" or launched.phase == "running",
        "the generated identity reaches a valid battle lifecycle"
      )
      Assert.notNil(runtime:battleStatus("launch-boot-trainer"), "the owned battle reports its launch identity")
    end, debug.traceback)
    local closeOk, closeErr = pcall(function()
      runtime:dispose()
    end)
    if ok and not closeOk then
      ok, err = false, closeErr
    end
    if ok and battle ~= nil and not battle:isReleased() then
      ok, err = false, "teardown releases the owned battle lifetime"
    end
    if not ok then
      error(err, 0)
    end
  end
end

-- A directly constructed battle over the live party suppresses field
-- input before the first fixed tick runs, and disposing it resumes
-- initiation on the next tick without any field-owned battle handle.
function T.direct_battle_blocks_the_first_tick_and_releases_the_next()
  local BattleRuntime = require("game.hgss.src.battle.BattleRuntime")
  local FieldSession = require("libs.hgss.src.field.FieldSession")
  local party = newPartyOwner()
  local gate = false
  local events = {}
  local session = {
    accumulator = 0,
    setBattleActive = function(_, active)
      gate = active == true
      events[#events + 1] = gate and "gate-true" or "gate-false"
    end,
    mapEntryController = {
      isActive = function()
        return false
      end,
    },
    updateFixed = function()
      events[#events + 1] = gate and "tick-blocked" or "tick-initiated"
    end,
  }
  local runtime = fakeRuntime({
    monService = party,
    session = session,
    applicationHost = {
      error = function()
        return nil
      end,
    },
    transition = {
      error = nil,
      beginHostUpdate = function() end,
      updateSourceFrame = function() end,
      consumeCompleted = function()
        return nil
      end,
    },
    scentTint = { updateSourceFrame = function() end },
    fishingHost = { updateFixed = function() end, notice = function() end },
    screenFade = { updateSourceFrame = function() end },
  })
  local portRecord = { enters = 0, frames = {}, leaves = 0, disposed = 0 }
  local battle = BattleRuntime.new({
    request = { id = "launch-direct-first-tick", kind = "wild", payload = { species = "TOTODILE", level = 4 } },
    party = party,
    presentation = headlessPort(portRecord),
  })
  runtime:update(FieldSession.FIXED_DT)
  Assert.equal(events[1], "gate-true", "the direct owner suppresses input before field simulation")
  local firstTick = nil
  for _, event in ipairs(events) do
    if event == "tick-blocked" or event == "tick-initiated" then
      firstTick = event
      break
    end
  end
  Assert.equal(firstTick, "tick-blocked", "held movement never initiates while the direct battle owns decisions")
  battle:dispose()
  for index = #events, 1, -1 do
    events[index] = nil
  end
  runtime:update(FieldSession.FIXED_DT)
  Assert.equal(events[1], "gate-false", "release publishes instead of latching the suppression")
  local releasedTick = nil
  for _, event in ipairs(events) do
    if event == "tick-blocked" or event == "tick-initiated" then
      releasedTick = event
      break
    end
  end
  Assert.equal(releasedTick, "tick-initiated", "the next tick resumes without a field-owned handle")
end

-- The owned launch and return interval stays suppressed from launch
-- through settlement: the gate never clears mid-interval and a normal
-- return publishes its release without re-suppressing.
function T.owned_battle_interval_stays_suppressed_through_return()
  local party = newPartyOwner()
  local runtime, battleFlags = fakeRuntime({ monService = party })
  local portRecord = { enters = 0, frames = {}, leaves = 0, disposed = 0 }
  local foe = foeRecord("TOTODILE", 4, 0x5EED0004)
  local request =
    { id = "launch-owned-interval", kind = "wild", payload = { species = "TOTODILE", level = 4, mon = foe } }
  local scenario = ScenarioFactory.fromEncounter(request.payload, {
    party = party,
    player = { trainerId = 99, trainerName = "MINT", language = "french", trainerClassKey = "PKMN_TRAINER_ETHAN" },
  })
  local battle = runtime:startBattle({
    request = request,
    scenario = scenario,
    presentation = headlessPort(portRecord),
  })
  Assert.isTrue(battleFlags[1], "launch freezes player input")
  local finished = driveToSettled(runtime, battle)
  Assert.equal(finished.phase, "complete", "answered decisions finish the owned battle")
  Assert.isNil(runtime.battleCoordinator:activeBattle(), "settlement releases the owned lifetime")
  Assert.isFalse(battleFlags[#battleFlags], "return releases player input")
  local released = false
  for _, flag in ipairs(battleFlags) do
    if released then
      Assert.isFalse(flag, "release never re-suppresses the field")
    elseif flag == false then
      released = true
    end
  end
  Assert.isTrue(released, "settlement publishes its release")
end

-- A leaving launch suppresses input before any owned battle exists,
-- and a failed owned battle faults loudly instead of resuming the story.
function T.launch_suppresses_early_and_failed_battles_fault()
  local runtime, battleFlags = fakeRuntime()
  local launchId = runtime:launchBattle({ kind = "wild", details = { species = "TOTODILE", level = 4 } })
  Assert.notNil(launchId, "the host launch issues its identity")
  runtime:updateBattle()
  Assert.isTrue(battleFlags[#battleFlags], "the leaving launch suppresses input before the battle exists")
  local failedRuntime = fakeRuntime()
  local broken = failedRuntime:startBattle({
    request = wildRequest("launch-interval-broken"),
    scenario = { format = "wild-single" },
  })
  Assert.notNil(broken, "the broken launch still owns its lifetime")
  local ok = true
  for _ = 1, 10 do
    ok = pcall(failedRuntime.updateBattle, failedRuntime)
    if not ok then
      break
    end
  end
  Assert.equal(broken:status().phase, "failed", "an unbuildable owned battle reports failure")
  Assert.isNil(failedRuntime.battleCoordinator:activeBattle(), "failures release the owned lifetime")
  Assert.isFalse(ok, "failed battles reach the field error handler instead of resuming")
end

local function syntheticFontDef()
  return { glyphs = { [0] = { advance = 8 } }, charmap = {}, lineHeight = 16 }
end

local function syntheticContinueCursor()
  return { cycle = { 0, 1, 2, 3 }, framePrinterTicks = 4 }
end

local function modalRecordingInput()
  local calls = { begun = 0, cleared = 0 }
  local input = { calls = calls }
  function input:beginUi(_)
    calls.begun = calls.begun + 1
  end
  function input:clearUi()
    calls.cleared = calls.cleared + 1
  end
  return input
end

local function modalBoot()
  return {
    fontDef = syntheticFontDef(),
    cacheFs = {
      loadLua = function()
        return nil
      end,
    },
    uiManifest = { dialogueFrames = { continueCursor = syntheticContinueCursor() } },
    loadedGame = nil,
    restoredAudio = nil,
  }
end

local function modalRuntime(topology)
  return {
    viewportWidth = 256,
    viewportHeight = 192,
    screenTopology = topology,
    mapLoader = {
      world = {},
      release = function() end,
    },
    input = modalRecordingInput(),
    displayContext = {
      measure = function(_, width, height)
        return { width = width, height = height }
      end,
    },
    playerData = {
      profile = { name = "GOLD", gender = 0, trainerId = 1 },
      options = { textSpeed = "mid", textFrame = 0 },
    },
    monCatalog = {},
    presentationOverrides = nil,
  }
end

local function modalCallbacks(audioBuilds, menuBox)
  return {
    buildAudio = function(_, _)
      audioBuilds.count = audioBuilds.count + 1
      return {
        play = function() end,
      }
    end,
    menuFactory = function(_)
      return menuBox.current
    end,
    fieldAction = function(_, _)
      error("composition must not admit field actions", 0)
    end,
  }
end

-- Teardown releases exactly the acquired modal hosts in construction order,
-- including an open menu, while later-lifetime hosts stay owned by the root.
function T.modal_release_disposes_only_acquired_hosts_in_order()
  local Coordinator = require("game.hgss.src.field.FieldMenuCompositionCoordinator")
  local runtime = modalRuntime(nil)
  local menuBox = { current = nil }
  local composer = Coordinator.new(runtime)
  Assert.isTrue(type(composer.releaseModalHosts) == "function", "the menu coordinator owns modal host release")
  composer:composeModalHosts(modalBoot(), modalCallbacks({ count = 0 }, menuBox))
  local released = {}
  local function recordDispose(host, name)
    local original = assert(host.dispose, name .. " owns disposal")
    host.dispose = function(self)
      local result = original(self)
      released[#released + 1] = name
      return result
    end
  end
  recordDispose(runtime.dialogue, "dialogue")
  recordDispose(runtime.signpost, "signpost")
  recordDispose(runtime.applicationHost, "applicationHost")
  menuBox.current = {
    dispose = function()
      released[#released + 1] = "menu"
    end,
  }
  Assert.isTrue(runtime.applicationHost:requestOpen(5), "the menu opens before teardown")
  Assert.isTrue(runtime.applicationHost:isActive(), "the open menu owns the tick")
  composer:releaseModalHosts()
  Assert.deepEqual(
    released,
    { "dialogue", "signpost", "menu", "applicationHost" },
    "teardown releases the acquired hosts with the open menu inside its owner"
  )
  Assert.isNil(runtime.dialogue, "release clears the dialogue field")
  Assert.isNil(runtime.signpost, "release clears the signpost field")
  Assert.isNil(runtime.applicationHost, "release clears the application host field")
  Assert.notNil(runtime.menuHost, "release keeps later-lifetime hosts")
  Assert.notNil(runtime.yesNoHost, "release keeps the choice host")
  Assert.notNil(runtime.starterChoice, "release keeps the starter host")
  Assert.notNil(runtime.monNaming, "release keeps the naming host")
  Assert.equal(runtime.input.calls.cleared, 1, "teardown releases the held menu input exactly once")
  composer:releaseModalHosts()
  Assert.deepEqual(released, { "dialogue", "signpost", "menu", "applicationHost" }, "repeated release stays a no-op")
end

-- A constructor failure after the early host groups propagates the original
-- error with the acquired hosts published, so the shared teardown releases
-- exactly those hosts.
function T.failed_modal_construction_publishes_acquired_hosts_for_teardown()
  local Coordinator = require("game.hgss.src.field.FieldMenuCompositionCoordinator")
  local StarterChoice = require("game.hgss.src.starters.StarterChoiceState")
  local originalStarterNew = StarterChoice.new
  StarterChoice.new = function()
    error("injected starter failure", 0)
  end
  local runtime = setmetatable(modalRuntime(nil), FieldRuntime)
  runtime.scriptHosts = {
    audio = {
      play = function() end,
    },
  }
  runtime.menuComposer = Coordinator.new(runtime)
  local ok, err = pcall(function()
    runtime:_composeFieldUi(modalBoot())
  end)
  StarterChoice.new = originalStarterNew
  Assert.isFalse(ok, "construction failure propagates")
  Assert.isTrue(tostring(err):find("injected starter failure", 1, true) ~= nil, "the original failure surfaces")
  Assert.notNil(runtime.menuHost, "acquired hosts publish before the failure")
  Assert.notNil(runtime.dialogue, "acquired dialogue publishes before the failure")
  Assert.notNil(runtime.signpost, "acquired signpost publishes before the failure")
  Assert.isNil(runtime.starterChoice, "the failed host stays unacquired")
  Assert.isNil(runtime.applicationHost, "later hosts stay unacquired")
  local disposed = {}
  local function recordDispose(host, name)
    local original = assert(host.dispose, name .. " owns disposal")
    host.dispose = function(self)
      disposed[#disposed + 1] = name
      return original(self)
    end
  end
  recordDispose(runtime.dialogue, "dialogue")
  recordDispose(runtime.signpost, "signpost")
  local releaseOk, releaseErr = pcall(function()
    runtime:_releaseAll()
  end)
  Assert.isTrue(releaseOk, "teardown completes after partial construction: " .. tostring(releaseErr))
  Assert.deepEqual(disposed, { "dialogue", "signpost" }, "teardown releases exactly the acquired hosts in order")
  Assert.isNil(runtime.dialogue, "teardown clears the released dialogue")
  Assert.isNil(runtime.signpost, "teardown clears the released signpost")
end

-- The fixed-tick, world-settle, and battle-pump order survives composition
-- changes: the gate reconciles before the first tick and again after the
-- pump, a held direct battle suppresses first, and release publishes.
function T.field_tick_keeps_battle_gate_positions()
  local FieldSession = require("libs.hgss.src.field.FieldSession")
  local events = {}
  local function clearEvents()
    for index = #events, 1, -1 do
      events[index] = nil
    end
  end
  local session = {
    accumulator = 0,
    setBattleActive = function(_, active)
      events[#events + 1] = active and "gate-true" or "gate-false"
    end,
    mapEntryController = {
      isActive = function()
        return false
      end,
    },
    updateFixed = function()
      events[#events + 1] = "tick"
    end,
  }
  local runtime = fakeRuntime({
    session = session,
    applicationHost = {
      error = function()
        return nil
      end,
    },
    transition = {
      error = nil,
      beginHostUpdate = function() end,
      updateSourceFrame = function() end,
      consumeCompleted = function()
        return nil
      end,
    },
    scentTint = { updateSourceFrame = function() end },
    fishingHost = { updateFixed = function() end, notice = function() end },
    screenFade = {
      updateSourceFrame = function() end,
    },
    playTime = {
      advance = function() end,
    },
  })
  runtime:update(FieldSession.FIXED_DT)
  Assert.deepEqual(
    events,
    { "gate-false", "tick", "gate-false" },
    "the gate reconciles before the first tick and again after the pump"
  )
  local BattleRuntime = require("game.hgss.src.battle.BattleRuntime")
  local party = newPartyOwner()
  local battle = BattleRuntime.new({
    request = { id = "gate-direct", kind = "wild", payload = { species = "TOTODILE", level = 4 } },
    party = party,
    presentation = headlessPort({ enters = 0, frames = {}, leaves = 0, disposed = 0 }),
  })
  runtime.monService = party
  clearEvents()
  runtime:update(FieldSession.FIXED_DT)
  Assert.deepEqual(
    events,
    { "gate-true", "tick", "gate-true" },
    "a held direct battle suppresses before the first tick"
  )
  battle:dispose()
  clearEvents()
  runtime:update(FieldSession.FIXED_DT)
  Assert.deepEqual(
    events,
    { "gate-false", "tick", "gate-false" },
    "release publishes instead of latching the suppression"
  )
  local launchId = runtime:launchBattle({ kind = "wild", details = { species = "TOTODILE", level = 4 } })
  Assert.notNil(launchId, "the host launch issues its identity")
  clearEvents()
  runtime:updateBattle()
  Assert.isNil(runtime.battleCoordinator:activeBattle(), "no battle exists while leaving")
  Assert.equal(events[#events], "gate-true", "the leaving launch suppresses before the battle exists")
end

-- A committed step that resolved an encounter tile consults the source roamer
-- gate after the tile rolls: the attempt names the ordinary table method
-- with the raw map identity for the gate, while a slot on another route
-- leaves the ordinary attempt untouched. The gate's draws live in the
-- service stream after the tile opportunity, so the pre-attempt path draws
-- nothing here.
function T.committed_steps_meet_the_standing_roamer_through_the_source_gate()
  local EncounterFixture = require("libs.hgss.tests.encounter_fixture")
  local RoamerState = EncounterFixture.requirePresent(
    "libs.hgss.src.encounters.HgssRoamerState",
    "stable roaming state owns the source step gate"
  )
  local refs = EncounterFixture.refs()
  local function stepRuntime(recordLocation, values)
    local roamers = RoamerState.new({
      records = { EncounterFixture.roamerRecord(EncounterFixture.roamerMon(), recordLocation, "roaming", 0) },
      species = refs.species,
      maps = refs.maps,
    })
    local stream = rawTokens(values)
    local runtime, _, captured = leadStepRuntime({
      roamerState = roamers,
      scripts = { worldState = { rng = stream } },
      session = {
        tick = 41,
        takeCommittedStep = function()
          return { serial = 1, fieldX = 5, fieldZ = 7 }
        end,
        mapEntryController = {
          isActive = function()
            return false
          end,
        },
        dialogue = {
          isModal = function()
            return false
          end,
        },
        currentMap = { mapId = 11, fieldData = { wildEncounterMemberId = 11 }, effectiveWeatherId = 5 },
      },
    })
    return runtime, captured, stream
  end
  local runtime, captured, stream = stepRuntime(11, {})
  runtime:_consumeCommittedStep()
  local context = assert(captured(), "the committed step attempts with the ordinary method and a roamer gate")
  Assert.equal(context.method, "grass", "the attempt keeps the resolved tile method for source-order rolls")
  Assert.equal(context.modifiers.roamerMapId, 11, "the attempt names the raw map identity for the gate")
  Assert.isNil(context.modifiers.roamerKey, "the pre-attempt path preselects no roamer key")
  Assert.isNil(context.modifiers.tileMethod, "the unified attempt stages no separate roaming tile method")
  Assert.equal(context.mapId, 11, "the attempt keeps the encounter table member identity")
  Assert.equal(stream.calls, 0, "the gate draws in the service stream after the tile rolls, not here")
  -- Route locality: the same walk still names its map for the gate; the
  -- service draws nothing for a map with no standing roamer, and the
  -- pre-attempt path draws nothing either.
  local elsewhere, elsewhereCaptured, quiet = stepRuntime(22, {})
  elsewhere:_consumeCommittedStep()
  local ordinary = assert(elsewhereCaptured(), "the committed step still attempts its own table")
  Assert.equal(ordinary.method, "grass", "a roamer on another route leaves the ordinary encounter")
  Assert.equal(ordinary.modifiers.roamerMapId, 11, "the gate still names the player's map; the service selects nothing")
  Assert.equal(quiet.calls, 0, "route locality draws nothing pre-attempt")
end

-- Admission carries the borrowed record into the staged launch: the request
-- names the roamer owner, its record, the launch revision and the route it was
-- met on, while the prepared encounter keeps the stored identity.
function T.roaming_launches_stage_the_borrowed_record()
  local EncounterFixture = require("libs.hgss.tests.encounter_fixture")
  local RoamerState = EncounterFixture.requirePresent(
    "libs.hgss.src.encounters.HgssRoamerState",
    "stable roaming state borrows its stored identity"
  )
  local refs = EncounterFixture.refs()
  local stored = EncounterFixture.roamerMon()
  local roamers = RoamerState.new({
    records = { EncounterFixture.roamerRecord(stored, 11, "roaming", 0) },
    species = refs.species,
    maps = refs.maps,
  })
  local runtime = fakeRuntime({ roamerState = roamers })
  local launches = {}
  runtime.battleCoordinator = {
    nextLaunchIdentity = function()
      return "wild#1"
    end,
    clearReceipt = function() end,
    launchPresentedBattle = function(_, launchId, request, method)
      launches[#launches + 1] = { launchId = launchId, request = request, method = method }
    end,
  }
  runtime:_admitStepEncounter({
    id = 7,
    mons = { { mon = { species = "EEVEE", level = 20 } } },
    environment = { weather = "none" },
  }, "grass", "roamer-eevee")
  local launched = assert(launches[1], "the roaming encounter reaches the presented launch")
  Assert.equal(launched.launchId, "wild#1", "the admission keeps its issued launch identity")
  Assert.equal(launched.method, "grass", "the launch keeps the arrival tile method")
  Assert.equal(launched.request.payload.species, "EEVEE", "the launch names the borrowed species")
  Assert.equal(launched.request.payload.attemptId, 7, "the launch names the prepared attempt")
  local spec = assert(launched.request.roamer, "a roaming launch names its settlement record")
  Assert.isTrue(spec.owner == roamers, "the settlement stages through the field roamer owner")
  Assert.equal(spec.key, "roamer-eevee", "the settlement names the borrowed record")
  Assert.equal(spec.expectedRevision, 0, "the settlement carries the launch revision")
  Assert.equal(spec.details.location, 11, "the settlement keeps the route the player met it on")
  Assert.isTrue(launched.request.roamerBattle == true, "a roaming launch names its decision identity")
  -- An ordinary admission stages no roamer settlement at all.
  launches = {}
  runtime:_admitStepEncounter({
    id = 8,
    mons = { { mon = { species = "EEVEE", level = 20 } } },
    environment = { weather = "none" },
  }, "grass", nil)
  Assert.isNil(assert(launches[1]).request.roamer, "an ordinary wild launch stages no roamer settlement")
  Assert.isNil(assert(launches[1]).request.roamerBattle, "an ordinary wild launch stages no roamer decision")
end

-- Admission carries the prepared foe record into the staged wild launch:
-- the coordinator pre-seeds the foe cry bank from the carried record, so
-- the send-out cry never voices a species bank the worker has not staged.
function T.wild_launches_carry_the_prepared_foe_record()
  local runtime = fakeRuntime({})
  local launches = {}
  runtime.battleCoordinator = {
    nextLaunchIdentity = function()
      return "wild#1"
    end,
    clearReceipt = function() end,
    launchPresentedBattle = function(_, launchId, request, method)
      launches[#launches + 1] = { launchId = launchId, request = request, method = method }
    end,
  }
  local foe = { species = "PIDGEY", form = 0, level = 4 }
  runtime:_admitStepEncounter({
    id = 9,
    mons = { { mon = foe } },
    environment = { weather = "none" },
  }, "grass", nil)
  local launched = assert(launches[1], "the wild encounter reaches the presented launch")
  Assert.equal(launched.request.payload.species, "PIDGEY", "the launch names the prepared species")
  Assert.equal(launched.request.payload.attemptId, 9, "the launch names the prepared attempt")
  Assert.isTrue(
    launched.request.payload.mon == foe,
    "the launch carries the prepared foe record for cry-bank preseeding"
  )
end

-- A script wild launch with no authored foe battles the prepared
-- encounter held for it (the fishing and scent lanes): the launch carries
-- the same prepared-record projection the step path stages, so the
-- transition selector, music role, and admission read its species.
function T.scripted_wild_launches_carry_the_held_prepared_encounter()
  local runtime = fakeRuntime({})
  local launches = {}
  runtime.battleCoordinator = {
    launchBattle = function(_, spec)
      launches[#launches + 1] = spec
      return "wild#1"
    end,
  }
  local foe = { species = "TOTODILE", level = 4 }
  local environment = { weather = "none", fished = true }
  local prepared = { id = 12, mons = { { mon = foe } }, environment = environment }
  runtime.pendingEncounter = prepared
  runtime.pendingEncounterId = 12
  runtime:launchBattle({ kind = "wild", details = {} })
  local spec = assert(launches[1], "the script wild launch reaches the battle host")
  Assert.equal(spec.details.species, "TOTODILE", "the launch names the prepared species")
  Assert.equal(spec.details.level, 4, "the launch carries the prepared level")
  Assert.isTrue(spec.details.mon == foe, "the launch carries the prepared foe record")
  Assert.equal(spec.details.attemptId, 12, "the launch names the prepared attempt")
  Assert.isTrue(spec.details.environment == environment, "the launch carries the prepared environment")
  Assert.isTrue(runtime.pendingEncounter == prepared, "projection leaves the hold for the scenario launch")
end

-- The settled battle publishes one lifecycle word in the same publication
-- step: 0 while roaming, 1 caught and 2 defeated. A receipt without a roamer
-- settlement, an uncommitted receipt and a custom species without a source
-- word all write nothing.
function T.settled_roamer_battles_publish_one_lifecycle_word()
  local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
  local raikou = assert(FieldScriptSymbols.variablesByName.VAR_ROAMER_RAIKOU_STATUS)
  local writes = {}
  local active = nil
  local runtime = fakeRuntime({
    scripts = {
      worldState = {
        rng = {
          nextRaw = function()
            return 0
          end,
        },
        setVar = function(_, id, value)
          writes[#writes + 1] = { id = id, value = value }
        end,
      },
    },
  })
  runtime.battleCoordinator = {
    activeBattle = function()
      return active
    end,
  }
  local function settle(roamer)
    writes = {}
    active = {}
    return runtime:acceptCommittedBattleStatus(nil, active, {
      phase = "complete",
      result = "win",
      sourceResult = 1,
      nativeOutcome = 1,
      outcomeReceipt = { committed = true, rewards = {}, roamer = roamer },
    })
  end
  for _, case in ipairs({ { "roaming", 0 }, { "caught", 1 }, { "defeated", 2 } }) do
    local decision = settle({
      key = "native.raikou",
      mon = { species = "RAIKOU" },
      native = { slot = 0 },
      lifecycle = case[1],
      revision = 1,
      native = { slot = 0, routeIndex = 0 },
    })
    Assert.isTrue(decision.receipt.committed, "the settled battle reports its committed receipt")
    Assert.equal(#writes, 1, "the settlement publishes exactly one word for " .. case[1])
    Assert.equal(writes[1].id, raikou, "the word publishes through the source slot variable")
    Assert.equal(writes[1].value, case[2], "a " .. case[1] .. " roamer reads " .. tostring(case[2]))
  end
  settle(nil)
  Assert.equal(#writes, 0, "an ordinary battle publishes no roamer word")
  -- A custom roamer species owns no source variable and publishes nothing.
  settle({ key = "custom.eevee", mon = { species = "EEVEE" }, lifecycle = "caught", revision = 1 })
  Assert.equal(#writes, 0, "a custom roamer species owns no source lifecycle word")
  -- A rejected or stale outcome never returns a committed receipt.
  writes = {}
  active = {}
  Assert.throws(function()
    runtime:acceptCommittedBattleStatus(nil, active, {
      phase = "complete",
      result = "capture",
      sourceResult = 1,
      nativeOutcome = 4,
      outcomeReceipt = { committed = false, rewards = {} },
    })
  end, "an uncommitted receipt is refused instead of publishing")
  Assert.equal(#writes, 0, "a stale or failed commit publishes no lifecycle word")
end

-- A contest settlement never takes the ordinary wild roamer relocation:
-- the source contest encounter task has no Roamers_UpdateAfterBattle
-- step, so not even its 30% gate draw leaves the world RNG. An ordinary
-- wild settlement still draws the gate exactly once.
function T.contest_settlement_never_draws_the_ordinary_roamer_relocation_gate()
  local draws, relocations = 0, 0
  local active = {}
  local runtime = fakeRuntime({
    bugContest = {
      applyBattleReceipt = function()
        return { kind = "continue" }
      end,
    },
    roamerState = {
      relocateFromMap = function()
        relocations = relocations + 1
      end,
    },
    scripts = {
      worldState = {
        rng = {
          nextRaw = function()
            draws = draws + 1
            return 0
          end,
        },
      },
    },
    session = {
      tick = 0,
      setBattleActive = function() end,
      currentMap = { mapId = 487 },
    },
  })
  runtime.battleCoordinator.battleRuntime = active
  local launch = { request = { kind = "wild" } }
  local function settle(receipt)
    return runtime:acceptCommittedBattleStatus(launch, active, {
      phase = "complete",
      result = "win",
      sourceResult = 1,
      nativeOutcome = 1,
      outcomeReceipt = receipt,
    })
  end
  settle({ committed = true, rewards = {}, mode = "contest" })
  Assert.equal(draws, 0, "a continuing contest settlement draws no relocation gate")
  Assert.equal(relocations, 0, "a contest settlement relocates no roamers")
  settle({ committed = true, rewards = {} })
  Assert.equal(draws, 1, "an ordinary wild settlement still draws the relocation gate once")
  Assert.equal(relocations, 1, "the ordinary gate still relocates co-located roamers")
end

-- A committed battle whose savings queued a Mom gift accelerates the
-- incoming-call clock behind the source slot-12 trigger, exactly like
-- the retail ringSoon that rides FieldSystem_DepositBattleMoneyToMomsSavings.
-- A giftless settlement never touches the phone line.
function T.a_queued_mom_gift_accelerates_the_gift_call()
  local active = {}
  local raised = {}
  local runtime = fakeRuntime({
    incomingCalls = {
      setTrigger = function(_, key, accelerate)
        raised[#raised + 1] = { key = key, accelerate = accelerate }
      end,
    },
    pokegearCatalog = {
      callTriggers = {
        { slot = 3, key = "gear.trigger.3", contact = "custom.bill" },
        { slot = 4, key = "gear.trigger.4", contact = "custom.oak" },
        { slot = 12, key = "gear.trigger.12", contact = "custom.mom" },
      },
    },
    dexKnowledge = {
      countCaught = function()
        return 0
      end,
    },
  })
  runtime.battleCoordinator = {
    activeBattle = function()
      return active
    end,
  }
  local function settle(pokegear)
    raised = {}
    return runtime:acceptCommittedBattleStatus(nil, active, {
      phase = "complete",
      result = "win",
      sourceResult = 1,
      nativeOutcome = 1,
      outcomeReceipt = { committed = true, rewards = {}, pokegear = pokegear },
    })
  end
  settle({ transfer = 125, playerMoney = 375, momBalance = 125, triggered = true })
  Assert.equal(#raised, 1, "a queued gift raises exactly one accelerated trigger")
  Assert.equal(raised[1].key, "gear.trigger.12", "the raise names the source Mom gift trigger")
  Assert.isTrue(raised[1].accelerate, "the raise hurries the call like the source ringSoon")
  settle({ transfer = 1, playerMoney = 3, momBalance = 1, triggered = false })
  Assert.equal(#raised, 0, "a giftless deposit never touches the phone line")
  settle(nil)
  Assert.equal(#raised, 0, "a battle without savings never touches the phone line")
end

-- A committed battle raises the source post-battle phone triggers at
-- the same settlement boundary: Bill's PC-full call (slot 3, hurried)
-- when Bill is registered, the got-call flag is clear, and every PC box
-- is full; Oak's progress call (slot 4, unhurried) when Oak is
-- registered and the national owned count first reaches an
-- unacknowledged fifty tier. Flag ids are the source array slots
-- (0x985 got-Bill-call, 0x988+1 first Oak tier acknowledgment).
function T.a_committed_battle_raises_bill_and_oak_calls_on_their_milestones()
  local active = {}
  local raised = {}
  local flags = {}
  local contacts = { ["custom.bill"] = true, ["custom.oak"] = true }
  local owned = 50
  local boxesFull = true
  local runtime = fakeRuntime({
    incomingCalls = {
      setTrigger = function(_, key, accelerate)
        raised[#raised + 1] = { key = key, accelerate = accelerate }
      end,
    },
    pokegearCatalog = {
      callTriggers = {
        { slot = 3, key = "gear.trigger.3", contact = "custom.bill" },
        { slot = 4, key = "gear.trigger.4", contact = "custom.oak" },
      },
    },
    pokegearState = {
      readPhone = function()
        return { contacts = contacts, triggers = {} }
      end,
    },
    dexKnowledge = {
      countCaught = function()
        return owned
      end,
    },
    monService = {
      partyRevision = function()
        return 7
      end,
      boxHasSpace = function()
        return not boxesFull
      end,
    },
    eventState = {
      isFlagSet = function(_, flag)
        return flags[flag] == true
      end,
    },
  })
  runtime.battleCoordinator = {
    activeBattle = function()
      return active
    end,
    adoptCommittedPlayerMoney = function() end,
  }
  local function settle(launch)
    raised = {}
    return runtime:acceptCommittedBattleStatus(launch, active, {
      phase = "complete",
      result = "win",
      sourceResult = 1,
      nativeOutcome = 1,
      outcomeReceipt = { committed = true, rewards = {} },
    })
  end
  local function keys()
    local out = {}
    for _, entry in ipairs(raised) do
      out[#out + 1] = entry.key
    end
    return out
  end

  settle(nil)
  Assert.equal(#raised, 2, "a full PC and the first dex tier raise both post-battle calls")
  Assert.equal(keys()[1], "gear.trigger.3", "Bill's call raises first")
  Assert.isTrue(raised[1].accelerate, "Bill's call rings soon like the source")
  Assert.equal(keys()[2], "gear.trigger.4", "Oak's call raises at the tier")
  Assert.isFalse(raised[2].accelerate, "Oak's call never hurries like the source")

  boxesFull = false
  settle(nil)
  Assert.equal(#raised, 1, "a PC with a free slot never raises Bill's call")
  Assert.equal(keys()[1], "gear.trigger.4", "only Oak's call raises with box room")

  boxesFull = true
  flags[2437] = true
  settle(nil)
  Assert.equal(#raised, 1, "the got-Bill-call flag silences Bill's call")

  flags[2437] = false
  owned = 49
  settle(nil)
  Assert.equal(#raised, 1, "forty-nine owned never raises Oak's call")
  Assert.equal(keys()[1], "gear.trigger.3", "only Bill's call raises below the tier")

  owned = 50
  flags[2441] = true
  settle(nil)
  Assert.equal(#raised, 1, "an acknowledged tier never raises Oak's call again")

  contacts = {}
  flags[2441] = false
  settle(nil)
  Assert.equal(#raised, 0, "unregistered callers never raise either call")

  contacts = { ["custom.bill"] = true, ["custom.oak"] = true }
  settle({ request = { kind = "tutorial" } })
  Assert.equal(#raised, 0, "the catching tutorial discards its results and raises no call")
end

-- The composed step path borrows the standing record: the gate passes the
-- stored identity, hit points, and status into the prepared encounter with no
-- re-selection draws beyond the source gate and the two tile rolls, and the
-- admission names that exact record.
function T.a_standing_roamer_launches_its_borrowed_identity()
  local EncounterFixture = require("libs.hgss.tests.encounter_fixture")
  local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
  local ItemFixture = require("libs.items.tests.item_fixture")
  local RoamerState = EncounterFixture.requirePresent(
    "libs.hgss.src.encounters.HgssRoamerState",
    "stable roaming state borrows its stored identity"
  )
  local cacheFs = {
    loadLua = function(_)
      return { schema = FieldFontCache.SCHEMA, charmap = CatalogFixture.CHARMAP }
    end,
  }
  local refs = EncounterFixture.refs()
  local stored = EncounterFixture.roamerMon()
  local roamers = RoamerState.new({
    records = { EncounterFixture.roamerRecord(stored, 11, "roaming", 0) },
    species = refs.species,
    maps = refs.maps,
  })
  -- The movement and opportunity rolls both open on zero, then gate 1
  -- passes the 1-in-2 refusal: source order is tile opportunity, roamer
  -- gate, ordinary slot.
  local stream = rawTokens({ 0, 0, 1 })
  local runtime = fakeRuntime({
    cacheFs = cacheFs,
    monCatalog = CatalogFixture.makeCatalog(),
    itemCatalog = ItemFixture.makeCatalog(),
    roamerState = roamers,
    versionId = "soulsilver",
    monLanguage = "english",
    player = { fieldX = 5, fieldZ = 7, facing = "south" },
    scripts = { worldState = { rng = stream } },
    session = {
      tick = 12,
      takeCommittedStep = function()
        return { serial = 1, fieldX = 5, fieldZ = 7 }
      end,
      mapEntryController = {
        isActive = function()
          return false
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      currentMap = {
        mapId = 11,
        mapSectionNativeId = 7,
        fieldData = { wildEncounterMemberId = 11 },
        effectiveWeatherId = 5,
      },
    },
  })
  runtime:composeEncounters(EncounterFixture.vectorCatalog())
  local service = assert(runtime._encounters, "composition installs the encounter service")
  service:noteStep()
  service:noteStep()
  service:noteStep()
  runtime.arrivalBehavior = function()
    return 2
  end
  local launches = {}
  runtime.battleCoordinator = {
    hasBattleWork = function()
      return false
    end,
    hasPresentationFactory = function()
      return true
    end,
    nextLaunchIdentity = function()
      return "wild#roamer"
    end,
    clearReceipt = function() end,
    launchPresentedBattle = function(_, launchId, request, method)
      launches[#launches + 1] = { launchId = launchId, request = request, method = method }
    end,
  }
  runtime:_consumeCommittedStep()
  local prepared = assert(runtime.pendingEncounter, "the standing roamer prepares its encounter")
  local mon = assert(prepared.mons[1].mon, "the prepared encounter carries its borrowed mon")
  Assert.equal(mon.species, "EEVEE", "the prepared encounter is the standing roamer")
  Assert.equal(mon.personality, stored.personality, "encounter construction borrows the stored identity")
  Assert.equal(mon.condition.currentHp, 12, "encounter construction borrows the stored hit points")
  Assert.deepEqual(mon.condition.effects, { { key = "burn" } }, "encounter construction borrows the stored status")
  Assert.equal(stream.calls, 3, "the meeting draws the two tile rolls then the source gate")
  local launched = assert(launches[1], "the roaming encounter reaches the presented launch")
  Assert.equal(launched.request.roamer.key, "roamer-eevee", "the launch names the exact standing record")
  Assert.equal(launched.request.roamer.expectedRevision, 0, "the launch carries the record revision")
  Assert.isTrue(launched.request.roamer.owner == roamers, "the settlement stages through the field owner")
end

-- Presented contest continuations: a caught candidate holds the launch
-- under cover in its choice phase with the field absent until the
-- stamped completion resolves it exactly once, a defeat warps covered
-- to judging after one heal of the reduced party, a missed final ball
-- warps covered without a heal, and a final-ball catch restores the
-- field before the balls-up script dispatches exactly once. The battle
-- settles through a fake runtime port; the coordinator and runtime
-- continuation owners are the production ones.
local function presentedContestLaunch(decision, resultWord, session, overrides)
  overrides = overrides or {}
  local healed = 0
  local followerResets = 0
  local dispatches = {}
  local warps = {}
  local transitions = {}
  local coveredStarts, ordinaryStarts = 0, 0
  local transition = { phase = overrides.transitionPhase }
  function transition:start(_, trigger)
    ordinaryStarts = ordinaryStarts + 1
    transitions[#transitions + 1] = trigger.warp
  end
  function transition:startCoveredSwap(_, trigger)
    coveredStarts = coveredStarts + 1
    transitions[#transitions + 1] = trigger.warp
    if overrides.delayContestWarp then
      self.phase = "load_destination"
    end
  end
  local runtime = fakeRuntime({
    input = {
      clearAll = function() end,
    },
    bugContest = session,
    monService = {
      partyRevision = function()
        return 7
      end,
      partyMon = function()
        return { species = "CHIKORITA", form = 0 }
      end,
      healParty = function()
        healed = healed + 1
      end,
      boxHasSpace = function()
        return true
      end,
    },
    playerData = {
      options = { textSpeed = "mid", textFrame = 0 },
      profile = { money = 3000, name = "GOLD", gender = 0, trainerId = 1, badges = {} },
    },
    scripts = {
      worldState = {
        rng = {
          nextRaw = function()
            return 0
          end,
        },
      },
      scheduler = {
        playerInputOwned = function()
          return false
        end,
        foregroundEnvironmentId = function()
          return nil
        end,
        resolveComposition = function(_, scriptId)
          return { scriptId = scriptId }
        end,
        createForeground = function(_, composed)
          dispatches[#dispatches + 1] = composed.scriptId
        end,
        createBackground = function(_, composed)
          dispatches[#dispatches + 1] = composed.scriptId
        end,
      },
    },
    fieldTravel = {
      setDynamicWarp = function(_, record)
        warps[#warps + 1] = record
      end,
      dynamicWarp = function()
        return warps[#warps]
      end,
    },
    -- The park's structural origin: the retail judging tile (46, 50)
    -- is a field coordinate, so the staged record carries its local
    -- tile inside the destination origin.
    mapLoader = {
      mapPlacement = function()
        return { id = 96, originX = 32, originZ = 32 }
      end,
    },
    followingMon = {
      resetMovement = function()
        followerResets = followerResets + 1
      end,
    },
    session = {
      tick = 0,
      setBattleActive = function() end,
      setForegroundHold = function() end,
      currentMap = { mapId = 487, fieldData = { battleBackground = "general" } },
      transition = transition,
    },
  })
  if overrides.audio ~= nil then
    runtime.audio = overrides.audio
  end
  if overrides.eventState ~= nil then
    runtime.eventState = overrides.eventState
  end
  runtime.resetEncounterStepCounters = function() end
  runtime.destinationWorldPresentable = function()
    return true
  end
  runtime.acknowledgeDestinationPresentation = function() end
  local coordinator = runtime.battleCoordinator
  local descriptor
  coordinator:bindBattlePresentation(function(built)
    descriptor = built
    return {}
  end)
  local launchId = coordinator:launchPresentedBattle("contest#1", {
    id = "contest#1",
    kind = "wild",
    payload = {
      species = "EEVEE",
      level = 7,
      environment = { weather = "none" },
      captureContext = { mode = "contest", sessionId = "contest-session-1", ballsRemainingBefore = 20 },
    },
  }, "grass")
  local launch = assert(coordinator._battleLaunch, "the contest launch owns its record")
  if overrides.audio ~= nil then
    -- The presented envelope suspends the field policy at battle
    -- music start; the claim must survive until the warp reveal.
    overrides.audio:suspendFieldPolicy(launchId)
  end
  launch.phase = "active"
  local disposed = 0
  coordinator.battleRuntime = {
    update = function() end,
    status = function()
      return { phase = "complete", result = resultWord }
    end,
    dispose = function()
      disposed = disposed + 1
    end,
  }
  runtime.acceptCommittedBattleStatus = function(_, acceptedLaunch)
    acceptedLaunch.result = resultWord
    acceptedLaunch.sourceResult = 0
    acceptedLaunch.nativeOutcome = resultWord == "loss" and 2 or 1
    acceptedLaunch.specialDecision = decision
    return {
      result = resultWord,
      sourceResult = 0,
      nativeOutcome = resultWord == "loss" and 2 or 1,
      successful = resultWord ~= "loss",
      receipt = { rewards = {} },
      specialDecision = decision,
    }
  end
  coordinator:updateBattle()
  Assert.equal(launch.phase, "terminal", "the committed contest battle settles into terminal cover")
  descriptor.host.notify("battle-covered")
  coordinator:updateBattle()
  return {
    runtime = runtime,
    coordinator = coordinator,
    descriptor = descriptor,
    launch = launch,
    launchId = launchId,
    healed = function()
      return healed
    end,
    disposed = function()
      return disposed
    end,
    dispatches = dispatches,
    warps = warps,
    transitions = transitions,
    transition = transition,
    coveredStarts = function()
      return coveredStarts
    end,
    followerResets = function()
      return followerResets
    end,
    ordinaryStarts = function()
      return ordinaryStarts
    end,
    setTransitionPhase = function(phase)
      transition.phase = phase
    end,
  }
end

local function contestWarpStaged(fixture)
  for _, record in ipairs(fixture.warps) do
    if
      record.map == "MAP_NATIONAL_PARK"
      and record.fieldX == 14
      and record.fieldZ == 18
      and record.direction == "north"
    then
      return true
    end
  end
  for _, warp in ipairs(fixture.transitions) do
    if warp.destinationMapId == 96 and warp.destinationWarpId == 0x100 then
      return true
    end
  end
  return false
end

function T.contest_catch_holds_the_launch_in_choice_until_the_stamped_completion_resolves_it_once()
  local resolves = {}
  local session = {
    resolveCandidate = function(_, choiceId, choice)
      resolves[#resolves + 1] = { choiceId = choiceId, choice = choice }
      return { kind = "continue", choice = choice, sportBalls = 19 }
    end,
  }
  local decision = {
    kind = "candidate_choice",
    sessionId = "contest-session-1",
    choiceId = "choice-1",
    sportBalls = 19,
    new = { species = "EEVEE", level = 7 },
  }
  local fixture = presentedContestLaunch(decision, "capture", session)
  local coordinator = fixture.coordinator
  Assert.equal(fixture.disposed(), 1, "the battle port disposes once before the choice")
  Assert.equal(fixture.launch.phase, "contest_choice", "a caught candidate holds the launch in its choice phase")
  Assert.isFalse(fixture.runtime.overworld:phase() == "present", "the field stays absent during the choice")
  local status = coordinator:battleStatus(fixture.launchId)
  Assert.deepEqual(status.contestChoice, decision, "the presented status exposes the stamped choice request")

  Assert.isTrue(
    type(coordinator.completeContestChoice) == "function",
    "a catch choice completes through the presented launch callback"
  )
  local stale = pcall(function()
    return coordinator:completeContestChoice(fixture.launchId, {
      sessionId = "contest-session-1",
      choiceId = "choice-other",
      choice = "keep_new",
    })
  end)
  Assert.equal(#resolves, 0, "a stale completion resolves nothing")
  Assert.equal(fixture.launch.phase, "contest_choice", "a stale completion leaves the choice phase intact")
  Assert.isTrue(stale == false or #resolves == 0, "a stale completion is refused")

  coordinator:completeContestChoice(fixture.launchId, {
    sessionId = "contest-session-1",
    choiceId = "choice-1",
    choice = "keep_new",
  })
  Assert.deepEqual(
    resolves,
    { { choiceId = "choice-1", choice = "keep_new" } },
    "the matching completion resolves the candidate exactly once"
  )
  Assert.isTrue(fixture.launch.phase ~= "contest_choice", "the resolved choice leaves the choice phase")
  Assert.equal(fixture.followerResets(), 1, "returning to the hunt field resets the follower movement once")

  pcall(function()
    return coordinator:completeContestChoice(fixture.launchId, {
      sessionId = "contest-session-1",
      choiceId = "choice-1",
      choice = "keep_new",
    })
  end)
  Assert.equal(#resolves, 1, "a duplicate completion resolves nothing further")
end

function T.contest_defeat_warps_covered_to_judging_after_one_heal_without_a_blackout_debit()
  local session = {}
  local fixture = presentedContestLaunch({ kind = "ended", reason = "loss" }, "loss", session)
  Assert.isTrue(fixture.launch.phase ~= "restoring", "a contest defeat never restores the hunt field")
  Assert.isTrue(fixture.launch.phase ~= "recovering", "a contest defeat never enters ordinary recovery")
  Assert.equal(fixture.healed(), 1, "the reduced party heals exactly once")
  Assert.equal(fixture.runtime.playerData.profile.money, 3000, "no blackout money is debited")
  Assert.isTrue(contestWarpStaged(fixture), "the covered warp stages the park judging destination")
  Assert.equal(fixture.coveredStarts(), 1, "the judging warp is the covered swap under the battle envelope")
  Assert.equal(fixture.ordinaryStarts(), 0, "no ordinary field fade runs under the retained cover")
  fixture.coordinator:updateBattle()
  fixture.coordinator:updateBattle()
  Assert.equal(fixture.healed(), 1, "repeated ticks never reheal the party")
end

function T.contest_missed_final_ball_warps_covered_without_a_heal()
  local fixture = presentedContestLaunch({ kind = "ended", reason = "balls" }, "win", {})
  Assert.isTrue(fixture.launch.phase ~= "restoring", "a missed final ball never restores the hunt field")
  Assert.equal(fixture.healed(), 0, "a missed final ball never heals the party")
  Assert.isTrue(contestWarpStaged(fixture), "the covered warp stages the park judging destination")
end

-- A recording field-audio owner behind the real resume/suspend
-- contract: one claim at a time, released only by its token.
local function contestFakeAudio()
  local audio = { suspendedBy = nil, resumed = {}, faded = nil, fades = {}, fadeActive = false, stops = 0 }
  function audio:suspendFieldPolicy(token)
    assert(self.suspendedBy == nil or self.suspendedBy == token, "field policy already suspended by another owner")
    self.suspendedBy = token
  end
  function audio:resumeFieldPolicy(token, restoreMusic)
    if self.suspendedBy ~= token then
      return
    end
    self.suspendedBy = nil
    self.resumed[#self.resumed + 1] = { token = token, restoreMusic = restoreMusic }
  end
  function audio:fadeMusicOut(spec)
    self.faded = spec
    self.fades[#self.fades + 1] = spec
    self.fadeActive = true
  end
  function audio:isMusicFadeActive()
    return self.fadeActive
  end
  function audio:stopMusic()
    self.stops = self.stops + 1
    self.fadeActive = false
  end
  return audio
end

function T.contest_final_miss_releases_the_audio_claim_once_at_reveal_before_publishing()
  local audio = contestFakeAudio()
  local fixture = presentedContestLaunch({ kind = "ended", reason = "balls" }, "win", {}, { audio = audio })
  local coordinator = fixture.coordinator
  Assert.equal(fixture.launch.phase, "contest_warp", "the missed final ball stages the judging warp")
  Assert.equal(audio.suspendedBy, "contest#1", "the battle audio claim survives the warp staging")
  Assert.equal(#audio.resumed, 0, "no audio release happens before destination readiness")

  coordinator:updateBattle()
  Assert.equal(fixture.launch.phase, "revealing", "the ready destination enters the reveal gate instead of publishing")
  Assert.deepEqual(
    audio.resumed,
    { { token = "contest#1", restoreMusic = true } },
    "the matching claim resumes field music exactly once at the reveal"
  )
  Assert.isNil(audio.suspendedBy, "the claim is released")
  Assert.isTrue(coordinator._battleLaunch ~= nil, "the receipt does not publish before the reveal acknowledgement")
  Assert.isNil(coordinator._battleReceipt, "no receipt is exposed under cover")
  Assert.isNil(audio.faded, "a spent final ball never starts the defeat music fade")
  Assert.equal(audio.stops, 0, "a spent final ball never stops the field music")

  coordinator:updateBattle()
  Assert.isTrue(coordinator._battleLaunch ~= nil, "ticks without the acknowledgement stay gated")
  fixture.descriptor.host.notify("revealed")
  coordinator:updateBattle()
  Assert.isNil(coordinator._battleLaunch, "the reveal acknowledgement publishes the receipt")
  Assert.equal(fixture.launch.phase, "complete")
  Assert.equal(#audio.resumed, 1, "repeated ticks never release the claim twice")

  -- A second presented battle after contest closure suspends cleanly.
  audio:suspendFieldPolicy("contest#2")
  Assert.equal(audio.suspendedBy, "contest#2", "the next battle owns the policy claim")
end

function T.contest_defeat_fades_music_clears_the_follower_and_reveals_white()
  local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
  local audio = contestFakeAudio()
  local followerClears = {}
  local eventState = {
    isFlagSet = function()
      return false
    end,
    clearFlag = function(_, flagId)
      followerClears[#followerClears + 1] = { "clearFlag", flagId }
    end,
    setVar = function(_, varId, value)
      followerClears[#followerClears + 1] = { "setVar", varId, value }
    end,
  }
  local fixture = presentedContestLaunch(
    { kind = "ended", reason = "loss" },
    "loss",
    {},
    { audio = audio, eventState = eventState, delayContestWarp = true }
  )
  local coordinator = fixture.coordinator
  Assert.equal(fixture.healed(), 1, "the reduced party heals exactly once")
  Assert.deepEqual(followerClears, {
    { "clearFlag", FieldScriptSymbols.flagsByName.FLAG_HAVE_FOLLOWER },
    { "setVar", FieldScriptSymbols.variablesByName.VAR_FOLLOWER_TRAINER_NUM, 0 },
  }, "the defeat warp clears the following-trainer state")
  Assert.equal(fixture.coveredStarts(), 1, "the judging warp runs as one covered swap")
  Assert.equal(fixture.ordinaryStarts(), 0, "no ordinary transition fade is duplicated under the cover")
  Assert.equal(#fixture.warps, 1, "the native dynamic judging destination is recorded once")
  Assert.isNil(audio.faded, "no music fade starts before the destination map change commits")
  Assert.equal(audio.suspendedBy, "contest#1", "the claim stays held through the delayed destination")
  Assert.equal(
    coordinator:_presentedLaunchStatus(fixture.launchId).contestRevealColor,
    "white",
    "the defeat reveal is the source white fade"
  )

  coordinator:updateBattle()
  Assert.equal(fixture.launch.phase, "contest_warp", "the warp waits for the delayed destination")
  Assert.isNil(audio.faded, "a pending destination never starts the defeat fade")
  Assert.equal(#audio.resumed, 0, "the claim is not released ahead of the destination commit")

  fixture.setTransitionPhase("idle")
  coordinator:updateBattle()
  Assert.equal(#audio.fades, 1, "the committed destination starts exactly one defeat fade")
  Assert.equal(assert(audio.faded).durationTicks, 20, "defeat starts the twenty-frame BGM fade")
  Assert.equal(fixture.launch.phase, "contest_warp", "the warp waits out the music fade")
  Assert.equal(audio.stops, 0, "the music does not stop mid-fade")
  Assert.equal(audio.suspendedBy, "contest#1", "the claim stays held through the fade")

  coordinator:updateBattle()
  Assert.equal(#audio.fades, 1, "repeated ticks never restart the defeat fade")
  Assert.equal(audio.stops, 0, "the music does not stop mid-fade")

  audio.fadeActive = false
  coordinator:updateBattle()
  Assert.equal(audio.stops, 1, "the faded music stops exactly once")
  Assert.deepEqual(
    audio.resumed,
    { { token = "contest#1", restoreMusic = false } },
    "defeat releases the claim without restoring field music"
  )
  Assert.equal(fixture.launch.phase, "revealing", "the stopped warp enters the white reveal")
  Assert.equal(fixture.runtime.playerData.profile.money, 3000, "no blackout money is debited")

  fixture.descriptor.host.notify("revealed")
  coordinator:updateBattle()
  Assert.isNil(coordinator._battleLaunch, "the white reveal acknowledgement publishes the receipt")
  Assert.equal(#audio.fades, 1, "the published warp never refades")
  Assert.equal(#audio.resumed, 1, "the claim releases exactly once")
  audio:suspendFieldPolicy("contest#2")
end

function T.contest_final_ball_catch_restores_then_dispatches_the_balls_up_script_once()
  local resolves = {}
  local session = {
    resolveCandidate = function(_, choiceId, choice)
      resolves[#resolves + 1] = { choiceId = choiceId, choice = choice }
      return { kind = "ended", reason = "final_ball_caught", choice = choice, sportBalls = 0 }
    end,
  }
  local decision = {
    kind = "candidate_choice",
    sessionId = "contest-session-1",
    choiceId = "choice-final",
    sportBalls = 0,
    new = { species = "EEVEE", level = 7 },
  }
  local fixture = presentedContestLaunch(decision, "capture", session)
  local coordinator = fixture.coordinator
  Assert.equal(fixture.launch.phase, "contest_choice", "the final catch still pends its choice")
  Assert.isTrue(type(coordinator.completeContestChoice) == "function", "the final choice completes by callback")
  coordinator:completeContestChoice(fixture.launchId, {
    sessionId = "contest-session-1",
    choiceId = "choice-final",
    choice = "keep_new",
  })
  Assert.equal(#resolves, 1, "the final choice resolves exactly once")
  Assert.equal(fixture.launch.phase, "restoring", "the final catch restores the hunt field first")
  Assert.isFalse(contestWarpStaged(fixture), "the final catch stages no judging warp")

  fixture.runtime.overworld:updateFixed()
  coordinator:updateBattle()
  Assert.equal(fixture.launch.phase, "revealing", "the restored field reaches reveal")
  fixture.descriptor.host.notify("revealed")
  coordinator:updateBattle()
  Assert.deepEqual(
    fixture.dispatches,
    { "common.bug_contest_balls_up" },
    "the balls-up script dispatches exactly once after reveal"
  )
  coordinator:updateBattle()
  Assert.equal(#fixture.dispatches, 1, "repeated ticks never redispatch the balls-up script")
end

-- The forced Sweet Scent route: the runtime-owned script blocks its
-- foreground environment on the battle task, and the judging map
-- entry cannot run its on-transition lifecycle while that foreground
-- exists. The contest terminal continuation settles the launching
-- task internally before the warp, so the script retires, the real
-- FieldMapEntryController advances, the cover reveals, and only then
-- does the receipt publish -- for a defeat and for a missed final
-- ball alike. The scent, battle tasks, scheduler, entry controller,
-- and coordinator are the production owners; the battle itself settles
-- through the presented fixture above and the scent host is a fake.
function T.sweet_scent_contest_terminal_settles_its_task_before_the_judging_entry()
  local cases = {
    { decision = { kind = "ended", reason = "loss" }, result = "loss" },
    { decision = { kind = "ended", reason = "balls" }, result = "win" },
  }
  for _, case in ipairs(cases) do
    local audio = contestFakeAudio()
    local fixture = presentedContestLaunch(case.decision, case.result, {}, { audio = audio })
    local coordinator = fixture.coordinator
    local runtime = fixture.runtime
    Assert.equal(fixture.launch.phase, "contest_warp", "the terminal decision stages the judging warp")
    local settled = coordinator:battleStatus(fixture.launchId)
    Assert.isTrue(settled.committed, "the launching task settles before the destination lifecycle")
    Assert.isNil(coordinator._battleReceipt, "no external receipt publishes before the real return")
    Assert.isTrue(coordinator._battleLaunch ~= nil, "the launch stays owned through the warp")
    Assert.equal(#audio.resumed, 0, "the audio claim stays held through the warp staging")
    audio.fadeActive = false

    local FakeServices = require("tests.support.script.FakeServices")
    local services = FakeServices.new()
    services.audio = { play = function() end }
    services.sweetScent = {
      startPrelude = function()
        return nil
      end,
      weatherSuitable = function()
        return true
      end,
      startTint = function() end,
      tintDone = function()
        return true
      end,
      hasWildEncounters = function()
        return true
      end,
      encounter = function()
        return true
      end,
      clearTint = function() end,
    }
    services.battle = {
      launchBattle = function()
        return fixture.launchId
      end,
      battleStatus = function(_, launchId)
        return coordinator:battleStatus(launchId)
      end,
    }
    local Registry = require("libs.script.src.Registry")
    local Composition = require("libs.script.src.Composition")
    local TaskRegistry = require("libs.script.src.TaskRegistry")
    local Scheduler = require("libs.script.src.Scheduler")
    local registry = Registry.new()
    local composition = Composition.new(registry)
    local taskRegistry = TaskRegistry.new()
    taskRegistry:register("battle", 1, require("libs.hgss.src.script.tasks.BattleTask"))
    taskRegistry:register("sweet_scent", 1, require("libs.hgss.src.script.tasks.SweetScentTask"))
    local scheduler = Scheduler.new({
      semantics = require("libs.hgss.src.script.RuntimeValues"),
      services = services,
      taskRegistry = taskRegistry,
      resolveComposition = function(id)
        return composition:effective(id)
      end,
    })
    local BuiltinScripts = require("libs.hgss.src.script.BuiltinScripts")
    local resource = BuiltinScripts.all()[BuiltinScripts.SWEET_SCENT_SCRIPT]
    registry:installBase(resource.id, resource, "generated")
    scheduler:createForeground(assert(composition:effective(resource.id)), nil, 0)
    Assert.notNil(scheduler:foregroundEnvironmentId(), "the Sweet Scent script owns the foreground")
    Assert.equal(
      scheduler:foregroundScriptId(),
      BuiltinScripts.SWEET_SCENT_SCRIPT,
      "the actual Sweet Scent script owns the foreground"
    )

    local FieldMapEntryController = require("libs.hgss.src.field.FieldMapEntryController")
    local actorsEntered = 0
    local entry = FieldMapEntryController.new({
      scriptScheduler = scheduler,
      initController = {
        hasLifecycle = function(_, lifecycle)
          return lifecycle == "on_transition"
        end,
        startLifecycle = function()
          return true
        end,
        isLifecycleSettled = function()
          return true
        end,
      },
      enterMapActors = function()
        actorsEntered = actorsEntered + 1
      end,
      autoAcknowledgePresentation = false,
    })
    entry:begin("full")
    runtime.destinationWorldPresentable = function()
      return entry:destinationWorldPresentable()
    end
    runtime.acknowledgeDestinationPresentation = function()
      return entry:acknowledgeDestinationPresentation()
    end
    runtime.scripts.scheduler = scheduler

    local blockedAtEntry = false
    local tick = 0
    while fixture.launch.phase ~= "complete" and tick < 400 do
      tick = tick + 1
      scheduler:step(tick, nil)
      entry:advance(tick)
      if entry:currentStage() == "transition" and scheduler:foregroundEnvironmentId() ~= nil then
        blockedAtEntry = true
      end
      coordinator:updateBattle()
      -- Source frames advance the defeat music fade between ticks.
      audio.fadeActive = false
      if fixture.launch.phase == "revealing" then
        fixture.descriptor.host.notify("revealed")
      end
    end
    Assert.isTrue(blockedAtEntry, "the judging entry waits while the launching script owns the foreground")
    Assert.isNil(scheduler:foregroundEnvironmentId(), "the Sweet Scent foreground retires once its task settles")
    Assert.equal(fixture.launch.phase, "complete", "the covered warp completes through the real entry")
    Assert.isNil(coordinator._battleLaunch, "the reveal publishes and releases the launch")
    Assert.notNil(coordinator._battleReceipt, "the receipt publishes only after the reveal")
    Assert.equal(#audio.resumed, 1, "the audio claim releases exactly once at the real return")
    Assert.equal(actorsEntered, 1, "the destination actors enter exactly once")
    if case.decision.reason == "loss" then
      Assert.equal(fixture.healed(), 1, "the defeat heal runs exactly once through the warp")
    end
    audio:suspendFieldPolicy("contest#next")
    Assert.equal(audio.suspendedBy, "contest#next", "a later battle can acquire the audio claim")
  end
end

return {
  tests = T,
  metadata = {
    capabilities = { "rom_dump", "derived_assets" },
    derivedAssets = {
      "field-runtime",
      "map:64",
      "map-data:64",
      "trainers:global",
      "encounters:global",
      "audio-bank:702",
    },
  },
}
