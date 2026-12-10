-- Production-composed fishing reflection (ReflectionEffect_CalcPosition in
-- src/field/field_reflection.c): on the Violet City shore, facing the river
-- to the south, the player's water reflection follows the fishing sprite.
-- Once the line is half out the south-facing rod pushes the sprite six units
-- toward the camera, and the reflection mirrors that push about 0x1800
-- instead of following it.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = { "field-runtime", "map-data:73", "map:73", "map-data:46", "map:46", "map-data:87", "map:87", "map-data:40", "map-data:34", "map-data:35", "map-data:36", "map-data:44", "map-data:113" },
    tags = { "field", "acceptance" },
  },
  tests = {},
}

-- Violet City: a floor tile with the river directly south of it, in map-local
-- coordinates (the map's field origin is 448, 224).
local SHORE = { fieldX = 35, fieldZ = 9 }

local function withGame(fn)
  local game = AcceptanceHarness.new({
    gameFactory = function(versionId, map)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = map, fieldX = SHORE.fieldX, fieldZ = SHORE.fieldZ, facing = "south" },
      })
    end,
  }):boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = "MAP_VIOLET",
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    game:advanceUntil("field ready for ordinary input", function(snapshot)
      return not snapshot.fieldLocked and not snapshot.dialogue.modal
    end, 480)
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "the acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function placementZ(runtime)
  return runtime.fieldReflections:placementInto({}, runtime.playerVisual.actorId, 1).z
end

function T.tests.the_south_facing_fishing_sprite_mirrors_its_push_in_the_reflection()
  withGame(function(game)
    local runtime = game.runtime
    local player = runtime.player
    Assert.deepEqual({ player.fieldX, player.fieldZ, player.facing }, { 483, 233, "south" })
    local reflection =
      assert(game:snapshot().reflections[runtime.playerVisual.actorId], "the river reflects the player")
    Assert.equal(reflection.kind, "water")
    Assert.near(placementZ(runtime), player.worldZ - 7 / 16, 1e-9, "a walking player's reflection sits 7 units north")

    local bag = runtime.bagService
    Assert.isTrue(bag:add("OLD_ROD", 1) and bag:tryRegister("OLD_ROD"), "the rod registers to a slot")
    local slot = bag:registeredItems()[1] == "OLD_ROD" and 1 or 2
    runtime.input:pressRegisteredSlot(slot, "test")
    game:step()
    runtime.input:releaseRegisteredSlot(slot, "test")
    game:advanceUntil("the line is half out", function()
      return runtime.fishingHost:pose() == "cast" and runtime.playerVisual:status().poseTick >= 8
    end, 60)
    Assert.equal(runtime.playerAvatar:visualState(), "fishing", "the cast shows the fishing sprite")
    Assert.near(
      placementZ(runtime),
      player.worldZ + (1.5 - 6.5 - 7) / 16,
      1e-9,
      "the fishing sprite's reflection mirrors the rod's push"
    )
  end)
end

return T
