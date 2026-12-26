-- Turns the derived map cache into a visual runtime scene the renderer can
-- draw: it reads scene.lua, builds one persistent love Mesh per unique
-- `.g4mesh` path and one Image per unique (texture, wrap) sampler state (both
-- deduplicated through the shared GpuAssetPool, so repeated building models
-- and shared textures cost a single GPU object per sampler), wraps each
-- material's render state, resolves every placed building instance through
-- its model descriptor, and loads the scene's collision asset into a
-- CollisionGrid (the door-ownership pass resolves against it). A billboard
-- batch keeps its camera-independent base center and scale for the shader
-- instead of a baked camera-facing matrix. The build is the GPU-acquisition half
-- of scene loading: pure descriptor normalization (material wrap resolution,
-- the material-keyed sampler-wrap map, per-mesh centers/AABBs, model bounds
-- folds) lives in SceneDescriptor, and the pool mesh entry caches each
-- geometry path's center and AABB once, so no vertex rescan happens per draw
-- or placement.
-- All GPU construction happens here, once, never in draw; the pool releases
-- every owned mesh/image. A build task owns a fresh pool transactionally, so
-- any failure -- a missing descriptor, an unsupported transform mode --
-- releases every GPU object the construction acquired before the error
-- propagates. After load, live draw evaluation only rebinds sampling handles
-- the build already borrowed: a texture the construction missed fails loudly
-- instead of acquiring worker work on a field tick.
-- The runtime also exposes the scene's MapProps facade so field coordinates
-- resolve to placed doors and their semantic animations. The only ROM
-- knowledge that reaches this layer is the normalized scene descriptor; raw
-- Nitro formats stopped at the compiler.
--
-- The static and animated building draws are two independent runtime lists
-- (`staticBuildingDraws`, `animatedBuildingDraws`): the static list is built
-- once at load and never rebuilt, since nothing about a static placement
-- changes after load. The animated list is owned by the scene tick: every
-- fixed tick advances each attachment player and rebuilds ONLY the animated
-- items, unconditionally -- there is no dirty-forwarding layer, no
-- between-tick refresh, and no copying of the static list into the rebuild
-- (control ops like the door choreography run inside session ticks, so the
-- same or next tick's updateAnimated renders them). The renderer never
-- re-evaluates poses itself. Loading builds the frame-0 animated list
-- immediately, without advancing any animation clock, so the scene is
-- renderable the moment load returns.

local MapAssetCache = require("libs.assets.src.MapAssetCache")
local Matrix3 = require("libs.math.src.Matrix3")
local Matrix4 = require("libs.math.src.Matrix4")
local FixedPoint = require("libs.math.src.FixedPoint")
local FieldLightProfile = require("libs.assets.src.field.FieldLightProfile")
local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local GpuAssetPool = require("libs.hgss.src.presentation.GpuAssetPool")
local PoseContract = require("libs.assets.src.model.PoseContract")
local ModelDefinition = require("libs.hgss.src.presentation.ModelDefinition")
local ModelInstance = require("libs.hgss.src.presentation.ModelInstance")
local MapProps = require("libs.hgss.src.world.MapProps")
local ModelDoorMetadata = require("libs.hgss.src.world.ModelDoorMetadata")
local TimeOfDayProps = require("libs.hgss.src.presentation.TimeOfDayProps")
local CollisionGridAsset = require("libs.assets.src.field.CollisionGridAsset")
local CollisionGrid = require("libs.hgss.src.world.CollisionGrid")
local DoorTiles = require("libs.hgss.src.transition.DoorTiles")
local SceneDescriptor = require("libs.hgss.src.presentation.SceneDescriptor")
local SynchronousWait = require("libs.hgss.src.presentation.SynchronousWait")
local TerrainMaterialAnimator = require("libs.hgss.src.presentation.TerrainMaterialAnimator")
local BillboardTransform = require("libs.hgss.src.presentation.BillboardTransform")

local MapSceneLoader = {}

-- Private staged-work sentinel: a build coroutine yields WAIT while its
-- preparation-queue resource is still pending. WAIT consumes no work budget;
-- only a checkpoint yield of 1 charges one unit.
local WAIT = {}

---@class MapSceneLoader.ModelDescriptor
---@field kind "static"|"nitro-dynamic"
---@field batches MapSceneLoader.Batch[]?
---@field dynamic { nodes: ModelDefinition.NodeSource[], transformProgram: table<string, unknown>, batches: MapSceneLoader.Batch[] }?
---@field materials table[]
---@field animations AnimationClip.Data[]?

---@class MapSceneLoader.Batch
---@field geometry string
---@field material string|integer
---@field cullMode string?
---@field polygonMode string?
---@field polygonId integer?
---@field translucentDepthWrite boolean?
---@field depthEqual boolean?
---@field lightMask integer?
---@field polygonAlpha number
---@field alphaClass string
---@field fogEnabled boolean
---@field transformMode string?
---@field baseTransform table<string, unknown>?

---@class MapSceneLoader.DescriptorCacheEntry
---@field descriptor MapSceneLoader.ModelDescriptor
---@field materials table<string, unknown>
---@field wrapByMaterial table<number, { x: string, y: string }>
---@field bounds table<string, unknown>

-- The per-build options one scene task passes through to its pool: the pool's
-- own options plus the seeded time-of-day band and the selected runtime's
-- resident source acquirer the scene's collision borrows through.
---@class MapSceneLoader.BuildOptions: GpuAssetPoolOptions
---@field timeBand string?
---@field acquireSource (fun(reference: unknown): table<string, unknown>)?
---@field meshGroup table<string, unknown>? live physical-coverage mesh group forwarded to the pool; nil keeps isolated scene-owned meshes
---@field extraModelDescriptors table<string, table<string, unknown>>? runtime model descriptors keyed by model key (saved-object props), realized at build so live lane replacement never waits on the preparation queue
---@field safariModelDescriptors table<string, table<string, unknown>>? immutable complete saved-object descriptor catalog keyed by model key; new lane models resolve here even when they were not placed (and so not realized) at build, never through the ordinary per-key map descriptor path
---@field safariProps { modelKey: string, transform: number[] }[]? initial saved-object placements for the runtime prop lane

---@class MapSceneLoader.BuildTask
---@field state "active"|"ready"|"transferred"|"released"|"failed"
---@field pool GpuAssetPool
---@field poolReleased boolean
---@field thread thread?
---@field result MapSceneLoader.Runtime?
---@field _queue table<string, unknown>?
---@field _outstanding integer?
---@field _transfer ResidentAssetCacheLease? lease taken but not yet returned after its upload
---@field _decoded ResidentAssetCache? borrowed decoded CPU owner the taken leases return through
---@field _stashed table<integer, ResidentAssetCacheLease>?
---@field _partialCollision CollisionGrid? grid the suspended build borrowed, owned by this task until the runtime transfers
---@field _partialCollisionLease AssetPreparationQueueSourceLease? collision source lease borrowed before its grid exists; the grid owns it afterwards
---@field _finishing boolean
---@field advance fun(self: MapSceneLoader.BuildTask, maxWorkUnits: integer): integer
---@field isReady fun(self: MapSceneLoader.BuildTask): boolean
---@field takeResult fun(self: MapSceneLoader.BuildTask): MapSceneLoader.Runtime
---@field finish fun(self: MapSceneLoader.BuildTask): MapSceneLoader.Runtime
---@field release fun(self: MapSceneLoader.BuildTask)
---@field returnPreparedLeases fun(self: MapSceneLoader.BuildTask)

---@class MapSceneLoader.Runtime
---@field scene table<string, unknown>
---@field assetPool GpuAssetPool
---@field mapId integer
---@field cameraType integer
---@field collision CollisionGrid
---@field bounds table<string, unknown>
---@field mapDraws table[]
---@field staticBuildingDraws table[]
---@field runtimePropDraws table[] runtime-owned static prop draw lane
---@field animatedBuildingDraws table[]
---@field lighting table<string, unknown>
---@field edgeColors table<string, unknown>
---@field fog table<string, unknown>
---@field fieldTimeSeconds number
---@field timeBand "day"|"night"
---@field animatedInstances ModelInstance[]
---@field updateAnimated fun(self: MapSceneLoader.Runtime)
---@field setTimeBand fun(self: MapSceneLoader.Runtime, band: "day"|"night")
---@field mapProps MapProps
---@field stats table<string, unknown>
---@field release fun(self: MapSceneLoader.Runtime)

-- The identity UV-transform matrix every assembled material starts with:
-- the renderer sends u_texMatrix for every draw, so a material can never
-- lack a matrix. The terrain animator replaces scene terrain materials'
-- matrices at construction (the static srt, or the area clip's frame-0
-- sample); model descriptor materials are never animator bindings and keep
-- the identity seed.
local IDENTITY_TEX_MATRIX = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
local IDENTITY_MODEL_NORMAL = Matrix3.identity()

local function isTranslationOnly(transform)
  return transform[1] == 1
    and transform[2] == 0
    and transform[3] == 0
    and transform[5] == 0
    and transform[6] == 1
    and transform[7] == 0
    and transform[9] == 0
    and transform[10] == 0
    and transform[11] == 1
end

local VALID_BANDS = {}
for _, band in ipairs(TimeOfDayProps.BANDS) do
  VALID_BANDS[band] = true
end

-- Material assembly: acquire each normalized material record's sampling
-- handle under its resolved sampler wrap, and every pattern variant it can
-- draw. The wrap pair is part of the handle identity, so materials with the
-- same pixels but different wraps resolve to independent handles, and the
-- handle's image/palette/indexed fields ride the material table so the
-- renderer's shared sampler binds indexed sources through their exact
-- palette. Variants are borrowed here, during the staged build, because a
-- pattern animation can select any of them on a live tick: the tick rebinds
-- only handles the build already holds.
local function materialsById(list, acquireImage, checkpoint)
  local byId = {}
  for id, record in pairs(SceneDescriptor.materials(list)) do
    local wrap = SceneDescriptor.wrap(record)
    local handle = acquireImage(record.texture, wrap.x, wrap.y)
    byId[id] = {
      id = record.id,
      name = record.name,
      image = handle and handle.image or nil,
      palette = handle and handle.palette or nil,
      indexed = handle and handle.indexed or nil,
      texMatrix = IDENTITY_TEX_MATRIX,
      wrap = wrap,
    }
    checkpoint()
    for _, variant in ipairs(record.variants or {}) do
      acquireImage(variant.texture, wrap.x, wrap.y)
      checkpoint()
    end
  end
  return byId
end

-- Build the runtime scene against an already-created pool. Raises on any
-- failure; the owning build task releases the pool in that case. `opts.timeBand`
-- seeds the time-of-day band (default: the band of the default field time, noon
-- = day). `opts.assetPreparation` routes mesh/image acquisition through a
-- preparation queue: CPU work runs on the worker while this build blocks at the
-- first unprepared resource, and GPU realization still happens here on the main
-- thread. `task` carries the outstanding prepared token across staged resumes
-- when a queue is present.
---@param pool GpuAssetPool
---@param cacheFs CacheFs
---@param scene table<string, unknown>
---@param opts table<string, unknown>
---@param checkpoint fun()
---@param task MapSceneLoader.BuildTask
---@return table<string, unknown>
local function buildScene(pool, cacheFs, scene, opts, checkpoint, task)
  local queue = opts.assetPreparation
  -- Task-local realized entries: a repeated mesh path within one scene
  -- reuses its entry instead of repeating worker preparation. Checkpoint
  -- accounting stays per acquisition site, exactly like the synchronous
  -- path, so staged work budgets are unchanged.
  local meshEntries = {}
  -- A scene borrowing the session image owner enrolls every distinct
  -- texture path and immutable wrap state -- base textures and pattern
  -- variants alike -- before the first readiness check so classification
  -- starts while the staged build still walks descriptors. Unknown wrap
  -- modes raise here, matching the acquisition contract.
  if opts.imageAssets ~= nil then
    for _, record in pairs(SceneDescriptor.materials(scene.materials)) do
      local wrap = SceneDescriptor.wrap(record)
      pool:prefetchShared(record.texture, wrap.x, wrap.y)
      for _, variant in ipairs(record.variants or {}) do
        pool:prefetchShared(variant.texture, wrap.x, wrap.y)
      end
    end
  end
  -- Terrain geometry enrolls the same way the textures above do: every distinct
  -- batch source is requested before the first readiness check, so the executor
  -- fills its slots while this staged build still walks descriptors. Model
  -- geometry enrolls per descriptor below, for the same reason.
  if queue ~= nil then
    for _, batch in ipairs(scene.mapBatches) do
      pool:prefetchGeometry(batch.geometry)
    end
  end
  -- Yield the staged-build checkpoint while a shared texture is still
  -- pending so the worker classification never blocks the scene task.
  local function waitShared()
    coroutine["yield"](WAIT)
  end
  -- Block at the first unprepared resource: request it, then poll until it
  -- is ready, yielding WAIT (zero work) while pending. The task owns the
  -- outstanding token from the request until the queue consumes it -- a take,
  -- or the wait that already transferred the lease -- so finish() can
  -- block-wait it and every failure unwind can cancel it exactly once. What a
  -- take or wait transfers is the shared decoded lease; the task returns it as
  -- soon as the GPU realization has consumed the payload.
  local function awaitPrepared(kind, path, enrolledToken)
    local priority = task._finishing and "demand" or "prefetch"
    -- A pre-enrolled source coalesces onto its own token: the scene enrolled all
    -- its distinct geometry up front, so preparing it never runs twice.
    local token = enrolledToken or queue:request(kind, path, priority)
    -- The scene is about to block on this one resource. Promoting only that
    -- token keeps the ready-payload ceiling for speculative pre-enrollment while
    -- guaranteeing the frontier can always progress.
    queue:promote(token, "demand")
    task._outstanding = token
    while true do
      if task._stashed ~= nil and task._stashed[token] ~= nil then
        -- The finishing wait already transferred the lease.
        local stashed = task._stashed[token]
        task._stashed[token] = nil
        task._outstanding = nil
        task._transfer = stashed
        return stashed
      end
      local status, failure = queue:poll(token)
      if status == "ready" then
        local lease = queue:take(token)
        task._outstanding = nil
        task._transfer = lease
        return lease
      end
      if status == "failed" then
        error("prepared asset " .. tostring(path) .. " (" .. kind .. ") failed: " .. tostring(failure), 0)
      end
      coroutine["yield"](WAIT)
    end
  end
  local function acquireMesh(path)
    local entry = meshEntries[path]
    if entry == nil then
      -- With a preparation queue the worker owns the CPU work: it frames
      -- and copies the persisted native bank once for every draw the scene
      -- selects, and this staged build only realizes the resulting upload
      -- packets into LÖVE meshes.
      if queue then
        -- The pool borrows the awaited lease's shared value for the upload; the
        -- task returns that lease immediately afterwards, on success or failure.
        local realizedOk, realized = pcall(pool.preparedMesh, pool, path, awaitPrepared)
        task:returnPreparedLeases()
        if not realizedOk then
          error(realized, 0)
        end
        entry = realized --[[@as table]]
      else
        entry = pool:meshFor(path)
      end
      meshEntries[path] = entry
    end
    return entry
  end
  ---@param path string? texture path (nil yields no handle for untextured materials)
  ---@param wrapX string
  ---@param wrapY string
  ---@return GpuAssetPool.SamplingHandle? stable sampling handle for the scene-local path/wrap identity
  local function acquireImage(path, wrapX, wrapY)
    if path == nil then
      return nil
    end
    -- A scene borrowing the session image owner resolves every texture
    -- to a shared sampling handle through the scene pool, which dedups by
    -- path/wrap and returns the leases on scene release. No private
    -- ImageData/worker path runs alongside it; acquisition without the
    -- session owner fails loudly inside the pool.
    return pool:sharedImage(path, wrapX, wrapY, waitShared)
  end
  local timeBand = opts.timeBand or TimeOfDayProps.bandForSeconds(FieldLightProfile.DEFAULT_TIME_SECONDS)
  assert(VALID_BANDS[timeBand], "unknown time-of-day band " .. tostring(timeBand))
  local bounds = { min = { math.huge, math.huge, math.huge }, max = { -math.huge, -math.huge, -math.huge } }
  local modelNormals = {}

  -- A transform table is immutable scene data. Cache its model normal once
  -- for every static draw that shares it; translation-only transforms all
  -- share the module identity normal.
  local function modelNormalFor(transform)
    if isTranslationOnly(transform) then
      return IDENTITY_MODEL_NORMAL
    end
    local normal = modelNormals[transform]
    if not normal then
      normal = Matrix3.modelNormal(transform)
      modelNormals[transform] = normal
    end
    return normal
  end

  -- Grow the scene bounds by a model-space AABB under a placement transform
  -- (the image of the box is its eight transformed corners). The per-mesh
  -- AABBs come from the pool mesh entry (cached per geometry path), so the
  -- scene bounds are folds over cached boxes, never vertex rescans.
  local function growBoundsAabb(aabb, transform)
    for i = 0, 1 do
      for j = 0, 1 do
        for k = 0, 1 do
          local x, y, z = Matrix4.transformPoint(
            transform,
            i == 1 and aabb.maxX or aabb.minX,
            j == 1 and aabb.maxY or aabb.minY,
            k == 1 and aabb.maxZ or aabb.minZ
          )
          if x < bounds.min[1] then
            bounds.min[1] = x
          end
          if y < bounds.min[2] then
            bounds.min[2] = y
          end
          if z < bounds.min[3] then
            bounds.min[3] = z
          end
          if x > bounds.max[1] then
            bounds.max[1] = x
          end
          if y > bounds.max[2] then
            bounds.max[2] = y
          end
          if z > bounds.max[3] then
            bounds.max[3] = z
          end
        end
      end
    end
  end

  -- Per-batch draw state that lives on the draw item, not the material
  -- record: the shared PolygonState schema the compiler emits on every batch
  -- (lightMask included), with polygonAlpha normalized to the renderer's
  -- 0..1 unit and the batch's compiled alpha class carried as-is.
  local function batchDrawState(batch)
    return {
      cullMode = batch.cullMode,
      polygonMode = batch.polygonMode,
      polygonId = batch.polygonId,
      translucentDepthWrite = batch.translucentDepthWrite,
      depthEqual = batch.depthEqual,
      lightMask = batch.lightMask,
      polygonAlpha = batch.polygonAlpha / FixedPoint.RGB5_MAX,
      alphaClass = batch.alphaClass,
      fogEnabled = batch.fogEnabled,
    }
  end

  -- One draw item for one batch under `instanceTransform` (identity for terrain,
  -- the placement matrix for a building). A billboard batch's geometry is in
  -- billboard-local space and its orientation depends on the camera, so the
  -- composed base supplies the shader's world center and scale; its static
  -- equivalent seeds `transform` and the scene bounds. Draw items carry no
  -- submission numbers: final queue traversal orders every part and draw in
  -- source order, positionally.
  local function drawItem(batch, materials, instanceTransform, includeInBounds)
    local meshResource = acquireMesh(batch.geometry)
    checkpoint()
    local billboardBase, billboardCenter, billboardScale
    if batch.transformMode == PoseContract.BILLBOARD then
      billboardBase =
        Matrix4.multiply(instanceTransform, assert(batch.baseTransform, "billboard batch is missing baseTransform"))
      billboardCenter, billboardScale = BillboardTransform.components(billboardBase)
    elseif batch.transformMode ~= nil then
      Errors.raise(
        FieldErrors.MAP_SCENE_UNSUPPORTED_TRANSFORM_MODE,
        "unknown batch transform mode " .. tostring(batch.transformMode),
        { transformMode = batch.transformMode, geometry = batch.geometry }
      )
    end
    local transform = billboardBase or instanceTransform
    if includeInBounds ~= false then
      growBoundsAabb(meshResource.bounds, transform)
    end
    local state = batchDrawState(batch)
    return {
      mesh = meshResource.mesh,
      material = materials[batch.material],
      transform = transform,
      modelNormal = billboardBase and IDENTITY_MODEL_NORMAL or modelNormalFor(transform),
      billboardBase = billboardBase,
      billboardCenter = billboardCenter,
      billboardScale = billboardScale,
      alphaClass = state.alphaClass,
      cullMode = state.cullMode,
      polygonAlpha = state.polygonAlpha,
      polygonMode = state.polygonMode,
      lightMask = state.lightMask,
      polygonId = state.polygonId,
      translucentDepthWrite = state.translucentDepthWrite,
      depthEqual = state.depthEqual,
      fogEnabled = state.fogEnabled,
      center = meshResource.center,
      -- The cached model-space AABB of this geometry path, shared by every
      -- draw of the same path: the render queue projects it for its
      -- automatic screen-Y ordering without rescanning vertices per draw.
      sortBounds = meshResource.bounds,
    }
  end

  -- Map terrain draws: identity transform, materials from the scene list.
  local mapMaterials = materialsById(scene.materials, acquireImage, checkpoint)
  local identity = Matrix4.identity()
  local mapDraws = {}
  for _, batch in ipairs(scene.mapBatches) do
    mapDraws[#mapDraws + 1] = drawItem(batch, mapMaterials, identity)
  end

  -- The terrain animation playback state of this scene: one animator over
  -- the scene-form material records and the runtime tables the draw items
  -- reference, constructed UNCONDITIONALLY -- a fully static scene gets an
  -- animator with no groups and no area player whose construction still
  -- initializes every material's static texMatrix -- under the build task,
  -- so every replacement step image is acquired (through the pool,
  -- deduplicated per path/wrap) before the transaction commits and a
  -- construction failure releases everything acquired so far through the
  -- task's rollback. The draw items keep pointing at the same runtime
  -- tables, so the animator's in-place image and texMatrix swaps update
  -- future draws without rebuilding mapDraws. Construction samples frame 0
  -- and never advances a clock.
  local bindings = {}
  for _, record in ipairs(scene.materials) do
    bindings[#bindings + 1] = {
      record = record,
      runtime = assert(
        mapMaterials[record.id],
        "no runtime material table for scene material id " .. tostring(record.id)
      ),
    }
    checkpoint()
  end
  local terrainAnimator = TerrainMaterialAnimator.new(
    bindings,
    scene.terrainAnimations.textureSrt,
    function(path, wrapX, wrapY)
      return acquireImage(path, wrapX, wrapY)
    end,
    checkpoint
  )

  -- Placed building instances: resolve each modelKey's descriptor (batches +
  -- its own materials) and instance it at the placement transform. The
  -- descriptor cache entry also carries the model-space AABB of the model's
  -- geometry: the scene bounds grow it under each placement transform, and
  -- the placement records carry it for the scene's MapProps facade (the
  -- door index resolves by placement pivot, not by footprint).
  local descriptorCache ---@type table<string, MapSceneLoader.DescriptorCacheEntry>
  descriptorCache = {}
  ---@param modelKey string
  ---@return MapSceneLoader.DescriptorCacheEntry
  local function descriptorFor(modelKey)
    local cached = descriptorCache[modelKey]
    if not cached then
      local extra = opts.extraModelDescriptors
      local catalog = opts.safariModelDescriptors
      local desc = (extra and extra[modelKey])
        or (catalog and catalog[modelKey])
        or assert(cacheFs:loadLua(MapAssetCache.modelPath(modelKey)), "missing model " .. modelKey)
      ---@cast desc MapSceneLoader.ModelDescriptor
      checkpoint()
      local mats = materialsById(desc.materials, acquireImage, checkpoint)
      -- Pattern-variant textures were borrowed with their material above;
      -- the sampler state is keyed by material (never by texture path -- two
      -- materials can share one texture under different wraps), so a variant
      -- always samples with its own material's wrap.
      local wrapByMaterial = SceneDescriptor.wrapByMaterial(desc.materials)
      local batches
      if desc.kind == "static" then
        batches = desc.batches
      elseif desc.kind == "nitro-dynamic" then
        batches = desc.dynamic.batches
      else
        Errors.raise(
          FieldErrors.MAP_SCENE_UNKNOWN_MODEL_KIND,
          "model descriptor " .. modelKey .. " has unknown kind " .. tostring(desc.kind),
          { modelKey = modelKey, kind = desc.kind }
        )
      end
      -- Enroll this model's distinct geometry sources before awaiting any of
      -- them, so a multi-slot executor decodes them in parallel instead of one
      -- source per awaited step.
      if queue ~= nil then
        for _, batch in ipairs(assert(batches)) do
          pool:prefetchGeometry(batch.geometry)
        end
      end
      -- The model-space AABB is a pure fold over the per-mesh entry bounds
      -- (cached on the pool entry per geometry path), one table per model
      -- shared by every placement record.
      local meshBounds = {}
      for _, batch in ipairs(assert(batches)) do
        meshBounds[#meshBounds + 1] = acquireMesh(batch.geometry).bounds
        checkpoint()
      end
      cached = {
        descriptor = desc,
        materials = mats,
        wrapByMaterial = wrapByMaterial,
        bounds = SceneDescriptor.bounds(meshBounds),
      }
      descriptorCache[modelKey] = cached
      checkpoint()
    end
    return cached
  end

  local staticBuildingDraws = {}
  for _, inst in ipairs(scene.buildingInstances) do
    local desc = descriptorFor(inst.modelKey)
    -- Dynamic (animated) descriptors carry their geometry in the `dynamic`
    -- half; the static batches loop applies to baked descriptors only. The
    -- kind dispatch is explicit: a descriptor of an unknown kind is a
    -- generated-data failure, not a silent empty model.
    if desc.descriptor.kind == "static" then
      for _, batch in ipairs(desc.descriptor.batches) do
        local item = drawItem(batch, desc.materials, inst.transform)
        item.modelKey = inst.modelKey
        staticBuildingDraws[#staticBuildingDraws + 1] = item
      end
    elseif desc.descriptor.kind ~= "nitro-dynamic" then
      Errors.raise(
        FieldErrors.MAP_SCENE_UNKNOWN_MODEL_KIND,
        "model descriptor " .. inst.modelKey .. " has unknown kind " .. tostring(desc.descriptor.kind),
        { modelKey = inst.modelKey, kind = desc.descriptor.kind }
      )
    end
  end

  -- ---- animated building instances ----

  -- An animated model descriptor (kind "nitro-dynamic") becomes a ModelInstance
  -- per placement: the definition is assembled from the serialized descriptor
  -- and the referenced .g4mesh batches become render meshes ONCE per model
  -- key, then every placement of that model shares them (model resource
  -- sharing). Each instance owns its animation state, material state, and
  -- pose -- two placements of one model can animate at different frames --
  -- while the definition and clips are immutable and shared.
  --
  -- Ambient playback at load: the compiled playback policy decides -- a
  -- time-of-day banded model plays the current band's clip looping and swaps
  -- on runtime:setTimeBand; every clip of an
  -- ordinary-policy anim-list record carries the compiled ambientLoop role
  -- and plays looping (the field effects -- wind, machine, spring); other
  -- policy records (door pairs, interaction props) stay scripted through
  -- the instance handles (MapDoor/SceneProp).
  local animatedInstances = {}
  local animatedModelKeys = {}
  local instanceByPlacement = {}
  local animatedModelCount = 0
  local animatedResourceCache = {}
  local liveImageResolvers = {}
  for _, inst in ipairs(scene.buildingInstances) do
    local desc = descriptorFor(inst.modelKey)
    if desc.descriptor.kind == "nitro-dynamic" then
      local modelResource = animatedResourceCache[inst.modelKey]
      if not modelResource then
        local descriptor = desc.descriptor --[[@as ModelDefinition.Descriptor]]
        local definition = ModelDefinition.fromNitroDescriptor(descriptor, { key = inst.modelKey })
        checkpoint()
        local renderMeshesById = {}
        for _, mesh in ipairs(definition.meshes) do
          local meshResource = acquireMesh(mesh.geometry)
          renderMeshesById[mesh.id] = meshResource.mesh
          mesh.center = meshResource.center
          mesh.sortBounds = meshResource.bounds
          checkpoint()
        end
        modelResource = { definition = definition, renderMeshesById = renderMeshesById }
        animatedResourceCache[inst.modelKey] = modelResource
        animatedModelCount = animatedModelCount + 1
      end
      -- A live tick resolves only handles the build already borrowed (the
      -- material's base texture and every pattern variant): the pool answers
      -- a held handle or fails loudly, so a field frame never waits for the
      -- preparation worker or uploads a texture mid-frame.
      local function resolveImage(key, materialId)
        local wrap = assert(desc.wrapByMaterial[materialId], "missing wrap for animated texture " .. tostring(key))
        return pool:heldImage(key, wrap.x, wrap.y)
      end
      local function resolveImageDuringConstruction(key, materialId)
        local image = resolveImage(key, materialId)
        checkpoint()
        return image
      end
      local instance = ModelInstance.new(modelResource.definition, {
        transform = inst.transform,
        resolveImage = resolveImageDuringConstruction,
      })
      liveImageResolvers[#liveImageResolvers + 1] = { instance = instance, resolveImage = resolveImage }
      checkpoint()
      instance.renderMeshesById = modelResource.renderMeshesById
      growBoundsAabb(desc.bounds, inst.transform)
      animatedInstances[#animatedInstances + 1] = instance
      animatedModelKeys[#animatedInstances] = inst.modelKey
      instanceByPlacement[inst.placementIndex] = instance
      local timeBandClips = TimeOfDayProps.plan(modelResource.definition)
      instance.timeOfDayPlan = timeBandClips
      if timeBandClips then
        local clip = timeBandClips[timeBand]
        if clip then
          instance:play(clip.id, { loopMode = "loop" })
        end
      else
        for _, clip in ipairs(modelResource.definition.animations) do
          if clip.ambientLoop then
            instance:play(clip.id, { loopMode = "loop" })
          end
        end
      end
      checkpoint()
    end
  end

  local runtime = {}

  runtime.animatedBuildingDraws = {}
  -- Resident scene draw revisions: renderRevision advances on any
  -- potentially pixel-affecting mutation of the resident lanes (animated
  -- draws, terrain materials, runtime prop replacement); membershipRevision
  -- advances on any ordered draw membership or alpha-class change. A
  -- membership change always advances both. Both start at 1 on completed
  -- admission; consumers pair them with the scene identity and borrow the
  -- published lists only while the scene is live.
  runtime.renderRevision = 0
  runtime.membershipRevision = 0
  -- Per-refresh scratch holding each instance's evaluated draw list until
  -- publication. Reused across ticks; cleared after every refresh.
  local pendingDraws = {}
  -- Per-instance prior observations for revision comparison: [index] holds
  -- the last published per-draw { item, class, rev } sequence. Compared
  -- without allocation on steady ticks; rebuilt only when the ordered
  -- membership changes. observationsValid is cleared by a failed refresh so
  -- a failed in-place update can never be hit by a later comparison.
  local observations = {}
  local observationsValid = true

  -- The per-instance refresh pass shared by the tick update and the initial
  -- build: it re-evaluates each pose from the current attachment frames. The
  -- static building list is built once and never touched again -- only the
  -- animated list is refreshed here, so a fixed tick's cost scales with the
  -- animated instance count, not the whole building set.
  --
  -- The aggregation reuses one outer array: ticks overwrite its entries
  -- with the instances' current live draw records and truncate the surplus,
  -- so the list keeps its identity -- but only when the ordered membership
  -- changed; steady ticks keep the published array untouched because its
  -- live references already carry the current values. Evaluation runs to
  -- completion before publication, so a resolver failure raises without
  -- publishing a partially-updated list: the scene keeps its last good
  -- aggregation, and the failed refresh invalidates pending observations.
  local function refreshAnimatedItems(constructionCheckpoint, terrainChanged)
    local function evaluateInstances()
      for index, instance in ipairs(animatedInstances) do
        instance:evaluatePose()
        pendingDraws[index] = instance:drawItems(instance.renderMeshesById)
        local modelKey = animatedModelKeys[index]
        for _, item in ipairs(pendingDraws[index]) do
          if item.modelKey ~= modelKey then
            item.modelKey = modelKey
          end
        end
        if constructionCheckpoint ~= nil then
          constructionCheckpoint()
        end
      end
      for index = #animatedInstances + 1, #pendingDraws do
        pendingDraws[index] = nil
      end
    end
    local ok, err = pcall(evaluateInstances)
    if not ok then
      observationsValid = false
      for index = 1, #pendingDraws do
        pendingDraws[index] = nil
      end
      error(err, 0)
    end
    local membershipChanged = false
    local contentChanged = terrainChanged == true or not observationsValid
    for index, drawn in ipairs(pendingDraws) do
      local prior = observations[index]
      if prior == nil or #prior ~= #drawn then
        membershipChanged = true
        break
      end
      for i, item in ipairs(drawn) do
        local remembered = prior[i]
        if remembered.item ~= item or remembered.class ~= item.alphaClass then
          membershipChanged = true
          break
        end
        if remembered.rev ~= item.renderRevision then
          contentChanged = true
        end
      end
      if membershipChanged then
        break
      end
    end
    if membershipChanged then
      local items = runtime.animatedBuildingDraws
      local count = 0
      for index, drawn in ipairs(pendingDraws) do
        local prior = {}
        observations[index] = prior
        for i, item in ipairs(drawn) do
          prior[i] = { item = item, class = item.alphaClass, rev = item.renderRevision }
          count = count + 1
          items[count] = item
        end
        for i = #drawn + 1, #prior do
          prior[i] = nil
        end
      end
      for index = #pendingDraws + 1, #observations do
        observations[index] = nil
      end
      for i = count + 1, #items do
        items[i] = nil
      end
      runtime.membershipRevision = runtime.membershipRevision + 1
      runtime.renderRevision = runtime.renderRevision + 1
    elseif contentChanged then
      for index, drawn in ipairs(pendingDraws) do
        local prior = observations[index]
        if prior ~= nil then
          for i, item in ipairs(drawn) do
            if prior[i] ~= nil then
              prior[i].rev = item.renderRevision
            end
          end
        end
      end
      runtime.renderRevision = runtime.renderRevision + 1
    end
    observationsValid = true
    for index = 1, #pendingDraws do
      pendingDraws[index] = nil
    end
  end

  -- ---- saved-object (runtime) prop lane ----
  --
  -- Placed-object props are runtime-owned placements over the same
  -- compiled model descriptors the preview uses. Models placed at
  -- build are realized inside the staged build (enrollment below);
  -- a later candidate naming a model this cell never placed enrolls
  -- it inside candidate preparation (liveDescriptorFor), before any
  -- adoption. Static placements ride the lane as baked draw items;
  -- dynamic placements own one ModelInstance each, advanced and
  -- re-evaluated by updateAnimated like the building instances. The
  -- combined list publishes into runtime.safariPropDraws in place,
  -- and coverage consumes it as a dynamic lane, so placement and
  -- removal reconcile by membership on the next tick (and
  -- immediately, under cover, when the coverage refreshes).
  local safariInstances = {}
  local safariOrder = {}
  local safariLaneDraws = {}
  local safariResourceCache = {}
  local safariLaneSignature = nil

  local function refreshSafariLane()
    local count = 0
    for _, slot in ipairs(safariOrder) do
      if slot.kind == "static" then
        for _, item in ipairs(slot.items) do
          count = count + 1
          safariLaneDraws[count] = item
        end
      else
        local instance = slot.instance
        local modelKey = slot.modelKey
        instance:evaluatePose()
        for _, item in ipairs(instance:drawItems(instance.renderMeshesById)) do
          if item.modelKey ~= modelKey then
            item.modelKey = modelKey
          end
          count = count + 1
          safariLaneDraws[count] = item
        end
      end
    end
    for index = #safariLaneDraws, count + 1, -1 do
      safariLaneDraws[index] = nil
    end
  end

  -- The immutable saved-object catalog descriptor for one lane
  -- model: the complete catalog the loader handed this cell wins,
  -- then the build extras. A safari-enrolled cell (a catalog was
  -- supplied) never falls back to the ordinary per-key map
  -- descriptor path: safari descriptors live only in the manifest
  -- catalog, so asking the map cache for one could never succeed.
  ---@param modelKey string
  ---@return table<string, unknown>?
  local function safariCatalogDescriptor(modelKey)
    local catalog = opts.safariModelDescriptors
    if catalog ~= nil then
      return catalog[modelKey]
    end
    local extra = opts.extraModelDescriptors
    return extra and extra[modelKey] or nil
  end

  -- Enrolls one lane model on the live (non-staged) path: descriptor
  -- from the saved-object catalog, meshes and textures through the
  -- pool's blocking acquisitions. Only called from candidate
  -- preparation, where a failure aborts the candidate before
  -- adoption; already-enrolled models never re-enter here. The
  -- cooperative publication path enrolls through
  -- tryEnrollSafariModel first, so this blocking form is only the
  -- direct-call fallback.
  local function liveDescriptorFor(modelKey)
    local cached = descriptorCache[modelKey]
    if cached ~= nil then
      return cached
    end
    local desc = safariCatalogDescriptor(modelKey)
    if desc == nil and opts.safariModelDescriptors ~= nil then
      error("safari object model is missing from the catalog: " .. modelKey, 0)
    end
    desc = desc or assert(cacheFs:loadLua(MapAssetCache.modelPath(modelKey)), "missing model " .. modelKey)
    local function liveImage(path, wrapX, wrapY)
      return pool:sharedImage(path, wrapX, wrapY)
    end
    local mats = materialsById(desc.materials, liveImage, function() end)
    local wrapByMaterial = SceneDescriptor.wrapByMaterial(desc.materials)
    local batches
    if desc.kind == "static" then
      batches = desc.batches
    elseif desc.kind == "nitro-dynamic" then
      batches = desc.dynamic.batches
    else
      Errors.raise(
        FieldErrors.MAP_SCENE_UNKNOWN_MODEL_KIND,
        "model descriptor " .. modelKey .. " has unknown kind " .. tostring(desc.kind),
        { modelKey = modelKey, kind = desc.kind }
      )
    end
    local meshBounds = {}
    for _, batch in ipairs(assert(batches)) do
      local entry = meshEntries[batch.geometry]
      if entry == nil then
        entry = pool:meshFor(batch.geometry)
        meshEntries[batch.geometry] = entry
      end
      meshBounds[#meshBounds + 1] = entry.bounds
    end
    cached = {
      descriptor = desc,
      materials = mats,
      wrapByMaterial = wrapByMaterial,
      bounds = SceneDescriptor.bounds(meshBounds),
    }
    descriptorCache[modelKey] = cached
    return cached
  end

  -- The descriptor entry for one lane model: build-enrolled during
  -- the staged build, live-enrolled by candidate preparation after
  -- load (a preparation failure, never a half-published lane).
  local function enrolledDescriptor(modelKey)
    return descriptorCache[modelKey] or liveDescriptorFor(modelKey)
  end

  -- Cooperative enrollment of one catalog model for a pending
  -- publication: textures and meshes poll through the pool's
  -- nonblocking try* acquisitions, so readiness advances one call
  -- per caller tick and nothing waits inside the field update.
  -- The first poll snapshots the pool and the scene-local mesh
  -- table; retiring the enrollment rolls both back exactly, while
  -- committing it (a published placement) simply drops the
  -- snapshot. Only catalog models enroll here -- a key absent from
  -- the catalog is a loud failure, never an ordinary-path lookup.
  local safariEnrollOrder = {}
  local safariEnrollAttempts = {} ---@type table<string, { snap: table<string, unknown>, meshes: string[] }>

  ---@param modelKey string
  ---@return boolean ready true once the model is fully resident
  local function tryEnrollSafariModel(modelKey)
    if descriptorCache[modelKey] ~= nil then
      return true
    end
    local desc =
      assert(safariCatalogDescriptor(modelKey), "safari object model is missing from the catalog: " .. modelKey)
    local attempt = safariEnrollAttempts[modelKey]
    if attempt == nil then
      attempt = { snap = pool:checkpoint(), meshes = {} }
      safariEnrollAttempts[modelKey] = attempt
      safariEnrollOrder[#safariEnrollOrder + 1] = modelKey
    end
    for _, record in pairs(SceneDescriptor.materials(desc.materials)) do
      local wrap = SceneDescriptor.wrap(record)
      if record.texture ~= nil and pool:trySharedImage(record.texture, wrap.x, wrap.y) == nil then
        return false
      end
      for _, variant in ipairs(record.variants or {}) do
        if pool:trySharedImage(variant.texture, wrap.x, wrap.y) == nil then
          return false
        end
      end
    end
    local batches
    if desc.kind == "static" then
      batches = desc.batches
    elseif desc.kind == "nitro-dynamic" then
      batches = desc.dynamic.batches
    else
      Errors.raise(
        FieldErrors.MAP_SCENE_UNKNOWN_MODEL_KIND,
        "model descriptor " .. modelKey .. " has unknown kind " .. tostring(desc.kind),
        { modelKey = modelKey, kind = desc.kind }
      )
    end
    local meshBounds = {}
    for _, batch in ipairs(assert(batches)) do
      local entry = meshEntries[batch.geometry]
      if entry == nil then
        entry = pool:tryMeshFor(batch.geometry)
        if entry == nil then
          return false
        end
        meshEntries[batch.geometry] = entry
        attempt.meshes[#attempt.meshes + 1] = batch.geometry
      end
      meshBounds[#meshBounds + 1] = entry.bounds
    end
    local mats = materialsById(desc.materials, function(path, wrapX, wrapY)
      return pool:sharedImage(path, wrapX, wrapY)
    end, function() end)
    descriptorCache[modelKey] = {
      descriptor = desc,
      materials = mats,
      wrapByMaterial = SceneDescriptor.wrapByMaterial(desc.materials),
      bounds = SceneDescriptor.bounds(meshBounds),
    }
    return true
  end

  -- Retires every uncommitted enrollment newest-first: pool
  -- resources roll back to each attempt's snapshot and the
  -- scene-local descriptor/mesh/resource records the attempt added
  -- are evicted, leaving the committed lane's resources whole.
  local function retireSafariEnrollments()
    for index = #safariEnrollOrder, 1, -1 do
      local modelKey = safariEnrollOrder[index]
      local attempt = safariEnrollAttempts[modelKey]
      if attempt ~= nil then
        pool:rollbackTo(attempt.snap)
        descriptorCache[modelKey] = nil
        safariResourceCache[modelKey] = nil
        for _, geometry in ipairs(attempt.meshes) do
          meshEntries[geometry] = nil
        end
        safariEnrollAttempts[modelKey] = nil
      end
    end
    safariEnrollOrder = {}
  end

  -- Commits every enrollment: the published lane owns its models
  -- now, so their snapshots simply lapse.
  local function commitSafariEnrollments()
    safariEnrollAttempts = {}
    safariEnrollOrder = {}
  end

  local function safariResourceFor(modelKey, entry)
    local resource = safariResourceCache[modelKey]
    if resource ~= nil then
      return resource
    end
    local descriptor = entry.descriptor
    if descriptor.kind == "nitro-dynamic" then
      local definition = ModelDefinition.fromNitroDescriptor(descriptor, { key = modelKey })
      local renderMeshesById = {}
      for _, mesh in ipairs(definition.meshes) do
        local meshEntry = assert(meshEntries[mesh.geometry], "safari prop geometry was not realized at scene build")
        renderMeshesById[mesh.id] = meshEntry.mesh
        mesh.center = meshEntry.center
        mesh.sortBounds = meshEntry.bounds
      end
      resource = { definition = definition, renderMeshesById = renderMeshesById }
    end
    safariResourceCache[modelKey] = resource or false
    return resource
  end

  -- Assembles one placement's lane records from held resources and
  -- appends them to the candidate lists. Raises without touching
  -- the published lane, so a failed replacement keeps the prior
  -- generation whole.
  local function buildSafariPlacement(placement, nextOrder, nextInstances, nextKeys)
    local modelKey = assert(placement.modelKey, "safari prop placements name their model")
    local transform = assert(placement.transform, "safari prop placements carry their transform")
    local entry = enrolledDescriptor(modelKey)
    local descriptor = entry.descriptor
    if descriptor.kind == "static" then
      local items = {}
      for _, batch in ipairs(descriptor.batches) do
        local item = drawItem(batch, entry.materials, transform, false)
        item.modelKey = modelKey
        items[#items + 1] = item
      end
      nextOrder[#nextOrder + 1] = { kind = "static", items = items }
    elseif descriptor.kind == "nitro-dynamic" then
      local resource = assert(safariResourceFor(modelKey, entry), "safari prop model resource is missing")
      local function resolveImage(key, materialId)
        local wrap = assert(entry.wrapByMaterial[materialId], "missing wrap for safari prop texture " .. tostring(key))
        return pool:heldImage(key, wrap.x, wrap.y)
      end
      local instance = ModelInstance.new(resource.definition, {
        transform = transform,
        resolveImage = resolveImage,
      })
      instance.renderMeshesById = resource.renderMeshesById
      local bandPlan = TimeOfDayProps.plan(resource.definition)
      instance.timeOfDayPlan = bandPlan
      if bandPlan ~= nil then
        local clip = bandPlan[timeBand]
        if clip then
          instance:play(clip.id, { loopMode = "loop" })
        end
      else
        for _, clip in ipairs(resource.definition.animations) do
          if clip.ambientLoop then
            instance:play(clip.id, { loopMode = "loop" })
          end
        end
      end
      nextInstances[#nextInstances + 1] = instance
      nextKeys[#nextKeys + 1] = modelKey
      nextOrder[#nextOrder + 1] = { kind = "instance", instance = instance, modelKey = modelKey }
    else
      Errors.raise(
        FieldErrors.MAP_SCENE_UNKNOWN_MODEL_KIND,
        "safari prop descriptor " .. modelKey .. " has unknown kind " .. tostring(descriptor.kind),
        { modelKey = modelKey, kind = descriptor.kind }
      )
    end
  end

  local function safariSignature(placements)
    local parts = {}
    for index, placement in ipairs(placements) do
      local transform = placement.transform
      parts[index] = placement.modelKey .. "@" .. table.concat(transform, ",")
    end
    return table.concat(parts, ";")
  end

  -- Advance every animated instance by one fixed step, then refresh: the one
  -- authoritative animation-clock entry point of the scene. The terrain
  -- animator takes its one tick first (texture-swap step images and the
  -- area SRT sample), mutating the shared runtime material tables in place;
  -- shared terrain material changes advance the scene content revision even
  -- when no draw list changed. Terrain draws are never rebuilt: they
  -- reference the same material tables, so the swapped image and matrix
  -- show up on the next render.
  local function updateAnimated()
    local terrainChanged = terrainAnimator:updateFixed()
    for _, instance in ipairs(animatedInstances) do
      instance:updateFixed()
    end
    for _, instance in ipairs(safariInstances) do
      instance:updateFixed()
    end
    refreshSafariLane()
    refreshAnimatedItems(nil, terrainChanged)
  end

  -- Switch the time-of-day band of every banded prop:
  -- stop the previous band's clip, play the current band's clip looping.
  -- Re-setting the current band is a no-op. Unbanded instances are untouched.
  -- The swap does not mark the draw list dirty: the next scene tick rebuilds
  -- it unconditionally.
  ---@param band "day"|"night"
  local function setTimeBand(_, band)
    assert(VALID_BANDS[band], "unknown time-of-day band " .. tostring(band))
    if runtime.timeBand == band then
      return
    end
    local previous = runtime.timeBand
    runtime.timeBand = band
    for _, instance in ipairs(animatedInstances) do
      if instance.timeOfDayPlan then
        TimeOfDayProps.swap(instance, instance.timeOfDayPlan, previous, band)
      end
    end
    for _, instance in ipairs(safariInstances) do
      if instance.timeOfDayPlan then
        TimeOfDayProps.swap(instance, instance.timeOfDayPlan, previous, band)
      end
    end
  end

  -- Collision from the resident G4CL bytes, around the cell origin. The scene
  -- borrows the compact source through the selected runtime and reads single
  -- cells, so the visual scene carries the grid the door-ownership pass resolves
  -- against without an expanded cell array. A failed open returns the staged
  -- source interest before the malformed-data error propagates.
  local collisionPath = scene.collision.file
  local collisionReference = assert(cacheFs:resolveAsset(collisionPath), "missing collision asset")
  local acquireSource =
    assert(opts.acquireSource, "presented scene collision requires the selected runtime's source acquirer")
  local collisionLease = acquireSource(collisionReference)
  -- The checkpoint below suspends before the grid exists, so the task owns
  -- the raw lease from here until the grid takes it over: a release or
  -- failure while suspended must return the borrowed source interest
  -- instead of dropping it in coroutine locals.
  task._partialCollisionLease = collisionLease
  local collisionView, collisionErr = CollisionGridAsset.open(collisionLease.value, {
    mapId = scene.mapId,
    path = collisionPath,
  })
  if collisionView == nil then
    task._partialCollisionLease = nil
    collisionLease:release()
    assert(nil, collisionErr and collisionErr.message or "malformed collision asset")
  end
  checkpoint()
  local collision = CollisionGrid.new(collisionView --[[@as CollisionGridAsset.View]], {
    worldOriginX = scene.matrix.worldOriginX,
    worldOriginZ = scene.matrix.worldOriginZ,
    sourceLease = collisionLease,
  })
  task._partialCollisionLease = nil
  task._partialCollision = collision

  -- The door tiles of this scene: every DOOR-kind (behavior 105) tile of
  -- the permission cell, as local indices. Door ownership is precomputed
  -- over exactly this list when the scene's MapProps is constructed --
  -- ambiguity and missing coverage are diagnosed once at load, never per
  -- lookup.
  local doorTiles = DoorTiles.fromGrid(collision)
  checkpoint()

  bounds.center = {
    (bounds.min[1] + bounds.max[1]) / 2,
    (bounds.min[2] + bounds.max[2]) / 2,
    (bounds.min[3] + bounds.max[3]) / 2,
  }

  runtime.scene = scene
  runtime.assetPool = pool
  runtime.mapId = scene.mapId
  runtime.cameraType = scene.cameraType
  runtime.collision = collision
  runtime.bounds = bounds
  runtime.mapDraws = mapDraws
  runtime.staticBuildingDraws = staticBuildingDraws
  runtime.runtimePropDraws = {}
  local runtimePropDrawsByOwner = {}
  runtime.runtimePropDrawsByOwner = runtimePropDrawsByOwner
  runtime.safariPropDraws = safariLaneDraws
  runtime.safariInstances = safariInstances
  runtime.safariEnrolled = opts.extraModelDescriptors ~= nil

  local function refreshRuntimePropDraws()
    local draws = {}
    for _, ownerDraws in pairs(runtimePropDrawsByOwner) do
      for _, draw in ipairs(ownerDraws) do
        draws[#draws + 1] = draw
      end
    end
    runtime.runtimePropDraws = draws
  end

  -- One 16-number placement transform compared by value.
  ---@param a number[]
  ---@param b number[]
  ---@return boolean
  local function transformsEqual(a, b)
    for i = 1, 16 do
      if a[i] ~= b[i] then
        return false
      end
    end
    return true
  end

  -- Runtime-owned static props replace one semantic owner lane atomically:
  -- all new GPU-backed draw records are assembled before the old lane is
  -- published. The descriptor and model resources remain owned by the scene
  -- pool, while the immutable authored building list is never rebuilt. An
  -- actually unchanged lane keeps its published records and publishes no
  -- new revision; an ordered change advances both scene revisions.
  function runtime:replaceRuntimeStaticProps(ownerKey, placements)
    assert(type(ownerKey) == "string" and #ownerKey > 0, "runtime prop owner key is required")
    assert(type(placements) == "table", "runtime prop placements are required")
    local runtimeProps = assert(self.scene.runtimeProps, "scene has no runtime props for owner " .. ownerKey)
    local group = assert(runtimeProps[ownerKey], "scene has no runtime props for owner " .. ownerKey)
    local desc = descriptorFor(group.model)
    if desc.descriptor.kind ~= "static" then
      Errors.raise(
        FieldErrors.MAP_SCENE_UNKNOWN_MODEL_KIND,
        "runtime prop model must be static for owner " .. ownerKey .. ": " .. group.model,
        { ownerKey = ownerKey, modelKey = group.model, kind = desc.descriptor.kind }
      )
    end
    local nextDraws = {}
    for _, placement in ipairs(placements) do
      assert(type(placement) == "table" and type(placement.transform) == "table")
      for _, batch in ipairs(desc.descriptor.batches) do
        nextDraws[#nextDraws + 1] = drawItem(batch, desc.materials, placement.transform, false)
      end
    end
    local current = runtimePropDrawsByOwner[ownerKey]
    local unchanged = current ~= nil and #current == #nextDraws
    if unchanged then
      for i, draw in ipairs(nextDraws) do
        local old = current[i]
        if
          old.mesh ~= draw.mesh
          or old.material ~= draw.material
          or old.alphaClass ~= draw.alphaClass
          or not transformsEqual(old.transform, draw.transform)
        then
          unchanged = false
          break
        end
      end
    end
    if unchanged then
      return
    end
    runtimePropDrawsByOwner[ownerKey] = nextDraws
    refreshRuntimePropDraws()
    runtime.membershipRevision = runtime.membershipRevision + 1
    runtime.renderRevision = runtime.renderRevision + 1
  end
  -- Prepares a replacement lane without touching the committed
  -- one: every candidate instance assembles and every fallible
  -- pose/draw evaluation runs here, against candidate-owned lists.
  -- The returned adopt closure only swaps table contents and bumps
  -- revisions -- it cannot fail -- so a failed preparation (unknown
  -- or unenrollable model, a faulty draw evaluation, a later cell
  -- in the coverage transaction) leaves the prior generation's
  -- instances, draw identities, and revisions exactly as they were.
  -- An identical lane prepares to a no-op adoption and publishes no
  -- new revision; an ordered change advances both scene revisions
  -- so coverage reconciles membership under its existing cover.
  local function adoptNothing() end

  -- Ownership snapshot of everything a lane preparation may
  -- enroll: pool acquisitions roll back and scene-local
  -- descriptor/mesh/resource records added during preparation are
  -- evicted, so a discarded candidate (preparation failure, or a
  -- later cell refusing the coverage transaction) releases its
  -- interests instead of stranding them in the live pool. The
  -- snapshot predates nothing committed: enrollments the async
  -- publication path already made sit inside it and survive a
  -- candidate retirement (their own retire lives on the runtime).
  local function snapshotSafariEnrollment()
    local function keySet(map)
      local keys = {}
      for key in pairs(map) do
        keys[key] = true
      end
      return keys
    end
    return {
      poolSnap = pool:checkpoint(),
      descriptors = keySet(descriptorCache),
      meshes = keySet(meshEntries),
      resources = keySet(safariResourceCache),
    }
  end

  ---@param snap table<string, unknown>
  local function restoreSafariEnrollment(snap)
    pool:rollbackTo(snap.poolSnap)
    local function evictAdded(map, known)
      for key in pairs(map) do
        if not known[key] then
          map[key] = nil
        end
      end
    end
    evictAdded(descriptorCache, snap.descriptors)
    evictAdded(meshEntries, snap.meshes)
    evictAdded(safariResourceCache, snap.resources)
  end

  function runtime:prepareSafariProps(placements)
    assert(type(placements) == "table", "safari prop placements are required")
    local signature = safariSignature(placements)
    if signature == safariLaneSignature then
      return { adopt = adoptNothing, retire = adoptNothing }
    end
    local enrollmentSnap = snapshotSafariEnrollment()
    local nextInstances, nextKeys, nextOrder = {}, {}, {}
    local ok, failure = pcall(function()
      for _, placement in ipairs(placements) do
        buildSafariPlacement(placement, nextOrder, nextInstances, nextKeys)
      end
    end)
    if not ok then
      restoreSafariEnrollment(enrollmentSnap)
      error(failure, 0)
    end
    -- Draw order follows the placement/source objects array across
    -- static and animated props alike: each slot emits its own draws
    -- at its source position, never a static-then-animated partition.
    local nextDraws = {}
    ok, failure = pcall(function()
      for _, slot in ipairs(nextOrder) do
        if slot.kind == "static" then
          for _, item in ipairs(slot.items) do
            nextDraws[#nextDraws + 1] = item
          end
        else
          local instance = slot.instance
          local modelKey = slot.modelKey
          instance:evaluatePose()
          for _, item in ipairs(instance:drawItems(instance.renderMeshesById)) do
            if item.modelKey ~= modelKey then
              item.modelKey = modelKey
            end
            nextDraws[#nextDraws + 1] = item
          end
        end
      end
    end)
    if not ok then
      restoreSafariEnrollment(enrollmentSnap)
      error(failure, 0)
    end
    local adopted = false
    local function adoptCandidate()
      if adopted then
        return
      end
      adopted = true
      for index = #safariInstances, 1, -1 do
        safariInstances[index] = nil
      end
      for index, instance in ipairs(nextInstances) do
        safariInstances[index] = instance
      end
      for index = #safariOrder, 1, -1 do
        safariOrder[index] = nil
      end
      for index, slot in ipairs(nextOrder) do
        safariOrder[index] = slot
      end
      for index = #safariLaneDraws, 1, -1 do
        safariLaneDraws[index] = nil
      end
      for index, item in ipairs(nextDraws) do
        safariLaneDraws[index] = item
      end
      safariLaneSignature = signature
      runtime.membershipRevision = runtime.membershipRevision + 1
      runtime.renderRevision = runtime.renderRevision + 1
    end
    local function retireCandidate()
      if adopted then
        return
      end
      adopted = true
      restoreSafariEnrollment(enrollmentSnap)
    end
    return { adopt = adoptCandidate, retire = retireCandidate }
  end

  -- Cooperative enrollment entry points for the publication path:
  -- poll one catalog model per tick until resident, then commit
  -- or retire the whole pending set exactly once.
  ---@param modelKey string
  ---@return boolean ready
  function runtime:tryEnrollSafariModel(modelKey)
    return tryEnrollSafariModel(modelKey)
  end

  function runtime:safariModelEnrolled(modelKey)
    return descriptorCache[modelKey] ~= nil
  end

  function runtime:commitSafariEnrollments()
    commitSafariEnrollments()
  end

  function runtime:retireSafariEnrollments()
    retireSafariEnrollments()
  end

  -- Replaces the saved-object prop lane through one prepared
  -- candidate: preparation is the only fallible step, adoption
  -- cannot fail.
  function runtime:replaceSafariProps(placements)
    local candidate = self:prepareSafariProps(placements)
    candidate.adopt()
    commitSafariEnrollments()
  end

  -- Build the frame-0 animated items inside the load build: the scene
  -- is renderable immediately after load, and the animation clocks never
  -- advanced (the first tick's updateAnimated starts them). Frame zero is
  -- the first completed admission, so both revisions start at 1 here.
  refreshAnimatedItems(checkpoint)
  if runtime.renderRevision == 0 then
    runtime.renderRevision = 1
  end
  if runtime.membershipRevision == 0 then
    runtime.membershipRevision = 1
  end
  runtime.lighting = scene.lighting
  -- The compiled area's real HGSS edge-color table, forwarded as
  -- opaque scene state -- the concrete GX renderer decodes and sends it, with no ROM
  -- knowledge of its own.
  runtime.edgeColors = scene.edgeColors
  -- The compiled area's resolved global HGSS weather fog preset, forwarded
  -- as opaque scene state -- MapSceneLoader has no ROM/weather knowledge of
  -- its own. Every compiled scene carries this unconditionally.
  runtime.fog = assert(scene.fog, "scene runtime requires a fog preset")
  runtime.fieldTimeSeconds = FieldLightProfile.DEFAULT_TIME_SECONDS
  runtime.timeBand = timeBand
  runtime.animatedInstances = animatedInstances
  -- Saved-object models enroll at build for every descriptor the
  -- loader handed this cell (its placed models): their meshes and
  -- materials realize inside this staged build (sharing the
  -- coverage mesh group like buildings). A later candidate naming
  -- another model enrolls it during candidate preparation.
  -- The initial placements then publish through the same lane
  -- replacement the coverage refresh uses after load.
  if opts.extraModelDescriptors ~= nil then
    for modelKey in pairs(opts.extraModelDescriptors) do
      descriptorFor(modelKey)
      checkpoint()
    end
  end
  if opts.safariProps ~= nil and #opts.safariProps > 0 then
    runtime:replaceSafariProps(opts.safariProps)
  end
  runtime.updateAnimated = updateAnimated
  runtime.setTimeBand = setTimeBand
  -- The door lookup: a MapProps facade over this scene's placements and
  -- instances resolves a field coordinate to the door of the building placed
  -- there -- nothing Nitro leaks into gameplay. `opts.mapProps` is the
  -- semantic resolver FieldMapLoader already built from generated data
  -- (headless-safe, same door census this presentation load would compute);
  -- this attaches the freshly-created live instances into it rather than
  -- building a second census. A caller that loads a scene standalone (tests
  -- exercising MapSceneLoader in isolation, without FieldMapLoader) gets the
  -- old self-contained construction.
  if opts.mapProps then
    opts.mapProps:attachInstances(instanceByPlacement)
    runtime.mapProps = opts.mapProps
  else
    local placements = {}
    for _, inst in ipairs(scene.buildingInstances) do
      local desc = descriptorFor(inst.modelKey)
      local doorMeta = ModelDoorMetadata.forDescriptor(desc.descriptor)
      placements[#placements + 1] = {
        placementIndex = inst.placementIndex,
        modelKey = inst.modelKey,
        transform = inst.transform,
        bounds = desc.bounds,
        doorSoundType = doorMeta and doorMeta.doorSoundType or nil,
        doorRoles = doorMeta and doorMeta.roles or nil,
      }
      checkpoint()
    end
    runtime.mapProps = MapProps.new({
      placements = placements,
      instances = instanceByPlacement,
      doorTiles = doorTiles,
    })
  end
  runtime.stats = {
    meshCount = #pool.meshes,
    textureCount = pool:textureCount(),
    triangleCount = pool.triangles,
    buildingInstances = #scene.buildingInstances,
    animatedInstances = #animatedInstances,
    animatedModelCount = animatedModelCount,
    runtimePropDraws = #runtime.runtimePropDraws,
  }

  local released = false
  function runtime:release()
    if released then
      return
    end
    released = true
    pool:release()
    collision:dispose()
  end

  for _, resolver in ipairs(liveImageResolvers) do
    resolver.instance.resolveImage = resolver.resolveImage
  end

  return runtime
end

local BuildTask = {}
BuildTask.__index = BuildTask

---@param task MapSceneLoader.BuildTask
local function disposePartialCollision(task)
  local collision = task._partialCollision
  task._partialCollision = nil
  if collision ~= nil then
    collision:dispose()
  end
  local lease = task._partialCollisionLease
  task._partialCollisionLease = nil
  if lease ~= nil then
    lease:release()
  end
end

---@param task MapSceneLoader.BuildTask
---@param err unknown
local function failTask(task, err)
  if task.state == "active" then
    task.state = "failed"
    disposePartialCollision(task)
    task:returnPreparedLeases()
    local token = task._outstanding
    task._outstanding = nil
    if token ~= nil and task._queue ~= nil then
      -- Cancellation must not mask the original failure (the queue may
      -- already be gone when unwinding through layered releases).
      pcall(task._queue.cancel, task._queue, token)
    end
    if not task.poolReleased then
      task.poolReleased = true
      task.pool:release()
    end
  end
  error(err, 0)
end

---@param maxWorkUnits integer
---@return integer
---@param self MapSceneLoader.BuildTask
function BuildTask:advance(maxWorkUnits)
  assert(self.state == "active" or self.state == "ready", "build task is no longer active")
  assert(type(maxWorkUnits) == "number" and maxWorkUnits >= 0 and maxWorkUnits % 1 == 0)
  if self.state == "ready" or maxWorkUnits == 0 then
    return 0
  end

  local consumed = 0
  while consumed < maxWorkUnits and self.state == "active" do
    local ok, yielded = coroutine.resume(self.thread)
    if not ok then
      failTask(self, yielded)
    end
    if coroutine.status(self.thread) == "dead" then
      self.result = assert(yielded, "scene build returned no runtime")
      self.state = "ready"
    else
      -- BuildTask semantics: 1 means one main-thread work unit; WAIT means worker pending.
      if yielded == WAIT then
        break
      end
      assert(yielded == 1, "scene build yielded an invalid work unit")
      consumed = consumed + 1
    end
  end
  return consumed
end

---@param self MapSceneLoader.BuildTask
---@return boolean
function BuildTask:isReady()
  return self.state == "ready"
end

---@return MapSceneLoader.Runtime
---@param self MapSceneLoader.BuildTask
function BuildTask:takeResult()
  assert(self.state == "ready", "build task result is not ready")
  local result = assert(self.result)
  self.result = nil
  self._partialCollision = nil
  self._partialCollisionLease = nil
  self.state = "transferred"
  return result
end

-- Return every decoded lease this task transferred out of the queue but whose
-- upload has not consumed it yet: the in-flight transfer and any lease the
-- finishing wait stashed for a build that never resumed.
---@param self MapSceneLoader.BuildTask
function BuildTask:returnPreparedLeases()
  local transfer = self._transfer
  self._transfer = nil
  local decoded = self._decoded
  if decoded == nil then
    return
  end
  if transfer ~= nil then
    decoded:returnLease(transfer)
    decoded:trim()
  end
  local stashed = self._stashed
  if stashed ~= nil then
    self._stashed = nil
    for _, lease in pairs(stashed) do
      decoded:returnLease(lease)
      decoded:trim()
    end
  end
end

function BuildTask:finish()
  -- Finishing is synchronous from here on: the outstanding prefetch token,
  -- if any, becomes demand before the block-wait, and every later resource
  -- acquisition while finishing requests demand. Ordinary staged advances
  -- keep prefetching.
  self._finishing = true
  while self.state == "active" do
    -- A coroutine suspended on worker preparation block-waits its
    -- outstanding token instead of polling in a tight loop; the waited
    -- payload is stashed for the resumed build to consume.
    local outstanding = self._outstanding
    if outstanding ~= nil and self._queue ~= nil then
      -- The token stays owned until a wait consumed it: a failed promote or
      -- wait leaves the ticket with the queue, and the task's failure unwind
      -- cancels it.
      local promoteOk, promoteErr = pcall(self._queue.promote, self._queue, outstanding, "demand")
      if not promoteOk then
        failTask(self, promoteErr)
      end
      local ok, payload = pcall(self._queue.wait, self._queue, outstanding)
      if not ok then
        failTask(self, payload)
      end
      self._stashed = self._stashed or {}
      self._stashed[outstanding] = payload
      self._outstanding = nil
    end
    -- A coroutine suspended on a shared image yields without charging a work
    -- unit, so an empty advance means the worker still owes the payload: sleep
    -- instead of hot-polling it.
    if self:advance(1) == 0 then
      SynchronousWait.block()
    end
  end
  return self:takeResult()
end

---@param self MapSceneLoader.BuildTask
function BuildTask:release()
  if self.state == "transferred" or self.state == "released" or self.state == "failed" then
    return
  end
  self.state = "released"
  self.result = nil
  self:returnPreparedLeases()
  local token = self._outstanding
  self._outstanding = nil
  if token ~= nil and self._queue ~= nil then
    -- Release stays infallible even if the queue is already gone.
    pcall(self._queue.cancel, self._queue, token)
  end
  if not self.poolReleased then
    self.poolReleased = true
    self.pool:release()
  end
  disposePartialCollision(self)
end

local function validateScene(scene)
  if not scene or scene.schema ~= MapAssetCache.SCENE_SCHEMA then
    Errors.raise(
      FieldErrors.MAP_SCENE_UNSUPPORTED_SCHEMA,
      "expected " .. MapAssetCache.SCENE_SCHEMA .. ", got " .. tostring(scene and scene.schema or nil),
      { schema = scene and scene.schema or nil }
    )
  end
end

-- Begin one resumable scene build. The task owns the fresh pool until the
-- completed runtime is transferred or the task is cancelled/failed.
-- `opts.assetPreparation` routes mesh/image acquisition through a
-- preparation queue (worker preparation, bounded main-thread realization);
-- without it the build keeps the direct synchronous path.
---@param cacheFs CacheFs
---@param scene table<string, unknown>
---@param opts MapSceneLoader.BuildOptions?
---@return MapSceneLoader.BuildTask
function MapSceneLoader.begin(cacheFs, scene, opts)
  opts = opts or {}
  validateScene(scene)
  local pool = GpuAssetPool.new(cacheFs, opts)
  local function checkpoint()
    coroutine["yield"](1)
  end
  ---@type MapSceneLoader.BuildTask
  local task = {
    state = "active",
    pool = pool,
    poolReleased = false,
    _queue = opts.assetPreparation,
    _decoded = opts.decoded,
    _outstanding = nil,
    _transfer = nil,
    _stashed = nil,
    _partialCollision = nil,
    _partialCollisionLease = nil,
    _finishing = false,
    advance = BuildTask.advance,
    isReady = BuildTask.isReady,
    takeResult = BuildTask.takeResult,
    finish = BuildTask.finish,
    release = BuildTask.release,
    returnPreparedLeases = BuildTask.returnPreparedLeases,
  }
  setmetatable(task, BuildTask)
  task.thread = coroutine.create(function()
    return buildScene(pool, cacheFs, scene, opts, checkpoint, task)
  end)
  return task
end

-- Load an assembled scene synchronously by finishing the same task used by
-- background physical presentation prefetch.
---@param cacheFs CacheFs
---@param scene table<string, unknown>
---@param opts MapSceneLoader.BuildOptions?
---@return table<string, unknown>
function MapSceneLoader.load(cacheFs, scene, opts)
  return MapSceneLoader.begin(cacheFs, scene, opts):finish()
end

-- Build the logical render environment without acquiring geometry or model
-- resources. Outdoor physical cells own all rendered geometry; the renderer
-- still needs the logical scene's lighting, edge colors, and fog state.
---@param scene table<string, unknown>
---@return table<string, unknown>
function MapSceneLoader.loadEnvironment(scene)
  assert(type(scene) == "table" and scene.schema == MapAssetCache.SCENE_SCHEMA, "field scene required")
  local function release() end
  return {
    scene = scene,
    lighting = scene.lighting,
    edgeColors = scene.edgeColors,
    fog = scene.fog,
    release = release,
  }
end

-- Build a presentation runtime for one generated physical cell. The cell uses
-- the same normalized scene and model descriptors as a full map scene, while
-- the physical-world owner supplies its translated render origin.
---@param cacheFs CacheFs
---@param cell table<string, unknown>
---@param opts MapSceneLoader.BuildOptions?
---@return table<string, unknown>
function MapSceneLoader.loadCell(cacheFs, cell, opts)
  return MapSceneLoader.beginCell(cacheFs, cell, opts):finish()
end

-- Build the synthetic scene used by one physical cell and expose it through
-- the same staged scene task as a full logical scene.
---@param cacheFs CacheFs
---@param cell table<string, unknown>
---@param opts MapSceneLoader.BuildOptions?
---@return MapSceneLoader.BuildTask
function MapSceneLoader.beginCell(cacheFs, cell, opts)
  assert(type(cell) == "table", "field cell descriptor required")
  local scene = {
    schema = MapAssetCache.SCENE_SCHEMA,
    kind = "field-cell",
    mapId = cell.mapHeaderId,
    cameraType = 0,
    matrix = { worldOriginX = 0, worldOriginZ = 0 },
    mapBatches = cell.batches,
    materials = cell.materials,
    buildingInstances = cell.buildingInstances,
    terrainAnimations = cell.terrainAnimations,
    neighbors = {},
    collision = cell.collision,
    lighting = {},
    edgeColors = {},
    fog = {},
  }
  return MapSceneLoader.begin(cacheFs, scene, opts)
end

return MapSceneLoader
