-- Production-composed Goldenrod Radio Tower lottery counter: talking to the
-- source clerk script runs LotoIDGet, the fixed-width number buffer,
-- LotoIDSearch and the no-match reply to completion. The saved high lottery
-- variable is deliberately non-zero so the script result keeps only the
-- low halfword the retail u16 result pointer carries. Only host audio, the
-- wall clock and the save root are boundaries; maps, scripts, messages and
-- world state stay production-owned, and the render trap stays active.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = { "field-runtime", "map:112", "map-data:112", "message-bank:65" },
    tags = { "field", "script", "lottery" },
  },
  tests = {},
}

local MAP = "MAP_GOLDENROD_RADIO_TOWER_1F"
local SCRIPT_ID = "vanilla.hgss.scr_seq.0029.script_001"
local CLERK_TILE = { fieldX = 8, fieldZ = 13, facing = "north" }
local VARS = FieldScriptSymbols.variablesByName
-- Source message rows of the clerk's no-match journey in scr_seq_0029.
local ROWS = { prompt = 31, today = 32, noMatch = 35 }
local LOW_NUMBER = 12
local HIGH_NUMBER = 0x1234

function T.tests.lottery_clerk_checks_todays_number_without_faulting()
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId, _)
      return FinalizedGameFixture.build(versionId, {
        location = {
          mapSymbol = MAP,
          fieldX = CLERK_TILE.fieldX,
          fieldZ = CLERK_TILE.fieldZ,
          facing = CLERK_TILE.facing,
        },
      })
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = MAP,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true, audioHost = "recording" },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    local world = assert(game.runtime.scripts and game.runtime.scripts.worldState, "the field owns its world state")
    world:setVar(VARS.VAR_LOTO_NUMBER_LO, LOW_NUMBER)
    world:setVar(VARS.VAR_LOTO_NUMBER_HI, HIGH_NUMBER)

    local endedBefore = #game:recordsForScript(SCRIPT_ID, "script.ended")
    game:pressAction()
    Assert.equal(
      #game:recordsForScript(SCRIPT_ID, "script.started"),
      1,
      "the clerk's own source script starts from the interaction"
    )

    local seen = {}
    local last = nil
    for _ = 1, 4000 do
      local faults = game:recordsNamed("script.error")
      Assert.equal(
        #faults,
        0,
        "the lottery script must not fault: " .. tostring(faults[1] and faults[1].payload.message)
      )
      local snapshot = game:snapshot()
      local messageId = snapshot.dialogue.messageId
      if messageId ~= nil and messageId ~= last then
        seen[#seen + 1] = messageId
        last = messageId
      end
      if
        #game:recordsForScript(SCRIPT_ID, "script.ended") > endedBefore
        and not snapshot.dialogue.modal
        and not snapshot.fieldLocked
      then
        break
      end
      if snapshot.dialogue.modal then
        game.runtime:pressAction()
        game:step()
        game.runtime:releaseAction()
      else
        game:step()
      end
    end

    Assert.isTrue(
      #game:recordsForScript(SCRIPT_ID, "script.ended") > endedBefore,
      "the clerk's lottery script reaches its source end"
    )
    Assert.equal(world:getVar(VARS.VAR_SPECIAL_x8000), LOW_NUMBER, "the script sees only the saved low halfword")
    Assert.equal(world:getVar(VARS.VAR_SPECIAL_x8002), 0, "an empty party and boxes report no match")
    local function printed(row)
      for _, messageId in ipairs(seen) do
        if messageId == row then
          return true
        end
      end
      return false
    end
    Assert.isTrue(printed(ROWS.prompt), "the clerk asks whether to check today's number")
    Assert.isTrue(printed(ROWS.today), "the clerk prints today's number")
    Assert.isTrue(printed(ROWS.noMatch), "the clerk reports the source no-match reply")
    Assert.equal(game:renderAttempts(), 0, "the scenario must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

return T
