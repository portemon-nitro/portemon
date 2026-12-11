-- The Viridian Gym slide arrows (src/field/gymmick/viridian.c). Standing on
-- a slide tile (or being sent across one by the spin-slide task) flashes
-- that tile direction's arrow model at the player's own position for one
-- looping-free animation: three rotating managers cover concurrent flashes,
-- and a flash whose manager ring is full is skipped. The slide movement
-- itself is the player avatar's forced spin-slide; this mechanism only
-- presents the flash.
--
-- The arrow models travel in the generated field-effect bundle; a
-- composition without them tracks the same manager ring headlessly.

local ViridianGym = {}
ViridianGym.__index = ViridianGym

-- ViridianGymmick_StartTileAnimTask's tile-to-state switch: west 0, south 1
-- (the default), east 2, north 3.
local SLOT_BY_BEHAVIOR = {
  [65] = 0,
  [67] = 1,
  [64] = 2,
  [66] = 3,
}

-- The source manager ring: three concurrent tile animations.
local MANAGERS = 3

---@class ViridianGymOptions
---@field playerOf fun(): table<string, unknown> reads the live field player for the flash anchor
---@field modelFactory (fun(slot: integer): table<string, unknown>?)? creates one arrow model instance for a source anim state

---@class ViridianGym
---@field private _playerOf fun(): table<string, unknown>
---@field private _modelFactory (fun(slot: integer): table<string, unknown>?))?
---@field private _managers table<string, unknown>[] the ring of running flashes
---@field private _nextManager integer next ring manager a new flash claims
---@field handleTileAction fun(self: ViridianGym, behavior: integer)
---@field updateFixed fun(self: ViridianGym)
---@field presentation fun(self: ViridianGym): table<string, unknown>[]
---@field dispose fun(self: ViridianGym)

---@param options ViridianGymOptions
---@return ViridianGym
function ViridianGym.new(options)
  assert(type(options) == "table", "the viridian mechanism needs its collaborators")
  assert(type(options.playerOf) == "function", "the viridian mechanism reads the live field player")
  if options.modelFactory ~= nil then
    assert(type(options.modelFactory) == "function", "the viridian mechanism arrow factory must be a function")
  end
  return setmetatable({
    _playerOf = options.playerOf,
    _modelFactory = options.modelFactory,
    _managers = {},
    _nextManager = 1,
  }, ViridianGym)
end

---@private
---@param managerIndex integer one-based ring manager
function ViridianGym:_freeManager(managerIndex)
  local manager = self._managers[managerIndex]
  if manager ~= nil then
    self._managers[managerIndex] = nil
    local handle = manager._handle
    if handle ~= nil then
      handle:dispose()
    end
  end
end

-- ViridianGymmick_HandleTileAction: flash the tile direction's arrow at the
-- player's current position. A behavior that is no slide tile flashes
-- nothing; a full ring skips the flash instead of stacking it.
---@param behavior integer source metatile behavior of the tile directed from
function ViridianGym:handleTileAction(behavior)
  local pointed = self._nextManager
  if self._managers[pointed] ~= nil then
    return
  end
  local slot = SLOT_BY_BEHAVIOR[behavior]
  if slot == nil then
    -- The source marks the pointed manager active before its tile switch,
    -- so an unknown behavior leaks that manager (it never frees) while
    -- the ring still advances past it. Mirrored at the manager level: the
    -- leaked record carries no handle and is skipped by the tick.
    self._managers[pointed] = { _leaked = true }
    self._nextManager = pointed % MANAGERS + 1
    return
  end
  local managerIndex = pointed
  local handle = nil
  if self._modelFactory ~= nil then
    handle = self._modelFactory(slot)
    if handle ~= nil then
      handle:start()
    end
  end
  local player = self._playerOf()
  self._managers[managerIndex] = {
    _handle = handle,
    _x = player.worldX,
    _y = player.worldY,
    _z = player.worldZ,
  }
  self._nextManager = managerIndex % MANAGERS + 1
end

-- Advance every running flash one fixed tick; a flash whose animation
-- finished (or a headless flash with no presented model) frees its manager.
function ViridianGym:updateFixed()
  for managerIndex, manager in pairs(self._managers) do
    if manager._leaked then
      -- A manager leaked by an unknown tile behavior never frees.
    else
      local handle = manager._handle
      local finished = handle == nil
      if handle ~= nil then
        handle:updateFixed()
        finished = handle:isFinished() == true
      end
      if finished then
        self:_freeManager(managerIndex)
      end
    end
  end
end

-- The running flashes at the positions their tiles flashed them, in the
-- placement shape the field renderer applies.
---@return table<string, unknown>[] parts
function ViridianGym:presentation()
  local parts = {}
  for _, manager in pairs(self._managers) do
    local handle = manager._handle
    if handle ~= nil then
      parts[#parts + 1] = {
        model = handle,
        x = manager._x,
        y = manager._y,
        z = manager._z,
        rotationDegrees = 0,
      }
    end
  end
  return parts
end

-- Release every running flash exactly once.
function ViridianGym:dispose()
  for managerIndex in pairs(self._managers) do
    self:_freeManager(managerIndex)
  end
end

return ViridianGym
