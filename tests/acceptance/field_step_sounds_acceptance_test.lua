-- Production-composed player step sounds: holding a direction into a wall
-- bumps in place and thuds (SEQ_SE_DP_WALL_HIT) once per sixteen-update bump
-- without moving the player, and walking plays footsteps through the composed
-- field audio service.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = { "field-runtime", "map-data:7", "map:7", "audio-bank:730", "audio-bank:750" },
    tags = { "field", "audio", "acceptance" },
  },
  tests = {},
}

local DIRECTIONS = { "north", "east", "south", "west" }
local WALL_BUMP_TICKS = 16

local function withGame(fn)
  local game = AcceptanceHarness.new():boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = "MAP_BURNED_TOWER_1F",
    save = "fresh",
    fieldOptions = {
      audioHost = "production",
      audioOutput = FakeAudioOutput.new(),
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    game:advanceUntil("field ready for ordinary input", function(snapshot)
      return not snapshot.fieldLocked and not snapshot.dialogue.modal
    end, 480)
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "step sound acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

-- Records every effect and footstep the composed field audio service starts,
-- passing each through to the real service.
local function recordSounds(audio)
  local played = {}
  local play, playFootstep = audio.play, audio.playFootstep
  audio.play = function(self, sequence, ...)
    played[#played + 1] = sequence
    return play(self, sequence, ...)
  end
  audio.playFootstep = function(self, sequence, fieldBank)
    played[#played + 1] = "footstep:" .. sequence
    return playFootstep(self, sequence, fieldBank)
  end
  return played
end

local function count(list, value)
  local n = 0
  for _, entry in ipairs(list) do
    if entry == value then
      n = n + 1
    end
  end
  return n
end

local function footsteps(list)
  local n = 0
  for _, entry in ipairs(list) do
    if entry:sub(1, 9) == "footstep:" then
      n = n + 1
    end
  end
  return n
end

-- Walk the live field until the player stands next to a permission wall,
-- returning that wall's direction.
local function findWall(game)
  local player = game.runtime.player
  for _ = 1, 24 do
    for _, direction in ipairs(DIRECTIONS) do
      if player:stepDecision(direction).kind == "blocked" then
        return direction
      end
    end
    local moved = false
    for _, direction in ipairs(DIRECTIONS) do
      if player:resolveStep(direction) ~= nil then
        game:face(direction)
        game:move(direction)
        game:advanceUntil("step resolves", function(snapshot)
          return snapshot.player.motion == "idle"
        end, 120)
        moved = true
        break
      end
    end
    assert(moved, "the fixture tile must have a walkable neighbour")
  end
  error("no permission wall within reach of the Burned Tower entry")
end

local function hold(game, direction, ticks)
  game.runtime:press(direction)
  for _ = 1, ticks do
    game:step()
  end
  game.runtime:release(direction)
end

function T.tests.held_walls_thud_per_bump_and_walking_plays_footsteps()
  withGame(function(game)
    local wall = findWall(game)
    game:face(wall)
    local played = recordSounds(game.runtime.audio)
    local before = game:snapshot().player

    hold(game, wall, 2 * WALL_BUMP_TICKS)
    local after = game:snapshot().player
    Assert.equal(after.fieldX, before.fieldX, "the wall holds the player")
    Assert.equal(after.fieldZ, before.fieldZ, "the wall holds the player")
    Assert.equal(count(played, "SEQ_SE_DP_WALL_HIT"), 2, "each sixteen-update bump thuds once")

    for _ = 1, WALL_BUMP_TICKS do
      game:step()
    end
    local start = #played
    local open
    for _, direction in ipairs(DIRECTIONS) do
      if game.runtime.player:resolveStep(direction) ~= nil then
        open = direction
        break
      end
    end
    assert(open, "the wall tile must have an open neighbour")
    game:face(open)
    for _ = 1, 4 do
      if game.runtime.player:resolveStep(open) == nil then
        break
      end
      game:move(open)
      game:advanceUntil("step resolves", function(snapshot)
        return snapshot.player.motion == "idle"
      end, 120)
    end
    local walked = {}
    for index = start + 1, #played do
      walked[#walked + 1] = played[index]
    end
    Assert.isTrue(footsteps(walked) >= 1, "walking plays footsteps: " .. table.concat(walked, ", "))
    Assert.equal(count(walked, "SEQ_SE_DP_WALL_HIT"), 0, "open steps never thud")
  end)
end

return T
