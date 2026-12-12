-- Native Safari area arrangement editor semantics over one detached
-- personal set: sequential replacement destroys the slot record,
-- moving swaps full records, ages stay keyed by area type, the sticky
-- modified result survives a round trip back to the initial order,
-- and nothing touches the caller's set until the single terminal
-- result. The controller is driven through the same semantic button
-- events the production screen forwards (confirm, cancel, navigate),
-- and every assertion reads the published view or the terminal
-- result. No ROM, no renderer: the owner boundary under test is the
-- native state machine itself.

local Assert = require("tests.support.Assert")

local T = {
  metadata = {
    tags = { "safari" },
  },
  tests = {},
}

-- Loads the controller that does not exist yet at this baseline. The
-- failure names the missing behavior instead of surfacing as a suite
-- load error, so the pre-implementation red stays attributable.
---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage, 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

local function controllerModule()
  return requireFeature(
    "game.hgss.src.safari.SafariAreaCustomizerController",
    "the safari area customizer controller does not exist yet: the native editor state machine cannot run"
  )
end

local OBJECT_DATA = {
  [1] = { objectType = 1 },
  [2] = { objectType = 1 },
  [3] = { objectType = 0 },
  [4] = { objectType = 4 },
  [5] = { objectType = 2 },
  [6] = { objectType = 3 },
  [7] = { objectType = 4 },
}

local function placedObject(id, seed)
  return { id = id, x = seed, y = seed + 1, z = seed + 2 }
end

-- A decorated six-area set: distinct types, distinct objects in the
-- first two slots, and a distinct age per area type.
local function decoratedSet()
  local ages = {}
  for areaType = 0, 11 do
    ages[areaType] = 10 + areaType * 7
  end
  return {
    areas = {
      { areaType = 0, objects = { placedObject(1, 10), placedObject(2, 20), placedObject(3, 30) } },
      { areaType = 7, objects = { placedObject(5, 40), placedObject(4, 50) } },
      { areaType = 1, objects = {} },
      { areaType = 5, objects = {} },
      { areaType = 3, objects = {} },
      { areaType = 6, objects = {} },
    },
    ages = ages,
  }
end

local PROMPT_SHAPE = {
  width = 48,
  height = 32,
  yes = { normal = {}, selected = {} },
  no = { normal = {}, selected = {} },
}

local function openController(set, objectsUnlocked)
  local Controller = controllerModule()
  return Controller.new({
    set = set,
    objectsUnlocked = objectsUnlocked,
    objectData = OBJECT_DATA,
    promptShape = PROMPT_SHAPE,
  })
end

local function send(controller, event)
  controller:updateFixed({ event })
  return controller:view()
end

local function settle(controller)
  for _ = 1, 240 do
    local view = controller:view()
    local promptPending = view.prompt ~= nil and view.prompt.pending == true
    if view.animating == false and not promptPending and view.menuLatchedIndex == nil then
      return view
    end
    controller:updateFixed({})
  end
  error("the customizer animations never settle", 0)
end

local function navigate(controller, direction)
  send(controller, { type = "navigate", direction = direction })
  return settle(controller)
end

local function confirm(controller)
  send(controller, { type = "confirm" })
  return settle(controller)
end

local function cancel(controller)
  send(controller, { type = "cancel" })
  return settle(controller)
end

local function focusSlot(controller, slot)
  local view = settle(controller)
  Assert.equal(view.stage, "selectSlot", "slot focus starts from the slot stage")
  for _ = 1, 24 do
    if view.selectedSlot == slot then
      return view
    end
    local column, row = view.selectedSlot % 3, math.floor(view.selectedSlot / 3)
    local targetColumn, targetRow = slot % 3, math.floor(slot / 3)
    if column < targetColumn then
      view = navigate(controller, "right")
    elseif column > targetColumn then
      view = navigate(controller, "left")
    elseif row < targetRow then
      view = navigate(controller, "down")
    else
      view = navigate(controller, "up")
    end
  end
  error("the slot cursor never reaches slot " .. slot)
end

local function openSlotMenu(controller, slot)
  focusSlot(controller, slot)
  local view = confirm(controller)
  Assert.equal(view.stage, "slotMenu", "confirming a slot opens its menu")
  return view
end

local function chooseSlotMenu(controller, index)
  for _ = 1, index do
    send(controller, { type = "navigate", direction = "down" })
    settle(controller)
  end
  return confirm(controller)
end

local function focusArea(controller, areaType)
  local targetPage, targetCursor = math.floor(areaType / 6), areaType % 6
  local view = settle(controller)
  Assert.equal(view.stage, "selectArea", "area focus starts from the area stage")
  for _ = 1, 40 do
    view = controller:view()
    if view.page == targetPage and view.cursorPos == targetCursor then
      return view
    end
    if view.page < targetPage then
      view = navigate(controller, "right")
    elseif view.page > targetPage then
      view = navigate(controller, "left")
    else
      local column, row = view.cursorPos % 3, math.floor(view.cursorPos / 3)
      local targetColumn, targetRow = targetCursor % 3, math.floor(targetCursor / 3)
      if column < targetColumn then
        view = navigate(controller, "right")
      elseif column > targetColumn then
        view = navigate(controller, "left")
      elseif row < targetRow then
        view = navigate(controller, "down")
      else
        view = navigate(controller, "up")
      end
    end
  end
  error("the area cursor never reaches area type " .. areaType, 0)
end

local function replaceArea(controller, slot, areaType, answer)
  openSlotMenu(controller, slot)
  local view = chooseSlotMenu(controller, 0)
  Assert.equal(view.stage, "selectArea", "the replace menu row opens the area stage")
  focusArea(controller, areaType)
  -- Choose once (the shared prompt opens); answering works on the
  -- prompt's own vertical vocabulary before the confirming press
  -- latches and blinks, so settle through that interval here.
  send(controller, { type = "confirm" })
  view = controller:view()
  if view.stage == "confirmArea" then
    if answer == "no" then
      send(controller, { type = "navigate", direction = "down" })
    end
    view = confirm(controller)
  else
    view = settle(controller)
  end
  return view
end

local function moveArea(controller, fromSlot, toSlot)
  openSlotMenu(controller, fromSlot)
  local view = chooseSlotMenu(controller, 1)
  Assert.equal(view.stage, "moveArea", "the move menu row opens move mode")
  for _ = 1, 24 do
    if view.cursorPos == toSlot then
      break
    end
    local column, row = view.cursorPos % 3, math.floor(view.cursorPos / 3)
    local targetColumn, targetRow = toSlot % 3, math.floor(toSlot / 3)
    if column < targetColumn then
      view = navigate(controller, "right")
    elseif column > targetColumn then
      view = navigate(controller, "left")
    elseif row < targetRow then
      view = navigate(controller, "down")
    else
      view = navigate(controller, "up")
    end
  end
  view = confirm(controller)
  Assert.equal(view.stage, "selectSlot", "a completed swap returns to the slot stage")
  return view
end

local function draftTypes(controller)
  local types = {}
  for index, area in ipairs(controller:view().areas) do
    types[index] = area.areaType
  end
  return types
end

-- Direct activations name their subject (slot, area type, menu
-- row, prompt choice) and land in the same tick; the view carries
-- live animation progress and the current input modality.
function T.tests.direct_activation_and_animation_progress()
  local controller = openController(decoratedSet(), true)
  local view = send(controller, { type = "activateSlot", slot = 1 })
  view = settle(controller)
  Assert.equal(view.stage, "slotMenu", "direct slot activation opens its menu")
  Assert.equal(view.selectedSlot, 1, "the named slot is selected")
  view = send(controller, { type = "activateMenu", index = 0 })
  view = settle(controller)
  Assert.equal(view.stage, "selectArea", "direct menu activation opens the picker")
  view = send(controller, { type = "activateArea", areaType = 8 })
  view = settle(controller)
  Assert.equal(view.stage, "confirmArea", "direct area activation opens the confirmation")
  Assert.equal(view.page, 1, "the named area type selects its page")
  send(controller, { type = "confirmChoice", yes = true })
  view = controller:view()
  Assert.isTrue(
    view.prompt ~= nil and view.prompt.pending == true,
    "the prompt choice latches through its confirmation blink first"
  )
  -- The blink elapses on empty ticks, then the replacement scroll
  -- starts: the view carries live animation progress throughout.
  for _ = 1, 16 do
    controller:updateFixed({})
    view = controller:view()
    if view.animating then
      break
    end
  end
  Assert.equal(view.animating, true, "the replacement scroll starts after the blink")
  Assert.equal(view.animKind, "pageScroll", "the view names the running animation kind")
  Assert.isTrue(view.animProgress >= 0 and view.animProgress < 1, "progress starts inside the animation")
  view = settle(controller)
  Assert.equal(view.stage, "selectSlot", "the scroll lands back on the slots")
  Assert.equal(view.areas[2].areaType, 8, "the named area replaced the slot record")
  controller:noteInputMode("touch")
  Assert.equal(controller:view().inputMode, "touch", "the modality follows touch input")
end

-- A slot-menu confirm only latches the row: the choice rests
-- through the eight-tick palette blink (input dropped) and applies
-- afterwards, for both the button and touch activations.
function T.tests.slot_menu_choice_latches_through_its_blink_before_applying()
  local controller = openController(decoratedSet(), true)
  local view = openSlotMenu(controller, 0)
  Assert.isNil(view.menuLatchedIndex, "an open menu has latched nothing")
  view = send(controller, { type = "navigate", direction = "down" })
  view = send(controller, { type = "confirm" })
  Assert.equal(view.stage, "slotMenu", "confirming latches instead of applying at once")
  Assert.equal(view.menuLatchedIndex, 1, "the latched row is published to the renderer")
  Assert.isTrue(view.menuBlinkSelected, "the blink starts on the selected palette")
  view = send(controller, { type = "navigate", direction = "down" })
  Assert.equal(view.menuIndex, 1, "input during the blink is dropped")
  Assert.equal(view.stage, "slotMenu", "the choice has not applied yet")
  for _ = 1, 7 do
    view = send(controller, {})
  end
  Assert.equal(view.stage, "slotMenu", "the blink has not elapsed yet")
  view = send(controller, {})
  Assert.equal(view.stage, "moveArea", "the latched move row applies when the blink elapses")
  Assert.isNil(view.menuLatchedIndex, "applying clears the latch")

  local touch = openController(decoratedSet(), true)
  openSlotMenu(touch, 0)
  view = send(touch, { type = "activateMenu", index = 2 })
  Assert.equal(view.menuLatchedIndex, 2, "a touch tap latches its row")
  Assert.equal(view.stage, "slotMenu", "the tap rests through the blink too")
  view = settle(touch)
  Assert.equal(view.stage, "selectSlot", "the latched cancel row returns to the slots")
end

function T.tests.the_opening_view_counts_objects_by_category_only_once_unlocked()
  local unlocked = openController(decoratedSet(), true)
  local view = unlocked:view()
  Assert.equal(view.stage, "selectSlot", "the editor opens on the six-slot overview")
  Assert.equal(view.selectedSlot, 0, "the first slot starts selected")
  Assert.equal(view.page, 0, "the area stage starts on its first page")
  Assert.isFalse(view.modified, "a fresh editor is unmodified")
  Assert.isTrue(view.objectsUnlocked, "the unlock snapshot rides the view")
  -- Slot 0 holds two type-1 objects and one other object: counts are
  -- per record by category, in plains, forest, peak, water, other
  -- order, never boosted points.
  Assert.deepEqual(view.counts, { 2, 0, 0, 0, 1 }, "counts tally records by object category")

  local locked = openController(decoratedSet(), false)
  local lockedView = locked:view()
  Assert.isFalse(lockedView.objectsUnlocked, "the locked snapshot rides the view")
  Assert.isNil(lockedView.counts, "object counts stay hidden before unlock")
end

function T.tests.slot_cursor_wraps_within_its_row_and_toggles_rows()
  local controller = openController(decoratedSet(), true)
  focusSlot(controller, 2)
  local view = navigate(controller, "right")
  Assert.equal(view.selectedSlot, 0, "right wraps the column inside the row")
  view = navigate(controller, "down")
  Assert.equal(view.selectedSlot, 3, "down toggles to the second row")
  view = navigate(controller, "left")
  Assert.equal(view.selectedSlot, 5, "left wraps the column inside the row")
  view = navigate(controller, "up")
  Assert.equal(view.selectedSlot, 2, "up toggles back to the first row")
end

function T.tests.an_accepted_replacement_destroys_the_slot_record_and_stays_draft_only()
  local set = decoratedSet()
  local controller = openController(set, true)
  local view = replaceArea(controller, 0, 8, "yes")
  Assert.equal(view.stage, "selectSlot", "a confirmed replacement returns to the slots")
  Assert.isTrue(view.modified, "an accepted replacement marks the editor modified")
  Assert.deepEqual(draftTypes(controller), { 8, 7, 1, 5, 3, 6 }, "only the chosen slot changes type")
  Assert.deepEqual(
    controller:view().areas[1].objects,
    {},
    "replacement clears the slot decorations instead of carrying them"
  )
  Assert.deepEqual(
    set.areas[1].objects,
    decoratedSet().areas[1].objects,
    "the caller's set keeps its records until the terminal commit"
  )
  Assert.deepEqual(controller:view().ages, set.ages, "ages stay keyed by area type across a replacement")
end

function T.tests.a_declined_confirmation_preserves_the_record_and_the_modified_flag()
  local set = decoratedSet()
  local controller = openController(set, true)
  local view = replaceArea(controller, 0, 8, "no")
  Assert.equal(view.stage, "selectArea", "declining returns to the area stage")
  Assert.isFalse(view.modified, "a declined replacement never marks modified")
  Assert.deepEqual(
    controller:view().areas[1],
    set.areas[1],
    "declining keeps the decorated record intact"
  )
end

function T.tests.a_locked_editor_replaces_immediately_without_confirmation()
  local controller = openController(decoratedSet(), false)
  local view = replaceArea(controller, 1, 9, "yes")
  Assert.equal(view.stage, "selectSlot", "a locked replacement applies without a prompt")
  Assert.isTrue(view.modified, "a locked replacement still marks modified")
  Assert.deepEqual(draftTypes(controller), { 0, 9, 1, 5, 3, 6 }, "the locked slot takes the chosen type")
  Assert.deepEqual(controller:view().areas[2].objects, {}, "the locked replacement clears decorations")
end

function T.tests.choosing_the_current_type_changes_nothing_and_an_occupied_type_replaces_only_the_chosen_slot()
  local set = decoratedSet()
  local controller = openController(set, true)
  local view = replaceArea(controller, 0, 0, "yes")
  Assert.equal(view.stage, "selectArea", "the slot's own type is not re-chosen")
  Assert.isFalse(view.modified, "a same-type choice never marks modified")
  Assert.deepEqual(controller:view().areas[1], set.areas[1], "a same-type choice preserves the record")
  view = cancel(controller)
  Assert.equal(view.stage, "selectSlot", "backing out of the area stage returns to the slots")

  -- Type 7 already occupies slot 1: native replacement guards only
  -- the chosen slot, so slot 0 initializes a fresh type-7 record
  -- and slot 1 keeps its own decorated record untouched.
  view = replaceArea(controller, 0, 7, "yes")
  Assert.isTrue(view.modified, "replacing with an occupied type still marks modified")
  Assert.deepEqual(
    draftTypes(controller),
    { 7, 7, 1, 5, 3, 6 },
    "the chosen slot initializes fresh beside the sibling's same type"
  )
  Assert.deepEqual(controller:view().areas[1].objects, {}, "the replaced slot starts with cleared objects")
  Assert.deepEqual(
    controller:view().areas[2],
    set.areas[2],
    "the sibling slot of the same type keeps its whole record"
  )
end

function T.tests.moving_swaps_full_records_and_cancelled_moves_change_nothing()
  local set = decoratedSet()
  local controller = openController(set, true)
  local view = moveArea(controller, 0, 2)
  Assert.isTrue(view.modified, "a completed swap marks the editor modified")
  Assert.deepEqual(draftTypes(controller), { 1, 7, 0, 5, 3, 6 }, "the swap exchanges the two slot types")
  Assert.deepEqual(
    controller:view().areas[3].objects,
    set.areas[1].objects,
    "decorations travel with the moved record"
  )
  Assert.deepEqual(controller:view().areas[1].objects, {}, "the destination record moved out whole")
  Assert.deepEqual(controller:view().ages, set.ages, "ages stay keyed by type across a swap")

  local cancelled = openController(decoratedSet(), true)
  openSlotMenu(cancelled, 0)
  chooseSlotMenu(cancelled, 1)
  navigate(cancelled, "right")
  local afterCancel = cancel(cancelled)
  Assert.equal(afterCancel.stage, "selectSlot", "cancelling move mode returns to the slots")
  Assert.isFalse(afterCancel.modified, "a cancelled move never marks modified")
  Assert.deepEqual(draftTypes(cancelled), { 0, 7, 1, 5, 3, 6 }, "a cancelled move keeps every record")

  local sameSlot = openController(decoratedSet(), true)
  openSlotMenu(sameSlot, 4)
  chooseSlotMenu(sameSlot, 1)
  local afterSame = confirm(sameSlot)
  Assert.equal(afterSame.stage, "selectSlot", "moving onto the same slot ends move mode")
  Assert.isFalse(afterSame.modified, "a same-slot move never marks modified")
end

-- The swap exchanges records at the animation midpoint (between
-- the outgoing and returning halves), not at completion: halfway
-- through, the draft already shows the exchanged areas while the
-- selection still rests on the source slot until the finish.
function T.tests.swap_exchanges_records_at_the_animation_midpoint()
  local controller = openController(decoratedSet(), true)
  openSlotMenu(controller, 0)
  chooseSlotMenu(controller, 1)
  navigate(controller, "right")
  send(controller, { type = "confirm" })
  local view = controller:view()
  Assert.isTrue(view.animating, "the swap animation runs")
  Assert.deepEqual(draftTypes(controller), { 0, 7, 1, 5, 3, 6 }, "records still sit in their slots at swap start")
  for _ = 1, 9 do
    controller:updateFixed({})
  end
  view = controller:view()
  Assert.isTrue(view.animating, "the returning half still runs")
  Assert.deepEqual(draftTypes(controller), { 7, 0, 1, 5, 3, 6 }, "records exchange at the midpoint")
  Assert.equal(view.selectedSlot, 0, "the selection follows only at completion")
  Assert.isTrue(view.modified, "the midpoint exchange marks the editor modified")
  view = settle(controller)
  Assert.equal(view.selectedSlot, 1, "completion moves the selection to the destination")
  Assert.equal(view.stage, "selectSlot", "completion returns to the slots")
end

-- One action per published plan: a second confirm in the same tick
-- batch as the slot-menu opening is dropped with the superseded
-- plan instead of choosing a menu row against the new stage.
function T.tests.a_stage_change_drops_the_rest_of_the_tick_batch()
  local controller = openController(decoratedSet(), true)
  controller:updateFixed({ { type = "confirm" }, { type = "confirm" } })
  local view = controller:view()
  Assert.equal(view.stage, "slotMenu", "the first confirm opens the menu")
  Assert.isFalse(view.animating, "the batched second confirm never runs")
  view = settle(controller)
  Assert.equal(view.stage, "slotMenu", "the menu stays open for the next tick's input")
end

function T.tests.removing_and_readding_a_type_never_resurrects_its_decorations()
  local controller = openController(decoratedSet(), true)
  replaceArea(controller, 0, 8, "yes")
  local view = replaceArea(controller, 0, 0, "yes")
  Assert.equal(view.stage, "selectSlot", "the re-added replacement returns to the slots")
  Assert.deepEqual(draftTypes(controller), { 0, 7, 1, 5, 3, 6 }, "the original type is restored")
  Assert.deepEqual(
    controller:view().areas[1].objects,
    {},
    "the re-added type starts with no decorations: the removed record stays removed"
  )
  Assert.isTrue(view.modified, "accepted edits stay modified even when the type returns")
end

function T.tests.the_modified_flag_is_sticky_across_a_round_trip_to_the_initial_order()
  local set = decoratedSet()
  local controller = openController(set, true)
  moveArea(controller, 0, 5)
  local view = moveArea(controller, 5, 0)
  Assert.deepEqual(draftTypes(controller), { 0, 7, 1, 5, 3, 6 }, "the round trip restores the initial order")
  Assert.isTrue(view.modified, "modified is sticky, never recomputed from the final order")
  Assert.deepEqual(controller:view().areas[1].objects, set.areas[1].objects, "the round trip restores records whole")
end

-- Explicit page arrows (native HandleAreaTouch): Next opens the
-- next page at cursor 0 and Previous opens the prior page at
-- cursor 5; disabled arrows at the first/last page decline. This
-- is a page command, never a one-cell directional step.
function T.tests.page_arrows_are_explicit_page_commands()
  local controller = openController(decoratedSet(), true)
  openSlotMenu(controller, 0)
  local view = chooseSlotMenu(controller, 0)
  Assert.equal(view.page, 0, "the picker opens on the first page")
  Assert.equal(view.cursorPos, 0, "the picker opens on the first cell")

  view = send(controller, { type = "activatePageNext" })
  Assert.equal(view.page, 1, "Next turns to the second page at once")
  Assert.equal(view.cursorPos, 0, "Next lands the cursor on the first cell, not the next cell")
  Assert.isTrue(view.animating, "the page change animates")
  view = settle(controller)

  view = send(controller, { type = "activatePageNext" })
  Assert.equal(view.page, 1, "Next declines on the last page")
  Assert.equal(view.cursorPos, 0, "a declined Next keeps the cursor")
  Assert.isFalse(view.animating, "a declined Next starts no animation")

  view = send(controller, { type = "activatePagePrev" })
  Assert.equal(view.page, 0, "Previous turns back to the first page")
  Assert.equal(view.cursorPos, 5, "Previous lands the cursor on the sixth cell")
  view = settle(controller)

  view = send(controller, { type = "activatePagePrev" })
  Assert.equal(view.page, 0, "Previous declines on the first page")
  Assert.equal(view.cursorPos, 5, "a declined Previous keeps the cursor")
end

-- The shared prompt owns the confirmation: choosing opens it on
-- yes, horizontal edges never move it, the confirming press
-- latches (no second action slips through the blink), and the
-- replacement applies exactly once when the blink elapses. B
-- selects No through the same latch.
function T.tests.confirmation_latches_through_the_shared_prompt_blink()
  local controller = openController(decoratedSet(), true)
  openSlotMenu(controller, 0)
  chooseSlotMenu(controller, 0)
  focusArea(controller, 8)
  local view = send(controller, { type = "confirm" })
  Assert.equal(view.stage, "confirmArea", "choosing opens the confirmation")
  Assert.isTrue(view.prompt ~= nil and view.prompt.active, "the shared prompt is active")
  Assert.equal(view.prompt.selected, "yes", "the prompt opens on yes")
  Assert.isFalse(view.prompt.pending, "nothing is latched before the confirming press")

  send(controller, { type = "navigate", direction = "right" })
  Assert.equal(controller:view().prompt.selected, "yes", "horizontal edges never move the vertical prompt")
  send(controller, { type = "navigate", direction = "down" })
  Assert.equal(controller:view().prompt.selected, "no", "a vertical edge toggles to no")
  send(controller, { type = "navigate", direction = "up" })
  Assert.equal(controller:view().prompt.selected, "yes", "either vertical edge toggles back")

  send(controller, { type = "confirm" })
  view = controller:view()
  Assert.isTrue(view.prompt ~= nil and view.prompt.pending == true, "the confirming press latches")
  Assert.equal(view.stage, "confirmArea", "the stage holds through the blink")
  Assert.deepEqual(draftTypes(controller), { 0, 7, 1, 5, 3, 6 }, "nothing applies during the blink")
  send(controller, { type = "navigate", direction = "down" })
  send(controller, { type = "confirm" })
  Assert.equal(controller:view().stage, "confirmArea", "no second action slips through the latched blink")

  view = settle(controller)
  Assert.equal(view.stage, "selectSlot", "the latched yes applies and scrolls home")
  Assert.deepEqual(draftTypes(controller), { 8, 7, 1, 5, 3, 6 }, "the replacement applies exactly once")
  Assert.isTrue(view.modified, "the latched yes marks modified")

  -- B selects No through the same latch on a fresh editor.
  local declined = openController(decoratedSet(), true)
  openSlotMenu(declined, 0)
  chooseSlotMenu(declined, 0)
  focusArea(declined, 8)
  send(declined, { type = "confirm" })
  Assert.equal(declined:view().stage, "confirmArea", "choosing opens the confirmation again")
  send(declined, { type = "cancel" })
  local declinedView = settle(declined)
  Assert.equal(declinedView.stage, "selectArea", "B selects no and returns to the picker")
  Assert.deepEqual(draftTypes(declined), { 0, 7, 1, 5, 3, 6 }, "B preserves the draft record")
  Assert.isFalse(declinedView.modified, "B never marks modified")
end

function T.tests.page_wrapping_and_animation_gating_follow_the_native_area_grid()
  local controller = openController(decoratedSet(), true)
  openSlotMenu(controller, 0)
  local view = chooseSlotMenu(controller, 0)
  Assert.equal(view.stage, "selectArea", "the replace row opens the area stage")
  focusArea(controller, 5)
  view = navigate(controller, "right")
  Assert.equal(view.page, 1, "right past the sixth cell turns the page")
  Assert.equal(view.cursorPos, 0, "the new page starts at its first cell")
  view = navigate(controller, "left")
  Assert.equal(view.page, 0, "left before the first cell returns a page")
  Assert.equal(view.cursorPos, 5, "the previous page ends at its sixth cell")

  -- While an animation gates input, a confirm press answers nothing:
  -- no slot menu opens behind the page change.
  send(controller, { type = "navigate", direction = "right" })
  Assert.isTrue(controller:view().animating, "the page change runs its animation")
  send(controller, { type = "confirm" })
  view = settle(controller)
  Assert.equal(view.stage, "selectArea", "input during the animation is gated, not queued")
end

function T.tests.normal_exit_publishes_the_detached_set_and_modified_exactly_once()
  local set = decoratedSet()
  local controller = openController(set, true)
  Assert.isNil(controller:takeResult(), "no result publishes while the editor is open")
  moveArea(controller, 1, 4)
  focusSlot(controller, 0)
  cancel(controller)
  local result = assert(controller:takeResult(), "normal exit publishes its result")
  Assert.isTrue(result.modified, "the result carries the sticky modified flag")
  Assert.deepEqual(
    result.set.areas[5].objects,
    set.areas[2].objects,
    "the committed record keeps the decorations that moved with it"
  )
  Assert.equal(result.set.areas[5].areaType, 7, "the moved type lands in its destination slot")
  Assert.deepEqual(result.set.ages, set.ages, "the committed ages are keyed by type, untouched by slots")
  Assert.isNil(controller:takeResult(), "the result publishes exactly once")
  Assert.deepEqual(set.areas[2].areaType, 7, "the caller's set still reads its original slot until commit")

  local untouched = openController(decoratedSet(), true)
  cancel(untouched)
  local noop = assert(untouched:takeResult(), "a no-edit exit still publishes")
  Assert.isFalse(noop.modified, "a no-edit exit reports unmodified")
  Assert.deepEqual(noop.set, decoratedSet(), "a no-edit exit returns the set unchanged")
end

-- Transition views publish the facts modal visibility derives
-- from: applying the latched replace row clears the latch and
-- starts the outgoing page scroll (the list is gone while the
-- stage still names the slot menu), accepting a confirmation
-- disposes the prompt before the return scroll (no prompt, no
-- latched target, stage still naming the outgoing mode), and a
-- page change carries the outgoing page and cursor until it lands.
function T.tests.transition_views_publish_modal_lifetime_facts()
  local controller = openController(decoratedSet(), true)
  openSlotMenu(controller, 0)
  local view = send(controller, { type = "confirm" })
  Assert.equal(view.menuLatchedIndex, 0, "the replace row latches first")
  for _ = 1, 16 do
    controller:updateFixed({})
    view = controller:view()
    if view.animating then
      break
    end
  end
  Assert.equal(view.animKind, "pageScroll", "the latched replace row starts the outgoing scroll")
  Assert.equal(view.animFromStage, "slotMenu", "the scroll leaves the slot-menu stage")
  Assert.equal(view.animTarget, "selectArea", "the scroll lands on the area picker")
  Assert.isNil(view.menuLatchedIndex, "applying the choice clears the latch: the list is destroyed")
  view = settle(controller)
  Assert.equal(view.stage, "selectArea", "the scroll lands on the picker")

  focusArea(controller, 5)
  send(controller, { type = "navigate", direction = "right" })
  view = controller:view()
  Assert.isTrue(view.animating, "crossing the page boundary starts the page change")
  Assert.equal(view.animKind, "pageChange", "the view names the page change")
  Assert.equal(view.animFromPage, 0, "the outgoing page rides the animation")
  Assert.equal(view.animFromCursor, 5, "the outgoing cursor rides the animation")
  Assert.equal(view.page, 1, "the logical page already names the incoming page")
  view = settle(controller)
  Assert.isNil(view.animFromPage, "landing clears the outgoing page")
  Assert.isNil(view.animFromCursor, "landing clears the outgoing cursor")

  view = send(controller, { type = "confirm" })
  Assert.equal(view.stage, "confirmArea", "choosing a new type opens the confirmation")
  Assert.isTrue(view.prompt ~= nil and view.prompt.active, "the prompt is live")
  send(controller, { type = "confirm" })
  for _ = 1, 16 do
    controller:updateFixed({})
    view = controller:view()
    if view.animating then
      break
    end
  end
  Assert.equal(view.animKind, "pageScroll", "the accepted answer starts the return scroll")
  Assert.equal(view.animTarget, "selectSlot", "the return scroll lands on the slots")
  Assert.isNil(view.prompt, "the accepted answer disposes the prompt before the scroll")
  Assert.equal(view.stage, "confirmArea", "the stage still names the outgoing mode during the scroll")
  view = settle(controller)
  Assert.equal(view.stage, "selectSlot", "the return scroll lands on the slots")
end

function T.tests.counts_follow_the_record_after_swap_and_replacement()
  local controller = openController(decoratedSet(), true)
  moveArea(controller, 0, 3)
  focusSlot(controller, 3)
  Assert.deepEqual(
    controller:view().counts,
    { 2, 0, 0, 0, 1 },
    "counts follow the decorated record to its new slot"
  )
  replaceArea(controller, 3, 4, "yes")
  Assert.deepEqual(controller:view().counts, { 0, 0, 0, 0, 0 }, "a replaced slot counts zero decorations")
end

-- Sound sequences follow the native decision points exactly: a
-- same-type confirm is silent, a valid choose plays SELECT alone, a
-- valid swap plays the swap sound alone, leaving from the slot
-- stage plays SELECT, and slot-menu cursor movement rides SELECT.
local function openSoundController(set, unlocked)
  local sounds = {}
  local Controller = controllerModule()
  local controller = Controller.new({
    set = set,
    objectsUnlocked = unlocked,
    objectData = OBJECT_DATA,
    promptShape = PROMPT_SHAPE,
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  return controller, sounds
end

---@param sounds string[]
---@param mark integer
---@return string[] since
local function soundsSince(sounds, mark)
  local out = {}
  for index = mark + 1, #sounds do
    out[#out + 1] = sounds[index]
  end
  return out
end

function T.tests.sound_sequences_follow_the_native_decision_points()
  local same, sameSounds = openSoundController(decoratedSet(), false)
  openSlotMenu(same, 0)
  chooseSlotMenu(same, 0)
  local sameMark = #sameSounds
  confirm(same)
  Assert.deepEqual(soundsSince(sameSounds, sameMark), {}, "confirming the current area type is silent")
  Assert.isFalse(same:view().modified, "the silent confirm changes nothing")

  local valid, validSounds = openSoundController(decoratedSet(), false)
  openSlotMenu(valid, 0)
  chooseSlotMenu(valid, 0)
  navigate(valid, "right")
  local validMark = #validSounds
  confirm(valid)
  Assert.deepEqual(
    soundsSince(validSounds, validMark),
    { "SEQ_SE_DP_SELECT" },
    "a valid area choice plays SELECT alone"
  )

  local swap, swapSounds = openSoundController(decoratedSet(), true)
  openSlotMenu(swap, 0)
  chooseSlotMenu(swap, 1)
  navigate(swap, "right")
  local swapMark = #swapSounds
  confirm(swap)
  Assert.deepEqual(
    soundsSince(swapSounds, swapMark),
    { "SEQ_SE_DP_SYU02" },
    "a valid swap plays the swap sound alone"
  )

  local leaving, leavingSounds = openSoundController(decoratedSet(), true)
  cancel(leaving)
  Assert.deepEqual(
    soundsSince(leavingSounds, 0),
    { "SEQ_SE_DP_SELECT" },
    "leaving from the slot stage plays SELECT"
  )

  local menu, menuSounds = openSoundController(decoratedSet(), true)
  openSlotMenu(menu, 0)
  local menuMark = #menuSounds
  send(menu, { type = "navigate", direction = "down" })
  settle(menu)
  Assert.deepEqual(
    soundsSince(menuSounds, menuMark),
    { "SEQ_SE_DP_SELECT" },
    "slot-menu cursor movement plays SELECT"
  )
end

-- The entry modality seeds from the runtime-shared field menu input
-- state and publishes back to it on close, exactly like the native
-- shared pointer.
function T.tests.host_seeds_and_publishes_the_shared_runtime_input_mode()
  local Host = require("game.hgss.src.safari.SafariAreaCustomizerScriptHost")
  local runtime = {
    menuInputMode = "touch",
    safariObjectData = {},
    safariZone = {
      capture = function()
        return { unlockLevel = 1 }
      end,
      personalSet = function()
        return { areas = {}, ages = {} }
      end,
      commitPersonalSet = function() end,
    },
    eventState = {
      setFlag = function() end,
      clearFlag = function() end,
    },
  }
  local host = Host.new({ runtime = runtime })
  Assert.equal(host:openRequest().inputMode, "touch", "the editor opens in the shared field modality")
  host:publishResult({ set = { areas = {}, ages = {} }, modified = false, inputMode = "buttons" })
  Assert.equal(runtime.menuInputMode, "buttons", "the editor publishes its modality back to the shared state")
end

return T
