-- Native Safari object placement geometry: the land/water tile
-- predicates, the four directional spot searches, and the placement
-- preflight result codes, ported from the retail field placement
-- routines (safari_zone_placement.c) as pure functions over supplied
-- terrain facts. The searches walk global field cells from the
-- player's standing cell and facing; every footprint cell must be
-- placeable at the standing height. No scene or state reads here:
-- the caller owns behavior, collision, and height queries.

local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")

---@class SafariPlacement
local SafariPlacement = {}

local MAX_OBJECTS_PER_AREA = 30

---@param width integer
---@param height integer
---@return integer sizeClass native size class 0..3
function SafariPlacement.sizeClass(width, height)
  assert(type(width) == "number" and type(height) == "number", "safari size classes name their footprint")
  if width == 1 and height == 1 then
    return 0
  elseif width == 1 and height == 2 then
    return 1
  elseif width == 2 and height == 1 then
    return 2
  end
  assert(width == 2 and height == 2, "safari object footprints name a native size class")
  return 3
end

-- MetatileBehavior_CanPlaceSafariObjectOnLand: behavior 0, sand, or mud,
-- and never a collision-blocked tile.
---@param behavior integer?
---@param blocked boolean
---@return boolean
function SafariPlacement.canPlaceOnLand(behavior, blocked)
  return blocked ~= true and MetatileBehavior.canPlaceSafariObjectOnLand(behavior)
end

---@param behavior integer?
---@param blocked boolean
---@return boolean
function SafariPlacement.canPlaceOnWater(behavior, blocked)
  return blocked ~= true and MetatileBehavior.isSurfableWater(behavior)
end

-- The required water-placement step for a trainer digit: digits in
-- the first group need the last unlock step, the next group the one
-- below, and the final groups the earlier steps.
---@param trainerId integer
---@param unlockLevel integer
---@return boolean
local function waterUnlocked(trainerId, unlockLevel)
  local digit = trainerId % 10
  local value
  if digit < 6 then
    value = math.floor(digit / 3)
  else
    value = math.floor((digit - 6) / 2) + 2
  end
  value = 3 - value
  return unlockLevel >= value + 1
end

---@class SafariPlacement.Facts
---@field x integer standing cell column (global)
---@field z integer standing cell row (global)
---@field direction string player facing
---@field height number? exact fixed-point standing height every footprint cell must match (the untruncated source height); absent when the standing cell carries no terrain height
---@field onWater boolean whether the player surfs
---@field canPlace fun(x: integer, z: integer): boolean terrain predicate per global cell
---@field heightAt fun(x: integer, z: integer): number? exact fixed-point BDHC height per global cell

---@param facts SafariPlacement.Facts
---@return fun(x: integer, z: integer): boolean ok one placeable same-height cell test
local function cellTest(facts)
  local height = facts.height
  local function cellOk(x, z)
    -- A missing standing height (or a missing cell height) never
    -- reads as an exact match: the native searches require BDHC
    -- heights on both sides of the comparison.
    return height ~= nil and facts.canPlace(x, z) == true and facts.heightAt(x, z) == height
  end
  return cellOk
end

---@class SafariPlacement.Spot
---@field valid boolean whether the search resolved a footprint
---@field x integer anchor column (global when valid, standing cell when invalid)
---@field z integer anchor row (global when valid, standing cell when invalid)

---@param x integer
---@param z integer
---@return SafariPlacement.Spot spot invalid spot parked on the standing cell, like the native out-parameters
local function invalidSpot(x, z)
  return { valid = false, x = x, z = z }
end

-- SafariZone_FindSpotFor1x2Object: a one-wide two-tall footprint.
---@param facts SafariPlacement.Facts
---@param ok fun(x: integer, z: integer): boolean
---@param x integer column to search from
---@param z integer row to search from
---@return SafariPlacement.Spot spot
local function find1x2(facts, ok, x, z)
  local direction = facts.direction
  if direction == "north" or direction == "south" then
    local offset = direction == "north" and -1 or 1
    if ok(x, z + offset) and ok(x, z + offset * 2) then
      return { valid = true, x = x, z = direction == "north" and z - 1 or z + 2 }
    end
    return invalidSpot(x, z)
  end
  local column = x + (direction == "west" and -1 or 1)
  if not ok(column, z) then
    return invalidSpot(x, z)
  end
  if ok(column, z - 1) then
    return { valid = true, x = column, z = z }
  end
  if ok(column, z + 1) then
    return { valid = true, x = column, z = z + 1 }
  end
  return invalidSpot(x, z)
end

-- SafariZone_FindSpotFor2x1Object: a two-wide one-tall footprint.
---@param facts SafariPlacement.Facts
---@param ok fun(x: integer, z: integer): boolean
---@param x integer
---@param z integer
---@return SafariPlacement.Spot spot
local function find2x1(facts, ok, x, z)
  local direction = facts.direction
  if direction == "north" or direction == "south" then
    local row = z + (direction == "north" and -1 or 1)
    if not ok(x, row) then
      return invalidSpot(x, z)
    end
    if ok(x + 1, row) then
      return { valid = true, x = x, z = row }
    end
    if ok(x - 1, row) then
      return { valid = true, x = x - 1, z = row }
    end
    return invalidSpot(x, z)
  end
  local start = direction == "west" and x - 2 or x + 1
  if ok(start, z) and ok(start + 1, z) then
    return { valid = true, x = start, z = z }
  end
  return invalidSpot(x, z)
end

-- SafariZone_FindSpotFor2x2Object: the player's own strip must fit
-- first, then the neighbouring strip probes in native order.
---@param facts SafariPlacement.Facts
---@param ok fun(x: integer, z: integer): boolean
---@param x integer
---@param z integer
---@return SafariPlacement.Spot spot
local function find2x2(facts, ok, x, z)
  local direction = facts.direction
  if direction == "north" or direction == "south" then
    if not find1x2(facts, ok, x, z).valid then
      return invalidSpot(x, z)
    end
    for step = 0, 1 do
      if find1x2(facts, ok, x + (step == 0 and 1 or -1), z).valid then
        return {
          valid = true,
          x = x - step,
          z = direction == "north" and z - 1 or z + 2,
        }
      end
    end
    return invalidSpot(x, z)
  end
  if not find2x1(facts, ok, x, z).valid then
    return invalidSpot(x, z)
  end
  for step = 0, 1 do
    if find2x1(facts, ok, x, z + (step == 0 and -1 or 1)).valid then
      return {
        valid = true,
        x = direction == "west" and x - 2 or x + 1,
        z = z + step,
      }
    end
  end
  return invalidSpot(x, z)
end

local FACING_DELTAS = {
  north = { 0, -1 },
  south = { 0, 1 },
  east = { 1, 0 },
  west = { -1, 0 },
}

-- Resolves one size class's spot from the standing cell. The
-- one-by-one spot is unconditional in the native args builder: with
-- a BDHC standing height it is always the faced cell, whatever the
-- faced tile's class, blocked state, or height (the field gate,
-- not the spot search, owns the faced-cell elevation ruling).
---@param sizeClass integer 0..3
---@param facts SafariPlacement.Facts
---@return { valid: boolean, x: integer, z: integer } spot global anchor when valid
function SafariPlacement.findSpot(sizeClass, facts)
  assert(type(facts) == "table", "spot searches read their field facts")
  assert(
    type(facts.x) == "number" and type(facts.z) == "number" and FACING_DELTAS[facts.direction] ~= nil,
    "spot searches name the standing cell and facing"
  )
  assert(
    type(facts.canPlace) == "function" and type(facts.heightAt) == "function",
    "spot searches read terrain queries"
  )
  local ok = cellTest(facts)
  if sizeClass == 0 then
    local delta = FACING_DELTAS[facts.direction]
    local facedX, facedZ = facts.x + delta[1], facts.z + delta[2]
    if facts.height ~= nil then
      return { valid = true, x = facedX, z = facedZ }
    end
    return invalidSpot(facts.x, facts.z)
  elseif sizeClass == 1 then
    return find1x2(facts, ok, facts.x, facts.z)
  elseif sizeClass == 2 then
    return find2x1(facts, ok, facts.x, facts.z)
  end
  assert(sizeClass == 3, "spot searches name a native size class")
  return find2x2(facts, ok, facts.x, facts.z)
end

-- All four size-class spots, resolved independently from one fact set.
---@param facts SafariPlacement.Facts
---@return table<integer, { valid: boolean, x: integer, z: integer }> spots keyed by size class
function SafariPlacement.spots(facts)
  local spots = {}
  for sizeClass = 0, 3 do
    spots[sizeClass] = SafariPlacement.findSpot(sizeClass, facts)
  end
  return spots
end

-- FieldSystem_CheckSafariObjectPlacement: 0 okay, 1 the standing area
-- is full, 2 water placement is locked for this trainer digit, 3 no
-- room. Land answers okay without any spot; only surfing demands a
-- two-by-two spot.
---@param facts { objectCount: integer, surfing: boolean, trainerId: integer, unlockLevel: integer, spot2x2Valid: boolean }
---@return integer preflight code 0..3
function SafariPlacement.checkPlacement(facts)
  assert(type(facts) == "table", "placement preflight reads its facts")
  if facts.objectCount >= MAX_OBJECTS_PER_AREA then
    return 1
  end
  if facts.surfing ~= true then
    return 0
  end
  assert(type(facts.trainerId) == "number", "placement preflight reads its trainer identity")
  if not waterUnlocked(facts.trainerId, facts.unlockLevel) then
    return 2
  end
  if facts.spot2x2Valid ~= true then
    return 3
  end
  return 0
end

return SafariPlacement
