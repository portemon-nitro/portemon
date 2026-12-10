-- Owns field actor visual residency and conversion into draw records/items.

local FieldActorAssetProvider = require("libs.hgss.src.presentation.FieldActorAssetProvider")
local FieldActorDraw = require("libs.hgss.src.presentation.FieldActorDraw")

---@class FieldActorPresentationAssets: FieldActorAssets
---@field resident fun(self: FieldActorPresentationAssets, spriteId: integer): FieldActorDraw.Entry?
---@field prepare fun(self: FieldActorPresentationAssets, spriteId: integer): boolean
---@field cancelPreparation fun(self: FieldActorPresentationAssets, spriteId: integer): boolean

---@class FieldActorPresentationOptions
---@field assets FieldActorPresentationAssets? injected provider-shaped owner for focused tests

---@class FieldActorPresentationRuntime
---@field cacheFs CacheFs?
---@field imageAssets table<string, unknown>? the runtime-owned shared image owner borrowed by presented actors
---@field runtimeMap RuntimeFieldMap the currently bound world instance; table identity is the admission identity
---@field actors FieldActorManager
---@field playerVisual FieldPlayerVisual
---@field fieldReflections FieldReflections the live map-object reflections
---@field apricornTreePresentation table<string, function>?

---@class FieldActorPendingStage
---@field manager FieldActorManager
---@field runtimeMap RuntimeFieldMap the world instance the staged references are being admitted for
---@field revision integer
---@field playerSpriteId integer
---@field apricornRevision integer?
---@field needed integer[] sorted desired sprite IDs still being admitted
---@field staged table<integer, boolean> desired IDs already acquired by this stage

---@class FieldActorPresentation
---@field runtime FieldActorPresentationRuntime
---@field assets FieldActorPresentationAssets
---@field _presentationSpriteRefs table<integer, boolean>
---@field _lastActorManager FieldActorManager?
---@field _lastRuntimeMap RuntimeFieldMap?
---@field _lastActorVisualRevision integer?
---@field _lastPlayerSpriteId integer?
---@field _lastApricornAssetRevision integer?
---@field _pending FieldActorPendingStage?
---@field _requestedSpriteIds table<integer, boolean> sprites enrolled ahead of their stage by an interaction gate
---@field _continuesWorld boolean whether the latest sync continues the presented world across a map rebind
---@field _actorRecords table[]?
---@field _drawRecords table[]? the drawn actor records followed by their reflections
---@field _reflectionRecords table<string, FieldActorDraw.Record> reusable reflection records by source actor
---@field _actorDrawStorage FieldActorDrawStorage?
local FieldActorPresentation = {}
FieldActorPresentation.__index = FieldActorPresentation

---@param runtime FieldActorPresentationRuntime
---@param options FieldActorPresentationOptions?
---@return FieldActorPresentation
function FieldActorPresentation.new(runtime, options)
  options = options or {}
  local self = setmetatable({
    runtime = runtime,
    assets = options.assets or FieldActorAssetProvider.new(
      assert(runtime.cacheFs, "field actor presentation cache filesystem is unavailable"),
      { imageAssets = assert(runtime.imageAssets, "presented field actors borrow the field image pool") }
    ),
    _presentationSpriteRefs = {},
    _pending = nil,
    _requestedSpriteIds = {},
    _continuesWorld = false,
    _lastActorManager = nil,
    _lastRuntimeMap = nil,
    _lastActorVisualRevision = nil,
    _lastPlayerSpriteId = nil,
    _lastApricornAssetRevision = nil,
    _actorRecords = {},
    _drawRecords = {},
    _reflectionRecords = {},
    _actorDrawStorage = { items = {}, actorSlots = {}, generation = 0 },
  }, FieldActorPresentation)
  -- A single owner-local lookup for the draw path; drawing never builds a
  -- fresh closure per call.
  local function boundAssetLookup(spriteId)
    return self:_assetLookup(spriteId)
  end
  self._boundAssetLookup = boundAssetLookup
  return self
end

---@param runtime FieldActorPresentationRuntime
---@return FieldActorManager actors
---@return RuntimeFieldMap runtimeMap
---@return integer actorRevision
---@return integer playerSpriteId
---@return integer? apricornAssetRevision
local function sampleDesired(runtime)
  local actors = assert(runtime.actors, "field actor manager is unavailable")
  local runtimeMap = assert(runtime.runtimeMap, "field actor presentation map is unavailable")
  local playerVisual = assert(runtime.playerVisual, "field player visual is unavailable")
  local actorRevision = actors:visualRevision()
  local playerSpriteId = assert(playerVisual.spriteId, "field player visual has no spriteId")
  local apricornTrees = runtime.apricornTreePresentation
  local apricornAssetRevision = apricornTrees ~= nil and apricornTrees:assetRevision() or nil
  return actors, runtimeMap, actorRevision, playerSpriteId, apricornAssetRevision
end

---@param actors FieldActorManager
---@param runtimeMap RuntimeFieldMap
---@param actorRevision integer
---@param playerSpriteId integer
---@param apricornAssetRevision integer?
---@return boolean
function FieldActorPresentation:_isCommitted(actors, runtimeMap, actorRevision, playerSpriteId, apricornAssetRevision)
  return self._lastActorManager == actors
    and self._lastRuntimeMap == runtimeMap
    and self._lastActorVisualRevision == actorRevision
    and self._lastPlayerSpriteId == playerSpriteId
    and self._lastApricornAssetRevision == apricornAssetRevision
end

-- Returns only the staged references and drops staged preparation interest.
-- Committed references and drawable records are never touched.
function FieldActorPresentation:_rollbackStage()
  local stage = self._pending
  if stage == nil then
    return
  end
  self._pending = nil
  for spriteId in pairs(stage.staged) do
    self.assets:release(spriteId)
  end
  for _, spriteId in ipairs(stage.needed) do
    if not stage.staged[spriteId] and not self._presentationSpriteRefs[spriteId] then
      self.assets:cancelPreparation(spriteId)
    end
  end
end

-- `continuesWorld` marks a rebind that keeps the presented world, such as a
-- seamless connection whose neighbor actors were held and admitted before the
-- crossing; only then may a changed map identity keep drawing and publish
-- immediately. Any other rebind is a new world that earns admission anew.
---@param continuesWorld boolean?
---@return boolean installed true once the desired set is fully admitted
function FieldActorPresentation:sync(continuesWorld)
  continuesWorld = continuesWorld == true
  self._continuesWorld = continuesWorld
  local runtime = self.runtime
  local actors, runtimeMap, actorRevision, playerSpriteId, apricornAssetRevision = sampleDesired(runtime)
  if self:_isCommitted(actors, runtimeMap, actorRevision, playerSpriteId, apricornAssetRevision) then
    self:_rollbackStage()
    return true
  end

  local stage = self._pending
  local sameStage = stage ~= nil
    and stage.manager == actors
    and stage.runtimeMap == runtimeMap
    and stage.revision == actorRevision
    and stage.playerSpriteId == playerSpriteId
    and stage.apricornRevision == apricornAssetRevision
  local freshRebind = false
  if not sameStage then
    self:_rollbackStage()
    freshRebind = not continuesWorld and self._lastRuntimeMap ~= nil and self._lastRuntimeMap ~= runtimeMap
    local neededSet = {}
    neededSet[playerSpriteId] = true
    actors:collectSpriteIds(neededSet)
    local apricornTrees = runtime.apricornTreePresentation
    if apricornTrees then
      apricornTrees:collectSpriteIds(neededSet)
    end
    local needed = {}
    for spriteId in pairs(neededSet) do
      needed[#needed + 1] = spriteId
    end
    table.sort(needed)
    stage = {
      manager = actors,
      runtimeMap = runtimeMap,
      revision = actorRevision,
      playerSpriteId = playerSpriteId,
      apricornRevision = apricornAssetRevision,
      needed = needed,
      staged = {},
    }
    self._pending = stage
  end
  assert(stage, "field actor admission stage is unavailable")

  local staged = stage.staged
  local ok, err = pcall(function()
    local budget = 2
    for _, spriteId in ipairs(stage.needed) do
      if not self._presentationSpriteRefs[spriteId] and not staged[spriteId] then
        if self.assets:prepare(spriteId) and budget > 0 then
          budget = budget - 1
          self.assets:acquire(spriteId)
          staged[spriteId] = true
        end
      end
    end
  end)
  if not ok then
    self:_rollbackStage()
    error(err, 0)
  end
  if freshRebind then
    -- A newly bound world instance never inherits the prior map's committed
    -- readiness: the enrolled stage reconciles first and publishes on a
    -- later sync, even when every desired sprite is already installed.
    -- Retained draw skeletons belong to the previous world, so they are
    -- discarded with the replaced map's references while the item array
    -- itself stays reusable for the reconciled set.
    if self._actorDrawStorage ~= nil then
      for index = #self._actorDrawStorage.items, 1, -1 do
        self._actorDrawStorage.items[index] = nil
      end
      self._actorDrawStorage.actorSlots = {}
      self._actorDrawStorage.generation = 0
    end
    self._reflectionRecords = {}
    return false
  end

  for _, spriteId in ipairs(stage.needed) do
    if not self._presentationSpriteRefs[spriteId] and not staged[spriteId] then
      return false
    end
  end

  local wanted = {}
  for _, spriteId in ipairs(stage.needed) do
    wanted[spriteId] = true
  end
  local retired = {}
  for spriteId in pairs(self._presentationSpriteRefs) do
    if not wanted[spriteId] then
      retired[#retired + 1] = spriteId
    end
  end
  table.sort(retired)
  for _, spriteId in ipairs(retired) do
    self.assets:release(spriteId)
    self._presentationSpriteRefs[spriteId] = nil
  end
  for spriteId in pairs(staged) do
    self._presentationSpriteRefs[spriteId] = true
    self._requestedSpriteIds[spriteId] = nil
  end
  self._lastActorVisualRevision = actorRevision
  self._lastActorManager = actors
  self._lastRuntimeMap = runtimeMap
  self._lastPlayerSpriteId = playerSpriteId
  self._lastApricornAssetRevision = apricornAssetRevision
  self._pending = nil
  return true
end

-- Enroll (or poll) preparation for sprites a pending interaction is about
-- to present, without acquiring residency: the admission stage still owns
-- every reference when the interaction starts. Returns true once every
-- sprite can be acquired on that first sync, so the interaction can begin
-- without its record being filtered out of the draw for a few frames.
---@param spriteIds integer[]
---@return boolean ready
function FieldActorPresentation:requestSprites(spriteIds)
  local ready = true
  for _, spriteId in ipairs(spriteIds) do
    if self._presentationSpriteRefs[spriteId] then
      self._requestedSpriteIds[spriteId] = nil
    else
      self._requestedSpriteIds[spriteId] = true
      if not self.assets:prepare(spriteId) then
        ready = false
      end
    end
  end
  return ready
end

-- Drop enrolled preparation for sprites the admission stage has not
-- acquired; already-presented sprites keep their residency.
---@param spriteIds integer[]
function FieldActorPresentation:releaseSpriteRequests(spriteIds)
  for _, spriteId in ipairs(spriteIds) do
    if self._requestedSpriteIds[spriteId] and not self._presentationSpriteRefs[spriteId] then
      self.assets:cancelPreparation(spriteId)
    end
    self._requestedSpriteIds[spriteId] = nil
  end
end

function FieldActorPresentation:_assetLookup(spriteId)
  return assert(self.assets:resident(spriteId), "field actor presentation visual is not resident")
  --[[@as FieldActorDraw.Entry]]
end

-- Samples the current player/actor records at the requested render alpha
-- into the owner record array. Reads live values only, never GPU resources.
---@param presentation FieldActorPresentation
---@param records table[]
---@param alpha number
---@return integer recordCount
local function fillLiveRecords(presentation, records, alpha)
  local runtime = presentation.runtime
  records[1] = runtime.playerVisual:drawRecord(alpha)
  local actorRecords = runtime.actors:drawRecords(alpha)
  local apricornTrees = runtime.apricornTreePresentation
  if apricornTrees then
    apricornTrees:updateTreeSprites(actorRecords)
  end
  for index, record in ipairs(actorRecords) do
    records[index + 1] = record
  end
  local recordCount = #actorRecords + 1
  if apricornTrees then
    local fruit = apricornTrees:drawRecord()
    if fruit then
      recordCount = recordCount + 1
      records[recordCount] = fruit
    end
  end
  for index = #records, recordCount + 1, -1 do
    records[index] = nil
  end
  return recordCount
end

-- Draws always sample the current player/actor records at the requested
-- render alpha. A committed scene draws every record; a pending or diverged
-- same-map revision draws only records whose sprite is already installed;
-- while a replacement map is still being admitted no old-map record is
-- emitted. `records()` exposes exactly the filtered set for emotes.
---@param alpha number
---@return table[]
function FieldActorPresentation:drawItems(alpha)
  local records = assert(self._actorRecords, "field actor presentation is disposed")
  local storage = assert(self._actorDrawStorage, "field actor draw storage is unavailable")
  if self._pending == nil and self._lastActorManager == nil then
    -- Never admitted and no stage enrolled: draw the sampled set directly so
    -- a missing residency still raises through the lookup below.
    fillLiveRecords(self, records, alpha)
  else
    local actors, runtimeMap, actorRevision, playerSpriteId, apricornAssetRevision = sampleDesired(self.runtime)
    local recordCount = fillLiveRecords(self, records, alpha)
    local committed = self._pending == nil
      and self:_isCommitted(actors, runtimeMap, actorRevision, playerSpriteId, apricornAssetRevision)
    if not committed then
      if self._lastRuntimeMap ~= runtimeMap and not self._continuesWorld then
        for index = #records, 1, -1 do
          records[index] = nil
        end
      else
        local kept = 0
        for index = 1, recordCount do
          local record = records[index]
          if self._presentationSpriteRefs[record.spriteId] then
            kept = kept + 1
            records[kept] = record
          end
        end
        for index = #records, kept + 1, -1 do
          records[index] = nil
        end
      end
    end
  end
  local environment = self.runtime.runtimeMap.renderEnvironment
  local options
  if environment ~= nil and environment.actorFogEnabled ~= nil then
    options = { fogEnabled = environment.actorFogEnabled }
  end
  return FieldActorDraw.itemsInto(
    self:_withReflections(records, alpha),
    assert(self._boundAssetLookup, "field actor lookup is unavailable"),
    storage,
    options
  )
end

-- The drawn records followed by the reflection of every drawn actor whose
-- reflection is live and whose visual casts one: the actor's own pose drawn
-- on the reflection geometry where the reflection owner placed it.
---@param records table[]
---@param alpha number
---@return table[]
function FieldActorPresentation:_withReflections(records, alpha)
  local drawRecords = assert(self._drawRecords, "field actor presentation is disposed")
  local count = #records
  for index = 1, count do
    drawRecords[index] = records[index]
  end
  local reflections = assert(self.runtime.fieldReflections, "field reflections are unavailable")
  local live = reflections:status()
  for index = 1, #records do
    local record = records[index]
    local status = live[record.actorId]
    if status ~= nil and self:_assetLookup(record.spriteId).visual.render.reflection ~= nil then
      local reflected = self._reflectionRecords[record.actorId]
      if reflected == nil then
        reflected = {
          actorId = record.actorId .. "#reflection",
          spriteId = record.spriteId,
          facing = record.facing,
          world = {},
          reflection = {},
        }
        self._reflectionRecords[record.actorId] = reflected
      end
      reflected.spriteId = record.spriteId
      reflected.facing = record.facing
      reflected.pose = record.pose
      reflected.poseTick = record.poseTick
      reflected.gesturePose = record.gesturePose
      reflected.gestureTick = record.gestureTick
      reflected.visible = status.visible and record.visible ~= false
      reflected.reflection.scaleX = status.scaleX
      reflections:placementInto(reflected.world, record.actorId, alpha)
      count = count + 1
      drawRecords[count] = reflected
    end
  end
  for actorId in pairs(self._reflectionRecords) do
    if live[actorId] == nil then
      self._reflectionRecords[actorId] = nil
    end
  end
  for index = #drawRecords, count + 1, -1 do
    drawRecords[index] = nil
  end
  return drawRecords
end

---@return table[]
function FieldActorPresentation:records()
  return assert(self._actorRecords, "field actor presentation is disposed")
end

function FieldActorPresentation:dispose()
  self:_rollbackStage()
  for spriteId in pairs(self._requestedSpriteIds) do
    if not self._presentationSpriteRefs[spriteId] then
      self.assets:cancelPreparation(spriteId)
    end
  end
  self._requestedSpriteIds = {}
  self._actorRecords = nil
  self._drawRecords = nil
  self._actorDrawStorage = nil
  self._reflectionRecords = {}
  self._boundAssetLookup = nil
  self._lastActorManager = nil
  self._lastRuntimeMap = nil
  for spriteId in pairs(self._presentationSpriteRefs) do
    self.assets:release(spriteId)
  end
  self._presentationSpriteRefs = {}
  if self.assets then
    self.assets:dispose()
    self.assets = nil
  end
end

return FieldActorPresentation
