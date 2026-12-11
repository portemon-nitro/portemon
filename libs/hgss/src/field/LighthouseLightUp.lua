-- The Olivine lighthouse light-up (src/field/script_field_effects.c
-- Task_ShowLighthouseLightUp): the blocking cinematic the lighthouse script
-- runs before Jasmine returns to her gym. The beam model loads over the
-- lamp, charges through its timed sounds (rising in pitch from timer 60),
-- fades the screen white while the beam unloads and the area light
-- switches, then fades back in with the lamp lit. Every phase boundary
-- follows the source task tick for tick.
--
-- The beam model is presented source footage (the legend archive's first
-- model and its two records); a composition without it presents nothing
-- while the sounds, fades and phase timing stay exact.

local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")

---@class LighthouseLightUpBeam
---@field start fun(self: LighthouseLightUpBeam)
---@field updateFixed fun(self: LighthouseLightUpBeam)
---@field dispose fun(self: LighthouseLightUpBeam)
---@field record table<string, unknown>? the renderer's pooled record drawItems reads

---@class LighthouseLightUpModelFactory
---@field beam (fun(): LighthouseLightUpBeam)? creates the lamp beam model instance

---@class LighthouseLightUpOptions
---@field audio table<string, unknown> the source audio host the charge sounds play through
---@field foregroundScript (fun(): string|nil)? reads the script frame that owns the field
---@field switchAreaLight (fun())? switches the area light to its second profile on the final switch tick

---@class LighthouseLightUp.Presentation
---@field parts table<string, unknown>[]? the beam placement while it stands
---@field whiteFadeAlpha number? the white palette fade within 0..1

---@class LighthouseLightUp
---@field private _audio table<string, unknown>
---@field private _foregroundScript (fun(): string|nil)?
---@field private _switchAreaLight (fun())?
---@field private _ownerScript string? the script frame that started the light-up
---@field private _modelFactory LighthouseLightUpModelFactory|nil
---@field private _beam LighthouseLightUpBeam|nil the live beam model instance
---@field private _phase string? the running source task phase
---@field private _timer integer ticks in the animate/switch phase
---@field private _seTimer integer charge-sound timer of the source task
---@field private _fadeTick integer ticks into the running palette fade
local LighthouseLightUp = {}
LighthouseLightUp.__index = LighthouseLightUp

-- The lamp anchor in centred world tiles (one unit per tile, tile 0's
-- centre at -15.5): the source object stands at FX32_CONST(136),
-- FX32_CONST(160) from the map edge, i.e. 8.5 and 10 tiles in, which is
-- -7.5 and -6 from the centre. The source height is 0, the world ground.
LighthouseLightUp.BEAM_X = 136 / 16 - 16
LighthouseLightUp.BEAM_Z = 160 / 16 - 16
LighthouseLightUp.CHARGE_SEQUENCE = "SEQ_SE_DP_FW411"
LighthouseLightUp.LAMP_SEQUENCE = "SEQ_SE_DP_F207"

-- The source phase clocks: the animate state turns at timer 90, the white
-- fade runs 24 steps of 2 frames out and 18 steps of 1 frame back in, and
-- the light switch waits out timer 60 under the fade. The wait states last
-- 49 and 19 task ticks: the tasks poll IsPaletteFadeFinished before the
-- frame's fade update runs, so each wait covers the step frames plus the
-- cleanup frame and the succeeding poll tick (full white holds through
-- both).
local ANIMATE_END_TIMER = 90
local FADE_OUT_STEPS = 24
local FADE_OUT_FRAMES_PER_STEP = 2
local SWITCH_END_TIMER = 60
local FADE_IN_STEPS = 18
local FADE_OUT_TICKS = 49
local FADE_IN_TICKS = 19

-- The brightness ladder of ScreenFade_StepDelta: ((end - start) << 7) /
-- steps, truncated toward zero in C, so the fade-in delta is -113, not
-- -114 (floor). Master brightness after step k is the accumulated
-- 1/128-units value truncated by /128, with the target forced on the
-- final step.
local FADE_OUT_DELTA = math.floor(16 * 128 / FADE_OUT_STEPS)
local FADE_IN_DELTA = math.floor(16 * 128 / FADE_IN_STEPS)

---@param options LighthouseLightUpOptions
---@return LighthouseLightUp
function LighthouseLightUp.new(options)
  assert(type(options) == "table", "the lighthouse light-up needs its collaborators")
  assert(options.audio and options.audio.play, "the lighthouse light-up needs the source audio host")
  if options.foregroundScript ~= nil then
    assert(type(options.foregroundScript) == "function", "the light-up foreground lookup must be a function")
  end
  if options.switchAreaLight ~= nil then
    assert(type(options.switchAreaLight) == "function", "the light-up area-light switch must be a function")
  end
  return setmetatable({
    _audio = options.audio,
    _foregroundScript = options.foregroundScript,
    _switchAreaLight = options.switchAreaLight,
    _ownerScript = nil,
    _modelFactory = nil,
    _beam = nil,
    _phase = nil,
    _timer = 0,
    _seTimer = 0,
    _fadeTick = 0,
  }, LighthouseLightUp)
end

-- The presented lamp beam factory the rendering composition installs once.
---@param factory LighthouseLightUpModelFactory|nil
function LighthouseLightUp:setModelFactory(factory)
  if factory ~= nil then
    assert(type(factory.beam) == "function", "the light-up factory creates the lamp beam model")
  end
  self:_releaseBeam()
  self._modelFactory = factory
end

---@private
function LighthouseLightUp:_releaseBeam()
  local beam = self._beam
  if beam ~= nil then
    self._beam = nil
    beam:dispose()
  end
end

---@return boolean
function LighthouseLightUp:isRunning()
  return self._phase ~= nil and self._phase ~= "done"
end

-- A light-up activation belongs to the script frame that started it: a
-- capture taken while that frame still owns the field would describe a
-- field whose cinematic has not finished returning control.
---@return boolean
function LighthouseLightUp:isStableForSave()
  if self:isRunning() then
    return false
  end
  local owner = self._ownerScript
  if owner == nil then
    return true
  end
  local current = self._foregroundScript ~= nil and self._foregroundScript() or nil
  if current ~= owner then
    self._ownerScript = nil
    return true
  end
  return false
end

-- ScrCmd_LighthouseLightUp: start the one blocking light-up task.
---@param action string
---@param _ table<string, unknown>|nil
function LighthouseLightUp:begin(action, _)
  if action ~= "lighthouse" then
    Errors.raise(FieldErrors.FIELD_LEGEND_SCENE_UNSUPPORTED, "unknown lighthouse effect action", {
      action = tostring(action),
    })
  end
  if self:isRunning() then
    Errors.raise(FieldErrors.FIELD_LEGEND_SCENE_BUSY, "a lighthouse light-up already owns the field", {
      action = action,
    })
  end
  self._ownerScript = self._foregroundScript ~= nil and self._foregroundScript() or nil
  self._phase = "load"
  self._timer = 0
  self._seTimer = 0
  self._fadeTick = 0
end

-- The charge sounds at their source timers, rising a semitone per stage
-- from timer 60 exactly like the source's PlaySE_SetPitch ride.
---@private
function LighthouseLightUp:_chargeSounds()
  if self._seTimer == 255 then
    return
  end
  local timer = self._seTimer
  if timer == 0 or timer == 30 or timer == 50 or timer == 60 or timer == 70 or timer == 80 then
    if timer >= 60 and type(self._audio.playPitched) == "function" then
      self._audio:playPitched(LighthouseLightUp.CHARGE_SEQUENCE, (math.floor(timer / 10) - 5) * 64)
    else
      self._audio:play(LighthouseLightUp.CHARGE_SEQUENCE)
    end
    if timer == 50 then
      self._audio:play(LighthouseLightUp.LAMP_SEQUENCE)
    end
  end
  self._seTimer = timer + 1
end

-- One fixed tick of Task_ShowLighthouseLightUp.
---@return string status "riding" while the task runs, "complete" when it ends
function LighthouseLightUp:step()
  local phase = self._phase
  if phase == nil or phase == "done" then
    return "complete"
  end
  if phase == "load" then
    local factory = self._modelFactory
    if factory ~= nil then
      self._beam = factory.beam()
      self._beam:start()
    end
    self._timer = 0
    self._seTimer = 0
    self._phase = "animate"
    return "riding"
  end
  if phase == "animate" then
    self:_chargeSounds()
    local timer = self._timer
    self._timer = timer + 1
    if timer >= ANIMATE_END_TIMER then
      self._phase = "fade_out"
      self._fadeTick = 0
    end
    return "riding"
  end
  if phase == "fade_out" then
    self._fadeTick = self._fadeTick + 1
    if self._fadeTick >= FADE_OUT_TICKS then
      self._phase = "switch"
      self._timer = 0
    end
    return "riding"
  end
  if phase == "switch" then
    local timer = self._timer
    self._timer = timer + 1
    if timer >= SWITCH_END_TIMER then
      self:_releaseBeam()
      if self._switchAreaLight ~= nil then
        self._switchAreaLight()
      end
      self._phase = "fade_in"
      self._fadeTick = 0
    end
    return "riding"
  end
  -- fade_in
  self._fadeTick = self._fadeTick + 1
  if self._fadeTick >= FADE_IN_TICKS then
    self._phase = "done"
    return "complete"
  end
  return "riding"
end

-- Advance the presented beam model's own clip clock one fixed tick. The
-- source advances the clips only in its animate and wait-fade-out states;
-- during the light switch (and before the load) the presented clips stand
-- frozen under the white fade.
function LighthouseLightUp:updatePresentation()
  if self._phase ~= "animate" and self._phase ~= "fade_out" then
    return
  end
  local beam = self._beam
  if beam ~= nil then
    beam:updateFixed()
  end
end

---@private
---@return number? whiteFadeAlpha
function LighthouseLightUp:_whiteFadeAlpha()
  if self._phase == "fade_out" then
    local step = math.min(FADE_OUT_STEPS, math.ceil(self._fadeTick / FADE_OUT_FRAMES_PER_STEP))
    local brightness = step >= FADE_OUT_STEPS and 16 or math.floor(step * FADE_OUT_DELTA / 128)
    return brightness / 16
  end
  if self._phase == "switch" then
    return 1
  end
  if self._phase == "fade_in" then
    local step = math.min(FADE_IN_STEPS, self._fadeTick)
    local brightness = step >= FADE_IN_STEPS and 0 or math.floor((16 * 128 - step * FADE_IN_DELTA) / 128)
    return brightness / 16
  end
  return nil
end

-- The immutable presentation snapshot the field draws this tick: the beam
-- standing at the lamp while it loads and charges, and the white fade while
-- it runs.
---@return LighthouseLightUp.Presentation
function LighthouseLightUp:presentation()
  local presentation = {}
  local beam = self._beam
  if beam ~= nil then
    presentation.parts = {
      {
        model = beam,
        x = LighthouseLightUp.BEAM_X,
        y = 0,
        z = LighthouseLightUp.BEAM_Z,
        rotationDegrees = 0,
      },
    }
  end
  local alpha = self:_whiteFadeAlpha()
  if alpha ~= nil then
    presentation.whiteFadeAlpha = alpha
  end
  return presentation
end

-- The blocking task answers no result value.
function LighthouseLightUp:takeResult()
  return nil
end

-- Cancel the owned light-up: the beam model releases where it stands and
-- the task ends, exactly like the source task interrupted mid-cinematic.
---@param _ string?
function LighthouseLightUp:cancelRide(_)
  self:_releaseBeam()
  self._phase = "done"
end

-- Release the presented beam exactly once.
function LighthouseLightUp:dispose()
  self:_releaseBeam()
end

return LighthouseLightUp
