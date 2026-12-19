-- Owns the one script-opened Storage, Mailbox, Photo Album or Hall of Fame
-- child.

---@class PcApplicationHost
---@field _factories table<string, function>
---@field _nextId integer
---@field _active table<string, unknown>?
---@field _disposed boolean
local PcApplicationHost = {}
PcApplicationHost.__index = PcApplicationHost

local CHILD_FACTORIES = {
  storage = "createStorage",
  mailbox = "createMailbox",
  photoAlbum = "createPhotoAlbum",
  hallOfFame = "createHallOfFame",
  pokewalker = "createPokewalker",
}

function PcApplicationHost.new(opts)
  assert(type(opts) == "table", "PC application host needs its child factories")
  for _, factoryName in pairs(CHILD_FACTORIES) do
    assert(type(opts[factoryName]) == "function", "PC application host requires " .. factoryName)
  end
  return setmetatable({
    _factories = {
      storage = opts.createStorage,
      mailbox = opts.createMailbox,
      photoAlbum = opts.createPhotoAlbum,
      hallOfFame = opts.createHallOfFame,
      pokewalker = opts.createPokewalker,
    },
    _nextId = 0,
    _active = nil,
    _lastDrawnHandle = nil,
    _disposed = false,
  }, PcApplicationHost)
end

local function validateRequest(request)
  assert(type(request) == "table", "PC application request is a record")
  local factory = assert(CHILD_FACTORIES[request.app], "PC application kind is closed")
  if request.app == "storage" then
    assert(
      type(request.mode) == "number" and request.mode % 1 == 0 and request.mode >= 0 and request.mode <= 3,
      "Storage mode must be one of the retained source modes"
    )
  else
    assert(request.mode == nil, "only Storage carries a mode")
  end
  return factory
end

local function disposeChild(child)
  if type(child.cancelPointerCapture) == "function" then
    child:cancelPointerCapture()
  end
  if type(child.dispose) == "function" then
    child:dispose()
  end
end

local function composeStatus(active, childStatus)
  local status = {}
  for key, value in pairs(childStatus) do
    status[key] = value
  end
  status.app = active.app
  status.presentationReady = active.presentationReady
  return status
end

function PcApplicationHost:open(request)
  assert(not self._disposed, "disposed PC application host cannot open a child")
  assert(self._active == nil, "a PC application already owns the script modal")
  validateRequest(request)
  local ok, child = pcall(self._factories[request.app], request)
  if not ok then
    error(child, 0)
  end
  assert(type(child) == "table", "PC child factory must return a child")
  local valid, err = pcall(function()
    assert(type(child.updateFixed) == "function", "PC child consumes fixed-tick events")
    assert(type(child.status) == "function", "PC child publishes read-only status")
    assert(type(child.dispose) == "function", "PC child releases its owned state")
    assert(type(child.takeResult) == "function" or type(child.result) == "function", "PC child publishes a result")
  end)
  if not valid then
    disposeChild(child)
    error(err, 0)
  end
  self._nextId = self._nextId + 1
  local handle = { id = self._nextId }
  self._active = {
    handle = handle,
    app = request.app,
    child = child,
    result = nil,
    resultTaken = false,
    presentationReady = false,
  }
  return handle
end

function PcApplicationHost:isActive()
  return self._active ~= nil
end

-- Whether the open PC application is in a text-entry editor.
---@return boolean
function PcApplicationHost:acceptsText()
  local active = self._active
  return active ~= nil and active.child.acceptsText ~= nil and active.child:acceptsText()
end

function PcApplicationHost:activeHandle()
  return self._active and self._active.handle or nil
end

-- The live child behind the active handle, for presented preparation that
-- owns per-open leases (the host still owns readiness, results and draw).
---@return table<string, unknown>? child
function PcApplicationHost:activeChild()
  local active = self._active
  return active ~= nil and active.child or nil
end

local function activeFor(self, handle)
  local active = assert(self._active, "no PC application is open")
  assert(handle == active.handle, "PC application handle is stale or foreign")
  return active
end

function PcApplicationHost:step(handle, events)
  local active = activeFor(self, handle)
  assert(type(events) == "table", "PC application steps the scheduler event batch")
  if active.result ~= nil then
    return
  end
  -- A child that reads immutable snapshots consumes input without waiting for
  -- its first presented frame; every other child stays input-gated until the
  -- presentation admits it.
  local admitsInput = active.presentationReady or active.child.acceptsInputWithoutPresentation == true
  active.child:updateFixed(admitsInput and events or {})
  local takeResult = active.child.takeResult or active.child.result
  local result = takeResult(active.child)
  if result ~= nil then
    assert(result.kind == "closed", "PC child returns to the source shell")
    active.result = { kind = "closed" }
  end
end

function PcApplicationHost:setPresentationReady(handle, ready)
  local active = activeFor(self, handle)
  assert(type(ready) == "boolean", "PC presentation readiness is boolean")
  local changed = active.presentationReady ~= ready
  -- Every Storage ready admission records its presented pair before the
  -- flag is set, including synchronous warm cutovers where the host is
  -- already ready: the recorded pair must track the retired icon pages.
  -- Picker admissions preserve the previously recorded parent pair inside
  -- admitParentPresentation, so they stay no-ops here.
  if ready and active.app == "storage" and type(active.child.admitParentPresentation) == "function" then
    active.child:admitParentPresentation()
  end
  active.presentationReady = ready
  return changed
end

function PcApplicationHost:result(handle)
  local active = activeFor(self, handle)
  if active.result == nil or active.resultTaken then
    return nil
  end
  active.resultTaken = true
  return { kind = active.result.kind }
end

function PcApplicationHost:close(handle)
  local active = self._active
  if active == nil then
    return
  end
  assert(handle == active.handle, "PC application handle is stale or foreign")
  -- Clear the active slot before disposal: a child whose dispose throws
  -- must not wedge the host with a stale owner blocking every later open.
  self._active = nil
  local ok, failure = pcall(disposeChild, active.child)
  if not ok then
    error(failure, 0)
  end
end

function PcApplicationHost:status()
  local active = self._active
  if active == nil then
    return nil
  end
  return composeStatus(active, active.child:status())
end

-- The narrow read-only snapshot the field preparation path consumes each
-- tick. Children that publish a lightweight presentation projection answer
-- directly; every other child publishes its full read-only status.
function PcApplicationHost:presentationStatus()
  local active = self._active
  if active == nil then
    return nil
  end
  local childStatus
  if type(active.child.presentationStatus) == "function" then
    childStatus = active.child:presentationStatus()
  else
    childStatus = active.child:status()
  end
  return composeStatus(active, childStatus)
end

function PcApplicationHost:draw(resources)
  local active = assert(self._active, "no PC application is open")
  assert(type(active.child.draw) == "function", "PC child owns its draw route")
  if active.app == "storage" and self._lastDrawnHandle ~= active.handle then
    local renderer = resources.storageRenderer
    if renderer ~= nil and type(renderer.beginSession) == "function" then
      renderer:beginSession()
    end
    self._lastDrawnHandle = active.handle
  end
  if active.presentationReady then
    if active.app == "storage" then
      active.child:draw(resources, true)
      return
    end
    active.child:draw(resources, active.child:status())
    return
  end
  -- A Storage replacement keeps painting its last recorded parent while
  -- the readiness input gate stays closed; other children stay hidden
  -- until their first admission.
  if active.app ~= "storage" or type(active.child.admitParentPresentation) ~= "function" then
    return
  end
  if active.child:presentationStatus().admittedParentView == nil then
    return
  end
  active.child:draw(resources, false)
end

-- The plan the open child just drew, when it presents one with outer frames.
---@return ApplicationPlan?
function PcApplicationHost:presentationPlan()
  local active = assert(self._active, "no PC application is open")
  if type(active.child.presentationPlan) ~= "function" then
    return nil
  end
  if active.app == "storage" and type(active.child.admitParentPresentation) == "function" then
    if active.presentationReady then
      return active.child:presentationPlan(true)
    end
    if active.child:presentationStatus().admittedParentView == nil then
      return nil
    end
    return active.child:presentationPlan(false)
  end
  if not active.presentationReady then
    return nil
  end
  return active.child:presentationPlan()
end

function PcApplicationHost:cancelPointerCapture()
  local active = self._active
  if active ~= nil and type(active.child.cancelPointerCapture) == "function" then
    active.child:cancelPointerCapture()
  end
end

function PcApplicationHost:cancel(_)
  local active = self._active
  if active ~= nil then
    self:close(active.handle)
  end
end

function PcApplicationHost:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self:cancel("field teardown")
end

return PcApplicationHost
