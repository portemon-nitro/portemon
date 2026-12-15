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

-- The retail book replaces the field BGM with a silent scene on
-- open (Sound_SetSceneAndPlayBGM 69 loads only secondary SE): the
-- screen suspends the field-music policy at construction and
-- resumes it exactly once on disposal, including the failure path.
function T.tests.the_book_suspends_field_music_once_and_resumes_on_disposal()
  local suspends, resumes = 0, 0
  local policy = {
    suspend = function()
      suspends = suspends + 1
    end,
    resume = function()
      resumes = resumes + 1
    end,
  }
  local lease = Drive.readyLease()
  local screen = Drive.openScreen(allForms(), 8, lease, nil, { musicPolicy = policy })
  Assert.equal(suspends, 1, "construction suspends the field music for the scene switch")
  screen:updateFixed({})
  Assert.equal(suspends, 1, "the first tick does not suspend again")
  screen:updateFixed({})
  Assert.equal(suspends, 1, "later ticks suspend nothing more")
  screen:dispose()
  Assert.equal(resumes, 1, "disposal resumes the field music once")
  screen:dispose()
  Assert.equal(resumes, 1, "a second disposal resumes nothing more")

  local failedLease = Drive.failingLease("test preparation failure")
  local failed = Drive.openScreen(allForms(), 8, failedLease, nil, { musicPolicy = policy })
  failed:updateFixed({})
  Assert.equal(suspends, 2, "the failed book also suspended at construction")
  Assert.equal(resumes, 2, "the failure path resumes the field music once")
  failed:dispose()
  Assert.equal(resumes, 2, "disposing the failed book resumes nothing more")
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

-- Retail selects each sprite's opening sequence at first draw
-- (Sprite_SetAnimCtrlSeq in DrawTitle), restarting its clock:
-- preparation time spent invisible must not offset the clips.
function T.tests.sprite_clocks_start_when_the_book_first_shows()
  local calls = 0
  local lease = {
    prepare = function()
      calls = calls + 1
      if calls <= 4 then
        return { kind = "pending" }
      end
      return { kind = "ready", assets = { renderer = {} } }
    end,
    release = function() end,
  }
  local screen = Drive.openScreen(allForms(), 8, lease)
  for _ = 1, 4 do
    screen:updateFixed({})
    Assert.isTrue(screen:status().preparing, "the book is still preparing")
  end
  screen:updateFixed({})
  local view = Drive.viewOf(screen:status())
  Assert.equal(view.bookElapsed, 0, "the book clip clock starts at the show")
  Assert.equal(view.prevElapsed, 0, "the previous-arrow clock starts at the show")
  Assert.equal(view.nextElapsed, 0, "the next-arrow clock starts at the show")
  screen:updateFixed({})
  Assert.equal(
    Drive.viewOf(screen:status()).bookElapsed,
    1,
    "the book clip clock advances from the show, not from preparation"
  )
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

-- A whole tap batch in one fixed update admits at most one action:
-- Next followed by Close begins only the turn (one cue), Close
-- never overwrites it in the same tick.
function T.tests.a_batch_of_next_then_close_begins_exactly_one_turn()
  local screen, sounds = openBook(allForms(), 8)
  Drive.waitIdle(screen)
  Drive.batch(screen, {
    Drive.touch("down", Pointer, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y),
    Drive.touch("up", Pointer, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y),
    Drive.touch("down", Pointer, Drive.CLOSE_POINT.x, Drive.CLOSE_POINT.y),
    Drive.touch("up", Pointer, Drive.CLOSE_POINT.x, Drive.CLOSE_POINT.y),
  })
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 1, "the first tap voices the turn once")
  Assert.equal(Drive.cueCount(sounds, Drive.DECIDE_CUE), 0, "the batched close voices nothing")
  Assert.isNil(screen:takeResult(), "the batched close publishes nothing")
  Drive.waitPage(screen, 1)
  Assert.equal(Drive.pageOfScreen(screen), 1, "the admitted turn completes")
  Assert.isNil(screen:takeResult(), "the book stays open after the arbitrated turn")
  screen:dispose()
end

function T.tests.a_batch_of_two_next_taps_turns_and_cues_once()
  local screen, sounds = openBook(allForms(), 8)
  Drive.waitIdle(screen)
  Drive.batch(screen, {
    Drive.touch("down", Pointer, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y),
    Drive.touch("up", Pointer, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y),
    Drive.touch("down", Pointer, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y),
    Drive.touch("up", Pointer, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y),
  })
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 1, "two batched taps voice one turn")
  Drive.waitPage(screen, 1)
  Assert.equal(Drive.pageOfScreen(screen), 1, "exactly one turn ran")
  screen:dispose()
end

-- A disabled-boundary tap admits the batch: a following actionable
-- tap in the same update is drained, and keys still win the next
-- tick once the boundary tap is gone.
function T.tests.a_batched_boundary_tap_consumes_the_rest_of_the_batch()
  local screen, sounds = openBook(allForms(), 8)
  Drive.waitIdle(screen)
  Drive.batch(screen, {
    Drive.touch("down", Pointer, Drive.PREV_POINT.x, Drive.PREV_POINT.y),
    Drive.touch("up", Pointer, Drive.PREV_POINT.x, Drive.PREV_POINT.y),
    Drive.touch("down", Pointer, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y),
    Drive.touch("up", Pointer, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y),
  })
  Drive.stepScreen(screen, 4)
  Assert.equal(Drive.pageOfScreen(screen), 0, "the boundary tap consumed the batched Next too")
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 0, "no batched command voices after the boundary")
  Drive.navigate(screen, "down")
  Drive.waitPage(screen, 1)
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 1, "keys turn again on the next tick")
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
  -- The press edge executes on its own tick, exactly like a key:
  -- cancelling the capture afterwards cannot un-begin the turn,
  -- and the stale release answers nothing further.
  Drive.pointerDown(screen, Pointer, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y)
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 1, "the press voices the turn on its own tick")
  screen:cancelPointerCapture()
  Drive.pointerUp(screen, Pointer, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y)
  Drive.waitPage(screen, 1)
  Assert.equal(Drive.cueCount(sounds, Drive.SELECT_CUE), 1, "the stale release voices no second turn")
  screen:dispose()
end

function T.tests.a_candidate_adopts_only_after_its_plan_publishes()
  local ScreenState = Drive.requireScreenState()
  local adopted = 0
  local releases = 0
  local lease = {
    prepare = function()
      return {
        kind = "ready",
        assets = { renderer = {} },
        adopt = function()
          adopted = adopted + 1
          return nil
        end,
      }
    end,
    release = function()
      releases = releases + 1
    end,
  }
  local measures = 0
  local screen = ScreenState.new({
    pages = Drive.newProjection({ 1 }, 0),
    lease = lease,
    effect = function() end,
    inputMode = "touch",
    measureDisplay = function()
      measures = measures + 1
      if measures >= 3 then
        error("injected publish failure", 0)
      end
      return Drive.measurement(256, 192)
    end,
  })
  Assert.equal(adopted, 0, "nothing adopts before preparation completes")
  -- The ready tick's publish fails before adoption: the candidate
  -- never adopts, the failed status advertises no released bundle,
  -- and the lease still releases exactly once.
  screen:updateFixed({})
  local status = screen:status()
  Assert.isTrue(
    status.preparationError ~= nil and status.preparationError:find("injected publish failure", 1, true) ~= nil,
    "the publish failure surfaces as the preparation diagnostic"
  )
  Assert.isNil(status.assets, "a failed screen never advertises its released assets")
  Assert.equal(adopted, 0, "a failed publish never adopts the candidate")
  screen:dispose()
  Assert.equal(releases, 1, "the lease releases exactly once")
end

-- Scope adoption is part of the protected publication: when the
-- candidate's adoption/retirement fails, the book fails through
-- the normal path, advertises no bundle, and releases once.
function T.tests.a_failed_adoption_never_publishes_a_usable_bundle()
  local ScreenState = Drive.requireScreenState()
  local releases = 0
  local lease = {
    prepare = function()
      return {
        kind = "ready",
        assets = { renderer = {} },
        adopt = function()
          return "injected adoption failure"
        end,
      }
    end,
    release = function()
      releases = releases + 1
    end,
  }
  local screen = ScreenState.new({
    pages = Drive.newProjection({ 1 }, 0),
    lease = lease,
    effect = function() end,
    inputMode = "touch",
    measureDisplay = function()
      return Drive.measurement(256, 192)
    end,
  })
  screen:updateFixed({})
  local status = screen:status()
  Assert.isTrue(
    status.preparationError ~= nil and status.preparationError:find("injected adoption failure", 1, true) ~= nil,
    "the adoption failure surfaces as the preparation diagnostic"
  )
  Assert.isNil(status.assets, "a failed adoption never advertises its bundle")
  Assert.isNil(screen:takeResult(), "a failed adoption publishes no result")
  screen:dispose()
  Assert.equal(releases, 1, "the lease releases exactly once")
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

-- Every Report window resolves its slots against the prepared
-- FontPal1 triples from the manifest (body/inscription (1,2,0),
-- title (7,15,0), footer (15,2,0) in source entries), never the
-- borrowed fonts' own member-7 palettes: the fake fonts carry
-- sentinel palettes and must not supply any drawn color.
function T.tests.report_text_draws_with_the_fontpal1_triples_from_the_manifest()
  local UnownReportSurface = require("game.hgss.src.alph.UnownReportSurface")
  local function color(r, g, b)
    return { r = r, g = g, b = b }
  end
  local drawn = {}
  local function recordingFont(name)
    return {
      fontDef = { palette = {} },
      drawLineWithPalette = function(_, _, _, _, palette)
        drawn[#drawn + 1] = { font = name, palette = palette }
      end,
    }
  end
  local line = { { tokens = {}, x = 0, y = 0 } }
  local renderer = UnownReportSurface.newRenderer({
    manifest = {
      backgrounds = {
        main = { image = "main.png" },
        sub = { image = "sub.png" },
        mainInfo = { image = "main-info.png" },
        subInfo = { image = "sub-info.png" },
      },
      icons = {},
      textColors = {
        body = { foreground = color(11, 12, 13), shadow = color(21, 22, 23), background = color(31, 32, 33) },
        inscription = {
          foreground = color(41, 42, 43),
          shadow = color(51, 52, 53),
          background = color(61, 62, 63),
        },
        title = { foreground = color(71, 72, 73), shadow = color(81, 82, 83), background = color(91, 92, 93) },
        footer = {
          foreground = color(101, 102, 103),
          shadow = color(111, 112, 113),
          background = color(121, 122, 123),
        },
      },
    },
    prepared = {},
    texts = {
      info = {
        [15] = { font3 = true, lines = line },
        [6] = { font3 = false, lines = line },
      },
      title = line,
      footerByPage = { [0] = line },
    },
    clips = { book = { [0] = {} }, previous = { [0] = {} }, next = { [0] = {} } },
    text0 = recordingFont("font0"),
    text3 = recordingFont("font3"),
    text4 = recordingFont("font4"),
  })
  renderer._drawPrepared = function() end
  renderer._drawClip = function() end
  local graphics = {
    push = function() end,
    pop = function() end,
    origin = function() end,
    intersectScissor = function() end,
    translate = function() end,
    scale = function() end,
    setColor = function() end,
    rectangle = function() end,
  }
  local placement = { frame = { x = 0, y = 0, width = 256, height = 192 }, origin = { x = 0, y = 0 }, scale = 1 }
  local view = {
    phase = "input",
    page = 0,
    brightness = 0,
    descriptor = {
      kind = "info",
      left = { unlocked = true, count = 1, firstMessage = 15 },
      right = { unlocked = true, count = 1, firstMessage = 6 },
    },
    bookSeq = 0,
    bookElapsed = 0,
    prevSeq = 0,
    prevElapsed = 0,
    nextSeq = 0,
    nextElapsed = 0,
  }
  renderer:drawPair(
    graphics,
    { view = view },
    { panes = { { id = "sub", placement = placement }, { id = "main", placement = placement } } }
  )
  local function paletteFor(font)
    for _, entry in ipairs(drawn) do
      if entry.font == font then
        return entry.palette
      end
    end
    error("no line drew through " .. font, 0)
  end
  Assert.deepEqual(
    paletteFor("font3"),
    { foreground = color(41, 42, 43), shadow = color(51, 52, 53), background = { r = 61, g = 62, b = 63, a = 0 } },
    "the inscription resolves against FontPal1 (1,2,0)"
  )
  Assert.deepEqual(
    paletteFor("font0").foreground,
    color(11, 12, 13),
    "body and footer foregrounds resolve against FontPal1, never the font palette"
  )
  local titlePalette = paletteFor("font4")
  Assert.deepEqual(titlePalette.foreground, color(71, 72, 73), "the title foreground is FontPal1 slot 7")
  Assert.deepEqual(titlePalette.shadow, color(81, 82, 83), "the title shadow is FontPal1 slot 15")
  local footers = {}
  for _, entry in ipairs(drawn) do
    if entry.font == "font0" then
      footers[#footers + 1] = entry.palette
    end
  end
  Assert.equal(#footers, 2, "the body side and the footer both draw through Font0")
  Assert.deepEqual(footers[2].foreground, color(101, 102, 103), "the footer foreground is FontPal1 slot 15")
  renderer:release()
end

return T
