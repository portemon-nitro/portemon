-- Readiness and paths for the derived field-actor cache. Actor visuals are one
-- of the three independently rebuildable derived classes (map geometry, actor
-- visuals, messages/font): changing the actor compiler must not disturb the
-- raw ROM dump or any compiled map. A sprite is ready only when the completion
-- marker matches exactly and every visual definition and atlas it indexes is
-- present, so a partial build never reads as complete. The build pipeline
-- never invalidates the live actor roots: any change to the ROM, compiler, or
-- manifest changes the marker and the staged writer rebuilds the class. Paths
-- are cache-relative; all IO goes through a CacheFs.

---@class FieldActorCache
local FieldActorCache = {}

---@class FieldActorCache.Index
---@field schema string
---@field spriteIds integer[]
---@field runtime { avatars: table[], variableSprites: table<string, integer>, apricorn: FieldActorCache.ApricornIdentity }

---@class FieldActorCache.ApricornIdentity
---@field depletedTreeSpriteId integer
---@field treeSpriteIdByKey table<string, integer>
---@field fruitSpriteIdByKey table<string, integer>

---@class FieldActorCache.Polygon
---@field cullMode string
---@field polygonMode string
---@field polygonId integer
---@field translucentDepthWrite boolean
---@field depthEqual boolean
---@field polygonAlpha integer
---@field lightMask integer
---@field fogEnabled boolean

---@class FieldActorCache.Geometry
---@field vertices table[]
---@field indices integer[]
---@field anchorTiles { x: number, y: number, z: number }
---@field bounds { width: number, height: number, depth: number }
---@field center number[]?

---@class FieldActorCache.AtlasGeometry : FieldActorCache.Geometry
---@field baseTransform number[]

---@class FieldActorCache.StaticPart
---@field textured boolean
---@field alphaClass string
---@field polygon FieldActorCache.Polygon
---@field geometry FieldActorCache.Geometry

---@class FieldActorCache.ReflectionGeometry
---@field vertices table[]
---@field indices integer[]
---@field baseTransform number[]
---@field bounds { width: number, height: number, depth: number }
---@field center number[]

-- A map-object reflection: the visual's own frames drawn on this billboard
-- geometry, which hangs below the reflection's origin. Present exactly when
-- the visual casts reflections.
---@class FieldActorCache.Reflection
---@field alphaClass string
---@field polygon FieldActorCache.Polygon
---@field geometry FieldActorCache.ReflectionGeometry

---@class FieldActorCache.AtlasRender
---@field kind "atlas"
---@field image string
---@field frameWidth integer
---@field frameHeight integer
---@field frameCount integer
---@field alphaClass string
---@field polygon FieldActorCache.Polygon
---@field geometry FieldActorCache.AtlasGeometry
---@field reflection FieldActorCache.Reflection?

---@class FieldActorCache.StaticRender
---@field kind "staticModel"
---@field image string
---@field frameWidth integer
---@field frameHeight integer
---@field frameCount integer
---@field parts FieldActorCache.StaticPart[]

---@alias FieldActorCache.Render FieldActorCache.AtlasRender|FieldActorCache.StaticRender

---@class FieldActorCache.PoseSegment
---@field frameIndex integer
---@field ticks integer
---@field displayOffsetY number?

---@class FieldActorCache.Pose
---@field frames FieldActorCache.PoseSegment[]
---@field loop boolean
---@field durationTicks integer

---@class FieldActorCache.Gesture
---@field pose FieldActorCache.Pose
---@field displayOffset { x: number, y: number, z: number }

---@class FieldActorCache.Visual
---@field schema string
---@field spriteId integer
---@field render FieldActorCache.Render
---@field directions table<string, { idle: FieldActorCache.Pose, walk: FieldActorCache.Pose?, run: FieldActorCache.Pose?, shiny_idle: FieldActorCache.Pose? }>
---@field idlePresentation { mode: "static"|"animated", cadence: integer, freeRunning: boolean?, facingOffsets: table<string, { x: number, z: number }>? } animated mon idles also shift their drawn position per facing, in tiles
---@field gestures table<string, FieldActorCache.Gesture>

local Validate = require("libs.assets.src.Validate")
local Contract = require("libs.assets.src.DerivedAssetContract")
local PolygonState = require("libs.assets.src.model.PolygonState")

FieldActorCache.FORMAT = Contract.fieldActors.cacheFormat
FieldActorCache.SCHEMA = Contract.fieldActors.schema
FieldActorCache.INDEX_SCHEMA = Contract.fieldActors.indexSchema

local DATA_DIR = "data/generated/field/actors"
local ASSET_DIR = "assets/generated/field/actors"

function FieldActorCache.dir()
  return DATA_DIR
end
function FieldActorCache.assetDir()
  return ASSET_DIR
end
function FieldActorCache.indexPath()
  return DATA_DIR .. "/index.lua"
end
function FieldActorCache.provenancePath()
  return DATA_DIR .. "/provenance.lua"
end
function FieldActorCache.markerPath()
  return DATA_DIR .. "/complete"
end

function FieldActorCache.visualPath(spriteId)
  return string.format("%s/visuals/%04d.lua", DATA_DIR, spriteId)
end

function FieldActorCache.atlasPath(spriteId)
  return string.format("%s/%04d.g4im", ASSET_DIR, spriteId)
end

function FieldActorCache.marker(romSha1, depHash)
  return string.format("%s:%s:%s", FieldActorCache.FORMAT, romSha1, depHash)
end

local function isFiniteNumber(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local VALID_ALPHA_CLASSES = {
  opaque = true,
  cutout = true,
  translucent = true,
  wireframe = true,
  mixed = true,
}

local VALID_BILLBOARD_ALPHA_CLASSES = {
  opaque = true,
  cutout = true,
}

local REQUIRED_DIRECTIONS = { north = true, south = true, west = true, east = true }

-- The exact semantic avatar visual vocabulary the runtime may select. Kept as
-- source-independent names here; the producer reference owns the
-- source-to-sprite mapping and this validator never interprets it.
local AVATAR_STATE_KEYS = {
  "walking",
  "cycling",
  "surfing",
  "rocket",
  "watering",
  "fishing",
  "poketch",
  "saving",
  "heal",
  "ladder",
  "rocket_heal",
  "pokeathlon",
  "apricorn_shake",
  "rocket_saving",
}

local AVATAR_STATE_SET = {}
for _, name in ipairs(AVATAR_STATE_KEYS) do
  AVATAR_STATE_SET[name] = true
end

local APRICORN_KEYS = {
  "RED_APRICORN",
  "YLW_APRICORN",
  "BLU_APRICORN",
  "GRN_APRICORN",
  "PNK_APRICORN",
  "WHT_APRICORN",
  "BLK_APRICORN",
}
local APRICORN_KEY_SET = {}
for _, apricornKey in ipairs(APRICORN_KEYS) do
  APRICORN_KEY_SET[apricornKey] = true
end

local VALID_GESTURES = {
  apricorn_tree_expel = true,
  apricorn_tree_wiggle = true,
  nurse_bow = true,
  give = true,
  receive = true,
  legend_flap = true,
}

local function isValidPolygon(record)
  local ok, _ = pcall(PolygonState.validate, record, "field actor")
  return ok
end

local function isFiniteVector3(value)
  return type(value) == "table" and isFiniteNumber(value.x) and isFiniteNumber(value.y) and isFiniteNumber(value.z)
end

local function isValidBounds(value)
  return type(value) == "table"
    and isFiniteNumber(value.width)
    and isFiniteNumber(value.height)
    and isFiniteNumber(value.depth)
    and value.width >= 0
    and value.height >= 0
    and value.depth >= 0
end

local function isValidCenter(value)
  if value == nil then
    return true
  end
  if not Validate.isArray(value) or #value ~= 3 then
    return false
  end
  for i = 1, 3 do
    if not isFiniteNumber(value[i]) then
      return false
    end
  end
  return true
end

local function isValidVertex(vertex)
  if type(vertex) ~= "table" then
    return false
  end
  if not isFiniteNumber(vertex.x) or not isFiniteNumber(vertex.y) or not isFiniteNumber(vertex.z) then
    return false
  end
  if not isFiniteNumber(vertex.u) or not isFiniteNumber(vertex.v) then
    return false
  end
  if not isFiniteNumber(vertex.nx) or not isFiniteNumber(vertex.ny) or not isFiniteNumber(vertex.nz) then
    return false
  end
  for _, channel in ipairs({ "r", "g", "b" }) do
    local v = vertex[channel]
    if type(v) ~= "number" or v % 1 ~= 0 or v < 0 or v > 255 then
      return false
    end
  end
  if vertex.a ~= nil then
    if type(vertex.a) ~= "number" or vertex.a % 1 ~= 0 or vertex.a < 0 or vertex.a > 255 then
      return false
    end
  end
  if
    type(vertex.colorSource) ~= "number"
    or vertex.colorSource % 1 ~= 0
    or vertex.colorSource < 0
    or vertex.colorSource > 2
  then
    return false
  end
  return true
end

local function isCompatibleAlphaClass(alphaClass, polygon, textured)
  -- Mirrors the provable subset of AlphaClassifier semantics that can be
  -- validated from the serialized cache fields alone. The full texture-aware
  -- classification (opaque/cutout/translucent/mixed) is not reproducible
  -- here without alphaUsage, so only impossible combinations are rejected.
  local alpha = polygon.polygonAlpha
  local mode = polygon.polygonMode
  if alpha == 0 then
    return alphaClass == "wireframe"
  end
  if alpha < 31 then
    return alphaClass == "translucent"
  end
  if mode == "decal" then
    return alphaClass == "opaque"
  end
  if not textured then
    return alphaClass == "opaque"
  end
  return alphaClass ~= "wireframe"
end

-- Vertices, triangle indices, bounds, and the optional model-space center
-- every actor mesh carries.
local function isValidMesh(geometry)
  if type(geometry) ~= "table" then
    return false
  end
  if not Validate.isArray(geometry.vertices) or #geometry.vertices == 0 then
    return false
  end
  for _, vertex in ipairs(geometry.vertices) do
    if not isValidVertex(vertex) then
      return false
    end
  end
  if not Validate.isArray(geometry.indices) or #geometry.indices == 0 then
    return false
  end
  if #geometry.indices % 3 ~= 0 then
    return false
  end
  local vertexCount = #geometry.vertices
  for _, index in ipairs(geometry.indices) do
    if type(index) ~= "number" or index % 1 ~= 0 or index < 0 or index >= vertexCount then
      return false
    end
  end
  return isValidBounds(geometry.bounds) and isValidCenter(geometry.center)
end

local function isValidBaseTransform(baseTransform)
  if not Validate.isArray(baseTransform) or #baseTransform ~= 16 then
    return false
  end
  for i = 1, 16 do
    if not isFiniteNumber(baseTransform[i]) then
      return false
    end
  end
  return true
end

-- The classifier verdict a textured billboard must carry, reproduced from
-- the persisted atlas alpha usage: the producer classifies with exactly
-- these facts, so a swapped opaque/cutout verdict is malformed data. An
-- absent usage record falls back to the impossible-combinations subset.
local function billboardAlphaMatches(alphaClass, polygon, alphaUsage)
  if type(alphaUsage) ~= "table" then
    return isCompatibleAlphaClass(alphaClass, polygon, true)
  end
  local expected
  if polygon.polygonAlpha == 0 then
    expected = "wireframe"
  elseif polygon.polygonAlpha < 31 then
    expected = "translucent"
  elseif polygon.polygonMode == "decal" then
    expected = "opaque"
  elseif alphaUsage.hasPartial then
    expected = alphaUsage.hasOpaque and "mixed" or "translucent"
  elseif alphaUsage.hasZero then
    expected = "cutout"
  else
    expected = "opaque"
  end
  return alphaClass == expected
end

local REFLECTION_EPSILON = 1e-4

local function nearValue(a, b)
  return math.abs(a - b) <= REFLECTION_EPSILON
end

-- The reflection member's shape the producer guarantees and the runtime
-- draws from directly: one X-symmetric quad hanging below its origin with
-- full-span UVs, bounds and center agreeing with the vertex extents, and a
-- billboard base transform whose basis columns all carry scale.
local function isValidReflectionGeometry(geometry)
  if not isValidMesh(geometry) or not isValidBaseTransform(geometry.baseTransform) then
    return false
  end
  if #geometry.vertices ~= 4 or #geometry.indices ~= 6 or geometry.center == nil then
    return false
  end
  local minX, maxX, minY, maxY, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge, math.huge, -math.huge
  local minU, maxU, minV, maxV = math.huge, -math.huge, math.huge, -math.huge
  for _, vertex in ipairs(geometry.vertices) do
    minX, maxX = math.min(minX, vertex.x), math.max(maxX, vertex.x)
    minY, maxY = math.min(minY, vertex.y), math.max(maxY, vertex.y)
    minZ, maxZ = math.min(minZ, vertex.z), math.max(maxZ, vertex.z)
    minU, maxU = math.min(minU, vertex.u), math.max(maxU, vertex.u)
    minV, maxV = math.min(minV, vertex.v), math.max(maxV, vertex.v)
  end
  if
    not (
      nearValue(minX, -maxX)
      and maxX > REFLECTION_EPSILON
      and nearValue(maxY, 0)
      and minY < -REFLECTION_EPSILON
      and nearValue(minZ, 0)
    )
  then
    return false
  end
  if not (nearValue(minU, 0) and nearValue(maxU, 1) and nearValue(minV, 0) and nearValue(maxV, 1)) then
    return false
  end
  local bounds, center = geometry.bounds, geometry.center
  if
    not (
      nearValue(bounds.width, maxX - minX)
      and nearValue(bounds.height, maxY - minY)
      and nearValue(bounds.depth, maxZ - minZ)
    )
  then
    return false
  end
  return nearValue(center[1], (minX + maxX) / 2)
    and nearValue(center[2], (minY + maxY) / 2)
    and nearValue(center[3], (minZ + maxZ) / 2)
    and geometry.baseTransform[1] ^ 2 + geometry.baseTransform[2] ^ 2 + geometry.baseTransform[3] ^ 2 > 0
    and geometry.baseTransform[5] ^ 2 + geometry.baseTransform[6] ^ 2 + geometry.baseTransform[7] ^ 2 > 0
    and geometry.baseTransform[9] ^ 2 + geometry.baseTransform[10] ^ 2 + geometry.baseTransform[11] ^ 2 > 0
end

local function isValidGeometry(geometry, isAtlas)
  if not isValidMesh(geometry) or not isFiniteVector3(geometry.anchorTiles) then
    return false
  end
  return not isAtlas or isValidBaseTransform(geometry.baseTransform)
end

local function isValidReflection(reflection, alphaUsage)
  if type(reflection) ~= "table" then
    return false
  end
  if not VALID_BILLBOARD_ALPHA_CLASSES[reflection.alphaClass] or not isValidPolygon(reflection.polygon) then
    return false
  end
  if not billboardAlphaMatches(reflection.alphaClass, reflection.polygon, alphaUsage) then
    return false
  end
  return isValidReflectionGeometry(reflection.geometry)
end

local function isValidRender(render, spriteId)
  if type(render) ~= "table" then
    return false
  end
  if render.image ~= FieldActorCache.atlasPath(spriteId) then
    return false
  end
  if not Validate.isNonNegativeInteger(render.frameWidth) or render.frameWidth == 0 then
    return false
  end
  if not Validate.isNonNegativeInteger(render.frameHeight) or render.frameHeight == 0 then
    return false
  end
  if not Validate.isNonNegativeInteger(render.frameCount) or render.frameCount == 0 then
    return false
  end
  if render.kind == "atlas" then
    if not VALID_BILLBOARD_ALPHA_CLASSES[render.alphaClass] then
      return false
    end
    if not isValidPolygon(render.polygon) then
      return false
    end
    if not billboardAlphaMatches(render.alphaClass, render.polygon, render.alphaUsage) then
      return false
    end
    if not isValidGeometry(render.geometry, true) then
      return false
    end
    if render.reflection ~= nil and not isValidReflection(render.reflection, render.alphaUsage) then
      return false
    end
  elseif render.kind == "staticModel" then
    if render.reflection ~= nil then
      return false
    end
    if render.frameCount ~= 1 then
      return false
    end
    if not Validate.isArray(render.parts) or #render.parts == 0 then
      return false
    end
    for _, part in ipairs(render.parts) do
      if type(part) ~= "table" then
        return false
      end
      if type(part.textured) ~= "boolean" then
        return false
      end
      if not VALID_ALPHA_CLASSES[part.alphaClass] then
        return false
      end
      if not isValidPolygon(part.polygon) then
        return false
      end
      if not isCompatibleAlphaClass(part.alphaClass, part.polygon, part.textured) then
        return false
      end
      if not isValidGeometry(part.geometry, false) then
        return false
      end
    end
  else
    return false
  end
  return true
end

local function isValidPose(pose, frameCount, requireDisplayOffsetY)
  if type(pose) ~= "table" then
    return false
  end
  if type(pose.loop) ~= "boolean" then
    return false
  end
  if not Validate.isNonNegativeInteger(pose.durationTicks) or pose.durationTicks == 0 then
    return false
  end
  if not Validate.isArray(pose.frames) or #pose.frames == 0 then
    return false
  end
  local tickTotal = 0
  for _, segment in ipairs(pose.frames) do
    if type(segment) ~= "table" then
      return false
    end
    if
      not Validate.isNonNegativeInteger(segment.frameIndex)
      or segment.frameIndex == 0
      or segment.frameIndex > frameCount
    then
      return false
    end
    if not Validate.isNonNegativeInteger(segment.ticks) or segment.ticks == 0 then
      return false
    end
    if requireDisplayOffsetY and not isFiniteNumber(segment.displayOffsetY) then
      return false
    end
    tickTotal = tickTotal + segment.ticks
  end
  if tickTotal ~= pose.durationTicks then
    return false
  end
  return true
end

local FACING_DIRECTIONS = { "north", "south", "west", "east" }

local function isValidFacingOffsets(offsets)
  if type(offsets) ~= "table" then
    return false
  end
  local count = 0
  for _ in pairs(offsets) do
    count = count + 1
  end
  if count ~= #FACING_DIRECTIONS then
    return false
  end
  for _, direction in ipairs(FACING_DIRECTIONS) do
    local offset = offsets[direction]
    if type(offset) ~= "table" or type(offset.x) ~= "number" or type(offset.z) ~= "number" then
      return false
    end
  end
  return true
end

function FieldActorCache.isValidVisual(visual, spriteId)
  if type(visual) ~= "table" or visual.schema ~= FieldActorCache.SCHEMA then
    return false
  end
  if spriteId ~= nil and visual.spriteId ~= spriteId then
    return false
  end
  local idlePresentation = visual.idlePresentation
  if type(idlePresentation) ~= "table" then
    return false
  end
  if idlePresentation.mode ~= "static" and idlePresentation.mode ~= "animated" then
    return false
  end
  if
    type(idlePresentation.cadence) ~= "number"
    or idlePresentation.cadence % 1 ~= 0
    or (idlePresentation.mode == "static" and idlePresentation.cadence ~= 0)
    or (idlePresentation.mode == "animated" and idlePresentation.cadence ~= 1)
  then
    return false
  end
  if
    idlePresentation.freeRunning ~= nil
    and (idlePresentation.freeRunning ~= true or idlePresentation.mode ~= "animated")
  then
    return false
  end
  local facingOffsets = idlePresentation.facingOffsets
  if idlePresentation.mode == "static" then
    if facingOffsets ~= nil then
      return false
    end
  elseif not isValidFacingOffsets(facingOffsets) then
    return false
  end
  local render = visual.render
  if not isValidRender(render, visual.spriteId) then
    return false
  end
  if type(visual.directions) ~= "table" then
    return false
  end
  local count = 0
  for key in pairs(visual.directions) do
    if not REQUIRED_DIRECTIONS[key] then
      return false
    end
    count = count + 1
  end
  if count ~= 4 then
    return false
  end
  for direction in pairs(REQUIRED_DIRECTIONS) do
    local set = visual.directions[direction]
    if type(set) ~= "table" then
      return false
    end
    if not isValidPose(set.idle, render.frameCount, true) then
      return false
    end
    if set.walk ~= nil and not isValidPose(set.walk, render.frameCount, false) then
      return false
    end
    if set.run ~= nil and not isValidPose(set.run, render.frameCount, false) then
      return false
    end
    -- The alternate standing pose a saved shiny subject stands in is
    -- validated like every other pose when present; visuals without it
    -- stay valid for their ordinary consumers.
    if set.shiny_idle ~= nil and not isValidPose(set.shiny_idle, render.frameCount, true) then
      return false
    end
  end
  if type(visual.gestures) ~= "table" then
    return false
  end
  if render.kind == "staticModel" and next(visual.gestures) ~= nil then
    return false
  end
  for name, record in pairs(visual.gestures) do
    if not VALID_GESTURES[name] then
      return false
    end
    if type(record) ~= "table" then
      return false
    end
    if type(record.pose) ~= "table" or type(record.displayOffset) ~= "table" then
      return false
    end
    if not isValidPose(record.pose, render.frameCount, false) then
      return false
    end
    local offset = record.displayOffset
    if not isFiniteNumber(offset.x) or not isFiniteNumber(offset.y) or not isFiniteNumber(offset.z) then
      return false
    end
  end
  return true
end

-- True only if every playable gender carries exactly the complete semantic
-- state map and every state sprite is one of the compiled index sprites. A
-- missing state, an unknown state, a non-integer sprite, a missing or
-- duplicate gender, or a state pointing outside the compiled set is stale or
-- malformed generated data, never a runtime fallback.
local function isValidAvatarCapability(avatar, indexedSprites)
  if type(avatar) ~= "table" then
    return false
  end
  local keyCount = 0
  for _ in pairs(avatar) do
    keyCount = keyCount + 1
  end
  if keyCount ~= 3 then
    return false
  end
  if type(avatar.id) ~= "string" or avatar.id == "" then
    return false
  end
  if avatar.gender ~= 0 and avatar.gender ~= 1 then
    return false
  end
  if type(avatar.states) ~= "table" then
    return false
  end
  local stateCount = 0
  for state, spriteId in pairs(avatar.states) do
    if AVATAR_STATE_SET[state] ~= true then
      return false
    end
    if not Validate.isNonNegativeInteger(spriteId) then
      return false
    end
    if indexedSprites[spriteId] ~= true then
      return false
    end
    stateCount = stateCount + 1
  end
  return stateCount == #AVATAR_STATE_KEYS
end

local function isValidApricornSpriteMap(spritesByKey, indexedSprites)
  if type(spritesByKey) ~= "table" then
    return false
  end
  local keyCount = 0
  for apricornKey, spriteId in pairs(spritesByKey) do
    if
      APRICORN_KEY_SET[apricornKey] ~= true
      or not Validate.isNonNegativeInteger(spriteId)
      or indexedSprites[spriteId] ~= true
    then
      return false
    end
    keyCount = keyCount + 1
  end
  return keyCount == #APRICORN_KEYS
end

local function isValidApricornRuntime(apricorn, indexedSprites)
  if type(apricorn) ~= "table" then
    return false
  end
  local keyCount = 0
  for _ in pairs(apricorn) do
    keyCount = keyCount + 1
  end
  return keyCount == 3
    and Validate.isNonNegativeInteger(apricorn.depletedTreeSpriteId)
    and indexedSprites[apricorn.depletedTreeSpriteId] == true
    and isValidApricornSpriteMap(apricorn.treeSpriteIdByKey, indexedSprites)
    and isValidApricornSpriteMap(apricorn.fruitSpriteIdByKey, indexedSprites)
end

local function hasApricornTreeGestures(visual)
  if type(visual) ~= "table" or type(visual.gestures) ~= "table" then
    return false
  end
  return type(visual.gestures.apricorn_tree_wiggle) == "table" and type(visual.gestures.apricorn_tree_expel) == "table"
end

-- True only if the marker is exact, the index loads with the expected schema,
-- spriteIds is the required array of sprite ids, the runtime configuration
-- block (avatars, variable-sprite policy, and source Apricorn identities) is
-- present, and every indexed
-- sprite's visual definition (with the expected schema, matching identity, and
-- required normalized idle profile) and atlas is present.
function FieldActorCache.isReady(cacheFs, expectedMarker)
  if cacheFs:read(FieldActorCache.markerPath()) ~= expectedMarker then
    return false
  end
  local index = cacheFs:loadLua(FieldActorCache.indexPath()) ---@type table?
  if type(index) ~= "table" or index.schema ~= FieldActorCache.INDEX_SCHEMA then
    return false
  end
  if not Validate.isArray(index.spriteIds) then
    return false
  end
  if
    type(index.runtime) ~= "table"
    or not Validate.isArray(index.runtime.avatars)
    or type(index.runtime.variableSprites) ~= "table"
  then
    return false
  end
  local indexedSprites = {}
  for _, spriteId in ipairs(index.spriteIds) do
    indexedSprites[spriteId] = true
  end
  local apricorn = index.runtime.apricorn
  if not isValidApricornRuntime(apricorn, indexedSprites) then
    return false
  end
  if #index.runtime.avatars ~= 2 then
    return false
  end
  local genders = {}
  for _, avatar in ipairs(index.runtime.avatars) do
    if not isValidAvatarCapability(avatar, indexedSprites) then
      return false
    end
    if genders[avatar.gender] == true then
      return false
    end
    genders[avatar.gender] = true
  end
  if genders[0] ~= true or genders[1] ~= true then
    return false
  end
  local depletedTreeVisual
  for _, spriteId in ipairs(index.spriteIds) do
    if not Validate.isNonNegativeInteger(spriteId) then
      return false
    end
    local visual = cacheFs:loadLua(FieldActorCache.visualPath(spriteId)) ---@type table?
    if not FieldActorCache.isValidVisual(visual, spriteId) then
      return false
    end
    if not cacheFs:exists(FieldActorCache.atlasPath(spriteId), "file") then
      return false
    end
    if spriteId == apricorn.depletedTreeSpriteId then
      depletedTreeVisual = visual
    end
  end
  return hasApricornTreeGestures(depletedTreeVisual)
end

function FieldActorCache.loadIndex(cacheFs)
  return cacheFs:loadLua(FieldActorCache.indexPath())
end

return FieldActorCache
