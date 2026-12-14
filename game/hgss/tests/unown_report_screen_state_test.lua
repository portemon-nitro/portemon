-- The native Unown Report book controller at the screen seam: the
-- six-tick entry fade gates input, a new touch consumes the tick
-- ahead of every key (even on a disabled boundary arrow), only B
-- closes and Up/Down turn, every other new key updates the shared
-- input mode alone, a valid turn runs the source fade-out, swap,
-- and fade-in with no input accepted between, and closing waits
-- out the book animation and fade before publishing one result.
-- Pointer input arrives in the scheduler touch vocabulary at
-- native MAIN-pane coordinates; sounds are recorded at the effect
-- seam.

local Assert = require("tests.support.Assert")
local Drive = require("tests.support.UnownReportDrive")

local T = {
  metadata = {
    capabilities = {},
    tags = { "alph", "unown_report" },
  },
  tests = {},
}

local Pointer = "touch:unown-report"

local function openBook(caught, level)
  local lease, releases = Drive.readyLease()
  local screen, sounds = Drive.openScreen(caught, level, lease)
  return screen, sounds, releases
end

local function allForms()
  local forms = {}
  for form = 0, 27 do
    forms[#forms + 1] = form
  end
  return forms
end

function T.tests.preparation_and_the_six_tick_entry_fade_gate_every_input()
  local screen, sounds = openBook(allForms(), 8)
  Assert.isTrue(screen:status().preparing, "the book prepares before it shows")
  Assert.isNil(screen:takeResult(), "no result exists before the book is touched")
  Drive.tap(screen, Drive.NEXT_POINT, Pointer)
  Assert.equal(Drive.pageOfScreen(screen), 0, "a press during preparation turns nothing")
  screen:updateFixed({})
  Assert.isFalse(screen:status().preparing, "the ready book commits after preparation")
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 0, "the gated press voices no cue")
  -- The entry fade runs six ticks after the ready commit; a press
  -- inside it is consumed by the fade, not buffered. Four fade
  -- ticks already elapsed above (the release ending the
  -- preparation tap, the settle tick, and this tap's two edges),
  -- so the loop count starts from them.
  Drive.tap(screen, Drive.NEXT_POINT, Pointer)
  Assert.equal(Drive.pageOfScreen(screen), 0, "a press during the entry fade turns nothing")
  local ticks = 4
  while not Drive.isInputPhase(screen) and ticks < 30 do
    screen:updateFixed({})
    ticks = ticks + 1
  end
  Assert.isTrue(Drive.isInputPhase(screen), "the book accepts input once the entry fade completes")
  Assert.isTrue(ticks >= 5 and ticks <= 8, "the entry fade is the source six ticks, took " .. ticks)
  Assert.equal(Drive.pageOfScreen(screen), 0, "the book opens on the cover")
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 0, "gated presses voice nothing")
  screen:dispose()
end

function T.tests.a_valid_arrow_turns_once_through_the_source_fades_with_no_input_between()
  local screen, sounds = openBook(allForms(), 8)
  Drive.waitIdle(screen)
  Drive.tap(screen, Drive.NEXT_POINT, Pointer)
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 1, "turning voices the select cue once")
  Assert.equal(Drive.pageOfScreen(screen), 0, "the old spread stays committed until the swap")
  Assert.equal(Drive.requestedOf(screen), 1, "the requested spread is recorded for the turn")
  -- Input during the turn is ignored entirely: no queue, no cue.
  Drive.tap(screen, Drive.NEXT_POINT, Pointer)
  Drive.navigate(screen, "down")
  Drive.navigate(screen, "up")
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 1, "mid-turn input voices nothing")
  Drive.waitPage(screen, 1)
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 1, "the completed turn voices the cue only once")
  Assert.equal(Drive.inputModeOf(screen), "touch", "a touch turn leaves the shared mode in touch")
  Drive.tap(screen, Drive.PREV_POINT, Pointer)
  Drive.waitPage(screen, 0)
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 2, "turning back voices once more")
  screen:dispose()
end

function T.tests.a_held_touch_never_repeats_and_its_release_turns_nothing_more()
  local screen, sounds = openBook(allForms(), 8)
  Drive.waitIdle(screen)
  Drive.pointerDown(screen, Pointer, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y)
  Drive.stepScreen(screen, 30)
  Assert.equal(Drive.pageOfScreen(screen), 1, "the held press turns exactly once")
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 1, "holding voices no repeat cue")
  Drive.pointerUp(screen, Pointer, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y)
  Drive.stepScreen(screen, 4)
  Assert.equal(Drive.pageOfScreen(screen), 1, "releasing the held touch turns nothing more")
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 1, "the release voices nothing")
  screen:dispose()
end

function T.tests.a_disabled_boundary_touch_consumes_the_tick_ahead_of_the_keys()
  local screen, sounds = openBook(allForms(), 8)
  Drive.waitIdle(screen)
  -- Previous is disabled on the cover; the retail task still marks
  -- the touch consumed, so the simultaneous Down key must not run.
  Drive.batch(screen, {
    Drive.touch("down", Pointer, Drive.PREV_POINT.x, Drive.PREV_POINT.y),
    { type = "navigate", direction = "down" },
  })
  Drive.pointerUp(screen, Pointer, Drive.PREV_POINT.x, Drive.PREV_POINT.y)
  Drive.stepScreen(screen, 8)
  Assert.equal(Drive.pageOfScreen(screen), 0, "a disabled previous touch consumes the tick: no turn, no wrap")
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 0, "a disabled boundary voices no cue")
  Assert.equal(Drive.inputModeOf(screen), "touch", "the consumed touch still sets touch mode")
  -- A touch outside every hitbox consumes nothing: the Down key in
  -- the same tick still turns.
  Drive.batch(screen, {
    Drive.touch("down", Pointer, Drive.OUTSIDE_POINT.x, Drive.OUTSIDE_POINT.y),
    { type = "navigate", direction = "down" },
  })
  Drive.pointerUp(screen, Pointer, Drive.OUTSIDE_POINT.x, Drive.OUTSIDE_POINT.y)
  Drive.waitPage(screen, 1)
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 1, "the unsuppressed Down key turns and voices once")
  Assert.equal(Drive.inputModeOf(screen), "buttons", "the executing key sets buttons mode")
  screen:dispose()
end

function T.tests.key_priority_is_close_then_previous_then_next_and_other_keys_only_set_the_mode()
  local screen, sounds = openBook(allForms(), 8)
  Drive.waitIdle(screen)
  screen:updateFixed({ { type = "confirm" } })
  Assert.equal(Drive.inputModeOf(screen), "buttons", "the confirm key updates the mode to buttons")
  Assert.equal(Drive.pageOfScreen(screen), 0, "the confirm key turns nothing")
  screen:updateFixed({ { type = "navigate", direction = "left" } })
  screen:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(Drive.pageOfScreen(screen), 0, "left and right never navigate the book")
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 0, "mode-only keys voice nothing")
  Drive.navigate(screen, "down")
  Drive.waitPage(screen, 1)
  Drive.batch(screen, {
    { type = "navigate", direction = "down" },
    { type = "navigate", direction = "up" },
  })
  Drive.waitPage(screen, 0)
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 2, "Up wins over Down in the same tick")
  Drive.navigate(screen, "down")
  Drive.waitPage(screen, 1)
  local cues = Drive.cueCount(sounds, Drive.SELECT_CUE)
  Drive.batch(screen, {
    { type = "navigate", direction = "down" },
    { type = "cancel" },
  })
  local result = Drive.waitResult(screen)
  Assert.equal(result.kind, "closed", "B wins over Down and closes the book")
  Assert.equal(Drive.cueCount(sounds, Drive.DECIDE_CUE), 1, "closing voices the decide cue once")
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), cues, "the losing Down voices no turn")
  Assert.isNil(screen:takeResult(), "the terminal result is delivered exactly once")
  screen:dispose()
end

function T.tests.the_cover_only_book_refuses_every_turn_and_closes_by_touch_and_key()
  local screen, sounds = openBook({}, 0)
  Drive.waitIdle(screen)
  Drive.tap(screen, Drive.NEXT_POINT, Pointer)
  Drive.navigate(screen, "down")
  Drive.stepScreen(screen, 8)
  Assert.equal(Drive.pageOfScreen(screen), 0, "a one-spread book never turns")
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 0, "a one-spread book voices no turn")
  Drive.tap(screen, Drive.CLOSE_POINT, Pointer)
  local result = Drive.waitResult(screen)
  Assert.equal(result.kind, "closed", "the close hitbox closes the book")
  Assert.equal(result.inputMode, "touch", "the touch close reports touch mode")
  Assert.equal(Drive.cueCount(sounds, Drive.DECIDE_CUE), 1, "the touch close voices decide once")
  screen:dispose()

  local keys, keySounds = openBook({ 3 }, 0)
  Drive.waitIdle(keys)
  keys:updateFixed({ { type = "cancel" } })
  local keyResult = Drive.waitResult(keys)
  Assert.equal(keyResult.inputMode, "buttons", "the B close reports buttons mode")
  Assert.equal(Drive.cueCount(keySounds, Drive.DECIDE_CUE), 1, "the B close voices decide once")
  keys:dispose()
end

function T.tests.cancelling_pointer_capture_leaves_no_stale_turn_behind()
  local screen, sounds = openBook(allForms(), 8)
  Drive.waitIdle(screen)
  Drive.pointerDown(screen, Pointer, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y)
  screen:cancelPointerCapture()
  Drive.pointerUp(screen, Pointer, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y)
  Drive.stepScreen(screen, 4)
  Assert.equal(Drive.pageOfScreen(screen), 0, "a cancelled capture's release turns nothing")
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 0, "a cancelled capture voices nothing")
  screen:dispose()
end

function T.tests.failed_preparation_publishes_no_book_and_no_result()
  local lease, releases = Drive.failingLease("acceptance injected preparation failure")
  local screen, sounds = Drive.openScreen({ 1 }, 0, lease)
  Drive.stepScreen(screen, 4)
  local status = screen:status()
  Assert.isTrue(
    status.preparationError ~= nil or Drive.phaseOf(screen) == "failed",
    "a failed preparation surfaces on the published status"
  )
  Assert.isNil(screen:takeResult(), "a failed preparation publishes no result")
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 0, "a failed preparation voices nothing")
  screen:dispose()
  Assert.equal(releases(), 1, "the failed lease releases exactly once")
end

function T.tests.disposal_mid_turn_releases_once_and_publishes_nothing()
  local screen, sounds, releases = openBook(allForms(), 8)
  Drive.waitIdle(screen)
  Drive.tap(screen, Drive.NEXT_POINT, Pointer)
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 1, "the turn began")
  screen:dispose()
  screen:dispose()
  Assert.isNil(screen:takeResult(), "disposal publishes no fake close")
  Assert.equal(releases(), 1, "the lease releases exactly once across repeated disposal")
end

function T.tests.reopening_always_starts_on_the_cover_with_a_fresh_snapshot()
  local first, _ = openBook(allForms(), 8)
  Drive.waitIdle(first)
  Drive.tap(first, Drive.NEXT_POINT, Pointer)
  Drive.waitPage(first, 1)
  first:dispose()
  local caught = { 26, 4 }
  local second = Drive.openScreen(caught, 0, (Drive.readyLease()))
  Drive.waitIdle(second)
  Assert.equal(Drive.pageOfScreen(second), 0, "a reopened book starts on the cover")
  Drive.tap(second, Drive.NEXT_POINT, Pointer)
  Drive.waitPage(second, 1)
  second:dispose()
end

return T
