-- Owns the one script-opened companion application behind a shared
-- feature lease. Normal menu entry stays with the field application host;
-- script entry opens here and blocks on its scheduler task, but both build
-- the same card controller and conversation engine underneath. At most one
-- handle is active: a second open while the lease is held is an attributed
-- refusal naming the lease, never a steal and never a deadlock. The
-- pending caller request a launch reads belongs to the field's phone call
-- manager, never to this host; a terminal result reads back until the
-- owner closes the handle, and closing releases exactly once without
-- rolling back committed effects. This host never owns input routing: the
-- field application host owns normal input and the script modal lane owns
-- script input. Pure module: no love dependency.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")

local PhoneController = require("game.hgss.src.pokegear.PhoneController")

---@class PokegearScriptHost
---@field _state table<string, unknown> the borrowed durable companion owner
---@field _catalog table<string, unknown> the borrowed contact catalog
---@field _messages table<string, unknown> the borrowed message references
---@field _world table<string, unknown> the borrowed world fixture
---@field _assets table<string, unknown>? the borrowed compiled family behind the map entries
---@field _regionMapOwners (fun(): table<string, unknown>, table<string, unknown>)? the region map text and flag owners
---@field _mapPanel table<string, unknown>? the shared fly/town information-pane readers
---@field _audio table<string, unknown>? the borrowed audio boundary
---@field _random table<string, unknown>? the borrowed companion streams
---@field _measureDisplay (fun(): table<string, unknown>)? the live display facts behind map presentation
---@field _active table<string, unknown>? the live application record
---@field _lastResult table<string, unknown>? the retained terminal result of the last cancelled call
---@field _nextId integer
---@field _disposed boolean
local PokegearScriptHost = {}
PokegearScriptHost.__index = PokegearScriptHost

local MODES = { call = true, townMap = true, fly = true }

---@param value unknown
---@return boolean
local function isNonEmptyString(value)
  return type(value) == "string" and value ~= ""
end

---@param opts table<string, unknown>
---@return PokegearScriptHost
function PokegearScriptHost.new(opts)
  assert(type(opts) == "table", "the companion host borrows its owners through a record")
  assert(type(opts.state) == "table", "the companion host borrows the companion state")
  assert(type(opts.catalog) == "table", "the companion host borrows the contact catalog")
  assert(type(opts.messages) == "table", "the companion host borrows its message references")
  assert(type(opts.world) == "table", "the companion host borrows its world")
  assert(opts.audio == nil or type(opts.audio) == "table", "the companion host uses the audio boundary as a record")
  assert(opts.random == nil or type(opts.random) == "table", "the companion host draws through the companion streams")
  assert(
    opts.assets == nil or type(opts.assets) == "table",
    "the companion host borrows the compiled family as a record"
  )
  assert(
    opts.regionMapOwners == nil or type(opts.regionMapOwners) == "function",
    "the companion host reads the region map owners through a function"
  )
  assert(
    opts.mapPanel == nil or type(opts.mapPanel) == "table",
    "the companion host borrows its shared map panel readers as a record"
  )
  assert(
    opts.measureDisplay == nil or type(opts.measureDisplay) == "function",
    "the companion host measures its display through a function"
  )
  return setmetatable({
    _assets = opts.assets,
    _regionMapOwners = opts.regionMapOwners,
    _mapPanel = opts.mapPanel,
    _state = opts.state,
    _catalog = opts.catalog,
    _messages = opts.messages,
    _world = opts.world,
    _audio = opts.audio,
    _random = opts.random,
    _measureDisplay = opts.measureDisplay,
    _active = nil,
    _lastResult = nil,
    _nextId = 0,
    _disposed = false,
  }, PokegearScriptHost)
end

---@param request unknown
local function checkCallRequest(request)
  if type(request) ~= "table" then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "companion calls open through a request record", {})
  end
  assert(type(request) == "table", "companion call requests stay records")
  local record = request --[[@as table<string, unknown>]]
  for _, name in ipairs({ "id", "contact", "direction", "kind" }) do
    if not isNonEmptyString(record[name]) then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "companion call requests name their " .. name,
        { field = name }
      )
    end
  end
end

---@param self PokegearScriptHost
---@param handle unknown
---@return table<string, unknown> the live application record
local function activeFor(self, handle)
  local active = self._active
  if active == nil then
    Errors.raise(ScriptErrors.FEATURE_UNAVAILABLE, "no companion application is open", {})
  end
  assert(active ~= nil, "companion handle checks read the live application")
  local record = active --[[@as table<string, unknown>]]
  if handle ~= record.handle then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "companion application handle is stale or foreign", {})
  end
  return record
end

-- Validates one Fly field-move selection into a detached record: the
-- initiating party slot and revision, the current map context, and the
-- source-permitted destination set. Malformed combinations fail with
-- attribution before any lease or map effect.
---@param selection unknown
---@return table<string, unknown> the detached validated selection
local function checkFlySelection(selection)
  if type(selection) ~= "table" then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "companion fly selection carries its field-move choice", {})
  end
  assert(type(selection) == "table", "fly selections stay records")
  local record = selection --[[@as table<string, unknown>]]
  local slot = record.slot
  if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 or slot > 5 then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "companion fly selection names its party slot", {})
  end
  local partyRevision = record.partyRevision
  if partyRevision ~= nil and (type(partyRevision) ~= "number" or partyRevision % 1 ~= 0) then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "companion fly selection carries its party revision", {})
  end
  local mapContext = record.mapContext
  if type(mapContext) ~= "table" then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "companion fly selection carries its map context", {})
  end
  assert(type(mapContext) == "table", "fly map contexts stay records")
  local context = mapContext --[[@as table<string, unknown>]]
  if
    type(context.fieldMap) ~= "string"
    or type(context.cellX) ~= "number"
    or type(context.cellY) ~= "number"
    or type(context.unlockLevel) ~= "number"
    or type(context.playerGender) ~= "string"
  then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "companion fly selection carries its map context", {})
  end
  local destinations = record.destinations
  if type(destinations) ~= "table" then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "companion fly selection carries its destinations", {})
  end
  assert(type(destinations) == "table", "fly destinations stay lists")
  local keys = {}
  for index, key in
    ipairs(destinations --[[@as table]])
  do
    if type(key) ~= "string" or key == "" then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "companion fly destinations name semantic flypoints", {})
    end
    keys[index] = key
  end
  return {
    slot = slot,
    partyRevision = partyRevision,
    mapContext = {
      fieldMap = context.fieldMap,
      cellX = context.cellX,
      cellY = context.cellY,
      unlockLevel = context.unlockLevel,
      playerGender = context.playerGender,
    },
    destinations = keys,
  }
end

-- Opens one companion application under the shared lease. Call, Town
-- map, and Fly entries each build their concrete child; unknown modes
-- and malformed mode/request combinations fail before any effect. A
-- failing construction takes no lease and keeps the original error.
---@param args { mode: string, request: table<string, unknown>?, selection: table<string, unknown>?, parentOwner: string }
---@return table<string, unknown> the active handle
function PokegearScriptHost:open(args)
  if self._disposed then
    Errors.raise(ScriptErrors.FEATURE_UNAVAILABLE, "a disposed companion host opens nothing", {})
  end
  assert(type(args) == "table", "companion applications open through a request record")
  if self._active ~= nil then
    Errors.raise(
      ScriptErrors.FEATURE_UNAVAILABLE,
      "a companion application already holds the feature lease",
      { mode = args.mode }
    )
  end
  if MODES[args.mode] ~= true then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "companion applications open in a known mode",
      { mode = args.mode }
    )
  end
  if not isNonEmptyString(args.parentOwner) then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "companion applications carry their parent identity", {})
  end
  if args.mode == "townMap" or args.mode == "fly" then
    return self:_openMap(args --[[@as table<string, unknown>]])
  end
  checkCallRequest(args.request)
  local request = args.request --[[@as table<string, unknown>]]
  local ok, controller = pcall(PhoneController.new, {
    state = self._state,
    catalog = self._catalog,
    messages = self._messages,
    world = self._world,
    audio = self._audio,
    random = self._random,
    assets = self._assets,
    tapAdvances = true,
    request = {
      id = request.id,
      contact = request.contact,
      direction = request.direction,
      kind = request.kind,
      isScriptedCall = request.isScriptedCall,
      callScriptID = request.callScriptID,
    },
  })
  if not ok then
    if Errors.is(controller) then
      error(controller, 0)
    end
    Errors.raise(
      ScriptErrors.FEATURE_UNAVAILABLE,
      "companion call construction failed: " .. tostring(controller),
      { mode = args.mode }
    )
  end
  assert(type(controller) == "table", "companion construction returns its controller")
  self._nextId = self._nextId + 1
  self._lastResult = nil
  local handle = { id = self._nextId }
  self._active = {
    handle = handle,
    mode = args.mode,
    controller = controller,
    request = { id = request.id, contact = request.contact, direction = request.direction, kind = request.kind },
    parentOwner = args.parentOwner,
  }
  return handle
end

-- Opens the view-only Town map or the Fly destination selector under
-- the shared lease. Town maps open with parent identity only and never
-- receive a request or selection; Fly opens only with the authorized
-- parent field-move selection. The host lends its borrowed catalog to
-- the selector; full visuals arrive with the final composition, and the
-- selector paints procedurally until then. A failing construction takes
-- no lease and keeps the original error.
---@param args table<string, unknown>
---@return table<string, unknown> the active handle
function PokegearScriptHost:_openMap(args)
  local record = args --[[@as table<string, unknown>]]
  local mode = record.mode --[[@as string]]
  local selection = nil
  if mode == "fly" then
    if record.request ~= nil then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "companion fly opens through its field-move selection, never a call request",
        { mode = mode }
      )
    end
    selection = checkFlySelection(record.selection)
  elseif record.request ~= nil or record.selection ~= nil then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "companion town maps open view-only without a request or selection",
      { mode = mode }
    )
  end
  local FlyMapController = require("game.hgss.src.pokegear.FlyMapController")
  local regionMapOwners = self._regionMapOwners --[[@as (fun(): table<string, unknown>, table<string, unknown>)?]]
  if regionMapOwners == nil or self._assets == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_SERVICE_MISSING,
      "companion maps need the compiled family and the region map owners",
      { mode = mode }
    )
  end
  local messages, facts = (regionMapOwners --[[@as fun(): table<string, unknown>, table<string, unknown>]])()
  -- The shared information-pane readers ride the facts record when the
  -- composition supplies them; direct hosts without panel owners keep
  -- the previous facts shape.
  if type(self._mapPanel) == "table" then
    local panel = self._mapPanel --[[@as table<string, unknown>]]
    if type(panel.markingFor) == "function" then
      facts.markingFor = panel.markingFor
    end
    if type(panel.rematchOnMap) == "function" then
      facts.rematchOnMap = panel.rematchOnMap
    end
  end
  local identity = mode .. "-" .. tostring(self._nextId + 1)
  local audio = self._audio
  local flyPlay = nil
  if type(audio) == "table" and type(audio.play) == "function" then
    local playAudio = audio.play --[[@as fun(self: table<string, unknown>, sequence: unknown)]]
    local function playFlyEffect(sequence)
      playAudio(audio, sequence)
    end
    flyPlay = playFlyEffect
  end
  local ok, controller = pcall(FlyMapController.new, {
    mode = mode,
    operationId = identity,
    context = selection ~= nil and (selection --[[@as table<string, unknown>]]).mapContext or nil,
    destinations = selection ~= nil and (selection --[[@as table<string, unknown>]]).destinations or nil,
    assets = self._assets,
    messages = messages,
    facts = facts,
    effect = flyPlay,
  })
  if not ok then
    if Errors.is(controller) then
      error(controller, 0)
    end
    Errors.raise(
      ScriptErrors.FEATURE_UNAVAILABLE,
      "companion map construction failed: " .. tostring(controller),
      { mode = mode }
    )
  end
  assert(type(controller) == "table", "companion construction returns its controller")
  self._nextId = self._nextId + 1
  self._lastResult = nil
  local handle = { id = self._nextId }
  local presentation = nil
  if self._measureDisplay ~= nil and (mode == "townMap" or mode == "fly") then
    local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
    local FlyMapInterface = require("game.hgss.src.pokegear.FlyMapInterface")
    presentation = ApplicationPresentation.new(FlyMapInterface.defaults())
  end
  self._active = {
    handle = handle,
    mode = mode,
    controller = controller,
    parentOwner = record.parentOwner,
    presentation = presentation,
    planResolved = false,
  }
  return handle
end

---@return boolean
function PokegearScriptHost:isActive()
  return self._active ~= nil
end

-- Whether a live call holds the companion lease. The field presents such a
-- call as a framed window over the live field, so the field's own script
-- cover has nothing to hide while it is live.
---@return boolean
function PokegearScriptHost:isCallActive()
  local active = self._active
  if active == nil then
    return false
  end
  return (active --[[@as table<string, unknown>]]).mode == "call"
end

-- The framed map presentation behind one open map: resolves the shared
-- two-pane layout against live display facts so the app draws scaled and
-- centralized in its chrome, and inverts host pointer input into the
-- selector's logical space so touch stays correct at any scale. Hosts
-- without display facts keep the controller's own unframed presentation.
---@param self PokegearScriptHost
---@param record table<string, unknown> the live map record
---@return table<string, unknown> the published application plan
---@return table<string, unknown> the controller status behind the plan
---@return { mode: string, content: table<string, unknown> } the resolve view behind the mapped input
local function resolveMapPlan(self, record)
  local session = assert(record.presentation, "map presentation needs its session")
  local controller = assert(record.controller, "map presentation needs its selector")
  local takeStatus = assert(controller.status, "map presentation reads the selector status")
  local controllerStatus = takeStatus(controller)
  local presentation = assert(controllerStatus.presentation, "map selectors publish their payload")
  local measureDisplay = assert(self._measureDisplay, "map presentation needs its display facts")
  local resolveView = {
    mode = record.mode,
    content = assert(presentation.content, "the map presentation carries its payload"),
  }
  session:resolve(assert(measureDisplay(), "map presentation needs current display facts"), resolveView)
  record.planResolved = true
  return session:plan(), controllerStatus, resolveView
end

-- Borrows the live application status for presentation: the detached
-- controller status while a child is open, nil while idle. Map children
-- with display facts publish the framed application plan instead of the
-- controller's own leaf renderers. Reads never mutate and never duplicate
-- an effect.
---@return table<string, unknown>?
function PokegearScriptHost:status()
  local active = self._active
  if active == nil then
    return nil
  end
  local record = active --[[@as table<string, unknown>]]
  if record.presentation == nil then
    local controller = record.controller --[[@as table<string, unknown>]]
    local takeStatus = controller.status --[[@as fun(self: table<string, unknown>): table<string, unknown>?]]
    assert(type(takeStatus) == "function", "companion applications publish their status")
    return takeStatus(controller)
  end
  local plan, controllerStatus
  if record.planResolved == true then
    local controller = assert(record.controller, "map status needs its selector")
    local takeStatus = assert(controller.status, "map status reads the selector status")
    controllerStatus = takeStatus(controller)
    plan = assert(record.presentation, "map status needs its session"):plan()
  else
    plan, controllerStatus = resolveMapPlan(self, record)
  end
  return {
    open = controllerStatus.open,
    mode = controllerStatus.mode,
    busy = controllerStatus.busy,
    dismissible = controllerStatus.dismissible,
    view = controllerStatus.view,
    presentation = plan,
  }
end

---@return table<string, unknown>?
function PokegearScriptHost:activeHandle()
  local active = self._active
  if active == nil then
    return nil
  end
  return (active --[[@as table<string, unknown>]]).handle --[[@as table<string, unknown>]]
end

-- Advances the live application one fixed step. Map children with display
-- facts resolve their framed layout first and invert host pointer input
-- into the selector's logical space before the selector steps; every other
-- child steps on the raw batch. Input that arrives after the terminal
-- result is retained without re-stepping, so repeated views never duplicate
-- an effect.
---@param handle table<string, unknown>
---@param events table[]
function PokegearScriptHost:step(handle, events)
  local active = activeFor(self, handle)
  assert(type(events) == "table", "companion applications step the event batch")
  local controller = active.controller --[[@as table<string, unknown>]]
  local takeResult = controller.takeResult --[[@as fun(self: table<string, unknown>): table<string, unknown>?]]
  if takeResult(controller) ~= nil then
    return
  end
  local updateFixed = controller.updateFixed --[[@as fun(self: table<string, unknown>, events: table)]]
  if active.presentation == nil then
    updateFixed(controller, events)
    return
  end
  local _, _, resolveView = resolveMapPlan(self, active)
  local session = assert(active.presentation, "mapped map steps need their session")
  updateFixed(controller, session:mapInput(events, resolveView))
end

-- Reads back the one terminal result, or nil while the call is live. The
-- result stays readable until the owner closes the handle, including
-- after cancellation releases the lease: the cancelled terminal result is
-- retained once and reads back identically.
---@param handle table<string, unknown>
---@return table<string, unknown>?
function PokegearScriptHost:result(handle)
  local active = self._active
  if active ~= nil then
    local record = active --[[@as table<string, unknown>]]
    if handle ~= record.handle then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "companion application handle is stale or foreign", {})
    end
    local controller = record.controller --[[@as table<string, unknown>]]
    local takeResult = controller.takeResult --[[@as fun(self: table<string, unknown>): table<string, unknown>?]]
    return takeResult(controller)
  end
  local retained = self._lastResult
  if retained ~= nil then
    local entry = retained --[[@as table<string, unknown>]]
    if handle == entry.handle then
      local result = entry.result --[[@as table<string, unknown>]]
      local detached = {}
      for key, value in pairs(result) do
        detached[key] = value
      end
      return detached
    end
  end
  Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "companion application handle is stale or foreign", {})
  return nil
end

-- Releases the live application exactly once. Closing an idle host is a
-- no-op so cancellation-then-close unwinds once; closing a foreign handle
-- while another application is live fails without touching it.
---@param handle table<string, unknown>
function PokegearScriptHost:close(handle)
  local active = self._active
  if active == nil then
    local retained = self._lastResult
    if
      retained ~= nil and handle == (retained --[[@as table<string, unknown>]]).handle
    then
      self._lastResult = nil
    end
    return
  end
  local record = active --[[@as table<string, unknown>]]
  if handle ~= record.handle then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "companion application handle is stale or foreign", {})
  end
  -- A scripted call launches the full pokegear overlay in the source,
  -- whose exit unconditionally remembers the phone card as last used;
  -- the bare script host mirrors that memory here.
  if
    (record --[[@as table<string, unknown>]]).mode == "call"
  then
    local state = self._state
    assert(
      type(state.setPreference) == "function",
      "scripted calls remember the phone card through the companion state"
    )
    state:setPreference("lastApp", "phone")
  end
  local controller = record.controller --[[@as table<string, unknown>]]
  local dispose = controller.dispose --[[@as fun(self: table<string, unknown>)]]
  dispose(controller)
  local session = record.presentation
  if session ~= nil then
    session:dispose()
  end
  self._active = nil
end

-- Cancels the live application: hangs its call up through the ordinary
-- input path so the terminal result stays available, retains that one
-- result, then releases the lease. Cancelling an idle host is a no-op,
-- so repeated cancellation unwinds once and stays terminal.
---@param reason string
function PokegearScriptHost:cancel(reason)
  assert(type(reason) == "string" and reason ~= "", "companion cancellation names its reason")
  local active = self._active
  if active == nil then
    return
  end
  local record = active --[[@as table<string, unknown>]]
  local controller = record.controller --[[@as table<string, unknown>]]
  local updateFixed = controller.updateFixed --[[@as fun(self: table<string, unknown>, events: table)]]
  updateFixed(controller, { { type = "cancel" } })
  local takeResult = controller.takeResult --[[@as fun(self: table<string, unknown>): table<string, unknown>?]]
  local terminal = takeResult(controller)
  if terminal ~= nil then
    self._lastResult = { handle = record.handle, result = terminal }
  end
  self:close(record.handle --[[@as table<string, unknown>]])
end

-- Save capture stays denied while a child owns the lease, including after
-- its terminal result until the return transition settles through close.
---@return boolean
function PokegearScriptHost:isStableForSave()
  return self._active == nil
end

-- The transient conversation engine over the borrowed owners: the host's
-- own pure projections (rematch tier, marker, seeking clear) never take a
-- lease or mutate anything but the named durable record.
---@return table<string, unknown>
function PokegearScriptHost:_phoneEngine()
  local PhoneCall = require("game.hgss.src.pokegear.PhoneCall")
  return PhoneCall.new({
    state = self._state,
    catalog = self._catalog,
    messages = self._messages,
    world = self._world,
    audio = self._audio,
    random = self._random,
  })
end

-- Answers the source rematch query: the native trainer tier the contact's
-- saved invitation resolves to, or numeric zero when none is on offer. Pure
-- read: no lease, no mutation.
---@param contact string
---@return { ready: boolean, trainerId: integer }
function PokegearScriptHost:queryRematch(contact)
  assert(isNonEmptyString(contact), "rematch queries name their contact")
  return self:_phoneEngine():queryRematch(contact)
end

-- Ends the contact's saved rematch invitation through the durable owner. The
-- source script calls this only after it has won the rematch it launched, so
-- a query, a loss, or a cancellation never reaches it.
---@param contact string
---@return { contact: string, ready: boolean }
function PokegearScriptHost:clearRematchSeeking(contact)
  assert(isNonEmptyString(contact), "rematch clears name their contact")
  return self:_phoneEngine():clearRematchSeeking(contact)
end

-- Whether the named contact is acquired. Pure read through the durable
-- owner.
---@param contact string
---@return boolean
function PokegearScriptHost:isContactRegistered(contact)
  assert(isNonEmptyString(contact), "registration queries name their contact")
  local phone = (self._state --[[@as table<string, unknown>]]).readPhone
  assert(type(phone) == "function", "the companion host reads registration through the companion state")
  local projection = phone(self._state)
  assert(type(projection) == "table", "the companion state carries its phone projection")
  local contacts = (projection --[[@as table<string, unknown>]]).contacts
  assert(type(contacts) == "table", "the phone projection carries its registered contacts")
  return (contacts --[[@as table<string, unknown>]])[contact] ~= nil
end

-- Registers one catalogued contact through the durable owner. Unknown
-- contacts fail with attribution instead of staging a plausible entry.
---@param contact string
function PokegearScriptHost:registerContact(contact)
  assert(isNonEmptyString(contact), "contact registration names its contact")
  local register = (self._state --[[@as table<string, unknown>]]).registerContact
  assert(type(register) == "function", "the companion host registers through the companion state")
  register(self._state, contact)
end

-- Drops held pointer capture on the live child, if any.
function PokegearScriptHost:cancelPointerCapture()
  local active = self._active
  if active ~= nil then
    local record = active --[[@as table<string, unknown>]]
    local session = record.presentation
    if session ~= nil then
      session:cancelPointers()
    end
    local controller = record.controller --[[@as table<string, unknown>]]
    local cancelCapture = (controller --[[@as table<string, unknown>]]).cancelPointerCapture
    if type(cancelCapture) == "function" then
      (cancelCapture --[[@as fun(self: table<string, unknown>)]])(controller)
    end
  end
end

-- Idempotent release of the logical lifetime: the live child unwinds
-- once and no later open succeeds.
function PokegearScriptHost:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self:cancel("companion host teardown")
end

return PokegearScriptHost
