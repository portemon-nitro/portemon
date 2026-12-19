-- Standalone companion route input and picker availability: real touch
-- contacts and gamepad edges reach the composed screen through the same
-- semantic actions as keyboard/mouse (App drops synthesized mouse events
-- for touches, so touch callbacks are the only mobile path), the picker
-- window follows focus over a long save list, and recovery-only devices
-- offer exactly the away saves. Headless: in-memory stores and a
-- recording screen stand in for the device and the GPU-backed leaf.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local Fixture = require("tests.support.PokewalkerFixture")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local MenuSurface = require("libs.ui.src.MenuSurface")

local T = {}

local function modeModule()
  local ok, module = pcall(require, "app.src.pokewalker.PokewalkerMode")
  Assert.isTrue(ok, "the standalone companion route must exist: " .. tostring(module))
  return module
end

local function readySource()
  local source = { status = "ready", total = 0, streamId = "stream-mode-test", simulated = true }
  function source:snapshot()
    return {
      status = self.status,
      streamId = self.streamId,
      total = self.total,
      sampledAt = 1704067200,
      historyGap = false,
      simulated = self.simulated,
    }
  end
  function source:refresh()
    return false
  end
  function source:requestPermission()
    return self.status
  end
  return source
end

local function emptyStore()
  local store = {}
  function store:listMetadata()
    return {}
  end
  function store:load()
    return nil
  end
  function store:save()
    return true
  end
  function store:publishFirst()
    return true
  end
  function store:reserve()
    return "save-unused"
  end
  return store
end

local function newMode(store, source)
  return modeModule().new({
    versionId = "heartgold",
    cacheFs = CacheFs.forVersion("heartgold", FakeCache.new()),
    store = store or emptyStore(),
    stepSource = source or readySource(),
    origin = "title",
    width = 640,
    height = 480,
    displayContext = Fixture.displayContext(),
    onResult = function() end,
  })
end

local function recordingScreen()
  local screen = { events = {} }
  function screen:applyEvents(events)
    for _, event in ipairs(events) do
      self.events[#self.events + 1] = event
    end
  end
  function screen:updateFixed(events)
    self:applyEvents(events)
  end
  function screen:cancelPointerCapture() end
  function screen:dispose() end
  return screen
end

function T.touch_and_gamepad_edges_reach_the_open_screen()
  local mode = newMode()
  local screen = recordingScreen()
  mode._screen = screen

  mode:touchpressed(7, 100, 120)
  mode:touchmoved(7, 110, 130)
  mode:touchreleased(7, 110, 130)
  mode:gamepadpressed(nil, "dpdown")
  mode:gamepadpressed(nil, "a")
  mode:gamepadpressed(nil, "b")

  Assert.equal(#screen.events, 6, "every touch and gamepad edge reaches the screen")
  Assert.equal(screen.events[1].type, "pointer_down", "touch press maps to pointer_down")
  Assert.equal(screen.events[1].pointerId, "touch:7", "touch identity follows the Main Menu scheme")
  Assert.equal(screen.events[2].type, "pointer_move", "touch drag maps to pointer_move")
  Assert.equal(screen.events[3].type, "pointer_up", "touch release maps to pointer_up")
  Assert.equal(screen.events[4].type, "navigate", "dpad maps to navigation")
  Assert.equal(screen.events[4].direction, "down", "dpad down direction survives")
  Assert.equal(screen.events[5].type, "confirm", "gamepad A confirms")
  Assert.equal(screen.events[6].type, "cancel", "gamepad B cancels")
  mode:dispose()
end

-- Held-key autorepeat is not a semantic edge: retail acts on the
-- new-press bitmask only, so a repeat arriving after a transition
-- must never confirm the next prompt.
function T.keyboard_autorepeat_never_reaches_the_screen_or_picker()
  local mode = newMode()
  local screen = recordingScreen()
  mode._screen = screen

  mode:keypressed("return", "return", true)
  mode:keypressed("escape", "escape", true)
  mode:keypressed("down", "down", true)
  Assert.equal(#screen.events, 0, "held-key repeats produce no semantic events")

  mode:keypressed("return", "return", false)
  Assert.equal(#screen.events, 1, "a genuine press still confirms")
  Assert.equal(screen.events[1].type, "confirm", "the genuine press maps to confirm")
  mode:dispose()
end

-- A screen-composition failure after the session opened must return
-- to the picker with the half-open session closed, not crash the
-- route or leak an invisible live session.
function T.composition_failure_closes_the_session_and_stays_in_the_picker()
  local MonCache = require("libs.assets.src.MonCache")
  local ItemCache = require("libs.assets.src.ItemCache")
  local PokewalkerSession = require("game.hgss.src.pokewalker.PokewalkerSession")
  local PokewalkerComposition = require("game.hgss.src.pokewalker.PokewalkerComposition")
  local FieldFontLoader = require("libs.hgss.src.ui.FieldFontLoader")
  local originalFontLoad = FieldFontLoader.load
  local originalMonLoad = MonCache.loadCatalog
  local originalItemLoad = ItemCache.loadCatalog
  local originalOpenOffline = PokewalkerSession.openOffline
  local originalCompose = PokewalkerComposition.open
  local fakeSession = { closed = false }
  function fakeSession:close()
    self.closed = true
  end
  MonCache.loadCatalog = function()
    return { species = {}, moves = {}, abilities = {}, growthCurves = {}, version = { language = "en" } }
  end
  ItemCache.loadCatalog = function()
    return { items = {}, pockets = {}, pocketNames = {} }
  end
  FieldFontLoader.load = function()
    return { charmap = {} }
  end
  PokewalkerSession.openOffline = function()
    return fakeSession
  end
  PokewalkerComposition.open = function()
    error("walker art pool exploded", 0)
  end
  local mode = newMode()
  local opened = mode:_openEntry({ saveId = "save-1", versionId = "heartgold", active = true })
  FieldFontLoader.load = originalFontLoad
  MonCache.loadCatalog = originalMonLoad
  ItemCache.loadCatalog = originalItemLoad
  PokewalkerSession.openOffline = originalOpenOffline
  PokewalkerComposition.open = originalCompose

  Assert.isFalse(opened, "the failed composition does not open the screen")
  Assert.isTrue(fakeSession.closed, "the just-opened session is closed on composition failure")
  Assert.isNil(mode:selectedSaveId(), "no save stays selected after the failed open")
  Assert.isNil(mode._session, "no half-open session leaks into the picker")
  Assert.isTrue(
    tostring(mode._error):find("walker art pool exploded", 1, true) ~= nil,
    "the picker explains the composition failure"
  )
  mode:dispose()
end

function T.standalone_screen_measures_the_whole_drawable_and_follows_resizes()
  local MonCache = require("libs.assets.src.MonCache")
  local ItemCache = require("libs.assets.src.ItemCache")
  local PokewalkerSession = require("game.hgss.src.pokewalker.PokewalkerSession")
  local PokewalkerComposition = require("game.hgss.src.pokewalker.PokewalkerComposition")
  local FieldFontLoader = require("libs.hgss.src.ui.FieldFontLoader")
  local originalFontLoad = FieldFontLoader.load
  local originalMonLoad = MonCache.loadCatalog
  local originalItemLoad = ItemCache.loadCatalog
  local originalOpenOffline = PokewalkerSession.openOffline
  local originalCompose = PokewalkerComposition.open
  local fakeSession = {}
  function fakeSession:close() end
  MonCache.loadCatalog = function()
    return { species = {}, moves = {}, abilities = {}, growthCurves = {}, version = { language = "en" } }
  end
  ItemCache.loadCatalog = function()
    return { items = {}, pockets = {}, pocketNames = {} }
  end
  FieldFontLoader.load = function()
    return { charmap = {} }
  end
  PokewalkerSession.openOffline = function()
    return fakeSession
  end
  local composed = nil
  PokewalkerComposition.open = function(opts)
    composed = opts
    return recordingScreen()
  end
  local mode = newMode()
  local opened = mode:_openEntry({ saveId = "save-1", versionId = "heartgold", active = true })
  FieldFontLoader.load = originalFontLoad
  MonCache.loadCatalog = originalMonLoad
  ItemCache.loadCatalog = originalItemLoad
  PokewalkerSession.openOffline = originalOpenOffline
  PokewalkerComposition.open = originalCompose

  Assert.isTrue(opened, "the entry opens the companion screen")
  local measureDisplay = assert(composed, "the route composes the screen").measureDisplay
  local first = measureDisplay()
  Assert.equal(first.width, 640, "the screen measures the whole host drawable width")
  Assert.equal(first.height, 480, "the screen measures the whole host drawable height")
  mode:resize(1280, 720)
  local resized = measureDisplay()
  Assert.equal(resized.width, 1280, "a resize re-measures the drawable width")
  Assert.equal(resized.height, 720, "a resize re-measures the drawable height")
  mode:dispose()
end

local function pickerEntry(saveId, actionable, extra)
  local entry = {
    saveId = saveId,
    versionId = "heartgold",
    playerName = "TRAINER",
    actionable = actionable,
    active = false,
    error = not actionable and "Not yet eligible for the companion" or nil,
  }
  for key, value in pairs(extra or {}) do
    entry[key] = value
  end
  return entry
end

-- The host point at the centre of a save card's touchable rectangle,
-- mapped through the picker's published logical placement.
local function cardCentre(plan, placement, saveId)
  local target = MenuSurface.targetById(plan, "save:" .. saveId)
  local rect = assert(target and target.hitRect, "the save card publishes a touchable rectangle: " .. saveId)
  local x, y = rect.x + rect.width / 2, rect.y + rect.height / 2
  local hit = MenuSurface.hitTest(plan, x, y)
  Assert.equal(hit and hit.id, "save:" .. saveId, "the card centre hits its own card")
  return LayoutGeometry.logicalToHost(placement, x, y)
end

function T.picker_lays_out_save_cards_on_the_main_menu_viewport()
  local mode = newMode()
  local selected = {}
  function mode:select(saveId)
    selected[#selected + 1] = saveId
  end
  mode._entries = { pickerEntry("save-a", true), pickerEntry("save-b", true) }
  mode._pickerFocus = "save-a"
  local plan, placement = mode:pickerPlan()
  Assert.notNil(plan, "the picker publishes its plan")
  Assert.equal(placement.scale, math.min(3, 640 / 256, 480 / 192), "the picker scales like the Main Menu")
  Assert.equal(placement.logicalWidth, 640 / placement.scale, "the logical viewport spans the host width")
  Assert.equal(placement.logicalHeight, 480 / placement.scale, "the logical viewport spans the host height")
  local first = assert(MenuSurface.targetById(plan, "save:save-a")).hitRect
  local second = assert(MenuSurface.targetById(plan, "save:save-b")).hitRect
  Assert.equal(first.height, 84, "a save card is a Main Menu card tall")
  Assert.equal(second.y - (first.y + first.height), 6, "save cards stack with the Main Menu gap")
  local x, y = cardCentre(plan, placement, "save-b")
  mode:touchpressed(3, x, y)
  Assert.equal(selected[1], "save-b", "a touch on a card selects its save")
  x, y = cardCentre(plan, placement, "save-a")
  mode:mousepressed(x, y, 1)
  Assert.equal(selected[2], "save-a", "a click on a card selects its save")
  mode:dispose()
end

-- The drawn ops of one picker plan by custom name: each save card's
-- painted rect (also for cards that publish no touch rect) and the
-- list's scroll marks.
local function drawnOps(plan)
  local cards, marks = {}, nil
  MenuSurface.emit(plan, "cards", {
    custom = function(op)
      if op.name == "saveCard" then
        cards[op.value.saveId] = op.rect
      elseif op.name == "scrollMarks" then
        marks = op.value
      end
    end,
  })
  return cards, marks
end

function T.unusable_save_card_is_not_selectable()
  local mode = newMode()
  local selected = {}
  function mode:select(saveId)
    selected[#selected + 1] = saveId
  end
  mode._entries = { pickerEntry("save-ok", true), pickerEntry("save-blocked", false), pickerEntry("save-next", true) }
  mode._pickerFocus = "save-ok"
  local plan, placement = mode:pickerPlan()
  local blocked = assert(MenuSurface.targetById(plan, "save:save-blocked"), "the unusable save still shows its card")
  Assert.isFalse(blocked.touchable, "the unusable card is not touchable")
  local rect = assert(drawnOps(plan)["save-blocked"], "the unusable card is drawn")
  local centreX, centreY = rect.x + rect.width / 2, rect.y + rect.height / 2
  Assert.isNil(MenuSurface.hitTest(plan, centreX, centreY), "the unusable card's centre hits nothing")
  mode:touchpressed(4, LayoutGeometry.logicalToHost(placement, centreX, centreY))
  Assert.equal(#selected, 0, "a tap on the unusable card opens nothing")
  Assert.equal(mode._pickerFocus, "save-ok", "a tap on the unusable card leaves focus unchanged")
  Assert.isNil(mode._error, "a tap on the unusable card raises no route error")
  Assert.equal(mode:view().picker[2].error, "Not yet eligible for the companion", "the unusable card keeps its reason")
  mode:keypressed("down")
  Assert.equal(mode._pickerFocus, "save-next", "keyboard focus skips the unusable card")
  mode:keypressed("up")
  Assert.equal(mode._pickerFocus, "save-ok", "keyboard focus skips it on the way back")
  mode:dispose()
end

function T.picker_notice_height_fits_long_wrapped_messages_inside_the_drawable()
  local mode = newMode()
  mode._entries = { pickerEntry("save-a", true) }
  mode._pickerFocus = "save-a"
  mode._error = string.rep("A long companion failure message ", 6)
  local plan, placement = mode:pickerPlan()
  local notice, viewport = nil, nil
  MenuSurface.emit(plan, "cards", {
    custom = function(op)
      if op.name == "notice" then
        notice = op
      end
    end,
  })
  Assert.notNil(notice, "the error notice publishes geometry")
  Assert.isTrue(
    notice.rect.y >= 0 and notice.rect.y + notice.rect.height <= placement.logicalHeight,
    "the notice stays inside the logical drawable"
  )
  Assert.isTrue(notice.rect.height > 44, "a wrapped multi-line notice grows beyond the old fixed height")
  local target = MenuSurface.targetById(plan, "save:save-a")
  Assert.notNil(target, "cards still publish above a bounded notice")
end

function T.picker_surfaces_preparation_failure_instead_of_looping_silently()
  local mode = newMode()
  mode._assetRuntime = { preparationQueue = {}, decoded = {} }
  mode:_preparePicker(1)
  Assert.isTrue(
    type(mode._pickerError) == "string" and mode._pickerError:find("unavailable", 1, true) ~= nil,
    "a failed picker resource preparation is diagnosed"
  )
  local view = mode:view()
  Assert.isTrue(tostring(view.error):find("unavailable", 1, true) ~= nil, "the picker view exposes that failure")
  mode:dispose()
end

function T.picker_window_follows_focus_over_a_long_save_list()
  local mode = newMode()
  local entries = {}
  for index = 1, 30 do
    entries[index] = pickerEntry("save-" .. index, true)
  end
  mode._entries = entries
  mode._pickerFocus = "save-30"
  local plan, placement = mode:pickerPlan()
  local head = MenuSurface.targetById(plan, "save:save-1")
  Assert.isTrue(head == nil or head.hitRect == nil, "the head of the list scrolled out of reach")
  local _, marks = drawnOps(plan)
  Assert.notNil(marks and marks.up, "content above the window shows the up mark")
  Assert.isNil(marks.down, "nothing below the focused tail shows no down mark")
  local selected = nil
  function mode:select(saveId)
    selected = saveId
  end
  local x, y = cardCentre(plan, placement, "save-30")
  mode:touchpressed(5, x, y)
  Assert.equal(selected, "save-30", "the focused tail save is inside the window and touchable")
  mode:keypressed("up")
  mode:keypressed("up")
  plan, placement = mode:pickerPlan()
  x, y = cardCentre(plan, placement, "save-28")
  mode:touchpressed(6, x, y)
  Assert.equal(selected, "save-28", "the window follows focus back up the list")
  mode:dispose()
end

function T.cross_version_save_refuses_without_its_matching_context()
  local world = Fixture.newWorld({ total = 0 })
  local saveId = world.store:reserve()
  local record = Fixture.copy(world.record)
  record.saveId = saveId
  record.scripts = { environments = {}, instances = {}, tasks = {} }
  world.store:publishFirst(record)

  -- Origin is soulsilver while the only save is heartgold: selection
  -- must record a one-shot version request for the App (never borrow
  -- the origin cache, never execute the transition itself).
  local mode = modeModule().new({
    versionId = "soulsilver",
    cacheFs = CacheFs.forVersion("soulsilver", FakeCache.new()),
    store = world.store,
    stepSource = readySource(),
    origin = "title",
    width = 640,
    height = 480,
    displayContext = Fixture.displayContext(),
    onResult = function() end,
  })
  mode:select(saveId)
  Assert.isNil(mode:selectedSaveId(), "no session opens on a foreign version context")
  local request = mode:takePendingVersionRequest()
  Assert.notNil(request, "the foreign selection records a version request")
  Assert.equal(request.versionId, "heartgold", "the request names the save's version")
  Assert.equal(request.saveId, saveId, "the request names the exact save")
  Assert.isNil(mode:takePendingVersionRequest(), "the request is delivered exactly once")
  Assert.isTrue(
    type(mode._error) == "string" and mode._error:find("heartgold", 1, true) ~= nil,
    "the refusal names the missing version"
  )
  Assert.notNil(mode:view().picker, "the picker stays after the refusal")
  Assert.equal(world.wrappedStore.saves, 0, "the refusal writes nothing")
  mode:dispose()
end

function T.explicit_initial_save_takes_precedence_over_picker_heuristics()
  local world = Fixture.newWorld({ total = 0 })
  local saveId = world.store:reserve()
  local record = Fixture.copy(world.record)
  record.saveId = saveId
  record.scripts = { environments = {}, instances = {}, tasks = {} }
  world.store:publishFirst(record)
  -- A resumed intent names its exact save: a foreign initial save
  -- records only its version request, and an unknown initial save
  -- never falls back to the single-save auto-open.
  local foreign = modeModule().new({
    versionId = "soulsilver",
    cacheFs = CacheFs.forVersion("soulsilver", FakeCache.new()),
    store = world.store,
    stepSource = readySource(),
    origin = "shortcut",
    initialSaveId = saveId,
    width = 640,
    height = 480,
    displayContext = Fixture.displayContext(),
    onResult = function() end,
  })
  Assert.isNil(foreign:selectedSaveId(), "no session opens during construction")
  local request = foreign:takePendingVersionRequest()
  Assert.notNil(request, "the foreign initial save records its request")
  Assert.equal(request.saveId, saveId, "the exact requested save rides the request")
  foreign:dispose()

  local missing = modeModule().new({
    versionId = "heartgold",
    cacheFs = CacheFs.forVersion("heartgold", FakeCache.new()),
    store = world.store,
    stepSource = readySource(),
    origin = "shortcut",
    initialSaveId = "save-that-does-not-exist",
    width = 640,
    height = 480,
    displayContext = Fixture.displayContext(),
    onResult = function() end,
  })
  Assert.isNil(missing:selectedSaveId(), "an unknown initial save is never substituted")
  Assert.notNil(missing:view().picker, "the picker stays for an unknown initial save")
  Assert.equal(world.wrappedStore.saves, 0, "the refusal writes nothing")
  missing:dispose()
end

function T.recovery_only_source_offers_only_the_away_save()
  local world = Fixture.newWorld({ total = 0 })
  local store = world.store
  local idleId = store:reserve()
  local idleRecord = Fixture.copy(world.record)
  idleRecord.saveId = idleId
  idleRecord.scripts = { environments = {}, instances = {}, tasks = {} }
  store:publishFirst(idleRecord)

  -- The away variant carries a validated walker bucket over the same
  -- record body, exactly as a saved stroll would persist.
  local awayId = store:reserve()
  local awayRecord = Fixture.copy(world.record)
  local trioEncounter = Fixture.courses()[0].encounters[1]
  local bucket = {
    version = 4,
    eventLog = {},
    unlockedCourses = { 0, 1 },
    lifetimeSteps = 5,
    lifetimeWatts = 0,
    hourStart = 0,
    hourSteps = 0,
    hourStreamId = false,
    hourStreamTotal = 0,
    lastSocialAt = 0,
    companionSince = 0,
    bonusReceipts = {},
    active = {
      mon = Fixture.copy(world.boxedMon),
      originalBox = 0,
      courseId = 0,
      steps = 5,
      checkpoint = { streamId = "stream-mode-test", total = 0 },
      historyGap = false,
      watts = 0,
      dayStart = false,
      dailySteps = 0,
      encounters = { trioEncounter, trioEncounter, trioEncounter },
      encounterSeed = 424242,
      nextActivityId = 1,
      items = {},
      catches = {},
    },
  }
  awayRecord.pokewalker = Fixture.stateModule().validateBucket(bucket)
  awayRecord.pokewalker.active.checkpoint = { streamId = "stream-mode-test", total = 0 }
  awayRecord.saveId = awayId
  awayRecord.scripts = { environments = {}, instances = {}, tasks = {} }
  store:publishFirst(awayRecord)

  local unavailable = readySource()
  unavailable.status = "unavailable"
  unavailable.simulated = false
  local mode = newMode(store, unavailable)
  local view = mode:view()
  Assert.notNil(view.picker, "the recovery-only device still shows its picker")
  local awayEntry, idleEntry = nil, nil
  for _, entry in ipairs(view.picker) do
    if entry.saveId == awayId then
      awayEntry = entry
    elseif entry.saveId == idleId then
      idleEntry = entry
    end
  end
  Assert.notNil(awayEntry, "the away save enumerates")
  Assert.isTrue(awayEntry.actionable, "the away save stays actionable for recovery")
  Assert.notNil(idleEntry, "the idle save enumerates")
  Assert.isFalse(idleEntry.actionable, "an idle save cannot depart without a source")
  Assert.isTrue(
    type(idleEntry.error) == "string" and idleEntry.error:find("unavailable", 1, true) ~= nil,
    "the idle save carries the honest disabled reason"
  )
  mode:dispose()
end

-- Actual-App composition guards: the mode records a foreign-edition
-- request during construction, the App publishes the mode first and
-- only then consumes the request at its state-transition boundary -
-- retiring the mode through setState before the epoch owner installs
-- the new loading state, so the obsolete picker can never overwrite
-- the new epoch (R01). A cold shortcut intent with no version yet
-- survives the required game chooser, while a targeted intent dies
-- there (R09).
local APP_FIELDS = {
  "state",
  "_walkerMode",
  "_pendingWalkerOpen",
  "_importAttempt",
  "importer",
  "_pendingIconData",
  "_nativeWalker",
  "selectedVersionId",
  "_selectVersion",
  "_ensureAssetRuntime",
  "_newGameSelectState",
  "_ensureUpdater",
  "_walkerLaunchRefusal",
  "_walkerNoticeText",
  "_walkerNoticeSeconds",
  "_padGame",
  "pendingQuiesce",
  "epoch",
  "provisioner",
  "service",
  "drawableWidth",
  "drawableHeight",
  "startupAudioSession",
}

local function withSavedApp(fn)
  local App = require("app.src.App")
  local saved = {}
  for _, field in ipairs(APP_FIELDS) do
    saved[field] = App[field]
  end
  local ok, err = xpcall(function()
    fn(App)
  end, debug.traceback)
  if App.state ~= nil and App.state ~= saved.state then
    App.setState(nil)
  end
  for _, field in ipairs(APP_FIELDS) do
    App[field] = saved[field]
  end
  if not ok then
    error(err, 0)
  end
end

function T.app_consumes_a_published_foreign_request_without_overwriting_the_new_epoch()
  withSavedApp(function(App)
    local world = Fixture.newWorld({ total = 0 })
    local foreignId = world.store:reserve()
    local record = Fixture.copy(world.record)
    record.saveId = foreignId
    record.versionId = "soulsilver"
    record.scripts = { environments = {}, instances = {}, tasks = {} }
    world.store:publishFirst(record)
    local mode = modeModule().new({
      versionId = "heartgold",
      cacheFs = CacheFs.forVersion("heartgold", FakeCache.new()),
      store = world.store,
      stepSource = readySource(),
      origin = "shortcut",
      initialSaveId = foreignId,
      width = 640,
      height = 480,
      displayContext = Fixture.displayContext(),
      onResult = function() end,
    })
    Assert.isNil(mode:selectedSaveId(), "construction opens no foreign session")

    local selected = {}
    local loadingDisposed = false
    local fakeLoading = {
      dispose = function()
        loadingDisposed = true
      end,
    }
    App._selectVersion = function(versionId)
      selected[#selected + 1] = versionId
      App.selectedVersionId = versionId
      App.setState(fakeLoading)
    end
    App.state = nil
    App._walkerMode = nil
    App._pendingWalkerOpen = nil
    App._importAttempt = nil
    App._nativeWalker = nil
    App.selectedVersionId = "heartgold"
    -- Publish first, exactly as openWalkerMode does; only now may the
    -- recorded request take effect.
    App._walkerMode = mode
    App.setState(mode)
    Assert.equal(App.state, mode, "the picker publishes before its request is consumed")
    App._pollWalkerLaunch()
    Assert.equal(#selected, 1, "the epoch owner runs exactly once")
    Assert.equal(selected[1], "soulsilver", "the epoch owner receives the requested version")
    Assert.isTrue(App.state == fakeLoading, "the new epoch state is never overwritten by the obsolete picker")
    Assert.isFalse(loadingDisposed, "the new epoch state is never disposed by the retired picker")
    Assert.isTrue(mode._closed, "the retired mode is disposed through setState")
    Assert.isNil(App._walkerMode, "the retired mode is unpublished")
    local pending = App._pendingWalkerOpen
    Assert.notNil(pending, "the exact intent rides to the new epoch")
    Assert.equal(pending.versionId, "soulsilver", "the intent names the foreign version")
    Assert.equal(pending.saveId, foreignId, "the intent names the exact requested save")
    Assert.equal(pending.originVersionId, "heartgold", "the intent names the original title version")
    App._pollWalkerLaunch()
    Assert.equal(#selected, 1, "the consumed request never replays")
  end)
end

function T.unbound_cold_intent_survives_the_game_chooser_but_a_targeted_one_dies()
  withSavedApp(function(App)
    local function fakeState()
      return { dispose = function() end }
    end
    App._newGameSelectState = fakeState
    local updaterChecks = 0
    App._ensureUpdater = function()
      return {
        check = function()
          updaterChecks = updaterChecks + 1
        end,
      }
    end
    App.state = nil
    App._walkerMode = nil
    App._importAttempt = nil
    App._nativeWalker = nil
    App.selectedVersionId = nil
    App.provisioner = nil
    App.service = nil
    App._pendingWalkerOpen = { origin = "shortcut" }
    App._showGameSelection()
    Assert.notNil(App._pendingWalkerOpen, "an unbound cold intent survives the required chooser")
    Assert.equal(updaterChecks, 1, "the chooser still runs its ordinary update check")
    App._pendingWalkerOpen = { versionId = "heartgold", saveId = "save-x", origin = "shortcut" }
    App._showGameSelection("heartgold")
    Assert.isNil(App._pendingWalkerOpen, "a targeted intent dies at an explicit chooser return")
  end)
end

function T.staged_menu_poll_opens_the_exact_pending_save()
  withSavedApp(function(App)
    local MainMenuState = require("app.src.mainmenu.MainMenuState")
    local ModeModule = modeModule()
    local savedNew = ModeModule.new
    local captured = nil
    local fakeMode = { dispose = function() end }
    function fakeMode:takePendingVersionRequest()
      return nil
    end
    function fakeMode:selectedSaveId()
      return nil
    end
    ModeModule.new = function(opts)
      captured = opts
      return fakeMode
    end
    local ok, err = xpcall(function()
      App._ensureAssetRuntime = function()
        return { cacheFs = CacheFs.forVersion("heartgold", FakeCache.new()) }
      end
      App.state = setmetatable({ dispose = function() end }, MainMenuState)
      App._walkerMode = nil
      App._importAttempt = nil
      App._nativeWalker = nil
      App.selectedVersionId = "heartgold"
      App.provisioner = nil
      App.epoch = 1
      App.drawableWidth, App.drawableHeight = 640, 480
      App._pendingWalkerOpen = { versionId = "heartgold", saveId = "save-exact", origin = "shortcut" }
      App._pollWalkerLaunch()
    end, debug.traceback)
    ModeModule.new = savedNew
    if not ok then
      error(err, 0)
    end
    Assert.notNil(captured, "the staged menu admits the pending intent into the route")
    Assert.equal(captured.versionId, "heartgold", "the route opens on the selected epoch")
    Assert.equal(captured.initialSaveId, "save-exact", "the exact pending save takes precedence over every heuristic")
    Assert.equal(captured.origin, "shortcut", "the pending origin rides the intent")
    Assert.isTrue(App._walkerMode == fakeMode, "the opened route publishes as the walker mode")
    Assert.isTrue(App.state == fakeMode, "the menu retires into the companion route")
    Assert.isNil(App._pendingWalkerOpen, "the one-shot intent is consumed")
  end)
end

function T.app_level_busy_refusal_publishes_a_visible_notice()
  withSavedApp(function(App)
    App.state = setmetatable({}, {})
    App._walkerMode = nil
    App._nativeWalker = nil
    App._padGame = nil
    App.selectedVersionId = "heartgold"
    App._pendingWalkerOpen = nil
    App._walkerNoticeText, App._walkerNoticeSeconds = nil, nil
    App._routeWalkerLaunch()
    Assert.equal(App._walkerLaunchRefusal, "busy", "the refusal reason is retained as a diagnostic")
    Assert.isTrue(
      type(App._walkerNoticeText) == "string" and App._walkerNoticeText:find("unavailable", 1, true) ~= nil,
      "a state without a notice seam still shows the refusal reason"
    )
    Assert.isTrue(App._walkerNoticeSeconds ~= nil and App._walkerNoticeSeconds > 0, "the notice has a bounded lifetime")
    Assert.isNil(App._pendingWalkerOpen, "a busy refusal is consumed immediately, never parked")
    App.update(10)
    Assert.isNil(App._walkerNoticeText, "the notice expires instead of lingering")
  end)
end

function T.targeted_intent_survives_delayed_selection_and_restores_the_origin_version()
  withSavedApp(function(App)
    local MainMenuState = require("app.src.mainmenu.MainMenuState")
    local ModeModule = modeModule()
    local savedNew = ModeModule.new
    local captured = nil
    local openedMode = { dispose = function() end }
    function openedMode:takePendingVersionRequest()
      return nil
    end
    function openedMode:selectedSaveId()
      return nil
    end
    ModeModule.new = function(opts)
      captured = opts
      return openedMode
    end
    local requestingMode = { dispose = function() end }
    local requestDelivered = false
    function requestingMode:takePendingVersionRequest()
      if requestDelivered then
        return nil
      end
      requestDelivered = true
      return {
        versionId = "soulsilver",
        saveId = "save-exact",
        origin = "shortcut",
        originVersionId = "heartgold",
      }
    end
    local selectedCalls = {}
    local ok, err = xpcall(function()
      App._ensureAssetRuntime = function()
        return { cacheFs = CacheFs.forVersion("soulsilver", FakeCache.new()) }
      end
      App._selectVersion = function(versionId)
        selectedCalls[#selectedCalls + 1] = versionId
        -- Delayed admission: the selection attempt is in flight (its
        -- import outstanding), so the old edition stays selected and
        -- no epoch has been admitted yet.
        App._importAttempt = { expectedVersionId = versionId }
        App.state = setmetatable({ dispose = function() end }, {})
      end
      App.state = requestingMode
      App._walkerMode = requestingMode
      App._pendingWalkerOpen = nil
      App._importAttempt = nil
      App.pendingQuiesce = nil
      App._nativeWalker = nil
      App.selectedVersionId = "heartgold"
      App.epoch = 1
      App.provisioner = nil
      App.drawableWidth, App.drawableHeight = 640, 480
      App._pollWalkerLaunch()
      Assert.equal(#selectedCalls, 1, "the epoch owner runs once for the foreign request")
      Assert.equal(selectedCalls[1], "soulsilver", "the owner receives the requested edition")
      Assert.equal(App.selectedVersionId, "heartgold", "the old edition is still selected during the attempt")

      -- The intent's own in-flight import is not a conflicting choice:
      -- the one-shot intent survives it instead of dying on mismatch.
      App._pollWalkerLaunch()
      Assert.notNil(App._pendingWalkerOpen, "the targeted intent survives its delayed import")
      Assert.equal(#selectedCalls, 1, "the consumed request never replays during the attempt")

      -- Admission completes: the target epoch's menu stages and the
      -- exact save opens on the target edition.
      App._importAttempt = nil
      App.selectedVersionId = "soulsilver"
      App.epoch = 2
      App.state = setmetatable({ dispose = function() end }, MainMenuState)
      App._pollWalkerLaunch()
      Assert.notNil(captured, "the admitted intent opens the route")
      Assert.equal(captured.versionId, "soulsilver", "the route opens on the admitted edition")
      Assert.equal(captured.initialSaveId, "save-exact", "the exact requested save rides the admission")
      Assert.equal(captured.originVersionId, "heartgold", "the original title version rides the admission")
      Assert.isNil(App._pendingWalkerOpen, "the one-shot intent is consumed at admission")

      -- Returning to the title restores the origin edition through the
      -- ordinary selection lifecycle, not the opened save's edition.
      captured.onResult({ kind = "main_menu" })
      Assert.equal(#selectedCalls, 2, "the return selects exactly one edition")
      Assert.equal(selectedCalls[2], "heartgold", "the origin title version is restored on return")
    end, debug.traceback)
    ModeModule.new = savedNew
    if not ok then
      error(err, 0)
    end
  end)
end

function T.targeted_intent_dies_when_a_distinct_selection_stages_instead()
  withSavedApp(function(App)
    local MainMenuState = require("app.src.mainmenu.MainMenuState")
    App.state = setmetatable({ dispose = function() end }, {})
    App._walkerMode = nil
    App._importAttempt = nil
    App._nativeWalker = nil
    App.selectedVersionId = "heartgold"
    App.epoch = 1
    App._pendingWalkerOpen = {
      versionId = "soulsilver",
      saveId = "save-x",
      origin = "shortcut",
      originVersionId = "heartgold",
    }
    -- Quiescence for the intent's own attempt still retains it.
    App.pendingQuiesce = { epoch = 1, barrier = {} }
    App._pollWalkerLaunch()
    Assert.notNil(App._pendingWalkerOpen, "the intent survives its own quiescence")
    -- A distinct selection admitted and staged instead supersedes it.
    App.pendingQuiesce = nil
    App.epoch = 2
    App.state = setmetatable({ dispose = function() end }, MainMenuState)
    App._pollWalkerLaunch()
    Assert.isNil(App._pendingWalkerOpen, "a distinct staged selection supersedes the targeted intent")
  end)
end

function T.matching_import_completion_resumes_the_targeted_intent()
  withSavedApp(function(App)
    local RomImporter = require("romdump.src.source.RomImporter")
    local MainMenuState = require("app.src.mainmenu.MainMenuState")
    local ModeModule = modeModule()
    local savedNew = ModeModule.new
    local captured = nil
    local openedMode = { dispose = function() end }
    function openedMode:takePendingVersionRequest()
      return nil
    end
    function openedMode:selectedSaveId()
      return nil
    end
    ModeModule.new = function(opts)
      captured = opts
      return openedMode
    end
    local ok, err = xpcall(function()
      local released = false
      local importer = {}
      function importer:status()
        return { state = RomImporter.STATES.COMPLETE }
      end
      function importer:takeVerifiedSource()
        return {
          release = function()
            released = true
          end,
        }
      end
      local selected = {}
      local chooserShown = false
      App._selectVersion = function(versionId)
        selected[#selected + 1] = versionId
      end
      App._newGameSelectState = function()
        chooserShown = true
        return { dispose = function() end }
      end
      App.state = nil
      App._walkerMode = nil
      App.selectedVersionId = "heartgold"
      App._pendingIconData = nil
      App.importer = importer
      App._importAttempt = { expectedVersionId = "soulsilver" }
      App._pendingWalkerOpen = {
        versionId = "soulsilver",
        saveId = "save-exact",
        origin = "shortcut",
        originVersionId = "heartgold",
      }
      -- The real completion transition owns the handoff: it consumes
      -- the verified source, then resumes the targeted intent through
      -- ordinary selection instead of discarding it at the chooser.
      App._onImported("soulsilver", importer)
      Assert.isTrue(released, "the verified source handoff is consumed")
      Assert.isNil(App.importer, "the completed importer is retired")
      Assert.equal(#selected, 1, "selection runs exactly once for the import")
      Assert.equal(selected[1], "soulsilver", "selection resumes the imported edition")
      Assert.isFalse(chooserShown, "the chooser never discards the targeted intent")
      Assert.notNil(App._pendingWalkerOpen, "the exact intent survives its import")
      Assert.equal(App._pendingWalkerOpen.saveId, "save-exact", "the exact save survives its import")
      -- Admission stages the menu; the poll opens the exact save with
      -- the original title version still attached.
      App._ensureAssetRuntime = function()
        return { cacheFs = CacheFs.forVersion("soulsilver", FakeCache.new()) }
      end
      App.selectedVersionId = "soulsilver"
      App.state = setmetatable({ dispose = function() end }, MainMenuState)
      App._pollWalkerLaunch()
      Assert.notNil(captured, "the admitted intent opens the route")
      Assert.equal(captured.initialSaveId, "save-exact", "the exact save opens after the import admission")
      Assert.equal(captured.originVersionId, "heartgold", "the original title version survives the import")
    end, debug.traceback)
    ModeModule.new = savedNew
    if not ok then
      error(err, 0)
    end
  end)
end

function T.second_foreign_hop_still_names_the_original_title_version()
  local world = Fixture.newWorld({ total = 0 })
  local foreignId = world.store:reserve()
  local record = Fixture.copy(world.record)
  record.saveId = foreignId
  record.versionId = "heartgold"
  record.scripts = { environments = {}, instances = {}, tasks = {} }
  world.store:publishFirst(record)
  local mode = modeModule().new({
    versionId = "soulsilver",
    originVersionId = "heartgold",
    cacheFs = CacheFs.forVersion("soulsilver", FakeCache.new()),
    store = world.store,
    stepSource = readySource(),
    origin = "shortcut",
    initialSaveId = foreignId,
    width = 640,
    height = 480,
    displayContext = Fixture.displayContext(),
    onResult = function() end,
  })
  local request = mode:takePendingVersionRequest()
  Assert.notNil(request, "the foreign save records its one-shot request")
  Assert.equal(request.versionId, "heartgold", "the request targets the save's edition")
  Assert.equal(request.originVersionId, "heartgold", "the hop keeps the original title, not the hopping edition")
  mode:dispose()
end

-- A save whose companion species is outside the installed catalog still
-- draws its picker card instead of crashing the draw; opening it then
-- reports the session's own refusal.
function T.picker_card_tolerates_an_unknown_companion_species()
  local mode = newMode()
  mode._pickerPreviews = {
    speciesName = function()
      error("unknown species MISSINGNO", 0)
    end,
    release = function() end,
  }
  local rows = mode:_cardRows({
    saveId = "save-missing",
    versionId = "heartgold",
    actionable = true,
    active = true,
    companionSpecies = "MISSINGNO",
    companionForm = 0,
    companionSteps = 12,
  })
  local label = assert(rows[1] and rows[1].label, "an away companion card carries its status row")
  Assert.isTrue(label:find("MISSINGNO", 1, true) ~= nil, "the raw species key stands in for the unavailable name")
  mode:dispose()
end

return { tests = T }
