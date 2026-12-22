-- Production-composed Ilex Forest entry and Farfetch'd return contracts.
-- The gatehouse leg warps into Ilex Forest with the map-temp flag that
-- hides the forest's Cut tree ("map:117:object:5", whose source event flag
-- is FLAG_MAPTEMP_010) still set from the previous map: entering a map by
-- warp clears the map-temp flags and temp variables (retail
-- ClearTempFieldEventData), so the tree must be present on the first
-- visit. The return legs catch each Farfetch'd through the production
-- interaction resolver and prove the source fade/warp/fade-in sequence
-- completes at the apprentice tile with no member-92 script fault: the
-- screen reaches opaque during the warp and is clear again afterwards.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local LocalClock = require("game.src.LocalClock")

local T = {
  metadata = {
    capabilities = { "rom_dump", "derived_assets" },
    derivedAssets = {
      "field-runtime",
      "message-bank:115",
      "map:117",
      "map-data:117",
      "script-member:92",
      "map:100",
      "map-data:100",
      "script-member:872",
      "message-bank:569",
    },
    tags = { "field", "acceptance" },
  },
  tests = {},
}

local ILEX = "MAP_ILEX_FOREST"
local GATEHOUSE = "MAP_AZALEA_ILEX_FOREST_GATEHOUSE"
local CUT_TREE = "map:117:object:5"
local APPRENTICE_ACTOR = "map:117:object:3"
local CUT_MASTER_ACTOR = "map:117:object:4"
local FIRST_FOUND_ACTOR = "map:117:object:10"
local SECOND_FOUND_ACTOR = "map:117:object:11"
local MAPTEMP_010 = assert(FieldScriptSymbols.flagsByName.FLAG_MAPTEMP_010)
local BEAT_ROCKETS = assert(FieldScriptSymbols.flagsByName.FLAG_BEAT_AZALEA_ROCKETS)
local APPRENTICE_TRIGGER_VAR = assert(FieldScriptSymbols.variablesByName.VAR_UNK_40F4)
local FIRST_BLIND_SPOT = assert(FieldScriptSymbols.variablesByName.VAR_TEMP_x4002)
local SECOND_BLIND_SPOT = assert(FieldScriptSymbols.variablesByName.VAR_TEMP_x4003)
local FOUND_FIRST = assert(FieldScriptSymbols.flagsByName.FLAG_FOUND_FIRST_FARFETCHD)
local FOUND_SECOND = assert(FieldScriptSymbols.flagsByName.FLAG_FOUND_SECOND_FARFETCHD)
local GOT_HM01 = assert(FieldScriptSymbols.flagsByName.FLAG_GOT_HM01)
local FIRST_FOUND_HIDDEN = assert(FieldScriptSymbols.flagsByName.FLAG_HIDE_FARFETCHD_1_FOUND)
local SECOND_FOUND_HIDDEN = assert(FieldScriptSymbols.flagsByName.FLAG_HIDE_FARFETCHD_2_FOUND)
local KIMONO_STARTED_VAR = assert(FieldScriptSymbols.variablesByName.VAR_UNK_40E9)
local KIMONO_GIRL_HIDDEN = assert(FieldScriptSymbols.flagsByName.FLAG_UNK_23D)

local function clock()
  return LocalClock.new(function()
    return { year = 2000, month = 1, day = 1, hour = 12, minute = 0, second = 0 }
  end)
end

-- Boot through the gatehouse with the given staged world state, then walk
-- west through its Ilex Forest warp and settle on the forest's south
-- entrance. Returns the harness game inside the withGame xpcall.
local function bootFromGatehouse(game)
  game:waitForFieldEntry()
  for _ = 1, 6 do
    if game:snapshot().mapSymbol ~= GATEHOUSE then
      break
    end
    game:face("west")
    game:move("west")
    game:advanceUntil("gatehouse step", function(snap)
      return snap.player.motion == "idle" or snap.mapSymbol ~= GATEHOUSE
    end, 120)
  end
  game:advanceUntil("enter Ilex Forest", function(snap)
    return snap.mapSymbol == ILEX and snap.transition.phase == "idle"
  end, 600)
  game:waitForFieldReady()
end

local function withGame(fn, options)
  options = options or {}
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId, map)
      local worldState = FieldEventState.new()
      for _, flag in ipairs(options.flags or {}) do
        worldState:setFlag(flag)
      end
      for name, value in pairs(options.vars or {}) do
        worldState:setVar(FieldScriptSymbols.variablesByName[name], value)
      end
      if options.location then
        return FinalizedGameFixture.build(versionId, {
          location = options.location,
          worldState = worldState,
        })
      end
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = map, fieldX = 5, fieldZ = 7, facing = "west" },
        worldState = worldState,
      })
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = options.map or GATEHOUSE,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true, localClock = clock() },
  })
  local ok, err = xpcall(function()
    if options.entry == "gatehouse" then
      bootFromGatehouse(game)
    else
      game:waitForFieldEntry()
    end
    fn(game)
    Assert.equal(game:renderAttempts(), 0)
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function member92Faults(game)
  local faults = {}
  for _, record in ipairs(game:recordsNamed("script.error")) do
    local scriptId = record.payload and record.payload.scriptId or ""
    if scriptId:find("scr_seq.0092", 1, true) ~= nil then
      faults[#faults + 1] = record
    end
  end
  return faults
end

local function faultDetail(game)
  local faults = member92Faults(game)
  if faults[1] == nil then
    return "none"
  end
  local payload = faults[1].payload or {}
  return tostring(payload.scriptId) .. "/" .. tostring(payload.code) .. ": " .. tostring(payload.message)
end

-- Drive ticks, confirming dialogue as the source script asks, until the
-- field unlocks. Records whether the production screen fade reached
-- opaque and whether it is clear again once the sequence settles, plus the
-- return-contract observations: the found Farfetch'd actor must not appear
-- before the fade covers the old view, and the destination world must be
-- presentable when the fade-in completes and when the receiving NPC talks.
local function driveUntilUnlocked(game, maxTicks, oldPosition)
  local sawOpaque = false
  local clearAfterOpaque = false
  local settled = false
  local foundBeforeFadeOut = false
  local hiddenAtFadeInEnd = false
  local dialogueWhileHidden = false
  local sawFadeIn = false
  for _ = 1, maxTicks do
    local snap = game:snapshot()
    local fade = snap.screenFade
    local presentable = game.runtime.session:destinationWorldPresentable()
    if fade ~= nil and fade.coefficient == 16 then
      sawOpaque = true
    end
    if
      oldPosition ~= nil
      and snap.player.fieldX == oldPosition.fieldX
      and snap.player.fieldZ == oldPosition.fieldZ
      and (fade == nil or not fade.active or fade.coefficient < 16)
      and game.runtime.actors:getById(FIRST_FOUND_ACTOR) ~= nil
    then
      foundBeforeFadeOut = true
    end
    if snap.player.fieldX == 15 and snap.player.fieldZ == 65 then
      if fade ~= nil and fade.direction == "in" and fade.active then
        sawFadeIn = true
      end
      if sawFadeIn and (fade == nil or not fade.active) and not presentable then
        hiddenAtFadeInEnd = true
      end
      if snap.dialogue and snap.dialogue.modal then
        if not presentable or (fade ~= nil and fade.active) then
          dialogueWhileHidden = true
        end
      end
    end
    if snap.dialogue and (snap.dialogue.modal or snap.dialogue.waiting) then
      game.runtime:pressAction()
      game:step()
      game.runtime:releaseAction()
    else
      game:step()
    end
    local after = game:snapshot()
    local afterFade = after.screenFade
    if sawOpaque and afterFade ~= nil and afterFade.coefficient == 0 and not afterFade.active then
      clearAfterOpaque = true
    end
    if #member92Faults(game) > 0 then
      break
    end
    if not after.fieldLocked and not after.dialogue.modal then
      settled = true
      break
    end
  end
  return {
    sawOpaque = sawOpaque,
    clearAfterOpaque = clearAfterOpaque,
    settled = settled,
    foundBeforeFadeOut = foundBeforeFadeOut,
    hiddenAtFadeInEnd = hiddenAtFadeInEnd,
    dialogueWhileHidden = dialogueWhileHidden,
  }
end

-- Dismiss the apprentice approach dialogue (member-92 script_017) that
-- the coordinate trigger at the forest entrance raises.
local function dismissApprenticeApproach(game)
  driveUntilUnlocked(game, 600)
end

function T.tests.gatehouse_warp_shows_cut_tree_despite_prior_maptemp_flag()
  withGame(function(game)
    local snap = game:snapshot()
    Assert.equal(snap.mapSymbol, ILEX, "the gatehouse warp enters Ilex Forest")
    Assert.isFalse(
      game.runtime.eventState:isFlagSet(MAPTEMP_010),
      "the warp entry clears the map-temp flag carried from the previous map"
    )
    Assert.notNil(game:actor(CUT_TREE), "the Cut tree is present on the first Ilex Forest visit")
  end, {
    entry = "gatehouse",
    flags = { MAPTEMP_010, BEAT_ROCKETS },
    vars = { VAR_UNK_40F4 = 1 },
  })
end

-- Catch the first Farfetch'd through its object interaction from the
-- blind-spot side, exactly as script_001's caught branch reads it, and
-- prove the fade/warp/fade-in returns the player to the apprentice tile.
function T.tests.first_farfetchd_return_fades_back_in_at_apprentice()
  withGame(function(game)
    game.runtime.monService:giveMon({ species = "CHIKORITA", level = 5, form = 0 })
    game:advanceUntil("follower", function()
      return game.runtime.actors:partnerId() ~= nil
    end, 240)
    game:moveTo({ fieldX = 15, fieldZ = 66 }, nil)
    game:move("north")
    dismissApprenticeApproach(game)
    Assert.equal(#member92Faults(game), 0, "the apprentice approach must not fault (got " .. faultDetail(game) .. ")")

    local world = game.runtime.scripts.worldState
    world:setVar(FIRST_BLIND_SPOT, 1)
    game.runtime.player:setScriptPosition({ fieldX = 25, fieldZ = 61 })
    game:step()
    game:face("south")
    game:pressAction()
    local outcome = driveUntilUnlocked(game, 900, { fieldX = 25, fieldZ = 61 })
    Assert.equal(#member92Faults(game), 0, "the first return must not fault (got " .. faultDetail(game) .. ")")
    Assert.isTrue(outcome.sawOpaque, "the return fades the field out")
    Assert.isTrue(outcome.clearAfterOpaque, "the return fades the field back in at the new position")
    Assert.isTrue(outcome.settled, "the return releases the field")
    Assert.isFalse(outcome.foundBeforeFadeOut, "the found Farfetch'd must not appear before the fade-out cover")
    Assert.isFalse(outcome.hiddenAtFadeInEnd, "the destination field must be presentable when fade-in completes")
    Assert.isFalse(outcome.dialogueWhileHidden, "the receiving NPC dialogue must run over the revealed field")
    local snap = game:snapshot()
    Assert.equal(snap.player.fieldX, 15, "the return lands before the apprentice")
    Assert.equal(snap.player.fieldZ, 65, "the return lands before the apprentice")
    Assert.isTrue(world:isFlagSet(FOUND_FIRST), "the first Farfetch'd is recorded found")
    Assert.isFalse(world:isFlagSet(FIRST_FOUND_HIDDEN), "the found first Farfetch'd stands by the apprentice")
  end, {
    entry = "gatehouse",
    flags = { MAPTEMP_010, BEAT_ROCKETS, FIRST_FOUND_HIDDEN },
    vars = { VAR_UNK_40F4 = 1 },
  })
end

-- Catch the second Farfetch'd with the first already found: the shared
-- both-found branch warps back, brings in the Cut master, and hands over
-- HM01. The fade must complete there too, with no member-92 fault.
function T.tests.second_farfetchd_return_fades_back_in_and_awards_cut()
  withGame(function(game)
    game.runtime.monService:giveMon({ species = "CHIKORITA", level = 5, form = 0 })
    game:advanceUntil("follower", function()
      return game.runtime.actors:partnerId() ~= nil
    end, 240)
    local world = game.runtime.scripts.worldState
    world:setVar(SECOND_BLIND_SPOT, 1)
    game.runtime.actors:setPosition("map:117:object:2", { fieldX = 49, fieldZ = 54 }, { scripted = true })
    game.runtime.player:setScriptPosition({ fieldX = 48, fieldZ = 54 })
    game:step()
    game:face("east")
    game:pressAction()
    local outcome = driveUntilUnlocked(game, 1200)
    Assert.equal(#member92Faults(game), 0, "the second return must not fault (got " .. faultDetail(game) .. ")")
    Assert.isTrue(outcome.sawOpaque, "the return fades the field out")
    Assert.isTrue(outcome.clearAfterOpaque, "the return fades the field back in at the new position")
    Assert.isTrue(outcome.settled, "the return releases the field")
    Assert.isFalse(outcome.hiddenAtFadeInEnd, "the destination field must be presentable when fade-in completes")
    Assert.isFalse(outcome.dialogueWhileHidden, "the receiving NPC dialogue must run over the revealed field")
    local snap = game:snapshot()
    Assert.equal(snap.player.fieldX, 15, "the return lands before the apprentice")
    Assert.equal(snap.player.fieldZ, 65, "the return lands before the apprentice")
    Assert.isTrue(world:isFlagSet(FOUND_SECOND), "the second Farfetch'd is recorded found")
    Assert.isTrue(world:isFlagSet(GOT_HM01), "the Cut master awards HM01 after both returns")
    -- The both-found branch re-hides both found birds after awarding HM01.
    Assert.isTrue(world:isFlagSet(SECOND_FOUND_HIDDEN), "the awarded branch re-hides the found second Farfetch'd")
    -- Retail SetFlag only records the hide flag; it neither deletes live
    -- map objects nor runs a fade. The NPCs and birds remain until the next
    -- map entry creates objects from the flags again.
    Assert.notNil(game.runtime.actors:getById(APPRENTICE_ACTOR), "the apprentice stays live until the map reloads")
    Assert.notNil(game.runtime.actors:getById(CUT_MASTER_ACTOR), "the Cut master stays live until the map reloads")
    Assert.notNil(
      game.runtime.actors:getById(FIRST_FOUND_ACTOR),
      "the first found Farfetch'd stays live until the map reloads"
    )
    Assert.notNil(
      game.runtime.actors:getById(SECOND_FOUND_ACTOR),
      "the second found Farfetch'd stays live until the map reloads"
    )
  end, {
    map = ILEX,
    location = { mapSymbol = ILEX, fieldX = 48, fieldZ = 54 - 32, facing = "east" },
    flags = { FOUND_FIRST, BEAT_ROCKETS },
    vars = { VAR_UNK_40F4 = 1 },
  })
end

-- The Kimono Girl's Ilex Forest script releases the partner and then moves
-- both the player and the partner through its own ApplyMovement commands.
-- The following-mon controller must yield the partner actor to that scripted
-- choreography instead of starting a second walk on the same actor, and the
-- whole scripted encounter must finish without faulting.
function T.tests.kimono_girl_scripted_partner_movement_completes_without_faulting()
  withGame(function(game)
    game:waitForFieldEntry()
    local placed = game:snapshot()
    Assert.equal(placed.player.fieldX, 39, "the spawn starts next to the trigger")
    Assert.equal(placed.player.fieldZ, 20, "the spawn starts next to the trigger")
    game.runtime.monService:giveMon({ species = "CHIKORITA", level = 5, form = 0 })
    game:advanceUntil("follower", function()
      return game.runtime.actors:partnerId() ~= nil
    end, 240)
    game:face("east")
    game:move("east")
    local entered = game:advanceUntil("the Kimono Girl trigger claims the step", function(snapshot)
      return snapshot.fieldLocked or snapshot.dialogue.modal
    end, 120)
    Assert.equal(entered.player.fieldX, 40, "the player steps onto the Kimono Girl trigger")
    Assert.equal(entered.player.fieldZ, 20, "the player steps onto the Kimono Girl trigger")
    local outcome = driveUntilUnlocked(game, 1200)
    Assert.equal(#member92Faults(game), 0, "the Kimono Girl script must not fault (got " .. faultDetail(game) .. ")")
    Assert.isTrue(outcome.settled, "the Kimono Girl script releases the field")
    local world = game.runtime.scripts.worldState
    Assert.equal(world:getVar(KIMONO_STARTED_VAR), 1, "the Kimono Girl encounter completes")
    Assert.isTrue(world:isFlagSet(KIMONO_GIRL_HIDDEN), "the Kimono Girl leaves after the encounter")
    Assert.notNil(game.runtime.actors:partnerId(), "the follower stays installed after the scripted movement")
  end, {
    map = ILEX,
    location = { mapSymbol = ILEX, fieldX = 39, fieldZ = 20 - 32, facing = "east" },
  })
end

return T
