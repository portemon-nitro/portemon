-- The four Ruins of Alph sliding-tile boards as a pure domain owner: each
-- board opens on its source layout from the native puzzle data, immovable
-- tiles never take a move or a rotation, destinations refuse corners and
-- occupied cells without mutating the board, rotation cycles through the
-- four source orientations, and a board is solved exactly when every tile
-- sits in its central position at rotation zero. Quitting retires the
-- board unsolved; finishing before the solution changes nothing. No input,
-- flags, or rendering live here: the solved result is a value the caller's
-- real completion publishes.

local Assert = require("tests.support.Assert")

local T = {}

local PUZZLE_MODULE = "libs.hgss.src.field.AlphPuzzle"

---@param behavior string
---@return table
local function requirePuzzle(behavior)
  local ok, loaded = pcall(require, PUZZLE_MODULE)
  Assert.isTrue(ok, "missing puzzle board owner: " .. behavior)
  return assert(loaded)
end

-- The source opening layouts, one row per tile id in order:
-- { x, z, rotation, immovable }. The fourth board lists tile 5 twice in the
-- native table; initialization keeps the later entry, so tile 5 opens at
-- its second listed cell as a movable tile.
local LAYOUTS = {
  [0] = {
    { 1, 1, 0, true }, { 0, 4, 3, false }, { 3, 1, 0, true }, { 4, 1, 0, true },
    { 1, 2, 0, true }, { 0, 1, 1, false }, { 3, 2, 0, true }, { 4, 2, 0, true },
    { 4, 5, 1, false }, { 2, 3, 0, true }, { 5, 2, 2, false }, { 4, 3, 0, true },
    { 1, 4, 0, true }, { 2, 4, 0, true }, { 3, 4, 0, true }, { 4, 4, 0, true },
  },
  [1] = {
    { 2, 5, 2, false }, { 0, 3, 3, false }, { 3, 1, 0, true }, { 4, 1, 0, true },
    { 4, 5, 1, false }, { 5, 4, 2, false }, { 3, 2, 0, true }, { 4, 2, 0, true },
    { 1, 3, 0, true }, { 1, 0, 3, false }, { 3, 3, 0, true }, { 4, 3, 0, true },
    { 1, 4, 0, true }, { 3, 0, 2, false }, { 3, 4, 0, true }, { 5, 2, 3, false },
  },
  [2] = {
    { 0, 4, 3, false }, { 2, 1, 0, true }, { 3, 1, 0, true }, { 4, 1, 0, true },
    { 1, 2, 0, true }, { 2, 2, 0, true }, { 1, 5, 2, false }, { 0, 3, 0, false },
    { 0, 1, 0, false }, { 4, 0, 0, false }, { 2, 0, 1, false }, { 2, 5, 1, false },
    { 5, 3, 3, false }, { 5, 2, 2, false }, { 3, 4, 0, true }, { 4, 4, 0, true },
  },
  [3] = {
    { 4, 0, 3, false }, { 0, 3, 3, false }, { 3, 1, 0, true }, { 4, 1, 0, true },
    { 1, 5, 2, false }, { 2, 2, 0, true }, { 3, 2, 0, true }, { 2, 5, 1, false },
    { 2, 0, 0, false }, { 5, 2, 3, false }, { 5, 4, 3, false }, { 4, 3, 0, true },
    { 0, 2, 2, false }, { 3, 0, 3, false }, { 0, 1, 2, false }, { 4, 4, 0, true },
  },
}

---@param board table
---@param tileId integer
---@return table
local function tile(board, tileId)
  for _, record in ipairs(board:snapshot()) do
    if record.id == tileId then
      return record
    end
  end
  error("no tile " .. tostring(tileId) .. " on the board", 0)
end

function T.each_board_opens_on_its_source_layout()
  local Puzzle = requirePuzzle("the four source tile boards")
  for puzzleId = 0, 3 do
    local board = Puzzle.new(puzzleId)
    local snapshot = board:snapshot()
    Assert.equal(#snapshot, 16, "puzzle " .. puzzleId .. " carries sixteen tiles")
    for index, expected in ipairs(LAYOUTS[puzzleId]) do
      Assert.deepEqual(
        snapshot[index],
        { id = index, x = expected[1], z = expected[2], rotation = expected[3], immovable = expected[4] },
        "puzzle " .. puzzleId .. " tile " .. index .. " opens on its source cell"
      )
    end
    Assert.isFalse(board:isSolved(), "puzzle " .. puzzleId .. " never opens solved")
  end
end

function T.snapshot_is_detached_from_the_board()
  local Puzzle = requirePuzzle("detached board snapshots")
  local board = Puzzle.new(0)
  local snapshot = board:snapshot()
  snapshot[6].x = 9
  snapshot[6].rotation = 0
  Assert.deepEqual(
    tile(board, 6),
    { id = 6, x = 0, z = 1, rotation = 1, immovable = false },
    "mutating a snapshot never reaches the board"
  )
end

function T.immovable_tiles_refuse_moves_and_rotations_without_mutation()
  local Puzzle = requirePuzzle("immovable tile refusals")
  local board = Puzzle.new(0)
  Assert.isFalse(board:move(1, 2, 1), "an immovable tile cannot be carried away")
  Assert.isFalse(board:rotate(1), "an immovable tile cannot turn")
  Assert.deepEqual(
    tile(board, 1),
    { id = 1, x = 1, z = 1, rotation = 0, immovable = true },
    "a refused immovable action leaves the tile untouched"
  )
end

function T.forbidden_destinations_refuse_without_mutation()
  local Puzzle = requirePuzzle("destination refusals")
  local board = Puzzle.new(0)
  for _, corner in ipairs({ { 0, 0 }, { 5, 0 }, { 0, 5 }, { 5, 5 } }) do
    Assert.isFalse(board:move(6, corner[1], corner[2]), "a corner refuses the held tile")
  end
  Assert.isFalse(board:move(6, 1, 1), "an occupied cell refuses the held tile")
  Assert.isFalse(board:move(6, 6, 1), "the board edge refuses the held tile")
  Assert.isFalse(board:move(6, 1, 6), "the board edge refuses the held tile")
  Assert.isFalse(board:move(6, -1, 1), "off-board refuses the held tile")
  Assert.deepEqual(
    tile(board, 6),
    { id = 6, x = 0, z = 1, rotation = 1, immovable = false },
    "refused destinations leave the held tile in place"
  )
  Assert.isTrue(board:move(6, 0, 1), "the held tile's own cell stays legal")
  Assert.deepEqual(
    tile(board, 6),
    { id = 6, x = 0, z = 1, rotation = 1, immovable = false },
    "returning to the own cell changes nothing"
  )
end

function T.rotation_cycles_through_the_four_orientations()
  local Puzzle = requirePuzzle("tile rotation")
  local board = Puzzle.new(0)
  Assert.equal(tile(board, 6).rotation, 1, "tile 6 opens one step turned")
  for _, expected in ipairs({ 2, 3, 0, 1 }) do
    Assert.isTrue(board:rotate(6), "a movable tile turns")
    Assert.equal(tile(board, 6).rotation, expected, "rotation advances one step")
  end
end

-- The legitimate solve: every movable tile travels to its central cell and
-- turns back to rotation zero, immovable tiles already standing solved.
---@param board table
local function solve(board)
  for tileId = 1, 16 do
    local record = tile(board, tileId)
    if not record.immovable then
      local homeX = ((tileId - 1) % 4) + 1
      local homeZ = math.floor((tileId - 1) / 4) + 1
      Assert.isTrue(board:move(tileId, homeX, homeZ), "tile " .. tileId .. " reaches its home cell")
      while tile(board, tileId).rotation ~= 0 do
        Assert.isTrue(board:rotate(tileId), "tile " .. tileId .. " turns home")
      end
    end
  end
end

function T.only_the_exact_solution_finishes_solved()
  local Puzzle = requirePuzzle("the solved predicate")
  for puzzleId = 0, 3 do
    local board = Puzzle.new(puzzleId)
    solve(board)
    Assert.isTrue(board:isSolved(), "puzzle " .. puzzleId .. " solves when every tile stands home")
    Assert.deepEqual(
      board:finish(),
      { puzzleId = puzzleId, solved = true },
      "a finished solution reports its puzzle solved"
    )
    Assert.isFalse(board:move(1, 1, 1), "a finished board refuses further moves")
    Assert.isFalse(board:rotate(1), "a finished board refuses further turns")
  end
end

function T.a_tile_home_but_turned_is_not_solved()
  local Puzzle = requirePuzzle("rotation in the solved predicate")
  local board = Puzzle.new(0)
  -- Tile 6 belongs at (2, 2); park it there still turned, solve every other
  -- movable tile around it, and the board stays unsolved until it turns.
  Assert.isTrue(board:move(6, 2, 2), "tile 6 reaches its home cell turned")
  for tileId = 1, 16 do
    local record = tile(board, tileId)
    if not record.immovable and tileId ~= 6 then
      local homeX = ((tileId - 1) % 4) + 1
      local homeZ = math.floor((tileId - 1) / 4) + 1
      Assert.isTrue(board:move(tileId, homeX, homeZ), "tile " .. tileId .. " reaches its home cell")
      while tile(board, tileId).rotation ~= 0 do
        Assert.isTrue(board:rotate(tileId), "tile " .. tileId .. " turns home")
      end
    end
  end
  Assert.isFalse(board:isSolved(), "one turned tile keeps the board unsolved")
  while tile(board, 6).rotation ~= 0 do
    Assert.isTrue(board:rotate(6), "the turned tile turns home")
  end
  Assert.isTrue(board:isSolved(), "the last turn completes the solution")
end

function T.finishing_early_changes_nothing()
  local Puzzle = requirePuzzle("early finish refusal")
  local board = Puzzle.new(0)
  Assert.isNil(board:finish(), "an unsolved board cannot finish solved")
  Assert.isTrue(board:move(6, 2, 1), "the board stays live after an early finish")
  Assert.isFalse(board:isSolved(), "the early finish grants no solution")
end

function T.quitting_retires_the_board_unsolved()
  local Puzzle = requirePuzzle("quit semantics")
  local board = Puzzle.new(2)
  Assert.isTrue(board:move(11, 0, 0) == false, "a corner still refuses before the quit")
  Assert.isTrue(board:move(11, 3, 3), "a partial move lands before the quit")
  Assert.deepEqual(board:quit(), { puzzleId = 2, solved = false }, "quitting reports the board unsolved")
  Assert.isFalse(board:move(11, 2, 0), "a retired board refuses moves")
  Assert.isFalse(board:rotate(11), "a retired board refuses turns")
  Assert.isNil(board:finish(), "a retired board can never finish solved")
end

function T.unknown_puzzles_are_rejected()
  local Puzzle = requirePuzzle("puzzle identity validation")
  Assert.throws(function()
    Puzzle.new(4)
  end, "a fifth puzzle does not exist")
  Assert.throws(function()
    Puzzle.new(-1)
  end, "a negative puzzle does not exist")
end

return { tests = T }
