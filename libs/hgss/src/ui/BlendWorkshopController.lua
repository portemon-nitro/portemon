-- Fixed-tick semantic controller for the solo blend workshop: owns the
-- local stage, selections and committed result over the
-- live Mart and mon services. Commands are bound once through the injected
-- MenuInteraction; gameplay writes go only through the service operations.

local Aprijuice = require("libs.hgss.src.items.Aprijuice")
local BlendWorkshopMenuSurface = require("libs.hgss.src.ui.BlendWorkshopMenuSurface")

local CUE_SELECT = "SEQ_SE_DP_SELECT"
local CUE_CANCEL = "SEQ_SE_GS_GEARCANCEL"

local APRICORN_KEYS = {
  "RED_APRICORN",
  "YLW_APRICORN",
  "BLU_APRICORN",
  "GRN_APRICORN",
  "PNK_APRICORN",
  "WHT_APRICORN",
  "BLK_APRICORN",
}

local APRICORN_LABELS = {
  RED_APRICORN = "Red",
  YLW_APRICORN = "Ylw",
  BLU_APRICORN = "Blu",
  GRN_APRICORN = "Grn",
  PNK_APRICORN = "Pnk",
  WHT_APRICORN = "Wht",
  BLK_APRICORN = "Blk",
}

local function copyValue(value)
  if type(value) ~= "table" then
    return value
  end
  local copy = {}
  for key, child in pairs(value) do
    copy[key] = copyValue(child)
  end
  return copy
end

local function recipientName(mon, slot)
  local name = mon.nickname
  if type(name) ~= "string" or name == "" then
    name = mon.species
  end
  if type(name) ~= "string" or name == "" then
    name = "Slot " .. tostring(slot + 1)
  end
  return name
end

---@class BlendWorkshopController
---@field private _service table<string, unknown>
---@field private _monService table<string, unknown>
---@field private _profile table<string, unknown>
---@field private _effect (fun(sequence: string))? borrowed audio boundary
---@field private _menuInteraction MenuInteraction per-open interaction owner
---@field private _menuCommands table<string, MenuSurface.CommandSpec>? the one executable binding
---@field private _localVersion integer local semantic state revision
---@field private _stage string? current workshop stage
---@field private _sourceOfferIndex integer? source domain offer identity
---@field private _standOfferIndex integer? juice-stand offer when opened by the stand script
---@field private _standUsed boolean whether a stand serving was drunk
---@field private _result table<string, unknown>? committed serving result
---@field private _message string? latest refusal or status message
---@field private _closed boolean
---@field private _hostResult table<string, unknown>?
---@field private _cachedView table<string, unknown>?
---@field private _viewKey string?
---@field private _disposed boolean
local BlendWorkshopController = {}
BlendWorkshopController.__index = BlendWorkshopController

---@param opts table<string, unknown>
---@return BlendWorkshopController
function BlendWorkshopController.new(opts)
  assert(type(opts) == "table", "blend workshop controller options must be a record")
  local service = assert(opts.service, "blend workshop controller requires the mart service")
  for _, method in ipairs({
    "aprijuiceState",
    "apricornQuantity",
    "aprijuiceOffer",
    "queueApricornForJuice",
    "acknowledgeAprijuiceCompletion",
    "feedAprijuice",
  }) do
    assert(type(service[method]) == "function", "blend workshop controller needs MartService." .. method)
  end
  local monService = assert(opts.monService, "blend workshop controller requires the mon service")
  for _, method in ipairs({ "partyCount", "partyRevision", "partyMon", "preparePartyBatch" }) do
    assert(type(monService[method]) == "function", "blend workshop controller needs HgssMonService." .. method)
  end
  local profile = assert(opts.profile, "blend workshop controller requires the live profile")
  assert(type(profile) == "table", "blend workshop controller profile must be a record")
  assert(opts.effect == nil or type(opts.effect) == "function", "blend workshop effect must be a function")
  if opts.standOfferIndex ~= nil then
    assert(
      type(opts.standOfferIndex) == "number"
        and opts.standOfferIndex % 1 == 0
        and opts.standOfferIndex >= 0
        and service:aprijuiceOffer(opts.standOfferIndex) ~= nil,
      "blend workshop stand offer must name an offerable juice"
    )
  end
  local menuInteraction = assert(opts.menuInteraction, "blend workshop controller requires its interaction owner")
  assert(type(menuInteraction.bindCommands) == "function", "blend workshop interaction must bind commands")
  local self = setmetatable({
    _service = service,
    _monService = monService,
    _profile = profile,
    _effect = opts.effect,
    _menuInteraction = menuInteraction,
    _menuCommands = nil,
    _localVersion = 0,
    _stage = opts.standOfferIndex ~= nil and "recipient" or nil,
    _sourceOfferIndex = opts.standOfferIndex,
    _standOfferIndex = opts.standOfferIndex,
    _standUsed = false,
    _result = nil,
    _message = nil,
    _closed = false,
    _hostResult = nil,
    _cachedView = nil,
    _viewKey = nil,
    _disposed = false,
  }, BlendWorkshopController)
  local commands = BlendWorkshopMenuSurface.commandSpecs(self:_commandHandlers())
  self._menuCommands = commands
  menuInteraction:bindCommands(commands)
  return self
end

---@return table<string, MenuSurface.CommandSpec>
function BlendWorkshopController:menuCommands()
  return assert(self._menuCommands, "workshop commands bind at construction")
end

---@return boolean
function BlendWorkshopController:isOpen()
  return not self._closed
end

---@return boolean
function BlendWorkshopController:isClosed()
  return self._closed
end

---@param sequence string
function BlendWorkshopController:_play(sequence)
  if self._effect ~= nil then
    self._effect(sequence)
  end
end

-- Entering a stage records the new semantic stage; focus selection stays
-- with the accepted publication and the interaction that owns it.
---@param stage string
function BlendWorkshopController:_enterStage(stage)
  self._stage = stage
end

---@param message string
function BlendWorkshopController:_setMessage(message)
  self._message = message
  self._localVersion = self._localVersion + 1
end

---@param message string
---@param targetStage string?
function BlendWorkshopController:_refuseServing(message, targetStage)
  self._message = message
  if targetStage ~= nil then
    if targetStage == "dashboard" then
      self._sourceOfferIndex = nil
    end
    self:_enterStage(targetStage)
  end
  self._localVersion = self._localVersion + 1
end

-- Builds the detached semantic view for one owner/revision snapshot,
-- normalizing completion readiness.
---@return table<string, unknown>
function BlendWorkshopController:_view()
  assert(not self._disposed, "a disposed workshop has no view")
  if self._closed then
    return assert(self._cachedView, "a closed workshop retains its last view")
  end
  local mixer = self._service:aprijuiceState()
  local partyRevision = self._monService:partyRevision()
  local partyCount = self._monService:partyCount()
  local wallet = self._profile.money
  assert(type(wallet) == "number", "workshop wallet balance must be numeric")

  local stage = self._stage
  if stage == nil then
    stage = mixer.notice ~= nil and "readyNotice" or "dashboard"
    self:_enterStage(stage)
  end
  if stage == "dashboard" and mixer.notice ~= nil then
    stage = "readyNotice"
    self:_enterStage(stage)
  elseif stage == "readyNotice" and mixer.notice == nil then
    stage = "dashboard"
    self:_enterStage(stage)
  elseif stage == "result" and self._result == nil then
    stage = (self._standOfferIndex ~= nil or self._sourceOfferIndex == Aprijuice.OWN_INDEX) and "recipient"
      or "dashboard"
    self:_enterStage(stage)
  end
  if stage == "recipient" then
    if self._sourceOfferIndex == nil then
      self:_enterStage("dashboard")
      self._sourceOfferIndex = nil
      stage = "dashboard"
    elseif
      self._sourceOfferIndex == Aprijuice.OWN_INDEX and self._service:aprijuiceOffer(Aprijuice.OWN_INDEX) == nil
    then
      self._sourceOfferIndex = nil
      self:_enterStage("dashboard")
      stage = "dashboard"
      self._localVersion = self._localVersion + 1
    end
  end
  assert(stage ~= nil, "workshop view resolved its stage")

  local queueRemaining = assert(mixer.queueRemaining, "mixer state carries its queue remaining count")
  assert(type(queueRemaining) == "number", "mixer queue remaining count is numeric")
  local queueFull = queueRemaining <= 0
  local viewKey = table.concat({
    tostring(self._localVersion),
    tostring(stage),
    tostring(self._sourceOfferIndex),
    tostring(mixer.revision),
    tostring(mixer.notice),
    tostring(mixer.servings),
    tostring(mixer.mixProgress),
    tostring(mixer.mildness),
    tostring(partyRevision),
    tostring(partyCount),
    tostring(wallet),
    tostring(self._message),
  }, "|")
  if self._cachedView ~= nil and self._viewKey == viewKey then
    return self._cachedView
  end

  local viewMixer = copyValue(mixer)
  local stock = {}
  for index, key in ipairs(APRICORN_KEYS) do
    local quantity = self._service:apricornQuantity(key)
    assert(type(quantity) == "number", "workshop stock quantity must be numeric")
    stock[index] = {
      key = key,
      label = assert(APRICORN_LABELS[key], "workshop stock label for " .. key),
      quantity = quantity,
      canAdd = quantity > 0,
    }
  end
  local view = {
    stage = stage,
    stock = stock,
    mixer = viewMixer,
    wallet = wallet,
    partyRevision = partyRevision,
    sourceOfferIndex = self._sourceOfferIndex,
    queueFull = queueFull,
    message = self._message,
    standOfferIndex = self._standOfferIndex,
  }

  if stage == "inspect" then
    local standRecord = self._standOfferIndex ~= nil
        and assert(self._service:aprijuiceOffer(self._standOfferIndex), "stand offer exists for tasting")
      or nil
    local inspectedFlavors = standRecord ~= nil and copyValue(standRecord.flavors) or copyValue(mixer.flavors)
    local inspectedMildness = standRecord ~= nil and standRecord.mildness or mixer.mildness
    local record = { flavors = copyValue(inspectedFlavors), mildness = inspectedMildness }
    view.inspect = {
      flavors = inspectedFlavors,
      mildness = inspectedMildness,
      rank = Aprijuice.rank(record),
      queue = copyValue(mixer.queue),
      mixProgress = mixer.mixProgress,
      servings = mixer.servings,
      notice = mixer.notice,
      standOfferIndex = self._standOfferIndex,
    }
  elseif stage == "recipient" then
    local recipients = {}
    for slot = 0, partyCount - 1 do
      local mon = self._monService:partyMon(slot)
      local isEgg = mon.isEgg == true
      recipients[#recipients + 1] = {
        slot = slot,
        name = recipientName(mon, slot),
        isEgg = isEgg,
        eligible = not isEgg,
      }
    end
    view.recipients = recipients
  elseif stage == "result" then
    view.result = copyValue(assert(self._result, "result view carries its committed result"))
  end
  self._cachedView = view
  self._viewKey = viewKey
  return view
end

---@return table<string, unknown>
function BlendWorkshopController:status()
  assert(not self._disposed, "a disposed blend workshop has no status")
  return self:_view()
end

---@return table<string, unknown>?
function BlendWorkshopController:takeResult()
  local result = self._hostResult
  self._hostResult = nil
  return result
end

---@param record table<string, unknown>
function BlendWorkshopController:_handleAdd(record)
  assert(self._stage == "dashboard", "workshop add belongs to the dashboard")
  local mixer = self._service:aprijuiceState()
  if record.revision ~= mixer.revision then
    self:_setMessage("Stock changed. Retry.")
    return
  end
  if mixer.queueRemaining <= 0 then
    self:_setMessage("Blend queue is full.")
    return
  end
  if not self._service:queueApricornForJuice(record.ingredientKey, record.revision) then
    self:_setMessage("Cannot add that item.")
    return
  end
  self._message = nil
  self._localVersion = self._localVersion + 1
end

---@param record table<string, unknown>
function BlendWorkshopController:_handleInspect(record)
  assert(
    self._stage == "dashboard" or (self._standOfferIndex ~= nil and self._stage == "recipient"),
    "workshop inspection belongs to the dashboard or the stand picker"
  )
  local mixer = self._service:aprijuiceState()
  if record.revision ~= mixer.revision then
    self:_setMessage("Blend changed. Retry.")
    return
  end
  if self._standOfferIndex == nil then
    if #mixer.queue > 0 then
      self:_setMessage("Blend is still improving.")
      return
    end
    if mixer.servings <= 0 then
      self:_setMessage("No finished blend to inspect.")
      return
    end
  end
  self:_enterStage("inspect")
  self._result = nil
  self._message = nil
  self._localVersion = self._localVersion + 1
end

---@param record table<string, unknown>
function BlendWorkshopController:_handleOwnServe(record)
  assert(self._stage == "dashboard", "workshop serving belongs to the dashboard")
  local mixer = self._service:aprijuiceState()
  if record.revision ~= mixer.revision then
    self:_setMessage("No own serving ready.")
    return
  end
  if #mixer.queue > 0 then
    self:_setMessage("Blend is still improving.")
    return
  end
  if mixer.servings <= 0 or self._service:aprijuiceOffer(Aprijuice.OWN_INDEX) == nil then
    self:_setMessage("No own serving ready.")
    return
  end
  self._sourceOfferIndex = Aprijuice.OWN_INDEX
  self._result = nil
  self._message = nil
  self:_enterStage("recipient")
  self._localVersion = self._localVersion + 1
end

---@param record table<string, unknown>
function BlendWorkshopController:_handleSelectRecipient(record)
  assert(self._stage == "recipient", "workshop recipient selection belongs to the recipient stage")
  local mixer = self._service:aprijuiceState()
  local partyRevision = self._monService:partyRevision()
  if
    record.revision ~= mixer.revision
    or record.partyRevision ~= partyRevision
    or record.offerIndex ~= self._sourceOfferIndex
  then
    self:_setMessage("Selection changed. Retry.")
    return
  end
  local slot = record.slot
  if slot < 0 or slot >= self._monService:partyCount() then
    self:_setMessage("Recipient unavailable.")
    return
  end
  local mon = self._monService:partyMon(slot)
  if mon.isEgg == true then
    self:_setMessage("An Egg cannot receive.")
    return
  end
  local offerIndex = assert(self._sourceOfferIndex, "recipient stage keeps its source offer")
  if offerIndex == Aprijuice.OWN_INDEX then
    if self._service:aprijuiceOffer(Aprijuice.OWN_INDEX) == nil then
      self:_refuseServing("No own serving remains.", "dashboard")
      return
    end
  else
    assert(self._standOfferIndex ~= nil, "recipient stage keeps its source offer")
  end
  local committed = self._service:feedAprijuice(offerIndex, slot, partyRevision, self._monService, mixer.revision)
  if not committed then
    self:_setMessage("Serving failed. Retry.")
    return
  end
  if self._standOfferIndex ~= nil then
    self._standUsed = true
  end
  self._result = {
    offerIndex = offerIndex,
    slot = slot,
    servings = committed.servings,
    aprijuice = copyValue(committed.aprijuice),
    charged = committed.charged,
    price = 0,
    recipientName = recipientName(mon, slot),
  }
  self._message = nil
  self:_enterStage("result")
  self._localVersion = self._localVersion + 1
end

---@param record table<string, unknown>
function BlendWorkshopController:_handleAcknowledge(record)
  assert(self._stage == "readyNotice", "workshop acknowledgment belongs to the ready notice")
  local mixer = self._service:aprijuiceState()
  if
    record.revision ~= mixer.revision
    or record.notice ~= mixer.notice
    or not self._service:acknowledgeAprijuiceCompletion(record.revision)
  then
    self:_setMessage("Notice changed. Retry.")
    return
  end
  self:_enterStage("dashboard")
  self._message = nil
  self._localVersion = self._localVersion + 1
end

---@param record table<string, unknown>
function BlendWorkshopController:_handleBack(record)
  if record.stage ~= self._stage then
    self:_setMessage("Screen changed. Retry.")
    return
  end
  local stage = self._stage
  if stage == "inspect" then
    self:_enterStage(self._standOfferIndex ~= nil and "recipient" or "dashboard")
  elseif stage == "recipient" then
    if self._standOfferIndex ~= nil then
      self._closed = true
      self._hostResult = { kind = "closed", juiceUsed = self._standUsed }
      self._result = nil
      self._message = nil
      self._localVersion = self._localVersion + 1
      return
    end
    self._sourceOfferIndex = nil
    self:_enterStage("dashboard")
  elseif stage == "result" then
    local target = (self._standOfferIndex ~= nil or self._sourceOfferIndex == Aprijuice.OWN_INDEX) and "recipient"
      or "dashboard"
    self._result = nil
    if target == "dashboard" then
      self._sourceOfferIndex = nil
    end
    self:_enterStage(target)
  else
    error("workshop back does not belong to stage " .. tostring(stage), 0)
  end
  self._message = nil
  self._localVersion = self._localVersion + 1
end

---@param record table<string, unknown>
function BlendWorkshopController:_handleContinue(record)
  assert(self._stage == "result", "workshop continue belongs to the result stage")
  if record.stage ~= self._stage then
    self:_setMessage("Screen changed. Retry.")
    return
  end
  local target = (self._standOfferIndex ~= nil or self._sourceOfferIndex == Aprijuice.OWN_INDEX) and "recipient"
    or "dashboard"
  self._result = nil
  if target == "dashboard" then
    self._sourceOfferIndex = nil
  end
  self._message = nil
  self:_enterStage(target)
  self._localVersion = self._localVersion + 1
end

---@param record table<string, unknown>
function BlendWorkshopController:_handleClose(record)
  if record.stage ~= self._stage then
    self:_setMessage("Screen changed. Retry.")
    return
  end
  self._closed = true
  self._hostResult = self._standOfferIndex ~= nil and { kind = "closed", juiceUsed = self._standUsed }
    or { kind = "closed" }
  self._result = nil
  self._message = nil
  self._localVersion = self._localVersion + 1
end

---@return table<string, fun(action: table<string, unknown>, origin: string, event: table<string, unknown>?): unknown?>
function BlendWorkshopController:_commandHandlers()
  ---@param kind string
  ---@param methodName string
  ---@return fun(action: table<string, unknown>, origin: string, event: table<string, unknown>?): unknown?
  local function bind(kind, methodName)
    local method = assert(BlendWorkshopController[methodName], "workshop command handler " .. methodName)
    local function handler(action, _, _)
      assert(not self._disposed, "a disposed workshop executes no command")
      method(self, action)
      if not self._disposed then
        self:_play(kind == "close" and CUE_CANCEL or CUE_SELECT)
      end
      return nil
    end
    return handler
  end
  return {
    add = bind("add", "_handleAdd"),
    inspect = bind("inspect", "_handleInspect"),
    ownServe = bind("ownServe", "_handleOwnServe"),
    close = bind("close", "_handleClose"),
    acknowledge = bind("acknowledge", "_handleAcknowledge"),
    back = bind("back", "_handleBack"),
    selectRecipient = bind("selectRecipient", "_handleSelectRecipient"),
    continue = bind("continue", "_handleContinue"),
  }
end

---@param event table<string, unknown>
function BlendWorkshopController:_dispatchPointer(event)
  if event.type == "pointer_down" then
    assert(type(event.pointerId) == "string", "workshop pointer press needs a pointer id")
    local outcome = self._menuInteraction:pointer({
      type = "down",
      pointerId = event.pointerId,
      x = assert(event.x, "workshop pointer press needs its x"),
      y = assert(event.y, "workshop pointer press needs its y"),
    })
    assert(outcome == nil, "workshop controls activate on release only")
  elseif event.type == "pointer_up" then
    self._menuInteraction:pointer({
      type = "up",
      pointerId = assert(event.pointerId, "workshop pointer release needs a pointer id"),
      x = assert(event.x, "workshop pointer release needs its x"),
      y = assert(event.y, "workshop pointer release needs its y"),
      dragged = event.dragged == true,
    })
  elseif event.type == "pointer_move" then
    self._menuInteraction:pointer({
      type = "move",
      pointerId = assert(event.pointerId, "workshop pointer move needs a pointer id"),
      x = assert(event.x, "workshop pointer move needs its x"),
      y = assert(event.y, "workshop pointer move needs its y"),
    })
  end
end

---@param event table<string, unknown>
function BlendWorkshopController:_navigate(event)
  local direction = assert(event.direction, "workshop navigation needs a direction")
  local change = self._menuInteraction:focusChange(direction)
  if change.moved then
    self:_play(CUE_SELECT)
  end
end

function BlendWorkshopController:_cancel()
  if self._stage == "readyNotice" then
    local mixer = self._service:aprijuiceState()
    self._menuInteraction:executeCommand({
      kind = "acknowledge",
      notice = mixer.notice,
      revision = mixer.revision,
    }, "keyboard")
    return
  end
  local kind = self._stage == "dashboard" and "close" or "back"
  self._menuInteraction:executeCommand({ kind = kind, stage = self._stage }, "keyboard")
end

-- Processes ordered input until close or until a command changes stage.
-- The successor stage owns the next input batch; remaining events in the
-- batch that admitted the transition are retired rather than dispatched
-- under the old stage's plan or scope.
---@param events table[]
---@return boolean boundary true when the batch ended at a stage or close boundary
function BlendWorkshopController:step(events)
  assert(not self._disposed, "a disposed workshop steps nothing")
  assert(type(events) == "table", "workshop input must be an ordered event array")
  if self._closed then
    return true
  end
  for _, event in ipairs(events) do
    local stageBefore = self._stage
    assert(type(event) == "table" and type(event.type) == "string", "workshop input events need a type")
    if event.type == "pointer_cancel" then
      self:cancelPointerCapture()
    elseif event.type == "pointer_down" or event.type == "pointer_up" or event.type == "pointer_move" then
      self:_dispatchPointer(event)
    elseif event.type == "navigate" then
      self:_navigate(event)
    elseif event.type == "confirm" then
      self._menuInteraction:activateFocused()
    elseif event.type == "cancel" then
      self:_cancel()
    end
    if self._closed then
      return true
    end
    if self._stage ~= stageBefore then
      return true
    end
  end
  return false
end

function BlendWorkshopController:cancelPointerCapture()
  if self._disposed then
    return
  end
  self._menuInteraction:invalidate()
end

function BlendWorkshopController:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self._menuInteraction:invalidate()
  self._result = nil
  self._message = nil
  self._hostResult = nil
  self._sourceOfferIndex = nil
  self._cachedView = nil
  self._viewKey = nil
  self._closed = true
end

return BlendWorkshopController
