-- Production-composed ladder presentation: the Sprout Tower 1F/2F ladder pair
-- crosses profile 7 ascent and profile 8 descent through the real field
-- runtime, map loader, transition, avatar state, and player visual. The
-- ladder sprite's climb clip runs for the transition, the destination arrives
-- from below or above the floor facing north, and the walking avatar restores
-- only as the destination step-off begins. Stops before GPU rendering.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")

local SPROUT_1F = "MAP_SPROUT_TOWER_1F"
local SPROUT_2F = "MAP_SPROUT_TOWER_2F"

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "audio-catalog:global",
      "audio-bank:702",
      "audio-bank:709",
      "audio-bank:729",
      "map-data:110",
      "map-data:155",
      "map:110",
      "map:155",
      "field-cell:12-0",
      "field-cell:13-0",
    },
    tags = { "field", "transition", "ladder" },
  },
  tests = {},
}

local function freezeAutonomousActors(game)
  local runtime = game.runtime
  for mapId in pairs(runtime.actors.maps) do
    for _, actor in ipairs(runtime.actors:actorsOf(mapId)) do
      runtime.actors:setMovementType(actor.actorId, "stationary")
    end
  end
end

local function withSproutBoot(fn)
  local harness = AcceptanceHarness.new()
  local defaultFactory = harness.gameFactory
  harness.gameFactory = function(versionId, map)
    local game = defaultFactory(versionId, map)
    if map == SPROUT_1F then
      game.location.mapSymbol = SPROUT_1F
      game.location.fieldX = 6
      game.location.fieldZ = 16
      game.location.facing = "north"
    end
    return game
  end
  local versionId = AcceptanceHarness.defaultVersion()
  local game = harness:boot({ versionId = versionId, map = SPROUT_1F, save = "fresh" })
  local ok, err = xpcall(function()
    game:waitForFieldReady()
    freezeAutonomousActors(game)
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "ladder acceptance must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function assertNoFault(game, where)
  Assert.isNil(game.runtime.errorText, "field runtime faulted " .. where .. ": " .. tostring(game.runtime.errorText))
end

local function pressUntilTransition(game, direction, label)
  for _ = 1, 30 do
    if game.runtime.transition.phase ~= "idle" then
      return
    end
    game:move(direction)
  end
  error("no transition started for " .. label, 0)
end

local function assertLadderClipRunning(game, label)
  local runtime = game.runtime
  local ladderSprite = runtime.playerAvatar:spriteIdForState("ladder")
  Assert.equal(runtime.playerAvatar:visualState(), "ladder", label .. " switches the avatar to the ladder state")
  Assert.equal(runtime.playerVisual.spriteId, ladderSprite, label .. " shows the ladder graphic")
  local sawClip = false
  game:advanceUntil(label .. " runs the ladder clip", function()
    local status = runtime.playerVisual:status()
    if runtime.playerAvatar:visualState() == "ladder" and status.pose == "walk" and status.poseTick > 0 then
      sawClip = true
      return true
    end
    return false
  end, 12)
  Assert.isTrue(sawClip, label .. " must run the ladder climb clip")
  return ladderSprite
end

function T.tests.sprout_tower_ladder_ascent_and_descent_play_the_ladder_clip()
  withSproutBoot(function(game)
    local runtime = game.runtime
    local transition = runtime.transition
    local walkingSprite = runtime.playerAvatar:spriteIdForState("walking")

    game:face("north")
    pressUntilTransition(game, "north", "the 1F ladder face")
    Assert.equal(transition.profileId, 7, "the ladder face selects profile 7 ascent")
    assertLadderClipRunning(game, "the ladder ascent")

    game:advanceUntil("the 2F ladder destination commits", function(snapshot)
      return snapshot.mapSymbol == SPROUT_2F
    end, 240)
    local ascentAnchor = assert(transition.destinationAnchorY, "the ladder anchor height is recorded")
    Assert.near(runtime.player.worldY, ascentAnchor - 2, 1e-9, "the 2F arrival starts below the floor")
    Assert.equal(runtime.player.facing, "north", "the ascent arrival faces north before returning")
    Assert.equal(runtime.playerAvatar:visualState(), "ladder", "the ascent arrival keeps the ladder avatar")
    Assert.equal(
      runtime.playerVisual.spriteId,
      runtime.playerAvatar:spriteIdForState("ladder"),
      "the ascent arrival keeps the ladder graphic"
    )

    local placedY = runtime.player.worldY
    game:advanceUntil("the ascent vertical return begins", function()
      return runtime.player.worldY > placedY
    end, 24)
    Assert.isTrue(runtime.player.worldY < ascentAnchor, "the ascent rises continuously toward the anchor")

    local sawRestored = false
    game:advanceUntil("the walking avatar restores before the step-off", function()
      if runtime.playerAvatar:visualState() == "walking" then
        sawRestored = true
        Assert.equal(runtime.playerVisual.spriteId, walkingSprite, "the restored avatar shows the walking graphic")
        Assert.equal(runtime.player.motion, "walking", "the step-off begins with the restored walking avatar")
        Assert.equal(runtime.player.facing, "north", "the ascent step-off faces north")
        return true
      end
      return false
    end, 40)
    Assert.isTrue(sawRestored, "the ascent restores walking after the vertical return")

    game:advanceUntil("the 2F ascent completes", function(snapshot)
      return snapshot.mapSymbol == SPROUT_2F and snapshot.transition.phase == "idle"
    end, 240)
    assertNoFault(game, "after the ladder ascent")
    Assert.equal(runtime.player.fieldX, 6)
    Assert.equal(runtime.player.fieldZ, 15, "the ascent steps north off the ladder anchor")
    Assert.equal(runtime.player.facing, "north")
    Assert.equal(runtime.player.motion, "idle")
    Assert.equal(runtime.playerAvatar:visualState(), "walking")
    Assert.equal(runtime.playerVisual.spriteId, walkingSprite)

    game:face("south")
    for _ = 1, 20 do
      if transition.phase ~= "idle" then
        break
      end
      game:move("south")
      game:advanceUntil("the ladder-down step resolves", function(snapshot)
        return snapshot.player.motion == "idle" or snapshot.transition.phase ~= "idle"
      end, 120)
    end
    Assert.equal(transition.profileId, 8, "the 2F ladder-down warp selects profile 8 descent")
    Assert.equal(runtime.player.facing, "north", "the source descent faces north before sinking")
    assertLadderClipRunning(game, "the ladder descent")

    game:advanceUntil("the 1F ladder destination commits", function(snapshot)
      return snapshot.mapSymbol == SPROUT_1F
    end, 240)
    local descentAnchor = assert(transition.destinationAnchorY, "the descent anchor height is recorded")
    Assert.near(runtime.player.worldY, descentAnchor + 2, 1e-9, "the 1F arrival starts above the floor")
    Assert.equal(runtime.player.facing, "north", "the descent arrival faces north before returning")
    Assert.equal(runtime.playerAvatar:visualState(), "ladder", "the descent arrival keeps the ladder avatar")

    local descentStartY = runtime.player.worldY
    game:advanceUntil("the descent vertical return begins", function()
      return runtime.player.worldY < descentStartY
    end, 24)
    Assert.isTrue(runtime.player.worldY > descentAnchor, "the descent sinks continuously toward the anchor")

    local sawDescendingRestore = false
    game:advanceUntil("the walking avatar restores before the descent step-off", function()
      if runtime.playerAvatar:visualState() == "walking" then
        sawDescendingRestore = true
        Assert.equal(runtime.playerVisual.spriteId, walkingSprite)
        Assert.equal(runtime.player.motion, "walking")
        Assert.equal(runtime.player.facing, "south", "the descent step-off faces south")
        return true
      end
      return false
    end, 40)
    Assert.isTrue(sawDescendingRestore, "the descent restores walking after the vertical return")

    game:advanceUntil("the 1F descent completes", function(snapshot)
      return snapshot.mapSymbol == SPROUT_1F and snapshot.transition.phase == "idle"
    end, 240)
    assertNoFault(game, "after the ladder descent")
    Assert.equal(runtime.player.fieldX, 6)
    Assert.equal(runtime.player.fieldZ, 17, "the descent steps south off the ladder anchor")
    Assert.equal(runtime.player.facing, "south")
    Assert.equal(runtime.player.motion, "idle")
    Assert.equal(runtime.playerAvatar:visualState(), "walking")
    Assert.equal(runtime.playerVisual.spriteId, walkingSprite)
  end)
end

return T
