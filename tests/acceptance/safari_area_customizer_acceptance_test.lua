-- The retail area-arrangement worker through production composition:
-- below the native stage the worker only refuses; at stage four the
-- real worker script clears the modified flag, fades, and blocks on
-- the native editor until it closes, when the detached draft commits
-- through the zone owner exactly once and the script resumes on the
-- sticky flag. Sequential edits (move, replace, remove and re-add)
-- prove replacement destruction and full-record moves against the
-- live zone; cancelling the foreground script discards the draft;
-- and a committed layout persists through an ordinary save into the
-- physical chunks of the next paid visit. Boots stop before GPU
-- rendering; only the editor's GPU image bundle is headless-bound at
-- the preparation seam, exactly like the word editor journeys.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Drive = require("tests.support.SafariAreaCustomizerDrive")
local FieldCellCache = require("libs.assets.src.field.FieldCellCache")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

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
      "message-bank:3",
    },
    tags = { "field", "safari", "acceptance" },
  },
  tests = {},
}

-- The visit after a committed edit streams the saved layout's
-- immutable variant cells on demand (see the visit lifecycle suite).
for index = 20, 91 do
  T.metadata.derivedAssets[#T.metadata.derivedAssets + 1] = "field-cell:212-" .. index
end
for _, index in ipairs({ 0, 1, 2, 3, 4, 5, 9, 10, 14, 15, 16, 17, 18, 19 }) do
  T.metadata.derivedAssets[#T.metadata.derivedAssets + 1] = "field-cell:212-" .. index
end

local INTERIOR = "MAP_SAFARI_ZONE_ENTRANCE_INTERIOR"
local EXTERIOR = "MAP_SAFARI_ZONE_ENTRANCE_EXTERIOR"
local WORKER_SCRIPT = "vanilla.hgss.scr_seq.0119.script_005"
local STAGE_VAR = FieldScriptSymbols.variablesByName.VAR_UNK_4057
local MODIFIED_FLAG = FieldScriptSymbols.flagsByName.FLAG_UNK_99D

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
        local areas = game.safari.sets[1].areas
        areas[1].objects = {
          { id = 1, x = 10, y = 11, z = 12 },
          { id = 3, x = 20, y = 21, z = 22 },
        }
        areas[2].objects = {
          { id = 5, x = 30, y = 31, z = 32 },
        }
        for areaType = 0, 11 do
          game.safari.sets[1].ages[areaType] = 20 + areaType * 5
        end
      end
      return game
    end,
  })
  local fieldOptions = { recordingScriptHosts = true }
  if options.touch then
    fieldOptions.screenTopology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 512, height = 384 },
      touch = true,
      role = "world",
    })
  end
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = options.map or INTERIOR,
    save = "fresh",
    fieldOptions = fieldOptions,
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game)
    Assert.isNil(
      game.runtime.errorText,
      "the production field must remain healthy: " .. tostring(game.runtime.errorText)
    )
    Assert.equal(game:renderAttempts(), 0, "the area customizer journey must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function scriptFaults(game)
  local faults = {}
  for _, record in ipairs(game:recordsNamed("script.error")) do
    local payload = record.payload or {}
    faults[#faults + 1] = tostring(payload.scriptId) .. ": " .. tostring(payload.message)
  end
  return faults
end

local function pressActionKey(game)
  game.runtime:pressAction()
  game:step()
  game.runtime:releaseAction()
end

local function pressDirectionKey(game, direction)
  game.runtime:press(direction)
  game:step()
  game.runtime:release(direction)
end

-- Drives the running retail script state machine until the caller's
-- semantic predicate holds: modal dialogue is confirmed, context
-- choices are walked to the wanted row, plain ticks settle fades.
local function driveUntil(game, label, desiredChoice, predicate)
  for _ = 1, 1200 do
    local snapshot = game:snapshot()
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
  local snapshot = game:snapshot()
  error(
    "timed out driving "
      .. label
      .. "; map="
      .. tostring(snapshot.mapSymbol)
      .. " dialogue="
      .. tostring(snapshot.dialogue.modal)
      .. " locked="
      .. tostring(snapshot.fieldLocked)
      .. " foreground="
      .. tostring(snapshot.foregroundScript),
    0
  )
end

local function fieldReady(game, snapshot)
  return not snapshot.fieldLocked
    and not snapshot.dialogue.modal
    and snapshot.transition.phase == "idle"
    and snapshot.mapEntryStage == nil
end

local function giveLead(game)
  if game.runtime.monService:partyCount() == 0 then
    Assert.isTrue(
      game.runtime.monService:giveMon({ species = "CHIKORITA", level = 5 }),
      "setup lead joins through the live mon owner"
    )
  end
end

local function enterZone(game)
  giveLead(game)
  game:pressAction()
  return driveUntil(game, "paid reception admission", 0, function(snapshot)
    return snapshot.mapSymbol == EXTERIOR and game.runtime.safariZone:isActive() and fieldReady(game, snapshot)
  end)
end

local function personalTypes(zone)
  local types = {}
  for index, area in ipairs(zone:personalSet().areas) do
    types[index] = area.areaType
  end
  return types
end

local function startWorker(game, stage)
  game.runtime.eventState:setVar(STAGE_VAR, stage)
  game.runtime.eventState:setFlag(MODIFIED_FLAG)
  game:startScript(WORKER_SCRIPT)
end

local function finishWorkerScript(game)
  return driveUntil(game, "the worker script completes", 0, function(snapshot)
    return fieldReady(game, snapshot) and snapshot.foregroundScript == nil
  end)
end

-- Below the native stage the worker refuses and the editor never
-- opens: the flag the script would clear stays standing, the zone
-- owner is untouched, and no customizer child ever owns the field.
function T.tests.the_worker_below_stage_four_refuses_without_opening_the_editor()
  withGame({ decorated = true, unlockLevel = 2 }, function(game)
    local zone = game.runtime.safariZone
    local before = zone:personalSet()
    startWorker(game, 3)
    local snapshot = finishWorkerScript(game)
    Assert.equal(snapshot.mapSymbol, INTERIOR, "the refusal keeps the player in the reception hall")
    Assert.isTrue(
      game.runtime.eventState:isFlagSet(MODIFIED_FLAG),
      "the guard path never reaches the flag-clearing launch sequence"
    )
    Assert.deepEqual(zone:personalSet(), before, "the refusal leaves the saved layout untouched")
    Assert.isFalse(zone:isActive(), "the refusal opens no visit")
  end)
end

-- At stage four the worker launches the real editor: accepted edits
-- stay in the detached draft while the editor lives (the zone owner
-- and the cleared flag do not move), then commit exactly once at
-- normal close. Moving carries the decorated record; replacing
-- destroys it; removing and re-adding the original type does not
-- resurrect it; moving back to the initial order still reports the
-- sticky modified flag to the resuming script.
function T.tests.the_worker_editor_commits_sequential_edits_once_at_close()
  withGame({ decorated = true, unlockLevel = 2 }, function(game)
    Drive.requireScriptModules()
    local zone = game.runtime.safariZone
    local before = zone:personalSet()
    local secondBefore = zone:capture().sets[2]
    local binding, releases = Drive.bindHeadlessCustomizer(game.runtime)

    startWorker(game, 4)
    local host = Drive.waitEditorOpen(game)
    Drive.waitEditorReady(game, host)
    -- Retail ordering runs the gentleman's stage-4 tutorial (which
    -- advances the stage to 5) before the worker talk; this fixture
    -- starts the worker script directly at stage 4, so once the launch
    -- has passed the stage guard the tutorial is already complete.
    game.runtime.eventState:setVar(STAGE_VAR, 5)
    Assert.isFalse(
      game.runtime.eventState:isFlagSet(MODIFIED_FLAG),
      "the worker script clears the modified flag before launch"
    )

    Drive.moveArea(game, host, 0, 2)
    local midEdit = Drive.viewOf(host)
    Assert.isTrue(midEdit.modified, "the moved record marks the draft modified")
    Assert.deepEqual(zone:personalSet(), before, "the live zone reads its old set while the draft edits")
    Assert.isFalse(
      game.runtime.eventState:isFlagSet(MODIFIED_FLAG),
      "the native flag publishes only at successful close"
    )

    Drive.replaceArea(game, host, 2, 8, "yes")
    Drive.replaceArea(game, host, 2, 0, "yes")
    local readded = Drive.viewOf(host)
    Assert.equal(readded.areas[3].areaType, 0, "the original type is re-added to its slot")
    Assert.deepEqual(readded.areas[3].objects, {}, "the re-added record carries no resurrected decorations")
    Drive.moveArea(game, host, 2, 0)

    Drive.exitEditor(game, host)
    finishWorkerScript(game)

    Assert.isTrue(
      game.runtime.eventState:isFlagSet(MODIFIED_FLAG),
      "the script resumes on the sticky modified flag even at the initial order"
    )
    local committed = zone:personalSet()
    Assert.deepEqual(personalTypes(zone), { 0, 7, 1, 5, 3, 6 }, "the committed order matches the edited draft")
    Assert.deepEqual(committed.areas[1].objects, {}, "the replaced slot's decorations stayed destroyed")
    Assert.deepEqual(
      committed.areas[2].objects,
      before.areas[2].objects,
      "untouched decorated slots keep their records"
    )
    Assert.deepEqual(committed.ages, before.ages, "ages stay keyed by area type through every edit")
    Assert.deepEqual(zone:capture().sets[2], secondBefore, "the second local set is not part of the commit")
    game.runtime:unbindSafariAreaCustomizerPreparation(game.runtime, binding)
    Assert.equal(releases(), 1, "the per-open preparation lease releases exactly once")
    Assert.equal(#scriptFaults(game), 0, "the worker round trip faults no script")
  end)
end

-- Cancelling the foreground script while the editor owns the field
-- is not a normal close: the draft (including a completed swap)
-- evaporates, the zone owner and the flag stay as the launch left
-- them, and the lease releases exactly once.
function T.tests.cancelling_the_worker_script_discards_the_uncommitted_draft()
  withGame({ decorated = true, unlockLevel = 2 }, function(game)
    Drive.requireScriptModules()
    local zone = game.runtime.safariZone
    local before = zone:personalSet()
    local binding, releases = Drive.bindHeadlessCustomizer(game.runtime)

    startWorker(game, 4)
    local host = Drive.waitEditorOpen(game)
    Drive.waitEditorReady(game, host)
    -- Retail ordering runs the gentleman's stage-4 tutorial (which
    -- advances the stage to 5) before the worker talk; this fixture
    -- starts the worker script directly at stage 4, so once the launch
    -- has passed the stage guard the tutorial is already complete.
    game.runtime.eventState:setVar(STAGE_VAR, 5)
    Drive.moveArea(game, host, 0, 4)

    local scheduler = assert(game.runtime.scripts.scheduler, "the field owns its script scheduler")
    local environmentId = assert(scheduler:foregroundEnvironmentId(), "the worker script owns the foreground")
    scheduler:cancelEnvironment(environmentId, "acceptance injected owner cancellation")
    game:advanceUntil("the cancelled worker releases the field", function(snapshot)
      return snapshot.foregroundScript == nil and not snapshot.fieldLocked and not snapshot.dialogue.modal
    end, 480)

    Assert.isFalse(host:isActive(), "cancellation releases the owned editor child")
    Assert.deepEqual(zone:personalSet(), before, "a cancelled editor publishes no layout")
    Assert.isFalse(game.runtime.eventState:isFlagSet(MODIFIED_FLAG), "a cancelled editor never sets the modified flag")
    Assert.equal(releases(), 1, "the per-open lease releases exactly once on cancellation")
    Assert.equal(#scriptFaults(game), 0, "an owner cancellation is not a script fault")
    game.runtime:unbindSafariAreaCustomizerPreparation(game.runtime, binding)
  end)
end

-- A layout committed at editor close persists through an ordinary
-- save and picks the physical chunk of the next paid visit: the
-- swapped first slot streams its new area chunk, and no stale
-- coverage from the pre-edit layout survives re-entry.
function T.tests.a_committed_layout_persists_and_streams_on_the_next_visit()
  withGame({ decorated = true, unlockLevel = 2, money = 2000 }, function(game)
    Drive.requireScriptModules()
    local zone = game.runtime.safariZone
    local binding, releases = Drive.bindHeadlessCustomizer(game.runtime)

    startWorker(game, 4)
    local host = Drive.waitEditorOpen(game)
    Drive.waitEditorReady(game, host)
    -- Retail ordering runs the gentleman's stage-4 tutorial (which
    -- advances the stage to 5) before the worker talk; this fixture
    -- starts the worker script directly at stage 4, so once the launch
    -- has passed the stage guard the tutorial is already complete.
    game.runtime.eventState:setVar(STAGE_VAR, 5)
    Drive.moveArea(game, host, 0, 5)
    Drive.exitEditor(game, host)
    finishWorkerScript(game)
    game.runtime:unbindSafariAreaCustomizerPreparation(game.runtime, binding)
    Assert.equal(releases(), 1, "the editing open releases its lease exactly once")
    Assert.deepEqual(personalTypes(zone), { 6, 7, 1, 5, 3, 0 }, "the swap commits at close")

    game.runtime.saveCoordinator:save()
    local stored = assert(game.runtime.saveStore:load(game.runtime.saveId), "the post-edit save publishes")
    local storedTypes = {}
    for index, area in ipairs(stored.safari.sets[1].areas) do
      storedTypes[index] = area.areaType
    end
    Assert.deepEqual(storedTypes, { 6, 7, 1, 5, 3, 0 }, "the persisted layout carries the committed swap")
    -- The manual-save message holds the field briefly after publishing;
    -- let it close so the admission press reaches the receptionist.
    game:advanceUntil("the manual save dialogue closes", function(snapshot)
      return not snapshot.dialogue.modal
    end, 240)

    enterZone(game)
    local coverage = assert(
      game.runtime.physicalCoverage or (game.runtime.runtimeMap and game.runtime.runtimeMap.coverage),
      "the zone exterior owns physical coverage"
    )
    local cell = assert(FieldCellCache.find(coverage.index, 212, 1, 1), "the first slot resolves after re-entry")
    Assert.equal(cell.landDataMemberId, 658, "the first slot streams its committed chunk (652 + 6)")
    local lastCell = assert(FieldCellCache.find(coverage.index, 212, 3, 2), "the last slot resolves after re-entry")
    Assert.equal(lastCell.landDataMemberId, 652, "the last slot streams its committed chunk (652 + 0)")
  end)
end

-- Synthetic committed Cancel mask for pointer journeys: opaque
-- only at the rect center and far corner, transparent everywhere
-- else in the rect, so native tap points prove the guard exactly.
local function syntheticCancelMask()
  local rows = {}
  for row = 1, 24 do
    local bits = {}
    for column = 1, 64 do
      bits[column] = "0"
    end
    rows[row] = bits
  end
  rows[13][33] = "1"
  rows[24][64] = "1"
  local mask = {}
  for row = 1, 24 do
    mask[row] = table.concat(rows[row])
  end
  return mask
end

local OPAQUE_POINT = { x = 224, y = 180 }
local TRANSPARENT_POINT = { x = 200, y = 175 }

local function openEditor(game)
  startWorker(game, 4)
  local host = Drive.waitEditorOpen(game)
  Drive.waitEditorReady(game, host)
  game.runtime.eventState:setVar(STAGE_VAR, 5)
  Drive.waitSettled(game, host)
  return host
end

-- Every stage carrying Cancel admits only opaque native pixels:
-- an opaque tap backs out of the area and move stages exactly
-- like button Cancel, a transparent tap (even dragged into the
-- opaque pixel) changes no stage and exits nothing, and only the
-- surviving opaque tap leaves from the slot stage.
function T.tests.cancel_taps_admit_only_opaque_pixels_in_every_stage()
  withGame({ decorated = true, unlockLevel = 2, touch = true }, function(game)
    Drive.requireScriptModules()
    local binding, releases = Drive.bindHeadlessCustomizer(game.runtime, syntheticCancelMask())
    local host = openEditor(game)
    Assert.equal(Drive.viewOf(host).inputMode, "buttons", "the editor opens in button modality")

    -- Lane proof: an opaque tap in the area stage backs out to the
    -- slots, exactly like button Cancel from that stage.
    Drive.openSlotMenu(game, host, 0)
    Drive.chooseSlotMenu(game, host, 0)
    Drive.waitView(game, host, "the area stage", function(view)
      return view.stage == "selectArea"
    end)
    Drive.waitSettled(game, host)
    Drive.tapNative(game, host, OPAQUE_POINT.x, OPAQUE_POINT.y, "area-opaque")
    local view = Drive.waitSettled(game, host)
    Assert.equal(view.stage, "selectSlot", "an opaque Cancel tap backs out of the area stage")
    Assert.isFalse(view.exiting == true, "backing out of the area stage never exits")

    -- Transparent tap in the area stage: stage and editor hold,
    -- modality switches to touch, and a drag from that rejected
    -- down into the opaque pixel still activates nothing.
    Drive.openSlotMenu(game, host, 0)
    Drive.chooseSlotMenu(game, host, 0)
    Drive.waitView(game, host, "the area stage again", function(candidate)
      return candidate.stage == "selectArea"
    end)
    Drive.waitSettled(game, host)
    Drive.tapNative(game, host, TRANSPARENT_POINT.x, TRANSPARENT_POINT.y, "area-transparent")
    view = Drive.waitSettled(game, host)
    Assert.equal(view.stage, "selectArea", "a transparent Cancel tap keeps the area stage")
    Assert.equal(view.inputMode, "touch", "the rejected tap still switches to touch modality")
    Drive.pointerAtNative(game, host, "down", TRANSPARENT_POINT.x, TRANSPARENT_POINT.y, "area-drag")
    Drive.pointerAtNative(game, host, "move", OPAQUE_POINT.x, OPAQUE_POINT.y, "area-drag")
    Drive.pointerAtNative(game, host, "up", OPAQUE_POINT.x, OPAQUE_POINT.y, "area-drag")
    view = Drive.waitSettled(game, host)
    Assert.equal(view.stage, "selectArea", "dragging a rejected down into an opaque pixel activates nothing")
    Drive.tapNative(game, host, OPAQUE_POINT.x, OPAQUE_POINT.y, "area-opaque-again")
    view = Drive.waitSettled(game, host)
    Assert.equal(view.stage, "selectSlot", "a fresh opaque tap backs out of the area stage")

    -- Move stage: transparent holds move mode, the opaque far
    -- corner aborts to the slots without swapping anything.
    Drive.openSlotMenu(game, host, 0)
    Drive.chooseSlotMenu(game, host, 1)
    Drive.waitView(game, host, "move mode", function(candidate)
      return candidate.stage == "moveArea"
    end)
    Drive.waitSettled(game, host)
    Drive.tapNative(game, host, TRANSPARENT_POINT.x, TRANSPARENT_POINT.y, "move-transparent")
    view = Drive.waitSettled(game, host)
    Assert.equal(view.stage, "moveArea", "a transparent Cancel tap keeps move mode")
    Drive.tapNative(game, host, 255, 191, "move-corner")
    view = Drive.waitSettled(game, host)
    Assert.equal(view.stage, "selectSlot", "the opaque corner aborts move mode to the slots")
    Assert.deepEqual(personalTypes(game.runtime.safariZone), { 0, 7, 1, 5, 3, 6 }, "the aborted move commits no swap")

    -- Slot stage: transparent holds the editor open; the opaque
    -- tap exits through the ordinary close and commits nothing.
    Drive.tapNative(game, host, TRANSPARENT_POINT.x, TRANSPARENT_POINT.y, "slot-transparent")
    view = Drive.waitSettled(game, host)
    Assert.equal(view.stage, "selectSlot", "a transparent Cancel tap keeps the slot stage")
    Assert.isFalse(view.exiting == true, "a transparent Cancel tap never exits")
    Assert.isTrue(host:isActive(), "the editor stays open after a rejected Cancel tap")
    Drive.tapNative(game, host, OPAQUE_POINT.x, OPAQUE_POINT.y, "slot-opaque")
    Drive.waitView(game, host, "the exit fade", function(candidate)
      return candidate.exiting == true
    end)
    finishWorkerScript(game)
    Assert.isFalse(
      game.runtime.eventState:isFlagSet(MODIFIED_FLAG),
      "a no-edit pixel exit leaves the modified flag cleared"
    )
    game.runtime:unbindSafariAreaCustomizerPreparation(game.runtime, binding)
    Assert.equal(releases(), 1, "the per-open preparation lease releases exactly once")
  end)
end

-- The locked editor carries the same guard: a transparent Cancel
-- tap holds the slot stage (and switches modality), an opaque tap
-- exits, and button Cancel keeps its own unguarded exit.
function T.tests.cancel_taps_admit_only_opaque_pixels_when_locked()
  withGame({ decorated = true, unlockLevel = 0, touch = true }, function(game)
    Drive.requireScriptModules()
    local binding, releases = Drive.bindHeadlessCustomizer(game.runtime, syntheticCancelMask())
    local host = openEditor(game)
    Assert.isFalse(Drive.viewOf(host).objectsUnlocked, "the locked editor hides its counts")
    Drive.tapNative(game, host, TRANSPARENT_POINT.x, TRANSPARENT_POINT.y, "locked-transparent")
    local view = Drive.waitSettled(game, host)
    Assert.isFalse(view.exiting == true, "a transparent Cancel tap never exits the locked editor")
    Assert.equal(view.inputMode, "touch", "the rejected tap still switches to touch modality")
    Drive.tapNative(game, host, OPAQUE_POINT.x, OPAQUE_POINT.y, "locked-opaque")
    Drive.waitView(game, host, "the exit fade", function(candidate)
      return candidate.exiting == true
    end)
    finishWorkerScript(game)
    game.runtime:unbindSafariAreaCustomizerPreparation(game.runtime, binding)
    Assert.equal(releases(), 1, "the per-open preparation lease releases exactly once")
  end)
end

return T
