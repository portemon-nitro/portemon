-- Walking-friendship steps: the 128-step counter fires the whole-party
-- friendship tick through the live mon service with the active map
-- section, after repel and bike handling and before encounter
-- resolution. Grace steps never touch the party.

local Assert = require("tests.support.Assert")
local FieldFriendship = require("libs.hgss.src.field.FieldFriendship")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldRuntimeFixture = require("tests.support.FieldRuntimeFixture")
local GameStats = require("libs.hgss.src.mons.GameStats")

local T = { tests = {} }

local function friendshipMonService()
  local service = { ticks = {} }
  function service:partyCount()
    return 0
  end
  function service:currentMapSection()
    return 9
  end
  function service:applyWalkingFriendship(location)
    self.ticks[#self.ticks + 1] = location
  end
  return service
end

local function stepRuntime(overrides)
  local steps = {}
  for _ = 1, (overrides and overrides.stepCount or 0) do
    steps[#steps + 1] = { fieldX = 5, fieldZ = 5 }
  end
  local encounters = { noted = 0, attempts = 0 }
  local runtime = FieldRuntimeFixture.withApricornDateOwner(setmetatable({
    _encounters = {
      noteStep = function()
        encounters.noted = encounters.noted + 1
      end,
      attempt = function()
        encounters.attempts = encounters.attempts + 1
        return { kind = "none", reason = "test-miss" }
      end,
    },
    encounters = encounters,
    session = {
      tick = 42,
      takeCommittedStep = function()
        return table.remove(steps, 1)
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
        mapId = 1,
        mapSectionNativeId = 9,
        coordinateOrigin = { x = 0, z = 0 },
        collision = {
          containsLocal = function()
            return true
          end,
          getLocal = function()
            return { behavior = 2 }
          end,
        },
        fieldData = { wildEncounterMemberId = 7 },
      },
    },
    player = {
      fieldX = 5,
      fieldZ = 5,
      facing = "south",
      takeBikedSteps = function()
        return 0
      end,
    },
    playerData = { profile = {}, options = { textFrame = 3 } },
    gameStats = GameStats.new({ species = { CHIKORITA = true } }),
    battleCoordinator = {
      hasBattleWork = function()
        return false
      end,
    },
    pendingEncounterId = nil,
    monService = friendshipMonService(),
    fieldPoison = require("libs.hgss.src.field.FieldPoison").new(),
    fieldFriendship = FieldFriendship.new(),
    scripts = {
      worldState = { rng = {
        nextRaw = function()
          return 0
        end,
      } },
    },
    localClock = {
      nowLocal = function()
        return { year = 2026, month = 1, day = 1, hour = 12 }
      end,
    },
  }, FieldRuntime))
  for key, value in pairs(overrides or {}) do
    if key ~= "stepCount" then
      runtime[key] = value
    end
  end
  return runtime
end

-- The tick fires exactly on the 128th committed step and names the
-- active map section; earlier steps never reach the mon service.
function T.tests.tick_fires_once_per_128_committed_steps()
  local runtime = stepRuntime({ stepCount = 128 })
  for _ = 1, 127 do
    runtime:_consumeCommittedStep()
  end
  Assert.equal(#runtime.monService.ticks, 0, "grace steps never touch the party")
  runtime:_consumeCommittedStep()
  Assert.deepEqual(runtime.monService.ticks, { 9 }, "the 128th step ticks once with the map section")
end

-- A restored phase resumes mid-count: one step from phase 127 fires.
function T.tests.restored_phase_fires_on_its_next_step()
  local runtime = stepRuntime({ stepCount = 1 })
  runtime.fieldFriendship = FieldFriendship.restore({ steps = 127 })
  runtime:_consumeCommittedStep()
  Assert.deepEqual(runtime.monService.ticks, { 9 }, "the persisted phase fires on schedule")
end

return T
