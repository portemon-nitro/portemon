-- Production-composed field-move input hold: while a menu field-move task owns
-- the foreground (Teleport departure here), held directional input must not
-- turn or step the player. The retail field tasks own the field until the
-- arrival settles; the warp sequence drives facing itself, so ordinary
-- movement during the departure flaps the avatar between turn frames and
-- spin facings (the reported Teleport flicker) and can walk the player away
-- before the warp fires.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map-data:33",
      "map:33",
      "map-data:34",
      "map:34",
      "map-data:35",
      "map:35",
      "map-data:48",
      "map:48",
      "map-data:67",
      "map:67",
      "map-data:73",
      "map:73",
      "map-data:60",
      "map:60",
      "audio-bank:152",
      "audio-catalog:global",
      "audio-bank:1",
      "audio-bank:702",
      "audio-bank:703",
      "audio-bank:709",
      "message-bank:23",
      "message-bank:150",
    },
    tags = { "field", "field-move", "acceptance" },
  },
  tests = {},
}

local function withGame(fn)
  local game = AcceptanceHarness.new({
    gameFactory = function(versionId)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = "MAP_ROUTE_30", fieldX = 10, fieldZ = 10, facing = "south" },
      })
    end,
  }):boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = "MAP_ROUTE_30",
    save = "fresh",
    fieldOptions = {
      audioHost = "production",
      audioOutput = FakeAudioOutput.new(),
      recordingScriptHosts = true,
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    game.runtime.fieldTravel:setLastHealSpawn("SPAWN_CHERRYGROVE")
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "field-move input-hold acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function equipTeleport(game)
  local mons = assert(game.runtime.monService, "live mon service required")
  Assert.isTrue(
    mons:giveMon({ species = "CHIKORITA", level = 5, heldItem = "NONE", form = 0, location = 7 }),
    "setup gift must enter the party"
  )
  mons:setMove(0, 0, "TELEPORT")
end

-- Steps until the named application script ends, failing on a script fault.
local function runEntryToEnd(game, scriptId, firstEvent)
  for _ = 1, 900 do
    for index = firstEvent + 1, #game:hostEvents().records do
      local event = game:hostEvents().records[index]
      Assert.isTrue(event.name ~= "script.error", scriptId .. " must not fault: " .. tostring(event.payload.message))
      if event.name == "script.ended" and event.payload.scriptId == scriptId then
        return event.payload
      end
    end
    if game:snapshot().dialogue.waiting or game:snapshot().dialogue.modal then
      game.runtime:pressAction()
      game:step()
      game.runtime:releaseAction()
    else
      game:step()
    end
  end
  local cue = game.runtime.scripts and game.runtime.scripts.fieldMoveCue
  local blocking = cue and cue:blockingRequest()
  local snapshot = game:snapshot()
  local tasks = {}
  for _, task in ipairs(game.runtime.scripts.scheduler:tasks()) do
    local plan = task.state and task.state.plan
    tasks[#tasks + 1] = tostring(task.taskType) .. ":" .. tostring(task.status)
      .. ":" .. tostring(plan and plan.phase)
      .. ":warp=" .. tostring(plan and plan.warpStarted)
      .. ":step=" .. tostring(plan and plan.sequence and plan.sequence.step)
      .. ":destination=" .. tostring(plan and plan.destination and plan.destination.map)
      .. ":departure=" .. tostring(plan and plan.departureSequence ~= nil)
      .. ":arrival=" .. tostring(plan and plan.arrivalSequence ~= nil)
  end
  error(
    scriptId .. " did not end; foreground=" .. tostring(snapshot.foregroundScript)
      .. ", blocking=" .. tostring(blocking and blocking.kind)
      .. ", phase=" .. tostring(blocking and blocking.phase)
      .. ", tick=" .. tostring(snapshot.tick)
      .. ", map=" .. tostring(snapshot.mapSymbol)
      .. ", transition=" .. tostring(snapshot.transition.phase)
      .. ", entry=" .. tostring(snapshot.mapEntryStage)
      .. ", tasks=" .. table.concat(tasks, ","),
    0
  )
end

function T.tests.teleport_departure_ignores_held_directions_until_arrival()
  withGame(function(game)
    equipTeleport(game)
    local player = game.runtime.player
    local startX, startZ = player.fieldX, player.fieldZ
    local events = #game:hostEvents().records
    game.runtime:_admitFieldAction("pokemon.field_move", { move = "teleport", slot = 0 })
    -- Hold east through the departure: the warp sequence spins for ~100
    -- ticks before the white/black cover completes, so 40 held ticks stay
    -- well inside the departure on every version.
    local sawProductionCutIn = false
    game.runtime:press("east")
    for _ = 1, 40 do
      game:step()
      sawProductionCutIn = sawProductionCutIn
        or game.runtime.scripts.fieldMoveCue:cutInPresentation() ~= nil
      local snapshot = game:snapshot()
      Assert.equal(snapshot.player.fieldX, startX, "held input must not step the player during the departure")
      Assert.equal(snapshot.player.fieldZ, startZ, "held input must not step the player during the departure")
      Assert.equal(snapshot.player.motion, "idle", "held input must not turn the player during the departure")
    end
    Assert.isTrue(sawProductionCutIn, "Teleport runs its selected-mon cut-in through the live cue owner")
    game.runtime:release("east")
    local ended = runEntryToEnd(game, "runtime.field_move_entry", events)
    Assert.isTrue(ended.completed, "the entry script settles the arrival after the hold releases")
    Assert.equal(game:snapshot().mapSymbol, "MAP_CHERRYGROVE", "Teleport reaches its configured heal spawn")
  end)
end

return T
