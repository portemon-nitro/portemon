-- Shared driver for the Ruins of Alph picture-puzzle scenarios: native
-- board geometry, the headless per-open preparation lease, and the
-- production pointer vocabulary. Suites own their scenarios; this rig
-- owns only the driving. The native facts come from the retail puzzle
-- task: the board covers x 32..223 of the touch pane at 32px cells
-- (tile centers x*32+48, z*32+16), the Quit hitbox is x 209..254,
-- y 169..190 ahead of every tile, and a held press becomes a drag on
-- the third held fixed update while an earlier release rotates.

local Assert = require("tests.support.Assert")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")

local Drive = {}

Drive.QUIT_POINT = { x = 231, y = 179 }

---@param moduleName string
---@param missingMessage string
---@return table
function Drive.requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage, 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

---@return table screen state module
function Drive.requireScreenState()
  return Drive.requireFeature(
    "game.hgss.src.alph.AlphPuzzleScreenState",
    "the picture puzzle has no screen controller yet: a chamber puzzle cannot open, take pointer input, or finish"
  )
end

---@return table task module
function Drive.requireTask()
  return Drive.requireFeature(
    "libs.hgss.src.script.tasks.AlphPuzzleTask",
    "the field script has no picture-puzzle task yet: the chamber command cannot block, leave the field, or publish its result"
  )
end

---@return table host module
function Drive.requireHost()
  return Drive.requireFeature(
    "game.hgss.src.alph.AlphPuzzleScriptHost",
    "the field runtime has no picture-puzzle host yet: a chamber puzzle has no live child or solved-flag publication"
  )
end

---@param x integer zero-based board column 0..5
---@param z integer zero-based board row 0..5
---@return integer px, integer py native tile center
function Drive.tileCenter(x, z)
  return x * 32 + 48, z * 32 + 16
end

---@param tileId integer one-based tile id 1..16
---@return integer hx, integer hz home cell of the tile
function Drive.homeOf(tileId)
  local index = tileId - 1
  return (index % 4) + 1, math.floor(index / 4) + 1
end

---@param status table
---@return table view published screen view (the status itself for flat statuses)
function Drive.viewOf(status)
  assert(type(status) == "table", "the picture puzzle publishes its status")
  if type(status.view) == "table" then
    return status.view
  end
  return status
end

---@param screen table
---@return table[] detached tile records in id order
function Drive.tilesOf(screen)
  local view = Drive.viewOf(screen:status())
  local tiles = view.tiles or view.board
  assert(type(tiles) == "table" and #tiles == 16, "the picture puzzle publishes sixteen tiles")
  return tiles
end

---@param screen table
---@param tileId integer
---@return table tile record
function Drive.tileOf(screen, tileId)
  for _, record in ipairs(Drive.tilesOf(screen)) do
    if record.id == tileId then
      return record
    end
  end
  error("the published board has no tile " .. tostring(tileId), 0)
end

---@param screen table
---@return integer? selected tile id
function Drive.selectedOf(screen)
  local view = Drive.viewOf(screen:status())
  return view.selectedTileId or view.selectedId or view.selected
end

---@param screen table
---@return string phase name
function Drive.phaseOf(screen)
  local view = Drive.viewOf(screen:status())
  return tostring(view.phase or view.stage or "")
end

---@param screen table
---@return boolean prompt visible
function Drive.promptVisible(screen)
  local view = Drive.viewOf(screen:status())
  return view.prompt ~= nil and view.prompt.visible ~= false
end

-- The shared prompt's cursor with the retail yes/no numbering:
-- 0 is Yes, 1 is No (the puzzle prompt opens on No).
---@param screen table
---@return integer cursor index
function Drive.promptCursorOf(screen)
  local view = Drive.viewOf(screen:status())
  local prompt = assert(view.prompt, "the quit prompt is showing")
  local cursor = prompt.cursorIndex or prompt.selectedIndex or prompt.cursor
  assert(type(cursor) == "number", "the quit prompt publishes its cursor")
  return cursor
end

---@param screen table
---@param ticks integer
function Drive.stepScreen(screen, ticks)
  for _ = 1, ticks do
    screen:updateFixed({})
  end
end

---@param phase string
---@param pointerId string
---@param x number
---@param y number
---@return table touch event in the scheduler vocabulary
local function touch(phase, pointerId, x, y)
  return { type = "touch", phase = phase, pointerId = pointerId, x = x, y = y }
end
Drive.touch = touch

---@param screen table
---@param pointerId string
---@param x number
---@param y number
function Drive.pointerDown(screen, pointerId, x, y)
  screen:updateFixed({ touch("down", pointerId, x, y) })
end

---@param screen table
---@param pointerId string
---@param x number
---@param y number
function Drive.pointerMove(screen, pointerId, x, y)
  screen:updateFixed({ touch("move", pointerId, x, y) })
end

---@param screen table
---@param pointerId string
---@param x number
---@param y number
function Drive.pointerUp(screen, pointerId, x, y)
  screen:updateFixed({ touch("up", pointerId, x, y) })
end

-- Steps until the screen can take a fresh press: preparation done,
-- entry fade done, no selected tile, rotation, or prompt. A board
-- whose last gesture completed it enters the clear instead of idle;
-- that transition is the settle point for the completing gesture,
-- so the caller still observes the whole clear and fade after it.
---@param screen table
---@return table view settled view
function Drive.waitIdle(screen)
  for _ = 1, 600 do
    local status = screen:status()
    local view = Drive.viewOf(status)
    local phase = Drive.phaseOf(screen)
    local terminal = phase == "done" or phase:find("clear") ~= nil or phase:find("fadeOut") ~= nil
    if terminal then
      return view
    end
    if
      status.preparing ~= true
      and Drive.selectedOf(screen) == nil
      and not Drive.promptVisible(screen)
      and view.animating ~= true
    then
      return view
    end
    screen:updateFixed({})
  end
  error("the picture puzzle never settles to idle input", 0)
end

-- One quick tap on a tile center: press and release inside the hold
-- threshold, which the retail task answers with one rotation step
-- after its eight-step turn animation. Waits for the turn to settle.
---@param screen table
---@param tileId integer
---@param pointerId string?
function Drive.tapTile(screen, tileId, pointerId)
  Drive.waitIdle(screen)
  local record = Drive.tileOf(screen, tileId)
  local x, y = Drive.tileCenter(record.x, record.z)
  local pointer = pointerId or "touch:puzzle"
  Drive.pointerDown(screen, pointer, x, y)
  Drive.pointerUp(screen, pointer, x, y)
  Drive.waitIdle(screen)
end

-- Turns one tile with quick taps until it stands at rotation zero.
---@param screen table
---@param tileId integer
function Drive.rotateHome(screen, tileId)
  for _ = 1, 4 do
    if Drive.tileOf(screen, tileId).rotation == 0 then
      return
    end
    Drive.tapTile(screen, tileId)
  end
  Assert.equal(Drive.tileOf(screen, tileId).rotation, 0, "tile " .. tileId .. " turns back to rotation zero")
end

-- Holds a tile past the third held update, moves the held sample to
-- the target cell center, and releases there: the retail drag drop.
---@param screen table
---@param tileId integer
---@param targetX integer
---@param targetZ integer
---@param pointerId string?
function Drive.dragTile(screen, tileId, targetX, targetZ, pointerId)
  Drive.waitIdle(screen)
  local record = Drive.tileOf(screen, tileId)
  local fromX, fromY = Drive.tileCenter(record.x, record.z)
  local toX, toY = Drive.tileCenter(targetX, targetZ)
  local pointer = pointerId or "touch:puzzle"
  Drive.pointerDown(screen, pointer, fromX, fromY)
  Drive.stepScreen(screen, 3)
  Drive.pointerMove(screen, pointer, toX, toY)
  Drive.stepScreen(screen, 1)
  Drive.pointerUp(screen, pointer, toX, toY)
  Drive.waitIdle(screen)
end

-- Solves the published board through legal drags and tap rotations
-- only, the same gestures a player can make.
---@param screen table
function Drive.solveByGestures(screen)
  for tileId = 1, 16 do
    local record = Drive.tileOf(screen, tileId)
    if not record.immovable then
      local homeX, homeZ = Drive.homeOf(tileId)
      if record.x ~= homeX or record.z ~= homeZ then
        Drive.dragTile(screen, tileId, homeX, homeZ)
      end
      Drive.rotateHome(screen, tileId)
    end
  end
end

---@param sounds string[]
---@param sequence string
---@return integer count
function Drive.cueCount(sounds, sequence)
  local count = 0
  for _, played in ipairs(sounds) do
    if played == sequence then
      count = count + 1
    end
  end
  return count
end

---@param width integer
---@param height integer
---@return table display measurement for a one-pane native host
local function measurement(width, height)
  local ScreenTopology = require("libs.ui.src.ScreenTopology")
  return {
    width = width,
    height = height,
    pixelRatio = 1,
    signature = "alph-puzzle-drive:" .. width .. "x" .. height,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = width, height = height },
      role = "world",
      touch = true,
    }),
  }
end
Drive.measurement = measurement

-- A ready headless per-open lease carrying the renderer trap the
-- other script-owned screens bind in acceptance: the bundle commits
-- whole, drawing through it faults, and every release is counted.
---@return table lease, fun(): integer releases
function Drive.readyLease()
  local releases = 0
  local lease = {
    prepare = function()
      local port = { headlessTrap = true }
      function port.draw()
        error("the headless picture puzzle never draws through its renderer port", 0)
      end
      return { kind = "ready", assets = { renderer = port } }
    end,
    release = function()
      releases = releases + 1
    end,
  }
  return lease, function()
    return releases
  end
end

---@param cause string
---@return table lease, fun(): integer releases
function Drive.failingLease(cause)
  local releases = 0
  local lease = {
    prepare = function()
      return { kind = "failed", error = cause }
    end,
    release = function()
      releases = releases + 1
    end,
  }
  return lease, function()
    return releases
  end
end

-- Opens one puzzle screen at the production screen-state seam with a
-- ready headless lease and a cue recorder. Construction is test
-- plumbing around the authored contract: fresh source board, fixed
-- ticks, semantic sound cues, one terminal result.
---@param puzzleId integer
---@param lease table
---@return table screen, string[] sounds
---@param extraOpts table<string, unknown>? extra screen options (for example a music policy recorder)
function Drive.openScreen(puzzleId, lease, extraOpts)
  local ScreenState = Drive.requireScreenState()
  local AlphPuzzle = require("libs.hgss.src.field.AlphPuzzle")
  local sounds = {}
  local function effect(sequence)
    sounds[#sounds + 1] = sequence
  end
  local opts = {
    puzzleId = puzzleId,
    board = AlphPuzzle.new(puzzleId),
    lease = lease,
    effect = effect,
    inputMode = "touch",
    measureDisplay = function()
      return measurement(256, 192)
    end,
  }
  for key, value in pairs(extraOpts or {}) do
    opts[key] = value
  end
  local screen = ScreenState.new(opts)
  return screen, sounds
end

-- Steps a fresh screen through preparation and the entry fade until
-- it accepts its first press.
---@param screen table
function Drive.enterBoard(screen)
  Drive.waitIdle(screen)
end

-- The live puzzle host on the production runtime, when composition
-- has installed it. Returns nil before that (the chamber script then
-- faults on the unsupported command, which the waits name).
---@param runtime table
---@return table?
function Drive.hostOf(runtime)
  if type(runtime.alphPuzzleHost) == "table" then
    return runtime.alphPuzzleHost
  end
  local scripts = runtime.scripts
  if type(scripts) == "table" and type(scripts.alphPuzzleHost) == "table" then
    return scripts.alphPuzzleHost
  end
  return nil
end

---@param runtime table
---@return boolean
function Drive.hostActive(runtime)
  local host = Drive.hostOf(runtime)
  if host == nil then
    return false
  end
  if type(host.isActive) == "function" then
    return host:isActive() == true
  end
  if type(host.activeHandle) == "function" then
    return host:activeHandle() ~= nil
  end
  return false
end

---@param runtime table
---@return unknown bindingId, fun(): integer releases
function Drive.bindHeadlessPuzzle(runtime)
  local releases = 0
  if type(runtime.bindAlphPuzzlePreparation) ~= "function" then
    return nil, function()
      return releases
    end
  end
  local binding = runtime:bindAlphPuzzlePreparation(function()
    local lease = {
      prepare = function()
        local port = { headlessTrap = true }
        function port.draw()
          error("the headless picture puzzle never draws through its renderer port", 0)
        end
        return { kind = "ready", assets = { renderer = port } }
      end,
      release = function()
        releases = releases + 1
      end,
    }
    return lease
  end)
  return binding, function()
    return releases
  end
end

---@param runtime table
---@param cause string
---@return unknown bindingId, fun(): integer releases
function Drive.bindFailingPuzzle(runtime, cause)
  local releases = 0
  local bind = assert(
    runtime.bindAlphPuzzlePreparation,
    "the field runtime binds the picture-puzzle preparation lease"
  )
  local binding = bind(runtime, function()
    return {
      prepare = function()
        return { kind = "failed", error = cause }
      end,
      release = function()
        releases = releases + 1
      end,
    }
  end)
  return binding, function()
    return releases
  end
end

---@param runtime table
---@param binding unknown
function Drive.unbindPuzzle(runtime, binding)
  if binding ~= nil and type(runtime.unbindAlphPuzzlePreparation) == "function" then
    runtime:unbindAlphPuzzlePreparation(binding)
  end
end

-- The interactive plan pane placement from the host's published
-- presentation plan, or a loud failure naming the missing plan.
---@param host table
---@return table placement
function Drive.interactivePlacement(host)
  local status = assert(host:status(), "the open picture puzzle publishes its status")
  local plan = status.presentation or status.plan or Drive.viewOf(status).presentation
  assert(type(plan) == "table", "the picture puzzle publishes its presented plan")
  for _, pane in ipairs(assert(plan.panes, "the presented plan carries its panes")) do
    if pane.interactive then
      return assert(pane.placement, "the interactive pane carries its placement")
    end
  end
  error("the presented plan has no interactive pane for the picture puzzle", 0)
end

---@param host table
---@param logicalX number
---@param logicalY number
---@return number hostX, number hostY
function Drive.hostPoint(host, logicalX, logicalY)
  local hostX, hostY = LayoutGeometry.logicalToHost(Drive.interactivePlacement(host), logicalX, logicalY)
  assert(hostX ~= nil and hostY ~= nil, "the native puzzle point must be visible")
  return hostX, hostY
end

---@param game table
---@return string[] faults
function Drive.scriptFaults(game)
  local faults = {}
  for _, record in ipairs(game:recordsNamed("script.error")) do
    local payload = record.payload or {}
    faults[#faults + 1] = tostring(payload.scriptId) .. ": " .. tostring(payload.message)
  end
  return faults
end

---@param game table
---@param label string
function Drive.assertNoFaults(game, label)
  local faults = Drive.scriptFaults(game)
  Assert.equal(#faults, 0, (label or "the script") .. " must not fault: " .. table.concat(faults, " | "))
end

-- Steps until the puzzle host owns the field. The chamber script's
-- own fade runs first; a fault names the command that never launched.
---@param game table
---@param scriptId string
---@return table host
function Drive.waitPuzzleOpen(game, scriptId)
  for _ = 1, 720 do
    Drive.assertNoFaults(game, "the chamber puzzle script " .. scriptId)
    Assert.isNil(game.runtime.errorText, "the field must stay healthy while the puzzle opens")
    if Drive.hostActive(game.runtime) then
      return assert(Drive.hostOf(game.runtime))
    end
    game:step()
  end
  error("the picture puzzle for " .. scriptId .. " never opened over the live field", 0)
end

---@param game table
---@param host table
---@param predicate fun(status: table): boolean
---@param label string
---@param budget integer?
---@return table status
function Drive.waitHostStatus(game, host, predicate, label, budget)
  for _ = 1, budget or 360 do
    local status = host:status()
    if status ~= nil and predicate(status) then
      return status
    end
    game:step()
  end
  error("the picture puzzle never reaches " .. label, 0)
end

-- Host-level settled: no preparation, selection, animation, or prompt.
---@param game table
---@param host table
---@return table status
function Drive.waitHostIdle(game, host)
  for _ = 1, 600 do
    if not Drive.hostActive(game.runtime) then
      return {}
    end
    local status = host:status()
    if status ~= nil then
      local view = Drive.viewOf(status)
      local phase = tostring(view.phase or view.stage or "")
      if phase == "done" or phase:find("clear") ~= nil or phase:find("fadeOut") ~= nil then
        return status
      end
      if
        status.preparing ~= true
        and view.selectedTileId == nil
        and view.selected == nil
        and view.animating ~= true
      then
        return status
      end
    end
    game:step()
  end
  error("the picture puzzle never settles to idle input", 0)
end

local POINTER = "acceptance:alph-puzzle:pointer"

---@param game table
---@param host table
---@param logicalX number
---@param logicalY number
function Drive.hostPointerDown(game, host, logicalX, logicalY)
  local x, y = Drive.hostPoint(host, logicalX, logicalY)
  game.runtime.input:pointerDown(POINTER, x, y)
  game:step()
end

---@param game table
---@param host table
---@param logicalX number
---@param logicalY number
function Drive.hostPointerMove(game, host, logicalX, logicalY)
  local x, y = Drive.hostPoint(host, logicalX, logicalY)
  game.runtime.input:pointerMove(POINTER, x, y)
  game:step()
end

---@param game table
---@param host table
---@param logicalX number
---@param logicalY number
function Drive.hostPointerUp(game, host, logicalX, logicalY)
  local x, y = Drive.hostPoint(host, logicalX, logicalY)
  game.runtime.input:pointerUp(POINTER, x, y)
  game:step()
end

---@param game table
---@param host table
---@param tileId integer
function Drive.hostTapTile(game, host, tileId)
  Drive.waitHostIdle(game, host)
  local status = host:status()
  local tiles = Drive.viewOf(status).tiles or Drive.viewOf(status).board
  local record = nil
  for _, candidate in ipairs(assert(tiles, "the puzzle publishes its board")) do
    if candidate.id == tileId then
      record = candidate
    end
  end
  record = assert(record, "the published board carries tile " .. tileId)
  local x, y = Drive.tileCenter(record.x, record.z)
  Drive.hostPointerDown(game, host, x, y)
  Drive.hostPointerUp(game, host, x, y)
  Drive.waitHostIdle(game, host)
end

---@param game table
---@param host table
---@param tileId integer
function Drive.hostRotateHome(game, host, tileId)
  for _ = 1, 4 do
    local status = host:status()
    local tiles = Drive.viewOf(status).tiles or Drive.viewOf(status).board
    local rotation = nil
    for _, candidate in ipairs(assert(tiles, "the puzzle publishes its board")) do
      if candidate.id == tileId then
        rotation = candidate.rotation
      end
    end
    if rotation == 0 then
      return
    end
    Drive.hostTapTile(game, host, tileId)
  end
end

---@param game table
---@param host table
---@param tileId integer
---@param targetX integer
---@param targetZ integer
function Drive.hostDragTile(game, host, tileId, targetX, targetZ)
  Drive.waitHostIdle(game, host)
  local status = host:status()
  local tiles = Drive.viewOf(status).tiles or Drive.viewOf(status).board
  local record = nil
  for _, candidate in ipairs(assert(tiles, "the puzzle publishes its board")) do
    if candidate.id == tileId then
      record = candidate
    end
  end
  record = assert(record, "the published board carries tile " .. tileId)
  local fromX, fromY = Drive.tileCenter(record.x, record.z)
  local toX, toY = Drive.tileCenter(targetX, targetZ)
  Drive.hostPointerDown(game, host, fromX, fromY)
  game:step()
  game:step()
  game:step()
  Drive.hostPointerMove(game, host, toX, toY)
  game:step()
  Drive.hostPointerUp(game, host, toX, toY)
  Drive.waitHostIdle(game, host)
end

-- Solves the live board through production pointer gestures only.
---@param game table
---@param host table
function Drive.hostSolve(game, host)
  for tileId = 1, 16 do
    local status = host:status()
    local tiles = Drive.viewOf(status).tiles or Drive.viewOf(status).board
    assert(tiles ~= nil, "the puzzle publishes its board")
    local record = nil
    for _, candidate in ipairs(tiles) do
      if candidate.id == tileId then
        record = candidate
      end
    end
    record = assert(record, "the published board carries tile " .. tileId)
    if not record.immovable then
      local homeX, homeZ = Drive.homeOf(tileId)
      if record.x ~= homeX or record.z ~= homeZ then
        Drive.hostDragTile(game, host, tileId, homeX, homeZ)
      end
      Drive.hostRotateHome(game, host, tileId)
    end
  end
  -- Settle through the clear pulse and closing fade until the task
  -- has closed the child and published the terminal result.
  for _ = 1, 600 do
    if not Drive.hostActive(game.runtime) then
      return
    end
    game:step()
  end
  error("the solved puzzle never closes its child", 0)
end

-- Answers the shared quit prompt through production keyboard edges:
-- vertical navigation toggles the choice (the prompt opens on No),
-- confirm latches it.
---@param game table
---@param host table
---@param answer string "yes" or "no"
function Drive.answerPrompt(game, host, answer)
  Drive.waitHostStatus(game, host, function(status)
    local view = Drive.viewOf(status)
    return view.prompt ~= nil and view.prompt.visible ~= false
  end, "the quit confirmation prompt")
  local view = Drive.viewOf(host:status())
  Assert.equal(view.prompt.cursorIndex or view.prompt.selectedIndex, 1, "the quit prompt opens on No")
  if answer == "yes" then
    game.runtime:press("south")
    game:step()
    game.runtime:release("south")
    game:step()
  end
  game.runtime:pressAction()
  game:step()
  game.runtime:releaseAction()
  -- The answer latches behind the retail confirmation blink: wait
  -- it out here so callers never pump fresh edges into the ending
  -- fade and restore.
  Drive.waitHostStatus(game, host, function(status)
    local view = Drive.viewOf(status)
    return view.prompt == nil or view.prompt.visible == false
  end, "the quit prompt confirmation blink")
end

return Drive
