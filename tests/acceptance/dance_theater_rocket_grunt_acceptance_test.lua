-- The Dance Theater Rocket Grunt harassing the Kimono Girl. Talking to the
-- grunt starts its authored trainer battle; winning it must run the map's
-- post-battle swap so the flee movement drives the visible grunt away, the
-- scene advances, and the grunt is gone for good instead of standing in the
-- theater ready to battle again. The render trap stays active throughout:
-- only logical field, script, and battle state is observed.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldBattleDriver = require("tests.acceptance.support.FieldBattleDriver")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map:86",
      "map-data:86",
      "message-bank:618",
    },
    tags = { "field", "script", "battle", "rocket" },
  },
  tests = {},
}

local DANCE_THEATER_MAP = "MAP_ECRUTEAK_DANCE_THEATER"
local GRUNT_SCRIPT = "vanilla.hgss.scr_seq.0928.script_003"
local SCENE_VAR = FieldScriptSymbols.variablesByName.VAR_UNK_410C
local GONE_FLAG = FieldScriptSymbols.flagsByName.FLAG_UNK_23A
-- Both source Rocket Grunt objects on this map share this sprite.
local GRUNT_SPRITE = 222

-- Steps a foreground cutscene to its end, confirming each dialogue page
-- the scene opens (its messages wait at their print boundary).
---@param game table booted acceptance game
---@param done fun(): boolean scene-completion boundary
---@param maxTicks integer tick budget
local function driveTo(game, done, maxTicks)
  for _ = 1, maxTicks do
    if done() then
      return
    end
    if game:snapshot().dialogue.modal then
      game:pressAction()
    else
      game:step()
    end
  end
end

local function strikeAndDecline(request)
  if request.kind == "learn_move" then
    return FieldBattleDriver.decline(request)
  end
  return FieldBattleDriver.strike(request)
end

-- The harasser himself (source object 9). He shares his tile with the
-- middle Kimono Girl, so he is named by his production actor identity
-- rather than by tile solidity.
local GRUNT_ACTOR = "map:86:object:9"

---@param game table booted acceptance game
---@return string actorId, integer fieldX, integer fieldZ
local function talkableGrunt(game)
  local actor = assert(game:actor(GRUNT_ACTOR), "the Rocket Grunt actor is present")
  Assert.equal(actor.spriteId, GRUNT_SPRITE, "the harasser carries the Rocket Grunt sprite")
  return GRUNT_ACTOR, actor.fieldX, actor.fieldZ
end

function T.tests.winning_the_grunt_battle_makes_him_flee_for_good()
  local harness = AcceptanceHarness.new()
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = DANCE_THEATER_MAP,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  local ok, err = xpcall(function()
    -- The theater's own frame scene stages the harasser in front of the
    -- Kimono Girl and advances the scene to the confrontation; seed that
    -- completed staging directly so the scenario owns only the battle and
    -- the flee that follows it.
    game:setWorldState({ variable = SCENE_VAR, value = 1 })
    game:waitForFieldEntry()
    Assert.equal(game:snapshot().mapSymbol, DANCE_THEATER_MAP, "the scenario boots in the Dance Theater")
    driveTo(game, function()
      return game:snapshot().foregroundScript == nil
    end, 4000)

    Assert.isTrue(
      game.runtime.monService:giveMon({ species = "CHIKORITA", level = 60, form = 0, heldItem = "NONE" }),
      "the party lead enters through the production gift operation"
    )
    game.runtime.monService:setMove(0, 0, "SWIFT")

    local gruntId, gruntX, gruntZ = talkableGrunt(game)
    game:moveTo({ fieldX = gruntX, fieldZ = gruntZ + 1 })
    game:face("north")
    game:pressAction()
    game:advanceUntil("the grunt script starts", function()
      return #game:recordsForScript(GRUNT_SCRIPT, "script.started") > 0
    end, 600)

    driveTo(game, function()
      return game.runtime.battleCoordinator:activeBattle() ~= nil
    end, 4000)
    FieldBattleDriver.waitForLaunch(game, "the grunt battle starts", 120)
    FieldBattleDriver.drive(game, strikeAndDecline)

    local result = assert(game.runtime.battleCoordinator:lastBattleResult(), "the committed battle is readable")
    Assert.equal(result.result, "win", "the grunt battle publishes the win outcome")

    -- The authored continuation talks twice, turns the grunt around, and
    -- sends him running out of the theater before the script ends.
    driveTo(game, function()
      return #game:recordsForScript(GRUNT_SCRIPT, "script.ended") > 0
    end, 4000)
    local gruntFaults = game:recordsForScript(GRUNT_SCRIPT, "script.error")
    Assert.equal(
      #gruntFaults,
      0,
      "the grunt script completes its own operations: "
        .. tostring(gruntFaults[1] and gruntFaults[1].payload and gruntFaults[1].payload.code)
        .. " "
        .. tostring(gruntFaults[1] and gruntFaults[1].payload and gruntFaults[1].payload.message)
    )
    Assert.equal(
      game.runtime.scripts.worldState:getVar(SCENE_VAR),
      2,
      "the won confrontation advances the theater scene"
    )
    Assert.isTrue(
      game.runtime.scripts.worldState:isFlagSet(GONE_FLAG),
      "the won confrontation raises the grunt-gone flag"
    )

    -- The visible harasser himself must be gone: the post-battle swap has
    -- parked his actor off the stage, and no solid Rocket Grunt remains
    -- standing in the theater where he can be talked to again. (The tile
    -- he shared with the middle Kimono Girl herself is not asserted: she
    -- legitimately stays behind.)
    local after = game:snapshot()
    local harasser = assert(after.actors[gruntId], "the harasser actor is still tracked")
    Assert.isFalse(
      harasser.fieldX == gruntX and harasser.fieldZ == gruntZ,
      "the harasser no longer stands on his harassment tile"
    )
    for actorId, actor in pairs(after.actors) do
      if actor.spriteId == GRUNT_SPRITE and actor.fieldX < 20 and actor.fieldZ < 20 then
        Assert.isFalse(
          after.occupancy[actor.fieldX .. ":" .. actor.fieldZ] == actorId,
          "no solid Rocket Grunt remains in the theater"
        )
      end
    end

    -- Talking to the empty tile where he stood starts nothing again.
    game:face("north")
    game:pressAction()
    for _ = 1, 240 do
      game:step()
    end
    Assert.equal(
      #game:recordsForScript(GRUNT_SCRIPT, "script.started"),
      1,
      "the grunt script never starts a second time"
    )
    Assert.isNil(game.runtime.battleCoordinator:activeBattle(), "no second grunt battle launches")
    Assert.equal(game:renderAttempts(), 0, "the theater acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

return T
