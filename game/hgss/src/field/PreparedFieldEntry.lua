-- One-shot prepared field-entry owner for the fresh New Game route and the
-- Continue route. While the Oak intro plays (or the Continue loading cover
-- shows) it stages the actual destination runtime map through the
-- authoritative FieldMapLoader (same presentation collaborators the field
-- runtime uses) and retains it without starting field simulation: no
-- session, no actors, no map-entry scripts, no play-time clock. For an
-- outdoor Continue destination it additionally stages the session-owned
-- physical coverage. At the handoff the route takes the transfer exactly
-- once and the field runtime claims the identical loader and queue (plus
-- the prepared coverage, if any), so the initial load hits the
-- already-resident entry instead of rebuilding the map behind a visible
-- preparation state.

local MapAssetCache = require("libs.assets.src.MapAssetCache")
local FieldMapLoader = require("libs.hgss.src.world.FieldMapLoader")
local MapSceneLoader = require("libs.hgss.src.presentation.MapSceneLoader")
local NeighborRing = require("libs.hgss.src.presentation.NeighborRing")
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")

-- Main-thread scene work advanced per Oak poll: enough to make steady
-- progress at 60Hz without blocking the intro timeline.
local POLL_WORK_UNITS = 8

---@class PreparedFieldEntry
---@field versionId string selected game version, carried for transfer validation
---@field location { mapSymbol: string, fieldX: integer, fieldZ: integer, facing: string }? immutable opening identity (opening entries only)
---@field _savedTarget { mapId: integer, fieldX: integer, fieldZ: integer }? immutable saved identity in global coordinates (Continue entries only)
---@field _derivedAssets table<string, function> borrowed semantic derived-asset host
---@field _cacheFs table<string, unknown> selected epoch's installed generated view
---@field _assetRuntime { cacheFs: table<string, unknown>, decoded: table<string, unknown>, preparationQueue: table<string, unknown> } borrowed selected CPU runtime
---@field _imageAssets table<string, unknown>? session image owner adopted from options or built over the selected runtime; moved exactly once on take
---@field _ownsImageAssets boolean true only when this entry built the image owner itself
---@field _sceneLoader table<string, unknown>? injected scene owner (production uses the presentation scene loader)
---@field _neighborLoader table<string, unknown>? injected neighbor owner (production uses the neighbor ring)
---@field _queue table<string, unknown>? borrowed selected preparation queue, present until take/dispose
---@field _loader FieldMapLoader? owned runtime-map assembler, present until take/dispose
---@field _task table<string, unknown>? outstanding staged load, present while preparation advances
---@field _coverageTask table<string, unknown>? outstanding staged physical coverage (outdoor Continue only)
---@field _coverage table<string, unknown>? staged session-owned physical coverage, moved exactly once on take
---@field _ready boolean
---@field _failure unknown?
---@field _taken boolean
---@field _disposed boolean
local PreparedFieldEntry = {}
PreparedFieldEntry.__index = PreparedFieldEntry

---@param options { versionId: string, cacheFs: table<string, unknown>, derivedAssets: table<string, function>, location: table<string, unknown>?, savedTarget: { mapId: integer, fieldX: integer, fieldZ: integer }?, assetRuntime: { cacheFs: table<string, unknown>, decoded: table<string, unknown>, preparationQueue: table<string, unknown> }, sceneLoader?: table<string, unknown>, neighborLoader?: table<string, unknown>, imageAssets?: table<string, unknown> }
---@return PreparedFieldEntry
function PreparedFieldEntry.new(options)
  assert(type(options) == "table", "prepared field entry requires its composition")
  local versionId = options.versionId
  assert(type(versionId) == "string" and versionId ~= "", "prepared field entry requires its selected version")
  local derivedAssets = options.derivedAssets
  assert(type(derivedAssets) == "table", "prepared field entry requires its borrowed derived host")
  local cacheFs = options.cacheFs
  assert(cacheFs ~= nil, "prepared field entry requires the selected epoch's installed generated view")
  local assetRuntime = options.assetRuntime
  assert(
    type(assetRuntime) == "table" and assetRuntime.cacheFs == cacheFs,
    "prepared field entry requires the selected CPU runtime"
  )
  local location = options.location
  local savedTarget = options.savedTarget
  assert(
    (location ~= nil) ~= (savedTarget ~= nil),
    "prepared field entry requires exactly one entry target: an opening location or a saved target"
  )
  local opening = nil
  if location ~= nil then
    assert(type(location) == "table", "prepared field entry requires its opening location")
    assert(type(location.mapSymbol) == "string", "prepared field entry requires a mapped opening location")
    assert(
      type(location.fieldX) == "number" and location.fieldX % 1 == 0,
      "prepared field entry requires an integer opening field position"
    )
    assert(
      type(location.fieldZ) == "number" and location.fieldZ % 1 == 0,
      "prepared field entry requires an integer opening field position"
    )
    opening = {
      mapSymbol = location.mapSymbol,
      fieldX = location.fieldX,
      fieldZ = location.fieldZ,
      facing = location.facing,
    }
  end
  local saved = nil
  if savedTarget ~= nil then
    assert(type(savedTarget) == "table", "prepared field entry requires its saved target")
    assert(
      type(savedTarget.mapId) == "number" and savedTarget.mapId % 1 == 0,
      "prepared field entry requires an integer saved map id"
    )
    assert(
      type(savedTarget.fieldX) == "number" and savedTarget.fieldX % 1 == 0,
      "prepared field entry requires an integer saved field position"
    )
    assert(
      type(savedTarget.fieldZ) == "number" and savedTarget.fieldZ % 1 == 0,
      "prepared field entry requires an integer saved field position"
    )
    saved = { mapId = savedTarget.mapId, fieldX = savedTarget.fieldX, fieldZ = savedTarget.fieldZ }
  end
  return setmetatable({
    versionId = versionId,
    location = opening,
    _savedTarget = saved,
    _derivedAssets = derivedAssets,
    _cacheFs = cacheFs,
    _assetRuntime = assetRuntime,
    _sceneLoader = options.sceneLoader,
    _neighborLoader = options.neighborLoader,
    _imageAssets = options.imageAssets,
    _ownsImageAssets = false,
    _queue = nil,
    _loader = nil,
    _task = nil,
    _coverageTask = nil,
    _coverage = nil,
    _ready = false,
    _failure = nil,
    _taken = false,
    _disposed = false,
  }, PreparedFieldEntry)
end

---@private releases owned resources in runtime teardown order (coverage,
---loader, image owner); the selected queue is borrowed, never released.
---Pending staged tasks release before their loader/image owner so no
---acquisition strands across cancellation.
function PreparedFieldEntry:_releaseOwned()
  local loader = self._loader
  local imageAssets = self._ownsImageAssets and self._imageAssets or nil
  local task = self._task
  local coverageTask = self._coverageTask
  local coverage = self._coverage
  self._loader = nil
  self._queue = nil
  self._imageAssets = nil
  self._ownsImageAssets = false
  self._task = nil
  self._coverageTask = nil
  self._coverage = nil
  -- Pending scene and coverage tasks own acquisitions (scene runtimes,
  -- collisions, queue interests) until publication; cancel them before the
  -- loader/image owner they borrowed so retries never leak. A taken result
  -- already cleared _task, so any outstanding task here is untaken and
  -- loader-unowned.
  if task ~= nil and type(task.release) == "function" then
    pcall(task.release, task)
  end
  if coverageTask ~= nil then
    coverageTask:release()
  end
  -- Resident coverage holds leases on the session image owner, so it
  -- releases before the loader and the image owner (mirroring
  -- FieldRuntime/_releaseOwned teardown order).
  if coverage ~= nil then
    coverage:release()
  end
  if loader ~= nil then
    loader:release()
  end
  -- The session image owner is disposed after every scene lease has been
  -- returned through the loader release above. An adopted owner stays
  -- with its composer.
  if imageAssets ~= nil then
    imageAssets:dispose()
  end
end

---@private builds the owned presentation loader on first poll; failures are terminal
---@return boolean built
function PreparedFieldEntry:_ensureLoader()
  if self._loader ~= nil then
    return true
  end
  local cacheFs = assert(self._cacheFs, "prepared field entry lost its generated view")
  local okWorld, worldOrError = pcall(function()
    return assert(
      cacheFs:loadLua(MapAssetCache.worldPath()),
      "field world metadata is unavailable although entry preparation is running"
    )
  end)
  if not okWorld then
    self._failure = worldOrError
    return false
  end
  local runtime = assert(self._assetRuntime, "prepared field entry lost the selected CPU runtime")
  local queue = runtime.preparationQueue
  -- The session image owner borrows the selected queue and decoded owner. An
  -- injected owner is adopted (its composer keeps disposal), while the default
  -- scene-loader path builds the entry-owned owner here so the prepared
  -- bedroom borrows it before the first scene starts. Either way the entry
  -- moves one image owner, never the selected queue, on take.
  if self._imageAssets == nil and self._sceneLoader == nil then
    local okPool, poolOrError = pcall(ImageAssetPool.new, cacheFs, {
      queue = queue,
      decoded = runtime.decoded,
    })
    if not okPool then
      self._failure = poolOrError
      return false
    end
    self._imageAssets = poolOrError
    self._ownsImageAssets = true
  end
  local function acquireResidentSource(reference)
    return queue:acquireSource(reference)
  end
  local okLoader, loaderOrError = pcall(FieldMapLoader.new, cacheFs, worldOrError, {
    sceneLoader = self._sceneLoader or MapSceneLoader,
    neighborLoader = self._neighborLoader or NeighborRing,
    assetPreparation = queue,
    decoded = runtime.decoded,
    acquireSource = acquireResidentSource,
    imageAssets = self._imageAssets,
    derivedAssets = self._derivedAssets,
  })
  if not okLoader then
    self._failure = loaderOrError
    return false
  end
  self._queue = queue
  self._loader = loaderOrError
  return true
end

-- Advances preparation without blocking: nonblocking location demand first,
-- then bounded staged scene work once the derived closure is ready. A
-- terminal preparation failure is sticky and surfaces here; it is never
-- retried into a second post-Oak loader.
---@param urgency string? derived demand urgency while the staged load is not yet started
---@return boolean ready
---@return unknown? failure
function PreparedFieldEntry:poll(urgency)
  if self._disposed then
    return false
  end
  if self._failure ~= nil then
    return false, self._failure
  end
  if self._ready then
    return true
  end
  if not self:_ensureLoader() then
    return false, self._failure
  end
  local loader = assert(self._loader)
  if self._savedTarget ~= nil then
    return self:_pollSaved(loader, urgency)
  end
  return self:_pollOpening(loader, urgency)
end

---@private stages the opening bedroom: demand, one staged scene task, ready
---@param loader FieldMapLoader
---@param urgency string?
---@return boolean ready
---@return unknown? failure
function PreparedFieldEntry:_pollOpening(loader, urgency)
  local location = assert(self.location, "an opening entry requires its opening location")
  if self._task == nil then
    local position = loader:globalPosition(location.mapSymbol, location.fieldX, location.fieldZ)
    local ready, failure = loader:requestLocation(location.mapSymbol, position.x, position.z, urgency or "near")
    if failure ~= nil then
      self._failure = failure
      self:_releaseOwned()
      return false, self._failure
    end
    if not ready then
      return false
    end
    local okTask, taskOrError = pcall(loader.beginLoad, loader, location.mapSymbol)
    if not okTask then
      self._failure = taskOrError
      self:_releaseOwned()
      return false, self._failure
    end
    self._task = taskOrError
  end
  local task = assert(self._task)
  local okAdvance, advanceErr = pcall(task.advance, task, POLL_WORK_UNITS)
  if not okAdvance then
    self._failure = advanceErr
    self:_releaseOwned()
    return false, self._failure
  end
  if not task:isReady() then
    return false
  end
  task:takeResult()
  self._task = nil
  self._ready = true
  return true
end

-- Stages a saved Continue destination: the same generated demand the
-- preparation screen already enrolls (destination plus the required
-- neighbor closure for safe first movement), then one staged scene task
-- and, for an outdoor destination, one staged physical coverage task. Every
-- phase advances in bounded work units across updates; the runtime adopts
-- the transfer instead of finishing anything synchronously at commit.
---@private
---@param loader FieldMapLoader
---@param urgency string?
---@return boolean ready
---@return unknown? failure
function PreparedFieldEntry:_pollSaved(loader, urgency)
  local target = assert(self._savedTarget, "a saved entry requires its saved target")
  if self._coverageTask == nil and self._coverage == nil then
    if self._task == nil then
      local ready, failure = loader:requestLocation(
        target.mapId,
        target.fieldX,
        target.fieldZ,
        urgency or "near",
        { neighborUrgency = "required" }
      )
      if failure ~= nil then
        self._failure = failure
        self:_releaseOwned()
        return false, self._failure
      end
      if not ready then
        return false
      end
      local okTask, taskOrError = pcall(loader.beginLoad, loader, target.mapId)
      if not okTask then
        self._failure = taskOrError
        self:_releaseOwned()
        return false, self._failure
      end
      self._task = taskOrError
    end
    local task = assert(self._task)
    local okAdvance, advanceErr = pcall(task.advance, task, POLL_WORK_UNITS)
    if not okAdvance then
      self._failure = advanceErr
      self:_releaseOwned()
      return false, self._failure
    end
    if not task:isReady() then
      return false
    end
    local stagedMap = task:takeResult()
    self._task = nil
    local scene = stagedMap.scene
    if scene == nil or scene.type ~= "outdoor" then
      self._ready = true
      return true
    end
    local position = { fieldX = target.fieldX, fieldZ = target.fieldZ }
    local okCoverage, coverageTaskOrError = pcall(loader.beginPhysicalCoverage, loader, stagedMap, position)
    if not okCoverage then
      self._failure = coverageTaskOrError
      self:_releaseOwned()
      return false, self._failure
    end
    self._coverageTask = coverageTaskOrError
  end
  local coverageTask = assert(self._coverageTask)
  local okAdvance, advanceErr = pcall(coverageTask.advance, coverageTask, POLL_WORK_UNITS)
  if not okAdvance then
    self._failure = advanceErr
    self:_releaseOwned()
    return false, self._failure
  end
  if not coverageTask:isReady() then
    return false
  end
  self._coverage = coverageTask:takeResult()
  self._coverageTask = nil
  self._ready = true
  return true
end

---@return boolean
function PreparedFieldEntry:isReady()
  return self._ready == true and self._failure == nil and not self._disposed
end

-- Takes the one-shot ownership transfer for the field runtime. The entry
-- keeps nothing; disposing it afterwards is a no-op.
---@return table<string, unknown> transfer with claim/dispose lifetime
function PreparedFieldEntry:take()
  assert(not self._disposed, "prepared field entry is disposed")
  assert(self._failure == nil, "prepared field entry failed")
  assert(self._ready, "prepared field entry is not ready")
  assert(not self._taken, "prepared field entry is already taken")
  self._taken = true
  local loader = assert(self._loader)
  local queue = assert(self._queue)
  -- The session image owner moves with the loader even when the entry only
  -- adopted it: the entry keeps nothing after take, and a failed claim or
  -- disposition below never touches a scene the runtime already owns.
  local imageAssets = self._imageAssets
  local ownsImageAssets = self._ownsImageAssets
  local coverage = self._coverage
  local savedTarget = self._savedTarget
  local opening = self.location
  local openingCopy = nil
  if opening ~= nil then
    openingCopy = {
      mapSymbol = opening.mapSymbol,
      fieldX = opening.fieldX,
      fieldZ = opening.fieldZ,
      facing = opening.facing,
    }
  end
  local savedCopy = nil
  if savedTarget ~= nil then
    savedCopy = { mapId = savedTarget.mapId, fieldX = savedTarget.fieldX, fieldZ = savedTarget.fieldZ }
  end
  self._loader = nil
  self._queue = nil
  self._imageAssets = nil
  self._ownsImageAssets = false
  self._task = nil
  self._coverageTask = nil
  self._coverage = nil
  local transfer = {
    versionId = self.versionId,
    _decoded = self._assetRuntime.decoded,
    location = openingCopy,
    savedTarget = savedCopy,
    _mapLoader = loader,
    _assetPreparation = queue,
    _imageAssets = imageAssets,
    _ownsImageAssets = ownsImageAssets,
    _coverage = coverage,
    _claimed = false,
    _released = false,
  }
  -- Claims the owned loader and image owner into the field runtime exactly
  -- once, keeping the selected preparation queue/decoded pair borrowed. The
  -- expected version and map identity must match the prepared entry; a
  -- mismatch is a route/data invariant failure, never a silent rebuild. A
  -- failed claim keeps every owned resource with the transfer so disposition
  -- still releases them. A saved transfer additionally moves its prepared
  -- physical coverage (nil for indoor destinations and opening entries).
  ---@param expected { versionId: string, mapSymbol: string?, mapId: integer?, fieldX: integer?, fieldZ: integer? }
  ---@return { mapLoader: FieldMapLoader, assetPreparation: table<string, unknown>, decoded: table<string, unknown>, imageAssets: table<string, unknown>?, coverage: table<string, unknown>? }
  function transfer:claim(expected)
    assert(not self._claimed, "prepared field transfer is already claimed")
    assert(not self._released, "prepared field transfer is released")
    assert(type(expected) == "table", "prepared field claim requires its expected identity")
    assert(expected.versionId == transfer.versionId, "prepared field entry belongs to another version")
    if transfer.savedTarget ~= nil then
      local saved = assert(transfer.savedTarget, "saved transfer lost its target")
      assert(expected.mapId == saved.mapId, "prepared field entry belongs to another saved map")
      if expected.fieldX ~= nil then
        assert(expected.fieldX == saved.fieldX, "prepared field entry belongs to another saved position")
      end
      if expected.fieldZ ~= nil then
        assert(expected.fieldZ == saved.fieldZ, "prepared field entry belongs to another saved position")
      end
    else
      local location = assert(transfer.location, "opening transfer lost its location")
      assert(expected.mapSymbol == location.mapSymbol, "prepared field entry belongs to another map")
    end
    self._claimed = true
    local claimedLoader = self._mapLoader
    local claimedQueue = self._assetPreparation
    local claimedDecoded = self._decoded
    local claimedImageAssets = self._imageAssets
    local claimedCoverage = self._coverage
    self._mapLoader = nil
    self._assetPreparation = nil
    self._decoded = nil
    self._imageAssets = nil
    self._ownsImageAssets = false
    self._coverage = nil
    return {
      mapLoader = assert(claimedLoader),
      assetPreparation = assert(claimedQueue),
      decoded = assert(claimedDecoded),
      imageAssets = claimedImageAssets,
      coverage = claimedCoverage,
    }
  end
  -- Releases an unclaimed transfer (route construction failure before the
  -- runtime adopted it). After a claim the runtime owns the resources and
  -- this is a no-op. An adopted image owner is returned to its composer
  -- undisposed; only an entry-built owner is disposed here. An unclaimed
  -- prepared coverage is released with the transfer. Teardown order mirrors
  -- the runtime: resident coverage returns its leases before the loader
  -- releases its scenes, and the entry-owned image owner disposes last.
  function transfer:dispose()
    if self._claimed or self._released then
      return
    end
    self._released = true
    local loaderToRelease = self._mapLoader
    local poolToRelease = self._ownsImageAssets and self._imageAssets or nil
    -- A non-nil coverage is owned until claim/release; no separate flag.
    local coverageToRelease = self._coverage
    self._mapLoader = nil
    self._assetPreparation = nil
    self._decoded = nil
    self._imageAssets = nil
    self._ownsImageAssets = false
    self._coverage = nil
    if coverageToRelease ~= nil then
      coverageToRelease:release()
    end
    if loaderToRelease ~= nil then
      loaderToRelease:release()
    end
    if poolToRelease ~= nil then
      poolToRelease:dispose()
    end
  end
  return transfer
end

function PreparedFieldEntry:dispose()
  if self._taken or self._disposed then
    return
  end
  self._disposed = true
  self:_releaseOwned()
end

return PreparedFieldEntry
