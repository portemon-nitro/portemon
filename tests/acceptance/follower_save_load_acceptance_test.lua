-- Save/continue beside water: a restored party lead must recreate on the
-- player's committed land tile hidden until its first trail step, never on
-- the surfable water tile behind a player facing away from the shore. Real
-- ROM-derived New Bark map data, the live field runtime, and the real mon
-- service stay in the path; only the harness save namespace and render trap
-- wrap host boundaries.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map-data:60",
      "map:60",
      "map-data:33",
      "map:33",
      "map-data:31",
      "map:31",
      "map-data:47",
      "map:47",
      "map-data:48",
      "map:48",
    },
    tags = { "field", "following-mon", "save" },
  },
  tests = {},
}

local NEW_BARK = "MAP_NEW_BARK"
local SIDES = {
  { facing = "north", dx = 0, dz = -1, opposite = "south" },
  { facing = "south", dx = 0, dz = 1, opposite = "north" },
  { facing = "west", dx = -1, dz = 0, opposite = "east" },
  { facing = "east", dx = 1, dz = 0, opposite = "west" },
}

local function withGame(fn)
  local harness = AcceptanceHarness.new()
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = NEW_BARK,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "follower save/load acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function shoreTile(game)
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
            if neighbor ~= nil and MetatileBehavior.isSurfableWater(neighbor.behavior) then
              local land = cellAt(fieldX - side.dx, fieldZ - side.dz)
              if land ~= nil and not land.blocked and not MetatileBehavior.isSurfableWater(land.behavior) then
                return {
                  fieldX = fieldX,
                  fieldZ = fieldZ,
                  towardWater = side.facing,
                  awayFromWater = side.opposite,
                  waterX = fieldX + side.dx,
                  waterZ = fieldZ + side.dz,
                }
              end
            end
          end
        end
      end
    end
  end
  error("New Bark Town has no usable shore tile", 0)
end

function T.tests.restored_follower_recreates_on_the_player_tile_not_the_water_behind()
  withGame(function(game)
    local runtime = game.runtime
    local shore = shoreTile(game)
    runtime.player:setScriptPosition({ fieldX = shore.fieldX, fieldZ = shore.fieldZ })
    game:face(shore.towardWater)
    Assert.equal(game:snapshot().player.fieldZ, shore.fieldZ, "setup stands the player on the shore tile")

    Assert.isTrue(
      runtime.monService:giveMon({ species = "CHIKORITA", level = 5, form = 0 }),
      "setup gift must enter the party"
    )
    game:advanceUntil("follower installation after party gift", function()
      return runtime.actors:partnerId() ~= nil
    end, 120)
    local id = assert(runtime.actors:partnerId(), "the gifted lead installs one partner actor")

    game:face(shore.awayFromWater)
    game:step()
    Assert.isNil(runtime.errorText, "the field stays healthy before saving")

    game:save()
    game:restart()
    game:waitForFieldEntry()
    runtime = game.runtime
    game:advanceUntil("restored partner installation", function()
      return runtime.actors:partnerId() ~= nil
    end, 120)
    Assert.isNil(runtime.errorText, "the continued field stays healthy")
    Assert.equal(
      game:snapshot().player.facing,
      shore.awayFromWater,
      "Continue restores the saved facing away from water"
    )
    id = assert(runtime.actors:partnerId(), "Continue reconstructs the party partner")
    local actor = assert(runtime.actors:getById(id), "the reconstructed partner is a live actor")
    local position = actor:getFieldPosition()
    Assert.equal(position.fieldX, shore.fieldX, "the restored partner stands on the player column")
    Assert.equal(position.fieldZ, shore.fieldZ, "the restored partner stands on the player row")
    Assert.isTrue(
      position.fieldX ~= shore.waterX or position.fieldZ ~= shore.waterZ,
      "the restored partner is never placed on the water tile behind the player"
    )
    Assert.isFalse(actor:isVisible(), "the restored partner stays hidden until its first trail step")

    game:move(shore.awayFromWater)
    game:advanceUntil("the post-continue step resolves", function(snapshot)
      return snapshot.player.motion == "idle"
    end, 120)
    Assert.isNil(game.runtime.errorText, "the continued field stays healthy after stepping")
    actor = assert(game.runtime.actors:getById(id), "the partner survives its first continued step")
    Assert.isTrue(actor:isVisible(), "the first continued step reveals the restored partner")
    Assert.equal(actor:getFieldPosition().fieldX, shore.fieldX, "the revealed partner rests on the shore column")
    Assert.equal(actor:getFieldPosition().fieldZ, shore.fieldZ, "the revealed partner rests on the shore row")
  end)
end

return T
