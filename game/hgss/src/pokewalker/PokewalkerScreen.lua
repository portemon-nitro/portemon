-- The companion screen: one semantic state machine over a walker session
-- in either publication context. Home, box picker, course picker,
-- confirmation, records, and the recall result are phases of this screen;
-- every activation resolves through the one bound MenuInteraction command
-- set to a session action taken once with the session revision. The
-- published MenuSurface plan is the only paint and hit authority: input
-- drives semantic action ids, the box picker cursor is the PC storage
-- grid, and a MenuTimeline feedback sequence gates input after a
-- successful adoption. Live mode never writes: the session adopts in
-- memory and the ordinary field save publishes later. Offline mode
-- publishes through the session's store commit before any success
-- feedback. Scene and sprite paint resolve from the committed visual
-- the preparation published; demand re-resolves when the selected or
-- away companion's content changes under one species.

local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local DisplayContext = require("libs.ui.src.DisplayContext")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local MenuSurface = require("libs.ui.src.MenuSurface")
local MenuTimeline = require("libs.ui.src.MenuTimeline")
local MenuVisual = require("libs.assets.src.MenuVisual")
local MonCache = require("libs.assets.src.MonCache")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")
local PcStorageGrid = require("libs.hgss.src.ui.PcStorageGrid")
local PokewalkerInterface = require("game.hgss.src.pokewalker.PokewalkerInterface")
local PokewalkerVisuals = require("game.hgss.src.pokewalker.PokewalkerVisuals")

---@class PokewalkerWalkerIcon
---@field selector string?
---@field frames PokewalkerVisualFrame[]

---@class PokewalkerScreenOptions
---@field session PokewalkerSession the C05 session this screen drives
---@field stepSource PokewalkerStepSource? borrowed installation step source
---@field nativeWalker table<string, unknown>? borrowed native shortcut adapter
---@field origin string? "title"|"shortcut"|"pc"|"field"
---@field width number?
---@field height number?
---@field graphics table<string, unknown>? borrowed host graphics surface
---@field onResult fun(result: table<string, unknown>)? standalone exit callback
---@field imagePool MenuImageScopePool? shared pool for visual preparation
---@field ownsImagePool boolean? release the pool with this screen
---@field iconProvider table<string, unknown>? decoded-frame icon source
---@field textRenderer table<string, unknown>? borrowed text painter
---@field walkerIcons PokewalkerWalkerIcon[]? catalog walker icon records keyed by selector
---@field audio { playMenuCue: fun(kind: string) }? borrowed cue callback (standalone route)

---@class PokewalkerScreen
---@field private _session PokewalkerSession
---@field private _stepSource PokewalkerStepSource?
---@field private _nativeWalker table<string, unknown>?
---@field private _audio { playMenuCue: fun(kind: string) }?
---@field private _origin string
---@field private _width number
---@field private _height number
---@field private _onResult fun(result: table<string, unknown>)?
---@field private _imagePool MenuImageScopePool?
---@field private _iconProvider table<string, unknown>?
---@field private _ownsIconProvider boolean true only for a provider composed for this screen; a field-borrowed provider is never released here
---@field private _textRenderer table<string, unknown>?
---@field private _graphics table<string, unknown>?
---@field private _retailBySelector table<string, PokewalkerWalkerIcon>
---@field private _visuals PokewalkerVisuals?
---@field private _phase string
---@field private _selectedBox integer
---@field private _selectedSlot integer
---@field private _selectedCourseId integer?
---@field private _courseCursor integer index into the unlocked course list
---@field private _focusIndex integer index into the current action list
---@field private _grid PcStorageGrid
---@field private _message string?
---@field private _error string?
---@field private _recallResult PokewalkerRecallResult?
---@field private _closed boolean
---@field private _resultSent boolean
---@field private _disposed boolean
---@field private _ownsImagePool boolean
---@field private _demandKey string?
---@field private _lastSourceKey string?
---@field private _tick integer fixed-tick clock for feedback
---@field private _animTick integer fixed-tick clock for the idle sprite clip
---@field private _interaction MenuInteraction per-open interaction over the admitted plan
---@field private _commands table<string, MenuSurface.CommandSpec> bound once per open
---@field private _feedbackSchedule MenuTimeline.Prepared finite depart/recall feedback
---@field private _sessionPresentation ApplicationPresentation?
---@field private _sessionTried boolean
---@field private _displayContext DisplayContext?
---@field private _publishedView table<string, unknown>?
local PokewalkerScreen = {}
PokewalkerScreen.__index = PokewalkerScreen

local BUTTON_HEIGHT = 36
local BUTTON_MARGIN = 8
local BUTTON_GAP = 4
local SLOT_COUNT = PcStorageGeometry.BOX_COLUMNS * PcStorageGeometry.BOX_ROWS
-- Withdraw-layout plate node ids, derived from the grid layout itself.
local PLATE_NODES = {}
for nodeIndex, node in ipairs(PcStorageGrid.layout("withdraw")) do
  if node.kind == "title" or node.kind == "prev_box" or node.kind == "next_box" or node.kind == "return" then
    PLATE_NODES[node.kind] = nodeIndex - 1
  end
end
local LAYERS = { "scene", "slots", "rows" }

local ACTION_LABELS = {
  depart = "GO FOR A STROLL",
  select_mon = "SELECT",
  select_course = "SELECT",
  confirm_depart = "DEPART",
  recall = "RETURN",
  confirm_recall = "RECALL",
  records = "RECORDS",
  permission = "PERMISSION",
  pin_shortcut = "ADD SHORTCUT",
  back = "BACK",
}

local ACTION_KINDS = {
  "depart",
  "select_mon",
  "select_course",
  "confirm_depart",
  "recall",
  "confirm_recall",
  "records",
  "permission",
  "pin_shortcut",
  "back",
}

-- Departure/reunion feedback: a short two-stage sequence that locks
-- input from adoption until the settled home/result view is shown.
local FEEDBACK_STAGES = {
  { name = "depart", ticks = 3 },
  { name = "settle", ticks = 3 },
}

---@param value unknown
---@return integer? the value when it is a nonnegative integer
local function nonnegativeInteger(value)
  if type(value) == "number" and value % 1 == 0 and value >= 0 then
    return value --[[@as integer]]
  end
  return nil
end

-- DJB2 over a byte string: the demand content discriminator, so a
-- content change under one species/form re-resolves the visual.
---@param text string
---@return string
local function contentHash(text)
  local hash = 5381
  for index = 1, #text do
    hash = (hash * 33 + string.byte(text, index)) % 4294967296
  end
  return string.format("%08x:%d", hash, #text)
end

---@param rect { x: number, y: number, width: number, height: number }
---@param sx number
---@param sy number
---@return { x: number, y: number, width: number, height: number }
local function scaledRect(rect, sx, sy)
  return {
    x = math.floor(rect.x * sx),
    y = math.floor(rect.y * sy),
    width = math.max(1, math.floor(rect.width * sx)),
    height = math.max(1, math.floor(rect.height * sy)),
  }
end

---@param r number
---@param g number
---@param b number
---@param a number
---@return { r: number, g: number, b: number, a: number }
local function color(r, g, b, a)
  return { r = r, g = g, b = b, a = a }
end

---@param opts PokewalkerScreenOptions
---@return PokewalkerScreen
function PokewalkerScreen.new(opts)
  assert(type(opts) == "table" and type(opts.session) == "table", "the companion screen requires a session")
  assert(type(opts.session.view) == "function", "the companion screen session must publish its view")
  local self = setmetatable({
    _session = opts.session,
    _stepSource = opts.stepSource,
    _nativeWalker = opts.nativeWalker,
    _audio = opts.audio,
    _origin = opts.origin or "title",
    _width = opts.width or 320,
    _height = opts.height or 240,
    _onResult = opts.onResult,
    _imagePool = opts.imagePool,
    _ownsImagePool = opts.ownsImagePool == true,
    _iconProvider = opts.iconProvider,
    _ownsIconProvider = opts.iconProvider ~= nil,
    _textRenderer = opts.textRenderer,
    _graphics = opts.graphics,
    _retailBySelector = {},
    _visuals = nil,
    _phase = "home",
    _selectedBox = 0,
    _selectedSlot = 0,
    _selectedCourseId = nil,
    _courseCursor = 1,
    _focusIndex = 1,
    _grid = PcStorageGrid.new("withdraw", 0),
    _message = nil,
    _error = nil,
    _recallResult = nil,
    _closed = false,
    _resultSent = false,
    _disposed = false,
    _demandKey = nil,
    _lastSourceKey = nil,
    _tick = 0,
    _animTick = 0,
    _interaction = nil,
    _commands = nil,
    _feedbackSchedule = MenuTimeline.prepare(FEEDBACK_STAGES),
    _sessionPresentation = nil,
    _sessionTried = false,
    _displayContext = nil,
    _publishedView = nil,
  }, PokewalkerScreen)
  if type(opts.walkerIcons) == "table" then
    for _, entry in ipairs(opts.walkerIcons) do
      if type(entry) == "table" and type(entry.selector) == "string" and entry.selector ~= "" then
        self._retailBySelector[entry.selector] = entry
      end
    end
  end
  -- One executable command set bound once per open: pointer, keyboard,
  -- focused, and semantic activation all execute these handlers.
  local commands = {}
  for _, kind in ipairs(ACTION_KINDS) do
    local function validate(action, targetId)
      if action.box ~= nil then
        assert(nonnegativeInteger(action.box) ~= nil, targetId .. " box must be a nonnegative integer")
      end
      if action.slot ~= nil then
        assert(nonnegativeInteger(action.slot) ~= nil, targetId .. " slot must be a nonnegative integer")
      end
      if action.courseId ~= nil then
        assert(nonnegativeInteger(action.courseId) ~= nil, targetId .. " course must be a nonnegative integer")
      end
    end
    local function execute(action)
      self:_dispatch(action.kind, action)
      return true
    end
    commands[kind] = {
      gestures = { activateOnDown = true },
      validate = validate,
      execute = execute,
    }
  end
  self._commands = commands
  self._interaction = MenuInteraction.new({ commands = commands })
  return self
end

---@return PokewalkerView
function PokewalkerScreen:_view()
  return self._session:view()
end

---@param view PokewalkerView
---@return integer[] unlocked course ids in catalog order
function PokewalkerScreen:_unlockedCourses(view)
  local unlocked = {}
  for _, courseId in ipairs(view.unlockedCourses) do
    if view.courses[courseId] ~= nil then
      unlocked[#unlocked + 1] = courseId
    end
  end
  table.sort(unlocked)
  return unlocked
end

---@param view PokewalkerView
---@return string[] the semantic actions the current phase offers
function PokewalkerScreen:_actions(view)
  local phase = self._phase
  if phase == "box" then
    return { "select_mon", "back" }
  elseif phase == "course" then
    return { "select_course", "back" }
  elseif phase == "confirm_depart" then
    return { "confirm_depart", "back" }
  elseif phase == "confirm_recall" then
    return { "confirm_recall", "back" }
  elseif phase == "records" or phase == "result" then
    return { "back" }
  end
  local actions = {}
  if view.active ~= nil then
    actions[#actions + 1] = "recall"
  else
    actions[#actions + 1] = "depart"
  end
  actions[#actions + 1] = "records"
  if view.sourceStatus == "permission_required" or view.sourceStatus == "denied" then
    actions[#actions + 1] = "permission"
  end
  local native = self._nativeWalker
  if native ~= nil and type(native.canPinWalkerShortcut) == "function" then
    local ok, supported = pcall(function()
      return native:canPinWalkerShortcut()
    end)
    if ok and supported == true then
      actions[#actions + 1] = "pin_shortcut"
    end
  end
  actions[#actions + 1] = "back"
  return actions
end

---@param actions string[]
---@return table<string, { x: number, y: number, width: number, height: number }> targets keyed by action id
function PokewalkerScreen:_targets(actions)
  local count = #actions
  local targets = {}
  if count == 0 then
    return targets
  end
  local totalWidth = self._width - BUTTON_MARGIN * 2 - BUTTON_GAP * (count - 1)
  local each = math.max(1, math.floor(totalWidth / count))
  local y = self._height - BUTTON_MARGIN - BUTTON_HEIGHT
  for index, id in ipairs(actions) do
    local width = index == count and (self._width - BUTTON_MARGIN - (BUTTON_MARGIN + (index - 1) * (each + BUTTON_GAP)))
      or each
    targets[id] = {
      x = BUTTON_MARGIN + (index - 1) * (each + BUTTON_GAP),
      y = y,
      width = math.max(1, width),
      height = BUTTON_HEIGHT,
    }
  end
  return targets
end

---@return string? synthetic snapshot identity for change detection
function PokewalkerScreen:_sourceKey()
  local source = self._stepSource
  if source == nil or type(source.snapshot) ~= "function" then
    return nil
  end
  local ok, snapshot = pcall(function()
    return source:snapshot()
  end)
  if not ok or type(snapshot) ~= "table" then
    return nil
  end
  local shaped = snapshot --[[@as table<string, unknown>]]
  return tostring(shaped.status) .. "|" .. tostring(shaped.streamId) .. "|" .. tostring(shaped.total)
end

function PokewalkerScreen:_refreshSession()
  if self._disposed or self._closed then
    return
  end
  local key = self:_sourceKey()
  if key ~= self._lastSourceKey then
    self._lastSourceKey = key
    pcall(function()
      self._session:refresh()
    end)
  end
end

---@param view PokewalkerView
---@param box integer
---@param slot integer
---@return table<string, unknown>? the occupant summary at a box slot
function PokewalkerScreen:_occupant(view, box, slot)
  local boxes = view.boxes
  if type(boxes) ~= "table" then
    return nil
  end
  local entry = boxes[box + 1]
  if type(entry) ~= "table" or type(entry.slots) ~= "table" then
    return nil
  end
  local occupant = entry.slots[slot + 1]
  if type(occupant) == "table" then
    return occupant
  end
  return nil
end

---@param view PokewalkerView
---@return integer the session box count (18 in every supported save)
function PokewalkerScreen:_boxCount(view)
  if type(view.boxes) == "table" and #view.boxes > 0 then
    return #view.boxes
  end
  return 18
end

---@param view PokewalkerView
---@return integer? first eligible (occupied, non-egg) slot in the selected box
function PokewalkerScreen:_firstEligibleSlot(view)
  for slot = 0, SLOT_COUNT - 1 do
    local occupant = self:_occupant(view, self._selectedBox, slot)
    if occupant ~= nil and occupant.isEgg ~= true then
      return slot
    end
  end
  return nil
end

-- Retail frames for one selector from the catalog walker icons, selected
-- by selector only; nil when the catalog carries no compatible record.
---@param selector string
---@return table<string, unknown>? retail source with path-backed frames
---@return string content discriminator over the retail frame records
function PokewalkerScreen:_retailSource(selector)
  local entry = self._retailBySelector[selector]
  if entry == nil or type(entry.frames) ~= "table" or #entry.frames < 1 then
    return nil, ""
  end
  local frames = {}
  local parts = {}
  for index, frame in ipairs(entry.frames) do
    if type(frame) ~= "table" or type(frame.image) ~= "string" then
      return nil, ""
    end
    frames[index] = {
      image = frame.image,
      width = frame.width,
      height = frame.height,
      durationTicks = frame.durationTicks,
    }
    parts[#parts + 1] = table.concat({
      tostring(frame.image),
      tostring(frame.width),
      tostring(frame.height),
      tostring(frame.durationTicks),
    }, ":")
  end
  return { frames = frames }, contentHash(table.concat(parts, "|"))
end

-- Decoded icon frames for one selector plus their content discriminator.
---@param selector string
---@return PokewalkerVisualSource? icon source
---@return string content discriminator over the decoded frame bytes
function PokewalkerScreen:_iconSource(selector)
  local provider = self._iconProvider
  if provider == nil or type(provider.decodedFrames) ~= "function" then
    return nil, ""
  end
  local ok, source = pcall(function()
    return provider:decodedFrames(selector)
  end)
  if not ok or type(source) ~= "table" or type(source.frames) ~= "table" then
    return nil, ""
  end
  local parts = {}
  for _, frame in ipairs(source.frames) do
    if type(frame) == "table" and type(frame.pixels) == "string" then
      parts[#parts + 1] = contentHash(frame.pixels)
    else
      parts[#parts + 1] = "path:" .. tostring(type(frame) == "table" and frame.image or "?")
    end
  end
  return source, --[[@as PokewalkerVisualSource]]
    contentHash(table.concat(parts, "|"))
end

---@param view PokewalkerView
---@return PokewalkerVisualDemand the visual demand for the current view
function PokewalkerScreen:_demand(view)
  local courseId = 0
  if view.active ~= nil then
    courseId = view.active.courseId
  elseif self._selectedCourseId ~= nil then
    courseId = self._selectedCourseId
  else
    local unlocked = self:_unlockedCourses(view)
    courseId = unlocked[1] or 0
  end
  local appearance = {
    identity = "none",
    fingerprint = "none",
    originalAppearance = false,
  }
  local mon = view.active ~= nil and view.active.mon or nil
  if mon == nil and (self._phase == "box" or self._phase == "course" or self._phase == "confirm_depart") then
    mon = self:_occupant(view, self._selectedBox, self._selectedSlot)
  end
  if mon ~= nil and type(mon.species) == "string" then
    local form = nonnegativeInteger(mon.form) or 0
    local isEgg = mon.isEgg == true
    local identity = mon.species .. "/f" .. form .. (isEgg and "/egg" or "")
    local selector = MonCache.iconSelector(mon.species, form, isEgg)
    -- Retail walker art is preferred whenever no authored override
    -- exists (none is produced at baseline); the converted monochrome
    -- icon remains the fallback for incompatible or missing retail.
    local retail, retailHash = self:_retailSource(selector)
    local icon, iconHash = self:_iconSource(selector)
    appearance.identity = identity
    appearance.fingerprint = selector .. "|" .. retailHash .. "|" .. iconHash
    appearance.originalAppearance = true
    appearance.retail = retail ~= nil and retail --[[@as PokewalkerVisualSource]] or nil
    appearance.icon = icon
  end
  return { courseId = courseId, appearance = appearance }
end

---@param resources table<string, unknown>? preparation resources (live field pool)
---@return boolean ready
---@return string? failure
function PokewalkerScreen:_prepareVisuals(resources)
  if self._disposed then
    return false, "companion screen is disposed"
  end
  if resources ~= nil then
    if self._imagePool == nil and type(resources.imagePool) == "table" then
      self._imagePool = resources.imagePool --[[@as MenuImageScopePool]]
    end
    if self._iconProvider == nil and type(resources.monIconProvider) == "table" then
      self._iconProvider = resources.monIconProvider
    end
    if self._graphics == nil and type(resources.graphics) == "table" then
      self._graphics = resources.graphics
    end
  end
  -- Slot icons ride the shared provider best-effort: their preparation
  -- never gates the companion's own readiness or recall.
  if self._iconProvider ~= nil and type(self._iconProvider.prepareKeys) == "function" then
    local view = self:_view()
    local selectors = {}
    local seen = {}
    local function demandSelector(species, form, isEgg)
      if type(species) ~= "string" then
        return
      end
      local selector = MonCache.iconSelector(species, nonnegativeInteger(form) or 0, isEgg == true)
      if seen[selector] ~= true then
        seen[selector] = true
        selectors[#selectors + 1] = selector
      end
    end
    for slot = 0, SLOT_COUNT - 1 do
      local occupant = self:_occupant(view, self._selectedBox, slot)
      if occupant ~= nil then
        demandSelector(occupant.species, occupant.form, occupant.isEgg)
      end
    end
    if view.active ~= nil and type(view.active.mon) == "table" then
      demandSelector(view.active.mon.species, view.active.mon.form, view.active.mon.isEgg)
    end
    if #selectors > 0 then
      pcall(function()
        return self._iconProvider:prepareKeys(selectors)
      end)
    end
  end
  if self._imagePool == nil then
    return true
  end
  local view = self:_view()
  local demand = self:_demand(view)
  local key = demand.appearance.identity .. "|" .. demand.appearance.fingerprint .. "|" .. demand.courseId
  if self._visuals ~= nil and key == self._demandKey and self._visuals:visual() ~= nil then
    return true
  end
  if self._visuals == nil then
    self._visuals = PokewalkerVisuals.new({
      imagePool = self._imagePool,
      graphics = self._graphics --[[@as PokewalkerGraphics?]],
      catalog = { courses = view.courses },
    })
  end
  local outcome = self._visuals:prepare(demand, { remaining = 64 })
  if outcome.kind == "ready" then
    self._visuals:commit(outcome)
    self._demandKey = key
    return true
  elseif outcome.kind == "pending" then
    return false
  end
  return false, outcome.error
end

---@param resources table<string, unknown>? live presentation resources
---@return boolean ready whether the prepared plan may be presented
---@return string? failure
function PokewalkerScreen:preparePresentation(resources)
  local ready, failure = self:_prepareVisuals(resources)
  if ready and not self._disposed and not self._closed then
    self:_publish()
  end
  return ready, failure
end

function PokewalkerScreen:_closeFromHome()
  if self._closed then
    return
  end
  self._closed = true
  local view = self:_view()
  if view.mode == "live" then
    return
  end
  if not self._resultSent and self._onResult ~= nil then
    self._resultSent = true
    self._onResult({ kind = "main_menu" })
  end
end

function PokewalkerScreen:_back()
  -- Back walks the flow stack one phase per press without mutation:
  -- confirmation returns to course selection, courses return to the
  -- same box/slot selection, and home closes the screen to its origin.
  local phase = self._phase
  if phase == "confirm_depart" then
    self._phase = "course"
  elseif phase == "course" then
    self._phase = "box"
  elseif phase == "home" then
    self:_closeFromHome()
  else
    self._phase = "home"
  end
  self._error = nil
end

-- Locks input for the short finite feedback sequence after a successful
-- adoption and plays the borrowed cue once (standalone route only; the
-- live field carries no walker fanfare sequence to borrow).
---@param label string
function PokewalkerScreen:_startFeedback(label)
  if self._audio ~= nil and type(self._audio.playMenuCue) == "function" then
    pcall(function()
      self._audio.playMenuCue("select")
    end)
  end
  if self._interaction:feedbackActive() then
    return
  end
  self._interaction:beginFeedback(self._tick, MenuTimeline.total(self._feedbackSchedule), {
    gateInput = true,
    schedule = self._feedbackSchedule,
    payload = { kind = label },
  })
end

---@param view PokewalkerView
---@param box integer
function PokewalkerScreen:_switchToBox(view, box)
  local count = self:_boxCount(view)
  self._selectedBox = ((box % count) + count) % count
  local first = self:_firstEligibleSlot(view)
  self._selectedSlot = first or 0
  if first ~= nil then
    self._grid:setNode(first)
  else
    local nextNode = PLATE_NODES.next_box
    if nextNode ~= nil then
      self._grid:setNode(nextNode)
    end
  end
end

---@param actionId string
---@param action table<string, unknown>
function PokewalkerScreen:_dispatch(actionId, action)
  if self._disposed or self._closed then
    return
  end
  self._message = nil
  if actionId == "back" then
    self:_back()
    return
  end
  if actionId == "permission" then
    local source = self._stepSource
    if source ~= nil and type(source.requestPermission) == "function" then
      pcall(function()
        return source:requestPermission()
      end)
      self._lastSourceKey = nil
      self:_refreshSession()
      self._message = "Permission requested"
    else
      self._error = "No step source can request permission"
    end
    return
  end
  if actionId == "pin_shortcut" then
    local native = self._nativeWalker
    if native ~= nil and type(native.requestPinWalkerShortcut) == "function" then
      local ok, result = pcall(function()
        return native:requestPinWalkerShortcut()
      end)
      local status = ok and type(result) == "table" and result.status or "error"
      self._message = "Shortcut: " .. tostring(status)
    else
      self._error = "Shortcut pinning is unavailable"
    end
    return
  end

  local view = self:_view()
  if actionId == "depart" then
    if view.active ~= nil then
      self._error = "A companion is already away"
      return
    end
    if view.sourceStatus ~= "ready" then
      self._error = "Steps are unavailable: " .. view.sourceStatus
      return
    end
    self._phase = "box"
    self._error = nil
    local first = self:_firstEligibleSlot(view)
    if first ~= nil then
      self._selectedSlot = first
      self._grid:setNode(first)
    end
    return
  elseif actionId == "records" then
    self._phase = "records"
    self._error = nil
    return
  elseif actionId == "recall" then
    if view.active == nil then
      self._error = "No companion is away"
      return
    end
    self._phase = "confirm_recall"
    self._error = nil
    return
  elseif actionId == "select_mon" then
    local box = nonnegativeInteger(action.box) or self._selectedBox
    local slot = nonnegativeInteger(action.slot)
    if slot == nil then
      slot = self._selectedSlot
    end
    if action.navigate == true then
      -- Box plate press: switch the picker box without leaving the phase.
      self:_switchToBox(view, box)
      self._error = nil
      return
    end
    if type(view.boxes) == "table" then
      local occupant = self:_occupant(view, box, slot)
      if occupant == nil or occupant.isEgg == true then
        self._error = "No companion can depart from that slot"
        return
      end
    end
    self._selectedBox = box
    self._selectedSlot = slot
    self._grid:setNode(slot)
    self._phase = "course"
    self._error = nil
    return
  elseif actionId == "select_course" then
    local courseId = nonnegativeInteger(action.courseId)
    if courseId == nil then
      local unlocked = self:_unlockedCourses(view)
      courseId = unlocked[self._courseCursor] or unlocked[1] or 0
    end
    local isUnlocked = false
    for _, candidate in ipairs(self:_unlockedCourses(view)) do
      if candidate == courseId then
        isUnlocked = true
      end
    end
    if not isUnlocked then
      self._error = "That course is not available yet"
      return
    end
    self._selectedCourseId = courseId
    self._phase = "confirm_depart"
    self._error = nil
    return
  elseif actionId == "confirm_depart" then
    local courseId = self._selectedCourseId
    if courseId == nil then
      self._error = "No course selected"
      return
    end
    local outcome = self._session:depart(self._selectedBox, self._selectedSlot, courseId, view.revision)
    if outcome.ok then
      self._phase = "home"
      self._error = nil
      self._message = "Departed!"
      self:_startFeedback("departed")
    else
      self._error = outcome.reason or "Departure failed"
    end
    return
  elseif actionId == "confirm_recall" then
    local outcome = self._session:recall(view.revision)
    if outcome.ok then
      self._recallResult = outcome.result
      self._phase = outcome.result ~= nil and "result" or "home"
      self._error = nil
      self._message = "Welcome home!"
      self:_startFeedback("reunited")
    else
      self._error = outcome.reason or "Recall failed"
    end
    return
  end
  self._error = "Unknown companion action: " .. tostring(actionId)
end

---@param actionId string
---@param payload table<string, unknown>?
function PokewalkerScreen:activateAction(actionId, payload)
  if self._disposed or self._closed then
    return
  end
  payload = payload or {}
  local view = self:_view()
  local offered = false
  for _, id in ipairs(self:_actions(view)) do
    if id == actionId then
      offered = true
    end
  end
  if not offered then
    local known = false
    for _, kind in ipairs(ACTION_KINDS) do
      if kind == actionId then
        known = true
      end
    end
    self._error = known and ("The companion does not offer " .. actionId .. " right now")
      or ("Unknown companion action: " .. tostring(actionId))
    return
  end
  self:_publish()
  local action = { kind = actionId }
  for key, value in pairs(payload) do
    action[key] = value
  end
  self._interaction:executeCommand(action, "semantic")
end

---@param view PokewalkerView
function PokewalkerScreen:_syncGrid(view)
  local enabled = {}
  for _, kind in ipairs({ "title", "prev_box", "next_box", "return" }) do
    local nodeId = PLATE_NODES[kind]
    if nodeId ~= nil then
      enabled[nodeId] = true
    end
  end
  for slot = 0, SLOT_COUNT - 1 do
    local occupant = self:_occupant(view, self._selectedBox, slot)
    if occupant ~= nil and occupant.isEgg ~= true then
      enabled[slot] = true
    end
  end
  if type(view.boxes) == "table" then
    self._grid:setEnabledOnly(enabled)
  end
  local node = self._grid:current()
  if node.kind == "box" then
    self._selectedSlot = self._grid:index()
  end
end

---@param direction string
function PokewalkerScreen:_navigate(direction)
  if self._phase == "box" then
    local view = self:_view()
    self:_syncGrid(view)
    local moved = self._grid:move(direction)
    if moved ~= nil and self._grid:kind() == "box" then
      self._selectedSlot = self._grid:index()
    end
    return
  end
  if self._phase == "course" then
    local view = self:_view()
    local unlocked = self:_unlockedCourses(view)
    if #unlocked == 0 then
      return
    end
    if direction == "down" or direction == "right" then
      self._courseCursor = self._courseCursor >= #unlocked and 1 or self._courseCursor + 1
    elseif direction == "up" or direction == "left" then
      self._courseCursor = self._courseCursor <= 1 and #unlocked or self._courseCursor - 1
    end
    return
  end
  local actions = self:_actions(self:_view())
  if #actions == 0 then
    return
  end
  self:_publish()
  local focused = self._interaction:moveFocus(direction)
  if type(focused) == "string" then
    for index, id in ipairs(actions) do
      if focused == "action:" .. id then
        self._focusIndex = index
      end
    end
  end
end

function PokewalkerScreen:_confirmFocused()
  if self._phase == "box" then
    local view = self:_view()
    self:_syncGrid(view)
    local kind = self._grid:kind()
    if kind == "box" then
      self._interaction:executeCommand({
        kind = "select_mon",
        box = self._selectedBox,
        slot = self._grid:index(),
      }, "keyboard")
    elseif kind == "next_box" or kind == "title" then
      self:_switchToBox(view, self._selectedBox + 1)
    elseif kind == "prev_box" then
      self:_switchToBox(view, self._selectedBox - 1)
    elseif kind == "return" then
      self._interaction:executeCommand({ kind = "back" }, "keyboard")
    end
    return
  end
  if self._phase == "course" then
    local view = self:_view()
    local unlocked = self:_unlockedCourses(view)
    local courseId = unlocked[self._courseCursor]
    if courseId ~= nil then
      self._interaction:executeCommand({ kind = "select_course", courseId = courseId }, "keyboard")
    end
    return
  end
  self:_publish()
  self._interaction:activateFocused()
  local view = self:_view()
  for index, id in ipairs(self:_actions(view)) do
    if self._interaction:focusId() == "action:" .. id then
      self._focusIndex = index
    end
  end
end

---@param event table<string, unknown>
function PokewalkerScreen:_applyEvent(event)
  if self._disposed then
    return
  end
  local kind = event.type
  if kind == "action" and type(event.action) == "string" then
    self:activateAction(event.action, event)
  elseif kind == "navigate" and type(event.direction) == "string" then
    self:_navigate(event.direction)
  elseif kind == "confirm" then
    self:_confirmFocused()
  elseif kind == "cancel" then
    self._interaction:executeCommand({ kind = "back" }, "keyboard")
  elseif kind == "resize" then
    local width = nonnegativeInteger(event.width)
    local height = nonnegativeInteger(event.height)
    if width ~= nil and width > 0 then
      self._width = width
    end
    if height ~= nil and height > 0 then
      self._height = height
    end
  elseif kind == "pointer_down" or kind == "pointer_move" or kind == "pointer_up" then
    if type(event.x) == "number" and type(event.y) == "number" then
      local edge = kind == "pointer_down" and "down" or kind == "pointer_up" and "up" or "move"
      self._interaction:pointer({
        type = edge,
        pointerId = type(event.pointerId) == "string" and event.pointerId or "pointer",
        x = event.x,
        y = event.y,
      })
    end
  elseif kind == "pointer_cancel" then
    self._interaction:pointerCancel(type(event.pointerId) == "string" and event.pointerId or "pointer")
  end
end

---@param events table<string, unknown>[]
function PokewalkerScreen:updateFixed(events)
  assert(not self._disposed, "a disposed companion screen steps nothing")
  assert(type(events) == "table", "the companion screen consumes an event list")
  if self._closed then
    return
  end
  self._tick = self._tick + 1
  self._animTick = self._animTick + 1
  self:_refreshSession()
  self._interaction:advanceFeedback(self._tick)
  local _ = self:_prepareVisuals(nil)
  local view = self:_publish()
  local mapped = events
  if self._sessionPresentation ~= nil and view ~= nil and view.presentation ~= nil then
    mapped = self._sessionPresentation:mapInput(events, view)
  end
  for _, event in ipairs(mapped) do
    if type(event) == "table" then
      self:_applyEvent(event)
    end
    if self._closed then
      return
    end
    local _ = self:_prepareVisuals(nil)
    self:_publish()
  end
end

---@param width number
---@param height number
function PokewalkerScreen:resize(width, height)
  assert(type(width) == "number" and type(height) == "number", "the companion screen resizes to dimensions")
  self._width = width
  self._height = height
  self._demandKey = nil
  if not self._disposed and not self._closed then
    self:_publish()
  end
end

-- The committed visual snapshot the plan paints: scene path from the
-- catalog course and the clip frame sampled at the animation tick.
---@param view PokewalkerView
---@return table<string, unknown>? committed visual record
---@return integer? sampled frame index (one-based)
---@return string? scene logical path for the demand course
function PokewalkerScreen:_visualSnapshot(view)
  local committed = nil
  if self._visuals ~= nil then
    local ok, visual = pcall(function()
      return self._visuals:visual()
    end)
    if ok and type(visual) == "table" then
      committed = visual
    end
  end
  local courseId = committed ~= nil and nonnegativeInteger(committed.courseId) or nil
  if courseId == nil then
    if view.active ~= nil then
      courseId = view.active.courseId
    elseif self._selectedCourseId ~= nil then
      courseId = self._selectedCourseId
    else
      courseId = self:_unlockedCourses(view)[1] or 0
    end
  end
  local course = view.courses[courseId]
  local scenePath = type(course) == "table" and type(course.scene) == "string" and course.scene or nil
  local frameIndex = nil
  if committed ~= nil and type(committed.clip) == "table" then
    local ok, _, index = pcall(MenuVisual.sample, committed.clip, self._animTick)
    if ok and type(index) == "number" then
      frameIndex = index
    end
  end
  return committed, frameIndex, scenePath
end

---@param view PokewalkerView
---@return table<string, unknown> the published semantic status
function PokewalkerScreen:_domainStatus(view)
  local actions = self:_actions(view)
  local targets = self:_targets(actions)
  local snapshot = nil
  local source = self._stepSource
  if source ~= nil and type(source.snapshot) == "function" then
    local ok, sampled = pcall(function()
      return source:snapshot()
    end)
    if ok and type(sampled) == "table" then
      snapshot = sampled --[[@as table<string, unknown>]]
    end
  end
  local courses = {}
  for courseId, course in pairs(view.courses) do
    courses[courseId] = course
  end
  local feedback = self._interaction:sampleFeedback(self._tick)
  return {
    mode = view.mode,
    sessionMode = view.mode,
    sourceStatus = view.sourceStatus,
    status = view.sourceStatus,
    actions = actions,
    targets = targets,
    layout = targets,
    phase = self._phase,
    active = view.active,
    eligible = view.eligible,
    lifetimeSteps = view.lifetimeSteps,
    lifetimeWatts = view.lifetimeWatts,
    revision = view.revision,
    courses = courses,
    unlockedCourses = view.unlockedCourses,
    boxes = view.boxes,
    boxRevision = view.boxRevision,
    partyRevision = view.partyRevision,
    saveId = view.saveId,
    versionId = view.versionId,
    selectedBox = self._selectedBox,
    selectedSlot = self._selectedSlot,
    cursorKind = self._grid:kind(),
    cursorNode = self._grid:index(),
    selectedCourseId = self._selectedCourseId,
    focusIndex = self._focusIndex,
    focusId = self._interaction:focusId(),
    message = self._message,
    error = self._error,
    recallResult = self._recallResult,
    origin = self._origin,
    simulated = snapshot ~= nil and snapshot.simulated == true or nil,
    live = view.mode == "live" or nil,
    closed = self._closed or nil,
    feedbackActive = feedback ~= nil or nil,
    feedbackPhase = feedback ~= nil and feedback.phase or nil,
    width = self._width,
    height = self._height,
  }
end

---@param layer string
---@param value string
---@param x number
---@param y number
---@param width number
---@param height number
---@return MenuSurface.Node
local function textNode(layer, value, x, y, width, height)
  return MenuSurface.text({
    layer = layer,
    value = value,
    role = "ui",
    placement = {
      mode = "box",
      box = { x = x, y = y, width = width, height = height, alignment = "left", textX = 0, textY = 0 },
      alignment = "left",
    },
  })
end

---@param layer string
---@param rect { x: number, y: number, width: number, height: number }
---@param tint { r: number, g: number, b: number, a: number }
---@return MenuSurface.Node
local function fillNode(layer, rect, tint)
  return MenuSurface.fill({ layer = layer, rect = rect, color = tint })
end

-- Builds the admitted leaf token for the current phase. Rectangle
-- geometry for the box picker comes only from PcStorageGeometry; the
-- cursor node comes only from the PcStorageGrid walk.
---@param view PokewalkerView
---@param status table<string, unknown>
---@return MenuSurface.Plan
function PokewalkerScreen:_buildMenuPlan(view, status)
  local width, height = self._width, self._height
  local sx, sy = width / 256, height / 192
  local committed, frameIndex, scenePath = self:_visualSnapshot(view)
  local children = {}
  local function add(node)
    children[#children + 1] = node
  end
  add(fillNode("scene", { x = 0, y = 0, width = width, height = height }, color(0.85, 0.88, 0.82, 1)))
  local contentBottom = height - BUTTON_MARGIN - BUTTON_HEIGHT - 6

  local function sceneAndSprite(rectX, rectY, rectW, rectH)
    if scenePath ~= nil then
      add(MenuSurface.custom({
        layer = "scene",
        name = "walkerScene",
        rect = { x = rectX, y = rectY, width = rectW, height = rectH },
        value = { path = scenePath, rect = { x = rectX, y = rectY, width = rectW, height = rectH } },
      }))
    end
    if committed ~= nil and frameIndex ~= nil then
      local frame = committed.frames ~= nil and committed.frames[frameIndex] or nil
      local frameW = type(frame) == "table" and frame.width or 32
      local frameH = type(frame) == "table" and frame.height or 24
      local scale = math.max(1, math.floor(math.min(rectW / math.max(1, frameW), rectH / math.max(1, frameH))))
      add(MenuSurface.custom({
        layer = "scene",
        name = "walkerSprite",
        rect = {
          x = rectX + math.floor((rectW - frameW * scale) / 2),
          y = rectY + math.floor((rectH - frameH * scale) / 2),
          width = frameW * scale,
          height = frameH * scale,
        },
        value = {
          frameIndex = frameIndex,
          rect = {
            x = rectX + math.floor((rectW - frameW * scale) / 2),
            y = rectY + math.floor((rectH - frameH * scale) / 2),
            width = frameW * scale,
            height = frameH * scale,
          },
        },
      }))
    end
  end

  local phase = self._phase
  if phase == "box" then
    self:_syncGrid(view)
    add(textNode("scene", "CHOOSE A COMPANION", 12, 8 * sy, width - 24, 16 * sy))
    add(
      textNode(
        "scene",
        "BOX " .. (self._selectedBox + 1) .. " / " .. self:_boxCount(view),
        12,
        24 * sy,
        120 * sx,
        16 * sy
      )
    )
    -- Previous/next box plates over the storage arrow rectangles.
    local prevRect = scaledRect(PcStorageGeometry.BOX_ARROW_RECTS.left, sx, sy)
    local nextRect = scaledRect(PcStorageGeometry.BOX_ARROW_RECTS.right, sx, sy)
    local count = self:_boxCount(view)
    local prevTarget = (self._selectedBox - 1) % count
    local nextTarget = (self._selectedBox + 1) % count
    add(MenuSurface.control({
      id = "box:prev",
      layer = "slots",
      rect = prevRect,
      action = { kind = "select_mon", box = prevTarget, slot = self._selectedSlot, navigate = true },
      gesture = "activateOnDown",
      children = {
        fillNode("slots", prevRect, color(0.75, 0.78, 0.72, 1)),
        textNode("slots", "<", prevRect.x + 2, prevRect.y + 2, prevRect.width - 4, prevRect.height - 4),
      },
    }))
    add(MenuSurface.control({
      id = "box:next",
      layer = "slots",
      rect = nextRect,
      action = { kind = "select_mon", box = nextTarget, slot = self._selectedSlot, navigate = true },
      gesture = "activateOnDown",
      children = {
        fillNode("slots", nextRect, color(0.75, 0.78, 0.72, 1)),
        textNode("slots", ">", nextRect.x + 2, nextRect.y + 2, nextRect.width - 4, nextRect.height - 4),
      },
    }))
    local cursorKind = self._grid:kind()
    local cursorSlot = self._grid:index()
    for slot = 0, SLOT_COUNT - 1 do
      local rect = scaledRect(PcStorageGeometry.boxSlotRect(slot), sx, sy)
      local occupant = self:_occupant(view, self._selectedBox, slot)
      local eligible = occupant ~= nil and occupant.isEgg ~= true
      local selected = cursorKind == "box" and cursorSlot == slot
      local face = selected and color(0.95, 0.9, 0.6, 1)
        or (eligible and color(0.92, 0.94, 0.9, 1) or color(0.7, 0.72, 0.68, 1))
      local label = ""
      if occupant ~= nil then
        if occupant.isEgg == true then
          label = "EGG"
        elseif type(occupant.nickname) == "string" and occupant.nickname ~= "" then
          label = occupant.nickname
        elseif type(occupant.species) == "string" then
          label = occupant.species
        end
      end
      local slotChildren = { fillNode("slots", rect, face) }
      if occupant ~= nil and occupant.isEgg ~= true and type(occupant.species) == "string" then
        slotChildren[#slotChildren + 1] = MenuSurface.custom({
          layer = "slots",
          name = "slotIcon",
          rect = rect,
          value = {
            selector = MonCache.iconSelector(
              occupant.species,
              nonnegativeInteger(occupant.form) or 0,
              occupant.isEgg == true
            ),
            rect = rect,
          },
        })
      end
      if label ~= "" then
        slotChildren[#slotChildren + 1] = textNode(
          "slots",
          label,
          rect.x + 1,
          rect.y + rect.height - math.min(14 * sy, rect.height),
          rect.width - 2,
          math.min(14 * sy, rect.height)
        )
      end
      add(MenuSurface.control({
        id = "slot:" .. self._selectedBox .. ":" .. slot,
        layer = "slots",
        rect = rect,
        action = { kind = "select_mon", box = self._selectedBox, slot = slot },
        gesture = eligible and "activateOnDown" or nil,
        touchable = eligible and true or false,
        focusable = false,
        children = slotChildren,
      }))
    end
    local occupant = self:_occupant(view, self._selectedBox, self._selectedSlot)
    local detail = "No companion in this box can depart"
    if occupant ~= nil and occupant.isEgg ~= true then
      detail = "Selected: " .. tostring(occupant.nickname or occupant.species)
    elseif occupant ~= nil then
      detail = "Eggs cannot depart yet"
    end
    add(textNode("scene", detail, 12, contentBottom - 18 * sy, width - 24, 16 * sy))
  elseif phase == "course" then
    add(textNode("scene", "CHOOSE A COURSE", 12, 8, width - 24, 18))
    sceneAndSprite(math.floor(width * 0.62), 30, math.floor(width * 0.34), math.floor(contentBottom * 0.4))
    local unlocked = self:_unlockedCourses(view)
    local rowH = 24
    local maxRows = math.max(1, math.floor((contentBottom - 34) / rowH))
    -- The visible window follows the cursor so every unlocked course
    -- stays reachable by keyboard at small viewports.
    local firstVisible = math.min(math.max(1, self._courseCursor - maxRows + 1), math.max(1, #unlocked - maxRows + 1))
    for visibleIndex = 1, math.min(#unlocked, maxRows) do
      local index = firstVisible + visibleIndex - 1
      local courseId = unlocked[index]
      local course = view.courses[courseId]
      local rect = { x = 12, y = 32 + (visibleIndex - 1) * rowH, width = math.floor(width * 0.56), height = rowH - 3 }
      local selected = index == self._courseCursor
      local face = selected and color(0.95, 0.9, 0.6, 1) or color(0.92, 0.94, 0.9, 1)
      add(MenuSurface.control({
        id = "course:" .. courseId,
        layer = "rows",
        rect = rect,
        action = { kind = "select_course", courseId = courseId },
        gesture = "activateOnDown",
        focusable = false,
        children = {
          fillNode("rows", rect, face),
          textNode(
            "rows",
            tostring(type(course) == "table" and course.name or ("COURSE " .. courseId)),
            rect.x + 4,
            rect.y + 3,
            rect.width - 8,
            rect.height - 6
          ),
        },
      }))
    end
    local selectedCourse = view.courses[unlocked[self._courseCursor] or 0]
    if type(selectedCourse) == "table" and type(selectedCourse.description) == "string" then
      add(textNode("scene", selectedCourse.description, 12, contentBottom - 18, width - 24, 16))
    end
  elseif phase == "confirm_depart" then
    local occupant = self:_occupant(view, self._selectedBox, self._selectedSlot)
    local course = view.courses[self._selectedCourseId or 0]
    sceneAndSprite(12, 12, math.floor(width * 0.4), math.floor(contentBottom * 0.45))
    local lines = {
      "DEPART?",
      tostring(occupant ~= nil and (occupant.nickname or occupant.species) or "COMPANION"),
      tostring(type(course) == "table" and course.name or "COURSE"),
      "The Pokemon will leave your PC.",
      "Source: " .. tostring(view.sourceStatus),
    }
    for index, line in ipairs(lines) do
      add(textNode("scene", line, math.floor(width * 0.46) + 8, 16 + (index - 1) * 20, width * 0.5, 18))
    end
    if type(course) == "table" and type(course.description) == "string" then
      add(textNode("scene", course.description, 12, contentBottom - 18, width - 24, 16))
    end
  elseif phase == "confirm_recall" then
    local active = view.active
    local lines = { "RETURN FROM STROLL?" }
    if type(active) == "table" then
      local species = type(active.mon) == "table" and type(active.mon.species) == "string" and active.mon.species
        or "COMPANION"
      lines[#lines + 1] = species
      lines[#lines + 1] = "Steps: " .. tostring(active.steps or 0)
      lines[#lines + 1] = "Watts: " .. tostring(active.watts or 0)
      if view.sourceStatus ~= "ready" then
        lines[#lines + 1] = "Recall uses last known steps (" .. tostring(view.sourceStatus) .. ")"
      end
    end
    if type(view.boxes) == "table" then
      local occupiedCount = 0
      for _, entry in ipairs(view.boxes) do
        if type(entry) == "table" and type(entry.slots) == "table" then
          for _, occupant in ipairs(entry.slots) do
            if type(occupant) == "table" then
              occupiedCount = occupiedCount + 1
            end
          end
        end
      end
      if occupiedCount >= #view.boxes * SLOT_COUNT then
        lines[#lines + 1] = "No free PC slot: return to the game to make space."
      end
    end
    for index, line in ipairs(lines) do
      add(textNode("scene", line, 12, 16 + (index - 1) * 20, width - 24, 18))
    end
  elseif phase == "records" then
    add(textNode("scene", "RECORDS & COURSES", 12, 8, width - 24, 18))
    local unlockedSet = {}
    for _, courseId in ipairs(view.unlockedCourses) do
      unlockedSet[courseId] = true
    end
    local lines = {
      "Lifetime steps: " .. tostring(view.lifetimeSteps or 0),
      "Lifetime Watts: " .. tostring(view.lifetimeWatts or 0),
    }
    do
      local nextCourseId = nil
      local nextIds = {}
      for courseId in pairs(view.courses) do
        nextIds[#nextIds + 1] = courseId
      end
      table.sort(nextIds)
      for _, courseId in ipairs(nextIds) do
        if not unlockedSet[courseId] then
          nextCourseId = courseId
          break
        end
      end
      if nextCourseId ~= nil then
        local course = view.courses[nextCourseId]
        lines[#lines + 1] = "Next unlock: "
          .. tostring(type(course) == "table" and course.name or ("COURSE " .. nextCourseId))
          .. " - "
          .. tostring(type(course) == "table" and course.requiredWatts or 0)
          .. " Watts"
      end
    end
    local courseIds = {}
    for courseId in pairs(view.courses) do
      courseIds[#courseIds + 1] = courseId
    end
    table.sort(courseIds)
    for _, courseId in ipairs(courseIds) do
      local course = view.courses[courseId]
      local label = tostring(type(course) == "table" and course.name or ("COURSE " .. courseId))
      if unlockedSet[courseId] then
        lines[#lines + 1] = label .. " - unlocked"
      else
        lines[#lines + 1] = label
          .. " - "
          .. tostring(type(course) == "table" and course.requiredWatts or 0)
          .. " Watts"
      end
    end
    local rowH = 16
    local maxRows = math.max(1, math.floor((contentBottom - 30) / rowH))
    for index = 1, math.min(#lines, maxRows) do
      add(textNode("scene", lines[index], 12, 30 + (index - 1) * rowH, width - 24, rowH - 2))
    end
  elseif phase == "result" then
    local result = self._recallResult
    local lines = { "WELCOME HOME!" }
    if type(result) == "table" then
      local mon = result.returnedMon
      local label = type(mon) == "table" and tostring(mon.nickname or mon.species or "COMPANION") or "COMPANION"
      lines[#lines + 1] = label
      if type(result.destination) == "table" then
        lines[#lines + 1] = "Box "
          .. tostring((result.destination.box or 0) + 1)
          .. ", slot "
          .. tostring((result.destination.slot or 0) + 1)
      end
      lines[#lines + 1] = "Steps: " .. tostring(result.steps or 0)
      lines[#lines + 1] = "Watts: " .. tostring(result.watts or 0)
      lines[#lines + 1] = "Level " .. tostring(result.levelBefore or 0) .. " -> " .. tostring(result.levelAfter or 0)
      if result.unlockedCourse ~= nil then
        local course = view.courses[result.unlockedCourse]
        lines[#lines + 1] = "New course: " .. tostring(type(course) == "table" and course.name or "unlocked")
      end
    end
    for index, line in ipairs(lines) do
      add(textNode("scene", line, 12, 16 + (index - 1) * 20, width - 24, 18))
    end
  else
    -- Home: scene and sampled companion sprite over the stroll facts.
    sceneAndSprite(12, 12, math.floor(width * 0.42), math.floor(contentBottom * 0.55))
    local tx = math.floor(width * 0.48) + 8
    local active = view.active
    if type(active) == "table" then
      local mon = active.mon
      local species = type(mon) == "table" and type(mon.species) == "string" and mon.species or "?"
      add(textNode("scene", species, tx, 16, width - tx - 12, 18))
      add(textNode("scene", "STEPS " .. tostring(active.steps or 0), tx, 38, width - tx - 12, 18))
      add(textNode("scene", "WATTS " .. tostring(active.watts or 0), tx, 60, width - tx - 12, 18))
    else
      add(textNode("scene", "NO COMPANION AWAY", tx, 16, width - tx - 12, 18))
    end
    add(textNode("scene", tostring(view.sourceStatus or ""), tx, 84, width - tx - 12, 18))
    if view.mode == "live" then
      add(textNode("scene", "SAVED WITH YOUR GAME", tx, 106, width - tx - 12, 18))
    end
    if status.simulated == true then
      add(textNode("scene", "DEV pedometer - Insert = 1 step", 12, contentBottom - 18, width - 24, 16))
    end
    local identity = {}
    if type(view.versionId) == "string" then
      identity[#identity + 1] = view.versionId
    end
    if type(view.saveId) == "string" then
      identity[#identity + 1] = view.saveId
    end
    if #identity > 0 then
      add(textNode("scene", table.concat(identity, " / "), 12, contentBottom - 38, width - 24, 16))
    end
  end
  if type(status.message) == "string" then
    add(textNode("scene", status.message, 12, contentBottom - 58, width - 24, 16))
  end
  if type(status.error) == "string" then
    add(textNode("scene", status.error, 12, contentBottom - 58, width - 24, 16))
  end
  local feedback = self._interaction:sampleFeedback(self._tick)
  if feedback ~= nil and feedback.active then
    local label = feedback.payload ~= nil and feedback.payload.kind == "reunited" and "WELCOME HOME!" or "DEPARTED!"
    add(textNode("rows", label, 12, 8, width - 24, 18))
  end

  -- Bottom semantic row: the same rects status publishes as targets.
  local actions = status.actions --[[@as string[] ]]
  local targets = status.targets --[[@as table<string, MenuSurface.Rect> ]]
  local count = #actions
  for index, id in ipairs(actions) do
    local rect = targets[id]
    if type(rect) == "table" then
      local neighbors = {
        left = { "action:" .. actions[index > 1 and index - 1 or count] },
        right = { "action:" .. actions[index < count and index + 1 or 1] },
        up = { "action:" .. id },
        down = { "action:" .. id },
      }
      add(MenuSurface.control({
        id = "action:" .. id,
        layer = "rows",
        rect = rect,
        action = { kind = id },
        gesture = "activateOnDown",
        focusable = true,
        neighbors = neighbors,
        children = {
          fillNode("rows", rect, index == self._focusIndex and color(0.95, 0.9, 0.6, 1) or color(0.75, 0.78, 0.72, 1)),
          textNode("rows", ACTION_LABELS[id] or id, rect.x + 4, rect.y + 10, rect.width - 8, 16),
        },
      }))
    end
  end

  -- Stage subset of the one bound command set: this phase's plan admits
  -- only the kinds its actions already offer.
  local stageCommands = {}
  for _, kind in ipairs(actions) do
    stageCommands[kind] = self._commands[kind]
  end
  return MenuSurface.build(LAYERS, MenuSurface.group({ children = children }), {
    commands = stageCommands,
    textRoles = { ui = true },
    customOps = { walkerScene = true, walkerSprite = true, slotIcon = true },
  })
end

---@return DisplayMeasurement?
function PokewalkerScreen:_measure()
  if self._displayContext == nil then
    local graphics = self._graphics
    if graphics == nil and type(_G.love) == "table" and type(_G.love.graphics) == "table" then
      graphics = _G.love.graphics
    end
    if graphics == nil or type(graphics.getDimensions) ~= "function" or type(graphics.getDPIScale) ~= "function" then
      return nil
    end
    local ok, context = pcall(DisplayContext.new, { graphics = graphics })
    if not ok then
      return nil
    end
    self._displayContext = context --[[@as DisplayContext]]
  end
  local ok, measurement = pcall(function()
    return self._displayContext:measure(self._width, self._height)
  end)
  if not ok then
    return nil
  end
  return measurement --[[@as DisplayMeasurement]]
end

---@return table<string, unknown>? the newly published view snapshot
function PokewalkerScreen:_publish()
  if self._disposed then
    return self._publishedView
  end
  if self._closed then
    return self:_domainStatus(self:_view())
  end
  local view = self:_view()
  local status = self:_domainStatus(view)
  local menuPlan = self:_buildMenuPlan(view, status)
  status.menuPlan = menuPlan
  status.walk = view
  local function renderPlan(resources, _view, plan)
    self:_renderLeaf(resources or {}, _view, plan)
  end
  status.renderPlan = renderPlan
  if not self._sessionTried then
    self._sessionTried = true
    local ok, session = pcall(ApplicationPresentation.new, PokewalkerInterface.defaults())
    if ok then
      self._sessionPresentation = session --[[@as ApplicationPresentation]]
    end
  end
  local measurement = self._sessionPresentation ~= nil and self:_measure() or nil
  if self._sessionPresentation ~= nil and measurement ~= nil then
    local candidate, adoptHost = self._sessionPresentation:prepare(measurement, status)
    local content = candidate.content
    assert(
      type(content) == "table" and content.menuPlan == menuPlan,
      "the companion host candidate carries the admitted leaf plan"
    )
    local adoptMenu = self._interaction:preparePublish(menuPlan, { allowedKinds = status.actions })
    adoptHost()
    adoptMenu()
    status.presentation = candidate
  else
    self._interaction:publish(menuPlan, { allowedKinds = status.actions })
  end
  -- Focus mirror for status/draw emphasis only; the interaction owns it.
  local focused = self._interaction:focusId()
  if type(focused) == "string" then
    local actions = status.actions --[[@as string[] ]]
    for index, id in ipairs(actions) do
      if focused == "action:" .. id then
        self._focusIndex = index
      end
    end
  end
  self._publishedView = status
  return status
end

-- Paints the published leaf plan: committed scene/sprite images resolve
-- from the visual snapshot captured at publication; missing images
-- (preparation pending in another tree) fall back to painted plates.
---@param resources table<string, unknown>
---@param view table<string, unknown>
---@param plan table<string, unknown>
function PokewalkerScreen:_renderLeaf(resources, view, plan)
  local graphics = (type(resources.graphics) == "table" and resources.graphics) or self._graphics
  if graphics == nil and type(_G.love) == "table" and type(_G.love.graphics) == "table" then
    graphics = _G.love.graphics
  end
  if graphics == nil or type(graphics.rectangle) ~= "function" then
    return
  end
  local domainView = view.walk --[[@as PokewalkerView?]]
  local committed, frameIndex, scenePath = nil, nil, nil
  if domainView ~= nil then
    committed, frameIndex, scenePath = self:_visualSnapshot(domainView)
  end
  local textRenderer = (type(resources.textRenderer) == "table" and resources.textRenderer) or self._textRenderer
  local function resolveImage(path)
    if committed ~= nil and type(committed.images) == "table" and type(path) == "string" then
      local image = committed.images[path]
      if type(image) == "table" then
        return image
      end
    end
    return nil
  end
  local function drawImageRect(image, rect)
    local imageW, imageH = nil, nil
    if type(image.getWidth) == "function" then
      local okW, w = pcall(image.getWidth, image)
      local okH, h = pcall(image.getHeight, image)
      if okW then
        imageW = w
      end
      if okH then
        imageH = h
      end
    end
    if type(imageW) ~= "number" or type(imageH) ~= "number" or imageW <= 0 or imageH <= 0 then
      graphics.setColor(0.35, 0.4, 0.38, 1)
      graphics.rectangle("fill", rect.x, rect.y, rect.width, rect.height)
      graphics.setColor(1, 1, 1, 1)
      return
    end
    local scaleX = math.max(1, math.floor(rect.width / imageW))
    local scaleY = math.max(1, math.floor(rect.height / imageH))
    if type(graphics.setColor) == "function" then
      graphics.setColor(1, 1, 1, 1)
    end
    pcall(graphics.draw, image, rect.x, rect.y, 0, scaleX, scaleY)
  end
  ---@param op table<string, unknown>
  local function customOp(op)
    local value = op.value --[[@as table<string, unknown>]]
    local rect = (type(value) == "table" and type(value.rect) == "table" and value.rect) or op.rect
    if type(rect) ~= "table" then
      return
    end
    if op.name == "walkerScene" then
      local path = type(value) == "table" and value.path or scenePath
      local image = resolveImage(path)
      if image ~= nil then
        drawImageRect(image, rect)
      else
        graphics.setColor(0.35, 0.4, 0.38, 1)
        graphics.rectangle("fill", rect.x, rect.y, rect.width, rect.height)
        graphics.setColor(1, 1, 1, 1)
      end
    elseif op.name == "walkerSprite" then
      local index = type(value) == "table" and nonnegativeInteger(value.frameIndex) or frameIndex
      local image = nil
      if index ~= nil and committed ~= nil then
        if type(committed.frameImages) == "table" then
          local framed = committed.frameImages[index]
          if type(framed) == "table" then
            image = framed
          end
        end
        if image == nil and type(committed.frames) == "table" then
          local frame = committed.frames[index]
          local frameVisual = type(frame) == "table" and type(frame.visual) == "table" and frame.visual or nil
          if frameVisual ~= nil then
            image = resolveImage(frameVisual.image)
          end
        end
      end
      if image ~= nil then
        drawImageRect(image, rect)
      else
        graphics.setColor(0.55, 0.6, 0.55, 1)
        graphics.rectangle("fill", rect.x, rect.y, rect.width, rect.height)
        graphics.setColor(1, 1, 1, 1)
      end
    elseif op.name == "slotIcon" then
      local provider = self._iconProvider
      local selector = type(value) == "table" and value.selector or nil
      if provider ~= nil and type(selector) == "string" and type(provider.handleFor) == "function" then
        pcall(function()
          local handle = provider:handleFor(selector)
          local quad = type(provider.quadFor) == "function" and provider:quadFor(selector) or nil
          local dimensions = type(provider.dimensions) == "function" and provider:dimensions(selector) or nil
          if handle == nil or type(dimensions) ~= "table" then
            return
          end
          local scaleX = rect.width / dimensions.width
          local scaleY = rect.height / dimensions.height
          graphics.setColor(1, 1, 1, 1)
          if quad ~= nil and type(graphics.draw) == "function" then
            graphics.draw(handle.image or handle, quad, rect.x, rect.y, 0, scaleX, scaleY)
          elseif type(graphics.draw) == "function" then
            graphics.draw(handle.image or handle, rect.x, rect.y, 0, scaleX, scaleY)
          end
        end)
      end
    end
  end
  local function fillOp(op)
    local rect = op.rect
    local tint = op.color
    graphics.setColor(tint.r, tint.g, tint.b, tint.a)
    graphics.rectangle("fill", rect.x, rect.y, rect.width, rect.height)
  end
  local function textOp(op)
    if textRenderer == nil or type(textRenderer.drawText) ~= "function" then
      return
    end
    local placement = op.placement
    local box = type(placement) == "table" and placement.box or nil
    if type(box) ~= "table" then
      return
    end
    pcall(function()
      textRenderer:drawText(op.value, math.floor(box.x) + 2, math.floor(box.y) + 2)
    end)
  end
  local painter = {
    fill = fillOp,
    text = textOp,
    custom = customOp,
  }
  local menuPlan = view.menuPlan
  if type(menuPlan) ~= "table" or not MenuSurface.isPlan(menuPlan) then
    return
  end
  local panes = type(plan) == "table" and type(plan.panes) == "table" and plan.panes or nil
  local pane = panes ~= nil and panes[1] or nil
  if type(pane) == "table" and type(pane.placement) == "table" and type(graphics.intersectScissor) == "function" then
    LogicalSurface.draw(graphics, pane.placement, function()
      MenuSurface.draw(menuPlan, painter)
    end)
  else
    MenuSurface.draw(menuPlan, painter)
  end
end

---@return table<string, unknown> the published semantic status
function PokewalkerScreen:status()
  local view = self:_view()
  if self._disposed then
    return self:_domainStatus(view)
  end
  local published = self:_publish()
  if published ~= nil then
    return published
  end
  return self:_domainStatus(view)
end

---@return ApplicationPlan?
function PokewalkerScreen:presentationPlan()
  if self._disposed or self._closed then
    return nil
  end
  local _ = self:_prepareVisuals(nil)
  local published = self:_publish()
  if published == nil then
    return nil
  end
  local presentation = published.presentation
  if type(presentation) == "table" then
    return presentation --[[@as ApplicationPlan]]
  end
  return nil
end

---@param resources table<string, unknown>?
---@param status table<string, unknown>?
function PokewalkerScreen:draw(resources, status)
  if self._disposed then
    return
  end
  local view = status
  if type(view) ~= "table" or view.menuPlan == nil then
    view = self:_publish()
  end
  if type(view) ~= "table" then
    return
  end
  local graphics = (resources ~= nil and type(resources.graphics) == "table" and resources.graphics) or self._graphics
  if graphics == nil and type(_G.love) == "table" and type(_G.love.graphics) == "table" then
    graphics = _G.love.graphics
  end
  if graphics == nil then
    return
  end
  local presentation = view.presentation
  if type(presentation) == "table" and type(presentation.render) == "function" then
    if type(graphics.push) == "function" and type(graphics.pop) == "function" then
      ApplicationPresentation.draw(graphics, resources or {}, view, presentation)
    else
      presentation.render(resources or {}, view, presentation)
    end
    return
  end
  self:_renderLeaf(resources or {}, view, { panes = {} })
end

---@return { kind: "closed" }?
function PokewalkerScreen:takeResult()
  if not self._closed or self._disposed then
    return nil
  end
  if self:_view().mode ~= "live" then
    return nil
  end
  self._closed = false
  self:_publish()
  return { kind = "closed" }
end

function PokewalkerScreen:cancelPointerCapture()
  if self._sessionPresentation ~= nil then
    pcall(function()
      self._sessionPresentation:cancelPointers()
    end)
  end
  self._interaction:invalidate()
end

function PokewalkerScreen:close()
  self:dispose()
end

function PokewalkerScreen:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self._interaction:publish(nil)
  if self._sessionPresentation ~= nil then
    self._sessionPresentation:dispose()
    self._sessionPresentation = nil
  end
  self._publishedView = nil
  if self._visuals ~= nil then
    self._visuals:close()
    self._visuals = nil
  end
  if self._ownsIconProvider and self._iconProvider ~= nil and type(self._iconProvider.release) == "function" then
    pcall(function()
      self._iconProvider:release()
    end)
  end
  self._iconProvider = nil
  if self._ownsImagePool and self._imagePool ~= nil then
    local pool = self._imagePool --[[@as table<string, unknown>]]
    if type(pool.dispose) == "function" then
      pcall(function()
        pool:dispose()
      end)
    end
  end
  self._imagePool = nil
end

return PokewalkerScreen
