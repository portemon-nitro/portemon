-- Shared driver for the Safari area-customizer acceptance journeys:
-- boots no games itself, only translates the native button vocabulary
-- (confirm, cancel, directional cursor movement) into production input
-- edges and waits on the production host's published view. Suites own
-- their scenarios; this rig owns only the driving. The view vocabulary
-- is the native one: stage names follow the retail state machine
-- (selectSlot, slotMenu, selectArea, confirmArea, moveArea), slots and
-- area types are zero-based, and animation gates input until settled.

local Assert = require("tests.support.Assert")

local Drive = {}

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

-- Requires the script-integration owners together: the single
-- script-owned customizer host and its blocking task. The failure
-- names the missing behavior, never a module path.
---@return table host module, table task module
function Drive.requireScriptModules()
  local Host = Drive.requireFeature(
    "game.hgss.src.safari.SafariAreaCustomizerScriptHost",
    "the field script has no safari area customizer host yet: opcode 716 cannot open the native editor or own its lifetime"
  )
  local Task = Drive.requireFeature(
    "libs.hgss.src.script.tasks.SafariAreaCustomizerTask",
    "the field script has no safari area customizer task yet: opcode 716 cannot leave the field, wait on the editor, or publish its result"
  )
  return Host, Task
end

-- Binds the headless preparation lease: the acceptance runtime never
-- realizes GPU images, so the customizer commits a ready bundle carrying
-- the same renderer draw port production uses, with drawing trapped, at
-- the field preparation seam instead of the real image pool. The trap
-- stands in for the GPU-owned bundle only; input, lifecycle, commits,
-- and flag publication stay production. Returns the binding identity
-- and a release counter proving every per-open lease releases once.
---@param runtime table
---@param exitHitMask string[]? dense Cancel admission rows for the committed bundle; defaults to fully opaque
---@return unknown bindingId, fun(): integer releases
function Drive.bindHeadlessCustomizer(runtime, exitHitMask)
  local releases = 0
  local bind =
    assert(runtime.bindSafariAreaCustomizerPreparation, "the field runtime binds the area customizer preparation lease")
  local binding = bind(runtime, function()
    return {
      prepare = function()
        local port = { headlessTrap = true }
        function port.draw()
          error("the headless area customizer never draws through its renderer port", 0)
        end
        -- menuWidthTiles mirrors the measured-width field the
        -- production bundle commits with (the slot-menu plan admits
        -- only against it); the trap never draws. The mask mirrors
        -- the committed manifest field the screen guards Cancel
        -- with, so pointer journeys can pin opaque pixels exactly.
        local mask = exitHitMask
        if mask == nil then
          mask = {}
          for row = 1, 24 do
            mask[row] = string.rep("1", 64)
          end
        end
        return {
          kind = "ready",
          assets = { renderer = port, menuWidthTiles = 10, manifest = { exitHitMask = mask } },
        }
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

-- Binds a preparation lease that always fails with the given cause, so a
-- journey can prove a failed candidate publishes nothing.
---@param runtime table
---@param cause string
---@return unknown bindingId, fun(): integer releases
function Drive.bindFailingCustomizer(runtime, cause)
  local releases = 0
  local bind =
    assert(runtime.bindSafariAreaCustomizerPreparation, "the field runtime binds the area customizer preparation lease")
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

local DIRECTIONS = { up = "north", down = "south", left = "west", right = "east" }

-- Drives semantic editor events through the same production input
-- edges the modal flows consume: action, cancel, and direction presses
-- with one settled tick each. No fixed sleeps and no direct screen
-- calls; the script-owned host stays the only update lane.
---@param game table
---@param events table[]
function Drive.send(game, events)
  for _, event in ipairs(events) do
    if event.type == "confirm" then
      game.runtime:pressAction("acceptance")
      game:step()
      game.runtime:releaseAction("acceptance")
    elseif event.type == "cancel" then
      game.runtime:pressCancel("acceptance")
      game:step()
      game.runtime:releaseCancel("acceptance")
    elseif event.type == "navigate" then
      local direction = assert(DIRECTIONS[event.direction], "customizer navigation names up, down, left, or right")
      game.runtime:press(direction, "acceptance")
      game:step()
      game.runtime:release(direction, "acceptance")
    elseif event.type == "button" then
      local input = assert(game.runtime.input, "the field runtime exposes its UI input owner")
      input:pressUiButton(event.button, "acceptance")
      game:step()
      input:releaseUiButton(event.button, "acceptance")
    else
      game:step()
    end
  end
end

-- The single script-owned customizer host composed into the field.
---@param game table
---@return table host
function Drive.hostOf(game)
  return assert(
    game.runtime.safariAreaCustomizerScriptHost,
    "the field runtime composes the single script-owned area customizer host before any worker script runs"
  )
end

---@param host table
---@return table view
local function viewOf(host)
  local status = host:status()
  assert(status ~= nil and status.view ~= nil, "the open customizer publishes its view")
  return status.view
end
Drive.viewOf = viewOf

-- Steps the production runtime until the customizer owns a pending
-- child. The child opens on its own after the script's dialogue and
-- fade; no input is needed to reach this boundary.
---@param game table
---@param budget integer?
---@return table host
function Drive.waitEditorOpen(game, budget)
  local host = Drive.hostOf(game)
  for _ = 1, budget or 480 do
    if host:isActive() then
      return host
    end
    -- The worker greeting is ordinary modal dialogue: it advances on
    -- the same action press the retail player gives it. The press is
    -- issued only while that dialogue is modal (never as a bare field
    -- interact), and the loop re-checks ownership before every tick,
    -- so no edge can leak into the freshly opened editor.
    if game:snapshot().dialogue.modal then
      game.runtime:pressAction("acceptance")
      game:step()
      game.runtime:releaseAction("acceptance")
    else
      game:step()
    end
  end
  error("the worker script never opened its area customizer", 0)
end

-- Steps until preparation completes and the editor accepts input.
---@param game table
---@param host table
---@param budget integer?
---@return table status
function Drive.waitEditorReady(game, host, budget)
  for _ = 1, budget or 240 do
    local status = host:status()
    if status ~= nil and status.preparing == false then
      return status
    end
    game:step()
  end
  local status = host:status()
  local detail = "no status"
  if status ~= nil then
    detail = "preparing=" .. tostring(status.preparing)
  end
  error("the area customizer never becomes ready for input (" .. detail .. ")", 0)
end

-- Steps until the published view satisfies the predicate, feeding no
-- input: animations and fades settle on their own fixed clocks.
---@param game table
---@param host table
---@param label string
---@param predicate fun(view: table): boolean
---@param budget integer?
---@return table view
function Drive.waitView(game, host, label, predicate, budget)
  for _ = 1, budget or 240 do
    local view = viewOf(host)
    if predicate(view) then
      return view
    end
    game:step()
  end
  local view = viewOf(host)
  error(
    "the area customizer never reaches "
      .. label
      .. " (stage="
      .. tostring(view.stage)
      .. ", slot="
      .. tostring(view.selectedSlot)
      .. ", cursor="
      .. tostring(view.cursorPos)
      .. ", page="
      .. tostring(view.page)
      .. ")",
    0
  )
end

-- Steps until no page scroll, swap, or fade animation gates input
-- and no latched prompt choice is still blinking toward publication:
-- the customizer's own animating flag does not cover the shared
-- prompt's confirmation interval or the six-step input-free entry
-- fade, so every gate must read settled before input is sent.
---@param game table
---@param host table
---@return table view
function Drive.waitSettled(game, host)
  return Drive.waitView(game, host, "a settled customizer frame", function(view)
    local status = host:status()
    local fadingIn = status ~= nil and status.brightness ~= nil and view.exiting ~= true
    return view.animating == false
      and not (view.prompt ~= nil and view.prompt.pending == true)
      and view.menuLatchedIndex == nil
      and not fadingIn
  end)
end

---@param game table
---@param host table
---@param direction string
local function navigate(game, host, direction)
  Drive.send(game, { { type = "navigate", direction = direction } })
  Drive.waitSettled(game, host)
end

-- Walks the 3x2 slot cursor with native wrap: right and left cycle the
-- column within the row, down and up toggle the row.
---@param game table
---@param host table
---@param slot integer 0..5
---@return table view
function Drive.focusSlot(game, host, slot)
  local view = Drive.waitSettled(game, host)
  Assert.equal(view.stage, "selectSlot", "slot focus starts from the slot stage")
  local targetColumn, targetRow = slot % 3, math.floor(slot / 3)
  local column, row = view.selectedSlot % 3, math.floor(view.selectedSlot / 3)
  while column < targetColumn do
    navigate(game, host, "right")
    column = column + 1
  end
  while column > targetColumn do
    navigate(game, host, "left")
    column = column - 1
  end
  if row ~= targetRow then
    navigate(game, host, "down")
  end
  view = viewOf(host)
  Assert.equal(view.selectedSlot, slot, "the slot cursor reaches its slot")
  return view
end

-- Opens the native slot menu (replace, move, cancel) on a slot.
---@param game table
---@param host table
---@param slot integer
---@return table view
function Drive.openSlotMenu(game, host, slot)
  Drive.focusSlot(game, host, slot)
  Drive.send(game, { { type = "confirm" } })
  return Drive.waitView(game, host, "the slot menu", function(view)
    return view.stage == "slotMenu"
  end)
end

-- Chooses one slot-menu row by index (0 replace, 1 move, 2 cancel),
-- the order the native menu items are appended in.
---@param game table
---@param host table
---@param index integer
function Drive.chooseSlotMenu(game, host, index)
  for _ = 1, index do
    Drive.send(game, { { type = "navigate", direction = "down" } })
  end
  Drive.send(game, { { type = "confirm" } })
end

-- Moves the area cursor to one of the twelve area types over the
-- native button handler: horizontal edges cycle inside the two
-- picture rows and turn the page only at the row-1 right / row-0
-- left boundaries (the cursor never wraps from page 1), so reaching
-- an earlier page walks back through that boundary. Every press
-- settles (page-change animations and any prompt blink included)
-- before the next direction is chosen from the published view.
---@param game table
---@param host table
---@param areaType integer 0..11
---@return table view
function Drive.focusArea(game, host, areaType)
  local targetPage, targetCursor = math.floor(areaType / 6), areaType % 6
  local targetColumn, targetRow = targetCursor % 3, math.floor(targetCursor / 3)
  local view = Drive.waitSettled(game, host)
  Assert.equal(view.stage, "selectArea", "area focus starts from the area stage")
  for _ = 1, 64 do
    view = viewOf(host)
    if view.page == targetPage and view.cursorPos == targetCursor then
      return view
    end
    local column, row = view.cursorPos % 3, math.floor(view.cursorPos / 3)
    local direction
    if view.page < targetPage then
      -- Reach the row-1 right edge, whose right press turns the page.
      if row == 2 then
        direction = "up"
      elseif row == 0 and column == 2 then
        direction = "right"
      elseif column < 2 then
        direction = "right"
      elseif row == 0 then
        direction = "down"
      else
        direction = "right"
      end
    elseif view.page > targetPage then
      -- Reach the row-0 left edge, whose left press turns back a page.
      if row == 2 then
        direction = "down"
      elseif row == 1 and column == 0 then
        direction = "up"
      elseif column > 0 then
        direction = "left"
      else
        direction = "left"
      end
    elseif row == 2 then
      direction = "up"
    elseif column < targetColumn then
      direction = "right"
    elseif column > targetColumn then
      direction = "left"
    elseif row < targetRow then
      direction = "down"
    else
      direction = "up"
    end
    navigate(game, host, direction)
  end
  error("the area cursor never reaches area type " .. areaType, 0)
end

-- Confirms the currently focused candidate through the shared
-- prompt's own vocabulary: vertical navigation toggles the choice
-- (horizontal presses do nothing there) and the confirming press
-- latches through its blink before the result publishes. Answering
-- "yes" applies the replacement and scrolls back to the slots;
-- answering "no" returns to the area stage with the slot record
-- unchanged, which this helper asserts from the published draft.
---@param game table
---@param host table
---@param answer string "yes" or "no"
---@return table view
function Drive.confirmCandidate(game, host, answer)
  local before = Drive.waitSettled(game, host)
  Assert.equal(before.stage, "selectArea", "confirmation starts from the area stage")
  Assert.isTrue(answer == "yes" or answer == "no", "the confirmation answers yes or no")
  local selectedBefore = before.areas[before.selectedSlot + 1]
  Drive.send(game, { { type = "confirm" } })
  local view = Drive.waitSettled(game, host)
  if view.stage ~= "confirmArea" then
    -- Choosing the slot's current type opens no prompt; the draft
    -- stands exactly as it was.
    Assert.deepEqual(view.areas[view.selectedSlot + 1], selectedBefore, "a same-type choice changes nothing")
    return view
  end
  if answer == "no" then
    Drive.send(game, { { type = "navigate", direction = "down" } })
  end
  Drive.send(game, { { type = "confirm" } })
  view = Drive.waitSettled(game, host)
  if answer == "no" then
    Assert.equal(view.stage, "selectArea", "declining returns to the area stage")
    Assert.deepEqual(view.areas[view.selectedSlot + 1], selectedBefore, "declining leaves the slot record unchanged")
  else
    Assert.equal(view.stage, "selectSlot", "accepting scrolls back to the slots")
  end
  return view
end

-- Replaces one slot with a different area type through the native
-- slot menu and confirmation, answering the prompt as asked.
---@param game table
---@param host table
---@param slot integer
---@param areaType integer
---@param answer string
---@return table view
function Drive.replaceArea(game, host, slot, areaType, answer)
  Drive.openSlotMenu(game, host, slot)
  Drive.chooseSlotMenu(game, host, 0)
  Drive.waitView(game, host, "the area stage", function(view)
    return view.stage == "selectArea"
  end)
  Drive.focusArea(game, host, areaType)
  return Drive.confirmCandidate(game, host, answer)
end

-- Swaps two slots through the native move mode: the full records,
-- decorations included, change places.
---@param game table
---@param host table
---@param fromSlot integer
---@param toSlot integer
---@return table view
function Drive.moveArea(game, host, fromSlot, toSlot)
  Drive.openSlotMenu(game, host, fromSlot)
  Drive.chooseSlotMenu(game, host, 1)
  local view = Drive.waitView(game, host, "move mode", function(candidate)
    return candidate.stage == "moveArea"
  end)
  local targetColumn, targetRow = toSlot % 3, math.floor(toSlot / 3)
  local column, row = view.cursorPos % 3, math.floor(view.cursorPos / 3)
  while column < targetColumn do
    navigate(game, host, "right")
    column = column + 1
  end
  while column > targetColumn do
    navigate(game, host, "left")
    column = column - 1
  end
  if row ~= targetRow then
    navigate(game, host, "down")
  end
  Drive.send(game, { { type = "confirm" } })
  return Drive.waitView(game, host, "the completed swap", function(candidate)
    return candidate.stage == "selectSlot" and candidate.animating == false
  end)
end

-- The host point a native MAIN-pane logical point inverts to
-- through the live published plan: pointer journeys aim at native
-- pixels, never at raw window coordinates.
---@param game table
---@param host table
---@param x integer logical MAIN x
---@param y integer logical MAIN y
---@return integer hostX, integer hostY
function Drive.hostPointForNative(game, host, x, y)
  local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
  local status = host:status()
  local plan = assert(status and status.presentation, "the open customizer publishes its presentation plan")
  for _, pane in ipairs(assert(plan.panes, "the customizer plan carries its panes")) do
    if pane.interactive then
      return LayoutGeometry.logicalToHost(assert(pane.placement, "the interactive pane carries its placement"), x, y)
    end
  end
  error("the customizer plan carries an interactive MAIN pane", 0)
end

-- One production pointer edge at a native MAIN point, delivered
-- through the runtime input owner exactly like a host touch.
---@param game table
---@param host table
---@param phase string "down", "move", or "up"
---@param x integer logical MAIN x
---@param y integer logical MAIN y
---@param pointerId string
function Drive.pointerAtNative(game, host, phase, x, y, pointerId)
  local hostX, hostY = Drive.hostPointForNative(game, host, x, y)
  local input = assert(game.runtime.input, "the field runtime exposes its input owner")
  if phase == "down" then
    input:pointerDown(pointerId, hostX, hostY)
  elseif phase == "move" then
    input:pointerMove(pointerId, hostX, hostY)
  elseif phase == "up" then
    input:pointerUp(pointerId, hostX, hostY)
  else
    error("pointer journeys name down, move, or up", 0)
  end
  game:step()
end

-- A full tap (down then up, one tick each) at a native MAIN point.
---@param game table
---@param host table
---@param x integer logical MAIN x
---@param y integer logical MAIN y
---@param pointerId string
function Drive.tapNative(game, host, x, y, pointerId)
  Drive.pointerAtNative(game, host, "down", x, y, pointerId)
  Drive.pointerAtNative(game, host, "up", x, y, pointerId)
end

-- Leaves the editor the native way: Back from the slot stage closes
-- the application with earlier accepted changes intact.
---@param game table
---@param host table
function Drive.exitEditor(game, host)
  local view = Drive.waitSettled(game, host)
  Assert.equal(view.stage, "selectSlot", "the editor leaves from the slot stage")
  Drive.send(game, { { type = "cancel" } })
end

return Drive
