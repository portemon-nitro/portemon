-- Retail Safari object arrangement through production composition:
-- pressing Action on eligible ground runs the native placement
-- script into the arrangement application, a confirmed bench lands
-- as one saved record with its projected prop and blocked footprint,
-- the selection is remembered across opens, removal runs through
-- the native prompt from any footprint cell, a full area refuses at
-- the preflight, and placed records persist, move with their area,
-- and are destroyed by replacement. Boots stop before GPU
-- rendering; only the arrangement GPU bundle is headless-bound at
-- the preparation seam, exactly like the area customizer journeys.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Drive = require("tests.support.SafariDecorationDrive")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map:173",
      "map-data:173",
      "map:357",
      "map-data:357",
      "script-member:119",
      "script-member:120",
      "script-member:262",
      "message-bank:135",
      "message-bank:435",
      "message-bank:427",
      "message-bank:430",
      "message-bank:3",
      "safari-object-models:global",
    },
    tags = { "field", "safari", "acceptance" },
  },
  tests = {},
}

for index = 20, 91 do
  T.metadata.derivedAssets[#T.metadata.derivedAssets + 1] = "field-cell:212-" .. index
end
for _, index in ipairs({ 0, 1, 2, 3, 4, 5, 9, 10, 14, 15, 16, 17, 18, 19 }) do
  T.metadata.derivedAssets[#T.metadata.derivedAssets + 1] = "field-cell:212-" .. index
end

local INTERIOR = "MAP_SAFARI_ZONE_ENTRANCE_INTERIOR"
local EXTERIOR = "MAP_SAFARI_ZONE_ENTRANCE_EXTERIOR"
local RETIRE_SCRIPT = "common.safari_exit"

---@param options table
---@param fn fun(game: table)
local function withGame(options, fn)
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId)
      local game = FinalizedGameFixture.build(versionId, {
        location = {
          mapSymbol = options.map or INTERIOR,
          fieldX = options.fieldX or 4,
          fieldZ = options.fieldZ or 5,
          facing = options.facing or "north",
        },
        profile = {
          money = options.money or 3000,
          nationalDex = false,
          trainerId = 0,
        },
        worldState = FieldEventState.new(),
      })
      if options.unlockLevel ~= nil then
        game.safari.unlockLevel = options.unlockLevel
      end
      if options.decorated then
        local objects = game.safari.sets[1].areas[1].objects
        objects[#objects + 1] = { id = 12, x = 5, y = 7, z = 10 }
        objects[#objects + 1] = { id = 3, x = 20, y = 7, z = 20 }
        objects[#objects + 1] = { id = 0, x = 30, y = 7, z = 5 }
      end
      if options.fullArea then
        local objects = game.safari.sets[1].areas[1].objects
        for cell = 0, 29 do
          objects[#objects + 1] = { id = 0, x = cell, y = 7, z = 0 }
        end
      end
      return game
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = options.map or INTERIOR,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game)
    Assert.isNil(game.runtime.errorText, "the production field must remain healthy: " .. tostring(game.runtime.errorText))
    Assert.equal(game:renderAttempts(), 0, "the arrangement journey must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

---@param game table
---@return string[] faults
local function scriptFaults(game)
  local faults = {}
  for _, record in ipairs(game:recordsNamed("script.error")) do
    local payload = record.payload or {}
    faults[#faults + 1] = tostring(payload.scriptId) .. ": " .. tostring(payload.message)
  end
  return faults
end

---@param game table
local function pressActionKey(game)
  game.runtime:pressAction()
  game:step()
  game.runtime:releaseAction()
end

---@param game table
---@param direction string
local function pressDirectionKey(game, direction)
  game.runtime:press(direction)
  game:step()
  game.runtime:release(direction)
end

-- Drives the retail script state machine until the predicate holds:
-- modal dialogue is confirmed, context choices are walked to the
-- wanted row, plain ticks settle fades. Message ids shown along the
-- way are recorded into `seen` when given.
---@param game table
---@param label string
---@param desiredChoice integer
---@param predicate fun(snapshot: table): boolean
---@param seen table<string, boolean>?
---@return table snapshot
local function driveUntil(game, label, desiredChoice, predicate, seen)
  for _ = 1, 1200 do
    local snapshot = game:snapshot()
    if seen ~= nil and snapshot.dialogue ~= nil and snapshot.dialogue.messageId ~= nil then
      seen[snapshot.dialogue.messageId] = true
    end
    local faults = scriptFaults(game)
    if #faults > 0 then
      error(label .. ": the retail script faulted: " .. faults[1], 0)
    end
    if game.runtime.errorText ~= nil then
      error(label .. ": the field faulted: " .. tostring(game.runtime.errorText), 0)
    end
    if predicate(snapshot) then
      return snapshot
    end
    local choice = game:contextChoiceStatus()
    if choice ~= nil and choice.state == "active" then
      if choice.selected ~= desiredChoice then
        pressDirectionKey(game, (choice.selected or 0) < desiredChoice and "south" or "north")
      else
        pressActionKey(game)
      end
    elseif snapshot.dialogue.modal then
      pressActionKey(game)
    else
      game:step()
    end
  end
  error(label .. ": timed out driving the field script", 0)
end

---@param snapshot table
---@return boolean ready
local function fieldReady(_, snapshot)
  return not snapshot.fieldLocked
    and not snapshot.dialogue.modal
    and snapshot.transition.phase == "idle"
    and snapshot.mapEntryStage == nil
end

---@param game table
local function giveLead(game)
  if game.runtime.monService:partyCount() == 0 then
    Assert.isTrue(
      game.runtime.monService:giveMon({ species = "CHIKORITA", level = 5 }),
      "setup lead joins through the live mon owner"
    )
  end
end

---@param game table
---@return table snapshot
local function enterZone(game)
  giveLead(game)
  game:pressAction()
  return driveUntil(game, "paid reception admission", 0, function(snapshot)
    return snapshot.mapSymbol == EXTERIOR and game.runtime.safariZone:isActive() and fieldReady(game, snapshot)
  end)
end

---@param game table
---@return table snapshot
local function finishForeground(game)
  return driveUntil(game, "the arrangement script completes", 0, function(snapshot)
    return fieldReady(game, snapshot) and snapshot.foregroundScript == nil
  end)
end

---@param game table
---@return table snapshot
local function retire(game)
  game:startScript(RETIRE_SCRIPT)
  return driveUntil(game, "the retire script settles", 0, function(snapshot)
    return snapshot.mapSymbol == INTERIOR
      and not game.runtime.safariZone:isActive()
      and fieldReady(game, snapshot)
  end)
end

---@param game table
---@return integer result
local function specialResult(game)
  return game.runtime.scripts.worldState:getVar("VAR_SPECIAL_RESULT")
end

---@param zone table
---@param slot integer zero-based
---@return table[] records
local function slotObjects(zone, slot)
  return zone:personalSet().areas[slot + 1].objects
end

-- Places the bench (index 3 of the first unlock group for this
-- trainer) through the native script and application.
---@param game table
---@param seen table<string, boolean>?
---@return table spot
local function placeBench(game, seen)
  local spot = Drive.findLegalSpot(game, 2)
  pressActionKey(game)
  driveUntil(game, "the native placement prompt opens the arrangement", 0, function()
    local host = game.runtime.safariDecorationScriptHost
    return host ~= nil and host:isActive()
  end, seen)
  local host = Drive.waitOpen(game)
  Drive.waitReady(game, host)
  Drive.chooseObject(game, host, 3)
  Drive.answerConfirmation(game, host, "yes")
  driveUntil(game, "the placement script restores the field", 0, function(snapshot)
    return fieldReady(game, snapshot) and snapshot.foregroundScript == nil and not host:isActive()
  end, seen)
  return spot
end

-- Pressing Action on eligible ground runs the native placement
-- script: the arrangement opens, a confirmed bench saves exactly
-- one record at the resolved anchor and source height, the field
-- shows the blocked footprint with its base cell untouched, and
-- reopening remembers the bench before a clean cancel.
function T.tests.placing_a_bench_through_the_native_arrangement()
  withGame({ unlockLevel = 1 }, function(game)
    Drive.requireScriptModules()
    local binding, releases = Drive.bindHeadlessDecoration(game.runtime)
    enterZone(game)
    local zone = game.runtime.safariZone
    local seen = {}
    local spot = placeBench(game, seen)

    Assert.isTrue(seen[4] == true, "the placement prompt message shows before the application")
    Assert.isTrue(seen[5] == true, "the placed-object message shows after restoration")
    Assert.equal(specialResult(game), 12, "the script result carries the placed bench identity")
    local records = slotObjects(zone, spot.standingSlot)
    Assert.equal(#records, 1, "exactly one object record saves")
    Assert.deepEqual(
      records[1],
      { id = 12, x = spot.anchorLocalX, y = spot.height, z = spot.anchorLocalZ },
      "the record keeps the resolved anchor and source height in the standing area"
    )

    local scriptHost = game.runtime.safariScriptHost
    Assert.equal(scriptHost:facingObject(), 12, "the placed bench answers the facing query")
    for right = 0, 1 do
      local globalX = 32 + (spot.anchorSlot % 3) * 32 + spot.anchorLocalX + right
      local globalZ = 32 + math.floor(spot.anchorSlot / 3) * 32 + spot.anchorLocalZ
      local behavior, blocked = Drive.cellFacts(game, globalX, globalZ)
      Assert.equal(behavior, 35, "footprint cell " .. globalX .. "," .. globalZ .. " carries the placed behavior")
      Assert.isTrue(blocked, "footprint cell " .. globalX .. "," .. globalZ .. " blocks movement")
    end
    local sideBehavior = Drive.cellFacts(game, 32 + (spot.anchorSlot % 3) * 32 + spot.anchorLocalX + 2, 32 + math.floor(spot.anchorSlot / 3) * 32 + spot.anchorLocalZ)
    Assert.isTrue(sideBehavior ~= 35, "the cell beside the footprint keeps its base behavior")

    local before = game:snapshot()
    game:move(spot.facing)
    local after = game:advanceUntil("the blocked step resolves", function(snapshot)
      return snapshot.player.motion == "idle"
    end, 120)
    Assert.deepEqual(
      { after.player.fieldX, after.player.fieldZ },
      { before.player.fieldX, before.player.fieldZ },
      "the player cannot step onto the placed bench"
    )

    local occupied = { [spot.fieldX .. "," .. spot.fieldZ] = true }
    Drive.findLegalSpot(game, 2, occupied)
    pressActionKey(game)
    local host = Drive.waitOpen(game)
    Drive.waitReady(game, host)
    local view = Drive.viewOf(host)
    Assert.equal(view.selectedIndex, 3, "the arrangement remembers the last selection within the session")
    Drive.leave(game, host)
    finishForeground(game)
    Assert.equal(specialResult(game), 255, "cancelling the arrangement answers the absent identity")
    Assert.equal(#slotObjects(zone, spot.standingSlot), 1, "the cancel places nothing more")
    Assert.equal(releases(), 2, "each arrangement open releases its lease exactly once")
    Assert.equal(#scriptFaults(game), 0, "the placement journey faults no script")
    game.runtime:unbindSafariDecorationPreparation(game.runtime, binding)
  end)
end

-- Facing any footprint cell of a placed bench offers removal through
-- the native prompt: declining changes nothing, accepting removes
-- exactly that record, compacts the rest, and restores the ground.
function T.tests.removing_an_object_from_any_footprint_cell()
  withGame({ unlockLevel = 1, decorated = true }, function(game)
    Drive.requireScriptModules()
    enterZone(game)
    local zone = game.runtime.safariZone
    local scriptHost = game.runtime.safariScriptHost
    local found = Drive.findFacing(game, 12)
    Assert.equal(scriptHost:facingObject(), 12, "setup faces a bench footprint cell")

    local seen = {}
    pressActionKey(game)
    driveUntil(game, "the removal prompt declines cleanly", 1, function(snapshot)
      return fieldReady(game, snapshot) and snapshot.foregroundScript == nil
    end, seen)
    Assert.isTrue(seen[6] == true, "the removal prompt names the faced object")
    Assert.equal(#slotObjects(zone, 0), 3, "declining the removal keeps every record")

    pressActionKey(game)
    driveUntil(game, "the removal prompt accepts", 0, function(snapshot)
      return fieldReady(game, snapshot) and snapshot.foregroundScript == nil
    end, seen)
    Assert.isTrue(seen[7] == true, "the removed message shows after acceptance")
    local records = slotObjects(zone, 0)
    Assert.equal(#records, 2, "exactly the bench record is removed")
    Assert.deepEqual({ records[1].id, records[2].id }, { 3, 0 }, "the survivors compact in stored order")
    Assert.equal(scriptHost:facingObject(), 255, "the cleared cell answers the absent identity")
    local behavior, blocked = Drive.cellFacts(game, found.globalX, found.globalZ)
    Assert.isTrue(behavior ~= 35, "the restored ground loses the placed behavior")
    Assert.isFalse(blocked, "the restored ground is walkable again")
    local treeFound = Drive.findFacing(game, 3)
    local treeBehavior = Drive.cellFacts(game, treeFound.globalX, treeFound.globalZ)
    Assert.equal(treeBehavior, 35, "the neighbouring tree footprint stays blocked")
    Assert.equal(#scriptFaults(game), 0, "the removal journey faults no script")
  end)
end

-- Preflight refusals at the real field boundary: with no object
-- unlock the ground offers nothing at all, and a full standing area
-- answers the native full message without opening the arrangement
-- or storing anything.
function T.tests.preflight_refusals_never_open_the_arrangement()
  withGame({ unlockLevel = 0 }, function(game)
    Drive.requireScriptModules()
    enterZone(game)
    local zone = game.runtime.safariZone
    Drive.findLegalSpot(game, nil)
    pressActionKey(game)
    for _ = 1, 60 do
      game:step()
    end
    local snapshot = game:snapshot()
    Assert.isFalse(snapshot.dialogue.modal, "a locked trainer gets no arrangement prompt")
    Assert.isNil(snapshot.foregroundScript, "a locked trainer starts no script")
    Assert.isFalse(Drive.hostOf(game):isActive(), "the arrangement never opens at unlock level zero")
    Assert.equal(#slotObjects(zone, 0), 0, "nothing stores behind the refusal")
  end)

  withGame({ unlockLevel = 1, fullArea = true }, function(game)
    Drive.requireScriptModules()
    local binding = Drive.bindHeadlessDecoration(game.runtime)
    enterZone(game)
    local zone = game.runtime.safariZone
    Drive.findLegalSpot(game, nil, nil, 0)
    local seen = {}
    pressActionKey(game)
    driveUntil(game, "the full-area refusal completes", 0, function(snapshot)
      return fieldReady(game, snapshot) and snapshot.foregroundScript == nil and seen[8] == true
    end, seen)
    Assert.isFalse(Drive.hostOf(game):isActive(), "a full area never opens the arrangement")
    Assert.equal(#slotObjects(zone, 0), 30, "the full area keeps exactly its thirty records")
    Assert.equal(#scriptFaults(game), 0, "the refusal faults no script")
    game.runtime:unbindSafariDecorationPreparation(game.runtime, binding)
  end)
end

-- Placed records are durable zone state: they persist through an
-- ordinary save outside the visit, move with their area record in a
-- later layout commit, and are destroyed for good when that slot's
-- area is replaced.
function T.tests.placed_records_persist_move_and_are_destroyed_by_replacement()
  withGame({ unlockLevel = 1 }, function(game)
    Drive.requireScriptModules()
    local binding, releases = Drive.bindHeadlessDecoration(game.runtime)
    local zone = game.runtime.safariZone
    enterZone(game)
    local spot = placeBench(game)
    Assert.equal(spot.anchorSlot, spot.standingSlot, "the bench anchors inside its standing area")
    retire(game)
    Assert.isFalse(zone:isActive(), "retiring closes the visit")

    game.runtime.saveCoordinator:save()
    local stored = assert(game.runtime.saveStore:load(game.runtime.saveId), "the post-placement save publishes")
    local storedBench = stored.safari.sets[1].areas[spot.standingSlot + 1].objects
    Assert.equal(#storedBench, 1, "the bench record persists outside the visit")
    Assert.equal(storedBench[1].id, 12, "the persisted record is the bench")
    game:advanceUntil("the manual save dialogue closes", function(snapshot)
      return not snapshot.dialogue.modal
    end, 240)

    local targetSlot = spot.standingSlot == 0 and 1 or 0
    local swapped = zone:personalSet()
    swapped.areas[spot.standingSlot + 1], swapped.areas[targetSlot + 1] =
      swapped.areas[targetSlot + 1], swapped.areas[spot.standingSlot + 1]
    zone:commitPersonalSet(swapped)

    game:moveTo({ fieldX = 4, fieldZ = 6 })
    game:face("north")
    enterZone(game)
    local found = Drive.findFacing(game, 12)
    Assert.equal(found.slot, targetSlot, "the bench projects in the slot its area moved to")
    retire(game)

    local replaced = zone:personalSet()
    local present = {}
    for _, area in ipairs(replaced.areas) do
      present[area.areaType] = true
    end
    local unused = 0
    while present[unused] do
      unused = unused + 1
    end
    replaced.areas[targetSlot + 1] = { areaType = unused, objects = {} }
    zone:commitPersonalSet(replaced)

    game:moveTo({ fieldX = 4, fieldZ = 6 })
    game:face("north")
    enterZone(game)
    local localX, localZ = found.anchorLocalX, found.anchorLocalZ
    local firstId = zone:facingObject(targetSlot, localX, localZ)
    Assert.equal(firstId, 255, "the replaced slot projects no resurrected bench")
    Assert.equal(#slotObjects(zone, targetSlot), 0, "the replacement destroyed the bench record for good")
    Assert.equal(releases(), 1, "the single placement open released exactly once")
    Assert.equal(#scriptFaults(game), 0, "the persistence journey faults no script")
    game.runtime:unbindSafariDecorationPreparation(game.runtime, binding)
  end)
end

return T
