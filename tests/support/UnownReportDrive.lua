-- Shared driver for the Unown Report scenarios: the retail book's
-- native hitboxes, the headless per-open preparation lease, and the
-- production pointer/keyboard vocabulary for both entry routes (the
-- nested Bag child and the registered direct-field task). Suites own
-- their scenarios; this rig owns only the driving. The native facts
-- come from the retail Report task: the previous arrow hitbox is
-- x 220..243, y 16..36, the next arrow x 220..243, y 120..140, and
-- the close (book) hitbox bytes top 160, bottom 192, left 192,
-- right 0 -- the retail touch helper treats right 0 as the 256-wide
-- pane edge, so the close answers for x 192..255, y 160..191. Touch
-- hits answer only on the new-touch edge; keys are B close, Up
-- previous, Down next, with every other new key updating the shared
-- input mode only.

local Assert = require("tests.support.Assert")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")

local Drive = {}

Drive.PREV_POINT = { x = 231, y = 26 }
Drive.NEXT_POINT = { x = 231, y = 130 }
Drive.CLOSE_POINT = { x = 224, y = 176 }
Drive.OUTSIDE_POINT = { x = 100, y = 96 }

Drive.SELECT_CUE = "SEQ_SE_DP_SELECT"
Drive.DECIDE_CUE = "SEQ_SE_DP_DECIDE"

---@param moduleName string
---@param missingMessage string
---@return table
function Drive.requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage .. " [" .. moduleName .. ": " .. tostring(mod) .. "]", 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

---@return table pages module
function Drive.requirePages()
  return Drive.requireFeature(
    "game.hgss.src.alph.UnownReportPages",
    "the Unown Report has no page projection yet: caught history and research level cannot become book spreads"
  )
end

---@return table screen state module
function Drive.requireScreenState()
  return Drive.requireFeature(
    "game.hgss.src.alph.UnownReportScreenState",
    "the Unown Report has no screen controller yet: the book cannot open, turn pages, or close"
  )
end

---@return table composition module
function Drive.requireComposition()
  return Drive.requireFeature(
    "game.hgss.src.alph.UnownReportComposition",
    "the Unown Report has no shared composition factory yet: neither entry route can open the book"
  )
end

---@return table task module
function Drive.requireTask()
  return Drive.requireFeature(
    "libs.hgss.src.script.tasks.UnownReportTask",
    "the field script has no Unown Report task yet: the registered shortcut cannot block, leave the field, or restore it"
  )
end

---@return table host module
function Drive.requireHost()
  return Drive.requireFeature(
    "game.hgss.src.alph.UnownReportScriptHost",
    "the field runtime has no Unown Report host yet: the registered shortcut has no live child"
  )
end

-- Builds the detached snapshot projection at the production seam.
---@param caughtForms integer[]
---@param level integer
---@param playerName string?
---@return table projection
function Drive.newProjection(caughtForms, level, playerName)
  local Pages = Drive.requirePages()
  local caught = {}
  for index, form in ipairs(caughtForms) do
    caught[index] = form
  end
  return Pages.new({ caughtForms = caught, level = level, playerName = playerName or "TESTER" })
end

---@param projection table
---@return integer count
function Drive.countOf(projection)
  local count = projection.count or projection.numForms or projection.caughtCount or projection.numSeenForms
  assert(type(count) == "number", "the Report projection publishes its caught count")
  return count
end

---@param projection table
---@return integer total spreads
function Drive.totalOf(projection)
  local total = projection.total or projection.numPages or projection.totalPages or projection.spreads
  assert(type(total) == "number", "the Report projection publishes its total spread count")
  return total
end

---@param projection table
---@return integer form spreads
function Drive.formSpreadsOf(projection)
  local count = projection.formSpreads or projection.numFormSpreads
  assert(type(count) == "number", "the Report projection publishes its form spread count")
  return count
end

---@param projection table
---@return integer info spreads
function Drive.infoSpreadsOf(projection)
  local count = projection.infoSpreads or projection.numInfoPages or projection.infoPages
  assert(type(count) == "number", "the Report projection publishes its information spread count")
  return count
end

---@param projection table
---@param index integer zero-based spread index
---@return table descriptor
function Drive.pageOf(projection, index)
  local descriptor
  if type(projection.page) == "function" then
    descriptor = projection:page(index)
  elseif type(projection.pages) == "table" then
    descriptor = projection.pages[index + 1]
  else
    descriptor = projection[index + 1]
  end
  assert(type(descriptor) == "table", "spread " .. index .. " exists in the Report projection")
  return descriptor
end

---@param descriptor table
---@return string kind
function Drive.kindOf(descriptor)
  return tostring(descriptor.kind or descriptor.type or "")
end

---@param descriptor table
---@return table[] form rows in source order
function Drive.rowsOf(descriptor)
  return descriptor.rows or descriptor.forms or descriptor.entries or {}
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
---@param label string?
function Drive.assertNoFaults(game, label)
  local faults = Drive.scriptFaults(game)
  Assert.equal(#faults, 0, (label or "the script") .. " must not fault: " .. table.concat(faults, " | "))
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

---@param game table
---@return integer cues
function Drive.gameCueCount(game, sequence)
  local cues = 0
  for _, effect in ipairs(game:hostEffects()) do
    if effect == "audio:" .. sequence then
      cues = cues + 1
    end
  end
  return cues
end

---@param status table
---@return table view published screen view (the status itself for flat statuses)
function Drive.viewOf(status)
  assert(type(status) == "table", "the Unown Report publishes its status")
  if type(status.view) == "table" then
    return status.view
  end
  return status
end

---@param screen table
---@return string phase name
function Drive.phaseOf(screen)
  local view = Drive.viewOf(screen:status())
  return tostring(view.phase or view.stage or "")
end

---@param screen table
---@return integer displayed zero-based spread index
function Drive.pageOfScreen(screen)
  local view = Drive.viewOf(screen:status())
  local page = view.page or view.pageIndex or view.currentPage or view.displayedPage or view.index
  assert(type(page) == "number", "the Report screen publishes its displayed spread")
  return page
end

---@param screen table
---@return integer? requested zero-based spread index
function Drive.requestedOf(screen)
  local view = Drive.viewOf(screen:status())
  return view.requestedPage or view.requestedIndex or view.targetPage
end

---@param screen table
---@return string input mode
function Drive.inputModeOf(screen)
  local view = Drive.viewOf(screen:status())
  return tostring(view.inputMode or view.mode or "")
end

local INPUT_PHASES = { input = true, idle = true, ready = true, open = true }

---@param screen table
---@return boolean
function Drive.isInputPhase(screen)
  local view = Drive.viewOf(screen:status())
  return INPUT_PHASES[Drive.phaseOf(screen)] == true and view.animating ~= true
end

---@param screen table
---@return boolean
function Drive.isTerminalPhase(screen)
  local phase = Drive.phaseOf(screen)
  return phase == "done"
    or phase == "closed"
    or phase == "exit"
    or phase:find("fadeOut") ~= nil
    or phase:find("fade_out") ~= nil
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
    signature = "unown-report-drive:" .. width .. "x" .. height,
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
        error("the headless Unown Report never draws through its renderer port", 0)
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

-- Opens one Report screen at the production screen-state seam with a
-- ready headless lease and a cue recorder.
---@param caughtForms integer[]
---@param level integer
---@param lease table
---@param playerName string?
---@param extraOpts table<string, unknown>? extra screen options (for example a music policy recorder)
---@return table screen, string[] sounds, table projection
function Drive.openScreen(caughtForms, level, lease, playerName, extraOpts)
  local ScreenState = Drive.requireScreenState()
  local projection = Drive.newProjection(caughtForms, level, playerName)
  local sounds = {}
  local function effect(sequence)
    sounds[#sounds + 1] = sequence
  end
  local opts = {
    pages = projection,
    lease = lease,
    effect = effect,
    inputMode = "buttons",
    measureDisplay = function()
      return measurement(256, 192)
    end,
  }
  for key, value in pairs(extraOpts or {}) do
    opts[key] = value
  end
  local screen = ScreenState.new(opts)
  return screen, sounds, projection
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
---@param events table[]
function Drive.batch(screen, events)
  screen:updateFixed(events)
end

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

-- One new-touch tap at a native MAIN-pane point: the press edge is
-- the retail activation, the release answers nothing.
---@param screen table
---@param point { x: number, y: number }
---@param pointerId string?
function Drive.tap(screen, point, pointerId)
  local pointer = pointerId or "touch:unown-report"
  Drive.pointerDown(screen, pointer, point.x, point.y)
  Drive.pointerUp(screen, pointer, point.x, point.y)
end

---@param screen table
---@param direction string navigate direction
function Drive.navigate(screen, direction)
  screen:updateFixed({ { type = "navigate", direction = direction } })
end

-- Steps until the screen accepts input: preparation committed, the
-- six-tick entry fade finished, no page turn running.
---@param screen table
---@return table view settled view
function Drive.waitIdle(screen)
  for _ = 1, 600 do
    if Drive.isTerminalPhase(screen) then
      return Drive.viewOf(screen:status())
    end
    if screen:status().preparing ~= true and Drive.isInputPhase(screen) then
      return Drive.viewOf(screen:status())
    end
    screen:updateFixed({})
  end
  error("the Unown Report never settles to idle input", 0)
end

---@param screen table
---@param index integer zero-based spread index
---@return table view
function Drive.waitPage(screen, index)
  for _ = 1, 600 do
    if Drive.pageOfScreen(screen) == index and Drive.isInputPhase(screen) then
      return Drive.viewOf(screen:status())
    end
    screen:updateFixed({})
  end
  error("the Unown Report never settles on spread " .. index, 0)
end

---@param screen table
---@return table result
function Drive.waitResult(screen)
  for _ = 1, 900 do
    local result = screen:takeResult()
    if result ~= nil then
      return result
    end
    screen:updateFixed({})
  end
  error("the Unown Report never publishes its terminal result", 0)
end

-- The live Report host on the production runtime, when composition
-- has installed it. Returns nil before that (the waits name the
-- missing behavior instead).
---@param runtime table
---@return table?
function Drive.hostOf(runtime)
  if type(runtime.unownReportHost) == "table" then
    return runtime.unownReportHost
  end
  local scripts = runtime.scripts
  if type(scripts) == "table" and type(scripts.unownReportHost) == "table" then
    return scripts.unownReportHost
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

local function bindPreparation(runtime, factory)
  local bind = runtime.bindUnownReportPreparation
  if type(bind) ~= "function" then
    return nil
  end
  return bind(runtime, factory)
end

-- Binds the headless per-open preparation lease when the runtime
-- exposes the binding seam. When it does not, the binding is nil and
-- the production route runs unbound: it faults or never opens,
-- which the waits name rather than this rig inventing a substitute.
---@param runtime table
---@return unknown bindingId, fun(): integer releases
function Drive.bindHeadlessReport(runtime)
  local releases = 0
  local binding = bindPreparation(runtime, function()
    return {
      prepare = function()
        local port = { headlessTrap = true }
        function port.draw()
          error("the headless Unown Report never draws through its renderer port", 0)
        end
        return { kind = "ready", assets = { renderer = port } }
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
---@param cause string
---@return unknown bindingId, fun(): integer releases
function Drive.bindFailingReport(runtime, cause)
  local releases = 0
  local bind = assert(
    runtime.bindUnownReportPreparation,
    "the field runtime binds the Unown Report preparation lease (bindUnownReportPreparation)"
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
function Drive.unbindReport(runtime, binding)
  if binding ~= nil and type(runtime.unbindUnownReportPreparation) == "function" then
    runtime:unbindUnownReportPreparation(binding)
  end
end

-- The interactive plan pane placement from the host's published
-- presentation plan, or a loud failure naming the missing plan.
---@param host table
---@return table placement
function Drive.interactivePlacement(host)
  local status = assert(host:status(), "the open Unown Report publishes its status")
  local plan = status.presentation or status.plan or Drive.viewOf(status).presentation
  assert(type(plan) == "table", "the Unown Report publishes its presented plan")
  for _, pane in ipairs(assert(plan.panes, "the presented plan carries its panes")) do
    if pane.interactive then
      return assert(pane.placement, "the interactive pane carries its placement")
    end
  end
  error("the presented plan has no interactive pane for the Unown Report", 0)
end

---@param host table
---@param logicalX number
---@param logicalY number
---@return number hostX, number hostY
function Drive.hostPoint(host, logicalX, logicalY)
  local hostX, hostY = LayoutGeometry.logicalToHost(Drive.interactivePlacement(host), logicalX, logicalY)
  assert(hostX ~= nil and hostY ~= nil, "the native Report point must be visible")
  return hostX, hostY
end

local HOST_POINTER = "acceptance:unown-report:pointer"

---@param game table
---@param host table
---@param point { x: number, y: number }
function Drive.hostTap(game, host, point)
  local x, y = Drive.hostPoint(host, point.x, point.y)
  game.runtime.input:pointerDown(HOST_POINTER, x, y)
  game:step()
  game.runtime.input:pointerUp(HOST_POINTER, x, y)
  game:step()
end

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
  error("the Unown Report never reaches " .. label, 0)
end

---@param game table
---@param host table
---@return table status
function Drive.waitHostIdle(game, host)
  for _ = 1, 900 do
    if not Drive.hostActive(game.runtime) then
      return {}
    end
    local status = host:status()
    if status ~= nil and status.preparing ~= true then
      local view = Drive.viewOf(status)
      local phase = tostring(view.phase or view.stage or "")
      if phase == "done" or phase == "closed" or phase:find("fadeOut") ~= nil then
        return status
      end
      if INPUT_PHASES[phase] == true and view.animating ~= true then
        return status
      end
    end
    game:step()
  end
  error("the Unown Report never settles to idle input", 0)
end

-- Steps until the registered Report host owns the field. A fault
-- names the route that never launched (no builtin admission, no
-- task, or no host), never a bare timeout.
---@param game table
---@param label string?
---@return table host
function Drive.waitHostOpen(game, label)
  local where = label or "the registered shortcut"
  for _ = 1, 900 do
    Drive.assertNoFaults(game, where)
    Assert.isNil(game.runtime.errorText, "the field must stay healthy while the Report opens")
    if Drive.hostActive(game.runtime) then
      return assert(Drive.hostOf(game.runtime), "the active Report host is installed")
    end
    game:step()
  end
  error(
    "the Unown Report never opened via "
      .. where
      .. ": no direct-field host became active (missing registered builtin/task/host seam)"
      .. "; foreground="
      .. tostring(game:snapshot().foregroundScript),
    0
  )
end

---@param game table
---@return boolean reportOpen true when a Report child owns either route
function Drive.reportOpen(game)
  if Drive.hostActive(game.runtime) then
    return true
  end
  local appStatus = game.runtime.applicationHost and game.runtime.applicationHost:status()
  return appStatus ~= nil
    and appStatus.phase == "application"
    and appStatus.application ~= nil
    and appStatus.application.page == "unown_report"
end

---@param game table
---@param label string?
function Drive.pressCancelEdge(game)
  if Drive.reportOpen(game) then
    Drive.waitReportInputPhase(game)
  end
  game.runtime:pressCancel()
  game:step()
  game.runtime:releaseCancel()
  game:step()
end

-- Waits until an open Report (either route) reaches its input
-- stage. The entry fade gates every edge exactly as retail does,
-- so a press sent during preparation or the fade would be
-- consumed there instead of reaching the book; drivers that send
-- a real edge settle here first.
---@param game table
function Drive.waitReportInputPhase(game)
  for _ = 1, 900 do
    local host = Drive.hostOf(game.runtime)
    if host ~= nil and Drive.hostActive(game.runtime) then
      local status = host:status()
      if status ~= nil and status.preparing ~= true then
        local view = Drive.viewOf(status)
        if INPUT_PHASES[tostring(view.phase or view.stage or "")] == true and view.animating ~= true then
          return
        end
      end
    end
    local appStatus = game.runtime.applicationHost and game.runtime.applicationHost:status()
    if appStatus ~= nil and appStatus.phase == "application" and appStatus.application ~= nil then
      local flow = appStatus.application
      if flow.page == "unown_report" and type(flow.child) == "table" then
        local view = Drive.viewOf(flow.child)
        if
          flow.child.preparing ~= true
          and INPUT_PHASES[tostring(view.phase or view.stage or "")] == true
          and view.animating ~= true
        then
          return
        end
      end
    end
    game:step()
  end
  error("the Unown Report never reaches its input stage", 0)
end

---@param game table
---@param direction string physical direction name accepted by runtime:press
function Drive.pressDirectionEdge(game, direction)
  Drive.waitReportInputPhase(game)
  game.runtime:press(direction)
  game:step()
  game.runtime:release(direction)
  game:step()
end

-- Bag driving (the Apricorn Box precedent): Start Menu -> Bag ->
-- Key Items pocket -> item action menu -> Use slot, all through the
-- production application host. `state` is the keyboard/joystick
-- carrier the acceptance harness binds (a FieldState-shaped table).
---@param game table
---@return table status
function Drive.bagHostStatus(game)
  Assert.notNil(game.runtime.applicationHost, "the production application host owns the Bag flow")
  return game.runtime.applicationHost:status()
end

---@param game table
---@return table flow
function Drive.bagFlow(game)
  local status = Drive.bagHostStatus(game)
  Assert.equal(status.phase, "application", "the Bag flow must own the tick")
  return assert(status.application, "the application host exposes the active menu flow")
end

---@param game table
---@return table view
function Drive.bagView(game)
  local flow = Drive.bagFlow(game)
  Assert.equal(flow.root, "bag", "the flow remains rooted in the Bag")
  return assert(flow.child, "the Bag flow exposes its current screen status")
end

---@param game table
function Drive.pressConfirmKey(game)
  game.runtime.input:pressAction("key:return")
  game:step()
  game.runtime.input:releaseAction("key:return")
end

---@param state table
---@param game table
---@param key string
local function tapDirectionKey(state, game, key)
  state:keypressed(key)
  game:step()
  state:keyreleased(key)
end

---@param game table
---@param state table
function Drive.openBag(game, state)
  for _ = 1, 6 do
    if Drive.bagHostStatus(game).phase == "menu" then
      break
    end
    game.runtime:pressMenu()
    game:step()
    game.runtime:releaseMenu()
    for _ = 1, 60 do
      game:step()
      if Drive.bagHostStatus(game).phase == "menu" then
        break
      end
    end
  end
  Assert.equal(Drive.bagHostStatus(game).phase, "menu", "the Start Menu opens")
  local function selectedActionId()
    local menu = assert(Drive.bagHostStatus(game).menu, "the Start Menu exposes its actions")
    for _, action in ipairs(assert(menu.actions, "the Start Menu lists actions")) do
      if action.position == menu.selectedPosition then
        return action.id
      end
    end
    error("Start Menu focus has no matching action", 0)
  end
  for _ = 1, #Drive.bagHostStatus(game).menu.actions + 1 do
    if selectedActionId() == "vanilla.bag" then
      break
    end
    tapDirectionKey(state, game, "s")
  end
  Assert.equal(selectedActionId(), "vanilla.bag", "the Bag action is reachable")
  Drive.pressConfirmKey(game)
  game:advanceUntil("the Bag application opens", function()
    return Drive.bagHostStatus(game).phase == "application"
  end, 180)
  game:advanceUntil("the Bag finishes its opening transition", function()
    local view = Drive.bagView(game)
    return view.state == nil or view.state == "browsing"
  end, 180)
  return Drive.bagView(game)
end

---@param game table
---@param state table
---@param itemKey string
---@return table view
function Drive.focusBagItem(game, state, itemKey)
  for _ = 1, 96 do
    local view = Drive.bagView(game)
    if
      view.pocket == "key_items"
      and view.selected ~= nil
      and view.selected.item == itemKey
      and view.focus == "items"
    then
      return view
    end
    if view.pocket ~= "key_items" then
      if view.focus == "tabs" then
        local target = assert(view.tabFocusPocket, "the Bag exposes its focused pocket tab")
        if target ~= view.pocket then
          Drive.pressConfirmKey(game)
        else
          tapDirectionKey(state, game, "d")
        end
      else
        tapDirectionKey(state, game, "w")
      end
    elseif view.focus == "tabs" then
      tapDirectionKey(state, game, "s")
    elseif view.focus == "cancel" then
      tapDirectionKey(state, game, "w")
    else
      tapDirectionKey(state, game, "s")
    end
  end
  error("the Bag never focuses " .. itemKey .. " in the Key Items pocket", 0)
end

---@param game table
---@param itemKey string
---@return integer useSlot, table view
function Drive.openItemUseSlot(game, itemKey)
  Drive.pressConfirmKey(game)
  for _ = 1, 60 do
    local view = Drive.bagView(game)
    if view.state == "action_menu" then
      for _, action in ipairs(assert(view.actions, "the action menu lists its actions")) do
        if action.id == "use" then
          return action.slot, view
        end
      end
      error("selecting " .. itemKey .. " offers no Use action (BagActionPolicy has no Report route)", 0)
    end
    game:step()
  end
  error("selecting " .. itemKey .. " never opens its action menu", 0)
end

---@param game table
---@param state table
---@param targetSlot integer
function Drive.selectActionSlot(game, state, targetSlot)
  local neighbors = {
    [0] = { up = 2, down = 2, left = 1, right = 1 },
    [1] = { up = 3, down = 3, left = 0, right = 0 },
    [2] = { up = 0, down = 0, left = 4, right = 3 },
    [3] = { up = 1, down = 1, left = 2, right = 4 },
    [4] = { up = 4, down = 4, left = 3, right = 2 },
  }
  local keys = { up = "w", down = "s", left = "a", right = "d" }
  for _ = 1, 8 do
    local view = Drive.bagView(game)
    Assert.equal(view.state, "action_menu", "selecting Use requires the item action menu")
    if view.actionNode == targetSlot then
      Drive.pressConfirmKey(game)
      return
    end
    local queue = { { node = assert(view.actionNode), path = {} } }
    local seen = { [queue[1].node] = true }
    local path
    local head = 1
    while head <= #queue and path == nil do
      local current = queue[head]
      head = head + 1
      for direction, nextNode in pairs(neighbors[current.node]) do
        if not seen[nextNode] then
          local nextPath = {}
          for index, step in ipairs(current.path) do
            nextPath[index] = step
          end
          nextPath[#nextPath + 1] = direction
          if nextNode == targetSlot then
            path = nextPath
            break
          end
          seen[nextNode] = true
          queue[#queue + 1] = { node = nextNode, path = nextPath }
        end
      end
    end
    local direction = assert(path and path[1], "the Use action is reachable in the action menu")
    tapDirectionKey(state, game, keys[direction])
  end
  error("the Bag action cursor never selects Use", 0)
end

-- Waits until the nested Report child owns the Bag flow.
---@param game table
---@return table view
function Drive.waitReportChild(game)
  game:advanceUntil("the Unown Report child owns the Bag flow", function()
    local status = Drive.bagHostStatus(game)
    if status.phase ~= "application" then
      return false
    end
    local flow = status.application
    return flow ~= nil and flow.page == "unown_report"
  end, 360)
  local view = Drive.bagView(game)
  return view
end

---@param game table
---@return table view
function Drive.reportChildView(game)
  local flow = Drive.bagFlow(game)
  Assert.equal(flow.page, "unown_report", "the Bag flow's nested child is the Unown Report")
  return assert(flow.child, "the Report child publishes its status")
end

-- Records one caught Unown form through the live mon/dex owners
-- (the publication the capture path publishes), so a fresh book
-- has a form spread to turn to.
---@param runtime table
---@param form integer native Unown form id
function Drive.seedCaughtUnown(runtime, form)
  local mons = assert(runtime.monService, "live mon service required")
  local dex = assert(runtime.dexKnowledge, "live dex knowledge required")
  if mons:partyCount() == 0 then
    Assert.isTrue(
      mons:giveMon({ species = "UNOWN", level = 5, form = form, location = 7 }),
      "setup Unown joins through the live mon owner"
    )
  else
    local specimen = {}
    for key, value in pairs(mons:partyMon(0)) do
      specimen[key] = value
    end
    specimen.form = form
    dex
      :prepareChanges({
        observations = { { kind = "caught", specimen = dex:describe(specimen) } },
      })
      :publish()
  end
end

---@param game table
---@param itemKey string
---@return table view back in the Bag browse page on the same item
function Drive.closeReportToBag(game, itemKey)
  Drive.waitReportInputPhase(game)
  Drive.pressCancelEdge(game)
  game:advanceUntil("closing the Report returns to the Bag browse page", function()
    local status = Drive.bagHostStatus(game)
    if status.phase ~= "application" then
      return false
    end
    local flow = status.application
    if flow == nil or flow.page ~= "bag_browse" then
      return false
    end
    local child = flow.child
    return child ~= nil and child.selected ~= nil and child.selected.item == itemKey
  end, 900)
  local view = Drive.bagView(game)
  -- Leave the Bag and Start Menu so the field is idle again: no
  -- save may capture while an application owns the tick. The
  -- returned browse view above already proved the cursor return.
  -- The freshly replaced Bag child gates input through its
  -- opening ticks, so the cancel edge retries until it lands.
  for _ = 1, 40 do
    if Drive.bagHostStatus(game).phase == "menu" then
      break
    end
    Drive.pressCancelEdge(game)
    for _ = 1, 20 do
      game:step()
    end
  end
  Assert.equal(Drive.bagHostStatus(game).phase, "menu", "closing the Bag returns to the Start Menu")
  for _ = 1, 40 do
    if Drive.bagHostStatus(game).phase == "closed" then
      break
    end
    game.runtime:pressMenu()
    game:step()
    game.runtime:releaseMenu()
    for _ = 1, 20 do
      game:step()
    end
  end
  Assert.equal(Drive.bagHostStatus(game).phase, "closed", "closing the Start Menu returns to the field")
  return view
end

return Drive
