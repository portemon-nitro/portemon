-- FieldWarpSequence: the Teleport/Dig/Escape Rope/Fly field animations
-- (field_move_warp_tasks.c, field_warp_state.c): effect sound, camera zoom,
-- the spin movement scripts, the colored fade, then the warp, and the
-- mirrored arrival.

local Assert = require("tests.support.Assert")
local FieldWarpSequence = require("libs.hgss.src.field.FieldWarpSequence")

local T = {}

local function newPort()
  local port = {
    events = {},
    faces = {},
    followerFaces = {},
    fadeIsDone = false,
    zoomIsDone = false,
    cryIsDone = false,
    followerJumpIsDone = false,
    followerFlashIsDone = false,
    flyMovementIsDone = false,
    cutinIsDone = false,
    landingHasClimbed = false,
    landingIsDone = false,
    followerMovementIsDone = true,
    returnCryStarted = false,
    flyCryStarted = false,
  }
  local function log(event)
    port.events[#port.events + 1] = event
  end
  function port:playEffect(sequence)
    log("se:" .. sequence)
  end
  function port:faceAvatar(direction)
    self.faces[#self.faces + 1] = direction
  end
  function port:faceFollower(direction)
    self.followerFaces[#self.followerFaces + 1] = direction
    log("follower_face:" .. direction)
  end
  function port:zoomSet(mode, amount, duration)
    self.zoomIsDone = false
    log(string.format("zoom:%s:%d:%d", mode, amount, duration))
  end
  function port:zoomStep() end
  function port:zoomDone()
    return self.zoomIsDone
  end
  function port:zoomRelease()
    log("zoom_release")
  end
  function port:resetCameraHistory()
    log("camera_history_reset")
  end
  function port:fadeStart(direction, color)
    self.fadeIsDone = false
    log("fade:" .. direction .. ":" .. color)
  end
  function port:fadeDone()
    return self.fadeIsDone
  end
  function port:fadeOpaque()
    return false
  end
  function port:fadeClear()
    log("fade_clear")
  end
  function port:startCry()
    log("cry")
  end
  function port:returnFollowerMovementDone()
    return self.followerMovementIsDone
  end
  function port:cryDone()
    return self.cryIsDone
  end
  function port:startFlyPerformer()
    log("follower_jump_start")
  end
  function port:flyPerformerDone()
    if self.followerJumpIsDone and not self.flyCryStarted then
      log("cry")
      self.flyCryStarted = true
    end
    return self.cryIsDone and self.followerJumpIsDone
  end
  function port:cancelFlyPerformer()
    log("follower_jump_cancel")
  end
  function port:startReturnPerformer(move)
    log("follower_jump_start:" .. move)
  end
  function port:returnPerformerDone()
    if self.followerJumpIsDone and not self.returnCryStarted then
      log("cry")
      self.returnCryStarted = true
    end
    return self.cryIsDone and self.followerJumpIsDone
  end
  function port:startFollowerDepartureMovement() log("follower_departure_movement_start") end
  function port:startDigDebris(withFollower) log("dig_debris_start:" .. tostring(withFollower)) end
  function port:stepDigDebris() end
  function port:stopDigDebris() log("dig_debris_stop") end
  function port:cancelReturnPerformer()
    log("follower_jump_cancel:return")
  end
  function port:startFollowerFlash()
    log("follower_flash_start")
  end
  function port:followerFlashDone()
    return self.followerFlashIsDone
  end
  function port:cancelFollowerFlash()
    log("follower_flash_cancel")
  end
  function port:startFlyMovement()
    log("fly_movement_start")
  end
  function port:flyMovementDone()
    return self.flyMovementIsDone
  end
  function port:cancelFlyMovement()
    log("fly_movement_cancel")
  end
  function port:startCutIn()
    log("cutin_start")
  end
  function port:cutInDone()
    return self.cutinIsDone
  end
  function port:takeCutInFadeLease()
    return nil
  end
  function port:cancelCutIn()
    log("cutin_cancel")
  end
  function port:startLanding()
    log("landing_start")
  end
  function port:landingClimbStarted()
    return self.landingHasClimbed
  end
  function port:landingDone()
    return self.landingIsDone
  end
  function port:cancelLanding()
    log("landing_cancel")
  end
  return port
end

local function run(sequence, port, step, limit)
  for tick = 1, limit do
    local result = step(sequence, port)
    if result ~= "running" then
      return result, tick
    end
  end
  error("sequence never settled", 0)
end

local indexOf

local function departToWarp(sequence, port)
  local result
  port.flyMovementIsDone = true
  for _ = 1, 300 do
    if indexOf(port, "fade:out:" .. FieldWarpSequence.departureColor(sequence)) then
      port.fadeIsDone = true
    end
    port.cryIsDone = true
    port.cutinIsDone = true
    result = FieldWarpSequence.stepDeparture(sequence, port)
    if result == "warp" then
      port.events = {}
      port.faces = {}
      port.fadeIsDone = false
      return
    end
  end
  error("departure never reached the warp", 0)
end

function indexOf(port, event)
  for index, value in ipairs(port.events) do
    if value == event then
      return index
    end
  end
  return nil
end

function T.teleport_plays_the_effect_zooms_spins_eight_times_and_fades_to_black()
  local sequence = FieldWarpSequence.new("teleport")
  local port = newPort()
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.deepEqual(port.events, { "cutin_start" }, "the departure opens with the cut-in")
  port.cutinIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.deepEqual(
    { port.events[#port.events - 2], port.events[#port.events - 1], port.events[#port.events] },
    { "zoom:by:-614400:15", "camera_history_reset", "se:SEQ_SE_DP_TELE" },
    "the finished cut-in starts the 15-tick zoom, clears the delay line, then plays the source effect"
  )
  -- 40-tick spin-start script, then seven 8-tick spins; the eighth spin
  -- begins on the next evaluation and starts the black fade.
  for _ = 1, 95 do
    Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
    Assert.isNil(indexOf(port, "fade:out:black"), "no fade before the eighth spin")
  end
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.notNil(indexOf(port, "fade:out:black"), "the eighth spin begins the fade")
  Assert.equal(port.faces[1], "south", "the start script opens facing south")
  for _ = 1, 20 do
    Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  end
  port.fadeIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "warp", "a finished fade releases the warp")
  Assert.equal(port.events[#port.events], "zoom_release", "the departure zoom ends before the warp")
end

function T.dig_sinks_before_the_hole_and_fades_to_white()
  local sequence = FieldWarpSequence.new("dig")
  local port = newPort()
  FieldWarpSequence.stepDeparture(sequence, port)
  Assert.deepEqual(port.events, { "cutin_start" }, "the departure opens with the cut-in")
  port.cutinIsDone = true
  FieldWarpSequence.stepDeparture(sequence, port)
  Assert.deepEqual(
    { port.events[#port.events - 2], port.events[#port.events - 1], port.events[#port.events] },
    { "zoom:by:-614400:15", "camera_history_reset", "se:SEQ_SE_DP_KAIDAN2" }
  )
  local _, ticks = run(sequence, port, function(seq, p)
    if indexOf(p, "fade:out:white") then
      p.fadeIsDone = true
    end
    return FieldWarpSequence.stepDeparture(seq, p)
  end, 200)
  Assert.equal(ticks + 1, 98, "32-tick sink, 8-tick hole, then eight spins precede the fade-out completing")
  Assert.notNil(indexOf(port, "fade:out:white"), "dig leaves through white")
end

function T.dig_follower_tracks_the_sink_hole_and_spin_movements()
  local sequence = FieldWarpSequence.new("dig", { withFollowMon = true })
  local port = newPort()
  FieldWarpSequence.stepDeparture(sequence, port)
  FieldWarpSequence.stepDeparture(sequence, port)
  port.followerJumpIsDone = true
  port.cryIsDone = true
  FieldWarpSequence.stepDeparture(sequence, port)

  Assert.equal(sequence.movement.script, "dig_sink")
  Assert.equal(port.faces[1], "south", "the player begins the sink movement facing south")
  Assert.equal(port.followerFaces[1], "south", "the follower mirrors the sink movement")

  for _ = 2, 33 do
    FieldWarpSequence.stepDeparture(sequence, port)
  end
  Assert.equal(sequence.movement.script, "dig_hole")
  Assert.equal(port.faces[33], "south", "the hole movement starts facing south")
  Assert.equal(port.followerFaces[33], "south", "the follower mirrors the hole movement")

  for _ = 1, 8 do
    FieldWarpSequence.stepDeparture(sequence, port)
  end
  Assert.equal(sequence.movement.script, "spin")
  Assert.equal(#port.followerFaces, #port.faces, "the follower mirrors the final spin")
  Assert.equal(port.followerFaces[#port.faces], port.faces[#port.faces], "the final facing matches")
end

function T.dig_arrival_moves_only_the_player_after_follower_assisted_departure()
  local sequence = FieldWarpSequence.new("dig", { withFollowMon = true })
  local port = newPort()
  port.followerJumpIsDone = true
  departToWarp(sequence, port)
  local followerFacesAtWarp = #port.followerFaces

  FieldWarpSequence.stepArrival(sequence, port)
  for _ = 1, 8 do
    FieldWarpSequence.stepArrival(sequence, port)
  end

  Assert.isTrue(#port.faces > 0, "arrival continues the player's movement")
  Assert.equal(
    #port.followerFaces,
    followerFacesAtWarp,
    "the source follower is not driven by the fresh destination arrival movement"
  )
end

function T.escape_rope_uses_the_dig_sound_with_the_teleport_spin()
  local sequence = FieldWarpSequence.new("escape_rope")
  local port = newPort()
  FieldWarpSequence.stepDeparture(sequence, port)
  Assert.equal(port.events[2], "camera_history_reset")
  Assert.equal(port.events[3], "se:SEQ_SE_DP_KAIDAN2")
  run(sequence, port, function(seq, p)
    if indexOf(p, "fade:out:white") then
      p.fadeIsDone = true
    end
    return FieldWarpSequence.stepDeparture(seq, p)
  end, 200)
  Assert.notNil(indexOf(port, "fade:out:white"))
end

function T.arrival_fades_in_zooms_back_and_finishes_after_the_final_spin()
  local sequence = FieldWarpSequence.new("teleport")
  local port = newPort()
  departToWarp(sequence, port)
  Assert.equal(FieldWarpSequence.stepArrival(sequence, port), "running")
  Assert.deepEqual(
    port.events,
    { "fade:in:black", "zoom:by:-614400:1" },
    "arrival fades in from the departure color and snaps the camera in"
  )
  port.fadeIsDone = true
  FieldWarpSequence.stepArrival(sequence, port)
  Assert.equal(port.events[#port.events], "zoom:back:0:60", "the zoom returns once the fade is in")
  for _ = 1, 400 do
    if FieldWarpSequence.stepArrival(sequence, port) == "done" then
      error("arrival must wait for the camera zoom", 0)
    end
    if port.events[#port.events] == "zoom:back:0:60" and #port.faces > 80 then
      break
    end
  end
  port.zoomIsDone = true
  local result = run(sequence, port, FieldWarpSequence.stepArrival, 100)
  Assert.equal(result, "done")
  Assert.equal(port.events[#port.events], "zoom_release")
  Assert.equal(port.faces[#port.faces], "south", "the arrival spin ends facing south")
end

function T.a_failed_warp_still_clears_the_departure_cover()
  local sequence = FieldWarpSequence.new("dig")
  local port = newPort()
  departToWarp(sequence, port)
  FieldWarpSequence.cancel(sequence, port)
  FieldWarpSequence.cancel(sequence, port)
  local clears = 0
  for _, event in ipairs(port.events) do
    if event == "fade_clear" then
      clears = clears + 1
    end
  end
  Assert.equal(clears, 1, "the cover held through the warp clears once when the warp fails")
end

function T.fly_solo_departure_runs_the_ordinary_cutin_without_a_cry()
  local sequence = FieldWarpSequence.new("fly")
  local port = newPort()
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.deepEqual(port.events, {}, "the source checks follower movement before player movement")
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.deepEqual(port.events, { "fly_movement_start" })
  Assert.isNil(indexOf(port, "cutin_start"), "the cut-in waits for the player movement")
  Assert.equal(indexOf(port, "cry"), nil, "solo Fly does not play the follower prelude cry")
  port.flyMovementIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.equal(port.events[#port.events], "cutin_start", "the movement hands off to the cut-in")
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.isNil(indexOf(port, "fade:out:white"), "the cover waits for the cut-in")
  port.cutinIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.equal(port.events[#port.events], "fade:out:white", "the finished cut-in fades to white")
  port.fadeIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "warp")
end

function T.fly_cutin_finishes_before_the_sequence_owned_white_cover()
  local sequence = FieldWarpSequence.new("fly")
  local port = newPort()
  port.flyMovementIsDone = true
  port.cutinIsDone = true
  for _ = 1, 4 do
    FieldWarpSequence.stepDeparture(sequence, port)
  end
  Assert.notNil(indexOf(port, "fade:out:white"), "the warp sequence starts its cover after the cut-in")
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  port.fadeIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "warp")
  Assert.isTrue(sequence.fadeStarted, "the warp sequence owns the cover through arrival")
  FieldWarpSequence.cancel(sequence, port)
  local clears = 0
  for _, event in ipairs(port.events) do
    if event == "fade_clear" then
      clears = clears + 1
    end
  end
  Assert.equal(clears, 1, "cancellation clears the sequence's cover exactly once")
end

function T.ordinary_fly_transfers_the_cutin_owned_cover_without_starting_a_second_fade()
  local sequence = FieldWarpSequence.new("fly")
  local port = newPort()
  local fadeStarts = 0
  port.takeCutInFadeLease = function() return 47 end
  port.fadeStart = function() fadeStarts = fadeStarts + 1 end
  port.flyMovementIsDone = true
  port.cutinIsDone = true

  for _ = 1, 3 do
    Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  end
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "warp")
  Assert.equal(fadeStarts, 0, "the warp adopts the cut-in fade lease without starting a duplicate fade")
  Assert.isTrue(sequence.fadeStarted, "the transferred cover remains owned through the warp")
end

function T.fly_follower_departure_jumps_and_cries_before_its_fly_cutin_variant()
  local sequence = FieldWarpSequence.new("fly", { withFollowMon = true })
  local port = newPort()
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.deepEqual(port.events, {}, "Fly waits for existing follower movement")
  FieldWarpSequence.stepDeparture(sequence, port)
  Assert.deepEqual(port.events, { "follower_jump_start" })
  port.followerJumpIsDone = true
  port.cryIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.isTrue(indexOf(port, "cry") < indexOf(port, "fly_movement_start"), "Fly starts the cry before player movement")
  port.followerJumpIsDone = true
  port.cryIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.equal(port.events[#port.events], "fly_movement_start")
  port.flyMovementIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.equal(port.events[#port.events], "cutin_start")
end

-- Source Task_FlyWarpArrive with Task_FlyLanding: the arrival hides the
-- player first and starts the landing dive while the white cover clears
-- (FlyLandingEffect_Start zooms and fades in from white together). The
-- landing never waits for the fade.
function T.fly_arrival_starts_the_landing_with_the_white_fade()
  local sequence = FieldWarpSequence.new("fly")
  local port = newPort()
  port.cryIsDone = true
  port.flyMovementIsDone = true
  port.cutinIsDone = true
  for _ = 1, 10 do
    if FieldWarpSequence.stepDeparture(sequence, port) == "warp" then
      break
    end
    port.fadeIsDone = true
  end
  port.fadeIsDone = false
  port.events = {}
  Assert.equal(FieldWarpSequence.stepArrival(sequence, port), "running")
  Assert.deepEqual(
    { port.events[1], port.events[2], port.events[3] },
    { "fade:in:white", "zoom:by:-491520:12", "landing_start" },
    "the arrival hides the player and starts the landing dive with the fade"
  )
  Assert.equal(
    FieldWarpSequence.stepArrival(sequence, port),
    "running",
    "the white cover clears under the running landing"
  )
  Assert.isNil(indexOf(port, "fade_clear"), "the unfinished cover stays until the fade completes")
  port.fadeIsDone = true
  Assert.equal(FieldWarpSequence.stepArrival(sequence, port), "running")
  Assert.equal(indexOf(port, "fade_clear"), 4, "the completed fade clears under the running landing")
  port.zoomIsDone = true
  port.landingHasClimbed = true
  Assert.equal(FieldWarpSequence.stepArrival(sequence, port), "running")
  Assert.equal(port.events[#port.events], "zoom:back:0:12", "the climb eases the camera back over twelve ticks")
  port.zoomIsDone = true
  port.landingIsDone = true
  Assert.equal(FieldWarpSequence.stepArrival(sequence, port), "done")
  Assert.equal(port.events[#port.events], "zoom_release", "the finished landing releases the zoom")
end

function T.fly_arrival_holds_the_landing_until_the_climb_zoom_and_effect_settle()
  local sequence = FieldWarpSequence.new("fly")
  local port = newPort()
  port.cryIsDone = true
  port.flyMovementIsDone = true
  port.cutinIsDone = true
  for _ = 1, 10 do
    if FieldWarpSequence.stepDeparture(sequence, port) == "warp" then
      break
    end
    port.fadeIsDone = true
  end
  port.fadeIsDone = false
  port.events = {}
  FieldWarpSequence.stepArrival(sequence, port)
  port.fadeIsDone = true
  FieldWarpSequence.stepArrival(sequence, port)
  Assert.isTrue(indexOf(port, "landing_start") ~= nil, "the landing starts with the arrival")
  port.zoomIsDone = false
  port.landingIsDone = true
  Assert.equal(FieldWarpSequence.stepArrival(sequence, port), "running", "an unfinished landing zoom holds the arrival")
  port.zoomIsDone = true
  port.landingHasClimbed = true
  Assert.equal(FieldWarpSequence.stepArrival(sequence, port), "running")
  port.zoomIsDone = true
  port.landingIsDone = true
  Assert.equal(FieldWarpSequence.stepArrival(sequence, port), "done")
end

function T.cancel_during_the_fly_cutin_releases_it_exactly_once()
  local sequence = FieldWarpSequence.new("fly")
  local port = newPort()
  FieldWarpSequence.stepDeparture(sequence, port)
  FieldWarpSequence.stepDeparture(sequence, port)
  port.flyMovementIsDone = true
  FieldWarpSequence.stepDeparture(sequence, port)
  FieldWarpSequence.cancel(sequence, port)
  FieldWarpSequence.cancel(sequence, port)
  local cancels, clears = 0, 0
  for _, event in ipairs(port.events) do
    if event == "cutin_cancel" then
      cancels = cancels + 1
    elseif event == "fade_clear" then
      clears = clears + 1
    end
  end
  Assert.equal(cancels, 1, "cancellation releases the in-flight cut-in once")
  Assert.equal(clears, 0, "a fade that never started clears nothing")
end

function T.cancel_during_fly_player_movement_releases_it_once_before_any_cutin()
  local sequence = FieldWarpSequence.new("fly")
  local port = newPort()
  FieldWarpSequence.stepDeparture(sequence, port)
  FieldWarpSequence.stepDeparture(sequence, port)
  FieldWarpSequence.cancel(sequence, port)
  FieldWarpSequence.cancel(sequence, port)
  Assert.deepEqual(port.events, { "fly_movement_start", "fly_movement_cancel" })
end

function T.cancel_during_the_fly_landing_releases_it_and_the_zoom_exactly_once()
  local sequence = FieldWarpSequence.new("fly")
  local port = newPort()
  port.cryIsDone = true
  port.flyMovementIsDone = true
  port.cutinIsDone = true
  for _ = 1, 10 do
    if FieldWarpSequence.stepDeparture(sequence, port) == "warp" then
      break
    end
    port.fadeIsDone = true
  end
  port.fadeIsDone = false
  port.events = {}
  FieldWarpSequence.stepArrival(sequence, port)
  port.fadeIsDone = true
  FieldWarpSequence.stepArrival(sequence, port)
  FieldWarpSequence.cancel(sequence, port)
  FieldWarpSequence.cancel(sequence, port)
  local cancels, releases = 0, 0
  for _, event in ipairs(port.events) do
    if event == "landing_cancel" then
      cancels = cancels + 1
    elseif event == "zoom_release" then
      releases = releases + 1
    end
  end
  Assert.equal(cancels, 1, "cancellation releases the in-flight landing once")
  Assert.equal(releases, 1, "cancellation releases the landing zoom once")
end

-- Dig and Teleport show the move cut-in before spinning when the follower
-- is not performing the move (sDigSteps/sTeleportSteps ShowCutIn/WaitCutIn).
-- Escape Rope never does: it has no cut-in in either case.
function T.teleport_shows_the_cutin_before_the_spin_without_a_cry()
  local sequence = FieldWarpSequence.new("teleport")
  local port = newPort()
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.deepEqual(port.events, { "cutin_start" }, "the departure opens with the cut-in")
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.isNil(indexOf(port, "zoom:by:-614400:15"), "the spin waits for the cut-in")
  Assert.isNil(indexOf(port, "cry"), "the solo departure plays no cry")
  port.cutinIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.deepEqual(
    { port.events[#port.events - 2], port.events[#port.events - 1], port.events[#port.events] },
    { "zoom:by:-614400:15", "camera_history_reset", "se:SEQ_SE_DP_TELE" },
    "the finished cut-in hands off to the zoomed spin"
  )
end

function T.dig_shows_the_cutin_before_the_sink_without_a_cry()
  local sequence = FieldWarpSequence.new("dig")
  local port = newPort()
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.deepEqual(port.events, { "cutin_start" })
  port.cutinIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.deepEqual(
    { port.events[#port.events - 2], port.events[#port.events - 1], port.events[#port.events] },
    { "zoom:by:-614400:15", "camera_history_reset", "se:SEQ_SE_DP_KAIDAN2" }
  )
end

-- When the follower performs Dig/Teleport (next to the player and holding
-- the used slot), the departure cries instead: the follower path runs its
-- own flash and spin with no cut-in (sDigWithFollowMonSteps and
-- sTeleportWithFollowMonSteps carry no ShowCutIn).
function T.teleport_jumps_and_cries_before_the_spin_without_a_cutin_when_the_follower_performs()
  local sequence = FieldWarpSequence.new("teleport", { withFollowMon = true })
  local port = newPort()
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  FieldWarpSequence.stepDeparture(sequence, port)
  Assert.deepEqual(port.events, { "follower_jump_start:teleport" }, "the follower jump precedes its cry")
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.isNil(indexOf(port, "cutin_start"), "the follower departure shows no cut-in")
  Assert.isNil(indexOf(port, "zoom:by:-614400:15"), "the spin waits for the cry")
  port.cryIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.isNil(indexOf(port, "zoom:by:-614400:15"), "Teleport waits for the jump as well as the cry")
  port.followerJumpIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.isTrue(indexOf(port, "cry") < indexOf(port, "follower_flash_start"), "the follower cry starts after its jump")
  port.cryIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.equal(port.events[#port.events], "follower_flash_start", "the follower flashes before its spin")
  Assert.isNil(indexOf(port, "zoom:by:-614400:15"), "the spin waits for the source flash")
  port.followerFlashIsDone = true
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.notNil(indexOf(port, "zoom:by:-614400:15"), "the camera zoom starts with the follower spin")
  for _ = 1, 11 do
    FieldWarpSequence.stepDeparture(sequence, port)
  end
  FieldWarpSequence.stepDeparture(sequence, port)
  Assert.equal(#port.followerFaces, 12, "the source follower movement owns its full 12 facing ticks")
  Assert.isTrue(indexOf(port, "zoom:by:-614400:15") < indexOf(port, "se:SEQ_SE_DP_TELE"))
end

function T.teleport_follower_jump_finishes_before_cry_and_its_spin_precedes_the_player_spin()
  local sequence = FieldWarpSequence.new("teleport", { withFollowMon = true })
  local port = newPort()
  Assert.equal(FieldWarpSequence.stepDeparture(sequence, port), "running")
  Assert.deepEqual(port.events, {}, "the follower settles before its move reaction starts")
  FieldWarpSequence.stepDeparture(sequence, port)
  Assert.deepEqual(port.events, { "follower_jump_start:teleport" })
  Assert.isNil(indexOf(port, "cry"), "Teleport starts the cry after the follower reaction completes")
  port.followerJumpIsDone = true
  FieldWarpSequence.stepDeparture(sequence, port)
  Assert.equal(port.events[#port.events], "cry")
  port.cryIsDone = true
  FieldWarpSequence.stepDeparture(sequence, port)
  port.followerFlashIsDone = true
  FieldWarpSequence.stepDeparture(sequence, port)
  Assert.notNil(indexOf(port, "zoom:by:-614400:15"), "the camera zoom starts with the follower spin")
  for _ = 1, 11 do
    FieldWarpSequence.stepDeparture(sequence, port)
  end
  FieldWarpSequence.stepDeparture(sequence, port)
  Assert.equal(#port.followerFaces, 12, "the expanded follower movement owns its complete duration")
  Assert.isTrue(indexOf(port, "zoom:by:-614400:15") < indexOf(port, "se:SEQ_SE_DP_TELE"))
end

function T.dig_creates_its_debris_cloud_after_the_sink_and_retires_it_at_fade_completion()
  local sequence = FieldWarpSequence.new("dig", { withFollowMon = true })
  local port = newPort()
  FieldWarpSequence.stepDeparture(sequence, port)
  port.followerJumpIsDone = true
  port.cryIsDone = true
  FieldWarpSequence.stepDeparture(sequence, port)
  FieldWarpSequence.stepDeparture(sequence, port)
  port.cutinIsDone = true
  for _ = 1, 140 do
    if indexOf(port, "dig_debris_start:true") then
      break
    end
    FieldWarpSequence.stepDeparture(sequence, port)
  end
  Assert.notNil(indexOf(port, "dig_debris_start:true"), "the hole stage creates player and follower debris")
  local debrisStarted = assert(indexOf(port, "dig_debris_start:true"))
  Assert.isNil(indexOf(port, "dig_debris_stop"), "the debris remains through the covered spin")
  port.fadeIsDone = true
  local result = "running"
  for _ = 1, 100 do
    if indexOf(port, "fade:out:white") then
      port.fadeIsDone = true
    end
    result = FieldWarpSequence.stepDeparture(sequence, port)
    if result == "warp" then break end
  end
  Assert.equal(result, "warp")
  Assert.isTrue(indexOf(port, "dig_debris_stop") > debrisStarted, "the effect is retired before the map warp")
end

function T.cancel_during_the_grounded_cutin_or_cry_releases_exactly_once()
  for _, kind in ipairs({ "teleport", "dig" }) do
    local sequence = FieldWarpSequence.new(kind)
    local port = newPort()
    FieldWarpSequence.stepDeparture(sequence, port)
    FieldWarpSequence.cancel(sequence, port)
    FieldWarpSequence.cancel(sequence, port)
    local cancels, clears = 0, 0
    for _, event in ipairs(port.events) do
      if event == "cutin_cancel" then
        cancels = cancels + 1
      elseif event == "fade_clear" then
        clears = clears + 1
      end
    end
    Assert.equal(cancels, 1, kind .. " cancellation releases the in-flight cut-in once")
    Assert.equal(clears, 0, kind .. " cancellation clears no fade that never started")
  end
  local crying = FieldWarpSequence.new("teleport", { withFollowMon = true })
  local cryPort = newPort()
  FieldWarpSequence.stepDeparture(crying, cryPort)
  FieldWarpSequence.stepDeparture(crying, cryPort)
  FieldWarpSequence.cancel(crying, cryPort)
  FieldWarpSequence.cancel(crying, cryPort)
  Assert.isNil(indexOf(cryPort, "cutin_cancel"), "cancelling the cry touches no cut-in")
  Assert.isNil(indexOf(cryPort, "fade_clear"), "cancelling the cry clears no fade")
  Assert.notNil(indexOf(cryPort, "follower_jump_cancel:return"), "cancelling releases its active jump")
end

function T.grounded_warps_never_touch_the_fly_cutin_or_landing()
  for _, kind in ipairs({ "teleport", "dig", "escape_rope" }) do
    local sequence = FieldWarpSequence.new(kind)
    local port = newPort()
    port.cryIsDone = true
    port.cutinIsDone = true
    for _ = 1, 300 do
      if FieldWarpSequence.stepDeparture(sequence, port) == "warp" then
        break
      end
      port.fadeIsDone = true
    end
    port.fadeIsDone = false
    FieldWarpSequence.stepArrival(sequence, port)
    for _, event in ipairs(port.events) do
      Assert.isTrue(event ~= "landing_start", kind .. " leaves the fly landing untouched: " .. event)
    end
  end
  local rope = FieldWarpSequence.new("escape_rope")
  local ropePort = newPort()
  ropePort.cryIsDone = true
  ropePort.cutinIsDone = true
  for _ = 1, 300 do
    if FieldWarpSequence.stepDeparture(rope, ropePort) == "warp" then
      break
    end
    ropePort.fadeIsDone = true
  end
  Assert.isNil(indexOf(ropePort, "cutin_start"), "escape rope never shows a cut-in")
  Assert.isNil(indexOf(ropePort, "cry"), "escape rope never cries")
end

function T.cancel_releases_the_zoom_and_fade_once()
  local sequence = FieldWarpSequence.new("teleport")
  local port = newPort()
  FieldWarpSequence.stepDeparture(sequence, port)
  port.cutinIsDone = true
  FieldWarpSequence.stepDeparture(sequence, port)
  port.fadeIsDone = false
  for _ = 1, 96 do
    FieldWarpSequence.stepDeparture(sequence, port)
  end
  FieldWarpSequence.stepDeparture(sequence, port)
  FieldWarpSequence.cancel(sequence, port)
  FieldWarpSequence.cancel(sequence, port)
  local releases, clears = 0, 0
  for _, event in ipairs(port.events) do
    if event == "zoom_release" then
      releases = releases + 1
    elseif event == "fade_clear" then
      clears = clears + 1
    end
  end
  Assert.equal(releases, 1, "cancellation releases the zoom exactly once")
  Assert.equal(clears, 1, "cancellation clears the started fade exactly once")
end

return { tests = T }
