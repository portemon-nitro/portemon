-- FieldStepSounds tests freeze the retail player terrain-sound policy
-- (PlayerAvatar_PlayTerrainSounds and the wall bump): the every-other-step
-- footstep toggle, the per-tile footstep table, terrain sounds, and the bump
-- thud with its warp exemption.

local Assert = require("tests.support.Assert")
local FieldStepSounds = require("libs.hgss.src.world.FieldStepSounds")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")

local T = {}

local PUDDLE = 22
local TALL_GRASS = MetatileBehavior.BEHAVIOR.TALL_GRASS
local DOOR = MetatileBehavior.BEHAVIOR.DOOR

-- A 32x32 collision grid at field origin (0, 0); tiles map "x:z" to cells.
local function map(tiles)
  tiles = tiles or {}
  return {
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      getLocal = function(_, x, z)
        local tile = tiles[x .. ":" .. z] or {}
        return {
          behavior = tile.behavior or 0,
          terrainResponseId = tile.terrainResponseId or 0,
          blocked = tile.blocked == true,
        }
      end,
    },
  }
end

local function start(overrides)
  local record = {
    kind = "step",
    direction = "east",
    fieldX = 4,
    fieldZ = 4,
    continuing = false,
    running = false,
    traversal = "walking",
  }
  for key, value in pairs(overrides or {}) do
    record[key] = value
  end
  return record
end

local function sequences(cues)
  local out = {}
  for _, cue in ipairs(cues) do
    out[#out + 1] = cue.sequence
  end
  return out
end

function T.footsteps_play_on_the_first_step_and_then_every_other_continuing_step()
  local sounds = FieldStepSounds.new()
  local field = map()
  local first = sounds:cues(field, start())
  Assert.deepEqual(first, { { sequence = "SEQ_SE_GS_ASHIOTO_A_WALK", footstep = true, fieldBank = false } })
  Assert.deepEqual(sounds:cues(field, start({ fieldX = 5, continuing = true })), {}, "the second step is silent")
  Assert.deepEqual(
    sequences(sounds:cues(field, start({ fieldX = 6, continuing = true }))),
    { "SEQ_SE_GS_ASHIOTO_A_WALK" },
    "the third step sounds again"
  )
  Assert.deepEqual(
    sequences(sounds:cues(field, start({ fieldX = 7, continuing = false }))),
    { "SEQ_SE_GS_ASHIOTO_A_WALK" },
    "a step from a standstill restarts the alternation"
  )
end

function T.the_destination_terrain_response_selects_the_footstep_and_its_bank()
  local field = map({ ["5:4"] = { terrainResponseId = 5 }, ["3:4"] = { terrainResponseId = 7 } })
  Assert.deepEqual(
    FieldStepSounds.new():cues(field, start()),
    { { sequence = "SEQ_SE_GS_ASHIOTO_B", footstep = true, fieldBank = true } },
    "response 5 plays from the field music bank"
  )
  Assert.deepEqual(
    sequences(FieldStepSounds.new():cues(field, start({ direction = "west" }))),
    { "SEQ_SE_GS_ASHIOTO_D_2" },
    "the response belongs to the tile being entered"
  )
  Assert.deepEqual(
    sequences(FieldStepSounds.new():cues(map(), start({ running = true }))),
    { "SEQ_SE_GS_ASHIOTO_A" },
    "running on plain ground uses the run footstep"
  )
  Assert.deepEqual(
    FieldStepSounds.new():cues(map({ ["5:4"] = { terrainResponseId = 16 } }), start()),
    {},
    "a response outside the footstep table is silent"
  )
end

function T.twig_footsteps_sound_on_every_step()
  local sounds = FieldStepSounds.new()
  local field = map({ ["5:4"] = { terrainResponseId = 3 }, ["6:4"] = { terrainResponseId = 3 } })
  Assert.deepEqual(sequences(sounds:cues(field, start())), { "SEQ_SE_GS_EDAPAKI" })
  Assert.deepEqual(sequences(sounds:cues(field, start({ fieldX = 5, continuing = true }))), { "SEQ_SE_GS_EDAPAKI" })
  Assert.deepEqual(
    sounds:cues(field, start({ fieldX = 6, continuing = true })),
    {},
    "leaving the twigs resumes the alternation from the reset"
  )
end

function T.grass_sounds_replace_the_footstep_and_bike_or_surf_steps_have_no_footsteps()
  local field = map({ ["5:4"] = { behavior = TALL_GRASS }, ["4:4"] = { behavior = TALL_GRASS } })
  Assert.deepEqual(
    sequences(FieldStepSounds.new():cues(field, start())),
    { "SEQ_SE_GS_KUSA2" },
    "standing in grass skips the footstep"
  )
  local entering = map({ ["5:4"] = { behavior = TALL_GRASS } })
  Assert.deepEqual(
    sequences(FieldStepSounds.new():cues(entering, start())),
    { "SEQ_SE_GS_KUSA2", "SEQ_SE_GS_ASHIOTO_A_WALK" },
    "entering grass rustles and still steps from the plain tile"
  )
  Assert.deepEqual(
    sequences(FieldStepSounds.new():cues(entering, start({ traversal = "cycling" }))),
    { "SEQ_SE_GS_KUSA2" },
    "a bike rustles grass without footsteps"
  )
  Assert.deepEqual(FieldStepSounds.new():cues(map(), start({ traversal = "surfing" })), {})
  Assert.deepEqual(
    sequences(FieldStepSounds.new():cues(map({ ["4:4"] = { behavior = PUDDLE } }), start())),
    { "SEQ_SE_DP_FOOT3_0" },
    "a puddle splashes instead of a footstep"
  )
end

function T.a_wall_bump_thuds_unless_the_wall_is_a_warp()
  local wall = map({ ["5:4"] = { blocked = true, behavior = TALL_GRASS } })
  Assert.deepEqual(
    sequences(FieldStepSounds.new():cues(wall, start({ kind = "bump" }))),
    { "SEQ_SE_DP_WALL_HIT", "SEQ_SE_GS_ASHIOTO_A_WALK" },
    "a bump thuds, never rustles, and steps in place"
  )
  local door = map({ ["5:4"] = { blocked = true, behavior = DOOR } })
  Assert.deepEqual(
    sequences(FieldStepSounds.new():cues(door, start({ kind = "bump" }))),
    { "SEQ_SE_GS_ASHIOTO_A_WALK" },
    "a blocked door does not thud"
  )
  local mat = map({
    ["4:4"] = { behavior = MetatileBehavior.BEHAVIOR.WARP_ENTRANCE_EAST },
    ["5:4"] = { blocked = true },
  })
  Assert.deepEqual(
    sequences(FieldStepSounds.new():cues(mat, start({ kind = "bump" }))),
    { "SEQ_SE_GS_ASHIOTO_A_WALK" },
    "a blocked warp entrance does not thud"
  )
  local occupied = map({ ["4:4"] = { behavior = MetatileBehavior.BEHAVIOR.WARP_ENTRANCE_EAST } })
  Assert.deepEqual(
    sequences(FieldStepSounds.new():cues(occupied, start({ kind = "bump", traversal = "cycling" }))),
    { "SEQ_SE_DP_WALL_HIT" },
    "an object in the way thuds even beside a warp"
  )
end

function T.a_turn_primes_the_toggle_so_the_next_step_still_sounds()
  local sounds = FieldStepSounds.new()
  local field = map({ ["5:4"] = { behavior = TALL_GRASS }, ["4:4"] = { behavior = TALL_GRASS } })
  Assert.deepEqual(sounds:cues(field, start({ kind = "turn" })), {})
  Assert.deepEqual(sequences(sounds:cues(map(), start({ continuing = true }))), { "SEQ_SE_GS_ASHIOTO_A_WALK" })
end

return { tests = T }
