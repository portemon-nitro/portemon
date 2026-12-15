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
local PokewalkerActivity = require("game.hgss.src.pokewalker.PokewalkerActivity")
local PokewalkerInterface = require("game.hgss.src.pokewalker.PokewalkerInterface")
local PokewalkerLcd = require("game.hgss.src.pokewalker.PokewalkerLcd")
local PokewalkerScore = require("game.hgss.src.pokewalker.PokewalkerScore")
local PokewalkerVisuals = require("game.hgss.src.pokewalker.PokewalkerVisuals")

---@class PokewalkerWalkerIcon
---@field selector string?
---@field iconFingerprint string?
---@field override boolean? authored catalog record: frames take explicit precedence over the retail path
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
---@field ownsTextRenderer boolean? release the text renderer with this screen
---@field iconProvider table<string, unknown>? decoded-frame icon source
---@field textRenderer table<string, unknown>? borrowed text painter
---@field walkerIcons PokewalkerWalkerIcon[]? catalog walker icon records keyed by selector
---@field audio { playMenuCue: fun(kind: string) }? borrowed cue callback (standalone route)
---@field lcd table<string, unknown>? catalog LCD art family (fixed rasters, masks, font)
---@field scores table<integer, table<string, unknown>>? catalog normalized scores keyed 0..15
---@field catalog table<string, unknown>? full walker manifest (courses, lcd, scores)
---@field cacheFs table<string, unknown>? selected generated view for CPU raster decoding
---@field names { monCatalog: table<string, unknown>?, itemCatalog: table<string, unknown>? }? localized name catalogs
---@field audioHost { audio: table<string, unknown>, sound: table<string, unknown> }? host audio namespaces for score output
---@field audioMuted boolean? explicit no-score setting for activity scores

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
---@field private _recordsTop integer first visible records line
---@field private _eventTop integer first visible event-log line
---@field private _focusIndex integer index into the current action list
---@field private _grid PcStorageGrid
---@field private _message string?
---@field private _error string?
---@field private _recallResult PokewalkerRecallResult?
---@field private _closed boolean
---@field private _resultSent boolean
---@field private _disposed boolean
---@field private _ownsImagePool boolean
---@field private _walkerCatalogRevision integer bumped when the walker icon catalog is adopted late
---@field private _iconAdoptedKey string? visible selector set last proved fully adopted by the icon provider
---@field private _iconPreparedKey string? per-selector adopted signature for plan invalidation
---@field private _recallRecoveryOffered boolean a fresh recall attempt failed and last-known recall is an explicit choice
---@field private _recallLatchedLastGood boolean confirmation entry latched a last-known affirmative; a fresh prompt never follows later source observations
---@field private _demandKey string?
---@field private _fallbackDemandKey string? demand whose committed visual is the unavailable placeholder
---@field private _fallbackRetryTick integer next tick the fallback demand may re-prepare
---@field private _acknowledgedSourceKey string? last source observation the session durably adopted
---@field private _attemptedSourceKey string? last source observation reconciliation was attempted for
---@field private _refreshRetryTick integer next tick a failed reconciliation may retry
---@field private _pendingCommit table<string, unknown>? confirmation awaiting a fresh source sample
---@field private _iconCache table<string, { source: PokewalkerVisualSource?, hash: string }> decoded icon frames by selector
---@field private _publishKey string? revision key of the currently published plan
---@field private _ownsTextRenderer boolean
---@field private _tick integer fixed-tick clock for feedback
---@field private _animTick integer fixed-tick clock for the idle sprite clip
---@field private _interaction MenuInteraction per-open interaction over the admitted plan
---@field private _commands table<string, MenuSurface.CommandSpec> bound once per open
---@field private _feedbackSchedule MenuTimeline.Prepared finite depart/recall feedback
---@field private _sessionPresentation ApplicationPresentation?
---@field private _sessionTried boolean
---@field private _displayContext DisplayContext?
---@field private _publishedView table<string, unknown>?
---@field private _preparationTick integer tick the current preparation allowance belongs to
---@field private _preparationAllowance { remaining: integer } one shared preparation budget per tick
---@field private _lcd table<string, unknown>? catalog LCD art family
---@field private _scores table<integer, table<string, unknown>>? catalog scores
---@field private _catalog table<string, unknown>? full walker manifest when composed with one
---@field private _cacheFs table<string, unknown>? selected generated view
---@field private _names table<string, unknown>? localized name catalogs
---@field private _audioHost table<string, unknown>? host audio namespaces
---@field private _lcdCatalogRevision integer bumped when LCD art is adopted late
---@field private _lcdCompositor PokewalkerLcd? strip compositor over the adopted LCD art
---@field private _activity PokewalkerActivity? the one open paid attempt controller
---@field private _activityScore PokewalkerScore? score timeline owned by the open attempt
---@field private _activityOutput table<string, unknown>? synthesized output adapter for the open attempt
---@field private _activityId integer? open attempt identity
---@field private _activityItemStrips table<string, unknown>[]? per-row offered item strips for the open attempt
---@field private _activityCatchStrips table<string, unknown>[]? per-encounter offered catch strips for the open attempt
---@field private _lcdImage love.Image? reusable presented logical-frame image
---@field private _lcdImageData love.ImageData? reusable backing pixels for the presented image
---@field private _lcdImageFrame string? logical frame the presented image carries
---@field private _displaySuspended boolean true while a post-admission display upload failure holds the attempt
---@field private _holdApplied boolean the effective activity hold currently applied to score and edges
---@field private _suspendRetryTick integer next tick a suspended display upload may retry
---@field private _homePage integer zero-based page of the small-host home action groups
---@field private _audioMuted boolean explicit no-score setting applied to activity scores
---@field private _pollAcc integer watch ticks since the last Timer B1 boundary (free-running phase)
---@field private _refreshAcc integer watch ticks since the last RTC quarter boundary (free-running phase)
---@field private _refreshPending boolean one coalesced RTC refresh bit awaiting the next foreground wake
---@field private _activityRetryTick integer next host tick a frozen durable operation may retry
---@field private _watchNum integer rational watch-tick remainder numerator (per 60 fixed ticks)
---@field private _edgeQueue { left: boolean?, center: boolean?, right: boolean? }[] queued poll edge sets
---@field private _edgeBatch table<string, boolean>? edges latched by the current event batch
local PokewalkerScreen = {}
PokewalkerScreen.__index = PokewalkerScreen

-- Bounded wait for a fresh source observation after confirmation:
-- 600 fixed ticks (10s at the fixed cadence), then the boundary fails.
local COMMIT_TIMEOUT_TICKS = 600
-- Bounded re-preparation cadence for a demand committed as the
-- unavailable fallback, so later-arriving art is adopted without
-- polling failed paths every frame.
local FALLBACK_RETRY_TICKS = 120
-- Accessory task cadences in watch ticks (32768 Hz), traced from the
-- firmware: Timer B1 is started once and auto-reloads (2048 ticks);
-- tasks gate its interrupt, never its counter, so its phase runs
-- free across score playback and is never restarted at a score
-- boundary. The RTC quarter-second interrupt independently sets one
-- coalesced refresh pending bit every 8192 ticks, consumed at the
-- next foreground wake. Timer W compare A wakes the score-active
-- task only while GRA is non-zero (BeepTick sleeps conditionally);
-- a zero-compare rest spins the firmware foreground without sleep,
-- a cadence no fixed-tick host can reproduce poll-for-poll, so the
-- host polls rests on the free-running Timer B1 cadence instead and
-- never at the 1-tick compare rate. A suspended display upload and
-- a frozen durable operation retry on bounded host-tick cadences,
-- independent of every accessory cadence, and the accessory edge
-- queue holds only the newest few poll payloads.
local MAIN_POLL_TICKS = 2048
local REFRESH_TICKS = 8192
local SUSPEND_RETRY_TICKS = 12
local ACTIVITY_RETRY_TICKS = 30
local MAX_EDGE_QUEUE = 4

local BUTTON_HEIGHT = 36
local BUTTON_MARGIN = 8
local BUTTON_GAP = 4
local SLOT_COUNT = PcStorageGeometry.BOX_COLUMNS * PcStorageGeometry.BOX_ROWS
-- The retail box selector's party page (BOX_MON_SELECTOR_PARTY_PAGE):
-- one past the 18 PC boxes, addressed by the same 30-slot grid.
local PARTY_PAGE = 18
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
  change_save = "CHANGE SAVE",
  select_mon = "SELECT",
  select_course = "SELECT",
  confirm_depart = "DEPART",
  recall = "RETURN",
  confirm_recall = "RECALL",
  recall_last_good = "LAST KNOWN",
  dowsing = "DOWSING",
  confirm_dowsing = "START",
  radar = "POKE RADAR",
  confirm_radar = "START",
  receive_gifts = "RECEIVE GIFTS",
  confirm_receive_gifts = "RECEIVE",
  send_mon_back = "SEND BACK",
  confirm_send_back = "SEND BACK",
  erase_records = "ERASE RECORDS",
  confirm_erase = "ERASE",
  event_log = "EVENT LOG",
  resume_reward = "RESUME REWARD",
  decline_reward = "DECLINE",
  confirm_abandon = "ABANDON",
  more = "MORE",
  carry = "CARRY",
  records = "RECORDS",
  permission = "PERMISSION",
  pin_shortcut = "ADD SHORTCUT",
  back = "BACK",
}

local ACTION_KINDS = {
  "depart",
  "change_save",
  "select_mon",
  "select_course",
  "confirm_depart",
  "recall",
  "confirm_recall",
  "recall_last_good",
  "dowsing",
  "confirm_dowsing",
  "radar",
  "confirm_radar",
  "receive_gifts",
  "confirm_receive_gifts",
  "send_mon_back",
  "confirm_send_back",
  "erase_records",
  "confirm_erase",
  "event_log",
  "resume_reward",
  "decline_reward",
  "confirm_abandon",
  "more",
  "carry",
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
    _recordsTop = 1,
    _eventTop = 1,
    _focusIndex = 1,
    _grid = PcStorageGrid.new("withdraw", 0),
    _message = nil,
    _error = nil,
    _recallResult = nil,
    _closed = false,
    _resultSent = false,
    _disposed = false,
    _walkerCatalogRevision = 0,
    _iconAdoptedKey = nil,
    _iconPreparedKey = nil,
    _recallRecoveryOffered = false,
    _recallLatchedLastGood = false,
    _demandKey = nil,
    _fallbackDemandKey = nil,
    _fallbackRetryTick = 0,
    _acknowledgedSourceKey = nil,
    _attemptedSourceKey = nil,
    _refreshRetryTick = 0,
    _pendingCommit = nil,
    _iconCache = {},
    _publishKey = nil,
    _ownsTextRenderer = opts.ownsTextRenderer == true,
    _tick = 0,
    _animTick = 0,
    _interaction = nil,
    _commands = nil,
    _feedbackSchedule = MenuTimeline.prepare(FEEDBACK_STAGES),
    _sessionPresentation = nil,
    _sessionTried = false,
    _displayContext = nil,
    _publishedView = nil,
    _preparationTick = -1,
    _preparationAllowance = { remaining = 64 },
    _lcd = opts.lcd,
    _scores = opts.scores,
    _catalog = opts.catalog,
    _cacheFs = opts.cacheFs,
    _names = opts.names,
    _audioHost = opts.audioHost,
    _lcdCatalogRevision = 0,
    _lcdCompositor = nil,
    _activity = nil,
    _activityScore = nil,
    _activityOutput = nil,
    _activityId = nil,
    _activityItemStrips = nil,
    _activityCatchStrips = nil,
    _audioMuted = opts.audioMuted == true,
    _lcdImage = nil,
    _lcdImageData = nil,
    _lcdImageFrame = nil,
    _displaySuspended = false,
    _holdApplied = false,
    _suspendRetryTick = 0,
    _homePage = 0,
    _pollAcc = 0,
    _refreshAcc = 0,
    _refreshPending = false,
    _activityRetryTick = 0,
    _watchNum = 0,
    _edgeQueue = {},
    _edgeBatch = nil,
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

-- Paid activities need the complete LCD art and score family: a
-- recovery opening (or a catalog that has not landed yet) offers
-- neither Dowsing nor receive-only, and never charges a fee.
---@return boolean
function PokewalkerScreen:_activityReady()
  return self._lcd ~= nil and self._scores ~= nil
end

---@param view PokewalkerView
---@return string[] every semantic action the current phase offers, before home paging
function PokewalkerScreen:_allActions(view)
  local phase = self._phase
  if phase == "box" then
    return { "select_mon", "back" }
  elseif phase == "course" then
    return { "select_course", "back" }
  elseif phase == "confirm_depart" then
    return { "confirm_depart", "back" }
  elseif phase == "confirm_recall" then
    if self._recallRecoveryOffered then
      -- While a fresh retry is outstanding the last-known choice is
      -- not offered: accepting it would race the held boundary.
      if self._pendingCommit ~= nil then
        return { "confirm_recall", "back" }
      end
      return { "confirm_recall", "recall_last_good", "back" }
    end
    -- The affirmative identity was latched when the confirmation was
    -- entered (see the "recall" dispatch): a source that dies after
    -- the prompt was drawn cannot retarget the drawn control, its
    -- focus, or its hit rectangle onto the last-known choice. Only
    -- the explicit failure transition above offers recovery.
    if self._recallLatchedLastGood then
      return { "recall_last_good", "back" }
    end
    return { "confirm_recall", "back" }
  elseif phase == "records" or phase == "result" or phase == "carry" or phase == "event_log" then
    return { "back" }
  elseif phase == "confirm_dowsing" then
    return { "confirm_dowsing", "back" }
  elseif phase == "confirm_radar" then
    return { "confirm_radar", "back" }
  elseif phase == "dowsing" then
    return { "back" }
  elseif phase == "confirm_receive_gifts" then
    return { "confirm_receive_gifts", "back" }
  elseif phase == "confirm_send_back" then
    return { "confirm_send_back", "back" }
  elseif phase == "confirm_erase" then
    return { "confirm_erase", "back" }
  elseif phase == "confirm_abandon" then
    return { "confirm_abandon", "back" }
  end
  local actions = {}
  if view.active ~= nil then
    if view.active.pendingReward ~= nil then
      -- A durable pending result owns the home actions: resume it on
      -- the LCD when art is ready, or decline it explicitly (the
      -- decline needs no art and never touches the carry). No paid
      -- game, receipt, or recall starts over it.
      if self:_activityReady() then
        actions[#actions + 1] = "resume_reward"
      end
      actions[#actions + 1] = "decline_reward"
    else
      if self:_activityReady() and view.active.activity == nil then
        actions[#actions + 1] = "dowsing"
        actions[#actions + 1] = "radar"
        actions[#actions + 1] = "receive_gifts"
      end
      actions[#actions + 1] = "recall"
      if view.active.activity == nil then
        actions[#actions + 1] = "send_mon_back"
      end
    end
  else
    actions[#actions + 1] = "depart"
    if view.retained ~= nil then
      actions[#actions + 1] = "receive_gifts"
    end
  end
  if
    type(view.active) == "table"
    and (
      (type(view.active.items) == "table" and #view.active.items > 0)
      or (type(view.active.catches) == "table" and #view.active.catches > 0)
    )
  then
    actions[#actions + 1] = "carry"
  end
  actions[#actions + 1] = "records"
  actions[#actions + 1] = "event_log"
  -- Erase records (retail: top-menu item, or Down+X+L while a stroll
  -- is away) is offered whenever no paid attempt or pending reward
  -- owns the stroll; the session refuses busy states regardless.
  if view.active == nil or (view.active.pendingReward == nil and view.active.activity == nil) then
    actions[#actions + 1] = "erase_records"
  end
  if view.mode ~= "live" then
    actions[#actions + 1] = "change_save"
  end
  -- Recoverable permission/error states keep their retry route here:
  -- denied and error are exactly the states whose next step is an
  -- explicit request again. A still-pending authorization is progress,
  -- not another button.
  if view.sourceStatus == "permission_required" or view.sourceStatus == "denied" or view.sourceStatus == "error" then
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

-- How many small-host home pages the full action list needs when
-- only three non-back actions ride each page beside MORE and BACK.
---@param actions string[] the full home action list (back last)
---@return integer pages
local function homePageCount(actions)
  return math.max(1, math.ceil(math.max(0, #actions - 1) / 3))
end

-- The semantic actions the current phase offers. On a small host the
-- home grid would otherwise take most of the screen and squeeze the
-- stroll facts and diagnostics off it, so the full list (back last)
-- pages into stable groups of three activities plus MORE and BACK;
-- every action keeps its identity and appears on exactly one page.
-- Larger hosts show the full list unchanged.
---@param view PokewalkerView
---@return string[] the semantic actions the current phase offers
function PokewalkerScreen:_actions(view)
  local actions = self:_allActions(view)
  if self._phase ~= "home" or #actions <= 5 then
    return actions
  end
  if self._width >= 384 and self._height >= 320 then
    return actions
  end
  local pages = homePageCount(actions)
  local page = pages > 0 and (self._homePage % pages) or 0
  local paged = {}
  for index = page * 3 + 1, math.min(#actions - 1, page * 3 + 3) do
    paged[#paged + 1] = actions[index]
  end
  paged[#paged + 1] = "more"
  paged[#paged + 1] = "back"
  return paged
end

-- Action-row grid geometry: up to three actions keep the single
-- full-height row; more actions lay out in a bounded grid (two
-- columns at narrow widths so full labels fit their hit rectangles,
-- three at wide widths) with shorter rows, anchored to the bottom
-- margin. The recall confirmation keeps its reserved single row.
---@param width number
---@param count integer
---@return integer cols
---@return integer rows
---@return integer rowHeight
local function actionGridLayout(width, count)
  if count <= 1 then
    return 1, 1, BUTTON_HEIGHT
  end
  if count <= 3 then
    return count, 1, BUTTON_HEIGHT
  end
  local cols = width >= 384 and 3 or 2
  return cols, math.ceil(count / cols), 28
end

---@param actions string[]
---@return table<string, { x: number, y: number, width: number, height: number }> targets keyed by action id
function PokewalkerScreen:_targets(actions)
  local count = #actions
  local targets = {}
  if count == 0 then
    return targets
  end
  -- The recall confirmation reserves a fixed middle slot for the
  -- last-known recovery choice from entry: the affirmative (fresh,
  -- or latched last-known) always owns the first slot and Back the
  -- last, so a boundary failure that offers recovery, or a retry
  -- that withdraws it, never moves the drawn targets under an
  -- incoming press. The reserved slot publishes no target while the
  -- choice is not offered.
  if self._phase == "confirm_recall" then
    local slots = 3
    local slotOf = {}
    local offersFresh = false
    for _, id in ipairs(actions) do
      if id == "confirm_recall" then
        offersFresh = true
      end
    end
    for _, id in ipairs(actions) do
      if id == "back" then
        slotOf[id] = 3
      elseif id == "recall_last_good" then
        slotOf[id] = offersFresh and 2 or 1
      else
        slotOf[id] = 1
      end
    end
    local totalWidth = self._width - BUTTON_MARGIN * 2 - BUTTON_GAP * (slots - 1)
    local each = math.max(1, math.floor(totalWidth / slots))
    local y = self._height - BUTTON_MARGIN - BUTTON_HEIGHT
    for _, id in ipairs(actions) do
      local slot = slotOf[id]
      local width = slot == slots and (self._width - BUTTON_MARGIN - (BUTTON_MARGIN + (slot - 1) * (each + BUTTON_GAP)))
        or each
      targets[id] = {
        x = BUTTON_MARGIN + (slot - 1) * (each + BUTTON_GAP),
        y = y,
        width = math.max(1, width),
        height = BUTTON_HEIGHT,
      }
    end
    return targets
  end
  local cols, rows, rowHeight = actionGridLayout(self._width, count)
  local totalWidth = self._width - BUTTON_MARGIN * 2 - BUTTON_GAP * (cols - 1)
  local each = math.max(1, math.floor(totalWidth / cols))
  local topY = self._height - BUTTON_MARGIN - (rows * rowHeight + (rows - 1) * BUTTON_GAP)
  for index, id in ipairs(actions) do
    local col = (index - 1) % cols
    local row = math.floor((index - 1) / cols)
    local width = each
    if rows == 1 and col == cols - 1 then
      width = self._width - BUTTON_MARGIN - (BUTTON_MARGIN + col * (each + BUTTON_GAP))
    end
    targets[id] = {
      x = BUTTON_MARGIN + col * (each + BUTTON_GAP),
      y = topY + row * (rowHeight + BUTTON_GAP),
      width = math.max(1, width),
      height = rowHeight,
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
  -- The attempted/acknowledged identity covers diagnostics too: a
  -- history-gap or freshness transition with no new steps is still a new
  -- observation the session must adopt. Transport pending state is NOT
  -- part of the identity: reconciling a published observation never
  -- starts another batch, so pending transitions alone change nothing.
  return table.concat({
    tostring(shaped.status),
    tostring(shaped.streamId),
    tostring(shaped.total),
    tostring(shaped.sampledAt),
    tostring(shaped.historyGap),
    tostring(shaped.generation),
    tostring(shaped.complete),
  }, "|")
end

-- Reconciles the newest source observation into the session. The
-- acknowledged key advances only on a successful adoption: a failed
-- write keeps the observation unacknowledged and retries it on a bounded
-- tick cadence (never every frame) until the same sample lands exactly
-- once, instead of being silently abandoned until the source changes.
function PokewalkerScreen:_refreshSession()
  if self._disposed or self._closed then
    return
  end
  local key = self:_sourceKey()
  if key == nil or key == self._acknowledgedSourceKey then
    return
  end
  if key == self._attemptedSourceKey and self._tick < self._refreshRetryTick then
    return
  end
  self._attemptedSourceKey = key
  local ok, outcome = pcall(function()
    return self._session:refresh()
  end)
  if ok and type(outcome) == "table" and outcome.ok ~= false then
    self._acknowledgedSourceKey = key
    self._attemptedSourceKey = nil
    if type(self._error) == "string" and self._error:find("Could not save companion progress", 1, true) == 1 then
      self._error = nil
    end
    return
  end
  self._refreshRetryTick = self._tick + 120
  local reason = ok and type(outcome) == "table" and outcome.reason or tostring(outcome)
  self._error = "Could not save companion progress: " .. tostring(reason)
end

---@param view PokewalkerView
---@param box integer
---@param slot integer
---@return table<string, unknown>? the occupant summary at a box slot
function PokewalkerScreen:_occupant(view, box, slot)
  if box == PARTY_PAGE and type(view.party) == "table" then
    local partyOccupant = view.party[slot + 1]
    if type(partyOccupant) == "table" then
      return partyOccupant
    end
    return nil
  end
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
  local count = 18
  if type(view.boxes) == "table" and #view.boxes > 0 then
    count = #view.boxes
  end
  if type(view.party) == "table" then
    count = count + 1
  end
  return count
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

-- Decoded icon frames for one selector plus their content discriminator,
-- decoded at most once per selector for this screen's lifetime (only
-- successful decodes are cached; a missing page retries next demand):
-- demand runs inside preparation on every tick, and re-reading the icon
-- page bytes per call would defeat the preparation budget entirely.
---@param selector string
---@return PokewalkerVisualSource? icon source
---@return string content discriminator over the decoded frame bytes
function PokewalkerScreen:_iconSource(selector)
  local cached = self._iconCache[selector]
  if cached ~= nil then
    return cached.source, cached.hash
  end
  local source, hash = nil, ""
  local provider = self._iconProvider
  if provider ~= nil and type(provider.decodedFrames) == "function" then
    local ok, decoded = pcall(function()
      return provider:decodedFrames(selector)
    end)
    if ok and type(decoded) == "table" and type(decoded.frames) == "table" then
      local parts = {}
      local pixelFrames = {}
      local allPixels = true
      for _, frame in ipairs(decoded.frames) do
        if type(frame) == "table" and type(frame.pixels) == "string" then
          parts[#parts + 1] = contentHash(frame.pixels)
          pixelFrames[#pixelFrames + 1] = frame.pixels
        else
          allPixels = false
          parts[#parts + 1] = "path:" .. tostring(type(frame) == "table" and frame.image or "?")
        end
      end
      source = decoded --[[@as PokewalkerVisualSource]]
      -- Pixel frames hash through the canonical MonCache appearance
      -- hash (the same representation the producer stamps as the
      -- retail baseline), so effective and baseline compare directly.
      hash = allPixels and MonCache.iconAppearanceHash(pixelFrames) or contentHash(table.concat(parts, "|"))
    end
  end
  -- Only a successful decode is cached: a not-yet-arrived page (nil
  -- source) stays pending and retries on the next demand, so the same
  -- open screen renders the icon once its page publishes instead of
  -- memoizing the miss for its whole lifetime.
  if source ~= nil then
    self._iconCache[selector] = { source = source, hash = hash }
  end
  return source, hash
end

-- The one effective-appearance resolution for a canonical icon
-- selector: an authored override record wins outright; otherwise the
-- retail walker sprite stands only when the effective icon still
-- hashes to the producer baseline stamped beside it, and any other
-- case converts the effective icon. Unknown compatibility is
-- conservative (retail is never assumed original without a baseline
-- or an arrived effective page).
---@param selector string canonical icon selector
---@param identity string demand identity for the selector
---@return PokewalkerAppearance
function PokewalkerScreen:_appearanceFor(selector, identity)
  local retailEntry = self._retailBySelector[selector]
  if type(retailEntry) == "table" and retailEntry.override == true then
    -- One lookup serves the declared record: prepared, it is the
    -- override; unprepared (malformed frames), the raw record rides
    -- along so the visuals owner retains the rejection diagnostic.
    -- It is never also a separate retail candidate -- the same paths
    -- are not an independent fallback. When it fails, the effective
    -- icon conversion is the fallback.
    local override, overrideHash = self:_retailSource(selector)
    local icon, iconHash = self:_iconSource(selector)
    return {
      identity = identity,
      fingerprint = selector .. "|override:" .. overrideHash .. "|icon:" .. iconHash,
      originalAppearance = false,
      override = (override ~= nil and override or retailEntry) --[[@as PokewalkerVisualSource?]],
      icon = icon,
    }
  end
  local retail, retailHash = self:_retailSource(selector)
  local expectedFingerprint = type(retailEntry) == "table" and retailEntry.iconFingerprint or nil
  local icon, iconHash = nil, ""
  if retail == nil or type(expectedFingerprint) ~= "string" or expectedFingerprint ~= "" then
    icon, iconHash = self:_iconSource(selector)
  end
  local original = false
  if retail ~= nil and type(expectedFingerprint) == "string" and expectedFingerprint ~= "" then
    original = icon ~= nil and iconHash == expectedFingerprint
  end
  return {
    identity = identity,
    fingerprint = selector .. "|" .. retailHash .. "|" .. iconHash,
    originalAppearance = original,
    retail = retail ~= nil and retail --[[@as PokewalkerVisualSource]] or nil,
    icon = icon,
  }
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
    appearance = self:_appearanceFor(selector, identity)
  end
  return { courseId = courseId, appearance = appearance }
end

-- The visible icon selector set for the current phase: every occupied
-- slot of the selected box in the box phase, the selected occupant in
-- the course phases, and the away companion whenever one is out.
-- Recomputed from the view on every preparation pass so a box change
-- with the same selected species still demands its own grid.
---@param view PokewalkerView
---@return string[] selectors
function PokewalkerScreen:_visibleIconSelectors(view)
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
  if self._phase == "box" then
    for slot = 0, SLOT_COUNT - 1 do
      local occupant = self:_occupant(view, self._selectedBox, slot)
      if occupant ~= nil then
        demandSelector(occupant.species, occupant.form, occupant.isEgg)
      end
    end
  elseif self._phase == "course" or self._phase == "confirm_depart" then
    local occupant = self:_occupant(view, self._selectedBox, self._selectedSlot)
    if occupant ~= nil then
      demandSelector(occupant.species, occupant.form, occupant.isEgg)
    end
  end
  if view.active ~= nil and type(view.active.mon) == "table" then
    demandSelector(view.active.mon.species, view.active.mon.form, view.active.mon.isEgg)
  end
  -- The fixed encounter trio's pages prepare alongside the
  -- companion's while a stroll is away, so a Radar entry can
  -- resolve every battle frame through the effective icon chain.
  if view.active ~= nil and type(view.active.encounters) == "table" then
    for _, record in ipairs(view.active.encounters) do
      if type(record) == "table" then
        demandSelector(record.species, record.form, false)
      end
    end
  end
  return selectors
end

-- Advances the shared icon provider over the visible selector set.
-- This readiness is independent of the walker scene/sprite demand:
-- prepareKeys polls and adopts pending pages, so it must run on every
-- pass until the provider itself reports this exact set adopted,
-- even when the walker visual key already committed. Slot icons stay
-- best-effort and never gate the companion's own readiness or recall.
---@param view PokewalkerView
function PokewalkerScreen:_prepareIconDemand(view)
  local provider = self._iconProvider
  if provider == nil or type(provider.prepareKeys) ~= "function" then
    return
  end
  local selectors = self:_visibleIconSelectors(view)
  if #selectors == 0 then
    self._iconAdoptedKey = nil
    self._iconPreparedKey = ""
    return
  end
  local wantedKey = table.concat(selectors, ",")
  local canProbe = type(provider.isPrepared) == "function"
  local function probeAll()
    for _, selector in ipairs(selectors) do
      local okPrepared, prepared = pcall(function()
        return provider:isPrepared(selector)
      end)
      if not okPrepared or prepared ~= true then
        return false
      end
    end
    return true
  end
  if canProbe and wantedKey == self._iconAdoptedKey and probeAll() then
    return
  end
  pcall(function()
    return provider:prepareKeys(selectors)
  end)
  -- Quads are realized here, in preparation, never during paint: a
  -- prepared selector's quad is cached by the provider from now on.
  if canProbe and type(provider.quadFor) == "function" then
    for _, selector in ipairs(selectors) do
      local okPrepared, prepared = pcall(function()
        return provider:isPrepared(selector)
      end)
      if okPrepared and prepared == true then
        pcall(function()
          return provider:quadFor(selector)
        end)
      end
    end
  end
  if canProbe then
    local parts = {}
    for _, selector in ipairs(selectors) do
      local okPrepared, prepared = pcall(function()
        return provider:isPrepared(selector)
      end)
      parts[#parts + 1] = selector .. "=" .. tostring(okPrepared and prepared == true)
    end
    self._iconPreparedKey = table.concat(parts, ",")
    self._iconAdoptedKey = probeAll() and wantedKey or nil
  else
    self._iconPreparedKey = wantedKey
    self._iconAdoptedKey = nil
  end
end

-- Adopts walker icon records that arrived after this screen opened
-- (a recovery-only opening composed before the catalog landed). One
-- revision bump invalidates the walker demand exactly like a catalog
-- change at open; effective decoded icons are unaffected and stay
-- cached.
---@param walkerIcons PokewalkerWalkerIcon[]
function PokewalkerScreen:setWalkerIcons(walkerIcons)
  assert(type(walkerIcons) == "table", "adopting walker icons requires the catalog records")
  local bySelector = {}
  for _, entry in ipairs(walkerIcons) do
    if type(entry) == "table" and type(entry.selector) == "string" and entry.selector ~= "" then
      bySelector[entry.selector] = entry
    end
  end
  self._retailBySelector = bySelector
  self._walkerCatalogRevision = self._walkerCatalogRevision + 1
  self._demandKey = nil
  self._fallbackDemandKey = nil
  self._fallbackRetryTick = 0
end

-- Adopts the LCD art and scores when they arrive after this screen
-- opened (the same late-catalog path as the walker icons): the next
-- preparation can then start paid activities until now refused.
---@param lcd table<string, unknown>
---@param scores table<integer, table<string, unknown>>
---@param catalog table<string, unknown>?
function PokewalkerScreen:setLcdCatalog(lcd, scores, catalog)
  assert(type(lcd) == "table", "adopting LCD art requires the catalog family")
  assert(type(scores) == "table", "adopting LCD art requires the score catalog")
  self._lcd = lcd
  self._scores = scores
  self._catalog = catalog
  self._lcdCompositor = nil
  self._lcdCatalogRevision = self._lcdCatalogRevision + 1
  -- Catalog arrival is its own invalidation dimension: pending
  -- catalog-dependent session work (a deferred unlock) must not
  -- wait for the next step observation, so the acknowledged source
  -- key no longer suppresses reconciliation.
  self._acknowledgedSourceKey = nil
  self._attemptedSourceKey = nil
  self._refreshRetryTick = 0
end

-- Applies the explicit no-score setting to the open attempt (and to
-- attempts opened later): while set, no score loads and the
-- activity runs the main-task cadence, exactly as the device's
-- sound-off mode behaves.
---@param muted boolean
function PokewalkerScreen:setAudioMuted(muted)
  self._audioMuted = muted == true
  if self._activity ~= nil then
    self._activity:setMuted(self._audioMuted)
  end
end

---@return PokewalkerLcd?
function PokewalkerScreen:_lcdCompositorInstance()
  if self._lcd == nil then
    return nil
  end
  if self._lcdCompositor == nil then
    local ok, compositor = pcall(PokewalkerLcd.new, self._lcd)
    if not ok then
      return nil
    end
    self._lcdCompositor = compositor --[[@as PokewalkerLcd]]
  end
  return self._lcdCompositor
end

---@param key string?
---@return string localized item name (the semantic key when no catalog resolves it)
function PokewalkerScreen:_itemName(key)
  if type(key) ~= "string" then
    return ""
  end
  local names = self._names
  if names ~= nil and type(names.itemCatalog) == "table" then
    local ok, name = pcall(function()
      local definition = names.itemCatalog:item(key)
      return type(definition) == "table" and type(definition.name) == "string" and definition.name or nil
    end)
    if ok and type(name) == "string" and name ~= "" then
      return name
    end
  end
  return key
end

---@param record { species: string?, form: integer? }?
---@return string localized species name (the semantic key when unresolvable)
function PokewalkerScreen:_speciesName(record)
  if type(record) ~= "table" or type(record.species) ~= "string" then
    return ""
  end
  local names = self._names
  if names ~= nil and type(names.monCatalog) == "table" then
    local ok, name = pcall(function()
      local definition = names.monCatalog:species(record.species)
      return type(definition) == "table" and type(definition.name) == "string" and definition.name or nil
    end)
    if ok and type(name) == "string" and name ~= "" then
      return name
    end
  end
  return record.species
end

-- The held companion's display name: its nickname when it has one
-- (the stroll name strip prints the nickname), else its species name.
---@param record { species: string?, form: integer?, nickname: string? }?
---@return string localized display name (the semantic key when unresolvable)
function PokewalkerScreen:_companionName(record)
  if type(record) == "table" and type(record.nickname) == "string" and record.nickname ~= "" then
    return record.nickname
  end
  return self:_speciesName(record)
end

-- Detached native rasters for one activity, prepared once before any
-- fee. Only the finite resources the selected attempt can actually
-- draw are prepared: Dowsing gets the motif, every course row's
-- offered item strip, and the item slot strips; Radar gets the
-- companion/encounter frames and name strips plus the catch slot
-- strips; a resumed result gets the strips its saved kind draws.
-- A resumed pending result prepares from the saved record, never a
-- reroll.
---@param view PokewalkerView
---@param pending table<string, unknown>?
---@param need string? "dowsing"|"radar"|"item"|"catch" (defaults from pending, else dowsing)
---@return table<string, unknown>? visuals
---@return string? failure
function PokewalkerScreen:_prepareActivityVisuals(view, pending, need)
  local compositor = self:_lcdCompositorInstance()
  if compositor == nil or view.active == nil then
    return nil, "walker LCD art is unavailable"
  end
  if need == nil then
    need = pending ~= nil and tostring(pending.kind) or "dowsing"
  end
  local active = view.active
  assert(active ~= nil, "activity visuals prepare over an active stroll")
  local allBorders = PokewalkerLcd.BORDER_TOP
    + PokewalkerLcd.BORDER_BOTTOM
    + PokewalkerLcd.BORDER_LEFT
    + PokewalkerLcd.BORDER_RIGHT
  local foundBorders = PokewalkerLcd.BORDER_TOP + PokewalkerLcd.BORDER_LEFT + PokewalkerLcd.BORDER_RIGHT
  local catchBorders = PokewalkerLcd.BORDER_TOP + PokewalkerLcd.BORDER_BOTTOM + PokewalkerLcd.BORDER_LEFT
  local function blankStrip(width, borders)
    return compositor:strip("", width, borders)
  end
  local motif = nil
  if need == "dowsing" or need == "item" then
    if self._visuals ~= nil and type(self._visuals.lcdMotif) == "function" then
      local ok, prepared = pcall(function()
        return self._visuals:lcdMotif(active.courseId)
      end)
      if ok then
        motif = prepared
      end
    end
    if motif == nil then
      motif = PokewalkerVisuals.lcdMotifFrom(self._cacheFs, view.courses, active.courseId)
    end
    if motif == nil then
      return nil, "the course motif is unavailable"
    end
  end
  local itemStrip, catchStrip
  local itemStrips, catchStrips = {}, {}
  if pending ~= nil then
    if pending.kind == "catch" then
      catchStrip = compositor:strip(self:_speciesName(pending.catchDescriptor), 80, foundBorders)
    else
      itemStrip = compositor:strip(self:_itemName(pending.itemKey), 96, foundBorders)
    end
  elseif need == "dowsing" then
    local course = view.courses[active.courseId]
    if type(course) == "table" and type(course.items) == "table" then
      for index = 1, 10 do
        local row = course.items[index]
        itemStrips[index] = compositor:strip(self:_itemName(type(row) == "table" and row.item or nil), 96, foundBorders)
      end
    end
    itemStrip = itemStrips[1] or blankStrip(96, foundBorders)
  elseif need == "radar" then
    local encounters = type(active.encounters) == "table" and active.encounters or nil
    for index = 1, 3 do
      catchStrips[index] =
        compositor:strip(self:_speciesName(encounters ~= nil and encounters[index] or nil), 80, foundBorders)
    end
    catchStrip = catchStrips[1] or blankStrip(80, foundBorders)
  end
  local slotStrips, catchSlotStrips = nil, nil
  if need == "dowsing" or need == "item" then
    slotStrips = {}
    for index = 1, 3 do
      slotStrips[index] = compositor:strip(self:_itemName(active.items[index]), 96, allBorders)
    end
  end
  if need == "radar" or need == "catch" then
    catchSlotStrips = {}
    for index = 1, 3 do
      catchSlotStrips[index] = compositor:strip(self:_speciesName(active.catches[index]), 80, catchBorders)
    end
  end
  self._activityItemStrips = itemStrips
  self._activityCatchStrips = catchStrips
  local companionStrip, encounterStrips, sprites = nil, nil, nil
  if need == "radar" then
    -- Radar/battle sprite and name preparation rides the same pass
    -- (before any fee): the companion frames and held-name strip plus
    -- every fixed encounter's frames and name strip, each borders
    -- TOP|LEFT at 80x16. Fields stay absent when no effective frame
    -- resolves; Radar entry gates on their completeness.
    local nameBorders = PokewalkerLcd.BORDER_TOP + PokewalkerLcd.BORDER_LEFT
    companionStrip = compositor:strip(self:_companionName(active.mon), 80, nameBorders)
    encounterStrips = {}
    local encounterRows = type(active.encounters) == "table" and active.encounters or nil
    for index = 1, 3 do
      encounterStrips[index] =
        compositor:strip(self:_speciesName(encounterRows ~= nil and encounterRows[index] or nil), 80, nameBorders)
    end
    sprites = self:_prepareActivitySprites(view)
  end
  return {
    motif = motif,
    itemStrip = itemStrip,
    catchStrip = catchStrip,
    slotStrips = slotStrips,
    catchSlotStrips = catchSlotStrips,
    companionFrames = sprites ~= nil and sprites.companionFrames or nil,
    encounterFrames = sprites ~= nil and sprites.encounterFrames or nil,
    companionStrip = companionStrip,
    encounterStrips = encounterStrips,
  }
end

---@return PokewalkerScore, table<string, unknown>?
function PokewalkerScreen:_newActivityScore()
  local output = nil
  local host = self._audioHost
  if host == nil and type(_G.love) == "table" and type(_G.love.audio) == "table" and type(_G.love.sound) == "table" then
    host = { audio = _G.love.audio, sound = _G.love.sound }
  end
  if host ~= nil then
    output = PokewalkerScore.synthesizeOutput(host)
  end
  local score = PokewalkerScore.new({ scores = self._scores, output = output, muted = self._audioMuted })
  return score, output
end

-- The one bounded activity layout, derived from the same region
-- map the menu plan publishes: the host action grid owns the bottom
-- rows, message/error diagnostics own the lines directly above it,
-- and everything the activity paints (the LCD, the three accessory
-- buttons, the abandon question or the save-error line) shares the
-- content region above those, stacked bottom-up so no region can
-- overlap at any host size. Paint, the published targets, and
-- pointer routing all read this one calculation.
---@return { rect: { x: number, y: number, width: number, height: number }, buttons: { x: number, y: number, width: number, height: number }[], modalTop: number, lineH: number, contentBottom: number, actionsTop: number }
function PokewalkerScreen:_activityLayout()
  local width, height = self._width, self._height
  local sy = height / 192
  local actionCount = self._phase == "confirm_abandon" and 2 or 1
  local _, rows, rowHeight = actionGridLayout(width, actionCount)
  local actionsTop = height - BUTTON_MARGIN - (rows * rowHeight + (rows - 1) * BUTTON_GAP)
  local diagLineH = 18 * sy
  local diagLines = (type(self._message) == "string" and 1 or 0) + (type(self._error) == "string" and 1 or 0)
  local diagTop = actionsTop - 6 - diagLines * diagLineH
  local contentBottom = diagLines > 0 and (diagTop - 6) or (actionsTop - 6)
  local extraLines = 0
  if self._phase == "confirm_abandon" then
    extraLines = 2
  elseif self._activity ~= nil and self._activity:status().error ~= nil then
    extraLines = 1
  end
  local lineH = 18 * sy
  local buttonH = 26
  local modalTop = contentBottom - extraLines * lineH
  local buttonsY = modalTop - (extraLines > 0 and 4 or 0) - buttonH
  local lcdBottom = buttonsY - 6
  local margin = 8
  local availW = math.max(96, width - margin * 2)
  local availH = math.max(16, lcdBottom - margin)
  local scale = math.floor(math.min(availW / 96, availH / 64))
  local lcdW, lcdH
  if scale >= 1 then
    lcdW, lcdH = 96 * scale, 64 * scale
  else
    lcdW, lcdH = availW, math.floor(availW * 2 / 3)
    if lcdH > availH then
      lcdH = availH
      lcdW = math.floor(lcdH * 3 / 2)
    end
  end
  local rect = {
    x = math.floor((width - lcdW) / 2),
    y = margin,
    width = lcdW,
    height = lcdH,
  }
  local gap = 4
  local each = math.floor((rect.width - gap * 2) / 3)
  local buttons = {}
  for index = 1, 3 do
    buttons[index] = {
      x = rect.x + (index - 1) * (each + gap),
      y = buttonsY,
      width = each,
      height = buttonH,
    }
  end
  buttons[3].width = rect.width - (buttons[3].x - rect.x)
  return {
    rect = rect,
    buttons = buttons,
    modalTop = modalTop,
    lineH = lineH,
    contentBottom = contentBottom,
    actionsTop = actionsTop,
  }
end

---@return { x: number, y: number, width: number, height: number }
function PokewalkerScreen:_activityRect()
  return self:_activityLayout().rect
end

---@return { x: number, y: number, width: number, height: number }[]
function PokewalkerScreen:_activityButtonRects()
  return self:_activityLayout().buttons
end

-- The host graphics namespace for the presented LCD, borrowed at
-- composition or adopted with presentation resources.
---@return table<string, unknown>?
function PokewalkerScreen:_lcdGraphics()
  local graphics = self._graphics
  if graphics == nil and type(_G.love) == "table" and type(_G.love.graphics) == "table" then
    graphics = _G.love.graphics
  end
  return graphics
end

-- Stages the one bounded reusable presentation image and its
-- backing pixel buffer. Admission calls this before any fee on a
-- graphics-capable host (a pool adopted): allocation failure there
-- refuses the attempt with the balance untouched. With no pool
-- adopted the host is the explicit headless capability (semantic
-- tests, no GPU) and staging is a no-op success; a production
-- graphics failure is never reclassified as headless.
---@return boolean staged
---@return string? failure
function PokewalkerScreen:_stageLcdImage()
  if self._lcdImage ~= nil and self._lcdImageData ~= nil then
    return true
  end
  if self._imagePool == nil then
    return true
  end
  local graphics = self:_lcdGraphics()
  if graphics == nil or type(graphics.newImage) ~= "function" then
    return false, "the walker display is unavailable"
  end
  -- Realize through the same backend chain as the companion visuals:
  -- not every host graphics namespace carries newImageData, but the
  -- image namespace always can build the CPU frame.
  local data = nil
  if type(graphics.newImageData) == "function" then
    local okData, created = pcall(graphics.newImageData, 96, 64, "rgba8")
    if okData then
      data = created
    end
  end
  if
    data == nil
    and type(_G.love) == "table"
    and type(_G.love.image) == "table"
    and type(_G.love.image.newImageData) == "function"
  then
    local okData, created = pcall(_G.love.image.newImageData, 96, 64, "rgba8")
    if okData then
      data = created
    end
  end
  if data == nil or type(data.setPixel) ~= "function" then
    return false, "the walker display is unavailable"
  end
  local okImage, image = pcall(graphics.newImage, data)
  if not okImage or (type(image) ~= "table" and type(image) ~= "userdata") then
    if type(data.release) == "function" then
      pcall(function()
        data:release()
      end)
    end
    return false, "the walker display is unavailable"
  end
  -- The presented image must also accept later uploads and the
  -- nearest filter the exact-grayscale LCD relies on: an image that
  -- cannot be updated is not staged at all, so the fee never commits
  -- against an admission that only fails at the first frame.
  local function releaseStaged()
    if type(image.release) == "function" then
      pcall(function()
        image:release()
      end)
    end
    if type(data.release) == "function" then
      pcall(function()
        data:release()
      end)
    end
  end
  if type(image.replacePixels) ~= "function" then
    releaseStaged()
    return false, "the walker display is unavailable"
  end
  if type(image.setFilter) == "function" then
    local okFilter = pcall(function()
      image:setFilter("nearest", "nearest")
    end)
    if not okFilter then
      releaseStaged()
      return false, "the walker display is unavailable"
    end
  end
  self._lcdImage = image
  self._lcdImageData = data
  self._lcdImageFrame = nil
  return true
end

-- Releases the staged presentation image and buffer exactly once.
function PokewalkerScreen:_releaseLcdImage()
  if self._lcdImage ~= nil and type(self._lcdImage.release) == "function" then
    pcall(function()
      self._lcdImage:release()
    end)
  end
  if self._lcdImageData ~= nil and type(self._lcdImageData.release) == "function" then
    pcall(function()
      self._lcdImageData:release()
    end)
  end
  self._lcdImage = nil
  self._lcdImageData = nil
  self._lcdImageFrame = nil
  self._displaySuspended = false
end

-- The one effective activity hold, owned here instead of by several
-- independently toggled flags: a display-upload suspension or the
-- host abandon modal freezes logical time, rejects accessory edges,
-- and holds score output as a single boundary. Entering the hold
-- discards every pending edge (nothing typed blind against a held
-- display may replay on release); leaving it resumes the score from
-- the held timeline position. Host cancel/recovery controls stay
-- live in both states.
---@return boolean
function PokewalkerScreen:_activityHeld()
  return self._activity ~= nil and (self._displaySuspended or self._phase == "confirm_abandon")
end

function PokewalkerScreen:_applyActivityHold()
  local held = self:_activityHeld()
  if held == self._holdApplied then
    return
  end
  self._holdApplied = held
  if held then
    self._edgeQueue = {}
    self._edgeBatch = nil
  end
  if self._activity ~= nil then
    self._activity:setOutputHeld(held)
  end
end

-- Uploads the logical frame into the staged reusable image when
-- (and only when) the published frame changed. Runs in update,
-- never in paint. Returns false when a graphics-capable host cannot
-- realize the frame (the caller then suspends the attempt instead
-- of publishing a stale or invisible game); the explicit headless
-- capability (no pool adopted) always succeeds on the CPU frame.
---@param frame string
---@return boolean uploaded
function PokewalkerScreen:_uploadLcdFrame(frame)
  if frame == self._lcdImageFrame and self._lcdImage ~= nil then
    return true
  end
  if self._imagePool == nil and self._lcdImage == nil then
    self._lcdImageFrame = frame
    return true
  end
  local image, data = self._lcdImage, self._lcdImageData
  if image == nil or data == nil or type(data.setPixel) ~= "function" or type(image.replacePixels) ~= "function" then
    return false
  end
  local shades = { 255, 190, 118, 36 }
  local ok = pcall(function()
    for y = 0, 63 do
      local rowBase = y * 96
      for x = 0, 95 do
        local shade = shades[string.byte(frame, rowBase + x + 1) + 1] / 255
        data:setPixel(x, y, shade, shade, shade, 1)
      end
    end
    image:replacePixels(data)
  end)
  if not ok then
    return false
  end
  self._lcdImageFrame = frame
  return true
end

---@param visuals table<string, unknown>
---@return fun(id: integer, operation: table<string, unknown>): table<string, unknown>
function PokewalkerScreen:_activityApply(visuals)
  local function applyActivity(id, operation)
    local outcome = self._session:applyActivity(id, operation, self._session:view().revision)
    if outcome.ok == true and operation.kind == "offer_item" and type(operation.index) == "number" then
      local strips = self._activityItemStrips
      if strips ~= nil and type(strips[operation.index]) == "table" then
        visuals.itemStrip = strips[operation.index]
      end
    end
    if outcome.ok == true and operation.kind == "offer_catch" and type(operation.index) == "number" then
      local strips = self._activityCatchStrips
      if strips ~= nil and type(strips[operation.index]) == "table" then
        visuals.catchStrip = strips[operation.index]
      end
    end
    return outcome
  end
  return applyActivity
end

-- Companion and encounter sprite frames prepared through the
-- existing effective selection for the next activity. A missing
-- effective page leaves the field absent: the caller gates Radar
-- entry on completeness before any fee, while Dowsing names and
-- the motif stay unblocked.
---@param view PokewalkerView
---@return table<string, unknown>?
function PokewalkerScreen:_prepareActivitySprites(view)
  if view.active == nil then
    return nil
  end
  local sprites = {}
  -- Frame decode is pure CPU work over the generated view: the
  -- prepared visuals instance when one exists, otherwise the
  -- pool-free static entry over the same view (a companion child
  -- whose presentation pool has not been adopted yet).
  local function framesFor(appearance)
    if self._visuals ~= nil and type(self._visuals.lcdFramesFor) == "function" then
      return self._visuals:lcdFramesFor(appearance)
    end
    return PokewalkerVisuals.lcdFramesFrom(self._cacheFs, appearance)
  end
  -- The one effective-appearance chain governs admission: a pending
  -- or missing effective page is pending readiness, never proof the
  -- retail fingerprint matches, so no retail fallback may stand in
  -- for an icon that has not landed yet.
  local demand = self:_demand(view)
  local okCompanion, companion = pcall(function()
    return framesFor(demand.appearance)
  end)
  if okCompanion and type(companion) == "table" then
    sprites.companionFrames = companion
  end
  local encounters = type(view.active.encounters) == "table" and view.active.encounters or nil
  if encounters ~= nil then
    local encounterFrames = {}
    for index = 1, 3 do
      local record = encounters[index]
      if type(record) == "table" and type(record.species) == "string" then
        local selector = MonCache.iconSelector(record.species, nonnegativeInteger(record.form) or 0, false)
        local appearance = self:_appearanceFor(selector, selector)
        local okFrames, frames = pcall(function()
          return framesFor(appearance)
        end)
        if okFrames and type(frames) == "table" then
          encounterFrames[index] = frames
        end
      end
    end
    if next(encounterFrames) ~= nil then
      sprites.encounterFrames = encounterFrames
    end
  end
  if next(sprites) ~= nil then
    return sprites
  end
  return nil
end

---@param view PokewalkerView
---@param visuals table<string, unknown>
---@param descriptor table<string, unknown>?
---@param pending table<string, unknown>?
---@param activityId integer?
---@param seed integer?
function PokewalkerScreen:_openActivity(view, visuals, descriptor, pending, activityId, seed)
  local score, output = self:_newActivityScore()
  local active = view.active
  assert(active ~= nil, "an activity opens over an active stroll")
  local catalog = self._catalog
  if catalog == nil then
    catalog = { lcd = self._lcd, courses = view.courses }
  end
  local controller = PokewalkerActivity.new({
    descriptor = descriptor,
    pending = pending,
    activityId = activityId,
    seed = seed,
    catalog = catalog,
    visuals = visuals,
    score = score,
    items = active.items,
    catches = active.catches,
    apply = self:_activityApply(visuals),
  })
  self._activity = controller
  self._activityScore = score
  self._activityOutput = output
  self._activityId = activityId or (descriptor ~= nil and descriptor.id or nil) --[[@as integer?]]
  -- Admission is the host's Timer B1 / RTC epoch for this attempt;
  -- both phases then run free for the attempt's whole lifetime.
  self._pollAcc = 0
  self._refreshAcc = 0
  self._refreshPending = false
  self._activityRetryTick = 0
  self._watchNum = 0
  self._edgeQueue = {}
  self._edgeBatch = nil
  self._phase = "dowsing"
  self._error = nil
  self._displaySuspended = false
  self._holdApplied = false
  if not self:_uploadLcdFrame(controller:frame()) then
    -- Admission staged the image successfully, so this is a
    -- post-admission device failure: the unified hold freezes
    -- input, timing, and score output together until the upload
    -- lands; nothing stale is presented as live.
    self._displaySuspended = true
    self._suspendRetryTick = self._tick + SUSPEND_RETRY_TICKS
    self._error = "The walker display is unavailable"
  end
  self:_applyActivityHold()
  self:_publish()
end

---@param abandon boolean abandon an unfinished attempt before release
function PokewalkerScreen:_discardActivity(abandon)
  if self._activity ~= nil and abandon and self._activityId ~= nil then
    local okView, view = pcall(function()
      return self:_view()
    end)
    if
      okView
      and type(view) == "table"
      and view.active ~= nil
      and view.active.pendingReward == nil
      and self._activity:status().completed ~= true
    then
      pcall(function()
        return self._session:applyActivity(self._activityId, { kind = "abandon" }, view.revision)
      end)
    end
  end
  if self._activity ~= nil then
    local controller = self._activity
    assert(controller ~= nil, "discarding an open activity names its controller")
    self._activity = nil
    pcall(function()
      controller:close()
    end)
  end
  self._activityScore = nil
  self._activityId = nil
  if self._activityOutput ~= nil and type(self._activityOutput.release) == "function" then
    pcall(function()
      self._activityOutput.release()
    end)
  end
  self._activityOutput = nil
  self:_releaseLcdImage()
  self._holdApplied = false
  self._activityItemStrips = nil
  self._activityCatchStrips = nil
  self._edgeQueue = {}
  self._edgeBatch = nil
  self._pollAcc = 0
  self._refreshAcc = 0
  self._refreshPending = false
  self._activityRetryTick = 0
  self._watchNum = 0
end

-- One fixed tick of logical accessory time, processed in
-- chronological watch-tick order under the firmware's two tasks.
-- Timer B1 and the RTC quarter run free for the whole attempt:
-- their phases are never restarted by a score starting or ending.
-- With no score selected the main task polls on Timer B1
-- boundaries (every 2048 ticks). While a score is active the beep
-- task polls on each Timer W compare-A boundary whose GRA is
-- non-zero; a zero-compare rest never sleeps the firmware
-- foreground, so the host polls it on the Timer B1 cadence instead
-- (a bounded approximation of the spin, never the 1-tick compare
-- rate). The score's own first wake (the retained GRA counting out
-- after a load) is a compare boundary like any other. Explicit
-- mute selects no score, so it always runs the main task. At every
-- wake the poll runs first (one accessory PRNG draw in the source,
-- except a frozen refusal boundary, which draws nothing), then a
-- pending quarter-second refresh is consumed once, however many
-- quarters coalesced while waiting. The published LCD frame changes
-- only at a refresh, and the host uploads only that published
-- frame, so intervening polls are never visible early.
--
-- A refused durable operation freezes the attempt's game state and
-- PRNG, but its retry cadence is the host's, never the accessory's:
-- frozen polls perform no I/O and dispatch no step until the host
-- retry tick arrives, so a sounding cue cannot amplify whole-record
-- saves at the buzzer interrupt rate. The sounding cue itself is
-- not held: it may finish while the error stands, consuming no new
-- reward RNG and no blind edges. A completed attempt keeps
-- advancing its score until the final cue finishes, then discards.
function PokewalkerScreen:_advanceActivity()
  if self._activity == nil or self._phase ~= "dowsing" then
    return
  end
  local controller = self._activity
  assert(controller ~= nil, "advancing an open activity names its controller")
  if self._displaySuspended then
    if self._tick < self._suspendRetryTick then
      return
    end
    self._suspendRetryTick = self._tick + SUSPEND_RETRY_TICKS
    if not self:_uploadLcdFrame(controller:frame()) then
      return
    end
    self._displaySuspended = false
    self._error = nil
    self:_applyActivityHold()
  end
  self._watchNum = self._watchNum + 32768
  local ticks = math.floor(self._watchNum / 60)
  self._watchNum = self._watchNum % 60
  local function scoreActive()
    local score = self._activityScore
    return score ~= nil and type(score.active) == "function" and score:active() == true
  end
  if controller:status().completed == true then
    -- The reward transaction is already committed; only the final
    -- acknowledgement cue may still be sounding. Let it finish
    -- before the controller (and its output) is discarded.
    if ticks > 0 then
      controller:advance(ticks)
    end
    if not scoreActive() then
      self:_discardActivity(false)
      self._phase = "home"
    end
    return
  end
  local remaining = ticks
  local guard = 0
  while remaining > 0 and self._activity ~= nil do
    guard = guard + 1
    assert(guard <= 4096, "activity time advances in bounded event steps")
    local score = self._activityScore
    local position = nil
    if score ~= nil and type(score.active) == "function" and score:active() == true then
      if type(score.position) == "function" then
        position = score:position()
      end
    end
    -- Wake sources from here: the ever-running Timer B1 boundary
    -- (a poll only when no waking compare is sounding; during a
    -- zero-compare rest it is the host's bounded poll cadence) and
    -- the sounding event's non-zero Timer W compare boundary.
    local b1InTicks = MAIN_POLL_TICKS - self._pollAcc
    local pollInTicks = b1InTicks
    if
      position ~= nil
      and position.foregroundWakes == true
      and type(position.pollInTicks) == "number"
      and position.pollInTicks >= 1
    then
      -- While a non-zero compare sounds, Timer B1's interrupt is
      -- gated off in the beep task: its phase keeps running (so the
      -- main task resumes on it when the score ends) but its
      -- boundary is not a wake.
      pollInTicks = position.pollInTicks
    end
    local refreshInTicks = REFRESH_TICKS - self._refreshAcc
    local stepTicks = math.min(remaining, pollInTicks, refreshInTicks)
    local scoreEndInTicks = nil
    if position ~= nil and type(position.remainingTicks) == "number" and position.remainingTicks >= 1 then
      scoreEndInTicks = position.remainingTicks
      stepTicks = math.min(stepTicks, scoreEndInTicks)
    end
    if stepTicks <= 0 then
      stepTicks = remaining
    end
    local hitPoll = stepTicks == pollInTicks
    controller:advance(stepTicks)
    -- Both hardware phases advance with elapsed time, wrap at their
    -- own boundaries, and survive every score transition. A
    -- quarter boundary posts the one coalesced refresh pending bit
    -- whether or not a wake is due at the same instant.
    self._pollAcc = self._pollAcc + stepTicks
    if self._pollAcc >= MAIN_POLL_TICKS then
      self._pollAcc = self._pollAcc % MAIN_POLL_TICKS
    end
    self._refreshAcc = self._refreshAcc + stepTicks
    if self._refreshAcc >= REFRESH_TICKS then
      self._refreshAcc = self._refreshAcc % REFRESH_TICKS
      self._refreshPending = true
    end
    remaining = remaining - stepTicks
    if hitPoll then
      local payload = table.remove(self._edgeQueue, 1) or {}
      local status
      if controller:status().error ~= nil and self._tick < self._activityRetryTick then
        -- Frozen refusal boundary inside its host retry interval:
        -- no step dispatch, no durable I/O, edges dropped. The
        -- score timeline already advanced above; the cue may
        -- finish while the error stands.
        status = controller:status()
      else
        status = controller:step(payload)
        if self._activity ~= nil and controller:status().error ~= nil then
          self._activityRetryTick = self._tick + ACTIVITY_RETRY_TICKS
        end
      end
      if self._activity == nil then
        return
      end
      if self._refreshPending then
        -- One pending refresh bit: quarters that coalesced during
        -- the wait collapse into this single render.
        self._refreshPending = false
        controller:refresh()
      end
      if status.completed == true then
        if scoreActive() then
          -- Final cue still sounding: the grace branch above owns
          -- the discard on a later tick.
          return
        end
        self:_discardActivity(false)
        self._phase = "home"
        return
      end
    end
  end
  if self._activity == nil then
    return
  end
  if not self:_uploadLcdFrame(controller:frame()) then
    self._displaySuspended = true
    self._suspendRetryTick = self._tick + SUSPEND_RETRY_TICKS
    self._error = "The walker display is unavailable"
    self:_applyActivityHold()
  end
end

function PokewalkerScreen:_beginDowsing()
  local view = self:_view()
  if view.active == nil or view.active.pendingReward ~= nil or view.active.activity ~= nil then
    self._error = "Dowsing is unavailable right now"
    return
  end
  self:_prepareVisuals(nil)
  local visuals, failure = self:_prepareActivityVisuals(view, nil, "dowsing")
  if visuals == nil then
    self._error = "Dowsing art is unavailable" .. (failure ~= nil and (": " .. failure) or "")
    self._phase = "home"
    return
  end
  -- The reusable presentation image stages before the fee commits:
  -- on a graphics-capable host an unrealizable display refuses the
  -- attempt with the balance untouched (headless hosts stage as a
  -- no-op success on the CPU frame).
  local staged, stageFailure = self:_stageLcdImage()
  if not staged then
    self._error = stageFailure or "The walker display is unavailable"
    self._phase = "home"
    return
  end
  local outcome = self._session:beginActivity("dowsing", view.revision)
  if outcome.ok ~= true then
    self:_releaseLcdImage()
    self._error = outcome.reason or "Dowsing refused"
    self._phase = "home"
    return
  end
  local descriptor = outcome.result
  assert(type(descriptor) == "table", "a begun Dowsing attempt returns its descriptor")
  self:_openActivity(type(outcome.view) == "table" and outcome.view or view, visuals, descriptor, nil, nil, nil)
end

-- Radar entry preflights every frame the battle can draw (the
-- companion pair, all three fixed encounters, and their name
-- strips) BEFORE the fee commits, because the encounter is chosen
-- only after entry. An incomplete set refuses without charging.
function PokewalkerScreen:_beginRadar()
  local view = self:_view()
  if view.active == nil or view.active.pendingReward ~= nil or view.active.activity ~= nil then
    self._error = "Radar is unavailable right now"
    return
  end
  self:_prepareVisuals(nil)
  local visuals, failure = self:_prepareActivityVisuals(view, nil, "radar")
  local function framePair(frames)
    return type(frames) == "table" and type(frames[1]) == "table" and type(frames[2]) == "table"
  end
  local ready = visuals ~= nil
    and framePair(visuals.companionFrames)
    and type(visuals.encounterFrames) == "table"
    and type(visuals.companionStrip) == "table"
    and type(visuals.encounterStrips) == "table"
  if ready and visuals ~= nil then
    for index = 1, 3 do
      if not framePair(visuals.encounterFrames[index]) or type(visuals.encounterStrips[index]) ~= "table" then
        ready = false
      end
    end
  end
  if not ready then
    self._error = "Radar art is unavailable" .. (failure ~= nil and (": " .. failure) or "")
    self._phase = "home"
    return
  end
  local staged, stageFailure = self:_stageLcdImage()
  if not staged then
    self._error = stageFailure or "The walker display is unavailable"
    self._phase = "home"
    return
  end
  local outcome = self._session:beginActivity("radar", view.revision)
  if outcome.ok ~= true then
    self:_releaseLcdImage()
    self._error = outcome.reason or "Radar refused"
    self._phase = "home"
    return
  end
  local descriptor = outcome.result
  assert(type(descriptor) == "table", "a begun Radar attempt returns its descriptor")
  assert(visuals ~= nil, "radar visuals passed the preflight gate")
  self:_openActivity(type(outcome.view) == "table" and outcome.view or view, visuals, descriptor, nil, nil, nil)
end

function PokewalkerScreen:_resumePendingReward()
  local view = self:_view()
  local activeRec = view.active
  if activeRec == nil or activeRec.pendingReward == nil then
    self._error = "No pending reward to resume"
    return
  end
  self:_prepareVisuals(nil)
  local pending = activeRec.pendingReward
  assert(pending ~= nil, "resuming a pending reward names the saved result")
  local visuals, failure = self:_prepareActivityVisuals(view, pending)
  if visuals == nil then
    self._error = "Reward art is unavailable" .. (failure ~= nil and (": " .. failure) or "")
    return
  end
  local staged, stageFailure = self:_stageLcdImage()
  if not staged then
    self._error = stageFailure or "The walker display is unavailable"
    return
  end
  local attempt = type(activeRec.activity) == "table" and activeRec.activity or nil
  local activityId = pending.activityId or (attempt ~= nil and attempt.id or nil)
  local seed = attempt ~= nil and attempt.seed or nil
  if activityId == nil or seed == nil then
    self:_releaseLcdImage()
    self._error = "The pending reward is unavailable"
    return
  end
  -- The controller also names the stroll's course, which the saved
  -- pending record itself does not carry; the catch descriptor it
  -- reads is never mutated, so the copy stays shallow.
  local pendingResume = { courseId = activeRec.courseId }
  for key, value in pairs(pending) do
    pendingResume[key] = value
  end
  self:_openActivity(view, visuals, nil, pendingResume, activityId, seed)
end

function PokewalkerScreen:_declinePendingReward()
  local view = self:_view()
  local activeRec = view.active
  if activeRec == nil or activeRec.pendingReward == nil then
    self._error = "No pending reward to decline"
    return
  end
  local attempt = type(activeRec.activity) == "table" and activeRec.activity or nil
  local activityId = activeRec.pendingReward.activityId or (attempt ~= nil and attempt.id or nil)
  if activityId == nil then
    self._error = "The pending reward is unavailable"
    return
  end
  local outcome =
    self._session:applyActivity(activityId, { kind = "resolve_reward", choice = "decline" }, view.revision)
  if outcome.ok == true then
    self._error = nil
    self._message = "Reward declined."
  else
    self._error = outcome.reason or "Declining the reward failed"
  end
end

function PokewalkerScreen:_confirmAbandonActivity()
  if self._activity == nil then
    self._phase = "home"
    return
  end
  if self._activity:status().completed == true then
    -- Already settled: leaving discards the finished controller
    -- without an abandon transaction against the cleared attempt.
    self:_discardActivity(false)
    self._phase = "home"
    self._error = nil
    return
  end
  local view = self:_view()
  if view.active ~= nil and view.active.pendingReward ~= nil then
    -- Leaving with a result pending stores the decision; it never
    -- declines the incoming reward by itself.
    self:_discardActivity(false)
    self._phase = "home"
    self._error = nil
    return
  end
  if self._activityId == nil then
    self:_discardActivity(false)
    self._phase = "home"
    return
  end
  local outcome = self._session:applyActivity(self._activityId, { kind = "abandon" }, view.revision)
  if outcome.ok == true then
    self:_discardActivity(false)
    self._phase = "home"
    self._error = nil
  else
    self._error = outcome.reason or "Abandoning the attempt failed"
  end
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
  local view = self:_view()
  local demand = self:_demand(view)
  -- Catalog identity rides the demand key as revisions, not rebuilt
  -- strings: the session bumps its revision when the semantic course
  -- catalog is adopted, and this screen bumps its own when walker
  -- icon records arrive late. Either invalidates the walker demand
  -- instead of serving the opening placeholder forever.
  local key = demand.appearance.identity
    .. "|"
    .. demand.appearance.fingerprint
    .. "|"
    .. demand.courseId
    .. "|"
    .. tostring(view.catalogRevision)
    .. "|"
    .. tostring(self._walkerCatalogRevision)
  -- Icon-page adoption advances independently of the walker visual
  -- cache: a committed scene/sprite says nothing about box pages
  -- still pending in the shared provider, so the grid demand runs
  -- before any walker-key early return.
  self:_prepareIconDemand(view)
  if self._visuals ~= nil and self._visuals:visual() ~= nil then
    if key == self._demandKey then
      return true
    end
    -- A fallback commitment is not a successful demand: retain the
    -- desired key as pending and re-prepare on a bounded cadence so
    -- art that arrives later is adopted by this same screen.
    if key == self._fallbackDemandKey and self._tick < self._fallbackRetryTick then
      return true
    end
  end
  if self._imagePool == nil then
    return true
  end
  if self._visuals == nil then
    self._visuals = PokewalkerVisuals.new({
      imagePool = self._imagePool,
      graphics = self._graphics --[[@as PokewalkerGraphics?]],
      catalog = { courses = view.courses },
      cacheFs = self._cacheFs,
    })
  else
    self._visuals:setCatalog({ courses = view.courses })
  end
  -- One preparation budget per tick, shared by every pass this tick:
  -- a caller that prepares twice (update + publication) must not
  -- receive a fresh allowance from each call.
  local allowance = type(resources) == "table" and type(resources.allowance) == "table" and resources.allowance or nil
  if allowance == nil then
    if self._preparationTick ~= self._tick then
      self._preparationTick = self._tick
      self._preparationAllowance = { remaining = 64 }
    end
    allowance = self._preparationAllowance
  end
  local outcome = self._visuals:prepare(demand, allowance)
  if outcome.kind == "ready" then
    self._visuals:commit(outcome)
    local committed = self._visuals:visual()
    if committed ~= nil and (committed.sourceKind == "unavailable" or committed.degradedRetry == true) then
      self._demandKey = nil
      self._fallbackDemandKey = key
      self._fallbackRetryTick = self._tick + FALLBACK_RETRY_TICKS
    else
      self._demandKey = key
      self._fallbackDemandKey = nil
    end
    return true
  elseif outcome.kind == "pending" then
    -- Optional art still preparing never gates the essential shell:
    -- present with the last committed visual (or none), retain the
    -- desired demand unsettled, and adopt the finished result on a
    -- later tick once its preparation completes.
    return true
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
  -- Host cancel during a paid attempt never reaches the controller:
  -- it asks first, and backing out of that question returns to the
  -- live attempt untouched.
  if self._phase == "confirm_abandon" then
    self._phase = "dowsing"
    -- A display suspension outlives the modal detour: its diagnosis
    -- returns with the still-held attempt instead of being cleared
    -- by the modal's own error reset.
    self._error = self._displaySuspended and "The walker display is unavailable" or nil
    self:_applyActivityHold()
    return
  end
  if self._phase == "dowsing" then
    if self._activity ~= nil and self._activity:status().completed == true then
      -- The completed-cue grace period is a settled attempt, not an
      -- unfinished one: leaving it never opens the abandon question
      -- or replays an abandon transaction against a cleared attempt.
      self:_discardActivity(false)
      self._phase = "home"
      self._error = nil
      return
    end
    self._phase = "confirm_abandon"
    self._error = nil
    -- Logical time freezes while the modal is open under the same
    -- unified hold as a display suspension (edges discarded, the
    -- looping output note frozen with the timeline).
    self:_applyActivityHold()
    return
  end
  self:_cancelSourceCommit()
  self._pendingCommit = nil
  self._recallRecoveryOffered = false
  self._recallLatchedLastGood = false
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

-- Cancels the borrowed source's scheduled commit cutoff, if any: a
-- confirmation that is backed out, timed out, or disposed must not
-- leave the source retrying behind a dead request.
function PokewalkerScreen:_cancelSourceCommit()
  local source = self._stepSource
  if source ~= nil and type(source.cancelCommitBoundary) == "function" then
    pcall(function()
      return source:cancelCommitBoundary()
    end)
  end
end

---@return table<string, unknown>? the borrowed source's latest snapshot
function PokewalkerScreen:_screenSourceSnapshot()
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
  return snapshot
end

-- How a held confirmation stands against its boundary: "satisfied" with
-- the frozen fresh snapshot, "failed" with the diagnosed status, or
-- still "pending". The boundary is satisfied only by a later durable
-- publication covering the requested cutoff with a complete read; a
-- same-total sample counts when it is provably that fresh. A terminal
-- source fault fails the boundary even when an older pre-cutoff
-- publication already advanced the generation.
---@param pending table<string, unknown>
---@return string outcome "satisfied"|"failed"|"pending"
---@return unknown snapshot or status
function PokewalkerScreen:_commitBoundaryOutcome(pending)
  local boundary = pending.boundary --[[@as table<string, unknown>?]]
  assert(boundary ~= nil, "a held confirmation carries its source boundary")
  local frozen = boundary.snapshot --[[@as table<string, unknown>?]]
  if frozen ~= nil then
    return "satisfied", frozen
  end
  local snapshot = self:_screenSourceSnapshot()
  if snapshot == nil then
    return "pending", nil
  end
  local generation = snapshot.generation
  local boundaryGeneration = boundary.generation
  if type(generation) ~= "number" or type(boundaryGeneration) ~= "number" then
    return "pending", nil
  end
  if generation > boundaryGeneration then
    local sampledAt = snapshot.sampledAt
    local requestedAt = boundary.requestedAt
    if type(sampledAt) == "number" and type(requestedAt) == "number" and sampledAt >= requestedAt then
      if snapshot.complete == false then
        return "failed", snapshot.status
      end
      if snapshot.status == "ready" then
        return "satisfied", snapshot
      end
      return "failed", snapshot.status
    end
    -- An older in-flight batch published; its follow-up batch is the
    -- one that can cover the cutoff. A terminal fault with nothing
    -- outstanding ends the wait instead of holding for the timeout.
    if snapshot.pending ~= true and snapshot.status ~= "ready" and snapshot.status ~= "pending" then
      return "failed", snapshot.status
    end
    return "pending", nil
  end
  if boundary.failed == true then
    return "failed", boundary.status or snapshot.status
  end
  if snapshot.pending ~= true and snapshot.status ~= "ready" and snapshot.status ~= "pending" then
    return "failed", snapshot.status
  end
  return "pending", nil
end

-- Executes one confirmed transfer against the session's current revision
-- after revalidating the selection the confirmation was made for. The
-- observation is the frozen snapshot the boundary proved; the session
-- commits against exactly it instead of re-reading the source.
---@param kind string "depart" or "recall"
---@param allowLastGood boolean recovery recall past a failed/pending source
---@param observation table<string, unknown>? frozen fresh snapshot
function PokewalkerScreen:_commitNow(kind, allowLastGood, observation)
  local view = self:_view()
  if kind == "depart" then
    local courseId = self._selectedCourseId
    if courseId == nil then
      self._error = "No course selected"
      return
    end
    local occupant = self:_occupant(view, self._selectedBox, self._selectedSlot)
    if occupant == nil or occupant.isEgg == true then
      self._error = "No companion can depart from that slot"
      return
    end
    local outcome
    if self._selectedBox == PARTY_PAGE then
      outcome = self._session:departParty(
        self._selectedSlot,
        courseId,
        view.revision,
        observation ~= nil and { observation = observation } or nil
      )
    else
      outcome = self._session:depart(
        self._selectedBox,
        self._selectedSlot,
        courseId,
        view.revision,
        observation ~= nil and { observation = observation } or nil
      )
    end
    if outcome.ok then
      self._phase = "home"
      self._error = nil
      self._message = "Departed!"
      self:_startFeedback("departed")
    else
      self._error = outcome.reason or "Departure failed"
    end
    return
  end
  if kind == "send_mon_back" then
    local outcome = self._session:sendMonBack(view.revision, {
      allowLastGood = allowLastGood == true,
      observation = observation,
    })
    if outcome.ok then
      self._phase = "home"
      self._error = nil
      local result = outcome.result
      self._message = "Sent back. Items and catches stay in the walker."
      if type(result) == "table" and type(result.destination) == "table" then
        self._message = "Returned to Box "
          .. tostring((result.destination.box or 0) + 1)
          .. ". Gifts stay in the walker."
      end
    else
      self._error = outcome.reason or "Sending the companion back failed"
    end
    return
  end
  if kind == "receive_gifts" then
    -- Receive-only shares the fresh-boundary contract with recall
    -- but never its last-known recovery: the observation is always
    -- the proved fresh sample, and a refusal keeps everything.
    local outcome = self._session:receiveGifts(view.revision, { observation = observation })
    if outcome.ok then
      self._phase = "home"
      self._error = nil
      self._message = "Gifts received."
    else
      self._error = outcome.reason or "Receiving gifts failed"
    end
    return
  end
  local outcome =
    self._session:recall(view.revision, { allowLastGood = allowLastGood == true, observation = observation })
  if outcome.ok then
    self._recallRecoveryOffered = false
    self._recallLatchedLastGood = false
    self._recallResult = outcome.result
    self._phase = outcome.result ~= nil and "result" or "home"
    self._error = nil
    self._message = allowLastGood and "Welcome home! (last known steps)" or "Welcome home!"
    self:_startFeedback("reunited")
  else
    self._error = outcome.reason or "Recall failed"
  end
end

-- Confirmation boundary: a fresh device observation must land before the
-- transfer settles. The source owns the single boundary contract
-- (requestCommitBoundary): one requested cutoff, satisfied only by a
-- later complete durable publication covering it. A source without the
-- contract, or one whose boundary call throws or answers malformed, is
-- a diagnosed failed transfer -- never permission to consume an
-- arbitrary stale snapshot. Exactly one commit runs against the
-- revalidated session revision once satisfied. The dispatched action
-- identity is authoritative: this fresh path never degrades into a
-- last-known settlement, however the source changed since the prompt
-- was drawn; last-known recall is only ever the explicit labeled
-- recovery action.
---@param kind string "depart" or "recall"
function PokewalkerScreen:_beginCommit(kind)
  if self._pendingCommit ~= nil then
    self._message = "Checking steps..."
    return
  end
  if kind == "depart" and self._selectedCourseId == nil then
    self._error = "No course selected"
    return
  end
  local source = self._stepSource
  if source == nil or type(source.requestCommitBoundary) ~= "function" then
    self:_settleFailedCommit(kind, "unavailable")
    return
  end
  local ok, boundary = pcall(function()
    return source:requestCommitBoundary()
  end)
  if not ok or type(boundary) ~= "table" then
    self:_settleFailedCommit(kind, "error")
    return
  end
  local pending = { kind = kind, boundary = boundary, startedTick = self._tick }
  local outcome, value = self:_commitBoundaryOutcome(pending)
  if outcome == "satisfied" then
    self:_commitNow(kind, false, value --[[@as table<string, unknown>]])
    return
  end
  if outcome == "failed" then
    self:_settleFailedCommit(kind, value)
    return
  end
  self._pendingCommit = pending
  self._message = "Checking steps..."
  self._error = nil
end

-- Settles a confirmation whose boundary diagnosed failure (or timed
-- out): departure refuses and the player stays put. A failed fresh
-- recall never settles on its own -- the stroll stays active and the
-- confirmation offers retry, an explicitly chosen recall using the
-- last known steps, and Back, so unobserved progress is discarded
-- only by the player's own recovery choice.
---@param kind string "depart" or "recall"
---@param status unknown diagnosed source status
function PokewalkerScreen:_settleFailedCommit(kind, status)
  local detail = type(status) == "string" and status ~= "ready" and status or "no fresh sample"
  if kind == "depart" or kind == "receive_gifts" then
    self._error = "Steps are unavailable: " .. detail
    self._message = nil
    return
  end
  self._recallRecoveryOffered = true
  self._error = "Steps are unavailable: "
    .. detail
    .. ". Your companion is still away: retry, or recall using last known steps."
  self._message = nil
end

-- Settles a held confirmation once its fresh observation has published.
-- Departure refuses on a terminal source failure; a failed fresh
-- recall leaves the stroll active behind the explicit recovery choice
-- (see _settleFailedCommit), never an automatic last-known settlement.
function PokewalkerScreen:_settlePendingCommit()
  local pending = self._pendingCommit
  if pending == nil then
    return
  end
  local outcome, value = self:_commitBoundaryOutcome(pending)
  -- Bounded wait (COMMIT_TIMEOUT_TICKS): a boundary that never
  -- publishes fails instead of holding forever.
  local timedOut = self._tick - pending.startedTick > COMMIT_TIMEOUT_TICKS
  if outcome == "pending" and not timedOut then
    return
  end
  self._pendingCommit = nil
  self:_cancelSourceCommit()
  local kind = pending.kind --[[@as string]]
  if outcome == "satisfied" and not timedOut then
    self:_commitNow(kind, false, value --[[@as table<string, unknown>]])
    return
  end
  self:_settleFailedCommit(kind, outcome == "failed" and value or nil)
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
  if actionId == "change_save" then
    -- Standalone route only (never offered live): hand the route back to
    -- its picker without closing the whole mode to the title.
    if self:_view().mode == "live" or self._onResult == nil then
      self._error = "Changing save is unavailable here"
      return
    end
    self:_cancelSourceCommit()
    self._pendingCommit = nil
    self._closed = true
    self._resultSent = true
    self._onResult({ kind = "picker" })
    return
  end
  if actionId == "permission" then
    local source = self._stepSource
    if source ~= nil and type(source.requestPermission) == "function" then
      local ok, result = pcall(function()
        return source:requestPermission()
      end)
      self._acknowledgedSourceKey = nil
      self._attemptedSourceKey = nil
      self:_refreshSession()
      local status = ok and type(result) == "string" and result or nil
      if status == "denied" then
        self._message = "Step permission denied: allow steps in system Settings, then retry"
      elseif status == "error" then
        self._message = "Step access unavailable: retry"
      elseif status == "pending" then
        self._message = "Step permission pending..."
      else
        self._message = "Permission requested"
      end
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
  elseif actionId == "carry" then
    self._phase = "carry"
    self._error = nil
    return
  elseif actionId == "records" then
    self._phase = "records"
    self._error = nil
    return
  elseif actionId == "event_log" then
    self._phase = "event_log"
    self._error = nil
    return
  elseif actionId == "send_mon_back" then
    if view.active == nil or view.active.pendingReward ~= nil or view.active.activity ~= nil then
      self._error = "Sending the companion back is unavailable right now"
      return
    end
    self._phase = "confirm_send_back"
    self._error = nil
    return
  elseif actionId == "confirm_send_back" then
    self:_commitNow("send_mon_back", true, self:_screenSourceSnapshot())
    return
  elseif actionId == "erase_records" then
    if view.active ~= nil and (view.active.pendingReward ~= nil or view.active.activity ~= nil) then
      self._error = "Erasing records is unavailable right now"
      return
    end
    self._phase = "confirm_erase"
    self._error = nil
    return
  elseif actionId == "confirm_erase" then
    local outcome = self._session:eraseRecords(view.revision)
    if outcome.ok then
      self._phase = "home"
      self._error = nil
      local result = outcome.result
      if type(result) == "table" and type(result.destination) == "table" then
        self._message = "Records erased. Returned to Box " .. tostring((result.destination.box or 0) + 1) .. "."
      else
        self._message = "Records erased."
      end
    else
      self._error = outcome.reason or "Erasing records failed"
    end
    return
  elseif actionId == "recall" then
    if view.active == nil then
      self._error = "No companion is away"
      return
    end
    self._phase = "confirm_recall"
    self._recallRecoveryOffered = false
    -- Latch the prompt's affirmative meaning now, while the player
    -- is about to see it: a source already known unavailable offers
    -- the labeled last-known recall directly (one confirmation on
    -- the labeled action); a ready or still-pending source offers
    -- the fresh recall, and that identity stays authoritative until
    -- the fresh boundary explicitly fails or the prompt is cancelled.
    self._recallLatchedLastGood = view.sourceStatus ~= "ready" and view.sourceStatus ~= "pending"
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
    self:_beginCommit("depart")
    return
  elseif actionId == "confirm_recall" then
    self:_beginCommit("recall")
    return
  elseif actionId == "dowsing" then
    if view.active == nil or view.active.pendingReward ~= nil or view.active.activity ~= nil then
      self._error = "Dowsing is unavailable right now"
      return
    end
    self._phase = "confirm_dowsing"
    self._error = nil
    return
  elseif actionId == "confirm_dowsing" then
    self:_beginDowsing()
    return
  elseif actionId == "radar" then
    if view.active == nil or view.active.pendingReward ~= nil or view.active.activity ~= nil then
      self._error = "Radar is unavailable right now"
      return
    end
    self._phase = "confirm_radar"
    self._error = nil
    return
  elseif actionId == "confirm_radar" then
    self:_beginRadar()
    return
  elseif actionId == "receive_gifts" then
    if
      (view.active == nil and view.retained == nil)
      or (view.active ~= nil and (view.active.pendingReward ~= nil or view.active.activity ~= nil))
    then
      self._error = "Receiving gifts is unavailable right now"
      return
    end
    self._phase = "confirm_receive_gifts"
    self._error = nil
    return
  elseif actionId == "confirm_receive_gifts" then
    self:_beginCommit("receive_gifts")
    return
  elseif actionId == "resume_reward" then
    self:_resumePendingReward()
    return
  elseif actionId == "decline_reward" then
    self:_declinePendingReward()
    return
  elseif actionId == "more" then
    if self._phase ~= "home" then
      self._error = "More actions are not on offer here"
      return
    end
    local pages = homePageCount(self:_allActions(view))
    self._homePage = (self._homePage + 1) % pages
    self._focusIndex = 1
    self._error = nil
    return
  elseif actionId == "confirm_abandon" then
    self:_confirmAbandonActivity()
    return
  elseif actionId == "recall_last_good" then
    -- The labeled choice is on offer only when this confirmation was
    -- latched last-known at entry or a fresh failure explicitly
    -- offered recovery; a source that died after the fresh prompt
    -- was drawn never makes it acceptable here.
    if not self._recallRecoveryOffered and not self._recallLatchedLastGood then
      self._error = "Recall using last known steps is not on offer"
      return
    end
    -- Accepting the explicit recovery choice atomically abandons any
    -- held fresh boundary first: exactly one settlement may run, and
    -- the abandoned cutoff can never settle afterwards.
    if self._pendingCommit ~= nil then
      self._pendingCommit = nil
      self:_cancelSourceCommit()
    end
    self:_commitNow("recall", true, nil)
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
    -- Retail box selector: Left/Right on the title (page panel)
    -- switch boxes; the grid's own title links are self-loops.
    if self._grid:kind() == "title" and (direction == "left" or direction == "right") then
      self:_switchToBox(view, self._selectedBox + (direction == "right" and 1 or -1))
      return
    end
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
  if self._phase == "records" or self._phase == "event_log" then
    -- The records and event-log lists scroll one line per
    -- navigation edge; the draw clamps the window so every line
    -- stays reachable.
    local topField = self._phase == "records" and "_recordsTop" or "_eventTop"
    if direction == "down" or direction == "right" then
      self[topField] = self[topField] + 1
    elseif direction == "up" or direction == "left" then
      self[topField] = math.max(1, self[topField] - 1)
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
    elseif kind == "next_box" then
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
  -- During a paid attempt the semantic edges are the accessory
  -- buttons: navigate left/right and confirm latch into this batch's
  -- poll payload (flushed by applyEvents), pointer presses on the
  -- host affordances latch the same edges, and cancel stays the
  -- host abandon question. One batch never replays one edge across
  -- polls: each batch queues exactly one payload.
  if self._phase == "dowsing" and self._activity ~= nil then
    if self:_activityHeld() then
      -- A held attempt (display suspension) rejects every accessory
      -- edge: nothing pressed blind against a held display may
      -- replay when it recovers. Host controls outside the
      -- activity affordances (cancel/back) fall through below.
      if kind == "navigate" or kind == "confirm" then
        return
      end
      if kind == "pointer_down" and type(event.x) == "number" and type(event.y) == "number" then
        for _, rect in ipairs(self:_activityButtonRects()) do
          if
            event.x >= rect.x
            and event.x < rect.x + rect.width
            and event.y >= rect.y
            and event.y < rect.y + rect.height
          then
            return
          end
        end
      end
    end
    if kind == "navigate" and type(event.direction) == "string" then
      if event.direction == "left" or event.direction == "right" then
        if self._edgeBatch == nil then
          self._edgeBatch = {}
        end
        self._edgeBatch[event.direction] = true
      end
      return
    elseif kind == "confirm" then
      if self._edgeBatch == nil then
        self._edgeBatch = {}
      end
      self._edgeBatch.center = true
      return
    elseif kind == "pointer_down" and type(event.x) == "number" and type(event.y) == "number" then
      local rects = self:_activityButtonRects()
      local names = { "left", "center", "right" }
      for index, rect in ipairs(rects) do
        if
          event.x >= rect.x
          and event.x < rect.x + rect.width
          and event.y >= rect.y
          and event.y < rect.y + rect.height
        then
          if self._edgeBatch == nil then
            self._edgeBatch = {}
          end
          self._edgeBatch[names[index]] = true
          return
        end
      end
      -- A press elsewhere falls through to the published host
      -- controls (the abandon/back affordance).
    end
  end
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

-- Applies one input batch at the current tick without advancing time.
-- Hosts that own their own fixed-timing loop (the standalone route)
-- deliver input edges through here and advance time only through
-- updateFixed, so animation and feedback never depend on input traffic
-- or render rate.
---@param events table<string, unknown>[]
function PokewalkerScreen:applyEvents(events)
  assert(not self._disposed, "a disposed companion screen steps nothing")
  assert(type(events) == "table", "the companion screen consumes an event list")
  if self._closed then
    return
  end
  self:_settlePendingCommit()
  if self._closed then
    return
  end
  self:_refreshSession()
  -- One owning preparation pass per update: visuals prepare once under
  -- this tick's shared allowance, then the plan publishes around input.
  -- Input may rebuild the cheap interaction plan without re-preparing.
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
  end
  if self._phase == "dowsing" and self._activity ~= nil and self._edgeBatch ~= nil then
    if not self:_activityHeld() then
      self._edgeQueue[#self._edgeQueue + 1] = self._edgeBatch
      while #self._edgeQueue > MAX_EDGE_QUEUE do
        table.remove(self._edgeQueue, 1)
      end
    end
    self._edgeBatch = nil
  end
  self:_publish()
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
  self._interaction:advanceFeedback(self._tick)
  self:applyEvents(events)
  if self._closed or self._disposed then
    return
  end
  self:_advanceActivity()
  self:_publish()
end

---@param width number
---@param height number
function PokewalkerScreen:resize(width, height)
  assert(type(width) == "number" and type(height) == "number", "the companion screen resizes to dimensions")
  self._width = width
  self._height = height
  self._demandKey = nil
  self._fallbackDemandKey = nil
  self._fallbackRetryTick = 0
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
  local activity = nil
  if self._activity ~= nil then
    activity = self._activity:status()
    activity.frame = self._activity:frame()
    activity.rect = self:_activityRect()
  end
  return {
    mode = view.mode,
    activity = activity,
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
    pendingCommit = self._pendingCommit ~= nil or nil,
    recallRecoveryOffered = self._recallRecoveryOffered or nil,
    sourcePending = view.sourcePending == true or nil,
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
  local planActions = type(status.actions) == "table" and status.actions or {}
  local gridCols, gridRows, gridRowHeight = actionGridLayout(width, #planActions)
  if self._phase == "confirm_recall" then
    gridRows, gridRowHeight = 1, BUTTON_HEIGHT
  end
  -- One bounded layout region map, derived once per plan: the action
  -- grid owns the bottom rows, the message/error diagnostics own
  -- the lines directly above it, and phase content owns everything
  -- above those. Content lines are admitted only when their whole
  -- box fits inside contentBottom, so facts, diagnostics, and
  -- controls can never overlap at any host size.
  local actionsTop = height - BUTTON_MARGIN - (gridRows * gridRowHeight + (gridRows - 1) * BUTTON_GAP)
  local diagLineH = 18 * sy
  local diagLines = (type(status.message) == "string" and 1 or 0) + (type(status.error) == "string" and 1 or 0)
  local diagTop = actionsTop - 6 - diagLines * diagLineH
  local contentBottom = diagLines > 0 and (diagTop - 6) or (actionsTop - 6)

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
        self._selectedBox == PARTY_PAGE and "PARTY"
          or ("BOX " .. (self._selectedBox + 1) .. " / " .. self:_boxCount(view)),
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
    -- The detail rides the right info panel (past the five-column
    -- grid) so opaque slot fills can never paint over it.
    local detailX = math.floor(168 * sx)
    add(textNode("scene", detail, detailX, contentBottom - 18 * sy, width - detailX - 12, 16 * sy))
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
    local visibleRows = math.min(#unlocked, maxRows)
    local lastRowBottom = visibleRows > 0 and (32 + (visibleRows - 1) * rowH + (rowH - 3)) or 32
    if
      type(selectedCourse) == "table"
      and type(selectedCourse.description) == "string"
      and lastRowBottom + 4 <= contentBottom - 18
    then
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
      local lineY = 16 + (index - 1) * 20
      if lineY + 18 <= contentBottom then
        add(textNode("scene", line, math.floor(width * 0.46) + 8, lineY, width * 0.5, 18))
      end
    end
    if
      type(course) == "table"
      and type(course.description) == "string"
      and 16 + 4 * 20 + 18 + 4 <= contentBottom - 18
    then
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
      if self._recallRecoveryOffered then
        lines[#lines + 1] = "Fresh steps unavailable: retry, or recall using last known steps."
      elseif self._recallLatchedLastGood then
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
      local lineY = 16 + (index - 1) * 20
      if lineY + 18 <= contentBottom then
        add(textNode("scene", line, 12, lineY, width - 24, 18))
      end
    end
  elseif phase == "carry" then
    -- Carried-reward inspection: the three item and catch slots by
    -- name, available at every host size (the home column only
    -- carries the counts when they fit).
    add(textNode("scene", "CARRIED GIFTS", 12, 8, width - 24, 18))
    local carryActive = type(view.active) == "table" and view.active or nil
    local carryItems = carryActive ~= nil and type(carryActive.items) == "table" and carryActive.items or {}
    local carryCatches = carryActive ~= nil and type(carryActive.catches) == "table" and carryActive.catches or {}
    -- Every carried slot fits inside the content region: lines step
    -- at the text line height and are admitted only whole-box-first,
    -- so the sixth slot never slides under the Back row.
    local carryY = 30
    local carryStep = 16 * sy
    for index = 1, 3 do
      local key = carryItems[index]
      local label = type(key) == "string" and self:_itemName(key) or "-"
      if carryY + carryStep <= contentBottom then
        add(textNode("scene", "ITEM " .. index .. ": " .. label, 12, carryY, width - 24, carryStep))
      end
      carryY = carryY + carryStep
    end
    for index = 1, 3 do
      local record = carryCatches[index]
      local label = type(record) == "table" and self:_speciesName(record) or "-"
      if label == "" then
        label = "-"
      end
      if carryY + carryStep <= contentBottom then
        add(textNode("scene", "CATCH " .. index .. ": " .. label, 12, carryY, width - 24, carryStep))
      end
      carryY = carryY + carryStep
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
    local firstVisible = math.min(math.max(1, self._recordsTop), math.max(1, #lines - maxRows + 1))
    self._recordsTop = firstVisible
    for visibleIndex = 1, math.min(#lines, maxRows) do
      local index = firstVisible + visibleIndex - 1
      add(textNode("scene", lines[index], 12, 30 + (visibleIndex - 1) * rowH, width - 24, rowH - 2))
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
    -- Compact the step so every result line fits the content
    -- region at small hosts instead of silently dropping the tail.
    local step = math.max(12 * sy, math.min(20 * sy, math.floor((contentBottom - 16) / math.max(1, #lines))))
    for index, line in ipairs(lines) do
      local lineY = 16 + (index - 1) * step
      if lineY + step - 2 <= contentBottom then
        add(textNode("scene", line, 12, lineY, width - 24, step - 2))
      end
    end
  elseif phase == "confirm_dowsing" then
    sceneAndSprite(12, 12, math.floor(width * 0.42), math.floor(contentBottom * 0.5))
    local lines = {
      "DOWSING MACHINE",
      "Cost: 3 Watts",
      "Confirm to search the current course.",
    }
    for index, line in ipairs(lines) do
      add(textNode("scene", line, math.floor(width * 0.48) + 8, 16 + (index - 1) * 20, width * 0.48, 18))
    end
  elseif phase == "confirm_radar" then
    sceneAndSprite(12, 12, math.floor(width * 0.42), math.floor(contentBottom * 0.5))
    local lines = {
      "POKE RADAR",
      "Cost: 10 Watts",
      "Confirm to search the current course.",
    }
    for index, line in ipairs(lines) do
      add(textNode("scene", line, math.floor(width * 0.48) + 8, 16 + (index - 1) * 20, width * 0.48, 18))
    end
  elseif phase == "confirm_send_back" then
    local lines = {
      "SEND YOUR COMPANION BACK?",
      "Your companion returns to a PC box.",
      "Items, catches and Watts stay in the walker.",
    }
    for index, line in ipairs(lines) do
      add(textNode("scene", line, 12, 16 + (index - 1) * 20, width - 24, 18))
    end
  elseif phase == "confirm_erase" then
    local lines = {
      "ERASE THE WALKER RECORDS?",
      "Caution: step counts, Watts and the event log are erased.",
      "Your companion returns home unchanged.",
    }
    for index, line in ipairs(lines) do
      add(textNode("scene", line, 12, 16 + (index - 1) * 20, width - 24, 18))
    end
  elseif phase == "event_log" then
    add(textNode("scene", "EVENT LOG", 12, 8, width - 24, 18))
    local lines = {}
    local log = type(view.eventLog) == "table" and view.eventLog or {}
    for _, entry in ipairs(log) do
      local course = type(entry.courseId) == "number" and view.courses[entry.courseId] or nil
      local courseName = type(course) == "table" and course.name or nil
      local label = nil
      if entry.kind == "stroll_start" then
        label = "Stroll started" .. (courseName ~= nil and (" - " .. courseName) or "")
      elseif entry.kind == "stroll_end" then
        label = "Stroll ended: "
          .. tostring(entry.species or "COMPANION")
          .. " "
          .. tostring(entry.steps or 0)
          .. " steps"
      elseif entry.kind == "dowsing_item" then
        label = "Dowsing found: " .. tostring(entry.itemKey or "ITEM")
      elseif entry.kind == "radar_caught" then
        label = "Radar caught: " .. tostring(entry.species or "POKEMON")
      elseif entry.kind == "radar_fled" then
        label = "Radar: escaped"
      elseif entry.kind == "radar_lost" then
        label = "Radar: lost"
      end
      if label ~= nil then
        lines[#lines + 1] = label
      end
    end
    if #lines == 0 then
      lines[1] = "No events recorded yet."
    end
    local rowH = 16
    local maxRows = math.max(1, math.floor((contentBottom - 30) / rowH))
    local firstVisible = math.min(math.max(1, self._eventTop), math.max(1, #lines - maxRows + 1))
    self._eventTop = firstVisible
    for visibleIndex = 1, math.min(#lines, maxRows) do
      local index = firstVisible + visibleIndex - 1
      add(textNode("scene", lines[index], 12, 30 + (visibleIndex - 1) * rowH, width - 24, rowH - 2))
    end
  elseif phase == "confirm_receive_gifts" then
    local lines = {
      "RECEIVE GIFTS?",
      "Items, catches and Watts transfer to your bag.",
      "Your companion stays away.",
    }
    for index, line in ipairs(lines) do
      add(textNode("scene", line, 12, 16 + (index - 1) * 20, width - 24, 18))
    end
  elseif phase == "dowsing" or phase == "confirm_abandon" then
    local layout = self:_activityLayout()
    local rect = layout.rect
    add(MenuSurface.custom({
      layer = "scene",
      name = "walkerLcd",
      rect = rect,
      value = { rect = rect },
    }))
    -- While the attempt is held (abandon question or display
    -- suspension) the accessory controls are visibly disabled,
    -- exactly as their edges are rejected.
    local held = self:_activityHeld()
    local labels = { "LEFT", "OK", "RIGHT" }
    for index, buttonRect in ipairs(layout.buttons) do
      add(fillNode("slots", buttonRect, held and color(0.5, 0.52, 0.48, 1) or color(0.75, 0.78, 0.72, 1)))
      add(textNode("slots", labels[index], buttonRect.x + 4, buttonRect.y + 5, buttonRect.width - 8, 16))
    end
    if phase == "confirm_abandon" then
      add(textNode("scene", "ABANDON THIS ATTEMPT?", 12, layout.modalTop, width - 24, layout.lineH))
      add(
        textNode(
          "scene",
          "The entry fee is not refunded.",
          12,
          layout.modalTop + layout.lineH,
          width - 24,
          layout.lineH
        )
      )
    elseif self._activity ~= nil and self._activity:status().error ~= nil then
      add(
        textNode(
          "scene",
          "Could not save: " .. tostring(self._activity:status().error),
          12,
          layout.modalTop,
          width - 24,
          layout.lineH
        )
      )
    end
  else
    -- Home: scene and sampled companion sprite over the stroll facts.
    -- Facts are admitted whole-box-first in priority order (wallet,
    -- daily freshness, and steps before secondary counts), so a
    -- small host keeps the essentials readable and drops only
    -- trailing lines; the CARRY view names every carried slot.
    local spriteH = math.floor(contentBottom * 0.55)
    sceneAndSprite(12, 12, math.floor(width * 0.42), spriteH)
    local tx = math.floor(width * 0.48) + 8
    local active = view.active
    local factY = 10 * sy
    local leading = 16 * sy
    if contentBottom < 110 * sy then
      leading = 13 * sy
    end
    local function addFact(line)
      if factY + 18 * sy <= contentBottom then
        add(textNode("scene", line, tx, factY, width - tx - 12, 18 * sy))
      end
      factY = factY + leading
    end
    if type(active) == "table" then
      addFact(self:_companionName(active.mon))
      addFact("WATTS " .. tostring(active.watts or 0))
      -- The session derives daily freshness from today's trusted
      -- complete sample; anything else is last-known data and says
      -- so instead of claiming today.
      local dayLabel = active.dailyFresh == true and "TODAY " or "LAST KNOWN "
      addFact(dayLabel .. tostring(active.dailySteps or 0))
      addFact("STEPS " .. tostring(active.steps or 0))
      if type(active.items) == "table" and #active.items > 0 then
        addFact("ITEMS " .. tostring(#active.items))
      end
      if type(active.catches) == "table" and #active.catches > 0 then
        addFact("CATCHES " .. tostring(#active.catches))
      end
    else
      addFact("NO COMPANION AWAY")
    end
    if view.sourceStatus ~= "ready" then
      addFact(tostring(view.sourceStatus or ""))
    end
    if view.mode == "live" then
      addFact("SAVED WITH YOUR GAME")
    end
    -- Identity and the simulated-source note ride under the sprite
    -- only when their whole line fits clear of it and the content
    -- region; at small sizes they yield to the facts above.
    local footerLines = {}
    if status.simulated == true then
      footerLines[#footerLines + 1] = "DEV pedometer - Insert = 1 step"
    end
    local identity = {}
    if type(view.versionId) == "string" then
      identity[#identity + 1] = view.versionId
    end
    if type(view.saveId) == "string" then
      identity[#identity + 1] = view.saveId
    end
    if #identity > 0 then
      footerLines[#footerLines + 1] = table.concat(identity, " / ")
    end
    local footerY = contentBottom - #footerLines * 16 * sy
    for _, line in ipairs(footerLines) do
      if footerY >= 12 + spriteH + 2 and footerY + 16 * sy <= contentBottom then
        add(textNode("scene", line, 12, footerY, width - 24, 16 * sy))
      end
      footerY = footerY + 16 * sy
    end
  end
  -- Diagnostics own their reserved lines above the action grid:
  -- message first, then error, never stacked on one another or on
  -- content.
  local diagY = diagTop
  if type(status.message) == "string" then
    add(textNode("scene", status.message, 12, diagY, width - 24, 16 * sy))
    diagY = diagY + diagLineH
  end
  if type(status.error) == "string" then
    add(textNode("scene", status.error, 12, diagY, width - 24, 16 * sy))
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
      -- Grid neighbors: left/right wrap within the target's row,
      -- up/down move by one grid row (staying put at the edges).
      local cols = gridCols
      local rowStart = math.floor((index - 1) / cols) * cols + 1
      local rowEnd = math.min(rowStart + cols - 1, count)
      local neighbors = {
        left = { "action:" .. actions[index > rowStart and index - 1 or rowEnd] },
        right = { "action:" .. actions[index < rowEnd and index + 1 or rowStart] },
        up = { "action:" .. actions[index - cols >= 1 and index - cols or index] },
        down = { "action:" .. actions[index + cols <= count and index + cols or index] },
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
    customOps = { walkerScene = true, walkerSprite = true, slotIcon = true, walkerLcd = true },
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

-- The revision identity of everything the published plan paints: when
-- none of it changed, publication is a cache hit and neither the plan
-- nor the host candidate is rebuilt.
---@param view PokewalkerView
---@return string
function PokewalkerScreen:_planKey(view)
  local committed, frameIndex = self:_visualSnapshot(view)
  local active = view.active
  -- The committed visual generation and feedback state are part of the
  -- published snapshot: newly arrived art at an unchanged animation
  -- frame, and a feedback sequence expiring on a static frame, must
  -- both republish instead of leaving the cached plan stale.
  local visualGeneration = 0
  if self._visuals ~= nil and type(self._visuals.generation) == "function" then
    visualGeneration = self._visuals:generation()
  end
  local feedback = self._interaction:sampleFeedback(self._tick)
  local feedbackKey = feedback ~= nil and feedback.active == true and tostring(feedback.phase) or "none"
  local activityKey = "none"
  if self._activity ~= nil then
    local controllerStatus = self._activity:status()
    activityKey = table.concat({
      tostring(controllerStatus.phase),
      tostring(controllerStatus.selectedPatch),
      tostring(controllerStatus.attemptsLeft),
      tostring(controllerStatus.emptyPatch),
      tostring(controllerStatus.slot),
      tostring(controllerStatus.pendingKind),
      tostring(controllerStatus.error),
      tostring(controllerStatus.completed),
      contentHash(self._activity:frame()),
    }, "|")
  end
  return table.concat({
    tostring(view.revision),
    tostring(view.boxRevision),
    tostring(view.partyRevision),
    self._phase,
    tostring(self._selectedBox),
    tostring(self._selectedSlot),
    tostring(self._selectedCourseId),
    tostring(self._courseCursor),
    tostring(self._recordsTop),
    tostring(self._eventTop),
    tostring(self._grid:kind()),
    tostring(self._grid:index()),
    tostring(self._focusIndex),
    tostring(self._interaction:focusId()),
    tostring(self._message),
    tostring(self._error),
    tostring(self._pendingCommit ~= nil),
    tostring(view.sourceStatus),
    tostring(view.sourcePending),
    tostring(view.lifetimeSteps),
    tostring(view.lifetimeWatts),
    tostring(active ~= nil and active.steps or -1),
    tostring(active ~= nil and active.courseId or -1),
    tostring(frameIndex),
    tostring(visualGeneration),
    tostring(self._demandKey),
    tostring(view.catalogRevision),
    tostring(self._walkerCatalogRevision),
    tostring(self._iconPreparedKey),
    tostring(self._recallRecoveryOffered),
    tostring(self._recallLatchedLastGood),
    tostring(committed ~= nil and committed.sourceKind or nil),
    feedbackKey,
    tostring(self._width),
    tostring(self._height),
    tostring(self._recallResult ~= nil),
    tostring(active ~= nil and active.watts or -1),
    tostring(active ~= nil and active.dailySteps or -1),
    tostring(active ~= nil and type(active.items) == "table" and #active.items or -1),
    tostring(active ~= nil and type(active.catches) == "table" and #active.catches or -1),
    tostring(active ~= nil and active.pendingReward ~= nil),
    tostring(active ~= nil and active.activity ~= nil),
    tostring(self:_activityReady()),
    tostring(self._lcdCatalogRevision),
    tostring(self._displaySuspended),
    tostring(self._homePage),
    tostring(active ~= nil and active.dailyFresh == true or nil),
    activityKey,
  }, "|")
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
  local publishKey = self:_planKey(view)
  if publishKey == self._publishKey and self._publishedView ~= nil then
    return self._publishedView
  end
  local status = self:_domainStatus(view)
  -- Capture the committed visual this publication paints: the plan,
  -- the draw, and the status all consume this one snapshot instead of
  -- re-resolving whatever visual is current at paint time.
  local committed, frameIndex, scenePath = self:_visualSnapshot(view)
  status.visual = committed
  status.visualFrameIndex = frameIndex
  status.scenePath = scenePath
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
  self._publishKey = publishKey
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
  -- Draw consumes the visual captured in the published snapshot; only
  -- a status that never went through publication resolves one here.
  local committed = type(view.visual) == "table" and view.visual or nil
  local frameIndex = nonnegativeInteger(view.visualFrameIndex)
  local scenePath = type(view.scenePath) == "string" and view.scenePath or nil
  if committed == nil and domainView ~= nil then
    committed, frameIndex, scenePath = self:_visualSnapshot(domainView)
  end
  local textRenderer = (type(resources.textRenderer) == "table" and resources.textRenderer) or self._textRenderer
  -- Scope-prepared paths resolve to pool leases, not raw images: a lease
  -- draws itself through the exact palette sampler, so indexed scene and
  -- sprite art keeps its exact pixels. CPU-realized frames are raw
  -- images (userdata under real LÖVE) and draw directly.
  local function resolveLease(path)
    if committed ~= nil and type(committed.images) == "table" and type(path) == "string" then
      local lease = committed.images[path]
      if type(lease) == "table" or type(lease) == "userdata" then
        return lease
      end
    end
    return nil
  end
  local function uniformScale(rect, imageW, imageH)
    local scale = math.min(rect.width / imageW, rect.height / imageH)
    if scale >= 1 then
      scale = math.max(1, math.floor(scale))
    end
    return scale
  end
  local function paintPlate(rect)
    graphics.setColor(0.35, 0.4, 0.38, 1)
    graphics.rectangle("fill", rect.x, rect.y, rect.width, rect.height)
    graphics.setColor(1, 1, 1, 1)
  end
  local function drawLease(lease, rect)
    local imageW = type(lease.width) == "number" and lease.width or nil
    local imageH = type(lease.height) == "number" and lease.height or nil
    if (imageW == nil or imageH == nil) and type(lease.image) == "userdata" then
      local image = lease.image
      if type(image.getWidth) == "function" then
        imageW = image:getWidth()
        imageH = image:getHeight()
      end
    end
    if type(imageW) ~= "number" or type(imageH) ~= "number" or imageW <= 0 or imageH <= 0 then
      paintPlate(rect)
      return
    end
    local scale = uniformScale(rect, imageW, imageH)
    local x = rect.x + math.floor((rect.width - imageW * scale) / 2)
    local y = rect.y + math.floor((rect.height - imageH * scale) / 2)
    if type(graphics.setColor) == "function" then
      graphics.setColor(1, 1, 1, 1)
    end
    if type(lease.draw) == "function" then
      lease:draw(graphics, x, y, 0, scale, scale)
    elseif lease.image ~= nil then
      graphics.draw(lease.image, x, y, 0, scale, scale)
    else
      graphics.draw(lease, x, y, 0, scale, scale)
    end
  end
  local function drawImage(image, rect, imageW, imageH)
    if type(imageW) ~= "number" or type(imageH) ~= "number" or imageW <= 0 or imageH <= 0 then
      paintPlate(rect)
      return
    end
    local scale = uniformScale(rect, imageW, imageH)
    local x = rect.x + math.floor((rect.width - imageW * scale) / 2)
    local y = rect.y + math.floor((rect.height - imageH * scale) / 2)
    if type(graphics.setColor) == "function" then
      graphics.setColor(1, 1, 1, 1)
    end
    graphics.draw(image, x, y, 0, scale, scale)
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
      local lease = resolveLease(path)
      if lease ~= nil then
        drawLease(lease, rect)
      else
        paintPlate(rect)
      end
    elseif op.name == "walkerSprite" then
      local index = type(value) == "table" and nonnegativeInteger(value.frameIndex) or frameIndex
      local drawn = false
      if index ~= nil and committed ~= nil then
        local frame = type(committed.frames) == "table" and committed.frames[index] or nil
        local frameW = type(frame) == "table" and frame.width or nil
        local frameH = type(frame) == "table" and frame.height or nil
        if type(committed.frameImages) == "table" then
          local framed = committed.frameImages[index]
          if framed ~= nil and (type(framed) == "table" or type(framed) == "userdata") then
            drawImage(framed, rect, frameW, frameH)
            drawn = true
          end
        end
        if not drawn and type(frame) == "table" and type(frame.visual) == "table" then
          local lease = resolveLease(frame.visual.image)
          if lease ~= nil then
            drawLease(lease, rect)
            drawn = true
          end
        end
      end
      if not drawn then
        paintPlate(rect)
      end
    elseif op.name == "walkerLcd" then
      local image = self._lcdImage
      if self._displaySuspended then
        -- A suspended display never presents its uninitialized or
        -- stale image as the live attempt: an explicit plate stands
        -- in until the retry upload lands (the error line below the
        -- LCD names the failure).
        paintPlate(rect)
      elseif image ~= nil and type(graphics.draw) == "function" then
        if type(graphics.setColor) == "function" then
          graphics.setColor(1, 1, 1, 1)
        end
        graphics.draw(image, rect.x, rect.y, 0, rect.width / 96, rect.height / 64)
      else
        paintPlate(rect)
      end
    elseif op.name == "slotIcon" then
      -- Palette-exact lease draw through the provider's prepared handle
      -- and quad (both realized in preparation); an unprepared page
      -- paints the slot plate instead of allocating or failing in paint.
      local provider = self._iconProvider
      local selector = type(value) == "table" and value.selector or nil
      if provider ~= nil and type(selector) == "string" and type(provider.handleFor) == "function" then
        local prepared = type(provider.isPrepared) ~= "function" or provider:isPrepared(selector) == true
        if prepared then
          local handle = provider:handleFor(selector)
          local quad = type(provider.quadFor) == "function" and provider:quadFor(selector) or nil
          local dimensions = type(provider.dimensions) == "function" and provider:dimensions(selector) or nil
          if handle ~= nil and type(dimensions) == "table" then
            local scale = uniformScale(rect, dimensions.width, dimensions.height)
            local x = rect.x + math.floor((rect.width - dimensions.width * scale) / 2)
            local y = rect.y + math.floor((rect.height - dimensions.height * scale) / 2)
            if type(graphics.setColor) == "function" then
              graphics.setColor(1, 1, 1, 1)
            end
            if quad ~= nil and type(handle.drawQuad) == "function" then
              handle:drawQuad(graphics, quad, x, y, 0, scale, scale)
            elseif type(handle.draw) == "function" then
              handle:draw(graphics, x, y, 0, scale, scale)
            elseif quad ~= nil then
              graphics.draw(handle.image or handle, quad, x, y, 0, scale, scale)
            end
          end
        end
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

-- Reads are observational: status and the presentation plan return the
-- last published snapshot without preparing visuals or rebuilding plans.
-- Publication happens only in update/preparation (updateFixed,
-- applyEvents, preparePresentation, resize, and the first status read
-- before any update has published).
---@return table<string, unknown> the published semantic status
function PokewalkerScreen:status()
  if self._disposed then
    return self:_domainStatus(self:_view())
  end
  if self._publishedView ~= nil then
    return self._publishedView
  end
  local published = self:_publish()
  if published ~= nil then
    return published
  end
  return self:_domainStatus(self:_view())
end

---@return ApplicationPlan?
function PokewalkerScreen:presentationPlan()
  if self._disposed or self._closed then
    return nil
  end
  local published = self._publishedView
  if published == nil then
    published = self:_publish()
  end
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
    view = self._publishedView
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
  self:_cancelSourceCommit()
  self._pendingCommit = nil
  self:_discardActivity(true)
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
  if self._ownsTextRenderer and self._textRenderer ~= nil and type(self._textRenderer.release) == "function" then
    pcall(function()
      self._textRenderer:release()
    end)
  end
  self._textRenderer = nil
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
