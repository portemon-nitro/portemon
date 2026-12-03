-- Production-composed Rock Climb journey in Mt Mortar: teaching Rock Climb to a
-- non-lead party mon, standing before a climb wall, and admitting the
-- party-menu Rock Climb through the real field scheduler. The retail
-- common.menu_rock_climb script plays the cut-in and climbs the player
-- through wall faces with terrain holes onto the top landing. Nothing renders.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
local PartyActions = require("libs.hgss.src.field.PartyActions")
local PlayerProgression = require("libs.hgss.src.save.PlayerProgression")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map-data:250",
      "map:250",
      "audio-bank:158",
      "audio-bank:702",
      "audio-bank:709",
      "audio-bank:728",
      "message-bank:10",
      "message-bank:40",
      "message-bank:211",
    },
    tags = { "field", "field-move", "acceptance" },
  },
  tests = {},
}

local MAP = "MAP_MOUNT_MORTAR_1F_BACK"

local function withGame(fn)
  local game = AcceptanceHarness.new({
    gameFactory = function(versionId)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = MAP, fieldX = 10, fieldZ = 10, facing = "south" },
      })
    end,
  }):boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = MAP,
    save = "fresh",
    fieldOptions = {
      audioHost = "production",
      audioOutput = FakeAudioOutput.new(),
      recordingScriptHosts = true,
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "the acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function climbSpot(game)
  local map = game.runtime.runtimeMap
  local collision = map.collision
  local function cellAt(fieldX, fieldZ)
    local localX, localZ = FieldCoordinates.fieldToLocal(map, fieldX, fieldZ)
    if not collision:containsLocal(localX, localZ) then
      return nil
    end
    return collision:getLocal(localX, localZ)
  end
  for localZ = 0, 127 do
    for localX = 0, 127 do
      if collision:containsLocal(localX, localZ) then
        local cell = collision:getLocal(localX, localZ)
        if cell.behavior == 75 or cell.behavior == 76 then
          local fieldX, fieldZ = FieldCoordinates.localToField(map, localX, localZ)
          local candidates = {
            { sx = fieldX, sz = fieldZ - 1, facing = "south" },
            { sx = fieldX, sz = fieldZ + 1, facing = "north" },
            { sx = fieldX - 1, sz = fieldZ, facing = "east" },
            { sx = fieldX + 1, sz = fieldZ, facing = "west" },
          }
          for _, c in ipairs(candidates) do
            local stand = cellAt(c.sx, c.sz)
            if stand ~= nil and not stand.blocked then
              if MetatileBehavior.isRockClimbInDirection(cell.behavior, c.facing) then
                return c.sx, c.sz, c.facing
              end
            end
          end
        end
      end
    end
  end
  error("no rock climb spot found", 0)
end

local function runScriptToEnd(game, scriptId, firstEvent)
  for _ = 1, 3000 do
    for index = firstEvent + 1, #game:hostEvents().records do
      local event = game:hostEvents().records[index]
      Assert.isTrue(event.name ~= "script.error", scriptId .. " must not fault: " .. tostring(event.payload and event.payload.message))
      if event.name == "script.ended" and event.payload.scriptId == scriptId then
        return event.payload
      end
    end
    if game:snapshot().dialogue.waiting or game:snapshot().dialogue.modal then
      game.runtime:pressAction(game.runtime)
      game:step()
      game.runtime:releaseAction(game.runtime)
    else
      game:step()
    end
  end
  error(scriptId .. " did not end", 0)
end

function T.tests.rock_climb_moves_the_player_onto_the_top_landing()
  withGame(function(game)
    local runtime = game.runtime
    local mons = assert(runtime.monService)
    Assert.isTrue(mons:giveMon({ species = "CHIKORITA", level = 5, heldItem = "NONE", form = 0, location = 7 }))
    Assert.isTrue(mons:giveMon({ species = "GEODUDE", level = 5, heldItem = "NONE", form = 0, location = 7 }))
    local bag = runtime.bagService
    Assert.isTrue(bag:add("HM08", 1), "setup must stock the Rock Climb machine")
    local outcome = PartyActions.new({ mons = mons, bag = bag }):commit({
      kind = "teach_move",
      slot = 1,
      partyRevision = mons:partyRevision(),
      bagRevision = bag:revision(),
      item = "HM08",
    })
    Assert.equal(outcome.kind, "changed", "HM08 must teach Rock Climb, got " .. tostring(outcome.kind))
    PlayerProgression.new(runtime.playerData.profile):awardBadge("earth")
    game:step()
    game:step()

    local sx, sz, facing = climbSpot(game)
    runtime.player:setScriptPosition({ fieldX = sx, fieldZ = sz })
    game:step()
    game:face(facing)
    local before = game:snapshot().player

    local events = #game:hostEvents().records
    runtime:_admitFieldAction("pokemon.field_move", {
      move = "rock_climb",
      slot = 1,
      partyRevision = mons:partyRevision(),
    })
    local ended = runScriptToEnd(game, "common.menu_rock_climb", events)
    Assert.isTrue(ended.completed, "the menu Rock Climb script completes")
    local after = game:snapshot().player
    Assert.isTrue(
      after.fieldX ~= before.fieldX or after.fieldZ ~= before.fieldZ,
      "rock climb must move the player, stayed at " .. before.fieldX .. "," .. before.fieldZ
    )
  end)
end

return T
