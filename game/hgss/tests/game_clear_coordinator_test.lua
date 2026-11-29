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
