-- Production-composed juice-stand journey on the Pokeathlon Dome map:
-- talking to the stand runs the generated Dome stand script through the offer
-- computation, the party-first stand screen, one drunk serving, and the
-- script-side charge. Stops before rendering.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Aprijuice = require("libs.hgss.src.items.Aprijuice")
local CivilDate = require("libs.hgss.src.field.CivilDate")
local FieldMovement = require("tests.acceptance.support.FieldMovement")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local MartSave = require("libs.hgss.src.save.MartSave")

local T = {
  metadata = {
    capabilities = { "rom_dump", "derived_assets" },
    derivedAssets = {
      "field-runtime",
      "map:280",
      "map-data:280",
      "message-bank:137",
      "message-bank:435",
      "script-member:122",
      "apricorn-box:global",
    },
    tags = { "field", "apricorn", "juice_stand", "blend_workshop" },
  },
  tests = {},
}

local MAP = "MAP_POKEATHLON_DOME"

local function bootStand()
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = MAP, fieldX = 20, fieldZ = 26, facing = "north" },
        mart = MartSave.empty(),
      })
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = MAP,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  game:waitForFieldEntry()
  local runtime = assert(game.runtime, "the boot owns a field runtime")
  game:setWorldState({ flag = FieldScriptSymbols.flagsByName.FLAG_GOT_BAG })
  game:setWorldState({ flag = FieldScriptSymbols.flagsByName.FLAG_UNK_997 })
  Assert.isTrue(
    runtime.monService:giveMon({ species = "CHIKORITA", level = 5, heldItem = "NONE", form = 0, location = 7 }),
    "the fixture lead mon joins through the live mon service"
  )
  local profile = assert(runtime.playerData and runtime.playerData.profile, "the runtime owns the profile")
  profile.money = 3000
  return game
end

---@param game table
---@return string? scriptId
local function talkToStand(game)
  for _, approach in ipairs({
    { fieldX = 19, fieldZ = 25, facing = "north" },
    { fieldX = 20, fieldZ = 25, facing = "north" },
    { fieldX = 21, fieldZ = 25, facing = "north" },
  }) do
    local route = FieldMovement.route(game, approach)
    if route ~= nil then
      game:moveTo(approach)
      game:face(approach.facing)
      game:pressAction()
      game:step()
      game.runtime:releaseAction()
      local interaction = game:interaction()
      if interaction ~= nil and interaction.scriptId ~= nil then
        return interaction.scriptId
      end
    end
  end
  return nil
end

-- Drives the open stand screen with one semantic batch, the same event
-- shape the scheduler delivers to script-hosted screens.
local function driveStand(game, event)
  local host = game.runtime.kurtBoxHost
  local active = assert(host._active, "the stand host is active")
  active.child:updateFixed({ event })
end

local function quitStand(game)
  driveStand(game, { type = "cancel" })
  game:step()
end

function T.tests.stand_script_offers_feeds_and_charges_once()
  local game = bootStand()
  local runtime = assert(game.runtime)
  local mart = assert(runtime.martService, "the runtime owns MartService")
  local mons = assert(runtime.monService, "the runtime owns the party service")
  local profile = assert(runtime.playerData.profile)
  local moneyBefore = profile.money
  local moodBefore = mons:partyMon(0).mood
  local _, weekday = CivilDate.parts(runtime.localClock:nowLocal())
  local expectedOffer = mart:juiceStandOffer(0, weekday)

  local scriptId = talkToStand(game)
  Assert.notNil(scriptId, "facing the stand counter starts its script")

  local fed = false
  for _ = 1, 4000 do
    local snapshot = game:snapshot()
    local hostStatus = runtime.kurtBoxHost:status()
    if hostStatus ~= nil and hostStatus.hostMode == "juice_stand" then
      local stage = hostStatus.view and hostStatus.view.stage
      if stage == "recipient" and fed then
        quitStand(game)
      elseif stage == "recipient" or stage == "result" then
        driveStand(game, { type = "confirm" })
        game:step()
        if stage == "recipient" then
          fed = true
        end
      else
        game:step()
      end
    elseif snapshot.dialogue.modal or (snapshot.menu ~= nil and snapshot.menu.modal) then
      game.runtime:pressAction()
      game:step()
      game.runtime:releaseAction()
    else
      game:step()
    end
    local settled = game:snapshot()
    if
      fed
      and profile.money == moneyBefore - expectedOffer.price
      and runtime.kurtBoxHost:status() == nil
      and not settled.fieldLocked
      and not settled.dialogue.modal
    then
      break
    end
  end

  Assert.isTrue(fed, "a stand serving was drunk through the stand screen")
  if scriptId ~= nil then
    Assert.equal(#game:recordsForScript(scriptId, "script.error"), 0, "the stand script completes without a fault")
  end
  Assert.equal(profile.money, moneyBefore - expectedOffer.price, "the script charges the offer price exactly once")
  local expectedModifiers = Aprijuice.modifiers(assert(mart:aprijuiceOffer(expectedOffer.index)))
  Assert.deepEqual(mons:partyAprijuice(0), expectedModifiers, "the served mon carries the stand juice modifiers")
  Assert.isTrue(mons:partyMon(0).mood > moodBefore, "the served mon mood rises")
  Assert.equal(mart:aprijuiceState().servings, 0, "stand feeding never touches the own juice servings")
  game:close()
end

return T
