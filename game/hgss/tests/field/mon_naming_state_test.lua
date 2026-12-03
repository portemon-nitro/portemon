-- Mon naming host reuses the shared controller and responsive interface.

local Assert = require("tests.support.Assert")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local MonNamingState = require("game.hgss.src.field.MonNamingState")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")

local T = { tests = {} }

local function measurement(width, height)
  return {
    width = width,
    height = height,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = width, height = height },
      role = "world",
      touch = true,
    }),
    pixelRatio = 1,
    signature = string.format("pokemon-naming:%dx%d", width, height),
  }
end

local function openState()
  local size = { width = 800, height = 600 }
  local state = MonNamingState.new({
    effect = function() end,
    charmap = CatalogFixture.CHARMAP,
    measureDisplay = function()
      return measurement(size.width, size.height)
    end,
  })
  state:open({
    currentText = "A",
    maxLength = 10,
    subject = { kind = "pokemon", species = 152, form = 0, iconKey = "CHIKORITA_0" },
  })
  return state, size
end

function T.tests.keyboard_navigation_confirm_and_b_delete_use_the_reusable_controller()
  local state = openState()
  local before = assert(state:status())
  state:handleInput({ { type = "navigate", direction = "right" } })
  local afterNavigation = assert(state:status())
  Assert.equal(afterNavigation.snapshot.cursor.column, before.snapshot.cursor.column + 1)
  state:handleInput({ { type = "confirm" } })
  Assert.equal(state:status().text, "AB")
  state:handleInput({ { type = "cancel" } })
  Assert.equal(state:status().text, "A", "B deletes a glyph instead of cancelling the modal")
  state:dispose()
end

function T.tests.typed_text_inserts_glyphs_and_ignores_action_key_text()
  local state = openState()
  state:handleInput({ { type = "text", text = "C" }, { type = "text", text = " " } })
  Assert.equal(state:status().text, "AC")
  state:dispose()
end

function T.tests.pointer_ok_submits_and_pointer_cancel_has_no_naming_meaning()
  local state = openState()
  state:handleInput({ { type = "pointer_cancel", pointerId = "touch:1" } })
  Assert.isFalse(state:status().done)
  local plan = state:status().presentation
  local layout = plan.content.layout
  local control = layout.controls.ok
  local x, y =
    LayoutGeometry.logicalToHost(plan.panes[1].placement, control.x + control.width / 2, control.y + control.height / 2)
  state:setPresentationReady(true)
  state:handleInput({ { type = "pointer_down", pointerId = "touch:1", x = x, y = y } })
  Assert.isFalse(state:status().done, "the OK press plays out before the task is done")
  for _ = 1, 8 do
    state:updateFixed()
  end
  Assert.isTrue(state:status().done)
  state:close()
  Assert.isFalse(state:isActive())
end

function T.tests.field_blur_cancels_naming_capture_without_closing_the_session()
  local state = openState()
  local field = FieldStatePresentationFixture.withPressTracking(setmetatable({
    runtime = { input = { clearAll = function() end }, monNaming = state },
  }, FieldState))
  local initial = assert(state:status())
  local layout = assert(initial.presentation.content).layout
  local firstCell = layout.cells[2][2]
  local firstGlyph = initial.snapshot.grid[2][2].glyph
  local firstX, firstY =
    LayoutGeometry.logicalToHost(initial.presentation.panes[1].placement, firstCell.x + 1, firstCell.y + 1)

  state:handleInput({ { type = "pointer_down", pointerId = "touch:1", x = firstX, y = firstY } })
  local afterFirstPress = assert(state:status()).text
  Assert.equal(afterFirstPress, "A" .. firstGlyph, "the first pointer press enters its naming glyph")

  field:focus(false)
  field:focus(true)
  Assert.isTrue(state:isActive(), "blur leaves the naming session open")

  local second = assert(state:status())
  local secondCell = second.presentation.content.layout.cells[2][3]
  local secondGlyph = second.snapshot.grid[2][3].glyph
  local secondX, secondY =
    LayoutGeometry.logicalToHost(second.presentation.panes[1].placement, secondCell.x + 1, secondCell.y + 1)
  state:handleInput({ { type = "pointer_down", pointerId = "touch:2", x = secondX, y = secondY } })
  local afterFreshPress = assert(state:status()).text
  Assert.equal(afterFreshPress, afterFirstPress .. secondGlyph, "a fresh press works before the stale release")

  state:handleInput({ { type = "pointer_up", pointerId = "touch:1", x = firstX, y = firstY } })
  Assert.equal(assert(state:status()).text, afterFreshPress, "the stale release does not activate an old target")
  state:handleInput({ { type = "pointer_up", pointerId = "touch:2", x = secondX, y = secondY } })
  state:close()
end

function T.tests.display_reflow_republishes_and_close_releases_active_session()
  local state, size = openState()
  local before = state:status().presentation.panes[1].placement.frame.width
  size.width, size.height = 1280, 900
  state:updateFixed()
  local after = state:status().presentation.panes[1].placement.frame.width
  Assert.isTrue(after ~= before, "display measurement changes re-resolve the naming pane")
  state:close()
  Assert.isNil(state:status())
end

function T.tests.naming_presentation_advances_twice_per_active_field_update()
  local state = openState()
  local initial = assert(state:status()).snapshot.presentation
  Assert.equal(initial.subjectTick, 0)
  Assert.equal(initial.cursorTick, 0)
  Assert.equal(initial.entrySlotTick, 0)

  local textBeforePreparation = assert(state:status()).text
  state:setPresentationReady(false)
  state:handleInput({ { type = "navigate", direction = "right" } })
  Assert.equal(assert(state:status()).text, textBeforePreparation, "unprepared naming ignores input")
  state:updateFixed()
  local awaitingPresentation = assert(state:status()).snapshot.presentation
  Assert.equal(awaitingPresentation.subjectTick, 0)
  Assert.equal(awaitingPresentation.cursorTick, 0)
  Assert.equal(awaitingPresentation.entrySlotTick, 0)

  state:setPresentationReady(true)
  state:updateFixed()
  local afterOne = assert(state:status()).snapshot.presentation
  Assert.equal(afterOne.subjectTick, 2)
  Assert.equal(afterOne.cursorTick, 2)
  Assert.equal(afterOne.entrySlotTick, 2)

  for _ = 1, 29 do
    state:updateFixed()
  end
  local afterThirty = assert(state:status()).snapshot.presentation
  Assert.equal(afterThirty.subjectTick, 60)
  Assert.equal(afterThirty.cursorTick, 60)
  Assert.equal(afterThirty.entrySlotTick, 60)

  state:close()
  state:updateFixed()
  Assert.isNil(state:status(), "inactive naming state does not retain a presentation clock")
end

function T.tests.failed_open_does_not_publish_a_partial_active_state()
  local state = MonNamingState.new({
    effect = function() end,
    charmap = CatalogFixture.CHARMAP,
    measureDisplay = function()
      return measurement(800, 600)
    end,
    overrides = { unknown = function() end },
  })
  local ok = pcall(function()
    state:open({
      currentText = "A",
      maxLength = 10,
      subject = { kind = "pokemon", species = 152, form = 0, iconKey = "CHIKORITA_0" },
    })
  end)
  Assert.isFalse(ok, "invalid naming configuration must fail open")
  Assert.isFalse(state:isActive(), "a failed open publishes no controller")
  Assert.isNil(state:status(), "a failed open leaves no active status")
end

return T
