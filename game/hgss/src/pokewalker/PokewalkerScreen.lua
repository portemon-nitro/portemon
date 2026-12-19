-- The companion screen: one semantic state machine over a walker session
-- in either publication context, presented as the walker device. Home,
-- box picker, course picker, confirmation, and the recall result are
-- phases of this screen; inside home the LCD navigates its menu,
-- CONNECT, CARD, ITEMS and status pages through the device buttons.
-- Every activation resolves through the one bound MenuInteraction
-- command set to a session action taken once with the session revision.
-- The published MenuSurface plan is the only paint and hit authority:
-- the device buttons and LCD choices dispatch semantic action ids, the
-- box picker is the retail PC Storage lower screen (PokewalkerBoxPicker)
-- drawn by the retail storage renderer, and a MenuTimeline
-- feedback sequence gates input after a successful adoption. Live mode
-- never writes: the session adopts in memory and the ordinary field
-- save publishes later. Offline mode publishes through the session's
-- store commit before any success feedback. Every LCD page composes at
-- the native 96x64 frame and uploads into the one presented image the
-- activities also use; the home walk frames decode from the effective
-- appearance on the firmware's frame clock and re-resolve when the
-- selected or away companion's content changes under one species.

local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local MenuSurface = require("libs.ui.src.MenuSurface")
local MenuTimeline = require("libs.ui.src.MenuTimeline")
local MonCache = require("libs.assets.src.MonCache")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")
local PcStorageGrid = require("libs.hgss.src.ui.PcStorageGrid")
local PokewalkerActivity = require("game.hgss.src.pokewalker.PokewalkerActivity")
local PokewalkerBoxPicker = require("game.hgss.src.pokewalker.PokewalkerBoxPicker")
local PokewalkerDevice = require("game.hgss.src.pokewalker.PokewalkerDevice")
local PokewalkerInterface = require("game.hgss.src.pokewalker.PokewalkerInterface")
local PokewalkerLcd = require("game.hgss.src.pokewalker.PokewalkerLcd")
local PokewalkerPages = require("game.hgss.src.pokewalker.PokewalkerPages")
local PokewalkerScore = require("game.hgss.src.pokewalker.PokewalkerScore")
local PokewalkerState = require("game.hgss.src.pokewalker.PokewalkerState")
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
---@field measureDisplay fun(): DisplayMeasurement fresh host display facts the fixed device pane is placed in
---@field graphics table<string, unknown>? borrowed host graphics surface
---@field onResult fun(result: table<string, unknown>)? standalone exit callback
---@field imagePool MenuImageScopePool? shared pool of a graphics-capable host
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
---@field pcManifest table<string, unknown> generated PC manifest the box picker draws with
---@field storageRenderer PcStorageRenderer? owned box picker renderer; a field child borrows the field's at preparation instead

---@class PokewalkerScreen
---@field private _session PokewalkerSession
---@field private _stepSource PokewalkerStepSource?
---@field private _nativeWalker table<string, unknown>?
---@field private _audio { playMenuCue: fun(kind: string) }?
---@field private _origin string
---@field private _measureDisplay fun(): DisplayMeasurement
---@field private _onResult fun(result: table<string, unknown>)?
---@field private _imagePool MenuImageScopePool?
---@field private _iconProvider table<string, unknown>?
---@field private _ownsIconProvider boolean true only for a provider composed for this screen; a field-borrowed provider is never released here
---@field private _textRenderer table<string, unknown>?
---@field private _graphics table<string, unknown>?
---@field private _retailBySelector table<string, PokewalkerWalkerIcon>
---@field private _phase string
---@field private _selectedBox integer
---@field private _selectedSlot integer
---@field private _selectedCourseId integer?
---@field private _courseCursor integer index into the unlocked course list
---@field private _nav PokewalkerNav LCD navigation inside home (and the result page index)
---@field private _choiceCursor integer? selected choice on an LCD choice row; nil selects the page's default
---@field private _noticeText string? the notice a confirmation shows in place of its prompt
---@field private _noticeSince integer tick the current notice appeared, from which its body pages cycle
---@field private _overlayPage integer page of the message/error overlay
---@field private _lcdArt PokewalkerLcdRasters? decoded LCD rasters for the current appearance
---@field private _grid PcStorageGrid
---@field private _boxPicker PokewalkerBoxPicker
---@field private _boxScrollDirection ("prev"|"next")? the arrow side of the last box page change
---@field private _storageRenderer PcStorageRenderer? box picker renderer
---@field private _ownsStorageRenderer boolean true only for a renderer composed for this screen
---@field private _boxDrawn boolean the last draw showed the box picker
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
---@field private _acknowledgedSourceKey string? last source observation the session durably adopted
---@field private _attemptedSourceKey string? last source observation reconciliation was attempted for
---@field private _refreshRetryTick integer next tick a failed reconciliation may retry
---@field private _pendingCommit table<string, unknown>? confirmation awaiting a fresh source sample
---@field private _iconCache table<string, { source: PokewalkerVisualSource?, hash: string }> decoded icon frames by selector
---@field private _publishKey string? revision key of the currently published plan
---@field private _ownsTextRenderer boolean
---@field private _tick integer fixed-tick clock for feedback
---@field private _animTick integer fixed-tick clock for the LCD UI frame
---@field private _seenSteps integer? stroll steps last seen, to notice new steps
---@field private _homeAnim { x: integer, small: boolean, movingRight: boolean, identity: string?, lastFrame: integer? }
---@field private _walkingUntil integer tick until which the home companion walks after new steps
---@field private _socialChecked boolean whether this opening already consumed its social offer check
---@field private _socialOffer { kind: string, elapsedTicks: integer, lastTick: integer }? pending social offer and its home-update countdown
---@field private _socialSequence { kind: string, frame: integer, result: { itemKey: string?, watts: integer?, species: string?, form: integer?, messageVariant: integer? }? }? accepted social reward sequence being paged
---@field private _heldButton ("left"|"center"|"right")? device button the pointer holds down
---@field private _flashButton ("left"|"center"|"right")? device button a key press just pressed
---@field private _flashUntil integer tick the key press look ends
---@field private _interaction MenuInteraction per-open interaction over the admitted plan
---@field private _commands table<string, MenuSurface.CommandSpec> bound once per open
---@field private _feedbackSchedule MenuTimeline.Prepared finite depart/recall feedback
---@field private _sessionPresentation ApplicationPresentation?
---@field private _publishedView table<string, unknown>?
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

-- A page inside home, the item it shows, the menu item B returns to,
-- and the page B returns to.
---@class PokewalkerNavReturn
---@field page string
---@field index integer
---@field menuIndex integer

---@class PokewalkerNav
---@field page string
---@field index integer
---@field menuIndex integer
---@field parent "home"|"menu"
---@field returnTo PokewalkerNavReturn? paged page B returns to after a choice page opened from it
---@field error integer|string|nil the reason an unavailable menu item gives, shown until the next button

-- The fixed logical device pane; the host presentation scales and
-- places it from measured display facts.
PokewalkerScreen.WIDTH = 256
PokewalkerScreen.HEIGHT = 192
local WIDTH, HEIGHT = PokewalkerScreen.WIDTH, PokewalkerScreen.HEIGHT

-- Bounded wait for a fresh source observation after confirmation:
-- 600 fixed ticks (10s at the fixed cadence), then the boundary fails.
local COMMIT_TIMEOUT_TICKS = 600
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
local WATCH_CLOCK_HZ = 32768
local HOST_FIXED_HZ = 60
-- One foreground HomeUpdate runs per Timer B1 poll (16 per second), so
-- the firmware's 48-update social offer countdown spans 180 host ticks.
local SOCIAL_OFFER_HOME_UPDATES = 0x30
local SOCIAL_OFFER_FIXED_TICKS = SOCIAL_OFFER_HOME_UPDATES * MAIN_POLL_TICKS * HOST_FIXED_HZ / WATCH_CLOCK_HZ
local SUSPEND_RETRY_TICKS = 12
local ACTIVITY_RETRY_TICKS = 30
local MAX_EDGE_QUEUE = 4

local SLOT_COUNT = PcStorageGeometry.BOX_COLUMNS * PcStorageGeometry.BOX_ROWS
local PARTY_PAGE = PokewalkerBoxPicker.PARTY_PAGE
-- The picker's RETURN plate, the retail browse bar's one button.
local RETURN_PLATE = PcStorageGeometry.bottomButtons({ mode = 1, tray = "closed" })[1].rect
local LAYERS = { "scene", "rows" }

-- CONNECT's choice labels, by the transfer they start.
local CONNECT_LABELS = { depart = "WALK", recall = "RETURN", receive_gifts = "GIFTS" }
-- LCD text budget: walker-font characters per line, list rows under a
-- page title, and lines in the message box.
local LINE_CHARS = 14
local LIST_ROWS = 3
local BOX_ROWS = 2
-- A confirmation with a notice shows its prompt and then the notice,
-- one message box at a time, advancing on this cadence.
local NOTICE_PAGE_TICKS = 210
-- One LCD UI frame: the firmware refreshes its pages every quarter
-- second, and every blink and bob counts these frames.
local UI_FRAME_TICKS = 15
-- New steps set the home companion walking for this long.
local WALKING_TICKS = 600
-- How long a keyboard press shows its device button pressed.
local BUTTON_FLASH_TICKS = 6
-- Home companion motion: the resting companion stands large at the
-- left edge of its band; a walking one paces the ground between the
-- two edges, one step per second.
local HOME_COMPANION_INITIAL_X = 32
local HOME_COMPANION_LEFT_X = 32
local HOME_COMPANION_ENTRY_RIGHT_X = 96
local HOME_COMPANION_IDLE_RIGHT_X = 64
local HOME_COMPANION_OFFSCREEN_X = 104
local HOME_COMPANION_STEP = 4
-- Pictogram menu items in device order; STATUS only while offered.
local MENU_ITEMS = { "radar", "dowsing", "connect", "card", "items" }
local CONNECT_MENU_INDEX = 3
local ACTIVITY_WATTS = PokewalkerState.ACTIVITY_WATTS
-- Cartridge messages the menu gives for an item that cannot run.
local MESSAGE_NOT_ENOUGH_WATTS = 20
local MESSAGE_NO_POKEMON = 21
local MESSAGE_NO_ITEMS = 22
local NOT_NOW = "NOT RIGHT NOW"
local LCD_SCALE = PokewalkerDevice.LCD_RECT.width / 96
-- Navigation choices (and touch targets), never session actions: the
-- one that opens the step-source status offers, and the reward page's
-- NO that asks before declining.
local STATUS_CHOICE = "status"
local STATUS_CHOICE_ALIAS = "status_choice"
local DECLINE_CHOICE = "decline"
-- The cartridge message raster reading "Reward".
local REWARD_MESSAGE = 66
-- The one line the LCD reads while each adoption feedback locks input.
local FEEDBACK_LINES = { departed = "DEPARTED!", reunited = "WELCOME HOME!" }
-- Activity notices: a refused durable save while the attempt is
-- frozen, and a held display (drawn over the blank LCD, since no frame
-- can be uploaded).
local SAVE_NOTICE = "COULD NOT SAVE"
local DISPLAY_NOTICE = "DISPLAY UNAVAILABLE"

---@return PokewalkerNav
local function homeNav()
  return { page = "home", index = 1, menuIndex = 1, parent = "home" }
end

-- Feeling bubble per social event kind (firmware g_socialBubbles).
local SOCIAL_BUBBLES = { item = 0, watts_50 = 1, watts_20 = 2, watts_10 = 3, bored = 4, new_pokemon = 6 }

-- The cartridge social message rasters (messages.h): offer, reward
-- reveal, found, the variant Watt and boredom bands, and the two
-- generated-companion pages. Each sequence's record selects its
-- upper strip, lower message id, and whether it adds a variant.
local SOCIAL_FRAMES = {
  item = {
    { feeling = 0, upper = "name", lower = 50 },
    { lower = 63 },
    { treasure = true, upper = "item", lower = 24 },
  },
  watts_50 = {
    { feeling = 1, upper = "name", lower = 51, variant = true },
    { lower = 63 },
    { treasure = true, upper = "watts", lower = 24 },
  },
  watts_20 = {
    { feeling = 2, upper = "name", lower = 52, variant = true },
    { lower = 63 },
    { treasure = true, upper = "watts", lower = 24 },
  },
  watts_10 = {
    { feeling = 3, upper = "name", lower = 57, variant = true },
    { lower = 63 },
    { treasure = true, upper = "watts", lower = 24 },
  },
  bored = {
    { feeling = 4, upper = "name", lower = 60, variant = true },
  },
  new_pokemon = {
    { sprite = "none", lower = 64 },
    { feeling = 6, upper = "name", lower = 65 },
  },
}

local ACTION_KINDS = {
  "depart",
  "select_mon",
  "select_course",
  "confirm_depart",
  "recall",
  "confirm_recall",
  "recall_last_good",
  "dowsing",
  "radar",
  "receive_gifts",
  "confirm_receive_gifts",
  "send_mon_back",
  "confirm_send_back",
  "erase_records",
  "confirm_erase",
  "resume_reward",
  "decline_reward",
  "confirm_abandon",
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

local contentHash = PokewalkerVisuals.contentHash

-- Player-facing wording for the session's refusal reasons: internal
-- snake_case keys never reach the LCD.
local REFUSAL_TEXT = {
  storage_full = "The PC or device carry is full",
  bag_full = "The Bag is full",
  not_eligible = "Story progress does not allow this yet",
  locked_course = "That course is not unlocked",
  source_incomplete = "Steps are not ready yet",
  source_unavailable = "Steps are unavailable",
  source_pending = "Steps are still pending",
  stale = "That changed elsewhere. Try again",
  invalid_selection = "That companion cannot be chosen",
  already_active = "A companion is already away",
  no_active = "No companion is away",
  activity_busy = "An activity is in progress",
  invalid_action = "That action is not available right now",
  not_ready = "The walker is not ready yet",
  insufficient_watts = "Not enough Watts",
  save_error = "Could not save. Try again",
}

---@param reason unknown
---@param fallback string
---@return string
local function refusalText(reason, fallback)
  if type(reason) == "string" then
    return REFUSAL_TEXT[reason] or fallback
  end
  return fallback
end

---@param opts PokewalkerScreenOptions
---@return PokewalkerScreen
function PokewalkerScreen.new(opts)
  assert(type(opts) == "table" and type(opts.session) == "table", "the companion screen requires a session")
  assert(type(opts.session.view) == "function", "the companion screen session must publish its view")
  assert(type(opts.measureDisplay) == "function", "the companion screen requires its display measurement")
  local self = setmetatable({
    _session = opts.session,
    _stepSource = opts.stepSource,
    _nativeWalker = opts.nativeWalker,
    _audio = opts.audio,
    _origin = opts.origin or "title",
    _measureDisplay = opts.measureDisplay,
    _onResult = opts.onResult,
    _imagePool = opts.imagePool,
    _ownsImagePool = opts.ownsImagePool == true,
    _iconProvider = opts.iconProvider,
    _ownsIconProvider = opts.iconProvider ~= nil,
    _textRenderer = opts.textRenderer,
    _graphics = opts.graphics,
    _retailBySelector = {},
    _phase = "home",
    _selectedBox = 0,
    _selectedSlot = 0,
    _selectedCourseId = nil,
    _courseCursor = 1,
    _nav = homeNav(),
    _choiceCursor = nil,
    _noticeText = nil,
    _noticeSince = 0,
    _overlayPage = 1,
    _lcdArt = nil,
    _grid = PcStorageGrid.new("withdraw", 0),
    _boxPicker = nil,
    _boxScrollDirection = nil,
    _storageRenderer = opts.storageRenderer,
    _ownsStorageRenderer = opts.storageRenderer ~= nil,
    _boxDrawn = false,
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
    _acknowledgedSourceKey = nil,
    _attemptedSourceKey = nil,
    _refreshRetryTick = 0,
    _pendingCommit = nil,
    _iconCache = {},
    _publishKey = nil,
    _ownsTextRenderer = opts.ownsTextRenderer == true,
    _tick = 0,
    _animTick = 0,
    _seenSteps = nil,
    _walkingUntil = 0,
    _homeAnim = { x = 32, small = false, movingRight = false, identity = nil, lastFrame = nil },
    _socialChecked = false,
    _socialOffer = nil,
    _socialSequence = nil,
    _heldButton = nil,
    _flashButton = nil,
    _flashUntil = 0,
    _interaction = nil,
    _commands = nil,
    _feedbackSchedule = MenuTimeline.prepare(FEEDBACK_STAGES),
    _sessionPresentation = ApplicationPresentation.new(PokewalkerInterface.defaults()),
    _publishedView = nil,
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
  local function pickSlot(box, slot)
    self:_pickSlot(box, slot, "pointer")
  end
  local function pageBox(side)
    self:_pageBox(side)
  end
  local function backOut()
    self:_dispatch("back", { kind = "back" })
  end
  self._boxPicker = PokewalkerBoxPicker.new({
    manifest = assert(opts.pcManifest, "the companion screen draws its box picker from the PC manifest"),
    select = pickSlot,
    page = pageBox,
    back = backOut,
  })
  for kind, spec in pairs(self._boxPicker.commands) do
    commands[kind] = spec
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

-- The walker waits for its LCD art: until the catalog family lands the
-- device shows a blank LCD, offers only Back (close), and ignores every
-- other input.
---@return boolean
function PokewalkerScreen:_preparing()
  return self._lcd == nil
end

-- Every session-affecting action the current phase offers. Inside
-- home they stay offered from every LCD page: the menu, CARD, ITEMS
-- and status pages are navigation, not phases.
---@param view PokewalkerView
---@return string[]
function PokewalkerScreen:_actions(view)
  if self:_preparing() then
    return { "back" }
  end
  local phase = self._phase
  if phase == "box" then
    return { "select_mon", "back" }
  elseif phase == "course" then
    if #self:_unlockedCourses(view) == 0 then
      return { "back" }
    end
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
  elseif phase == "result" then
    return { "back" }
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
    if view.retained ~= nil or view.eventItem ~= nil or view.eventCatch ~= nil then
      actions[#actions + 1] = "receive_gifts"
    end
  end
  -- Erase records (retail: top-menu item, or Down+X+L while a stroll
  -- is away) is offered whenever no paid attempt or pending reward
  -- owns the stroll; the session refuses busy states regardless.
  if view.active == nil or (view.active.pendingReward == nil and view.active.activity == nil) then
    actions[#actions + 1] = "erase_records"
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
  self._error = "Could not save companion progress: " .. refusalText(reason, "unavailable")
end

-- One home-wake social check per screen opening, run after the
-- session refresh so the counters it reads are current: the
-- session decides it once a complete sample exists, the offer
-- then rides a 48-tick countdown, and any lapse consumes the wake.
function PokewalkerScreen:_checkSocialOffer()
  local presentedHome = self._phase == "home"
    and self._nav.page == "home"
    and self._socialSequence == nil
    and self._pendingCommit == nil
    and self:_overlayText() == nil
  if self._socialOffer ~= nil then
    -- The firmware counts HomeUpdate calls, so time on sub-pages or in
    -- a modal pauses the offer countdown.
    if presentedHome then
      local lastTick = self._socialOffer.lastTick or self._tick
      self._socialOffer.elapsedTicks = (self._socialOffer.elapsedTicks or 0) + math.max(0, self._tick - lastTick)
    end
    self._socialOffer.lastTick = self._tick
    if (self._socialOffer.elapsedTicks or 0) >= SOCIAL_OFFER_FIXED_TICKS then
      self._socialOffer = nil
    end
    return
  end
  if not presentedHome or self._socialChecked or type(self._session.socialOffer) ~= "function" then
    return
  end
  local view = self:_view()
  local active = view.active
  if active ~= nil and (active.pendingReward ~= nil or active.activity ~= nil) then
    return
  end
  local ok, offer = pcall(function()
    return self._session:socialOffer()
  end)
  if ok and type(offer) == "table" then
    self._socialChecked = true
    if offer.kind ~= nil then
      self._socialOffer = { kind = offer.kind, elapsedTicks = 0, lastTick = self._tick }
    end
  end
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
  local source, hash = PokewalkerVisuals.iconSource(self._iconProvider, selector)
  if source ~= nil then
    self._iconCache[selector] = { source = source, hash = hash }
  end
  return source, hash
end

---@param selector string canonical icon selector
---@param identity string demand identity for the selector
---@return PokewalkerAppearance
function PokewalkerScreen:_appearanceFor(selector, identity)
  return PokewalkerVisuals.appearanceFor(selector, identity, self._retailBySelector[selector], function()
    return self:_iconSource(selector)
  end)
end

---@param view PokewalkerView
---@return PokewalkerAppearance the effective appearance of the away or selected companion
function PokewalkerScreen:_appearance(view)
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
  return appearance
end

---@param record { species: string?, form: integer? }?
---@return boolean species keeps a fixed facing while walking
function PokewalkerScreen:_fixedFacing(record)
  if type(record) ~= "table" or type(record.species) ~= "string" then
    return false
  end
  local names = self._names
  if names == nil or type(names.monCatalog) ~= "table" then
    return false
  end
  local ok, definition = pcall(function()
    return names.monCatalog:species(record.species)
  end)
  return ok and type(definition) == "table" and definition.flip == true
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
    local course = view.courses[view.active.courseId]
    local bonus = type(course) == "table" and type(course.bonus) == "table" and course.bonus or nil
    local bonusPokemon = bonus ~= nil and type(bonus.pokemon) == "table" and bonus.pokemon or nil
    if bonusPokemon ~= nil and type(bonusPokemon.encounter) == "table" then
      local record = bonusPokemon.encounter
      demandSelector(record.species, record.form, false)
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

-- Decoded LCD rasters for the current companion appearance: its
-- walking frames and, per course, the motif. Decoding is pure CPU work
-- over the generated view, cached until the appearance or a catalog
-- generation changes.
---@class PokewalkerLcdRasters
---@field key string
---@field companion PokewalkerLcdFrame[]? walking frames of the away companion
---@field motifs table<integer, PokewalkerRaster|false> course motifs; false when none decodes
---@field sprites table<string, PokewalkerLcdFrame[]|false>? catch detail sprite frames by icon selector; false when none decodes

---@param view PokewalkerView
---@return PokewalkerLcdRasters
function PokewalkerScreen:_lcdRasters(view)
  local appearance = self:_appearance(view)
  local key = table.concat({
    appearance.identity,
    appearance.fingerprint,
    tostring(view.catalogRevision),
    tostring(self._walkerCatalogRevision),
    tostring(self._iconPreparedKey),
    -- The walk frames decode only for an away companion: departing
    -- the selected companion must not keep its pre-departure miss.
    tostring(view.active ~= nil),
  }, "|")
  local art = self._lcdArt
  if art == nil or art.key ~= key then
    local companion = nil
    if view.active ~= nil then
      local ok, frames = pcall(PokewalkerVisuals.lcdFramesFrom, self._cacheFs, appearance)
      if ok and type(frames) == "table" and #frames > 0 then
        companion = frames
      end
    end
    art = { key = key, companion = companion, motifs = {}, sprites = {} }
    self._lcdArt = art
  end
  return art
end

---@param view PokewalkerView
---@param courseId integer
---@return PokewalkerRaster? 32x24 course motif raster
function PokewalkerScreen:_lcdMotif(view, courseId)
  local motifs = self:_lcdRasters(view).motifs
  if motifs[courseId] == nil then
    local ok, motif = pcall(PokewalkerVisuals.lcdMotifFrom, self._cacheFs, view.courses, courseId)
    motifs[courseId] = ok and type(motif) == "table" and motif or false
  end
  return motifs[courseId] or nil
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
    motif = self:_lcdMotif(view, active.courseId)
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
      local bonus = type(course.bonus) == "table" and course.bonus or nil
      local bonusItem = bonus ~= nil and type(bonus.item) == "table" and bonus.item or nil
      if bonusItem ~= nil then
        itemStrips[11] = compositor:strip(self:_itemName(bonusItem.item), 96, foundBorders)
      end
    end
    itemStrip = itemStrips[1] or blankStrip(96, foundBorders)
  elseif need == "radar" then
    local encounters = type(active.encounters) == "table" and active.encounters or nil
    for index = 1, 3 do
      catchStrips[index] =
        compositor:strip(self:_speciesName(encounters ~= nil and encounters[index] or nil), 80, foundBorders)
    end
    local course = view.courses[active.courseId]
    local bonus = type(course) == "table" and type(course.bonus) == "table" and course.bonus or nil
    local bonusPokemon = bonus ~= nil and type(bonus.pokemon) == "table" and bonus.pokemon or nil
    if bonusPokemon ~= nil and type(bonusPokemon.encounter) == "table" then
      catchStrips[4] = compositor:strip(self:_speciesName(bonusPokemon.encounter), 80, foundBorders)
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
    local course = view.courses[active.courseId]
    local bonus = type(course) == "table" and type(course.bonus) == "table" and course.bonus or nil
    local bonusPokemon = bonus ~= nil and type(bonus.pokemon) == "table" and bonus.pokemon or nil
    if bonusPokemon ~= nil and type(bonusPokemon.encounter) == "table" then
      encounterStrips[4] = compositor:strip(self:_speciesName(bonusPokemon.encounter), 80, nameBorders)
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
-- backing pixel buffer, owned for the screen's lifetime: every LCD
-- page and every activity frame upload into it. Admission calls this
-- again before any fee on a graphics-capable host (a pool adopted):
-- allocation failure there refuses the attempt with the balance
-- untouched. With no pool adopted the host is the explicit headless
-- capability (semantic tests, no GPU) and staging is a no-op success;
-- a production graphics failure is never reclassified as headless.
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

-- Releases the staged presentation image and buffer exactly once, at
-- disposal.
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
  local ok = pcall(function()
    PokewalkerDevice.paintLcd(data, 96, 64, frame)
    image:replacePixels(data)
  end)
  if not ok then
    return false
  end
  self._lcdImageFrame = frame
  return true
end

-- The open attempt's frame as the LCD presents it: while a refused
-- durable save freezes the attempt, its notice covers the message row.
---@return string
function PokewalkerScreen:_activityFrame()
  local controller = assert(self._activity, "an activity frame needs an open attempt")
  local frame = controller:frame()
  local compositor = self:_lcdCompositorInstance()
  if controller:status().error == nil or compositor == nil then
    return frame
  end
  return PokewalkerPages.compose(compositor, { kind = "notice", frame = frame, line = SAVE_NOTICE })
end

---@param visuals table<string, unknown>
---@return fun(id: integer, operation: table<string, unknown>): table<string, unknown>
function PokewalkerScreen:_activityApply(visuals)
  local function applyActivity(id, operation)
    local outcome = self._session:applyActivity(id, operation, self._session:view().revision)
    if
      outcome.ok == true
      and (operation.kind == "offer_item" or operation.kind == "offer_bonus_item")
      and type(operation.index) == "number"
    then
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
  -- Frame decode is pure CPU work over the generated view.
  local function framesFor(appearance)
    return PokewalkerVisuals.lcdFramesFrom(self._cacheFs, appearance)
  end
  -- The one effective-appearance chain governs admission: a pending
  -- or missing effective page is pending readiness, never proof the
  -- retail fingerprint matches, so no retail fallback may stand in
  -- for an icon that has not landed yet.
  local okCompanion, companion = pcall(function()
    return framesFor(self:_appearance(view))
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
    local course = view.courses[view.active.courseId]
    local bonus = type(course) == "table" and type(course.bonus) == "table" and course.bonus or nil
    local bonusPokemon = bonus ~= nil and type(bonus.pokemon) == "table" and bonus.pokemon or nil
    if bonusPokemon ~= nil and type(bonusPokemon.encounter) == "table" then
      local record = bonusPokemon.encounter
      if type(record.species) == "string" then
        local selector = MonCache.iconSelector(record.species, nonnegativeInteger(record.form) or 0, false)
        local appearance = self:_appearanceFor(selector, selector)
        local okFrames, frames = pcall(function()
          return framesFor(appearance)
        end)
        if okFrames and type(frames) == "table" then
          encounterFrames[4] = frames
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
  if not self:_uploadLcdFrame(self:_activityFrame()) then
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
  self._displaySuspended = false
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
    if not self:_uploadLcdFrame(self:_activityFrame()) then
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
  if not self:_uploadLcdFrame(self:_activityFrame()) then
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
    self._error = refusalText(outcome.reason, "Dowsing refused")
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
  if ready and visuals ~= nil then
    local course = view.courses[view.active.courseId]
    local bonus = type(course) == "table" and type(course.bonus) == "table" and course.bonus or nil
    local bonusPokemon = bonus ~= nil and type(bonus.pokemon) == "table" and bonus.pokemon or nil
    local bonusEligible = false
    if bonusPokemon ~= nil and view.eventCatch == nil then
      bonusEligible = true
      for _, owned in ipairs(view.bonusReceipts or {}) do
        if owned == bonusPokemon.receipt then
          bonusEligible = false
        end
      end
    end
    if bonusEligible then
      if not framePair(visuals.encounterFrames[4]) or type(visuals.encounterStrips[4]) ~= "table" then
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
    self._error = refusalText(outcome.reason, "Radar refused")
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
    self._error = refusalText(outcome.reason, "Declining the reward failed")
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
    self._error = refusalText(outcome.reason, "Abandoning the attempt failed")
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
    if self._storageRenderer == nil and type(resources.storageRenderer) == "table" then
      self._storageRenderer = resources.storageRenderer --[[@as PcStorageRenderer]]
    end
  end
  -- The box icon demand advances here; the LCD walk frames decode on
  -- demand from the generated view.
  self:_prepareIconDemand(self:_view())
  -- The published picker workspace's visuals stage and install here,
  -- never during paint; drawing shows what is installed meanwhile.
  local published = self._publishedView
  local storageView = published ~= nil and published.storageView or nil
  if storageView ~= nil and self._storageRenderer ~= nil then
    local ready, failure = self._storageRenderer:prepare(storageView)
    if failure ~= nil then
      return false, failure
    end
    if ready then
      self._storageRenderer:commitPrepared(storageView)
    end
  end
  return true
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

-- A press outside the device pane and its frame is the terminal field
-- dismissal: it closes from any navigation phase at once. An open paid
-- attempt, its abandon question, and an outstanding commit instead take
-- the ordinary back route (which asks or cancels first), and a feedback
-- lock refuses it like any other command.
function PokewalkerScreen:_dismissOutside()
  if self._interaction:inputGated() then
    return
  end
  if self._phase == "dowsing" or self._phase == "confirm_abandon" or self._pendingCommit ~= nil then
    self._interaction:executeCommand({ kind = "back" }, "pointer")
    return
  end
  self:_closeFromHome()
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
    if self._activity ~= nil and not self._displaySuspended then
      -- The question page held the LCD; the live attempt takes it back.
      self:_uploadLcdFrame(self:_activityFrame())
    end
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
  local nav = self._nav
  if self._phase == "home" and nav.page ~= "home" then
    -- LCD navigation steps one page level back: a page opened from the
    -- menu returns to the menu item it opened from, anything else home.
    if nav.returnTo ~= nil then
      local back = assert(nav.returnTo, "a returning nav carries its return page")
      self._nav = { page = back.page, index = back.index, menuIndex = back.menuIndex, parent = "menu" }
    elseif nav.parent == "menu" then
      self._nav = { page = "menu", index = nav.menuIndex, menuIndex = nav.menuIndex, parent = "home" }
    else
      self._nav = homeNav()
    end
    self._choiceCursor = nil
    return
  end
  self:_cancelSourceCommit()
  self._pendingCommit = nil
  self._recallRecoveryOffered = false
  self._recallLatchedLastGood = false
  self._nav = homeNav()
  self._choiceCursor = nil
  -- Back walks the flow stack one phase per press without mutation:
  -- confirmation returns to course selection, courses return to the
  -- same box/slot selection, and home closes the screen to its origin.
  local phase = self._phase
  if phase == "confirm_depart" then
    self._phase = "course"
    self._courseCursor = 1
    self._selectedCourseId = nil
  elseif phase == "course" then
    self._phase = "box"
    self._selectedCourseId = nil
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

-- Pages the picker to a box (or the party page), landing the cursor
-- on its first eligible slot; `side` names the arrow that paged.
---@param view PokewalkerView
---@param box integer
---@param side ("prev"|"next")?
function PokewalkerScreen:_switchToBox(view, box, side)
  local count = self:_boxCount(view)
  self._selectedBox = ((box % count) + count) % count
  self._boxScrollDirection = side
  local first = self:_firstEligibleSlot(view) or 0
  self._selectedSlot = first
  self:_placeCursor(first)
end

-- Pages the picker one box toward the named arrow side.
---@param side "prev"|"next"
function PokewalkerScreen:_pageBox(side)
  self:_switchToBox(self:_view(), self._selectedBox + (side == "next" and 1 or -1), side)
end

-- Places the picker cursor on a grid node of the shown page's layout:
-- box pages browse the Withdraw grid, the party page the Deposit
-- party panel.
---@param node integer
function PokewalkerScreen:_placeCursor(node)
  local layout = self._selectedBox == PARTY_PAGE and "deposit" or "withdraw"
  if self._grid:layoutName() == layout then
    self._grid:setNode(node)
  else
    self._grid:setLayout(layout, node)
  end
end

-- A picked slot selects its companion when one can depart from it;
-- empty and egg slots are ignored.
---@param box integer
---@param slot integer
---@param origin string
function PokewalkerScreen:_pickSlot(box, slot, origin)
  local occupant = self:_occupant(self:_view(), box, slot)
  if occupant == nil or occupant.isEgg == true then
    return
  end
  self._interaction:executeCommand({ kind = "select_mon", box = box, slot = slot }, origin)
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
      self._selectedCourseId = nil
      self._courseCursor = 1
      self._message = "Departed!"
      self:_startFeedback("departed")
    else
      self._error = refusalText(outcome.reason, "Departure failed")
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
      self._error = refusalText(outcome.reason, "Sending the companion back failed")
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
      self._message = self:_giftReceiptText(outcome.result)
    else
      self._error = refusalText(outcome.reason, "Receiving gifts failed")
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
    self._error = refusalText(outcome.reason, "Recall failed")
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
  if kind == "depart" or kind == "receive_gifts" or kind == "send_mon_back" then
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
  self._overlayPage = 1
  if actionId == "back" then
    self:_back()
    return
  end
  -- A session action leaves the LCD navigation: whatever phase it
  -- opens, backing out of that phase lands on the home page.
  self._nav = homeNav()
  self._choiceCursor = nil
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
    self._boxScrollDirection = nil
    self._selectedCourseId = nil
    self._courseCursor = 1
    local first = self:_firstEligibleSlot(view)
    if first ~= nil then
      self._selectedSlot = first
      self:_placeCursor(first)
    end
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
    self:_beginCommit("send_mon_back")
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
      self._error = refusalText(outcome.reason, "Erasing records failed")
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
    if type(view.boxes) == "table" then
      local occupant = self:_occupant(view, box, slot)
      if occupant == nil or occupant.isEgg == true then
        self._error = "No companion can depart from that slot"
        return
      end
    end
    self._selectedBox = box
    self._selectedSlot = slot
    self:_placeCursor(slot)
    self._courseCursor = 1
    self._selectedCourseId = nil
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
    -- As on the firmware, a paid activity starts without a question.
    self:_beginDowsing()
    return
  elseif actionId == "radar" then
    self:_beginRadar()
    return
  elseif actionId == "receive_gifts" then
    if
      (view.active == nil and view.retained == nil and view.eventItem == nil and view.eventCatch == nil)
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
  if self:_preparing() and actionId ~= "back" then
    -- Like the device, a preparing walker ignores everything but closing.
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

-- Greedy word wrap to the LCD line budget; a single overlong word stays
-- whole and the compositor clips it at its strip edge.
---@param text string
---@return string[]
local function wrapLines(text)
  local lines, line = {}, ""
  for word in text:gmatch("%S+") do
    if line == "" then
      line = word
    elseif #line + 1 + #word <= LINE_CHARS then
      line = line .. " " .. word
    else
      lines[#lines + 1] = line
      line = word
    end
  end
  if line ~= "" then
    lines[#lines + 1] = line
  end
  return lines
end

-- Splits lines into LCD pages of at most `rows` rows (one empty page
-- for no lines).
---@param lines string[]
---@param rows integer
---@return string[][]
local function paginate(lines, rows)
  local pages = { {} }
  for index, line in ipairs(lines) do
    local page = math.floor((index - 1) / rows) + 1
    pages[page] = pages[page] or {}
    local paged = pages[page]
    paged[#paged + 1] = line
  end
  return pages
end

---@param index integer
---@param count integer
---@return integer the index wrapped into 1..count
local function wrapIndex(index, count)
  return ((index - 1) % count) + 1
end

---@param actions string[]
---@return table<string, boolean>
local function actionSet(actions)
  local set = {}
  for _, id in ipairs(actions) do
    set[id] = true
  end
  return set
end

-- The LCD page the device presents for the current state: its
-- published page name, the composed page (absent while the box picker
-- or an open activity owns the pane), and the action each choice on
-- its choice row dispatches (false for a reserved empty slot).
---@class PokewalkerLcdModel
---@field page string
---@field view PokewalkerPage?
---@field actions (string|false)[]?
---@field item string?
---@field index integer?
---@field count integer?
---@field notice string? activity notice over (or in place of) the attempt's frame

-- A text page with a choice row: the cursor stays on its choice while
-- that choice is offered, else falls to the preferred action when
-- offered, else to the first offered one.
---@param page string
---@param view PokewalkerTextPage
---@param choices { label: string, action: string|false }[]
---@param preferred string? default action
---@return PokewalkerLcdModel
function PokewalkerScreen:_choiceModel(page, view, choices, preferred)
  local labels, actions = {}, {}
  for index, choice in ipairs(choices) do
    labels[index] = choice.label
    actions[index] = choice.action
  end
  local cursor = self._choiceCursor
  if cursor == nil or not actions[cursor] then
    cursor = nil
    for index = 1, #actions do
      if cursor == nil and actions[index] and (preferred == nil or actions[index] == preferred) then
        cursor = index
      end
    end
  end
  for index = 1, #actions do
    if cursor == nil and actions[index] then
      cursor = index
    end
  end
  -- The computed cursor latches: choices arriving late (a reserved
  -- slot filling in) never move the selection under the player.
  self._choiceCursor = cursor
  view.choices, view.cursor = labels, cursor
  return { page = page, view = view, actions = actions }
end

-- The LCD UI frame: the firmware's quarter-second refresh count that
-- every blink, bob, and walk frame follows.
---@return integer
function PokewalkerScreen:_uiFrame()
  return math.floor(self._animTick / UI_FRAME_TICKS)
end

---@param view PokewalkerView
---@return string[] permission/shortcut actions the status item reaches
function PokewalkerScreen:_statusOffers(view)
  local offers = {}
  for _, id in ipairs(self:_actions(view)) do
    if id == "permission" or id == "pin_shortcut" then
      offers[#offers + 1] = id
    end
  end
  return offers
end

---@class PokewalkerPackEntry
---@field kind "held"|"catch"|"item"
---@field name string
---@field species string? catch species for its detail sprite
---@field form integer? catch form for its detail sprite

-- The walk inventory in firmware entry order: the held companion
-- first, then catches, then items. With no companion away, the
-- gifts retained on the device by a send-mon-back are the entries.
---@param view PokewalkerView
---@return PokewalkerPackEntry[] entries in display order
---@return integer caughtCount how many catch entries follow the held entry
---@return integer carriedCount how many item entries follow the catches
---@return boolean held whether the first entry is the held companion
function PokewalkerScreen:_packEntries(view)
  local entries = {}
  local active = view.active
  local held = false
  local catches, items = {}, {}
  if active ~= nil then
    held = true
    entries[#entries + 1] = { kind = "held", name = self:_companionName(active.mon) }
    for _, record in ipairs(active.catches) do
      catches[#catches + 1] = record
    end
    for _, key in ipairs(active.items) do
      items[#items + 1] = key
    end
  end
  local retained = view.retained
  if retained ~= nil then
    for _, record in ipairs(retained.catches) do
      catches[#catches + 1] = record
    end
    for _, key in ipairs(retained.items) do
      items[#items + 1] = key
    end
  end
  for _, record in ipairs(catches) do
    entries[#entries + 1] = {
      kind = "catch",
      name = self:_speciesName(record),
      species = record.species,
      form = record.form,
    }
  end
  for _, key in ipairs(items) do
    entries[#entries + 1] = { kind = "item", name = self:_itemName(key) }
  end
  return entries, #catches, #items, held
end

-- One catch's detail sprite, decoded through the same effective
-- icon chain as the activity frames and cached with the companion
-- art until the appearance or catalog generation moves.
---@param view PokewalkerView
---@param species string
---@param form integer?
---@return PokewalkerRaster?
function PokewalkerScreen:_lcdSprite(view, species, form)
  local art = self:_lcdRasters(view)
  if art.sprites == nil then
    art.sprites = {}
  end
  local selector = MonCache.iconSelector(species, nonnegativeInteger(form) or 0, false)
  if art.sprites[selector] == nil then
    local appearance = self:_appearanceFor(selector, selector)
    local ok, frames = pcall(PokewalkerVisuals.lcdFramesFrom, self._cacheFs, appearance)
    art.sprites[selector] = ok and type(frames) == "table" and frames or false
  end
  local frames = art.sprites[selector]
  if type(frames) ~= "table" or #frames == 0 then
    return nil
  end
  local index = #frames > 1 and (self:_uiFrame() % 2) + 1 or 1
  return frames[index] or frames[1]
end

---@param view PokewalkerView
---@return PokewalkerMenuItem[] menu items in device order
function PokewalkerScreen:_menuItems(view)
  local items = {}
  for index, item in ipairs(MENU_ITEMS) do
    items[index] = item
  end
  if #self:_statusOffers(view) > 0 then
    items[#items + 1] = "status"
  end
  return items
end

-- CARD: today's course and steps while a companion is away, the
-- lifetime totals, one page per course with its unlock state, one per
-- event log entry, then the SEND BACK and ERASE RECORDS entry pages
-- while their actions are offered.
---@param view PokewalkerView
---@return { title: string, rows: PokewalkerTextRow[]?, box: string[]?, action: string? }[]
function PokewalkerScreen:_cardPages(view)
  local offered = actionSet(self:_actions(view))
  local active = view.active
  local pages = {}
  if active ~= nil then
    local course = view.courses[active.courseId]
    pages[1] = {
      title = "TRAINER CARD",
      rows = {
        {
          icon = "card.course",
          text = type(course) == "table" and tostring(course.name) or ("COURSE " .. active.courseId),
        },
        -- The session derives daily freshness from today's trusted
        -- complete sample; anything else is last-known data and says
        -- so instead of claiming today.
        (active.dailyFresh == true and "TODAY " or "LAST KNOWN ") .. tostring(active.dailySteps),
      },
    }
  end
  pages[#pages + 1] = {
    title = "TOTAL",
    rows = { "STEPS " .. tostring(view.lifetimeSteps), "WATTS " .. tostring(view.lifetimeWatts) },
  }
  local unlocked = {}
  for _, courseId in ipairs(view.unlockedCourses) do
    unlocked[courseId] = true
  end
  local courseIds = {}
  for courseId in pairs(view.courses) do
    courseIds[#courseIds + 1] = courseId
  end
  table.sort(courseIds)
  for _, courseId in ipairs(courseIds) do
    local course = view.courses[courseId]
    pages[#pages + 1] = {
      title = "COURSES",
      rows = {
        { icon = "card.course", text = tostring(course.name) },
        unlocked[courseId] and "UNLOCKED" or (tostring(course.requiredWatts) .. " WATTS"),
      },
    }
  end
  local entries = {}
  for _, entry in ipairs(view.eventLog) do
    local course = type(entry.courseId) == "number" and view.courses[entry.courseId] or nil
    local courseName = type(course) == "table" and course.name or nil
    local label = nil
    if entry.kind == "stroll_start" then
      label = "Stroll started" .. (courseName ~= nil and (" - " .. courseName) or "")
    elseif entry.kind == "stroll_end" then
      local species = type(entry.species) == "string" and self:_speciesName({ species = entry.species }) or "COMPANION"
      label = "Stroll ended: " .. species .. " " .. tostring(entry.steps or 0) .. " steps"
    elseif entry.kind == "dowsing_item" then
      label = "Dowsing found: " .. self:_itemName(entry.itemKey)
    elseif entry.kind == "dowsing_bonus_item" then
      label = "Bonus course found: " .. self:_itemName(entry.itemKey)
    elseif entry.kind == "radar_caught" then
      local species = type(entry.species) == "string" and self:_speciesName({ species = entry.species }) or "POKEMON"
      label = "Radar caught: " .. species
    elseif entry.kind == "radar_caught_event" then
      local species = type(entry.species) == "string"
          and self:_speciesName({ species = entry.species, form = entry.form })
        or "POKEMON"
      label = "Bonus course caught: " .. species
    elseif entry.kind == "radar_fled" then
      label = "Radar: escaped"
    elseif entry.kind == "radar_lost" then
      label = "Radar: lost"
    elseif entry.kind == "social_item" then
      label = "Follower found: " .. self:_itemName(entry.itemKey)
    elseif entry.kind == "social_watts" then
      label = "Follower joy: +" .. tostring(entry.watts or 0) .. " W"
    elseif entry.kind == "social_bored" then
      label = "Follower was bored"
    elseif entry.kind == "social_new_pokemon" then
      local species = type(entry.species) == "string"
          and self:_speciesName({ species = entry.species, form = entry.form })
        or "POKEMON"
      label = "Follower joined: " .. species
    end
    if label ~= nil then
      entries[#entries + 1] = label
    end
  end
  if #entries == 0 then
    entries[1] = "No events yet"
  end
  for _, label in ipairs(entries) do
    for _, block in ipairs(paginate(wrapLines(label), LIST_ROWS)) do
      pages[#pages + 1] = { title = "LOG", rows = block }
    end
  end
  if offered.send_mon_back then
    pages[#pages + 1] = { title = "SEND BACK", box = { "SEND THE", "COMPANION BACK" }, action = "send_mon_back" }
  end
  if offered.erase_records then
    pages[#pages + 1] = { title = "ERASE", box = { "ERASE ALL", "RECORDS" }, action = "erase_records" }
  end
  return pages
end

-- Advances the firmware home-entry/oscillation state on UI refresh
-- boundaries: the large sprite walks 32..96 while motion is present,
-- then the small sprite oscillates 32..64 every fourth UI frame and
-- parks offscreen before the large sprite returns to rest.
---@param view PokewalkerView
function PokewalkerScreen:_advanceHomeAnim(view)
  local anim = self._homeAnim
  local active = view.active
  if self._phase ~= "home" or active == nil or type(active.mon) ~= "table" then
    anim.identity = nil
    anim.lastFrame = nil
    return
  end
  local identity = tostring(active.mon.personality or "")
    .. ":"
    .. tostring(active.mon.species)
    .. ":"
    .. tostring(active.mon.form)
  if anim.identity ~= identity then
    anim.identity = identity
    anim.x = HOME_COMPANION_INITIAL_X
    anim.small = false
    anim.movingRight = false
    anim.lastFrame = nil
  end
  local uiFrame = self:_uiFrame()
  if anim.lastFrame == nil then
    anim.lastFrame = uiFrame
    return
  end
  while anim.lastFrame < uiFrame do
    anim.lastFrame = anim.lastFrame + 1
    local motion = self._walkingUntil ~= nil and self._tick < self._walkingUntil
    if not anim.small then
      if anim.movingRight then
        anim.x = math.min(HOME_COMPANION_ENTRY_RIGHT_X, anim.x + HOME_COMPANION_STEP)
        if anim.x >= HOME_COMPANION_ENTRY_RIGHT_X then
          anim.small = true
          anim.movingRight = false
        end
      else
        anim.x = math.max(HOME_COMPANION_LEFT_X, anim.x - HOME_COMPANION_STEP)
      end
      if motion and anim.x <= HOME_COMPANION_LEFT_X then
        anim.movingRight = true
      end
    elseif anim.lastFrame % 4 == 0 then
      if anim.movingRight then
        anim.x = math.min(HOME_COMPANION_IDLE_RIGHT_X, anim.x + HOME_COMPANION_STEP)
        if anim.x >= HOME_COMPANION_IDLE_RIGHT_X then
          anim.movingRight = false
        end
      else
        anim.x = math.max(HOME_COMPANION_LEFT_X, anim.x - HOME_COMPANION_STEP)
        if anim.x <= HOME_COMPANION_LEFT_X then
          anim.movingRight = true
        end
      end
      if not motion then
        anim.x = HOME_COMPANION_OFFSCREEN_X
        anim.small = false
        anim.movingRight = false
      end
    end
  end
end

---@return { large: boolean, x: integer, facingRight: boolean }
function PokewalkerScreen:_companionPose()
  local anim = self._homeAnim
  return { large = not anim.small, x = anim.x, facingRight = anim.small and anim.movingRight }
end

-- The transfers CONNECT starts, as offered now: the walk out or the
-- return home, then receiving gifts when a receipt would move any
-- Watts, items, or catches.
---@param view PokewalkerView
---@return string[] transfer action ids
function PokewalkerScreen:_transfers(view)
  local offered = actionSet(self:_actions(view))
  local transfers = {}
  if offered.depart then
    transfers[1] = "depart"
  elseif offered.recall then
    transfers[1] = "recall"
  end
  local active = view.active
  local gifts = view.retained ~= nil
    or view.eventItem ~= nil
    or view.eventCatch ~= nil
    or (active ~= nil and (active.watts > 0 or #active.items > 0 or #active.catches > 0))
  if offered.receive_gifts and gifts then
    transfers[#transfers + 1] = "receive_gifts"
  end
  return transfers
end

-- Why a paid menu item cannot start now, in the firmware's words where
-- it has them.
---@param view PokewalkerView
---@param item "radar"|"dowsing"
---@return integer|string|nil cartridge message id or walker-font line
function PokewalkerScreen:_activityRefusal(view, item)
  local active = view.active
  local balance = active ~= nil and active.watts or (view.retained ~= nil and view.retained.watts or 0)
  if balance < ACTIVITY_WATTS[item] then
    return MESSAGE_NOT_ENOUGH_WATTS
  end
  if active == nil then
    return MESSAGE_NO_POKEMON
  end
  if not actionSet(self:_actions(view))[item] then
    return NOT_NOW
  end
  return nil
end

-- The social reward sequence page for the accepted offer's current
-- record. The sprite is the companion frame, or the generated
-- mon's frame on its reveal record.
---@param view PokewalkerView
---@return PokewalkerLcdModel
function PokewalkerScreen:_socialModel(view)
  local sequence = assert(self._socialSequence, "a social page presents an accepted sequence")
  local frame = SOCIAL_FRAMES[sequence.kind][sequence.frame]
  local result = type(sequence.result) == "table" and sequence.result or {}
  local uiFrame = self:_uiFrame()
  local sprite = nil
  if frame.sprite ~= "none" then
    local frames = self:_lcdRasters(view).companion
    if frames ~= nil then
      local index = #frames > 1 and (uiFrame % 2) + 1 or 1
      sprite = frames[index] or frames[1]
    end
  end
  local page = {
    kind = "social",
    sprite = sprite,
    feeling = frame.feeling,
    treasure = frame.treasure == true,
    upper = frame.upper,
    lowerMessage = frame.lower + (frame.variant == true and (result.messageVariant or 0) or 0),
    uiFrame = uiFrame,
  }
  if frame.upper == "item" then
    page.itemName = self:_itemName(result.itemKey)
  elseif frame.upper == "watts" then
    page.watts = result.watts
  elseif frame.upper == "name" then
    if sequence.kind == "new_pokemon" then
      page.name = self:_speciesName({ species = result.species })
    elseif view.active ~= nil then
      page.name = self:_companionName(view.active.mon)
    end
  end
  return { page = "social", view = page }
end

---@param view PokewalkerView
---@return PokewalkerLcdModel
function PokewalkerScreen:_homeModel(view)
  local offered = actionSet(self:_actions(view))
  local active = view.active
  local alert = offered.permission == true or offered.pin_shortcut == true
  local nav = self._nav
  local uiFrame = self:_uiFrame()
  if self._socialSequence ~= nil then
    return self:_socialModel(view)
  end
  if nav.page == "status" then
    local labels = { permission = "ALLOW", pin_shortcut = "PIN" }
    local choices = {}
    for _, id in ipairs(self:_statusOffers(view)) do
      choices[#choices + 1] = { label = labels[id], action = id }
    end
    local statusLine = ({
      permission_required = "NEEDS ACCESS",
      denied = "DENIED",
      error = "UNAVAILABLE",
    })[view.sourceStatus] or "READY"
    local page = { kind = "text", title = "STATUS", box = { "STEPS", statusLine }, uiFrame = uiFrame }
    if #choices == 0 then
      return { page = "status", view = page }
    end
    return self:_choiceModel("status", page, choices)
  end
  local reward = active ~= nil and active.pendingReward or nil
  if reward ~= nil then
    -- A durable pending result owns home, named under the cartridge
    -- Reward message: GO resumes it on the LCD when art is ready, NO
    -- (left of GO, so the left button reaches it) asks before
    -- declining, and the status offers stay reachable beside them.
    local name = reward.kind == "catch" and self:_speciesName(reward.catchDescriptor) or self:_itemName(reward.itemKey)
    if nav.page == DECLINE_CHOICE then
      return self:_choiceModel(
        DECLINE_CHOICE,
        { kind = "text", title = "DECLINE?", box = { name }, uiFrame = uiFrame },
        { { label = "YES", action = "decline_reward" }, { label = "NO", action = "back" } }
      )
    end
    -- GO keeps its slot while art is not ready, so no choice moves
    -- under the cursor when it arrives.
    local choices = {
      { label = "NO", action = DECLINE_CHOICE },
      offered.resume_reward and { label = "GO", action = "resume_reward" } or { label = "", action = false },
    }
    if alert then
      choices[#choices + 1] = { label = "STAT", action = STATUS_CHOICE }
    end
    return self:_choiceModel(
      "reward",
      { kind = "text", message = REWARD_MESSAGE, box = { name }, alert = alert, uiFrame = uiFrame },
      choices,
      "resume_reward"
    )
  end
  if nav.page == "connect" then
    local choices = {}
    for _, id in ipairs(self:_transfers(view)) do
      choices[#choices + 1] = { label = CONNECT_LABELS[id], action = id }
    end
    local page = { kind = "text", title = "CONNECT", box = { "CHOOSE WHAT", "TO SEND" }, uiFrame = uiFrame }
    if #choices == 0 then
      page.box = { "NOTHING TO SEND" }
      return { page = "connect", view = page }
    end
    return self:_choiceModel("connect", page, choices)
  elseif nav.page == "menu" then
    local items = self:_menuItems(view)
    local index = math.min(nav.index, #items)
    local item = items[index]
    local watts = active ~= nil and active.watts or (view.retained ~= nil and view.retained.watts or 0)
    return {
      page = "menu",
      item = item,
      index = index,
      count = #items,
      view = {
        kind = "menu",
        items = items,
        selected = index,
        watts = watts,
        cost = ACTIVITY_WATTS[item],
        error = nav.error,
        alert = alert,
        uiFrame = uiFrame,
      },
    }
  elseif nav.page == "card" then
    local pages = self:_cardPages(view)
    local index = math.min(nav.index, #pages)
    local entry = pages[index]
    local page = {
      kind = "text",
      title = entry.title,
      rows = entry.rows,
      box = entry.box,
      nav = { left = index == 1 and "return" or "left", right = index < #pages },
      uiFrame = uiFrame,
    }
    local model = entry.action ~= nil and self:_choiceModel("card", page, { { label = "OK", action = entry.action } })
      or { page = "card", view = page }
    model.index, model.count = index, #pages
    return model
  elseif nav.page == "items" then
    local entries, caught, carried, held = self:_packEntries(view)
    if #entries == 0 then
      local page = {
        kind = "text",
        title = "ITEMS",
        nav = { left = "return" },
        box = { "NOTHING", "CARRIED" },
        alert = alert,
        uiFrame = uiFrame,
      }
      return { page = "items", index = 1, count = 1, view = page }
    end
    local index = math.min(nav.index, #entries)
    local entry = entries[index]
    local sprite = nil
    if entry.kind == "held" then
      local frames = self:_lcdRasters(view).companion
      if frames ~= nil then
        local frameIndex = #frames > 1 and (uiFrame % 2) + 1 or 1
        sprite = frames[frameIndex] or frames[1]
      end
    elseif entry.kind == "catch" then
      sprite = self:_lcdSprite(view, entry.species, entry.form)
    end
    return {
      page = "items",
      index = index,
      count = #entries,
      view = {
        kind = "items",
        held = held,
        caught = caught,
        carried = carried,
        selected = index,
        name = entry.name,
        sprite = sprite,
        alert = alert,
        uiFrame = uiFrame,
      },
    }
  end
  local pose = self:_companionPose()
  local companion = nil
  local frameIndex = self:_walkFrameIndex(view)
  if frameIndex ~= nil then
    companion = assert(self:_lcdRasters(view).companion)[frameIndex]
    if pose.facingRight and not self:_fixedFacing(active ~= nil and active.mon or nil) then
      companion = PokewalkerLcd.mirror(companion)
    end
  end
  local retained = view.retained
  local caught = (active ~= nil and #active.catches or 0) + (retained ~= nil and #retained.catches or 0)
  local carried = (active ~= nil and #active.items or 0) + (retained ~= nil and #retained.items or 0)
  return {
    page = "home",
    view = {
      kind = "home",
      motif = active ~= nil and self:_lcdMotif(view, active.courseId) or nil,
      companion = companion,
      companionX = pose.x,
      large = pose.large,
      steps = active ~= nil and active.dailySteps or nil,
      feeling = self._socialOffer ~= nil and SOCIAL_BUBBLES[self._socialOffer.kind] or nil,
      caught = caught,
      carried = carried,
      alert = alert,
      uiFrame = uiFrame,
    },
  }
end

---@param view PokewalkerView
---@return boolean every PC box slot is occupied
local function pcFull(view)
  if type(view.boxes) ~= "table" then
    return false
  end
  local occupied = 0
  for _, entry in ipairs(view.boxes) do
    if type(entry) == "table" and type(entry.slots) == "table" then
      for _, occupant in ipairs(entry.slots) do
        if type(occupant) == "table" then
          occupied = occupied + 1
        end
      end
    end
  end
  return occupied >= #view.boxes * SLOT_COUNT
end

-- Every confirmation asks its question as the page title over its
-- choice row, its details in the message box; an error or progress
-- notice replaces the details, one blinking box at a time, while the
-- question and its choices stay put.
---@param view PokewalkerView
---@return PokewalkerLcdModel
function PokewalkerScreen:_confirmModel(view)
  local phase = self._phase
  local choices = { { label = "YES", action = phase }, { label = "NO", action = "back" } }
  local lines
  if phase == "confirm_depart" then
    local occupant = self:_occupant(view, self._selectedBox, self._selectedSlot)
    local course = view.courses[self._selectedCourseId or 0]
    lines = {
      "DEPART?",
      occupant ~= nil and self:_companionName(occupant) or "",
      type(course) == "table" and tostring(course.name) or "",
    }
  elseif phase == "confirm_recall" then
    local offered = actionSet(self:_actions(view))
    local active = view.active
    local note = "STEPS " .. tostring(active ~= nil and active.steps or 0)
    if pcFull(view) then
      note = "NO FREE PC SLOT"
    elseif self._recallRecoveryOffered or self._recallLatchedLastGood then
      note = "LAST KNOWN"
    end
    lines = { "RETURN HOME?", active ~= nil and self:_companionName(active.mon) or "", note }
    -- The affirmative (fresh, or the latched last-known recall) owns
    -- the first slot and Back the last from entry; the middle slot is
    -- reserved for the recovery choice, so a boundary failure that
    -- offers it, or a retry that withdraws it, never moves a drawn
    -- choice under an incoming press.
    choices = {
      offered.confirm_recall and { label = "YES", action = "confirm_recall" }
        or { label = "LAST", action = "recall_last_good" },
      (offered.confirm_recall and offered.recall_last_good) and { label = "LAST", action = "recall_last_good" }
        or { label = "", action = false },
      { label = "NO", action = "back" },
    }
  elseif phase == "confirm_receive_gifts" then
    if view.active ~= nil then
      lines = { "RECEIVE GIFTS?", "COMPANION", "STAYS AWAY" }
    else
      lines = { "RECEIVE GIFTS?", "TAKE THE GIFTS", "FROM WALKER" }
    end
  elseif phase == "confirm_send_back" then
    lines = { "SEND BACK?", "GIFTS STAY IN", "THE WALKER" }
  elseif phase == "confirm_erase" then
    lines = { "ERASE RECORDS?", "STEPS, WATTS", "AND LOG RESET" }
  else
    assert(phase == "confirm_abandon", "an unknown phase has no LCD page: " .. tostring(phase))
    lines = { "QUIT THE GAME?", "THE FEE IS", "NOT REFUNDED" }
  end
  local details = {}
  for index = 2, #lines do
    if lines[index] ~= "" then
      details[#details + 1] = lines[index]
    end
  end
  local pages = { details }
  local notice = self:_notice()
  if notice ~= nil then
    for _, page in ipairs(paginate(wrapLines(notice), BOX_ROWS)) do
      pages[#pages + 1] = page
    end
  end
  local index = notice ~= nil and self:_noticePage() % #pages + 1 or 1
  local preferred = nil
  if phase == "confirm_send_back" or phase == "confirm_erase" then
    preferred = "back"
  end
  local model = self:_choiceModel(
    "confirm",
    { kind = "text", title = lines[1], box = pages[index], prompt = notice ~= nil, uiFrame = self:_uiFrame() },
    choices,
    preferred
  )
  if notice ~= nil then
    model.index, model.count = index, #pages
  end
  return model
end

-- The error or progress message a confirmation shows in place of its
-- prompt.
---@return string?
function PokewalkerScreen:_notice()
  if type(self._error) == "string" then
    return self._error
  end
  return type(self._message) == "string" and self._message or nil
end

-- How many body-page intervals the current notice has been shown.
---@return integer
function PokewalkerScreen:_noticePage()
  return math.floor((self._tick - self._noticeSince) / NOTICE_PAGE_TICKS)
end

-- Player-facing summary of one receipt's result fields: the net
-- steps and Watts, then every received item and catch in carry order.
---@param result table<string, unknown>?
---@return string
function PokewalkerScreen:_giftReceiptText(result)
  if type(result) ~= "table" then
    return "GIFTS RECEIVED"
  end
  local parts = {
    "GIFTS RECEIVED",
    "STEPS " .. tostring(result.steps or 0),
    "WATTS " .. tostring(result.watts or 0),
  }
  local itemNames = {}
  local keys = result.receivedItemKeys
  if type(keys) == "table" then
    for _, key in ipairs(keys) do
      if type(key) == "string" then
        itemNames[#itemNames + 1] = self:_itemName(key)
      end
    end
  end
  if #itemNames > 0 then
    parts[#parts + 1] = "ITEMS " .. table.concat(itemNames, ", ")
  end
  local catchNames = {}
  local catches = result.receivedCatchMons
  if type(catches) == "table" then
    for _, record in ipairs(catches) do
      if type(record) == "table" then
        local species = record.species
        if type(species) == "string" then
          catchNames[#catchNames + 1] = self:_speciesName({ species = species, form = record.form })
        end
      end
    end
  end
  if #catchNames > 0 then
    parts[#parts + 1] = "POKEMON " .. table.concat(catchNames, ", ")
  end
  if #itemNames == 0 and #catchNames == 0 and (type(result.watts) ~= "number" or result.watts == 0) then
    parts[#parts + 1] = "NOTHING COLLECTED"
  end
  return table.concat(parts, " ")
end

---@param view PokewalkerView
---@return string[]
function PokewalkerScreen:_resultLines(view)
  local result = self._recallResult
  local lines = { "WELCOME HOME!" }
  if type(result) ~= "table" then
    return lines
  end
  lines[#lines + 1] = self:_companionName(result.returnedMon)
  if type(result.destination) == "table" then
    lines[#lines + 1] = "BOX "
      .. tostring((result.destination.box or 0) + 1)
      .. " SLOT "
      .. tostring((result.destination.slot or 0) + 1)
  end
  lines[#lines + 1] = "STEPS " .. tostring(result.steps or 0)
  lines[#lines + 1] = "WATTS " .. tostring(result.watts or 0)
  lines[#lines + 1] = "LEVEL " .. tostring(result.levelBefore or 0) .. " > " .. tostring(result.levelAfter or 0)
  local itemNames = {}
  local keys = result.receivedItemKeys
  if type(keys) == "table" then
    for _, key in ipairs(keys) do
      if type(key) == "string" then
        itemNames[#itemNames + 1] = self:_itemName(key)
      end
    end
  end
  if #itemNames > 0 then
    lines[#lines + 1] = "ITEMS " .. table.concat(itemNames, ", ")
  end
  local catchNames = {}
  local catches = result.receivedCatchMons
  if type(catches) == "table" then
    for _, record in ipairs(catches) do
      if type(record) == "table" then
        local species = record.species
        if type(species) == "string" then
          catchNames[#catchNames + 1] = self:_speciesName({ species = species, form = record.form })
        end
      end
    end
  end
  if #catchNames > 0 then
    lines[#lines + 1] = "POKEMON " .. table.concat(catchNames, ", ")
  end
  if result.unlockedCourse ~= nil then
    local course = view.courses[result.unlockedCourse]
    lines[#lines + 1] = "NEW COURSE"
    lines[#lines + 1] = type(course) == "table" and tostring(course.name) or ""
  end
  return lines
end

-- Messages and errors outside a confirmation read as an LCD message
-- page until the next device input dismisses them. A confirmation
-- shows its notice in place of the prompt instead, and the recall
-- result is its own message.
---@return string?
function PokewalkerScreen:_overlayText()
  if self:_preparing() or self._pendingCommit ~= nil or (self._phase ~= "home" and self._phase ~= "course") then
    return nil
  end
  if type(self._error) == "string" then
    return self._error
  end
  return type(self._message) == "string" and self._message or nil
end

---@param view PokewalkerView
---@return PokewalkerLcdModel
function PokewalkerScreen:_courseModel(view)
  local unlocked = self:_unlockedCourses(view)
  if #unlocked == 0 then
    return {
      page = "course",
      view = { kind = "text", title = "COURSE", box = { "NO COURSES" }, uiFrame = self:_uiFrame() },
    }
  end
  local index = wrapIndex(self._courseCursor, #unlocked)
  local courseId = unlocked[index]
  local course = view.courses[courseId]
  return {
    page = "course",
    index = index,
    count = #unlocked,
    view = {
      kind = "course",
      motif = self:_lcdMotif(view, courseId),
      name = tostring(course.name),
      index = index,
      count = #unlocked,
      uiFrame = self:_uiFrame(),
    },
  }
end

---@param view PokewalkerView
---@return PokewalkerLcdModel
function PokewalkerScreen:_lcdModel(view)
  local phase = self._phase
  if self:_preparing() then
    return { page = "preparing" }
  elseif phase == "box" then
    return { page = "box" }
  elseif phase == "dowsing" then
    local notice = nil
    if self._displaySuspended then
      notice = DISPLAY_NOTICE
    elseif self._activity ~= nil and self._activity:status().error ~= nil then
      notice = SAVE_NOTICE
    end
    return { page = "activity", notice = notice }
  end
  local uiFrame = self:_uiFrame()
  local feedback = self._interaction:sampleFeedback(self._tick)
  local payload = feedback ~= nil and feedback.active and feedback.payload or nil
  if type(payload) == "table" and FEEDBACK_LINES[payload.kind] ~= nil then
    return {
      page = "feedback",
      view = {
        kind = "text",
        box = { FEEDBACK_LINES[payload.kind] },
        backdrop = phase == "home" and self:_homeModel(view).view or nil,
        uiFrame = uiFrame,
      },
    }
  end
  local overlay = self:_overlayText()
  if overlay ~= nil then
    -- The message reads in the firmware's blinking box over the page
    -- it interrupts.
    local pages = paginate(wrapLines(overlay), BOX_ROWS)
    local index = math.min(self._overlayPage, #pages)
    local backdrop = phase == "home" and self:_homeModel(view) or self:_courseModel(view)
    return {
      page = "message",
      index = index,
      count = #pages,
      view = { kind = "text", box = pages[index], prompt = true, backdrop = backdrop.view, uiFrame = uiFrame },
    }
  end
  if phase == "home" then
    return self:_homeModel(view)
  elseif phase == "course" then
    return self:_courseModel(view)
  elseif phase == "result" then
    local lines = self:_resultLines(view)
    local body = {}
    for index = 2, #lines do
      for _, wrapped in ipairs(wrapLines(lines[index])) do
        body[#body + 1] = wrapped
      end
    end
    local pages = paginate(body, LIST_ROWS)
    local index = wrapIndex(self._nav.index, #pages)
    return {
      page = "result",
      index = index,
      count = #pages,
      view = {
        kind = "text",
        title = lines[1],
        rows = pages[index],
        nav = #pages > 1 and { left = "left", right = true } or nil,
        uiFrame = uiFrame,
      },
    }
  end
  return self:_confirmModel(view)
end

-- Pane-space touch targets of the affordances drawn now: the LCD
-- choices (a navigation choice under its own id) and the status alert,
-- or the box picker's own row.
---@param model PokewalkerLcdModel
---@return table<string, { x: number, y: number, width: number, height: number }>
function PokewalkerScreen:_targets(model)
  local targets = {}
  if self._phase == "box" then
    targets.back = RETURN_PLATE
    return targets
  end
  local lcd = PokewalkerDevice.LCD_RECT
  local function onPane(rect)
    return {
      x = lcd.x + rect.x * LCD_SCALE,
      y = lcd.y + rect.y * LCD_SCALE,
      width = rect.width * LCD_SCALE,
      height = rect.height * LCD_SCALE,
    }
  end
  local statusChoice = nil
  if model.actions ~= nil then
    for index, id in ipairs(model.actions) do
      if id == STATUS_CHOICE then
        statusChoice = onPane(PokewalkerPages.choiceRect(model.view --[[@as PokewalkerTextPage]], index))
      elseif id then
        targets[id] = onPane(PokewalkerPages.choiceRect(model.view --[[@as PokewalkerTextPage]], index))
      end
    end
  end
  local alert = model.view ~= nil and PokewalkerPages.alertRect(model.view) or nil
  if alert ~= nil then
    targets[STATUS_CHOICE] = onPane(alert)
  end
  if statusChoice ~= nil then
    if targets[STATUS_CHOICE] == nil then
      targets[STATUS_CHOICE] = statusChoice
    else
      targets[STATUS_CHOICE_ALIAS] = statusChoice
    end
  end
  return targets
end

-- The centre button on a menu item: a paid activity starts (or the
-- firmware's reason shows when it cannot), CONNECT starts its one
-- offered transfer or asks which of two, ITEMS and CARD open their
-- pages, and STATUS takes its offers.
---@param view PokewalkerView
---@param model PokewalkerLcdModel
function PokewalkerScreen:_pickMenuItem(view, model)
  local item = model.item
  if item == "radar" or item == "dowsing" then
    local refusal = self:_activityRefusal(view, item)
    if refusal ~= nil then
      self._nav.error = refusal
    else
      self._interaction:executeCommand({ kind = item }, "keyboard")
    end
    return
  end
  if item == STATUS_CHOICE then
    self:_openNavChoice(STATUS_CHOICE, view, model)
    return
  end
  if item == "connect" then
    local transfers = self:_transfers(view)
    if #transfers == 0 then
      self._nav.error = NOT_NOW
    elseif #transfers == 1 then
      self._interaction:executeCommand({ kind = transfers[1] }, "keyboard")
    else
      self._nav = { page = "connect", index = 1, menuIndex = model.index, parent = "menu" }
      self._choiceCursor = nil
    end
    return
  end
  if item == "items" and #self:_packEntries(view) == 0 then
    self._nav.error = MESSAGE_NO_ITEMS
    return
  end
  self._nav = { page = assert(item, "a menu page names its item"), index = 1, menuIndex = model.index, parent = "menu" }
  self._choiceCursor = nil
end

-- A navigation choice taken on the page `model` presents. The status
-- item, alert, or reward-page choice runs a single offer at once and
-- opens the status choice page for two; the reward page's NO opens
-- the decline question. B from either returns to the page it opened
-- from.
---@param id string STATUS_CHOICE or DECLINE_CHOICE
---@param view PokewalkerView
---@param model PokewalkerLcdModel
function PokewalkerScreen:_openNavChoice(id, view, model)
  local fromMenu = model.page == "menu"
  local nav = {
    page = id,
    index = 1,
    menuIndex = fromMenu and assert(model.index, "a menu page has an index") or self._nav.menuIndex,
    parent = fromMenu and "menu" or "home",
  }
  -- A choice opened from a paged page (CARD, ITEMS) returns there on
  -- B, at the page it opened from.
  if (model.page == "card" or model.page == "items") and model.index ~= nil then
    nav.returnTo = { page = model.page, index = model.index, menuIndex = self._nav.menuIndex }
  end
  if id == DECLINE_CHOICE then
    self._nav, self._choiceCursor = nav, nil
    return
  end
  local offers = self:_statusOffers(view)
  if #offers == 1 then
    self._interaction:executeCommand({ kind = offers[1] }, "keyboard")
  elseif #offers > 1 then
    self._nav, self._choiceCursor = nav, nil
  end
end

-- One device input against the LCD page presented now: a device
-- button ("left"|"center"|"right") or B ("back"). A choice row moves
-- its cursor with the arrows. As on the firmware, the home buttons
-- open the menu (right on its first item, left on its last, centre on
-- CONNECT), the arrows leave the menu past either end and leave CARD and
-- ITEMS from their first page, and any button dismisses a menu
-- reason. B steps back one level.
---@param input "left"|"center"|"right"|"back"
function PokewalkerScreen:_press(input)
  if self._interaction:inputGated() then
    return
  end
  local view = self:_view()
  local model = self:_lcdModel(view)
  if model.page == "message" then
    -- The message reads page by page and leaves after its last page;
    -- B leaves at once.
    if input ~= "back" and model.index < model.count then
      self._overlayPage = model.index + 1
    else
      self._error, self._message, self._overlayPage = nil, nil, 1
    end
    return
  end
  if model.page == "menu" and self._nav.error ~= nil then
    self._nav.error = nil
    return
  end
  if self._socialSequence ~= nil then
    -- The reward sequence pages on the center button only; B leaves
    -- it at once for home. Other buttons are ignored.
    if input == "center" then
      local frames = SOCIAL_FRAMES[self._socialSequence.kind]
      if self._socialSequence.frame >= #frames then
        self._socialSequence = nil
      else
        self._socialSequence.frame = self._socialSequence.frame + 1
      end
    elseif input == "back" then
      self._socialSequence = nil
    end
    return
  end
  if self._socialOffer ~= nil and input ~= "back" and type(self._session.acceptSocialOffer) == "function" then
    -- Any device button accepts the pending offer and is consumed
    -- by the acceptance, like the firmware's home press.
    local kind = self._socialOffer.kind
    local outcome = self._session:acceptSocialOffer(kind, view.revision)
    if outcome.ok then
      self._socialOffer = nil
      self._socialSequence = { kind = kind, frame = 1, result = outcome.result }
      self._error = nil
    else
      self._error = refusalText(outcome.reason, "Social offer failed")
    end
    return
  end
  if input == "back" then
    self._interaction:executeCommand({ kind = "back" }, "keyboard")
    return
  end
  if model.page == "preparing" then
    return
  end
  local actions = model.actions
  local page = model.view
  if actions ~= nil and page ~= nil and page.kind == "text" then
    local cursor = assert(page.cursor, "a choice row has a selected choice")
    if input == "center" then
      local id = actions[cursor] --[[@as string]]
      if id == STATUS_CHOICE or id == DECLINE_CHOICE then
        self:_openNavChoice(id, view, model)
      else
        self._interaction:executeCommand({ kind = id }, "keyboard")
      end
      return
    end
    if #actions > 1 then
      local step = input == "right" and 1 or -1
      repeat
        cursor = wrapIndex(cursor + step, #actions)
      until actions[cursor]
      self._choiceCursor = cursor
      return
    end
  end
  local step = input == "right" and 1 or -1
  if model.page == "home" then
    local index = input == "center" and CONNECT_MENU_INDEX or (input == "left" and #self:_menuItems(view) or 1)
    self._nav = { page = "menu", index = index, menuIndex = index, parent = "home" }
  elseif model.page == "menu" then
    if input == "center" then
      self:_pickMenuItem(view, model)
    elseif model.index + step < 1 or model.index + step > model.count then
      self._nav = homeNav()
    else
      self._nav.index = model.index + step
    end
  elseif model.page == "card" or model.page == "items" then
    if input == "center" then
      self._nav = homeNav()
    elseif input == "left" and model.index == 1 then
      self._interaction:executeCommand({ kind = "back" }, "keyboard")
    else
      self._nav.index = math.min(model.index + step, model.count)
    end
  elseif input ~= "center" then
    if model.count ~= nil then
      local index = wrapIndex(model.index + step, model.count)
      if model.page == "course" then
        self._courseCursor = index
      else
        self._nav.index = index
      end
    end
  elseif model.page == "course" and model.index ~= nil then
    local courseId = self:_unlockedCourses(view)[model.index]
    self._interaction:executeCommand({ kind = "select_course", courseId = courseId }, "keyboard")
  elseif model.page == "result" then
    self._interaction:executeCommand({ kind = "back" }, "keyboard")
  end
end

-- The navigation choice whose published target holds a pane point
-- (the status alert, or the reward page's NO).
---@param x number
---@param y number
---@return string?
function PokewalkerScreen:_navTargetAt(x, y)
  local published = self._publishedView
  local targets = published ~= nil and published.targets --[[@as table<string, MenuSurface.Rect>]] or nil
  for _, entry in ipairs({
    { key = STATUS_CHOICE, id = STATUS_CHOICE },
    { key = DECLINE_CHOICE, id = DECLINE_CHOICE },
    { key = STATUS_CHOICE_ALIAS, id = STATUS_CHOICE },
  }) do
    local rect = targets ~= nil and targets[entry.key] or nil
    if rect ~= nil and x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height then
      return entry.id
    end
  end
  return nil
end

---@param direction string
function PokewalkerScreen:_navigate(direction)
  if self._phase == "box" then
    local horizontal = direction == "left" or direction == "right"
    local side = direction == "right" and "next" or "prev"
    -- Retail box selector: Left/Right on the title (page panel)
    -- switch boxes; the grid's own title links are self-loops.
    if self._grid:kind() == "title" and horizontal then
      self:_pageBox(side)
      return
    end
    local moved = self._grid:move(direction)
    -- The party panel has no title node: a Left/Right its grid keeps
    -- in place pages out of it.
    if moved == nil and horizontal and self._selectedBox == PARTY_PAGE then
      self:_pageBox(side)
      return
    end
    local kind = self._grid:kind()
    if moved ~= nil and (kind == "box" or kind == "party") then
      self._selectedSlot = self._grid:current().index or self._grid:index()
    end
    return
  end
  self:_press((direction == "left" or direction == "up") and "left" or "right")
end

function PokewalkerScreen:_confirmFocused()
  if self._phase ~= "box" then
    self:_press("center")
    return
  end
  local node = self._grid:current()
  if node.kind == "box" or node.kind == "party" then
    self:_pickSlot(self._selectedBox, assert(node.index, "a slot node names its slot"), "keyboard")
  elseif node.kind == "return" then
    self._interaction:executeCommand({ kind = "back" }, "keyboard")
  end
end

---@param event table<string, unknown>
function PokewalkerScreen:_applyEvent(event)
  if self._disposed then
    return
  end
  local kind = event.type
  local x, y = event.x, event.y
  local pointed = type(x) == "number" and type(y) == "number"
  -- The device buttons look pressed while the pointer holds one, and
  -- briefly after its key.
  if kind == "pointer_up" or kind == "pointer_cancel" then
    self._heldButton = nil
  elseif self._phase ~= "box" then
    if kind == "pointer_down" and pointed then
      self._heldButton = PokewalkerDevice.buttonAt(x, y)
    elseif kind == "confirm" or (kind == "navigate" and (event.direction == "left" or event.direction == "right")) then
      self._flashButton = kind == "confirm" and "center" or event.direction --[[@as "left"|"right"]]
      self._flashUntil = self._tick + BUTTON_FLASH_TICKS
    end
  end
  -- During a paid attempt the device buttons are the accessory
  -- buttons: navigate left/right, confirm, and presses on the drawn
  -- buttons latch into this batch's poll payload (flushed by
  -- applyEvents), and cancel stays the host abandon question. One
  -- batch never replays one edge across polls: each batch queues
  -- exactly one payload.
  if self._phase == "dowsing" and self._activity ~= nil then
    local button = kind == "pointer_down" and pointed and PokewalkerDevice.buttonAt(x, y) or nil
    if self:_activityHeld() then
      -- A held attempt (display suspension) rejects every accessory
      -- edge: nothing pressed blind against a held display may
      -- replay when it recovers. Cancel/back fall through below.
      if kind == "navigate" or kind == "confirm" or button ~= nil then
        return
      end
    end
    local edge = button
    if kind == "navigate" and (event.direction == "left" or event.direction == "right") then
      edge = event.direction
    elseif kind == "confirm" then
      edge = "center"
    end
    if edge ~= nil then
      self._edgeBatch = self._edgeBatch or {}
      self._edgeBatch[edge] = true
      return
    end
    if kind == "navigate" then
      return
    end
  end
  if kind == "action" and type(event.action) == "string" then
    self:activateAction(event.action, event)
  elseif kind == "navigate" and type(event.direction) == "string" then
    self:_navigate(event.direction)
  elseif kind == "confirm" then
    self:_confirmFocused()
  elseif kind == "cancel" then
    if self._phase == "box" then
      self._interaction:executeCommand({ kind = "back" }, "keyboard")
    else
      self:_press("back")
    end
  elseif kind == "cancel_outside" then
    self:_dismissOutside()
  elseif kind == "pointer_down" and pointed and self._phase ~= "box" and PokewalkerDevice.buttonAt(x, y) ~= nil then
    self:_press(PokewalkerDevice.buttonAt(x, y) --[[@as "left"|"center"|"right"]])
  elseif kind == "pointer_down" and pointed and self:_navTargetAt(x, y) ~= nil then
    if not self._interaction:inputGated() then
      local view = self:_view()
      self:_openNavChoice(assert(self:_navTargetAt(x, y)), view, self:_lcdModel(view))
    end
  elseif kind == "pointer_down" and pointed and self:_overlayText() ~= nil then
    -- A press on the LCD reads the message page by page, exactly
    -- like the device buttons; B alone dismisses it at once.
    self:_press("center")
  elseif kind == "pointer_down" or kind == "pointer_move" or kind == "pointer_up" then
    if pointed then
      local edge = kind == "pointer_down" and "down" or kind == "pointer_up" and "up" or "move"
      self._interaction:pointer({
        type = edge,
        pointerId = type(event.pointerId) == "string" and event.pointerId or "pointer",
        x = x,
        y = y,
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
  self:_checkSocialOffer()
  -- One preparation pass per update, then the plan publishes around
  -- input. Input may rebuild the cheap interaction plan without
  -- re-preparing.
  local _ = self:_prepareVisuals(nil)
  local view = assert(self:_publish(), "an open companion screen publishes before input")
  local presentation = assert(self._sessionPresentation, "an open companion screen owns its presentation")
  for _, event in ipairs(presentation:mapInput(events, view)) do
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

-- The away companion's walk frame on the firmware's clock: a resting
-- companion alternates its frames every two UI frames, a walking one
-- every UI frame; nil while no companion is away or its frames do not
-- decode.
---@param view PokewalkerView
---@return integer? one-based index into the companion's LCD frames
function PokewalkerScreen:_walkFrameIndex(view)
  local frames = view.active ~= nil and self:_lcdRasters(view).companion or nil
  if frames == nil then
    return nil
  end
  local uiFrame = self:_uiFrame()
  local phase = self:_companionPose().large and math.floor(uiFrame / 2) or uiFrame
  return phase % 2 % #frames + 1
end

-- The device buttons drawn pressed: the one the pointer holds, and one
-- a key just pressed.
---@return { left: boolean?, center: boolean?, right: boolean? }?
function PokewalkerScreen:_pressedButtons()
  local pressed = nil
  if self._heldButton ~= nil then
    pressed = { [self._heldButton] = true }
  end
  if self._flashButton ~= nil and self._tick < self._flashUntil then
    pressed = pressed or {}
    pressed[self._flashButton] = true
  end
  return pressed
end

---@param model PokewalkerLcdModel
---@return table<string, unknown> the published LCD page record
local function lcdStatus(model)
  local lcd = { page = model.page, item = model.item, index = model.index, count = model.count }
  local page = model.view
  lcd.notice = model.notice
  if page ~= nil and page.kind == "text" then
    -- The page's text in reading order: title, rows, message box.
    ---@type string[]
    local lines = {}
    if page.title ~= nil then
      lines[1] = page.title
    end
    for _, row in ipairs(page.rows or {}) do
      if type(row) == "table" then
        lines[#lines + 1] = row.text
      else
        lines[#lines + 1] = row
      end
    end
    for _, line in ipairs(page.box or {}) do
      lines[#lines + 1] = line
    end
    lcd.message = page.message
    lcd.lines = lines
    lcd.choices = page.choices
    lcd.cursor = page.cursor
    lcd.selected = model.actions ~= nil and page.cursor ~= nil and model.actions[page.cursor] or nil
  elseif page ~= nil and page.kind == "items" then
    lcd.lines = { page.name }
  elseif page ~= nil and page.kind == "social" then
    lcd.message = page.lowerMessage
    lcd.lines = {}
    lcd.feeling = page.feeling
  elseif page ~= nil and page.kind == "home" then
    lcd.feeling = page.feeling
    lcd.steps = page.steps
    lcd.caught = page.caught
    lcd.carried = page.carried
  elseif page ~= nil and page.kind == "menu" then
    lcd.error = page.error
  end
  if page ~= nil and page.kind ~= "course" and page.kind ~= "notice" then
    lcd.alert = page.alert
  end
  return lcd
end

---@param view PokewalkerView
---@return table<string, unknown> the published semantic status
---@return PokewalkerLcdModel the LCD page it presents
function PokewalkerScreen:_domainStatus(view)
  local actions = self:_actions(view)
  local model = self:_lcdModel(view)
  local targets = self:_targets(model)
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
    local rect = PokewalkerDevice.LCD_RECT
    activity.rect = { x = rect.x, y = rect.y, width = rect.width, height = rect.height }
  end
  return {
    mode = view.mode,
    activity = activity,
    sessionMode = view.mode,
    sourceStatus = view.sourceStatus,
    status = view.sourceStatus,
    actions = actions,
    targets = targets,
    lcd = lcdStatus(model),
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
    width = WIDTH,
    height = HEIGHT,
  },
    model
end

-- Builds the admitted leaf token for the current phase: the device face
-- and its LCD, with invisible controls over the drawn LCD choices
-- (device buttons route by PokewalkerDevice hit testing). The box
-- picker publishes its storage workspace plan instead.
---@param view PokewalkerView
---@param status table<string, unknown>
---@return MenuSurface.Plan
function PokewalkerScreen:_buildMenuPlan(view, status)
  if self._phase == "box" then
    local storageView = self._boxPicker:view(view, self._selectedBox, self._grid, self._boxScrollDirection)
    status.storageView = storageView
    return storageView.menuPlan --[[@as MenuSurface.Plan]]
  end
  local children = {}
  local function add(node)
    children[#children + 1] = node
  end
  do
    add(MenuSurface.custom({
      layer = "scene",
      name = "walkerDevice",
      rect = { x = 0, y = 0, width = WIDTH, height = HEIGHT },
      -- The device buttons dim exactly while their accessory edges are
      -- rejected (a held display).
      value = {
        dimmed = self._phase == "dowsing" and self._displaySuspended,
        pressed = self:_pressedButtons(),
      },
    }))
    local lcd = PokewalkerDevice.LCD_RECT
    local lcdRect = { x = lcd.x, y = lcd.y, width = lcd.width, height = lcd.height }
    add(MenuSurface.custom({
      layer = "scene",
      name = "walkerLcd",
      rect = lcdRect,
      value = { rect = lcdRect, notice = self._displaySuspended and DISPLAY_NOTICE or nil },
    }))
    local targets = status.targets --[[@as table<string, MenuSurface.Rect>]]
    local ids = {}
    for id in pairs(targets) do
      ids[#ids + 1] = id
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
      -- Navigation choices route by hit testing, like the device buttons.
      if id ~= STATUS_CHOICE and id ~= STATUS_CHOICE_ALIAS and id ~= DECLINE_CHOICE then
        add(MenuSurface.control({
          id = "action:" .. id,
          layer = "rows",
          rect = targets[id],
          action = { kind = id },
          gesture = "activateOnDown",
          focusable = false,
        }))
      end
    end
  end
  -- Stage subset of the one bound command set: this phase's plan admits
  -- only the kinds its actions already offer.
  local stageCommands = {}
  for _, kind in
    ipairs(status.actions --[[@as string[] ]])
  do
    stageCommands[kind] = self._commands[kind]
  end
  return MenuSurface.build(LAYERS, MenuSurface.group({ children = children }), {
    commands = stageCommands,
    textRoles = { ui = true },
    customOps = { walkerDevice = true, walkerLcd = true },
  })
end

-- The revision identity of everything the published plan paints: when
-- none of it changed, publication is a cache hit and neither the plan
-- nor the host candidate is rebuilt.
---@param view PokewalkerView
---@return string
function PokewalkerScreen:_planKey(view)
  local active = view.active
  -- The feedback state is part of the published snapshot: a feedback
  -- sequence expiring on a static frame must republish instead of
  -- leaving the cached plan stale.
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
    self._nav.page,
    tostring(self._nav.index),
    tostring(self._nav.error),
    tostring(self._choiceCursor),
    tostring(self._overlayPage),
    -- Only a confirmation pages its notice over time.
    tostring(self._noticeText ~= nil and self._phase:find("^confirm_") ~= nil and self:_noticePage() or nil),
    tostring(self._grid:kind()),
    tostring(self._grid:index()),
    tostring(self._message),
    tostring(self._error),
    tostring(self._pendingCommit ~= nil),
    tostring(view.sourceStatus),
    tostring(view.sourcePending),
    tostring(view.lifetimeSteps),
    tostring(view.lifetimeWatts),
    tostring(active ~= nil and active.steps or -1),
    tostring(active ~= nil and active.courseId or -1),
    -- Every LCD page blinks or bobs on the UI frame; the box picker and
    -- an open activity present their own frames.
    tostring(self._phase ~= "box" and self._phase ~= "dowsing" and self:_uiFrame() or nil),
    tostring(self._tick < self._walkingUntil),
    tostring(self._heldButton) .. tostring(self._tick < self._flashUntil and self._flashButton or nil),
    tostring(view.catalogRevision),
    tostring(self._walkerCatalogRevision),
    tostring(self._iconPreparedKey),
    tostring(self._recallRecoveryOffered),
    tostring(self._recallLatchedLastGood),
    feedbackKey,
    tostring(self._recallResult ~= nil),
    tostring(active ~= nil and active.watts or -1),
    tostring(active ~= nil and active.dailySteps or -1),
    tostring(active ~= nil and type(active.items) == "table" and #active.items or -1),
    tostring(active ~= nil and type(active.catches) == "table" and #active.catches or -1),
    tostring(active ~= nil and active.pendingReward ~= nil),
    tostring(active ~= nil and active.activity ~= nil),
    tostring(self._socialOffer ~= nil and self._socialOffer.kind or nil),
    tostring(self._socialSequence ~= nil and (self._socialSequence.kind .. ":" .. self._socialSequence.frame) or nil),
    tostring(self:_activityReady()),
    tostring(self._lcdCatalogRevision),
    tostring(self._displaySuspended),
    tostring(active ~= nil and active.dailyFresh == true or nil),
    activityKey,
  }, "|")
end

-- Composes an LCD page and uploads it into the presented image. An
-- open activity uploads its own frames instead; a page that cannot be
-- realized (no LCD art, or a host that refused the image) leaves the
-- LCD blank rather than failing the screen.
---@param page PokewalkerPage
---@return boolean
function PokewalkerScreen:_presentPage(page)
  local compositor = self:_lcdCompositorInstance()
  if compositor == nil or not self:_stageLcdImage() then
    self._displaySuspended = true
    return false
  end
  if not self:_uploadLcdFrame(PokewalkerPages.compose(compositor, page)) then
    self._displaySuspended = true
    return false
  end
  self._displaySuspended = false
  return true
end

---@return table<string, unknown>? the newly published view snapshot
function PokewalkerScreen:_publish()
  if self._disposed then
    return self._publishedView
  end
  if self._closed then
    return (self:_domainStatus(self:_view()))
  end
  local view = self:_view()
  local notice = self:_notice()
  if notice ~= self._noticeText then
    self._noticeText, self._noticeSince = notice, self._tick
  end
  local steps = view.active ~= nil and view.active.steps or nil
  if steps ~= nil and self._seenSteps ~= nil and steps > self._seenSteps then
    self._walkingUntil = self._tick + WALKING_TICKS
  end
  self._seenSteps = steps
  self:_advanceHomeAnim(view)
  local measurement = self._measureDisplay()
  local publishKey = self:_planKey(view) .. "|" .. measurement.signature
  local suspendedRetry = self._phase ~= "dowsing" and self._displaySuspended
  if not suspendedRetry and publishKey == self._publishKey and self._publishedView ~= nil then
    return self._publishedView
  end
  local status, model = self:_domainStatus(view)
  if model.view ~= nil then
    if not self:_presentPage(model.view) then
      model.notice = DISPLAY_NOTICE
      if type(status.lcd) == "table" then
        status.lcd.notice = DISPLAY_NOTICE
      end
    end
  end
  status.visualFrameIndex = self:_walkFrameIndex(view)
  local menuPlan = self:_buildMenuPlan(view, status)
  status.menuPlan = menuPlan
  status.walk = view
  local function renderPlan(resources, _view, plan)
    self:_renderLeaf(resources or {}, _view, plan)
  end
  status.renderPlan = renderPlan
  local presentation = assert(self._sessionPresentation, "a live companion screen owns its presentation")
  local candidate, adoptHost = presentation:prepare(measurement, status)
  local content = candidate.content
  assert(
    type(content) == "table" and content.menuPlan == menuPlan,
    "the companion host candidate carries the admitted leaf plan"
  )
  -- The box picker's workspace also admits the storage command kinds
  -- its controls carry.
  local allowedKinds = status.actions --[[@as string[] ]]
  if status.storageView ~= nil then
    allowedKinds = {}
    for _, kind in
      ipairs(status.actions --[[@as string[] ]])
    do
      allowedKinds[#allowedKinds + 1] = kind
    end
    for kind in pairs(self._boxPicker.commands) do
      allowedKinds[#allowedKinds + 1] = kind
    end
  end
  local adoptMenu = self._interaction:preparePublish(menuPlan, { allowedKinds = allowedKinds })
  adoptHost()
  adoptMenu()
  status.presentation = candidate
  self._publishedView = status
  self._publishKey = publishKey
  return status
end

-- Paints the box picker's storage workspace through the retail
-- renderer in the device pane's placement, stepping its presentation
-- animation once per drawn frame. A picker entered afresh forgets the
-- renderer's previous presentation session.
---@param view table<string, unknown>
---@param plan table<string, unknown>
function PokewalkerScreen:_renderBoxPicker(view, plan)
  local renderer = self._storageRenderer
  local pane = type(plan) == "table" and type(plan.panes) == "table" and plan.panes[1] or nil
  if renderer == nil or type(pane) ~= "table" then
    return
  end
  if not self._boxDrawn then
    renderer:beginSession()
    self._boxDrawn = true
  end
  local storageView = view.storageView
  local animated = renderer:stepAnimation(storageView)
  renderer:drawPane(storageView, { icons = self._iconProvider }, "lower", pane.placement, animated, view.menuPlan)
end

-- Paints the published leaf plan: the device face and the presented
-- LCD image at the LCD rectangle, or the box picker's workspace.
---@param resources table<string, unknown>
---@param view table<string, unknown>
---@param plan table<string, unknown>
function PokewalkerScreen:_renderLeaf(resources, view, plan)
  if view.storageView ~= nil then
    self:_renderBoxPicker(view, plan)
    return
  end
  self._boxDrawn = false
  local graphics = (type(resources.graphics) == "table" and resources.graphics) or self._graphics
  if graphics == nil and type(_G.love) == "table" and type(_G.love.graphics) == "table" then
    graphics = _G.love.graphics
  end
  if graphics == nil or type(graphics.rectangle) ~= "function" then
    return
  end
  local textRenderer = (type(resources.textRenderer) == "table" and resources.textRenderer) or self._textRenderer
  ---@param op table<string, unknown>
  local function customOp(op)
    local value = op.value --[[@as table<string, unknown>]]
    local rect = (type(value) == "table" and type(value.rect) == "table" and value.rect) or op.rect
    if type(rect) ~= "table" then
      return
    end
    if op.name == "walkerDevice" then
      PokewalkerDevice.draw(graphics, { pressed = value.pressed, dimmed = value.dimmed == true })
    elseif op.name == "walkerLcd" then
      local image = self._lcdImage
      if image ~= nil and self._lcdImageFrame ~= nil and not self._displaySuspended then
        graphics.setColor(1, 1, 1, 1)
        graphics.draw(image, rect.x, rect.y, 0, rect.width / 96, rect.height / 64)
      else
        -- No realized frame (or a suspended display that must not show
        -- a stale one as live): a blank LCD stands in, saying why when
        -- the display is held.
        local blank = PokewalkerDevice.LCD_SHADES[1]
        graphics.setColor(blank[1], blank[2], blank[3], 1)
        graphics.rectangle("fill", rect.x, rect.y, rect.width, rect.height)
        graphics.setColor(1, 1, 1, 1)
        if type(value.notice) == "string" and textRenderer ~= nil and type(textRenderer.drawText) == "function" then
          textRenderer:drawText(value.notice, rect.x + 8, rect.y + math.floor(rect.height / 2) - 8)
        end
      end
      PokewalkerDevice.drawOverlay(graphics)
    end
  end
  local painter = { custom = customOp }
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
    return (self:_domainStatus(self:_view()))
  end
  if self._publishedView ~= nil then
    return self._publishedView
  end
  local published = self:_publish()
  if published ~= nil then
    return published
  end
  return (self:_domainStatus(self:_view()))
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
  self:_releaseLcdImage()
  self._interaction:publish(nil)
  if self._sessionPresentation ~= nil then
    self._sessionPresentation:dispose()
    self._sessionPresentation = nil
  end
  self._publishedView = nil
  if self._ownsStorageRenderer and self._storageRenderer ~= nil then
    self._storageRenderer:dispose()
  end
  self._storageRenderer = nil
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
