-- The radio card's exact tuner interaction: semantic pad, preset, and
-- fine-step handling over the source circular hit areas,
-- station-versus-signal lifecycle against the broadcast program, and tuner
-- persistence at unload. The controller owns input and selection state and
-- asks its private reception policy plus the program; it never draws.
-- Tuning coordinates persist only at the source commit point (dispose);
-- entry resolves the remembered cursor like the source Radio_Start. Pure
-- input owner: no love, no I/O.

local RadioAudioBindings = require("game.hgss.src.pokegear.RadioAudioBindings")

---@class RadioController
---@field _state table<string, unknown> the borrowed durable companion owner
---@field _program table<string, unknown> the borrowed broadcast program
---@field _map table<string, unknown> the borrowed live map facts
---@field _audio table<string, unknown>? the semantic radio audio facade
---@field _fieldAudio table<string, unknown>? the field audio settlement owner
---@field _receptionKey string the channel table behind the tracked selection
---@field _moved boolean whether input moved the tuner since the last recompute under the frozen table
---@field _cursor { x: integer, y: integer } the source tuner position
---@field _selectedButton integer the remembered preset button, 0..3
---@field _presetShown boolean whether the selected preset button marker is lit
---@field _started boolean whether the source Radio_Start resolution has run
---@field _pendingStart integer? entry-fade ticks left before the deferred station open
---@field _dragging boolean whether an accepted cursor grab owns the pad
---@field _station integer the tuned station, 0..7, or 255 for none
---@field _signal integer the tuned signal: 2 clear, 1 weak, 0 none
---@field _tuned boolean whether this session initiated or changed a tuning
---@field _settled boolean whether this session's audio was already settled
---@field _fadedFieldMusic boolean whether an untuned entry faded the field BGM out
---@field _effect fun(sequence: string)? source UI sound effect boundary
---@field _disposed boolean
local RadioController = {}
RadioController.__index = RadioController

local TUNING_CENTER_X, TUNING_CENTER_Y, TUNING_RADIUS = 128, 92, 52
local NO_STATION = 255

-- Paired clear/weak circles per reception table, in source flat order:
-- each pair is { x, y, clearRadius, weakRadius }.
local CHANNEL_PAIRS = {
  johto = {
    { 112, 76, 4, 16 },
    { 152, 76, 4, 20 },
    { 96, 108, 4, 16 },
    { 136, 116, 4, 20 },
  },
  kanto = {
    { 112, 76, 4, 16 },
    { 152, 76, 4, 20 },
    { 96, 108, 4, 16 },
  },
  ["kanto-expn"] = {
    { 112, 76, 4, 16 },
    { 152, 76, 4, 20 },
    { 96, 108, 4, 16 },
    { 136, 116, 4, 20 },
    { 128, 48, 4, 8 },
  },
  alph = {
    { 128, 92, 4, 16 },
  },
  rocket = {
    { 128, 92, 38, 52 },
  },
  mahogany = {
    { 128, 92, 38, 52 },
  },
  none = {},
}

-- Single-pair tables resolve to their fixed station; channel tables map
-- the pair index to the station.
local FIXED_STATION = {
  alph = 5,
  rocket = 6,
  mahogany = 7,
}

-- Preset buttons snap through the fixed Johto centers in order even when
-- the active table has fewer stations.
local PRESET_CENTERS = {
  { x = 112, y = 76 },
  { x = 152, y = 76 },
  { x = 96, y = 108 },
  { x = 136, y = 116 },
}

---@param x number
---@param y number
---@param cx number
---@param cy number
---@param radius number
---@return boolean
local function insideStrict(x, y, cx, cy, radius)
  local dx = x - cx
  local dy = y - cy
  return dx * dx + dy * dy < radius * radius
end

---@param x number
---@param y number
---@return boolean
local function insideTuningRim(x, y)
  local dx = x - TUNING_CENTER_X
  local dy = y - TUNING_CENTER_Y
  return dx * dx + dy * dy < TUNING_RADIUS * TUNING_RADIUS
end

---@param value unknown
---@return boolean
local function isFiniteCoordinate(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- Maps one continuous logical-domain aim to the nearest legal integer dial
-- coordinate under the same rim predicate the tuner uses. The caller's
-- state is untouched on rejection.
---@param x unknown
---@param y unknown
---@return integer, integer
local function quantizeCursor(x, y)
  if
    not isFiniteCoordinate(x)
    or not isFiniteCoordinate(y)
    or not insideTuningRim(x --[[@as number]], y --[[@as number]])
  then
    error("radio cursor must lie inside the tuning dial", 0)
  end
  local aimX, aimY =
    x, --[[@as number]]
    y --[[@as number]]
  local baseX = math.floor(aimX + 0.5)
  local baseY = math.floor(aimY + 0.5)
  local bestX, bestY, bestDistance = nil, nil, nil
  for candidateX = baseX - 1, baseX + 1 do
    for candidateY = baseY - 1, baseY + 1 do
      if insideTuningRim(candidateX, candidateY) then
        local dx, dy = candidateX - aimX, candidateY - aimY
        local distance = dx * dx + dy * dy
        local nearer = bestDistance == nil
          or distance < bestDistance
          or (distance == bestDistance and (candidateX < bestX or (candidateX == bestX and candidateY < bestY)))
        if nearer then
          bestX, bestY, bestDistance = candidateX, candidateY, distance
        end
      end
    end
  end
  assert(bestX ~= nil and bestY ~= nil, "the tuning dial contains a legal integer cursor")
  return bestX, bestY
end

---@param key string
---@param x integer
---@param y integer
---@return integer station, integer signal
local function resolveTuning(key, x, y)
  local pairs = CHANNEL_PAIRS[key] or CHANNEL_PAIRS.none
  assert(type(pairs) == "table", "the reception key carries its channel pairs")
  for index, pair in ipairs(pairs) do
    assert(type(pair) == "table", "channel pairs carry their circles")
    local cx, cy, clearRadius, weakRadius = pair[1], pair[2], pair[3], pair[4]
    assert(type(cx) == "number" and type(cy) == "number", "channel pairs carry their centers")
    local station = FIXED_STATION[key]
    if station == nil then
      station = index - 1
    end
    assert(type(station) == "number", "channel pairs map to stations")
    if insideStrict(x, y, cx, cy, clearRadius) then
      return station, 2
    end
    if insideStrict(x, y, cx, cy, weakRadius) then
      return station, 1
    end
  end
  return NO_STATION, 0
end

---@class RadioController.Options
---@field state table<string, unknown> the durable companion owner
---@field catalog table<string, unknown> the borrowed compiled asset family
---@field program table<string, unknown> the broadcast program owner
---@field reception table<string, unknown> the channel selection policy
---@field presentation table<string, unknown> the borrowed presentation owner
---@field map table<string, unknown> the live map signal facts
---@field flags table<string, unknown>|fun(): table<string, unknown> story flags read once at construction
---@field audio table<string, unknown>? the semantic radio audio facade
---@field fieldAudio table<string, unknown>? the field audio settlement owner
---@field effect fun(sequence: string)? source UI sound effect boundary

---@param opts RadioController.Options
---@return RadioController
function RadioController.new(opts)
  assert(type(opts) == "table", "the radio card requires its options")
  assert(
    type(opts.state) == "table"
      and type(opts.state.readPreferences) == "function"
      and type(opts.state.setPreference) == "function",
    "the radio card requires the durable companion owner"
  )
  assert(type(opts.catalog) == "table", "the radio card borrows its compiled asset family")
  assert(
    type(opts.program) == "table"
      and type(opts.program.begin) == "function"
      and type(opts.program.setSignal) == "function"
      and type(opts.program.endProgram) == "function"
      and type(opts.program.closeStation) == "function",
    "the radio card requires its broadcast program"
  )
  assert(
    type(opts.reception) == "table" and type(opts.reception.forContext) == "function",
    "the radio card requires its channel selection policy"
  )
  assert(type(opts.presentation) == "table", "the radio card borrows its presentation owner")
  assert(type(opts.map) == "table", "the radio card borrows its live map facts")
  assert(type(opts.flags) == "table" or type(opts.flags) == "function", "the radio card requires its story flags")
  local audio = opts.audio
  if audio ~= nil then
    assert(
      type(audio) == "table"
        and type(audio.currentRadioRole) == "function"
        and type(audio.currentRadioSequence) == "function"
        and type(audio.radioIsPlaying) == "function",
      "the radio card audio facade reports its admitted role, latch, and liveness"
    )
  end
  local fieldAudio = opts.fieldAudio
  if fieldAudio ~= nil then
    assert(
      type(fieldAudio) == "table"
        and type(fieldAudio.effectiveMusic) == "function"
        and type(fieldAudio.fadeMusicOut) == "function"
        and type(fieldAudio.finishRadioUi) == "function",
      "the radio card settles through the field audio owner"
    )
  end
  assert(opts.effect == nil or type(opts.effect) == "function", "the radio sound boundary must be a function")
  local preferences = opts.state:readPreferences()
  assert(type(preferences) == "table", "the radio card reads its saved preferences")
  local saved = preferences.radioCursor
  assert(
    type(saved) == "table" and type(saved.x) == "number" and type(saved.y) == "number",
    "the radio card reads its remembered tuner position"
  )
  assert(saved.x % 1 == 0 and saved.y % 1 == 0, "the saved tuner position stays integral")
  local flags = type(opts.flags) == "function" and opts.flags() or opts.flags
  assert(type(flags) == "table", "channel selection reads its story flags")
  local initialKey = opts.reception.forContext(opts.map, flags)
  assert(type(initialKey) == "string", "channel selection names its reception table")
  local controller = setmetatable({
    _state = opts.state,
    _catalog = opts.catalog,
    _program = opts.program,
    _presentation = opts.presentation,
    _map = opts.map,
    _audio = audio,
    _fieldAudio = fieldAudio,
    _cursor = { x = saved.x, y = saved.y },
    _effect = opts.effect,
    _receptionKey = initialKey,
    _moved = false,
    _selectedButton = 3,
    _presetShown = false,
    _started = false,
    _pendingStart = nil,
    _dragging = false,
    _station = NO_STATION,
    _signal = 0,
    _tuned = false,
    _settled = false,
    _fadedFieldMusic = false,
    _disposed = false,
  }, RadioController)
  -- Construction is the source Radio_Load: it records the remembered
  -- cursor and channel table only and touches no audio. The shell may
  -- build this card as a pending switch candidate that is never
  -- committed, and such a candidate must stay silent and disposable
  -- without consequence. Radio_Start runs on the first fixed tick (see
  -- _start), which every committed card receives before any dispose.
  return controller
end

-- The source Radio_Start resolution, deferred to the first fixed tick of
-- a committed card. Entry mirrors FadeIn/FadeInApp: the field BGM fades
-- out over six frames first, and only then does Radio_Start open the
-- tuned station, so a tuned entry defers its station open by the fade
-- while input waits (the source input loop starts after the fade). A
-- stationless cursor stops any surviving radio latch at once and fades
-- the field BGM out over six frames like the source FadeIn; the exit
-- settlement restores it unless a station takes over.
function RadioController:_start()
  if self._started then
    return
  end
  self._started = true
  local cursor = self._cursor
  assert(type(cursor) == "table", "the tuner keeps its cursor")
  local station = resolveTuning(self._receptionKey, cursor.x, cursor.y)
  local fieldAudio = self._fieldAudio
  if station ~= NO_STATION then
    if fieldAudio ~= nil then
      fieldAudio:fadeMusicOut({ target = 0, durationTicks = 6 })
      self._fadedFieldMusic = true
    end
    self._pendingStart = 6
    return
  end
  self._moved = true
  self:_refreshReception()
  local audio = self._audio
  if audio ~= nil and type(audio.stopRadio) == "function" then
    audio.stopRadio(audio)
  end
  if fieldAudio ~= nil then
    fieldAudio:fadeMusicOut({ target = 0, durationTicks = 6 })
    self._fadedFieldMusic = true
  end
end

-- Counts down the entry fade before the deferred station open; while
-- the fade runs, input events wait exactly like the source input loop
-- that starts only after FadeIn completes.
function RadioController:_stepPendingStart()
  local pending = self._pendingStart
  if pending == nil then
    return false
  end
  pending = pending - 1
  self._pendingStart = pending > 0 and pending or nil
  if pending <= 0 then
    self._moved = true
    self:_refreshReception()
  end
  return true
end

-- Settles the field audio policy on actual child exit. Continuing stable
-- roles retain their admitted latch and playback; finite cues, commercial
-- interruptions, and cleared/silent transients restore the effective field
-- music exactly once. Untouched sessions never disturb pre-existing audio.
function RadioController:_settleOnExit()
  if self._settled then
    return
  end
  if not self._tuned then
    -- An untuned browse faded the field BGM out on entry: restore it
    -- unless a tuned station already settled the audio policy.
    local fieldAudio = self._fieldAudio
    if self._fadedFieldMusic == true and fieldAudio ~= nil then
      self._settled = true
      fieldAudio:finishRadioUi({
        tuned = true,
        kind = "transient",
        mapMusic = fieldAudio:effectiveMusic(),
        restore = true,
      })
    end
    return
  end
  self._settled = true
  local audio = self._audio
  local fieldAudio = self._fieldAudio
  if audio == nil or fieldAudio == nil then
    return
  end
  local latch = audio:currentRadioSequence()
  if latch == nil then
    -- A failed begin may already have stopped the audible BGM while
    -- leaving no latch: restore the effective field music explicitly
    -- instead of leaving the field silent.
    fieldAudio:finishRadioUi({
      tuned = true,
      kind = "transient",
      mapMusic = fieldAudio:effectiveMusic(),
      restore = true,
    })
    return
  end
  local role = audio:currentRadioRole()
  if role ~= nil and not RadioAudioBindings.isFiniteRole(role) then
    return
  end
  fieldAudio:finishRadioUi({
    tuned = true,
    kind = "transient",
    mapMusic = fieldAudio:effectiveMusic(),
  })
end

-- Recomputes the tuned station from the cursor under the given channel
-- table and runs the source station lifecycle: a same-station signal
-- change only alters static, a changed station tears down once and opens
-- anew, and leaving every station closes the show and once restores the
-- effective field music after an active radio latch.
---@param key string
function RadioController:_recompute(key)
  assert(type(key) == "string", "channel selection names its reception table")
  local cursor = self._cursor
  assert(type(cursor) == "table", "the tuner keeps its cursor")
  local station, signal = resolveTuning(key, cursor.x, cursor.y)
  local program = self._program
  assert(type(program) == "table", "the tuner keeps its program")
  if station == NO_STATION then
    -- Station loss only closes the station, exactly like the source
    -- Radio_CloseStation plus its BGM stop: the field music stays
    -- silent inside the gear and returns at unload, when the exit
    -- settlement's latch-nil branch restores it (or a retune replaces
    -- it). Restoring here would restart the field BGM behind the card.
    if self._station ~= NO_STATION then
      program:closeStation()
    end
    self._station = NO_STATION
    self._signal = 0
    return
  end
  local signalName = "weak"
  if signal == 2 then
    signalName = "clear"
  end
  if station == self._station then
    if signal ~= self._signal then
      program:setSignal(signalName)
    end
    self._signal = signal
    return
  end
  if self._station ~= NO_STATION then
    -- Close the old station (which also stops its radio latch) before
    -- opening the new one: every source show setup silences the
    -- current audio first, so a failed open below can never leave the
    -- previous station playing untuned.
    program:closeStation()
  end
  local began, beginErr = pcall(program.begin, program, station, signalName)
  if not began then
    self._station = NO_STATION
    self._signal = 0
    self._tuned = true
    error(beginErr, 0)
  end
  self._station = station
  self._signal = signal
  self._tuned = true
  self._settled = false
end

---@param direction string
---@return integer dx, integer dy
local function keySpeed(direction)
  local dx, dy = 0, 0
  if direction:find("left", 1, true) ~= nil then
    dx = -2
  elseif direction:find("right", 1, true) ~= nil then
    dx = 2
  end
  if direction:find("up", 1, true) ~= nil then
    dy = -2
  elseif direction:find("down", 1, true) ~= nil then
    dy = 2
  end
  return dx, dy
end

-- One held-key update: two source pixels per axis, X first. Each axis
-- tests its full endpoint once (the source Radio_HandleKeyInput shape):
-- an endpoint outside the rim blocks that axis entirely, and the vertical
-- check reads the updated horizontal position.
---@param dx integer
---@param dy integer
function RadioController:_walk(dx, dy)
  local cursor = self._cursor
  assert(type(cursor) == "table", "key motion reads the tuner position")
  if dx ~= 0 and insideStrict(cursor.x + dx, cursor.y, TUNING_CENTER_X, TUNING_CENTER_Y, TUNING_RADIUS) then
    cursor.x = cursor.x + dx
  end
  if dy ~= 0 and insideStrict(cursor.x, cursor.y + dy, TUNING_CENTER_X, TUNING_CENTER_Y, TUNING_RADIUS) then
    cursor.y = cursor.y + dy
  end
end

-- The source UI tones on the radio card: the back key, the A preset
-- step, and grabbing the tuner. Dial walks and drag motion retune
-- silently behind the broadcast program's own audio.
local CURSOR_SOUND = "SEQ_SE_GS_GEARCURSOR"
local CANCEL_SOUND = "SEQ_SE_GS_GEARCANCEL"

---@param self RadioController
---@param sequence string
local function playEffect(self, sequence)
  if self._effect ~= nil then
    self._effect(sequence)
  end
end

-- Semantic pad operation: a press grabs the cursor only when it lands
-- strictly within eight pixels of it (the source touch-new shape), snaps
-- the cursor to the tapped point, and voices no tone. A press anywhere
-- else in the dial is ignored without mutating the tuner. The admitted
-- control geometry owns press ownership; no pointer identity or host
-- coordinate reaches the tuner.
---@param x number logical-domain dial coordinate
---@param y number logical-domain dial coordinate
---@return boolean accepted
function RadioController:beginPad(x, y)
  assert(not self._disposed, "a disposed radio card tunes nothing")
  assert(isFiniteCoordinate(x) and isFiniteCoordinate(y), "radio pad input needs finite coordinates")
  if not insideTuningRim(x, y) then
    return false
  end
  local cursor = self._cursor
  assert(type(cursor) == "table", "the tuner keeps its cursor")
  local dx = x - cursor.x
  local dy = y - cursor.y
  if dx * dx + dy * dy >= 64 then
    return false
  end
  self._dragging = true
  self._presetShown = false
  local cursorX, cursorY = quantizeCursor(x, y)
  self._cursor = { x = cursorX, y = cursorY }
  self._moved = true
  self:_refreshReception()
  return true
end

-- Semantic pad drag: continuous drag motion moves the tuner only while the
-- received logical-domain point remains inside the dial. Aim outside the
-- rim is rejected and leaves the cursor and show untouched.
---@param x number logical-domain dial coordinate
---@param y number logical-domain dial coordinate
---@return boolean accepted
function RadioController:movePad(x, y)
  assert(not self._disposed, "a disposed radio card tunes nothing")
  assert(isFiniteCoordinate(x) and isFiniteCoordinate(y), "radio pad input needs finite coordinates")
  -- Only an accepted grab drags (the source isDraggingCursor gate):
  -- held motion after a rejected press never teleports the cursor.
  if not self._dragging then
    return false
  end
  if not insideTuningRim(x, y) then
    return false
  end
  local cursorX, cursorY = quantizeCursor(x, y)
  self._cursor = { x = cursorX, y = cursorY }
  self._moved = true
  self:_refreshReception()
  return true
end

-- Semantic pad release: releasing the stylus only ends the drag. The
-- release point never retunes (the source Radio_HandleDragCursor shape);
-- the cursor stays exactly where the last held drag left it.
---@param x number? logical-domain dial coordinate
---@param y number? logical-domain dial coordinate
function RadioController:endPad(x, y)
  assert(not self._disposed, "a disposed radio card tunes nothing")
  self._dragging = false
  if x == nil or y == nil then
    return
  end
  assert(isFiniteCoordinate(x) and isFiniteCoordinate(y), "radio pad input needs finite coordinates")
end

-- Semantic preset selection: one of the four fixed preset buttons sets
-- the remembered button directly, snaps the cursor through the fixed
-- Johto centers, voices the cursor cue, and refreshes reception. The
-- keyboard step cycles through this same operation.
---@param index integer the preset button, 0..3
function RadioController:setPreset(index)
  assert(not self._disposed, "a disposed radio card tunes nothing")
  assert(
    type(index) == "number" and index % 1 == 0 and index >= 0 and index < 4,
    "preset buttons name one of four channels"
  )
  self._selectedButton = index
  self._presetShown = true
  local center = PRESET_CENTERS[index + 1]
  assert(type(center) == "table", "preset buttons snap through the fixed center table")
  self._cursor = { x = center.x, y = center.y }
  self._moved = true
  playEffect(self, CURSOR_SOUND)
  self:_refreshReception()
end

-- Semantic preset step: the A key selects the next fixed preset center in
-- source order through the same direct-selection operation.
function RadioController:stepPreset()
  assert(not self._disposed, "a disposed radio card tunes nothing")
  self:setPreset((self._selectedButton + 1) % 4)
end

-- Semantic fine step: one keyboard/controller direction moves the tuner
-- through the same per-axis rim-gated walk.
---@param direction string source direction name
function RadioController:nudge(direction)
  assert(not self._disposed, "a disposed radio card tunes nothing")
  assert(type(direction) == "string", "radio fine steps name their direction")
  local dx, dy = keySpeed(direction)
  self:_nudgeAxes(dx, dy)
end

-- One held-key step on both axes at once, matching the source
-- Radio_HandleKeyInput heldKeys read: each axis steps independently,
-- so diagonals move both. Opposite held directions resolve like the
-- source assignments: right overwrites left, down overwrites up.
---@param dx integer
---@param dy integer
function RadioController:_nudgeAxes(dx, dy)
  assert(not self._disposed, "a disposed radio card tunes nothing")
  if dx == 0 and dy == 0 then
    return
  end
  self._presetShown = false
  local cursor = self._cursor
  assert(type(cursor) == "table", "key motion reads the tuner position")
  local beforeX, beforeY = cursor.x, cursor.y
  self:_walk(dx, dy)
  if cursor.x ~= beforeX or cursor.y ~= beforeY then
    self._moved = true
  end
  self:_refreshReception()
end

---@param directions table<string, unknown> held-direction set from the input profile
---@return integer dx, integer dy
local function axesFromDirections(directions)
  local dx, dy = 0, 0
  if directions.left == true then
    dx = -2
  end
  if directions.right == true then
    dx = 2
  end
  if directions.up == true then
    dy = -2
  end
  if directions.down == true then
    dy = 2
  end
  return dx, dy
end

-- Sequential semantic inputs: keyboard speech events dispatch through the
-- same domain commands, while legacy pointer event names are ignored here
-- because the admitted menu interaction owns pointer capture.
---@param event table<string, unknown>
function RadioController:_handle(event)
  local eventType = event.type
  -- While a grab drags, the source input loop routes exclusively to the
  -- drag handler: keys and new presses are ignored until release.
  if self._dragging and eventType ~= "radio_tune_move" and eventType ~= "radio_tune_end" then
    return
  end
  if eventType == "navigate" and type(event.directions) == "table" then
    local dx, dy = axesFromDirections(event.directions --[[@as table<string, unknown>]])
    self:_nudgeAxes(dx, dy)
  elseif eventType == "navigate" and type(event.direction) == "string" then
    self:nudge(event.direction)
  elseif eventType == "confirm" then
    self:stepPreset()
  elseif eventType == "radio_tune_begin" then
    self:beginPad(event.x --[[@as number]], event.y --[[@as number]])
  elseif eventType == "radio_tune_move" then
    self:movePad(event.x --[[@as number]], event.y --[[@as number]])
  elseif eventType == "radio_preset" then
    self:setPreset(event.index --[[@as integer]])
  elseif eventType == "radio_tune_end" then
    self:endPad(event.x --[[@as number]], event.y --[[@as number]])
  elseif eventType == "cancel" then
    -- The back key returns focus to the shell: the running show, latch,
    -- and tuner all survive. The shell owns dismissal.
    playEffect(self, CANCEL_SOUND)
  end
end

-- Runs the station lifecycle under the reception table captured once at
-- construction (the source Radio_Load stationSelection) when input moved
-- the cursor. Story facts are never re-read inside a session: only a
-- reopened card captures a new table.
function RadioController:_refreshReception()
  if self._moved then
    self._moved = false
    self:_recompute(self._receptionKey)
  end
end

-- Semantic tuner command: accepts one finite logical-domain coordinate on
-- the existing dial, rejects illegal outside-rim aim, and stores only the
-- nearest legal integer position. Opening a saved cursor never runs it.
---@param x number
---@param y number
function RadioController:setCursor(x, y)
  assert(not self._disposed, "a disposed radio card tunes nothing")
  local cursorX, cursorY = quantizeCursor(x, y)
  self._cursor = { x = cursorX, y = cursorY }
  self._dragging = false
  self._moved = true
  self:_refreshReception()
end

-- One fixed tick over the shell input list. Input updates the tuner, the
-- frozen reception table re-resolves after any movement, and the active
-- broadcast advances exactly once; draws and status reads never arrive here.
---@param uiInput table[]
function RadioController:updateFixed(uiInput)
  assert(not self._disposed, "a disposed radio card steps nothing")
  assert(type(uiInput) == "table", "the radio card input must be an event list")
  self:_start()
  if self:_stepPendingStart() then
    local program = self._program
    assert(type(program) == "table", "the tuner keeps its program")
    local advance = program.updateFixed
    assert(type(advance) == "function", "the broadcast program advances one fixed tick")
    advance(program)
    return
  end
  for _, event in ipairs(uiInput) do
    if type(event) == "table" and type(event.type) == "string" then
      self:_handle(event)
    end
  end
  self:_refreshReception()
  local program = self._program
  assert(type(program) == "table", "the tuner keeps its program")
  local advance = program.updateFixed
  assert(type(advance) == "function", "the broadcast program advances one fixed tick")
  advance(program)
end

-- The detached tuner selection and broadcast snapshot: station, signal,
-- cursor, and the program's own detached status. Fresh tables per call;
-- status performs no mutation.
---@return { station: integer, signal: integer, cursor: { x: integer, y: integer }, presetSelected: integer?, program: table<string, unknown>? }
function RadioController:status()
  local cursor = self._cursor
  assert(type(cursor) == "table", "the tuner publishes its cursor")
  local program = self._program
  assert(type(program) == "table", "the tuner keeps its program")
  local programStatus = program.status
  assert(type(programStatus) == "function", "the broadcast program publishes its detached status")
  return {
    station = self._station,
    signal = self._signal,
    cursor = { x = cursor.x, y = cursor.y },
    -- The lit preset marker: the remembered button only while a preset
    -- selection shows it. Walks and cursor grabs turn it off without
    -- forgetting the button; A-key and preset touches light it again.
    presetSelected = self._presetShown and self._selectedButton or nil,
    program = programStatus(program),
  }
end

-- The radio card never closes itself: the shell owns dismissal, and the
-- back key only returns focus.
---@return nil
function RadioController:takeResult()
  return nil
end

-- Idempotent release of the card lifetime: persists the valid integral
-- tuner position at the source commit point, settles true playback once,
-- and tears the show down. Surviving continuing playback stays owned by
-- the field audio lifetime.
function RadioController:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  local cursor = self._cursor
  assert(type(cursor) == "table", "unloading persists the tuner position")
  assert(cursor.x % 1 == 0 and cursor.y % 1 == 0, "the persisted radio cursor stays integral")
  local firstFailure = nil
  local settled, settleErr = pcall(self._settleOnExit, self)
  if not settled then
    firstFailure = settleErr
  end
  local ended, endErr = pcall(self._program.endProgram, self._program)
  if not ended and firstFailure == nil then
    firstFailure = endErr
  end
  local disposeProgram = self._program.dispose
  if type(disposeProgram) == "function" then
    local disposedProgram, disposeErr = pcall(disposeProgram, self._program)
    if not disposedProgram and firstFailure == nil then
      firstFailure = disposeErr
    end
  end
  self._state:setPreference("radioCursor", { x = cursor.x, y = cursor.y })
  if firstFailure ~= nil then
    error(firstFailure, 0)
  end
end

return RadioController
