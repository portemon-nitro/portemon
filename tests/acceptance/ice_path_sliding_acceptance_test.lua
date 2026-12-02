-- Production-composed Ice Path sliding (retail ForcedMovement_Ice in
-- src/player_avatar_movement.c): an ordinary step onto ice slides the player
-- on, one fast four-update step per tile, until a wall stops it on the ice or
-- it slides off onto the cave floor. The slide ignores directional input,
-- keeps the player facing its direction with the animation frozen on the
-- standing frame, plays no step sounds, and keeps the field moving so the
-- Start Menu cannot open mid-slide.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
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
    tags = { "field", "audio", "acceptance" },
  },
  tests = {},
}

-- Ice Path 1F: the cave floor at (29, 12) borders an ice row that runs west
-- to the rock at x = 20.
local FLOOR = { fieldX = 29, fieldZ = 12 }
local ICE_STOP_X = 21
local SLIDE_TICKS = 4

local function withGame(fn)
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
    -- The Start Menu opens once the player carries the Bag.
    game:setWorldState({ flag = FieldScriptSymbols.flagsByName.FLAG_GOT_BAG })
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "the sliding acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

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

local function menuPhase(game)
  return game.runtime.applicationHost:status().phase
end

-- Steps until the player commits a new tile, returning that tile's x and the
-- updates it took. Every update presses and releases the Start Menu button,
-- and `distract` is a direction pressed on each update besides.
local function slideTile(game, distract, samples)
  local startX = game:snapshot().player.fieldX
  for ticks = 1, 32 do
    game.runtime:pressMenu()
    local snapshot = game:step(distract and { direction = distract } or nil)
    game.runtime:releaseMenu()
    samples[#samples + 1] = snapshot
    if snapshot.player.fieldX ~= startX then
      return snapshot.player.fieldX, ticks
    end
  end
  error("the slide stalled at x = " .. tostring(startX))
end

local function assertSliding(samples, facing, label)
  for _, snapshot in ipairs(samples) do
    Assert.equal(snapshot.player.facing, facing, label .. ": the slide keeps its facing")
    Assert.equal(snapshot.player.fieldZ, FLOOR.fieldZ, label .. ": the slide ignores directional input")
    Assert.equal(snapshot.playerVisual.pose, "idle", label .. ": the sliding animation is frozen standing")
    Assert.equal(snapshot.playerVisual.poseTick % 8, 0, label .. ": the frozen frame is a standing frame")
  end
end

function T.tests.ice_slides_the_player_to_the_wall_and_back_off_onto_the_floor()
  withGame(function(game)
    local played = recordSounds(game.runtime.audio)

    -- One ordinary step onto the ice; the input is released at once.
    game:move("west")
    game:advanceUntil("the step onto the ice commits", function(snapshot)
      return snapshot.player.fieldX == FLOOR.fieldX - 1
    end, 16)
    local walked = #played

    local samples = {}
    for expectedX = FLOOR.fieldX - 2, ICE_STOP_X, -1 do
      local x, ticks = slideTile(game, "south", samples)
      Assert.equal(x, expectedX, "the slide crosses one tile at a time")
      Assert.equal(ticks, SLIDE_TICKS, "each slid tile is a fast four-update step")
    end
    assertSliding(samples, "west", "westward slide")
    Assert.isTrue(menuPhase(game) ~= FieldApplicationHost.PHASES.menu, "the Start Menu never opens mid-slide")
    for _ = 1, 8 do
      Assert.equal(game:step().player.fieldX, ICE_STOP_X, "the rock stops the slide on the ice")
    end
    Assert.isTrue(
      menuPhase(game) ~= FieldApplicationHost.PHASES.menu,
      "a Start Menu press during forced sliding is discarded after the rock stop"
    )
    Assert.equal(#played, walked, "the slide and its stop play no step or wall sounds")

    -- Stopped on the ice, ordinary input turns, then steps east onto the
    -- next ice tile, and the player slides back off onto the cave floor.
    game.runtime:press("east")
    game:advanceUntil("the stopped player steps east", function(snapshot)
      return snapshot.player.fieldX == ICE_STOP_X + 1
    end, 32)
    game.runtime:release("east")
    samples = {}
    for expectedX = ICE_STOP_X + 2, FLOOR.fieldX do
      local x, ticks = slideTile(game, nil, samples)
      Assert.equal(x, expectedX, "the slide crosses one tile at a time")
      Assert.equal(ticks, SLIDE_TICKS, "each slid tile is a fast four-update step")
    end
    assertSliding(samples, "east", "eastward slide")
    for _ = 1, 8 do
      local snapshot = game:step()
      Assert.equal(snapshot.player.fieldX, FLOOR.fieldX, "the cave floor ends the slide")
      Assert.equal(snapshot.player.motion, "idle", "the cave floor ends the slide")
    end

    game.runtime:pressMenu()
    game:step()
    game.runtime:releaseMenu()
    game:advanceUntil("the settled player opens the Start Menu", function()
      return menuPhase(game) == FieldApplicationHost.PHASES.menu
    end, 120)
  end)
end

return T
