-- Production-composed ice block push (retail FieldSystem_TryPushIceBlock and
-- Task_PushIceBlock in src/field_misc_events.c) on Seafoam Islands B3F: a
-- slide that runs into an ice block stops on the ice and pushes the block,
-- which slides one walked tile per nine updates to its hit and slide sounds
-- while the field holds the player. A block that meets another block merges
-- with it: both turn north to the merge sound, and a merged block is never
-- pushed again.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = { "field-runtime", "map-data:455", "map:455", "audio-bank:728" },
    tags = { "field", "audio", "acceptance" },
  },
  tests = {},
}

-- Seafoam Islands B3F row 12: cave floor at x = 9, ice from x = 10, an ice
-- block at x = 12 and another at x = 15.
local FLOOR = { fieldX = 9, fieldZ = 12 }
local PUSHED = { fieldX = 12, fieldZ = 12 }
local MERGE_PARTNER = { fieldX = 15, fieldZ = 12 }
local TICKS_PER_TILE = 9

local function withGame(fn)
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId, map)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = map, fieldX = FLOOR.fieldX, fieldZ = FLOOR.fieldZ, facing = "east" },
      })
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = "MAP_SEAFOAM_ISLANDS_B3F",
    save = "fresh",
    fieldOptions = { audioHost = "production", audioOutput = FakeAudioOutput.new() },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    game:advanceUntil("field ready for ordinary input", function(snapshot)
      return not snapshot.fieldLocked and not snapshot.dialogue.modal
    end, 480)
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "the ice block acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function recordSounds(audio)
  local played = {}
  local play, stop = audio.play, audio.stop
  audio.play = function(self, sequence, ...)
    played[#played + 1] = sequence
    return play(self, sequence, ...)
  end
  audio.stop = function(self, sequence, ...)
    played[#played + 1] = "stop:" .. tostring(sequence)
    return stop(self, sequence, ...)
  end
  return played
end

local function actorAt(snapshot, tile)
  for actorId, actor in pairs(snapshot.actors) do
    if actor.fieldX == tile.fieldX and actor.fieldZ == tile.fieldZ then
      return actorId, actor
    end
  end
  error("no actor at " .. tile.fieldX .. ":" .. tile.fieldZ)
end

local function hyoukai(played)
  local out = {}
  for _, entry in ipairs(played) do
    if entry:find("HYOUKAI", 1, true) then
      out[#out + 1] = entry
    end
  end
  return out
end

function T.tests.a_slide_pushes_the_ice_block_into_its_neighbour_and_merges_them()
  withGame(function(game)
    local start = game:snapshot()
    local blockId, block = actorAt(start, PUSHED)
    local partnerId, partner = actorAt(start, MERGE_PARTNER)
    Assert.equal(block.facing, "south", "an unmerged block faces south")
    Assert.equal(partner.facing, "south", "an unmerged block faces south")
    local played = recordSounds(game.runtime.audio)

    game:move("east")
    game:advanceUntil("the slide stops against the block", function(snapshot)
      return snapshot.player.fieldX == PUSHED.fieldX - 1 and snapshot.foregroundScript ~= nil
    end, 64)

    -- The block walks one tile per nine updates while held input never
    -- moves the stopped player.
    local commits, ticks, lastX = {}, 0, PUSHED.fieldX
    while #commits < 2 do
      local snapshot = game:step({ direction = "west" })
      ticks = ticks + 1
      Assert.equal(snapshot.player.fieldX, PUSHED.fieldX - 1, "the push holds the player")
      local x = snapshot.actors[blockId].fieldX
      if x ~= lastX then
        commits[#commits + 1] = ticks
        lastX = x
      end
      assert(ticks < 64, "the pushed block stalled")
    end
    Assert.equal(commits[2] - commits[1], TICKS_PER_TILE, "each slid tile takes nine updates")
    game:advanceUntil("the push releases the field", function(snapshot)
      return snapshot.foregroundScript == nil
    end, 64)

    local after = game:snapshot()
    Assert.equal(after.actors[blockId].fieldX, MERGE_PARTNER.fieldX - 1, "the block stops against its neighbour")
    Assert.equal(after.actors[blockId].facing, "north", "the merged block turns north")
    Assert.equal(after.actors[partnerId].facing, "north", "its neighbour turns north with it")
    Assert.equal(after.actors[partnerId].fieldX, MERGE_PARTNER.fieldX, "the neighbour stays put")
    Assert.deepEqual(hyoukai(played), {
      "SEQ_SE_GS_HYOUKAI_HIT",
      "SEQ_SE_GS_HYOUKAI_SUBERU",
      "SEQ_SE_GS_HYOUKAI_KETUGOU",
      "stop:SEQ_SE_GS_HYOUKAI_SUBERU",
    }, "hit, slide, merge, then the slide sound stops")
    Assert.equal(after.player.fieldX, PUSHED.fieldX - 1, "the player stays stopped on the ice")
  end)
end

return T
