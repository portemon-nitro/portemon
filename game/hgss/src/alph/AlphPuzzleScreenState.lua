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
-- press waits out the cursor animation, then the shared prompt opens
-- on No -- declining preserves the board exactly, confirming fades
-- to the unsolved result. Pointer edges route through the published
-- MenuInteraction plan (drag capture for tiles, activate-on-down for
-- Quit and the prompt rows); the model stays the sole board owner and
-- this screen owns only gesture, phase, and timer state. Preparation
-- failure lands in the published status so the script host owns the
-- terminal fault.

local AlphPuzzle = require("libs.hgss.src.field.AlphPuzzle")
local AlphPuzzleSurface = require("game.hgss.src.alph.AlphPuzzleSurface")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local MenuInteraction = require("libs.ui.src.MenuInteraction")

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
---@field _phase string preparing, enter, idle, pickup, holding, rotate, quitAnim, prompt, clear, fadeOut, done, or failed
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
---@field _promptCursor integer shared prompt cursor: 0 Yes, 1 No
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
---@field measureDisplay fun(): table<string, unknown> the current display facts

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

  local self = setmetatable({
    _puzzleId = puzzleId,
    _board = board,
    _lease = lease,
    _effect = effect,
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
    _promptCursor = 1,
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
  return self
end

---@param self AlphPuzzleScreenState
---@return string? first lease release failure
function AlphPuzzleScreenState:_releaseLease()
  if self._released then
    return nil
  end
  self._released = true
  local lease = self._lease
  self._lease = nil
  if lease ~= nil then
    local ok, failure = pcall(lease.release, lease)
    if not ok then
      return tostring(failure)
    end
    if failure ~= nil then
      return tostring(failure)
    end
  end
  return nil
end

---@param cause unknown primary failure
function AlphPuzzleScreenState:_failWith(cause)
  local releaseFailure = self:_releaseLease()
  self._phase = "failed"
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
      or self._phase == "clear"
      or self._phase == "fadeOut",
    prompt = {
      visible = self._phase == "prompt",
      cursorIndex = self._promptCursor,
      selected = self._promptCursor == 0 and "yes" or "no",
    },
  }
  if self._selectedId ~= nil then
    view.selectedTileId = self._selectedId
    view.selectedOrigin = self._origin ~= nil and { x = self._origin.x, z = self._origin.z } or nil
    if self._phase == "rotate" then
      view.rotateTileId = self._selectedId
      view.rotateAngleRad = self._rotateAngleRad
    end
  end
  if self._phase == "holding" and self._hoverPixel ~= nil then
    view.dragPoint = { x = self._hoverPixel.x, y = self._hoverPixel.y }
    local hover = self._hoverTile
    if hover ~= nil and self._origin ~= nil then
      if hover.x == self._origin.x and hover.z == self._origin.z and not self._sentinel then
        view.hover = { x = hover.x, z = hover.z, role = 3 }
      elseif self._sentinel then
        view.hover = { x = self._origin.x, z = self._origin.z, role = 2 }
      else
        view.hover = { x = hover.x, z = hover.z, role = 1 }
      end
    end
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
  if token ~= nil then
    local adoptMenu = self._interaction:preparePublish(token, {
      allowedKinds = AlphPuzzleSurface.stageKinds(status.view),
    })
    adopt()
    adoptMenu()
  else
    adopt()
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
    if outcome.retirementError ~= nil then
      self:_failWith(outcome.retirementError)
      return
    end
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
  self._origin = { x = record.x, z = record.z }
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

---@param yes boolean
function AlphPuzzleScreenState:_answerPrompt(yes)
  if self._phase ~= "prompt" then
    return
  end
  if yes then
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

---@param self AlphPuzzleScreenState
---@param event table<string, unknown> mapped touch/navigate edge
function AlphPuzzleScreenState:_dispatchPointer(event)
  local pointerType = event.phase == "down" and "down"
    or event.phase == "move" and "move"
    or event.phase == "up" and "up"
    or "cancel"
  local pointerId = assert(event.pointerId, "pointer edges name their pointer")
  if pointerType == "down" then
    self._inputMode = "touch"
    self._interaction:pointer({ type = "down", pointerId = pointerId, x = event.x, y = event.y })
  elseif pointerType == "move" then
    if self._capturePointer == pointerId and type(event.x) == "number" then
      self._sample = { x = event.x, y = event.y }
    end
    self._interaction:pointer({ type = "move", pointerId = pointerId, x = event.x, y = event.y })
  elseif pointerType == "up" then
    local captured = self._capturePointer == pointerId
    self._interaction:pointer({ type = "up", pointerId = pointerId, x = event.x, y = event.y })
    if captured and self._phase == "pickup" then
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
    elseif captured and self._phase == "holding" then
      self:_dropHeld()
    end
  else
    self._interaction:pointer({ type = "cancel", pointerId = pointerId })
    if self._capturePointer == pointerId and (self._phase == "pickup" or self._phase == "holding") then
      self:_clearSelection()
      self._phase = "idle"
    end
  end
end

---@param self AlphPuzzleScreenState
---@param event table<string, unknown> prompt keyboard edge
function AlphPuzzleScreenState:_dispatchPromptKey(event)
  if self._phase ~= "prompt" then
    return
  end
  if event.type == "navigate" and event["repeat"] ~= true then
    if event.direction == "down" or event.direction == "up" then
      self._promptCursor = 1 - self._promptCursor
    end
  elseif event.type == "confirm" then
    self:_answerPrompt(self._promptCursor == 0)
  elseif event.type == "cancel" then
    self:_answerPrompt(false)
  end
end

-- One fixed tick of phase timers. Runs only for the phase that
-- stood at tick start, so a phase entered by this tick's events
-- (rotation, clear, quit animation, entry) first advances on the
-- next tick, exactly as the retail state returns chain.
---@param phaseAtStart string
function AlphPuzzleScreenState:_stepTimers(phaseAtStart)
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
      self._phase = "prompt"
      self._promptCursor = 1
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
-- once. Status reads never tick.
---@param events table[]
function AlphPuzzleScreenState:updateFixed(events)
  assert(type(events) == "table", "the puzzle input must be an event list")
  if self._disposed then
    return
  end
  self._tick = self._tick + 1
  if self._phase == "preparing" then
    self:_stepPreparing()
  elseif self._phase ~= "failed" and self._phase ~= "done" then
    local phaseAtStart = self._phase
    local mapped = self._session:mapInput(events, self:status())
    for _, event in ipairs(mapped) do
      if event.type == "touch" then
        self:_dispatchPointer(event)
      elseif event.type == "pointer_cancel" then
        if self._capturePointer == event.pointerId and (self._phase == "pickup" or self._phase == "holding") then
          self._interaction:pointerCancel(event.pointerId)
          self:_clearSelection()
          self._phase = "idle"
        end
      elseif event.type == "navigate" or event.type == "confirm" or event.type == "cancel" then
        self:_dispatchPromptKey(event)
      end
    end
    self:_stepTimers(phaseAtStart)
  end
  local ok, failure = pcall(function()
    self:_publish()
  end)
  if not ok then
    if self._phase == "failed" then
      return
    end
    self:_failWith(failure)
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

-- Drops every pointer capture so a stale release can never answer
-- after focus or layout changes: a lifted tile snaps back to its
-- unchanged origin with no rotation or drop.
function AlphPuzzleScreenState:cancelPointerCapture()
  if self._disposed then
    return
  end
  self._session:cancelPointers()
  self._interaction:invalidate()
  if self._phase == "pickup" or self._phase == "holding" then
    self:_clearSelection()
    self._phase = "idle"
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
  local failure = self:_releaseLease()
  self._published = nil
  return failure
end

return AlphPuzzleScreenState
