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

local function openController(set, objectsUnlocked)
  local Controller = controllerModule()
  return Controller.new({
    set = set,
    objectsUnlocked = objectsUnlocked,
    objectData = OBJECT_DATA,
  })
end

local function send(controller, event)
  controller:updateFixed({ event })
end

local function settle(controller)
  for _ = 1, 240 do
    local view = controller:view()
    if view.animating == false then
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
  local targetColumn, targetRow = slot % 3, math.floor(slot / 3)
  local column, row = view.selectedSlot % 3, math.floor(view.selectedSlot / 3)
  while column < targetColumn do
    view = navigate(controller, "right")
    column = column + 1
  end
  while column > targetColumn do
    view = navigate(controller, "left")
    column = column - 1
  end
  if row ~= targetRow then
    view = navigate(controller, "down")
  end
  Assert.equal(view.selectedSlot, slot, "the slot cursor reaches its slot")
  return view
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
  for _ = 1, 24 do
    view = controller:view()
    if view.page == targetPage and view.cursorPos == targetCursor then
      return view
    end
    view = navigate(controller, "right")
  end
  error("the area cursor never reaches area type " .. areaType, 0)
end

local function replaceArea(controller, slot, areaType, answer)
  openSlotMenu(controller, slot)
  local view = chooseSlotMenu(controller, 0)
  Assert.equal(view.stage, "selectArea", "the replace menu row opens the area stage")
  focusArea(controller, areaType)
  view = confirm(controller)
  if view.stage == "confirmArea" then
    if answer == "no" then
      send(controller, { type = "navigate", direction = "right" })
      settle(controller)
    end
    view = confirm(controller)
  end
  return view
end

local function moveArea(controller, fromSlot, toSlot)
  openSlotMenu(controller, fromSlot)
  local view = chooseSlotMenu(controller, 1)
  Assert.equal(view.stage, "moveArea", "the move menu row opens move mode")
  local targetColumn, targetRow = toSlot % 3, math.floor(toSlot / 3)
  local column, row = view.cursorPos % 3, math.floor(view.cursorPos / 3)
  while column < targetColumn do
    view = navigate(controller, "right")
    column = column + 1
  end
  while column > targetColumn do
    view = navigate(controller, "left")
    column = column - 1
  end
  if row ~= targetRow then
    view = navigate(controller, "down")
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

function T.tests.choosing_the_current_type_or_an_occupied_type_changes_nothing()
  local set = decoratedSet()
  local controller = openController(set, true)
  local view = replaceArea(controller, 0, 0, "yes")
  Assert.equal(view.stage, "selectArea", "the slot's own type is not re-chosen")
  Assert.isFalse(view.modified, "a same-type choice never marks modified")
  Assert.deepEqual(controller:view().areas[1], set.areas[1], "a same-type choice preserves the record")
  view = cancel(controller)
  Assert.equal(view.stage, "selectSlot", "backing out of the area stage returns to the slots")

  -- Type 7 already occupies slot 1: the editor refuses the duplicate
  -- instead of creating a second record for one type.
  view = replaceArea(controller, 0, 7, "yes")
  Assert.isFalse(view.modified, "an occupied type never marks modified")
  Assert.deepEqual(
    draftTypes(controller),
    { 0, 7, 1, 5, 3, 6 },
    "an occupied type creates no duplicate record"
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

return T
