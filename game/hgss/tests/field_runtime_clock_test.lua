-- FieldRuntime adapts the injectable local civil clock independently for
-- weather dates and map-music day/night policy.

local Assert = require("tests.support.Assert")
local FieldAudio = require("game.hgss.src.audio.FieldAudio")
local FieldBattleCoordinator = require("game.hgss.src.field.FieldBattleCoordinator")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldSession = require("libs.hgss.src.field.FieldSession")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldRuntimeFixture = require("tests.support.FieldRuntimeFixture")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local LocalClock = require("game.src.LocalClock")
local PhoneWorldContext = require("game.hgss.src.pokegear.PhoneWorldContext")

local T = { tests = {} }

function T.tests.weather_and_map_music_use_the_injected_local_clock()
  local originalLoad = FieldRuntime._load
  local originalCompose = FieldAudio.compose
  local originalDate = os.date
  local calls = 0
  local composition
  local clock = LocalClock.new(function()
    calls = calls + 1
    return { year = 2024, month = 2, day = 29, hour = 12, minute = 34, second = 56 }
  end)

  FieldRuntime._load = function() end
  FieldAudio.compose = function(options)
    composition = options
    return {
      service = { enterMap = function() end },
      sink = nil,
    }
  end
  os.date = function()
    error("FieldRuntime must not read os.date directly")
  end

  local ok, err = xpcall(function()
    local runtime = FieldRuntime.new({
      saveId = "test-save",
      versionId = "heartgold",
      location = { mapSymbol = "MAP_NEW_BARK_ELMS_LAB_1F", fieldX = 6, fieldZ = 6, facing = "south" },
      playerData = {
        profile = { name = "GOLD", gender = 0, trainerId = 1, money = 3000, badges = {} },
        options = { textSpeed = "mid", textFrame = 0 },
      },
      fieldTravel = { lastHealSpawn = "SPAWN_NEW_BARK" },
      worldState = {
        serialize = function()
          return {}
        end,
      },
    }, { localClock = clock })
    Assert.deepEqual(runtime.weatherClock:today(), { month = 2, day = 29 })
    runtime:_composeAudio({
      loadLua = function()
        return {}
      end,
    }, nil, {})
    Assert.equal(composition.dayNight(), "day")
    Assert.equal(calls, 2, "weather and map music each sample the shared clock boundary")
  end, debug.traceback)

  FieldRuntime._load = originalLoad
  FieldAudio.compose = originalCompose
  os.date = originalDate
  if not ok then
    error(err, 0)
  end
end

-- The field's Apricorn date pass belongs to the ordered daily dispatcher, not
-- to the fixed tick: one field update takes exactly one clock sample, hands the
-- same sample to the calendar observation and to the day handlers, and only a
-- forward day regrows (clearing Kurt's daily period with the whole source daily
-- block). A multi-tick update still takes one observation.
function T.tests.one_daily_observation_samples_the_apricorn_day_and_clears_forward_days()
  local originalLoad = FieldRuntime._load
  local day = { year = 2028, month = 2, day = 28, hour = 23, minute = 59, second = 59 }
  local clockCalls = 0
  local dates = {}
  local observed = {}
  local dayAdvance = 0
  local advanced = false
  local clock = LocalClock.new(function()
    clockCalls = clockCalls + 1
    return day
  end)
  local eventState = FieldEventState.new()
  local kurtFlag = assert(FieldScriptSymbols.flagsByName.FLAG_DAILY_KURT_MAKING_BALLS)
  local buenasFlag = assert(FieldScriptSymbols.flagsByName.FLAG_DAILY_BUENAS_PASSWORD)
  eventState:setFlag(kurtFlag)
  eventState:setFlag(buenasFlag)
  local mart = {
    processApricornDate = function(_, date)
      dates[#dates + 1] = date
      return { dayOrdinal = #dates, advanced = advanced }
    end,
    processDate = function()
      return { weekday = 0, dayOrdinal = 1 }
    end,
    ageAprijuiceDays = function() end,
  }

  FieldRuntime._load = function() end
  local ok, err = xpcall(function()
    local runtime = FieldRuntime.new({ versionId = "heartgold", saveId = "test-save" }, { localClock = clock })
    FieldRuntimeFixture.withApricornDateOwner(runtime)
    runtime.eventState = eventState
    runtime.martService = mart
    runtime.battleCoordinator = {
      shouldPumpFromHost = function()
        return false
      end,
      prefetchEncounterScene = function() end,
    }
    runtime.session = {
      accumulator = 0,
      isBattleActive = function()
        return false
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
      applicationHost = {
        isActive = function()
          return false
        end,
      },
      updateFixed = function() end,
    }
    runtime.incomingCalls = {
      onFieldClock = function(_, sample)
        observed[#observed + 1] = sample
        return { dayAdvance = dayAdvance, minuteAdvance = 0, backward = false }
      end,
    }
    local FieldDailyEvents = require("game.hgss/src/field/FieldDailyEvents")
    runtime.dailyEvents = FieldDailyEvents.new({
      world = eventState,
      state = {
        readDailyIdentity = function()
          return { dailyGroupSeed = 1, outbreakSeed = 1, daySerial = 1 }
        end,
      },
      mons = {
        partyCount = function()
          return 0
        end,
        partyMon = function()
          return nil
        end,
        partyRevision = function()
          return 0
        end,
        preparePartyChanges = function()
          error("an empty party stages no change", 0)
        end,
      },
      mart = mart,
      calls = {
        advanceDays = function() end,
        publishSafariArrangement = function() end,
      },
      safari = {
        advanceDays = function()
          return { newPokemon = false }
        end,
      },
      random = {
        lc = function()
          return 0
        end,
      },
      regrowApricorns = function(date)
        return runtime:_processApricornDate(date)
      end,
    })
    runtime._reconcileBattleGate = function() end
    runtime._consumeCommittedStep = function() end
    runtime._settleEggHatchClaim = function() end
    runtime._refreshFieldTimeOfDay = function() end
    runtime._refreshPrediction = function() end
    runtime.applicationHost = { error = function() end, isActive = function() end }
    runtime.transition = {
      beginHostUpdate = function() end,
      error = false,
      updateSourceFrame = function() end,
      consumeCompleted = function() end,
    }
    runtime.screenFade = { updateSourceFrame = function() end }
    runtime.scentTint = { updateSourceFrame = function() end }
    runtime.fishingHost = { updateFixed = function() end, notice = function() end }

    runtime:update(FieldSession.FIXED_DT)
    Assert.equal(clockCalls, 1, "one field update takes exactly one civil sample")
    Assert.deepEqual(observed[1], day, "the observation reads the one sampled civil record")
    Assert.equal(#dates, 0, "a same-day observation regrows no tree")
    Assert.isTrue(eventState:isFlagSet(kurtFlag), "a same-day observation keeps Kurt's making period")
    Assert.isTrue(eventState:isFlagSet(buenasFlag), "a same-day observation keeps the daily block")

    day = { year = 2028, month = 2, day = 29, hour = 0, minute = 0, second = 0 }
    dayAdvance = 1
    advanced = true
    runtime.session.accumulator = FieldSession.FIXED_DT * 3
    runtime:update(0)
    Assert.equal(clockCalls, 2, "a multi-tick update still takes one civil sample")
    Assert.deepEqual(observed[2], day, "the day handlers read the same sampled civil record")
    Assert.equal(#dates, 1, "one forward day regrows the saved trees exactly once")
    Assert.deepEqual(dates[1], day, "the Apricorn pass reads the observed sample")
    Assert.isFalse(eventState:isFlagSet(kurtFlag), "a forward day ends Kurt's making period")
    Assert.isFalse(eventState:isFlagSet(buenasFlag), "a forward day clears the whole source daily block")
  end, debug.traceback)

  FieldRuntime._load = originalLoad
  if not ok then
    error(err, 0)
  end
end

-- A live contest hunt reads the same incoming clock report as every
-- other field owner: positive whole minutes forward to the session
-- exactly once, the first discarded and backward samples charge
-- nothing, minutes never forward before the live flag stands, and the
-- twentieth minute claims the native time-up script exactly once.
function T.tests.live_contest_hunt_forwards_positive_minutes_once_and_dispatches_time_up_once()
  local originalLoad = FieldRuntime._load
  local now = { year = 2028, month = 2, day = 29, hour = 12, minute = 0, second = 0 }
  local clock = LocalClock.new(function()
    return now
  end)
  local report = { dayAdvance = 0, minuteAdvance = 0, backward = false }
  local dispatches = {}
  local advances = {}
  local eventState = FieldEventState.new()
  local liveFlag = assert(FieldScriptSymbols.flagsByName.FLAG_UNK_996)

  FieldRuntime._load = function() end
  local ok, err = xpcall(function()
    local runtime = FieldRuntime.new({ versionId = "heartgold", saveId = "test-save" }, { localClock = clock })
    runtime.eventState = eventState
    runtime.dailyEvents = {}
    runtime._detectBaobaCalls = function() end
    runtime.session = {
      tick = 0,
      isBattleActive = function()
        return false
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
      applicationHost = {
        isActive = function()
          return false
        end,
      },
    }
    runtime.incomingCalls = {
      onFieldClock = function()
        return report
      end,
    }
    runtime.scripts = {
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
          dispatches[#dispatches + 1] = composed
        end,
      },
    }
    local elapsed = 0
    runtime.bugContest = {
      advanceMinutes = function(_, minutes)
        advances[#advances + 1] = minutes
        elapsed = elapsed + minutes
        if elapsed >= 20 then
          return { kind = "ended", reason = "time" }
        end
        return { kind = "continue" }
      end,
      canHunt = function()
        return elapsed < 20
      end,
      isActive = function()
        return true
      end,
    }

    local function pump(minuteAdvance, overrides)
      report = { dayAdvance = 0, minuteAdvance = minuteAdvance, backward = false }
      for key, value in pairs(overrides or {}) do
        report[key] = value
      end
      runtime:_pumpIncomingClock()
    end

    pump(5)
    Assert.equal(#advances, 0, "minutes never charge before the live flag stands")

    eventState:setFlag(liveFlag)
    pump(5, { firstReportDiscarded = true })
    Assert.equal(#advances, 0, "the first discarded sample charges no contest time")
    pump(5, { backward = true })
    Assert.equal(#advances, 0, "a backward sample charges no contest time")

    pump(19)
    Assert.deepEqual(advances, { 19 }, "nineteen positive minutes forward exactly once")
    Assert.equal(#dispatches, 0, "no time-up dispatches before the twentieth minute")

    pump(1)
    Assert.deepEqual(advances, { 19, 1 }, "the twentieth minute forwards exactly once")
    Assert.equal(#dispatches, 1, "the twentieth minute dispatches time-up exactly once")
    Assert.isTrue(
      tostring(dispatches[1].scriptId):find("bug_contest_time_up", 1, true) ~= nil,
      "time-up dispatches the native time-up script"
    )

    pump(5)
    Assert.equal(#dispatches, 1, "time-up never dispatches twice")
  end, debug.traceback)

  FieldRuntime._load = originalLoad
  if not ok then
    error(err, 0)
  end
end

-- The frozen field clock (the retail SysInfo RTC checkpoint) backs the
-- readers retail serves from Field_GetTimeOfDay/Hour/Day: script
-- time-of-day, battle launch, evolution gating, follower situations,
-- the weather date, and the random-call Buena hour. The persisted
-- calendar checkpoint is that clock, so after a sleep/wake jump the
-- frozen readers keep the pre-sleep band until the gated field
-- observation advances the checkpoint, while live readers (wild
-- encounter slots, lighting) track the host clock immediately. With
-- no checkpoint yet they fall back to the live sample, exactly like
-- the retail SysInfo initialization copying the RTC at new game.
function T.tests.frozen_field_readers_follow_the_calendar_checkpoint_not_the_live_clock()
  local originalLoad = FieldRuntime._load
  local clock = LocalClock.new(function()
    return { year = 2028, month = 2, day = 29, hour = 7, minute = 0, second = 0 }
  end)
  local checkpoint = { year = 2028, month = 2, day = 28, hour = 22, minute = 0, second = 0 }
  local pokegearState = {
    readCalendar = function()
      return {
        checkpoint = checkpoint,
        daySerial = 1,
        dailyGroupSeed = 1,
        outbreakSeed = 1,
      }
    end,
    readPhone = function()
      return {}
    end,
  }

  FieldRuntime._load = function() end
  local ok, err = xpcall(function()
    local runtime = FieldRuntime.new({
      saveId = "test-save",
      versionId = "heartgold",
      location = { mapSymbol = "MAP_NEW_BARK_ELMS_LAB_1F", fieldX = 6, fieldZ = 6, facing = "south" },
      playerData = {
        profile = { name = "GOLD", gender = 0, trainerId = 1, money = 3000, badges = {} },
        options = { textSpeed = "mid", textFrame = 0 },
      },
      fieldTravel = { lastHealSpawn = "SPAWN_NEW_BARK" },
      worldState = {
        serialize = function()
          return {}
        end,
      },
    }, { localClock = clock })
    runtime.pokegearState = pokegearState

    local frozen = runtime:fieldCivilTime()
    Assert.deepEqual(frozen, checkpoint, "the frozen field clock is the persisted calendar checkpoint")
    Assert.isTrue(frozen ~= checkpoint, "the frozen read is a detached copy, never the stored record")
    Assert.equal(runtime:battleTimeOfDay(), "night", "battle launch reads the frozen hour, not the live morning")
    Assert.equal(
      runtime:_encounterTimeOfDay(),
      "morning",
      "wild encounter slots keep reading the live hour like the retail live RTC"
    )
    Assert.deepEqual(
      runtime.weatherClock:today(),
      { month = 2, day = 28 },
      "the weather date is the checkpoint date, not the live date"
    )
    local evolution = FieldBattleCoordinator.evolutionWorld(runtime)
    Assert.equal(
      evolution.timeOfDay,
      "night",
      "evolution gating reads the frozen battle band, not the live encounter band"
    )
    local world = PhoneWorldContext.new({ state = pokegearState, runtime = runtime })
    Assert.equal(world:read("clock.hour"), 22, "the random-call Buena hour reads the frozen checkpoint hour")
  end, debug.traceback)

  FieldRuntime._load = originalLoad
  if not ok then
    error(err, 0)
  end
end

-- Device sleep freezes every update; the host clock jumps underneath.
-- On the first wake update the live lighting refresh applies the new
-- time at once, while the gated checkpoint observation stays deferred
-- behind a dialogue modal (the retail no-task gate on its day/minute
-- advance) and runs exactly once when the gate opens.
function T.tests.a_sleep_jump_refreshes_live_lighting_at_once_and_defers_the_frozen_observation()
  local originalLoad = FieldRuntime._load
  local now = { year = 2028, month = 2, day = 28, hour = 22, minute = 0, second = 0 }
  local clock = LocalClock.new(function()
    return now
  end)
  local observed = {}
  local modal = true

  FieldRuntime._load = function() end
  local ok, err = xpcall(function()
    local runtime = FieldRuntime.new({ versionId = "heartgold", saveId = "test-save" }, { localClock = clock })
    runtime.session = {
      isBattleActive = function()
        return false
      end,
      mapEntryController = {
        isActive = function()
          return false
        end,
      },
      dialogue = {
        isModal = function()
          return modal
        end,
      },
      applicationHost = {
        isActive = function()
          return false
        end,
      },
    }
    runtime.incomingCalls = {
      onFieldClock = function(_, sample)
        observed[#observed + 1] = sample
        return { dayAdvance = 1, minuteAdvance = 540, backward = false }
      end,
    }
    runtime.dailyEvents = {
      applyDay = function() end,
    }
    runtime.monService = {
      partyCount = function()
        return 0
      end,
    }
    runtime.runtimeMap = { renderEnvironment = { fieldTimeSeconds = 22 * 3600 } }

    -- Sleep: nine hours pass with no update at all, then the device wakes
    -- mid-dialogue.
    now = { year = 2028, month = 2, day = 29, hour = 7, minute = 0, second = 0 }
    runtime:_pumpIncomingClock()
    Assert.equal(#observed, 0, "the frozen observation stays gated behind the modal dialogue")
    runtime:_refreshFieldTimeOfDay()
    Assert.equal(
      runtime.runtimeMap.renderEnvironment.fieldTimeSeconds,
      7 * 3600,
      "live field lighting catches up to the wake hour on the first wake update"
    )

    modal = false
    runtime:_pumpIncomingClock()
    Assert.equal(#observed, 1, "the frozen observation runs once when the gate opens")
    Assert.deepEqual(observed[1], now, "the deferred observation reads the wake sample")
  end, debug.traceback)

  FieldRuntime._load = originalLoad
  if not ok then
    error(err, 0)
  end
end

-- Party_TryResetShaymin (src/pokemon.c, called from the source minute
-- handlers with the live sample and the elapsed whole minutes): a Sky
-- Shaymin in the party returns to Land form when the 20:00 or 04:00
-- boundary fell inside the elapsed window, which is exactly the
-- sleep/wake catch-up after a gated or suspended span. The first-report
-- discard that silences the ring cooldown and the contest timer does
-- not guard this reset in the source; a backward sample never resets.
function T.tests.sky_shaymin_resets_when_a_form_boundary_crosses_inside_the_elapsed_minutes()
  local originalLoad = FieldRuntime._load
  local now = { year = 2028, month = 2, day = 29, hour = 21, minute = 30, second = 0 }
  local clock = LocalClock.new(function()
    return now
  end)
  local report = { dayAdvance = 0, minuteAdvance = 0, backward = false }
  local published = nil
  local preparations = 0
  local party = {
    { species = "SHAYMIN", form = 1 },
    { species = "SHAYMIN", form = 0 },
    { species = "PIKACHU", form = 1 },
  }
  local mons = {
    partyCount = function()
      return #party
    end,
    partyMon = function(_, slot0)
      return party[slot0 + 1]
    end,
    partyRevision = function()
      return 7
    end,
    ordinaryFormMon = function(_, mon)
      local copy = {}
      for key, value in pairs(mon) do
        copy[key] = value
      end
      copy.form = 0
      return copy
    end,
    preparePartyChanges = function(_, revision, updates)
      preparations = preparations + 1
      Assert.equal(revision, 7, "the Shaymin reset stages against the live party revision")
      return {
        publish = function()
          published = updates
        end,
      }
    end,
  }

  FieldRuntime._load = function() end
  local ok, err = xpcall(function()
    local runtime = FieldRuntime.new({ versionId = "heartgold", saveId = "test-save" }, { localClock = clock })
    runtime.monService = mons
    runtime.dailyEvents = {
      applyDay = function() end,
    }
    runtime._detectBaobaCalls = function() end
    runtime.session = {
      isBattleActive = function()
        return false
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
      applicationHost = {
        isActive = function()
          return false
        end,
      },
    }
    runtime.incomingCalls = {
      onFieldClock = function()
        return report
      end,
    }

    local function pump(hour, minute, minutes, overrides)
      now = { year = 2028, month = 2, day = 29, hour = hour, minute = minute, second = 0 }
      report = { dayAdvance = 0, minuteAdvance = minutes, backward = false }
      for key, value in pairs(overrides or {}) do
        report[key] = value
      end
      published = nil
      runtime:_pumpIncomingClock()
      return published
    end

    local nightReset = pump(21, 30, 120)
    Assert.isTrue(nightReset ~= nil, "crossing 20:00 inside the elapsed window resets a Sky Shaymin")
    Assert.equal(#nightReset, 1, "only the Sky Shaymin changes form")
    Assert.equal(nightReset[1].slot, 0, "the reset lands on the Sky Shaymin slot")
    Assert.equal(nightReset[1].mon.form, 0, "the staged mon is the Land-form copy")
    Assert.equal(preparations, 1, "one qualifying report stages exactly one party change")

    Assert.isNil(pump(21, 30, 30), "a boundary older than the elapsed window resets nothing")
    Assert.isTrue(pump(8, 0, 780) ~= nil, "a sleep span crossing 04:00 resets on wake")
    Assert.isNil(pump(8, 0, 60), "a short morning span resets nothing")
    Assert.isTrue(pump(20, 0, 1) ~= nil, "landing exactly on 20:00 resets")
    Assert.isTrue(pump(4, 0, 1) ~= nil, "landing exactly on 04:00 resets")
    Assert.isTrue(
      pump(21, 0, 500, { firstReportDiscarded = true }) ~= nil,
      "the first discarded report still resets, exactly like the source minute handler"
    )
    Assert.isNil(pump(21, 0, 500, { backward = true }), "a backward sample resets nothing")
  end, debug.traceback)

  FieldRuntime._load = originalLoad
  if not ok then
    error(err, 0)
  end
end

return T
