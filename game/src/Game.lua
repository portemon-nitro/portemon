-- Owns one running game's state lifecycle and LÖVE-shaped event dispatch.

---@class GameOptions
---@field onExit fun(result: table<string, unknown>|nil)

---@class Game
---@field state table<string, unknown>|nil
---@field onExit fun(result: table<string, unknown>|nil)
---@field terminal boolean
local Game = {}
Game.__index = Game

---@param options GameOptions
---@return Game
function Game.new(options)
  assert(type(options) == "table" and type(options.onExit) == "function", "Game requires an onExit callback")
  return setmetatable({
    state = nil,
    onExit = options.onExit,
    terminal = false,
  }, Game)
end

---@param nextState table<string, unknown>|nil
function Game:setState(nextState)
  assert(not self.terminal, "cannot set a state after Game disposal")
  local previous = self.state
  self.state = nextState
  if previous and previous.dispose then
    previous:dispose()
  end
end

function Game:update(dt)
  if self.state and self.state.update then
    self.state:update(dt)
  end
end

function Game:draw()
  if self.state and self.state.draw then
    self.state:draw()
  end
end

function Game:resize(width, height)
  if self.state and self.state.resize then
    self.state:resize(width, height)
  end
end

function Game:keypressed(key, scancode, isrepeat)
  if self.state and self.state.keypressed then
    self.state:keypressed(key, scancode, isrepeat)
  end
end

function Game:textinput(text)
  if self.state and self.state.textinput then
    self.state:textinput(text)
  end
end

function Game:keyreleased(key, scancode)
  if self.state and self.state.keyreleased then
    self.state:keyreleased(key, scancode)
  end
end

function Game:gamepadpressed(joystick, button, physicalButton)
  if self.state and self.state.gamepadpressed then
    self.state:gamepadpressed(joystick, button, physicalButton)
  end
end

function Game:gamepadreleased(joystick, button, physicalButton)
  if self.state and self.state.gamepadreleased then
    self.state:gamepadreleased(joystick, button, physicalButton)
  end
end

function Game:gamepadaxis(joystick, axis, value)
  if self.state and self.state.gamepadaxis then
    self.state:gamepadaxis(joystick, axis, value)
  end
end

function Game:retireGamepadStick(joystick)
  if self.state and self.state.retireGamepadStick then
    self.state:retireGamepadStick(joystick)
  end
end

function Game:mousepressed(x, y, button, istouch, presses)
  if self.state and self.state.mousepressed then
    self.state:mousepressed(x, y, button, istouch, presses)
  end
end

function Game:mousemoved(x, y, dx, dy, istouch)
  if self.state and self.state.mousemoved then
    self.state:mousemoved(x, y, dx, dy, istouch)
  end
end

function Game:mousereleased(x, y, button, istouch, presses)
  if self.state and self.state.mousereleased then
    self.state:mousereleased(x, y, button, istouch, presses)
  end
end

function Game:wheelmoved(x, y)
  if self.state and self.state.wheelmoved then
    self.state:wheelmoved(x, y)
  end
end

function Game:touchpressed(id, x, y, dx, dy, pressure)
  if self.state and self.state.touchpressed then
    self.state:touchpressed(id, x, y, dx, dy, pressure)
  end
end

function Game:touchmoved(id, x, y, dx, dy, pressure)
  if self.state and self.state.touchmoved then
    self.state:touchmoved(id, x, y, dx, dy, pressure)
  end
end

function Game:touchreleased(id, x, y, dx, dy, pressure)
  if self.state and self.state.touchreleased then
    self.state:touchreleased(id, x, y, dx, dy, pressure)
  end
end

function Game:focus(focused)
  if self.state and self.state.focus then
    self.state:focus(focused)
  end
end

-- Presentation policy asks the running game whether its current child owns a
-- blocking asset-preparation screen. The host forwards the child's optional
-- query so the launcher never inspects a concrete game composition, and a
-- child without the query is ordinary gameplay.
-- Forwards the developer-only diagnostics toggle to the active child once:
-- the host owns no product diagnostics of its own, and a child without the
-- command is ordinary gameplay.
function Game:toggleDeveloperDiagnostics()
  local state = self.state
  if state == nil then
    return
  end
  local toggle = state.toggleDeveloperDiagnostics
  if type(toggle) ~= "function" then
    return
  end
  toggle(state)
end

---@return boolean
function Game:isPreparingAssets()
  local state = self.state
  if state == nil then
    return false
  end
  local query = state.isPreparingAssets
  if type(query) ~= "function" then
    return false
  end
  return query(state) == true
end

-- Forwards the current child's read-only foreground asset-gate projection
-- once: the actual pending requirement that prevents foreground advance,
-- or nil, nil when the child is settled or has no such seam. A missing
-- method is ordinary gameplay, not a readiness state.
---@return string? category "compilation"|"preparation"|"assets" or nil
---@return string? static context label or nil
function Game:performanceWait()
  local state = self.state
  if state == nil then
    return nil, nil
  end
  local query = state.performanceWait
  if type(query) ~= "function" then
    return nil, nil
  end
  return query(state)
end

---@param result table<string, unknown>|nil
function Game:exit(result)
  if self.terminal then
    return
  end
  self.terminal = true
  local state = self.state
  self.state = nil
  if state and state.dispose then
    state:dispose()
  end
  self.onExit(result)
end

function Game:dispose()
  if self.terminal then
    return
  end
  self.terminal = true
  local state = self.state
  self.state = nil
  if state and state.dispose then
    state:dispose()
  end
end

return Game
