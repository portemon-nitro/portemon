-- A tap-mode user reels the fish in with the touch itself: through the
-- production field runtime, scheduler, fishing task, and the genuine
-- FieldState pointer lane, one deliberate touch tap while the "!" is up
-- raises the same single confirm edge a pad press raises and lands the
-- Pokemon. The lead's 255 friendship makes the follower notice the bite
-- (the "!" pops on the follower) before the tap answers it. Scripted world
-- draws make the encounter hook and the bite exact; nothing renders.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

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
      "audio-bank:702",
      "audio-bank:709",
      "audio-bank:728",
      "message-bank:10",
      "message-bank:40",
    },
    tags = { "field", "acceptance" },
  },
  tests = {},
}

local NEW_BARK = "MAP_NEW_BARK"
local SIDES = {
  { facing = "north", dx = 0, dz = -1 },
  { facing = "south", dx = 0, dz = 1 },
  { facing = "west", dx = -1, dz = 0 },
  { facing = "east", dx = 1, dz = 0 },
}

local function withGame(fn)
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = NEW_BARK, fieldX = 10, fieldZ = 10, facing = "south" },
      })
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = NEW_BARK,
    save = "fresh",
    fieldOptions = {
      audioHost = "production",
      audioOutput = FakeAudioOutput.new(),
      recordingScriptHosts = true,
      screenTopology = ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 640, height = 480 },
        touch = true,
        role = "world",
      }),
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "the acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

-- An open land tile and the facing toward surfable water beside it.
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
              return fieldX, fieldZ, side.facing
            end
          end
        end
      end
    end
  end
  error("New Bark Town has no shore tile", 0)
end

local function stand(game, fieldX, fieldZ, facing)
  game.runtime.player:setScriptPosition({ fieldX = fieldX, fieldZ = fieldZ })
  game:step()
  game:face(facing)
end

-- Replaces the world generator with a scripted one: the listed values are
-- served in order, then a fixed series keeps wild generation deterministic.
local function scriptDraws(game, values)
  local drawn = 0
  local rng = {}
  function rng:nextRaw()
    drawn = drawn + 1
    return values[drawn] or (drawn * 977) % 65536
  end
  function rng:capture()
    return { state = 1, calls = drawn }
  end
  game.runtime.scripts.worldState.rng = rng
end

-- The production FieldState pointer lane over the live runtime input.
local function livePointerLane(game)
  return FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = game.runtime,
    _actorDesiredReady = true,
    presentationResources = {
      shortcutAt = function()
        return nil
      end,
    },
  }, FieldState))
end

function T.tests.a_touch_tap_reels_in_the_fish_the_follower_noticed()
  withGame(function(game)
    local runtime = game.runtime
    local mons = assert(runtime.monService, "live mon service required")
    Assert.isTrue(
      mons:giveMon({ species = "CHIKORITA", level = 5, heldItem = "NONE", form = 0, location = 7 }),
      "setup gift must enter the party"
    )
    local mon = mons:partyMon(0)
    mons:applyFollowerInteractionDeltas(0, 255 - mon.friendship, 0)
    local bag = runtime.bagService
    Assert.isTrue(bag:add("OLD_ROD", 1) and bag:tryRegister("OLD_ROD"), "the rod registers to a slot")
    local slot = bag:registeredItems()[1] == "OLD_ROD" and 1 or 2
    game:step()
    Assert.isTrue(runtime.followingMon:isVisible(), "the lead follows the player")

    local shoreX, shoreZ, shoreFacing = shoreTile(game)
    stand(game, shoreX, shoreZ, shoreFacing)
    scriptDraws(game, { 0 })
    runtime.input:pressRegisteredSlot(slot, "test")
    game:step()
    runtime.input:releaseRegisteredSlot(slot, "test")
    local fishing = runtime.fishingHost
    game:advanceUntil("the line goes out", function()
      return fishing:pose() == "cast"
    end, 30)
    -- A 30-tick bite, then the follower's notice roll inside its 50% band
    -- (255 friendship): the "!" pops on the follower, not the player.
    scriptDraws(game, { 0, 0 })
    game:advanceUntil("the bite raises the mark", function()
      return fishing:notice() ~= nil
    end, 300)
    Assert.isTrue(fishing:notice().onFollower, "the friendly follower notices the bite")

    -- One deliberate touch tap on the game surface answers the bite
    -- exactly like one confirm press: the rod hooks and reels in.
    local lane = livePointerLane(game)
    lane:touchpressed(11, 320, 120)
    game:step()
    lane:touchreleased(11, 320, 120)
    game:advanceUntil("the tap hooks the fish", function()
      return fishing:pose() == "reel"
    end, 120)

    -- Dismiss the landed message with confirm presses until the wild
    -- battle takes over.
    for _ = 1, 900 do
      if runtime.battleCoordinator:hasBattleWork() then
        break
      end
      local dialogue = game:snapshot().dialogue
      if dialogue.waiting or dialogue.modal then
        runtime:pressAction()
        game:step()
        runtime:releaseAction()
      else
        game:step()
      end
    end
    Assert.isTrue(runtime.battleCoordinator:hasBattleWork(), "the tapped-in fish starts the wild battle")
    Assert.isNil(fishing:notice(), "the mark is gone once the rod is stowed")
  end)
end

return T
