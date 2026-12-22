-- The hatch application's scene state machine: the source frame order from the
-- fade through the shake, burst, cry, fanfare and nickname question, the
-- particle requests the scene makes, and the source answers the task reads.
-- Frames, effects and waits are fixed ticks; no audio device, graphics or ROM
-- is involved.

local Assert = require("tests.support.Assert")
local EggHatchState = require("game.hgss.src.field.EggHatchState")
local PokemonCareInterface = require("libs.hgss.src.ui.PokemonCareInterface")

local T = { tests = {} }

local PHASES = PokemonCareInterface.HATCH_PHASES

-- A recording audio host with the source queries the scene polls.
local function recordingAudio(options)
  local record = { effects = {}, cries = 0, fanfarePolls = (options and options.fanfarePolls) or 0 }
  record.play = function(_, sound)
    record.effects[#record.effects + 1] = "audio:" .. sound
  end
  record.playMusic = function(_, music)
    record.effects[#record.effects + 1] = "music:" .. music
  end
  record.playFanfare = function(_, fanfare)
    record.effects[#record.effects + 1] = "fanfare:" .. fanfare
  end
  record.playCry = function()
    record.cries = record.cries + 1
  end
  record.isCryFinished = function()
    return true
  end
  record.isFanfarePlaying = function()
    if record.fanfarePolls <= 0 then
      return false
    end
    record.fanfarePolls = record.fanfarePolls - 1
    return true
  end
  return record
end

local function scene(variant, options)
  return EggHatchState.new({
    variant = variant or "egg",
    species = 172,
    form = 0,
    yesText = "Yes",
    noText = "No",
    audio = recordingAudio(options),
    hatched = { messageId = 0, frames = 2 },
    question = { messageId = 1, frames = 2 },
  })
end

-- The scene waits on the source cry and fanfare, so a host that cannot
-- answer either completion query is refused instead of skipping the wait.
function T.tests.a_host_without_a_completion_query_is_refused()
  for _, query in ipairs({ "isCryFinished", "isFanfarePlaying" }) do
    local audio = recordingAudio()
    audio[query] = nil
    local err = Assert.throws(function()
      EggHatchState.new({
        variant = "egg",
        species = 172,
        form = 0,
        yesText = "Yes",
        noText = "No",
        audio = audio,
        hatched = { messageId = 0, frames = 2 },
        question = { messageId = 1, frames = 2 },
      })
    end, "a host without " .. query .. " must not construct the scene")
    Assert.isTrue(tostring(err):find(query, 1, true) ~= nil, "the refusal names " .. query)
  end
end

---@param state table hatch scene
---@param predicate fun(phase: string): boolean
---@param limit integer?
local function advanceUntil(state, predicate, limit)
  for _ = 1, limit or 2000 do
    if predicate(state:phase()) then
      return
    end
    state:updateFixed(nil)
  end
  error("the hatch scene never reached the requested phase; phase=" .. tostring(state:phase()), 0)
end

function T.tests.the_scene_starts_music_after_the_fade()
  local audio = recordingAudio()
  local state = EggHatchState.new({
    variant = "egg",
    species = 172,
    form = 0,
    yesText = "Yes",
    noText = "No",
    audio = audio,
    hatched = { messageId = 0, frames = 2 },
    question = { messageId = 1, frames = 2 },
  })
  advanceUntil(state, function(phase)
    return phase == PHASES.WAIT_BEFORE_SHAKE
  end)
  Assert.deepEqual(audio.effects, { "music:SEQ_GS_SHINKA" }, "the fade ends before the scene music starts")
  advanceUntil(state, function()
    return #audio.effects >= 2
  end)
  Assert.equal(audio.effects[2], "audio:SEQ_SE_DP_EGG01", "the first source shake sound follows the wait")
end

function T.tests.the_egg_shakes_four_times_before_the_fanfare()
  local audio = recordingAudio()
  local state = EggHatchState.new({
    variant = "egg",
    species = 172,
    form = 0,
    yesText = "Yes",
    noText = "No",
    audio = audio,
    hatched = { messageId = 0, frames = 2 },
    question = { messageId = 1, frames = 2 },
  })
  advanceUntil(state, function(phase)
    return phase == PHASES.CHOOSE_NICKNAME
  end)
  local shakes = 0
  local burstPosition = nil
  local fanfarePosition = nil
  for index, effect in ipairs(audio.effects) do
    if effect == "audio:SEQ_SE_DP_EGG01" then
      shakes = shakes + 1
    elseif effect == "audio:SEQ_SE_DP_BOWA3" then
      burstPosition = burstPosition or index
    elseif effect == "fanfare:SEQ_ME_SHINKAOME" then
      fanfarePosition = fanfarePosition or index
    end
  end
  Assert.equal(shakes, 4, "the egg shakes exactly four times before it cracks")
  Assert.notNil(burstPosition, "the egg bursts")
  Assert.notNil(fanfarePosition, "the scene plays the hatch fanfare")
  Assert.isTrue(assert(burstPosition) < assert(fanfarePosition), "the fanfare follows the burst in source order")
  Assert.equal(audio.cries, 1, "the reveal plays the hatched record's cry once")
  Assert.isTrue(state:snapshot().question, "the nickname question is on screen once it printed")
end

function T.tests.pointer_answer_uses_the_existing_nickname_phase_transition()
  local yes = scene("egg")
  advanceUntil(yes, function(phase)
    return phase == PHASES.CHOOSE_NICKNAME
  end)
  yes:handleChoiceEvents({ { type = "focus", row = 0 }, { type = "confirm" } })
  Assert.equal(yes:phase(), PHASES.ANSWER_PRESS, "confirming Yes begins the cursor press animation")
  Assert.isTrue(yes:snapshot().question, "the answer menu stays on screen during the press blink")
  advanceUntil(yes, function(phase)
    return phase == PHASES.FADE_OUT
  end)
  Assert.isFalse(yes:snapshot().question, "the menu hides after the press blink")
  Assert.notNil(yes:snapshot().messageId, "the question line remains in the message window through the fade")
  advanceUntil(yes, function(phase)
    return phase == PHASES.DONE
  end)
  Assert.isTrue(yes:result().wantToName, "confirming Yes requests the naming application")

  local no = scene("egg")
  advanceUntil(no, function(phase)
    return phase == PHASES.CHOOSE_NICKNAME
  end)
  no:handleChoiceEvents({ { type = "focus", row = 1 }, { type = "confirm" } })
  Assert.equal(no:phase(), PHASES.ANSWER_PRESS, "confirming No begins the cursor press animation")
  advanceUntil(no, function(phase)
    return phase == PHASES.DONE
  end)
  Assert.isFalse(no:result().wantToName, "confirming No declines the naming application")
end

function T.tests.the_scene_requests_the_source_particles()
  local state = EggHatchState.new({
    variant = "egg",
    species = 172,
    form = 0,
    yesText = "Yes",
    noText = "No",
    audio = recordingAudio(),
    hatched = { messageId = 0, frames = 2 },
    question = { messageId = 1, frames = 2 },
  })
  local requested = {}
  for _ = 1, 2000 do
    state:updateFixed(nil)
    for _, emitterId in
      ipairs(state:snapshot().particles --[[@as integer[] ]])
    do
      requested[#requested + 1] = emitterId
    end
    if state:phase() == PHASES.CHOOSE_NICKNAME then
      break
    end
  end
  Assert.deepEqual(requested, { 0, 1, 2, 3 }, "the egg scene emits its four source emitters in order")
end

function T.tests.the_manaphy_scene_runs_its_own_frames_and_emitters()
  local audio = recordingAudio()
  local state = EggHatchState.new({
    variant = "manaphy",
    species = 490,
    form = 0,
    yesText = "Yes",
    noText = "No",
    audio = audio,
    hatched = { messageId = 0, frames = 2 },
    question = { messageId = 1, frames = 2 },
  })
  local requested = {}
  for _ = 1, 2000 do
    state:updateFixed(nil)
    for _, emitterId in
      ipairs(state:snapshot().particles --[[@as integer[] ]])
    do
      requested[#requested + 1] = emitterId
    end
    if state:phase() == PHASES.CHOOSE_NICKNAME then
      break
    end
  end
  Assert.equal(state:snapshot().variant, "manaphy", "the scene keeps its own variant")
  for _, effect in ipairs(audio.effects) do
    Assert.isTrue(effect ~= "audio:SEQ_SE_DP_EGG01", "the Manaphy scene runs no egg-shake sound")
  end
  Assert.deepEqual(requested, { 0, 1, 2, 3 }, "the Manaphy scene emits its four emitters once")
  Assert.equal(audio.cries, 1, "the Manaphy reveal plays one cry")
end

function T.tests.answers_follow_the_source_yes_no()
  local function drive(button)
    local state = EggHatchState.new({
      variant = "egg",
      species = 172,
      form = 0,
      yesText = "Yes",
      noText = "No",
      audio = recordingAudio(),
      hatched = { messageId = 0, frames = 2 },
      question = { messageId = 1, frames = 2 },
    })
    advanceUntil(state, function(phase)
      return phase == PHASES.WAIT_BEFORE_SHAKE
    end)
    -- Frames outside the question ignore input: the scene runs its own waits.
    state:handleInput({ pressedAction = true })
    Assert.equal(state:phase(), PHASES.WAIT_BEFORE_SHAKE, "input outside the question is ignored")
    advanceUntil(state, function(phase)
      return phase == PHASES.CHOOSE_NICKNAME
    end)
    state:handleInput({ pressedDirection = "down" })
    Assert.equal(state:snapshot().selection, "no", "the source cursor moves to the second answer")
    if button == "yes" then
      state:handleInput({ pressedDirection = "up" })
      state:handleInput({ pressedAction = true })
    else
      state:handleInput({ pressedCancel = true })
    end
    advanceUntil(state, function(phase)
      return phase == PHASES.DONE
    end)
    return state:result()
  end
  local yes = drive("yes")
  Assert.isTrue(yes.wantToName, "the yes answer opens the naming screen")
  local no = drive("no")
  Assert.isFalse(no.wantToName, "the no answer keeps the default name")
end

function T.tests.egg_sprite_is_visible_during_fade_in_except_manaphy()
  local ordinary = scene("egg")
  Assert.equal(ordinary:snapshot().eggFrame, 0, "the ordinary egg sprite starts on frame zero during the fade")
  local manaphy = scene("manaphy")
  Assert.equal(manaphy:snapshot().eggFrame, -1, "the Manaphy scene hides its egg in setup")
end

function T.tests.shake_phase_durations_and_hit_frame_follow_the_source()
  local state = scene("egg")
  local function ticksUntil(target)
    local ticks = 0
    while state:phase() ~= target do
      state:updateFixed(nil)
      ticks = ticks + 1
      assert(ticks < 1000, "the scene never reached " .. target .. "; phase=" .. state:phase())
    end
    return ticks
  end
  Assert.equal(ticksUntil(PHASES.WAIT_BEFORE_SHAKE), 7, "the fade-in keeps its seven source ticks")
  Assert.equal(
    ticksUntil(PHASES.SHAKE_ONCE),
    27,
    "wait-before-shake runs its setup, 25 timer ticks and transition tick"
  )
  Assert.equal(ticksUntil(PHASES.SHAKE_TWICE), 23, "shake once runs setup plus two source pattern passes")
  local hitSnapshot = nil
  local hitParticle = nil
  local ticks = 0
  while state:phase() == PHASES.SHAKE_TWICE do
    state:updateFixed(nil)
    ticks = ticks + 1
    local snap = state:snapshot()
    if snap.eggFrame == 3 and hitSnapshot == nil then
      hitSnapshot = snap
      hitParticle = snap.particles[1]
    end
  end
  Assert.equal(ticks, 12, "shake twice runs its setup, one pattern pass and the finish tick")
  Assert.notNil(hitSnapshot, "the second shake reaches its hit frame")
  assert(hitSnapshot)
  Assert.equal(hitSnapshot.eggOffsetX, 0, "the hit keeps the cumulative sixth pattern entry x offset")
  Assert.equal(hitSnapshot.eggOffsetY, 1, "the hit keeps the cumulative sixth pattern entry y offset")
  Assert.equal(hitSnapshot.scaleX, 1.1, "the hit uses the sixth pattern entry's x scale")
  Assert.equal(hitSnapshot.scaleY, 0.9, "the hit uses the sixth pattern entry's y scale")
  Assert.equal(hitParticle, 0, "the hit emits the first source particle")
  Assert.equal(ticksUntil(PHASES.HATCH), 13, "shake crack runs its particle wait, one pass and finish tick")
  Assert.equal(ticksUntil(PHASES.WAIT_CRY), 82, "the hatch burst and reveal keep their source frame counts")
end

function T.tests.reveal_waits_for_the_picture_palette_fade_before_showing_the_picture()
  local state = scene("egg")
  advanceUntil(state, function(phase)
    return phase == PHASES.HATCH
  end)
  local ticks = 0
  while not state:snapshot().pictureVisible or state:snapshot().bars do
    state:updateFixed(nil)
    ticks = ticks + 1
    assert(ticks < 1000, "the reveal never completed")
  end
  Assert.equal(ticks, 39, "burst, hold and the 16-step picture fade gate the reveal")
  Assert.equal(state:snapshot().whiteLevel, 16, "the main-palette flash reaches full white")
  Assert.equal(state:snapshot().barsOffset, 48, "the bars finish sliding off screen")
end

function T.tests.picture_motion_starts_after_the_reveal_and_gates_the_question()
  local state = EggHatchState.new({
    variant = "egg",
    species = 172,
    form = 0,
    yesText = "Yes",
    noText = "No",
    audio = recordingAudio(),
    hatched = { messageId = 0, frames = 0 },
    question = { messageId = 1, frames = 0 },
    pictureMotion = {
      delay = 2,
      samples = {
        {
          durationTicks = 2,
          dx = 5,
          dy = -3,
          scaleX = 2,
          scaleY = 0.5,
          rotationTurns = 0.25,
          visible = true,
          paletteBlend = { target = { r = 31, g = 0, b = 16 }, coefficient = 8 },
        },
      },
    },
  })
  advanceUntil(state, function(phase)
    return phase == PHASES.WAIT_CRY
  end)
  Assert.equal(state:snapshot().pictureOffsetX, 0, "the header motion delay holds the neutral pose")
  state:updateFixed(nil)
  Assert.equal(state:snapshot().pictureOffsetX, 0, "the first delay tick remains neutral")
  state:updateFixed(nil)
  Assert.equal(state:snapshot().pictureOffsetX, 0, "the delay finishes on its second tick")
  state:updateFixed(nil)
  local posed = state:snapshot()
  Assert.equal(posed.pictureOffsetX, 5, "the sample delta reaches the snapshot")
  Assert.equal(posed.pictureOffsetY, -3)
  Assert.equal(posed.pictureScaleX, 2)
  Assert.equal(posed.pictureScaleY, 0.5)
  Assert.equal(posed.pictureRotationTurns, 0.25)
  Assert.deepEqual(posed.picturePaletteBlend.target, { r = 31, g = 0, b = 16 })
  Assert.equal(posed.picturePaletteBlend.coefficient, 8)
  advanceUntil(state, function(phase)
    return phase == PHASES.CHOOSE_NICKNAME
  end)
  local chosen = state:snapshot()
  Assert.equal(chosen.pictureOffsetX, 5, "the terminal motion sample holds while the question waits")
  Assert.equal(chosen.pictureScaleX, 2)
end

function T.tests.yes_no_choice_uses_the_field_widget_controller_semantics()
  local audio = recordingAudio()
  local state = EggHatchState.new({
    variant = "egg",
    species = 172,
    form = 0,
    yesText = "Yes",
    noText = "No",
    audio = audio,
    hatched = { messageId = 0, frames = 2 },
    question = { messageId = 1, frames = 2 },
  })
  advanceUntil(state, function(phase)
    return phase == PHASES.CHOOSE_NICKNAME
  end)
  local before = #audio.effects
  state:handleInput({ pressedDirection = "down", pressedAction = true })
  Assert.equal(state:snapshot().selection, "no", "field event order navigates before confirming")
  Assert.equal(state:phase(), PHASES.ANSWER_PRESS, "the same batch confirms the newly selected No")
  Assert.equal(#audio.effects, before + 2, "the cursor move and confirmation each play one select sound")

  local cancelAudio = recordingAudio()
  local cancel = EggHatchState.new({
    variant = "egg",
    species = 172,
    form = 0,
    yesText = "Yes",
    noText = "No",
    audio = cancelAudio,
    hatched = { messageId = 0, frames = 2 },
    question = { messageId = 1, frames = 2 },
  })
  advanceUntil(cancel, function(phase)
    return phase == PHASES.CHOOSE_NICKNAME
  end)
  local beforeCancel = #cancelAudio.effects
  cancel:handleChoiceEvents({ { type = "cancel" } })
  Assert.equal(cancel:phase(), PHASES.ANSWER_PRESS, "cancel answers No through the press transition")
  Assert.equal(cancel:snapshot().selection, "yes", "cancel keeps the field cursor on its current row")
  Assert.equal(#cancelAudio.effects, beforeCancel + 1, "cancel plays one select sound")
end

function T.tests.presentation_readiness_is_reported_not_awaited()
  local state = scene("egg")
  Assert.isFalse(state:snapshot().presentationReady, "a headless scene reports no presentation bundle")
  state:setPresentationReady()
  Assert.isTrue(state:snapshot().presentationReady, "a committed bundle reports readiness")
  state:updateFixed(nil)
  Assert.isTrue(state:phase() ~= PHASES.DONE, "gameplay frames never wait for a renderer")
end

return T
