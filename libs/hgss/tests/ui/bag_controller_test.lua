-- Pure browse controller for the field bag: six-cell grid navigation,
-- pocket switching with per-pocket cursor memory, external-revision
-- reconciliation, pointer press/release capture, one-shot close, and the
-- constrained-topology description overlay. Real inventory service, cursor,
-- and layout geometry; only the view model is injected. No love, no GPU.

local Assert = require("tests.support.Assert")
local BagActionPolicy = require("libs.hgss.src.ui.BagActionPolicy")
local BagController = require("libs.hgss.src.ui.BagController")
local BagCursor = require("libs.hgss.src.items.BagCursor")
local BagLayout = require("libs.hgss.src.ui.BagLayout")
local BagModel = require("libs.hgss.src.ui.BagModel")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local ItemFixture = require("libs.items.tests.item_fixture")

local T = {}

local TAB_RECTS = {
  { x = 0, y = 0, width = 32, height = 32 },
  { x = 32, y = 0, width = 32, height = 32 },
  { x = 64, y = 0, width = 32, height = 32 },
  { x = 96, y = 0, width = 32, height = 32 },
  { x = 128, y = 0, width = 32, height = 32 },
  { x = 160, y = 0, width = 32, height = 32 },
  { x = 192, y = 0, width = 32, height = 32 },
  { x = 224, y = 0, width = 32, height = 32 },
}

local SLOT_SHAPES = {
  { rect = { x = 0, y = 32, width = 128, height = 42 }, center = { x = 48, y = 56 } },
  { rect = { x = 128, y = 32, width = 128, height = 42 }, center = { x = 176, y = 56 } },
  { rect = { x = 0, y = 74, width = 128, height = 44 }, center = { x = 48, y = 96 } },
  { rect = { x = 128, y = 74, width = 128, height = 44 }, center = { x = 176, y = 96 } },
  { rect = { x = 0, y = 118, width = 128, height = 36 }, center = { x = 48, y = 136 } },
  { rect = { x = 128, y = 118, width = 128, height = 36 }, center = { x = 176, y = 136 } },
}

local function manifest()
  local tabs = {}
  for index, rect in ipairs(TAB_RECTS) do
    tabs[index] = { x = rect.x, y = rect.y, width = rect.width, height = rect.height }
  end
  local slots = {}
  for _, shape in ipairs(SLOT_SHAPES) do
    slots[#slots + 1] = {
      rect = { x = shape.rect.x, y = shape.rect.y, width = shape.rect.width, height = shape.rect.height },
      iconCenter = { x = shape.center.x, y = shape.center.y },
    }
  end
  return {
    interactive = {
      pocketTabs = { rects = tabs },
      itemSlots = { slots = slots },
      pageIndicator = { rect = { x = 80, y = 168, width = 56, height = 16 }, textAt = { x = 0, y = 0 } },
      pageArrows = {
        previous = {
          visual = { image = "bag/page-arrow-previous", width = 16, height = 16 },
          center = { x = 24, y = 176 },
          hitRect = { x = 0, y = 168, width = 40, height = 24 },
        },
        next = {
          visual = { image = "bag/page-arrow-next", width = 16, height = 16 },
          center = { x = 64, y = 176 },
          hitRect = { x = 40, y = 168, width = 40, height = 24 },
        },
      },
      cancel = {
        rect = { x = 192, y = 168, width = 64, height = 24 },
        textRect = { x = 192, y = 168, width = 56, height = 16 },
      },
      overlays = {
        descriptionFallback = {
          frame = { x = 0, y = 144, width = 256, height = 48 },
          textRect = { x = 20, y = 144, width = 236, height = 48 },
        },
        actionMenu = {
          slots = {
            { hitRect = { x = 8, y = 136, width = 80, height = 16 } },
            { hitRect = { x = 104, y = 136, width = 80, height = 16 } },
            { hitRect = { x = 8, y = 168, width = 80, height = 16 } },
            { hitRect = { x = 104, y = 168, width = 80, height = 16 } },
          },
        },
        quantity = {
          controls = {
            { delta = 100, role = "increment", hitRect = { x = 0, y = 128, width = 32, height = 32 } },
            { delta = 10, role = "increment", hitRect = { x = 32, y = 128, width = 32, height = 32 } },
            { delta = 1, role = "increment", hitRect = { x = 64, y = 128, width = 32, height = 32 } },
            { delta = -100, role = "decrement", hitRect = { x = 0, y = 160, width = 32, height = 32 } },
            { delta = -10, role = "decrement", hitRect = { x = 32, y = 160, width = 32, height = 32 } },
            { delta = -1, role = "decrement", hitRect = { x = 64, y = 160, width = 32, height = 32 } },
          },
          pressTicks = 2,
          cancelHitRect = { x = 178, y = 168, width = 78, height = 24 },
          confirm = { hitRect = { x = 112, y = 160, width = 64, height = 32 } },
        },
      },
    },
  }
end

local function service()
  return HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
end

local function stockTwoPockets(bag)
  Assert.isTrue(bag:add("POTION", 5))
  Assert.isTrue(bag:add("POKE_BALL", 3))
  Assert.isTrue(bag:add("GREAT_BALL", 2))
  return bag
end

local function stockEightItems(bag)
  for _, nativeId in ipairs({ 6, 12, 18, 24, 30, 36, 42, 48 }) do
    Assert.isTrue(bag:add("ITEM_" .. nativeId, 1))
  end
  return bag
end

local function promptShape()
  local visual = function()
    return {}
  end
  return {
    width = 48,
    height = 32,
    yes = { normal = visual(), selected = visual() },
    no = { normal = visual(), selected = visual() },
  }
end

local function tossPrompt()
  return { x = 200, y = 48, shape = "compact", initialSelection = "yes" }
end

local function textPolicy()
  return { interGlyphDelay = 0, glyphBudget = 512, abAcceleration = true }
end

---@param bag HgssBagService
---@param cursor BagCursor
---@param heroVisible boolean? true unless the constrained lower-only composition is under test
---@param playerName string? borrowed profile name for refusal templates
---@param policy table<string, unknown>? text printer policy override
---@param effects string[]? recording sink for emitted sound sequences
---@return BagController
---@return table<string, unknown>
local function controller(bag, cursor, heroVisible, itemSelectTicks, playerName, policy, effects)
  local layoutManifest = manifest()
  local function resolveLayout()
    return BagLayout.resolve({ manifest = layoutManifest, heroVisible = heroVisible ~= false })
  end
  local control = BagController.new({
    effect = effects ~= nil and function(sequence)
      effects[#effects + 1] = sequence
    end or nil,
    playerName = playerName,
    model = {
      refresh = function()
        return BagModel.build(bag, cursor)
      end,
    },
    cursor = cursor,
    resolveLayout = resolveLayout,
    promptShape = promptShape(),
    tossPrompt = tossPrompt(),
    itemSelectTicks = itemSelectTicks or 3,
    textPolicy = policy or textPolicy(),
    commands = {
      toss = function(itemKey, quantity)
        return bag:take(itemKey, quantity)
      end,
      move = function(pocketKey, fromIndex, toIndex)
        return bag:move(pocketKey, fromIndex, toIndex)
      end,
      register = function(itemKey)
        return bag:tryRegister(itemKey)
      end,
      unregister = function(itemKey)
        return bag:unregister(itemKey)
      end,
    },
    resolveActions = BagActionPolicy.forService(bag),
  })
  return control, layoutManifest
end

local function tap(control, layout, logicalX, logicalY)
  local _ = layout
  local x = logicalX
  local y = logicalY
  control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = x, y = y } })
  control:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = x, y = y } })
end

-- Drains the timed selection entry into the stable action menu. Ticks that
-- open the entry already advance its clock, so the loop simply runs until
-- the menu owns the state.
local function settleEntry(control)
  for _ = 1, 64 do
    if control:status().state == "action_menu" then
      return
    end
    Assert.equal(control:status().state, "item_select", "the entry settles into the action menu")
    control:updateFixed({})
  end
  Assert.equal(control:status().state, "action_menu", "the entry settles into the action menu")
end

local function navigate(direction)
  return { type = "navigate", direction = direction }
end

-- Runs one latched modal choice through its full confirmation interval:
-- eight waiting updates hold confirmation, and the terminal update
-- publishes the latched result.
---@param control table
local function settlePromptChoice(control)
  for _ = 1, 9 do
    control:updateFixed({})
  end
end

-- Drains one latched activation behind its generated feedback total: ticks
-- that stay latched advance its clock, then the pending transition owns
-- the state.
local function settleFeedback(control)
  for _ = 1, 64 do
    if control:status().feedback == nil then
      return
    end
    control:updateFixed({})
  end
  Assert.isNil(control:status().feedback, "the latched activation settles into its transition")
end

-- Settles the typed confirmation message until the modal prompt opens.
local function settleTossPrompt(control)
  for _ = 1, 512 do
    if control:status().yesNoPrompt ~= nil then
      return
    end
    control:updateFixed({})
  end
  Assert.isTrue(control:status().yesNoPrompt ~= nil, "the typed confirmation opens the modal prompt")
end

-- Settles the typed result message until the acknowledgement owns the tick.
local function settleTossAck(control)
  for _ = 1, 512 do
    if control:status().state == "toss_ack" then
      return
    end
    control:updateFixed({})
  end
  Assert.equal(control:status().state, "toss_ack", "the typed result settles into acknowledgement")
end

local function selectedKey(status)
  local selected = status.selected
  if selected == nil then
    return nil
  end
  return selected.item
end

function T.grid_navigation_moves_within_the_window_then_pages()
  local bag = stockEightItems(service())
  local cursor = BagCursor.new()
  cursor:setPocket("items")
  local control = controller(bag, cursor)
  control:updateFixed({ navigate("right") })
  Assert.equal(cursor:position("items"), 1, "right moves across the row")
  control:updateFixed({ navigate("down") })
  Assert.equal(cursor:position("items"), 3, "down moves down one row")
  Assert.equal(cursor:scroll("items"), 0, "the first page needs no scroll")
  control:updateFixed({ navigate("down") })
  Assert.equal(cursor:position("items"), 5)
  -- Retail BagApp nav table: DOWN from the bottom-right slot focuses
  -- Cancel; it never turns the page.
  control:updateFixed({ navigate("down") })
  local status = control:status()
  Assert.equal(status.focus, "cancel", "down past the bottom row focuses Cancel")
  Assert.equal(cursor:scroll("items"), 0, "down past the bottom row stays on the page")
  Assert.equal(status.visibleStart, 0)
  Assert.deepEqual(status.page, { current = 1, count = 2 })
end

-- The horizontal page edges turn the page, exactly like the retail
-- BagApp nav table: LEFT from the left column presses PREV_PAGE and
-- RIGHT from the right column presses NEXT_PAGE, wrapping around the
-- pocket and keeping the slot within the page. Motion inside a page
-- stays silent, UP from any page's top row focuses the pocket tab,
-- DOWN from the bottom-left slot focuses the pocket tab, and DOWN
-- from the bottom-right slot focuses Cancel, on every page.
function T.page_edges_turn_pages_with_one_select_cue()
  local bag = stockEightItems(service())
  local cursor = BagCursor.new()
  cursor:setPocket("items")
  local effects = {}
  local control = controller(bag, cursor, nil, nil, nil, nil, effects)
  control:updateFixed({ navigate("down") })
  control:updateFixed({ navigate("down") })
  Assert.equal(cursor:position("items"), 4, "setup rests on the first page bottom row")
  Assert.deepEqual(effects, {}, "moving inside a page plays no cue")
  control:updateFixed({ navigate("left") })
  settleFeedback(control)
  local status = control:status()
  Assert.equal(status.focusedAbsoluteIndex, 10, "left past the first column wraps to the last page's same slot")
  Assert.equal(status.visibleStart, 6, "the window shows the turned page")
  Assert.deepEqual(status.page, { current = 2, count = 2 })
  Assert.deepEqual(effects, { "SEQ_SE_DP_SELECT" }, "turning the page plays the select cue once")
  control:updateFixed({ navigate("right") })
  Assert.equal(control:status().focusedAbsoluteIndex, 11, "right moves across the row")
  Assert.deepEqual(effects, { "SEQ_SE_DP_SELECT" }, "moving inside the page stays silent")
  control:updateFixed({ navigate("right") })
  settleFeedback(control)
  status = control:status()
  Assert.equal(status.focusedAbsoluteIndex, 5, "right past the last column wraps to the first page's same slot")
  Assert.equal(status.visibleStart, 0)
  Assert.deepEqual(
    effects,
    { "SEQ_SE_DP_SELECT", "SEQ_SE_DP_SELECT" },
    "turning back plays the cue again"
  )
  control:updateFixed({ navigate("up") })
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().focusedAbsoluteIndex, 1, "setup rests on the first page top row")
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().focus, "tabs", "up past any page's top row focuses the pocket tab")
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focusedAbsoluteIndex, 1, "the tab returns to the remembered cell")
  control:updateFixed({ navigate("down") })
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focusedAbsoluteIndex, 5, "setup rests on the first page bottom-right slot")
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "cancel", "down past the bottom row focuses Cancel instead of paging")
  Assert.equal(control:status().visibleStart, 0, "down past the bottom row stays on the first page")
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().focusedAbsoluteIndex, 5, "cancel returns up to the remembered cell")
  control:updateFixed({ navigate("left") })
  Assert.equal(control:status().focusedAbsoluteIndex, 4, "setup rests on the first page bottom-left slot")
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "tabs", "down from the bottom-left slot focuses the pocket tab")
  Assert.equal(control:status().visibleStart, 0, "down from the bottom-left slot stays on the first page")
end

-- A page turn flashes the pressed page arrow behind the generated
-- feedback total before the window turns: the latched kind names the
-- arrow, input waits out the flash, and the turn lands exactly once.
function T.page_turn_latches_arrow_feedback_before_turning()
  local bag = stockEightItems(service())
  local cursor = BagCursor.new()
  cursor:setPocket("items")
  local effects = {}
  local control = controller(bag, cursor, nil, nil, nil, nil, effects)
  control:updateFixed({ navigate("right") })
  Assert.equal(cursor:position("items"), 1, "setup rests on the first page right column")
  control:updateFixed({ navigate("right") })
  local latched = assert(control:status().feedback, "the next-page turn latches arrow feedback")
  Assert.equal(latched.kind, "pageNext", "the pressed next arrow latches its feedback")
  Assert.equal(control:status().visibleStart, 0, "the window waits out the arrow flash")
  Assert.deepEqual(effects, { "SEQ_SE_DP_SELECT" }, "the turn voices once at the press")
  control:updateFixed({ navigate("left") })
  Assert.equal(control:status().visibleStart, 0, "navigation waits out the arrow flash")
  settleFeedback(control)
  Assert.equal(control:status().visibleStart, 6, "the window turns once the flash settles")
  Assert.equal(control:status().focusedAbsoluteIndex, 7, "focus keeps its slot within the turned page")
  Assert.deepEqual(effects, { "SEQ_SE_DP_SELECT" }, "settling the flash voices nothing more")
  control:updateFixed({ navigate("left") })
  Assert.equal(control:status().focusedAbsoluteIndex, 6, "setup rests on the last page left column")
  control:updateFixed({ navigate("left") })
  latched = assert(control:status().feedback, "the previous-page turn latches arrow feedback")
  Assert.equal(latched.kind, "pagePrevious", "the pressed previous arrow latches its feedback")
  Assert.equal(control:status().visibleStart, 6, "the window waits out the previous arrow flash")
  settleFeedback(control)
  Assert.equal(control:status().visibleStart, 0, "the window turns back once the flash settles")
  Assert.equal(control:status().focusedAbsoluteIndex, 0, "focus keeps its slot within the turned page")
end

-- Wheel paging turns a full page at a time, wrapping around the
-- pocket like BagApp_State_ChangePage, and voices every turn once.
function T.wheel_paging_voices_each_actual_page_turn()
  local bag = stockEightItems(service())
  local cursor = BagCursor.new()
  cursor:setPocket("items")
  local effects = {}
  local control = controller(bag, cursor, nil, nil, nil, nil, effects)
  control:updateFixed({ { type = "pointer_scroll", pointerId = "mouse", dx = 0, dy = 1 } })
  settleFeedback(control)
  Assert.equal(control:status().visibleStart, 6, "scrolling pages the window")
  Assert.deepEqual(effects, { "SEQ_SE_DP_SELECT" }, "the page turn plays the select cue")
  control:updateFixed({ { type = "pointer_scroll", pointerId = "mouse", dx = 0, dy = 1 } })
  settleFeedback(control)
  Assert.equal(control:status().visibleStart, 0, "paging past the last page wraps to the first")
  Assert.deepEqual(
    effects,
    { "SEQ_SE_DP_SELECT", "SEQ_SE_DP_SELECT" },
    "the wrapping turn voices its cue"
  )
  control:updateFixed({ { type = "pointer_scroll", pointerId = "mouse", dx = 0, dy = -1 } })
  settleFeedback(control)
  Assert.equal(control:status().visibleStart, 6, "paging back wraps to the last page")
  Assert.deepEqual(
    effects,
    { "SEQ_SE_DP_SELECT", "SEQ_SE_DP_SELECT", "SEQ_SE_DP_SELECT" },
    "the return turn voices its cue"
  )
end

function T.item_horizontal_edges_stay_inside_the_grid()
  local bag = stockTwoPockets(service())
  local cursor = BagCursor.new()
  cursor:setPocket("balls")
  local control = controller(bag, cursor)
  control:updateFixed({ navigate("right") })
  Assert.equal(cursor:position("balls"), 1, "right selects the second ball")
  control:updateFixed({ navigate("left") })
  Assert.equal(cursor:position("balls"), 0, "left selects the first ball")
  control:updateFixed({ navigate("left") })
  Assert.equal(cursor:currentPocket(), "balls", "left past the row keeps the pocket")
  Assert.equal(control:status().focus, "items", "left past the row keeps item focus")
  Assert.equal(cursor:position("balls"), 0, "left past the row keeps the cell")
  Assert.equal(selectedKey(control:status()), "POKE_BALL")
  control:updateFixed({ navigate("right") })
  control:updateFixed({ navigate("right") })
  Assert.equal(cursor:currentPocket(), "balls", "right past the row keeps the pocket")
  Assert.equal(control:status().focus, "items", "right past the row keeps item focus")
  Assert.equal(cursor:position("balls"), 1, "right past the row keeps the cell")
  Assert.equal(selectedKey(control:status()), "GREAT_BALL")
end

function T.item_horizontal_edges_reach_padded_cells_but_never_leave_the_grid()
  local bag = stockTwoPockets(service())
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control = controller(bag, cursor)
  Assert.equal(selectedKey(control:status()), "POTION")
  control:updateFixed({ navigate("right") })
  local status = control:status()
  Assert.equal(cursor:currentPocket(), "medicine", "right toward an empty cell keeps the pocket")
  Assert.equal(status.focus, "items", "right toward an empty cell keeps item focus")
  Assert.equal(status.focusedAbsoluteIndex, 1, "right focuses the padded empty cell")
  Assert.isNil(status.selected, "an empty focus selects no item")
  Assert.equal(cursor:position("medicine"), 0, "empty focus never invents an item index")
  control:updateFixed({ navigate("right") })
  Assert.equal(control:status().focusedAbsoluteIndex, 1, "right past the row keeps the cell")
  Assert.equal(cursor:currentPocket(), "medicine", "right past the row keeps the pocket")
  control:updateFixed({ navigate("left") })
  Assert.equal(selectedKey(control:status()), "POTION", "left returns to the occupied cell")
  control:updateFixed({ navigate("left") })
  Assert.equal(cursor:currentPocket(), "medicine", "left past a sparse row keeps the pocket")
  Assert.equal(control:status().focus, "items", "left past a sparse row keeps item focus")
  Assert.equal(cursor:position("medicine"), 0, "left past a sparse row keeps the cell")
end

function T.tab_arrows_move_focus_without_committing()
  local bag = stockTwoPockets(service())
  local cursor = BagCursor.new()
  cursor:setPocket("balls")
  local control = controller(bag, cursor)
  control:updateFixed({ navigate("right") })
  Assert.equal(cursor:position("balls"), 1, "setup selects the second ball")
  local ballPosition = cursor:position("balls")
  local ballScroll = cursor:scroll("balls")
  local medicinePosition = cursor:position("medicine")
  local medicineScroll = cursor:scroll("medicine")
  local revision = bag:revision()
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().focus, "tabs", "up past the top row focuses the tabs")
  Assert.equal(control:status().tabFocusPocket, "balls", "entering tabs starts from the committed pocket")
  Assert.equal(cursor:currentPocket(), "balls", "entering tabs never commits")
  control:updateFixed({ navigate("right") })
  local moved = control:status()
  Assert.equal(moved.focus, "tabs", "tab right keeps tab focus")
  Assert.equal(moved.tabFocusPocket, "tmhm", "tab right moves the candidate forward")
  Assert.equal(cursor:currentPocket(), "balls", "tab right never commits")
  Assert.equal(cursor:position("balls"), ballPosition, "candidate movement keeps the remembered position")
  Assert.equal(cursor:scroll("balls"), ballScroll, "candidate movement keeps the remembered scroll")
  Assert.equal(selectedKey(moved), "GREAT_BALL", "candidate movement keeps the selected item")
  Assert.equal(bag:revision(), revision, "candidate movement never mutates inventory")
  control:updateFixed({ navigate("left") })
  Assert.equal(control:status().tabFocusPocket, "balls", "tab left returns the candidate")
  Assert.equal(cursor:currentPocket(), "balls", "tab left never commits")
  control:updateFixed({ navigate("left") })
  Assert.equal(control:status().tabFocusPocket, "medicine", "tab left steps back")
  Assert.equal(cursor:currentPocket(), "balls", "tab travel never commits")
  control:updateFixed({ navigate("left") })
  Assert.equal(control:status().tabFocusPocket, "items", "tab left reaches the first pocket")
  Assert.equal(cursor:currentPocket(), "balls", "tab travel never commits")
  control:updateFixed({ navigate("left") })
  Assert.equal(control:status().tabFocusPocket, "key_items", "tab left past the first pocket wraps")
  Assert.equal(cursor:currentPocket(), "balls", "wrap never commits")
  control:updateFixed({ navigate("right") })
  Assert.equal(control:status().tabFocusPocket, "items", "tab right past the last pocket wraps")
  Assert.equal(cursor:currentPocket(), "balls", "wrap never commits")
  Assert.equal(cursor:position("medicine"), medicinePosition, "other pockets keep their cursor memory")
  Assert.equal(cursor:scroll("medicine"), medicineScroll, "other pockets keep their scroll memory")
  Assert.equal(bag:revision(), revision, "tab travel never mutates inventory")
  Assert.equal(control:status().focus, "tabs", "tab focus survives every move")
end

function T.confirm_commits_focused_tab_and_keeps_tab_focus()
  local bag = stockTwoPockets(service())
  local cursor = BagCursor.new()
  cursor:setPocket("balls")
  local control = controller(bag, cursor)
  control:updateFixed({ navigate("right") })
  Assert.equal(selectedKey(control:status()), "GREAT_BALL", "setup selects the second ball")
  local revision = bag:revision()
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().focus, "tabs", "setup focuses the tabs")
  control:updateFixed({ navigate("right") })
  Assert.equal(control:status().tabFocusPocket, "tmhm", "setup moves the candidate without committing")
  Assert.equal(cursor:currentPocket(), "balls", "setup never commits")
  control:updateFixed({ { type = "confirm" } })
  local committed = control:status()
  Assert.equal(committed.pocket, "tmhm", "confirm commits the candidate")
  Assert.equal(committed.focus, "tabs", "confirm keeps tab focus")
  Assert.equal(committed.tabFocusPocket, "tmhm", "confirm synchronizes the candidate")
  Assert.isNil(committed.selected, "the empty pocket selects nothing")
  Assert.equal(cursor:currentPocket(), "tmhm", "confirm moves the committed pocket")
  Assert.equal(bag:revision(), revision, "confirm never mutates inventory")
  control:updateFixed({ navigate("left") })
  Assert.equal(control:status().tabFocusPocket, "balls", "the candidate moves back without committing")
  Assert.equal(cursor:currentPocket(), "tmhm", "candidate movement never commits")
  control:updateFixed({ { type = "confirm" } })
  local back = control:status()
  Assert.equal(back.pocket, "balls", "confirm returns to the balls pocket")
  Assert.equal(back.focus, "tabs", "confirm keeps tab focus")
  Assert.equal(back.tabFocusPocket, "balls", "confirm synchronizes the candidate")
  Assert.equal(cursor:position("balls"), 1, "returning restores the remembered position")
  Assert.equal(selectedKey(back), "GREAT_BALL", "returning restores the remembered selection")
  local settled = bag:revision()
  control:updateFixed({ { type = "confirm" } })
  local noop = control:status()
  Assert.equal(noop.pocket, "balls", "confirm on the committed candidate keeps the pocket")
  Assert.equal(noop.focus, "tabs", "confirm on the committed candidate keeps tab focus")
  Assert.equal(noop.tabFocusPocket, "balls", "confirm on the committed candidate keeps the candidate")
  Assert.equal(bag:revision(), settled, "confirm on the committed candidate never mutates inventory")
  control:updateFixed({ navigate("right") })
  Assert.equal(control:status().tabFocusPocket, "tmhm", "setup stages an abandoned candidate")
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "items", "leaving tabs returns to the grid")
  Assert.equal(cursor:currentPocket(), "balls", "abandoning the candidate never commits")
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().focus, "tabs", "re-entering focuses the tabs")
  Assert.equal(control:status().tabFocusPocket, "balls", "re-entering resets the candidate to the committed pocket")
end

-- A pocket round trip through the tabs must return browse focus to the
-- remembered per-pocket selection, not the window top-left: selection and
-- focus diverge otherwise, and a later confirm acts on a different item
-- than the restored selection names.
function T.tab_round_trip_returns_focus_to_the_remembered_selection()
  local bag = stockTwoPockets(service())
  local cursor = BagCursor.new()
  cursor:setPocket("balls")
  local control = controller(bag, cursor)
  control:updateFixed({ navigate("right") })
  Assert.equal(selectedKey(control:status()), "GREAT_BALL", "setup selects the second ball")
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().focus, "tabs", "setup focuses the tabs")
  control:updateFixed({ navigate("right") })
  control:updateFixed({ { type = "confirm" } })
  Assert.equal(cursor:currentPocket(), "tmhm", "setup leaves for another pocket")
  control:updateFixed({ navigate("left") })
  control:updateFixed({ { type = "confirm" } })
  Assert.equal(cursor:currentPocket(), "balls", "setup returns to the balls pocket")
  Assert.equal(cursor:position("balls"), 1, "returning restores the remembered position")
  Assert.equal(selectedKey(control:status()), "GREAT_BALL", "returning restores the remembered selection")
  control:updateFixed({ navigate("down") })
  local returned = control:status()
  Assert.equal(returned.focus, "items", "leaving tabs returns to the grid")
  Assert.equal(returned.focusedAbsoluteIndex, 1, "leaving tabs returns to the remembered selection")
  Assert.equal(selectedKey(returned), "GREAT_BALL", "the refocused cell carries the remembered item")
  control:updateFixed({ { type = "confirm" } })
  settleEntry(control)
  Assert.equal(control:status().state, "action_menu", "confirming acts on the remembered selection")
end

function T.pointer_pocket_activation_enters_item_focus()
  local bag = stockTwoPockets(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("balls")
  local control = controller(bag, pocketCursor)
  local layout = BagLayout.resolve({ manifest = manifest(), heroVisible = true })
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().focus, "tabs", "setup focuses the tabs")
  tap(control, layout, 48, 16)
  Assert.equal(pocketCursor:currentPocket(), "medicine", "tapping a tab selects its pocket")
  Assert.equal(control:status().focus, "items", "tapping a tab enters item focus")
  Assert.equal(selectedKey(control:status()), "POTION", "tapping a tab reconciles the selection")
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().focus, "tabs", "setup refocuses the tabs")
  tap(control, layout, 80, 16)
  Assert.equal(pocketCursor:currentPocket(), "balls", "tapping the current tab keeps its pocket")
  Assert.equal(control:status().focus, "items", "tapping the current tab enters item focus")
  Assert.equal(selectedKey(control:status()), "POKE_BALL")
end

function T.cancel_focus_confirms_close_and_reports_once()
  local bag = stockTwoPockets(service())
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control = controller(bag, cursor)
  control:updateFixed({ navigate("down") })
  control:updateFixed({ navigate("down") })
  control:updateFixed({ navigate("right") })
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "cancel", "down past the bottom-right slot focuses cancel")
  control:updateFixed({ { type = "confirm" } })
  local first = control:takeResult()
  Assert.deepEqual(first, { kind = "closed" })
  Assert.isNil(control:takeResult(), "the close result reports exactly once")
  Assert.isFalse(control:status().open, "a closed controller stays closed")
  control:updateFixed({ navigate("up") })
  Assert.isNil(control:takeResult(), "a closed controller ignores further input")
end

function T.cancel_focus_ignores_horizontal_pocket_switches()
  local bag = stockTwoPockets(service())
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control = controller(bag, cursor)
  control:updateFixed({ navigate("down") })
  control:updateFixed({ navigate("down") })
  control:updateFixed({ navigate("right") })
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "cancel", "down past the bottom-right slot focuses cancel")
  control:updateFixed({ navigate("left") })
  Assert.equal(cursor:currentPocket(), "medicine", "left on cancel keeps the pocket")
  Assert.equal(control:status().focus, "cancel", "left on cancel keeps cancel focus")
  control:updateFixed({ navigate("right") })
  Assert.equal(cursor:currentPocket(), "medicine", "right on cancel keeps the pocket")
  Assert.equal(control:status().focus, "cancel", "right on cancel keeps cancel focus")
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "cancel", "down on cancel keeps cancel focus")
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().focus, "items", "up returns to the grid")
  Assert.equal(control:status().focusedAbsoluteIndex, 5, "up returns to the remembered cell")
end

function T.cancel_key_closes_from_browse()
  local bag = stockTwoPockets(service())
  local control = controller(bag, BagCursor.new())
  control:updateFixed({ { type = "cancel" } })
  Assert.deepEqual(control:takeResult(), { kind = "closed" })
end

function T.confirm_runs_a_timed_selection_entry_before_the_action_menu()
  local bag = stockTwoPockets(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("balls")
  local control = controller(bag, pocketCursor, true, 3)
  local revision = bag:revision()
  control:updateFixed({ { type = "confirm" } })
  local status = control:status()
  Assert.equal(status.state, "item_select", "confirming an item enters the selection entry first")
  Assert.equal(status.itemSelectElapsed, 0, "the entry clock starts at zero")
  Assert.equal(status.itemSelectTotal, 3, "the entry exposes its generated total")
  Assert.equal(bag:revision(), revision, "entering the selection entry never mutates inventory")
  control:updateFixed({ navigate("right") })
  Assert.equal(control:status().state, "item_select", "navigation stays inert during the entry")
  Assert.equal(control:status().itemSelectElapsed, 1, "input-carrying ticks still advance the entry clock once")
  control:updateFixed({ { type = "confirm" } })
  Assert.equal(control:status().state, "item_select", "confirm stays inert during the entry")
  Assert.equal(control:status().itemSelectElapsed, 2, "the clock advances exactly once per tick")
  control:updateFixed({})
  status = control:status()
  Assert.equal(status.state, "action_menu", "the entry completes into the action menu after its total")
  Assert.isTrue(type(status.actions) == "table" and #status.actions >= 2, "the menu offers an action plus cancel")
  Assert.equal(selectedKey(control:status()), "POKE_BALL")
  Assert.equal(bag:revision(), revision, "the entry never mutates inventory")
end

function T.confirm_on_an_item_opens_the_action_menu_without_mutation()
  local bag = stockTwoPockets(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("balls")
  local control = controller(bag, pocketCursor)
  local revision = bag:revision()
  control:updateFixed({ { type = "confirm" } })
  Assert.isNil(control:takeResult(), "confirming an item stays inside the bag")
  Assert.isTrue(control:status().open)
  for _ = 1, 64 do
    if control:status().state == "action_menu" then
      break
    end
    control:updateFixed({})
  end
  local status = control:status()
  Assert.equal(status.state, "action_menu", "the selection entry completes into the action menu")
  Assert.isTrue(type(status.actions) == "table" and #status.actions >= 2, "the menu offers an action plus cancel")
  Assert.equal(bag:revision(), revision, "opening the menu never mutates inventory")
  Assert.equal(selectedKey(control:status()), "POKE_BALL")
  control:updateFixed({ { type = "cancel" } })
  settleFeedback(control)
  Assert.equal(control:status().state, "browsing", "cancelling the menu returns to browsing")
  Assert.equal(bag:revision(), revision, "cancelling the menu never mutates inventory")
end

function T.action_menu_uses_physical_nodes_and_fixed_cancel()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5))
  Assert.isTrue(bag:add("ITEM_1", 2))
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control = controller(bag, cursor)
  control:updateFixed({ { type = "confirm" } })
  settleEntry(control)
  local status = control:status()
  Assert.equal(status.state, "action_menu")
  Assert.equal(status.actionNode, 1, "the first populated source slot owns initial focus")
  control:updateFixed({ navigate("right") })
  Assert.equal(control:status().actionNode, 0, "navigation follows the retail node table through empty slots")
  control:updateFixed({ navigate("right") })
  Assert.equal(control:status().actionNode, 1, "navigation returns to the physical slot")
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().actionNode, 3, "vertical navigation uses source adjacency")
  control:updateFixed({ navigate("left") })
  Assert.equal(control:status().actionNode, 2, "empty nodes remain focusable")
  control:updateFixed({ { type = "confirm" } })
  settleEntry(control)
  Assert.equal(control:status().state, "action_menu", "confirming an empty node is inert")
  control:updateFixed({ navigate("right") })
  control:updateFixed({ navigate("right") })
  Assert.equal(control:status().actionNode, 4)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  Assert.equal(control:status().state, "browsing", "node four is fixed Cancel")
end

function T.external_revision_removal_clamps_the_cursor_while_focus_may_go_empty()
  local bag = stockTwoPockets(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("balls")
  local control = controller(bag, pocketCursor)
  control:updateFixed({ navigate("right") })
  Assert.equal(selectedKey(control:status()), "GREAT_BALL")
  Assert.isTrue(bag:take("GREAT_BALL", 2), "an external mutation removes the focused item")
  control:updateFixed({})
  local status = control:status()
  Assert.equal(status.focus, "items")
  Assert.equal(status.focusedAbsoluteIndex, 1, "a valid focused cell is kept even when emptied")
  Assert.isNil(status.selected, "an emptied focus selects no item")
  Assert.equal(pocketCursor:position("balls"), 0, "the borrowed cursor keeps a valid occupied position")
end

function T.pointer_down_up_on_the_same_cell_selects()
  local bag = stockTwoPockets(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("balls")
  local control = controller(bag, pocketCursor)
  local x, y = 204, 56
  control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = x, y = y } })
  Assert.equal(selectedKey(control:status()), "POKE_BALL", "press alone never activates")
  control:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = x, y = y } })
  Assert.equal(selectedKey(control:status()), "GREAT_BALL", "release on the same cell selects")
end

function T.pointer_release_on_a_different_target_or_drag_does_nothing()
  local bag = stockTwoPockets(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("balls")
  local control = controller(bag, pocketCursor)
  local firstX, firstY = 76, 56
  local secondX, secondY = 204, 56
  control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = firstX, y = firstY } })
  control:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = secondX, y = secondY } })
  Assert.equal(selectedKey(control:status()), "POKE_BALL", "a drag across cells activates nothing")
  control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = firstX, y = firstY } })
  control:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = secondX, y = secondY, dragged = true } })
  Assert.equal(selectedKey(control:status()), "POKE_BALL", "a dragged release activates nothing")
end

function T.pointer_cancel_closes_and_pointer_tab_switches_pocket()
  local bag = stockTwoPockets(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("balls")
  local control = controller(bag, pocketCursor)
  local tabX, tabY = 48, 16
  control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = tabX, y = tabY } })
  control:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = tabX, y = tabY } })
  Assert.equal(pocketCursor:currentPocket(), "medicine", "tapping a tab selects its pocket")
  local cancelX, cancelY = 220, 176
  control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = cancelX, y = cancelY } })
  control:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = cancelX, y = cancelY } })
  Assert.deepEqual(control:takeResult(), { kind = "closed" }, "tapping cancel closes")
end

function T.stale_capture_cannot_activate()
  local bag = stockTwoPockets(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("balls")
  local control = controller(bag, pocketCursor)
  local x = 76
  local y = 56
  control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = x, y = y } })
  control:cancelPointerCapture()
  control:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = x, y = y } })
  Assert.equal(selectedKey(control:status()), "POKE_BALL", "a cancelled press never activates")
  Assert.isNil(control:takeResult())
end

function T.description_overlay_round_trip_in_constrained_mode()
  local bag = stockTwoPockets(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("balls")
  local control = controller(bag, pocketCursor, false)
  control:updateFixed({ { type = "menu" } })
  local status = control:status()
  Assert.equal(status.state, "description_overlay", "the info action overlays the description")
  Assert.equal(selectedKey(status), "POKE_BALL", "the overlay keeps the prior selection")
  control:updateFixed({ navigate("down") })
  Assert.equal(selectedKey(control:status()), "POKE_BALL", "navigation never escapes the overlay")
  control:updateFixed({ { type = "confirm" } })
  status = control:status()
  Assert.equal(status.state, "browsing", "confirm closes the overlay")
  Assert.equal(selectedKey(status), "POKE_BALL", "closing restores the exact selection")
  control:updateFixed({ { type = "menu" } })
  Assert.equal(control:status().state, "description_overlay")
  control:updateFixed({ { type = "cancel" } })
  Assert.equal(control:status().state, "browsing", "cancel closes the overlay instead of the app")
  Assert.isNil(control:takeResult())
end

function T.info_action_stays_inert_outside_constrained_mode()
  local bag = stockTwoPockets(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("balls")
  local control = controller(bag, pocketCursor)
  control:updateFixed({ { type = "menu" } })
  Assert.equal(control:status().state, "browsing", "two-pane modes keep the description in the hero pane")
end

function T.pointer_scroll_pages_the_window()
  local bag = stockEightItems(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("items")
  local control = controller(bag, pocketCursor)
  control:updateFixed({ { type = "pointer_scroll", pointerId = "touch:0", dx = 0, dy = 1 } })
  settleFeedback(control)
  local status = control:status()
  Assert.equal(status.visibleStart, 6, "scrolling down pages the window")
  Assert.equal(selectedKey(status), "ITEM_42", "paging carries the selection with the window")
  control:updateFixed({ { type = "pointer_scroll", pointerId = "touch:0", dx = 0, dy = -1 } })
  settleFeedback(control)
  status = control:status()
  Assert.equal(status.visibleStart, 0)
  Assert.equal(selectedKey(status), "ITEM_6")
end

function T.pointer_tap_on_a_different_cell_selects_only_while_tap_on_the_selected_cell_opens_the_menu()
  local bag = stockTwoPockets(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("balls")
  local control, layoutManifest = controller(bag, pocketCursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 204, 56)
  local status = control:status()
  Assert.equal(status.state, "browsing", "tapping a different cell only selects it")
  Assert.equal(selectedKey(status), "GREAT_BALL")
  Assert.equal(bag:revision(), revision, "first selection never mutates the inventory")
  tap(control, layout, 204, 56)
  settleEntry(control)
  status = control:status()
  Assert.equal(status.state, "action_menu", "activating the selected cell opens the action menu")
  Assert.isTrue(type(status.actions) == "table" and #status.actions >= 2, "the menu offers an action plus cancel")
  Assert.equal(bag:revision(), revision, "opening the menu never mutates the inventory")
end

function T.pointer_action_slot_tap_chooses_the_offered_slot_position()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a first manual-order item")
  Assert.isTrue(bag:add("ITEM_1", 2), "setup stocks a second manual-order item")
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, pocketCursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  tap(control, layout, 76, 56)
  settleEntry(control)
  Assert.equal(control:status().state, "action_menu", "activating the selected cell opens the action menu")
  tap(control, layout, 144, 176)
  Assert.equal(
    control:status().state,
    "move_select",
    "the second slot chooses the second offered action through pointer alone"
  )
end

function T.quantity_keyboard_and_pointer_use_source_control_identity()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 25))
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  tap(control, layout, 76, 56)
  control:updateFixed({ { type = "confirm" } })
  settleEntry(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_quantity")
  control:updateFixed({ navigate("right") })
  Assert.equal(control:status().quantity, 11, "keyboard right advances by ten")
  control:updateFixed({ navigate("left") })
  Assert.equal(control:status().quantity, 1, "keyboard left subtracts ten with a lower clamp")
  tap(control, layout, 16, 176)
  local status = control:status()
  Assert.equal(status.quantity, 25, "the source -100 touch control wraps at one")
  Assert.equal(status.quantityPressedControl, 3, "pointer state identifies the physical control")
end

function T.pointer_quantity_steps_confirm_and_nested_cancel_hold_across_updates()
  local bag = stockTwoPockets(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, pocketCursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  Assert.equal(control:status().state, "action_menu", "activating the selected cell opens the action menu")
  tap(control, layout, 144, 144)
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_quantity", "the first offered action starts the quantity picker")
  tap(control, layout, 80, 144)
  Assert.equal(control:status().quantity, 2, "the increment affordance steps the picked quantity")
  tap(control, layout, 80, 176)
  Assert.equal(control:status().quantity, 1, "the decrement affordance steps the picked quantity back")
  tap(control, layout, 144, 176)
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_confirm", "the confirm affordance asks for confirmation")
  -- Toss confirmation is a modal Yes/No prompt, not a Bag action slot: the
  -- YES row latches through the prompt interval, the typed result settles
  -- into a post-choice state without mutating, and only a later
  -- acknowledgement commits.
  settleTossPrompt(control)
  tap(control, layout, 224, 64)
  -- The press latched immediately, so the release half of the tap already
  -- consumed one confirmation step; eight further updates close the interval.
  for _ = 1, 8 do
    control:updateFixed({})
  end
  settleTossAck(control)
  local acknowledged = control:status()
  Assert.equal(acknowledged.state, "toss_ack", "tapping the YES row acknowledges without mutating")
  Assert.equal(bag:quantity("POTION"), 5, "the YES tap changes no quantities")
  Assert.equal(bag:revision(), revision, "the YES tap bumps no service revision")
  control:updateFixed({ { type = "confirm" } })
  local status = control:status()
  Assert.equal(status.state, "browsing", "the first acknowledgement returns to browsing")
  Assert.equal(bag:quantity("POTION"), 4, "one pointer toss removes the picked copies")
  Assert.equal(bag:revision(), revision + 1, "one pointer toss mutates exactly once")
  tap(control, layout, 76, 56)
  settleEntry(control)
  Assert.equal(control:status().state, "action_menu", "a later activation reopens the action menu")
  tap(control, layout, 220, 176)
  settleFeedback(control)
  Assert.equal(control:status().state, "browsing", "the nested cancel pops one level without mutation")
  Assert.equal(bag:revision(), revision + 1, "the nested cancel never mutates the inventory")
end

function T.dismiss_from_browsing_closes_without_unwinding()
  local control = controller(stockTwoPockets(service()), BagCursor.new())
  Assert.equal(control:status().state, "browsing", "setup starts in top-level browsing")
  control:updateFixed({ { type = "dismiss" } })
  Assert.deepEqual(control:takeResult(), { kind = "closed" }, "dismiss closes the bag immediately")
  Assert.isFalse(control:status().open, "the bag is closed")
end

function T.dismiss_from_a_nested_action_menu_closes_without_unwinding()
  local bag = stockTwoPockets(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("balls")
  local control = controller(bag, pocketCursor)
  local revision = bag:revision()
  control:updateFixed({ { type = "confirm" } })
  settleEntry(control)
  Assert.equal(control:status().state, "action_menu", "setup opens the nested action menu")
  control:updateFixed({ { type = "dismiss" } })
  Assert.deepEqual(control:takeResult(), { kind = "closed" }, "dismiss closes instead of popping one level")
  Assert.isFalse(control:status().open, "the bag is closed")
  Assert.equal(bag:revision(), revision, "dismiss never mutates the inventory")
end

function T.dismiss_from_a_toss_state_closes_without_unwinding()
  local bag = stockTwoPockets(service())
  local pocketCursor = BagCursor.new()
  pocketCursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, pocketCursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  Assert.equal(control:status().state, "action_menu", "setup opens the action menu")
  tap(control, layout, 144, 144)
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_quantity", "setup enters the nested quantity picker")
  control:updateFixed({ { type = "dismiss" } })
  Assert.deepEqual(control:takeResult(), { kind = "closed" }, "dismiss closes instead of popping to the menu")
  Assert.isFalse(control:status().open, "the bag is closed")
  Assert.equal(bag:revision(), revision, "dismiss never mutates the inventory")
end

function T.dismiss_ends_the_batch_so_later_events_cannot_reopen_or_mutate()
  local bag = stockTwoPockets(service())
  local control = controller(bag, BagCursor.new())
  local revision = bag:revision()
  control:updateFixed({ { type = "dismiss" }, { type = "confirm" }, navigate("down") })
  Assert.deepEqual(control:takeResult(), { kind = "closed" }, "only the terminal close survives the batch")
  Assert.isNil(control:takeResult(), "the close result is delivered exactly once")
  Assert.equal(bag:revision(), revision, "events after dismiss never mutate")
end

function T.unknown_events_are_programming_errors()
  local control = controller(stockTwoPockets(service()), BagCursor.new())
  Assert.throws(function()
    control:updateFixed({ { type = "warp" } })
  end)
end

-- Field-context selection intents: Use/Give publish one value-only
-- intent with the item identity and service revision, then stop the
-- batch; pick_held selects directly with no nested menu. The inventory
-- context never emits.

local function fieldController(bag, cursor, context)
  local layoutManifest = manifest()
  local function resolveLayout()
    return BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  end
  local monCatalog = {
    moveByNativeId = function(_, nativeId)
      assert(type(nativeId) == "number", "move lookup names its native identity")
      return {
        name = "TEST MOVE",
        moveType = "NORMAL",
        category = "physical",
        basePp = 35,
        power = 50,
        accuracy = 95,
        description = "A test move description.",
      }
    end,
  }
  return BagController.new({
    model = {
      refresh = function()
        return BagModel.build(bag, cursor, monCatalog)
      end,
    },
    cursor = cursor,
    context = context,
    resolveLayout = resolveLayout,
    promptShape = promptShape(),
    tossPrompt = tossPrompt(),
    itemSelectTicks = 3,
    textPolicy = textPolicy(),
    commands = {
      toss = function(itemKey, quantity)
        return bag:take(itemKey, quantity)
      end,
      move = function(pocketKey, fromIndex, toIndex)
        return bag:move(pocketKey, fromIndex, toIndex)
      end,
      register = function(itemKey)
        return bag:tryRegister(itemKey)
      end,
      unregister = function(itemKey)
        return bag:unregister(itemKey)
      end,
    },
    resolveActions = BagActionPolicy.forField(bag),
    isPickable = function(itemKey)
      return BagActionPolicy.isPickable(BagActionPolicy.fieldFacts(bag, itemKey))
    end,
  })
end

local function openFieldMenu(control)
  control:updateFixed({ { type = "confirm" } })
  for _ = 1, 64 do
    if control:status().state == "action_menu" then
      break
    end
    Assert.equal(control:status().state, "item_select")
    control:updateFixed({})
  end
  local status = control:status()
  Assert.equal(status.state, "action_menu", "confirming an item opens the action menu")
  return status
end

local function chooseActionSlot(control, slot)
  for _ = 1, 8 do
    local status = control:status()
    if status.actionNode == slot then
      control:updateFixed({ { type = "confirm" } })
      return control:status()
    end
    local node = assert(status.actionNode, "the menu exposes its node")
    control:updateFixed({ navigate(node < slot and "down" or "up") })
    if control:status().actionNode == node then
      control:updateFixed({ navigate("left") })
    end
  end
  error("the action menu never selects slot " .. tostring(slot), 0)
end

function T.field_use_emits_a_value_intent_and_stops_the_batch()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 3))
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control = fieldController(bag, cursor, "field")
  control:updateFixed({})
  openFieldMenu(control)
  local revision = bag:revision()
  control:updateFixed({ { type = "confirm" }, { type = "cancel" } })
  settleFeedback(control)
  local intent = assert(control:takeIntent(), "choosing Use must emit an intent")
  Assert.equal(intent.kind, "use", "the intent names its action")
  Assert.equal(intent.item, "POTION", "the intent snapshots the item identity")
  Assert.equal(intent.bagRevision, revision, "the intent snapshots the service revision")
  Assert.isNil(control:takeIntent(), "the intent drains exactly once")
  Assert.isNil(control:takeResult(), "an intent is not a terminal close")
  Assert.equal(bag:quantity("POTION"), 3, "emitting an intent mutates nothing")
end

-- TM/HM Use confirms through two source messages and the shared yes/no
-- prompt before the party target opens: No returns to browsing untouched,
-- Yes emits the original Use intent; HMs use their own boot line.
local function openMachineUse(itemKey)
  local bag = service()
  Assert.isTrue(bag:add(itemKey, 1), "setup stocks the machine")
  local cursor = BagCursor.new()
  cursor:setPocket("tmhm")
  cursor:setPosition("tmhm", 0)
  local control = fieldController(bag, cursor, "field")
  control:updateFixed({})
  openFieldMenu(control)
  chooseActionSlot(control, 0)
  settleFeedback(control)
  Assert.equal(control:status().state, "machine_use", "machine Use starts its confirmation")
  Assert.isNil(control:takeIntent(), "the first message withholds the party intent")
  return control, bag
end

function T.field_tm_use_confirms_with_boot_teach_and_prompt_before_intent()
  local control, bag = openMachineUse("TM01")
  control:updateFixed({})
  local boot = assert(control:status().lowerMessage, "the boot line prints")
  Assert.isTrue(boot.visibleText:find("Booted up a TM", 1, true) ~= nil, "the TM boot line shows")
  control:updateFixed({ { type = "confirm" } })
  control:updateFixed({})
  local teach = assert(control:status().lowerMessage, "the teach confirmation prints")
  Assert.isTrue(teach.visibleText:find("TEST MOVE", 1, true) ~= nil, "the teach prompt names the move")
  control:updateFixed({})
  local prompt = assert(control:status().yesNoPrompt, "the yes/no prompt opens after the teach line")
  Assert.equal(prompt.selected, "yes", "the prompt preselects Yes")
  control:updateFixed({ navigate("down") })
  Assert.equal(assert(control:status().yesNoPrompt).selected, "no", "down toggles to No")
  control:updateFixed({ { type = "confirm" } })
  settlePromptChoice(control)
  Assert.equal(control:status().state, "browsing", "No returns to the bag")
  Assert.isNil(control:takeIntent(), "No emits no party intent")
  Assert.equal(bag:quantity("TM01"), 1, "No consumes nothing")
end

function T.field_hm_use_confirms_then_emits_the_use_intent()
  local control, bag = openMachineUse("HM01")
  control:updateFixed({})
  local boot = assert(control:status().lowerMessage, "the HM boot line prints")
  Assert.isTrue(boot.visibleText:find("Booted up an HM", 1, true) ~= nil, "the HM boot line shows")
  control:updateFixed({ { type = "confirm" } })
  control:updateFixed({})
  control:updateFixed({})
  Assert.notNil(control:status().yesNoPrompt, "the teach prompt opens after the message")
  control:updateFixed({ { type = "confirm" } })
  settlePromptChoice(control)
  local intent = assert(control:takeIntent(), "Yes emits the party use intent")
  Assert.equal(intent.kind, "use")
  Assert.equal(intent.item, "HM01")
  Assert.equal(control:status().state, "browsing", "the bag returns to browsing while the party opens")
  Assert.equal(bag:quantity("HM01"), 1, "the bag does not consume before teaching")
end

function T.field_give_emits_a_value_intent()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 3))
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control = fieldController(bag, cursor, "field")
  control:updateFixed({})
  openFieldMenu(control)
  chooseActionSlot(control, 2)
  settleFeedback(control)
  local intent = assert(control:takeIntent(), "choosing Give must emit an intent")
  Assert.equal(intent.kind, "give", "the intent names its action")
  Assert.equal(intent.item, "POTION", "the intent snapshots the item identity")
  Assert.isNil(control:takeIntent(), "the intent drains exactly once")
end

function T.pick_held_selects_directly_with_no_nested_menu()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 3))
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control = fieldController(bag, cursor, "pick_held")
  control:updateFixed({})
  control:updateFixed({ { type = "confirm" } })
  local intent = assert(control:takeIntent(), "confirming a pickable item must emit")
  Assert.equal(intent.kind, "pick", "the picker emits selections")
  Assert.equal(intent.item, "POTION", "the pick snapshots the item identity")
  Assert.isNil(control:takeResult(), "a pick is not a terminal close")
end

function T.pick_held_ignores_ineligible_items()
  local bag = service()
  Assert.isTrue(bag:add("HM01", 1))
  local cursor = BagCursor.new()
  cursor:setPocket("tmhm")
  local control = fieldController(bag, cursor, "pick_held")
  control:updateFixed({})
  control:updateFixed({ { type = "confirm" } })
  Assert.isNil(control:takeIntent(), "a hidden machine emits no pick")
  Assert.isNil(control:takeResult(), "ignoring a pick closes nothing")
  Assert.equal(bag:quantity("HM01"), 1, "ignoring a pick mutates nothing")
end

function T.inventory_context_emits_no_intents()
  local control = controller(stockTwoPockets(service()), BagCursor.new())
  control:updateFixed({})
  control:updateFixed({ { type = "confirm" } })
  Assert.isNil(control:takeIntent(), "the inventory context never emits")
end

local function stockItemsPocket(bag, quantity)
  local natives = { 6, 12, 18, 24, 30, 36, 42, 48 }
  assert(quantity >= 1 and quantity <= #natives, "the padded-grid probe needs one to eight items")
  for index = 1, quantity do
    Assert.isTrue(bag:add("ITEM_" .. natives[index], 1))
  end
  return bag
end

local function itemsControl(bag, pocketKey)
  local cursor = BagCursor.new()
  cursor:setPocket(pocketKey or "items")
  return controller(bag, cursor), cursor
end

function T.empty_pocket_opens_on_the_first_cell_with_no_item_selected()
  local control, cursor = itemsControl(service())
  local status = control:status()
  Assert.equal(status.focus, "items")
  Assert.equal(status.focusedAbsoluteIndex, 0, "browse focus starts on the top-left visible cell")
  Assert.equal(status.focusedVisibleIndex, 0)
  Assert.isNil(status.selected, "an empty focus selects no item")
  Assert.isNil(status.selectedAbsoluteIndex, "an empty focus publishes no item index")
  Assert.equal(cursor:position("items"), 0, "the borrowed cursor keeps a valid occupied position")
end

function T.empty_pocket_grid_navigation_reaches_every_cell()
  local control, cursor = itemsControl(service())
  local function focusedAbsolute()
    local status = control:status()
    Assert.equal(status.focus, "items")
    return assert(status.focusedAbsoluteIndex, "browse focus always names its cell")
  end
  Assert.equal(focusedAbsolute(), 0)
  control:updateFixed({ navigate("right") })
  Assert.equal(focusedAbsolute(), 1)
  control:updateFixed({ navigate("down") })
  Assert.equal(focusedAbsolute(), 3)
  control:updateFixed({ navigate("down") })
  Assert.equal(focusedAbsolute(), 5)
  control:updateFixed({ navigate("left") })
  Assert.equal(focusedAbsolute(), 4)
  control:updateFixed({ navigate("up") })
  Assert.equal(focusedAbsolute(), 2)
  control:updateFixed({ navigate("up") })
  Assert.equal(focusedAbsolute(), 0)
  Assert.isNil(control:status().selected, "empty navigation never invents a selection")
  Assert.equal(cursor:position("items"), 0, "empty navigation never moves the occupied cursor")
end

function T.empty_pocket_confirm_and_info_stay_no_ops()
  local control, cursor = itemsControl(service())
  local revision = cursor:position("items")
  control:updateFixed({ navigate("right") })
  control:updateFixed({ { type = "confirm" } })
  Assert.equal(control:status().state, "browsing", "confirming an empty cell opens no menu")
  Assert.isNil(control:takeResult(), "confirming an empty cell closes nothing")
  Assert.equal(cursor:position("items"), revision, "confirming an empty cell moves no cursor")
  local narrow = controller(service(), BagCursor.new(), false)
  narrow:updateFixed({ { type = "menu" } })
  Assert.equal(narrow:status().state, "browsing", "info on an empty cell overlays nothing")
  Assert.isNil(narrow:takeResult())
end

function T.empty_pocket_vertical_edges_reach_tabs_and_cancel_and_return()
  local control, _ = itemsControl(service())
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().focus, "tabs", "up past the top row focuses the tabs")
  Assert.equal(control:status().tabFocusPocket, "items")
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "items", "leaving tabs returns to the grid")
  Assert.equal(control:status().focusedAbsoluteIndex, 0, "vertical return restores the remembered cell")
  control:updateFixed({ navigate("down") })
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "items")
  Assert.equal(control:status().focusedAbsoluteIndex, 4)
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "tabs", "down from the bottom-left slot focuses the pocket tab")
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focusedAbsoluteIndex, 4, "the tab returns to the remembered cell")
  control:updateFixed({ navigate("right") })
  Assert.equal(control:status().focusedAbsoluteIndex, 5)
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "cancel", "down past the bottom-right slot focuses cancel")
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().focus, "items")
  Assert.equal(control:status().focusedAbsoluteIndex, 5, "cancel returns to the remembered cell")
end

function T.single_item_pocket_keeps_selection_while_empty_neighbors_take_focus()
  local control, cursor = itemsControl(stockItemsPocket(service(), 1))
  local status = control:status()
  Assert.equal(status.focusedAbsoluteIndex, 0)
  Assert.equal(selectedKey(status), "ITEM_6")
  control:updateFixed({ navigate("right") })
  status = control:status()
  Assert.equal(status.focus, "items")
  Assert.equal(status.focusedAbsoluteIndex, 1)
  Assert.equal(status.focusedVisibleIndex, 1)
  Assert.isNil(status.selected, "an empty focus clears the browse selection")
  Assert.isNil(status.selectedAbsoluteIndex)
  Assert.equal(cursor:position("items"), 0, "empty focus never invents an item index")
  control:updateFixed({ { type = "confirm" } })
  Assert.equal(control:status().state, "browsing", "confirming an empty cell opens no menu")
  Assert.isNil(control:takeResult())
end

function T.five_item_pocket_pads_to_a_full_row()
  local control, _ = itemsControl(stockItemsPocket(service(), 5))
  control:updateFixed({ navigate("down") })
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focusedAbsoluteIndex, 4)
  Assert.equal(selectedKey(control:status()), "ITEM_30")
  control:updateFixed({ navigate("right") })
  local status = control:status()
  Assert.equal(status.focusedAbsoluteIndex, 5, "the padded trailing cell takes focus")
  Assert.isNil(status.selected)
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "cancel", "down past the padded row focuses cancel")
end

function T.six_item_pocket_bottom_row_reaches_cancel()
  local control, _ = itemsControl(stockItemsPocket(service(), 6))
  control:updateFixed({ navigate("down") })
  control:updateFixed({ navigate("down") })
  control:updateFixed({ navigate("right") })
  Assert.equal(control:status().focusedAbsoluteIndex, 5)
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "cancel", "no fabricated row follows the last occupied row")
end

function T.trailing_empty_cell_after_an_odd_row_takes_keyboard_focus()
  local control, cursor = itemsControl(stockItemsPocket(service(), 7))
  control:updateFixed({ navigate("right") })
  Assert.equal(cursor:position("items"), 1)
  -- The right edge turns the page, landing on the padded cell past
  -- the six stocked items; vertical edges never turn it.
  control:updateFixed({ navigate("right") })
  settleFeedback(control)
  local status = control:status()
  Assert.equal(status.focus, "items")
  Assert.equal(status.focusedAbsoluteIndex, 7, "the padded cell past six items takes focus")
  Assert.equal(status.focusedVisibleIndex, 1)
  Assert.equal(status.visibleStart, 6, "the window turns to the page holding the padded cell")
  Assert.isNil(status.selected)
  Assert.isNil(status.selectedAbsoluteIndex)
  Assert.equal(cursor:position("items"), 1, "scroll follows focus but selection stays occupied")
  control:updateFixed({ { type = "confirm" } })
  Assert.equal(control:status().state, "browsing", "confirming the padded cell opens no menu")
  Assert.isNil(control:takeResult())
end

function T.eight_item_pocket_pages_without_fabricated_pages()
  local control, cursor = itemsControl(stockItemsPocket(service(), 8))
  control:updateFixed({ navigate("right") })
  -- The right edge turns the page to its second cell.
  control:updateFixed({ navigate("right") })
  settleFeedback(control)
  local status = control:status()
  Assert.equal(status.focusedAbsoluteIndex, 7)
  Assert.equal(status.focusedVisibleIndex, 1)
  Assert.equal(status.visibleStart, 6, "the window shows the second page, not a row-scrolled window")
  Assert.equal(selectedKey(status), "ITEM_48")
  Assert.equal(cursor:position("items"), 7, "occupied focus synchronizes the cursor")
  Assert.equal(cursor:scroll("items"), 6)
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "items")
  Assert.equal(control:status().focusedAbsoluteIndex, 9, "down reaches the partial page's empty cell")
  control:updateFixed({ navigate("down") })
  control:updateFixed({ navigate("right") })
  settleFeedback(control)
  Assert.equal(control:status().focusedAbsoluteIndex, 5, "right past the last column wraps to the first page")
  Assert.equal(control:status().visibleStart, 0)
  control:updateFixed({ navigate("right") })
  settleFeedback(control)
  Assert.equal(control:status().focusedAbsoluteIndex, 11, "right past the last column wraps to the last page")
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "cancel", "no fabricated page follows the last page")
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().focusedAbsoluteIndex, 11, "cancel returns to the remembered cell")
end

function T.browse_journey_across_tabs_and_cancel_keeps_window_and_memory()
  local bag = stockEightItems(service())
  local cursor = BagCursor.new()
  cursor:setPocket("items")
  local control = controller(bag, cursor)
  control:updateFixed({ navigate("right") })
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focusedAbsoluteIndex, 3)
  control:updateFixed({ navigate("up") })
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().focus, "tabs", "up past the top row focuses the tabs")
  Assert.equal(control:status().tabFocusPocket, "items")
  Assert.equal(cursor:currentPocket(), "items", "entering tabs never commits")
  local revision = bag:revision()
  control:updateFixed({ navigate("right") })
  Assert.equal(control:status().tabFocusPocket, "medicine", "tab travel moves the candidate")
  Assert.equal(cursor:currentPocket(), "items", "tab travel never commits")
  control:updateFixed({ navigate("left") })
  control:updateFixed({ navigate("left") })
  Assert.equal(control:status().tabFocusPocket, "key_items", "tab travel past the first pocket wraps")
  Assert.equal(cursor:currentPocket(), "items", "wrap never commits")
  Assert.equal(bag:revision(), revision, "tab travel never mutates inventory")
  control:updateFixed({ navigate("right") })
  Assert.equal(control:status().tabFocusPocket, "items")
  control:updateFixed({ navigate("down") })
  local status = control:status()
  Assert.equal(status.focus, "items", "leaving tabs returns to the grid")
  Assert.equal(status.focusedAbsoluteIndex, 1, "vertical return restores the remembered cell")
  Assert.equal(cursor:currentPocket(), "items", "abandoning the candidate never commits")
end

function T.external_removal_of_the_focused_item_normalizes_focus()
  local bag = stockTwoPockets(service())
  local cursor = BagCursor.new()
  cursor:setPocket("balls")
  local control = controller(bag, cursor)
  control:updateFixed({ navigate("right") })
  Assert.equal(selectedKey(control:status()), "GREAT_BALL")
  Assert.isTrue(bag:take("GREAT_BALL", 2), "an external mutation removes the focused item")
  control:updateFixed({})
  local status = control:status()
  local focused = assert(status.focusedAbsoluteIndex, "focus normalizes to a valid cell after removal")
  Assert.isTrue(focused >= 0 and focused < 6, "the normalized focus stays inside the logical grid")
  Assert.equal(cursor:position("balls"), 0, "the borrowed cursor keeps a valid occupied position")
  control:updateFixed({ navigate("left") })
  control:updateFixed({ navigate("down") })
  status = control:status()
  Assert.isTrue(status.focus == "items" or status.focus == "cancel", "navigation resolves after the revision")
end

function T.pointer_hover_and_tap_focus_empty_browse_cells_without_opening_actions()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5))
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control = controller(bag, cursor)
  local x = 204
  local y = 56
  control:updateFixed({ { type = "pointer_move", pointerId = "touch:0", x = x, y = y } })
  local status = control:status()
  Assert.equal(status.focus, "items")
  Assert.equal(status.focusedVisibleIndex, 1, "hover focuses the empty browse cell")
  Assert.isNil(status.selected)
  Assert.equal(cursor:position("medicine"), 0, "hover never invents an item index")
  control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = x, y = y } })
  control:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = x, y = y } })
  Assert.equal(control:status().state, "browsing", "tapping an empty cell opens no menu")
  Assert.isNil(control:takeResult())
  control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = x, y = y } })
  control:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = x, y = y } })
  Assert.equal(control:status().state, "browsing", "confirming an empty cell opens no menu")
  Assert.isNil(control:takeResult())
end

function T.scrolled_partial_window_keyboard_reaches_every_visible_cell_before_cancel()
  local bag = stockItemsPocket(service(), 8)
  local control, cursor = itemsControl(bag)
  local revision = bag:revision()
  control:updateFixed({ { type = "pointer_scroll", pointerId = "touch:0", dx = 0, dy = 1 } })
  settleFeedback(control)
  local status = control:status()
  Assert.equal(status.visibleStart, 6, "paging carries the window to the partial page")
  Assert.equal(status.focusedAbsoluteIndex, 6)
  Assert.equal(status.focusedVisibleIndex, 0)
  Assert.equal(selectedKey(status), "ITEM_42")
  control:updateFixed({ navigate("right") })
  status = control:status()
  Assert.equal(status.focusedAbsoluteIndex, 7, "right reaches the second occupied cell")
  Assert.equal(status.focusedVisibleIndex, 1)
  Assert.equal(selectedKey(status), "ITEM_48")
  control:updateFixed({ navigate("down") })
  status = control:status()
  Assert.equal(status.focus, "items", "down from the first row stays inside the visible window")
  Assert.equal(status.focusedAbsoluteIndex, 9, "down from cell 7 reaches the empty cell below it")
  Assert.equal(status.focusedVisibleIndex, 3)
  Assert.isNil(status.selected, "an empty focus selects no item")
  control:updateFixed({ navigate("left") })
  status = control:status()
  Assert.equal(status.focusedAbsoluteIndex, 8, "left reaches the empty row sibling")
  Assert.equal(status.focusedVisibleIndex, 2)
  Assert.isNil(status.selected, "an empty focus selects no item")
  control:updateFixed({ navigate("down") })
  status = control:status()
  Assert.equal(status.focusedAbsoluteIndex, 10, "down reaches the last-row empty cell")
  Assert.equal(status.focusedVisibleIndex, 4)
  Assert.isNil(status.selected, "an empty focus selects no item")
  control:updateFixed({ navigate("right") })
  status = control:status()
  Assert.equal(status.focusedAbsoluteIndex, 11, "right reaches the final visible cell")
  Assert.equal(status.focusedVisibleIndex, 5)
  Assert.isNil(status.selected, "an empty focus selects no item")
  Assert.equal(cursor:position("items"), 7, "empty focus never moves the occupied cursor")
  Assert.equal(cursor:scroll("items"), 6, "empty focus keeps the scrolled window")
  Assert.equal(bag:revision(), revision, "keyboard focus never mutates inventory")
  control:updateFixed({ navigate("down") })
  Assert.equal(control:status().focus, "cancel", "down past the last visible row focuses cancel")
  control:updateFixed({ navigate("up") })
  status = control:status()
  Assert.equal(status.focus, "items", "cancel returns to the grid")
  Assert.equal(status.focusedAbsoluteIndex, 11, "cancel returns to the remembered cell")
end

function T.scrolled_partial_window_pointer_targets_every_trailing_empty_cell_exactly()
  local bag = stockItemsPocket(service(), 8)
  local control, cursor = itemsControl(bag)
  control:updateFixed({ { type = "pointer_scroll", pointerId = "touch:0", dx = 0, dy = 1 } })
  settleFeedback(control)
  Assert.equal(control:status().visibleStart, 6, "setup pages to the partial window")
  local revision = bag:revision()
  local cells = {
    { x = 48, y = 96, absolute = 8, visible = 2 },
    { x = 176, y = 96, absolute = 9, visible = 3 },
    { x = 48, y = 136, absolute = 10, visible = 4 },
    { x = 176, y = 136, absolute = 11, visible = 5 },
  }
  for _, cell in ipairs(cells) do
    local x = cell.x
    local y = cell.y
    control:updateFixed({ { type = "pointer_move", pointerId = "touch:0", x = x, y = y } })
    local status = control:status()
    Assert.equal(status.focus, "items")
    Assert.equal(status.focusedAbsoluteIndex, cell.absolute, "hover focuses the exact empty cell")
    Assert.equal(status.focusedVisibleIndex, cell.visible)
    Assert.isNil(status.selected, "hovering an empty cell selects no item")
    Assert.equal(cursor:position("items"), 6, "hover never moves the occupied cursor")
    control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = x, y = y } })
    control:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = x, y = y } })
    status = control:status()
    Assert.equal(status.state, "browsing", "tapping an empty cell opens no menu")
    Assert.isNil(control:takeResult(), "tapping an empty cell closes nothing")
    Assert.equal(bag:revision(), revision, "pointer focus never mutates inventory")
  end
  Assert.equal(cursor:scroll("items"), 6, "pointer focus keeps the scrolled window")
end

function T.external_fill_of_the_focused_empty_cell_reconciles_selection_before_confirm()
  local bag = stockItemsPocket(service(), 1)
  local control, cursor = itemsControl(bag)
  control:updateFixed({ navigate("right") })
  local status = control:status()
  Assert.equal(status.focusedAbsoluteIndex, 1, "setup focuses the empty neighbor")
  Assert.isNil(status.selected, "an empty focus selects no item")
  Assert.equal(cursor:position("items"), 0)
  Assert.isTrue(bag:add("ITEM_12", 1), "an external mutation fills the focused cell")
  control:updateFixed({})
  status = control:status()
  Assert.equal(status.focusedAbsoluteIndex, 1, "reconciliation keeps the focused cell")
  Assert.equal(cursor:position("items"), 1, "reconciliation carries the cursor to the focused cell")
  Assert.equal(status.selectedAbsoluteIndex, 1)
  Assert.equal(selectedKey(status), "ITEM_12", "focus and selection name the same new item")
  local revision = bag:revision()
  control:updateFixed({ { type = "confirm" } })
  settleEntry(control)
  status = control:status()
  Assert.equal(status.state, "action_menu", "confirming the reconciled cell opens its menu")
  Assert.isTrue(type(status.actions) == "table" and #status.actions >= 1, "the menu offers an action plus cancel")
  Assert.equal(bag:revision(), revision, "opening the menu never mutates inventory")
  control:updateFixed({})
  Assert.equal(control:status().state, "action_menu", "the menu survives a quiet update")
end

---@param actions table<integer, table<string, unknown>>|nil the published action set
---@param id string the action identity to locate
---@return table<string, unknown>? the matching action record, when offered
local function actionById(actions, id)
  if actions == nil then
    return nil
  end
  for _, action in ipairs(actions) do
    if action.id == id then
      return action
    end
  end
  return nil
end

-- An open action menu survives an external revision that keeps the same
-- selected item: the menu stays open on the item while its offered actions
-- follow the live registration facts, and a later confirm dispatches the
-- refreshed action rather than the snapshot from when the menu opened.
function T.external_registration_revision_refreshes_same_item_actions_before_dispatch()
  local bag = service()
  Assert.isTrue(bag:add("BICYCLE", 1))
  local cursor = BagCursor.new()
  cursor:setPocket("key_items")
  local control = controller(bag, cursor)
  Assert.equal(selectedKey(control:status()), "BICYCLE", "setup selects the stocked bicycle")
  control:updateFixed({ { type = "confirm" } })
  settleEntry(control)
  local opened = control:status()
  Assert.equal(opened.state, "action_menu", "confirming the bicycle opens the action menu")
  Assert.equal(selectedKey(opened), "BICYCLE", "the menu keeps the confirmed selection")
  Assert.equal(opened.actionNode, 1, "the lone registration action owns initial focus")
  local offered =
    assert(actionById(opened.actions, "register"), "the menu offers registration while the bicycle is unregistered")
  Assert.equal(offered.slot, 1, "registration keeps its physical slot")
  Assert.isNil(actionById(opened.actions, "unregister"), "release is absent while nothing is registered")
  Assert.equal(bag:tryRegister("BICYCLE"), "slot1", "an external revision registers the same bicycle")
  control:updateFixed({})
  local refreshed = control:status()
  Assert.equal(refreshed.state, "action_menu", "the menu survives a same-item external revision")
  Assert.equal(selectedKey(refreshed), "BICYCLE", "the revision keeps the semantic selection")
  Assert.equal(refreshed.actionNode, 1, "the revision keeps the physical focus node")
  local released =
    assert(actionById(refreshed.actions, "unregister"), "the quiet refresh exposes release for the registered bicycle")
  Assert.equal(released.slot, 1, "release keeps the registration slot")
  Assert.isNil(actionById(refreshed.actions, "register"), "registration is absent while registered")
  Assert.isTrue(bag:unregister("BICYCLE"), "a second external revision releases the bicycle")
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  local dispatched = control:status()
  Assert.equal(dispatched.state, "browsing", "confirming dispatches through the refreshed menu")
  Assert.deepEqual(
    bag:registeredItems(),
    { "BICYCLE" },
    "the confirm runs the current registration, not the stale release"
  )
end

-- A lone copy skips the quantity picker: choosing Toss with exactly one
-- owned copy opens the modal Yes/No confirmation directly with the picked
-- quantity of one, without ever entering the quantity state.
function T.single_copy_toss_skips_the_quantity_picker()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 1), "setup stocks a single tossable copy")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  Assert.equal(control:status().state, "action_menu", "activating the selected cell opens the action menu")
  tap(control, layout, 144, 144)
  settleFeedback(control)
  local status = control:status()
  Assert.equal(status.state, "toss_confirm", "a single copy confirms without the quantity picker")
  Assert.equal(status.quantity, 1, "the skipped picker preselects the one owned copy")
  settleTossPrompt(control)
  status = control:status()
  local prompt = assert(status.yesNoPrompt, "the confirmation exposes its modal prompt presentation")
  Assert.equal(prompt.selected, "yes", "the prompt opens with YES selected")
  Assert.deepEqual(prompt.buttons.yes, { x = 200, y = 48, width = 48, height = 32 }, "YES sits on the upper row")
  Assert.deepEqual(prompt.buttons.no, { x = 200, y = 80, width = 48, height = 32 }, "NO stacks below YES")
  Assert.equal(bag:revision(), revision, "skipping the picker mutates nothing")
  Assert.equal(bag:quantity("POTION"), 1, "skipping the picker changes no quantities")
end

-- Cancelling the quantity picker returns straight to browsing: the
-- cancelled amount never reopens the action menu and never mutates.
function T.quantity_cancel_returns_directly_to_browsing()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_quantity", "setup enters the quantity picker")
  control:updateFixed({ { type = "cancel" } })
  settleFeedback(control)
  local status = control:status()
  Assert.equal(status.state, "browsing", "one cancel leaves the picker for browsing")
  Assert.equal(bag:revision(), revision, "cancelling the picker mutates nothing")
  Assert.equal(bag:quantity("POTION"), 5, "cancelling the picker changes no quantities")
end

-- Down plus confirm is a rejection, never a destructive confirmation: the
-- vertical toggle moves YES to NO, and accepting NO returns to browsing
-- with the inventory untouched.
function T.down_then_confirm_rejects_the_toss()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_confirm", "setup reaches the modal confirmation")
  settleTossPrompt(control)
  control:updateFixed({ navigate("down") })
  local prompt = assert(control:status().yesNoPrompt, "the confirmation exposes its modal prompt")
  Assert.equal(prompt.selected, "no", "down toggles YES to NO")
  control:updateFixed({ { type = "confirm" } })
  settlePromptChoice(control)
  local status = control:status()
  Assert.equal(status.state, "browsing", "accepting NO returns to browsing")
  Assert.equal(bag:revision(), revision, "a rejected toss mutates nothing")
  Assert.equal(bag:quantity("POTION"), 5, "a rejected toss changes no quantities")
end

-- The modal rows own pointer confirmation: YES acknowledges into the
-- post-choice state and NO returns to browsing, both without mutating,
-- while the retired action-slot and cancel coordinates resolve nothing.
function T.pointer_rows_resolve_the_choice_and_retired_controls_resolve_nothing()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_confirm", "setup reaches the modal confirmation")
  settleTossPrompt(control)
  tap(control, layout, 48, 176)
  Assert.equal(control:status().state, "toss_confirm", "the retired slot coordinate never confirms")
  Assert.equal(bag:revision(), revision, "the retired slot coordinate mutates nothing")
  tap(control, layout, 224, 180)
  Assert.equal(control:status().state, "toss_confirm", "the retired cancel coordinate never cancels")
  Assert.equal(bag:revision(), revision, "the retired cancel coordinate mutates nothing")
  tap(control, layout, 224, 96)
  settlePromptChoice(control)
  Assert.equal(control:status().state, "browsing", "the NO row returns to browsing")
  Assert.equal(bag:revision(), revision, "the NO row mutates nothing")
  Assert.equal(bag:quantity("POTION"), 5, "the NO row changes no quantities")
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_confirm", "setup reaches the modal confirmation again")
  settleTossPrompt(control)
  tap(control, layout, 224, 64)
  settlePromptChoice(control)
  settleTossAck(control)
  local acknowledged = control:status()
  Assert.equal(acknowledged.state, "toss_ack", "the YES row acknowledges without mutating")
  Assert.isNil(acknowledged.yesNoPrompt, "the prompt closes once YES is accepted")
  Assert.equal(bag:revision(), revision, "the YES row mutates nothing")
  Assert.equal(bag:quantity("POTION"), 5, "the YES row changes no quantities")
end

-- Accepting YES is non-destructive: the controller enters the
-- acknowledgement state with the picked amount, and only a later
-- acknowledgement commits exactly once.
function T.yes_then_a_later_acknowledgement_commits_exactly_once()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  settleTossPrompt(control)
  control:updateFixed({ { type = "confirm" } })
  settlePromptChoice(control)
  settleTossAck(control)
  local acknowledged = control:status()
  Assert.equal(acknowledged.state, "toss_ack", "accepting YES enters the acknowledgement state")
  Assert.equal(acknowledged.quantity, 1, "the acknowledgement carries the picked amount")
  Assert.equal(bag:revision(), revision, "entering the acknowledgement mutates nothing")
  control:updateFixed({ { type = "confirm" } })
  local committed = control:status()
  Assert.equal(committed.state, "browsing", "the first acknowledgement returns to browsing")
  Assert.equal(bag:quantity("POTION"), 4, "the acknowledgement removes the picked copies")
  Assert.equal(bag:revision(), revision + 1, "the acknowledgement mutates exactly once")
  control:updateFixed({ { type = "confirm" } })
  Assert.equal(bag:quantity("POTION"), 4, "a later input cannot repeat the toss")
  Assert.equal(bag:revision(), revision + 1, "a later input bumps no further revision")
end

-- Cancelling from the acknowledgement commits exactly like confirming:
-- the first later cancel removes the picked copies and returns to
-- browsing without needing a prior arming input.
function T.cancel_from_the_acknowledgement_commits_immediately()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  settleTossPrompt(control)
  control:updateFixed({ { type = "confirm" } })
  settlePromptChoice(control)
  settleTossAck(control)
  Assert.equal(control:status().state, "toss_ack", "setup reaches the acknowledgement state")
  Assert.equal(bag:revision(), revision, "entering the acknowledgement mutates nothing")
  control:updateFixed({ { type = "cancel" } })
  local committed = control:status()
  Assert.equal(committed.state, "browsing", "the first cancel returns to browsing")
  Assert.equal(bag:quantity("POTION"), 4, "the cancel removes the picked copies")
  Assert.equal(bag:revision(), revision + 1, "the cancel mutates exactly once")
end

-- A press inside the pane acknowledges like the keys do: the first
-- in-pane press on a later update commits and returns to browsing.
function T.pointer_press_inside_the_pane_acknowledges_immediately()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  settleTossPrompt(control)
  control:updateFixed({ { type = "confirm" } })
  settlePromptChoice(control)
  settleTossAck(control)
  Assert.equal(control:status().state, "toss_ack", "setup reaches the acknowledgement state")
  Assert.equal(bag:revision(), revision, "entering the acknowledgement mutates nothing")
  control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = 10, y = 10 } })
  local committed = control:status()
  Assert.equal(committed.state, "browsing", "the first in-pane press returns to browsing")
  Assert.equal(bag:quantity("POTION"), 4, "the in-pane press removes the picked copies")
  Assert.equal(bag:revision(), revision + 1, "the in-pane press mutates exactly once")
end

-- A press outside the pane resolves nothing: the acknowledgement state
-- holds and the inventory stays untouched.
function T.pointer_press_outside_the_pane_never_acknowledges()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  settleTossPrompt(control)
  control:updateFixed({ { type = "confirm" } })
  settlePromptChoice(control)
  settleTossAck(control)
  Assert.equal(control:status().state, "toss_ack", "setup reaches the acknowledgement state")
  control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = 300, y = 200 } })
  Assert.equal(control:status().state, "toss_ack", "a press outside the pane never acknowledges")
  Assert.equal(bag:quantity("POTION"), 5, "the outside press changes no quantities")
  Assert.equal(bag:revision(), revision, "the outside press mutates nothing")
end

-- The YES-producing input edge never doubles as the acknowledgement: two
-- confirms in one batch still leave the controller waiting in the
-- acknowledgement state with the inventory untouched.
function T.yes_and_acknowledgement_cannot_share_one_input_batch()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_confirm", "setup reaches the modal confirmation")
  control:updateFixed({ { type = "confirm" }, { type = "confirm" } })
  settleTossPrompt(control)
  control:updateFixed({ { type = "confirm" } })
  settlePromptChoice(control)
  settleTossAck(control)
  Assert.equal(
    control:status().state,
    "toss_ack",
    "the shared batch never decides early; YES still waits for later input"
  )
  Assert.equal(bag:revision(), revision, "the shared batch mutates nothing")
  Assert.equal(bag:quantity("POTION"), 5, "the shared batch changes no quantities")
end

-- Cancelling the modal prompt resolves NO: one cancel press returns to
-- browsing without mutation instead of reopening the action menu.
function T.modal_cancel_resolves_no_and_returns_to_browsing()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_confirm", "setup reaches the modal confirmation")
  settleTossPrompt(control)
  control:updateFixed({ { type = "cancel" } })
  settlePromptChoice(control)
  Assert.equal(control:status().state, "browsing", "one modal cancel returns to browsing")
  Assert.equal(bag:revision(), revision, "the modal cancel mutates nothing")
end

-- Accepting YES only latches the modal choice: the controller stays in
-- the confirmation state through every later prompt update, mirrors the
-- prompt highlight phase, and only the terminal prompt update acknowledges
-- into the post-choice state without mutating. A later acknowledgement
-- still commits exactly once.
function T.toss_acceptance_waits_through_the_prompt_interval_before_acknowledging()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_confirm", "setup reaches the modal confirmation")
  settleTossPrompt(control)
  control:updateFixed({ { type = "confirm" } })
  local latched = control:status()
  Assert.equal(latched.state, "toss_confirm", "the choice input latches without leaving confirmation")
  local prompt = assert(latched.yesNoPrompt, "the confirmation exposes its modal prompt")
  Assert.equal(prompt.selected, "yes", "the choice input keeps the YES row")
  Assert.isTrue(prompt.selectionHighlighted, "the choice input leaves the row highlighted")
  Assert.equal(bag:revision(), revision, "latching the choice mutates nothing")
  Assert.equal(bag:quantity("POTION"), 5, "latching the choice changes no quantities")
  local phases = { true, true, false, false, true, true, false, false }
  for index, phase in ipairs(phases) do
    control:updateFixed({})
    local waiting = control:status()
    Assert.equal(waiting.state, "toss_confirm", "interval update " .. index .. " stays in confirmation")
    local waitingPrompt = assert(waiting.yesNoPrompt, "interval update " .. index .. " keeps its prompt")
    Assert.equal(waitingPrompt.selected, "yes", "interval update " .. index .. " keeps the YES row")
    if phase then
      Assert.isTrue(waitingPrompt.selectionHighlighted, "interval update " .. index .. " shows the blink phase")
    else
      Assert.isFalse(waitingPrompt.selectionHighlighted, "interval update " .. index .. " shows the blink phase")
    end
    Assert.equal(bag:revision(), revision, "interval update " .. index .. " mutates nothing")
  end
  Assert.equal(bag:quantity("POTION"), 5, "the whole interval changes no quantities")
  control:updateFixed({ { type = "confirm" } })
  local started = control:status()
  Assert.equal(started.state, "toss_confirm", "the terminal prompt update starts the typed result")
  Assert.isNil(started.yesNoPrompt, "the prompt closes once YES is accepted")
  Assert.equal(bag:revision(), revision, "starting the result mutates nothing")
  Assert.equal(bag:quantity("POTION"), 5, "starting the result changes no quantities")
  settleTossAck(control)
  local acknowledged = control:status()
  Assert.equal(acknowledged.state, "toss_ack", "the completed result settles into acknowledgement")
  Assert.equal(bag:revision(), revision, "the settled result mutates nothing")
  Assert.equal(bag:quantity("POTION"), 5, "the settled result changes no quantities")
  control:updateFixed({ { type = "confirm" } })
  local committed = control:status()
  Assert.equal(committed.state, "browsing", "the first acknowledgement returns to browsing")
  Assert.equal(bag:quantity("POTION"), 4, "the acknowledgement removes the picked copies")
  Assert.equal(bag:revision(), revision + 1, "the acknowledgement mutates exactly once")
end

-- Rejecting through NO follows the same delayed interval: toggling to NO
-- then confirming latches without leaving confirmation, every later prompt
-- update stays without mutation, and only the terminal update returns to
-- browsing with the inventory untouched and the terminal input unreplayed.
function T.toss_rejection_waits_through_the_prompt_interval_before_browsing()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_quantity", "setup enters the quantity picker")
  tap(control, layout, 80, 144)
  Assert.equal(control:status().quantity, 2, "setup picks two copies")
  tap(control, layout, 144, 176)
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_confirm", "setup reaches the modal confirmation")
  Assert.equal(control:status().quantity, 2, "the confirmation carries the picked amount")
  settleTossPrompt(control)
  control:updateFixed({ navigate("down") })
  local toggled = control:status()
  Assert.equal(toggled.state, "toss_confirm", "toggling to NO stays in confirmation")
  Assert.equal(assert(toggled.yesNoPrompt, "toggling keeps the prompt").selected, "no", "down toggles YES to NO")
  Assert.equal(bag:revision(), revision, "toggling mutates nothing")
  control:updateFixed({ { type = "confirm" } })
  local latched = control:status()
  Assert.equal(latched.state, "toss_confirm", "confirming NO latches without leaving confirmation")
  Assert.equal(assert(latched.yesNoPrompt, "latching keeps the prompt").selected, "no", "latching keeps NO")
  Assert.equal(bag:revision(), revision, "latching NO mutates nothing")
  local phases = { true, true, false, false, true, true, false, false }
  for index, phase in ipairs(phases) do
    control:updateFixed({})
    local waiting = control:status()
    Assert.equal(waiting.state, "toss_confirm", "interval update " .. index .. " stays in confirmation")
    local waitingPrompt = assert(waiting.yesNoPrompt, "interval update " .. index .. " keeps its prompt")
    Assert.equal(waitingPrompt.selected, "no", "interval update " .. index .. " keeps NO")
    if phase then
      Assert.isTrue(waitingPrompt.selectionHighlighted, "interval update " .. index .. " shows the blink phase")
    else
      Assert.isFalse(waitingPrompt.selectionHighlighted, "interval update " .. index .. " shows the blink phase")
    end
    Assert.equal(bag:revision(), revision, "interval update " .. index .. " mutates nothing")
  end
  Assert.equal(bag:quantity("POTION"), 5, "the whole interval changes no quantities")
  control:updateFixed({})
  local rejected = control:status()
  Assert.equal(rejected.state, "browsing", "the terminal prompt update returns to browsing")
  Assert.isNil(control:takeResult(), "the terminal update closes nothing")
  Assert.equal(bag:revision(), revision, "a rejected toss mutates nothing")
  Assert.equal(bag:quantity("POTION"), 5, "a rejected toss changes no quantities")
end

-- A layout change after the modal prompt resolved its row cannot undo the
-- choice: clearing Bag capture leaves the pending confirmation running
-- until the terminal update acknowledges into the post-choice state.
function T.cancelling_capture_after_a_modal_press_keeps_the_pending_choice()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_confirm", "setup reaches the modal confirmation")
  settleTossPrompt(control)
  control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = 224, y = 64 } })
  local prompt = assert(control:status().yesNoPrompt, "the modal press keeps the prompt")
  Assert.equal(prompt.selected, "yes", "the press resolves the YES row")
  control:cancelPointerCapture()
  settlePromptChoice(control)
  settleTossAck(control)
  local acknowledged = control:status()
  Assert.equal(acknowledged.state, "toss_ack", "the resolved choice survives capture cancellation")
  Assert.isNil(acknowledged.yesNoPrompt, "the prompt closes once YES is accepted")
  Assert.equal(bag:revision(), revision, "the cancelled capture mutates nothing")
  Assert.equal(bag:quantity("POTION"), 5, "the cancelled capture changes no quantities")
end

-- A press held on the quantity Cancel control cannot close the bag after
-- the keyboard cancels the picker: returning to browsing drops the nested
-- capture, so the late release finds nothing to resolve.
function T.quantity_cancel_press_cannot_close_browsing_after_keyboard_cancel()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_quantity", "setup enters the quantity picker")
  control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = 220, y = 176 } })
  control:updateFixed({ { type = "cancel" } })
  settleFeedback(control)
  Assert.equal(control:status().state, "browsing", "keyboard cancel leaves the picker for browsing")
  control:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = 220, y = 176 } })
  local status = control:status()
  Assert.isTrue(status.open, "the late release never closes the bag")
  Assert.equal(status.state, "browsing", "the late release stays in browsing")
  Assert.isNil(control:takeResult(), "the late release reports no close")
  Assert.equal(bag:quantity("POTION"), 5, "the late release changes no quantities")
  Assert.equal(bag:revision(), revision, "the late release mutates nothing")
end

-- A press held across the modal handoff cannot poison later pointer
-- input: entering confirmation drops the Bag capture, the release
-- delivered to the prompt-owned tick stays inert, and the first fresh tap
-- after the prompt rejects behaves like any normal tap.
function T.held_press_across_modal_confirmation_cannot_swallow_the_next_tap()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  local revision = bag:revision()
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_quantity", "setup enters the quantity picker")
  control:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = 80, y = 144 } })
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_confirm", "keyboard confirm hands ownership to the modal prompt")
  settleTossPrompt(control)
  control:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = 80, y = 144 } })
  Assert.equal(control:status().state, "toss_confirm", "the release under modal ownership stays inert")
  control:updateFixed({ { type = "cancel" } })
  settlePromptChoice(control)
  local rejected = control:status()
  Assert.equal(rejected.state, "browsing", "rejecting the prompt returns to browsing")
  Assert.isTrue(rejected.open, "the rejection never closes the bag")
  Assert.isNil(control:takeResult(), "the rejection reports no close")
  Assert.equal(bag:quantity("POTION"), 5, "the rejection changes no quantities")
  Assert.equal(bag:revision(), revision, "the rejection mutates nothing")
  tap(control, layout, 76, 56)
  settleEntry(control)
  local tapped = control:status()
  Assert.equal(tapped.state, "action_menu", "the first fresh tap opens the action menu")
  Assert.isTrue(tapped.open, "the fresh tap never closes the bag")
  Assert.isNil(control:takeResult(), "the fresh tap reports no close")
end

-- The modal confirmation enforces the same event vocabulary as every
-- other Bag state: unknown types raise instead of disappearing inside
-- the owned prompt, while known prompt-inert events stay no-ops.
function T.unknown_events_raise_inside_modal_confirmation()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  Assert.equal(control:status().state, "toss_confirm", "setup reaches the modal confirmation")
  settleTossPrompt(control)
  control:updateFixed({ { type = "menu" } })
  Assert.equal(control:status().state, "toss_confirm", "a known prompt-inert event stays a no-op")
  Assert.throws(function()
    control:updateFixed({ { type = "warp" } })
  end, "an unknown event inside confirmation raises")
end

-- An acknowledgement batch owns its whole tick: confirming and then
-- cancelling in one update commits once into browsing without replaying
-- the trailing edge as a browsing close.
function T.acknowledgement_batch_commits_once_without_replaying_trailing_cancel()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  settleTossPrompt(control)
  control:updateFixed({ { type = "confirm" } })
  settlePromptChoice(control)
  settleTossAck(control)
  Assert.equal(control:status().state, "toss_ack", "setup reaches the acknowledgement state")
  local revision = bag:revision()
  control:updateFixed({ { type = "confirm" }, { type = "cancel" } })
  local status = control:status()
  Assert.equal(status.state, "browsing", "the batch ends in browsing instead of closing")
  Assert.isTrue(status.open, "the trailing cancel never closes the bag")
  Assert.isNil(control:takeResult(), "the batch reports no close")
  Assert.equal(bag:quantity("POTION"), 4, "the batch removes the picked copies")
  Assert.equal(bag:revision(), revision + 1, "the batch mutates exactly once")
end

-- Pointer edges from the acknowledgement tick never become browsing
-- pointer state: the same-batch press commits with the keys, and the
-- matching release on the next tick stays inert.
function T.acknowledgement_pointer_cannot_seed_browsing_capture()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control, layoutManifest = controller(bag, cursor)
  local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  tap(control, layout, 76, 56)
  settleEntry(control)
  tap(control, layout, 144, 144)
  settleFeedback(control)
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  settleTossPrompt(control)
  control:updateFixed({ { type = "confirm" } })
  settlePromptChoice(control)
  settleTossAck(control)
  Assert.equal(control:status().state, "toss_ack", "setup reaches the acknowledgement state")
  local revision = bag:revision()
  control:updateFixed({
    { type = "confirm" },
    { type = "pointer_down", pointerId = "touch:0", x = 76, y = 56 },
  })
  local committed = control:status()
  Assert.equal(committed.state, "browsing", "the batch ends in browsing")
  Assert.isTrue(committed.open, "the batch never closes the bag")
  Assert.isNil(control:takeResult(), "the batch reports no close")
  Assert.equal(bag:quantity("POTION"), 4, "the batch removes the picked copies")
  Assert.equal(bag:revision(), revision + 1, "the batch mutates exactly once")
  control:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = 76, y = 56 } })
  local released = control:status()
  Assert.equal(released.state, "browsing", "the orphaned release opens no menu")
  Assert.isNil(control:takeResult(), "the release closes nothing")
  Assert.equal(bag:quantity("POTION"), 4, "the release changes no quantities")
  Assert.equal(bag:revision(), revision + 1, "the release mutates nothing")
end

-- While the acknowledgement owns the tick, dismissal stays terminal and
-- non-mutating in either batch position, and unknown events stay loud.
function T.acknowledgement_dismissal_stays_terminal_and_unknown_events_raise()
  local function reachAcknowledgement()
    local bag = service()
    Assert.isTrue(bag:add("POTION", 5), "setup stocks a tossable stack")
    local cursor = BagCursor.new()
    cursor:setPocket("medicine")
    local control, layoutManifest = controller(bag, cursor)
    local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
    tap(control, layout, 76, 56)
    settleEntry(control)
    tap(control, layout, 144, 144)
    settleFeedback(control)
    control:updateFixed({ { type = "confirm" } })
    settleFeedback(control)
    settleTossPrompt(control)
    control:updateFixed({ { type = "confirm" } })
    settlePromptChoice(control)
    settleTossAck(control)
    Assert.equal(control:status().state, "toss_ack", "setup reaches the acknowledgement state")
    return bag, control
  end
  local bag, control = reachAcknowledgement()
  local revision = bag:revision()
  control:updateFixed({ { type = "confirm" }, { type = "dismiss" } })
  Assert.deepEqual(control:takeResult(), { kind = "closed" }, "a trailing dismiss still closes")
  Assert.isFalse(control:status().open, "the bag is closed")
  Assert.equal(bag:quantity("POTION"), 5, "the dismissed batch changes no quantities")
  Assert.equal(bag:revision(), revision, "the dismissed batch mutates nothing")
  local secondBag, second = reachAcknowledgement()
  local secondRevision = secondBag:revision()
  second:updateFixed({ { type = "dismiss" }, { type = "confirm" } })
  Assert.deepEqual(second:takeResult(), { kind = "closed" }, "a leading dismiss still closes")
  Assert.isFalse(second:status().open, "the bag is closed")
  Assert.equal(secondBag:quantity("POTION"), 5, "the leading dismiss changes no quantities")
  Assert.equal(secondBag:revision(), secondRevision, "the leading dismiss mutates nothing")
  local _, third = reachAcknowledgement()
  Assert.throws(function()
    third:updateFixed({ { type = "warp" } })
  end)
end

-- Sell-context harness: the controller with a stub sale session that quotes
-- one fixed resale value, refuses the protected bicycle, and stales quotes
-- across unrelated inventory revisions like the real mart session. The stub
-- owns balance and commit counting; the controller under test owns every
-- state transition.
local function saleTemplates()
  local function text(value)
    return { segments = { { kind = "text", value = value } } }
  end
  return {
    selectedItem = text("selected"),
    movePrompt = text("move"),
    tossConfirm = text("toss?"),
    tossResult = text("tossed"),
    tmBoot = text("booted TM"),
    hmBoot = text("booted HM"),
    teachConfirm = {
      segments = {
        { kind = "text", value = "It contained " },
        { kind = "move" },
        { kind = "text", value = "." },
      },
    },
    escapeRopeHaveFollower = text("with you"),
    escapeRopeNotNow = text("not now"),
    escapeRopeNotHere = {
      segments = {
        { kind = "text", value = "words echoed... " },
        { kind = "player" },
        { kind = "text", value = "! But not now." },
      },
    },
    sale = {
      notSellable = text("cannot be sold"),
      quantity = text("how many?"),
      offer = text("offer"),
      result = text("sold"),
    },
  }
end

---@param bag HgssBagService
---@param money integer
local function stubSaleSession(bag, money)
  local state = { balance = money, quote = nil, commits = 0 }
  local session = {}
  function session.view(_self)
    return { balance = state.balance }
  end
  function session.quoteSell(_self, itemKey, quantity)
    if itemKey == "BICYCLE" then
      return nil, "not_sellable"
    end
    local token = {}
    state.quote = {
      token = token,
      item = itemKey,
      quantity = quantity,
      bagRevision = bag:revision(),
      balance = state.balance,
      committed = false,
    }
    return token, { total = quantity * 150 }
  end
  function session.commit(_self, token)
    state.commits = state.commits + 1
    local quote = state.quote
    if quote == nil or token ~= quote.token or quote.committed then
      return nil, "stale"
    end
    if quote.bagRevision ~= bag:revision() or quote.balance ~= state.balance then
      return nil, "stale"
    end
    quote.committed = true
    Assert.isTrue(bag:take(quote.item, quote.quantity), "the sale removes the quoted stack")
    state.balance = state.balance + quote.quantity * 150
    return { terms = { total = quote.quantity * 150 } }
  end
  function session.commitCount(_self)
    return state.commits
  end
  function session.balance(_self)
    return state.balance
  end
  return session
end

---@param bag HgssBagService
-- Sale pointer geometry for tests that drive the sale quantity picker by
-- pointer. Rectangles mirror the sale interaction composition; the shared
-- manifest carries no sale section because keyboard-only sale tests never
-- hit test the sale state.
local function saleLayoutManifest()
  local layoutManifest = manifest()
  layoutManifest.interactive.sale = {
    pressTicks = 2,
    controls = {
      { delta = 10, role = "increment", hitRect = { x = 120, y = 88, width = 32, height = 24 } },
      { delta = 1, role = "increment", hitRect = { x = 152, y = 88, width = 32, height = 24 } },
      { delta = -10, role = "decrement", hitRect = { x = 120, y = 136, width = 32, height = 24 } },
      { delta = -1, role = "decrement", hitRect = { x = 152, y = 136, width = 32, height = 24 } },
    },
    confirm = { hitRect = { x = 96, y = 168, width = 78, height = 24 } },
    cancel = { hitRect = { x = 178, y = 168, width = 78, height = 24 } },
  }
  return layoutManifest
end

---@param cursor BagCursor
---@param session table
---@param layoutManifest table<string, unknown>?
---@return BagController
local function sellController(bag, cursor, session, layoutManifest)
  layoutManifest = layoutManifest or manifest()
  local function resolveLayout()
    return BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  end
  return BagController.new({
    model = {
      refresh = function()
        return BagModel.build(bag, cursor)
      end,
    },
    cursor = cursor,
    context = "sell",
    resolveLayout = resolveLayout,
    promptShape = promptShape(),
    tossPrompt = tossPrompt(),
    salePrompt = tossPrompt(),
    saleSession = session,
    messages = saleTemplates(),
    itemSelectTicks = 3,
    textPolicy = textPolicy(),
    commands = {
      toss = function(itemKey, quantity)
        return bag:take(itemKey, quantity)
      end,
      move = function(pocketKey, fromIndex, toIndex)
        return bag:move(pocketKey, fromIndex, toIndex)
      end,
      register = function(itemKey)
        return bag:tryRegister(itemKey)
      end,
      unregister = function(itemKey)
        return bag:unregister(itemKey)
      end,
    },
    resolveActions = BagActionPolicy.forService(bag),
  })
end

-- Drains sale ticks until the acknowledgement owns the flow.
---@param control BagController
local function settleSaleAck(control)
  for _ = 1, 512 do
    if control:status().state == "sale_ack" then
      return
    end
    control:updateFixed({})
  end
  Assert.equal(control:status().state, "sale_ack", "the typed sale result settles into acknowledgement")
end

-- Drains sale ticks until the named substate owns the flow.
---@param control BagController
---@param state string
local function settleSaleState(control, state)
  for _ = 1, 512 do
    if control:status().state == state then
      return
    end
    control:updateFixed({})
  end
  Assert.equal(control:status().state, state, "the sale settles into " .. state)
end

-- Drains sale ticks until the quantity prompt finishes typing. The prompt
-- stays visible through quantity input like the source wide window, so
-- readiness is fully-typed text, not a cleared message.
---@param control BagController
local function settleSaleQuantityPrompt(control)
  for _ = 1, 64 do
    local message = control:status().lowerMessage
    if message ~= nil and message.visibleText == message.fullText then
      return
    end
    control:updateFixed({})
  end
  local message = control:status().lowerMessage
  Assert.isTrue(
    message ~= nil and message.visibleText == message.fullText,
    "the quantity prompt finishes typing before input"
  )
end

-- Exclusive clips own their ticks: latched activation and the move commit
-- clip ignore ordinary input behind terminal dismissal, keep their own
-- completion totals, and never replay input into browsing.
function T.exclusive_clips_keep_their_timing_and_input_policy()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5))
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control = controller(bag, cursor)
  control:updateFixed({})
  control:updateFixed({ { type = "confirm" } })
  settleEntry(control)
  chooseActionSlot(control, 1)
  Assert.isTrue(control:status().feedback ~= nil, "choosing toss latches activation feedback")
  local focused = control:status().focusedAbsoluteIndex
  local revision = bag:revision()
  control:updateFixed({ navigate("down"), { type = "pointer_cancel" } })
  Assert.isTrue(control:status().feedback ~= nil, "navigation and pointer cancel never end the clip")
  Assert.equal(control:status().focusedAbsoluteIndex, focused, "navigation behind a clip steers nothing")
  Assert.isNil(control:takeResult(), "the clip closes nothing")
  Assert.equal(bag:revision(), revision, "the clip mutates nothing")
  control:updateFixed({ navigate("up"), { type = "dismiss" }, { type = "confirm" } })
  Assert.deepEqual(control:takeResult(), { kind = "closed" }, "dismissal behind a clip still closes")
  Assert.isNil(control:takeResult(), "the close result drains exactly once")
  Assert.equal(bag:quantity("POTION"), 5, "the dismissed clip changes no quantities")
  local freshBag = service()
  Assert.isTrue(freshBag:add("POTION", 5))
  local freshCursor = BagCursor.new()
  freshCursor:setPocket("medicine")
  local fresh = controller(freshBag, freshCursor)
  fresh:updateFixed({})
  fresh:updateFixed({ { type = "confirm" } })
  settleEntry(fresh)
  chooseActionSlot(fresh, 1)
  local ticks = 0
  while fresh:status().feedback ~= nil and ticks < 64 do
    fresh:updateFixed({})
    ticks = ticks + 1
  end
  Assert.equal(ticks, 4, "the latched activation completes on its generated total")
  Assert.equal(fresh:status().state, "toss_quantity", "the clip hands off without replaying input")
  Assert.equal(fresh:status().quantity, 1, "the clip hands off with a preselected copy")
  local moveBag = stockEightItems(service())
  local moveCursor = BagCursor.new()
  moveCursor:setPocket("items")
  local move = controller(moveBag, moveCursor)
  move:updateFixed({})
  move:updateFixed({ { type = "confirm" } })
  settleEntry(move)
  chooseActionSlot(move, 3)
  Assert.equal(move:status().state, "move_select", "choosing move enters target selection")
  move:updateFixed({ navigate("right") })
  move:updateFixed({ { type = "confirm" } })
  local transition = assert(move:status().moveTransition, "confirming a new target starts the commit clip")
  Assert.equal(transition.kind, "changed", "a moved target runs the changed clip")
  move:updateFixed({ navigate("left"), { type = "pointer_cancel" } })
  Assert.equal(move:status().moveTarget, 1, "navigation behind the commit clip steers nothing")
  Assert.isTrue(move:status().moveTransition ~= nil, "ordinary input never ends the clip")
  Assert.isNil(move:takeResult(), "the clip closes nothing")
  local beforeMove = moveBag:revision()
  move:updateFixed({ { type = "dismiss" } })
  Assert.deepEqual(move:takeResult(), { kind = "closed" }, "dismissal behind the commit clip still closes")
  Assert.equal(moveBag:revision(), beforeMove, "the dismissed clip reorders nothing")
  local commitBag = stockEightItems(service())
  local commitCursor = BagCursor.new()
  commitCursor:setPocket("items")
  local commit = controller(commitBag, commitCursor)
  commit:updateFixed({})
  commit:updateFixed({ { type = "confirm" } })
  settleEntry(commit)
  chooseActionSlot(commit, 3)
  commit:updateFixed({ navigate("right") })
  commit:updateFixed({ { type = "confirm" } })
  local clipTicks = 0
  while commit:status().moveTransition ~= nil and clipTicks < 64 do
    commit:updateFixed({})
    clipTicks = clipTicks + 1
  end
  Assert.equal(clipTicks, 5, "the changed clip completes on its generated total")
  Assert.equal(commit:status().state, "browsing", "the clip hands off without replaying input")
  Assert.equal(BagModel.build(commitBag, commitCursor).slots[1].item, "ITEM_12", "the clip reorders once")
  local settledRevision = commitBag:revision()
  commit:updateFixed({})
  commit:updateFixed({})
  Assert.equal(BagModel.build(commitBag, commitCursor).slots[1].item, "ITEM_12", "later ticks reorder nothing")
  Assert.equal(commitBag:revision(), settledRevision, "later ticks mutate nothing")
end

-- Sale and toss stay transactional across every substate: prices and
-- messages match the quote, revisions gate the commit, and each committed
-- change happens exactly once no matter how often the result is ticked.
-- The retail picker yields to fresh input, reprints the wallet-scaled
-- total on every adjustment (PrintSellPrice per HandleNumberSelectInput
-- step), and never lets the accelerating press confirm: retail
-- SetupSellQuantity yields to quantity input on the next fresh edge, so
-- the same confirm that speeds up typing stays in the picker instead of
-- overwriting the prompt with the offer.
function T.sale_quantity_picker_yields_tracks_total_and_ignores_accelerating_confirm()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5))
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local session = stubSaleSession(bag, 1000)
  local control = sellController(bag, cursor, session)
  control:updateFixed({})
  control:updateFixed({ { type = "confirm" } })
  settleSaleState(control, "sale_quantity")
  Assert.equal(control:status().saleTotal, 150, "selecting the item prices one copy")
  -- One tick finishes typing the prompt; the message stays up but the
  -- next tick must already accept input instead of swallowing it.
  control:updateFixed({})
  Assert.isTrue(control:status().lowerMessage ~= nil, "the quantity prompt is still showing")
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().quantity, 2, "fresh input adjusts the quantity at once")
  Assert.equal(control:status().saleTotal, 300, "the displayed total tracks the adjusted quantity")
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().quantity, 3, "quantity navigation accumulates without extra presses")
  Assert.equal(control:status().saleTotal, 450, "the displayed total tracks the accumulated quantity")

  local bag2 = service()
  Assert.isTrue(bag2:add("POTION", 5))
  local cursor2 = BagCursor.new()
  cursor2:setPocket("medicine")
  local session2 = stubSaleSession(bag2, 1000)
  local fresh = sellController(bag2, cursor2, session2)
  fresh:updateFixed({})
  fresh:updateFixed({ { type = "confirm" } })
  settleSaleState(fresh, "sale_quantity")
  -- Drain until one tick of typing remains, then accelerate with confirm.
  -- The message completes this tick but the picker must not confirm.
  local accelerated = false
  for _ = 1, 64 do
    local message = fresh:status().lowerMessage
    if message ~= nil and message.visibleText ~= message.fullText then
      fresh:updateFixed({ { type = "confirm" } })
      accelerated = true
      break
    end
    fresh:updateFixed({})
  end
  Assert.isTrue(accelerated, "the test accelerates an incomplete prompt")
  Assert.equal(fresh:status().state, "sale_quantity", "the accelerating press stays in the picker")
  Assert.equal(fresh:status().quantity, 1, "the accelerating press changes no quantity")
  Assert.isTrue(fresh:status().lowerMessage ~= nil, "the quantity prompt is still showing")
  fresh:updateFixed({ { type = "confirm" } })
  settleFeedback(fresh)
  Assert.equal(fresh:status().state, "sale_offer", "a fresh confirm opens the offer")
end

-- The retail picker reprints the wallet-scaled total on every adjustment
-- (PrintSellPrice per HandleNumberSelectInput step), so the displayed
-- total tracks quantity live instead of appearing only at the offer.
function T.sale_refusal_acknowledgement_keeps_the_completed_message()
  local bag = service()
  Assert.isTrue(bag:add("BICYCLE", 1))
  local cursor = BagCursor.new()
  cursor:setPocket("key_items")
  local session = stubSaleSession(bag, 1000)
  local control = sellController(bag, cursor, session)
  control:updateFixed({})
  control:updateFixed({ { type = "confirm" } })
  settleSaleAck(control)
  local message = control:status().lowerMessage
  Assert.notNil(message, "the refusal keeps its completed message through acknowledgement")
  Assert.equal(message.fullText, "cannot be sold", "the kept refusal names the uncompleted sale")
  Assert.equal(message.visibleText, "cannot be sold", "the kept refusal stays fully revealed like the retail window")
  control:updateFixed({ { type = "confirm" } })
  Assert.equal(control:status().state, "browsing", "acknowledging a refusal returns to browsing")
  Assert.isNil(control:status().lowerMessage, "acknowledging clears the refusal message")
  control:dispose()
end

-- An external item-use refusal (the Escape Rope rule) prints its
-- retail message in the open bag and waits for acknowledgement:
-- the player placeholder resolves from the borrowed profile name,
-- the completed message stays until a fresh ack press, and ack
-- returns to browsing with the bag untouched.
function T.an_external_refusal_message_prints_waits_and_clears()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 2))
  local cursor = BagCursor.new()
  cursor:setPocket("key_items")
  -- A one-glyph printer keeps the message mid-print after the
  -- first tick so the accelerating press below lands while it is
  -- still printing (the shared policy completes it in one tick).
  local control = controller(bag, cursor, true, 3, "TESTER", {
    interGlyphDelay = 0,
    glyphBudget = 1,
    abAcceleration = true,
  })
  control:updateFixed({})
  control:showMessageTemplate("escapeRopeNotHere")
  Assert.equal(control:status().state, "refusal", "the refusal owns the bag tick")
  control:updateFixed({})
  local message = control:status().lowerMessage
  Assert.notNil(message, "the refusal message shows in the bag")
  Assert.equal(
    message.fullText,
    "Oak's words echoed... TESTER! There's a time and place for everything! But not now.",
    "the retail refusal prints in full with the player name resolved"
  )
  Assert.isTrue(message.visibleText ~= message.fullText, "the refusal is still printing after one tick")
  -- A confirm press while printing only accelerates the printer to
  -- completion; it never acknowledges on the same tick.
  control:updateFixed({ { type = "confirm" } })
  Assert.equal(control:status().state, "refusal", "the accelerating press does not acknowledge")
  local completed = control:status().lowerMessage
  Assert.equal(completed.visibleText, completed.fullText, "the accelerating press completes the printing")
  -- A fresh press on a later tick returns to browsing and clears.
  control:updateFixed({ { type = "confirm" } })
  Assert.equal(control:status().state, "browsing", "acknowledging the refusal returns to browsing")
  Assert.isNil(control:status().lowerMessage, "acknowledging clears the refusal message")
  Assert.equal(bag:quantity("POTION"), 2, "the refusal spends nothing")
  control:dispose()
end

function T.sale_and_toss_flows_commit_exactly_once_across_substates()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 5))
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local session = stubSaleSession(bag, 1000)
  local control = sellController(bag, cursor, session)
  control:updateFixed({})
  control:updateFixed({ { type = "confirm" } })
  settleSaleState(control, "sale_quantity")
  settleSaleQuantityPrompt(control)
  control:updateFixed({ navigate("up") })
  control:updateFixed({ navigate("up") })
  Assert.equal(control:status().quantity, 3, "quantity navigation accumulates before confirmation")
  local beforeRevision = bag:revision()
  control:updateFixed({ { type = "confirm" } })
  settleFeedback(control)
  Assert.equal(control:status().state, "sale_offer", "confirming the quantity opens the offer")
  Assert.isTrue(control:status().yesNoPrompt ~= nil, "the offer opens its modal prompt")
  Assert.equal(control:status().saleTotal, 450, "the offer presents the quoted total")
  control:updateFixed({ { type = "confirm" } })
  settlePromptChoice(control)
  settleSaleAck(control)
  Assert.equal(session.commitCount(), 1, "the result commits its quote exactly once")
  Assert.equal(bag:quantity("POTION"), 2, "the sale removes only the quoted copies")
  Assert.equal(session.balance(), 1450, "the sale credits the quoted total once")
  Assert.equal(bag:revision(), beforeRevision + 1, "the sale mutates the inventory exactly once")
  control:updateFixed({ { type = "confirm" } })
  Assert.equal(control:status().state, "browsing", "acknowledging returns to browsing")
  Assert.equal(session.commitCount(), 1, "acknowledgement never recommits")
  Assert.equal(bag:quantity("POTION"), 2, "acknowledgement removes nothing more")
  local refuseBag = service()
  Assert.isTrue(refuseBag:add("BICYCLE", 1))
  local refuseCursor = BagCursor.new()
  refuseCursor:setPocket("key_items")
  local refuseSession = stubSaleSession(refuseBag, 1000)
  local refuse = sellController(refuseBag, refuseCursor, refuseSession)
  refuse:updateFixed({})
  refuse:updateFixed({ { type = "confirm" } })
  settleSaleAck(refuse)
  Assert.equal(refuseSession.commitCount(), 0, "a refusal never commits")
  Assert.equal(refuseBag:quantity("BICYCLE"), 1, "a refusal mutates nothing")
  Assert.equal(refuseSession.balance(), 1000, "a refusal credits nothing")
  refuse:updateFixed({ { type = "confirm" } })
  Assert.equal(refuse:status().state, "browsing", "acknowledging a refusal returns to browsing")
  local staleBag = service()
  Assert.isTrue(staleBag:add("POTION", 3))
  local staleCursor = BagCursor.new()
  staleCursor:setPocket("medicine")
  local staleSession = stubSaleSession(staleBag, 1000)
  local stale = sellController(staleBag, staleCursor, staleSession)
  stale:updateFixed({})
  stale:updateFixed({ { type = "confirm" } })
  settleSaleState(stale, "sale_quantity")
  settleSaleQuantityPrompt(stale)
  stale:updateFixed({ { type = "confirm" } })
  settleFeedback(stale)
  Assert.equal(stale:status().state, "sale_offer", "setup stages a live quote")
  Assert.isTrue(staleBag:add("GREAT_BALL", 1), "an unrelated stock change advances the revision")
  stale:updateFixed({ { type = "confirm" } })
  settlePromptChoice(stale)
  settleSaleAck(stale)
  Assert.equal(staleSession.commitCount(), 1, "the stale quote reaches the session once")
  Assert.equal(staleBag:quantity("POTION"), 3, "a stale quote never removes stock")
  Assert.equal(staleSession.balance(), 1000, "a stale quote never credits money")
  local tossBag = service()
  Assert.isTrue(tossBag:add("POTION", 1))
  local tossCursor = BagCursor.new()
  tossCursor:setPocket("medicine")
  local toss = controller(tossBag, tossCursor)
  toss:updateFixed({})
  toss:updateFixed({ { type = "confirm" } })
  settleEntry(toss)
  chooseActionSlot(toss, 1)
  settleFeedback(toss)
  settleTossPrompt(toss)
  toss:updateFixed({ { type = "confirm" } })
  settlePromptChoice(toss)
  settleTossAck(toss)
  local tossRevision = tossBag:revision()
  toss:updateFixed({ { type = "confirm" } })
  Assert.equal(tossBag:quantity("POTION"), 0, "acknowledgement commits the toss once")
  Assert.equal(tossBag:revision(), tossRevision + 1, "acknowledgement mutates exactly once")
  Assert.equal(toss:status().state, "browsing", "the toss hands off without replaying input")
  toss:updateFixed({ { type = "confirm" } })
  Assert.equal(tossBag:quantity("POTION"), 0, "repeated ticks never recommit")
  Assert.equal(tossBag:revision(), tossRevision + 1, "the emptied cell reopens nothing")
end

-- Event ordering and read purity remain: a batch that emits an intent
-- never validates later events, a nested menu that loses its selection
-- collapses without mutation, and status never advances flow state.
function T.batches_stop_at_the_intent_boundary_and_status_stays_read_only()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 3))
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local control = fieldController(bag, cursor, "pick_held")
  control:updateFixed({})
  control:updateFixed({ { type = "confirm" }, { type = "warp" } })
  local intent = assert(control:takeIntent(), "the pick emits before the batch ends")
  Assert.equal(intent.kind, "pick", "the picker emits selections")
  Assert.equal(intent.item, "POTION", "the pick snapshots the item identity")
  Assert.isNil(control:takeResult(), "the stopped batch closes nothing")
  local staleBag = service()
  Assert.isTrue(staleBag:add("POTION", 5))
  local staleCursor = BagCursor.new()
  staleCursor:setPocket("medicine")
  local stale = controller(staleBag, staleCursor)
  stale:updateFixed({})
  stale:updateFixed({ { type = "confirm" } })
  settleEntry(stale)
  Assert.equal(stale:status().state, "action_menu", "setup opens the action menu")
  Assert.isTrue(staleBag:take("POTION", 5))
  local staleRevision = staleBag:revision()
  stale:updateFixed({ { type = "confirm" } })
  Assert.equal(stale:status().state, "browsing", "a stale menu collapses instead of dispatching a ghost")
  Assert.isNil(stale:takeIntent(), "the collapsed menu emits nothing")
  Assert.isNil(stale:takeResult(), "the collapsed menu closes nothing")
  Assert.equal(staleBag:revision(), staleRevision, "collapsing a stale menu mutates nothing")
  local clipBag = service()
  Assert.isTrue(clipBag:add("POTION", 5))
  local clipCursor = BagCursor.new()
  clipCursor:setPocket("medicine")
  local clip = controller(clipBag, clipCursor)
  clip:updateFixed({})
  clip:updateFixed({ { type = "confirm" } })
  settleEntry(clip)
  chooseActionSlot(clip, 1)
  local latched = assert(clip:status().feedback, "setup latches activation feedback")
  local clipRevision = clipBag:revision()
  clip:status()
  clip:status()
  local reread = clip:status()
  Assert.equal(reread.feedback.elapsed, latched.elapsed, "status never advances the latched clock")
  Assert.equal(reread.state, "action_menu", "status never advances the flow")
  Assert.equal(clipBag:revision(), clipRevision, "status never touches the inventory")
  clip:updateFixed({})
  Assert.equal(clip:status().feedback.elapsed, latched.elapsed + 1, "only ticks advance the clock")
  local ackBag = service()
  Assert.isTrue(ackBag:add("POTION", 1))
  local ackCursor = BagCursor.new()
  ackCursor:setPocket("medicine")
  local ack = controller(ackBag, ackCursor)
  ack:updateFixed({})
  ack:updateFixed({ { type = "confirm" } })
  settleEntry(ack)
  chooseActionSlot(ack, 1)
  settleFeedback(ack)
  settleTossPrompt(ack)
  ack:updateFixed({ { type = "confirm" } })
  settlePromptChoice(ack)
  settleTossAck(ack)
  local ackRevision = ackBag:revision()
  ack:status()
  ack:status()
  Assert.equal(ack:status().state, "toss_ack", "status never advances the acknowledgement")
  Assert.equal(ackBag:quantity("POTION"), 1, "status never commits")
  Assert.equal(ackBag:revision(), ackRevision, "status never mutates")
  ack:updateFixed({ { type = "confirm" } })
  Assert.equal(ackBag:quantity("POTION"), 0, "only the acknowledgement input commits")
end

-- Keyboard and pointer input reach the same toss behavior: entering the
-- action menu, choosing toss, stepping the native quantity controls,
-- confirming into the modal prompt, and cancelling back to browsing all
-- publish the same state, quantity, focus, selection, and inventory
-- revision no matter which input path drove them.
function T.keyboard_and_pointer_match_through_toss_quantity_and_cancel()
  local function rig()
    local bag = service()
    Assert.isTrue(bag:add("POTION", 25))
    local cursor = BagCursor.new()
    cursor:setPocket("medicine")
    local control, layoutManifest = controller(bag, cursor)
    local layout = BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
    control:updateFixed({})
    return bag, control, layout
  end
  local keyboardBag, keyboard = rig()
  local pointerBag, pointer, pointerLayout = rig()
  local keyboardRevision = keyboardBag:revision()
  local pointerRevision = pointerBag:revision()

  keyboard:updateFixed({ { type = "confirm" } })
  settleEntry(keyboard)
  tap(pointer, pointerLayout, 76, 56)
  settleEntry(pointer)
  Assert.equal(keyboard:status().state, "action_menu", "keyboard confirm enters the action menu")
  Assert.equal(pointer:status().state, "action_menu", "pointer tap enters the action menu")

  local keyboardTicks = 0
  chooseActionSlot(keyboard, 1)
  while keyboard:status().feedback ~= nil and keyboardTicks < 64 do
    keyboard:updateFixed({})
    keyboardTicks = keyboardTicks + 1
  end
  tap(pointer, pointerLayout, 144, 144)
  local pointerTicks = 0
  while pointer:status().feedback ~= nil and pointerTicks < 64 do
    pointer:updateFixed({})
    pointerTicks = pointerTicks + 1
  end
  Assert.equal(keyboardTicks, pointerTicks, "choosing toss latches the same feedback duration")
  Assert.equal(keyboard:status().state, "toss_quantity", "keyboard choice enters the quantity picker")
  Assert.equal(pointer:status().state, "toss_quantity", "pointer choice enters the quantity picker")

  keyboard:updateFixed({ navigate("right") })
  tap(pointer, pointerLayout, 48, 144)
  Assert.equal(keyboard:status().quantity, 11, "keyboard ten-step advances the quantity")
  Assert.equal(
    pointer:status().quantity,
    keyboard:status().quantity,
    "the pointer ten-step matches the keyboard quantity"
  )
  keyboard:updateFixed({ navigate("up") })
  tap(pointer, pointerLayout, 80, 144)
  Assert.equal(
    pointer:status().quantity,
    keyboard:status().quantity,
    "the pointer single-step matches the keyboard quantity"
  )
  keyboard:updateFixed({ navigate("down") })
  tap(pointer, pointerLayout, 80, 176)
  keyboard:updateFixed({ navigate("left") })
  tap(pointer, pointerLayout, 48, 176)
  Assert.equal(keyboard:status().quantity, 1, "keyboard steps return to a single copy")
  Assert.equal(
    pointer:status().quantity,
    keyboard:status().quantity,
    "the pointer decrement matches the keyboard quantity"
  )

  keyboard:updateFixed({ { type = "confirm" } })
  local keyboardConfirmTicks = 0
  while keyboard:status().feedback ~= nil and keyboardConfirmTicks < 64 do
    keyboard:updateFixed({})
    keyboardConfirmTicks = keyboardConfirmTicks + 1
  end
  tap(pointer, pointerLayout, 144, 176)
  local pointerConfirmTicks = 0
  while pointer:status().feedback ~= nil and pointerConfirmTicks < 64 do
    pointer:updateFixed({})
    pointerConfirmTicks = pointerConfirmTicks + 1
  end
  Assert.equal(keyboardConfirmTicks, pointerConfirmTicks, "confirming latches the same feedback duration")
  local keyboardStatus = keyboard:status()
  local pointerStatus = pointer:status()
  Assert.equal(keyboardStatus.state, "toss_confirm", "keyboard confirm asks for confirmation")
  Assert.equal(pointerStatus.state, "toss_confirm", "pointer confirm asks for confirmation")
  Assert.equal(pointerStatus.quantity, keyboardStatus.quantity, "confirmation carries the same quantity")
  Assert.equal(selectedKey(pointerStatus), selectedKey(keyboardStatus), "confirmation keeps the same item")
  Assert.equal(pointerStatus.focus, keyboardStatus.focus, "confirmation keeps the same focus")
  Assert.equal(keyboardBag:revision(), keyboardRevision, "keyboard confirmation never mutates")
  Assert.equal(pointerBag:revision(), pointerRevision, "pointer confirmation never mutates")
  Assert.isNil(keyboard:takeIntent(), "keyboard confirmation emits no intent")
  Assert.isNil(pointer:takeIntent(), "pointer confirmation emits no intent")
  Assert.isNil(keyboard:takeResult(), "keyboard confirmation closes nothing")
  Assert.isNil(pointer:takeResult(), "pointer confirmation closes nothing")

  local cancelKeyboardBag, cancelKeyboard = rig()
  local cancelPointerBag, cancelPointer, cancelPointerLayout = rig()
  cancelKeyboard:updateFixed({ { type = "confirm" } })
  settleEntry(cancelKeyboard)
  tap(cancelPointer, cancelPointerLayout, 76, 56)
  settleEntry(cancelPointer)
  chooseActionSlot(cancelKeyboard, 1)
  settleFeedback(cancelKeyboard)
  tap(cancelPointer, cancelPointerLayout, 144, 144)
  settleFeedback(cancelPointer)
  local cancelKeyboardRevision = cancelKeyboardBag:revision()
  local cancelPointerRevision = cancelPointerBag:revision()
  cancelKeyboard:updateFixed({ { type = "cancel" } })
  settleFeedback(cancelKeyboard)
  tap(cancelPointer, cancelPointerLayout, 217, 180)
  settleFeedback(cancelPointer)
  Assert.equal(cancelKeyboard:status().state, "browsing", "keyboard cancel returns to browsing")
  Assert.equal(cancelPointer:status().state, "browsing", "pointer cancel returns to browsing")
  Assert.equal(cancelKeyboardBag:revision(), cancelKeyboardRevision, "keyboard cancel never mutates")
  Assert.equal(cancelPointerBag:revision(), cancelPointerRevision, "pointer cancel never mutates")

  local saleBag = service()
  Assert.isTrue(saleBag:add("POTION", 5))
  local saleCursor = BagCursor.new()
  saleCursor:setPocket("medicine")
  local saleSession = stubSaleSession(saleBag, 1000)
  local sale = sellController(saleBag, saleCursor, saleSession)
  sale:updateFixed({})
  sale:updateFixed({ { type = "confirm" } })
  settleSaleState(sale, "sale_quantity")
  settleSaleQuantityPrompt(sale)
  Assert.equal(sale:status().quantityMax, 5, "a small stack caps the sale quantity")
  sale:updateFixed({ navigate("right") })
  Assert.equal(sale:status().quantity, 5, "the keyboard ten-step clamps to the small maximum")
  sale:updateFixed({ navigate("right") })
  Assert.equal(sale:status().quantity, 5, "repeating the ten-step keeps the clamped maximum")
end

-- Sale ten-step pointer controls admit the same steps as the keyboard
-- once the stack allows them: with a large capped stack the pointer
-- ten-step advances exactly like keyboard right instead of staying inert.
function T.sale_ten_step_pointer_matches_keyboard_when_enabled()
  local bag = service()
  Assert.isTrue(bag:add("POTION", 25))
  local cursor = BagCursor.new()
  cursor:setPocket("medicine")
  local session = stubSaleSession(bag, 1000)
  local layoutManifest = saleLayoutManifest()
  local function resolveLayout()
    return BagLayout.resolve({ manifest = layoutManifest, heroVisible = true })
  end
  local control = BagController.new({
    model = {
      refresh = function()
        return BagModel.build(bag, cursor)
      end,
    },
    cursor = cursor,
    context = "sell",
    resolveLayout = resolveLayout,
    promptShape = promptShape(),
    tossPrompt = tossPrompt(),
    salePrompt = tossPrompt(),
    saleSession = session,
    messages = saleTemplates(),
    itemSelectTicks = 3,
    textPolicy = textPolicy(),
    commands = {
      toss = function(itemKey, quantity)
        return bag:take(itemKey, quantity)
      end,
      move = function(pocketKey, fromIndex, toIndex)
        return bag:move(pocketKey, fromIndex, toIndex)
      end,
      register = function(itemKey)
        return bag:tryRegister(itemKey)
      end,
      unregister = function(itemKey)
        return bag:unregister(itemKey)
      end,
    },
    resolveActions = BagActionPolicy.forService(bag),
  })
  control:updateFixed({})
  control:updateFixed({ { type = "confirm" } })
  settleSaleState(control, "sale_quantity")
  settleSaleQuantityPrompt(control)
  Assert.equal(control:status().quantityMax, 25, "a large stack enables the ten-step")
  Assert.equal(control:status().quantity, 1, "a new sale starts at one item")
  local revision = bag:revision()
  tap(control, layoutManifest, 136, 100)
  Assert.equal(control:status().quantity, 11, "the pointer ten-step matches keyboard right")
  Assert.equal(bag:revision(), revision, "staging the quantity never mutates the inventory")
end

-- The accelerating press that finishes the quantity prompt must not
-- confirm it: retail SetupSellQuantity yields to quantity input on the
-- next fresh edge, so the same confirm that speeds up typing stays in
-- the picker instead of overwriting the prompt with the offer.

return { tests = T }
