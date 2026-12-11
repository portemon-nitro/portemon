-- The Fuchsia Gym invisible walls (src/field/gymmick/fuchsia.c). Sixty
-- named wall tiles stand in the gym's maze; the map's own collision already
-- blocks them, so this mechanism answers only what a bump against them
-- plays and presents: bumping a wall tile flashes that wall's model (the
-- source bump animation, killing its neighbours' flashes) with the
-- invisible-wall hit sound, while bumping anywhere else keeps the ordinary
-- wall thud. Re-bumping a wall whose flash still plays is silent, exactly
-- like the source's playing-animation check.
--
-- The wall models travel in the generated field-effect bundle; a
-- composition without them still tracks the flash state logically.

local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")

local FuchsiaGym = {}
FuchsiaGym.__index = FuchsiaGym

FuchsiaGym.WALL_HIT_SEQUENCE = "SEQ_SE_DP_WALL_HIT"
FuchsiaGym.WALL_BUMP_SEQUENCE = "SEQ_SE_GS_TOUMEINAKABEHIT"

-- The source animates at most three concurrently playing wall flashes, in
-- a rotating task ring.
local ANIM_SLOTS = 3

-- sWallData in source order: x, z, modelId, xOffset, zOffset, neighbours.
-- The model and offset fields name the wall bump presentation; the verdict
-- reads only the tile.
local WALLS = {
  { 4, 4, 0, 0, 0, { 1, 2 } },
  { 5, 4, 1, 0, 0, { 0, 2, 3 } },
  { 6, 4, 1, 0, 0, { 1, 3 } },
  { 7, 4, 9, 0, 0, { 1, 2, 5 } },
  { 11, 4, 2, 0, 0, { 7 } },
  { 7, 5, 6, 0, 0, { 3, 6, 8 } },
  { 8, 5, 0, -1, 0, { 3, 5, 8 } },
  { 11, 5, 3, 0, 0, { 4, 9 } },
  { 7, 6, 3, 0, 0, { 3, 5, 6, 13, 15 } },
  { 11, 6, 3, 0, 0, { 4, 7, 14, 16 } },
  { 1, 7, 0, 0, 0, { 11, 12 } },
  { 2, 7, 1, 0, 0, { 10, 11 } },
  { 3, 7, 0, -1, 0, { 10, 11 } },
  { 7, 7, 3, 0, 0, { 5, 13, 15, 17 } },
  { 11, 7, 3, 0, 0, { 7, 16 } },
  { 7, 8, 3, 0, 0, { 8, 13, 17, 18 } },
  { 11, 8, 2, 0, -1, { 9, 14 } },
  { 7, 9, 10, 0, 0, { 13, 18, 19 } },
  { 8, 9, 1, 0, 0, { 15, 17, 19, 20 } },
  { 9, 9, 1, 0, 0, { 17, 18, 20, 25 } },
  { 10, 9, 9, 0, 0, { 18, 19, 25, 27 } },
  { 1, 10, 2, 0, 0, { 26 } },
  { 4, 10, 0, 0, 0, { 23, 24 } },
  { 5, 10, 1, 0, 0, { 22, 24 } },
  { 6, 10, 0, -1, 0, { 22, 23 } },
  { 10, 10, 3, 0, 0, { 19, 20, 27, 28 } },
  { 1, 11, 2, 0, -1, { 21 } },
  { 10, 11, 3, 0, 0, { 20, 25, 28, 35 } },
  { 10, 12, 3, 0, 0, { 25, 27, 35, 37, 34 } },
  { 4, 13, 8, 0, 0, { 26, 30, 31 } },
  { 5, 13, 1, 0, 0, { 36, 29, 31, 32, 32 } },
  { 6, 13, 1, 0, 0, { 29, 30, 32, 33 } },
  { 7, 13, 1, 0, 0, { 30, 31, 33, 34 } },
  { 8, 13, 1, 0, 0, { 31, 32, 34, 35 } },
  { 9, 13, 1, 0, 0, { 32, 33, 35, 28, 37 } },
  { 10, 13, 7, 0, 0, { 27, 28, 37, 34 } },
  { 4, 14, 2, 0, -1, { 29, 30 } },
  { 10, 14, 2, 0, -1, { 28, 34, 35, 37 } },
  { 11, 15, 2, 0, 0, { 39, 44 } },
  { 11, 16, 3, 0, 0, { 38, 44, 46 } },
  { 2, 17, 0, 0, 0, { 41, 42 } },
  { 3, 17, 1, 0, 0, { 40, 42, 43 } },
  { 4, 17, 4, 0, 0, { 40, 41, 43, 45 } },
  { 5, 17, 0, -1, 0, { 41, 45 } },
  { 11, 17, 3, 0, 0, { 38, 39, 46, 48 } },
  { 4, 18, 3, 0, 0, { 41, 43, 42, 47, 52 } },
  { 11, 18, 3, 0, 0, { 39, 44, 48, 59 } },
  { 4, 19, 3, 0, 0, { 42, 45, 51, 52, 53 } },
  { 11, 19, 3, 0, 0, { 44, 46, 59, 58 } },
  { 1, 20, 0, 0, 0, { 50, 51 } },
  { 2, 20, 1, 0, 0, { 49, 51, 52 } },
  { 3, 20, 1, 0, 0, { 49, 50, 52, 53, 47 } },
  { 4, 20, 5, 0, 0, { 50, 51, 45, 47, 53, 54 } },
  { 5, 20, 1, 0, 0, { 47, 51, 52, 54, 55 } },
  { 6, 20, 1, 0, 0, { 52, 53, 55, 56 } },
  { 7, 20, 1, 0, 0, { 53, 54, 56, 57 } },
  { 8, 20, 1, 0, 0, { 54, 55, 57, 58, 59 } },
  { 9, 20, 1, 0, 0, { 55, 56, 58, 59 } },
  { 10, 20, 1, 0, 0, { 56, 57, 59, 48 } },
  { 11, 20, 11, 0, 0, { 58, 48, 57, 46 } },
}

-- FuchsiaGymmick_GetWallIdAt: the zero-based source wall id standing on one
-- tile, or nil when the tile carries no invisible wall.
---@param fieldX integer
---@param fieldZ integer
---@return integer?
function FuchsiaGym.wallIdAt(fieldX, fieldZ)
  for index, wall in ipairs(WALLS) do
    if wall[1] == fieldX and wall[2] == fieldZ then
      return index - 1
    end
  end
  return nil
end

-- FuchsiaGymmick_CheckCollision's sound verdict for one blocked step onto
-- the named tile.
---@param fieldX integer
---@param fieldZ integer
---@return string sequence
function FuchsiaGym.bumpSequence(fieldX, fieldZ)
  if FuchsiaGym.wallIdAt(fieldX, fieldZ) ~= nil then
    return FuchsiaGym.WALL_BUMP_SEQUENCE
  end
  return FuchsiaGym.WALL_HIT_SEQUENCE
end

---@class FuchsiaGymOptions
---@field geometry table<string, unknown> runtime geometry answering tile floor heights
---@field playerOf (fun(): table<string, unknown>)? reads the live field player for the flash height
---@field modelFactory (fun(modelId: integer): table<string, unknown>?)? creates one wall flash model instance
---@field runtimeMap table<string, unknown> the live gym map the flashes stand on

---@class FuchsiaGym
---@field private _geometry table<string, unknown>
---@field private _playerOf (fun(): table<string, unknown>?)?
---@field private _modelFactory (fun(modelId: integer): table<string, unknown>?)?
---@field private _runtimeMap table<string, unknown>
---@field private _slots table<string, unknown>[] the ring of running flashes
---@field private _nextSlot integer next ring slot a new flash claims
---@field bump fun(self: FuchsiaGym, fieldX: integer, fieldZ: integer): string?
---@field updateFixed fun(self: FuchsiaGym)
---@field presentation fun(self: FuchsiaGym): table<string, unknown>[]
---@field dispose fun(self: FuchsiaGym)

---@param options FuchsiaGymOptions
---@return FuchsiaGym
function FuchsiaGym.new(options)
  assert(type(options) == "table", "the fuchsia mechanism needs its collaborators")
  assert(options.geometry and options.geometry.floorWorldY, "the fuchsia mechanism needs tile floor heights")
  if options.playerOf ~= nil then
    assert(type(options.playerOf) == "function", "the fuchsia mechanism player source must be a function")
  end
  assert(type(options.runtimeMap) == "table", "the fuchsia mechanism binds the live gym map")
  if options.modelFactory ~= nil then
    assert(type(options.modelFactory) == "function", "the fuchsia mechanism wall factory must be a function")
  end
  return setmetatable({
    _geometry = options.geometry,
    _playerOf = options.playerOf,
    _modelFactory = options.modelFactory,
    _runtimeMap = options.runtimeMap,
    _slots = {},
    _nextSlot = 1,
  }, FuchsiaGym)
end

---@private
---@param slot integer one-based ring slot
function FuchsiaGym:_freeSlot(slot)
  local task = self._slots[slot]
  if task ~= nil then
    self._slots[slot] = nil
    local handle = task._handle
    if handle ~= nil then
      handle:dispose()
    end
  end
end

-- FuchsiaGymmick_CheckCollision: the sound one blocked step onto a tile
-- answers, starting that wall's flash animation when one is not already
-- playing. Returns nil for the silent repeat bump.
---@param fieldX integer
---@param fieldZ integer
---@return string? sequence
function FuchsiaGym:bump(fieldX, fieldZ)
  local wallId = FuchsiaGym.wallIdAt(fieldX, fieldZ)
  if wallId == nil then
    return FuchsiaGym.WALL_HIT_SEQUENCE
  end
  for _, task in ipairs(self._slots) do
    if task._wallId == wallId then
      return nil
    end
  end
  local wall = assert(WALLS[wallId + 1], "a named wall carries its source record")
  -- The source claims only its pointed ring slot: a busy pointed slot
  -- asserts inside the start helper, so no flash starts and no neighbour
  -- is killed, while the bump sound still answers in the caller.
  local pointed = self._nextSlot
  if self._slots[pointed] ~= nil then
    return FuchsiaGym.WALL_BUMP_SEQUENCE
  end
  -- Starting this wall's animation kills its neighbours' flashes.
  for slot, task in pairs(self._slots) do
    for _, neighborId in ipairs(wall[6]) do
      if task._wallId == neighborId then
        self:_freeSlot(slot)
        break
      end
    end
  end
  local handle = nil
  if self._modelFactory ~= nil then
    handle = self._modelFactory(wall[3])
    if handle ~= nil then
      handle:start()
    end
  end
  -- The source copies the player's position vector into the flash before
  -- overwriting x/z: the flash height is the player's own at the bump.
  local playerY = nil
  if self._playerOf ~= nil then
    local player = self._playerOf()
    if player ~= nil then
      playerY = player.worldY
    end
  end
  self._slots[pointed] = { _wallId = wallId, _handle = handle, _y = playerY }
  self._nextSlot = pointed % ANIM_SLOTS + 1
  return FuchsiaGym.WALL_BUMP_SEQUENCE
end

-- Advance every running flash one fixed tick; a flash whose clips finished
-- (or a headless flash with no presented model) frees its ring slot.
function FuchsiaGym:updateFixed()
  for slot, task in pairs(self._slots) do
    local handle = task._handle
    local finished = handle == nil
    if handle ~= nil then
      handle:updateFixed()
      finished = handle:isFinished() == true
    end
    if finished then
      self:_freeSlot(slot)
    end
  end
end

-- The running flashes at their wall tiles, in the placement shape the field
-- renderer applies: tile centre plus the source per-wall offset, at the
-- tile's floor height.
---@return table<string, unknown>[] parts
function FuchsiaGym:presentation()
  local parts = {}
  for _, task in pairs(self._slots) do
    local handle = task._handle
    if handle ~= nil then
      local wall = assert(WALLS[task._wallId + 1], "a flashing wall carries its source record")
      local base =
        FieldCoordinates.fieldToWorld(self._runtimeMap, wall[1], wall[2], self._geometry:floorWorldY(wall[1], wall[2]))
      parts[#parts + 1] = {
        model = handle,
        x = base.x + wall[4],
        y = task._y or base.y,
        z = base.z + wall[5],
        rotationDegrees = 0,
      }
    end
  end
  return parts
end

-- Release every running flash exactly once.
function FuchsiaGym:dispose()
  for slot in pairs(self._slots) do
    self:_freeSlot(slot)
  end
end

return FuchsiaGym
