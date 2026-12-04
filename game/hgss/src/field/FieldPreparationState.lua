-- Pending field-entry ownership for Continue and the New Game handoff.
-- It tracks three independent readiness interests instead of one global
-- gate: entry planning, the static field runtime, and the entry target
-- location. Continue loads its saved record on the first update without
-- waiting for either closure, stages the saved destination through a
-- PreparedFieldEntry across updates (scene plus outdoor physical coverage,
-- without blocking the loading cover), and transfers the staged loader
-- and coverage into the already-composed field exactly once, only when
-- the target and the runtime are both ready. New Game derives and
-- demands its target the same way, and both entries transfer to the
-- already-composed field exactly once, only when the target and the
-- runtime are both ready. The loader factory is total-or-throw: a
-- factory failure raises directly with no invalid candidate or save
-- repaired or published, and the loading cover owns no readiness or
-- failure policy.
-- Cancellation remains available while pending and publishes nothing.

local HgssLoadingPresentation = require("libs.hgss.src.ui.HgssLoadingPresentation")
local PreparedFieldEntry = require("game.hgss.src.field.PreparedFieldEntry")

---@class FieldPreparationOptions
---@field kind "continue"|"newgame"
---@field cacheFs table<string, unknown> selected epoch's installed generated view
---@field saveId string? Continue only: the catalog-visible save to load on the first update
---@field assetRuntime { cacheFs: table<string, unknown>, decoded: table<string, unknown>, preparationQueue: table<string, unknown> }? selected CPU runtime staging the Continue destination
---@field candidate table<string, unknown>? New Game only: the finalized Oak candidate
---@field versionId string selected game version, carried for diagnostics
---@field startupPairIndex integer selected walking pair, decorative only
---@field derivedAssets table<string, function> semantic derived-asset host
---@field saveStore table<string, unknown>? Continue only: the normalizing save store
---@field createLoader fun(): table<string, unknown> loader factory owned by the HGSS composition
---@field preparedEntry table<string, unknown>? staged Continue destination, built once the saved record loads
---@field enterField fun(record: table<string, unknown>, extraOptions: table<string, unknown>?) ownership transfer
---@field onCancel fun()? return to the owning menu
---@field displayContext DisplayContext? host topology and safe-area provider

---@class FieldPreparationLoading
---@field adoptGeneratedAssets fun(self: FieldPreparationLoading, cacheFs: table<string, unknown>): boolean, unknown?
---@field update fun(self: FieldPreparationLoading, dt: number)
---@field draw fun(self: FieldPreparationLoading, status: table<string, unknown>)
---@field resize fun(self: FieldPreparationLoading, width: number, height: number)
---@field dispose fun(self: FieldPreparationLoading)

---@class FieldPreparationState
---@field kind string
---@field saveId string?
---@field candidate table<string, unknown>?
---@field versionId string
---@field cacheFs table<string, unknown>
---@field startupPairIndex integer
---@field derivedAssets table<string, function>
---@field saveStore table<string, unknown>?
---@field assetRuntime table<string, unknown>? selected CPU runtime staging the Continue destination
---@field createLoader fun(): table<string, unknown>
---@field loader table<string, unknown>? retained planning loader, built once planning is ready
---@field enterField fun(record: table<string, unknown>, extraOptions: table<string, unknown>?)
---@field onCancel fun()?
---@field phase "assets"|"location"|"done"
---@field planningReady boolean entry planning observed ready
---@field runtimeReady boolean static field runtime observed ready
---@field loadAttempted boolean Continue only: the one-shot save load already ran
---@field record table<string, unknown>?
---@field target { idOrSymbol: integer|string, fieldX: integer, fieldZ: integer }?
---@field transferred boolean
---@field cancelled boolean
---@field loading FieldPreparationLoading?
---@field loaderArtObserved boolean
---@field loaderArtFailure unknown?
---@field drawObserved boolean one genuine loader draw while actually active
local FieldPreparationState = {}
FieldPreparationState.__index = FieldPreparationState

---@param options FieldPreparationOptions
---@return FieldPreparationState
function FieldPreparationState.new(options)
  assert(type(options) == "table", "field preparation requires its composition")
  assert(options.kind == "continue" or options.kind == "newgame", "field preparation kind is continue or newgame")
  assert(type(options.versionId) == "string" and options.versionId ~= "", "field preparation requires a versionId")
  assert(
    type(options.startupPairIndex) == "number"
      and options.startupPairIndex % 1 == 0
      and options.startupPairIndex >= 1
      and options.startupPairIndex <= HgssLoadingPresentation.walkerPairCount(),
    "field preparation requires the selected walking pair 1.." .. tostring(HgssLoadingPresentation.walkerPairCount())
  )
  assert(type(options.derivedAssets) == "table", "field preparation requires the derived-asset host")
  assert(type(options.createLoader) == "function", "field preparation requires its metadata-only loader factory")
  assert(type(options.enterField) == "function", "field preparation requires its field transfer")
  if options.kind == "continue" then
    assert(type(options.saveId) == "string" and options.saveId ~= "", "Continue preparation requires a saveId")
    assert(type(options.saveStore) == "table", "Continue preparation requires the save store")
  else
    assert(type(options.candidate) == "table", "New Game preparation requires the finalized candidate")
  end
  local self = setmetatable({
    kind = options.kind,
    saveId = options.saveId,
    candidate = options.candidate,
    versionId = options.versionId,
    cacheFs = options.cacheFs,
    derivedAssets = options.derivedAssets,
    saveStore = options.saveStore,
    createLoader = options.createLoader,
    assetRuntime = options.assetRuntime,
    preparedEntry = nil,
    loader = nil,
    enterField = options.enterField,
    onCancel = options.onCancel,
    phase = "assets",
    planningReady = false,
    runtimeReady = false,
    loadAttempted = false,
    record = nil,
    target = nil,
    transferred = false,
    cancelled = false,
    startupPairIndex = options.startupPairIndex,
    loading = HgssLoadingPresentation.new({
      versionId = options.versionId,
      pairIndex = options.startupPairIndex,
      width = love.graphics.getWidth(),
      height = love.graphics.getHeight(),
      displayContext = options.displayContext,
    }),
    loaderArtObserved = false,
    loaderArtFailure = nil,
    drawObserved = false,
    _perfWait = nil,
  }, FieldPreparationState)
  -- The themed stage is painted from the first frame, so its walking
  -- sprites are enrolled with it: the shared worker starts compiling the
  -- walker catalog before the loader's first draw instead of after it.
  -- Adoption still polls on update, so a pending demand stays retryable
  -- and failures stay cosmetic.
  self:_enrollLoaderArt()
  return self
end

-- One fire-and-forget enrollment of the shared walking visuals behind the
-- themed stage. The outcome is deliberately unobserved here: the first
-- update polls, latches, and adopts exactly as before.
function FieldPreparationState:_enrollLoaderArt()
  if self.loading == nil then
    return
  end
  pcall(self.derivedAssets.requestStartupWalker, "near")
end

function FieldPreparationState:_pollLoaderArt()
  if self.loaderArtObserved or self.loading == nil then
    return
  end
  -- The loading cover is decorative: any failure in this whole sequence
  -- latches once as a cosmetic diagnostic and never blocks or cancels the
  -- required preparation below. A pending shared demand stays retryable.
  -- The selected pair stays local to the presentation lookup below.
  local observed, ready, failure = pcall(self.derivedAssets.requestStartupWalker, "near")
  if not observed then
    self.loaderArtFailure = ready
    self.loaderArtObserved = true
    return
  end
  if failure ~= nil then
    self.loaderArtFailure = failure
    self.loaderArtObserved = true
    return
  end
  if ready ~= true then
    return
  end
  local adopted, adoptedResult, adoptionError = pcall(function()
    return self.loading:adoptGeneratedAssets(assert(self.cacheFs, "field preparation lost its generated view"))
  end)
  self.loaderArtObserved = true
  if not adopted then
    self.loaderArtFailure = adoptedResult
  elseif not adoptedResult then
    self.loaderArtFailure = adoptionError
  end
end

---@param name string milestone interest to observe
---@param kind string "planning"|"runtime"
function FieldPreparationState:_pollMilestone(name, kind)
  -- The semantic host is a plain function table (dot calls, no self).
  -- Repeating the required interest re-affirms it; the host answers with
  -- current readiness, so a pending prerequisite is simply observed again
  -- on the next update. A reported failure raises directly.
  local ready, failure = self.derivedAssets.requestMilestone(name, "required")
  if failure ~= nil then
    error(failure, 0)
  end
  if ready then
    if kind == "planning" then
      self.planningReady = true
    else
      self.runtimeReady = true
    end
  else
    -- A still-pending required milestone genuinely holds the transfer:
    -- the phase is proven, so this is a compilation gate.
    self._perfWait = "compilation"
  end
end

function FieldPreparationState:_ensureLoader()
  -- The planning loader is legal once entry planning is ready: build it
  -- exactly once, then reuse the retained loader for every later update.
  if self.loader ~= nil then
    return
  end
  local factory = assert(self.createLoader, "field preparation requires its metadata-only loader factory")
  self.loader = assert(factory())
end

function FieldPreparationState:_loadContinue()
  -- The normalized store record carries its own destination: one direct
  -- load on the first update, independent of closure readiness, with no
  -- retry and no semantic revalidation beyond the destination envelope.
  self.loadAttempted = true
  local store = assert(self.saveStore, "Continue preparation requires the save store")
  local saveId = assert(self.saveId, "Continue preparation requires a saveId")
  local record = store.load(store, saveId)
  if record == nil then
    error("save could not be loaded: " .. tostring(saveId), 0)
  end
  if type(record.mapId) ~= "number" or type(record.fieldX) ~= "number" or type(record.fieldZ) ~= "number" then
    error("loaded save carries no field location: " .. tostring(saveId), 0)
  end
  self.record = record
  self.target = { idOrSymbol = record.mapId, fieldX = record.fieldX, fieldZ = record.fieldZ }
end

function FieldPreparationState:_planNewGameTarget()
  local candidate = assert(self.candidate, "New Game preparation requires the finalized candidate")
  local location = candidate.location
  if type(location) ~= "table" or type(location.mapSymbol) ~= "string" then
    error("finalized candidate carries no map location", 0)
  end
  if type(location.fieldX) ~= "number" or type(location.fieldZ) ~= "number" then
    error("finalized candidate carries no local field position", 0)
  end
  -- A new game's location is local to its map; the loader converts it to
  -- the same global domain normal loading uses.
  local loader = assert(self.loader, "target planning requires the retained planning loader")
  local position = loader:globalPosition(location.mapSymbol, location.fieldX, location.fieldZ)
  self.record = candidate
  self.target = { idOrSymbol = location.mapSymbol, fieldX = position.x, fieldZ = position.z }
  self.phase = "location"
end

---@private builds the staged Continue destination once the saved record is loaded
function FieldPreparationState:_createContinueEntry()
  if self.preparedEntry ~= nil then
    return
  end
  local record = assert(self.record, "Continue staging requires its loaded record")
  local assetRuntime = assert(self.assetRuntime, "Continue preparation requires the selected CPU runtime")
  self.preparedEntry = PreparedFieldEntry.new({
    versionId = self.versionId,
    cacheFs = assert(self.cacheFs, "Continue preparation requires its generated view"),
    derivedAssets = self.derivedAssets,
    savedTarget = { mapId = record.mapId, fieldX = record.fieldX, fieldZ = record.fieldZ },
    assetRuntime = assetRuntime,
  })
end

function FieldPreparationState:_pollGeometry()
  if self.kind == "continue" then
    return self:_pollContinueGeometry()
  end
  local target = assert(self.target, "geometry demand requires its target")
  local loader = assert(self.loader, "geometry demand requires the retained planning loader")
  -- Save entry holds the field until the neighbor ring stages: an
  -- initial outdoor arrival presents with its first moves already
  -- compiled. Indoor targets carry no physical ring, so the option is a
  -- no-op for them.
  local ready, failure = loader:requestLocation(target.idOrSymbol, target.fieldX, target.fieldZ, "required", {
    neighborUrgency = "required",
  })
  if failure ~= nil then
    error(failure, 0)
  end
  if not ready then
    self._perfWait = "compilation"
    return
  end
  if not self.runtimeReady then
    -- Either entry demands its destination while the runtime is still
    -- pending, but the transfer waits until both closures are ready.
    return
  end
  -- One genuine loader frame precedes the transfer: an otherwise ready
  -- entry never skips its visible stage. Destination planning and geometry
  -- demand above keep running while the first frame is still pending.
  if not self.drawObserved then
    return
  end
  local record = assert(self.record, "field transfer requires its record")
  assert(self.kind == "newgame", "New Game transfer requires the finalized candidate")
  self.enterField(record, { initialFadeIn = true })
  self.transferred = true
  self.phase = "done"
  if self.loading ~= nil then
    self.loading:dispose()
    self.loading = nil
  end
end

-- Continue transfer: the single staged entry owns the authoritative
-- destination demand (destination plus the required neighbor closure for safe
-- first movement), the resident scene task, and any prepared outdoor coverage.
-- The static runtime and one genuine loader frame must also be ready. The
-- staged transfer moves the resident loader (and any prepared outdoor coverage)
-- into the field instead of finishing anything synchronously at commit; a
-- construction failure releases the unclaimed transfer exactly once instead of
-- leaking a second resident copy.
function FieldPreparationState:_pollContinueGeometry()
  local entry = self.preparedEntry
  if entry == nil then
    -- Staged destination builds once entry planning is ready; poll again
    -- after the update creates it instead of failing the pending path.
    return
  end
  local entryReady, entryFailure = entry:poll("required")
  if entryFailure ~= nil then
    error(entryFailure, 0)
  end
  if not entryReady then
    -- Destination staging overlaps runtime readiness and its phase is not
    -- proven: a simultaneous still-pending required milestone keeps its
    -- compilation gate instead.
    if self._perfWait == nil then
      self._perfWait = "assets"
    end
    return
  end
  if not self.runtimeReady then
    -- Either entry demands its destination while the runtime is still
    -- pending, but the transfer waits until both closures are ready.
    return
  end
  -- One genuine loader frame precedes the transfer: an otherwise ready
  -- entry never skips its visible stage. Destination staging above keeps
  -- advancing while the first frame is still pending.
  if not self.drawObserved then
    return
  end
  local record = assert(self.record, "field transfer requires its record")
  local transfer = entry:take()
  local ok, transferError = pcall(self.enterField, record, { preparedEntry = transfer })
  if not ok then
    transfer:dispose()
    error(transferError, 0)
  end
  self.transferred = true
  self.phase = "done"
  if self.loading ~= nil then
    self.loading:dispose()
    self.loading = nil
  end
end

-- Game entry preparation (new game or continue) is genuinely blocking until it
-- hands off; ordinary field travel never claims this policy.
---@return boolean
function FieldPreparationState:isPreparingAssets()
  return not self.transferred and not self.cancelled and self.phase ~= "done"
end

-- Read-only field-entry projection: the last update's actually pending
-- branch, or nothing when the entry is ready, transferred, cancelled, or
-- terminal. Ready-but-unpainted loader dwell, save loading, authored
-- paint, and the transfer itself never count.
---@return string? category or nil
---@return string? static context or nil
function FieldPreparationState:performanceWait()
  if self.transferred or self.cancelled or self.phase == "done" then
    return nil, nil
  end
  local pending = self._perfWait
  if pending == "compilation" or pending == "preparation" or pending == "assets" then
    return pending, "Field entry"
  end
  return nil, nil
end

function FieldPreparationState:update(dt)
  if self.loading ~= nil then
    self.loading:update(dt or 0)
  end
  if self.transferred or self.cancelled or self.phase == "done" then
    return
  end
  -- Fresh observation every tick: the branch polls below re-arm the
  -- pending reason when the transfer is still genuinely held.
  self._perfWait = nil
  self:_pollLoaderArt()
  if self.kind == "continue" and not self.loadAttempted then
    self:_loadContinue()
  end
  if not self.planningReady then
    self:_pollMilestone("field-planning", "planning")
  end
  if not self.runtimeReady then
    self:_pollMilestone("field-runtime", "runtime")
  end
  if self.loader == nil and self.kind ~= "continue" then
    -- Only the New Game handoff retains the metadata-only planning loader.
    -- Continue stages its saved destination through the single
    -- PreparedFieldEntry, which already owns the authoritative demand,
    -- resident scene task, and outdoor coverage; a second planning loader
    -- would re-evaluate the world and traverse the same demand twice.
    -- The loader needs entry planning, and for Continue the loaded
    -- record: neither entry waits for the static runtime to start
    -- destination work.
    local canBuild = self.planningReady and (self.kind ~= "continue" or self.record ~= nil)
    if not canBuild then
      return
    end
    self:_ensureLoader()
  elseif self.kind == "continue" then
    if self.record == nil then
      return
    end
  end
  if self.kind == "continue" and self.preparedEntry == nil and self.record ~= nil and self.planningReady then
    -- The staged destination needs entry planning (it reads the world
    -- catalog planning publishes) but never waits for the static runtime:
    -- scene and coverage staging overlap runtime readiness.
    self:_createContinueEntry()
  end
  if self.target == nil then
    if self.kind == "continue" then
      return
    end
    self:_planNewGameTarget()
  end
  if self.phase ~= "location" then
    self.phase = "location"
  end
  self:_pollGeometry()
end

function FieldPreparationState:draw()
  if self.loading ~= nil then
    self.loading:draw({ message = "Loading your saved game", artFailure = self.loaderArtFailure })
    if not self.transferred and not self.cancelled and self.phase ~= "done" then
      self.drawObserved = true
    end
  end
end

function FieldPreparationState:resize(width, height)
  if self.loading ~= nil then
    self.loading:resize(width, height)
  end
end

---@param key string
function FieldPreparationState:keypressed(key, _, _)
  if key == "escape" and not self.transferred and not self.cancelled then
    self.cancelled = true
    if self.loading ~= nil then
      self.loading:dispose()
      self.loading = nil
    end
    if self.onCancel then
      self.onCancel()
    end
  end
end

function FieldPreparationState:gamepadpressed(_, button)
  if button == "b" then
    self:keypressed("escape")
  end
end

function FieldPreparationState:dispose()
  -- Cancellation or replacement never publishes a save or leaks the pending
  -- entry: the candidate stays with its task and the payload with its
  -- store; only this state's references are dropped. The borrowed loader
  -- stays with its owner; this state acquires no entries through it. A
  -- staged but untransferred Continue destination is released here.
  self.cancelled = true
  local preparedEntry = self.preparedEntry
  self.preparedEntry = nil
  if preparedEntry ~= nil then
    preparedEntry:dispose()
  end
  if self.loading ~= nil then
    self.loading:dispose()
    self.loading = nil
  end
  self.candidate = nil
  self.record = nil
  self.target = nil
  self.createLoader = nil
  self.loader = nil
end

return FieldPreparationState
