-- Deterministic geometry-only picking for presented-frame tap navigation: a
-- host pointer position becomes a stable terrain or actor target using the
-- last successfully presented normal frame. Pure domain module: no host or
-- simulation state, no map import, no mutation. The caller (FieldState)
-- supplies the copied frame facts and resident-only read queries; the
-- session classifies the returned target into walk/interaction goals.
--
-- Coordinate basis: the ray unprojects through the inverse of the submitted
-- world projection times view (P*V), matching the world MRT vertex path in
-- libs/nds/src/love/shaders/map.glsl, which negates clip Y for the
-- Y-inverted host canvas. A host point (u right, uy down) in the world
-- viewport therefore corresponds to raw clip (u*2-1, 1-uy*2, z). The
-- permission-local BDHC basis comes from FieldGrid, never from duplicated
-- origin literals; the caller's local/global tile closures own the
-- FieldCoordinates conversion on the live map.

local FieldGrid = require("libs.hgss.src.world.FieldGrid")
local Matrix4 = require("libs.math.src.Matrix4")

local FieldPicker = {}

---@class FieldPickerMarker
---@field x number world-space x
---@field y number world-space y
---@field z number world-space z
---@field fieldX integer? stable global tile x when available
---@field fieldZ integer? stable global tile z when available
---@field originY number? physical frame Y origin when sampled
---@field feedback "interaction"|"entrance"|"ordinary"? accepted-route feedback tag for the gesture owner

---@class FieldPickerActorTile
---@field fieldX integer live global tile x
---@field fieldZ integer live global tile z
---@field worldY number? committed height when the actor state carries one
---@field surfaceId integer? composite surface identity when the actor state carries one

---@class FieldPickerWorld
---@field terrain TerrainSurface resident terrain surface
---@field toField fun(localX: number, localZ: number): number, number permission-local tile to global tile
---@field toLocal fun(globalX: number, globalZ: number): number, number global tile to permission-local tile
---@field isUncovered? fun(globalX: number, globalZ: number): boolean resident plateless-tile confirmation
---@field committedWorldY number the player's committed height for the flat fallback
---@field actorTile fun(actorId: string): FieldPickerActorTile? live tile of a presented actor
---@field ownActorId string? the player's own sprite identity, never an interaction target
---@field originY number? current resident physical frame Y origin

---@class FieldPickerTarget
---@field kind "tile"|"actor"|"uncovered"
---@field fieldX integer global tile x
---@field fieldZ integer global tile z
---@field actorId string? presented actor identity for actor targets
---@field surfaceId integer? composite surface identity for tile and actor targets
---@field cellKey string? source cell identity for tile targets
---@field sourceSurfaceId integer? source plate identity for tile targets
---@field worldY number? surface sample height when the plate carries one
---@field marker FieldPickerMarker? neutral destination marker triple
---@field assistance FieldNavigationAssistance? touch-selected semantic identity carried with an assisted request

---@class FieldPickerTerrainHit
---@field plate table<string, unknown> canonical terrain plate at the hit
---@field s number ray parameter in [0, 1]
---@field x number permission-local hit x
---@field z number permission-local hit z

-- Camera-forward tolerance (tiles) for sprite-vs-terrain depth: an actor's
-- billboard centre floats above its ground tile, so its view distance reads
-- nearer than the terrain it stands on. Approximate occlusion only; a sprite
-- clearly behind the front terrain hit never wins.
FieldPicker.DEPTH_TOLERANCE_TILES = 2

local PARALLEL_EPSILON = 1e-9
local TIE_EPSILON = 1e-9
local PLANE_EPSILON = 1e-9

local function finiteNumber(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function finiteVector(values, count)
  if type(values) ~= "table" then
    return false
  end
  for index = 1, count do
    if not finiteNumber(values[index]) then
      return false
    end
  end
  return true
end

-- Shape-validates one frame-facts record: copied 16-component matrices and a
-- positive finite host-logical viewport. Staleness (map/revision/owner) is
-- the gesture owner's job; the picker only rejects what it cannot unproject.
---@param facts table<string, unknown>?
---@return boolean
local function validFacts(facts)
  if type(facts) ~= "table" then
    return false
  end
  if not finiteVector(facts.view, 16) or not finiteVector(facts.projection, 16) then
    return false
  end
  local viewport = facts.worldViewport
  if type(viewport) ~= "table" then
    return false
  end
  return finiteNumber(viewport.x)
    and finiteNumber(viewport.y)
    and finiteNumber(viewport.width)
    and viewport.width > 0
    and finiteNumber(viewport.height)
    and viewport.height > 0
end

local function validPlate(plate)
  if type(plate) ~= "table" or type(plate.normal) ~= "table" then
    return false
  end
  local normal = plate.normal
  return finiteNumber(normal.x)
    and finiteNumber(normal.y)
    and finiteNumber(normal.z)
    and finiteNumber(plate.distance)
    and finiteNumber(plate.minX)
    and finiteNumber(plate.maxX)
    and finiteNumber(plate.minZ)
    and finiteNumber(plate.maxZ)
end

local function samePlane(left, right)
  return math.abs(left.normal.x - right.normal.x) <= PLANE_EPSILON
    and math.abs(left.normal.y - right.normal.y) <= PLANE_EPSILON
    and math.abs(left.normal.z - right.normal.z) <= PLANE_EPSILON
    and math.abs(left.distance - right.distance) <= PLANE_EPSILON
end

-- Normalized viewport coordinates of one host point, or nil when the point
-- falls outside the presented world viewport.
---@param facts table<string, unknown> copied frame facts
---@param hostX number host-logical pointer x
---@param hostY number host-logical pointer y
---@return number?, number?
local function viewportUV(facts, hostX, hostY)
  local viewport = facts.worldViewport
  local u = (hostX - viewport.x) / viewport.width
  local uy = (hostY - viewport.y) / viewport.height
  if u < 0 or u > 1 or uy < 0 or uy > 1 then
    return nil, nil
  end
  return u, uy
end

---@class FieldPickerPreparedFacts prepared per-frame projection state shared by the exact pick and bounded probes
---@field facts table<string, unknown> copied frame facts
---@field inverted Matrix4.Values inverse view-projection matrix

-- Prepared per-frame projection state shared by the exact pick and the
-- bounded nearby probes: one matrix inverse per gesture, never per probe.
---@param facts table<string, unknown> copied frame facts
---@return FieldPickerPreparedFacts? prepared state, nil when the frame cannot unproject
local function prepareFacts(facts)
  if type(facts) ~= "table" or not validFacts(facts) then
    return nil
  end
  local inverted = Matrix4.inverse(Matrix4.multiply(facts.projection, facts.view))
  if inverted == nil then
    return nil
  end
  return { facts = facts, inverted = inverted }
end

-- View-space forward distance of one world point through the frame's view
-- matrix (positive when in front of the camera).
local function viewDepth(view, point)
  return -(view[3] * point.x + view[7] * point.y + view[11] * point.z + view[15])
end

---@param terrain TerrainSurface resident TerrainSurface
---@param origin { x: number, y: number, z: number } world-space ray origin
---@param direction { x: number, y: number, z: number } world-space ray direction
---@return FieldPickerTerrainHit? hit with the canonical plate and permission-local point
local function nearestTerrainHit(terrain, origin, direction)
  local originLocalX, originLocalZ = FieldGrid.worldToLocal(origin.x, origin.z)
  if not finiteNumber(originLocalX) or not finiteNumber(originLocalZ) then
    return nil
  end
  local hits = {}
  for _, plate in ipairs(terrain.plates) do
    if plate.walkable ~= false and validPlate(plate) then
      local normal = plate.normal
      local denom = normal.x * direction.x + normal.y * direction.y + normal.z * direction.z
      if math.abs(denom) >= PARALLEL_EPSILON then
        -- The BDHC plane equation lives in the permission-local frame for
        -- X/Z; render-space Y passes through unoffset, so the world ray
        -- origin's Y enters directly while X/Z convert once above. The
        -- direction is translation-invariant in all three axes.
        local originLocalY = origin.y
        local s = (plate.distance - (normal.x * originLocalX + normal.y * originLocalY + normal.z * originLocalZ))
          / denom
        if s ~= nil and s == s and s >= 0 and s <= 1 then
          local hitX = originLocalX + direction.x * s
          local hitZ = originLocalZ + direction.z * s
          if terrain:contains(plate.id, hitX, hitZ) then
            hits[#hits + 1] = { plate = plate, s = s, x = hitX, z = hitZ }
          end
        end
      end
    end
  end
  if #hits == 0 then
    return nil
  end
  table.sort(hits, function(left, right)
    if left.s ~= right.s then
      return left.s < right.s
    end
    return left.plate.id < right.plate.id
  end)
  local best = hits[1]
  -- An exact tie on distinct planes is ambiguous geometry (refuse to choose);
  -- a tie on one plane resolves through the surface's duplicate policy.
  for index = 2, #hits do
    local other = hits[index]
    if other.s - best.s > TIE_EPSILON then
      break
    end
    if not samePlane(best.plate, other.plate) then
      return nil
    end
  end
  -- Canonical identity follows the surface's own duplicate/cell policy at
  -- the hit point: the first covering record on the hit plane wins.
  local canonical = best.plate
  for _, candidate in ipairs(terrain:candidatesAt(best.x, best.z)) do
    if samePlane(candidate, best.plate) then
      canonical = candidate
      break
    end
  end
  return { plate = canonical, s = best.s, x = best.x, z = best.z }
end

-- Converts one permission-local point to a stable global tile target. The
-- global conversion may raise for out-of-coverage cells; that reads as no
-- coverage (no target), never as a fabricated tile.
---@param world FieldPickerWorld resident read queries
---@param terrain TerrainSurface resident terrain surface
---@param plate table<string, unknown> canonical terrain plate at the hit
---@param localX number permission-local hit x
---@param localZ number permission-local hit z
---@return FieldPickerTarget?
local function tileTarget(world, terrain, plate, localX, localZ)
  local fieldX = math.floor(localX)
  local fieldZ = math.floor(localZ)
  local okConvert, globalX, globalZ = pcall(world.toField, fieldX, fieldZ)
  if not okConvert or globalX == nil or globalZ == nil then
    return nil
  end
  local sampleY
  local ok, height = pcall(function()
    return terrain:sampleHeight(plate.id, localX, localZ)
  end)
  if ok and finiteNumber(height) then
    sampleY = height
  end
  local centerX, centerZ = FieldGrid.tileCenterToWorld(fieldX, fieldZ)
  local markerY = sampleY
  if not finiteNumber(markerY) then
    markerY = world.committedWorldY
  end
  local cellKey, sourceSurfaceId = terrain:sourceIdentity(plate)
  return {
    kind = "tile",
    fieldX = globalX,
    fieldZ = globalZ,
    surfaceId = plate.id,
    cellKey = cellKey,
    sourceSurfaceId = sourceSurfaceId,
    worldY = sampleY,
    marker = {
      x = centerX,
      y = markerY,
      z = centerZ,
      fieldX = globalX,
      fieldZ = globalZ,
      originY = world.originY,
    },
  }
end

---@param world FieldPickerWorld resident read queries (terrain, toField, toLocal, isUncovered, committedWorldY, actorTile, ownActorId)
---@param facts table<string, unknown> copied frame facts
---@param hostX number host-logical pointer x
---@param hostY number host-logical pointer y
---@param origin { x: number, y: number, z: number } world-space ray origin
---@param direction { x: number, y: number, z: number } world-space ray direction
---@param terrainHit FieldPickerTerrainHit? nearest accepted terrain hit
---@return FieldPickerTarget?
local function actorTarget(world, facts, hostX, hostY, origin, direction, terrainHit)
  local actors = facts.actors
  if type(actors) ~= "table" then
    return nil
  end
  local terrainDepth = nil
  if terrainHit ~= nil then
    local hitWorld = {
      x = origin.x + direction.x * terrainHit.s,
      y = origin.y + direction.y * terrainHit.s,
      z = origin.z + direction.z * terrainHit.s,
    }
    terrainDepth = viewDepth(facts.view, hitWorld)
    if not finiteNumber(terrainDepth) then
      return nil
    end
  end
  local best = nil
  for _, fact in ipairs(actors) do
    if
      type(fact) == "table"
      and type(fact.actorId) == "string"
      and fact.actorId ~= world.ownActorId
      and finiteNumber(fact.x0)
      and finiteNumber(fact.y0)
      and finiteNumber(fact.x1)
      and finiteNumber(fact.y1)
      and finiteNumber(fact.viewDepth)
    then
      -- Terrain-first picking: only a sprite whose presented rect holds
      -- the tap can win, using the half-open frame convention (the far
      -- edge belongs to the neighbor).
      if hostX >= fact.x0 and hostX < fact.x1 and hostY >= fact.y0 and hostY < fact.y1 then
        -- Facts are in draw order: a strictly nearer depth wins, ties keep
        -- the earlier (front-most drawn) record.
        local info = world.actorTile(fact.actorId)
        if info ~= nil and type(info.fieldX) == "number" and type(info.fieldZ) == "number" then
          if terrainDepth == nil or fact.viewDepth <= terrainDepth + FieldPicker.DEPTH_TOLERANCE_TILES then
            if best == nil or fact.viewDepth < best.fact.viewDepth then
              best = { fact = fact, info = info }
            end
          end
        end
      end
    end
  end
  if best == nil then
    return nil
  end
  local centerX, centerZ
  local okLocal, localActorX, localActorZ = pcall(world.toLocal, best.info.fieldX, best.info.fieldZ)
  if okLocal and finiteNumber(localActorX) and finiteNumber(localActorZ) then
    centerX, centerZ = FieldGrid.tileCenterToWorld(localActorX, localActorZ)
  end
  local marker = nil
  if finiteNumber(centerX) and finiteNumber(centerZ) then
    marker = {
      x = centerX,
      y = finiteNumber(best.info.worldY) and best.info.worldY or world.committedWorldY,
      z = centerZ,
      fieldX = best.info.fieldX,
      fieldZ = best.info.fieldZ,
      originY = world.originY,
    }
  end
  return {
    kind = "actor",
    actorId = best.fact.actorId,
    fieldX = best.info.fieldX,
    fieldZ = best.info.fieldZ,
    worldY = finiteNumber(best.info.worldY) and best.info.worldY or nil,
    surfaceId = type(best.info.surfaceId) == "number" and best.info.surfaceId or nil,
    marker = marker,
  }
end

-- Strict uncovered fallback: a flat ray at the player's committed height is
-- only a target when the tile is covered by the resident region, carries no
-- walkable plate, and the resident uncovered query confirms it. Never runs
-- when a nearer terrain hit exists.
---@param world FieldPickerWorld resident read queries
---@param origin { x: number, y: number, z: number } world-space ray origin
---@param direction { x: number, y: number, z: number } world-space ray direction
---@return FieldPickerTarget?
local function uncoveredTarget(world, origin, direction)
  if not finiteNumber(world.committedWorldY) then
    return nil
  end
  local hitX, hitZ
  if not finiteNumber(direction.y) or math.abs(direction.y) < PARALLEL_EPSILON then
    -- A parallel ray never reaches the committed-height plane; fall back to
    -- the ray origin's own tile when it is a confirmed uncovered cell.
    hitX, hitZ = origin.x, origin.z
  else
    local s = (world.committedWorldY - origin.y) / direction.y
    if not finiteNumber(s) or s < 0 or s > 1 then
      return nil
    end
    hitX, hitZ = origin.x + direction.x * s, origin.z + direction.z * s
  end
  local localX, localZ = FieldGrid.worldToLocal(hitX, hitZ)
  if not finiteNumber(localX) or not finiteNumber(localZ) then
    return nil
  end
  local fieldX, fieldZ = math.floor(localX), math.floor(localZ)
  local okConvert, globalX, globalZ = pcall(world.toField, fieldX, fieldZ)
  if not okConvert or globalX == nil or globalZ == nil then
    return nil
  end
  if world.isUncovered == nil or not world.isUncovered(globalX, globalZ) then
    return nil
  end
  local centerX, centerZ = FieldGrid.tileCenterToWorld(fieldX, fieldZ)
  return {
    kind = "uncovered",
    fieldX = globalX,
    fieldZ = globalZ,
    marker = {
      x = centerX,
      y = world.committedWorldY,
      z = centerZ,
      fieldX = fieldX,
      fieldZ = fieldZ,
      originY = world.originY,
    },
  }
end

-- One exact pick through prepared frame state: the same geometry the
-- public pick computes, with the per-frame matrix inverse already done.
---@param prepared FieldPickerPreparedFacts prepared frame state
---@param world FieldPickerWorld resident read queries
---@param hostX number host-logical pointer x
---@param hostY number host-logical pointer y
---@return FieldPickerTarget? target { kind='tile'|'actor'|'uncovered', ... }
local function pickAt(prepared, world, hostX, hostY)
  local u, uy = viewportUV(prepared.facts, hostX, hostY)
  if u == nil or uy == nil then
    return nil
  end
  -- Raw clip coordinates of the presented pixel: X is standard NDC, Y
  -- carries the host-canvas negation the world vertex shader applies.
  local clipX, clipY = u * 2 - 1, 1 - uy * 2
  local inverted = prepared.inverted
  -- Renderer clip-Z domain endpoints (OpenGL-style [-1, 1] projections).
  local nearX, nearY, nearZ, nearW = Matrix4.transformVector4(inverted, clipX, clipY, -1, 1)
  local farX, farY, farZ, farW = Matrix4.transformVector4(inverted, clipX, clipY, 1, 1)
  if not finiteNumber(nearW) or not finiteNumber(farW) or math.abs(nearW) < 1e-9 or math.abs(farW) < 1e-9 then
    return nil
  end
  local origin = { x = nearX / nearW, y = nearY / nearW, z = nearZ / nearW }
  local far = { x = farX / farW, y = farY / farW, z = farZ / farW }
  local direction = { x = far.x - origin.x, y = far.y - origin.y, z = far.z - origin.z }
  if not finiteNumber(direction.x) or not finiteNumber(direction.y) or not finiteNumber(direction.z) then
    return nil
  end
  local facts = prepared.facts
  local terrainHit = nearestTerrainHit(world.terrain, origin, direction)
  local actor = actorTarget(world, facts, hostX, hostY, origin, direction, terrainHit)
  if actor ~= nil then
    return actor
  end
  if terrainHit ~= nil then
    return tileTarget(world, world.terrain, terrainHit.plate, terrainHit.x, terrainHit.z)
  end
  return uncoveredTarget(world, origin, direction)
end

-- Bounded nearby-geometry policy for real-touch release: the probe radius
-- is the locally projected extent of one field tile capped at the
-- configured screen tolerance, with a conservative fallback when the raw
-- target cannot supply a projection. Grid probes sample three rings at
-- eight unit directions; actor probes reuse the nearest interior point of
-- the closest presented sprite rectangles. Everything stays in host units.
local NEARBY_MAX_RADIUS = 12
local NEARBY_FALLBACK_RADIUS = 6
local NEARBY_RINGS = 3
local NEARBY_MAX_ACTOR_RECTS = 4
local NEARBY_RECT_EPSILON = 1e-6

local NEARBY_DIRECTIONS = {
  { x = 1, y = 0 },
  { x = -1, y = 0 },
  { x = 0, y = 1 },
  { x = 0, y = -1 },
  { x = 0.7071067811865476, y = 0.7071067811865476 },
  { x = -0.7071067811865476, y = 0.7071067811865476 },
  { x = 0.7071067811865476, y = -0.7071067811865476 },
  { x = -0.7071067811865476, y = -0.7071067811865476 },
}

---@class FieldPickerNearbyCandidate
---@field target FieldPickerTarget stable geometry target at the verified probe point
---@field distance number host-unit distance from the press to the verified probe point
---@field tileExtent number? locally projected tile extent the probe radius was capped at

-- The stable source identity one candidate deduplicates by: actors by
-- their presented identity (stable while they move), tiles by their
-- source cell, so repeated probes of one target keep one entry.
---@param target FieldPickerTarget
---@return string
local function candidateKey(target)
  if target.kind == "actor" then
    return "actor:" .. tostring(target.actorId)
  end
  return target.kind
    .. ":"
    .. tostring(target.fieldX)
    .. ":"
    .. tostring(target.fieldZ)
    .. ":"
    .. tostring(target.surfaceId)
    .. ":"
    .. tostring(target.cellKey)
end

-- Estimates one field tile's host-unit extent around the raw target from
-- reprojected neighbor tile centers on the same frame, using the smaller
-- positive axis distance. Nil when the raw target cannot supply a
-- projection (miss, or an unprojectable tile), which reads as the
-- conservative fallback radius.
---@param facts table<string, unknown> copied frame facts
---@param world FieldPickerWorld resident read queries
---@param raw FieldPickerTarget? exact target at the press, when one is present
---@return number? extent in host units
local function projectedTileExtent(facts, world, raw)
  if type(raw) ~= "table" or type(raw.fieldX) ~= "number" or type(raw.fieldZ) ~= "number" then
    return nil
  end
  local okLocal, localX, localZ = pcall(world.toLocal, raw.fieldX, raw.fieldZ)
  if not okLocal or not finiteNumber(localX) or not finiteNumber(localZ) then
    return nil
  end
  local markerY = 0
  if type(raw.marker) == "table" and finiteNumber(raw.marker.y) then
    markerY = raw.marker.y
  elseif type(raw.worldY) == "number" and finiteNumber(raw.worldY) then
    markerY = raw.worldY
  end
  assert(type(markerY) == "number", "the tile extent probe needs a finite marker height")
  local centerX, centerZ = FieldGrid.tileCenterToWorld(localX, localZ)
  if centerX == nil or centerZ == nil then
    return nil
  end
  local hostCenterX, hostCenterY = FieldPicker.reproject({ x = centerX, y = markerY, z = centerZ }, facts)
  if hostCenterX == nil or hostCenterY == nil then
    return nil
  end
  local best = nil
  for _, offset in ipairs({ { 1, 0 }, { 0, 1 } }) do
    local neighborX, neighborZ = FieldGrid.tileCenterToWorld(localX + offset[1], localZ + offset[2])
    if neighborX ~= nil and neighborZ ~= nil then
      local hostX, hostY = FieldPicker.reproject({ x = neighborX, y = markerY, z = neighborZ }, facts)
      if hostX ~= nil and hostY ~= nil then
        -- The projected tile-axis length is the Euclidean length of the
        -- projected axis displacement, never the smallest axis component:
        -- an almost-horizontal axis with nonzero vertical drift still
        -- spans a meaningful host distance.
        local dx, dy = hostX - hostCenterX, hostY - hostCenterY
        local length = math.sqrt(dx * dx + dy * dy)
        if length > 0 and (best == nil or length < best) then
          best = length
        end
      end
    end
  end
  return best
end

-- Picks the stable target under one host point, or nil when the press has
-- no legitimate world target. Never raises for geometric misses: singular
-- matrices, out-of-viewport points, no terrain coverage, and occluded or
-- unknown actors all read as no target. Programming faults (missing terrain
-- owner, non-function queries) still assert.
---@param facts table<string, unknown>? copied frame facts from the last presented normal frame
---@param hostX number host-logical pointer x
---@param hostY number host-logical pointer y
---@param world FieldPickerWorld resident read queries
---@return FieldPickerTarget? target { kind='tile'|'actor'|'uncovered', ... }
function FieldPicker.pick(facts, hostX, hostY, world)
  assert(type(world) == "table", "picking requires resident world queries")
  assert(world.terrain ~= nil, "picking requires the resident terrain surface")
  assert(type(world.toField) == "function", "picking requires a local-to-global tile query")
  assert(type(world.toLocal) == "function", "picking requires a global-to-local tile query")
  assert(type(world.actorTile) == "function", "picking requires a live actor tile query")
  if type(facts) ~= "table" or not validFacts(facts) then
    return nil
  end
  if not finiteNumber(hostX) or not finiteNumber(hostY) then
    return nil
  end
  local prepared = prepareFacts(facts)
  if prepared == nil then
    return nil
  end
  return pickAt(prepared, world, hostX, hostY)
end

-- Enumerates bounded nearby geometry candidates around one captured press
-- for real-touch release: ring probes at eight unit directions plus the
-- nearest interior point of the closest presented sprite rectangles. Every
-- probe is an exact pick at a verified point, so actor candidates already
-- passed the ordinary depth and occlusion gates; results deduplicate by
-- stable source identity keeping the smallest verified distance, and sort
-- by distance with a deterministic identity tiebreak. At most 28 extra
-- geometry probes serve one release. Pure geometry: no semantic
-- classification, no routing, no mutation. Nil for invalid frames.
---@param facts table<string, unknown>? copied frame facts from the last presented normal frame
---@param hostX number host-logical press x
---@param hostY number host-logical press y
---@param world FieldPickerWorld resident read queries
---@param raw FieldPickerTarget? exact target at the press, excluded from its own neighborhood
---@return FieldPickerNearbyCandidate[]? ordered deduplicated candidates
function FieldPicker.nearby(facts, hostX, hostY, world, raw)
  assert(type(world) == "table", "nearby probing requires resident world queries")
  assert(world.terrain ~= nil, "nearby probing requires the resident terrain surface")
  assert(type(world.toField) == "function", "nearby probing requires a local-to-global tile query")
  assert(type(world.toLocal) == "function", "nearby probing requires a global-to-local tile query")
  assert(type(world.actorTile) == "function", "nearby probing requires a live actor tile query")
  if type(facts) ~= "table" or not validFacts(facts) then
    return nil
  end
  if not finiteNumber(hostX) or not finiteNumber(hostY) then
    return nil
  end
  -- A press outside the captured world region never snaps inside: offset
  -- and clamped actor probes stay inside, so the original point gates.
  if viewportUV(facts, hostX, hostY) == nil then
    return {}
  end
  local prepared = prepareFacts(facts)
  if prepared == nil then
    return nil
  end
  local extent = projectedTileExtent(facts, world, raw)
  local radius = NEARBY_FALLBACK_RADIUS
  if extent ~= nil then
    radius = math.min(NEARBY_MAX_RADIUS, extent)
  end
  if not finiteNumber(radius) or radius <= 0 then
    return {}
  end
  local rawKey = nil
  if type(raw) == "table" and type(raw.kind) == "string" then
    rawKey = candidateKey(raw)
  end
  local best = {}
  local function consider(target, distance)
    if target == nil then
      return
    end
    local key = candidateKey(target)
    if key == rawKey then
      return
    end
    local seen = best[key]
    if seen == nil or distance < seen.distance then
      best[key] = { target = target, distance = distance }
    end
  end
  for ring = 1, NEARBY_RINGS do
    local ringRadius = radius * ring / NEARBY_RINGS
    for _, direction in ipairs(NEARBY_DIRECTIONS) do
      consider(pickAt(prepared, world, hostX + ringRadius * direction.x, hostY + ringRadius * direction.y), ringRadius)
    end
  end
  local actors = facts.actors
  if type(actors) == "table" then
    local scored = {}
    for _, fact in ipairs(actors) do
      if
        type(fact) == "table"
        and type(fact.actorId) == "string"
        and finiteNumber(fact.x0)
        and finiteNumber(fact.y0)
        and finiteNumber(fact.x1)
        and finiteNumber(fact.y1)
        and fact.x1 > fact.x0
        and fact.y1 > fact.y0
      then
        -- Nearest interior point under the half-open frame convention: the
        -- far edge belongs to the neighbor, so it stays outside by epsilon.
        local nearestX = math.min(math.max(hostX, fact.x0), fact.x1 - NEARBY_RECT_EPSILON)
        local nearestY = math.min(math.max(hostY, fact.y0), fact.y1 - NEARBY_RECT_EPSILON)
        local dx, dy = hostX - nearestX, hostY - nearestY
        local distance = math.sqrt(dx * dx + dy * dy)
        if distance <= radius then
          scored[#scored + 1] = { fact = fact, x = nearestX, y = nearestY, distance = distance }
        end
      end
    end
    table.sort(scored, function(left, right)
      if left.distance ~= right.distance then
        return left.distance < right.distance
      end
      return left.fact.actorId < right.fact.actorId
    end)
    local viewport = facts.worldViewport
    for index = 1, math.min(NEARBY_MAX_ACTOR_RECTS, #scored) do
      local probe = scored[index]
      -- Clamp inside the viewport without leaving the verified rectangle's
      -- neighborhood: a clamped point that no longer picks the actor is
      -- rejected by the identity check below.
      local probeX = math.min(math.max(probe.x, viewport.x), viewport.x + viewport.width)
      local probeY = math.min(math.max(probe.y, viewport.y), viewport.y + viewport.height)
      local target = pickAt(prepared, world, probeX, probeY)
      if target ~= nil and target.kind == "actor" and target.actorId == probe.fact.actorId then
        local dx, dy = hostX - probeX, hostY - probeY
        consider(target, math.sqrt(dx * dx + dy * dy))
      end
    end
  end
  local ordered = {}
  for _, entry in pairs(best) do
    ordered[#ordered + 1] = { target = entry.target, distance = entry.distance, tileExtent = extent }
  end
  table.sort(ordered, function(left, right)
    if left.distance ~= right.distance then
      return left.distance < right.distance
    end
    return candidateKey(left.target) < candidateKey(right.target)
  end)
  return ordered
end

-- Reprojects a pick-time marker triple onto the current eligible frame for
-- the neutral destination marker. Returns host coordinates or nil when the
-- point is behind the camera, clipped, non-finite, or outside the viewport.
---@param marker { x: number, y: number, z: number }? world-space marker triple
---@param facts table<string, unknown>? copied frame facts
---@return number?, number?
function FieldPicker.reproject(marker, facts)
  if type(marker) ~= "table" then
    return nil, nil
  end
  if type(facts) ~= "table" or not validFacts(facts) then
    return nil, nil
  end
  if not finiteNumber(marker.x) or not finiteNumber(marker.z) then
    return nil, nil
  end
  local markerY = finiteNumber(marker.y) and marker.y or 0
  local combined = Matrix4.multiply(facts.projection, facts.view)
  local clipX, clipY, clipZ, clipW = Matrix4.transformVector4(combined, marker.x, markerY, marker.z, 1)
  if not finiteNumber(clipW) or clipW <= 0 then
    return nil, nil
  end
  if not finiteNumber(clipX) or not finiteNumber(clipY) or not finiteNumber(clipZ) then
    return nil, nil
  end
  local ndcX, ndcY, ndcZ = clipX / clipW, clipY / clipW, clipZ / clipW
  if ndcX < -1 or ndcX > 1 or ndcZ < -1 or ndcZ > 1 then
    return nil, nil
  end
  -- Inverse of the pick mapping: host uy = (1 - rawNdcY) / 2.
  local viewport = facts.worldViewport
  local hostX = viewport.x + (ndcX * 0.5 + 0.5) * viewport.width
  local hostY = viewport.y + ((1 - ndcY) * 0.5) * viewport.height
  if hostX < viewport.x or hostX > viewport.x + viewport.width then
    return nil, nil
  end
  if hostY < viewport.y or hostY > viewport.y + viewport.height then
    return nil, nil
  end
  return hostX, hostY
end

return FieldPicker
