-- The Olivine lighthouse light-up (src/field/script_field_effects.c
-- Task_ShowLighthouseLightUp): the beam animation with its timed sounds,
-- the white fade out, the light switch under cover of the fade, and the
-- fade back in, as one blocking script task.

local Assert = require("tests.support.Assert")
local LighthouseLightUp = require("libs.hgss.src.field.LighthouseLightUp")

local T = {}

local function newHost(withModel, switchAreaLight)
  local host = { sounds = {}, pitched = {}, foreground = "script-a", currentTick = 0, switchTicks = {} }
  host.audio = {
    play = function(_, sequence)
      host.sounds[#host.sounds + 1] = sequence
    end,
    playPitched = function(_, sequence, pitch)
      host.pitched[#host.pitched + 1] = { sequence = sequence, pitch = pitch }
    end,
  }
  host.beam = {
    started = 0,
    updates = 0,
    disposals = 0,
    start = function(self)
      self.started = self.started + 1
    end,
    updateFixed = function(self)
      self.updates = self.updates + 1
    end,
    dispose = function(self)
      self.disposals = self.disposals + 1
    end,
  }
  local factory = nil
  if withModel ~= false then
    factory = {
      beam = function()
        return host.beam
      end,
    }
  end
  host.effect = LighthouseLightUp.new({
    audio = host.audio,
    foregroundScript = function()
      return host.foreground
    end,
    switchAreaLight = switchAreaLight,
  })
  host.effect:setModelFactory(factory)
  return host
end

local function runToComplete(effect, maxTicks)
  for _ = 1, maxTicks or 400 do
    if not effect:isRunning() then
      return
    end
    local status = effect:step()
    Assert.equal(status, status == "complete" and "complete" or "riding", "step answers the task protocol")
  end
  Assert.isFalse(effect:isRunning(), "the light-up completes")
end

local function soundCounts(host)
  local counts = {}
  for _, sequence in ipairs(host.sounds) do
    counts[sequence] = (counts[sequence] or 0) + 1
  end
  return counts
end

function T.the_light_up_runs_its_source_phases_to_completion()
  local host = newHost()
  host.effect:begin("lighthouse")
  Assert.isTrue(host.effect:isRunning())
  Assert.isFalse(host.effect:isStableForSave(), "a running light-up is not stable for save")
  runToComplete(host.effect)
  Assert.isFalse(host.effect:isStableForSave(), "the owner frame still holds its completed cinematic")
  host.foreground = nil
  Assert.isTrue(host.effect:isStableForSave(), "a finished light-up is stable once its frame ended")
  Assert.equal(host.beam.started, 1, "the beam animation starts once")
  Assert.equal(host.beam.disposals, 1, "the beam model unloads at the light switch")
  local counts = soundCounts(host)
  Assert.equal(counts["SEQ_SE_DP_FW411"] + #host.pitched, 6, "the charge sound plays at the six source timers")
  Assert.equal(counts["SEQ_SE_DP_F207"], 1, "the lamp sound joins it once")
  local pitches = {}
  for _, entry in ipairs(host.pitched) do
    pitches[#pitches + 1] = entry.pitch
    Assert.equal(entry.sequence, "SEQ_SE_DP_FW411")
  end
  Assert.deepEqual(pitches, { 64, 128, 192 }, "the charge rises a semitone per stage from timer 60")
end


function T.the_beam_stands_at_the_lamp_and_presents_its_model()
  local host = newHost()
  host.effect:begin("lighthouse")
  host.effect:step()
  local presentation = host.effect:presentation()
  Assert.equal(#presentation.parts, 1, "the running beam presents one part")
  Assert.equal(presentation.parts[1].x, -7.5, "the lamp position in centred world tiles")
  Assert.equal(presentation.parts[1].z, -6)
  Assert.equal(presentation.parts[1].y, 0, "the lamp stands at the source ground height")
  Assert.equal(presentation.parts[1].model, host.beam)
end

-- One observed run carries every tick landmark: the fade reaches full
-- white before the beam unloads, the area light switches on the unload
-- tick and never before, and the totals match the source task.
function T.the_switch_lands_on_the_final_tick_under_full_white()
  local host
  host = newHost(true, function()
    host.switchTicks[#host.switchTicks + 1] = host.currentTick
  end)
  host.effect:begin("lighthouse")
  local ticks, peakTick, disposalTick, sawFade = 0, nil, nil, false
  while host.effect:isRunning() and ticks < 400 do
    ticks = ticks + 1
    host.currentTick = ticks
    host.effect:step()
    local alpha = host.effect:presentation().whiteFadeAlpha
    if alpha ~= nil then
      sawFade = true
      if alpha >= 1 and peakTick == nil then
        peakTick = ticks
      end
    end
    if host.beam.disposals == 1 and disposalTick == nil then
      disposalTick = ticks
      Assert.deepEqual(host.switchTicks, { ticks }, "the area light switches on the beam-unload tick, never before")
    end
    if ticks < 202 then
      Assert.deepEqual(host.switchTicks, {}, "the area light does not switch before the final switch tick")
    end
  end
  -- load 1 + animate 91 + wait-fade-out 49 + switch 61 + wait-fade-in 19:
  -- each wait is its steps x framesPerStep plus the cleanup and poll ticks
  -- (the task polls before the frame's fade update runs).
  Assert.equal(ticks, 221, "the light-up lasts the source task's 221 ticks")
  Assert.isTrue(sawFade, "the light-up fades white")
  Assert.equal(peakTick, 139, "full white lands on fade-out step 24 (1+91+47), held through cleanup and poll")
  Assert.equal(disposalTick, 202, "the beam unloads on the final switch tick (1+91+49+61)")
  Assert.isTrue(disposalTick >= peakTick, "the beam unloads only under the white fade")
  Assert.deepEqual(host.switchTicks, { 202 }, "the area light switches exactly once, on the final switch tick")
  Assert.isNil(host.effect:presentation().whiteFadeAlpha, "the fade ends clear")
end

function T.the_white_fade_follows_the_truncated_brightness_ladder()
  local host = newHost()
  host.effect:begin("lighthouse")
  local function steps(count)
    for _ = 1, count do
      host.effect:step()
    end
  end
  local function alpha()
    return host.effect:presentation().whiteFadeAlpha
  end
  steps(1 + 91)
  Assert.equal(alpha(), 0, "the fade-out begins clear")
  steps(2)
  Assert.equal(alpha(), 0, "step 1 truncates to brightness 0 (85/128)")
  steps(1)
  Assert.equal(alpha(), 1 / 16, "step 2 reaches brightness 1 (170/128)")
  steps(49 - 3 + 61)
  Assert.equal(alpha(), 1, "the switch ends still white")
  steps(1)
  Assert.equal(alpha(), 15 / 16, "fade-in step 1 drops one ladder rung (delta -113)")
  steps(1)
  Assert.equal(alpha(), 14 / 16, "fade-in step 2 reaches brightness 14")
  steps(15)
  Assert.equal(alpha(), 0, "fade-in step 17 truncates to brightness 0")
  Assert.isTrue(host.effect:isRunning(), "cleanup and poll ticks still brand the wait out")
end

function T.the_beam_clips_freeze_through_the_light_switch()
  local host = newHost()
  host.effect:begin("lighthouse")
  host.effect:updatePresentation()
  Assert.equal(host.beam.updates, 0, "the load state advances no clips")
  host.effect:step()
  for _ = 1, 91 do
    host.effect:updatePresentation()
    host.effect:step()
  end
  local afterAnimate = host.beam.updates
  Assert.isTrue(afterAnimate > 0, "the animate state advances the clips")
  for _ = 1, 49 do
    host.effect:updatePresentation()
    host.effect:step()
  end
  Assert.equal(host.beam.updates, afterAnimate + 49, "the wait-fade-out state still advances the clips")
  for _ = 1, 61 do
    host.effect:updatePresentation()
    host.effect:step()
  end
  Assert.equal(host.beam.updates, afterAnimate + 49, "the clips freeze through SWITCH_LIGHT")
  Assert.equal(host.beam.disposals, 1, "the beam unloads on the final switch tick")
end

function T.a_second_light_up_cannot_start_over_a_running_one()
  local host = newHost()
  host.effect:begin("lighthouse")
  Assert.throws(function()
    host.effect:begin("lighthouse")
  end, "one light-up owns the field at a time")
  Assert.throws(function()
    host.effect:begin("something_else")
  end, "unknown actions are refused")
end

function T.cancelling_releases_the_beam_and_its_start_sound_path()
  local host = newHost()
  host.effect:begin("lighthouse")
  for _ = 1, 10 do
    host.effect:step()
  end
  host.effect:cancelRide("test")
  Assert.isFalse(host.effect:isRunning())
  Assert.equal(host.beam.disposals, 1, "the beam model releases exactly once")
  host.effect:dispose()
  Assert.equal(host.beam.disposals, 1, "a repeated dispose stays clean")
  Assert.isNil(host.effect:presentation().parts, "a cancelled light-up presents no beam")
end

function T.without_a_model_factory_the_cinematic_still_runs_headless()
  local host = newHost(false)
  host.effect:begin("lighthouse")
  runToComplete(host.effect)
  Assert.equal(soundCounts(host)["SEQ_SE_DP_FW411"] + #host.pitched, 6, "the sounds still play without a presented beam")
end

return { tests = T }
