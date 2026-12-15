-- Source-timed native bodies for the attacker picture sequences whose
-- overlay-07 implementations own their whole timeline. Every phase table and
-- every tick boundary below is the pinned source's, named at the kind.

local Support = require("libs.hgss.src.presentation.sourceTimed.Support")

local Core = {}

-- The natives in this family address their own battler, so the body
-- resolves the presented picture from the sides when the producer
-- lowers no battler target (the same resolution the sibling families use).
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under diagnosis
---@param role string "attacker" side the native addresses
---@return table<string, unknown> combatant and activation pair behind the owned picture
local function ownedActivation(args, context, kind, role)
  if args.activation ~= nil or args.battlerTarget ~= nil then
    return Support.requiredActivation(args, context, kind)
  end
  local battlerTarget = role == "attacker" and "attacker" or "target"
  return Support.requiredActivation({ battlerTarget = battlerTarget }, context, kind)
end

-- Battler picture row lift behind absolute-Y natives. The native machine
-- writes an absolute picture center Y of 0 (screen top) as its rise target;
-- the product layout puts the presented picture center at 40 minus the
-- battler picture height, the same row rule the ball cues use
-- (game/hgss/src/battle/BattleTimeline.lua, faint/ball appearance row).
local PICTURE_ROW_CENTER = 40

-- BattleAnimFunc_AttackerLeapOffscreen (battle_anim_move_effects.c): two
-- gBattleAnimLeapOffscreenSteps scale phases with a five-tick rise between
-- them, then the terminal vanish write. Each step is a
-- BattleAnimScaleStepXY record {startX, endX, startY, endY, duration} in
-- 1/100 scale words; the machine aligns the picture Y to the current scale on
-- both legs, the second leg mirrored (mode 1) from the risen Y.
local LEAP_STEPS = {
  { startX = 100, endX = 10, startY = 100, endY = 180, duration = 10 },
  { startX = 10, endX = 10, startY = 180, endY = 0, duration = 5 },
}
local LEAP_RISE_TICKS = 5

---@class SourceTimedSilhouetteCycle
---@field _activation table<string, unknown> attacker picture the cycle owns

---@class SourceTimedLeapOffscreen
---@field _activation table<string, unknown> attacker picture the leap owns
---@field _inset integer battler picture height behind the scale alignment
---@field _step integer next leap step behind initialization
---@field _motion SourceTimedScaleMotion? scale motion under advancement
---@field _rise SourceTimedLinearMotion? rise motion under advancement
---@field _leg string current leg behind per-tick writes
---@field _baseY integer authored picture row center behind the rise target
---@field _high integer aligned row at the end of the first scale leg
---@field _risen integer row the picture rose to behind the second leg
local LeapOffscreen = {}

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable leap task
local function newLeapOffscreen(kind, args, context, services)
  Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "attacker")
  local parameters = Support.parameters(args, kind)
  local pictureInset = Support.pictureInsetFor(parameters, activation, kind)
  local body
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedLeapOffscreen]]
    -- The native machine owns one state per tick: start states only
    -- initialize, scale/rise states write on every tick including the
    -- exhausted one, and the default state writes the terminal pose.
    if own._leg == "start" then
      local step = LEAP_STEPS[1]
      own._motion = Support.scaleMotion(step.startX, step.endX, step.startY, step.endY, 100, step.duration)
      own._leg = "scale"
      return false
    end
    if own._leg == "scale" then
      local stepped = own._motion:step()
      self:publishPicture(own._activation, {
        affineMode = true,
        affineWidth = own._motion.x,
        affineHeight = own._motion.y,
        pictureYOffset = Support.alignY(0, own._inset, own._motion.curY, 0),
      })
      if not stepped then
        own._high = Support.alignY(0, own._inset, own._motion.curY, 0)
        own._leg = "start-rise"
      end
      return false
    end
    if own._leg == "start-rise" then
      -- LEAP_OFFSCREEN_STATE_START_RISE re-reads the picture's absolute
      -- Y (the aligned row the scale leg left) and walks it to the top.
      own._rise = Support.linear(0, 0, own._high, -own._baseY, LEAP_RISE_TICKS)
      own._leg = "rise"
      return false
    end
    if own._leg == "rise" then
      local stepped = own._rise:step()
      self:publishPicture(own._activation, {
        affineMode = true,
        affineWidth = own._motion.x,
        affineHeight = own._motion.y,
        pictureYOffset = Support.clampOffset(own._rise.y),
      })
      if not stepped then
        own._risen = own._rise.y
        own._leg = "start-shrink"
      end
      return false
    end
    if own._leg == "start-shrink" then
      -- LEAP_OFFSCREEN_STATE_START_SCALE_AGAIN re-reads the risen Y as
      -- the mirrored alignment baseline for the second scale leg.
      local step = LEAP_STEPS[2]
      own._motion = Support.scaleMotion(step.startX, step.endX, step.startY, step.endY, 100, step.duration)
      own._leg = "shrinking"
      return false
    end
    if own._leg == "shrinking" then
      local stepped = own._motion:step()
      self:publishPicture(own._activation, {
        affineMode = true,
        affineWidth = own._motion.x,
        affineHeight = own._motion.y,
        pictureYOffset = Support.alignY(own._risen, own._inset, own._motion.curY, 1),
      })
      if not stepped then
        own._leg = "terminal"
      end
      return false
    end
    -- Default state: restore the authored Y and scale, then hide and
    -- retire, keeping the task patch as its presented pose.
    self._persist = true
    self:publishPicture(own._activation, {
      affineMode = true,
      affineWidth = 256,
      affineHeight = 256,
      pictureYOffset = 0,
      vanished = true,
      pictureVisible = false,
    })
    return true
  end
  body = Support.newBody(kind, services, {
    _activation = activation,
    _inset = pictureInset,
    _step = 1,
    _motion = nil,
    _rise = nil,
    _leg = "start",
    _baseY = math.max(1, PICTURE_ROW_CENTER - pictureInset),
    _high = 0,
    _risen = 0,
  }, advance)
  return body
end

Core["pokemon-picture-leap-offscreen-transition"] = newLeapOffscreen

-- BattleAnimFunc_AttackerSilhouette (battle_anim_move_effects.c): fades the
-- battlefield background palette toward white while the attacker picture
-- palette fades toward black, holds the silhouette, then fades both back.
-- The background fade steps four coefficients per frame and the picture fade
-- one per frame, so the picture owns the boundary: seventeen ticks out, the
-- six-tick hold, seventeen ticks back, plus the two start ticks.
local SILHOUETTE_FADE_TICKS = 17
local SILHOUETTE_HOLD_TICKS = 6
local SILHOUETTE_BG_STEP = 4
local SILHOUETTE_TARGET_COLOR = 0 -- Pokepic_StartPaletteFade target RGB_BLACK
local SILHOUETTE_BG_COLOR = { r = 31, g = 31, b = 31 } -- RGB_WHITE

---@param level integer picture fade level under publication
---@param finish integer fade endpoint under publication
---@return table<string, unknown> picture palette overlay
local function silhouettePicturePatch(level, finish)
  return {
    paletteFade = {
      start = Support.clampLevel(level),
      finish = Support.clampLevel(finish),
      framesPer = 0,
      targetColor = SILHOUETTE_TARGET_COLOR,
    },
  }
end

---@param body SourceTimedBody silhouette body under writing
---@param activation table<string, unknown> attacker picture the cycle owns
---@param level integer picture fade level under publication
---@param finish integer fade endpoint under publication
---@param bgAmount integer battlefield fade amount under publication
local function publishSilhouette(body, activation, level, finish, bgAmount)
  body:writeCompositor({
    battlefieldFade = {
      color = SILHOUETTE_BG_COLOR,
      amount = Support.clampLevel(bgAmount),
    },
  })
  body:publishPicture(activation, silhouettePicturePatch(level, finish))
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable silhouette cycle task
local function newSilhouetteCycle(kind, args, context, services)
  Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "attacker")
  local outEnd = 1 + SILHOUETTE_FADE_TICKS
  local holdEnd = outEnd + SILHOUETTE_HOLD_TICKS
  local inEnd = holdEnd + SILHOUETTE_FADE_TICKS
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local tick = self._ticks
    local own = self --[[@as SourceTimedSilhouetteCycle]]
    if tick <= outEnd then
      -- BeginPaletteFade(wait=-2) steps the background four
      -- coefficients per frame from the fade's first frame.
      publishSilhouette(
        self,
        own._activation,
        math.min(16, tick - 1),
        16,
        math.min(16, SILHOUETTE_BG_STEP * (tick - 1))
      )
      return false
    end
    if tick <= holdEnd then
      publishSilhouette(self, own._activation, 16, 16, 16)
      return false
    end
    if tick < inEnd then
      -- The return leg mirrors the out leg, one coefficient per frame;
      -- the background walks back at the same four-per-frame step.
      publishSilhouette(
        self,
        own._activation,
        math.max(0, 16 - (tick - holdEnd)),
        0,
        math.max(0, 16 - SILHOUETTE_BG_STEP * (tick - holdEnd - 1))
      )
      return false
    end
    return true
  end
  return Support.newBody(kind, services, {
    _activation = activation,
    _duration = inEnd,
  }, advance)
end

Core["pokemon-picture-and-battle-palette-fade-cycle"] = newSilhouetteCycle

return Core
