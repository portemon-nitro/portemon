-- Production-composed map-object reflections on Ice Path 1F (retail
-- MapObject_CreateReflection / MapObject_UpdateReflection and
-- field_reflection.c): a step onto ice spawns the player's reflection, which
-- survives each step end while the tile south of the player is reflective,
-- disappears at a step end above a non-reflective tile, respawns with the next
-- step onto ice, and ends when the player steps back onto the cave floor. The
-- hero's generated visual carries the reflection geometry the draw uses.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map-data:120",
      "map:120",
      "audio-bank:728",
      "audio-bank:730",
      "audio-bank:750",
    },
    tags = { "field", "acceptance", "reflection" },
  },
  tests = {},
}

-- Ice Path 1F: the cave floor at (29, 12) borders an ice row that runs west
-- to the rock at x = 20. South of the row, (24, 13) is the only tile that
-- reflects nothing; (21, 13) and (28, 13) are ice.
local FLOOR = { fieldX = 29, fieldZ = 12 }
local ICE_STOP_X = 21
local DRY_SOUTH_X = 24
local PLAYER = "field:player"

local function reflection(game)
  return game:snapshot().reflections[PLAYER]
end

function T.tests.the_player_reflection_follows_the_reflective_tiles_south_of_it()
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId, map)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = map, fieldX = FLOOR.fieldX, fieldZ = FLOOR.fieldZ, facing = "west" },
      })
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = "MAP_ICE_PATH_1F",
    save = "fresh",
    fieldOptions = { audioHost = "production", audioOutput = FakeAudioOutput.new() },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    game:advanceUntil("field ready for ordinary input", function(snapshot)
      return not snapshot.fieldLocked and not snapshot.dialogue.modal
    end, 480)
    local runtime = game.runtime
    local visual = assert(runtime.cacheFs:loadLua(FieldActorCache.visualPath(runtime.playerVisual.spriteId)))
    Assert.notNil(visual.render.reflection, "the hero's generated visual casts reflections")
    Assert.isNil(reflection(game), "the cave floor reflects nothing")

    -- The reflection appears as the step onto the ice starts.
    game:move("west")
    local stepping = game:advanceUntil("the step onto the ice starts", function(snapshot)
      return snapshot.player.motion ~= "idle"
    end, 16)
    Assert.equal(stepping.player.fieldX, FLOOR.fieldX, "the step is still in flight")
    local status = assert(stepping.reflections[PLAYER], "a step onto ice spawns the reflection")
    Assert.equal(status.kind, "floor", "ice is a still reflective floor")
    Assert.equal(status.scaleX, 1, "a floor reflection never ripples")
    Assert.isTrue(status.visible)

    -- The slide crosses the row; at each step end the tile south decides.
    -- Above the dry tile the step end destroys the reflection and the next
    -- step onto ice spawns a new one.
    local respawned = false
    game:advanceUntil("the slide stops at the rock", function(snapshot)
      local live = snapshot.reflections[PLAYER]
      if snapshot.player.fieldX > DRY_SOUTH_X then
        Assert.equal(live, status, "the reflection survives step ends above reflective south tiles")
      elseif live ~= nil and live ~= status then
        respawned = true
      end
      return snapshot.player.fieldX == ICE_STOP_X and snapshot.player.motion == "idle"
    end, 160)
    Assert.isTrue(respawned, "the step end above the dry tile ended the reflection and the next step respawned it")
    for _ = 1, 4 do
      Assert.notNil(game:step().reflections[PLAYER], "the stopped player keeps its reflection on the ice")
    end

    -- Drawn below the player: 14 units under its ground, 7 units north.
    local placement = runtime.fieldReflections:placementInto({}, PLAYER, 1)
    local player = game:snapshot().player
    Assert.near(placement.x, player.worldX, 1e-9)
    Assert.near(placement.y, player.worldY - 14 / 16, 1e-9)
    Assert.near(placement.z, player.worldZ - 7 / 16, 1e-9)

    -- Back east: the slide carries the player onto the cave floor, whose
    -- south tile reflects nothing.
    runtime:press("east")
    game:advanceUntil("the stopped player steps east", function(snapshot)
      return snapshot.player.fieldX == ICE_STOP_X + 1
    end, 32)
    runtime:release("east")
    game:advanceUntil("the slide ends on the cave floor", function(snapshot)
      return snapshot.player.fieldX == FLOOR.fieldX and snapshot.player.motion == "idle"
    end, 160)
    Assert.isNil(reflection(game), "the cave floor step end clears the reflection")
    Assert.equal(game:renderAttempts(), 0, "the reflection acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

return T
