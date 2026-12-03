-- Pushable ice blocks (retail src/field_misc_events.c: FieldSystem_TryPushIceBlock,
-- IceBlock_GetFacingBlock, IceBlock_FindObjectAt and IceBlock_GetBlockedFlags).
-- A slide that runs into an ice block facing south pushes it; the block then
-- slides tile by tile while the next tile is clear ice. A block that meets
-- another object merges with it: both turn north, and a north-facing block is
-- never pushable again. Pure rules over the live actors and map.

local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldActorManager = require("libs.hgss.src.actors.FieldActorManager")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local Errors = require("libs.errors.src.Errors")
local FieldActorPlacement = require("libs.hgss.src.actors.FieldActorPlacement")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
local SurfaceResolver = require("libs.hgss.src.world.SurfaceResolver")

local IceBlocks = {}

-- Retail SPRITE_ICE: the source keys the push on the object's sprite.
IceBlocks.SPRITE_ID = 406

local DELTAS = {
  north = { x = 0, z = -1 },
  south = { x = 0, z = 1 },
  west = { x = -1, z = 0 },
  east = { x = 1, z = 0 },
}

---@param actor table<string, unknown>?
---@return boolean
function IceBlocks.isBlock(actor)
  return actor ~= nil and actor.spriteId == IceBlocks.SPRITE_ID
end

-- IceBlock_GetFacingBlock: the ice block on the tile the player faces, when
-- it still faces south.
---@param actors FieldActorManager
---@param runtimeMap RuntimeFieldMap
---@param player { fieldX: integer, fieldZ: integer, surfaceId: integer?, worldY: number?, facing: string }
---@return string? actorId
function IceBlocks.facingBlock(actors, runtimeMap, player)
  local delta = assert(DELTAS[player.facing], "the player faces a cardinal direction")
  if player.surfaceId == nil or player.worldY == nil or runtimeMap.terrain == nil then
    return nil
  end
  local fieldX, fieldZ = player.fieldX + delta.x, player.fieldZ + delta.z
  local localX, localZ = FieldCoordinates.fieldToLocal(runtimeMap, fieldX, fieldZ)
  if runtimeMap.collision == nil or not runtimeMap.collision:containsLocal(localX, localZ) then
    return nil
  end
  local ok, sample = pcall(function()
    return SurfaceResolver.new(runtimeMap.terrain):resolve({
      localX = localX + FieldCoordinates.TILE_CENTER_OFFSET,
      localZ = localZ + FieldCoordinates.TILE_CENTER_OFFSET,
      currentY = player.worldY,
      currentSurfaceId = player.surfaceId,
    })
  end)
  if not ok then
    if Errors.is(sample) and sample.code == FieldErrors.TERRAIN_SURFACE_NOT_FOUND then
      return nil
    end
    error(sample, 0)
  end
  local actor = actors:getAt(runtimeMap.mapId, {
    fieldX = fieldX,
    fieldZ = fieldZ,
    surfaceId = sample.surfaceId,
  })
  if actor == nil or not IceBlocks.isBlock(actor) or actor.facing ~= "south" then
    return nil
  end
  return actor.actorId
end

-- Whether the block cannot stand on the destination tile at its own height
-- (FieldSystem_CheckCollisionHeightAndGimmick): a permission wall, an
-- uncovered tile, or a height change.
local function wallAt(runtimeMap, actor, localX, localZ)
  local cell = runtimeMap.collision:getLocal(localX, localZ)
  if cell.blocked then
    return true
  end
  local world = actor:getWorldPosition()
  local ok, sample = pcall(function()
    return SurfaceResolver.new(runtimeMap.terrain):resolve({
      localX = localX + FieldCoordinates.TILE_CENTER_OFFSET,
      localZ = localZ + FieldCoordinates.TILE_CENTER_OFFSET,
      currentY = world.y,
      currentSurfaceId = actor:getSurfaceId(),
    })
  end)
  if not ok then
    if
      FieldActorManager.isPlacementRejection(sample)
      or (Errors.is(sample) and sample.code == FieldErrors.TERRAIN_SURFACE_NOT_FOUND)
    then
      return true
    end
    error(sample, 0)
  end
  return sample.worldY ~= world.y
end

---@class IceBlocks.SlideCheck
---@field occupied boolean another object stands on the next tile
---@field occupantBlock string? that object's actor id when it is an ice block
---@field wall boolean the block cannot stand on the next tile
---@field notIce boolean the next tile is not ice

-- IceBlock_GetBlockedFlags for the block's next tile in `direction`.
---@param actors FieldActorManager
---@param runtimeMap RuntimeFieldMap
---@param player { fieldX: integer, fieldZ: integer }
---@param actorId string
---@param direction string
---@return IceBlocks.SlideCheck
function IceBlocks.slideCheck(actors, runtimeMap, player, actorId, direction)
  local delta = assert(DELTAS[direction], "an ice block slides in a cardinal direction")
  local actor = assert(actors:getActor(actorId), "the pushed ice block is live")
  local position = actor:getFieldPosition()
  local fieldX, fieldZ = position.fieldX + delta.x, position.fieldZ + delta.z
  local localX, localZ = FieldCoordinates.fieldToLocal(runtimeMap, fieldX, fieldZ)
  if not runtimeMap.collision:containsLocal(localX, localZ) then
    return { occupied = false, wall = true, notIce = true }
  end
  local endpoint = FieldActorPlacement.resolveAdjacentDestination(runtimeMap, actor, direction, false, true)
  local sourceY = actor:getWorldPosition().y
  local occupant = endpoint and endpoint.worldY == sourceY and actors:getCollisionAt(runtimeMap.mapId, endpoint) or nil
  return {
    occupied = occupant ~= nil or (player.fieldX == fieldX and player.fieldZ == fieldZ),
    occupantBlock = occupant ~= nil and IceBlocks.isBlock(occupant) and occupant.actorId or nil,
    wall = wallAt(runtimeMap, actor, localX, localZ),
    notIce = not MetatileBehavior.isIce(runtimeMap.collision:getLocal(localX, localZ).behavior),
  }
end

return IceBlocks
