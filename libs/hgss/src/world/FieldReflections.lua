-- Map-object reflections: the upside-down copy of an object's billboard drawn
-- below it while it stands on or beside water, a puddle, or a reflective floor.
--
-- Reproduces the retail ROM's lifecycle (map_object_update.c
-- MapObject_CreateReflection / MapObject_UpdateReflection) and effect
-- (field_reflection.c). The source keeps one "reflection live" object flag:
-- a step start (or the object's creation or placement) sets it when the
-- object's tile or the tile south of it has a reflective surface, choosing
-- the kind from that tile; a step end clears it unless the tile south of the
-- object is still reflective. The effect it spawns draws the object's
-- current frame on the reflection geometry below the object, rippling its X
-- scale on water, and dies with the flag, a sprite change, or the object.
-- A large following Pokemon probes a wider footprint and uses the large kinds.
--
-- Observed once per fixed tick after every object moved. Each observation
-- names the source's current tile (a step's destination from its start), so
-- step starts, step ends, and placements are recovered from consecutive
-- observations in the source order: an arrival is always processed before the
-- departure that follows it, a placement interrupting a step runs no arrival,
-- and a seamless map/origin change runs neither creation nor arrival. Whether
-- a sprite casts reflections at all is a per-visual fact applied by
-- presentation. Pure domain module.

local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local SurfaceResolver = require("libs.hgss.src.world.SurfaceResolver")

---@alias FieldReflections.Kind "puddle"|"water"|"floor"

-- One observed map object.
---@class FieldReflections.Object
---@field key string the object's actor identity
---@field spriteId integer
---@field fieldX integer the object's source tile: a step's destination from its start
---@field fieldZ integer
---@field stepping boolean a tile step toward (fieldX, fieldZ) is in flight
---@field follower boolean the following Pokemon (obj_partner_poke)
---@field large boolean a large following Pokemon
---@field x number the object's position in tiles, excluding jump lift
---@field y number
---@field groundY number? terrain-snapped object height; nil when no terrain covers the sample
---@field z number
---@field lift number the jump height above the object's position (the source facing vector Y)
---@field offsetX number? the source facing vector X in tiles; nil is zero
---@field offsetZ number? the source facing vector Z in tiles; nil is zero
---@field facing string? the player's facing, read only for the fishing sprite
---@field fishing boolean? the player shows the fishing sprite (SPRITE_FISHINGHERO)
---@field visible boolean
---@field runtimeMap RuntimeFieldMap? owning map for terrain behavior and height sampling
---@field frameKey string? map coordinate frame for interpolation
---@field groundTerrain unknown terrain behind the pooled record's last height sample
---@field groundX number? last sampled X
---@field groundZ number? last sampled Z
---@field groundCurrentY number? last sampled continuity height
---@field groundSurfaceId integer? last sampled continuity surface
---@field groundSample number? last sampled terrain height

---@class FieldReflections.Status
---@field kind FieldReflections.Kind
---@field large boolean drawn on the large reflection geometry
---@field scaleX number the rippling X scale
---@field visible boolean

---@class FieldReflections.Entry
---@field spriteId integer
---@field frameKey string?
---@field fieldX integer
---@field fieldZ integer
---@field arriving boolean the step toward (fieldX, fieldZ) has not ended yet
---@field live boolean the source reflection flag
---@field effect FieldReflections.Effect?

---@class FieldReflections.Effect
---@field status FieldReflections.Status
---@field scaleStep number
---@field fresh boolean spawned during the current update
---@field previous { x: number, y: number, z: number }
---@field current { x: number, y: number, z: number }

---@class FieldReflections
---@field _entries table<string, FieldReflections.Entry>
---@field _seen table<string, boolean>
---@field _status table<string, FieldReflections.Status>
---@field _objects FieldReflections.Object[]? reusable observation list
---@field _objectPool FieldReflections.Object[]? reusable observation records
---@field _observedCount integer observed objects of the field update in progress
---@field _observedPartnerId unknown following partner identity of the field update in progress
---@field _observedMap RuntimeFieldMap? logical map of the field update in progress
---@field _visitResident fun(actor: FieldActorManager.Actor, runtimeMap: RuntimeFieldMap)? reused resident visitor
---@field _behaviorAt fun(fieldX: integer, fieldZ: integer, runtimeMap: RuntimeFieldMap?): integer? reused behavior lookup
local FieldReflections = {}
FieldReflections.__index = FieldReflections

-- fx32 values over the source's 16 model units per tile.
local MODEL_UNITS_PER_TILE = 16
local FX32_ONE = 4096
-- sReflectionDepths, in model units below the object's ground.
local DEPTH_UNITS = { puddle = 14, water = 20, floor = 14 }
local NORTH_OFFSET = 7 / MODEL_UNITS_PER_TILE
local FOLLOWER_DROP = 0x514 / (FX32_ONE * MODEL_UNITS_PER_TILE)
local FOLLOWER_DRAW_NORTH = 1 / MODEL_UNITS_PER_TILE
-- ReflectionEffect_CalcPosition: the south-facing fishing sprite's Z is
-- (2 << 10) + (2 << 11) minus its facing vector Z.
local FISHING_SOUTH_Z = 0x1800 / (FX32_ONE * MODEL_UNITS_PER_TILE)
local SCALE_STEP = 0x40 / FX32_ONE
local SCALE_MIN = 0xE00 / FX32_ONE
local SCALE_MAX = 0x1200 / FX32_ONE

-- MapObject_GetMetatileBehaviorInDirection(DIR_SOUTH, DIR_EAST, DIR_WEST)
-- then MapObject_GetAdjacentTileBehavior(4, 5): the large follower footprint.
local LARGE_FOOTPRINT = { { 0, 1 }, { 1, 0 }, { -1, 0 }, { 1, 1 }, { -1, 1 } }
local SOUTH = { { 0, 1 } }

---@return FieldReflections
function FieldReflections.new()
  return setmetatable({ _entries = {}, _seen = {}, _status = {} }, FieldReflections)
end

---@param behaviorAt fun(fieldX: integer, fieldZ: integer, runtimeMap: RuntimeFieldMap?): integer?
---@param fieldX integer
---@param fieldZ integer
---@param offsets integer[][]
---@param runtimeMap RuntimeFieldMap?
---@return integer? behavior the first reflective neighbor
local function firstReflective(behaviorAt, fieldX, fieldZ, offsets, runtimeMap)
  for _, offset in ipairs(offsets) do
    local behavior = behaviorAt(fieldX + offset[1], fieldZ + offset[2], runtimeMap)
    if MetatileBehavior.reflectionSurface(behavior) ~= nil then
      return behavior
    end
  end
  return nil
end

---@param object FieldReflections.Object
---@return boolean
local function largeFollower(object)
  return object.follower and object.large
end

-- MapObject_CreateReflection.
---@param entry FieldReflections.Entry
---@param object FieldReflections.Object
---@param behaviorAt fun(fieldX: integer, fieldZ: integer, runtimeMap: RuntimeFieldMap?): integer?
local function create(entry, object, behaviorAt)
  if entry.live then
    return
  end
  local behavior = behaviorAt(object.fieldX, object.fieldZ, object.runtimeMap)
  if MetatileBehavior.reflectionSurface(behavior) == nil then
    behavior = firstReflective(
      behaviorAt,
      object.fieldX,
      object.fieldZ,
      largeFollower(object) and LARGE_FOOTPRINT or SOUTH,
      object.runtimeMap
    )
  end
  local kind = MetatileBehavior.reflectionSurface(behavior)
  if kind == nil then
    return
  end
  entry.live = true
  entry.effect = {
    status = { kind = kind, large = largeFollower(object), scaleX = 1, visible = true },
    -- Reflection_Spawn ripples every kind but the floor; the follower's
    -- floor kinds are still.
    scaleStep = kind == "floor" and 0 or SCALE_STEP,
    fresh = true,
    previous = { x = 0, y = 0, z = 0 },
    current = { x = 0, y = 0, z = 0 },
  }
end

-- MapObject_UpdateReflection.
---@param entry FieldReflections.Entry
---@param object FieldReflections.Object
---@param behaviorAt fun(fieldX: integer, fieldZ: integer, runtimeMap: RuntimeFieldMap?): integer?
local function arrive(entry, object, behaviorAt)
  if not entry.live then
    return
  end
  local footprint = largeFollower(object) and LARGE_FOOTPRINT or SOUTH
  if firstReflective(behaviorAt, entry.fieldX, entry.fieldZ, footprint, object.runtimeMap) == nil then
    entry.live = false
    entry.effect = nil
  end
end

-- ReflectionEffect_CalcPosition (plus the follower's extra drop and draw
-- offset) against the object's current position: the facing vector shifts X
-- and Z and lifts Y, except that the south-facing fishing sprite reflects its
-- Z and a fishing player's follower ignores its lift.
---@param out { x: number, y: number, z: number }
---@param effect FieldReflections.Effect
---@param object FieldReflections.Object
---@param playerFishing boolean
local function place(out, effect, object, playerFishing)
  local status = effect.status
  local offsetZ = object.offsetZ or 0
  if object.fishing and object.facing == "south" then
    offsetZ = FISHING_SOUTH_Z - offsetZ
  end
  local lift = (object.follower and playerFishing) and 0 or object.lift
  out.x = object.x + (object.offsetX or 0)
  -- ReflectionEffect_CalcPosition: when the terrain snap finds no ground the
  -- reflection's Y is pinned to zero (plus the lift term below) instead of
  -- sinking one depth below a missing floor.
  local groundY = object.groundY
  out.y = (groundY ~= nil and groundY - DEPTH_UNITS[status.kind] / MODEL_UNITS_PER_TILE or 0) - lift / 6
  out.z = object.z + offsetZ - NORTH_OFFSET
  if object.follower then
    out.y = out.y - FOLLOWER_DROP
    out.z = out.z - FOLLOWER_DRAW_NORTH
  end
end

---@param effect FieldReflections.Effect
local function ripple(effect)
  local status = effect.status
  status.scaleX = status.scaleX + effect.scaleStep
  if status.scaleX >= SCALE_MAX then
    status.scaleX = SCALE_MAX
    effect.scaleStep = -effect.scaleStep
  elseif status.scaleX <= SCALE_MIN then
    status.scaleX = SCALE_MIN
    effect.scaleStep = -effect.scaleStep
  end
end

-- Runs one fixed tick: every object's step starts and ends since the
-- previous update, then every surviving reflection's effect update. An
-- object absent from `objects` is gone, and so is its reflection.
---@param objects FieldReflections.Object[]
---@param behaviorAt fun(fieldX: integer, fieldZ: integer, runtimeMap: RuntimeFieldMap?): integer? the metatile behavior of a field tile
function FieldReflections:updateFixed(objects, behaviorAt)
  assert(type(objects) == "table" and type(behaviorAt) == "function", "reflections need objects and terrain")
  local seen = self._seen
  for key in pairs(seen) do
    seen[key] = nil
  end
  local playerFishing = false
  for _, object in ipairs(objects) do
    playerFishing = playerFishing or object.fishing == true
  end
  for _, object in ipairs(objects) do
    local key = object.key
    assert(not seen[key], "reflection object observed twice: " .. tostring(key))
    seen[key] = true
    local entry = self._entries[key]
    local frameChanged = entry ~= nil and entry.frameKey ~= object.frameKey
    if entry == nil or entry.spriteId ~= object.spriteId then
      -- Object creation and MapObject_SetSpriteAndInitDraw clear the flag
      -- and run the start effects at the current tile.
      entry = {
        spriteId = object.spriteId,
        frameKey = object.frameKey,
        fieldX = object.fieldX,
        fieldZ = object.fieldZ,
        arriving = object.stepping,
        live = false,
      }
      self._entries[key] = entry
      create(entry, object, behaviorAt)
      frameChanged = false
    else
      if frameChanged then
        -- A seamless map/origin change runs neither the creation nor the
        -- step-end check in the source: the live flag, kind, and ripple
        -- persist across it, and a step landing this tick still owes its
        -- arrival below. Only the interpolation rebase (after placement)
        -- treats the frame change specially.
        entry.frameKey = object.frameKey
      end
      if entry.fieldX ~= object.fieldX or entry.fieldZ ~= object.fieldZ then
        -- An arrival is owed only when a new step departs this tick: a tile
        -- change without a step in flight is a placement, which interrupts
        -- the step without running its step-end check.
        if entry.arriving and object.stepping then
          arrive(entry, object, behaviorAt)
        end
        entry.fieldX, entry.fieldZ = object.fieldX, object.fieldZ
        -- A step start or a placement: only a step owes a later arrival.
        entry.arriving = object.stepping
        create(entry, object, behaviorAt)
      end
    end
    if entry.arriving and not object.stepping then
      entry.arriving = false
      arrive(entry, object, behaviorAt)
    end

    local effect = entry.effect
    if effect ~= nil then
      if effect.fresh then
        effect.fresh = false
        place(effect.current, effect, object, playerFishing)
        effect.previous.x, effect.previous.y, effect.previous.z = effect.current.x, effect.current.y, effect.current.z
      else
        ripple(effect)
        effect.previous.x, effect.previous.y, effect.previous.z = effect.current.x, effect.current.y, effect.current.z
        place(effect.current, effect, object, playerFishing)
      end
      -- The ordinary effect hides while the facing vector lifts the object;
      -- the follower effect only while the object is invisible.
      effect.status.visible = object.visible and (object.follower or object.lift == 0)
      if frameChanged then
        effect.previous.x, effect.previous.y, effect.previous.z = effect.current.x, effect.current.y, effect.current.z
      end
    end
    entry.frameKey = object.frameKey
  end
  for key in pairs(self._entries) do
    if not seen[key] then
      self._entries[key] = nil
    end
  end
end

-- Every live reflection by object key. Borrowed and read-only: the records
-- change with the next update.
---@return table<string, FieldReflections.Status>
function FieldReflections:status()
  local status = self._status
  for key in pairs(status) do
    status[key] = nil
  end
  for key, entry in pairs(self._entries) do
    if entry.effect ~= nil then
      status[key] = entry.effect.status
    end
  end
  return status
end

-- The reflection's world position in tiles, sampled between the last two
-- updates. The object must have a live reflection.
---@param out { x: number, y: number, z: number }
---@param key string
---@param alpha number
---@return { x: number, y: number, z: number }
function FieldReflections:placementInto(out, key, alpha)
  local entry = assert(self._entries[key], "no reflection object " .. tostring(key))
  local effect = assert(entry.effect, "object " .. tostring(key) .. " has no live reflection")
  local previous, current = effect.previous, effect.current
  out.x = previous.x + (current.x - previous.x) * alpha
  out.y = previous.y + (current.y - previous.y) * alpha
  out.z = previous.z + (current.z - previous.z) * alpha
  return out
end

---@param out FieldReflections.Object
---@return FieldReflections.Object
local function reset(out)
  out.follower, out.large, out.lift, out.stepping = false, false, 0, false
  out.offsetX, out.offsetZ, out.facing, out.fishing = nil, nil, nil, nil
  return out
end

-- Allocates one pooled observation record; each observation overwrites its
-- fields before publishing it.
---@return FieldReflections.Object
local function newObject()
  return {
    key = "",
    spriteId = 0,
    fieldX = 0,
    fieldZ = 0,
    stepping = false,
    follower = false,
    large = false,
    x = 0,
    y = 0,
    z = 0,
    lift = 0,
    visible = false,
    groundTerrain = nil,
  }
end

---@param runtimeMap RuntimeFieldMap
---@param x number
---@param z number
---@param currentY number
---@param surfaceId integer?
---@return number? worldY, nil when no terrain covers the sample
local function terrainHeight(runtimeMap, x, z, currentY, surfaceId)
  if runtimeMap.terrain == nil then
    return nil
  end
  local ok, sample = pcall(function()
    return SurfaceResolver.new(runtimeMap.terrain):resolve({
      localX = x + 15.5,
      localZ = z + 15.5,
      currentY = currentY,
      currentSurfaceId = surfaceId,
    })
  end)
  if ok then
    return sample.worldY
  end
  if Errors.is(sample) and sample.code == FieldErrors.TERRAIN_SURFACE_NOT_FOUND then
    return nil
  end
  -- The sample only positions a cosmetic reflection, so an exact tie between
  -- covering surfaces keeps the actor's own height (continuity first) instead
  -- of crashing the field update. Overlapping records of one floor legitimately
  -- share a height; movement resolution stays strict elsewhere.
  if Errors.is(sample) and sample.code == FieldErrors.TERRAIN_SURFACE_AMBIGUOUS then
    return currentY
  end
  error(sample, 0)
end

-- The terrain height under one observed object, resampled only when its
-- terrain or sample inputs changed since the pooled record's last sample:
-- terrain data is immutable per identity, so a still object reuses its
-- previous answer.
---@param out FieldReflections.Object pooled record carrying the previous sample
---@param runtimeMap RuntimeFieldMap
---@param x number
---@param z number
---@param currentY number
---@param surfaceId integer?
---@return number? worldY, nil when no terrain covers the sample
local function groundHeight(out, runtimeMap, x, z, currentY, surfaceId)
  local terrain = runtimeMap.terrain
  if
    out.groundTerrain ~= terrain
    or out.groundX ~= x
    or out.groundZ ~= z
    or out.groundCurrentY ~= currentY
    or out.groundSurfaceId ~= surfaceId
  then
    out.groundTerrain, out.groundX, out.groundZ = terrain, x, z
    out.groundCurrentY, out.groundSurfaceId = currentY, surfaceId
    out.groundSample = terrainHeight(runtimeMap, x, z, currentY, surfaceId)
  end
  return out.groundSample
end

-- The interpolation frame key of one map's coordinate origin, built once
-- per origin.
---@type table<RuntimeFieldMap, { x: number, z: number, key: string }>
local frameKeys = setmetatable({}, { __mode = "k" })

---@param runtimeMap RuntimeFieldMap
---@return string
local function frameKeyOf(runtimeMap)
  local origin = runtimeMap.coordinateOrigin
  local cached = frameKeys[runtimeMap]
  if cached == nil or cached.x ~= origin.x or cached.z ~= origin.z then
    cached = {
      x = origin.x,
      z = origin.z,
      key = string.format("%s:%s:%s", tostring(runtimeMap.mapId), tostring(origin.x), tostring(origin.z)),
    }
    frameKeys[runtimeMap] = cached
  end
  return cached.key
end

-- The player observed as its source map object: a walk or jump moves its
-- source tile to the destination when it starts, a jump's arc lifts its
-- facing vector, and a held pose (the fishing rod) shifts that vector.
---@param out FieldReflections.Object
---@param playerVisual FieldPlayerVisual
---@param player FieldPlayer
---@param fishing boolean
---@param runtimeMap RuntimeFieldMap
---@return FieldReflections.Object
local function observePlayer(out, playerVisual, player, fishing, runtimeMap)
  reset(out)
  out.key = playerVisual.actorId
  out.frameKey = frameKeyOf(runtimeMap)
  out.spriteId = assert(playerVisual.spriteId, "the player visual has no spriteId")
  out.visible = true
  out.offsetX, out.offsetZ = playerVisual:heldOffset()
  out.facing, out.fishing = player.facing, fishing
  out.fieldX, out.fieldZ = player.fieldX, player.fieldZ
  out.x, out.y, out.z = player.worldX, player.worldY, player.worldZ
  local hopLift = player:jumpLift()
  -- The source re-snaps at the object's interpolated position every update,
  -- against the ground-interpolated height (the arc lift rides the facing
  -- vector, not the position the snap reads).
  out.groundY = groundHeight(out, runtimeMap, player.worldX, player.worldZ, player.worldY - hopLift, player.surfaceId)
  local to = player.to
  if to ~= nil and (player.motion == "walking" or player.motion == "jumping") then
    if to.fieldX ~= player.fieldX or to.fieldZ ~= player.fieldZ then
      out.fieldX, out.fieldZ, out.stepping = to.fieldX, to.fieldZ, true
    end
  end
  -- Every arc (a ledge jump, a scripted jump, a hop on or off the water)
  -- lifts the facing vector rather than the ground position.
  out.lift = hopLift
  out.y = player.worldY - out.lift
  return out
end

-- One resident map object: an in-flight walk or jump owns its destination
-- tile from its start, and a jump's arc is its lift.
---@param out FieldReflections.Object
---@param actor FieldActorManager.Actor
---@param follower boolean
---@param runtimeMap RuntimeFieldMap
---@return FieldReflections.Object?
local function observeActor(out, actor, follower, runtimeMap)
  local state = actor:numericState()
  if state.resident == 0 or state.hasWorldPosition == 0 then
    return nil
  end
  reset(out)
  out.key = actor.actorId
  out.runtimeMap = runtimeMap
  out.frameKey = frameKeyOf(runtimeMap)
  out.spriteId = actor.visualId or actor.spriteId
  out.visible = state.visible == 1
  out.follower = follower
  out.large = follower and actor.large == true
  out.fieldX, out.fieldZ = state.fieldX, state.fieldZ
  out.x, out.y, out.z = state.worldX, state.worldY, state.worldZ
  out.offsetX, out.offsetZ = state.presentationOffsetX, state.presentationOffsetZ
  local motion = actor:scriptedMotionState()
  if
    motion ~= nil and (motion.action == "walk" or motion.action == "jump" or motion.action == "trajectory_segment")
  then
    if motion.destFieldX ~= state.fieldX or motion.destFieldZ ~= state.fieldZ then
      out.fieldX, out.fieldZ, out.stepping = motion.destFieldX, motion.destFieldZ, true
    end
    if motion.action ~= "walk" and motion.progressTicks < motion.durationTicks then
      local progress = motion.action == "jump" and motion.progressTicks / motion.durationTicks
        or MovementCalibration.trajectoryProgressAt(motion.progressTicks, motion.durationTicks)
      local ground = motion.startWorldY + (motion.destWorldY - motion.startWorldY) * progress
      out.y, out.lift = ground, state.worldY - ground
    end
  end
  -- Sample against the ground-interpolated height, as the source snap does:
  -- a jumping follower's reflection ground follows the terrain below its
  -- arc, not the lifted height it happens to resolve nearest to.
  out.groundY =
    groundHeight(out, runtimeMap, state.worldX, state.worldZ, out.y, state.hasSurfaceId == 1 and state.surfaceId or nil)
  return out
end

---@class FieldReflections.Field
---@field map RuntimeFieldMap the logical map whose collision names tile behaviors
---@field player FieldPlayer
---@field playerVisual FieldPlayerVisual the player's draw identity, graphic, and held pose offset
---@field playerAvatar FieldPlayerAvatarState the player's displayed avatar visual
---@field actors FieldActorManager

-- Observes the player and every resident object, resolving each object's
-- reflective tiles against the map that owns it.
---@param field FieldReflections.Field
function FieldReflections:updateField(field)
  local objects = self._objects or {}
  self._objects = objects
  local pool = self._objectPool or {}
  self._objectPool = pool
  pool[1] = pool[1] or newObject()
  local playerVisual = assert(field.playerVisual, "reflections need the player visual")
  local avatar = assert(field.playerAvatar, "reflections need the player avatar")
  local map = assert(field.map, "reflections need the logical map")
  objects[1] = observePlayer(
    pool[1],
    playerVisual,
    assert(field.player, "reflections need the player"),
    avatar:visualState() == "fishing",
    map
  )
  local actors = assert(field.actors, "reflections need the actor manager")
  self._observedCount = 1
  self._observedPartnerId = actors:partnerId()
  self._observedMap = map
  local visit = self._visitResident
  if visit == nil then
    local function visitResident(actor, runtimeMap)
      local index = self._observedCount + 1
      local slots = assert(self._objectPool, "reflections own their observation pool")
      local slot = slots[index]
      if slot == nil then
        slot = newObject()
        slots[index] = slot
      end
      local observed = observeActor(slot, actor, actor.actorId == self._observedPartnerId, runtimeMap)
      if observed ~= nil then
        self._observedCount = index
        self._objects[index] = observed
      end
    end
    visit = visitResident
    self._visitResident = visit
  end
  actors:forEachResidentActor(visit)
  local count = self._observedCount
  for index = #objects, count + 1, -1 do
    objects[index] = nil
  end
  objects[1].runtimeMap = map
  local behaviorAt = self._behaviorAt
  if behaviorAt == nil then
    local function behaviorLookup(fieldX, fieldZ, runtimeMap)
      local owner = runtimeMap or self._observedMap
      local collision = owner.collision
      local origin = assert(owner.coordinateOrigin, "reflection map origin is required")
      local localX, localZ = fieldX - origin.x, fieldZ - origin.z
      if collision == nil or not collision:containsLocal(localX, localZ) then
        return nil
      end
      return collision:getLocal(localX, localZ).behavior
    end
    behaviorAt = behaviorLookup
    self._behaviorAt = behaviorAt
  end
  self:updateFixed(objects, behaviorAt)
end

-- Forgets every object, as a new map's objects are created afresh.
function FieldReflections:clear()
  for key in pairs(self._entries) do
    self._entries[key] = nil
  end
end

return FieldReflections
