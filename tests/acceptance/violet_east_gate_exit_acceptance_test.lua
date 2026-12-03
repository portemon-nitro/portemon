-- Violet's east gate round trip. Entering Violet through the Route 31
-- gatehouse and leaving through the same gate is one continuous
-- production-composed journey: the east door tiles are direction-gated
-- warps on Violet's matrix edge, and the tile beyond them already belongs
-- to Route 31's zone. The exit press must still warp instead of dying on
-- the inferred zone seam.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "audio-bank:700",
      "audio-bank:702",
      "audio-bank:703",
      "audio-bank:706",
      "audio-bank:728",
      "map-data:34",
      "map-data:35",
      "map-data:36",
      "map-data:40",
      "map-data:73",
      "map:73",
      "map-data:97",
      "map:97",
      "map-data:113",
      "message-bank:379",
      "message-bank:556",
      "field-cell:0-295",
      "field-cell:0-296",
      "field-cell:0-297",
      "field-cell:0-298",
      "field-cell:0-299",
      "field-cell:0-342",
      "field-cell:0-343",
      "field-cell:0-344",
      "field-cell:0-345",
      "field-cell:0-346",
      "field-cell:0-389",
      "field-cell:0-390",
      "field-cell:0-391",
      "field-cell:0-392",
      "field-cell:0-393",
      "field-cell:0-436",
      "field-cell:0-437",
      "field-cell:0-438",
      "field-cell:0-439",
      "field-cell:0-440",
      "field-cell:0-483",
      "field-cell:0-484",
      "field-cell:0-485",
      "field-cell:0-486",
      "field-cell:0-487",
    },
    tags = { "field", "transition" },
  },
  tests = {},
}

local VIOLET = "MAP_VIOLET"
local GATE = "MAP_ROUTE_31_VIOLET_GATEHOUSE"

-- Save locations are map-local tiles; snapshots report global field tiles.
-- Violet's origin is (448,224), so local (62,45) is global (510,269): one
-- tile west of the east doors at global (511,269/270).
local STAND_X, STAND_Z = 62, 45
local DOOR_X, DOOR_Z = 511, 269

function T.tests.violet_east_gate_exit_and_return()
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId, map)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = map, fieldX = STAND_X, fieldZ = STAND_Z, facing = "east" },
      })
    end,
  })
  local game = harness:boot({ versionId = AcceptanceHarness.defaultVersion(), map = VIOLET, save = "fresh" })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    game:waitForFieldReady()
    local before = game:snapshot()
    Assert.equal(before.mapSymbol, VIOLET, "the journey starts in Violet City")

    -- The first eastward press steps onto the walkable door tile; the
    -- direction-gated warp only fires on a press while standing on it.
    game:move("east")
    local onDoor = game:advanceUntil("the step onto the door tile resolves", function(snapshot)
      return snapshot.player.motion == "idle"
    end, 240)
    Assert.equal(onDoor.mapSymbol, VIOLET, "stepping onto the door stays in Violet")
    Assert.equal(onDoor.player.fieldX, DOOR_X, "the step lands on the east door tile")
    Assert.equal(onDoor.player.fieldZ, DOOR_Z, "the step lands on the east door tile")

    -- The second eastward press must warp into the gatehouse even though
    -- the tile beyond the door already belongs to Route 31's zone.
    game:move("east")
    game:waitForTransition()
    game:waitForFieldReady()
    Assert.equal(game:snapshot().mapSymbol, GATE, "pressing east on the door exits through the east gate")

    -- The same gate leads back: its west door returns to Violet City.
    game:face("west")
    game:move("west")
    game:waitForTransition()
    game:waitForFieldReady()
    Assert.equal(game:snapshot().mapSymbol, VIOLET, "the west gate door returns to Violet City")

    Assert.equal(game:renderAttempts(), 0, "the gate round trip stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

return T
