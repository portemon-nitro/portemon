-- Production-composed surfing reflection on the Violet City river. The
-- surf bob moves the player's draw offset (SurfMountEffect_Update), never the
-- facing vector ReflectionEffect_CalcPosition reads, so the surfing player's
-- water reflection stays put on the river. The hop off the water is a jump
-- (Task_StopSurfing's movement 0x34), whose height lives in the facing
-- vector: the reflection hides for the hop and stays at ground level, then
-- shows again on the shore, whose south tile is still the river.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local SurfaceResolver = require("libs.hgss.src.world.SurfaceResolver")
local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map-data:73",
      "map:73",
      "map-data:46",
      "map:46",
      "map-data:87",
      "map:87",
      "audio-bank:706",
      "audio-bank:708",
    },
    tags = { "field", "acceptance" },
  },
  tests = {},
}

-- Violet City in map-local coordinates (field origin 448, 224): a river tile
-- with the shore directly north of it.
local RIVER = { fieldX = 35, fieldZ = 10 }
local WATER_DEPTH = 20 / 16

local function withGame(fn)
  local game = AcceptanceHarness.new({
    gameFactory = function(versionId, map)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = map, fieldX = RIVER.fieldX, fieldZ = RIVER.fieldZ, facing = "north" },
      })
    end,
  }):boot({ versionId = AcceptanceHarness.defaultVersion(), map = "MAP_VIOLET", save = "fresh" })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    game:advanceUntil("field ready for ordinary input", function(snapshot)
      return not snapshot.fieldLocked and not snapshot.dialogue.modal
    end, 480)
    -- The player starts on the river already surfing, as a script's avatar
    -- change would leave it.
    game.runtime.playerAvatar:queueTransition("surfing")
    game.runtime:applyAvatarTransitions()
    game:step()
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "the acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function reflectionOf(game)
  local runtime = game.runtime
  return game:snapshot().reflections[runtime.playerVisual.actorId],
    runtime.fieldReflections:placementInto({}, runtime.playerVisual.actorId, 1)
end

function T.tests.the_surfing_reflection_ignores_the_bob_and_hides_for_the_hop_ashore()
  withGame(function(game)
    local runtime = game.runtime
    local player = runtime.player
    Assert.equal(runtime.playerAvatar:durableState(), "surfing")
    Assert.deepEqual({ player.fieldX, player.fieldZ }, { 483, 234 })

    -- The bob moves the drawn rider every few updates; the reflection holds.
    local status, placement = reflectionOf(game)
    Assert.equal(assert(status, "the river reflects the surfing player").kind, "water")
    local restingY = placement.y
    Assert.near(restingY, player.worldY - WATER_DEPTH, 1e-9, "the reflection sits at the water depth")
    for _ = 1, 12 do
      game:step()
      status, placement = reflectionOf(game)
      Assert.isTrue(status.visible, "the bob never hides the reflection")
      Assert.near(placement.y, restingY, 1e-9, "the bob never moves the reflection")
    end

    game.runtime:press("north")
    local hidden, lifted = 0, 0
    for _ = 1, 120 do
      game:step()
      if player:jumpLift() > 0 then
        lifted = lifted + 1
        status, placement = reflectionOf(game)
        Assert.isFalse(status.visible, "the hop hides the reflection")
        -- The source re-snaps the reflection against the terrain at the
        -- interpolated position using the ground-interpolated height; the
        -- arc lift only contributes its 1/6 facing-vector term. A tie between
        -- equally near surfaces keeps the ground-interpolated height.
        local groundInterpolated = player.worldY - player:jumpLift()
        local sampleOk, sample = pcall(function()
          return SurfaceResolver.new(assert(runtime.session.currentMap.terrain, "the river map has terrain")):resolve({
            localX = player.worldX + 15.5,
            localZ = player.worldZ + 15.5,
            currentY = groundInterpolated,
            currentSurfaceId = player.surfaceId,
          })
        end)
        local ground
        if sampleOk then
          ground = sample.worldY
        elseif Errors.is(sample) and sample.code == FieldErrors.TERRAIN_SURFACE_NOT_FOUND then
          ground = 0
        else
          Assert.isTrue(
            Errors.is(sample) and sample.code == FieldErrors.TERRAIN_SURFACE_AMBIGUOUS,
            "the hop terrain query reports a known terrain verdict"
          )
          ground = groundInterpolated
        end
        Assert.near(
          placement.y,
          ground - WATER_DEPTH - player:jumpLift() / 6,
          1e-9,
          "the hop leaves it at ground level"
        )
        hidden = hidden + 1
      end
      if player.fieldZ == 233 and player.motion == "idle" and runtime.playerAvatar:durableState() == "walking" then
        break
      end
    end
    game.runtime:release("north")
    Assert.isTrue(lifted > 0, "the disembark hops")
    Assert.equal(hidden, lifted)
    Assert.equal(runtime.playerAvatar:durableState(), "walking", "the hop lands on the shore")
    game:step()
    status = reflectionOf(game)
    Assert.isTrue(assert(status, "the river south of the shore keeps the reflection").visible)
  end)
end

return T
