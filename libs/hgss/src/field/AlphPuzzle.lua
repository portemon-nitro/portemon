-- The Ruins of Alph sliding-tile board as a semantic owner: one transient
-- board built from a source opening layout (alph_puzzle.c dAlphPuzzles),
-- sixteen indexed tiles on a six-by-six grid with rotations and immovable
-- markers. Moves refuse corners, occupied cells, and off-board targets
-- without mutating the board; rotation advances one step at a time. A
-- board is solved exactly when every tile stands in its central cell at
-- rotation zero. Finishing reports the solved result only after that
-- exact solution; quitting retires the board unsolved. No input, flags,
-- or rendering live here: publishing the puzzle flag stays with the
-- caller's real completion.

local AlphPuzzle = {}
AlphPuzzle.__index = AlphPuzzle

---@class AlphPuzzle.Tile
---@field id integer 1-based tile index
---@field x integer zero-based board column 0..5
---@field z integer zero-based board row 0..5
---@field rotation integer orientation 0..3
---@field immovable boolean

-- Source opening layouts in tile-id order: { x, z, rotation, immovable }.
-- The Ho-Oh table lists tile 5 twice; initialization writes each entry in
-- order, so the later entry stands: tile 5 opens movable at (1, 5).
---@type table<integer, table<integer, { [1]: integer, [2]: integer, [3]: integer, [4]: boolean }>>
local LAYOUTS = {
  [0] = {
    { 1, 1, 0, true },
    { 0, 4, 3, false },
    { 3, 1, 0, true },
    { 4, 1, 0, true },
    { 1, 2, 0, true },
    { 0, 1, 1, false },
    { 3, 2, 0, true },
    { 4, 2, 0, true },
    { 4, 5, 1, false },
    { 2, 3, 0, true },
    { 5, 2, 2, false },
    { 4, 3, 0, true },
    { 1, 4, 0, true },
    { 2, 4, 0, true },
    { 3, 4, 0, true },
    { 4, 4, 0, true },
  },
  [1] = {
    { 2, 5, 2, false },
    { 0, 3, 3, false },
    { 3, 1, 0, true },
    { 4, 1, 0, true },
    { 4, 5, 1, false },
    { 5, 4, 2, false },
    { 3, 2, 0, true },
    { 4, 2, 0, true },
    { 1, 3, 0, true },
    { 1, 0, 3, false },
    { 3, 3, 0, true },
    { 4, 3, 0, true },
    { 1, 4, 0, true },
    { 3, 0, 2, false },
    { 3, 4, 0, true },
    { 5, 2, 3, false },
  },
  [2] = {
    { 0, 4, 3, false },
    { 2, 1, 0, true },
    { 3, 1, 0, true },
    { 4, 1, 0, true },
    { 1, 2, 0, true },
    { 2, 2, 0, true },
    { 1, 5, 2, false },
    { 0, 3, 0, false },
    { 0, 1, 0, false },
    { 4, 0, 0, false },
    { 2, 0, 1, false },
    { 2, 5, 1, false },
    { 5, 3, 3, false },
    { 5, 2, 2, false },
    { 3, 4, 0, true },
    { 4, 4, 0, true },
  },
  [3] = {
    { 4, 0, 3, false },
    { 0, 3, 3, false },
    { 3, 1, 0, true },
    { 4, 1, 0, true },
    { 1, 5, 2, false },
    { 2, 2, 0, true },
    { 3, 2, 0, true },
    { 2, 5, 1, false },
    { 2, 0, 0, false },
    { 5, 2, 3, false },
    { 5, 4, 3, false },
    { 4, 3, 0, true },
    { 0, 2, 2, false },
    { 3, 0, 3, false },
    { 0, 1, 2, false },
    { 4, 4, 0, true },
  },
}

---@class AlphPuzzle
---@field private _puzzleId integer source puzzle index 0..3
---@field private _tiles AlphPuzzle.Tile[] tiles in id order
---@field private _retired boolean terminal boards refuse every action
---@field snapshot fun(self: AlphPuzzle): AlphPuzzle.Tile[] detached tile records in id order
---@field move fun(self: AlphPuzzle, tileId: integer, x: integer, z: integer): boolean carry one movable tile to a board cell
---@field rotate fun(self: AlphPuzzle, tileId: integer): boolean turn one movable tile one source step
---@field isSolved fun(self: AlphPuzzle): boolean every tile home at rotation zero
---@field finish fun(self: AlphPuzzle): { puzzleId: integer, solved: boolean }? solved result only after the exact solution
---@field quit fun(self: AlphPuzzle): { puzzleId: integer, solved: boolean }? retire the board unsolved

---@param puzzleId integer source puzzle index 0..3
---@return AlphPuzzle
function AlphPuzzle.new(puzzleId)
  assert(
    type(puzzleId) == "number" and puzzleId % 1 == 0 and puzzleId >= 0 and puzzleId <= 3,
    "puzzle identity is a source puzzle index 0..3"
  )
  local tiles = {}
  for index, entry in ipairs(LAYOUTS[puzzleId]) do
    tiles[index] = {
      id = index,
      x = entry[1],
      z = entry[2],
      rotation = entry[3],
      immovable = entry[4],
    }
  end
  return setmetatable({ _puzzleId = puzzleId, _tiles = tiles, _retired = false }, AlphPuzzle)
end

---@return AlphPuzzle.Tile[] detached tile records in id order
function AlphPuzzle:snapshot()
  local out = {}
  for index, tile in ipairs(self._tiles) do
    out[index] = {
      id = tile.id,
      x = tile.x,
      z = tile.z,
      rotation = tile.rotation,
      immovable = tile.immovable,
    }
  end
  return out
end

---@param tileId unknown
---@return AlphPuzzle.Tile?
local function tileById(self, tileId)
  if type(tileId) ~= "number" or tileId % 1 ~= 0 or tileId < 1 or tileId > 16 then
    return nil
  end
  return self._tiles[tileId]
end

-- Carries one movable tile to a board cell. Corners, occupied cells, and
-- off-board targets refuse without mutating the board; the held tile's own
-- cell stays legal.
---@param tileId integer
---@param x integer zero-based board column 0..5
---@param z integer zero-based board row 0..5
---@return boolean
function AlphPuzzle:move(tileId, x, z)
  if self._retired then
    return false
  end
  local tile = tileById(self, tileId)
  if tile == nil or tile.immovable then
    return false
  end
  if type(x) ~= "number" or x % 1 ~= 0 or x < 0 or x > 5 then
    return false
  end
  if type(z) ~= "number" or z % 1 ~= 0 or z < 0 or z > 5 then
    return false
  end
  if (x == 0 or x == 5) and (z == 0 or z == 5) then
    return false
  end
  for _, other in ipairs(self._tiles) do
    if other.id ~= tile.id and other.x == x and other.z == z then
      return false
    end
  end
  tile.x = x
  tile.z = z
  return true
end

-- Turns one movable tile one source step; four turns return to the opening
-- orientation.
---@param tileId integer
---@return boolean
function AlphPuzzle:rotate(tileId)
  if self._retired then
    return false
  end
  local tile = tileById(self, tileId)
  if tile == nil or tile.immovable then
    return false
  end
  tile.rotation = (tile.rotation + 1) % 4
  return true
end

---@return boolean
function AlphPuzzle:isSolved()
  for _, tile in ipairs(self._tiles) do
    local index = tile.id - 1
    if tile.rotation ~= 0 or tile.x ~= (index % 4) + 1 or tile.z ~= math.floor(index / 4) + 1 then
      return false
    end
  end
  return true
end

-- Reports the solved result only after the exact solution; an early finish
-- changes nothing and the board stays live.
---@return { puzzleId: integer, solved: boolean }?
function AlphPuzzle:finish()
  if self._retired or not self:isSolved() then
    return nil
  end
  self._retired = true
  return { puzzleId = self._puzzleId, solved = true }
end

-- Retires the board unsolved; no incomplete board is ever persisted.
---@return { puzzleId: integer, solved: boolean }?
function AlphPuzzle:quit()
  if self._retired then
    return nil
  end
  self._retired = true
  return { puzzleId = self._puzzleId, solved = false }
end

return AlphPuzzle
