-- The Viridian Gym slide arrows (src/field/gymmick/viridian.c): stepping
-- onto a slide tile flashes the direction's arrow model at the player, in
-- the source's three-manager ring, until its one-shot animation ends.

local Assert = require("tests.support.Assert")
local ViridianGym = require("libs.hgss.src.field.gymmick.ViridianGym")

local T = {}

local TILE = { EAST = 64, WEST = 65, NORTH = 66, SOUTH = 67 }

local function newArrowHandle()
  local handle = { started = 0, updates = 0, disposals = 0, finished = false }
  function handle:start()
    self.started = self.started + 1
  end
  function handle:updateFixed()
    self.updates = self.updates + 1
  end
  function handle:isFinished()
    return self.finished
  end
  function handle:dispose()
    self.disposals = self.disposals + 1
  end
  return handle
end

local function newLeaf()
  local arrows = {}
  local leaf = ViridianGym.new({
    playerOf = function()
      return { worldX = 3.5, worldY = 1, worldZ = 4.5 }
    end,
    modelFactory = function(slot)
      local handle = newArrowHandle()
      arrows[#arrows + 1] = { slot = slot, handle = handle }
      return handle
    end,
  })
  return leaf, arrows
end

function T.each_slide_direction_flashes_its_source_state_at_the_player()
  local leaf, arrows = newLeaf()
  leaf:handleTileAction(TILE.EAST)
  Assert.equal(#arrows, 1, "one arrow model is claimed")
  Assert.equal(arrows[1].slot, 2, "east flashes the source's second anim state")
  Assert.equal(arrows[1].handle.started, 1, "the arrow animation starts")
  local parts = leaf:presentation()
  Assert.equal(#parts, 1)
  Assert.equal(parts[1].model, arrows[1].handle)
  Assert.equal(parts[1].x, 3.5, "the arrow stands at the player")
  Assert.equal(parts[1].y, 1)
  Assert.equal(parts[1].z, 4.5)

  local leaf2, arrows2 = newLeaf()
  leaf2:handleTileAction(TILE.WEST)
  leaf2:updateFixed()
  leaf2:handleTileAction(TILE.SOUTH)
  leaf2:updateFixed()
  leaf2:handleTileAction(TILE.NORTH)
  Assert.deepEqual(
    { arrows2[1].slot, arrows2[2].slot, arrows2[3].slot },
    { 0, 1, 3 },
    "west, south and north select their source states"
  )
end

function T.a_finished_arrow_frees_its_manager_for_the_next_tile()
  local leaf, arrows = newLeaf()
  leaf:handleTileAction(TILE.EAST)
  leaf:handleTileAction(TILE.EAST)
  leaf:handleTileAction(TILE.EAST)
  Assert.equal(#arrows, 3, "the ring claims one manager per slide tile")
  leaf:handleTileAction(TILE.EAST)
  Assert.equal(#arrows, 3, "a fourth flash on a full ring is skipped, never stacked")
  arrows[1].handle.finished = true
  leaf:updateFixed()
  Assert.equal(arrows[1].handle.disposals, 1, "the finished arrow releases its model")
  Assert.equal(#leaf:presentation(), 2, "the finished arrow leaves the presentation")
  leaf:handleTileAction(TILE.WEST)
  Assert.equal(#arrows, 4, "the freed manager flashes again")
end

function T.a_non_slide_tile_flashes_nothing()
  local leaf, arrows = newLeaf()
  leaf:handleTileAction(0)
  leaf:handleTileAction(77)
  Assert.equal(#arrows, 0)
  Assert.deepEqual(leaf:presentation(), {})
end

function T.dispose_releases_every_running_arrow_once()
  local leaf, arrows = newLeaf()
  leaf:handleTileAction(TILE.EAST)
  leaf:handleTileAction(TILE.NORTH)
  leaf:dispose()
  leaf:dispose()
  Assert.equal(arrows[1].handle.disposals, 1)
  Assert.equal(arrows[2].handle.disposals, 1)
end


return { tests = T }
