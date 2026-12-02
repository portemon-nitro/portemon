-- Field-move cue service: validates what the scripts ask it to present and
-- holds every cue until the presentation reports it finished, so the
-- field-move scripts block on the cue wait task and poll the effect's done
-- variable. Tests stand in for the presentation by finishing while stepping.

local Assert = require("tests.support.Assert")
local FieldMoveCue = require("game.hgss.src.field.FieldMoveCue")

local T = {}

local function portraitCatalog()
  return { species = function() return { genderRatio = 254 } end }
end

local function monRecord(species, form, slot)
  return { species = species, form = form, personality = 0x12345678, origin = { trainerId = 0 }, slot = slot }
end

local function startAdmittedCutIn(cue, partySlot, variant)
  local id = cue:startCutIn(partySlot, variant)
  cue:admitCutIn(id)
  return id
end

local function playerVisibility(visibility)
  return function(visible)
    visibility[#visibility + 1] = (visible and "show:" or "hide:") .. "field:player"
  end
end

local function flyContext(context)
  context.fadeStarts = {}
  context.camera = {
    distance = 10,
    distanceTiles = function(self) return self.distance end,
    setDistanceTiles = function(self, distance) self.distance = distance end,
  }
  context.cameraOf = function() return context.camera end
  context.screenFade = {
    startFade = function(_, spec)
      context.fadeStarts[#context.fadeStarts + 1] = spec
      return #context.fadeStarts
    end,
    fadeDone = function() return true end,
    clearIfCurrent = function() return true end,
  }
  return context
end

function T.blocking_cues_stay_pending_until_the_presentation_finishes_them()
  local cue = FieldMoveCue.new()
  Assert.isTrue(cue:isBlockingCueFinished(), "an idle cue reports finished")
  startAdmittedCutIn(cue, 2)
  Assert.isFalse(cue:isBlockingCueFinished(), "a started cut-in blocks the script")
  cue:finishBlockingCue()
  Assert.isTrue(cue:isBlockingCueFinished())
  cue:startFollowerGesture("jump", 2)
  Assert.isFalse(cue:isBlockingCueFinished())
  cue:finishBlockingCue()
  cue:startFollowerGesture("grow_shrink")
  Assert.isFalse(cue:isBlockingCueFinished())
  cue:finishBlockingCue()
  cue:startFollowerGesture("flash", 16, 2)
  Assert.isFalse(cue:isBlockingCueFinished())
  cue:finishBlockingCue()
  cue:startEmoteMark(true)
  Assert.isFalse(cue:isBlockingCueFinished(), "the emote mark blocks the script")
  cue:finishBlockingCue()
  cue:startEmoteMark(false)
  Assert.isFalse(cue:isBlockingCueFinished())
  cue:finishBlockingCue()
  Assert.isTrue(cue:isBlockingCueFinished())
  cue:finishBlockingCue()
  Assert.isTrue(cue:isBlockingCueFinished(), "finishing while idle stays finished")
end

function T.stale_blocking_completion_cannot_finish_a_new_cue()
  local cue = FieldMoveCue.new()
  startAdmittedCutIn(cue, 1)
  local firstId = cue:blockingRequest().id
  Assert.isTrue(cue:finishBlockingCue(firstId))
  startAdmittedCutIn(cue, 2)
  local secondId = cue:blockingRequest().id
  Assert.isFalse(cue:finishBlockingCue(firstId))
  Assert.isFalse(cue:isBlockingCueFinished())
  Assert.isTrue(cue:finishBlockingCue(secondId))
end

function T.canceling_a_blocking_cue_releases_ownership_without_running_its_completion()
  local cue = FieldMoveCue.new()
  local completed = 0
  cue:startEmoteMark(false, function()
    completed = completed + 1
  end)
  local id = cue:blockingRequest().id
  Assert.isTrue(cue:cancelBlockingCue(id))
  Assert.isTrue(cue:isBlockingCueFinished())
  Assert.equal(completed, 0, "cancellation never reports presentation completion")
  cue:startEmoteMark(false, function()
    completed = completed + 1
  end)
  Assert.isTrue(cue:blockingRequest() ~= nil, "the same cue owner admits a fresh presentation after cancellation")
  Assert.equal(completed, 0, "the canceled callback stays retired after the next cue starts")
end

function T.effects_stay_pending_until_finish_effects_fires_each_callback_once()
  local cue = FieldMoveCue.new()
  local finished = 0
  cue:startEffect(4, function()
    finished = finished + 1
  end)
  Assert.equal(finished, 0, "the effect must not complete synchronously")
  local request = cue:effectRequests()[1]
  Assert.equal(request.id, 1)
  Assert.equal(request.effect, 4)
  Assert.isTrue(cue:isBlockingCueFinished(), "effects never block the cue wait")
  cue:finishEffect(request.id)
  Assert.equal(finished, 1, "the presentation completes the effect once")
  Assert.equal(#cue:effectRequests(), 0)
  Assert.throws(function()
    cue:finishEffect(request.id)
  end)
  Assert.equal(finished, 1, "completing twice never refires")
end

function T.script_effects_play_the_source_sound_for_each_impact_kind()
  local sounds = {}
  local audio = {
    play = function(_, sequence)
      sounds[#sounds + 1] = sequence
    end,
  }
  local cue = FieldMoveCue.new(nil, nil, nil, audio)
  for _, effect in ipairs({ 0, 1, 2, 3, 4, 5 }) do
    cue:startEffect(effect, function() end)
  end
  Assert.deepEqual(sounds, {
    "SEQ_SE_DP_FW015",
    "SEQ_SE_DP_FW088",
    "SEQ_SE_DP_FW088",
    "SEQ_SE_DP_FW015",
    "SEQ_SE_GS_ZUTUKI",
    "SEQ_SE_GS_ZUTUKI",
  })
end

function T.headbutt_strikes_use_player_facing_for_both_origins_and_release_on_finish_or_cancel()
  local strikes = {}
  local playerFacing = "east"
  local camera = {
    startHeadbuttStrike = function(_, offset)
      strikes[#strikes + 1] = { offset = offset, advances = 0, ends = 0 }
    end,
    advanceHeadbuttStrike = function()
      strikes[#strikes].advances = strikes[#strikes].advances + 1
    end,
    endHeadbuttStrike = function()
      strikes[#strikes].ends = strikes[#strikes].ends + 1
    end,
  }
  local actor = {
    facing = "north",
    getFieldPosition = function()
      return { fieldX = 2, fieldZ = 3 }
    end,
    getWorldPosition = function()
      return { y = 0 }
    end,
  }
  local cue = FieldMoveCue.new(nil, {
    player = {
      committedAnchor = function()
        return { fieldX = 4, fieldZ = 5, worldY = 0, facing = playerFacing }
      end,
      renderPositionInto = function(_, out)
        out.x, out.y, out.z = 4.5, 0, 5.5
        return out
      end,
    },
    followingMon = {
      partnerActorId = function()
        return "field:partner"
      end,
    },
    actors = {
      getById = function()
        return actor
      end,
    },
    cameraOf = function()
      return camera
    end,
  }, {
    modelByMove = { headbutt = "headbutt-model" },
    models = { { key = "headbutt-model", animations = { { frameCount = 2 } } } },
  })
  local playerId = cue:startEffect(4, function() end)
  Assert.deepEqual(strikes[1].offset, { x = 0.5, y = 0, z = 0 }, "player Headbutt follows its facing")
  cue:updateFixed()
  cue:updateFixed()
  cue:cancelEffect(playerId)
  Assert.equal(strikes[1].ends, 1, "cancellation restores the camera")

  local followerId = cue:startEffect(5, function() end)
  Assert.deepEqual(strikes[2].offset, { x = 0.5, y = 0, z = 0 }, "follower Headbutt uses player facing")
  cue:updateFixed()
  cue:finishEffect(followerId)
  Assert.equal(strikes[2].ends, 1, "completion restores the camera")

  local offsets = {
    north = { x = 0, y = 0, z = -0.5 },
    south = { x = 0, y = 0, z = 0.5 },
    west = { x = -0.5, y = 0, z = 0 },
    east = { x = 0.5, y = 0, z = 0 },
  }
  for facing, offset in pairs(offsets) do
    playerFacing = facing
    local id = cue:startEffect(4, function() end)
    Assert.deepEqual(strikes[#strikes].offset, offset, "Headbutt strike offset follows each player facing")
    cue:cancelEffect(id)
  end
end

function T.script_effects_wait_for_renderer_completion_on_the_source_clock()
  local definitions = {
    modelByMove = { cut = "cut-model", rock_smash = "rock-model", headbutt = "headbutt-model" },
    models = {
      { key = "cut-model", animations = { { frameCount = 2 }, { frameCount = 4 }, { frameCount = 3 } } },
      {
        key = "rock-model",
        animations = { { frameCount = 5 }, { frameCount = 4 }, { frameCount = 3 }, { frameCount = 2 } },
      },
      { key = "headbutt-model", animations = { { frameCount = 6 }, { frameCount = 3 } } },
    },
  }
  local cue = FieldMoveCue.new(nil, nil, definitions)
  local finished = 0
  cue:startEffect(0, function()
    finished = finished + 1
  end)
  local id = cue:effectRequests()[1].id
  Assert.isTrue(cue:isEffectPending(id), "the task can poll its cue-owned request")
  for _ = 1, 8 do
    cue:updateFixed()
  end
  Assert.equal(finished, 0, "effect completion waits for its model player")
  local presentation = cue:effectPresentations()[1]
  Assert.equal(presentation.modelKey, "cut-model")
  Assert.equal(presentation.sourceFrame, 4, "the source clock stops at the longest clip terminal")
  Assert.isTrue(cue:reportEffectCompletion(id))
  Assert.equal(finished, 0, "completion is committed on the next source tick")
  cue:updateFixed()
  Assert.equal(finished, 1)
  Assert.isFalse(cue:isEffectPending(id), "completed effects leave the cue owner")
  Assert.equal(#cue:effectPresentations(), 0)
  Assert.isFalse(cue:reportEffectCompletion(id), "a retired presenter cannot complete an effect twice")

  cue:startEffect(4, function()
    finished = finished + 1
  end)
  local id = cue:effectRequests()[1].id
  cue:cancelEffect(id)
  Assert.isFalse(cue:isEffectPending(id), "cancelled effects leave the cue owner")
  Assert.isFalse(cue:reportEffectCompletion(id), "a retired presenter cannot complete a canceled effect")
  for _ = 1, 8 do
    cue:updateFixed()
  end
  Assert.equal(finished, 1, "canceling an effect releases its callback")
end

function T.water_effects_follow_the_player_and_keep_direction_and_loop_state()
  local definitions = {
    modelByMove = { whirlpool = "whirlpool-model" },
    models = {
      { key = "whirlpool-model", animations = { { frameCount = 2 } } },
    },
  }
  local player = {
    committedAnchor = function()
      return { fieldX = 4, fieldZ = 5, worldY = 6, facing = "east" }
    end,
    renderPositionInto = function(_, out)
      out.x, out.y, out.z = 1.25, 2.5, 3.75
      return out
    end,
  }
  local cue = FieldMoveCue.new(nil, { player = player }, definitions)
  local id = cue:startFieldEffect({ move = "whirlpool", loop = true, onFinished = function() end, rotationDegrees = 270 })
  local request = cue:effectPresentations()[1]
  Assert.equal(request.id, id)
  Assert.equal(request.modelKey, "whirlpool-model")
  Assert.isTrue(request.loop)
  Assert.equal(request.rotationDegrees, 270)
  Assert.deepEqual(request.anchor.worldPosition, { x = 1.25, y = 2.5, z = 3.75 })
  for _ = 1, 5 do
    cue:updateFixed()
  end
  Assert.equal(cue:effectPresentations()[1].sourceFrame, 5, "looping models advance beyond their first clip")
  cue:cancelEffect(id)
  Assert.equal(#cue:effectPresentations(), 0, "the traversal owner can retire its loop")
end

function T.rock_climb_attachment_is_a_live_looping_model_without_animation_clips()
  local definitions = {
    modelByMove = { rock_climb_attachment = "rock-climb-model" },
    models = { { key = "rock-climb-model", animations = {} } },
  }
  local cue = FieldMoveCue.new(nil, {
    player = {
      committedAnchor = function()
        return { fieldX = 4, fieldZ = 5, worldY = 1, facing = "north" }
      end,
      renderPositionInto = function(_, out)
        out.x, out.y, out.z = 4, 1, 5
        return out
      end,
    },
  }, definitions)
  local id = cue:startFieldEffect({
    move = "rock_climb_attachment",
    loop = true,
    onFinished = function() end,
    rotationDegrees = 180,
    anchorMode = "front",
    rotationAxis = "y",
    offset = { x = 0, y = 2, z = 0 },
  })
  local request = cue:effectPresentations()[1]
  Assert.equal(request.id, id)
  Assert.equal(request.move, "rock_climb_attachment")
  Assert.isTrue(request.loop)
  Assert.equal(request.rotationDegrees, 180)
  Assert.equal(request.rotationAxis, "y")
  Assert.equal(request.anchorMode, "front")
  Assert.deepEqual(request.anchorOffset, { x = 0, y = 2, z = 0 })
end

function T.sweet_scent_prelude_waits_for_the_grass_follower_and_all_model_clips()
  local actor = {
    facing = "south",
    getFieldPosition = function()
      return { fieldX = 8, fieldZ = 11 }
    end,
    getWorldPosition = function()
      return { x = 8.25, y = 1.5, z = 11.75 }
    end,
  }
  local actors = {
    getById = function(_, actorId)
      Assert.equal(actorId, "field:partner")
      return actor
    end,
    beginScriptedAction = function(_, _, action)
      Assert.isTrue(action.action == "jump" or action.action == "delay")
    end,
    advanceScriptedAction = function() end,
    commitScriptedAction = function() end,
  }
  local followingMon = {
    partnerActorId = function()
      return "field:partner"
    end,
    isPartnerVisible = function()
      return true
    end,
    isMovementSettled = function()
      return true
    end,
    setMovementPaused = function() end,
    canJumpOnSpot = function()
      return true
    end,
  }
  local player = {
    committedAnchor = function()
      return { fieldX = 3, fieldZ = 4, worldY = 0, facing = "north" }
    end,
    renderPositionInto = function(_, out)
      out.x, out.y, out.z = 3.5, 0, 4.5
      return out
    end,
  }
  local moods = 0
  local mons = {
    leadAliveSlot = function()
      return 1
    end,
    partyMon = function(_, slot)
      Assert.equal(slot, 1)
      return { species = "CHIKORITA", form = 0 }
    end,
    partyMonHasType = function(_, slot, typeKey)
      Assert.equal(slot, 1)
      return typeKey == "grass"
    end,
    cheerFollowerOfType = function(_, typeKey)
      Assert.equal(typeKey, "grass")
      moods = moods + 1
    end,
  }
  local definitions = {
    modelByMove = { sweet_scent = "sweet-scent" },
    models = { { key = "sweet-scent", animations = { { frameCount = 3 }, { frameCount = 5 }, { frameCount = 2 } } } },
  }
  local cue = FieldMoveCue.new(mons, {
    actors = actors,
    followingMon = followingMon,
    player = player,
  }, definitions)
  local id = cue:startSweetScentPrelude(1, "walking")
  Assert.equal(moods, 0, "the source waits for follower movement before applying the reaction")
  Assert.equal(cue:blockingRequest().kind, "sweet_scent_wait")
  for _ = 1, 80 do
    cue:updateFixed()
    if cue:blockingRequest().kind == "follower_gesture" then
      Assert.equal(moods, 1, "the Grass performer gains the source mood point after the wait")
    end
    if #cue:effectPresentations() > 0 then
      break
    end
  end
  local effect = assert(cue:effectPresentations()[1], "the follower scent model starts after its jump")
  Assert.equal(effect.move, "sweet_scent")
  Assert.equal(effect.actor, "follower")
  Assert.equal(effect.anchorMode, "actor", "the scent model stays at the follower rather than in front of it")
  Assert.equal(effect.sourceFrame, 0)
  Assert.isFalse(cue:isBlockingCueFinished(id), "the complete scent model blocks the shared task")
  for _ = 1, 8 do
    cue:updateFixed()
  end
  Assert.isFalse(cue:isBlockingCueFinished(id), "the source effect blocks until its model player completes")
  Assert.isTrue(cue:reportEffectCompletion(effect.id))
  cue:updateFixed()
  Assert.isTrue(cue:isBlockingCueFinished(id), "weather checks start after the source effect completes")
  Assert.equal(#cue:effectPresentations(), 0)
end

function T.discovery_emote_completion_runs_its_stage_callback_before_unblocking()
  local cue = FieldMoveCue.new()
  local finished = 0
  cue:startEmoteMark(false, function()
    finished = finished + 1
  end)
  Assert.equal(finished, 0, "discovery work waits for the emote lifetime")
  cue:finishBlockingCue()
  Assert.equal(finished, 1)
  Assert.isTrue(cue:isBlockingCueFinished())
  cue:finishBlockingCue()
  Assert.equal(finished, 1, "the emote completion callback is one-shot")
end

-- ScrCmd_FollowMonAddMood moves the follower's mood through the mon
-- service at once and never blocks the script.
function T.follower_mood_moves_through_the_mon_service_at_once()
  local moods = {}
  local mons = {}
  function mons:addFollowerMood(amount)
    moods[#moods + 1] = amount
  end
  local cue = FieldMoveCue.new(mons)
  cue:addFollowerMood(20)
  cue:addFollowerMood(-3)
  Assert.deepEqual(moods, { 20, -3 })
  Assert.isTrue(cue:isBlockingCueFinished(), "mood never blocks")
  Assert.throws(function()
    FieldMoveCue.new():addFollowerMood(1)
  end, "moving the mood needs the mon service")
end

function T.malformed_cue_requests_fail_loudly()
  local cue = FieldMoveCue.new()
  Assert.throws(function()
    startAdmittedCutIn(cue, 6)
  end)
  Assert.throws(function()
    cue:startEffect(6, function() end)
  end)
  Assert.throws(function()
    cue:startFollowerGesture("spin")
  end)
  Assert.throws(function()
    cue:startEmoteMark(nil)
  end)
end

function T.cue_requests_retain_the_source_presentation_identity_and_arguments()
  local mons = {
    catalog = portraitCatalog,
    partyMon = function(_, slot)
      Assert.equal(slot, 2)
      return monRecord("CHIKORITA", 0, slot)
    end,
  }
  local cue = FieldMoveCue.new(mons)
  startAdmittedCutIn(cue, 2)
  Assert.deepEqual(cue:blockingRequest(), {
    id = 1,
    kind = "cut_in",
    variant = "banner",
    partySlot = 2,
    mon = {
      species = "CHIKORITA",
      form = 0,
      portraitSelector = "CHIKORITA/f0/female/plain",
    },
  })
  cue:finishBlockingCue()
  cue:startFollowerGesture("flash", 16, 2)
  Assert.deepEqual(cue:blockingRequest(), { id = 2, kind = "follower_gesture", gesture = "flash", a = 16, b = 2 })
  cue:finishBlockingCue()
  cue:startEmoteMark(true)
  Assert.deepEqual(cue:blockingRequest(), { id = 3, kind = "emote_mark", subject = "follower" })
end

function T.cut_in_runs_its_source_window_and_mon_steps_before_releasing_the_script()
  local cries = {}
  local mons = {
    catalog = portraitCatalog,
    partyMon = function(_, slot)
      return monRecord("CHIKORITA", 0, slot)
    end,
    partyMonSpecies = function(_, slot)
      return 152 + slot
    end,
  }
  local audio = {
    play = function() end,
    playCry = function(_, species, pattern, form)
      cries[#cries + 1] = { species = species, pattern = pattern, form = form }
    end,
  }
  local cue = FieldMoveCue.new(mons, nil, nil, audio)
  local id = startAdmittedCutIn(cue, 2)
  local beforeCry = cue:cutInPresentation()
  cue:updateFixed()
  Assert.isTrue(cue:cutInPresentation().bottom > cue:cutInPresentation().top, "the live request carries a window")
  Assert.isFalse(cue:isBlockingCueFinished(id), "the source cut-in stays blocking through its window opening")
  Assert.equal(#cries, 0, "the selected-mon cry waits until the slide-in completes")
  local monMoved = false
  for _ = 1, 100 do
    local presentation = cue:cutInPresentation()
    monMoved = monMoved or presentation.monX < beforeCry.monX
    if presentation.phase == "wait_before_exit" then
      break
    end
    cue:updateFixed()
  end
  Assert.isTrue(monMoved, "the selected mon advances into the cut-in")
  Assert.equal(#cries, 1, "the source cry begins at the end of the slowdown")
  for _ = 1, 100 do
    if cue:isBlockingCueFinished(id) then
      break
    end
    cue:updateFixed()
  end
  Assert.isTrue(cue:isBlockingCueFinished(id), "source window closure releases the script")
  Assert.deepEqual(cries, { { species = 154, pattern = 0, form = 0 } })
  Assert.isNil(cue:cutInPresentation(), "finished cut-ins leave no draw request")
end

function T.fly_cut_in_keeps_its_variant_until_the_departure_sprites_finish()
  local visibility = {}
  local sounds = {}
  local followerActor = {
    facing = "south",
    getFieldPosition = function() return { fieldX = 10, fieldZ = 12 } end,
    getWorldPosition = function() return { x = 10, y = 0, z = 12 } end,
  }
  local context = {
    setPlayerVisible = playerVisibility(visibility),
    followingMon = { partnerActorId = function() return "follower" end },
    actors = { getById = function() return followerActor end },
  }
  local cue = FieldMoveCue.new(nil, flyContext(context), nil, {
    play = function(_, sequence)
      sounds[#sounds + 1] = sequence
    end,
    playCry = function() end,
  })
  local id = startAdmittedCutIn(cue, 2, "fly_with_follower")
  Assert.equal(cue:blockingRequest().variant, "fly_with_follower")
  local initial = cue:cutInPresentation()
  Assert.equal(initial.showFlySprites, false, "follower Flyer is absent during the source model-effect wait")
  Assert.equal(initial.phase, "fly_follower_model", "the compiled source model plays before Flyer pickup")
  local modelEffectId = cue._cutIn.flyModelEffectId
  Assert.isTrue(cue:reportEffectCompletion(modelEffectId), "the presenter can finish the source follower model")
  for _ = 1, 20 do
    cue:updateFixed()
  end
  Assert.equal(cue:cutInPresentation().phase, "fly_follower_wait", "the source model wait lasts 20 ticks")
  cue:updateFixed()
  local flyer = cue:cutInPresentation()
  Assert.equal(flyer.phase, "fly_follower_departure")
  Assert.isTrue(flyer.showFlySprites, "the generated Flyer appears when pickup begins")
  local startX, startY = flyer.flyerX, flyer.flyerY
  local pickedUp, movedAfterPickup, trainerFollowedFlyer, trainerJumped, cameraZoomed = false, false, false, false, false
  local firstSwoopScale
  local previousFlyerX
  for _ = 1, 300 do
    cue:updateFixed()
    flyer = cue:cutInPresentation()
    if flyer == nil then
      break
    end
    if flyer.trainerSequence == 3 then
      pickedUp = true
      movedAfterPickup = movedAfterPickup or flyer.flyerX ~= previousFlyerX
      trainerFollowedFlyer = trainerFollowedFlyer or flyer.trainerX == flyer.flyerX
    end
    trainerJumped = trainerJumped or (flyer.flyTick >= 12 and flyer.flyTick < 24 and flyer.trainerY ~= 84)
    if firstSwoopScale == nil then
      firstSwoopScale = flyer.flyerScale
    end
    cameraZoomed = cameraZoomed or context.camera.distance < 10
    previousFlyerX = flyer.flyerX
    if cue:isBlockingCueFinished(id) then
      break
    end
  end
  Assert.isTrue(cue:isBlockingCueFinished(id), "the live source tick completes the Fly cut-in")
  Assert.isTrue(startX ~= 128 or startY ~= 104, "the Flyer starts at its source pickup offset")
  Assert.isTrue(pickedUp, "the trainer switches to its pickup sequence")
  Assert.isTrue(movedAfterPickup, "the Flyer advances along the departure path")
  Assert.isTrue(trainerFollowedFlyer, "the trainer rides at the flyer's live horizontal position")
  Assert.equal(firstSwoopScale, 1.3125, "the source 1/16 scale step advances the Flyer gradually")
  Assert.isTrue(trainerJumped, "the source trainer jump runs independently during pickup")
  Assert.isTrue(cameraZoomed, "the pickup owns the source camera zoom")
  Assert.equal(context.camera.distance, 10, "the pickup returns and releases its camera zoom")
  Assert.deepEqual(sounds, { "SEQ_SE_DP_FW019" }, "the pickup sound plays at the source handoff")
  Assert.deepEqual(visibility, { "hide:field:player" }, "Fly pickup hides the trainer when the Flyer reaches it")
  cue:restoreFlyPlayer()
  Assert.deepEqual(visibility, { "hide:field:player", "show:field:player" }, "Fly cleanup restores the trainer")
  Assert.isNil(cue:cutInPresentation())
end

function T.ordinary_fly_cut_in_closes_the_window_and_finishes()
  local visibility = {}
  local actors = {
    hide = function() end,
    show = function() end,
  }
  local cue = FieldMoveCue.new(nil, flyContext({ actors = actors, setPlayerVisible = playerVisibility(visibility) }))
  local id = startAdmittedCutIn(cue, 2, "fly")
  for _ = 1, 400 do
    if cue:isBlockingCueFinished(id) then
      break
    end
    cue:updateFixed()
  end
  Assert.isTrue(cue:isBlockingCueFinished(id), "ordinary Fly must close its window and release the script")
  Assert.isNil(cue:cutInPresentation())
end

function T.ordinary_fly_plays_the_selected_mon_cry_at_the_shared_slowdown_boundary()
  local cries = {}
  local mons = {
    partyMon = function(_, slot)
      return monRecord("PIDGEY", 0, slot)
    end,
    catalog = portraitCatalog,
    partyMonSpecies = function(_, slot)
      return 16 + slot
    end,
  }
  local audio = {
    play = function() end,
    playCry = function(_, species, pattern, form)
      cries[#cries + 1] = { species = species, pattern = pattern, form = form }
    end,
  }
  local visibility = {}
  local cue = FieldMoveCue.new(
    mons,
    flyContext({ actors = { hide = function() end, show = function() end }, setPlayerVisible = playerVisibility(visibility) }),
    nil,
    audio
  )
  local id = startAdmittedCutIn(cue, 2, "fly")
  for _ = 1, 100 do
    if cue:cutInPresentation().phase == "wait_before_exit" then
      break
    end
    cue:updateFixed()
  end
  Assert.deepEqual(cries, { { species = 18, pattern = 0, form = 0 } })
  for _ = 1, 400 do
    if cue:isBlockingCueFinished(id) then
      break
    end
    cue:updateFixed()
  end
  Assert.isTrue(cue:isBlockingCueFinished(id), "ordinary Fly completes its take-off sprites")
  Assert.equal(#cries, 1, "ordinary Fly plays the selected mon cry")
  cue:restoreFlyPlayer()
  Assert.deepEqual(visibility, { "hide:field:player", "show:field:player" }, "Fly cleanup restores the trainer")
end

function T.cut_in_source_clock_waits_until_its_presentation_is_admitted()
  local cue = FieldMoveCue.new(nil, { actors = { hide = function() end, show = function() end } })
  local id = cue:startCutIn(2, "fly")
  local pending = cue:cutInAdmissionRequest()
  local left = pending.left
  Assert.isNil(cue:cutInPresentation(), "pending resources never become drawable")
  cue:updateFixed()
  Assert.equal(cue:cutInAdmissionRequest().left, left, "unprepared cut-in art holds the source clock")
  cue:admitCutIn(id)
  cue:updateFixed()
  Assert.isTrue(cue:cutInPresentation().left < left, "admitted art releases the source clock")
end

function T.cancelling_one_fly_cut_in_restores_player_visibility()
  local visibility = {}
  local actors = {
    hide = function(_, actorId)
      visibility[#visibility + 1] = "hide:" .. actorId
    end,
    show = function(_, actorId)
      visibility[#visibility + 1] = "show:" .. actorId
    end,
  }
  local cue = FieldMoveCue.new(nil, { actors = actors, setPlayerVisible = playerVisibility(visibility) })
  local id = startAdmittedCutIn(cue, 2, "fly")
  for _ = 1, 200 do
    if #visibility > 0 then
      break
    end
    cue:updateFixed()
  end
  Assert.equal(#visibility, 1)
  Assert.isTrue(cue:cancelBlockingCue(id))
  Assert.deepEqual(visibility, {
    "hide:" .. require("libs.hgss.src.actors.FieldPlayerVisual").ACTOR_ID,
    "show:" .. require("libs.hgss.src.actors.FieldPlayerVisual").ACTOR_ID,
  })
  Assert.isNil(cue:cutInPresentation())
  Assert.isTrue(cue:isBlockingCueFinished(id))
end

function T.ordinary_fly_cut_in_owns_its_fade_until_the_warp_takes_the_cover()
  local visibility, sounds = {}, {}
  local actors = {
    hide = function(_, actorId)
      visibility[#visibility + 1] = "hide:" .. actorId
    end,
    show = function(_, actorId)
      visibility[#visibility + 1] = "show:" .. actorId
    end,
  }
  local mons = {
    catalog = portraitCatalog,
    partyMon = function(_, slot)
      return monRecord("PIDGEY", 0, slot)
    end,
    partyMonSpecies = function(_, slot)
      return 16 + slot
    end,
  }
  local context = flyContext({ actors = actors, setPlayerVisible = playerVisibility(visibility) })
  local cue = FieldMoveCue.new(mons, context, nil, {
    play = function(_, sound)
      sounds[#sounds + 1] = sound
    end,
    playCry = function() end,
  })
  local id = startAdmittedCutIn(cue, 2, "fly")
  for _ = 1, 200 do
    local status = cue:cutInPresentation()
    if status.phase == "fly_takeoff" then
      break
    end
    cue:updateFixed()
  end
  Assert.equal(cue:cutInPresentation().phase, "fly_takeoff")
  Assert.deepEqual(visibility, { "hide:" .. require("libs.hgss.src.actors.FieldPlayerVisual").ACTOR_ID })
  for _ = 1, 200 do
    if cue:cutInPresentation().phase == "fly_wait_before_pickup" then
      break
    end
    cue:updateFixed()
  end
  Assert.equal(cue:cutInPresentation().phase, "fly_wait_before_pickup")
  for _ = 1, 20 do
    cue:updateFixed()
  end
  for _ = 1, 100 do
    if cue:cutInPresentation().trainerSequence == 3 then
      break
    end
    cue:updateFixed()
  end
  Assert.equal(cue:cutInPresentation().trainerSequence, 3)
  Assert.deepEqual(sounds, { "SEQ_SE_DP_FW019" })
  for _ = 1, 100 do
    if cue:cutInPresentation() == nil then
      break
    end
    cue:updateFixed()
  end
  Assert.isNil(cue:cutInPresentation(), "the cut-in retires after its trainer and flyer choreography")
  Assert.isTrue(cue:isBlockingCueFinished(id), "ordinary Fly finishes its source fade before the warp")
  Assert.equal(#context.fadeStarts, 1, "the cut-in starts one source white fade")
  Assert.equal(context.fadeStarts[1].screenScope, "main")
  Assert.equal(cue:takeFlyFadeLease(), 1, "the completed cut-in transfers its cover lease to the warp")
  Assert.equal(visibility[1], "hide:" .. require("libs.hgss.src.actors.FieldPlayerVisual").ACTOR_ID)
  cue:cancelAll()
  Assert.equal(visibility[2], "show:" .. require("libs.hgss.src.actors.FieldPlayerVisual").ACTOR_ID)
end

function T.fly_landing_advances_and_restores_the_player_on_its_source_ticks()
  local visibility = {}
  local actors = {
    hide = function(_, actorId)
      visibility[#visibility + 1] = "hide:" .. actorId
    end,
    show = function(_, actorId)
      visibility[#visibility + 1] = "show:" .. actorId
    end,
  }
  local cue = FieldMoveCue.new(nil, { actors = actors, setPlayerVisible = playerVisibility(visibility) })
  cue:startLanding()
  Assert.deepEqual(visibility, { "hide:field:player" })
  for _ = 1, 8 do
    cue:updateFixed()
  end
  Assert.equal(cue:landingPresentation().phase, "climb", "the swoop ends when its source radius reaches zero")
  for _ = 1, 18 do
    cue:updateFixed()
  end
  Assert.isTrue(cue:landingClimbStarted())
  Assert.equal(cue:landingPresentation().phase, "flyaway_delay")
  for _ = 1, 20 do
    cue:updateFixed()
  end
  Assert.equal(cue:landingPresentation().phase, "flyaway", "the source waits before recreating the departing flyer")
  for _ = 1, 12 do
    cue:updateFixed()
  end
  Assert.equal(cue:landingPresentation().phase, "show_player")
  for _ = 1, 8 do
    cue:updateFixed()
  end
  Assert.deepEqual(visibility, { "hide:field:player", "show:field:player" })
  Assert.isFalse(cue:landingDone())
  for _ = 1, 9 do
    cue:updateFixed()
  end
  Assert.isTrue(cue:landingDone())
end

function T.field_effect_cues_capture_the_live_actor_anchor_and_facing()
  local follower = {
    facing = "east",
    getFieldPosition = function()
      return { fieldX = 8, fieldZ = 11 }
    end,
    getWorldPosition = function()
      return { x = 8.25, y = 1.5, z = 11.75 }
    end,
  }
  local actors = {
    partnerId = function()
      return "field:partner"
    end,
    getById = function(_, actorId)
      Assert.equal(actorId, "field:partner")
      return follower
    end,
  }
  local followingMon = {
    partnerActorId = function()
      return "field:partner"
    end,
    setMovementPaused = function() end,
    canJumpOnSpot = function()
      return true
    end,
  }
  local player = {
    committedAnchor = function()
      return { fieldX = 3, fieldZ = 4, worldY = 0, facing = "north" }
    end,
    renderPositionInto = function(_, out)
      out.x, out.y, out.z = 3.5, 0, 4.5
      return out
    end,
  }
  local cameraOffset
  local camera = {
    startHeadbuttStrike = function(_, offset)
      cameraOffset = offset
    end,
    advanceHeadbuttStrike = function() end,
    endHeadbuttStrike = function() end,
  }
  local cue = FieldMoveCue.new(nil, {
    actors = actors,
    followingMon = followingMon,
    player = player,
    cameraOf = function()
      return camera
    end,
  })
  local completed = false
  local id = cue:startEffect(5, function()
    completed = true
  end)
  Assert.deepEqual(cue:effectRequests()[1], {
    id = id,
    kind = "field_move_effect",
    effect = 5,
    move = "headbutt",
    actor = "follower",
    actorId = "field:partner",
    anchor = {
      fieldX = 8,
      fieldZ = 11,
      worldY = 1.5,
      facing = "east",
      worldPosition = { x = 8.25, y = 1.5, z = 11.75 },
    },
  })
  Assert.deepEqual(cameraOffset, { x = 0, y = 0, z = -0.5 }, "retail Headbutt uses player facing for both origins")
  cue:finishEffect(id)
  Assert.isTrue(completed)
  cue:startFollowerGesture("jump", 2)
  Assert.deepEqual(cue:blockingRequest(), {
    id = 1,
    kind = "follower_gesture",
    gesture = "jump",
    a = 2,
    actorId = "field:partner",
    anchor = {
      fieldX = 8,
      fieldZ = 11,
      worldY = 1.5,
      facing = "east",
      worldPosition = { x = 8.25, y = 1.5, z = 11.75 },
    },
  })
end

function T.player_following_effects_read_the_player_published_after_a_map_swap()
  local function playerAt(fieldX, fieldZ)
    return {
      committedAnchor = function()
        return { fieldX = fieldX, fieldZ = fieldZ, worldY = 2, facing = "west" }
      end,
      renderPositionInto = function(_, out)
        out.x, out.y, out.z = fieldX + 0.5, 2, fieldZ + 0.5
        return out
      end,
    }
  end
  local cue = FieldMoveCue.new(nil, { player = playerAt(1, 2) }, {
    modelByMove = { cut = "cut-model" },
    models = { { key = "cut-model", animations = { { frameCount = 2 } } } },
  })
  cue:startFieldEffect({ move = "cut", loop = true, onFinished = function() end, actor = "player", followActor = true })
  cue:setPlayer(playerAt(8, 9))
  local presentation = cue:effectPresentations()[1]
  Assert.equal(presentation.anchor.fieldX, 8)
  Assert.equal(presentation.anchor.fieldZ, 9)
  Assert.deepEqual(presentation.anchor.worldPosition, { x = 8.5, y = 2, z = 9.5 })
end

function T.discovery_emote_uses_the_field_source_tick_and_publishes_a_draw_record()
  local player = {
    committedAnchor = function()
      return { fieldX = 3, fieldZ = 4, worldY = 0, facing = "north" }
    end,
    renderPositionInto = function(_, out)
      out.x, out.y, out.z = 3.5, 0, 4.5
      return out
    end,
  }
  local cue = FieldMoveCue.new(nil, { player = player })
  local completed = false
  cue:startEmoteMark(false, function()
    completed = true
  end)
  for tick = 1, 32 do
    cue:updateFixed()
    Assert.equal(cue:emotePresentation().tick, tick)
    Assert.isFalse(completed, "the source mark remains live through the 32nd update")
  end
  Assert.deepEqual(cue:emotePresentation(), {
    actorId = "field:player",
    anchor = { fieldX = 3, fieldZ = 4, worldY = 0, facing = "north", worldPosition = { x = 3.5, y = 0, z = 4.5 } },
    kind = "exclamation",
    tick = 32,
  })
  cue:updateFixed()
  Assert.isTrue(completed, "the source completion releases the discovery task")
  Assert.isNil(cue:emotePresentation())
  Assert.isTrue(cue:isBlockingCueFinished())
end

function T.follower_jump_gesture_runs_each_real_actor_motion_before_unblocking()
  local actor = {
    facing = "south",
    getFieldPosition = function()
      return { fieldX = 1, fieldZ = 1 }
    end,
    getWorldPosition = function()
      return { y = 0 }
    end,
  }
  local action
  local actions = {}
  local actors = {
    getById = function(_, actorId)
      Assert.equal(actorId, "field:partner")
      return actor
    end,
    isScriptedMoving = function()
      return action ~= nil
    end,
    beginScriptedAction = function(_, actorId, descriptor)
      Assert.equal(actorId, "field:partner")
      Assert.isNil(action, "a gesture starts only after the prior actor action settled")
      action = {
        descriptor = descriptor,
        duration = require("libs.hgss.src.script.tasks.MovementCalibration").actionTicks(descriptor),
        progress = 0,
      }
      actions[#actions + 1] = descriptor
    end,
    advanceScriptedAction = function(_, actorId, progress, duration)
      Assert.equal(actorId, "field:partner")
      Assert.equal(duration, action.duration)
      Assert.equal(progress, action.progress + 1)
      action.progress = progress
    end,
    commitScriptedAction = function(_, actorId)
      Assert.equal(actorId, "field:partner")
      action = nil
    end,
  }
  local movementPauses = {}
  local cue = FieldMoveCue.new(nil, {
    actors = actors,
    followingMon = {
      partnerActorId = function()
        return "field:partner"
      end,
      setMovementPaused = function(_, paused)
        movementPauses[#movementPauses + 1] = paused
      end,
      canJumpOnSpot = function()
        return true
      end,
    },
    player = {
      committedAnchor = function()
        return { fieldX = 1, fieldZ = 1, worldY = 0, facing = "south" }
      end,
    },
  })
  cue:startFollowerGesture("jump", 2)
  for _ = 1, 26 do
    cue:updateFixed()
  end
  Assert.isTrue(cue:isBlockingCueFinished(), "both source jump cycles release the cue")
  Assert.equal(#actions, 4, "two jumps each retain their source delay action")
  Assert.deepEqual(movementPauses, { true, false }, "the follower task pauses and resumes autonomous movement")
  for index, descriptor in ipairs(actions) do
    if index % 2 == 1 then
      Assert.deepEqual(descriptor, { action = "jump", direction = "south", distance = "zero", speed = "fast" })
    else
      Assert.deepEqual(descriptor, { action = "delay", ticks = 4 })
    end
  end
end

function T.map_swap_cancellation_releases_a_gesture_after_its_follower_is_disposed()
  local actor = {
    facing = "south",
    getFieldPosition = function()
      return { fieldX = 1, fieldZ = 1 }
    end,
    getWorldPosition = function()
      return { y = 0 }
    end,
  }
  local live = true
  local canceled = 0
  local actors = {
    getById = function()
      return live and actor or nil
    end,
    beginScriptedAction = function() end,
    isScriptedMoving = function()
      return true
    end,
    cancelScriptedMovement = function()
      canceled = canceled + 1
    end,
  }
  local pauses = {}
  local cue = FieldMoveCue.new(nil, {
    actors = actors,
    followingMon = {
      partnerActorId = function()
        return "field:partner"
      end,
      setMovementPaused = function(_, paused)
        pauses[#pauses + 1] = paused
      end,
      canJumpOnSpot = function()
        return true
      end,
    },
    player = {
      committedAnchor = function()
        return { fieldX = 1, fieldZ = 1, worldY = 0, facing = "south" }
      end,
    },
  })
  local id = cue:startFollowerGesture("jump", 1)
  live = false
  cue:cancelBlockingCue(id)
  Assert.equal(canceled, 0, "cleanup does not address an actor retired by the map swap")
  Assert.deepEqual(pauses, { true, false }, "the surviving follower owner releases the gesture pause")
  Assert.isTrue(cue:isBlockingCueFinished(id))
end

function T.follower_grow_shrink_uses_the_source_scale_curve_and_releases_at_30_ticks()
  local scales = {}
  local cleared = false
  local actor = {
    facing = "south",
    getFieldPosition = function()
      return { fieldX = 1, fieldZ = 1 }
    end,
    getWorldPosition = function()
      return { y = 0 }
    end,
  }
  local cue = FieldMoveCue.new(nil, {
    actors = {
      getById = function()
        return actor
      end,
      setBillboardPresentationScale = function(_, _, scale)
        scales[#scales + 1] = scale
      end,
      clearBillboardPresentationScale = function()
        cleared = true
      end,
    },
    followingMon = {
      partnerActorId = function()
        return "field:partner"
      end,
    },
  })
  cue:startFollowerGesture("grow_shrink")
  for tick = 1, 30 do
    cue:updateFixed()
    Assert.isFalse(cue:isBlockingCueFinished())
    if tick == 10 then
      Assert.equal(scales[10], 1.5)
    end
    if tick == 20 then
      Assert.equal(scales[20], 1.5)
    end
  end
  Assert.isTrue(cleared, "the 30th update writes the source base scale")
  Assert.equal(#scales, 30)
  Assert.equal(scales[30], 1)
  cue:updateFixed()
  Assert.isTrue(cue:isBlockingCueFinished())
  Assert.isTrue(cleared)
  Assert.equal(#scales, 30)
  Assert.equal(scales[30], 1)
end

function T.follower_flash_blends_to_white_and_back_using_source_step_period()
  local blends = {}
  local actor = {
    facing = "west",
    getFieldPosition = function()
      return { fieldX = 1, fieldZ = 1 }
    end,
    getWorldPosition = function()
      return { y = 0 }
    end,
  }
  local cue = FieldMoveCue.new(nil, {
    actors = {
      getById = function()
        return actor
      end,
      setPresentationPaletteFade = function(_, _, amount)
        blends[#blends + 1] = amount
      end,
      clearPresentationPaletteFade = function(_, _)
        blends[#blends + 1] = 0
      end,
    },
    followingMon = {
      partnerActorId = function()
        return "field:partner"
      end,
      isPartnerVisible = function()
        return true
      end,
    },
  })
  cue:startFollowerGesture("flash", 16, 2)
  cue:updateFixed()
  Assert.equal(blends[1], 16, "one source step reaches white")
  cue:updateFixed()
  cue:updateFixed()
  Assert.isFalse(cue:isBlockingCueFinished(), "the source period separates palette changes")
  cue:updateFixed()
  Assert.equal(blends[2], 0, "the reverse step restores the original palette")
  Assert.isFalse(cue:isBlockingCueFinished(), "the source task owns one terminal update")
  cue:updateFixed()
  Assert.isTrue(cue:isBlockingCueFinished())
end

function T.follower_flash_is_a_noop_when_the_retail_task_would_not_start()
  local cue = FieldMoveCue.new(nil, {
    followingMon = {
      isPartnerVisible = function()
        return false
      end,
    },
  })
  local id = cue:startFollowerGesture("flash", 16, 2)
  Assert.isTrue(cue:isBlockingCueFinished(id), "an inactive or hidden follower starts no task")
end

function T.follower_jump_is_skipped_for_species_rejected_by_the_retail_task()
  local cue = FieldMoveCue.new(nil, {
    followingMon = {
      canJumpOnSpot = function()
        return false
      end,
    },
  })
  local id = cue:startFollowerGesture("jump", 2)
  Assert.isTrue(cue:isBlockingCueFinished(id))
end

function T.effects_complete_individually_without_crossing_script_results()
  local cue = FieldMoveCue.new()
  local completed = {}
  local first = cue:startEffect(1, function()
    completed[#completed + 1] = "rock_smash"
  end)
  local second = cue:startEffect(5, function()
    completed[#completed + 1] = "headbutt"
  end)
  Assert.equal(first, 1)
  Assert.equal(second, 2)
  Assert.deepEqual(cue:effectRequests(), {
    { id = 1, kind = "field_move_effect", effect = 1, move = "rock_smash", actor = "player" },
    { id = 2, kind = "field_move_effect", effect = 5, move = "headbutt", actor = "follower" },
  })
  cue:finishEffect(2)
  Assert.deepEqual(completed, { "headbutt" })
  cue:finishEffect(1)
  Assert.deepEqual(completed, { "headbutt", "rock_smash" })
end

function T.cancelled_effects_cannot_publish_a_late_script_result()
  local cue = FieldMoveCue.new()
  local completed = false
  local id = cue:startEffect(0, function()
    completed = true
  end)
  cue:cancelEffect(id)
  Assert.isFalse(completed, "cancel drops the stale script callback")
  Assert.equal(#cue:effectRequests(), 0)
  Assert.throws(function()
    cue:finishEffect(id)
  end, "a retired effect cannot publish after cancellation")
end

return { tests = T }
