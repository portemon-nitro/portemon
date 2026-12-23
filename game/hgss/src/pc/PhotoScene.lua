-- Reconstructs one saved photo in an isolated staged scene. A private
-- field-map residency owner per generation borrows the live loader's
-- collaborators (cache, world, scene loaders, preparation, decoded and
-- image owners); the live field map, clocks, and prop state are never
-- touched. Camera and subject behavior follows the retail photo capture.

local FieldActorAssetProvider = require("libs.hgss.src.presentation.FieldActorAssetProvider")
local FieldActorDraw = require("libs.hgss.src.presentation.FieldActorDraw")
local FieldCamera = require("libs.hgss.src.field.FieldCamera")
local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
local FieldGrid = require("libs.hgss.src.world.FieldGrid")
local FieldMapLoader = require("libs.hgss.src.world.FieldMapLoader")
local SurfaceResolver = require("libs.hgss.src.world.SurfaceResolver")
local TimeOfDayProps = require("libs.hgss.src.presentation.TimeOfDayProps")

---@class PhotoScene
---@field versionId string
---@field private _derivedAssets table<string, function>
---@field monCatalog MonCatalog
---@field profile table<string, unknown>
---@field cacheFs CacheFs
---@field liveLoader FieldMapLoader
---@field loader FieldMapLoader?
---@field imageAssets table<string, unknown>
---@field cameraProfiles table<string, unknown>
---@field phase string
---@field photo table<string, unknown>?
---@field mode string
---@field failure unknown
---@field task FieldMapLoader.StagedTask?
---@field runtimeMap RuntimeFieldMap?
---@field coverageTask FieldCoverage.InitialTask?
---@field coverage FieldCoverage?
---@field actorAssets FieldActorAssetProvider?
---@field spriteIds integer[]
---@field private _actorPlan table<string, unknown>[]?
---@field private _actorIds integer[]?
---@field private _playerAnchor { x: number, y: number, z: number }?
---@field view table<string, unknown>?
---@field private _publishedView table<string, unknown>?
---@field generation integer
---@field disposed boolean
local PhotoScene = {}
PhotoScene.__index = PhotoScene

local WORK_UNITS = 16
-- The source photo camera replaces the destination profile's distance,
-- angles, and field of view; its look-at delta is added to the base
-- profile offset once, and the base near/far planes are preserved.
local PHOTO_DISTANCE_TILES = 666.922119140625 / 16
local PHOTO_ANGLE_X_RAW = 0xEE00
local PHOTO_HALF_FOV_RADIANS = 2 * math.pi * 0x230 / 65536
local PHOTO_TARGET_DELTA = { x = 16.3125 / 16, y = 0, z = -47 / 16 }
-- PhotoMon.gender is the source mon gender value (HgssMonService.GENDER_FEMALE).
local PHOTO_GENDER_FEMALE = 1
-- The source capture shifts every placed subject's draw position down
-- by two model units (one eighth of a tile); the camera anchor keeps
-- the sampled terrain height itself.
local FACING_DRAW_OFFSET_Y = -2 / 16

local function copy(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, child in pairs(value) do
    result[key] = copy(child)
  end
  return result
end

-- One private residency owner over the live loader's shared
-- collaborators. The scene options are copied (never the live table)
-- and seeded with the photo's time band so clock-dependent prop
-- variants build for the saved or capture moment.
---@param liveLoader table<string, unknown>
---@param cacheFs table<string, unknown>
---@param effectiveSeconds integer
---@return FieldMapLoader
local function privateLoader(liveLoader, cacheFs, effectiveSeconds)
  local sceneOptions = {}
  if liveLoader.sceneOptions ~= nil then
    for key, value in pairs(liveLoader.sceneOptions) do
      sceneOptions[key] = value
    end
  end
  sceneOptions.timeBand = TimeOfDayProps.bandForSeconds(effectiveSeconds)
  return FieldMapLoader.new(liveLoader.cacheFs or cacheFs, liveLoader.world, {
    capacity = 1,
    sceneLoader = liveLoader.sceneLoader,
    neighborLoader = liveLoader.neighborLoader,
    sceneOptions = sceneOptions,
    assetPreparation = liveLoader.assetPreparation,
    decoded = liveLoader.decoded,
    acquireSource = liveLoader.acquireSource,
    imageAssets = liveLoader.imageAssets,
    derivedAssets = liveLoader.derivedAssets,
  })
end

---@param options table<string, unknown>
---@return PhotoScene
function PhotoScene.new(options)
  assert(type(options) == "table", "photo scene options are required")
  assert(type(options.versionId) == "string" and options.versionId ~= "", "photo scene requires a version")
  assert(type(options.derivedAssets) == "table", "photo scene requires derived asset access")
  assert(type(options.monCatalog) == "table", "photo scene requires the shared MonCatalog")
  local liveLoader = assert(options.fieldMapLoader, "photo scene borrows a field map loader")
  local imageAssets = assert(liveLoader.imageAssets, "presented photo scene requires the field image pool")
  local cacheFs = assert(options.cacheFs or liveLoader.cacheFs, "photo scene requires a version cache")
  local cameraProfiles = assert(options.cameraProfiles, "photo scene requires the destination camera profiles")
  assert(type(cameraProfiles) == "table", "photo scene requires the destination camera profiles")
  return setmetatable({
    versionId = options.versionId,
    _derivedAssets = options.derivedAssets,
    monCatalog = options.monCatalog,
    profile = copy(assert(options.profile, "photo scene requires the current player profile")),
    cacheFs = cacheFs,
    liveLoader = liveLoader,
    loader = nil,
    imageAssets = imageAssets,
    cameraProfiles = cameraProfiles,
    phase = "idle",
    photo = nil,
    mode = "viewer",
    failure = nil,
    task = nil,
    runtimeMap = nil,
    coverageTask = nil,
    coverage = nil,
    actorAssets = nil,
    spriteIds = {},
    _actorPlan = nil,
    _actorIds = nil,
    _playerAnchor = nil,
    view = nil,
    _publishedView = nil,
    generation = 0,
    disposed = false,
  }, PhotoScene)
end

-- Releases one generation in dependency order: the borrowed view is
-- discarded first, then coverage, actor leases, the staged map task,
-- and finally the private residency owner. The borrowed live loader
-- and its shared collaborators are never released from here.
local function releasePresentation(self)
  self.view = nil
  self._publishedView = nil
  local coverage = self.coverage
  self.coverage = nil
  if coverage then
    coverage:release()
  end
  local coverageTask = self.coverageTask
  self.coverageTask = nil
  if coverageTask then
    coverageTask:release()
  end
  local assets = self.actorAssets
  self.actorAssets = nil
  if assets then
    for _, spriteId in ipairs(self.spriteIds) do
      assets:release(spriteId)
    end
    assets:dispose()
  end
  self.spriteIds = {}
  self._actorPlan = nil
  self._actorIds = nil
  self._playerAnchor = nil
  local task = self.task
  self.task = nil
  if task then
    task:release()
  end
  self.runtimeMap = nil
  local loader = self.loader
  self.loader = nil
  if loader then
    loader:release()
  end
end

function PhotoScene:request(photo, mode)
  assert(not self.disposed, "disposed photo scene cannot accept a request")
  assert(type(photo) == "table" and photo.schema == "g4-photo-v2", "saved photo record is required")
  mode = mode or "viewer"
  assert(mode == "viewer" or mode == "capture", "photo scene mode must be viewer or capture")
  if self.phase ~= "idle" then
    releasePresentation(self)
  end
  self.generation = self.generation + 1
  self.photo = copy(photo)
  self.mode = mode
  self.failure = nil
  self.phase = "pending"
  self._globalPosition = nil
  self._locationReady = false
  self._generationAtRequest = self.generation
  local ok, result = pcall(function()
    self._effectiveSeconds = photo.hour * 3600 + photo.minute * 60
    self.loader = privateLoader(assert(self.liveLoader), self.cacheFs, self._effectiveSeconds)
    self._globalPosition = self.loader:globalPosition(photo.mapSymbol, photo.fieldX, photo.fieldZ)
    return self.loader:requestLocation(photo.mapSymbol, self._globalPosition.x, self._globalPosition.z, "required")
  end)
  if not ok then
    self.failure = result
    self.phase = "failed"
    releasePresentation(self)
  elseif result then
    self._locationReady = true
  end
end

local function fieldActorConfig(cacheFs)
  local index = assert(cacheFs:loadLua(FieldActorCache.indexPath()), "field actor index is unavailable")
  assert(
    type(index.runtime) == "table" and type(index.runtime.avatars) == "table",
    "field actor avatar config is invalid"
  )
  return index.runtime.avatars
end

-- The saved avatar state resolves only through the current profile
-- gender's compiled state map; an unmapped state fails admission
-- instead of substituting another state's visual.
local function avatarSprite(avatars, gender, state)
  local avatar = assert(avatars[gender + 1], "current-profile avatar is unavailable")
  local spriteId = avatar.states[state]
  assert(spriteId ~= nil, "saved avatar state " .. tostring(state) .. " has no current-profile visual")
  return spriteId
end

-- The geometry frame one generation draws in: outdoor scenes draw the
-- physical coverage window (its anchor cell origin), indoor scenes
-- draw the loaded local map (its coordinate origin). Terrain samples
-- come from that geometry's own terrain at tile centers, nearest to
-- the native initial height, exactly like a freshly created object.
---@return table<string, unknown> terrain
---@return { x: integer, z: integer } origin
local function geometryTerrain(self)
  local runtimeMap = assert(self.runtimeMap)
  if self.coverage ~= nil then
    local coverage = self.coverage
    local origin = assert(coverage.origin, "photo coverage carries its geometry origin")
    local region = assert(coverage.region, "photo coverage carries its terrain region")
    return assert(region.terrain, "photo coverage carries terrain"), { x = origin.x, z = origin.z }
  end
  local origin = assert(runtimeMap.coordinateOrigin, "photo map carries its geometry origin")
  return assert(runtimeMap.terrain, "photo map carries terrain"), { x = origin.x, z = origin.z }
end

local function sampleHeight(terrain, origin, fieldX, fieldZ)
  local sample = SurfaceResolver.new(terrain):resolve({
    localX = fieldX - origin.x + 0.5,
    localZ = fieldZ - origin.z + 0.5,
    currentY = 0,
  })
  return sample.worldY
end

-- Saved-subject placement without image work: builds the same records and
-- unique sprite ids the viewer publishes, so later advances can prepare
-- each atlas before borrowing it.
local function planSubjects(self)
  local photo = assert(self.photo)
  local cacheFs = assert(self.cacheFs)
  local avatars = fieldActorConfig(cacheFs)
  local global = assert(self._globalPosition)
  local terrain, origin = geometryTerrain(self)
  local records = {}
  local orderedIds = {}
  local seen = {}
  local function add(spriteId, actorId, fieldX, fieldZ, pose)
    if not seen[spriteId] then
      seen[spriteId] = true
      orderedIds[#orderedIds + 1] = spriteId
    end
    local height = sampleHeight(terrain, origin, fieldX, fieldZ)
    local worldX, worldZ = FieldGrid.tileCenterToWorld(fieldX - origin.x, fieldZ - origin.z)
    return {
      actorId = actorId,
      spriteId = spriteId,
      world = {
        x = worldX,
        y = height + FACING_DRAW_OFFSET_Y,
        z = worldZ,
      },
      facing = "south",
      pose = pose or "idle",
      poseTick = 0,
    },
      height
  end
  local playerSprite = avatarSprite(avatars, self.profile.gender, photo.avatarState)
  local player, playerHeight = add(playerSprite, "photo-player", global.x, global.z, photo.avatarState)
  records[#records + 1] = player
  local anchorX, anchorZ = FieldGrid.tileCenterToWorld(global.x - origin.x, global.z - origin.z)
  self._playerAnchor = {
    x = anchorX,
    y = playerHeight,
    z = anchorZ,
  }

  local monCatalog = assert(self.monCatalog, "photo scene requires the shared MonCatalog")
  local function follower(mon, fieldX, fieldZ, actorId)
    if mon == false then
      return
    end
    local selection = assert(
      monCatalog:followerSelection({ species = mon.species, form = mon.form, gender = mon.gender }),
      "saved photo mon has a follower visual"
    )
    if mon.gender == PHOTO_GENDER_FEMALE and type(selection.female) == "table" then
      selection = selection.female
    end
    local record = add(selection.visualId, actorId, fieldX, fieldZ, mon.shiny and "shiny_idle" or "idle")
    records[#records + 1] = record
  end
  if photo.subjectSprite then
    local spriteId = tonumber(photo.subjectSprite)
    assert(spriteId and spriteId > 0 and spriteId % 1 == 0, "saved subject sprite is a decimal actor id")
    records[#records + 1] = (add(spriteId, "photo-subject", global.x + 2, global.z, "idle"))
    follower(photo.party[1], global.x + 1, global.z - 1, "photo-subject-pokemon")
  else
    local offsets = { { 2, 0 }, { 1, -1 }, { -1, -1 }, { 3, -1 }, { 0, -2 }, { 2, -2 } }
    for index, mon in ipairs(photo.party) do
      local offset = offsets[index]
      follower(mon, global.x + offset[1], global.z + offset[2], "photo-party-" .. index)
    end
  end
  return records, orderedIds
end

-- The indoor draw lanes in field order: the loaded map's own lanes
-- plus its neighbor ring. Outdoor scenes never draw the logical
-- shell beside the physical window.
local function centralParts(runtimeMap)
  local scene = assert(runtimeMap.sceneRuntime, "photo map has no scene presentation")
  local neighbor = runtimeMap.neighborRuntime
  return {
    scene.mapDraws or {},
    scene.staticBuildingDraws or {},
    scene.animatedBuildingDraws or {},
    neighbor ~= nil and neighbor.draws or {},
  }
end

local function withoutHidden(parts, hidden)
  local result = {}
  local omitted = {}
  for _, modelKey in ipairs(hidden) do
    if modelKey ~= false then
      omitted[modelKey] = true
    end
  end
  for _, part in ipairs(parts) do
    if not omitted[part.modelKey] then
      result[#result + 1] = part
    end
  end
  return result
end

function PhotoScene:_publish()
  local photo = assert(self.photo)
  local runtimeMap = assert(self.runtimeMap)
  local subjects = assert(self._actorPlan, "saved subjects are planned before the view publishes")
  local assets = assert(self.actorAssets, "saved subject visuals are staged before the view publishes")

  -- Draw records stand on the state sprite's standing pose; the exact
  -- pose each subject needs must exist in its resident visual or the
  -- scene fails admission instead of drawing a substituted pose.
  local drawRecords = {}
  for index, subject in ipairs(subjects) do
    local record = copy(subject)
    if record.actorId == "photo-player" then
      record.pose = "idle"
    end
    local entry = assert(assets:resident(record.spriteId), "photo actor visual is not resident")
    local visual = assert(entry.visual, "photo actor visual carries no definition")
    local set = visual.directions[record.facing]
    assert(
      set ~= nil and set[record.pose] ~= nil,
      "saved subject " .. record.actorId .. " has no " .. record.pose .. " pose in sprite " .. tostring(record.spriteId)
    )
    drawRecords[index] = record
  end

  local baseProfile = self.cameraProfiles[runtimeMap.cameraType]
  assert(baseProfile ~= nil, "destination camera profile is unavailable for photo map " .. tostring(photo.mapSymbol))
  local profile = copy(baseProfile)
  local baseOffset = assert(profile.targetOffsetTiles, "destination camera profile carries a target offset")
  profile.projectionType = "perspective"
  profile.distanceTiles = PHOTO_DISTANCE_TILES
  profile.angleXRaw = PHOTO_ANGLE_X_RAW
  profile.angleYRaw = 0
  profile.halfFovRadians = PHOTO_HALF_FOV_RADIANS
  profile.fullVerticalFovRadians = PHOTO_HALF_FOV_RADIANS * 2
  profile.targetOffsetTiles = {
    x = baseOffset.x + PHOTO_TARGET_DELTA.x,
    y = baseOffset.y + PHOTO_TARGET_DELTA.y,
    z = baseOffset.z + PHOTO_TARGET_DELTA.z,
  }

  local environment = copy(runtimeMap.renderEnvironment)
  environment.fieldTimeSeconds = self._effectiveSeconds
  local spriteItems = FieldActorDraw.items(drawRecords, function(spriteId)
    return assert(assets:resident(spriteId), "photo actor visual is not resident")
  end)

  local visibleParts
  if self.coverage ~= nil then
    visibleParts = { withoutHidden(self.coverage:worldParts(), photo.hiddenPropModels) }
  else
    visibleParts = {}
    for index, lane in ipairs(centralParts(runtimeMap)) do
      visibleParts[index] = withoutHidden(lane, photo.hiddenPropModels)
    end
  end

  local viewport
  if self.mode == "capture" then
    viewport = { x = 0, y = 0, width = 256, height = 192 }
  else
    -- The source viewer viewport register carries inclusive GX
    -- endpoints (4, 3) to (252, 188): 249 by 186 pixels.
    viewport = { x = 4, y = 3, width = 249, height = 186 }
  end

  self.view = {
    mapSectionNativeId = assert(runtimeMap.mapSectionNativeId, "saved map has its source map-section identity"),
    renderEnvironment = environment,
    camera = FieldCamera.new(profile, {
      initialTarget = assert(self._playerAnchor, "saved subjects are planned before the view publishes"),
    }),
    worldParts = visibleParts,
    spriteItems = spriteItems,
    subjects = subjects,
    viewport = viewport,
    alpha = 1,
  }
  self._publishedView = self.view
  self.phase = "ready"
end

function PhotoScene:advance(_)
  if self.disposed or self.phase ~= "pending" then
    return
  end
  local ok, err = pcall(function()
    local loader = assert(self.loader)
    local photo = assert(self.photo)
    if self.runtimeMap == nil then
      if self.task == nil then
        if not self._locationReady then
          local ready, failure =
            loader:requestLocation(photo.mapSymbol, self._globalPosition.x, self._globalPosition.z, "required")
          if failure then
            error(failure, 0)
          end
          if not ready then
            return
          end
          self._locationReady = true
        end
        self.task = loader:beginLoad(photo.mapSymbol)
      end
      local task = assert(self.task)
      task:advance(WORK_UNITS)
      if not task:isReady() then
        return
      end
      self.runtimeMap = task:takeResult()
      self.task = nil
    end
    -- Outdoor scenes stage the physical coverage window on the same
    -- bounded budget; the logical shell never publishes beside it.
    -- Neither the private map nor its coverage is ever ticked, so
    -- prop animation stays at its rewound first frame.
    if self.runtimeMap.scene.type == "outdoor" and self.coverage == nil then
      if self.coverageTask == nil then
        self.coverageTask = loader:beginPhysicalCoverage(self.runtimeMap, {
          fieldX = self._globalPosition.x,
          fieldZ = self._globalPosition.z,
        })
      end
      local coverageTask = assert(self.coverageTask)
      coverageTask:advance(WORK_UNITS)
      if not coverageTask:isReady() then
        return
      end
      self.coverage = coverageTask:takeResult()
      self.coverageTask = nil
    end
    if self._actorIds == nil then
      local records, orderedIds = planSubjects(self)
      self._actorPlan = records
      self._actorIds = orderedIds
      local imageAssets = assert(self.imageAssets, "presented photo scene requires the field image pool")
      self.actorAssets = FieldActorAssetProvider.new(assert(self.cacheFs), { imageAssets = imageAssets })
    end
    local assets = assert(self.actorAssets)
    local wanted = assert(self._actorIds)
    local owned = {}
    for _, spriteId in ipairs(self.spriteIds) do
      owned[spriteId] = true
    end
    local budget = 2
    for _, spriteId in ipairs(wanted) do
      if not owned[spriteId] then
        local ready = assets:prepare(spriteId)
        if ready and budget > 0 then
          assets:acquire(spriteId)
          self.spriteIds[#self.spriteIds + 1] = spriteId
          owned[spriteId] = true
          budget = budget - 1
        end
      end
    end
    if #self.spriteIds < #wanted then
      return
    end
    self:_publish()
  end)
  if not ok then
    self.failure = err
    self.phase = "failed"
    releasePresentation(self)
  end
end

function PhotoScene:status()
  assert(not self.disposed, "disposed photo scene has no status")
  return { phase = self.phase, failure = self.failure }
end

function PhotoScene:takeReady()
  assert(self.phase == "ready", "photo scene is not ready")
  local view = self.view
  self.view = nil
  return view
end

-- Updates only the capture-local lighting clock from one caller
-- sample. The frozen viewer destination rejects it; the source
-- clock-dependent prop variants were selected at admission.
---@param seconds integer seconds since midnight in [0, 86400)
function PhotoScene:setCaptureTime(seconds)
  assert(self.mode == "capture", "a frozen viewer rejects capture-time updates")
  assert(
    type(seconds) == "number" and seconds % 1 == 0 and seconds >= 0 and seconds < 86400,
    "capture time must be whole seconds in [0, 86400)"
  )
  self._effectiveSeconds = seconds
  -- takeReady transfers the projection but the scene still owns its
  -- resources, so a caller holding the adopted view sees the new
  -- capture-local lighting through the same table.
  local published = self._publishedView or self.view
  if published ~= nil then
    published.renderEnvironment.fieldTimeSeconds = seconds
  end
end

function PhotoScene:cancel()
  if self.disposed or (self.phase ~= "pending" and self.phase ~= "ready") then
    return
  end
  self.generation = self.generation + 1
  self.phase = "cancelled"
  releasePresentation(self)
end

function PhotoScene:dispose()
  if self.disposed then
    return
  end
  self.disposed = true
  releasePresentation(self)
end

return PhotoScene
