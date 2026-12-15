-- The per-open Ruins of Alph picture-puzzle screen: the retail
-- gesture state machine over the board model. A fresh press on a
-- movable tile lifts it (selection cue); releasing before the third
-- held fixed update turns it through the eight-step source rotation
-- and commits one quarter turn; holding past that threshold drags
-- the tile to the last held sample's cell, where an invalid hover
-- (corner, occupied, sentinel) snaps it home with the rejection cue
-- and a legal cell commits one model move. Solving either way enters
-- the source clear pulse (cue, sixteen-step up-blend, seventeen-step
-- down-blend) and the six-tick fade, and only then publishes the one
-- terminal result. The Quit hitbox answers before every tile: its
-- press waits out the cursor animation, the confirmation message
-- then prints at the player's text speed inside the selected frame,
-- and only when the printer finishes does the shared prompt open on
-- No -- declining preserves the board exactly, confirming fades to
-- the unsolved result. Pointer edges route through the published
-- MenuInteraction plan (drag capture for tiles, activate-on-down for
-- Quit and the prompt rows) and commit only on its admitted outcomes;
-- keyboard answers ride the same commands. The model stays the sole
-- board owner and this screen owns only gesture, phase, and timer
-- state. Preparation failure lands in the published status so the
-- script host owns the terminal fault.

local AlphPuzzle = require("libs.hgss.src.field.AlphPuzzle")
local AlphPuzzleSurface = require("game.hgss.src.alph.AlphPuzzleSurface")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local TextSpeedPolicy = require("libs.hgss.src.ui.TextSpeedPolicy")

---@class AlphPuzzleScreenState
---@field _puzzleId integer source puzzle index 0..3
---@field _board AlphPuzzle borrowed board model, the sole board owner
---@field _lease table<string, unknown> acquired per-open preparation lease
---@field _effect fun(sequence: string) sound cue player
---@field _measureDisplay fun(): table<string, unknown> fresh host display facts
---@field _session ApplicationPresentation owned presentation session
---@field _interaction MenuInteraction per-open capture and command owner
---@field _commands table<string, unknown> the one executable command binding
---@field _assets table<string, unknown>? committed ready bundle
---@field _phase string preparing, enter, idle, pickup, holding, rotate, quitAnim, confirmPrint, prompt, clear, fadeOut, done, or failed
---@field _preparationError string? nonempty cause behind the failed phase
---@field _published table<string, unknown>? latched terminal result, read once
---@field _consumed boolean true once the terminal result is taken
---@field _tick integer fixed updates since open
---@field _inputMode string shared touch/buttons modality for the result
---@field _selectedId integer? lifted tile id
---@field _origin { x: integer, z: integer }? lifted tile's origin cell
---@field _capturePointer string? pointer owning the lift
---@field _heldCount integer held pickup updates counted (postfix threshold)
---@field _sample { x: number, y: number }? last pointer sample while lifted
---@field _hoverPixel { x: number, y: number }? clamped held sample
---@field _hoverTile { x: integer, z: integer }? resolved drop cell, or the (0,0) sentinel
---@field _sentinel boolean true when the hover resolved to no legal cell
---@field _rotateStep integer rotation substate: 0 cue, 1 animate, 2 commit
---@field _rotateSteps integer animation steps applied (0..8)
---@field _rotateAngleRad number current fractional tile angle
---@field _quitAnimTicks integer cursor-animation wait before the prompt
---@field _quitTicks integer quit-animation ticks elapsed
---@field _confirmRevealedCount integer glyphs the confirmation printer has emitted
---@field _confirmDelay integer blank updates remaining before the next glyph
---@field _confirmAccelerated boolean a fresh confirm/cancel press sped the printer up (held input then clears each delay)
---@field _confirmPressedThisTick boolean a fresh confirm/cancel edge arrived on this tick's batch
---@field _confirmHeldThisTick boolean the tick's held-button snapshot carries A or B down
---@field _confirmFinished boolean the printer consumed EOS; the prompt admits on the next tick
---@field _confirmGlyphs integer glyphs in the confirmation message
---@field _cursorAnchor { x: number, y: number }? selected-cursor visual anchor, distinct from hover bookkeeping
---@field _textSpeed string player text speed driving the confirmation printer
---@field _frameIndex integer? player selected window frame for the confirmation window
---@field _cursorSeqShown integer drop-cursor sequence whose clock is running
---@field _cursorSeqStart integer tick the shown drop-cursor sequence was selected
---@field _originStart integer tick the lifted tile was selected (origin cursor clock)
---@field _pendingAdopt (fun(): string?)? one-shot candidate adoption inside the protected publication, after candidate validation
---@field _musicPolicy { suspend: fun(), resume: fun() }? field-music policy hold callbacks; absent in headless hosts
---@field _musicHeld boolean true while this screen holds the field-music suspension
---@field _promptCursor integer shared prompt cursor: 0 Yes, 1 No
---@field _promptPending string? latched prompt answer ("yes"/"no") awaiting its confirmation blink
---@field _promptConfirmTimer integer confirmation-blink ticks elapsed
---@field _promptHighlighted boolean current confirmation-blink highlight phase
---@field _clearStep integer clear substate: 0 cue, 1 blend up, 2 blend down, 3 settle
---@field _clearTimer integer native postfix blend counter
---@field _clearBlend number current clear blend factor 0..1
---@field _fadeMode string? fadeOut purpose: "solved" or "quit"
---@field _fadeTicks integer fade-out ticks elapsed
---@field _entryTicks integer entry-fade ticks elapsed
---@field _resolved boolean session plan resolved at least once
---@field _released boolean lease released
---@field _disposed boolean
---@field uiInput table<string, unknown> finite modal input profile for the host session
local AlphPuzzleScreenState = {}
AlphPuzzleScreenState.__index = AlphPuzzleScreenState

-- Directions and confirm ride the default lane and pointer edges
-- always ride; the puzzle needs no extra shoulder buttons.
local UI_INPUT_PROFILE = {}

local SELECT_CUE = "SEQ_SE_GS_SEKIBAN_SENTAKU"
local ROTATE_CUE = "SEQ_SE_GS_SEKIBAN_KAITEN"
local REJECT_CUE = "SEQ_SE_DP_BOX01"
local SOLVED_CUE = "SEQ_SE_GS_PUZZLETOKU"
local QUIT_CUE = "SEQ_SE_DP_SELECT"
local PROMPT_CUE = "SEQ_SE_DP_BUTTON9"

local ENTRY_FADE_TICKS = 6
local EXIT_FADE_TICKS = 6
local DEFAULT_QUIT_ANIM_TICKS = 16

-- Signed 1/128 fixed-point fade recurrence, matching the sibling
-- script-owned screens: truncate the step toward zero, force the
-- exact target on the final step.
---@param from integer
---@param to integer
---@param steps integer
---@param elapsed integer updates since the initial level
---@return integer brightness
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

---@class AlphPuzzleScreenState.Options
---@field puzzleId integer source puzzle index 0..3
---@field board AlphPuzzle? board model (built from the puzzle id when absent)
---@field lease table<string, unknown> acquired per-open preparation lease
---@field effect fun(sequence: string) sound cue player
---@field inputMode string? shared modality at open ("touch" or "buttons")
---@field textSpeed string? player text speed for the confirmation printer (default mid)
---@field frameIndex integer? player selected window frame for the confirmation window
---@field measureDisplay fun(): table<string, unknown> the current display facts
---@field musicPolicy { suspend: fun(), resume: fun() }? field-music policy hold callbacks

---@param opts AlphPuzzleScreenState.Options
---@return AlphPuzzleScreenState
function AlphPuzzleScreenState.new(opts)
  assert(type(opts) == "table", "the puzzle screen requires its options")
  local puzzleId = assert(opts.puzzleId, "the puzzle screen requires its board identity")
  assert(
    type(puzzleId) == "number" and puzzleId % 1 == 0 and puzzleId >= 0 and puzzleId <= 3,
    "puzzle must be authored 0..3"
  )
  local lease = assert(opts.lease, "the puzzle screen requires its preparation lease")
  assert(type(lease.prepare) == "function", "the preparation lease prepares per fixed tick")
  assert(type(lease.release) == "function", "the preparation lease releases exactly once")
  local effect = opts.effect
  assert(type(effect) == "function", "the puzzle screen requires its sound cue player")
  assert(type(opts.measureDisplay) == "function", "the puzzle screen requires the display facts")
  local board = opts.board or AlphPuzzle.new(puzzleId)
  local textSpeed = opts.textSpeed or "mid"
  TextSpeedPolicy.forSpeed(textSpeed)
  assert(
    opts.frameIndex == nil or (type(opts.frameIndex) == "number" and opts.frameIndex % 1 == 0 and opts.frameIndex >= 0),
    "the puzzle frame index is a nonnegative integer"
  )
  local musicPolicy = opts.musicPolicy
  if musicPolicy ~= nil then
    assert(
      type(musicPolicy) == "table"
        and type(musicPolicy.suspend) == "function"
        and type(musicPolicy.resume) == "function",
      "the puzzle screen music policy carries suspend and resume callbacks"
    )
  end

  local self = setmetatable({
    _puzzleId = puzzleId,
    _board = board,
    _lease = lease,
    _effect = effect,
    _musicPolicy = musicPolicy,
    _musicHeld = false,
    _measureDisplay = opts.measureDisplay,
    _session = nil,
    _interaction = nil,
    _commands = nil,
    _assets = nil,
    _phase = "preparing",
    _preparationError = nil,
    _published = nil,
    _consumed = false,
    _tick = 0,
    _inputMode = opts.inputMode == "buttons" and "buttons" or "touch",
    _selectedId = nil,
    _origin = nil,
    _capturePointer = nil,
    _heldCount = 0,
    _sample = nil,
    _hoverPixel = nil,
    _hoverTile = nil,
    _sentinel = false,
    _rotateStep = 0,
    _rotateSteps = 0,
    _rotateAngleRad = 0,
    _quitAnimTicks = DEFAULT_QUIT_ANIM_TICKS,
    _quitTicks = 0,
    _confirmRevealedCount = 0,
    _confirmDelay = 0,
    _confirmAccelerated = false,
    _confirmPressedThisTick = false,
    _confirmHeldThisTick = false,
    _confirmFinished = false,
    _confirmGlyphs = 0,
    _cursorAnchor = nil,
    _textSpeed = textSpeed,
    _frameIndex = opts.frameIndex,
    _cursorSeqShown = 0,
    _cursorSeqStart = 0,
    _originStart = 0,
    _pendingAdopt = nil,
    _promptCursor = 1,
    _promptPending = nil,
    _promptConfirmTimer = 0,
    _promptHighlighted = true,
    _clearStep = 0,
    _clearTimer = 0,
    _clearBlend = 0,
    _fadeMode = nil,
    _fadeTicks = 0,
    _entryTicks = 0,
    _resolved = false,
    _released = false,
    _disposed = false,
    uiInput = UI_INPUT_PROFILE,
  }, AlphPuzzleScreenState)

  -- One executable command set shared by plan admission and the
  -- interaction: a tile press begins the lift, Quit and the prompt
  -- rows activate on the press edge, exactly as the retail touch
  -- handlers read them.
  local function validateTileAction(action)
    assert(type(action.tileId) == "number", "tile commands name their tile")
  end
  local function executeTileAction(action, _, event)
    return self:_beginLift(action.tileId, event)
  end
  local function validateNoAction() end
  local function executeQuit()
    self:_beginQuit()
  end
  local function executeYes()
    self:_answerPrompt(true)
  end
  local function executeNo()
    self:_answerPrompt(false)
  end
  local commands = {
    tile = {
      gestures = { drag = true },
      validate = validateTileAction,
      execute = executeTileAction,
    },
    quit = {
      gestures = { activateOnDown = true },
      validate = validateNoAction,
      execute = executeQuit,
    },
    yes = {
      gestures = { activateOnDown = true },
      validate = validateNoAction,
      execute = executeYes,
    },
    no = {
      gestures = { activateOnDown = true },
      validate = validateNoAction,
      execute = executeNo,
    },
  }
  self._commands = commands
  self._interaction = MenuInteraction.new({ commands = commands })
  self._session = ApplicationPresentation.new(AlphPuzzleSurface.defaults(commands))

  local ok, err = pcall(function()
    self:_publish()
  end)
  if not ok then
    self._interaction:publish(nil)
    self._session:dispose()
    self._disposed = true
    error(err, 0)
  end
  -- The retail scene-74 switch happens at application init, before
  -- the first presented frame: hold field music from construction.
  self:_suspendMusicPolicy()
  return self
end

-- Claims the field-music policy for the puzzle lifetime: the retail
-- scene-74 switch loads only the secondary SE bank, so the field
-- BGM stops under the puzzle and resumes on close. Runs once, at
-- construction.
---@param self AlphPuzzleScreenState
function AlphPuzzleScreenState:_suspendMusicPolicy()
  if self._musicHeld or self._musicPolicy == nil then
    return
  end
  self._musicPolicy.suspend()
  self._musicHeld = true
end

-- Releases the field-music hold exactly once, inside the lease
-- release funnel so disposal and preparation failure both balance.
---@param self AlphPuzzleScreenState
---@return string? resume failure
function AlphPuzzleScreenState:_resumeMusicPolicy()
  if not self._musicHeld then
    return nil
  end
  self._musicHeld = false
  local policy = self._musicPolicy
  if policy == nil then
    return nil
  end
  local ok, failure = pcall(policy.resume)
  if not ok then
    return tostring(failure)
  end
  return failure ~= nil and tostring(failure) or nil
end

---@param self AlphPuzzleScreenState
---@return string? first lease release failure
function AlphPuzzleScreenState:_releaseLease()
  if self._released then
    return nil
  end
  self._released = true
  local failure = nil
  local lease = self._lease
  self._lease = nil
  if lease ~= nil then
    local ok, err = pcall(lease.release, lease)
    if not ok then
      failure = tostring(err)
    elseif err ~= nil then
      failure = tostring(err)
    end
  end
  local musicFailure = self:_resumeMusicPolicy()
  if failure == nil then
    failure = musicFailure
  elseif musicFailure ~= nil then
    failure = failure .. "; music resume: " .. musicFailure
  end
  return failure
end

---@param cause unknown primary failure
function AlphPuzzleScreenState:_failWith(cause)
  local releaseFailure = self:_releaseLease()
  self._phase = "failed"
  -- A failed screen never advertises the bundle its lease just
  -- released: status drops the assets with the lease.
  self._assets = nil
  self._pendingAdopt = nil
  local combined = tostring(cause)
  if releaseFailure ~= nil then
    combined = combined .. "; release: " .. tostring(releaseFailure)
  end
  self._preparationError = combined
end

---@return integer? brightness level 0..16 for the current fade phase
function AlphPuzzleScreenState:_brightness()
  if self._phase == "enter" then
    return fadeBrightness(16, 0, ENTRY_FADE_TICKS, self._entryTicks)
  elseif self._phase == "fadeOut" then
    return fadeBrightness(0, 16, EXIT_FADE_TICKS, self._fadeTicks)
  elseif self._phase == "done" then
    return 16
  end
  return 0
end

-- Glyphs the confirmation printer has revealed so far. The leaf
-- printer below owns the count directly; this never derives it
-- from elapsed ticks.
---@return integer revealed glyphs
function AlphPuzzleScreenState:_confirmRevealed()
  return self._confirmRevealedCount
end

-- One native confirmation-printer substep, mirroring the retail
-- RenderText state machine (src/render_text.c state 0): an A/B
-- hold after the speedup latched clears the delay first, so the
-- substep emits at once; only a delay that remains then decrements
-- and may latch the speedup on a fresh press, consuming the
-- substep blank without emitting. At zero delay the substep emits
-- one glyph and re-arms the delay to the supplied speed minus one
-- (the retail printer's textSpeedBottom), or consumes EOS once
-- every glyph is out and latches completion for the prompt
-- admission. Both substeps of a tick read the same sampled fresh
-- and held facts, exactly as the two native print-queue runs read
-- the one keypad sample.
---@param policy { interGlyphDelay: integer, glyphBudget: integer, abAcceleration: boolean, holdAdvanceTicks: integer }
---@param bottom integer blank substeps between glyphs (supplied delay - 1)
---@param fresh boolean a fresh A/B press sampled on this tick
---@param held boolean A/B is held on this tick
function AlphPuzzleScreenState:_confirmSubstep(policy, bottom, fresh, held)
  if policy.abAcceleration and held and self._confirmAccelerated then
    self._confirmDelay = 0
  end
  if self._confirmDelay > 0 then
    self._confirmDelay = self._confirmDelay - 1
    if policy.abAcceleration and fresh then
      self._confirmAccelerated = true
      self._confirmDelay = 0
    end
    return
  end
  if self._confirmRevealedCount < self._confirmGlyphs then
    self._confirmRevealedCount = self._confirmRevealedCount + 1
    self._confirmDelay = bottom
    return
  end
  self._confirmFinished = true
end

-- One confirmation-printer tick: the retail print queue runs twice
-- per overlay iteration, so each fixed tick offers two substeps,
-- both reading this tick's one sampled fresh/held snapshot. The
-- supplied frame
-- delays are slow 8 / mid 4 / fast 1; the printer bottom is that
-- delay minus one blank substeps, so fast prints two glyphs per
-- tick with none blank. The custom fastest policy (delay 0, no
-- acceleration) keeps its two-glyphs-per-tick cadence through the
-- same two substeps. EOS latches here; the prompt itself admits
-- on the next tick's observation (see _stepTimers).
function AlphPuzzleScreenState:_stepConfirmPrinter()
  local policy = TextSpeedPolicy.forSpeed(self._textSpeed)
  local bottom = math.max(0, policy.interGlyphDelay - 1)
  for _ = 1, 2 do
    if self._confirmFinished then
      break
    end
    self:_confirmSubstep(policy, bottom, self._confirmPressedThisTick, self._confirmHeldThisTick)
  end
end

-- The drop-cursor sequence the retail task shows now: pressed while
-- the quit animation runs, disabled while a tile is lifted, idle
-- otherwise (including while the confirmation prints and prompts).
---@return integer cursor sequence
function AlphPuzzleScreenState:_cursorSeq()
  if self._selectedId ~= nil then
    return 2
  elseif self._phase == "quitAnim" then
    return 1
  end
  return 0
end

-- Resets the drop cursor's clip clock whenever its sequence changes,
-- mirroring the native SetAnimCtrlSeq reset at each transition; idle
-- time before the transition never offsets the newly selected clip.
function AlphPuzzleScreenState:_advanceCursorClock()
  local sequence = self:_cursorSeq()
  if sequence ~= self._cursorSeqShown then
    self._cursorSeqShown = sequence
    self._cursorSeqStart = self._tick
  end
end

-- The detached presentation projection: the board snapshot and the
-- gesture facts the surface paints and hit-tests. Fresh tables per
-- call; status never ticks.
---@return table<string, unknown>
function AlphPuzzleScreenState:_view()
  local view = {
    puzzleId = self._puzzleId,
    phase = self._phase,
    tiles = self._board:snapshot(),
    tickCount = self._tick,
    inputMode = self._inputMode,
    brightness = self:_brightness(),
    animating = self._phase == "enter"
      or self._phase == "rotate"
      or self._phase == "quitAnim"
      or self._phase == "confirmPrint"
      or self._phase == "clear"
      or self._phase == "fadeOut",
    frameIndex = self._frameIndex,
    confirmVisible = self._phase == "confirmPrint" or self._phase == "prompt",
    confirmRevealed = self:_confirmRevealed(),
    cursorSeq = self:_cursorSeq(),
    cursorElapsed = self._tick - self._cursorSeqStart,
    originElapsed = self._selectedId ~= nil and self._tick - self._originStart or 0,
    prompt = {
      visible = self._phase == "prompt",
      cursorIndex = self._promptCursor,
      selected = self._promptCursor == 0 and "yes" or "no",
      highlighted = self._promptHighlighted,
      pending = self._promptPending ~= nil,
    },
  }
  if self._selectedId ~= nil then
    view.selectedTileId = self._selectedId
    local anchor = assert(self._cursorAnchor, "a lifted tile carries its cursor anchor")
    view.cursorAnchor = { x = anchor.x, y = anchor.y }
    view.selectedOrigin = self._origin ~= nil and { x = self._origin.x, z = self._origin.z } or nil
    if self._phase == "rotate" then
      view.rotateTileId = self._selectedId
      view.rotateAngleRad = self._rotateAngleRad
    end
  end
  if self._phase == "holding" and self._hoverPixel ~= nil then
    view.dragPoint = { x = self._hoverPixel.x, y = self._hoverPixel.y }
    -- Origin and hover marks are independent background roles: the
    -- origin mark persists (role 2) while the hover cell carries its
    -- own mark (role 1), and hovering the origin itself merges them
    -- into the single role-3 mark. A sentinel hover marks only the
    -- origin. The view never conflates them into one mark.
    local marks = {}
    local hover = self._hoverTile
    if hover ~= nil and self._origin ~= nil then
      if not self._sentinel and hover.x == self._origin.x and hover.z == self._origin.z then
        marks[#marks + 1] = { x = self._origin.x, z = self._origin.z, role = 3 }
      else
        marks[#marks + 1] = { x = self._origin.x, z = self._origin.z, role = 2 }
        if not self._sentinel then
          marks[#marks + 1] = { x = hover.x, z = hover.z, role = 1 }
        end
      end
    end
    view.marks = marks
  end
  if self._phase == "clear" then
    view.clearBlend = self._clearBlend
  end
  return view
end

-- The presentation snapshot: the published plan, the puzzle view,
-- the committed assets once whole, readiness, and any preparation
-- failure. Fresh tables per call; status never ticks.
---@return table<string, unknown>
function AlphPuzzleScreenState:status()
  if not self._resolved and not self._disposed then
    local measurement = self._measureDisplay()
    self._session:resolve(measurement, {
      preparing = self._phase == "preparing",
      view = self:_view(),
      assets = self._assets,
    })
    self._resolved = true
  end
  local status = {
    preparing = self._phase == "preparing",
    uiInput = self.uiInput,
  }
  if not self._disposed then
    status.presentation = self._session:plan()
  end
  status.view = self:_view()
  if self._assets ~= nil then
    status.assets = self._assets
  end
  if self._preparationError ~= nil then
    status.preparationError = self._preparationError
  end
  return status
end

-- Publishes one coherent candidate: the host plan and the menu
-- token validate before anything adopts, so a rejected candidate
-- leaves the retained pair, capture, and feedback intact.
---@param self AlphPuzzleScreenState
---@return ApplicationPlan prepared host candidate
function AlphPuzzleScreenState:_publish()
  local measurement = self._measureDisplay()
  local status = self:status()
  local candidate, adopt = self._session:prepare(measurement, status)
  local token = candidate.content.menuSurface
  local adoptMenu = nil
  if token ~= nil then
    adoptMenu = self._interaction:preparePublish(token, {
      allowedKinds = AlphPuzzleSurface.stageKinds(status.view),
    })
  end
  -- The scope adoption runs inside this protected publication:
  -- both candidates validated above, and only a successfully
  -- adopted bundle is then committed to the session and the
  -- interaction. An adoption failure throws/returns here, before
  -- either publishes, and the caller's _failWith path owns the
  -- cleanup -- no usable bundle escapes, no lease leaks behind.
  local pendingAdopt = self._pendingAdopt
  if pendingAdopt ~= nil then
    self._pendingAdopt = nil
    local retirementFailure = pendingAdopt()
    if retirementFailure ~= nil then
      error(retirementFailure, 0)
    end
  end
  adopt()
  if adoptMenu ~= nil then
    adoptMenu()
  end
  self._resolved = true
  return candidate
end

---@param self AlphPuzzleScreenState
function AlphPuzzleScreenState:_stepPreparing()
  local lease = assert(self._lease, "preparation steps resolve their lease")
  local ok, outcome = pcall(lease.prepare, lease)
  if not ok then
    self:_failWith(outcome)
    return
  end
  assert(type(outcome) == "table", "the preparation lease reports its state")
  if outcome.kind == "failed" then
    self:_failWith(outcome.error or "puzzle preparation failed")
    return
  end
  if outcome.kind == "ready" then
    local assets = assert(outcome.assets, "the ready bundle carries its assets")
    assert(type(assets) == "table", "the ready bundle is a record")
    local renderer = assets.renderer or assets
    assert(type(renderer) == "table", "the ready bundle carries a renderer port")
    self._assets = assets
    local manifest = assets.manifest
    if type(manifest) == "table" and type(manifest.clips) == "table" and type(manifest.clips.cursor) == "table" then
      local quitClip = manifest.clips.cursor[1]
      if type(quitClip) == "table" and type(quitClip.totalTicks) == "number" and quitClip.totalTicks > 0 then
        self._quitAnimTicks = math.floor(quitClip.totalTicks)
      end
    end
    local manifestTexts = type(manifest) == "table" and manifest.texts or nil
    local confirmTokens = type(manifestTexts) == "table" and manifestTexts.confirmQuit or nil
    if type(confirmTokens) == "table" then
      local glyphs = 0
      for _, token in ipairs(confirmTokens) do
        if token.kind == "glyph" then
          glyphs = glyphs + 1
        end
      end
      self._confirmGlyphs = glyphs
    end
    -- The candidate adopts only after this tick's plan publishes
    -- whole (see updateFixed); until then the lease still owns it.
    self._pendingAdopt = type(outcome.adopt) == "function" and outcome.adopt or nil
    -- The preparing tick consumed this tick's whole event batch, so
    -- no press can land until the entry fade has run.
    self._phase = "enter"
    self._entryTicks = 0
  end
end

-- Lifts one movable tile on its press edge. Returns false (retiring
-- the capture at once) when the named tile has left the board or
-- stands immovable under a stale plan.
---@param tileId integer
---@param event table<string, unknown>? normalized begin event
---@return boolean
function AlphPuzzleScreenState:_beginLift(tileId, event)
  if self._phase ~= "idle" then
    return false
  end
  local record = nil
  for _, tile in ipairs(self._board:snapshot()) do
    if tile.id == tileId then
      record = tile
    end
  end
  if record == nil or record.immovable then
    return false
  end
  self._selectedId = tileId
  -- The cursor sprite appears at the tile's cell center on lift
  -- and the tile sprite offsets (-2,-2) from there (plus its
  -- rotation offset at draw); neither moves during pickup or
  -- rotation. The anchor is visual state, separate from the
  -- hover/drop bookkeeping the holding entry initializes.
  self._cursorAnchor = { x = record.x * 32 + 48, y = record.z * 32 + 16 }
  self._origin = { x = record.x, z = record.z }
  self._originStart = self._tick
  self._capturePointer = event ~= nil and event.pointerId or nil
  self._heldCount = 0
  self._sample = event ~= nil and type(event.x) == "number" and { x = event.x, y = event.y } or nil
  self._hoverPixel = nil
  self._hoverTile = nil
  self._sentinel = false
  self._inputMode = "touch"
  self._phase = "pickup"
  self._effect(SELECT_CUE)
  return true
end

---@param self AlphPuzzleScreenState
function AlphPuzzleScreenState:_beginQuit()
  if self._phase ~= "idle" then
    return
  end
  self._inputMode = "touch"
  self._phase = "quitAnim"
  self._quitTicks = 0
  self._effect(QUIT_CUE)
end

-- Latches the prompt answer behind the retail eight-tick
-- confirmation blink (yes_no_prompt.c): BUTTON9 voices at once,
-- the chosen row blinks, and only then does the answer commit.
---@param yes boolean
function AlphPuzzleScreenState:_answerPrompt(yes)
  if self._phase ~= "prompt" or self._promptPending ~= nil then
    return
  end
  self._promptPending = yes and "yes" or "no"
  self._promptConfirmTimer = 0
  self._promptHighlighted = true
  self._promptCursor = yes and 0 or 1
  self._effect(PROMPT_CUE)
end

-- Commits a latched prompt answer once its confirmation blink runs out.
function AlphPuzzleScreenState:_commitPromptAnswer()
  local choice = assert(self._promptPending, "a committing prompt carries its latched answer")
  self._promptPending = nil
  self._promptHighlighted = true
  if choice == "yes" then
    self._phase = "fadeOut"
    self._fadeMode = "quit"
    self._fadeTicks = 0
  else
    self._phase = "idle"
  end
  self._promptCursor = 1
end

---@param self AlphPuzzleScreenState
function AlphPuzzleScreenState:_clearSelection()
  self._selectedId = nil
  self._cursorAnchor = nil
  self._origin = nil
  self._capturePointer = nil
  self._heldCount = 0
  self._sample = nil
  self._hoverPixel = nil
  self._hoverTile = nil
  self._sentinel = false
  self._rotateStep = 0
  self._rotateSteps = 0
  self._rotateAngleRad = 0
end

---@param self AlphPuzzleScreenState
function AlphPuzzleScreenState:_startClear()
  self._phase = "clear"
  self._clearStep = 0
  self._clearTimer = 0
  self._clearBlend = 0
end

-- Resolves the held sample to its drop hover exactly as the retail
-- holding tick does: clamp the sample, quantize to a board cell,
-- and leave the (0,0) sentinel standing when that cell is a corner
-- or another tile's cell.
---@param self AlphPuzzleScreenState
function AlphPuzzleScreenState:_computeHover()
  local sample = assert(self._sample, "holding resolves its last sample")
  local x = math.max(48, math.min(208, sample.x))
  local y = math.max(16, math.min(176, sample.y))
  self._hoverPixel = { x = x, y = y }
  local cellX = math.floor((x - 32) / 32)
  local cellZ = math.floor(y / 32)
  local corner = (cellX == 0 or cellX == 5) and (cellZ == 0 or cellZ == 5)
  local occupiedOther = false
  for _, tile in ipairs(self._board:snapshot()) do
    if tile.id ~= self._selectedId and tile.x == cellX and tile.z == cellZ then
      occupiedOther = true
    end
  end
  if corner or occupiedOther or cellX < 0 or cellX > 5 or cellZ < 0 or cellZ > 5 then
    self._hoverTile = { x = 0, z = 0 }
    self._sentinel = true
  else
    self._hoverTile = { x = cellX, z = cellZ }
    self._sentinel = false
  end
end

-- Releases a held tile onto its last held hover: the sentinel snaps
-- home with the rejection cue, a legal cell (its own included)
-- commits one model move with the slate cue. Solved boards clear.
---@param self AlphPuzzleScreenState
function AlphPuzzleScreenState:_dropHeld()
  local tileId = assert(self._selectedId, "a held drop names its tile")
  if self._sentinel or self._hoverTile == nil then
    self._effect(REJECT_CUE)
  else
    self._effect(SELECT_CUE)
    local moved = self._board:move(tileId, self._hoverTile.x, self._hoverTile.z)
    assert(moved, "a resolved legal hover commits its move")
  end
  self:_clearSelection()
  if self._board:isSolved() then
    self:_startClear()
  else
    self._phase = "idle"
  end
end

-- Releases the captured tile exactly as an admitted pointer-up
-- does: a pickup turns into the rotation, a holding tile drops
-- on its last held hover (resolved from a sample that arrived in
-- this same batch, never the release coordinates). Retail has no
-- touch-cancel event -- losing the held touch IS the release
-- (alph_puzzle.c pickup/holding poll System_GetTouchHeld) -- so
-- OS-level cancellation rides this same transition.
---@param self AlphPuzzleScreenState
function AlphPuzzleScreenState:_releaseCaptured()
  if self._phase == "pickup" then
    self._phase = "rotate"
    self._rotateStep = 0
    self._rotateSteps = 0
    local record = nil
    for _, tile in ipairs(self._board:snapshot()) do
      if tile.id == self._selectedId then
        record = tile
      end
    end
    self._rotateAngleRad = assert(record, "a lifting tile stands on the board").rotation * (math.pi / 2)
  elseif self._phase == "holding" then
    if self._sample ~= nil then
      self:_computeHover()
    end
    self:_dropHeld()
  end
end

---@param self AlphPuzzleScreenState
---@param event table<string, unknown> mapped touch/navigate edge
function AlphPuzzleScreenState:_dispatchPointer(event)
  local pointerType = event.phase == "down" and "down"
    or event.phase == "move" and "move"
    or event.phase == "up" and "up"
    or "cancel"
  local pointerId = assert(event.pointerId, "pointer edges name their pointer")
  if pointerType == "down" then
    -- Only an admitted press (a MenuInteraction outcome) publishes
    -- touch modality: a miss on a non-actionable cell changes
    -- nothing. Activation and drag-begin commands already executed
    -- inside the interaction dispatch.
    local outcome = self._interaction:pointer({ type = "down", pointerId = pointerId, x = event.x, y = event.y })
    -- Once a prompt answer latches, retail never re-reads input
    -- during the blink: the answering modality stays frozen.
    if outcome ~= nil and self._promptPending == nil then
      self._inputMode = "touch"
    end
  elseif pointerType == "move" then
    if self._capturePointer == pointerId and type(event.x) == "number" then
      local outcome = self._interaction:pointer({ type = "move", pointerId = pointerId, x = event.x, y = event.y })
      -- An interaction-level rejection (the capture itself was
      -- refused, not an OS touch loss) snaps the tile back; only
      -- OS cancellation and admitted releases commit the gesture.
      if outcome == nil or outcome.type == "cancel" then
        self:_clearSelection()
        self._phase = "idle"
        return
      end
      self._sample = { x = event.x, y = event.y }
    end
  elseif pointerType == "up" then
    local captured = self._capturePointer == pointerId
    local outcome = self._interaction:pointer({ type = "up", pointerId = pointerId, x = event.x, y = event.y })
    -- Only the interaction's admitted end outcome on our capture may
    -- commit a rotate or drop; a nil or cancelled outcome (stale or
    -- rejected capture) answers nothing.
    if not captured then
      return
    end
    if outcome == nil or outcome.type ~= "end" then
      if self._phase == "pickup" or self._phase == "holding" then
        self:_clearSelection()
        self._phase = "idle"
      end
      return
    end
    self:_releaseCaptured()
  else
    self._interaction:pointer({ type = "cancel", pointerId = pointerId })
    if self._capturePointer == pointerId and (self._phase == "pickup" or self._phase == "holding") then
      self:_releaseCaptured()
    end
  end
end

---@param self AlphPuzzleScreenState
---@param event table<string, unknown> prompt keyboard edge
function AlphPuzzleScreenState:_dispatchPromptKey(event)
  if self._phase ~= "prompt" or event["repeat"] == true then
    return
  end
  if event.type == "navigate" then
    if (event.direction == "down" or event.direction == "up") and self._promptPending == nil then
      self._inputMode = "buttons"
      self._promptCursor = 1 - self._promptCursor
      self._effect(QUIT_CUE)
    end
  elseif event.type == "confirm" then
    -- Answers ride the same admitted commands touch executes, and
    -- the prompt's keyboard use publishes buttons modality exactly
    -- like the retail prompt propagates its own input state. Once
    -- an answer latches, later edges change nothing: the answering
    -- modality stays frozen through the blink.
    if self._promptPending == nil then
      self._inputMode = "buttons"
    end
    self._interaction:executeCommand({ kind = self._promptCursor == 0 and "yes" or "no" }, "buttons")
  elseif event.type == "cancel" then
    if self._promptPending == nil then
      self._inputMode = "buttons"
    end
    self._interaction:executeCommand({ kind = "no" }, "buttons")
  end
end

-- One fixed tick of phase timers. Runs only for the phase that
-- stood at tick start, so a phase entered by this tick's events
-- (rotation, clear, quit animation, entry) first advances on the
-- next tick, exactly as the retail state returns chain. The
-- prompt blink likewise starts counting only on ticks after the
-- answering edge latched the answer.
---@param phaseAtStart string
---@param promptPendingAtStart boolean
function AlphPuzzleScreenState:_stepTimers(phaseAtStart, promptPendingAtStart)
  if phaseAtStart == "enter" and self._phase == "enter" then
    self._entryTicks = self._entryTicks + 1
    if self._entryTicks >= ENTRY_FADE_TICKS then
      self._phase = "idle"
    end
  elseif phaseAtStart == "pickup" and self._phase == "pickup" then
    -- Postfix threshold: the counter reads before it increments, so
    -- the holding state begins on the third held update.
    if self._heldCount >= 2 then
      self._heldCount = 0
      local origin = assert(self._origin, "holding names its origin")
      self._hoverPixel = { x = origin.x * 32 + 64, y = origin.z * 32 + 32 }
      self._hoverTile = { x = origin.x, z = origin.z }
      self._sentinel = false
      self._phase = "holding"
    else
      self._heldCount = self._heldCount + 1
    end
  elseif phaseAtStart == "holding" and self._phase == "holding" then
    if self._sample ~= nil then
      self:_computeHover()
      -- Only an actual holding update moves the sprites, to the
      -- clamped held sample; entering holding left them at the
      -- lift anchor.
      local hover = assert(self._hoverPixel, "holding updates resolve their hover sample")
      self._cursorAnchor = { x = hover.x, y = hover.y }
    end
  elseif phaseAtStart == "rotate" and self._phase == "rotate" then
    if self._rotateStep == 0 then
      self._effect(ROTATE_CUE)
      self._rotateStep = 1
    elseif self._rotateStep == 1 then
      local tileId = assert(self._selectedId, "rotation names its tile")
      local base = 0
      for _, tile in ipairs(self._board:snapshot()) do
        if tile.id == tileId then
          base = tile.rotation
        end
      end
      self._rotateAngleRad = (base + self._rotateSteps / 8) * (math.pi / 2)
      self._rotateSteps = self._rotateSteps + 1
      if self._rotateSteps >= 8 then
        self._rotateStep = 2
      end
    else
      local tileId = assert(self._selectedId, "rotation commits its tile")
      assert(self._board:rotate(tileId), "a lifting tile turns")
      self:_clearSelection()
      if self._board:isSolved() then
        self:_startClear()
      else
        self._phase = "idle"
      end
    end
  elseif phaseAtStart == "quitAnim" and self._phase == "quitAnim" then
    self._quitTicks = self._quitTicks + 1
    if self._quitTicks >= self._quitAnimTicks then
      self._phase = "confirmPrint"
      self._confirmRevealedCount = 0
      self._confirmDelay = 0
      self._confirmAccelerated = false
      self._confirmPressedThisTick = false
      self._confirmHeldThisTick = false
      self._confirmFinished = false
    end
  elseif phaseAtStart == "confirmPrint" and self._phase == "confirmPrint" then
    if self._confirmFinished then
      -- The printer finished on an earlier tick's EOS substep; the
      -- retail task observes completion at the top of its next
      -- iteration and only then opens the prompt, so presses on
      -- the admission tick never answer it.
      self._phase = "prompt"
      self._promptCursor = 1
      self._promptPending = nil
      self._promptHighlighted = true
    else
      self:_stepConfirmPrinter()
    end
  elseif
    phaseAtStart == "prompt"
    and self._phase == "prompt"
    and promptPendingAtStart
    and self._promptPending ~= nil
  then
    local timer = self._promptConfirmTimer
    if timer >= 8 then
      self:_commitPromptAnswer()
    else
      self._promptHighlighted = timer % 4 < 2
      self._promptConfirmTimer = timer + 1
    end
  elseif phaseAtStart == "clear" and self._phase == "clear" then
    if self._clearStep == 0 then
      self._effect(SOLVED_CUE)
      self._clearStep = 1
    elseif self._clearStep == 1 then
      local timer = self._clearTimer
      self._clearBlend = math.min(1, timer / 16)
      self._clearTimer = timer + 1
      if timer >= 15 then
        self._clearStep = 2
      end
    elseif self._clearStep == 2 then
      local timer = self._clearTimer
      self._clearBlend = math.min(1, timer / 16)
      self._clearTimer = timer - 1
      if timer == 0 then
        self._clearStep = 3
      end
    else
      self._clearStep = 0
      self._clearTimer = 0
      self._clearBlend = 0
      self._phase = "fadeOut"
      self._fadeMode = "solved"
      self._fadeTicks = 0
    end
  elseif phaseAtStart == "fadeOut" and self._phase == "fadeOut" then
    self._fadeTicks = self._fadeTicks + 1
    if self._fadeTicks >= EXIT_FADE_TICKS then
      local result
      if self._fadeMode == "solved" then
        result = self._board:finish()
      else
        result = self._board:quit()
      end
      assert(result ~= nil, "a terminal fade reports its board result")
      self._published = { puzzleId = self._puzzleId, solved = result.solved, inputMode = self._inputMode }
      self._phase = "done"
    end
  end
end

-- One fixed tick: preparation advances the lease alone; the board
-- maps this tick's edges through the published plan, dispatches
-- them against the live phase, then advances that phase's timers
-- once. Status reads never tick. The held-button snapshot rides
-- alongside the edge batch: a physical hold produces one fresh
-- edge at press time and then only held facts, exactly as the
-- field input owner publishes them.
---@param events table[]
---@param heldButtons { actionDown: boolean?, cancelDown: boolean? }? current held A/B facts
function AlphPuzzleScreenState:updateFixed(events, heldButtons)
  assert(type(events) == "table", "the puzzle input must be an event list")
  assert(heldButtons == nil or type(heldButtons) == "table", "the puzzle held buttons are a snapshot record")
  if heldButtons ~= nil then
    assert(
      heldButtons.actionDown == nil or type(heldButtons.actionDown) == "boolean",
      "the held snapshot's action fact is boolean"
    )
    assert(
      heldButtons.cancelDown == nil or type(heldButtons.cancelDown) == "boolean",
      "the held snapshot's cancel fact is boolean"
    )
  end
  if self._disposed then
    return
  end
  self._tick = self._tick + 1
  self:_suspendMusicPolicy()
  if self._phase == "preparing" then
    self:_stepPreparing()
  elseif self._phase ~= "failed" and self._phase ~= "done" then
    local phaseAtStart = self._phase
    local promptPendingAtStart = self._promptPending ~= nil
    self._confirmPressedThisTick = false
    self._confirmHeldThisTick = heldButtons ~= nil
      and (heldButtons.actionDown == true or heldButtons.cancelDown == true)
    local mapped = self._session:mapInput(events, self:status())
    for _, event in ipairs(mapped) do
      if event.type == "touch" then
        self:_dispatchPointer(event)
      elseif event.type == "pointer_cancel" then
        self._interaction:pointerCancel(event.pointerId)
        if self._capturePointer == event.pointerId and (self._phase == "pickup" or self._phase == "holding") then
          self:_releaseCaptured()
        end
      elseif self._phase == "confirmPrint" then
        -- While the confirmation prints, a confirm/cancel edge
        -- only feeds the printer's acceleration state; it can
        -- never answer the prompt before printing completes.
        if (event.type == "confirm" or event.type == "cancel") and event["repeat"] ~= true then
          self._confirmPressedThisTick = true
        end
      elseif event.type == "navigate" or event.type == "confirm" or event.type == "cancel" then
        self:_dispatchPromptKey(event)
      end
    end
    self:_stepTimers(phaseAtStart, promptPendingAtStart)
    self:_advanceCursorClock()
  end
  local ok, failure = pcall(function()
    self:_publish()
  end)
  if not ok then
    if self._phase == "failed" then
      return
    end
    self:_failWith(failure)
    return
  end
end

-- Delivers the terminal result exactly once after the closing fade,
-- or nil while the puzzle still runs. Disposal abandons an untaken
-- result.
---@return table<string, unknown>? detached terminal result
function AlphPuzzleScreenState:takeResult()
  if self._disposed or self._consumed then
    return nil
  end
  local result = self._published
  if result == nil then
    return nil
  end
  self._consumed = true
  self._published = nil
  return result
end

-- Drops every pointer capture on focus or layout change. The
-- capture loss releases the held tile exactly like a lift (retail
-- polls held-touch loss as the release), so no stale release can
-- answer afterwards and no gesture is silently swallowed.
function AlphPuzzleScreenState:cancelPointerCapture()
  if self._disposed then
    return
  end
  self._session:cancelPointers()
  self._interaction:invalidate()
  if self._phase == "pickup" or self._phase == "holding" then
    self:_releaseCaptured()
  end
end

-- Idempotent release of the per-open lifetime: the interaction, the
-- session, and the lease release exactly once in every phase; a
-- pending result is discarded. Returns the first lease cleanup
-- failure so an ordinary close surfaces instead of latching clean.
---@return string? first lease cleanup failure
function AlphPuzzleScreenState:dispose()
  if self._disposed then
    return nil
  end
  self._disposed = true
  self._interaction:publish(nil)
  self._session:dispose()
  self._pendingAdopt = nil
  local failure = self:_releaseLease()
  self._published = nil
  return failure
end

return AlphPuzzleScreenState
