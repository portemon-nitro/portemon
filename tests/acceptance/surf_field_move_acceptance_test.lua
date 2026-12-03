-- Production-composed Surf journey on New Bark Town: teaching Surf to a
-- non-lead party mon, standing at the shore facing surfable water, and
-- admitting the party-menu Surf through the real field scheduler. The retail
-- common.menu_surf script plays the cut-in, stages the mount, and hops the
-- player onto the water tile with the surfing avatar. Nothing renders.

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
      "map-data:60",
      "map:60",
      "audio-bank:158",
      "audio-bank:702",
      "audio-bank:709",
      "audio-bank:728",
      "audio-bank:734",
      "message-bank:10",
      "message-bank:40",
      "message-bank:211",
    },
    tags = { "field", "field-move", "acceptance" },
  },
  tests = {},
}

local NEW_BARK = "MAP_NEW_BARK"
local SIDES = {
  { facing = "north", dx = 0, dz = -1 },
  { facing = "south", dx = 0, dz = 1 },
  { facing = "west", dx = -1, dz = 0 },
  { facing = "east", dx = 1, dz = 0 },
}

local function withGame(fn)
  local game = AcceptanceHarness.new({
    gameFactory = function(versionId)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = NEW_BARK, fieldX = 10, fieldZ = 10, facing = "south" },
      })
    end,
  }):boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = NEW_BARK,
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

local function shoreTile(game, wanted)
  local map = game.runtime.runtimeMap
  local collision = map.collision
  local function cellAt(fieldX, fieldZ)
    local localX, localZ = FieldCoordinates.fieldToLocal(map, fieldX, fieldZ)
    if not collision:containsLocal(localX, localZ) then
      return nil
    end
    return collision:getLocal(localX, localZ)
  end
  for localZ = 0, 255 do
    for localX = 0, 255 do
      if collision:containsLocal(localX, localZ) then
        local cell = collision:getLocal(localX, localZ)
        if not cell.blocked and not MetatileBehavior.isSurfableWater(cell.behavior) then
          local fieldX, fieldZ = FieldCoordinates.localToField(map, localX, localZ)
          for _, side in ipairs(SIDES) do
            local neighbor = cellAt(fieldX + side.dx, fieldZ + side.dz)
            if neighbor ~= nil and wanted(neighbor.behavior) then
              return fieldX, fieldZ, side.facing
            end
          end
        end
      end
    end
  end
  error("New Bark Town has no matching shore tile", 0)
end

local function stand(game, fieldX, fieldZ, facing)
  game.runtime.player:setScriptPosition({ fieldX = fieldX, fieldZ = fieldZ })
  game:step()
  game:face(facing)
end

local function runScriptToEnd(game, scriptId, firstEvent)
  for _ = 1, 1200 do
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
  error(scriptId .. " did not end", 0)
end

function T.tests.surf_hops_the_player_onto_the_water_tile()
  withGame(function(game)
    local runtime = game.runtime
    local mons = assert(runtime.monService, "live mon service required")
    Assert.isTrue(
      mons:giveMon({ species = "CHIKORITA", level = 5, heldItem = "NONE", form = 0, location = 7 }),
      "setup gift must enter the party"
    )
    Assert.isTrue(
      mons:giveMon({ species = "TOTODILE", level = 5, heldItem = "NONE", form = 0, location = 7 }),
      "the surf user must enter the party"
    )
    local bag = runtime.bagService
    Assert.isTrue(bag:add("HM03", 1), "setup must stock the Surf machine")
    local outcome = PartyActions.new({ mons = mons, bag = bag }):commit({
      kind = "teach_move",
      slot = 1,
      partyRevision = mons:partyRevision(),
      bagRevision = bag:revision(),
      item = "HM03",
    })
    Assert.equal(outcome.kind, "changed", "HM03 must teach Surf, got " .. tostring(outcome.kind))
    PlayerProgression.new(runtime.playerData.profile):awardBadge("fog")
    game:step()
    game:step()

    local fieldX, fieldZ, facing = shoreTile(game, MetatileBehavior.isSurfableWater)
    stand(game, fieldX, fieldZ, facing)
    local waterX, waterZ = fieldX, fieldZ
    if facing == "north" then
      waterZ = waterZ - 1
    elseif facing == "south" then
      waterZ = waterZ + 1
    elseif facing == "west" then
      waterX = waterX - 1
    else
      waterX = waterX + 1
    end

    local events = #game:hostEvents().records
    runtime:_admitFieldAction("pokemon.field_move", {
      move = "surf",
      slot = 1,
      partyRevision = mons:partyRevision(),
    })
    local ended = runScriptToEnd(game, "common.menu_surf", events)
    Assert.isTrue(ended.completed, "the menu Surf script completes")
    local player = game:snapshot().player
    Assert.equal(player.fieldX, waterX, "surf hops the player onto the water tile")
    Assert.equal(player.fieldZ, waterZ, "surf hops the player onto the water tile")
    Assert.equal(runtime.playerAvatar:durableState(), "surfing", "surfing avatar after the hop")
  end)
end

return T
