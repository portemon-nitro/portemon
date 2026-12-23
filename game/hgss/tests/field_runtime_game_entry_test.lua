-- FieldRuntime accepts one finalized or loaded game record and does not own
-- fresh-session policy, demo manifests, or save-store loading.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local GameSave = require("libs.hgss.src.save.GameSave")
local GameStats = require("libs.hgss.src.mons.GameStats")
local GameStatsSave = require("libs.hgss.src.save.GameStatsSave")
local FieldRuntimeFixture = require("tests.support.FieldRuntimeFixture")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldSaveCoordinator = require("game.hgss.src.field.FieldSaveCoordinator")
local FieldPoisonSave = require("libs.hgss.src.save.FieldPoisonSave")
local FieldBattleCoordinator = require("game.hgss.src.field.FieldBattleCoordinator")
local PlayTime = require("libs.hgss.src.save.PlayTime")
local PokedexDexFixture = require("libs.hgss.tests.mons.pokedex_dex_fixture")

local T = {}

---@class FieldRuntimeGameEntryTestRuntime : FieldRuntime
---@field entryLoaded boolean?
---@field mapIdOrSymbol string|integer|nil

function T.constructor_uses_the_supplied_game_entry_record()
  local originalLoad = FieldRuntime._load
  local entry = {
    saveId = "save-00000001",
    versionId = "heartgold",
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
        badges = {},
        nationalDex = false,
        runningShoes = false,
        runningShoesLock = false,
        rivalName = "Silver",
      },
      options = { textSpeed = "mid", textFrame = 0 },
    },
    playTime = PlayTime.new(),
    worldState = {},
  }

  ---@param self FieldRuntimeGameEntryTestRuntime
  FieldRuntime._load = function(self)
    self.entryLoaded = self.game == entry
  end

  local ok, runtime = pcall(FieldRuntime.new, entry, { presentation = false })
  FieldRuntime._load = originalLoad
  Assert.isTrue(ok, tostring(runtime))
  ---@cast runtime FieldRuntimeGameEntryTestRuntime
  Assert.isTrue(runtime.entryLoaded, "the runtime must retain the supplied game entry")
  Assert.equal(runtime.versionId, "heartgold")
  Assert.isNil(runtime.mapIdOrSymbol, "the runtime must not select a default map")
end

function T.menu_bindings_are_built_from_the_field_presentation_manifest(context)
  if
    context ~= nil
    and type(context.hasCapability) == "function"
    and (not context:hasCapability("rom_dump") or not context:hasCapability("derived_assets"))
  then
    context:skip("requires rom_dump and prepared assets")
  end
  local FieldPresentation = require("data.manifests.field_presentation")
  local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
  local input = assert(FieldPresentation.input, "the field presentation manifest configures input aliases")
  local configuredMenu = assert(input.menu, "the field presentation manifest configures menu aliases")
  local configured = {
    action = assert(input.action, "the field presentation manifest configures action aliases"),
    cancel = assert(input.cancel, "the field presentation manifest configures cancel aliases"),
  }
  local absentKey = "n"
  for _, list in pairs({ configuredMenu, configured.action, configured.cancel }) do
    for _, key in ipairs(list) do
      Assert.isTrue(key ~= absentKey, "the probe key stays outside the configured aliases")
    end
  end
  local game
  local ok, err = xpcall(function()
    game = AcceptanceHarness.new({ versions = { "heartgold" } }):boot({
      versionId = AcceptanceHarness.defaultVersion(),
      map = "MAP_BURNED_TOWER_1F",
      save = "fresh",
    })
    for _, key in ipairs(configuredMenu) do
      Assert.equal(game.runtime.menuKeys[key], true, "the runtime menu snapshot carries the configured alias")
    end
    Assert.isNil(game.runtime.menuKeys[absentKey], "an unconfigured key stays out of the runtime menu snapshot")
  end, debug.traceback)
  if game ~= nil then
    local closeOk, closeErr = pcall(function()
      game:close()
    end)
    if ok and not closeOk then
      ok, err = false, closeErr
    end
  end
  if not ok then
    error(err, 0)
  end
end

function T.constructor_composes_without_a_save_validator()
  local originalLoad = FieldRuntime._load
  local entry = {
    saveId = "save-00000001",
    versionId = "heartgold",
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
        badges = {},
        nationalDex = false,
        runningShoes = false,
        runningShoesLock = false,
        rivalName = "Silver",
      },
      options = { textSpeed = "mid", textFrame = 0 },
    },
    playTime = PlayTime.new(),
    worldState = {},
  }

  FieldRuntime._load = function() end
  local ok, runtime = pcall(FieldRuntime.new, entry, { presentation = false })
  FieldRuntime._load = originalLoad

  Assert.isTrue(ok, tostring(runtime))
  Assert.isNil(runtime.saveValidation, "save loading normalizes through the store; the runtime restores domains itself")
  Assert.notNil(runtime.overrideFs, "the runtime must retain its effective repository filesystem")
  Assert.notNil(runtime.saveCoordinator, "capture stays owned by the save coordinator")
end

local function captureRuntime(overrides)
  local runtime = setmetatable({
    game = {
      saveId = "save-00000001",
      versionId = "heartgold",
    },
    saveId = "save-00000001",
    versionId = "heartgold",
    playerData = {
      profile = {
        name = "GOLD",
        gender = 0,
        trainerId = 1,
        money = 3000,
        badges = {},
        nationalDex = false,
        runningShoes = false,
        runningShoesLock = false,
        rivalName = "Silver",
      },
      options = { textSpeed = "mid", textFrame = 0 },
    },
    fieldTravel = require("libs.hgss.src.field.FieldTravelState").new({ lastHealSpawn = "SPAWN_NEW_BARK" }),
    fashionCase = require("libs.hgss.src.save.FashionCaseState").new(
      require("libs.hgss.src.save.FashionCaseState").empty()
    ),
    sysInfo = require("libs.hgss.src.save.SysInfoState").empty(),
    fieldPoison = require("libs.hgss.src.field.FieldPoison").new(),
    fieldFriendship = require("libs.hgss.src.field.FieldFriendship").new(),
    session = {
      tick = 42,
      player = {
        motion = "idle",
        fieldX = 684,
        fieldZ = 393,
        worldY = 1.5,
        surfaceId = 2,
        facing = "south",
      },
      mapEntryController = {
        isActive = function()
          return false
        end,
      },
      currentMap = { mapId = 60, terrainDependencyHash = "terrain-heartgold", effectiveWeatherId = 11 },
    },
    scripts = {
      worldState = {
        capture = function(_, objects)
          return { flags = { [960] = true }, variables = {}, objects = objects, rng = { state = 1, calls = 2 } }
        end,
      },
      scheduler = {},
    },
    actors = {
      captureObjects = function()
        return { schema = "g4-field-objects-v1", rng = { state = 7, calls = 3 }, actors = {} }
      end,
    },
    auxiliaryFieldUi = {
      capture = function()
        return { requested = "shown", state = "shown" }
      end,
    },
    audio = {
      musicOverride = function()
        return 123
      end,
    },
    playTime = PlayTime.new(17),
    monService = {
      capture = function()
        return require("libs.mons.src.MonsSave").empty(7)
      end,
    },
    hallOfFame = require("libs.hgss.src.save.HallOfFameState").empty(),
    daycare = {
      -- The capture boundary denies a claimed hatch, so the fixture answers the
      -- one custody question the coordinator asks before it composes a record.
      activeHatch = function()
        return nil
      end,
      capture = function()
        return require("libs.hgss.src.save.DaycareState").initial()
      end,
    },
    battlePoints = require("libs.hgss.src.save.BattlePointsState").new(),
    battleFrontierRecords = require("libs.hgss.src.save.BattleFrontierRecords").new(),
    mailbox = require("libs.hgss.src.save.Mailbox").new(),
    photoAlbum = require("libs.hgss.src.save.PhotoAlbum").new(),
    safariZone = require("libs.hgss.src.field.SafariZone").new({
      saved = require("libs.hgss.src.save.SafariZoneSave").initial(1),
    }),
    pokeathlonSave = require("libs.hgss.src.save.PokeathlonSave").restore(
      require("libs.hgss.src.save.PokeathlonSave").initial()
    ),
    sysInfo = require("libs.hgss.src.save.SysInfoState").new(require("libs.hgss.src.save.SysInfoState").empty()),
    bagService = {
      capture = function()
        return require("libs.hgss.src.save.BagSave").empty()
      end,
    },
    -- The pot owner joins the capture when its module is composed; the
    -- fixture borrows a real Bag and stats owner like production does.
    berryPots = (function()
      local ok, BerryPots = pcall(require, "libs.hgss.src.field.BerryPots")
      if not ok then
        return nil
      end
      local ItemFixture = require("libs.items.tests.item_fixture")
      local HgssBagService = require("libs.hgss.src.items.HgssBagService")
      local BerryPotsSave = require("libs.hgss.src.save.BerryPotsSave")
      return BerryPots.new(
        BerryPotsSave.initial(),
        HgssBagService.new({ catalog = ItemFixture.makeCatalog() }),
        require("libs.hgss.src.mons.GameStats").new({ species = { CHIKORITA = true } })
      )
    end)(),
    martService = {
      capture = function()
        return require("libs.hgss.src.save.MartSave").empty()
      end,
    },
    roamerState = require("libs.hgss.src.encounters.HgssRoamerState").new({
      records = {},
      species = {},
      maps = {},
    }),
    dexKnowledge = require("libs.hgss.src.mons.PokedexKnowledge").new(
      PokedexDexFixture.refsForSpecies({ "CHIKORITA" })
    ),
    gameStats = require("libs.hgss.src.mons.GameStats").new({ species = { CHIKORITA = true } }),
    easyChatState = (function()
      local EasyChatCatalog = require("libs.hgss.src.ui.EasyChatCatalog")
      local EasyChatState = require("libs.hgss.src.save.EasyChatState")
      return EasyChatState.new(
        "english",
        EasyChatCatalog.new({
          words = {},
          templates = {},
          groups = {},
          initials = {},
          primoWords = {},
          unionAvatars = { choices = {}, rows = {} },
        })
      )
    end)(),
    pokegearState = require("libs.hgss.src.save.PokegearState").new(
      { seed = 1 },
      { catalog = { contacts = {}, locations = {} } }
    ),
  }, FieldRuntime)
  for key, value in pairs(overrides or {}) do
    runtime[key] = value
  end
  if runtime.battleCoordinator == nil then
    runtime.battleCoordinator = FieldBattleCoordinator.new(runtime)
  end
  if runtime.saveCoordinator == nil then
    runtime.saveCoordinator = FieldSaveCoordinator.new(runtime)
  end
  -- The capture boundary also composes the gym mechanism union, the
  -- follower inhibit bit, and the walker bucket, so the fixture answers
  -- each like production does.
  if runtime.gymMechanism == nil then
    local FollowingMonState = require("libs.hgss.src.save.FollowingMonState")
    local GymMechanismState = require("libs.hgss.src.field.GymMechanismState")
    runtime.followingMonState = FollowingMonState.new()
    runtime.gymMechanism = {
      isStableForSave = function()
        return true
      end,
      capture = function()
        return GymMechanismState.restore(nil):capture()
      end,
    }
  end
  if runtime.pokewalkerState == nil then
    runtime.pokewalkerState = require("game.hgss.src.pokewalker.PokewalkerState").restore(nil)
  end
  return runtime
end

function T.captureGameSave_returns_an_owner_produced_snapshot_without_storage_io()
  local runtime = captureRuntime()
  Assert.isNil(runtime.saveValidation, "capture must not depend on a whole-save validator")
  Assert.isTrue(runtime.fashionCase:tryAdd(0))
  local scriptCaptureCalls = 0
  local originalCapture = require("libs.script.src.ScriptSave").capture
  require("libs.script.src.ScriptSave").capture = function(_, tick)
    scriptCaptureCalls = scriptCaptureCalls + 1
    Assert.equal(tick, 42)
    return { schema = "g4-script-save-v2", capturedAtSimulationTick = tick }
  end

  local ok, result = pcall(function()
    return runtime:captureGameSave()
  end)
  require("libs.script.src.ScriptSave").capture = originalCapture

  Assert.isTrue(ok, tostring(result))
  local valid = assert(GameSave.normalize(result))
  Assert.equal(valid.saveId, "save-00000001")
  Assert.equal(valid.versionId, "heartgold")
  Assert.equal(valid.mapId, 60)
  Assert.equal(valid.fieldX, 684)
  Assert.equal(valid.fieldZ, 393)
  Assert.equal(valid.surfaceId, 2)
  Assert.equal(valid.worldY, 1.5)
  Assert.equal(valid.playTimeSeconds, 17)
  Assert.equal(valid.audio.fieldMusicOverride, 123)
  Assert.equal(valid.weatherId, 11)
  Assert.equal(valid.world.objects.schema, "g4-field-objects-v1")
  Assert.equal(valid.mons.schema, "g4-mons-save-v4", "every save captures the mons bucket")
  Assert.equal(valid.bag.schema, "hgss-bag-v1", "every save captures the bag bucket")
  Assert.equal(valid.fashionCase.counts[1], 1, "every save captures Fashion Case quantities")
  Assert.equal(valid.encounters.schema, "hgss-encounter-v2", "every save captures the encounter bucket")
  Assert.deepEqual(valid.fieldPoison, FieldPoisonSave.initial(), "every save captures the poison counter")
  local FieldFriendshipSave = require("libs.hgss.src.save.FieldFriendshipSave")
  Assert.deepEqual(valid.fieldFriendship, FieldFriendshipSave.initial(), "every save captures the friendship counter")
  Assert.equal(valid.pokedex.schema, "hgss-pokedex-v2", "every save captures the dex bucket")
  Assert.equal(valid.gameStats.schema, GameStatsSave.SCHEMA, "every save captures the stats bucket")
  local clearedPot = {
    berryKey = false,
    stage = 0,
    minutesToNextStage = 0,
    drainMinutes = 0,
    yield = 0,
    regrowthCount = 0,
    moisture = 0,
    health = 0,
    mulchKey = false,
  }
  Assert.deepEqual(valid.berryPots, {
    schema = "hgss-berry-pots-v1",
    stateVersion = 1,
    lastRtcSeconds = false,
    pots = { clearedPot, clearedPot, clearedPot, clearedPot },
  }, "every save captures the live pot bucket")
  Assert.equal(valid.daycare.schema, "hgss-daycare-v1", "every save captures the Day Care bucket")
  Assert.equal(valid.pokegear.schema, "hgss-pokegear-v3", "every save captures the companion bucket")
  Assert.equal(valid.easyChat.schema, "hgss-easy-chat-v1", "every save captures the word bucket")
  Assert.equal(scriptCaptureCalls, 1)
  valid.easyChat.greetings = 0
  valid.easyChat.towerMessages[1].words[1] = 7
  Assert.equal(
    runtime.easyChatState:capture().greetings,
    2,
    "capture detaches the word bucket from the published snapshot"
  )
end

function T.captureGameSave_refuses_an_unstable_boundary_without_mutating_state()
  local runtime = captureRuntime()
  runtime.session.player.motion = "walking"
  local snapshot, reason = runtime:captureGameSave()
  Assert.isNil(snapshot)
  Assert.isTrue(type(reason) == "string" and reason ~= "")
  Assert.equal(runtime.session.player.motion, "walking")
end

function T.captureGameSave_refuses_active_map_entry_before_snapshot_work()
  local activityReads = 0
  local runtime = captureRuntime()
  runtime.session.mapEntryController = {
    scriptScheduler = {},
    initController = nil,
    autoAcknowledgePresentation = false,
    stageName = "transition",
    mode = "full",
    connectionArrivalPending = false,
    prePresentationResume = false,
    isActive = function()
      activityReads = activityReads + 1
      return true
    end,
  }
  local snapshotCalls = { world = 0, objects = 0, scripts = 0 }
  runtime.scripts.worldState.capture = function()
    snapshotCalls.world = snapshotCalls.world + 1
    return { flags = {}, variables = {}, objects = {}, rng = { state = 1, calls = 0 } }
  end
  runtime.actors.captureObjects = function()
    snapshotCalls.objects = snapshotCalls.objects + 1
    return { schema = "g4-field-objects-v1", rng = { state = 1, calls = 0 }, actors = {} }
  end
  local ScriptSave = require("libs.script.src.ScriptSave")
  local originalScriptCapture = ScriptSave.capture
  ScriptSave.capture = function()
    snapshotCalls.scripts = snapshotCalls.scripts + 1
    return { schema = "g4-script-save-v2", capturedAtSimulationTick = 42 }
  end
  local playerMotion = runtime.session.player.motion
  local ok, snapshot, reason = pcall(function()
    return runtime:captureGameSave()
  end)
  ScriptSave.capture = originalScriptCapture
  Assert.isTrue(ok, tostring(snapshot))
  Assert.isNil(snapshot)
  Assert.isTrue(type(reason) == "string" and reason:find("map entry", 1, true) ~= nil)
  Assert.equal(activityReads, 1)
  Assert.equal(snapshotCalls.world, 0)
  Assert.equal(snapshotCalls.objects, 0)
  Assert.equal(snapshotCalls.scripts, 0)
  Assert.equal(runtime.session.player.motion, playerMotion)

  local manual, manualReason = runtime.saveCoordinator:captureManual()
  Assert.isNil(manual)
  Assert.isTrue(type(manualReason) == "string" and manualReason ~= "")
  Assert.equal(activityReads, 2)
  Assert.equal(snapshotCalls.world, 0)
  Assert.equal(snapshotCalls.objects, 0)
  Assert.equal(snapshotCalls.scripts, 0)
end

function T.warp_completion_does_not_request_an_implicit_save()
  local saveRequests = 0
  local completionConsumed = false
  local runtime = setmetatable({
    scripts = {},
    session = {
      accumulator = 0,
      updateFixed = function() end,
      setBattleActive = function() end,
    },
    transition = {
      beginHostUpdate = function() end,
      error = nil,
      phase = "idle",
      updateSourceFrame = function() end,
      consumeCompleted = function()
        completionConsumed = true
        return true
      end,
    },
    applicationHost = {
      error = function()
        return nil
      end,
    },
    playTime = {
      advance = function() end,
    },
  }, FieldRuntime)
  FieldRuntimeFixture.withApricornDateOwner(runtime)
  runtime.battleCoordinator = FieldBattleCoordinator.new(runtime)
  runtime:update(0)

  Assert.isTrue(completionConsumed, "the transition completion edge is consumed")
  Assert.equal(saveRequests, 0, "completing a warp must not publish or request a checkpoint")
end

function T.manual_save_keeps_publication_state_across_menu_openings()
  local calls = {}
  local opened = 0
  local fakeDialogue = {
    isModal = function()
      return false
    end,
    open = function(_, _)
      opened = opened + 1
      return {
        onComplete = function() end,
        onCancel = function() end,
        onError = function() end,
      }
    end,
    status = function()
      return { state = "CLOSED" }
    end,
    close = function() end,
  }
  local runtime = setmetatable({
    savePublished = false,
    saveStore = {
      publishFirst = function(_, record)
        calls[#calls + 1] = { kind = "publish", record = record }
      end,
      save = function(_, record)
        calls[#calls + 1] = { kind = "update", record = record }
      end,
    },
    session = { dialogue = fakeDialogue },
    scripts = {
      dialogueHost = {
        resolveMessage = function()
          return { bankId = 40, messageId = 16, text = "", tokens = {} }
        end,
      },
    },
    playerData = { options = { textFrame = 0 } },
  }, FieldRuntime)
  runtime.saveCoordinator = FieldSaveCoordinator.new(runtime)
  runtime._captureManualSaveFromMenu = function()
    return { saveId = "save-00000001" }
  end
  runtime:_saveCheckpoint()
  runtime.saveFeedback = nil
  runtime:_saveCheckpoint()
  Assert.equal(runtime.savePublished, true)
  Assert.deepEqual({ calls[1].kind, calls[2].kind }, { "publish", "update" })
  Assert.equal(opened, 2, "each published save opens its saved message")
end

function T.failed_first_manual_save_remains_retryable_as_first_publication()
  local attempts = 0
  local opened = 0
  local fakeDialogue = {
    isModal = function()
      return false
    end,
    open = function(_, _)
      opened = opened + 1
      return {
        onComplete = function() end,
        onCancel = function() end,
        onError = function() end,
      }
    end,
    status = function()
      return { state = "CLOSED" }
    end,
    close = function() end,
  }
  local runtime = setmetatable({
    savePublished = false,
    saveStore = {
      publishFirst = function()
        attempts = attempts + 1
        if attempts == 1 then
          error("publication failed")
        end
      end,
    },
    session = { dialogue = fakeDialogue },
    scripts = {
      dialogueHost = {
        resolveMessage = function()
          return { bankId = 40, messageId = 16, text = "", tokens = {} }
        end,
      },
    },
    playerData = { options = { textFrame = 0 } },
  }, FieldRuntime)
  runtime.saveCoordinator = FieldSaveCoordinator.new(runtime)
  runtime._captureManualSaveFromMenu = function()
    return { saveId = "save-00000001" }
  end
  Assert.throws(function()
    runtime:_saveCheckpoint()
  end)
  Assert.equal(runtime.savePublished, false)
  Assert.equal(opened, 0, "a failed write never opens Game Saved")
  Assert.isNil(runtime.saveFeedback, "a failed write leaves no feedback owner")
  runtime:_saveCheckpoint()
  Assert.equal(runtime.savePublished, true)
  Assert.equal(attempts, 2)
  Assert.equal(opened, 1, "the retry opens its saved message")
end

function T.dispose_releases_runtime_without_capturing_or_persisting()
  local captures = 0
  local runtime = captureRuntime()
  runtime.captureGameSave = function()
    captures = captures + 1
    error("dispose must not capture")
  end
  runtime._releaseAll = function(self)
    self.session = nil
  end
  runtime:dispose()
  Assert.equal(captures, 0)
  Assert.isNil(runtime.session)
end

function T.captureGameSave_writes_the_stable_durable_avatar_state()
  local runtime = captureRuntime({
    playerAvatar = {
      isStableForSave = function()
        return true
      end,
      capture = function()
        return { state = "cycling" }
      end,
    },
    -- The script bucket capture is production behavior; the scheduler fake
    -- conforms to its required interface so the avatar assertions below
    -- observe the real capture path.
    scripts = {
      worldState = {
        capture = function(_, objects)
          return { flags = { [960] = true }, variables = {}, objects = objects, rng = { state = 1, calls = 2 } }
        end,
      },
      scheduler = {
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
          return { nextEnvironmentId = 0, nextInstanceId = 0, nextTaskId = 0 }
        end,
      },
    },
  })
  local snapshot, reason = runtime:captureGameSave()
  Assert.notNil(snapshot, "a stable avatar must not defer capture: " .. tostring(reason))
  Assert.deepEqual(snapshot.avatar, { state = "cycling" })
end

function T.captureGameSave_defers_while_avatar_state_is_unstable()
  local pending = captureRuntime({
    playerAvatar = {
      isStableForSave = function()
        return false
      end,
      capture = function()
        error("unstable avatar state must never be serialized")
      end,
    },
  })
  local snapshot, reason = pending:captureGameSave()
  Assert.isNil(snapshot)
  Assert.isTrue(type(reason) == "string" and reason ~= "", "an unstable avatar must defer with a reason")

  local temporary = captureRuntime({
    playerAvatar = {
      isStableForSave = function()
        return false
      end,
      capture = function()
        error("a temporary visual must never be serialized")
      end,
    },
  })
  temporary.session.player.motion = "idle"
  local tempSnapshot, tempReason = temporary:captureGameSave()
  Assert.isNil(tempSnapshot)
  Assert.isTrue(type(tempReason) == "string" and tempReason ~= "")
end

function T.constructor_applies_defaults_and_keeps_injected_identities()
  local originalLoad = FieldRuntime._load
  local RepoFs = require("libs.storage.src.RepoFs")
  local originalRepoFsNew = RepoFs.new
  local repoFsCalls = {}
  RepoFs.new = function(root, sourceFs)
    repoFsCalls[#repoFsCalls + 1] = { root = root, sourceFs = sourceFs }
    return originalRepoFsNew(root, sourceFs)
  end
  FieldRuntime._load = function() end
  local function validEntry()
    return {
      saveId = "save-00000001",
      versionId = "heartgold",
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
          badges = {},
          nationalDex = false,
          runningShoes = false,
          runningShoesLock = false,
          rivalName = "Silver",
        },
        options = { textSpeed = "mid", textFrame = 0 },
      },
      playTime = PlayTime.new(),
      worldState = {},
    }
  end
  local ok, err = xpcall(function()
    local WindowConfig = require("game.src.WindowConfig")
    local defaulted = FieldRuntime.new(validEntry())
    Assert.equal(defaulted.viewportWidth, WindowConfig.REFERENCE_WIDTH)
    Assert.equal(defaulted.viewportHeight, WindowConfig.REFERENCE_HEIGHT)
    Assert.equal(defaulted.presentation, false)
    Assert.notNil(defaulted.overrideFs)
    Assert.equal(#repoFsCalls, 1, "the default repository reader is constructed once")
    Assert.equal(repoFsCalls[1].root, love.filesystem.getSourceBaseDirectory())
    Assert.equal(
      repoFsCalls[1].sourceFs,
      love.filesystem,
      "archived overrides read through the native source filesystem"
    )
    Assert.isNil(defaulted.saveValidation)
    Assert.notNil(defaulted.localClock)
    Assert.notNil(defaulted.fieldPixelScale)
    Assert.notNil(defaulted.saveCoordinator)
    Assert.notNil(defaulted.worldSwapCoordinator)
    local overrideFs = { injectedOverride = true }
    local localClock = { injectedClock = true }
    local injected = FieldRuntime.new(validEntry(), {
      overrideFs = overrideFs,
      localClock = localClock,
      viewportWidth = 800,
      viewportHeight = 600,
      presentation = true,
    })
    Assert.equal(injected.overrideFs, overrideFs)
    Assert.equal(#repoFsCalls, 1, "an explicit override bypasses the default repository reader")
    Assert.equal(injected.localClock, localClock)
    Assert.equal(injected.viewportWidth, 800)
    Assert.equal(injected.viewportHeight, 600)
    Assert.equal(injected.presentation, true)

    Assert.throws(function()
      FieldRuntime.new(nil, {})
    end, "a missing game must fail construction")
    Assert.throws(function()
      FieldRuntime.new({}, {})
    end, "a game without a version must fail construction")
    Assert.throws(function()
      FieldRuntime.new({ versionId = "" }, {})
    end, "a game with a blank version must fail construction")
  end, debug.traceback)
  FieldRuntime._load = originalLoad
  RepoFs.new = originalRepoFsNew
  if not ok then
    error(err, 0)
  end
end

function T.required_coordinators_are_reused_and_never_rebuilt_after_construction()
  local saveCalls = 0
  local abortCalls = 0
  local saveCoordinator = {
    save = function(_)
      saveCalls = saveCalls + 1
    end,
  }
  local worldSwapCoordinator = {
    abort = function(_, resolution, prepared)
      abortCalls = abortCalls + 1
      Assert.isNil(resolution)
      Assert.isNil(prepared)
    end,
  }
  local runtime = setmetatable({
    saveCoordinator = saveCoordinator,
    worldSwapCoordinator = worldSwapCoordinator,
  }, FieldRuntime)
  runtime:_saveCheckpoint()
  runtime:_disposePreparedSwap(nil, nil)
  Assert.equal(saveCalls, 1)
  Assert.equal(abortCalls, 1)
  Assert.equal(runtime.saveCoordinator, saveCoordinator, "repeated saves must reuse the constructed coordinator")
  Assert.equal(
    runtime.worldSwapCoordinator,
    worldSwapCoordinator,
    "repeated swaps must reuse the constructed coordinator"
  )

  runtime.saveCoordinator = nil
  runtime._captureManualSaveFromMenu = function()
    return { saveId = "save-00000001" }
  end
  runtime.saveStore = {
    publishFirst = function() end,
    save = function() end,
  }
  runtime.savePublished = false
  Assert.throws(function()
    runtime:_saveCheckpoint()
  end, "a missing save coordinator must fail instead of rebuilding a replacement")

  runtime.worldSwapCoordinator = nil
  Assert.throws(function()
    runtime:_disposePreparedSwap(nil, nil)
  end, "a missing world-swap coordinator must fail instead of rebuilding a replacement")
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

function T.modal_hosts_compose_identically_with_and_without_presentation()
  local Coordinator = require("game.hgss.src.field.FieldMenuCompositionCoordinator")
  local probe = Coordinator.new(modalRuntime(nil))
  Assert.isTrue(type(probe.composeModalHosts) == "function", "the menu coordinator owns modal host construction")
  Assert.isTrue(type(probe.releaseModalHosts) == "function", "the menu coordinator owns modal host release")
  local hostFields = {
    "menuHost",
    "yesNoHost",
    "dialogue",
    "signpost",
    "auxiliaryFieldUi",
    "contextChoiceProvider",
    "starterProvider",
    "starterChoice",
    "monNaming",
    "applications",
    "applicationHost",
  }
  local function compose(topology)
    local runtime = modalRuntime(topology)
    local boot = modalBoot()
    local audioBuilds = { count = 0 }
    Coordinator.new(runtime):composeModalHosts(boot, modalCallbacks(audioBuilds, { current = nil }))
    Assert.equal(audioBuilds.count, 1, "audio builds once per composition")
    Assert.isTrue(type(boot.layoutMessage) == "function", "composition publishes the message layout")
    Assert.notNil(boot.audioService, "composition publishes the audio service")
    return runtime, boot
  end
  local presented, presentedBoot = compose({ surfaces = {} })
  local headless = compose(nil)
  for _, field in ipairs(hostFields) do
    Assert.notNil(presented[field], "presented composition owns " .. field)
    Assert.notNil(headless[field], "headless composition owns " .. field)
  end
  for _, field in ipairs({ "actionKeys", "cancelKeys", "menuKeys" }) do
    Assert.notNil(presented[field], "presented composition owns " .. field)
    Assert.notNil(headless[field], "headless composition owns " .. field)
  end
  Assert.notNil(presented.presentationDisplay, "composition measures the display before starter construction")
  local paginated = presentedBoot.layoutMessage({ tokens = {} })
  Assert.notNil(paginated.pages, "the published layout paginates messages")
  -- A font-selected layout paginates with its own font's metrics:
  -- font 3 advances (20px here) replace the boot font's (8px).
  local fontBoot = modalBoot()
  fontBoot.cacheFs = {
    loadLua = function(_, path)
      Assert.isTrue(path:find("font%-3", 1) ~= nil, "the font-3 layout loads the font-3 definition")
      return {
        schema = require("libs.assets.src.field.FieldFontCache").SCHEMA,
        fontId = 3,
        glyphs = { [0] = { advance = 20 } },
        charmap = {},
        lineHeight = 24,
      }
    end,
  }
  local Coordinator2 = Coordinator.new(modalRuntime(nil))
  Coordinator2:composeModalHosts(fontBoot, modalCallbacks({ count = 0 }, { current = nil }))
  local glyphTokens = {
    tokens = { { kind = "glyph", code = 1, text = "A", raw = { 1 } } },
  }
  local ordinary = fontBoot.layoutMessage(glyphTokens)
  local selected = fontBoot.layoutMessage(glyphTokens, 3)
  Assert.equal(ordinary.pages[1].lines[1].width, 8, "the ordinary layout uses the boot font advances")
  Assert.equal(selected.pages[1].lines[1].width, 20, "the font-3 layout uses the font-3 advances")
  Assert.isFalse(presented.dialogue:isModal(), "dialogue starts closed")
  presented.dialogue:open({ id = "probe", message = { tokens = {} }, allowCancel = true })
  Assert.isTrue(presented.dialogue:isModal(), "dialogue opens modally")
  presented.dialogue:close()
  Assert.isFalse(presented.dialogue:isModal(), "dialogue closes back to idle")
  presented.yesNoHost:openChoice({ yesText = "Yes", noText = "No" }, 0)
  Assert.isTrue(presented.yesNoHost:isModal(), "choice opens modally")
  presented.yesNoHost:resize(256, 192)
  presented.menuHost:resize(256, 192)
  presented.yesNoHost:close()
  Assert.isFalse(presented.yesNoHost:isModal(), "choice closes back to idle")
  Assert.equal(presented.input.calls.begun, 1, "one modal lifetime begins for the choice")
  Assert.equal(presented.input.calls.cleared, 1, "choice close releases its modal lifetime")
  Assert.equal(presented.applicationHost:status().phase, "closed", "the application host starts closed")
  Assert.isFalse(presented.applicationHost:requestOpen(3), "an unavailable menu leaves the field running")
  Assert.isFalse(presented.starterChoice:isActive(), "starter choice starts inactive")
  Assert.isFalse(presented.monNaming:isActive(), "naming starts inactive")
  local firstDialogue = presented.dialogue
  local rebuildAudio = { count = 0 }
  Coordinator.new(presented):composeModalHosts(modalBoot(), modalCallbacks(rebuildAudio, { current = nil }))
  Assert.equal(rebuildAudio.count, 1, "recomposition rebuilds audio")
  Assert.isTrue(presented.dialogue ~= firstDialogue, "recomposition builds fresh hosts instead of retaining them")
end

local function statsMonRoot()
  return { species = { CHIKORITA = true, TOTODILE = true, PICHU = true } }
end

local function statsBucket(uniqueCaught, uniqueTotal, score)
  return {
    schema = GameStatsSave.SCHEMA,
    stateVersion = GameStatsSave.STATE_VERSION,
    uniqueCaught = uniqueCaught,
    uniqueTotal = uniqueTotal,
    score = score,
    mailWritten = 0,
    stepsBiked = 0,
    leagueWins = 0,
    daycareDeposits = 0,
    eggsHatched = 0,
    battlePointsReceived = 0,
    battlePointsSpent = 0,
    caughtTotal = 0,
    wildFled = 0,
    berriesPlanted = 0,
  }
end

function T.field_boot_restores_game_stats_from_the_save_bucket()
  local runtime = setmetatable({}, FieldRuntime)
  runtime:_composeGameStats({
    gameStats = statsBucket({ "CHIKORITA", "TOTODILE" }, 2, GameStats.SCORE_POINTS.register_species_caught * 2),
  }, statsMonRoot())
  local owner = assert(runtime.gameStats, "field boot must own live game stats")
  Assert.isTrue(owner:isCounted("CHIKORITA"))
  Assert.isTrue(owner:isCounted("TOTODILE"))
  Assert.isFalse(owner:isCounted("PICHU"))
  Assert.equal(owner:uniqueCount(), 2)
  Assert.equal(owner:score(), GameStats.SCORE_POINTS.register_species_caught * 2)
  Assert.equal(owner:revision(), 0, "a fresh restore stages against its initial revision")
end

function T.field_boot_starts_empty_game_stats_for_a_new_game()
  local runtime = setmetatable({}, FieldRuntime)
  runtime:_composeGameStats(nil, statsMonRoot())
  local owner = assert(runtime.gameStats, "a new game must still own live game stats")
  Assert.equal(owner:uniqueCount(), 0)
  Assert.equal(owner:score(), 0)
  Assert.equal(owner:revision(), 0)
  Assert.isFalse(owner:isCounted("CHIKORITA"))
end

function T.field_boot_starts_empty_game_stats_for_a_save_without_the_bucket()
  local runtime = setmetatable({}, FieldRuntime)
  runtime:_composeGameStats({}, statsMonRoot())
  local owner = assert(runtime.gameStats, "a missing bucket must migrate to initial state, never defaults")
  Assert.equal(owner:uniqueCount(), 0)
  Assert.equal(owner:score(), 0)
  Assert.equal(owner:revision(), 0)
end

function T.field_boot_fails_loudly_on_an_invalid_game_stats_bucket()
  local runtime = setmetatable({}, FieldRuntime)
  local ok, err = pcall(runtime._composeGameStats, runtime, {
    gameStats = { schema = "bogus", stateVersion = 1, uniqueCaught = {}, score = 0 },
  }, statsMonRoot())
  Assert.isFalse(ok, "an invalid stats bucket must fail the boot")
  assert(Errors.is(err), "the failure must stay structured")
  Assert.equal(err.code, "GAME_STATS_INVALID")
  Assert.isNil(runtime.gameStats, "a failed restore must leave no half-composed owner")
end

function T.restored_game_stats_survive_stage_publish_and_rerestore()
  local runtime = setmetatable({}, FieldRuntime)
  runtime:_composeGameStats({
    gameStats = statsBucket({ "CHIKORITA" }, 1, GameStats.SCORE_POINTS.register_species_caught),
  }, statsMonRoot())
  local owner = assert(runtime.gameStats, "field boot must own live game stats")
  local candidate = owner:prepareChanges({
    observations = {
      { kind = "unique_caught", species = "TOTODILE" },
      {
        kind = "score",
        species = "TOTODILE",
        event = GameStats.SCORE_EVENT_REGISTER_SPECIES_CAUGHT,
        points = GameStats.SCORE_POINTS[GameStats.SCORE_EVENT_REGISTER_SPECIES_CAUGHT],
      },
    },
  })
  Assert.isTrue(candidate.changed, "a new species must stage a change against the restored revision")
  Assert.isTrue(candidate.isCurrent(), "the candidate must pin the restored revision")
  candidate.publish()
  Assert.equal(owner:revision(), 1)
  local rerun = setmetatable({}, FieldRuntime)
  rerun:_composeGameStats({ gameStats = owner:bucket() }, statsMonRoot())
  local restored = assert(rerun.gameStats, "re-restore must own live game stats")
  Assert.equal(restored:uniqueCount(), 2)
  Assert.equal(restored:score(), GameStats.SCORE_POINTS.register_species_caught * 2)
  local replay = restored:prepareChanges({ observations = { { kind = "unique_caught", species = "CHIKORITA" } } })
  Assert.isTrue(replay.changed, "a re-registration stages a blind increment after the round trip")
  replay.publish()
  Assert.equal(restored:uniqueCount(), 3, "the blind re-registration increments the restored total")
end

return {
  tests = T,
  metadata = {
    capabilities = { "rom_dump", "derived_assets" },
    derivedAssets = { "field-runtime", "map:7", "map-data:7", "map:64", "map-data:64", "audio-bank:730" },
  },
}
