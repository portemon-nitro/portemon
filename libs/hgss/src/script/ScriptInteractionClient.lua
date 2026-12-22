-- Script interaction client : the construction
-- point that replaced the pre-script interaction adapter. It resolves an
-- immutable InteractionIntent through the bindings manifest into a trigger
-- descriptor, composes the bound script, and starts it as the foreground
-- root through the scheduler so a newly resolved interaction may execute
-- during its trigger tick. The binding audit at load time guarantees every
-- interactable event is bound, so an unmapped intent reaching this client is
-- a composition fault (the session asserts on it) — there is no fallback.
-- Pure domain module: no love dependency.

---@class ScriptInteractionClient
---@field private _bindings table<string, unknown>
---@field private _compose fun(scriptId: string): table<string, unknown>|nil
---@field private _scheduler Scheduler
---@field private _worldState WorldState
---@field private _initLifecycleActive boolean
---@field private _initLifecycleInstanceId string|nil
local ScriptInteractionClient = {}
ScriptInteractionClient.__index = ScriptInteractionClient
local ScriptIdentity = require("libs.assets.src.ScriptIdentity")
local Bindings = require("libs.hgss.src.script.Bindings")

-- The closed set of facing-metatile scripts the field resolver may hand over.
local STANDARD_INTERACTION_SCRIPTS = {
  ["common.pokecenter_pc"] = true,
  ["common.field_headbutt"] = true,
  ["common.field_rock_climb"] = true,
  ["common.field_surf"] = true,
  ["common.field_waterfall"] = true,
  ["common.field_whirlpool"] = true,
  ["common.safari_place_object"] = true,
  ["common.safari_remove_object"] = true,
}

-- The dynamic follower keeps raw script id zero on its synthetic actor event
-- (see FieldActorManager.partnerEvent), so the generic binding would route
-- it to the inert no-op. Facing the partner must instead start the
-- ROM-derived following-mon script, which faces the follower and runs the
-- follower interaction task. The stable dynamic actor id is the precise
-- owner; the source object id pins the same retail partner.

-- The consume() outcome protocol shared with FieldSession: a consumed intent
-- either started a foreground script, found the field already owned, was
-- unavailable (it addresses a global standard script this composition does not
-- carry yet, so there is nothing to run), or was unmapped (a composition fault
-- the session asserts on). The session and every consumer read these
-- constants, never the literal strings.
ScriptInteractionClient.RESULTS = {
  started = "started",
  blocked = "blocked",
  unavailable = "unavailable",
  unmapped = "unmapped",
}

-- Retail following-mon interaction script behind a partner Action press.
ScriptInteractionClient.FOLLOWER_INTERACTION_SCRIPT = "common.following_mon"
ScriptInteractionClient.PARTNER_ACTOR_ID = "field:partner"
ScriptInteractionClient.PARTNER_OBJECT_EVENT_ID = 253

---@param intent table<string, unknown>
---@return boolean
local function isPartnerIntent(intent)
  if intent.kind ~= "object" or type(intent.object) ~= "table" then
    return false
  end
  local object = intent.object
  return object.actorId == ScriptInteractionClient.PARTNER_ACTOR_ID
    or object.objectEventId == ScriptInteractionClient.PARTNER_OBJECT_EVENT_ID
end

---@param opts table<string, unknown>
---@return ScriptInteractionClient
function ScriptInteractionClient.new(opts)
  assert(
    opts
      and opts.bindings
      and opts.compose
      and opts.scheduler
      and type(opts.worldState) == "table"
      and type(opts.worldState.setVar) == "function",
    "interaction client requires bindings, compose, scheduler, and world state"
  )
  return setmetatable({
    _bindings = opts.bindings,
    _compose = opts.compose,
    _scheduler = opts.scheduler,
    _worldState = opts.worldState,
    _scriptBankId = opts.scriptBankId,
    _initLifecycleActive = false,
    _initLifecycleInstanceId = nil,
  }, ScriptInteractionClient)
end

---@param target string|integer canonical script identity or zero-based index
---@param tick integer
---@param mapScene boolean source map-scene launch (frame table) rather than a map-load launch
---@return boolean started
function ScriptInteractionClient:startInitScript(target, tick, mapScene)
  local scriptId = target
  if type(target) == "number" then
    scriptId = ScriptIdentity.formatVanilla(assert(self._scriptBankId), target)
  end
  assert(type(scriptId) == "string", "map init target identity required")
  -- Source StartMapSceneScript (the frame table) runs a field task, so the
  -- field is not interactable while it lives; StartMapLoadScript (the
  -- load/transition/resume lifecycles) runs during the map load and owns
  -- nothing afterwards. A load lifecycle that starts while a scripted warp
  -- holds the foreground runs beside that blocked script as a background
  -- environment instead of taking the foreground away from it.
  local ownsField = mapScene == true
  if ownsField and self._scheduler:foregroundEnvironmentId() ~= nil then
    return false
  end
  local composed = self._compose(scriptId)
  if composed == nil then
    error("missing generated map-init script " .. scriptId)
  end
  local trigger = { type = "map_init", scriptId = scriptId }
  local instanceId
  if not ownsField and self._scheduler:foregroundEnvironmentId() ~= nil then
    instanceId = self._scheduler:createBackground(composed, trigger, tick)
  else
    instanceId = self._scheduler:startInteraction(trigger, composed, tick, ownsField)
    assert(instanceId ~= nil, "map-init scheduler start did not create an instance")
  end
  self._initLifecycleActive = true
  self._initLifecycleInstanceId = instanceId
  return true
end

-- A map-init lifecycle remains active until its own root completes. The entry
-- controller consumes this boundary after the scheduler has advanced the
-- current tick; cancellation and failure are not readiness.
---@return boolean
function ScriptInteractionClient:isInitLifecycleSettled()
  if not self._initLifecycleActive then
    return true
  end
  local instanceId = assert(self._initLifecycleInstanceId, "active map-init lifecycle instance missing")
  if not self._scheduler:isInitLifecycleSettled(instanceId) then
    return false
  end
  self._initLifecycleActive = false
  self._initLifecycleInstanceId = nil
  return true
end

function ScriptInteractionClient:setScriptBankId(scriptBankId)
  assert(
    type(scriptBankId) == "number" and scriptBankId >= 0 and scriptBankId % 1 == 0,
    "script bank id must be an integer"
  )
  self._scriptBankId = scriptBankId
end

-- Start one source map-scene script the field itself decided to run (a
-- forced phone call, an event cutscene): source StartMapSceneScript creates
-- a field task, so the field is not interactable while the script lives.
-- Returns the scheduler instance id, or nil when a foreground owner already
-- holds the field. A script that cannot compose is a composition fault
-- raised loudly.
---@param scriptId string
---@param tick integer
---@return string? instanceId
function ScriptInteractionClient:startSceneScript(scriptId, tick)
  assert(type(scriptId) == "string" and scriptId ~= "", "scene script identity required")
  assert(type(tick) == "number" and tick == tick and tick % 1 == 0 and tick >= 0, "tick required")
  if self._scheduler:foregroundEnvironmentId() ~= nil then
    return nil
  end
  local composed = self._compose(scriptId)
  if composed == nil then
    error("missing generated scene script " .. scriptId)
  end
  return self._scheduler:startInteraction({ type = "map_scene", scriptId = scriptId }, composed, tick, true)
end

-- Start a runtime-owned application script (e.g. the field-move entry)
-- through the existing compose/startInteraction mechanism with a
-- foreground claim. Returns the scheduler instance id, or the shared
-- blocked outcome without changing state when a foreground owner exists.
-- A registered builtin that cannot compose is a composition fault raised
-- loudly. Map-init lifecycle flags are never reused for this entry.
---@param scriptId string
---@param tick integer
---@param context { selfActor: string }? the actor a menu move targets, read by the script as its last-talked actor
---@return string instanceId | blocked
function ScriptInteractionClient:startApplicationScript(scriptId, tick, context)
  assert(type(scriptId) == "string" and scriptId ~= "", "application script identity required")
  assert(type(tick) == "number" and tick == tick and tick % 1 == 0 and tick >= 0, "tick required")
  if self._scheduler:foregroundEnvironmentId() ~= nil then
    return ScriptInteractionClient.RESULTS.blocked
  end
  local composed = self._compose(scriptId)
  if composed == nil then
    error("missing registered application script " .. scriptId)
  end
  -- Application scripts drive owned tasks; they take the foreground
  -- claim but never player input, or scripted player motion could never
  -- advance while the task runs. Menu and reopen edges stay barred by
  -- the foreground claim itself.
  local trigger = { type = "application", scriptId = scriptId }
  if context ~= nil then
    assert(type(context.selfActor) == "string" and context.selfActor ~= "", "application script actor must be named")
    trigger.selfActor = context.selfActor
  end
  local instanceId = self._scheduler:startInteraction(trigger, composed, tick, false)
  assert(instanceId ~= nil, "application script scheduler start did not create an instance")
  return instanceId
end

-- Resolve one intent into a trigger + composed descriptor, or nil when the
-- map event is not bound or the bound script cannot be composed.
---@param intent table<string, unknown> InteractionIntent
---@return table<string, unknown>|nil { trigger, composed }
function ScriptInteractionClient:resolve(intent)
  if isPartnerIntent(intent) then
    local scriptId = ScriptInteractionClient.FOLLOWER_INTERACTION_SCRIPT
    local composed = self._compose(scriptId)
    if composed == nil then
      error("missing composed follower interaction " .. scriptId)
    end
    return {
      trigger = Bindings.objectTrigger(intent, scriptId, intent.playerFacing),
      composed = composed,
    }
  end
  if intent.kind == "standard" then
    assert(STANDARD_INTERACTION_SCRIPTS[intent.scriptId] == true, "unknown standard field interaction")
    local composed = self._compose(intent.scriptId)
    if composed == nil then
      error("missing composed standard interaction " .. intent.scriptId)
    end
    return {
      trigger = { type = "standard", scriptId = intent.scriptId },
      composed = composed,
    }
  end
  local hit = self._bindings:resolveIntent(intent, intent.playerFacing)
  if hit == nil then
    return nil
  end
  local composed = self._compose(hit.scriptId)
  if composed == nil then
    return nil
  end
  return { trigger = hit.trigger, composed = composed }
end

-- Consume one interaction intent. Returns the RESULTS.started outcome when a
-- script now owns the field, RESULTS.blocked when a foreground script already
-- owns it, RESULTS.unavailable when the intent addresses a global standard
-- script this composition does not carry, or RESULTS.unmapped when nothing is
-- bound (the session treats that as a composition fault: the binding audit
-- guarantees every interactable event is bound). A started script may execute
-- during this tick.
---@param intent table<string, unknown> InteractionIntent
---@param tick integer
---@return string started|blocked|unavailable|unmapped
function ScriptInteractionClient:consume(intent, tick)
  if self._scheduler:foregroundEnvironmentId() ~= nil then
    return ScriptInteractionClient.RESULTS.blocked
  end
  local hit = self:resolve(intent)
  if hit == nil then
    -- A standard-script sentinel is a global script member, never a map-bank
    -- index: a composition that does not carry it has no script to run, and
    -- that is not the map-bank binding fault `unmapped` reports.
    if self._bindings:isStandardScriptIntent(intent) then
      return ScriptInteractionClient.RESULTS.unavailable
    end
    return ScriptInteractionClient.RESULTS.unmapped
  end
  if intent.kind == "background" and type(intent.background) == "table" and intent.background.type == 2 then
    local hiddenItem = intent.background.hiddenItem
    assert(type(hiddenItem) == "table", "hidden-item intent requires normalized source data")
    assert(
      type(hiddenItem.itemId) == "number"
        and type(hiddenItem.quantity) == "number"
        and type(hiddenItem.flagId) == "number",
      "hidden-item intent requires item, quantity, and collection flag"
    )
    self._worldState:setVar(0x8000, hiddenItem.itemId)
    self._worldState:setVar(0x8001, hiddenItem.quantity)
    self._worldState:setVar(0x8002, hiddenItem.flagId)
  end
  -- The root was selected by field/player/world event arbitration: it owns
  -- player input for its whole environment lifetime, with or without an
  -- explicit LOCK_PLAYER/LockAll opcode.
  self._scheduler:startInteraction(hit.trigger, hit.composed, tick, true)
  return ScriptInteractionClient.RESULTS.started
end

return ScriptInteractionClient
