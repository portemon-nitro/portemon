-- The League ending's durable-only contract: the coordinator owns no live world
-- writes, and a destination without effective weather stages nothing.

local Assert = require("tests.support.Assert")
local GameClearCoordinator = require("game.hgss.src.ending.GameClearCoordinator")

local T = { tests = {} }

local function baseSave()
  return {
    world = { flags = {} },
    fieldTravel = {},
    mons = { party = {} },
    gameStats = { leagueWins = 0 },
    hallOfFame = { schema = "hgss-hall-of-fame-v1", total = 0, entries = {} },
    sysInfo = {},
    scripts = {
      schema = "script-save-v1",
      capturedAtSimulationTick = 1,
      nextEnvironmentId = 1,
      nextInstanceId = 1,
      nextTaskId = 1,
      environments = {},
      instances = {},
      tasks = {},
    },
  }
end

local function coordinatorWith(locate)
  local captured = baseSave()
  local coordinator = GameClearCoordinator.new({
    capture = function()
      return captured
    end,
    publish = function()
      error("a weatherless destination never publishes", 0)
    end,
    setSaveStatus = function() end,
    worldState = {
      isFlagSet = function()
        return false
      end,
    },
    monService = {
      partyCount = function()
        return 0
      end,
    },
    detachedMonService = function(_)
      return {
        healParty = function() end,
        capture = function()
          return { party = {} }
        end,
      }
    end,
    date = function()
      return { year = 2009, month = 9, day = 13 }
    end,
    locate = locate,
    headless = true,
  })
  return coordinator
end

function T.tests.missing_effective_weather_stages_nothing_and_never_publishes()
  local coordinator = coordinatorWith(function()
    return { mapId = 1, fieldX = 6, fieldZ = 6 }
  end)
  coordinator:begin(0)
  local candidate, reason = coordinator:_stageCandidate()
  Assert.isNil(candidate, "a destination without effective weather stages no candidate")
  Assert.isTrue(
    type(reason) == "string" and string.find(reason, "effective weather") ~= nil,
    "the failure names the missing effective weather, got: " .. tostring(reason)
  )
  local status = coordinator:updateFixed({})
  Assert.equal(status, "running", "the ending holds for a retry instead of completing")
end

local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FLAG_UNK_25F = FieldScriptSymbols.flagsByName.FLAG_UNK_25F

local function recordedMon(nickname)
  return {
    species = "PIDGEOT",
    isEgg = false,
    level = 55,
    form = 0,
    personality = 7,
    moves = { { move = "TACKLE" } },
    origin = { trainerId = 1, trainerName = "GOLD" },
    nickname = nickname,
  }
end

local function stagingCoordinator(party, hallOfFameBucket, flagsPreset)
  local captured = baseSave()
  local SysInfoState = require("libs.hgss.src.save.SysInfoState")
  captured.sysInfo = SysInfoState.empty()
  captured.hallOfFame = hallOfFameBucket
  captured.world.flags = flagsPreset or {}
  local published = nil
  local monService = {
    partyCount = function(_)
      return #party
    end,
    partyMon = function(_, slot0)
      return party[slot0 + 1]
    end,
    partyMonDerived = function(_)
      return { level = 55 }
    end,
    catalog = function(_)
      return {
        species = function(_, _)
          return { name = "Pidgeot" }
        end,
      }
    end,
  }
  local coordinator = GameClearCoordinator.new({
    capture = function()
      return captured
    end,
    publish = function(candidate)
      published = candidate
    end,
    setSaveStatus = function() end,
    worldState = {
      isFlagSet = function()
        return false
      end,
    },
    monService = monService,
    detachedMonService = function(_)
      return {
        healParty = function() end,
        capture = function()
          return { party = {} }
        end,
      }
    end,
    date = function()
      return { year = 2009, month = 9, day = 13 }
    end,
    locate = function()
      return {
        mapId = 1,
        fieldX = 6,
        fieldZ = 6,
        worldY = 0,
        surfaceId = 1,
        terrainDependencyHash = "x",
        facing = "north",
        weatherId = 1,
      }
    end,
    headless = true,
  })
  return coordinator, function()
    return published
  end
end

-- The League script clears FLAG_UNK_25F (_01B4) before HOFCredits 0; the Red
-- script sets it before HOFCredits 1 and CallTask_GameClear never clears it.
function T.tests.league_clear_clears_flag_unk_25f_but_red_clear_keeps_it()
  local league, _ = stagingCoordinator({ recordedMon("ACE") }, nil, { [FLAG_UNK_25F] = true })
  league:begin(0)
  local leagueCandidate, leagueReason = league:_stageCandidate()
  Assert.isTrue(leagueCandidate ~= nil, "the League candidate stages: " .. tostring(leagueReason))
  Assert.isNil(leagueCandidate.world.flags[FLAG_UNK_25F], "the League clear clears FLAG_UNK_25F")

  local red, _r = stagingCoordinator({ recordedMon("ACE") }, nil, { [FLAG_UNK_25F] = true })
  red:begin(1)
  local redCandidate, redReason = red:_stageCandidate()
  Assert.isTrue(redCandidate ~= nil, "the Red candidate stages: " .. tostring(redReason))
  Assert.isTrue(redCandidate.world.flags[FLAG_UNK_25F] == true, "the Red clear keeps FLAG_UNK_25F set")
end

-- The source records the nickname buffer, which holds the species name for an
-- unrenamed mon; an empty nickname must fall back the same way.
function T.tests.empty_nickname_records_the_species_name()
  local coordinator, _ = stagingCoordinator({ recordedMon("") }, nil, {})
  coordinator:begin(0)
  local candidate, reason = coordinator:_stageCandidate()
  Assert.isTrue(candidate ~= nil, "the candidate stages: " .. tostring(reason))
  Assert.equal(
    candidate.hallOfFame.records[1].party[1].nickname,
    "Pidgeot",
    "an empty nickname records the species name"
  )
end

-- AddSpecialGameStat-free repeat clear over an unreadable history chunk: the
-- source reinitializes (Save_HOF_Init) and records total 1, never faults.
function T.tests.malformed_history_reinitializes_on_the_next_clear()
  local coordinator, _ = stagingCoordinator({ recordedMon("ACE") }, { schema = "bogus" }, {})
  coordinator:begin(0)
  local candidate, reason = coordinator:_stageCandidate()
  Assert.isTrue(candidate ~= nil, "the candidate stages over a malformed history: " .. tostring(reason))
  Assert.equal(candidate.hallOfFame.total, 1, "the reinitialized sequence records the first new clear")
  Assert.equal(#candidate.hallOfFame.records, 1, "the reinitialized history keeps the new record")
end

function T.tests.constructor_requires_no_live_world_writers()
  local ok = pcall(function()
    GameClearCoordinator.new({
      capture = function() end,
      publish = function() end,
      setSaveStatus = function() end,
      worldState = {
        isFlagSet = function()
          return false
        end,
      },
      monService = {},
      detachedMonService = function() end,
      date = function() end,
      locate = function() end,
    })
  end)
  Assert.isTrue(ok, "the coordinator composes without live gameStats/hallOfFame/sysInfo/fieldTravel")
end

return T
