-- Lance's fly-with-object effect owns real model players and the flyer state
-- producer. Waiting consumers read readiness/status; they never advance them.
-- Source reference: src/field/field_move_cut_in_effects.c (CutInFlyer_*),
-- asm/field_move_effects_data.s (gCutInFlyWithObjectTrainerPos = (128,84),
-- gCutInFlyerPickUpPos = (128,104), FX32_ONE = 4096).

local Assert = require("tests.support.Assert")
local AnimationPlayer = require("libs.hgss.src.presentation.AnimationPlayer")
local LanceDepartureEffect = require("libs.hgss.src.presentation.LanceDepartureEffect")

local T = {}

local function modelHandle()
  local plays, stopped, disposed = {}, 0, 0
  local model = {}
  function model:play(id, opts)
    local frames = id == "joint" and 2 or 3
    local player = AnimationPlayer.new({ frameCount = frames })
    player.loopMode = opts.loopMode
    local handle = { player = player }
    plays[#plays + 1] = handle
    return handle
  end
  function model:stop(handle)
    for index, candidate in ipairs(plays) do
      if candidate == handle then
        table.remove(plays, index)
        stopped = stopped + 1
        return 1
      end
    end
    return 0
  end
  function model:updateFixed()
    for _, handle in ipairs(plays) do
      handle.player:updateFixed()
    end
  end
  function model:dispose()
    disposed = disposed + 1
  end
  return model, function()
    return disposed, stopped
  end
end

-- Each generated frame owns its duration; the leaf derives the frame clock
-- from the frames so no parallel array can drift between compositions.
---@param durations integer[]
---@return table[] frames carrying their durations
local function framesFor(durations)
  local frames = {}
  for _, duration in ipairs(durations) do
    frames[#frames + 1] = { duration = duration }
  end
  return frames
end

---@param swoop integer[]
---@param pickup integer[]
---@return table sequences 1 and 3 in generated record shape
local function sequencesFor(swoop, pickup)
  return {
    [1] = { frames = framesFor(swoop), playMode = "forward_loop", loopStartFrameIdx = 0 },
    [3] = { frames = framesFor(pickup), playMode = "forward_loop", loopStartFrameIdx = 0 },
  }
end

function T.resource_readiness_and_flyer_status_come_from_the_effect_owner()
  local model, counts = modelHandle()
  local effect = LanceDepartureEffect.new({
    model = model,
    clipIds = { "joint", "color" },
    trainerSequences = sequencesFor({ 1, 1 }, { 2, 2 }),
  })
  Assert.isFalse(effect:spritesReady(), "sprite transfer starts cold")
  effect:loadSpriteGraphics()
  effect:updateFixed()
  Assert.isTrue(effect:spritesReady(), "the resource owner publishes transfer completion")
  effect:createTrainer()
  local trainer = effect:snapshot().trainer
  Assert.isTrue(trainer.visible)
  Assert.equal(trainer.x, 128, "the trainer starts from the source origin with zero offset")
  Assert.equal(trainer.y, 84, "the trainer starts from the source origin with zero offset")
  Assert.equal(trainer.sequence, 1, "the swoop uses native sequence 1")

  effect:showOtherObject({ x = 4, y = 0, z = 6 })
  Assert.isFalse(effect:isModelDone(), "the model effect waits for its real players")
  for _ = 1, 2 do
    effect:updateFixed()
  end
  -- Native CutInModelEffect_Update gates completion on animation slot 1
  -- (member 0xa5 joint) only; the longer color channel may still be playing.
  Assert.isTrue(effect:isModelDone(), "the joint channel gates model completion")
  effect:releaseModel()

  Assert.isFalse(effect:flyerReady(), "fly graphics have a separate transfer")
  effect:loadFlyGraphics()
  effect:updateFixed()
  Assert.isTrue(effect:flyerReady())
  Assert.isNil(effect:flyerStatus(), "no flyer exists before CreateFlyer")
  effect:createFlyer()
  Assert.equal(effect:flyerStatus(), 0, "CreateFlyer owns a hidden flyer")
  local created = effect:snapshot().flyer
  Assert.equal(created.x, 128, "the flyer starts from the source pickup origin")
  Assert.equal(created.y, 104, "the flyer starts from the source pickup origin")
  effect:startPickup()
  Assert.equal(effect:flyerStatus(), 1, "StartFlyerPickUp publishes the pickup state")

  local sawAirborne = false
  for _ = 1, 200 do
    effect:updateFixed()
    local status = effect:flyerStatus()
    if status == 3 then
      sawAirborne = true
      Assert.equal(
        effect:trainerSequence(),
        3,
        "the pickup switches the trainer to native sequence 3"
      )
      break
    end
  end
  Assert.isTrue(sawAirborne, "the real flyer effect passes through status 3")
  for _ = 1, 200 do
    effect:updateFixed()
    if effect:flyerStatus() == 2 then
      break
    end
  end
  Assert.equal(effect:flyerStatus(), 2, "the same effect later publishes status 2")
  Assert.isTrue(effect:snapshot().flyer.visible)
  -- The terminal status is inert until destruction: repeated ticks neither
  -- advance nor fault.
  for _ = 1, 5 do
    effect:updateFixed()
  end
  Assert.equal(effect:flyerStatus(), 2, "the completed flyer stays inert without a consumer")
  effect:destroyFlyer()
  Assert.isNil(effect:flyerStatus(), "DestroyFlyer releases the effect")
  effect:dispose()
  local disposed, stopped = counts()
  Assert.equal(disposed, 1, "the model handle releases exactly once")
  Assert.equal(stopped, 2, "releaseModel stops both real model attachments")
end

function T.origins_use_the_trainer_offset_for_zero_and_asymmetric_inputs()
  local model = modelHandle()
  local function effectFor(offset)
    return LanceDepartureEffect.new({
      model = model,
      clipIds = { "joint" },
      trainerSequences = sequencesFor({ 1 }, { 1 }),
      screenOffset = offset,
    })
  end
  local zero = effectFor({ x = 0, z = 0 })
  zero:loadSpriteGraphics()
  zero:updateFixed()
  zero:createTrainer()
  Assert.equal(zero:snapshot().trainer.x, 128, "zero offset keeps the trainer origin")
  Assert.equal(zero:snapshot().trainer.y, 84, "zero offset keeps the trainer origin")
  zero:loadFlyGraphics()
  zero:updateFixed()
  zero:createFlyer()
  Assert.equal(zero:snapshot().flyer.x, 128, "zero offset keeps the flyer origin")
  Assert.equal(zero:snapshot().flyer.y, 104, "zero offset keeps the flyer origin")
  zero:startPickup()
  local started = zero:snapshot().flyer
  Assert.isTrue(started.x > 128, "the swoop starts off-origin along 315 degrees")
  Assert.isTrue(started.y < 104, "the swoop starts off-origin along 225 degrees")

  local offset = effectFor({ x = 16, z = -32 })
  offset:loadSpriteGraphics()
  offset:updateFixed()
  offset:createTrainer()
  Assert.equal(offset:snapshot().trainer.x, 144, "the trainer origin carries the Lance offset")
  Assert.equal(offset:snapshot().trainer.y, 52, "the trainer origin carries the Lance offset")
  offset:loadFlyGraphics()
  offset:updateFixed()
  offset:createFlyer()
  Assert.equal(offset:snapshot().flyer.x, 144, "the flyer origin carries the Lance offset")
  Assert.equal(offset:snapshot().flyer.y, 72, "the flyer origin carries the Lance offset")
end

-- The pickup sequence owns its own frame clock: after the switch the trainer
-- advances on sequence 3's durations, not sequence 1's. The two sequences
-- deliberately differ so a label-only assertion cannot pass.
function T.pickup_advances_on_its_own_frame_clock()
  local model = modelHandle()
  local effect = LanceDepartureEffect.new({
    model = model,
    clipIds = { "joint" },
    trainerSequences = sequencesFor({ 1, 1 }, { 3, 3 }),
  })
  effect:loadSpriteGraphics()
  effect:updateFixed()
  effect:createTrainer()
  -- The swoop clock advances every tick: one update moves to frame 2.
  effect:updateFixed()
  Assert.equal(effect:snapshot().trainer.frame, 2, "the swoop uses its own fast clock")
  effect:setTrainerSequence(3)
  Assert.equal(effect:trainerSequence(), 3, "the pickup selects native sequence 3")
  Assert.equal(effect:snapshot().trainer.frame, 1, "the switch restarts the frame clock")
  -- Sequence 3 holds each frame for 3 ticks: two updates stay on frame 1.
  effect:updateFixed()
  effect:updateFixed()
  Assert.equal(effect:snapshot().trainer.frame, 1, "the pickup uses its own slow clock")
  effect:updateFixed()
  Assert.equal(effect:snapshot().trainer.frame, 2, "the pickup advances on its own durations")
end

function T.missing_or_unknown_trainer_sequences_are_construction_faults()
  local model = modelHandle()
  local missing = {
    [1] = { frames = framesFor({ 1 }), playMode = "forward_loop", loopStartFrameIdx = 0 },
  }
  local ok, err = pcall(LanceDepartureEffect.new, {
    model = model,
    clipIds = { "joint" },
    trainerSequences = missing,
  })
  Assert.isFalse(ok, "a missing pickup sequence faults instead of falling back")
  Assert.notNil(tostring(err):find("sequence 3", 1, true), "the fault names the missing sequence")
  local effect = LanceDepartureEffect.new({
    model = model,
    clipIds = { "joint" },
    trainerSequences = sequencesFor({ 1 }, { 1 }),
  })
  local switched, switchErr = pcall(effect.setTrainerSequence, effect, 5)
  Assert.isFalse(switched, "an unknown sequence faults instead of reusing sequence 1")
  Assert.notNil(tostring(switchErr):find("sequence 5", 1, true), "the fault names the unknown sequence")
end

return { tests = T }
