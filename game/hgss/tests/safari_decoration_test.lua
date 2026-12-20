-- Native Safari object arrangement semantics over the resolved
-- placement facts: the six-per-page grid with its back row, page
-- wrapping, remembered cursor, touch choices, the placement-error
-- precedence (full area, then land/water class, then space), and the
-- single terminal result (chosen object or the absent identity).
-- Driven through the same semantic events the production screen
-- forwards; no ROM and no renderer at this boundary.

local Assert = require("tests.support.Assert")

local T = {
  metadata = {
    tags = { "safari" },
  },
  tests = {},
}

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
    "game.hgss.src.safari.SafariDecorationController",
    "the safari decoration controller does not exist yet: the native arrangement state machine cannot run"
  )
end

---@param objectId integer
---@param width integer
---@param height integer
---@param placementRequiresSurf boolean
---@return table entry
local function entry(objectId, width, height, placementRequiresSurf)
  local sizeClass = 0
  if width == 1 and height == 2 then
    sizeClass = 1
  elseif width == 2 and height == 1 then
    sizeClass = 2
  elseif width == 2 and height == 2 then
    sizeClass = 3
  end
  return {
    objectId = objectId,
    width = width,
    height = height,
    placementRequiresSurf = placementRequiresSurf,
    sizeClass = sizeClass,
  }
end

-- The first unlock group for the opening trainer digit: six objects.
local function firstGroup()
  return {
    entry(0, 1, 1, false),
    entry(1, 1, 1, false),
    entry(2, 1, 1, false),
    entry(12, 2, 1, false),
    entry(19, 1, 1, false),
    entry(20, 1, 1, false),
  }
end

---@param overrides table?
---@return table controller
local function openController(overrides)
  overrides = overrides or {}
  local spots = overrides.spots
  if spots == nil then
    spots = {
      [0] = { valid = true },
      [1] = { valid = true },
      [2] = { valid = true },
      [3] = { valid = true },
    }
  end
  return controllerModule().new({
    objects = overrides.objects or firstGroup(),
    slotsLeft = overrides.slotsLeft ~= nil and overrides.slotsLeft or 30,
    surfing = overrides.surfing == true,
    spots = spots,
    cursorPos = overrides.cursorPos or 0,
    effect = overrides.effect,
    promptShape = {
      width = 48,
      height = 32,
      yes = { normal = {}, selected = {} },
      no = { normal = {}, selected = {} },
    },
  })
end

---@param controller table
---@param event table
---@return table view
local function send(controller, event)
  controller:updateFixed({ event })
  for _ = 1, 240 do
    local view = controller:view()
    local promptPending = view.prompt ~= nil and view.prompt.pending == true
    if view.animating == false and not promptPending then
      return view
    end
    controller:updateFixed({})
  end
  error("the decoration animations never settle", 0)
end

-- One raw tick with no settle: opens a confirmation without
-- latching it, so the test can answer on the prompt's vocabulary.
---@param controller table
---@param event table
---@return table view
local function sendRaw(controller, event)
  controller:updateFixed({ event })
  return controller:view()
end

---@param controller table
---@param direction string
---@return table view
local function navigate(controller, direction)
  return send(controller, { type = "navigate", direction = direction })
end

---@param controller table
---@return table view
local function confirm(controller)
  return send(controller, { type = "confirm" })
end

function T.tests.opens_on_the_remembered_selection()
  local objects = firstGroup()
  objects[7] = entry(3, 2, 2, false)
  objects[8] = entry(13, 1, 1, false)
  local controller = openController({ objects = objects, cursorPos = 8 })
  local view = controller:view()
  Assert.equal(view.page, 1, "the remembered position opens on its page")
  Assert.equal(view.cursorPos, 2, "the remembered position opens on its cell")
  Assert.equal(view.numPages, 2, "eight objects spill onto a second page")
  Assert.equal(view.selectedIndex, 8, "the selection names the remembered object")
  send(controller, { type = "cancel" })
  local result = controller:takeResult()
  Assert.isTrue(result ~= nil, "leaving publishes the terminal result")
  Assert.equal(result.objectId, 255, "leaving without placing answers the absent identity")
  Assert.equal(result.cursorPos, 8, "the selection is remembered for the next open")
  Assert.isNil(controller:takeResult(), "the result publishes exactly once")
end

function T.tests.grid_navigation_wraps_rows_and_honours_the_back_row()
  local controller = openController()
  local view = navigate(controller, "down")
  Assert.equal(view.cursorPos, 2, "down moves one row")
  view = navigate(controller, "down")
  Assert.equal(view.cursorPos, 4, "down moves to the third row")
  view = navigate(controller, "down")
  Assert.equal(view.cursorPos, 6, "down again reaches the back row")
  view = navigate(controller, "right")
  Assert.equal(view.cursorPos, 6, "the back row ignores horizontal movement")
  Assert.equal(view.page, 0, "the back row never changes the page")
  view = navigate(controller, "up")
  Assert.equal(view.cursorPos, 4, "up leaves the back row to the row above")
  view = navigate(controller, "up")
  view = navigate(controller, "up")
  Assert.equal(view.cursorPos, 0, "up wraps from the first row to the top")
  view = navigate(controller, "right")
  Assert.equal(view.cursorPos, 1, "right moves within the row")
  view = navigate(controller, "left")
  Assert.equal(view.cursorPos, 0, "left moves back within the row")
end

function T.tests.page_wrapping_follows_the_native_cursor_rules()
  local objects = firstGroup()
  objects[7] = entry(3, 2, 2, false)
  objects[8] = entry(13, 1, 1, false)
  local controller = openController({ objects = objects })
  navigate(controller, "right")
  local view = navigate(controller, "right")
  Assert.equal(view.page, 1, "right at the last column turns the page")
  Assert.equal(view.cursorPos, 1, "the cursor cell survives the page turn")
  view = navigate(controller, "left")
  Assert.equal(view.page, 1, "left inside the row stays on the page")
  view = navigate(controller, "left")
  Assert.equal(view.page, 0, "left at the first column turns back a page")
  view = navigate(controller, "left")
  Assert.equal(view.page, 0, "left at the first page and column does nothing")
end

function T.tests.empty_last_page_cells_choose_nothing()
  local objects = firstGroup()
  objects[7] = entry(3, 2, 2, false)
  objects[8] = entry(13, 1, 1, false)
  local controller = openController({ objects = objects })
  navigate(controller, "right")
  navigate(controller, "right")
  navigate(controller, "down")
  local view = controller:view()
  Assert.isTrue(view.selectedIndex >= #objects, "the cursor rests on an empty cell")
  view = confirm(controller)
  Assert.equal(view.stage, "selectObject", "confirming an empty cell stays in the list")
  Assert.isNil(view.error, "an empty cell shows no error")
  Assert.isNil(controller:takeResult(), "an empty confirmation publishes no result")
end

function T.tests.placement_errors_follow_the_native_precedence()
  local full = openController({ slotsLeft = 0 })
  local view = confirm(full)
  Assert.equal(view.error, "areaFull", "a full area refuses every object first")
  Assert.equal(view.stage, "message", "the refusal waits as a message")
  view = confirm(full)
  Assert.equal(view.stage, "selectObject", "confirming the message returns to the list")
  Assert.isNil(view.error, "the returned list shows no stale error")
  -- B dismisses a refusal back to the list exactly like A (native
  -- WaitMessageDismiss); it never leaves the arrangement.
  view = confirm(full)
  Assert.equal(view.stage, "message", "the refusal waits again")
  send(full, { type = "cancel" })
  view = full:view()
  Assert.equal(view.stage, "selectObject", "cancel dismisses the refusal to the list")
  Assert.isFalse(view.exiting, "cancel on a refusal never exits")
  Assert.isNil(full:takeResult(), "dismissing a refusal publishes no result")

  local fountainList = { entry(10, 2, 2, true) }
  local landLocked = openController({ objects = fountainList })
  view = confirm(landLocked)
  Assert.equal(view.error, "notOnLand", "a surf object refuses on foot")

  local surfLocked = openController({ surfing = true })
  view = confirm(surfLocked)
  Assert.equal(view.error, "notByWater", "a land object refuses while surfing")

  local noSpace = openController({
    objects = { entry(3, 2, 2, false) },
    spots = {
      [0] = { valid = true },
      [1] = { valid = true },
      [2] = { valid = true },
      [3] = { valid = false },
    },
  })
  view = confirm(noSpace)
  Assert.equal(view.error, "noSpace", "a resolved-invalid spot refuses for space last")

  local precedence = openController({
    objects = fountainList,
    slotsLeft = 0,
    spots = {
      [0] = { valid = false },
      [1] = { valid = false },
      [2] = { valid = false },
      [3] = { valid = false },
    },
  })
  view = confirm(precedence)
  Assert.equal(view.error, "areaFull", "full beats class and space together")
end

function T.tests.confirmation_yes_places_once_and_no_returns_to_the_list()
  local controller = openController()
  navigate(controller, "down")
  navigate(controller, "right")
  -- Choosing opens the shared prompt; a vertical edge toggles to
  -- No (horizontal edges are not prompt vocabulary), and the
  -- confirming press latches through the blink before returning.
  local view = sendRaw(controller, { type = "confirm" })
  Assert.equal(view.stage, "confirmPlace", "choosing an object opens its confirmation")
  Assert.equal(view.selectedObjectId, 12, "the confirmation names the bench under the cursor")
  Assert.isTrue(view.prompt ~= nil and view.prompt.selected == "yes", "the prompt opens on yes")
  sendRaw(controller, { type = "navigate", direction = "right" })
  Assert.equal(controller:view().prompt.selected, "yes", "horizontal edges never move the vertical prompt")
  sendRaw(controller, { type = "navigate", direction = "down" })
  Assert.equal(controller:view().prompt.selected, "no", "a vertical edge toggles the prompt to no")
  view = confirm(controller)
  Assert.equal(view.stage, "selectObject", "answering no returns to the list")
  Assert.isNil(controller:takeResult(), "answering no places nothing")

  view = sendRaw(controller, { type = "confirm" })
  Assert.equal(view.stage, "confirmPlace", "the same object can be chosen again")
  view = confirm(controller)
  local placed = controller:takeResult()
  Assert.isTrue(placed ~= nil, "answering yes publishes the result")
  Assert.equal(placed.objectId, 12, "answering yes places the confirmed bench")
  local again = controller:takeResult()
  Assert.isNil(again, "the placement publishes exactly once")
end

-- B during confirmation selects No through the shared prompt:
-- after the blink the list returns untouched.
function T.tests.cancel_during_confirmation_selects_no()
  local controller = openController()
  local view = sendRaw(controller, { type = "confirm" })
  Assert.equal(view.stage, "confirmPlace", "choosing opens the confirmation")
  view = send(controller, { type = "cancel" })
  Assert.equal(view.stage, "selectObject", "B selects no and returns to the list")
  Assert.isNil(controller:takeResult(), "B places nothing")
end

function T.tests.touch_choices_move_choose_and_turn_pages()
  local objects = firstGroup()
  objects[7] = entry(3, 2, 2, false)
  objects[8] = entry(13, 1, 1, false)
  local controller = openController({ objects = objects })
  local view = send(controller, { type = "touch", hit = 8 })
  Assert.equal(view.page, 1, "the next-page touch turns the page")
  view = send(controller, { type = "touch", hit = 7 })
  Assert.equal(view.page, 0, "the previous-page touch turns back")
  view = send(controller, { type = "touch", hit = 7 })
  Assert.equal(view.page, 0, "the previous-page touch at page one does nothing")
  view = send(controller, { type = "touch", hit = 3 })
  Assert.equal(view.stage, "confirmPlace", "touching a cell chooses it at once")
  Assert.equal(view.selectedObjectId, 12, "the touched cell's object confirms")
  sendRaw(controller, { type = "navigate", direction = "down" })
  confirm(controller)
  view = send(controller, { type = "touch", hit = 6 })
  local result = controller:takeResult()
  Assert.isTrue(result ~= nil and result.objectId == 255, "touching back leaves with the absent identity")
  Assert.equal(result.cursorPos, 5, "touching back remembers the page-local cell-five clamp")
end

-- Direct semantic activations name their subject by identity: the
-- page view carries every current-page entry with its placeable
-- verdict, activating the current page's named object chooses it,
-- an activation naming another page's object is stale and dropped,
-- and the modality follows the input kind.
function T.tests.direct_activation_names_its_object_and_page_entries()
  local objects = firstGroup()
  objects[7] = entry(3, 2, 2, false)
  for class = 0, 3 do
    objects[#objects + 1] = entry(20 + class, 1, 1, false)
  end
  objects[3].placementRequiresSurf = true
  local controller = openController({ objects = objects })
  local view = controller:view()
  Assert.equal(#view.entries, 6, "the view carries the six current-page entries")
  Assert.equal(view.entries[1].objectId, 0, "the first entry names the first object")
  Assert.equal(view.entries[3].placeable, false, "a surf-only entry reads unplaceable on land")
  Assert.equal(view.inputMode, "buttons", "the entry modality is buttons")
  view = send(controller, { type = "pageTurn", delta = 1 })
  Assert.equal(view.page, 1, "a page turn lands on the second page")
  Assert.equal(view.entries[1].objectId, 3, "the second page names its first object")
  -- An activation naming an object from another page (admitted
  -- under a superseded plan) never chooses it on this page.
  view = send(controller, { type = "activateCell", hit = 0, objectId = 12 })
  Assert.equal(view.stage, "selectObject", "a stale cross-page activation chooses nothing")
  -- Activating the current page's named subject chooses that object.
  view = send(controller, { type = "activateCell", hit = 0, objectId = 3 })
  Assert.equal(view.stage, "confirmPlace", "identity activation opens the confirmation")
  Assert.equal(view.selectedObjectId, 3, "the named object is the confirmed subject")
  -- The same-tick form: a page turn and a stale activation in one
  -- batch stop at the page change instead of crossing plans.
  view = send(controller, { type = "confirmChoice", yes = false })
  Assert.equal(view.stage, "selectObject", "a direct no returns to the list")
  view = send(controller, { type = "pageTurn", delta = -1 })
  Assert.equal(view.page, 0, "the page turn back lands on the first page")
  controller:updateFixed({
    { type = "pageTurn", delta = 1 },
    { type = "activateCell", hit = 0, objectId = 0 },
  })
  view = controller:view()
  Assert.equal(view.page, 1, "the batch page turn lands on the second page")
  Assert.equal(view.stage, "selectObject", "the stale same-tick activation is dropped with the batch")
  controller:noteInputMode("touch")
  Assert.equal(controller:view().inputMode, "touch", "the modality follows touch input")
  view = send(controller, { type = "activateBack" })
  Assert.equal(view.exiting, true, "direct back activation leaves")
  local result = controller:takeResult()
  Assert.equal(result.inputMode, "touch", "the result returns the final modality")
  Assert.equal(result.cursorPos, 11, "the touch back control remembers page-one cell five")
end

function T.tests.back_leaves_from_anywhere_with_the_absent_identity()
  local controller = openController()
  navigate(controller, "right")
  send(controller, { type = "cancel" })
  local result = controller:takeResult()
  Assert.isTrue(result ~= nil, "back publishes the terminal result")
  Assert.equal(result.objectId, 255, "back answers the absent identity")
  Assert.equal(result.cursorPos, 1, "back remembers the last selection")

  local backRow = openController()
  navigate(backRow, "down")
  navigate(backRow, "down")
  navigate(backRow, "down")
  confirm(backRow)
  local backResult = backRow:takeResult()
  Assert.isTrue(
    backResult ~= nil and backResult.objectId == 255,
    "confirming the back row leaves with the absent identity"
  )
end

-- Leaving from the back row on a partial last page remembers the
-- page-local clamp (cell 5) plus the page offset, landing past the
-- last real object exactly like the native save.
function T.tests.back_row_cursor_on_a_partial_page_saves_the_page_clamp()
  local objects = firstGroup()
  objects[7] = entry(3, 2, 2, false)
  objects[8] = entry(13, 1, 1, false)
  local controller = openController({ objects = objects })
  navigate(controller, "right")
  navigate(controller, "right")
  navigate(controller, "down")
  navigate(controller, "down")
  navigate(controller, "down")
  Assert.equal(controller:view().cursorPos, 6, "the cursor rests on the back row")
  send(controller, { type = "cancel" })
  local result = controller:takeResult()
  Assert.equal(result.cursorPos, 11, "the remembered cursor is page one cell five, past the eighth object")
end

-- Arrangement sounds ride the native decision points: BUTTON3 on
-- cursor moves and message dismissals, SELECT on choose and back,
-- BOX03 on refusals, SELECT5 on page scrolls.
function T.tests.arrangement_sounds_follow_the_native_decision_points()
  local sounds = {}
  local controller = openController({ effect = function(sequence)
    sounds[#sounds + 1] = sequence
  end })
  local function soundsSince(list, mark)
    local out = {}
    for index = mark + 1, #list do
      out[#out + 1] = list[index]
    end
    return out
  end
  navigate(controller, "right")
  Assert.deepEqual(sounds, { "SEQ_SE_DP_BUTTON3" }, "cursor movement plays BUTTON3")
  local chooseMark = #sounds
  sendRaw(controller, { type = "confirm" })
  Assert.deepEqual(soundsSince(sounds, chooseMark), { "SEQ_SE_DP_SELECT" }, "choosing a legal object plays SELECT")

  local refusedSounds = {}
  local refused = openController({
    slotsLeft = 0,
    effect = function(sequence)
      refusedSounds[#refusedSounds + 1] = sequence
    end,
  })
  confirm(refused)
  Assert.deepEqual(refusedSounds, { "SEQ_SE_DP_BOX03" }, "a refusal plays BOX03")
  local dismissMark = #refusedSounds
  confirm(refused)
  Assert.deepEqual(
    soundsSince(refusedSounds, dismissMark),
    { "SEQ_SE_DP_BUTTON3" },
    "dismissing the refusal plays BUTTON3"
  )

  local pageSounds = {}
  local objects = firstGroup()
  objects[7] = entry(3, 2, 2, false)
  objects[8] = entry(13, 1, 1, false)
  local paging = openController({
    objects = objects,
    effect = function(sequence)
      pageSounds[#pageSounds + 1] = sequence
    end,
  })
  navigate(paging, "right")
  local pageMark = #pageSounds
  navigate(paging, "right")
  Assert.deepEqual(soundsSince(pageSounds, pageMark), { "SEQ_SE_DP_SELECT5" }, "a page turn plays SELECT5")

  send(controller, { type = "cancel" })
  Assert.equal(controller:view().stage, "selectObject", "declining the prompt returns to the list")
  local backMark = #sounds
  send(controller, { type = "cancel" })
  Assert.deepEqual(soundsSince(sounds, backMark), { "SEQ_SE_DP_SELECT" }, "leaving plays SELECT")
end

-- The pressed back-button and page-arrow sprite states ride the
-- view while their transients run.
function T.tests.pressed_sprite_states_ride_the_view()
  local objects = firstGroup()
  objects[7] = entry(3, 2, 2, false)
  objects[8] = entry(13, 1, 1, false)
  local controller = openController({ objects = objects })
  navigate(controller, "right")
  local view = sendRaw(controller, { type = "navigate", direction = "right" })
  Assert.equal(view.pagePressDir, 1, "a page turn presses the next arrow")
  Assert.isNil(view.backPressed, "the back button is unpressed in the list")

  local backRow = openController()
  navigate(backRow, "down")
  navigate(backRow, "down")
  navigate(backRow, "down")
  local backView = sendRaw(backRow, { type = "confirm" })
  Assert.isTrue(backView.backPressed == true, "choosing back presses the back button")
end

-- The decoration host seeds from and publishes to the same
-- runtime-shared field menu input state as the customizer.
function T.tests.host_seeds_and_publishes_the_shared_runtime_input_mode()
  local Host = require("game.hgss.src.safari.SafariDecorationScriptHost")
  local runtime = {
    menuInputMode = "touch",
    safariZone = {
      availableObjectIds = function()
        return {}
      end,
      objectConfig = function()
        error("no objects in this fixture", 0)
      end,
    },
    safariScriptHost = {
      placementFacts = function()
        return { capacityLeft = 0, surfing = false, spots = {} }
      end,
    },
    playerData = { profile = { gender = 0 } },
  }
  local host = Host.new({ runtime = runtime })
  Assert.equal(host:openRequest().inputMode, "touch", "the arrangement opens in the shared field modality")
  Assert.equal(host:publishResult({ objectId = 255, cursorPos = 0, inputMode = "buttons" }), 255, "cancel publishes the absent identity")
  Assert.equal(runtime.menuInputMode, "buttons", "the arrangement publishes its modality back to the shared state")
end

return T
