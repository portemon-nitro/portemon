-- The standalone companion route: enumerates actionable saves across the
-- installed versions, skips the picker for a single save, resumes the
-- last selection from a shortcut, and composes the shared companion
-- screen over an offline session for the chosen save. Opening the route
-- writes nothing; only the session's own confirmed transfers publish.
-- A save is actionable only when its record loads, its script state is
-- quiescent (the offline session assumes a store-normalized record), and
-- the save is story-eligible or already has a companion away — the same
-- predicates the session itself enforces.

local FieldFontLoader = require("libs.hgss.src.ui.FieldFontLoader")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
local MenuSurface = require("libs.ui.src.MenuSurface")
local HgssInputBindings = require("libs.hgss.src.ui.HgssInputBindings")
local ItemCache = require("libs.assets.src.ItemCache")
local ItemCatalog = require("libs.items.src.ItemCatalog")
local GameVersion = require("romdump.src.source.GameVersion")
local MonCache = require("libs.assets.src.MonCache")
local MonCatalog = require("libs.mons.src.MonCatalog")
local PokedexCache = require("libs.assets.src.PokedexCache")
local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
local PokewalkerComposition = require("game.hgss.src.pokewalker.PokewalkerComposition")
local PokewalkerSession = require("game.hgss.src.pokewalker.PokewalkerSession")
local PokewalkerState = require("game.hgss.src.pokewalker.PokewalkerState")
local ScriptSave = require("libs.script.src.ScriptSave")

---@class PokewalkerModeSaveEntry
---@field saveId string
---@field versionId string?
---@field playerName string?
---@field actionable boolean
---@field active boolean
---@field companionSpecies string?
---@field companionSteps integer?
---@field error string?

---@class PokewalkerModeStore
---@field listMetadata fun(self: PokewalkerModeStore): table[]
---@field load fun(self: PokewalkerModeStore, saveId: string): table<string, unknown>|nil, Errors.Error?
---@field save fun(self: PokewalkerModeStore, record: table<string, unknown>): boolean
---@field publishFirst fun(self: PokewalkerModeStore, record: table<string, unknown>): boolean
---@field reserve fun(self: PokewalkerModeStore): string

---@class PokewalkerModeOptions
---@field versionId string origin selected version
---@field cacheFs table<string, unknown> origin version's installed generated view
---@field assetRuntime table<string, unknown>? borrowed selected CPU runtime
---@field store PokewalkerModeStore the global save store facade
---@field stepSource PokewalkerStepSource? borrowed installation step source
---@field nativeWalker table<string, unknown>? borrowed native shortcut adapter
---@field origin string? "title"|"shortcut"
---@field originVersionId string? original title version to restore on return; carried unchanged across every foreign-edition hop of one standalone route (defaults to this mode's version)
---@field initialSaveId string? exact save a resumed intent named; never substituted by picker heuristics
---@field lastSelectedSaveId string?
---@field derivedAssets table<string, unknown>? semantic derived-asset host (walker readiness demand)?
---@field onSelection fun(saveId: string)?
---@field width number?
---@field height number?
---@field displayContext DisplayContext app-owned host drawable measurement the fixed device pane is placed in
---@field audio { playMenuCue: fun(kind: string) }? borrowed cue callback for the standalone screen
---@field devicePreferences table<string, function>? borrowed installation-wide device port (its committed volume gates walker score loading)
---@field onResult fun(result: table<string, unknown>)

---@class PokewalkerMode
---@field private _versionId string
---@field private _cacheFs table<string, unknown>
---@field private _assetRuntime table<string, unknown>?
---@field private _loadedVersionId string
---@field private _store PokewalkerModeStore
---@field private _stepSource PokewalkerStepSource?
---@field private _nativeWalker table<string, unknown>?
---@field private _origin string
---@field private _originVersionId string original title version restored when the standalone route returns
---@field private _pendingVersionRequest { versionId: string, saveId: string, origin: string, originVersionId: string }? one-shot foreign-edition intent for the App to consume after publication
---@field private _coursesReady boolean
---@field private _courseRetrySeconds number
---@field private _onSelection fun(saveId: string)?
---@field private _width number
---@field private _height number
---@field private _displayContext DisplayContext
---@field private _display DisplayMeasurement? current host measurement, cleared on resize
---@field private _onResult fun(result: table<string, unknown>)
---@field private _entries PokewalkerModeSaveEntry[]
---@field private _saveId string?
---@field private _sessionStarted boolean
---@field private _screen table<string, unknown>?
---@field private _session table<string, unknown>?
---@field private _error string?
---@field private _closed boolean
---@field private _resultSent boolean
---@field private _lastSelectedSaveId string?
---@field private _pickerFocus string?
---@field private _audio { playMenuCue: fun(kind: string) }?
---@field private _devicePreferences table<string, function>?
---@field private _derivedAssets table<string, unknown>?
---@field private _pickerPool table<string, unknown>?
---@field private _pickerText table<string, unknown>?
---@field private _pickerPlan MenuSurface.Plan?
---@field private _pickerPlanKey string?
---@field private _pickerScroll integer first visible picker entry index (zero-based)
---@field private _tickAccumulator number standalone fixed-tick remainder in seconds
---@field takePendingVersionRequest fun(self: PokewalkerMode): { versionId: string, saveId: string, origin: string, originVersionId: string }?
local PokewalkerMode = {}
PokewalkerMode.__index = PokewalkerMode

---@param cacheFs table<string, unknown>
---@return table<string, unknown> the offline session context for one version
local function contextFor(cacheFs)
  local monRoot = MonCache.loadCatalog(cacheFs)
  local itemCatalog = ItemCatalog.new(ItemCache.loadCatalog(cacheFs))
  local catalog = MonCatalog.new(monRoot, itemCatalog)
  local speciesRefs = {}
  for key in pairs(assert(monRoot.species, "the mon root carries its species")) do
    speciesRefs[key] = true
  end
  -- The generated Dex catalog is a receipt dependency only: its absence
  -- leaves dexRefs unset so a catch receipt diagnoses not-ready while
  -- recovery without rewards still opens.
  local dexRefs = nil
  local pokedexOk, pokedexCatalog = pcall(PokedexCache.loadCatalog, cacheFs)
  if pokedexOk and type(pokedexCatalog) == "table" then
    dexRefs = {
      species = speciesRefs,
      monCatalog = catalog,
      pokedexCatalog = pokedexCatalog,
      nativeLanguage = monRoot.version.language,
    }
  end
  local dateProvider = function()
    local now = os.date("*t")
    assert(type(now) == "table", "the host clock provides the receipt date")
    return { year = now.year, month = now.month, day = now.day }
  end
  return {
    versionId = type(cacheFs.versionId) == "string" and cacheFs.versionId or nil,
    language = monRoot.version.language,
    charmap = FieldFontLoader.load(cacheFs).charmap,
    monCatalog = catalog,
    itemCatalog = itemCatalog,
    dexRefs = dexRefs,
    dateProvider = dateProvider,
  }
end

-- One fixed tick of companion feedback/animation time, matching the
-- field's fixed-step cadence the screen's tick counters assume.
local FIXED_STEP_SECONDS = 1 / 60

---@return PokewalkerModeSaveEntry[]
function PokewalkerMode:_enumerate()
  local entries = {}
  local ok, metadata = pcall(function()
    return self._store:listMetadata()
  end)
  if not ok or type(metadata) ~= "table" then
    return entries
  end
  for _, entry in ipairs(metadata) do
    local saveId = entry.saveId
    if type(saveId) == "string" and saveId ~= "" then
      local item = {
        saveId = saveId,
        versionId = type(entry.versionId) == "string" and entry.versionId or nil,
        actionable = false,
        active = false,
      }
      local profile = type(entry.playerData) == "table" and entry.playerData.profile or nil
      if type(profile) == "table" and type(profile.name) == "string" then
        item.playerName = profile.name
      end
      if entry.error ~= nil then
        item.error = "Save data unavailable"
      elseif item.versionId == nil or GameVersion.VERSIONS[item.versionId] == nil then
        item.error = "Save version unavailable"
      else
        local loadOk, record = pcall(function()
          return self._store:load(saveId)
        end)
        if not loadOk or type(record) ~= "table" then
          item.error = "Save data unavailable"
        else
          local shaped = record --[[@as table<string, unknown>]]
          if type(shaped.versionId) == "string" then
            item.versionId = shaped.versionId
          end
          local restoreOk, bucket = pcall(PokewalkerState.restore, shaped.pokewalker)
          if not restoreOk or type(bucket) ~= "table" or type(bucket.active) ~= "function" then
            item.error = "Save data unavailable"
          else
            local away = bucket:active()
            item.active = away ~= nil
            if away ~= nil and type(away.mon) == "table" then
              item.companionSpecies = type(away.mon.species) == "string" and away.mon.species or nil
              item.companionSteps = type(away.steps) == "number" and away.steps or nil
            end
            if not ScriptSave.isQuiescent(shaped.scripts) then
              item.error = "Save at a stable point before using the companion"
            elseif not (PokewalkerState.storyEligible(shaped) or item.active) then
              item.error = "Not yet eligible for the companion"
            elseif item.active or self:_sourceAdmitsEntry() then
              -- An away companion is always actionable for recovery, even
              -- on a device whose step source cannot depart; idle saves
              -- are admitted on every recoverable source state (the
              -- screen owns permission retry; departure stays gated).
              item.actionable = true
            else
              item.error = "Step counting unavailable on this device"
            end
          end
        end
      end
      entries[#entries + 1] = item
    end
  end
  return entries
end

-- Whether a story-eligible save may enter the companion route at all:
-- the shared PokewalkerState entry predicate (the same one the live PC
-- terminal derives from). Recoverable permission/error states admit
-- entry so the screen can retry; only a wholly unavailable source
-- closes idle entry. Actual departure re-checks for a ready sample.
---@return boolean
function PokewalkerMode:_sourceAdmitsEntry()
  local source = self._stepSource
  if source == nil or type(source.snapshot) ~= "function" then
    return false
  end
  local ok, snapshot = pcall(function()
    return source:snapshot()
  end)
  if not ok or type(snapshot) ~= "table" then
    return false
  end
  return PokewalkerState.sourceAdmitsEntry(snapshot)
end

---@return PokewalkerModeSaveEntry[]
function PokewalkerMode:_actionable()
  local actionable = {}
  for _, entry in ipairs(self._entries) do
    if entry.actionable then
      actionable[#actionable + 1] = entry
    end
  end
  return actionable
end

---@param saveId string
---@return PokewalkerModeSaveEntry?
function PokewalkerMode:_entryFor(saveId)
  for _, entry in ipairs(self._entries) do
    if entry.saveId == saveId and entry.actionable then
      return entry
    end
  end
  return nil
end

---@param entry PokewalkerModeSaveEntry
---@return boolean opened
function PokewalkerMode:_openEntry(entry)
  local versionId = assert(entry.versionId, "an actionable save names its version")
  -- Version context is never substituted: the opened session must run
  -- on the matching version's own generated data. A foreign save never
  -- opens here and never triggers an App transition from inside
  -- construction or input handling: the mode records a one-shot
  -- version request and the App consumes it at its state-transition
  -- boundary after this mode has been published (or retired).
  local cacheFs, assetRuntime = self._cacheFs, self._assetRuntime
  if versionId ~= self._versionId then
    self._pendingVersionRequest = {
      versionId = versionId,
      saveId = entry.saveId,
      origin = self._origin,
      -- The original title version for the whole route, unchanged
      -- across hops: a hop's own version would restore the previous
      -- foreign edition instead of the title the player came from.
      originVersionId = self._originVersionId,
    }
    self._error = "This save belongs to " .. versionId .. "."
    return false
  elseif type(cacheFs.versionId) == "string" and cacheFs.versionId ~= versionId then
    self._error = "This save's version data is not ready. Select " .. versionId .. " first."
    return false
  end
  -- Declared walker readiness demand through the selected epoch's
  -- provisioner before any session is constructed. The closure is
  -- demanded for away sessions too, but optional artwork never gates
  -- recovery: an away companion opens past a missing/pending catalog
  -- (empty course table, fallback visuals) while a new departure
  -- requires the real catalog.
  if self._derivedAssets ~= nil and type(self._derivedAssets.requestPokewalker) == "function" then
    local okReady, ready, failure = pcall(self._derivedAssets.requestPokewalker, "required")
    if not entry.active then
      if not okReady then
        self._error = "Companion data is unavailable: " .. tostring(ready)
        return false
      end
      if not ready then
        self._error = type(failure) == "string" and ("Companion data is unavailable: " .. failure)
          or "Companion data is still preparing"
        return false
      end
    end
  end
  local courses = {}
  local coursesReady = false
  local catalogOk, catalog = pcall(PokewalkerCache.loadCatalog, cacheFs)
  if catalogOk and type(catalog) == "table" and type(catalog.courses) == "table" then
    courses = catalog.courses
    coursesReady = true
  elseif not entry.active then
    self._error = "Companion data is not ready for this version"
    return false
  end
  -- An away save opens past a missing catalog for recovery, but the
  -- empty table is a placeholder, never an authoritative catalog:
  -- update() adopts the real one when it lands.
  self._coursesReady = coursesReady
  self._courseRetrySeconds = 0
  local ok, sessionOrError = pcall(function()
    return PokewalkerSession.openOffline({
      store = self._store --[[@as PokewalkerSaveStore]],
      saveId = entry.saveId,
      context = contextFor(cacheFs),
      stepSource = assert(self._stepSource, "the standalone route requires the step source"),
      courses = courses,
      coursesReady = coursesReady,
    })
  end)
  if not ok then
    self._error = tostring(sessionOrError)
    return false
  end
  self:_closeScreen()
  self._session = sessionOrError --[[@as table<string, unknown>]]
  self._loadedVersionId = versionId
  self._saveId = entry.saveId
  self._lastSelectedSaveId = entry.saveId
  self._error = nil
  -- Composition is a loud-failure seam (broken readiness asserts);
  -- a throw here must close the just-opened session and stay in
  -- the picker instead of crashing the route with a half-open
  -- session no view owns.
  local composeOk, screenOrError = pcall(PokewalkerComposition.open, {
    versionId = versionId,
    cacheFs = cacheFs,
    assetRuntime = assetRuntime,
    derivedAssets = self._derivedAssets,
    session = sessionOrError,
    stepSource = self._stepSource,
    nativeWalker = self._nativeWalker,
    origin = self._origin,
    measureDisplay = function()
      return self:_measureDisplay()
    end,
    graphics = type(_G.love) == "table" and type(_G.love.graphics) == "table" and _G.love.graphics or nil,
    audio = self._audio,
    devicePreferences = self._devicePreferences,
    onResult = function(result)
      assert(result.kind == "main_menu", "the companion screen reports only its close")
      -- Closing the walker returns to the picker while another save
      -- can be chosen there; a single actionable save leaves the route.
      self:_closeScreen()
      self._saveId = nil
      self._entries = self:_enumerate()
      if #self:_actionable() <= 1 then
        self:close()
        return
      end
      self._pickerFocus = self._lastSelectedSaveId
      self._pickerScroll = 0
      self._pickerPlan = nil
      self._pickerPlanKey = nil
      self._error = nil
    end,
  })
  if not composeOk then
    local session = self._session
    self._session = nil
    self._loadedVersionId = nil
    self._saveId = nil
    self._error = "The companion screen is unavailable: " .. tostring(screenOrError)
    if session ~= nil and type(session.close) == "function" then
      pcall(function()
        session:close()
      end)
    end
    return false
  end
  self._screen = screenOrError
  self:_releasePickerText()
  if self._onSelection ~= nil then
    self._onSelection(entry.saveId)
  end
  return true
end

function PokewalkerMode:_closeScreen()
  if self._screen ~= nil then
    local screen = self._screen --[[@as table<string, unknown>]]
    if type(screen.dispose) == "function" then
      screen:dispose()
    end
    self._screen = nil
  end
  if self._session ~= nil then
    local session = self._session --[[@as table<string, unknown>]]
    if type(session.close) == "function" then
      session:close()
    end
    self._session = nil
  end
end

---@param opts PokewalkerModeOptions
---@return PokewalkerMode
function PokewalkerMode.new(opts)
  assert(type(opts) == "table", "the companion route requires options")
  assert(type(opts.versionId) == "string" and opts.versionId ~= "", "the companion route needs its origin version")
  assert(opts.cacheFs ~= nil, "the companion route needs the selected generated view")
  assert(
    type(opts.store) == "table" and type(opts.store.listMetadata) == "function",
    "the companion route needs the save store"
  )
  assert(type(opts.onResult) == "function", "the companion route needs its result handler")
  assert(type(opts.displayContext) == "table", "the companion route needs its display context")
  local self = setmetatable({
    _versionId = opts.versionId,
    _cacheFs = opts.cacheFs,
    _assetRuntime = opts.assetRuntime,
    _loadedVersionId = opts.versionId,
    _store = opts.store,
    _stepSource = opts.stepSource,
    _nativeWalker = opts.nativeWalker,
    _origin = opts.origin or "title",
    _originVersionId = opts.originVersionId or opts.versionId,
    _pendingVersionRequest = nil,
    _coursesReady = false,
    _courseRetrySeconds = 0,
    _derivedAssets = opts.derivedAssets,
    _onSelection = opts.onSelection,
    _width = opts.width or 640,
    _height = opts.height or 480,
    _displayContext = opts.displayContext,
    _display = nil,
    _onResult = opts.onResult,
    _audio = opts.audio,
    _devicePreferences = opts.devicePreferences,
    _pickerPool = nil,
    _pickerText = nil,
    _pickerPlan = nil,
    _pickerPlanKey = nil,
    _pickerScroll = 0,
    _tickAccumulator = 0,
    _entries = {},
    _saveId = nil,
    _sessionStarted = false,
    _screen = nil,
    _session = nil,
    _error = nil,
    _closed = false,
    _resultSent = false,
    _lastSelectedSaveId = opts.lastSelectedSaveId,
  }, PokewalkerMode)
  self._entries = self:_enumerate()
  -- Picker focus is Mode state: it starts on the last-selected
  -- actionable save (else the first actionable, else the first save)
  -- and every navigation below moves this stored identity, never a
  -- detached view copy.
  do
    local focused = nil
    if self._lastSelectedSaveId ~= nil and self:_entryFor(self._lastSelectedSaveId) ~= nil then
      focused = self._lastSelectedSaveId
    end
    if focused == nil then
      local actionableNow = self:_actionable()
      focused = actionableNow[1] ~= nil and actionableNow[1].saveId or nil
    end
    if focused == nil and self._entries[1] ~= nil then
      focused = self._entries[1].saveId
    end
    self._pickerFocus = focused
  end
  -- Construction never executes App navigation: opening an entry may
  -- only record a pending version request for the App to consume
  -- after publication. An explicit initial save (a resumed intent)
  -- takes precedence over every heuristic and is never substituted.
  if opts.initialSaveId ~= nil then
    local entry = self:_entryFor(opts.initialSaveId)
    if entry ~= nil then
      self:_openEntry(entry)
    else
      self._error = "The requested save cannot use the companion"
    end
  else
    local actionable = self:_actionable()
    if #actionable == 1 then
      self:_openEntry(actionable[1])
    elseif #actionable > 1 and self._origin == "shortcut" and self._lastSelectedSaveId ~= nil then
      local entry = self:_entryFor(self._lastSelectedSaveId)
      if entry ~= nil then
        self:_openEntry(entry)
      end
    end
  end
  return self
end

-- Consumes the one-shot foreign-edition request, if any. The App owns
-- the version transition and calls this at its state-transition
-- boundary; the request is delivered exactly once.
---@return { versionId: string, saveId: string, origin: string, originVersionId: string }?
function PokewalkerMode:takePendingVersionRequest()
  local request = self._pendingVersionRequest
  self._pendingVersionRequest = nil
  return request
end

---@return table<string, unknown> the published route view
function PokewalkerMode:view()
  if self._screen ~= nil then
    local screen = self._screen --[[@as table<string, unknown>]]
    local status = screen:status()
    status.saveId = self._saveId
    status.versionId = self._loadedVersionId
    status.picker = nil
    status.lastSelectedSaveId = self._lastSelectedSaveId
    return status
  end
  local picker = {}
  for _, entry in ipairs(self._entries) do
    picker[#picker + 1] = {
      saveId = entry.saveId,
      versionId = entry.versionId,
      playerName = entry.playerName,
      actionable = entry.actionable,
      active = entry.active,
      companionSpecies = entry.companionSpecies,
      companionSteps = entry.companionSteps,
      error = entry.error,
      focused = entry.saveId == (self._pickerFocus or self._lastSelectedSaveId) or nil,
    }
  end
  return {
    saveId = self._saveId,
    versionId = self._loadedVersionId,
    picker = picker,
    pickerScroll = self._pickerScroll,
    error = self._error,
    lastSelectedSaveId = self._lastSelectedSaveId,
    origin = self._origin,
  }
end

---@return table<string, unknown>
function PokewalkerMode:status()
  return self:view()
end

---@param saveId string
function PokewalkerMode:select(saveId)
  if self._closed then
    return
  end
  local entry = self:_entryFor(saveId)
  if entry == nil then
    self._error = "That save cannot use the companion"
    return
  end
  self:_openEntry(entry)
end

---@return string?
function PokewalkerMode:selectedSaveId()
  return self._saveId
end

-- The state-protocol surface the App drives: fixed ticks and drawn
-- frames forward to the composed screen; the picker forwards keyboard
-- selection through the same semantic actions.
---@param events table<string, unknown>[]
function PokewalkerMode:updateFixed(events)
  if self._screen ~= nil then
    self._screen:updateFixed(events)
  end
end

-- The App host clock: elapsed time accumulates into whole fixed ticks
-- for the composed screen (never one tick per render frame, so feedback
-- timing is render-rate independent), and picker resources prepare here
-- in update rather than during paint.
---@param dt number?
function PokewalkerMode:update(dt)
  if self._closed then
    return
  end
  if self._session ~= nil then
    local session = self._session --[[@as table<string, unknown>]]
    -- Catalog-dependent durable work (a deferred unlock) retries
    -- on this cadence independently of step observations; asset
    -- readiness, not a new sample, is what unblocks it.
    -- The production session always carries the catalog-work API by
    -- construction; there is no compatibility ladder for test doubles
    -- shaped like older sessions.
    local pendingWork = session:hasPendingCatalogWork() == true
    if not self._coursesReady or pendingWork then
      -- A recovery-only opening adopted no catalog: retry the semantic
      -- load on a bounded cadence and hand the complete catalog (courses
      -- plus walker icon records) to its owners when it lands. A refused
      -- deferred-reward write retries on the same cadence, independently
      -- of source observations, until the session reports it adopted.
      local elapsed = type(dt) == "number" and dt or 0
      self._courseRetrySeconds = self._courseRetrySeconds + elapsed
      if self._courseRetrySeconds >= 1 then
        self._courseRetrySeconds = 0
        if not self._coursesReady then
          local catalogOk, catalog = pcall(PokewalkerCache.loadCatalog, self._cacheFs)
          if catalogOk and type(catalog) == "table" and type(catalog.courses) == "table" then
            if type(session.setCourses) == "function" then
              local _ = session:setCourses(catalog.courses)
            end
            self._coursesReady = true
            local screen = self._screen --[[@as table<string, unknown>?]]
            if screen ~= nil and type(screen.setWalkerIcons) == "function" and type(catalog.walkerIcons) == "table" then
              screen:setWalkerIcons(catalog.walkerIcons)
            end
            if
              screen ~= nil
              and type(screen.setLcdCatalog) == "function"
              and type(catalog.lcd) == "table"
              and type(catalog.scores) == "table"
            then
              screen:setLcdCatalog(catalog.lcd, catalog.scores, catalog)
            end
          end
        elseif pendingWork then
          local _ = session:adoptPendingCatalogWork()
        end
      end
    else
      self._courseRetrySeconds = 0
    end
  end
  if self._screen ~= nil then
    local elapsed = type(dt) == "number" and dt or 0
    self._tickAccumulator = math.min(self._tickAccumulator + elapsed, FIXED_STEP_SECONDS * 6)
    while self._tickAccumulator >= FIXED_STEP_SECONDS do
      self._tickAccumulator = self._tickAccumulator - FIXED_STEP_SECONDS
      self._screen:updateFixed({})
      if self._closed or self._screen == nil then
        break
      end
    end
  else
    self:_ensurePickerText()
  end
end

-- The picker is drawn from one admitted MenuSurface plan: row rects
-- are the hit authority for pointer selection and the paint authority
-- for the drawn rows. Focus identity stays Mode state (see new()).
---@return MenuSurface.Plan? the picker plan while no screen is open
function PokewalkerMode:pickerPlan()
  if self._screen ~= nil or self._closed then
    return nil
  end
  local rowH = 36
  local rowStep = rowH + 4
  local top = 56
  local visibleRows = math.max(1, math.floor((self._height - top - 32) / rowStep))
  -- The visible window follows the stored focus identity so a long save
  -- list stays reachable at any window height; the published row rects
  -- are the only hit targets, so off-window rows are simply not offered.
  local focusIndex = 1
  for index, entry in ipairs(self._entries) do
    if entry.saveId == self._pickerFocus then
      focusIndex = index
      break
    end
  end
  if focusIndex - 1 < self._pickerScroll then
    self._pickerScroll = focusIndex - 1
  elseif focusIndex - 1 >= self._pickerScroll + visibleRows then
    self._pickerScroll = focusIndex - visibleRows
  end
  local maxScroll = math.max(0, #self._entries - visibleRows)
  if self._pickerScroll > maxScroll then
    self._pickerScroll = maxScroll
  end
  if self._pickerScroll < 0 then
    self._pickerScroll = 0
  end
  local planKey = table.concat({
    tostring(#self._entries),
    tostring(self._pickerFocus),
    tostring(self._pickerScroll),
    tostring(self._width),
    tostring(self._height),
    tostring(self._error),
  }, "|")
  if planKey == self._pickerPlanKey and self._pickerPlan ~= nil then
    return self._pickerPlan
  end
  local children = {}
  local fullRect = { x = 0, y = 0, width = self._width, height = self._height }
  children[#children + 1] = MenuSurface.fill({
    layer = "rows",
    rect = fullRect,
    color = { r = 0.85, g = 0.88, b = 0.82, a = 1 },
  })
  children[#children + 1] = MenuSurface.text({
    layer = "rows",
    value = "CHOOSE A SAVE",
    role = "ui",
    placement = {
      mode = "box",
      box = {
        x = 16,
        y = 16,
        width = self._width - 32,
        height = 24,
        alignment = "left",
        textX = 0,
        textY = 0,
      },
      alignment = "left",
    },
  })
  local firstVisible = self._pickerScroll + 1
  local lastVisible = math.min(#self._entries, firstVisible + visibleRows - 1)
  for index = firstVisible, lastVisible do
    local entry = self._entries[index]
    local rect = {
      x = 16,
      y = top + (index - firstVisible) * rowStep,
      width = math.max(1, self._width - 32),
      height = rowH,
    }
    local focused = entry.saveId == (self._pickerFocus or self._lastSelectedSaveId)
    local face = focused and { r = 0.95, g = 0.9, b = 0.6, a = 1 } or { r = 0.92, g = 0.94, b = 0.9, a = 1 }
    local label = entry.playerName or entry.saveId
    if entry.versionId ~= nil then
      label = label .. " - " .. entry.versionId
    end
    if not entry.actionable then
      label = label .. " - " .. tostring(entry.error or "Unavailable")
    elseif entry.active then
      label = label
        .. " - companion away: "
        .. tostring(entry.companionSpecies or "companion")
        .. " ("
        .. tostring(entry.companionSteps or 0)
        .. " steps)"
    else
      label = label .. " - no companion away"
    end
    children[#children + 1] = MenuSurface.control({
      id = "save:" .. entry.saveId,
      layer = "rows",
      rect = rect,
      action = { kind = "select_mon", box = 0, slot = 0, saveId = entry.saveId },
      focusable = true,
      children = {
        MenuSurface.fill({ layer = "rows", rect = rect, color = face }),
        MenuSurface.text({
          layer = "rows",
          value = label,
          role = "ui",
          placement = {
            mode = "box",
            box = {
              x = rect.x + 6,
              y = rect.y + 8,
              width = rect.width - 12,
              height = 20,
              alignment = "left",
              textX = 0,
              textY = 0,
            },
            alignment = "left",
          },
        }),
      },
    })
  end
  local footerY = top + (lastVisible - firstVisible + 1) * rowStep + 4
  if self._pickerScroll > 0 or lastVisible < #self._entries then
    children[#children + 1] = MenuSurface.text({
      layer = "rows",
      value = "MORE SAVES - USE UP/DOWN",
      role = "ui",
      placement = {
        mode = "box",
        box = {
          x = 16,
          y = footerY,
          width = self._width - 32,
          height = 20,
          alignment = "left",
          textX = 0,
          textY = 0,
        },
        alignment = "left",
      },
    })
    footerY = footerY + 24
  end
  if self._error ~= nil then
    children[#children + 1] = MenuSurface.text({
      layer = "rows",
      value = self._error,
      role = "ui",
      placement = {
        mode = "box",
        box = {
          x = 16,
          y = footerY,
          width = self._width - 32,
          height = 20,
          alignment = "left",
          textX = 0,
          textY = 0,
        },
        alignment = "left",
      },
    })
  end
  self._pickerPlanKey = planKey
  self._pickerPlan = MenuSurface.build({ "rows" }, MenuSurface.group({ children = children }), {
    textRoles = { ui = true },
  })
  return self._pickerPlan
end

function PokewalkerMode:_ensurePickerText()
  if self._pickerText ~= nil then
    return
  end
  local runtime = self._assetRuntime
  if runtime == nil or type(runtime.preparationQueue) ~= "table" or type(runtime.decoded) ~= "table" then
    return
  end
  if self._pickerPool == nil then
    local okPool, pool = pcall(ImageAssetPool.new, self._cacheFs, {
      queue = runtime.preparationQueue,
      decoded = runtime.decoded,
    })
    if not okPool then
      return
    end
    self._pickerPool = pool
  end
  local okText, text = pcall(FieldTextRenderer.new, { cacheFs = self._cacheFs, imagePool = self._pickerPool })
  if okText then
    self._pickerText = text
  end
end

function PokewalkerMode:draw()
  if self._screen ~= nil then
    self._screen:draw(nil, nil)
    return
  end
  if self._closed then
    return
  end
  local graphics = type(_G.love) == "table" and _G.love.graphics or nil
  if graphics == nil or type(graphics.rectangle) ~= "function" then
    return
  end
  local plan = self:pickerPlan()
  if plan == nil then
    return
  end
  local text = self._pickerText
  MenuSurface.draw(plan, {
    fill = function(op)
      local tint = op.color
      graphics.setColor(tint.r, tint.g, tint.b, tint.a)
      graphics.rectangle("fill", op.rect.x, op.rect.y, op.rect.width, op.rect.height)
    end,
    text = function(op)
      if text == nil or type(text.drawText) ~= "function" then
        return
      end
      local box = type(op.placement) == "table" and op.placement.box or nil
      if type(box) == "table" then
        pcall(function()
          text:drawText(op.value, math.floor(box.x), math.floor(box.y))
        end)
      end
    end,
  })
  if type(graphics.setColor) == "function" then
    graphics.setColor(1, 1, 1, 1)
  end
end

-- Semantic input edges shared by keyboard, touch, mouse, and gamepad.
-- Screen-bound edges apply at the screen's current tick without
-- advancing time; the App clock in update() owns tick advancement.

function PokewalkerMode:_semanticCancel()
  if self._closed then
    return
  end
  if self._screen ~= nil then
    self._screen:applyEvents({ { type = "cancel" } })
  else
    self:close()
  end
end

---@param direction string
function PokewalkerMode:_semanticNavigate(direction)
  if self._closed then
    return
  end
  if self._screen ~= nil then
    self._screen:applyEvents({ { type = "navigate", direction = direction } })
    return
  end
  if direction ~= "up" and direction ~= "down" then
    return
  end
  if #self._entries > 0 then
    local index = 1
    for position, entry in ipairs(self._entries) do
      if entry.saveId == self._pickerFocus then
        index = position
        break
      end
    end
    if direction == "down" then
      index = math.min(#self._entries, index + 1)
    else
      index = math.max(1, index - 1)
    end
    self._pickerFocus = self._entries[index].saveId
    self._error = nil
  end
end

function PokewalkerMode:_semanticConfirm()
  if self._closed then
    return
  end
  if self._screen ~= nil then
    self._screen:applyEvents({ { type = "confirm" } })
    return
  end
  local target = self._pickerFocus
  if target ~= nil then
    for _, entry in ipairs(self._entries) do
      if entry.saveId == target then
        if entry.actionable then
          self:select(entry.saveId)
        else
          self._error = entry.error or "That save cannot use the companion"
        end
        return
      end
    end
  end
end

---@param key string
---@param isrepeat boolean? held-key autorepeat is not a semantic edge
function PokewalkerMode:keypressed(key, _, isrepeat)
  if self._closed or isrepeat == true then
    return
  end
  if HgssInputBindings.isCancelKey(key) then
    self:_semanticCancel()
  elseif key == "up" or key == "down" or key == "left" or key == "right" then
    self:_semanticNavigate(key)
  elseif HgssInputBindings.isActionKey(key) then
    self:_semanticConfirm()
  end
end

-- Gamepad tokens arrive normalized by the App host (a/b/dpad), the same
-- vocabulary the Main Menu consumes.
---@param button string
function PokewalkerMode:gamepadpressed(_, button)
  if self._closed then
    return
  end
  local directions = { dpup = "up", dpdown = "down", dpleft = "left", dpright = "right" }
  if button == "b" then
    self:_semanticCancel()
  elseif button == "a" then
    self:_semanticConfirm()
  elseif directions[button] ~= nil then
    self:_semanticNavigate(directions[button])
  end
end

function PokewalkerMode:gamepadreleased() end

-- Picker pointer selection over the published plan's row rects.
---@param x number
---@param y number
function PokewalkerMode:_pickerPress(x, y)
  if self._screen ~= nil or self._closed then
    return
  end
  local plan = self:pickerPlan()
  if plan == nil then
    return
  end
  local target = MenuSurface.hitTest(plan, x, y)
  if target == nil then
    return
  end
  local action = target.action
  if type(action) == "table" and type(action.saveId) == "string" then
    self._pickerFocus = action.saveId
    local entry = self:_entryFor(action.saveId)
    if entry ~= nil then
      self:select(action.saveId)
    else
      for _, candidate in ipairs(self._entries) do
        if candidate.saveId == action.saveId then
          self._error = candidate.error or "That save cannot use the companion"
        end
      end
    end
  end
end

---@param kind string
---@param pointerId string
---@param x number
---@param y number
function PokewalkerMode:_screenPointer(kind, pointerId, x, y)
  if self._screen == nil or self._closed then
    return
  end
  self._screen:applyEvents({ { type = kind, pointerId = pointerId, x = x, y = y } })
end

---@param x number
---@param y number
---@param button number
function PokewalkerMode:mousepressed(x, y, button)
  if button ~= 1 then
    return
  end
  if self._screen ~= nil then
    self:_screenPointer("pointer_down", "mouse:1", x, y)
    return
  end
  self:_pickerPress(x, y)
end

---@param x number
---@param y number
function PokewalkerMode:mousemoved(x, y)
  self:_screenPointer("pointer_move", "mouse:1", x, y)
end

-- The matching release ends the contact the published host plan
-- captures on press; without it no later press can map.
---@param x number
---@param y number
---@param button number
function PokewalkerMode:mousereleased(x, y, button)
  if button ~= 1 then
    return
  end
  self:_screenPointer("pointer_up", "mouse:1", x, y)
end

-- Real touch contacts arrive through the App's touch callbacks (the
-- synthesized mouse events for touches are dropped App-side), under the
-- same `touch:<id>` pointer identity MainMenuState uses.
---@param id unknown
---@param x number
---@param y number
function PokewalkerMode:touchpressed(id, x, y)
  if self._screen ~= nil then
    self:_screenPointer("pointer_down", "touch:" .. tostring(id), x, y)
    return
  end
  self:_pickerPress(x, y)
end

---@param id unknown
---@param x number
---@param y number
function PokewalkerMode:touchmoved(id, x, y)
  self:_screenPointer("pointer_move", "touch:" .. tostring(id), x, y)
end

---@param id unknown
---@param x number
---@param y number
function PokewalkerMode:touchreleased(id, x, y)
  self:_screenPointer("pointer_up", "touch:" .. tostring(id), x, y)
end

---@param focused boolean
function PokewalkerMode:focus(focused)
  if not focused and self._screen ~= nil and type(self._screen.cancelPointerCapture) == "function" then
    self._screen:cancelPointerCapture()
  end
end

---@param width number
---@param height number
function PokewalkerMode:resize(width, height)
  self._width, self._height = width, height
  self._display = nil
  self._pickerPlan = nil
  self._pickerPlanKey = nil
  if self._screen ~= nil and type(self._screen.cancelPointerCapture) == "function" then
    self._screen:cancelPointerCapture()
  end
end

-- The companion screen's host facts: the whole drawable, measured once
-- per size. A resize re-measures, and the screen re-places its fixed
-- device pane on its next publication.
---@return DisplayMeasurement
function PokewalkerMode:_measureDisplay()
  if self._display == nil then
    self._display = self._displayContext:measure(self._width, self._height)
  end
  return self._display
end

function PokewalkerMode:_releasePickerText()
  if self._pickerText ~= nil and type(self._pickerText.release) == "function" then
    pcall(function()
      self._pickerText:release()
    end)
  end
  self._pickerText = nil
  if self._pickerPool ~= nil and type(self._pickerPool.dispose) == "function" then
    pcall(function()
      self._pickerPool:dispose()
    end)
  end
  self._pickerPool = nil
end

function PokewalkerMode:close()
  if self._closed then
    return
  end
  self._closed = true
  self:_releasePickerText()
  self:_closeScreen()
  if not self._resultSent then
    self._resultSent = true
    self._onResult({ kind = "main_menu" })
  end
end

function PokewalkerMode:dispose()
  if self._closed then
    return
  end
  self._closed = true
  self:_releasePickerText()
  self:_closeScreen()
end

return PokewalkerMode
