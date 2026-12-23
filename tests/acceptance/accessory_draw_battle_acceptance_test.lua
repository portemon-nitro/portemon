-- The Goldenrod Tunnel accessory draw (scr_seq_0094 script_023) through
-- production composition: each exit path of the vendor script (lose
-- roll, win accessory only, win accessory plus backdrop) completes,
-- charges the source price, grants its prizes, and returns control
-- to a responsive field -- the reported post-draw softlock
-- regression. Chance rolls are forced through the world RNG owner
-- the script host reads. (The tunnel's east section is boulder-
-- blocked from the vendor end, so trainer engagement routing is
-- covered by the trainer-engagement suites; here the field returning
-- unlocked and answerable is the softlock contract.)

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map:199",
      "map-data:199",
      "message-bank:117",
      "message-bank:216",
      "message-bank:217",
      "message-bank:218",
    },
    tags = { "field", "script", "fashion", "acceptance" },
  },
  tests = {},
}

local MAP = "MAP_GOLDENROD_TUNNEL_B1F"
local VENDOR_TILE = { fieldX = 1, fieldZ = 51 }

local function boot()
  local game = AcceptanceHarness.new({
    gameFactory = function(versionId)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = MAP, fieldX = 2, fieldZ = 51, facing = "west" },
      })
    end,
  }):boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = MAP,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  game:waitForFieldEntry()
  return game
end

local function settleField(game, label)
  game:advanceUntil(label, function(snapshot)
    return snapshot.foregroundScript == nil and not snapshot.fieldLocked and not snapshot.dialogue.modal
  end, 1200)
end

local function accessoryTotal(game)
  local fashion = assert(game.runtime.fashionCase, "the field runtime owns the Fashion Case")
  local total = 0
  for _, count in ipairs(fashion:capture().counts) do
    total = total + count
  end
  return total
end

local function wallpaperTotal(game)
  local fashion = assert(game.runtime.fashionCase, "the field runtime owns the Fashion Case")
  local total = 0
  for _, owned in ipairs(fashion:capture().wallpapers) do
    if owned then
      total = total + 1
    end
  end
  return total
end

-- Drives the vendor script to its recorded end under the forced
-- chance-roll queue, answering every dialogue/choice along the way.
local function runVendorDraw(game, chanceRolls)
  local queue = {}
  for _, roll in ipairs(chanceRolls) do
    queue[#queue + 1] = roll
  end
  local world = assert(game.runtime.scripts.worldState, "the production world state is required")
  world.rng = {
    nextInt = function(_, maxExclusive)
      if maxExclusive == 101 then
        return table.remove(queue, 1) or 100
      end
      return 0
    end,
  }
  local vendorId = nil
  for actorId, actor in pairs(game:snapshot().actors) do
    if actor.fieldX == VENDOR_TILE.fieldX and actor.fieldZ == VENDOR_TILE.fieldZ then
      vendorId = actorId
    end
  end
  assert(vendorId ~= nil, "the draw vendor is resident beside the spawn")
  game:face("west")
  game:pressAction()
  local scriptId = nil
  for _ = 1, 120 do
    local snapshot = game:snapshot()
    if snapshot.fieldLocked or snapshot.dialogue.modal then
      scriptId = game:interaction().scriptId
      break
    end
    game:step()
  end
  scriptId = assert(scriptId, "the vendor interaction starts its generated script")
  Assert.isTrue(
    tostring(scriptId):find("script_023", 1, true) ~= nil,
    "the vendor runs the accessory draw script, got " .. tostring(scriptId)
  )
  local endedBefore = #game:recordsForScript(scriptId, "script.ended")
  for _ = 1, 12000 do
    local faults = game:recordsForScript(scriptId, "script.error")
    Assert.equal(
      #faults,
      0,
      "the draw script must not fault; got "
        .. tostring(faults[1] and faults[1].payload and faults[1].payload.code)
        .. " "
        .. tostring(faults[1] and faults[1].payload and faults[1].payload.message)
    )
    if #game:recordsForScript(scriptId, "script.ended") > endedBefore then
      break
    end
    if game:snapshot().dialogue.modal or game:contextChoiceStatus() ~= nil then
      game:pressAction()
    else
      game:step()
    end
  end
  settleField(game, "the field returns after the draw")
end

local function assertFieldResponsive(game)
  Assert.isTrue(
    game.runtime.monService:giveMon({ species = "CHIKORITA", level = 30, form = 0, heldItem = "NONE" }),
    "setup party lead after the draw"
  )
  for _ = 1, 10 do
    game:face("east")
    game:move("east")
    game:advanceUntil("the walk step settles", function(snapshot)
      return snapshot.player.motion == "idle"
    end, 240)
  end
  local snapshot = game:snapshot()
  Assert.isTrue(snapshot.player.fieldX > 2, "the field answers movement after the draw")
  Assert.isNil(snapshot.foregroundScript, "no script foreground survives the draw")
  Assert.isFalse(snapshot.fieldLocked, "the field is not locked after the draw")
end

local function runPath(chanceRolls, expectAccessories, expectWallpapers)
  local game = boot()
  local ok, err = xpcall(function()
    runVendorDraw(game, chanceRolls)
    Assert.equal(
      game.runtime.playerData.profile.money,
      2900,
      "the draw charges its source price on every path"
    )
    Assert.isTrue(accessoryTotal(game) >= expectAccessories, "the draw grants its accessory on the win path")
    Assert.isTrue(wallpaperTotal(game) >= expectWallpapers, "the draw grants its backdrop on the double-win path")
    assertFieldResponsive(game)
    Assert.equal(game:renderAttempts(), 0, "the journey stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

function T.tests.lose_roll_completes_and_returns_a_responsive_field()
  -- First roll at most the limit (5) succeeds: the lose branch.
  runPath({ 3 }, 0, 0)
end

function T.tests.win_accessory_only_completes_and_returns_a_responsive_field()
  -- First roll misses, backdrop roll misses its 95 limit.
  runPath({ 50, 100 }, 1, 0)
end

function T.tests.win_accessory_and_backdrop_completes_and_returns_a_responsive_field()
  -- First roll misses, backdrop roll lands under its 95 limit.
  runPath({ 50, 10 }, 1, 1)
end

return T
