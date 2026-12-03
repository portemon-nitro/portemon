-- Frozen acceptance for complete capture presentation through the cue
-- player: the incoming arc, the staged opening, the ground bounce, the
-- source-table wobbles, and the success click/fade or the mode-1
-- breakout play the exact ball choreography facts (trajectory, cells,
-- offsets, rotation, sounds, completion joins, native wording) supplied
-- by the mechanics, never recomputed or inferred in the renderer. Native
-- mechanism: battle_command.c Task_GetPokemon with
-- battle_anim_ball.c capture states and the asm row tables; the
-- mechanics-owned throw/shake/outcome events
-- (libs/battle/src/gen4/Capture.lua execute) select the wobble rows.
-- Headless: kernel-shaped capture events drive the real cue player, a
-- real BattleBallParticles instance with staged stub sets, and the
-- recording sound sink; no dump capability is needed.

local Assert = require("tests.support.Assert")
local BattleBallParticles = require("game.hgss.src.battle.BattleBallParticles")
local BattleTimeline = require("game.hgss.tests.support.BattleTimelineFixture")

local T = {}
local TICK = 1 / 30

---@return table recording sound-intent sink
local function sink()
  local records = { played = {} }
  function records.sound(name)
    records.played[#records.played + 1] = name
  end
  return records
end

---@return table detached dynamic view with a live lead and a catchable foe
local function openingView()
  local function entry(combatant, own)
    return {
      combatant = combatant,
      participant = combatant,
      side = own and 1 or 2,
      controller = own and "player" or "wild",
      active = true,
      position = combatant,
      activation = combatant,
      hp = own and 52 or 20,
      maxHp = own and 52 or 57,
      species = "EEVEE",
      form = 0,
      name = own and "LEAD" or "FOE",
      level = own and 20 or 4,
      selector = own and "back" or "front",
      moves = own and { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } } or nil,
      experience = 8000,
    }
  end
  return {
    round = 1,
    status = "running",
    own = { entry(1, true) },
    foes = { entry(3, false) },
    participants = {},
  }
end

---@param sequence integer
---@return table kernel-shaped throw event naming its ball identity
local function throwEvent(sequence)
  return {
    sequence = sequence,
    kind = "throw",
    cause = { key = "CAPTURE" },
    audience = "public",
    actors = { { combatant = 1 } },
    targets = { { combatant = 3 } },
    payload = { user = 1, ball = "POKE_BALL", target = 3 },
    after = { hp = { [1] = 52, [3] = 20 } },
  }
end

---@param sequence integer
---@param index integer authoritative one-based shake ordinal
---@return table kernel-shaped shake event
local function shakeEvent(sequence, index)
  return {
    sequence = sequence,
    kind = "shake",
    cause = { key = "CAPTURE" },
    audience = "public",
    actors = { { combatant = 1 } },
    targets = { { combatant = 3 } },
    payload = { index = index },
    after = { hp = { [1] = 52, [3] = 20 } },
  }
end

---@return table kernel-shaped successful outcome event
local function caughtEvent()
  return {
    sequence = 5,
    kind = "caught",
    cause = { key = "CAPTURE" },
    audience = "public",
    actors = { { combatant = 1 } },
    targets = { { combatant = 3 } },
    payload = { shakes = 3 },
    after = { hp = { [1] = 52, [3] = 20 } },
  }
end

---@param id integer
---@return table delivery-shaped successful capture packet
local function caughtPacket(id)
  return {
    launchId = "capture-probe",
    packetId = id,
    events = { throwEvent(1), shakeEvent(2, 1), shakeEvent(3, 2), shakeEvent(4, 3), caughtEvent() },
    before = openingView(),
    after = openingView(),
    request = nil,
    result = nil,
  }
end

---@param timeline table cue player under test driving with staged ball art
local function stageBallArt(timeline)
  local function frames(ballKey)
    return {
      frames = {
        { drawableKey = "cell:" .. ballKey .. ":0", durationTicks = 2 },
        { drawableKey = "cell:" .. ballKey .. ":1", durationTicks = 2 },
        { drawableKey = "cell:" .. ballKey .. ":2", durationTicks = 2 },
      },
    }
  end
  timeline._ballOpening = frames
  timeline._ballThrow = frames
end

---@return table stub resolver with instantly retiring empty sets
local function particleResolver()
  local function set()
    return { emitters = {}, textures = {} }
  end
  local particles = { seal = set(), burst = set(), genericBurst = set(), clickEmitter = 0, burstStartTick = 3 }
  return {
    particles = function()
      return particles
    end,
    has = function()
      return true
    end,
    texture = function()
      return { name = "texture" }
    end,
  }
end

---@param timeline table cue player under driving
---@return table driven particle owner joined to the timeline
local function driveParticles(timeline)
  local owner = BattleBallParticles.new({ splRandomState = { state = 0 } })
  local res = particleResolver()
  timeline:setParticleIdleProbe(function()
    return owner:isIdle()
  end)
  return {
    owner = owner,
    step = function()
      owner:step(timeline:takeBallParticleStarts(), timeline:queuedParticleBalls(), res)
    end,
    failures = function()
      return owner:failures()
    end,
  }
end

---@param timeline table cue player under test driving
---@param driver table particle driver behind the joins
---@param budget integer maximum source ticks before giving up
local function drive(timeline, driver, budget)
  for _ = 1, budget do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
    if timeline:settled() then
      break
    end
  end
end

---@param timeline table cue player under driving
---@param driver table particle driver behind the joins
---@param ready fun(): boolean phase predicate under waiting
---@param budget integer maximum source ticks before giving up
---@return boolean true when the phase arrived in budget
local function waitFor(timeline, driver, ready, budget)
  for _ = 1, budget do
    if ready() then
      return true
    end
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
  end
  return ready()
end

---@param sounds table recorded sound intents
---@param symbol string awaited sound symbol
---@return boolean true when the symbol voiced
local function voiced(sounds, symbol)
  for _, cue in ipairs(sounds.played) do
    if type(cue) == "table" and cue.symbol == symbol then
      return true
    end
  end
  return false
end

---@param timeline table cue player under inspection
---@return table current ball sprite snapshot
local function ballOf(timeline)
  local presentation = timeline:openingPresentation()
  assert(presentation ~= nil and presentation.ballThrow ~= nil, "the capture actor publishes its ball")
  return presentation.ballThrow
end

---@param sounds table recorded sound intents
---@return string[] effect symbols in play order, cries excluded
local function symbols(sounds)
  local order = {}
  for _, cue in ipairs(sounds.played) do
    if type(cue) == "table" and cue.kind ~= "cry" then
      order[#order + 1] = cue.symbol
    end
  end
  return order
end

---@param battlers table displayed battler facts under inspection
---@param combatant integer
---@return table the displayed facts for one combatant
local function battler(battlers, combatant)
  for _, entry in ipairs(battlers) do
    if entry.combatant == combatant then
      return entry
    end
  end
  error("no displayed battler " .. tostring(combatant), 0)
end

function T.incoming_arc_lands_before_the_open()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(name)
      sounds.sound(name)
    end,
  })
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
  -- The arc starts off screen and lands at the foe before any open
  -- sound: the kind-15/16/17 flight precedes BOWA4.
  Assert.isTrue(
    waitFor(timeline, driver, function()
      return voiced(sounds, "SEQ_SE_DP_BOWA4")
    end, 3000),
    "the open voices after the arc"
  )
  local landed = ballOf(timeline)
  Assert.equal(landed.x, 192, "the arc lands at the foe x")
  Assert.equal(landed.y, 56, "the arc lands at the foe y")
  Assert.equal(landed.rotation, 0, "the finished arc resets its spin")
  local order = symbols(sounds)
  Assert.equal(order[1], "SEQ_SE_DP_NAGERU", "the throw voices first")
  Assert.equal(order[2], "SEQ_SE_DP_BOWA4", "the open voices second")
end

function T.open_runs_cells_burst_and_entry_barrier()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(name)
      sounds.sound(name)
    end,
  })
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
  -- The open voices BOWA4 and bursts at the landing: the foe stays
  -- outside the ball for the native 23 frames after the open starts.
  Assert.isTrue(
    waitFor(timeline, driver, function()
      return voiced(sounds, "SEQ_SE_DP_BOWA4")
    end, 3000),
    "the open voices at the arc end"
  )
  local foeOutTicks = 0
  for _ = 1, 120 do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
    foeOutTicks = foeOutTicks + 1
    if not battler(timeline:battlers(), 3).visible then
      break
    end
  end
  Assert.isTrue(battler(timeline:battlers(), 3).visible == false, "the target enters the ball")
  Assert.isTrue(foeOutTicks >= 23, "the target enters no earlier than 23 frames after the open starts")
  Assert.isTrue(#driver.owner:systems() == 0, "the opening burst retired before the fall")
end

function T.open_joins_burst_retirement_before_entry_and_flash()
  -- The 23-frame entry counter runs independently of the open burst:
  -- the target starts shrinking at 23 while the ball still holds its
  -- frame-2 cell; frame 0 restores on the burst retirement edge itself,
  -- and the flash waits for the later of the shrink and the burst.
  -- Varying the burst on both sides of 23 proves the independence.
  local function runWithBurstHold(holdAfterOpen)
    local sounds = sink()
    local timeline = BattleTimeline.new({
      sound = function(name)
        sounds.sound(name)
      end,
    })
    stageBallArt(timeline)
    timeline:reset(openingView())
    local driver = driveParticles(timeline)
    -- Controlled burst lifetime measured from the opening edge: false
    -- through the staged burst, true once it retires.
    local ticks = 0
    local openSeenAt = nil
    timeline:setParticleIdleProbe(function()
      if openSeenAt == nil then
        return false
      end
      return (ticks - openSeenAt) >= holdAfterOpen
    end)
    Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
    local openStart = nil
    local shrinkStart = nil
    local closeTick = nil
    local flashStart = nil
    local sawOpenCell = false
    for _ = 1, 3000 do
      timeline:update(TICK, function(_)
        return true
      end)
      driver.step()
      ticks = ticks + 1
      local ball = nil
      local ok, presentation = pcall(function()
        return timeline:openingPresentation()
      end)
      if ok and type(presentation) == "table" then
        ball = presentation.ballThrow
      end
      if openStart == nil then
        -- The capture open starts when the arc lands (native BOWA4):
        -- the throw ball was already visible through its flight, so only
        -- the open sound marks the 23-frame entry counter start.
        if voiced(sounds, "SEQ_SE_DP_BOWA4") then
          openStart = ticks
          openSeenAt = ticks
        end
      else
        if type(ball) == "table" and ball.drawableKey == "cell:POKE_BALL:2" then
          sawOpenCell = true
        end
        -- The close edge is independent of the shrink edge: once the
        -- open cell showed, the first frame-0 is the retirement.
        if sawOpenCell and closeTick == nil and type(ball) == "table" and ball.drawableKey == "cell:POKE_BALL:0" then
          closeTick = ticks
        end
        if shrinkStart == nil then
          for _, entry in ipairs(timeline:battlers()) do
            if entry.combatant == 3 and entry.affineMode == true then
              shrinkStart = ticks
              break
            end
          end
        end
        if shrinkStart ~= nil and flashStart == nil and type(ball) == "table" and ball.paletteFlash ~= nil then
          flashStart = ticks
          if closeTick ~= nil then
            break
          end
        end
        if shrinkStart ~= nil and closeTick ~= nil and flashStart ~= nil then
          break
        end
      end
      if shrinkStart ~= nil and closeTick ~= nil and flashStart ~= nil then
        break
      end
      if timeline:settled() then
        break
      end
    end
    Assert.notNil(openStart, "the open starts its ball")
    Assert.notNil(shrinkStart, "the entry shrink starts after the open")
    Assert.notNil(closeTick, "the ball closes on the burst retirement edge")
    Assert.notNil(flashStart, "the flash starts after the join")
    assert(
      openStart ~= nil and shrinkStart ~= nil and closeTick ~= nil and flashStart ~= nil,
      "the open/entry/close/flash edges exist"
    )
    -- Entry is independent of the burst lifetime: both cases shrink at
    -- 23 past the open (allow the dispatch/update boundary).
    local openToShrink = shrinkStart - openStart
    Assert.isTrue(
      openToShrink >= 23,
      "the entry starts at 23 frames after the open (got " .. tostring(openToShrink) .. ")"
    )
    Assert.isTrue(
      openToShrink <= 26,
      "the entry joins promptly at 23 without waiting for the burst (got " .. tostring(openToShrink) .. ")"
    )
    Assert.isTrue(sawOpenCell, "the open holds its frame-2 cell through the burst")
    -- Frame 0 appears on the burst edge itself, not deferred to flash.
    local openToClose = closeTick - openStart
    if holdAfterOpen <= 23 then
      Assert.isTrue(
        openToClose <= openToShrink,
        "a short burst already closed before entry (hold="
          .. tostring(holdAfterOpen)
          .. " close="
          .. tostring(openToClose)
          .. ")"
      )
    else
      Assert.isTrue(
        openToClose >= holdAfterOpen,
        "a long burst closes no earlier than its retirement (hold="
          .. tostring(holdAfterOpen)
          .. " close="
          .. tostring(openToClose)
          .. ")"
      )
      Assert.isTrue(
        openToClose <= holdAfterOpen + 3,
        "the close joins promptly on the retirement edge (hold="
          .. tostring(holdAfterOpen)
          .. " close="
          .. tostring(openToClose)
          .. ")"
      )
      Assert.isTrue(closeTick > shrinkStart, "the long burst still holds frame 2 while the target already shrinks")
    end
    -- The flash waits for the later of the shrink and the burst.
    Assert.isTrue(flashStart > shrinkStart, "the flash waits for the entry shrink")
    Assert.isTrue(flashStart >= closeTick, "the flash waits for the burst retirement")
    return { shrinkDelta = openToShrink, flashDelta = flashStart - openStart }
  end
  local short = runWithBurstHold(5)
  local long = runWithBurstHold(60)
  Assert.equal(short.shrinkDelta, long.shrinkDelta, "entry timing is independent of the burst lifetime")
  Assert.isTrue(long.flashDelta > short.flashDelta, "a longer burst delays the flash, not the entry")
end

function T.bounce_runs_source_rows_and_returns()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(name)
      sounds.sound(name)
    end,
  })
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
  -- From the entry anchor the burst join guard (2), the yellow flash
  -- (peak 12 step 3: 4 up + 4 down = 8) and the drop (11) precede the
  -- 21-tick bounce at the resting spot.
  Assert.isTrue(
    waitFor(timeline, driver, function()
      return not battler(timeline:battlers(), 3).visible
    end, 3000),
    "the target enters the ball"
  )
  for _ = 1, 2 + 8 + 11 do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
  end
  local rest = ballOf(timeline)
  Assert.equal(rest.x, 192, "the bounce plays at the resting x")
  local restY = rest.y
  local lowest = restY
  local before = #sounds.played
  for _ = 1, 21 do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
    local at = ballOf(timeline)
    lowest = math.min(lowest, at.y)
  end
  local settledBall = ballOf(timeline)
  Assert.equal(settledBall.y, restY, "the applied bounce rows sum back to the resting spot")
  Assert.isTrue(lowest < restY, "the bounce leaves the resting height")
  Assert.equal(settledBall.rotation, 0, "the bounce resets rotation")
  -- The sentinel row still applies its forced frame 0 before ending.
  Assert.equal(settledBall.drawableKey, "cell:POKE_BALL:0", "the bounce settles on the closed opening cell")
  local bounces = 0
  for index = before + 1, #sounds.played do
    local cue = sounds.played[index]
    if type(cue) == "table" and cue.symbol ~= nil and cue.symbol:match("^SEQ_SE_DP_KON") then
      bounces = bounces + 1
    end
  end
  Assert.equal(bounces, 5, "the bounce voices its five source sounds")
end

function T.shakes_run_source_rows_with_rotation_reset()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(name)
      sounds.sound(name)
    end,
  })
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
  -- Reach the first wobble from the entry anchor: join guard (2),
  -- flash (8), drop (11), and the 21-tick bounce.
  Assert.isTrue(
    waitFor(timeline, driver, function()
      return not battler(timeline:battlers(), 3).visible
    end, 3000),
    "the target enters the ball"
  )
  for _ = 1, 2 + 8 + 11 + 21 do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
  end
  -- Each row runs its 14-tick lead plus its applied updates plus one
  -- with exactly one BOWA, returns to rest, and resets its rotation;
  -- the command holds 12 ticks after every completed wobble. The wobble
  -- visibly leaves the resting x mid-row: the renderer samples the same
  -- published ball, so a static ball here means no shake on screen.
  for row, length in ipairs({ 21, 21, 26 }) do
    local before = #symbols(sounds)
    local lowest, highest = 192, 192
    for _ = 1, length do
      timeline:update(TICK, function(_)
        return true
      end)
      driver.step()
      local at = ballOf(timeline)
      lowest = math.min(lowest, at.x)
      highest = math.max(highest, at.x)
    end
    Assert.isTrue(lowest < 192 or highest > 192, "wobble " .. row .. " visibly leaves the resting x")
    local at = ballOf(timeline)
    Assert.equal(at.x, 192, "wobble " .. row .. " returns to the resting x")
    Assert.equal(at.rotation, 0, "wobble " .. row .. " resets its rotation")
    local bowas = 0
    for index = before + 1, #symbols(sounds) do
      if symbols(sounds)[index] == "SEQ_SE_DP_BOWA" then
        bowas = bowas + 1
      end
    end
    Assert.equal(bowas, 1, "wobble " .. row .. " voices exactly one shake sound")
    for _ = 1, 12 do
      timeline:update(TICK, function(_)
        return true
      end)
      driver.step()
    end
  end
end

function T.success_plays_click_fade_lifecycle()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(name)
      sounds.sound(name)
    end,
  })
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
  -- From the entry onward the ball stays on its opening animation
  -- (native anim 1): the shakes, click, restore, and fade never swap
  -- back to a throw cell.
  local entered = false
  for _ = 1, 3000 do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
    entered = entered or not battler(timeline:battlers(), 3).visible
    local ball = entered and ballOf(timeline) or nil
    if ball ~= nil and ball.visible then
      Assert.isTrue(
        ball.drawableKey:match("^cell:POKE_BALL:%d$") ~= nil,
        "the captured ball draws an opening cell, not " .. tostring(ball.drawableKey)
      )
    end
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(timeline:settled(), "the full capture sequence drains")
  local order = symbols(sounds)
  local getting, fanfare = nil, nil
  for index, symbol in ipairs(order) do
    if symbol == "SEQ_SE_DP_GETTING" and getting == nil then
      getting = index
    end
    if symbol == "SEQ_ME_POKEGET" and fanfare == nil then
      fanfare = index
    end
  end
  Assert.isTrue(getting ~= nil, "the click voices its getting sound")
  Assert.isTrue(fanfare ~= nil, "the catch voices its jingle")
  Assert.isTrue(getting < fanfare, "Gotcha voices only after the click retires")
  local endBall = ballOf(timeline)
  Assert.isFalse(endBall.visible, "the caught ball fades from the field")
  Assert.isFalse(battler(timeline:battlers(), 3).visible, "the caught target stays inside the ball")
  Assert.isTrue(battler(timeline:battlers(), 1).visible, "the thrower stays displayed")
end

function T.capture_choreography_emits_its_ordered_audio_intents()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(name)
      sounds.sound(name)
    end,
  })
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
  drive(timeline, driver, 3000)
  Assert.deepEqual(symbols(sounds), {
    "SEQ_SE_DP_NAGERU",
    "SEQ_SE_DP_BOWA4",
    "SEQ_SE_DP_KON",
    "SEQ_SE_DP_KON",
    "SEQ_SE_DP_KON2",
    "SEQ_SE_DP_KON3",
    "SEQ_SE_DP_KON4",
    "SEQ_SE_DP_BOWA",
    "SEQ_SE_DP_BOWA",
    "SEQ_SE_DP_BOWA",
    "SEQ_SE_DP_GETTING",
    "SEQ_ME_POKEGET",
  }, "throw, open, ground bounces, one wobble per shake, click, then the jingle")
end

function T.capture_effect_join_holds_until_retirement()
  local timeline = BattleTimeline.new({})
  stageBallArt(timeline)
  timeline:reset(openingView())
  -- A particle owner that never retires holds the capture at its
  -- joins: no Gotcha, no fade, no settle.
  local stuck = BattleBallParticles.new({ splRandomState = { state = 0 } })
  local res = particleResolver()
  timeline:setParticleIdleProbe(function()
    return false
  end)
  Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
  for _ = 1, 1500 do
    timeline:update(TICK, function(_)
      return true
    end)
    stuck:step(timeline:takeBallParticleStarts(), timeline:queuedParticleBalls(), res)
    if timeline:settled() then
      break
    end
  end
  Assert.isFalse(timeline:settled(), "a running effect never reports successful completion")
  Assert.isTrue(#stuck:failures() == 0, "a running effect is not a staging failure")
end

function T.missing_required_effects_fail_instead_of_vanishing()
  local timeline = BattleTimeline.new({})
  stageBallArt(timeline)
  timeline:reset(openingView())
  -- A resolver that never stages the ball records the required bursts
  -- as staging failures instead of completing the capture silently.
  local owner = BattleBallParticles.new({ splRandomState = { state = 0 } })
  local res = particleResolver()
  res.particles = function()
    return nil
  end
  timeline:setParticleIdleProbe(function()
    return owner:isIdle()
  end)
  Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
  for _ = 1, 1500 do
    timeline:update(TICK, function(_)
      return true
    end)
    owner:step(timeline:takeBallParticleStarts(), timeline:queuedParticleBalls(), res)
    if timeline:settled() then
      break
    end
  end
  local failed = owner:failures()
  Assert.isTrue(#failed >= 1, "the missing required effects are recorded")
  Assert.equal(failed[1].reason, "missing-particles", "the failure names its staging loss")
end

function T.breakout_runs_mode1_without_generic_burst()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(name)
      sounds.sound(name)
    end,
  })
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  local seenEffects = {}
  local rawStep = driver.owner.step
  function driver.owner:step(starts, queued, res)
    for _, start in ipairs(starts) do
      seenEffects[#seenEffects + 1] = start.effect
    end
    return rawStep(self, starts, queued, res)
  end
  local packet = {
    launchId = "capture-breakout-probe",
    packetId = 1,
    events = {
      throwEvent(1),
      shakeEvent(2, 1),
      {
        sequence = 3,
        kind = "broke_free",
        cause = { key = "CAPTURE" },
        audience = "public",
        actors = { { combatant = 1 } },
        targets = { { combatant = 3 } },
        payload = { shakes = 1 },
        after = { hp = { [1] = 52, [3] = 20 } },
      },
    },
    before = openingView(),
    after = openingView(),
    request = nil,
    result = nil,
  }
  Assert.isTrue(
    timeline:present(packet, { [3] = "Oh no! It broke free!" }),
    "the breakout retry carrying its selected source text is accepted"
  )
  drive(timeline, driver, 3000)
  Assert.isTrue(timeline:settled(), "the breakout sequence drains")
  Assert.isTrue(battler(timeline:battlers(), 3).visible, "the breakout reveals its target")
  Assert.isFalse(ballOf(timeline).visible, "the breakout retires its ball")
  for _, effect in ipairs(seenEffects) do
    Assert.isTrue(effect ~= "generic-burst", "ordinary breakout never plays the mode-5 generic burst")
  end
  local sawSeal = false
  for _, effect in ipairs(seenEffects) do
    if effect == "seal" then
      sawSeal = true
    end
  end
  Assert.isTrue(sawSeal, "the breakout starts the attempted-ball seal")
  local order = symbols(sounds)
  local open = nil
  for index, symbol in ipairs(order) do
    if symbol == "SEQ_SE_DP_BOWA2" and open == nil then
      open = index
    end
  end
  Assert.isTrue(open ~= nil, "the breakout voices the send-out ball sound")
end

function T.breakout_outcome_requires_its_selected_source_text()
  local timeline = BattleTimeline.new({})
  local packet = {
    launchId = "capture-breakout-probe",
    packetId = 1,
    events = {
      {
        sequence = 7,
        kind = "broke_free",
        cause = { key = "CAPTURE" },
        audience = "public",
        payload = { shakes = 1 },
        after = { hp = { [1] = 52, [3] = 20 } },
      },
    },
    before = openingView(),
    after = openingView(),
    request = nil,
    result = nil,
  }
  Assert.isFalse(
    pcall(function()
      timeline:present(packet)
    end),
    "a breakout without its selected source wording is rejected"
  )
  Assert.isTrue(
    timeline:present(packet, { [7] = "Oh no! It broke free!" }),
    "the retry carrying its selected wording is accepted"
  )
end

function T.blocked_throws_still_deflect_off_trainer_targets()
  local sounds = sink()
  local timeline = BattleTimeline.new({
    sound = function(name)
      sounds.sound(name)
    end,
  })
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  local packet = {
    launchId = "capture-blocked-probe",
    packetId = 1,
    events = {
      {
        sequence = 1,
        kind = "throw",
        cause = { key = "CAPTURE" },
        audience = "public",
        actors = { { combatant = 1 } },
        targets = { { combatant = 3 } },
        payload = { user = 1, ball = "POKE_BALL", target = 3, blocked = true },
        after = { hp = { [1] = 52, [3] = 20 } },
      },
    },
    before = openingView(),
    after = openingView(),
    request = nil,
    result = nil,
  }
  Assert.isTrue(timeline:present(packet), "the blocked throw is accepted")
  drive(timeline, driver, 3000)
  Assert.isTrue(timeline:settled(), "the deflection drains")
  Assert.deepEqual(symbols(sounds), {
    "SEQ_SE_DP_NAGERU",
    "SEQ_SE_DP_KON",
  }, "the deflection arcs, bounces off, and voices its sound")
  Assert.isTrue(battler(timeline:battlers(), 3).visible, "the defended target stays out")
end

function T.flash_uses_native_colors_and_steps()
  -- Native waits give step abs(wait)+2: yellow wait -1 -> 3,
  -- black wait -5 -> 7. A hardcoded step of 2 or a hardcoded white
  -- target must fail this test.
  local timeline = BattleTimeline.new({})
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
  Assert.isTrue(
    waitFor(timeline, driver, function()
      local ok, ball = pcall(ballOf, timeline)
      return ok and ball.paletteFlash ~= nil and ball.paletteFlashColor ~= nil
    end, 3000),
    "the open flash publishes its color"
  )
  local ball = ballOf(timeline)
  Assert.deepEqual(ball.paletteFlashColor, { 1, 27 / 31, 0 }, "the open flash carries yellow RGB(31,27,0), not white")
  Assert.isTrue(ball.paletteFlash % 3 == 0, "the yellow coefficient advances by threes")
  Assert.isTrue(ball.paletteFlash <= 12, "the yellow coefficient peaks at native 12")
end

function T.flash_traces_yellow_black_restoration_and_final_hold()
  -- CaptureStateFlash yellows the closed ball 0 -> 12 -> 0 before the
  -- drop; the click darkens toward black 0 -> 10, holds, and restores
  -- 10 -> 0 after the Gotcha print; the fade then runs translucent
  -- 16 -> 0 and CHECK_MON_DATA counts 30 frames once the full fade
  -- (including palette restoration) finishes. The initial published
  -- sample and the completion wait are source edges, not an
  -- elapsed*step aggregate.
  local timeline = BattleTimeline.new({})
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
  -- The flash starts from zero: the closed ball carries no palette
  -- flash before the yellow ramp (zero publishes as nil, distinct from
  -- a missing ball).
  Assert.isTrue(
    waitFor(timeline, driver, function()
      local ok, ball = pcall(ballOf, timeline)
      return ok and ball.visible == true and ball.paletteFlash == nil
    end, 3000),
    "the closed ball starts with no palette flash"
  )
  local yellow = {}
  local sawYellow = false
  for _ = 1, 3000 do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
    local ok, ball = pcall(ballOf, timeline)
    if
      ok
      and type(ball.paletteFlashColor) == "table"
      and ball.paletteFlashColor[1] == 1
      and ball.paletteFlashColor[2] == 27 / 31
    then
      sawYellow = true
      if type(ball.paletteFlash) == "number" then
        yellow[#yellow + 1] = ball.paletteFlash
      end
    elseif sawYellow then
      break
    end
    if timeline:settled() then
      break
    end
  end
  Assert.deepEqual(
    yellow,
    { 3, 6, 9, 12, 9, 6, 3 },
    "the yellow flash samples 0 -> 12 -> 0 by threes with an initial applied step"
  )
  -- Structural source properties behind that sequence, not just its
  -- literals: peak 12, step 3, symmetric ramp, terminal zero as nil.
  Assert.equal(yellow[1], 3, "the yellow ramp applies its first step at once")
  Assert.equal(yellow[4], 12, "the yellow ramp peaks at native 12")
  for index = 2, #yellow do
    Assert.isTrue(math.abs(yellow[index] - yellow[index - 1]) == 3, "the yellow ramp steps by threes")
  end
  local clickPeak = nil
  for _ = 1, 3000 do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
    local ok, ball = pcall(ballOf, timeline)
    if ok and type(ball.paletteFlashColor) == "table" and ball.paletteFlashColor[1] == 0 then
      if type(ball.paletteFlash) == "number" then
        if clickPeak == nil or ball.paletteFlash > clickPeak then
          clickPeak = ball.paletteFlash
        end
      end
      if clickPeak == 10 then
        break
      end
    end
    if timeline:settled() then
      break
    end
  end
  Assert.equal(clickPeak, 10, "the black click peaks at native 10")
  -- The click holds at 10 through the Gotcha print; the reverse then
  -- returns 10 -> 0 (first sampled 3, then cleared) before the fade
  -- owns the register. The cleared black edge reads as no palette
  -- flash while the ball is still opaque, distinct from the
  -- translucent fade that follows.
  local restored = false
  for _ = 1, 3000 do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
    local ok, ball = pcall(ballOf, timeline)
    if ok and ball.oamMode == "translucent" then
      break
    end
    if ok and ball.paletteFlash == nil then
      restored = true
      break
    end
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(restored, "the black click restores to zero before the fade")
  Assert.isTrue(
    waitFor(timeline, driver, function()
      local ok, ball = pcall(ballOf, timeline)
      return ok and ball.oamMode == "translucent" and ball.fadeAlpha == 8
    end, 3000),
    "the fade runs through its 8/8 midpoint"
  )
  local hideTick = nil
  local ticks = 0
  for _ = 1, 3000 do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
    ticks = ticks + 1
    local ok, ball = pcall(ballOf, timeline)
    if ok and ball.visible ~= true then
      hideTick = ticks
      break
    end
    if timeline:settled() then
      break
    end
  end
  Assert.notNil(hideTick, "the caught ball fades from the field")
  local settledIn = nil
  for _ = 1, 3000 do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
    ticks = ticks + 1
    if timeline:settled() then
      settledIn = ticks
      break
    end
  end
  Assert.notNil(settledIn, "the capture sequence drains")
  local held = (settledIn or 0) - (hideTick or 0)
  Assert.isTrue(held >= 30, "CHECK_MON_DATA counts 30 frames after the full fade")
end

function T.bounce_forces_cells_by_index_not_elapsed_time()
  -- The staged opening cells each last 2 ticks, so the first bounce
  -- row (forced frame 1) must show the second cell. Elapsed-time
  -- sampling at tick 2 would still show the first cell, confusing the
  -- forced frame domain with the authored duration domain.
  local timeline = BattleTimeline.new({})
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
  Assert.isTrue(
    waitFor(timeline, driver, function()
      return not battler(timeline:battlers(), 3).visible
    end, 3000),
    "the target enters the ball"
  )
  for _ = 1, 2 + 8 + 11 do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
  end
  timeline:update(TICK, function(_)
    return true
  end)
  driver.step()
  local ball = ballOf(timeline)
  Assert.equal(ball.drawableKey, "cell:POKE_BALL:1", "the first bounce row forces frame 1")
end

function T.fade_publishes_translucent_alpha_not_a_hide_timer()
  local timeline = BattleTimeline.new({})
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
  Assert.isTrue(
    waitFor(timeline, driver, function()
      local ok, ball = pcall(ballOf, timeline)
      return ok and ball.fadeAlpha ~= nil
    end, 3000),
    "the successful catch publishes its fade coefficients"
  )
  local ball = ballOf(timeline)
  Assert.equal(ball.oamMode, "translucent", "the fade runs as a translucent OBJ")
  Assert.isTrue(ball.fadeAlpha >= 0 and ball.fadeAlpha <= 16, "the fade coefficient runs native 16..0")
  Assert.equal(ball.fadeBeta, 16 - ball.fadeAlpha, "the background coefficient complements the foreground to 16")
end

function T.absorb_shrinks_affine_before_hiding()
  -- The production battle screen always stages the attempted-ball fade
  -- color: supplying it here forces the capture-absorb branch instead
  -- of the ordinary recall poof that a missing color would select.
  local timeline = BattleTimeline.new({
    ballFadeColor = function(_)
      return 21
    end,
    faintAppearance = function(_)
      return { height = 32, shadowHeight = 0 }
    end,
  })
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
  -- Trace every shrink update: the absorb tints exactly one unit per
  -- update toward the attempted ball (-32 affine per step) and moves Y
  -- upward by one pixel per update while source height remains.
  local trace = {}
  for _ = 1, 3000 do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
    local entry = battler(timeline:battlers(), 3)
    if entry.affineMode == true and entry.affineWidth ~= nil then
      trace[#trace + 1] = {
        intensity = entry.paletteFade ~= nil and entry.paletteFade.intensity or nil,
        affine = entry.affineWidth,
        yOffset = entry.pictureYOffset,
        shadow = entry.shadowAffine,
        color = entry.paletteFade ~= nil and entry.paletteFade.targetColor or nil,
      }
    end
    if not entry.visible then
      break
    end
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(#trace >= 7, "the absorb publishes each shrink step before vanishing (got " .. tostring(#trace) .. ")")
  for step, sample in ipairs(trace) do
    if step <= 8 then
      Assert.equal(sample.intensity, step, "the absorb tints one unit per update at step " .. tostring(step))
      Assert.equal(sample.color, 21, "the absorb uses the attempted-ball color at step " .. tostring(step))
      Assert.equal(sample.affine, 0x100 - 0x20 * step, "the absorb shrinks -32 per update at step " .. tostring(step))
      Assert.isTrue(sample.shadow == true, "the absorb keeps shadow affine on at step " .. tostring(step))
      -- Base offset 0 minus one pixel per consumed source-height unit.
      Assert.equal(sample.yOffset, -step, "the absorb displaces one pixel per update at step " .. tostring(step))
    end
  end
  Assert.isTrue(
    waitFor(timeline, driver, function()
      return not battler(timeline:battlers(), 3).visible
    end, 3000),
    "the target hides after its shrink"
  )
  -- The retired absorb restores the base offset and clears the transient
  -- pose so the breakout reveal starts clean.
  local hidden = battler(timeline:battlers(), 3)
  Assert.isTrue(hidden.affineMode == nil, "the retired absorb clears affine")
  Assert.isTrue(hidden.shadowAffine == nil, "the retired absorb clears shadow affine")
  Assert.isTrue(
    hidden.pictureYOffset == 0 or hidden.pictureYOffset == nil,
    "the retired absorb restores the base offset"
  )
end

function T.absorb_zero_height_never_displaces()
  -- Zero-height targets still tint and shrink through affine but never
  -- consume source height, so the picture never displaces.
  local timeline = BattleTimeline.new({
    ballFadeColor = function(_)
      return 21
    end,
    faintAppearance = function(_)
      return { height = 0, shadowHeight = 0 }
    end,
  })
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  Assert.isTrue(timeline:present(caughtPacket(1)), "the capture packet is accepted")
  local displaced = false
  local shrank = false
  for _ = 1, 3000 do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
    local entry = battler(timeline:battlers(), 3)
    if entry.affineMode == true and entry.affineWidth ~= nil and entry.affineWidth < 0x100 then
      shrank = true
      if entry.pictureYOffset ~= nil and entry.pictureYOffset ~= 0 then
        displaced = true
      end
    end
    if not entry.visible then
      break
    end
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(shrank, "the zero-height absorb still shrinks through affine")
  Assert.isFalse(displaced, "the zero-height absorb never displaces")
end

function T.breakout_runs_concurrent_old_and_new_ball_actors()
  -- Native BREAK_OUT keeps the old capture ball two frames while the
  -- fresh send-out actor already ticks at its own spot; the seal and
  -- the zero-affine tinted growth join at the same opened+seal-ready
  -- edge while the new ball advances to its own completion.
  local timeline = BattleTimeline.new({
    ballFadeColor = function(_)
      return 21
    end,
    faintAppearance = function(_)
      return { height = 32, shadowHeight = 0 }
    end,
  })
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  local packet = {
    launchId = "capture-breakout-probe",
    packetId = 1,
    events = {
      throwEvent(1),
      shakeEvent(2, 1),
      {
        sequence = 3,
        kind = "broke_free",
        cause = { key = "CAPTURE" },
        audience = "public",
        actors = { { combatant = 1 } },
        targets = { { combatant = 3 } },
        payload = { shakes = 1 },
        after = { hp = { [1] = 52, [3] = 20 } },
      },
    },
    before = openingView(),
    after = openingView(),
    request = nil,
    result = nil,
  }
  Assert.isTrue(
    timeline:present(packet, { [3] = "Oh no! It broke free!" }),
    "the breakout retry carrying its selected source text is accepted"
  )
  -- Drive until the breakout-open cue publishes the resting-ball
  -- cleanup actor alongside the fresh send-out actor. The two clocks
  -- run independently from the same edge: the old actor clears after
  -- two frames while the fresh actor ticks its own arc and open.
  local sawOverlap = false
  local sawOldRetired = false
  local sawSealWithGrowth = false
  local overlapElapsed = nil
  local retiredElapsed = nil
  local ticks = 0
  for _ = 1, 3000 do
    timeline:update(TICK, function(_)
      return true
    end)
    driver.step()
    ticks = ticks + 1
    local presentation = timeline:openingPresentation()
    if type(presentation) == "table" then
      local fresh = presentation.ballThrow
      local old = presentation.ballThrowOld
      if type(fresh) == "table" and fresh.visible == true and type(old) == "table" and old.visible == true then
        sawOverlap = true
        if overlapElapsed == nil then
          overlapElapsed = ticks
        end
        Assert.isTrue(fresh.selector ~= nil, "the fresh actor names its attempted ball")
        Assert.isTrue(old.x ~= nil and fresh.x ~= nil, "both actors carry positions during overlap")
        -- The resting actor never left its opening animation (anim 1),
        -- so the cleanup keeps its closed opening cell.
        Assert.equal(old.drawableKey, "cell:POKE_BALL:0", "the old actor keeps its closed opening cell")
      end
      -- Retirement clears the old actor instead of retaining an
      -- invisible record: nil or hidden both read as retired.
      if sawOverlap and (old == nil or (type(old) == "table" and old.visible ~= true)) then
        if retiredElapsed == nil then
          retiredElapsed = ticks
        end
        sawOldRetired = true
      end
      if sawOldRetired and type(fresh) == "table" and fresh.visible == true then
        for _, entry in ipairs(timeline:battlers()) do
          if entry.combatant == 3 and entry.visible == true and entry.affineMode == true then
            if entry.affineWidth == 0 and entry.paletteFade ~= nil then
              sawSealWithGrowth = true
            end
          end
        end
      end
    end
    if sawOverlap and sawOldRetired and sawSealWithGrowth then
      break
    end
    if timeline:settled() then
      break
    end
  end
  Assert.isTrue(sawOverlap, "the old ball stays up while the fresh send-out actor ticks")
  Assert.isTrue(sawOldRetired, "the old actor retires after two frames while the fresh actor continues")
  Assert.isTrue(sawSealWithGrowth, "the seal edge joins the zero-affine tinted growth")
  assert(overlapElapsed ~= nil and retiredElapsed ~= nil, "the overlap and retirement edges exist")
  Assert.isTrue(
    retiredElapsed - overlapElapsed <= 3,
    "the old cleanup retires after two frames without delaying the fresh clock"
  )
  -- The single breakout occurrence owns the animation-start edge: the
  -- species animation and cry schedule when growth reaches full scale
  -- during the open cue, not only when the queued reveal tail becomes
  -- active. Track the full-scale edge, the first cell restart, and the
  -- affine progression to prove no late reset or jump.
  do
    local probe = BattleTimeline.new({
      ballFadeColor = function(_)
        return 21
      end,
      faintAppearance = function(_)
        return { height = 32, shadowHeight = 0 }
      end,
      motionFacts = function(_, _)
        return { totalTicks = 6, cryDelay = 8 }
      end,
    })
    stageBallArt(probe)
    -- Keep the staged opening cells distinct for the recall-style
    -- progression check; stageBallArt already installs them.
    probe:reset(openingView())
    local probeDriver = driveParticles(probe)
    local probePacket = {
      launchId = "capture-breakout-probe",
      packetId = 1,
      events = {
        throwEvent(1),
        shakeEvent(2, 1),
        {
          sequence = 3,
          kind = "broke_free",
          cause = { key = "CAPTURE" },
          audience = "public",
          actors = { { combatant = 1 } },
          targets = { { combatant = 3 } },
          payload = { shakes = 1 },
          after = { hp = { [1] = 52, [3] = 20 } },
        },
      },
      before = openingView(),
      after = openingView(),
      request = nil,
      result = nil,
    }
    Assert.isTrue(
      probe:present(probePacket, { [3] = "Oh no! It broke free!" }),
      "the animation probe accepts the breakout"
    )
    -- Full scale is the growth edge where affine clears (0xE0 -> full)
    -- and the occurrence owns the animation start. The animation must
    -- start while the breakout ball is still visible, not only when
    -- the queued reveal tail becomes active.
    local animStartTick, ballHideTick, reachedGrowing, reachedFull = nil, nil, false, false
    local sawShrinkAfterFull = false
    local sawBallVisible = false
    local baseAnimSeq = nil
    for _, entry in ipairs(probe:battlers()) do
      if entry.combatant == 3 and type(entry.pictureAnimSeq) == "number" then
        baseAnimSeq = entry.pictureAnimSeq
      end
    end
    for tick = 1, 3000 do
      probe:update(TICK, function(_)
        return true
      end)
      probeDriver.step()
      local target = battler(probe:battlers(), 3)
      if target.affineMode == true then
        reachedGrowing = true
      end
      if reachedGrowing and target.affineMode == nil and target.visible == true then
        reachedFull = true
      end
      if reachedFull and target.affineMode == true then
        sawShrinkAfterFull = true
      end
      if type(target.pictureAnimSeq) == "number" and target.pictureAnimSeq ~= baseAnimSeq and animStartTick == nil then
        animStartTick = tick
      end
      local presentation = probe:openingPresentation()
      local ball = type(presentation) == "table" and presentation.ballThrow or nil
      if type(ball) == "table" and ball.visible == true then
        sawBallVisible = true
      end
      if sawBallVisible and (ball == nil or ball.visible ~= true) and ballHideTick == nil then
        ballHideTick = tick
      end
      if animStartTick ~= nil and ballHideTick ~= nil and reachedFull then
        break
      end
      if probe:settled() then
        break
      end
    end
    Assert.isTrue(reachedGrowing, "the breakout growth starts tinted")
    Assert.isTrue(reachedFull, "the breakout growth reaches full scale")
    Assert.notNil(animStartTick, "the breakout starts the species animation")
    Assert.notNil(ballHideTick, "the breakout ball retires")
    Assert.isTrue(
      animStartTick <= ballHideTick,
      "the animation starts before the breakout ball retires, not in the late reveal tail"
    )
    Assert.isTrue(not sawShrinkAfterFull, "the growth never shrinks after reaching full scale")
  end
  drive(timeline, driver, 3000)
  Assert.isTrue(timeline:settled(), "the breakout sequence drains")
  Assert.isTrue(battler(timeline:battlers(), 3).visible, "the breakout reveals its target")
end

-- The breakout palette fade latches its native delay at full scale:
-- an active seal holds every other update while an idle seal steps
-- every update, and a later seal retirement never changes the rate.
function T.breakout_latches_palette_delay_at_full_scale()
  local function runBreakout(sealIdleAtFull, sealIdleLater)
    local timeline = BattleTimeline.new({
      ballFadeColor = function(_)
        return 21
      end,
      faintAppearance = function(_)
        return { height = 32, shadowHeight = 0 }
      end,
      motionFacts = function(_, _)
        return { totalTicks = 6, cryDelay = 8 }
      end,
    })
    stageBallArt(timeline)
    timeline:reset(openingView())
    local packet = {
      launchId = "capture-breakout-fade",
      packetId = 1,
      events = {
        throwEvent(1),
        shakeEvent(2, 1),
        {
          sequence = 3,
          kind = "broke_free",
          cause = { key = "CAPTURE" },
          audience = "public",
          actors = { { combatant = 1 } },
          targets = { { combatant = 3 } },
          payload = { shakes = 1 },
          after = { hp = { [1] = 52, [3] = 20 } },
        },
      },
      before = openingView(),
      after = openingView(),
      request = nil,
      result = nil,
    }
    Assert.isTrue(timeline:present(packet, { [3] = "Oh no!" }), "the breakout is accepted")
    -- Early joins drain with an idle seal; the latch input switches
    -- to the requested full-scale value during growth, then to the
    -- later value once full scale publishes its first coefficient.
    local idle = true
    local latched = false
    timeline:setParticleIdleProbe(function()
      return idle
    end)
    local intensities = {}
    local fullSeen = false
    for _ = 1, 3000 do
      timeline:update(TICK, function(_)
        return true
      end)
      for _, start in ipairs(timeline:takeBallParticleStarts()) do
        local _ = start
      end
      local target = battler(timeline:battlers(), 3)
      local active = timeline._active
      local activeKind = type(active) == "table" and active.kind or "nil"
      if not fullSeen and activeKind == "ball-breakout-open" and target.affineMode == true and target.paletteFade ~= nil then
        idle = sealIdleAtFull
      end
      if target.affineMode == nil and target.visible == true and target.paletteFade ~= nil then
        fullSeen = true
      end
      if fullSeen and target.paletteFade ~= nil and type(target.paletteFade.intensity) == "number" then
        intensities[#intensities + 1] = target.paletteFade.intensity
        if #intensities == 1 and not latched then
          latched = true
          idle = sealIdleLater
        end
        if #intensities >= 8 then
          break
        end
      end
      if timeline:settled() then
        break
      end
    end
    return intensities
  end
  local fast = runBreakout(true, true)
  Assert.isTrue(#fast >= 6, "the fast fade publishes its coefficients")
  Assert.equal(fast[1], 16, "the fast fade starts at full intensity")
  Assert.equal(fast[2], 15, "the idle seal steps every update")
  Assert.equal(fast[3], 14, "the fast fade never holds")
  local slow = runBreakout(false, true)
  Assert.isTrue(#slow >= 6, "the slow fade publishes its coefficients")
  Assert.equal(slow[1], 16, "the slow fade starts at full intensity")
  Assert.equal(slow[2], 16, "the active seal holds every other update")
  Assert.equal(slow[3], 15, "the slow fade steps on alternate updates")
  Assert.equal(slow[4], 15, "the latched slow rate survives seal retirement")
end

-- Consecutive breakouts at the same opponent restart the cell task
-- every time: the occurrence sequence stays monotonic instead of
-- rebuilding from a missing sequence back to the observed one.
function T.breakout_preserves_animation_sequence_across_repeated_throws()
  local timeline = BattleTimeline.new({
    ballFadeColor = function(_)
      return 21
    end,
    faintAppearance = function(_)
      return { height = 32, shadowHeight = 0 }
    end,
    motionFacts = function(_, _)
      return { totalTicks = 6, cryDelay = 8 }
    end,
  })
  stageBallArt(timeline)
  timeline:reset(openingView())
  local driver = driveParticles(timeline)
  local function brokeFreePacket(id)
    local base = id * 10
    local throw = throwEvent(base + 1)
    throw.sequence = base + 1
    local shake = shakeEvent(base + 2, 1)
    shake.sequence = base + 2
    return {
      launchId = "capture-breakout-probe",
      packetId = id,
      events = {
        throw,
        shake,
        {
          sequence = base + 3,
          kind = "broke_free",
          cause = { key = "CAPTURE" },
          audience = "public",
          actors = { { combatant = 1 } },
          targets = { { combatant = 3 } },
          payload = { shakes = 1 },
          after = { hp = { [1] = 52, [3] = 20 } },
        },
      },
      before = openingView(),
      after = openingView(),
      request = nil,
      result = nil,
    }
  end
  Assert.isTrue(timeline:present(brokeFreePacket(1), { [13] = "Oh no!" }), "the first breakout is accepted")
  drive(timeline, driver, 3000)
  Assert.isTrue(timeline:settled(), "the first breakout drains")
  local firstSeq = battler(timeline:battlers(), 3).pictureAnimSeq
  Assert.notNil(firstSeq, "the first breakout starts the animation")
  Assert.isTrue(firstSeq >= 1, "the first sequence advances from rest")
  Assert.isTrue(timeline:present(brokeFreePacket(2), { [23] = "Oh no!" }), "the second breakout is accepted")
  drive(timeline, driver, 3000)
  Assert.isTrue(timeline:settled(), "the second breakout drains")
  local secondSeq = battler(timeline:battlers(), 3).pictureAnimSeq
  Assert.notNil(secondSeq, "the second breakout starts the animation")
  Assert.isTrue(secondSeq > firstSeq, "the repeated occurrence restarts instead of replaying the seen sequence")
end

return { tests = T }
