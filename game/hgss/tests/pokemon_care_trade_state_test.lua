-- The app71 trade sequence state machine: the seven source scenes advance in
-- their own order on the fixed tick, each plays the sounds, cries, fanfare and
-- bank-179 line its scene owns, the snapshot reports the active scene, and a
-- failed presentation is reported without stopping the sequence.

local Assert = require("tests.support.Assert")
local NpcTradeState = require("game.hgss.src.field.NpcTradeState")
local PokemonCareInterface = require("libs.hgss.src.ui.PokemonCareInterface")

local T = {}

local function recordingAudio()
  local record = { played = {}, music = {}, cries = {}, fanfares = {} }
  local audio = {}
  function audio:play(sound)
    record.played[#record.played + 1] = sound
  end
  function audio:playMusic(music)
    record.music[#record.music + 1] = music
  end
  function audio:playCry(species, _, form)
    record.cries[#record.cries + 1] = { species = species, form = form }
  end
  function audio:playFanfare(fanfare)
    record.fanfares[#record.fanfares + 1] = fanfare
  end
  function audio:isFanfarePlaying()
    return false
  end
  return audio, record
end

local function request(overrides)
  local typed = {
    kind = PokemonCareInterface.KINDS.trade,
    outgoing = {
      species = 95,
      form = 0,
      nickname = "Bellsprout",
      speciesKey = "BELLSPROUT",
      gender = "male",
      shiny = false,
      flip = false,
    },
    incoming = {
      species = 95,
      form = 0,
      nickname = "Rocky",
      speciesKey = "ONIX",
      gender = "female",
      shiny = false,
      flip = false,
    },
    playerName = "Rudy",
    backdrop = PokemonCareInterface.TRADE_BACKDROPS.day,
  }
  for key, value in pairs(overrides or {}) do
    typed[key] = value
  end
  return typed
end

---@param entries integer[][] leading {next, duration, xOffset} entries
---@param cryDelay integer
---@return table animation
local function animation(entries, cryDelay)
  local steps = {}
  for index = 1, 10 do
    local entry = entries[index] or { -1, 0, 0 }
    steps[index] = { next = entry[1], duration = entry[2], xOffset = entry[3] }
  end
  return { cryDelay = cryDelay, steps = steps }
end

local ANIMATIONS = {
  outgoing = animation({ { 1, 2, 3 }, { 0, 1, -2 } }, 3),
  incoming = animation({ { 1, 1, 0 }, { 0, 2, 4 } }, 0),
}

local function newState(overrides)
  local audio, record = recordingAudio()
  local state = NpcTradeState.new({ request = request(overrides), audio = audio, animations = ANIMATIONS })
  return state, record
end

---@param state NpcTradeState
---@param ticks integer
local function advance(state, ticks)
  for _ = 1, ticks do
    state:updateFixed({})
  end
end

-- The receipt waits on the source fanfare, so a host that cannot answer
-- the fanfare query is refused instead of skipping the wait.
function T.a_host_without_the_fanfare_query_is_refused()
  local audio = recordingAudio()
  audio.isFanfarePlaying = nil
  local err = Assert.throws(function()
    NpcTradeState.new({ request = request(), audio = audio, animations = ANIMATIONS })
  end, "a host without the fanfare query must not construct the trade")
  Assert.isTrue(tostring(err):find("isFanfarePlaying", 1, true) ~= nil, "the refusal names the missing query")
end

function T.the_seven_source_scenes_play_in_order()
  local state = newState()
  local phases = {}
  local last = nil
  for _ = 1, 4000 do
    local snapshot = state:snapshot()
    if snapshot.phase ~= last then
      phases[#phases + 1] = snapshot.phase
      last = snapshot.phase
    end
    if snapshot.done then
      break
    end
    state:updateFixed({})
  end
  Assert.deepEqual(phases, {
    PokemonCareInterface.TRADE_PHASES.SEND,
    PokemonCareInterface.TRADE_PHASES.DEPART,
    PokemonCareInterface.TRADE_PHASES.RECEDE,
    PokemonCareInterface.TRADE_PHASES.EXCHANGE,
    PokemonCareInterface.TRADE_PHASES.APPROACH,
    PokemonCareInterface.TRADE_PHASES.ARRIVE,
    PokemonCareInterface.TRADE_PHASES.RECEIVE,
    PokemonCareInterface.TRADE_PHASES.DONE,
  }, "the sequence plays every source scene once, in order")
  Assert.isTrue(state:isDone(), "the sequence finishes")
  Assert.deepEqual(state:result(), { kind = "trade", done = true }, "the sequence answers its terminal result")
end

function T.the_scene_owns_its_source_music_sounds_and_cries()
  local state, audio = newState()
  advance(state, 4000)
  Assert.deepEqual(audio.music, { "SEQ_GS_KOUKAN" }, "the trade music starts exactly once")
  local function count(wanted)
    local found = 0
    for _, sound in ipairs(audio.played) do
      if sound == wanted then
        found = found + 1
      end
    end
    return found
  end
  Assert.equal(count("SEQ_SE_DP_KOUKAN01"), 1, "the send scene plays its own sound")
  Assert.equal(count("SEQ_SE_DP_KOUKAN10"), 1, "the depart scene plays its own sound")
  Assert.equal(count("SEQ_SE_DP_KOUKAN06"), 1, "the recede scene plays its first slide sound")
  Assert.equal(count("SEQ_SE_DP_KOUKAN07"), 1, "the recede scene plays its second slide sound")
  Assert.equal(count("SEQ_SE_DP_KOUKAN03"), 1, "the exchange scene plays its own sound")
  Assert.equal(count("SEQ_SE_DP_KOUKAN05"), 1, "the approach scene plays its own sound")
  Assert.deepEqual(audio.cries, {
    { species = 95, form = 0 },
    { species = 95, form = 0 },
  }, "the sent and received records each cry once")
  Assert.deepEqual(audio.fanfares, { "SEQ_ME_SHINKAOME" }, "the receipt scene plays its fanfare")
end

function T.the_snapshot_reports_the_active_scene_and_printed_line()
  local state = newState()
  local seen = {}
  for _ = 1, 4000 do
    local snapshot = PokemonCareInterface.assertTradeStatus(state:snapshot())
    if snapshot.messageId ~= nil then
      seen[#seen + 1] = snapshot.messageId
    end
    if snapshot.done then
      break
    end
    state:updateFixed({})
  end
  local unique = {}
  for _, id in ipairs(seen) do
    if unique[#unique] ~= id then
      unique[#unique + 1] = id
    end
  end
  Assert.deepEqual(unique, { 0, 1, 2, 3 }, "the scenes print the four bank-179 lines in source order")
end

-- The background transforms are the source's own: the depart scene grows its
-- affine map from the source's starting scale to one, its vertical scroll
-- accelerates past the source's 128-pixel streak mark, and the arrive scene
-- scrolls its map up into place. A scene without a transform reports a neutral
-- scale and no scroll.
function T.the_scene_background_transforms_follow_their_source_recursion()
  local state = newState()
  local departZoom = nil
  local departScroll = 0
  local arriveScroll = nil
  local arriveZoom = nil
  local neutralZoom = nil
  for _ = 1, 4000 do
    local snapshot = state:snapshot()
    if snapshot.phase == PokemonCareInterface.TRADE_PHASES.DEPART then
      departZoom = departZoom or snapshot.bgZoom
      if snapshot.bgScrollY < departScroll then
        departScroll = snapshot.bgScrollY
      end
    elseif snapshot.phase == PokemonCareInterface.TRADE_PHASES.ARRIVE then
      arriveScroll = arriveScroll == nil and snapshot.bgScrollY or math.max(arriveScroll, snapshot.bgScrollY)
      if snapshot.bgZoom < 1 then
        arriveZoom = snapshot.bgZoom
      end
    elseif snapshot.phase == PokemonCareInterface.TRADE_PHASES.SEND then
      neutralZoom = neutralZoom or snapshot.bgZoom
    end
    if snapshot.done then
      break
    end
    state:updateFixed({})
  end
  Assert.equal(neutralZoom, 1, "the send scene has no background zoom")
  Assert.equal(departZoom, 0x480 / 4096, "the depart scene starts at the source's starting scale")
  Assert.isTrue(departScroll < -256, "the depart scene scrolls its map past the source's resting y")
  Assert.equal(arriveScroll, 0, "the arrive scroll lands the map at its source resting y")
  Assert.isTrue(assert(arriveZoom) < 0.5, "the arrive scene zooms its map out toward the source's quarter scale")
end

-- The depart scene runs the source's whole cascade: the fly-off, the scroll
-- that starts the light-streak fall at 128 pixels, and the fade-out. The
-- streaks fall 33 pixels a frame, wrap 452 pixels back, and are revealed one
-- per twelve frames.
function T.the_depart_cascade_runs_the_streak_fall_after_the_scroll()
  local state = newState()
  local firstStreak = nil
  local lastStreak = nil
  local maxCount = 0
  for _ = 1, 4000 do
    local snapshot = state:snapshot()
    if snapshot.phase == PokemonCareInterface.TRADE_PHASES.DEPART then
      if #snapshot.streaks > 0 then
        firstStreak = firstStreak or { frame = snapshot.frame, streak = snapshot.streaks[1] }
        lastStreak = { frame = snapshot.frame, streak = snapshot.streaks[1] }
      end
      maxCount = math.max(maxCount, #snapshot.streaks)
    end
    if snapshot.done then
      break
    end
    state:updateFixed({})
  end
  local first = assert(firstStreak, "the depart scene falls light streaks")
  Assert.isTrue(first.frame > 128, "the fall starts only after the scroll passes its 128-pixel mark")
  Assert.isTrue(maxCount > 1, "the fall reveals more than one streak")
  local last = assert(lastStreak, "the fall keeps running")
  Assert.equal(last.streak.tick, last.frame, "a streak's sheet ticks with the scene")
  -- The head and tail are the source's 56-pixel pair, and every head stays
  -- inside the source's own fall window (it wraps 452 pixels before it leaves).
  Assert.equal(last.streak.tailY - last.streak.headY, 56, "the tail trails the head by the source offset")
  Assert.isTrue(last.streak.headY >= -28 and last.streak.headY < 424, "a falling streak stays inside the source window")
  Assert.isTrue(last.frame > first.frame, "the fall keeps advancing")
end

-- The scene effect sprites are the source's own: each scene draws the sheet
-- sequence its scene sets, at the origin its CreateSprite call passes, starting
-- on the frame the scene shows it and running one animation tick per frame.
function T.the_scene_draws_its_source_effect_sprites()
  local state = newState()
  local seen = {}
  for _ = 1, 4000 do
    local snapshot = state:snapshot()
    local sprites = PokemonCareInterface.assertTradeStatus(snapshot).sprites
    if #sprites > 0 and seen[snapshot.phase] == nil then
      seen[snapshot.phase] = { frame = snapshot.frame, sprites = sprites }
    end
    if snapshot.done then
      break
    end
    state:updateFixed({})
  end

  local send = assert(seen.send, "the send scene draws its effect sprites")
  Assert.equal(send.frame, 16, "the send effect appears when the source fade-in finishes")
  -- The send effect keeps the sprite header's priority 2, behind the scene's
  -- 3D layer (G2_SetBG0Priority(1)).
  Assert.deepEqual(send.sprites, {
    { sequence = 1, x = 128, y = 100, tick = 0, priority = 2 },
  }, "the send scene draws its sequence 1 sprite at the source origin")

  local receive = assert(seen.receive, "the receive scene draws its effect sprites")
  Assert.equal(receive.sprites[1].sequence, 1, "the receive scene starts with its sequence 1 sprite")
  local recede = assert(seen.recede, "the recede scene draws its effect sprite")
  Assert.deepEqual(recede.sprites, {
    { sequence = 3, x = 128, y = 96, tick = 0, priority = 0 },
  }, "the recede scene draws its sequence 3 sprite once the ball has flown")
  local approach = assert(seen.approach, "the approach scene draws its effect sprite")
  Assert.equal(approach.frame, 8, "the approach sprite appears with the source eight-frame fade")
  Assert.equal(approach.sprites[1].sequence, 3, "the approach scene reuses the sequence 3 sprite")
  Assert.isNil(seen.exchange, "the exchange scene draws no effect sheet sprite")
  Assert.isNil(seen.depart, "the depart scene draws no effect sheet sprite")
end

-- A scene's second sprite enters on its own source frame, and every sprite's
-- animation advances one tick per frame after it appears.
function T.the_second_sprite_enters_on_its_own_source_frame()
  local state = newState()
  local previous = nil
  local entered = nil
  for _ = 1, 4000 do
    local snapshot = state:snapshot()
    if snapshot.phase == PokemonCareInterface.TRADE_PHASES.SEND then
      if entered ~= nil then
        break
      end
      if #snapshot.sprites == 2 then
        entered = { frame = snapshot.frame, sprites = snapshot.sprites }
        break
      end
      previous = snapshot
    elseif entered ~= nil then
      break
    end
    state:updateFixed()
  end
  local entry = assert(entered, "the send scene draws its ball burst")
  -- The source chain: 16 fade frames, the sending line (timer > 10), the
  -- farewell (timer > 60), the window clear (timer > 60), the end wait
  -- (timer > 20), the twelve-frame flash, then the burst.
  Assert.equal(entry.frame, 183, "the ball burst replaces the picture when the source flash ends")
  Assert.equal(entry.sprites[1].sequence, 0, "the burst is the sheet's sequence 0")
  Assert.equal(entry.sprites[1].x, 128, "the burst keeps the source x origin")
  Assert.equal(entry.sprites[1].y, 90, "the burst keeps the source y origin")
  Assert.equal(entry.sprites[2].tick, 167, "the send effect keeps ticking under the burst")
  Assert.equal(#assert(previous).sprites, 1, "the burst enters on its own frame, not before")
end

-- The Poke Ball model follows the source's own scene lifecycles: the send
-- scene bounces it, the depart scene flies it away and back in, the arrive
-- scene lowers it onto the screen, and the receive scene bounces it in.
function T.the_balloon_follows_its_scene_flights()
  local state = newState()
  local sendY = {}
  local departFrames = 0
  local departVisible = false
  local departHiddenAgain = false
  local arriveStart = nil
  local arriveEnd = nil
  local receiveAlpha = nil
  for _ = 1, 4000 do
    local snapshot = state:snapshot()
    local balloon = snapshot.balloon
    if snapshot.phase == PokemonCareInterface.TRADE_PHASES.SEND and balloon ~= nil then
      sendY[#sendY + 1] = balloon.y
    elseif snapshot.phase == PokemonCareInterface.TRADE_PHASES.DEPART then
      departFrames = departFrames + 1
      if balloon ~= nil then
        departVisible = true
      elseif departVisible then
        departHiddenAgain = true
      end
    elseif snapshot.phase == PokemonCareInterface.TRADE_PHASES.ARRIVE then
      if balloon ~= nil and arriveStart == nil then
        arriveStart = balloon.y
      elseif balloon ~= nil then
        arriveEnd = balloon.y
      end
    elseif snapshot.phase == PokemonCareInterface.TRADE_PHASES.RECEIVE and balloon ~= nil then
      receiveAlpha = receiveAlpha or balloon.alpha
    end
    if snapshot.done then
      break
    end
    state:updateFixed()
  end
  Assert.isTrue(#sendY > 10, "the send scene draws the bouncing ball")
  local moved = false
  for index = 2, #sendY do
    if sendY[index] ~= sendY[1] then
      moved = true
    end
  end
  Assert.isTrue(moved, "the send ball bounces")
  Assert.isTrue(departVisible, "the depart scene draws the flying ball")
  Assert.isTrue(departHiddenAgain, "the departed ball leaves the view")
  Assert.equal(arriveStart, 140, "the arrive ball starts at the source's height")
  Assert.equal(arriveEnd, 50, "the arrive ball lands at the source's final height")
  Assert.equal(receiveAlpha, 0, "the receive ball fades in from the source's zero alpha")
end

-- The send picture is the sent record at the source's pokepic anchor until the
-- flash replaces it, and the receive picture stays vanished until the received
-- record's reveal.
function T.the_mon_pictures_follow_their_scene_reveals()
  local state = newState()
  local sendPicture = nil
  local sendHidden = false
  local receiveHiddenFirst = false
  local receiveShown = nil
  for _ = 1, 4000 do
    local snapshot = state:snapshot()
    if snapshot.phase == PokemonCareInterface.TRADE_PHASES.SEND then
      for _, picture in ipairs(snapshot.pictures) do
        if picture.visible then
          sendPicture = sendPicture or picture
        else
          sendHidden = true
        end
      end
    elseif snapshot.phase == PokemonCareInterface.TRADE_PHASES.RECEIVE then
      for _, picture in ipairs(snapshot.pictures) do
        if not picture.visible then
          receiveHiddenFirst = true
        elseif receiveShown == nil then
          receiveShown = picture
        end
      end
    end
    if snapshot.done then
      break
    end
    state:updateFixed()
  end
  Assert.notNil(sendPicture, "the send scene draws the sent record")
  Assert.equal(sendPicture.subject, "outgoing", "the send picture shows the sent record")
  Assert.equal(sendPicture.x, 128, "the pokepic keeps the source's centre x")
  Assert.equal(sendPicture.y, 80, "the pokepic keeps the source's base centre y")
  Assert.isTrue(sendHidden, "the flash hides the picture before the model appears")
  Assert.isTrue(receiveHiddenFirst, "the receive picture starts vanished")
  Assert.notNil(receiveShown, "the receive scene reveals its picture")
  Assert.equal(receiveShown.subject, "incoming", "the receive picture shows the received record")
end

-- The send and receive pictures play their species' front animation when the
-- record cries (Pokepic_StartAnim, then one step per drawn frame from that
-- same frame), and the cry waits for the species' own delay
-- (PlayCryDelayed).
function T.the_send_and_receive_pictures_animate_with_their_delayed_cry()
  local audio = {}
  local tick = 0
  local cryTicks = {}
  function audio:playCry(species, _, form)
    cryTicks[#cryTicks + 1] = { tick = tick, species = species, form = form }
  end
  function audio:isFanfarePlaying()
    return false
  end
  local state = NpcTradeState.new({ request = request(), audio = audio, animations = ANIMATIONS })
  local poses = { outgoing = {}, incoming = {} }
  local started = {}
  for _ = 1, 4000 do
    tick = tick + 1
    state:updateFixed({})
    local snapshot = state:snapshot()
    if snapshot.done then
      break
    end
    for _, picture in ipairs(snapshot.pictures) do
      local phase = snapshot.phase
      local animated = phase == PokemonCareInterface.TRADE_PHASES.SEND
        or phase == PokemonCareInterface.TRADE_PHASES.RECEIVE
      if animated and picture.visible then
        local seen = poses[picture.subject]
        if started[picture.subject] == nil and (picture.frame ~= 0 or picture.xOffset ~= 0) then
          started[picture.subject] = tick
        end
        if started[picture.subject] ~= nil and #seen < 6 then
          seen[#seen + 1] = { picture.frame, picture.xOffset }
        end
      end
    end
  end
  Assert.deepEqual(
    poses.outgoing,
    { { 1, 3 }, { 1, 3 }, { 0, -2 }, { 0, -2 }, { 0, 0 }, { 0, 0 } },
    "the sent picture plays its script and rests on frame 0"
  )
  Assert.deepEqual(
    poses.incoming,
    { { 1, 0 }, { 0, 4 }, { 0, 4 }, { 0, 4 }, { 0, 0 }, { 0, 0 } },
    "the received picture plays its own script"
  )
  Assert.equal(#cryTicks, 2, "each record cries once")
  Assert.equal(cryTicks[1].tick, started.outgoing + 3 + 1, "the sent cry waits for its species' delay")
  Assert.equal(cryTicks[2].tick, started.incoming + 0 + 1, "the received cry plays on the next frame")
end

-- The exchange scene slides its two pictures along the source's background y
-- offsets: the sent picture rises from the bottom of the 512-pixel map to the
-- source's final row and the received one follows it.
function T.the_exchange_pictures_slide_from_the_source_offsets()
  local state = newState()
  local first = nil
  local last = nil
  for _ = 1, 4000 do
    local snapshot = state:snapshot()
    if snapshot.phase == PokemonCareInterface.TRADE_PHASES.EXCHANGE then
      for _, picture in ipairs(snapshot.pictures) do
        if picture.subject == "outgoing" then
          first = first or picture.y
          last = picture.y
        end
      end
    end
    if snapshot.done then
      break
    end
    state:updateFixed()
  end
  Assert.equal(first, 384, "the sent picture starts at the source's first slide row")
  Assert.equal(last, 48, "the sent picture lands on the source's final slide row")
end

-- The link pulses walk the layer palette one white colour every two frames:
-- the depart scene walks up from the first colour, the arrive scene walks down
-- from the last.
function T.the_link_pulses_walk_the_source_palette()
  local state = newState()
  local departWalk = {}
  local arriveWalk = {}
  for _ = 1, 4000 do
    local snapshot = state:snapshot()
    if snapshot.phase == PokemonCareInterface.TRADE_PHASES.DEPART and #snapshot.pulses == 1 then
      if departWalk[#departWalk] ~= snapshot.pulses[1] then
        departWalk[#departWalk + 1] = snapshot.pulses[1]
      end
    elseif snapshot.phase == PokemonCareInterface.TRADE_PHASES.ARRIVE and #snapshot.pulses == 1 then
      if arriveWalk[#arriveWalk] ~= snapshot.pulses[1] then
        arriveWalk[#arriveWalk + 1] = snapshot.pulses[1]
      end
    end
    if snapshot.done then
      break
    end
    state:updateFixed({})
  end
  Assert.isTrue(#departWalk >= 15, "the depart pulses walk the source's fifteen colours")
  for index = 1, 15 do
    Assert.equal(departWalk[index], index - 1, "the departing pulse walks up one colour every two frames")
  end
  Assert.isTrue(#arriveWalk >= 15, "the arrive pulses walk the source's fifteen colours")
  for index = 1, 15 do
    Assert.equal(arriveWalk[index], 16 - index, "the arriving pulse walks down one colour every two frames")
  end
end

-- The walk holds one white colour per pulse for two frames at a time, and the
-- depart scene's screen swap turns the main screen's link layer off: no pulse
-- shows after it, and none survives into the rest of the sequence.
function T.the_link_pulses_step_every_two_frames_and_drain()
  local state = newState()
  local previous = nil
  local heldFrames = 0
  local drainedAt = nil
  local latePulses = 0
  for tick = 1, 4000 do
    local snapshot = state:snapshot()
    local key = table.concat(snapshot.pulses, ",")
    if snapshot.phase == PokemonCareInterface.TRADE_PHASES.DEPART then
      if key == previous then
        heldFrames = heldFrames + 1
      else
        if previous ~= nil and key ~= "" then
          Assert.isTrue(heldFrames >= 1, "a pulse colour is held for more than one frame")
        end
        previous = key
        heldFrames = 0
      end
      if drainedAt == nil and key == "" and previous ~= nil then
        drainedAt = snapshot.frame
      end
    elseif drainedAt ~= nil and snapshot.phase ~= PokemonCareInterface.TRADE_PHASES.ARRIVE and #snapshot.pulses > 0 then
      -- The arrive scene creates its own pulses; between the depart drain and
      -- that scene nothing may carry a pulse.
      latePulses = latePulses + 1
    end
    if snapshot.done then
      break
    end
    state:updateFixed({})
  end
  Assert.notNil(drainedAt, "the depart scene drains its pulses")
  Assert.equal(heldFrames > 0, true, "the walk was still holding a colour when the scene ended")
  Assert.equal(latePulses, 0, "no pulse survives the depart scene")
end

-- Every scene opens and closes through the source's master-brightness fade
-- (BeginNormalPaletteFade): it starts from the colour the previous scene
-- faded to, settles at neutral, and ends fading toward its own colour, which
-- the next scene opens on.
function T.every_scene_fades_through_its_source_brightness()
  local state = newState()
  local first, last, neutral = {}, {}, {}
  for _ = 1, 4000 do
    local snapshot = state:snapshot()
    if snapshot.done then
      break
    end
    first[snapshot.phase] = first[snapshot.phase] or snapshot.masterBrightness
    last[snapshot.phase] = snapshot.masterBrightness
    if snapshot.masterBrightness == 0 then
      neutral[snapshot.phase] = true
    end
    state:updateFixed({})
  end
  local phases = PokemonCareInterface.TRADE_PHASES
  local expected = {
    { phase = phases.SEND, from = -16, to = -16 },
    { phase = phases.DEPART, from = -16, to = 16 },
    { phase = phases.RECEDE, from = 16, to = 16 },
    { phase = phases.EXCHANGE, from = 16, to = 16 },
    { phase = phases.APPROACH, from = 16, to = 16 },
    { phase = phases.ARRIVE, from = 16, to = -16 },
    { phase = phases.RECEIVE, from = -16, to = -16 },
  }
  for _, case in ipairs(expected) do
    Assert.equal(first[case.phase], case.from, case.phase .. " opens from its source fade colour")
    Assert.isTrue(neutral[case.phase] == true, case.phase .. " settles at neutral brightness")
    Assert.isTrue(
      last[case.phase] * case.to > 0 and math.abs(last[case.phase]) >= 12,
      case.phase .. " ends fading toward its own colour"
    )
  end
end

-- The send flash whitens the 3D layer (the picture with it), the burst hides
-- the picture, and the ball appears fully white and fades back to its colours;
-- the ball starts at the source's placement.
function T.the_send_flash_whitens_the_three_d_layer()
  local state = newState()
  local peak = 0
  local appeared = nil
  local settled = nil
  for _ = 1, 4000 do
    local snapshot = state:snapshot()
    if snapshot.phase ~= PokemonCareInterface.TRADE_PHASES.SEND then
      break
    end
    peak = math.max(peak, snapshot.bg0Brightness)
    if appeared == nil and snapshot.balloon ~= nil then
      appeared = snapshot
    end
    if appeared ~= nil and snapshot.bg0Brightness == 0 then
      settled = settled or snapshot
    end
    state:updateFixed({})
  end
  Assert.equal(peak, 16, "the flash reaches full white")
  local ball = assert(appeared, "the send scene shows its ball")
  Assert.equal(ball.bg0Brightness, 16, "the ball appears fully white")
  Assert.equal(ball.balloon.z, 115.5, "the ball starts at the source depth")
  Assert.equal(ball.balloon.rotY, 0xF000, "the ball starts at the source yaw")
  Assert.isTrue(ball.balloon.y > 20, "the ball starts above its bounce floor")
  Assert.equal(ball.bg0Priority, 1, "the send 3D layer sits behind the window, in front of the backdrop")
  Assert.notNil(settled, "the ball fades back to its own colours")
end

-- The scrolled backgrounds follow the source's per-screen offsets: the depart
-- map shows the DS link (offset 0) until the swap moves it to -256, the recede
-- map moves from 256 to 0 at its swap, and the approach map from 0 to 256.
function T.the_scene_backgrounds_follow_their_source_offsets()
  local state = newState()
  local offsets = {}
  for _ = 1, 4000 do
    local snapshot = state:snapshot()
    if snapshot.done then
      break
    end
    local seen = offsets[snapshot.phase] or {}
    offsets[snapshot.phase] = seen
    if seen[#seen] ~= snapshot.bgScrollY then
      seen[#seen + 1] = snapshot.bgScrollY
    end
    state:updateFixed({})
  end
  local phases = PokemonCareInterface.TRADE_PHASES
  Assert.equal(offsets[phases.DEPART][1], 0, "the depart map opens on the link")
  Assert.equal(offsets[phases.DEPART][2], -256, "the depart swap moves the map to -256")
  Assert.deepEqual(offsets[phases.RECEDE], { 256, 0 }, "the recede map moves to 0 at its swap")
  Assert.deepEqual(offsets[phases.APPROACH], { 0, 256 }, "the approach map moves to 256 at its swap")
  Assert.equal(offsets[phases.ARRIVE][1], -384, "the arrive map opens at -384")
  Assert.equal(offsets[phases.ARRIVE][#offsets[phases.ARRIVE]], 0, "the arrive map settles at 0")
end

-- The main engine drives the screen the source selects (GX_SetDispSelect) and
-- the sub engine shows the other half of the same map: the screen swaps hand
-- the ball's layer from one screen to the other while both maps stay
-- continuous, the link layer moves to the sub engine at the depart swap, the
-- exchange draws the sent picture on both screens, and the receive scene
-- leaves the sub planes off.
function T.the_two_screens_follow_the_source_display_selection()
  local state = newState()
  local screens = {}
  local subOffsets = {}
  local subLink = {}
  local subHidden = {}
  local exchangePair = nil
  for _ = 1, 4000 do
    local snapshot = state:snapshot()
    if snapshot.done then
      break
    end
    local phase = snapshot.phase
    local seen = screens[phase] or {}
    screens[phase] = seen
    if seen[#seen] ~= snapshot.mainScreen then
      seen[#seen + 1] = snapshot.mainScreen
    end
    local offsets = subOffsets[phase] or {}
    subOffsets[phase] = offsets
    if offsets[#offsets] ~= snapshot.sub.bgScrollY then
      offsets[#offsets + 1] = snapshot.sub.bgScrollY
    end
    subLink[phase] = subLink[phase] or snapshot.sub.linkVisible
    subHidden[phase] = subHidden[phase] or not snapshot.sub.visible
    if phase == PokemonCareInterface.TRADE_PHASES.EXCHANGE and exchangePair == nil then
      for _, picture in ipairs(snapshot.pictures) do
        if picture.subject == "outgoing" then
          exchangePair = { main = picture.y, sub = snapshot.sub.pictures[1].y }
        end
      end
    end
    state:updateFixed({})
  end
  local phases = PokemonCareInterface.TRADE_PHASES
  Assert.deepEqual(screens[phases.SEND], { "lower" }, "the send scene runs on the lower screen")
  Assert.deepEqual(screens[phases.DEPART], { "lower", "upper" }, "the depart swap lifts the main engine")
  Assert.deepEqual(screens[phases.RECEDE], { "lower", "upper" }, "the recede swap lifts the main engine")
  Assert.deepEqual(screens[phases.EXCHANGE], { "upper" }, "the exchange runs on the upper screen")
  Assert.deepEqual(screens[phases.APPROACH], { "upper", "lower" }, "the approach swap lowers the main engine")
  Assert.deepEqual(screens[phases.ARRIVE], { "upper" }, "the arrive scene runs on the upper screen")
  Assert.deepEqual(screens[phases.RECEIVE], { "upper" }, "the receive scene runs on the upper screen")
  Assert.equal(subOffsets[phases.DEPART][1], -256, "the depart sub map opens above the link")
  Assert.equal(subOffsets[phases.DEPART][2], 0, "the depart swap moves the sub map onto the link")
  Assert.isTrue(subOffsets[phases.DEPART][#subOffsets[phases.DEPART]] < -256, "the sub map scrolls with the main one")
  Assert.isTrue(subLink[phases.DEPART], "the depart swap shows the link layer on the sub screen")
  Assert.isFalse(subLink[phases.ARRIVE], "the arrive sub screen never shows the link layer")
  Assert.deepEqual(subOffsets[phases.RECEDE], { 0, 256 }, "the recede sub map moves to 256 at its swap")
  Assert.deepEqual(subOffsets[phases.APPROACH], { 256, 0 }, "the approach sub map moves to 0 at its swap")
  Assert.equal(subOffsets[phases.ARRIVE][1], -192, "the arrive sub map opens at -192")
  Assert.equal(subOffsets[phases.ARRIVE][#subOffsets[phases.ARRIVE]], 192, "the arrive sub map settles at 192")
  Assert.isTrue(subHidden[phases.RECEIVE], "the receive scene leaves the sub planes off")
  Assert.isFalse(subHidden[phases.SEND], "the send scene shows its sub backdrop")
  Assert.deepEqual(exchangePair, { main = 384, sub = 192 }, "the sub copy of the sent picture sits 192 pixels lower")
end

-- The exchange scene mirrors the received picture exactly when its species'
-- BASE_FLIP flag is clear (TradeSequence_LoadMonPicTilemap's 0x10B member).
function T.the_exchange_mirrors_the_received_picture_by_its_flip_flag()
  ---@param flip boolean
  ---@return table<string, boolean>
  local function exchangeMirrors(flip)
    local state = newState({
      incoming = {
        species = 95,
        form = 0,
        nickname = "Rocky",
        speciesKey = "ONIX",
        gender = "female",
        shiny = false,
        flip = flip,
      },
    })
    for _ = 1, 4000 do
      local snapshot = state:snapshot()
      if snapshot.phase == PokemonCareInterface.TRADE_PHASES.EXCHANGE then
        local mirrored = {}
        for _, picture in ipairs(snapshot.pictures) do
          mirrored[picture.subject] = picture.mirrored
        end
        return mirrored
      end
      state:updateFixed({})
    end
    error("the sequence reaches its exchange scene", 0)
  end
  Assert.deepEqual(exchangeMirrors(false), { incoming = true, outgoing = false }, "a clear flag mirrors")
  Assert.deepEqual(exchangeMirrors(true), { incoming = false, outgoing = false }, "a set flag keeps the picture")
end

function T.presentation_readiness_is_reported_not_awaited()
  local state = newState()
  Assert.isFalse(state:snapshot().presentationReady, "a headless sequence reports no presentation bundle")
  advance(state, 4000)
  Assert.isTrue(state:isDone(), "gameplay frames never wait for a renderer")
  state:setPresentationReady()
  Assert.isTrue(state:snapshot().presentationReady, "a committed bundle reports readiness")
end

function T.a_disposed_or_repeating_tick_never_restarts_the_scene()
  local state, audio = newState()
  advance(state, 4000)
  local played = #audio.played
  advance(state, 10)
  Assert.equal(#audio.played, played, "a finished sequence plays nothing more")
  Assert.equal(#audio.music, 1, "the finished sequence starts no second music")
  state:dispose()
  Assert.isTrue(state:isDone(), "disposal marks the scene finished")
  state:updateFixed({})
  Assert.equal(#audio.played, played, "a disposed scene advances nothing")
end

local ANGLE_UNIT = 2 * math.pi / 65536

---@param camera table snapshot camera
---@return number x
---@return number y
---@return number z
local function cameraEye(camera)
  local cosX = math.cos(camera.angleX * ANGLE_UNIT)
  return camera.target.x + math.sin(camera.angleY * ANGLE_UNIT) * camera.distance * cosX,
    camera.target.y - math.sin(camera.angleX * ANGLE_UNIT) * camera.distance,
    camera.target.z + math.cos(camera.angleY * ANGLE_UNIT) * camera.distance * cosX
end

-- The depart white-out waits for the ball to leave the orthographic frame,
-- every revealed streak enters from the top of its fall window, the recede
-- and approach flights place the ball before showing it, and the scene's
-- camera tilt keeps the camera where it is while its look-at target moves
-- (Camera_AdjustAngleTarget).
function T.the_flights_and_streaks_follow_their_source_framing()
  local state = newState()
  local halfHeight = math.tan(4004 * ANGLE_UNIT) * 300
  local whiteOutBalloonY = nil
  local streakEntries = {}
  local firstFlightY = {}
  local lastCamera = nil
  local tilts = 0
  for _ = 1, 4000 do
    local snapshot = state:snapshot()
    local phase = snapshot.phase
    if phase == PokemonCareInterface.TRADE_PHASES.DEPART then
      if whiteOutBalloonY == nil and snapshot.masterBrightness > 0 and snapshot.balloon ~= nil then
        whiteOutBalloonY = snapshot.balloon.y
      end
      for _, streak in ipairs(snapshot.streaks) do
        if streakEntries[streak.x] == nil then
          streakEntries[streak.x] = streak.headY
        end
      end
    end
    if phase == PokemonCareInterface.TRADE_PHASES.RECEDE or phase == PokemonCareInterface.TRADE_PHASES.APPROACH then
      local balloon = snapshot.balloon
      if balloon ~= nil then
        firstFlightY[phase] = firstFlightY[phase] or balloon.y
        local camera = snapshot.camera
        if lastCamera ~= nil and lastCamera.phase == phase and lastCamera.angleX ~= camera.angleX then
          tilts = tilts + 1
          local ex, ey, ez = cameraEye(camera)
          local lx, ly, lz = cameraEye(lastCamera)
          Assert.isTrue(
            math.abs(ex - lx) < 1e-6 and math.abs(ey - ly) < 1e-6 and math.abs(ez - lz) < 1e-6,
            "the camera tilt keeps the camera position"
          )
          Assert.isTrue(camera.target.y ~= lastCamera.target.y, "the camera tilt moves the look-at target")
        end
        lastCamera = {
          phase = phase,
          angleX = camera.angleX,
          angleY = camera.angleY,
          distance = camera.distance,
          target = camera.target,
        }
      end
    end
    if snapshot.done then
      break
    end
    state:updateFixed({})
  end
  Assert.notNil(whiteOutBalloonY, "the depart scene whites out with the ball still placed")
  Assert.isTrue(math.abs(assert(whiteOutBalloonY)) > halfHeight, "the white-out waits for the ball to leave the frame")
  local entered = 0
  for _, headY in pairs(streakEntries) do
    entered = entered + 1
    Assert.isTrue(headY < 5, "a revealed streak enters from the top of its fall window")
  end
  Assert.isTrue(entered > 1, "the fall reveals several streaks")
  -- The recede flight starts far below its camera, the approach far above.
  Assert.isTrue(
    firstFlightY[PokemonCareInterface.TRADE_PHASES.RECEDE] < -150,
    "the recede places the ball before it shows"
  )
  Assert.isTrue(
    firstFlightY[PokemonCareInterface.TRADE_PHASES.APPROACH] > 500,
    "the approach places the ball before it shows"
  )
  Assert.equal(tilts, 2, "the recede and approach each tilt the camera once while the ball flies")
end

-- The receive lines hold while the received fanfare still plays
-- (TradeSequenceReceive_WaitFramesAndFanfare).
function T.the_receive_lines_wait_for_the_fanfare()
  local audio = recordingAudio()
  local playing = true
  function audio:isFanfarePlaying()
    return playing
  end
  local state = NpcTradeState.new({ request = request(), audio = audio, animations = ANIMATIONS })
  local shownAt = nil
  for _ = 1, 4000 do
    state:updateFixed({})
    local snapshot = state:snapshot()
    if snapshot.phase == PokemonCareInterface.TRADE_PHASES.RECEIVE and snapshot.messageId == 2 then
      shownAt = shownAt or snapshot.frame
      if snapshot.frame - shownAt > 120 then
        break
      end
    end
  end
  Assert.notNil(shownAt, "the receive scene prints its received line")
  Assert.equal(state:snapshot().messageId, 2, "the received line holds while the fanfare plays")
  playing = false
  advance(state, 1)
  Assert.equal(state:snapshot().messageId, 3, "the next line prints once the fanfare ends")
end

return { tests = T }
