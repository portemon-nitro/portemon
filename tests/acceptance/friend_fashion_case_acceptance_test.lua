-- Production-composed Goldenrod Tunnel 1F friend scene: the map's own
-- generated frame-table script (scr_seq member 0093 script 002) runs once,
-- gives the Fashion Case and source accessories/backdrops, records the
-- one-time story gate, and releases the field without restarting.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = { "field-runtime", "map:118", "map-data:118", "message-bank:116" },
    tags = { "field", "script", "fashion" },
  },
  tests = {},
}

local MAP = "MAP_GOLDENROD_TUNNEL_1F"
local SCRIPT_ID = "vanilla.hgss.scr_seq.0093.script_002"
local GATE_VAR = assert(FieldScriptSymbols.variablesByName.VAR_UNK_40F8)
local COMPLETED_FLAG = assert(FieldScriptSymbols.flagsByName.FLAG_UNK_14C)
local FASHION_CASE_ITEM = "FASHION_CASE"

local function boot()
  local game = AcceptanceHarness.new({
    gameFactory = function(versionId)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = MAP, fieldX = 5, fieldZ = 20, facing = "north" },
      })
    end,
  }):boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = MAP,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  return game
end

function T.tests.goldenrod_friend_fashion_case_scene_completes_once()
  local game = boot()
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    game:advanceUntil("the map frame-table scene starts", function()
      return #game:recordsForScript(SCRIPT_ID, "script.started") >= 1
    end, 240)
    local starts = game:recordsForScript(SCRIPT_ID, "script.started")
    local rootInstanceId = assert(starts[1].payload.instanceId, "the scene start must carry its instance identity")

    local ended = nil
    for _ = 1, 6000 do
      for _, record in ipairs(game:recordsForScript(SCRIPT_ID, "script.ended")) do
        if record.payload.instanceId == rootInstanceId then
          ended = record
        end
      end
      if ended ~= nil then
        break
      end
      Assert.equal(
        #game:recordsForScript(SCRIPT_ID, "script.started"),
        1,
        "a faulted one-time scene must not re-enter through the frame table"
      )
      local snapshot = game:snapshot()
      if snapshot.dialogue.modal then
        game.runtime:pressAction()
        game:step()
        game.runtime:releaseAction()
      else
        game:step()
      end
    end
    Assert.notNil(ended, "the friend scene must end within the bounded tick window")
    Assert.isTrue(
      ended.payload.completed == true,
      "the friend scene must complete instead of faulting; reason=" .. tostring(ended.payload.reason)
    )
    Assert.equal(ended.payload.reason, "completed")
    Assert.equal(
      #game:recordsForScript(SCRIPT_ID, "script.started"),
      1,
      "the completed scene must not be replayed by the frame table"
    )
    Assert.equal(#game:recordsForScript(SCRIPT_ID, "script.error"), 0, "the scene must record no script fault")

    local world = assert(game.runtime.scripts.worldState, "the production script world state is required")
    Assert.equal(world:getVar(GATE_VAR), 1, "the scene writes its one-time source gate")
    Assert.isTrue(game.runtime.eventState:isFlagSet(COMPLETED_FLAG), "the scene records its source completion flag")

    local bag = assert(game.runtime.bagService, "the production field runtime owns the live bag")
    Assert.equal(bag:quantity(FASHION_CASE_ITEM), 1, "the friend gives one Fashion Case")

    local fashion = assert(game.runtime.fashionCase, "the production field runtime owns the Fashion Case state")
    local stackable = 0
    for accessoryId = 0, 5 do
      stackable = stackable + fashion:quantity(accessoryId)
    end
    local unique = 0
    for accessoryId = 18, 23 do
      unique = unique + fashion:quantity(accessoryId)
    end
    Assert.equal(stackable, 5, "the source random stackable-accessory draws are all granted")
    Assert.equal(unique, 5, "the source random unique-accessory draws are all granted")
    local wallpapers = 0
    for backgroundId = 0, 17 do
      if fashion:hasWallpaper(backgroundId) then
        wallpapers = wallpapers + 1
      end
    end
    Assert.isTrue(fashion:hasWallpaper(0), "the source guaranteed contest background is owned")
    Assert.equal(wallpapers, 3, "the source guaranteed backdrop plus two distinct draws are owned")

    local snapshot = game:snapshot()
    Assert.isFalse(snapshot.fieldLocked, "the completed scene releases the field")
    Assert.isFalse(snapshot.dialogue.modal, "the completed scene leaves no modal dialogue")

    for _ = 1, 120 do
      game:step()
    end
    Assert.equal(
      #game:recordsForScript(SCRIPT_ID, "script.started"),
      1,
      "the scene gate prevents any replay on later field ticks"
    )
    Assert.equal(world:getVar(GATE_VAR), 1, "later ticks keep the completed scene gate")
    Assert.equal(game:renderAttempts(), 0, "the acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

return T
