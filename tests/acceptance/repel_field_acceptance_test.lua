-- Repel through the production field: a successful Bag direct use plays the
-- source card effect, consumes one item, arms the roamer counter and prints
-- the Bag-bank line; an active repel refuses without consuming or sounding;
-- the step that spends the final repel step starts the source wear-off scene
-- with its selection effect, line and released counter.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Experience = require("libs.mons.src.gen4.Experience")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")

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
      "map-data:34",
      "map:34",
      "map-data:67",
      "map:67",
      "map-data:35",
      "map:35",
      "map-data:73",
      "map:73",
      "map-data:176",
      "map:176",
      "map-data:312",
      "map:312",
      "map-data:314",
      "map:314",
      "map-data:315",
      "map:315",
      "message-bank:10",
      "message-bank:40",
    },
    tags = { "field", "repel", "acceptance" },
  },
  tests = {},
}

local NEW_BARK = "MAP_NEW_BARK"
local ROUTE_30 = "MAP_ROUTE_30"
local REPEL_BANK = 10
local REPEL_USE_MESSAGE = 62
local REPEL_ACTIVE_MESSAGE = 63
local REPEL_WEAR_OFF_SCRIPT = "common.repel_wore_off"
local REPEL_WEAR_OFF_BANK = 40
local REPEL_WEAR_OFF_MESSAGE = 65

local function withGame(fn)
  local game = AcceptanceHarness.new({
    gameFactory = function(versionId)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = NEW_BARK, fieldX = 10, fieldZ = 10, facing = "south" },
      })
    end,
  }):boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = NEW_BARK,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "the repel journeys stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

---@param game table
---@param scriptId string
---@param messageBank integer
---@param messageId integer
local function driveScriptToMessageAndEnd(game, scriptId, messageBank, messageId)
  local sawMessage = false
  for _ = 1, 1200 do
    for _, record in ipairs(game:recordsForScript(scriptId, "script.ended")) do
      if record.payload.completed == true then
        Assert.isTrue(sawMessage, scriptId .. " prints its source message before ending")
        return
      end
    end
    local snapshot = game:snapshot()
    local dialogue = snapshot.dialogue
    if dialogue.modal and dialogue.bankId == messageBank and dialogue.messageId == messageId then
      sawMessage = true
    end
    if snapshot.dialogue.modal or snapshot.fieldLocked then
      game.runtime:pressAction()
      game:step()
      game.runtime:releaseAction()
    else
      game:step()
    end
  end
  error(scriptId .. " did not end", 0)
end

---@param effects string[]
---@param expected string
---@return integer count
local function countEffect(effects, expected)
  local count = 0
  for _, effect in ipairs(effects) do
    if effect == expected then
      count = count + 1
    end
  end
  return count
end

function T.tests.direct_repel_use_sounds_and_wear_off_scene_finishes()
  withGame(function(game)
    local runtime = game.runtime
    local bag = assert(runtime.bagService, "field runtime owns the live bag service")
    Assert.isTrue(bag:add("REPEL", 2), "setup stocks the repel items")

    local effectsBefore = #game:hostEffects()
    runtime:_admitFieldAction("pokemon.field_item", { item = "REPEL" })
    driveScriptToMessageAndEnd(game, "runtime.repel_use", REPEL_BANK, REPEL_USE_MESSAGE)
    local useEffects = {}
    for index = effectsBefore + 1, #game:hostEffects() do
      useEffects[#useEffects + 1] = game:hostEffects()[index]
    end
    Assert.equal(countEffect(useEffects, "audio:SEQ_SE_DP_CARD2"), 1, "a successful repel use plays its card effect")
    Assert.equal(runtime.roamerState:repelSteps(), 100, "the successful use arms the cataloged step count")
    Assert.equal(bag:quantity("REPEL"), 1, "the successful use consumes exactly one repel")

    local activeBefore = #game:hostEffects()
    runtime:_admitFieldAction("pokemon.field_item", { item = "REPEL" })
    driveScriptToMessageAndEnd(game, "runtime.repel_active", REPEL_BANK, REPEL_ACTIVE_MESSAGE)
    Assert.equal(#game:hostEffects(), activeBefore, "an active repel refusal plays no effect")
    Assert.equal(runtime.roamerState:repelSteps(), 100, "the active refusal keeps the remaining steps")
    Assert.equal(bag:quantity("REPEL"), 1, "the active refusal keeps every repel")

    runtime.roamerState:setRepelSteps(1)
    local wearBefore = #game:hostEffects()
    game:face("south")
    game:_moveOne("south")
    local wearEffects = {}
    for index = wearBefore + 1, #game:hostEffects() do
      wearEffects[#wearEffects + 1] = game:hostEffects()[index]
    end
    Assert.equal(runtime.roamerState:repelSteps(), 0, "the final committed step spends the repel counter")
    Assert.equal(
      countEffect(wearEffects, "audio:SEQ_SE_DP_SELECT"),
      1,
      "the wear-off scene plays its source selection effect"
    )
    driveScriptToMessageAndEnd(game, REPEL_WEAR_OFF_SCRIPT, REPEL_WEAR_OFF_BANK, REPEL_WEAR_OFF_MESSAGE)
  end)
end

---@param game table
---@param wanted fun(behavior: integer): boolean
---@return integer, integer
local function findTile(game, wanted)
  local map = game.runtime.runtimeMap
  for localZ = 0, 255 do
    for localX = 0, 255 do
      if map.collision:containsLocal(localX, localZ) then
        local cell = map.collision:getLocal(localX, localZ)
        if not cell.blocked and wanted(cell.behavior) then
          return FieldCoordinates.localToField(map, localX, localZ)
        end
      end
    end
  end
  error("the active map has no matching open tile", 0)
end

---@param game table
---@param fieldX integer
---@param fieldZ integer
---@return integer, integer, string
local function approachTile(game, fieldX, fieldZ)
  local map = game.runtime.runtimeMap
  for _, direction in ipairs({
    { standName = "north", moveName = "south", dx = 0, dz = -1 },
    { standName = "south", moveName = "north", dx = 0, dz = 1 },
    { standName = "west", moveName = "east", dx = -1, dz = 0 },
    { standName = "east", moveName = "west", dx = 1, dz = 0 },
  }) do
    local standX = fieldX + direction.dx
    local standZ = fieldZ + direction.dz
    local localX, localZ = FieldCoordinates.fieldToLocal(map, standX, standZ)
    if map.collision:containsLocal(localX, localZ) then
      local cell = map.collision:getLocal(localX, localZ)
      if not cell.blocked and cell.behavior ~= 2 then
        return standX, standZ, direction.moveName
      end
    end
  end
  error("the grass tile has no open approach tile", 0)
end

---@param game table
---@param values integer[]
local function scriptDraws(game, values)
  local drawn = 0
  local rng = {}
  function rng:nextRaw()
    drawn = drawn + 1
    return values[drawn] or 0
  end
  function rng:capture()
    return { state = 1, calls = drawn }
  end
  game.runtime.scripts.worldState.rng = rng
end

function T.tests.committed_grass_steps_respect_repel_then_meet_wild_encounters_after_expiry()
  local game = AcceptanceHarness.new({
    gameFactory = function(versionId)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = ROUTE_30, fieldX = 10, fieldZ = 10, facing = "south" },
      })
    end,
  }):boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = ROUTE_30,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    local runtime = game.runtime
    Assert.isTrue(
      runtime.monService:giveMon({ species = "CHIKORITA", level = 1, heldItem = "NONE", form = 0, location = 7 }),
      "the lead joins the party"
    )
    -- A leveled or hatched mon carries a meeting level unrelated to its
    -- current level; repel suppression reads the current level.
    local lead = runtime.monService:partyMon(0)
    local species = runtime.monCatalog:species(lead.species)
    lead.experience = Experience.expFor(runtime.monCatalog:growthCurve(species.growthCurve), 20)
    lead.met.level = 0
    local prep = assert(
      runtime.monService:preparePartyChanges(runtime.monService:partyRevision(), { { slot = 0, mon = lead } }),
      "the leveled lead stages through the party owner"
    )
    prep.publish()
    Assert.equal(runtime.monService:partyMonDerived(0).level, 20, "the lead is level 20")
    Assert.equal(runtime.monService:partyMon(0).met.level, 0, "the lead's meeting level stays unrelated")
    local grassX, grassZ = findTile(game, function(behavior)
      return behavior == 2
    end)
    local standX, standZ, approach = approachTile(game, grassX, grassZ)
    runtime.player:setScriptPosition({ fieldX = standX, fieldZ = standZ })
    game:step()
    game:face(approach)
    scriptDraws(game, {})
    -- Past the native entry grace so the next grass step rolls encounters.
    runtime._encounters:noteStep()
    runtime._encounters:noteStep()
    runtime._encounters:noteStep()

    runtime.roamerState:setRepelSteps(5)
    game:move(approach)
    game:advanceUntil("the repel-suppressed grass step settles", function(snapshot)
      return snapshot.player.motion == "idle" and snapshot.player.fieldX == grassX and snapshot.player.fieldZ == grassZ
    end, 120)
    Assert.equal(runtime.roamerState:repelSteps(), 4, "the grass step advances the repel counter")
    Assert.isNil(runtime.pendingEncounterId, "the armed repel suppresses the low-level wild slot")
    Assert.isFalse(runtime.battleCoordinator:hasBattleWork(), "the suppressed step starts no battle")

    runtime.roamerState:setRepelSteps(1)
    runtime.player:setScriptPosition({ fieldX = standX, fieldZ = standZ })
    game:face(approach)
    game:step()
    game:move(approach)
    game:advanceUntil("the final repel step starts the wear-off scene", function(snapshot)
      return snapshot.dialogue.modal
        and snapshot.dialogue.bankId == REPEL_WEAR_OFF_BANK
        and snapshot.dialogue.messageId == REPEL_WEAR_OFF_MESSAGE
    end, 120)
    Assert.equal(runtime.roamerState:repelSteps(), 0, "the wear-off step spends the remaining counter")
    driveScriptToMessageAndEnd(game, REPEL_WEAR_OFF_SCRIPT, REPEL_WEAR_OFF_BANK, REPEL_WEAR_OFF_MESSAGE)

    scriptDraws(game, {})
    for cycle = 1, 5 do
      runtime.player:setScriptPosition({ fieldX = standX, fieldZ = standZ })
      game:face(approach)
      game:step()
      game:move(approach)
      game:advanceUntil("post-repel grass cycle " .. cycle .. " settles", function(snapshot)
        return (
          snapshot.player.motion == "idle"
          and snapshot.player.fieldX == grassX
          and snapshot.player.fieldZ == grassZ
        )
          or runtime.pendingEncounterId ~= nil
          or runtime.battleCoordinator:hasBattleWork()
      end, 120)
      if runtime.pendingEncounterId ~= nil or runtime.battleCoordinator:hasBattleWork() then
        break
      end
    end
    Assert.isTrue(
      runtime.pendingEncounterId ~= nil or runtime.battleCoordinator:hasBattleWork(),
      "encounters return after the repel expires"
    )
    Assert.equal(game:renderAttempts(), 0, "the repel encounter journey stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

return T
