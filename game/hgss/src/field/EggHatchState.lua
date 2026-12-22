-- The source egg-hatch application: one closed scene state machine over the
-- fixed tick. It presents the source overlay's fields -- the background, the
-- egg and the reveal bars with their source shake tables, the hatched species
-- picture and its front picture animation, the palette flash and fades, the
-- message window, the cry and the fanfare waits, and the touch-screen nickname
-- question -- and it answers the source yes/no the hatch task reads. Nothing here mutates a mon, a statistic or a save: the
-- field's Day Care owner committed the hatched record before the scene
-- started, and the task publishes the receipt when the scene returns.
--
-- The scene is independent of rendering: frames, source waits and audio
-- effects advance on the fixed tick, while the renderer only reads snapshots.
-- Retail sources (tmp/refs/pokeheartgold): src/application/hatch_egg_app.c
-- (HatchEggApp_RunEggScene, HatchEggApp_RunManaphyEggScene, the shake patterns,
-- the palette fades and the yes/no menu) and src/application/hatch_egg_gfx.c
-- (sHatchEggShakeOffsetsX/Y, sHatchEggShakeScalesX/Y).

local FieldYesNoController = require("libs.hgss.src.ui.FieldYesNoController")
local PokemonCareInterface = require("libs.hgss.src.ui.PokemonCareInterface")
local PokepicAnim = require("libs.hgss.src.presentation.PokepicAnim")
local TextSpeedPolicy = require("libs.hgss.src.ui.TextSpeedPolicy")

-- BeginNormalPaletteFade(6 steps, 1 frame per step): the source waits for the
-- palette fade to finish before the scene proper starts.
local FADE_FRAMES = 7
local FADE_STEPS = 6
-- HatchEggApp_WaitBeforeShake's timer.
local BEFORE_SHAKE_FRAMES = 25
-- The egg burst keeps the reveal bars on screen for this long before the
-- palette flash and slide begin (HatchEggApp_HatchEgg sub-state 2).
local BURST_HOLD_FRAMES = 10
-- Bars slide one source step per frame and are off screen after 48 + 4 steps.
local BAR_SLIDE_STEP = 4
local BAR_SLIDE_LIMIT = 48
-- The source palette fade steps two brightness levels per frame (0..16).
local FLASH_STEP = 2
-- The reveal holds the hatched picture for 25 frames before the closing fade.
local REVEAL_HOLD_FRAMES = 25
-- The Manaphy scene's own effects at these frames (HatchEggApp_HatchManaphyEgg).
local MANAPHY_EFFECT_FRAMES = {
  [25] = "SEQ_SE_DP_W278",
  [80] = "SEQ_SE_DP_W080C",
  [142] = "SEQ_SE_DP_W361",
}
local MANAPHY_REVEAL_FRAMES = 160
-- sHatchEggShakeOffsetsX/Y and sHatchEggShakeScalesX/Y: pattern -> ten frames
-- of per-frame horizontal and vertical position deltas and affine scale. The
-- source applies the offsets through ManagedSprite_OffsetPositionXY, so each
-- frame's entry is relative to the sprite's current position. 0xFF ends a
-- source pattern frame; 0 ends the scale.
local SHAKE_TABLE = {
  {
    offsetsX = { -1, 1, 1, -1, -1, 1, 1, -1, 0xFF, 0xFF },
    offsetsY = { 0, 0xFF, 0, 0, 0, 0, 0, 0, 0, 0 },
    scalesX = { 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 },
    scalesY = { 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 },
  },
  {
    offsetsX = { -2, 2, 2, -2, -2, 2, 2, -2, 0xFF, 0xFF },
    offsetsY = { 0, 0, 1, 1, 0, -1, -1, 0, 0, 0xFF },
    scalesX = { 1.0, 1.0, 1.1, 1.1, 1.1, 1.1, 1.1, 1.0, 1.0, 0.0 },
    scalesY = { 1.0, 1.0, 0.9, 0.9, 0.9, 0.9, 0.9, 1.0, 1.0, 0.0 },
  },
  {
    offsetsX = { -3, 3, 3, -3, -3, 3, 0xFF, 0xFF, 0, 0 },
    offsetsY = { 0, 0, 1, 1, 1, -1, -1, -1, 0, 0 },
    scalesX = { 1.0, 1.1, 1.1, 1.2, 1.2, 1.2, 1.1, 1.1, 1.0, 0.0 },
    scalesY = { 1.0, 1.0, 0.9, 0.8, 0.7, 0.7, 0.8, 0.9, 1.0, 1.0 },
  },
  {
    offsetsX = { -3, 3, 3, -3, -3, 3, 0xFF, 0xFF, 0, 0 },
    offsetsY = { 0, 0, 1, 1, 1, -1, -1, -1, 0, 0 },
    scalesX = { 1.0, 1.1, 1.1, 1.2, 1.2, 1.2, 1.1, 1.1, 1.0, 0.0 },
    scalesY = { 1.0, 1.0, 0.9, 0.8, 0.7, 0.7, 0.8, 0.9, 1.0, 1.0 },
  },
}
-- The source reports the shake hit after applying the sixth pattern entry.
local SHAKE_HIT_FRAME = 6
local SHAKE_FRAMES = 10
-- The Yes/No cursor press blink sequence total (NANR sequence 3).
local DEFAULT_ANSWER_PRESS_TICKS = 14
local TERMINAL_PICTURE_SCRIPT = {}
for index = 1, 10 do
  TERMINAL_PICTURE_SCRIPT[index] = { next = -1, duration = 0, xOffset = 0 }
end

---@class EggHatchState.Line
---@field messageId integer source msg_0187 line index
---@field glyphs integer? glyphs the line reveals
---@field frames integer? legacy print-tick count when glyphs is absent

---@class EggHatchState.Options
---@field variant string "egg"|"manaphy"
---@field species integer native species identity for the cry
---@field form integer form for the cry
---@field audio table<string, unknown> source audio host
---@field hatched EggHatchState.Line the hatch line
---@field question EggHatchState.Line the nickname question
---@field yesText string? localized field Yes/No widget Yes label
---@field noText string? localized field Yes/No widget No label
---@field textSpeed string? player text speed
---@field pictureAnimation { cryDelay?: integer, steps: table[] }? front picture animation
---@field pictureMotion { delay: integer, samples: table[] }? baked front picture motion program
---@field answerPressTicks integer? cursor press blink duration
---@field particlesRunning fun(): boolean? live particle emitter query

---@class EggHatchState
---@field private _variant string "egg"|"manaphy"
---@field private _audio table<string, unknown> source audio host
---@field private _species integer native species identity for the cry
---@field private _form integer form for the cry
---@field private _hatched EggHatchState.Line the hatch line
---@field private _question EggHatchState.Line the nickname question
---@field private _yesText string localized field Yes/No widget Yes label
---@field private _noText string localized field Yes/No widget No label
---@field private _yesNoController FieldYesNoController semantic field choice owner
---@field private _printerPolicy table<string, unknown> text printer cadence
---@field private _pictures { steps: table[] } front picture animation script
---@field private _pictureMotionSource { delay: integer, samples: table[] }?
---@field private _pictureMotion { samples: table[], index: integer, remaining: integer, delayLeft: integer, started: boolean, active: boolean }?
---@field private _particleQuery (fun(): boolean)?
---@field private _phase string
---@field private _frame integer
---@field private _subState integer
---@field private _timer integer
---@field private _pictureFade integer
---@field private _eggFrame integer
---@field private _eggOffsetX integer
---@field private _eggOffsetY integer
---@field private _scaleX number
---@field private _scaleY number
---@field private _bars boolean
---@field private _barsOffset integer
---@field private _whiteLevel integer
---@field private _windowVisible boolean
---@field private _pictureVisible boolean
---@field private _pictureAnim PokepicAnim?
---@field private _messageId integer?
---@field private _printLineKey string?
---@field private _printTotal integer
---@field private _printRevealed integer
---@field private _printDelay integer
---@field private _printActive boolean
---@field private _questionShown boolean
---@field private _questionStarted boolean
---@field private _selection string
---@field private _wantToName boolean
---@field private _done boolean
---@field private _shakeFrame integer one-based frame of the active shake pattern
---@field private _burstDone boolean whether the egg burst already finished
---@field private _hatchStage string the HATCH sub-state
---@field private _crackStarted boolean whether the crack shake passed its particle wait
---@field private _answerTicks integer
---@field private _answerPressTicks integer
---@field private _presentationReady boolean
---@field private _particles integer[] emitter ids the source emits on this frame
local EggHatchState = {}
EggHatchState.__index = EggHatchState

---@param from integer
---@param to integer
---@param steps integer
---@param elapsed integer
---@return integer
local function fadeBrightness(from, to, steps, elapsed)
  if elapsed <= 0 then
    return from
  end
  if elapsed >= steps then
    return to
  end
  local delta = to - from
  local step = delta * 128 / steps
  if step >= 0 then
    step = math.floor(step)
  else
    step = math.ceil(step)
  end
  return math.floor((from * 128 + step * elapsed) / 128)
end

---@param opts EggHatchState.Options
---@return EggHatchState
function EggHatchState.new(opts)
  assert(type(opts) == "table", "the hatch scene requires its options")
  assert(PokemonCareInterface.isHatchVariant(opts.variant), "the hatch scene requires its source variant")
  assert(type(opts.audio) == "table", "the hatch scene requires the source audio host")
  assert(type(opts.audio.isCryFinished) == "function", "the hatch scene waits on the isCryFinished query")
  assert(type(opts.audio.isFanfarePlaying) == "function", "the hatch scene waits on the isFanfarePlaying query")
  assert(type(opts.species) == "number", "the hatch scene requires the hatched species identity")
  assert(type(opts.form) == "number", "the hatch scene requires the hatched form")
  local hatched = assert(opts.hatched, "the hatch scene requires its hatch line")
  local question = assert(opts.question, "the hatch scene requires its nickname question")
  local yesText = opts.yesText or "Yes"
  local noText = opts.noText or "No"
  assert(type(yesText) == "string" and yesText ~= "", "the hatch scene requires a string Yes label")
  assert(type(noText) == "string" and noText ~= "", "the hatch scene requires a string No label")
  local textSpeed = opts.textSpeed or "fast"
  TextSpeedPolicy.forSpeed(textSpeed)
  local pictureAnimation = opts.pictureAnimation
  if pictureAnimation ~= nil then
    assert(
      type(pictureAnimation) == "table" and type(pictureAnimation.steps) == "table" and #pictureAnimation.steps == 10,
      "the hatch picture animation carries its ten script steps"
    )
  end
  local pictureMotion = opts.pictureMotion
  if pictureMotion ~= nil then
    assert(
      type(pictureMotion) == "table"
        and type(pictureMotion.delay) == "number"
        and pictureMotion.delay % 1 == 0
        and pictureMotion.delay >= 0
        and type(pictureMotion.samples) == "table"
        and #pictureMotion.samples >= 1,
      "the hatch picture motion carries its delay and samples"
    )
    for index, sample in ipairs(pictureMotion.samples) do
      assert(
        type(sample) == "table"
          and type(sample.durationTicks) == "number"
          and sample.durationTicks % 1 == 0
          and sample.durationTicks >= 1,
        "hatch picture motion sample " .. index .. " carries a positive duration"
      )
    end
  end
  local answerPressTicks = opts.answerPressTicks or DEFAULT_ANSWER_PRESS_TICKS
  assert(
    type(answerPressTicks) == "number" and answerPressTicks % 1 == 0 and answerPressTicks > 0,
    "the hatch answer press duration is a positive integer"
  )
  return setmetatable({
    _variant = opts.variant,
    _audio = opts.audio,
    _species = opts.species,
    _form = opts.form,
    _hatched = hatched,
    _question = question,
    _yesText = yesText,
    _noText = noText,
    _yesNoController = FieldYesNoController.new({ audio = opts.audio }),
    _printerPolicy = TextSpeedPolicy.forSpeed(textSpeed),
    _pictures = pictureAnimation ~= nil and { steps = pictureAnimation.steps } or { steps = TERMINAL_PICTURE_SCRIPT },
    _pictureMotionSource = pictureMotion,
    _pictureMotion = nil,
    _particleQuery = opts.particlesRunning,
    _phase = PokemonCareInterface.HATCH_PHASES.FADE_IN,
    _frame = 0,
    _subState = 0,
    _timer = 0,
    _pictureFade = 0,
    _eggFrame = opts.variant == PokemonCareInterface.HATCH_VARIANTS.manaphy and -1 or 0,
    _eggOffsetX = 0,
    _eggOffsetY = 0,
    _scaleX = 1,
    _scaleY = 1,
    _bars = true,
    _barsOffset = 0,
    _whiteLevel = 0,
    _windowVisible = true,
    _pictureVisible = false,
    _pictureAnim = nil,
    _messageId = nil,
    _printLineKey = nil,
    _printTotal = 0,
    _printRevealed = 0,
    _printDelay = 0,
    _printActive = false,
    _questionShown = false,
    _questionStarted = false,
    _selection = "yes",
    _wantToName = false,
    _done = false,
    _shakeFrame = 1,
    _burstDone = false,
    _hatchStage = "pre",
    _crackStarted = false,
    _answerTicks = 0,
    _answerPressTicks = answerPressTicks,
    _presentationReady = false,
    _particles = {},
  }, EggHatchState)
end

---@param audio table<string, unknown>
---@param sound string
local function playSound(audio, sound)
  if type(audio.play) == "function" then
    audio:play(sound)
  end
end

---@param audio table<string, unknown>
---@return boolean whether the source cry finished
local function cryFinished(audio)
  local query = audio --[[@as { isCryFinished: fun(self: table): boolean }]]
  return query:isCryFinished() == true
end

---@param audio table<string, unknown>
---@return boolean
local function fanfareFinished(audio)
  local query = audio --[[@as { isFanfarePlaying: fun(self: table): boolean }]]
  return query:isFanfarePlaying() ~= true
end

-- Marks the generated presentation bundle as ready for drawing. Gameplay
-- never waits for a renderer.
function EggHatchState:setPresentationReady()
  self._presentationReady = true
end

---@return string
function EggHatchState:phase()
  return self._phase
end

---@return boolean
function EggHatchState:isDone()
  return self._done
end

---@return integer
function EggHatchState:_brightness()
  local phase = self._phase
  if phase == PokemonCareInterface.HATCH_PHASES.FADE_IN then
    return fadeBrightness(16, 0, FADE_STEPS, self._frame)
  elseif phase == PokemonCareInterface.HATCH_PHASES.FADE_OUT then
    return fadeBrightness(0, 16, FADE_STEPS, self._frame)
  elseif phase == PokemonCareInterface.HATCH_PHASES.DONE then
    return 16
  end
  return 0
end

---@return table<string, unknown> immutable renderer input
function EggHatchState:snapshot()
  local pictureFrame = 0
  local pictureXOffset = 0
  if self._pictureAnim ~= nil then
    pictureFrame = self._pictureAnim.step == 1 and 1 or 0
    pictureXOffset = self._pictureAnim.xOffset or 0
  end
  return {
    kind = PokemonCareInterface.KINDS.hatch,
    variant = self._variant,
    phase = self._phase,
    frame = self._frame,
    eggFrame = self._eggFrame,
    eggOffsetX = self._eggOffsetX,
    eggOffsetY = self._eggOffsetY,
    scaleX = self._scaleX,
    scaleY = self._scaleY,
    bars = self._bars,
    barsOffset = self._barsOffset,
    brightness = self:_brightness(),
    whiteLevel = self._whiteLevel,
    windowVisible = self._windowVisible,
    pictureVisible = self._pictureVisible and self:_picturePose().visible ~= false,
    pictureFrame = pictureFrame,
    pictureXOffset = pictureXOffset,
    pictureOffsetX = self:_picturePose().dx,
    pictureOffsetY = self:_picturePose().dy,
    pictureScaleX = self:_picturePose().scaleX,
    pictureScaleY = self:_picturePose().scaleY,
    pictureRotationTurns = self:_picturePose().rotationTurns,
    picturePaletteBlend = self:_picturePose().paletteBlend,
    messageId = self._messageId,
    messageRevealed = self._messageId ~= nil and self._printRevealed or 0,
    question = self._questionShown,
    selection = self._selection,
    cursorSequence = self._phase == PokemonCareInterface.HATCH_PHASES.ANSWER_PRESS and 3 or 1,
    cursorElapsed = self._phase == PokemonCareInterface.HATCH_PHASES.ANSWER_PRESS and self._answerTicks or 0,
    done = self._done,
    presentationReady = self._presentationReady,
    particles = self._particles,
  }
end

-- The terminal source answer: whether the player asked to name the mon. Only
-- meaningful once the scene finished.
---@return PokemonCareHatchResult
function EggHatchState:result()
  assert(self._done, "the hatch scene answers after it finished")
  return PokemonCareInterface.assertHatchResult({
    kind = PokemonCareInterface.KINDS.hatch,
    wantToName = self._wantToName,
    done = true,
  })
end

-- One source frame of the active shake pattern. Returns "hit" on the pattern's
-- source hit frame, "running" while the pattern continues, and "ended" when the
-- current pattern finished.
---@param pattern integer one-based shake pattern
---@param frame integer one-based pattern frame
---@return string
function EggHatchState:_applyShakeFrame(pattern, frame)
  local row = assert(SHAKE_TABLE[pattern], "the shake pattern exists")
  if frame > SHAKE_FRAMES then
    -- The source advances past the tenth pattern frame and ends the pattern on
    -- the next call, whatever the last frame's end markers said.
    self._eggOffsetX = 0
    self._eggOffsetY = 0
    return "ended"
  end
  local offsetsX = row.offsetsX --[[@as integer[] ]]
  local offsetsY = row.offsetsY --[[@as integer[] ]]
  local scalesX = row.scalesX --[[@as number[] ]]
  local scalesY = row.scalesY --[[@as number[] ]]
  local offsetX = assert(offsetsX[frame], "the shake pattern names its frame")
  local offsetY = assert(offsetsY[frame], "the shake pattern names its frame")
  local scaleX = assert(scalesX[frame], "the shake pattern names its frame")
  local scaleY = assert(scalesY[frame], "the shake pattern names its frame")
  local finished = 0
  if offsetX == 0xFF then
    offsetX = 0
    finished = finished + 1
  end
  if offsetY == 0xFF then
    offsetY = 0
    finished = finished + 1
  end
  if scaleX == 0 then
    finished = finished + 1
  end
  self._eggOffsetX = self._eggOffsetX + offsetX
  self._eggOffsetY = self._eggOffsetY + offsetY
  if finished == 3 then
    self._eggOffsetX = 0
    self._eggOffsetY = 0
    return "ended"
  end
  if scaleX ~= 0 then
    self._scaleX = scaleX
    self._scaleY = scaleY
  end
  if frame == SHAKE_HIT_FRAME then
    return "hit"
  end
  return "running"
end

-- One source UpdateEggShake call: applies the current pattern frame, returns
-- "hit" on the sixth applied entry, "ended" when the pattern retires, and
-- advances the pattern index otherwise.
---@param pattern integer one-based shake pattern
---@return string
function EggHatchState:_stepShake(pattern)
  local frame = assert(self._shakeFrame, "the shake pattern carries its frame")
  local outcome = self:_applyShakeFrame(pattern, frame)
  if outcome == "ended" then
    self._shakeFrame = 1
    return "ended"
  end
  self._shakeFrame = frame + 1
  return outcome
end

---@param line EggHatchState.Line
---@return integer
local function lineGlyphs(line)
  return line.glyphs or line.frames or 1
end

---@param line EggHatchState.Line
---@param key string
function EggHatchState:_startPrint(line, key)
  self._messageId = line.messageId
  self._printLineKey = key
  self._printTotal = lineGlyphs(line)
  self._printRevealed = 0
  self._printDelay = 0
  self._printActive = self._printTotal > 0
end

-- One source frame of the text printer: the native print queue runs two
-- substeps per tick, each emitting a glyph when the inter-glyph delay counts
-- down (TEXT_SPEED values become the supplied delay minus one blank substep).
function EggHatchState:_stepPrinter()
  if not self._printActive then
    return
  end
  local delay = assert(self._printerPolicy.interGlyphDelay) --[[@as integer]]
  local bottom = math.max(0, delay - 1)
  for _ = 1, 2 do
    if not self._printActive then
      break
    end
    if self._printDelay > 0 then
      self._printDelay = self._printDelay - 1
    else
      self._printRevealed = self._printRevealed + 1
      if self._printRevealed >= self._printTotal then
        self._printActive = false
      else
        self._printDelay = bottom
      end
    end
  end
end

---@return boolean
function EggHatchState:_particlesRunning()
  if self._particleQuery == nil then
    return false
  end
  return self._particleQuery() == true
end

---@param blend unknown
---@return table<string, unknown>?
local function copyPictureBlend(blend)
  if blend == nil then
    return nil
  end
  assert(type(blend) == "table" and type(blend.target) == "table", "picture blends carry a target")
  return {
    coefficient = assert(blend.coefficient),
    target = { r = blend.target.r, g = blend.target.g, b = blend.target.b },
  }
end

-- One fixed tick of the baked Pokepic motion task: waits its header delay,
-- then consumes one duration unit from the current run-length sample.
function EggHatchState:_stepPictureMotion()
  local task = self._pictureMotion
  if task == nil or task.active ~= true then
    return
  end
  if not task.started then
    if task.delayLeft > 0 then
      task.delayLeft = task.delayLeft - 1
      return
    end
    task.started = true
  end
  task.remaining = task.remaining - 1
  if task.remaining > 0 then
    return
  end
  if task.index < #task.samples then
    task.index = task.index + 1
    task.remaining = assert(task.samples[task.index].durationTicks, "motion samples carry a positive duration")
  else
    task.active = false
  end
end

---@return { dx: number, dy: number, scaleX: number, scaleY: number, rotationTurns: number, visible: boolean, paletteBlend: table<string, unknown>? }
function EggHatchState:_picturePose()
  local task = self._pictureMotion
  if task == nil or task.started ~= true then
    return { dx = 0, dy = 0, scaleX = 1, scaleY = 1, rotationTurns = 0, visible = true }
  end
  local sample = assert(task.samples[task.index], "motion cursors stay inside their samples")
  return {
    dx = sample.dx,
    dy = sample.dy,
    scaleX = sample.scaleX,
    scaleY = sample.scaleY,
    rotationTurns = sample.rotationTurns,
    visible = sample.visible,
    paletteBlend = copyPictureBlend(sample.paletteBlend),
  }
end

-- Begins the shared tail of both scenes: the hatched picture's front
-- animation, the cry, the fanfare and the nickname question.
function EggHatchState:_beginCry()
  self._phase = PokemonCareInterface.HATCH_PHASES.WAIT_CRY
  self._frame = 0
  self._subState = 0
  self._timer = 0
  self._eggFrame = -1
  self._bars = false
  self._windowVisible = true
  self._pictureVisible = true
  self._questionShown = false
  self._questionStarted = false
  self._pictureAnim = PokepicAnim.start(self._pictures.steps)
  local motionSource = self._pictureMotionSource
  if motionSource ~= nil then
    self._pictureMotion = {
      samples = motionSource.samples,
      index = 1,
      remaining = assert(motionSource.samples[1].durationTicks, "motion samples carry a positive duration"),
      delayLeft = motionSource.delay,
      started = false,
      active = true,
    }
  else
    self._pictureMotion = nil
  end
  self:_startPrint(self._hatched, "hatched")
  local audio = self._audio
  if type(audio.playCry) == "function" then
    audio:playCry(self._species, 0, self._form)
  end
end

-- Shared reveal sub-states after the burst: hold 10 frames, flash the main
-- palette to white while the bars slide off, hold the white picture for 25
-- frames, fade back from white, then wait for the burst particles.
---@param waitForParticles boolean
function EggHatchState:_updateHatchReveal(waitForParticles)
  local stage = self._hatchStage
  if stage == "hold" then
    self._timer = self._timer + 1
    if self._timer < BURST_HOLD_FRAMES then
      return
    end
    self._timer = 0
    self._whiteLevel = 0
    self._pictureFade = 0
    self._barsOffset = 0
    self._hatchStage = "flashUp"
    return
  end
  if stage == "flashUp" then
    -- The main palette fades 2 levels per frame while the picture palette
    -- takes 16 one-level steps; both and the sliding bars gate the reveal.
    if self._whiteLevel >= 16 and self._barsOffset >= BAR_SLIDE_LIMIT and self._pictureFade >= 16 then
      self._bars = false
      self._pictureVisible = true
      self._windowVisible = true
      self._timer = 0
      self._hatchStage = "holdWhite"
      return
    end
    self._whiteLevel = math.min(16, self._whiteLevel + FLASH_STEP)
    self._barsOffset = math.min(BAR_SLIDE_LIMIT, self._barsOffset + BAR_SLIDE_STEP)
    self._pictureFade = math.min(16, self._pictureFade + 1)
    return
  end
  if stage == "holdWhite" then
    self._timer = self._timer + 1
    if self._timer < REVEAL_HOLD_FRAMES then
      return
    end
    self._timer = 0
    self._whiteLevel = 16
    self._pictureFade = 16
    self._hatchStage = "flashDown"
    return
  end
  if stage == "flashDown" then
    if self._pictureFade <= 0 then
      self._timer = 0
      self._hatchStage = "waitParticles"
      return
    end
    self._whiteLevel = math.max(0, self._whiteLevel - FLASH_STEP)
    self._pictureFade = self._pictureFade - 1
    return
  end
  assert(stage == "waitParticles", "the hatch reveal is in a source sub-state")
  if waitForParticles and self:_particlesRunning() then
    return
  end
  self:_beginCry()
end

-- Advances the source frames of the ordinary egg scene.
function EggHatchState:_updateEggScene()
  local phase = self._phase
  if phase == PokemonCareInterface.HATCH_PHASES.WAIT_BEFORE_SHAKE then
    if self._subState == 0 then
      self._eggFrame = 0
      self._subState = 1
      return
    end
    if self._subState == 1 then
      self._timer = self._timer + 1
      if self._timer >= BEFORE_SHAKE_FRAMES then
        playSound(self._audio, "SEQ_SE_DP_EGG01")
        self._subState = 2
      end
      return
    end
    self._subState = 0
    self._timer = 0
    self._phase = PokemonCareInterface.HATCH_PHASES.SHAKE_ONCE
    self._frame = 0
    self._shakeFrame = 1
    return
  end
  if phase == PokemonCareInterface.HATCH_PHASES.SHAKE_ONCE then
    if self._subState == 0 then
      if self:_particlesRunning() then
        return
      end
      self._eggFrame = 1
      self._subState = 1
      return
    end
    if self._subState == 1 then
      if self:_stepShake(1) == "ended" then
        playSound(self._audio, "SEQ_SE_DP_EGG01")
        self._eggFrame = 2
        self._subState = 2
        self._timer = 0
      end
      return
    end
    if self:_stepShake(1) == "ended" then
      self._eggFrame = 2
      self._subState = 0
      self._timer = 0
      self._phase = PokemonCareInterface.HATCH_PHASES.SHAKE_TWICE
      self._frame = 0
      self._shakeFrame = 1
    end
    return
  end
  if phase == PokemonCareInterface.HATCH_PHASES.SHAKE_TWICE then
    if self._subState == 0 then
      self._subState = 1
      return
    end
    if self._subState == 1 then
      local outcome = self:_stepShake(2)
      if outcome == "hit" then
        playSound(self._audio, "SEQ_SE_DP_EGG01")
        self._eggFrame = 3
        self._particles[#self._particles + 1] = 0
      end
      if outcome == "ended" then
        self._timer = 0
        self._subState = 2
      end
      return
    end
    self._subState = 0
    self._timer = 0
    self._phase = PokemonCareInterface.HATCH_PHASES.SHAKE_CRACK
    self._frame = 0
    self._shakeFrame = 1
    self._crackStarted = false
    return
  end
  if phase == PokemonCareInterface.HATCH_PHASES.SHAKE_CRACK then
    if self._subState == 0 then
      if self:_particlesRunning() then
        return
      end
      self._subState = 1
      return
    end
    if self._subState == 1 then
      local outcome = self:_stepShake(3)
      if outcome == "hit" then
        playSound(self._audio, "SEQ_SE_DP_EGG01")
        self._eggFrame = 4
        self._particles[#self._particles + 1] = 1
      end
      if outcome == "ended" then
        self._timer = 0
        self._subState = 2
      end
      return
    end
    self._subState = 0
    self._timer = 0
    self._phase = PokemonCareInterface.HATCH_PHASES.HATCH
    self._frame = 0
    self._shakeFrame = 1
    self._burstDone = false
    self._hatchStage = "pre"
    self._bars = true
    self._barsOffset = 0
    self._whiteLevel = 0
    self._pictureFade = 0
    self._windowVisible = true
    return
  end
  if phase == PokemonCareInterface.HATCH_PHASES.HATCH then
    local stage = self._hatchStage
    if stage == "pre" then
      if self:_particlesRunning() then
        return
      end
      self._eggFrame = 4
      self._windowVisible = false
      self._hatchStage = "burst"
      self._shakeFrame = 1
      return
    end
    if stage == "burst" then
      if self._burstDone ~= true then
        local outcome = self:_stepShake(4)
        if outcome == "hit" then
          self._eggFrame = 5
          playSound(self._audio, "SEQ_SE_DP_BOWA3")
          self._particles[#self._particles + 1] = 2
          self._particles[#self._particles + 1] = 3
        end
        if outcome == "ended" then
          self._eggFrame = -1
          self._burstDone = true
          self._timer = 0
          self._hatchStage = "hold"
        end
        return
      end
      return
    end
    self:_updateHatchReveal(true)
  end
end

-- Advances the source frames of the Ranger Manaphy scene: no egg shakes, its
-- own three effects, and its own reveal timing.
function EggHatchState:_updateManaphyScene()
  if self._phase ~= PokemonCareInterface.HATCH_PHASES.HATCH then
    return
  end
  local stage = self._hatchStage
  if stage == "manaphyWait" then
    -- HatchEggApp_HatchManaphyEgg sub-state 0 emits its four emitters and
    -- hides the message window layer before its 160-frame timer starts.
    if self._subState == 0 then
      self._particles[#self._particles + 1] = 0
      self._particles[#self._particles + 1] = 1
      self._particles[#self._particles + 1] = 2
      self._particles[#self._particles + 1] = 3
      self._windowVisible = false
      self._subState = 1
      return
    end
    -- Sub-state 1 checks the effect table with the timer value before the
    -- frame increments it, then advances the 160-frame reveal count.
    local timer = self._timer
    local sound = MANAPHY_EFFECT_FRAMES[timer]
    if sound ~= nil then
      playSound(self._audio, sound)
    end
    self._timer = timer + 1
    if self._timer < MANAPHY_REVEAL_FRAMES then
      return
    end
    self._frame = 0
    self._timer = 0
    self._subState = 0
    self._whiteLevel = 0
    self._pictureFade = 0
    self._barsOffset = 0
    self._hatchStage = "flashUp"
    return
  end
  self:_updateHatchReveal(false)
end

-- Advances the shared tail after the hatched picture appeared.
function EggHatchState:_updateTail()
  local phase = self._phase
  if phase == PokemonCareInterface.HATCH_PHASES.WAIT_CRY then
    if not cryFinished(self._audio) then
      return
    end
    if type(self._audio.playFanfare) == "function" then
      self._audio:playFanfare("SEQ_ME_SHINKAOME")
    end
    self._phase = PokemonCareInterface.HATCH_PHASES.WAIT_FANFARE
    self._frame = 0
    return
  end
  if phase == PokemonCareInterface.HATCH_PHASES.WAIT_FANFARE then
    if not fanfareFinished(self._audio) then
      return
    end
    self._phase = PokemonCareInterface.HATCH_PHASES.ASK_NICKNAME
    self._frame = 0
    self._questionStarted = false
    return
  end
  if phase == PokemonCareInterface.HATCH_PHASES.ASK_NICKNAME then
    if not self._questionStarted then
      if self._printActive then
        return
      end
      self:_startPrint(self._question, "question")
      self._questionStarted = true
      return
    end
    if self._printActive then
      return
    end
    if self._pictureAnim ~= nil and self._pictureAnim.active then
      return
    end
    if self._pictureMotion ~= nil and self._pictureMotion.active then
      return
    end
    self._questionShown = true
    self._selection = "yes"
    self._yesNoController:open({ yesText = self._yesText, noText = self._noText })
    self._phase = PokemonCareInterface.HATCH_PHASES.CHOOSE_NICKNAME
    self._frame = 0
    return
  end
  if phase == PokemonCareInterface.HATCH_PHASES.FADE_OUT then
    if self._frame >= FADE_FRAMES then
      self._phase = PokemonCareInterface.HATCH_PHASES.DONE
      self._done = true
    end
  end
end

---@param input { choiceEvents: table[]?, pressedAction: boolean?, pressedCancel: boolean?, pressedDirection: string? }?
function EggHatchState:updateFixed(input)
  if self._done then
    return
  end
  -- The source creates its particles from the scene frame that asks for them;
  -- the request is visible for exactly that snapshot.
  self._particles = {}
  self._frame = self._frame + 1
  if self._printActive then
    self:_stepPrinter()
  end
  if self._pictureAnim ~= nil then
    self._pictureAnim:update()
  end
  self:_stepPictureMotion()
  local phase = self._phase
  if phase == PokemonCareInterface.HATCH_PHASES.FADE_IN then
    if self._frame >= FADE_FRAMES then
      if type(self._audio.playMusic) == "function" then
        self._audio:playMusic("SEQ_GS_SHINKA")
      end
      self._frame = 0
      self._subState = 0
      self._timer = 0
      self._shakeFrame = 1
      if self._variant == PokemonCareInterface.HATCH_VARIANTS.manaphy then
        self._phase = PokemonCareInterface.HATCH_PHASES.HATCH
        self._hatchStage = "manaphyWait"
        self._eggFrame = -1
        self._bars = true
        self._barsOffset = 0
        self._whiteLevel = 0
        self._pictureFade = 0
      else
        self._phase = PokemonCareInterface.HATCH_PHASES.WAIT_BEFORE_SHAKE
        self._eggFrame = 0
      end
    end
    return
  end
  if
    phase == PokemonCareInterface.HATCH_PHASES.WAIT_CRY
    or phase == PokemonCareInterface.HATCH_PHASES.WAIT_FANFARE
    or phase == PokemonCareInterface.HATCH_PHASES.ASK_NICKNAME
    or phase == PokemonCareInterface.HATCH_PHASES.FADE_OUT
  then
    self:_updateTail()
    return
  end
  if phase == PokemonCareInterface.HATCH_PHASES.ANSWER_PRESS then
    self._answerTicks = self._answerTicks + 1
    if self._answerTicks >= self._answerPressTicks then
      self._questionShown = false
      self:_beginFadeOut()
    end
    return
  end
  if phase == PokemonCareInterface.HATCH_PHASES.CHOOSE_NICKNAME then
    self:handleInput(input)
    return
  end
  if self._variant == PokemonCareInterface.HATCH_VARIANTS.manaphy then
    self:_updateManaphyScene()
  else
    self:_updateEggScene()
  end
end

-- Commits the field choice result into the nickname press wait. Keyboard and
-- pointer answers share this transition; the field choice controller owns the
-- selection, answer sound and result, and the menu stays on screen until the
-- cursor blink sequence finishes.
function EggHatchState:_beginAnswer()
  self._phase = PokemonCareInterface.HATCH_PHASES.ANSWER_PRESS
  self._frame = 0
  self._answerTicks = 0
  self._yesNoController:close()
end

-- One ordered batch of semantic field choice events: the shared field Yes/No
-- controller owns focus, navigation, confirm/cancel and the answer sound.
---@param events table[]
function EggHatchState:handleChoiceEvents(events)
  if self._phase ~= PokemonCareInterface.HATCH_PHASES.CHOOSE_NICKNAME then
    return
  end
  assert(type(events) == "table", "the hatch choice consumes semantic choice events")
  for _, event in ipairs(events) do
    self._yesNoController:handleEvent(event)
    local status = self._yesNoController:status()
    self._selection = status.selectedIndex == 0 and "yes" or "no"
    local result = self._yesNoController:takeResult()
    if result ~= nil then
      self._wantToName = result.accepted == true
      self:_beginAnswer()
      return
    end
  end
end

-- Frames outside the nickname question ignore input. The scheduler's
-- normalized choice events drive the shared controller directly; direct raw
-- button edges translate in the field UI snapshot order (navigate, confirm,
-- cancel) so both lanes answer identically.
---@param input { choiceEvents: table[]?, pressedAction: boolean?, pressedCancel: boolean?, pressedDirection: string? }?
function EggHatchState:handleInput(input)
  if self._phase ~= PokemonCareInterface.HATCH_PHASES.CHOOSE_NICKNAME then
    return
  end
  local typed = input or {}
  if type(typed.choiceEvents) == "table" then
    self:handleChoiceEvents(typed.choiceEvents)
    return
  end
  local events = {}
  if typed.pressedDirection ~= nil then
    events[#events + 1] = { type = "navigate", direction = typed.pressedDirection }
  end
  if typed.pressedAction == true then
    events[#events + 1] = { type = "confirm" }
  end
  if typed.pressedCancel == true then
    events[#events + 1] = { type = "cancel" }
  end
  if #events == 0 then
    return
  end
  self:handleChoiceEvents(events)
end

-- Compatibility entry for callers holding a completed answer target: the
-- shared field controller still owns the focus and confirmation events.
---@param target unknown
function EggHatchState:handlePointer(target)
  if self._phase ~= PokemonCareInterface.HATCH_PHASES.CHOOSE_NICKNAME then
    return
  end
  if target == "yes" then
    self:handleChoiceEvents({ { type = "focus", row = 0 }, { type = "confirm" } })
  elseif target == "no" then
    self:handleChoiceEvents({ { type = "focus", row = 1 }, { type = "confirm" } })
  end
end

function EggHatchState:_beginFadeOut()
  self._questionShown = false
  self._phase = PokemonCareInterface.HATCH_PHASES.FADE_OUT
  self._frame = 0
end

-- Releases nothing: the scene owns no lease. The host owns the presentation
-- bundle and the field owns the audio host.
function EggHatchState:dispose()
  self._yesNoController:close()
  self._done = true
end

return EggHatchState
