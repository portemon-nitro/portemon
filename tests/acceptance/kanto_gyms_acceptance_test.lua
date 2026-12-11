-- Vermilion's trash-can gate puzzle into Lt. Surge's badge and the
-- Olivine lighthouse light-up that returns Jasmine to her gym, through the
-- production composition against the real generated assets. These are the
-- two scenarios whose retail scripts cannot be exercised below acceptance:
-- a plain leader battle (Pewter) is the same battle/badge path Vermilion
-- drives, and the Fuchsia wall bump is covered at the session, mechanism,
-- and leaf layers, so neither earns its own full boot here. The render
-- trap stays active throughout.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldBattleDriver = require("tests.acceptance.support.FieldBattleDriver")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local SessionFixture = require("libs.battle.tests.session_fixture")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "audio-bank:705",
      "audio-bank:706",
      "audio-bank:728",
      "audio-bank:736",
      "map:365",
      "map-data:365",
      "message-bank:485",
      "map:225",
      "map-data:225",
      "message-bank:94",
      "message-bank:728",
    },
    tags = { "field", "script", "gym", "battle", "acceptance" },
  },
  tests = {},
}

local FLAGS = FieldScriptSymbols.flagsByName

local function bootAt(mapSymbol, spawn, setup)
  local versionId = AcceptanceHarness.defaultVersion()
  local baseFactory = AcceptanceHarness.new().gameFactory
  local harness = AcceptanceHarness.new({
    gameFactory = function(requestedVersion, map)
      local game = baseFactory(requestedVersion, map)
      game.location.fieldX = spawn.fieldX
      game.location.fieldZ = spawn.fieldZ
      game.location.facing = spawn.facing
      return game
    end,
  })
  local game = harness:boot({
    versionId = versionId,
    map = mapSymbol,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  if setup ~= nil then
    -- Runs after the runtime composes but before the first entry tick
    -- populates its actors, so fixtures can raise the entry flags the
    -- retail new-game init would have set.
    setup(game)
  end
  game:waitForFieldEntry()
  Assert.isTrue(
    game.runtime.monService:giveMon({ species = "TYPHLOSION", level = 100, heldItem = "NONE", form = 0 }),
    "the fixture party lead enters through the production gift operation"
  )
  return game
end

local function withGame(mapSymbol, spawn, fn, setup)
  local game = bootAt(mapSymbol, spawn, setup)
  local ok, err = xpcall(function()
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "the gym acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function activeBattle(game)
  return game.runtime.battleCoordinator:activeBattle()
end

local function answerBattle(battle)
  local status = battle:status()
  if status.phase ~= "running" or status.request == nil then
    return false
  end
  local kinds = type(status.request.legalChoices) == "table" and status.request.legalChoices.kinds or {}
  local admitsAttack = false
  for _, kind in ipairs(kinds) do
    admitsAttack = admitsAttack or kind == "attack"
  end
  local choices = admitsAttack and FieldBattleDriver.strike(status.request) or FieldBattleDriver.decline(status.request)
  local accepted, replyErr = battle:submit(SessionFixture.replyFor(status.request, choices))
  Assert.isTrue(accepted, "a legal battle decision is accepted: " .. tostring(replyErr))
  return true
end

local function driveUntil(game, label, budget, stop)
  for _ = 1, budget do
    local snapshot = game:snapshot()
    if stop(snapshot) then
      return snapshot
    end
    local battle = activeBattle(game)
    if battle ~= nil then
      answerBattle(battle)
    elseif snapshot.dialogue.modal or game:contextChoiceStatus() ~= nil then
      game:pressAction()
    end
    game:step()
  end
  error("the gym scene never reached " .. label)
end

local function settleField(game, label)
  return driveUntil(game, label, 6000, function(snapshot)
    return activeBattle(game) == nil and snapshot.foregroundScript == nil and not snapshot.dialogue.modal
  end)
end

-- Runs one retail script to its recorded end: dialogue and battle requests
-- are answered along the way, and the end record (not a snapshot guess)
-- proves the script's own tail executed.
local function runScript(game, scriptId, label)
  local ended = #game:recordsForScript(scriptId, "script.ended")
  game:startScript(scriptId)
  driveUntil(game, label, 12000, function()
    return #game:recordsForScript(scriptId, "script.ended") > ended
  end)
end

local function flag(game, name)
  return game.runtime.scripts.worldState:isFlagSet(FLAGS[name])
end

function T.tests.vermilion_trash_cans_open_both_gates_to_the_thunder_badge()
  withGame("MAP_VERMILION_GYM", { fieldX = 6, fieldZ = 21, facing = "north" }, function(game)
    local mechanism = game.runtime.gymMechanism
    Assert.equal(mechanism:capture().kind, "vermilion", "the gym init installs the vermilion kind")
    local switches = mechanism:capture().data.switches
    Assert.deepEqual(mechanism:capture().data.gates, { false, false }, "both gates start closed")

    -- The can checks run their retail scripts directly: walking the can
    -- grid is navigation, and the gym's sight trainers would rightly
    -- engage a walker en route.
    local function checkCan(canId)
      runScript(
        game,
        string.format("vanilla.hgss.scr_seq.0778.script_%03d", canId),
        "can " .. canId .. " check settles"
      )
    end

    checkCan(switches[1])
    local firstErrors = game:recordsForScript(
      string.format("vanilla.hgss.scr_seq.0778.script_%03d", switches[1]),
      "script.error"
    )
    Assert.equal(
      #firstErrors,
      0,
      "the first can script completes: "
        .. (#firstErrors > 0 and tostring((firstErrors[1].payload or {}).code) .. " " .. tostring((firstErrors[1].payload or {}).message) or "")
    )
    Assert.deepEqual(mechanism:capture().data.gates, { true, false }, "the first switch opens the first gate")

    checkCan(switches[2])
    Assert.deepEqual(mechanism:capture().data.gates, { true, true }, "the second switch opens the second gate")

    runScript(game, "vanilla.hgss.scr_seq.0778.script_023", "Lt. Surge script settles")
    local receipt = assert(game.runtime.battleCoordinator:lastBattleResult(), "the settled battle published its result")
    Assert.equal(receipt.result, "win", "the prepared party wins the leader battle")
    Assert.isTrue(game.runtime.playerData.profile.badges.thunder == true, "the thunder badge is awarded")
    Assert.isTrue(flag(game, "FLAG_GOT_TM34_FROM_LT_SURGE"), "TM34 is handed over")
    Assert.equal(#game:recordsNamed("script.error"), 0, "no gym script faults")
  end)
end

-- Olivine: giving the SecretPotion runs the lighthouse light-up and returns
-- Jasmine to her gym (the hide flag clears only at the script's tail).
function T.tests.the_lighthouse_light_up_returns_jasmine_to_her_gym()
  withGame("MAP_OLIVINE_LIGHTHOUSE_LIGHT_ROOM", { fieldX = 7, fieldZ = 10, facing = "north" }, function(game)
    -- The retail new-game init hides Jasmine from her gym; the acceptance
    -- boot does not run that script, so the fixture raises it directly.
    game:setWorldState({ flag = FLAGS.FLAG_HIDE_JASMINE_IN_GYM })
    Assert.isTrue(flag(game, "FLAG_HIDE_JASMINE_IN_GYM"), "Jasmine starts hidden from the gym")
    game:setWorldState({ flag = FLAGS.FLAG_GOT_SECRETPOTION })
    Assert.isTrue(game.runtime.bagService:add("SECRETPOTION", 1), "the SecretPotion enters the bag")
    game:moveTo({ fieldX = 7, fieldZ = 9 })
    game:face("north")
    game:pressAction()
    settleField(game, "the lighthouse light-up script settles")
    Assert.isFalse(flag(game, "FLAG_HIDE_JASMINE_IN_GYM"), "the light-up tail un-hides Jasmine in her gym")
    Assert.equal(#game:recordsNamed("script.error"), 0, "no lighthouse script faults")
  end)
end


return T
