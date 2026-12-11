-- The Fuchsia Gym invisible-wall table (src/field/gymmick/fuchsia.c): the
-- sixty source wall tiles and the bump verdict each one answers. The walls
-- themselves are the map's own collision; this table only decides which
-- sound a bump against them plays.

local Assert = require("tests.support.Assert")
local FieldGrid = require("libs.hgss.src.world.FieldGrid")
local FuchsiaGym = require("libs.hgss.src.field.gymmick.FuchsiaGym")

local T = {}

function T.the_wall_table_names_the_source_walls_and_answers_their_bumps()
  Assert.equal(FuchsiaGym.wallIdAt(4, 4), 0, "the first source wall")
  Assert.equal(FuchsiaGym.wallIdAt(11, 20), 59, "the last source wall")
  Assert.equal(FuchsiaGym.wallIdAt(7, 13), 32, "a middle source wall")
  Assert.equal(FuchsiaGym.wallIdAt(1, 7), 10)
  Assert.equal(FuchsiaGym.wallIdAt(10, 12), 28)
  Assert.isNil(FuchsiaGym.wallIdAt(0, 0), "open floor carries no wall")
  Assert.isNil(FuchsiaGym.wallIdAt(5, 5), "a gap between walls carries no wall")
  Assert.isNil(FuchsiaGym.wallIdAt(12, 20), "past the last wall carries no wall")
  Assert.equal(
    FuchsiaGym.bumpSequence(4, 4),
    "SEQ_SE_GS_TOUMEINAKABEHIT",
    "bumping a wall tile plays the invisible-wall hit"
  )
  Assert.equal(FuchsiaGym.bumpSequence(11, 20), "SEQ_SE_GS_TOUMEINAKABEHIT")
  Assert.equal(
    FuchsiaGym.bumpSequence(0, 0),
    "SEQ_SE_DP_WALL_HIT",
    "bumping ordinary collision keeps the wall thud"
  )
end

local function newWallHandle()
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
  local handles = {}
  local leaf = FuchsiaGym.new({
    geometry = {
      floorWorldY = function()
        return 2
      end,
    },
    modelFactory = function(modelId)
      local handle = newWallHandle()
      handles[#handles + 1] = { modelId = modelId, handle = handle }
      return handle
    end,
    runtimeMap = {
      coordinateOrigin = { x = 0, z = 0 },
      collision = {
        containsLocal = function()
          return true
        end,
      },
    },
  })
  return leaf, handles
end

function T.a_wall_bump_starts_its_animation_and_suppresses_repeats_until_it_finishes()
  local leaf, handles = newLeaf()
  Assert.equal(leaf:bump(4, 4), "SEQ_SE_GS_TOUMEINAKABEHIT")
  Assert.equal(#handles, 1, "one wall model is claimed")
  Assert.equal(handles[1].modelId, 0, "wall 0 presents model 0")
  Assert.equal(handles[1].handle.started, 1, "the bump animation starts")
  Assert.isNil(leaf:bump(4, 4), "bumping the same wall while its animation plays is silent")
  leaf:updateFixed()
  Assert.equal(handles[1].handle.updates, 1, "the animation clock advances once per fixed tick")
  Assert.isNil(leaf:bump(4, 4), "still playing, still silent")
  handles[1].handle.finished = true
  leaf:updateFixed()
  Assert.equal(handles[1].handle.disposals, 1, "a finished animation releases its model")
  Assert.equal(leaf:bump(4, 4), "SEQ_SE_GS_TOUMEINAKABEHIT", "the wall answers again once its flash ended")
end

function T.starting_a_wall_animation_kills_its_neighbours()
  local leaf, handles = newLeaf()
  leaf:bump(4, 4)
  leaf:bump(5, 4)
  Assert.equal(handles[1].handle.disposals, 1, "wall 1 starting kills wall 0's animation (source neighbours)")
  Assert.equal(leaf:bump(4, 4), "SEQ_SE_GS_TOUMEINAKABEHIT", "the killed wall answers again")
end

function T.a_non_wall_bump_never_claims_a_model()
  local leaf, handles = newLeaf()
  Assert.equal(leaf:bump(0, 0), "SEQ_SE_DP_WALL_HIT")
  Assert.equal(#handles, 0, "ordinary collision starts no animation")
end

function T.the_presentation_places_the_flash_on_its_wall_tile()
  local leaf, handles = newLeaf()
  leaf:bump(8, 5)
  local parts = leaf:presentation()
  Assert.equal(handles[1].modelId, 0, "wall 6 presents model 0")
  Assert.equal(#parts, 1)
  Assert.equal(parts[1].model, handles[1].handle)
  local centerX, centerZ = FieldGrid.tileCenterToWorld(8, 5)
  Assert.equal(parts[1].x, centerX - 1, "the flash stands at the wall tile centre plus its source offset")
  Assert.equal(parts[1].y, 2, "at the tile floor height")
  Assert.equal(parts[1].z, centerZ)
end

function T.dispose_releases_every_running_flash_once()
  local leaf, handles = newLeaf()
  leaf:bump(4, 4)
  leaf:bump(11, 20)
  leaf:dispose()
  leaf:dispose()
  Assert.equal(handles[1].handle.disposals, 1)
  Assert.equal(handles[2].handle.disposals, 1)
end

-- The source ring claims only its pointed slot: when that slot is busy the
-- bump still answers its sound, but no flash starts and no neighbour
-- animation is killed.
function T.a_busy_pointed_ring_slot_answers_the_sound_without_killing_neighbours()
  local leaf, handles = newLeaf()
  leaf:bump(4, 4) -- wall 0 claims slot 1
  leaf:bump(1, 7) -- wall 10 claims slot 2
  leaf:bump(11, 4) -- wall 4 claims slot 3; the ring points back at slot 1
  Assert.equal(#handles, 3)
  -- Wall 11's neighbours are {10, 11}: bumping it while slot 1 is busy
  -- must not kill wall 10's flash.
  Assert.equal(leaf:bump(2, 7), "SEQ_SE_GS_TOUMEINAKABEHIT", "the bump sound still plays on a busy pointed slot")
  Assert.equal(#handles, 3, "no flash starts on a busy pointed slot")
  Assert.equal(handles[2].handle.disposals, 0, "no neighbour is killed on a busy pointed slot")
  -- Once the pointed slot frees, the same bump kills its neighbours and flashes.
  handles[1].handle.finished = true
  leaf:updateFixed()
  Assert.equal(leaf:bump(2, 7), "SEQ_SE_GS_TOUMEINAKABEHIT")
  Assert.equal(#handles, 4, "the freed pointed slot flashes")
  Assert.equal(handles[2].handle.disposals, 1, "starting the flash kills the neighbour animation")
end

-- Spot records beyond the generic ring: wall 24 presents model 0 at
-- xOffset -1, and wall 43's neighbours are {41, 45} -- starting it kills
-- wall 45's flash and leaves wall 42's alone.
function T.wall_24_and_wall_43_carry_their_source_records()
  local leaf, handles = newLeaf()
  leaf:bump(6, 10)
  Assert.equal(handles[1].modelId, 0, "wall 24 presents model 0")
  local parts = leaf:presentation()
  local centerX = FieldGrid.tileCenterToWorld(6, 10)
  Assert.equal(parts[1].x, centerX - 1, "wall 24 stands at its source x offset")

  local leaf2, handles2 = newLeaf()
  leaf2:bump(4, 18) -- wall 45
  leaf2:bump(5, 17) -- wall 43
  Assert.equal(handles2[1].handle.disposals, 1, "wall 43 kills wall 45, its source neighbour")
  local leaf3, handles3 = newLeaf()
  leaf3:bump(4, 17) -- wall 42
  leaf3:bump(5, 17) -- wall 43
  Assert.equal(handles3[1].handle.disposals, 0, "wall 43 does not kill wall 42")
end

-- The source copies the player's position vector into the flash and then
-- overwrites x/z with the wall tile: the flash height is the player's.
function T.the_flash_height_is_the_players_when_a_player_source_exists()
  local handles = {}
  local leaf = FuchsiaGym.new({
    geometry = {
      floorWorldY = function()
        return 2
      end,
    },
    playerOf = function()
      return { worldX = 0, worldY = 7, worldZ = 0 }
    end,
    modelFactory = function(modelId)
      local handle = newWallHandle()
      handles[#handles + 1] = { modelId = modelId, handle = handle }
      return handle
    end,
    runtimeMap = {
      coordinateOrigin = { x = 0, z = 0 },
      collision = {
        containsLocal = function()
          return true
        end,
      },
    },
  })
  leaf:bump(4, 4)
  Assert.equal(leaf:presentation()[1].y, 7, "the flash stands at the player's height")
end

return { tests = T }
