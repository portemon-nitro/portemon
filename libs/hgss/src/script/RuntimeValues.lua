-- Script value, message, condition, actor, and reference evaluation. This
-- pure module owns runtime data resolution independently of graph execution.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")

local RuntimeValues = {}

-- HGSS battle-result and standard-message policy (battle_setup.c,
-- scrcmd_message.c gScriptStdMsgBanks). This collaborator owns every
-- game-specific outcome word so the generic interpreter only dispatches,
-- evaluates, writes back and yields.
RuntimeValues.battleWonWords = { win = true }
-- IsBattleResultWin: only a loss (2) and a draw (3) read as not-won; a win,
-- a capture and either fleeing side read as won.
RuntimeValues.nativeLossWords = { [2] = true, [3] = true }
-- ScrCmd_StaticWildWonOrCaughtCheck: a win (1) or a capture (4) reads as won.
RuntimeValues.staticWonOrCaughtWords = { [1] = true, [4] = true }
-- Outcome queries that return TRUE natively resume on the following tick.
RuntimeValues.battleTickContexts = {
  native_won = true,
  static_wild_won_or_caught = true,
  latis_caught = true,
  static_encounter_outcome = true,
}
-- Retail gScriptStdMsgBanks: day-of-week siblings, field moves, Cameron the
-- photographer, pokemart and various shops.
RuntimeValues.stdMessageBanks = { [0] = 752, [1] = 211, [2] = 30, [3] = 435 }

---@param native unknown
---@param scriptId string|nil
---@return integer
function RuntimeValues.validateNativeOutcome(native, scriptId)
  if type(native) ~= "number" or native % 1 ~= 0 or native < 0 or native > 6 then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "battle results report a native outcome code",
      { scriptId = scriptId }
    )
  end
  return assert(native, "the native outcome validated")
end

---@param index unknown
---@return integer bank id, or zero outside the retail table
function RuntimeValues.stdMessageBank(index)
  local banks = RuntimeValues.stdMessageBanks
  local bank = type(index) == "number" and banks[index] or nil
  if bank == nil then
    return 0
  end
  return bank
end

-- The HGSS battle-result interpretation the generic interpreter dispatches to.
-- One owner for every game-specific word: the won/loss polarities, the
-- result-variable identity, the capture word and the yielding contexts.
-- The interpreter evaluates nothing game-specific itself; it only supplies
-- the requested context, the committed receipt and the run for variable
-- reads, then writes back the answered code and yields when told to.
RuntimeValues.BATTLE_RESULT_VARIABLE = "VAR_BATTLE_RESULT"
RuntimeValues.LATIS_CAPTURE_WORD = 4

---@param node table<string, unknown> the battle_result node (context, useResultVariable)
---@param latest table<string, unknown>? the committed battle receipt
---@param run table<string, unknown> the running script
---@return integer code the source-shaped answer
---@return boolean shouldYield whether the source query resumes one tick later
function RuntimeValues.evaluateBattleResult(node, latest, run)
  assert(type(node) == "table", "battle result evaluation needs its node")
  assert(type(run) == "table", "battle result evaluation needs its run")
  local function committedNative()
    if latest == nil then
      return 0
    end
    assert(type(latest) == "table", "battle results stay records")
    local native = latest.nativeOutcome
    if native == nil then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "a committed battle receipt names its native outcome",
        { scriptId = run.instance.scriptId }
      )
    end
    return RuntimeValues.validateNativeOutcome(native, run.instance.scriptId)
  end
  local context = node.context
  local code = 0
  if context == "native_won" then
    -- No recorded battle reads the zero-initialized native outcome, which
    -- the source query reports as won; every settled battle reads its own
    -- committed code.
    code = RuntimeValues.nativeLossWords[committedNative()] == true and 0 or 1
  elseif context == "static_wild_won_or_caught" then
    -- The command reads only its selected authority: the battle-result
    -- variable when its raw flag says so, otherwise the committed raw
    -- outcome word. An irrelevant malformed receipt never faults a
    -- variable-selected query.
    local native
    if node.useResultVariable == true then
      native = RuntimeValues.evaluateValue({ value = "var", id = RuntimeValues.BATTLE_RESULT_VARIABLE }, run)
      native = RuntimeValues.validateNativeOutcome(native, run.instance.scriptId)
    else
      native = committedNative()
    end
    code = RuntimeValues.staticWonOrCaughtWords[native] == true and 0 or 1
  elseif context == "latis_caught" then
    code = committedNative() == RuntimeValues.LATIS_CAPTURE_WORD and 0 or 1
  elseif context == "static_encounter_outcome" then
    code = committedNative()
  else
    if latest ~= nil then
      assert(type(latest) == "table", "battle results stay records")
      if type(latest.result) ~= "string" then
        Errors.raise(
          ScriptErrors.SCRIPT_INVALID_REFERENCE,
          "battle results report an outcome word",
          { scriptId = run.instance.scriptId }
        )
      end
      if RuntimeValues.battleWonWords[latest.result] == true then
        code = 1
      end
    end
  end
  return code, RuntimeValues.battleTickContexts[context] == true
end

local PLAYER_GENDER_MALE = 0
local SPRITE_HERO = 0
local SPRITE_HEROINE = 97
-- Retail `include/constants/flags.h::TRAINER_FLAG_BASE`: a defeated trainer
-- persists as the ordinary numeric event flag above this offset.
local TRAINER_FLAG_BASE = 0x550
local FLAG_ID_MAX = 0xFFFF
local MAX_SOURCE_TRAINER = FLAG_ID_MAX - TRAINER_FLAG_BASE

-- The ordinary numeric event flag a defeated trainer persists as
-- (include/constants/flags.h::TRAINER_FLAG_BASE). The source reads a 16-bit
-- trainer number, but the flag store keys are unsigned 16-bit too, so only
-- numbers whose computed flag id stays in that domain are referenceable; a
-- larger number faults at the reference instead of naming a flag the store
-- would reject later.
---@param trainer unknown
---@param scriptId string|nil
---@return integer
function RuntimeValues.trainerFlagId(trainer, scriptId)
  if
    type(trainer) ~= "number"
    or trainer ~= trainer
    or trainer % 1 ~= 0
    or trainer < 0
    or trainer > MAX_SOURCE_TRAINER
  then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "trainer number must resolve to an event flag id",
      { scriptId = scriptId, trainer = tostring(trainer) }
    )
  end
  return TRAINER_FLAG_BASE + trainer
end

local SEMANTIC_STYLES = {
  sign = "hgss.signpost",
  trainer_tip = "hgss.trainer_tip",
}

---@param appearance string
---@return string|nil
function RuntimeValues.semanticStyleId(appearance)
  return SEMANTIC_STYLES[appearance]
end

-- Source direction codes for the player's facing. The field keeps the
-- facing as a semantic string; generated scripts compare against these
-- numeric codes, so the conversion happens once at the script boundary.
local PLAYER_FACING_CODES = { north = 0, south = 1, west = 2, east = 3 }

-- Encode a semantic facing to its source direction code. An unknown
-- facing is a composition error, never a silent default.
---@param facing unknown
---@param run table<string, unknown>
---@return integer
function RuntimeValues.encodeFacing(facing, run)
  local code = type(facing) == "string" and PLAYER_FACING_CODES[facing] or nil
  if code == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "unknown facing " .. tostring(facing),
      { scriptId = run.instance.scriptId, facing = facing }
    )
  end
  return assert(code, "facing code resolved")
end

---@param facing unknown
---@param run table<string, unknown>
---@return integer
function RuntimeValues.encodePlayerFacing(facing, run)
  return RuntimeValues.encodeFacing(facing, run)
end

-- The source direction code a script variable carries for an object facing
-- write (0 north, 1 south, 2 west, 3 east). One authoritative conversion: the
-- script runtime decodes facing operands through it and the maps service uses
-- it for the dynamic-warp direction.
local DIRECTION_BY_CODE = { [0] = "north", [1] = "south", [2] = "west", [3] = "east" }

-- Decode an evaluated direction operand to its cardinal direction: a lowered
-- literal already carries the name, a source variable carries the code. An
-- unknown value answers nil so each caller can raise its own attributed error.
---@param value unknown
---@return string|nil
function RuntimeValues.sourceDirection(value)
  if type(value) == "string" and PLAYER_FACING_CODES[value] ~= nil then
    return value
  end
  if type(value) == "number" then
    return DIRECTION_BY_CODE[value]
  end
  return nil
end

---@param value unknown
---@param run table<string, unknown>
---@return string
function RuntimeValues.decodeDirection(value, run)
  local direction = RuntimeValues.sourceDirection(value)
  if direction == nil then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "unknown source direction " .. tostring(value), {
      scriptId = run.instance.scriptId,
      direction = tostring(value),
    })
  end
  return assert(direction)
end

-- Write a value reference: locals and vars are writable; args are read-only
-- call data (writing one is an invalid reference). Shared by node handlers
-- and the scheduler's task-result write.
---@param ref unknown
---@param value unknown
---@param run table<string, unknown>
function RuntimeValues.writeRef(ref, value, run)
  if type(ref) ~= "table" or ref.value == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "result reference is not a value",
      { scriptId = run.instance.scriptId, nodeId = run.node.nodeId }
    )
  end
  if ref.value == "local" then
    run.instance.locals[ref.name] = value
    return
  end
  if ref.value == "var" then
    run.services.world:setVar(ref.id, value)
    return
  end
  Errors.raise(
    ScriptErrors.SCRIPT_INVALID_REFERENCE,
    "cannot write to a " .. ref.value .. " reference",
    { scriptId = run.instance.scriptId, nodeId = run.node.nodeId }
  )
end

-- Evaluate a value reference to a runtime scalar.
---@param v unknown
---@param run table<string, unknown>
---@return unknown
function RuntimeValues.evaluateValue(v, run)
  if type(v) ~= "table" or v.value == nil then
    return v
  end
  local kind = v.value
  if kind == "var" then
    return run.services.world:getVar(v.id)
  elseif kind == "local" then
    local value = run.instance.locals[v.name]
    if value == nil then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "unset local " .. v.name,
        { scriptId = run.instance.scriptId, localName = v.name }
      )
    end
    return value
  elseif kind == "arg" then
    local frame = run.instance:topFrame()
    local value = frame and frame.args and frame.args[v.name]
    if value == nil then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "unset argument " .. v.name,
        { scriptId = run.instance.scriptId, argName = v.name }
      )
    end
    return value
  elseif kind == "scaled_coordinate" then
    return RuntimeValues.evaluateValue(v.coordinate, run) + 32 * v.chunkOffset
  elseif kind == "flag_value" then
    local flagId = RuntimeValues.evaluateValue(v.flag, run)
    return run.services.world:isFlagSet(flagId) and 1 or 0
  elseif kind == "trainer_flag_id" then
    -- ScriptGetVar semantics: the trainer number is a literal or a live
    -- variable.
    return RuntimeValues.trainerFlagId(RuntimeValues.evaluateValue(v.trainer, run), run.instance.scriptId)
  elseif kind == "player_gender_value" then
    return run.services.player:gender()
  elseif kind == "friend_sprite_value" then
    -- The opening friend uses the sprite for the gender opposite the player.
    if run.services.player:gender() ~= PLAYER_GENDER_MALE then
      return SPRITE_HERO
    end
    return SPRITE_HEROINE
  elseif kind == "object_id" then
    local actorId = RuntimeValues.resolveActor(v.ref, run)
    local id = run.services.actors:id(actorId)
    if id == nil then
      Errors.raise(
        ScriptErrors.SCRIPT_ACTOR_NOT_FOUND,
        "actor has no numeric id",
        { scriptId = run.instance.scriptId, actor = tostring(actorId) }
      )
    end
    return id
  elseif kind == "trigger_background_id" then
    local backgroundId = run.instance.trigger and run.instance.trigger.backgroundId
    if backgroundId == nil then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "no background trigger context",
        { scriptId = run.instance.scriptId }
      )
    end
    return backgroundId
  elseif kind == "trigger_direction" then
    local playerFacing = run.instance.trigger and run.instance.trigger.playerFacing
    if playerFacing == nil then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "no trigger context", { scriptId = run.instance.scriptId })
    end
    return playerFacing
  end
  Errors.raise(
    ScriptErrors.SCRIPT_INVALID_REFERENCE,
    "unknown value kind " .. tostring(kind),
    { scriptId = run.instance.scriptId }
  )
  return nil
end

-- Resolve an id_or_var operand to the world id it names. A variable
-- reference names its own variable (the translator emits var refs for
-- var-range operands, e.g. copy_var/set_var, and the source operand IS the
-- variable id); every other form evaluates as before (a direct string or
-- numeric id passes through, local/arg references dereference).
---@param v unknown
---@param run table<string, unknown>
---@return unknown
function RuntimeValues.resolveIdOperand(v, run)
  if type(v) == "table" and v.value == "var" then
    return v.id
  end
  return RuntimeValues.evaluateValue(v, run)
end

local function copySerializable(value)
  if type(value) ~= "table" then
    return value
  end
  local copy = {}
  for key, child in pairs(value) do
    copy[key] = copySerializable(child)
  end
  return copy
end

-- Resolve a mart graph operation into the serializable descriptor consumed by
-- the registered task. Dynamic selectors are read once at launch.
---@param node table<string, unknown>
---@param run table<string, unknown>
---@return table<string, unknown>
function RuntimeValues.martTaskSpec(node, run)
  local descriptor = { kind = node.kind }
  if node.selector ~= nil then
    local selector = RuntimeValues.evaluateValue(node.selector, run)
    if
      type(selector) ~= "number"
      or selector ~= selector
      or selector == math.huge
      or selector == -math.huge
      or selector % 1 ~= 0
      or selector < 0
      or selector > 0xFFFF
    then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "mart selector must resolve to an unsigned 16-bit integer",
        { scriptId = run.instance.scriptId, selector = selector }
      )
    end
    descriptor.selector = selector
  end
  if node.stock ~= nil then
    descriptor.stock = copySerializable(node.stock)
  end
  return descriptor
end

-- Queries use the same active host as launch tasks and normalize domain
-- values to the integer conventions of HGSS script variables.
---@param kind string
---@param run table<string, unknown>
---@return integer
function RuntimeValues.martQuery(kind, run)
  local host = run.services.mart
  if host == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_SERVICE_MISSING,
      "mart service is unavailable",
      { scriptId = run.instance.scriptId }
    )
  end
  host = assert(host, "mart service is present after the missing-service error")
  local value = host:query(kind)
  if kind == "athlete_available" and type(value) == "boolean" then
    return value and 1 or 0
  end
  local maximum = kind == "athlete_available" and 1 or kind == "card_prefix" and 27 or nil
  if
    maximum == nil
    or type(value) ~= "number"
    or value ~= value
    or value == math.huge
    or value == -math.huge
    or value % 1 ~= 0
    or value < 0
    or value > maximum
  then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "mart query returned an invalid value",
      { scriptId = run.instance.scriptId, kind = kind, value = value }
    )
  end
  return value
end

-- Resolve a semantic message descriptor before it crosses into a host. This
-- keeps dynamic operands and gender selection in the runtime, while the
-- dialogue/menu hosts retain one concrete-message resolution contract.
---@param message unknown
---@param run table<string, unknown>
---@return unknown
function RuntimeValues.evaluateMessage(message, run)
  if type(message) ~= "table" then
    return message
  end
  if message.value ~= nil then
    return RuntimeValues.evaluateValue(message, run)
  end
  if message.message == "external" then
    return {
      message = "external",
      bank = RuntimeValues.evaluateValue(message.bank, run),
      id = RuntimeValues.evaluateValue(message.id, run),
    }
  end
  if message.message == "easy_chat" then
    return {
      message = "easy_chat",
      bank = message.bank,
      number = message.number,
      words = { message.words[1], message.words[2] },
    }
  end
  -- Plain sentence payloads produced by domain services (no descriptor
  -- tag): with words they name an easy_chat sentence; a bare bank and
  -- number name an external message.
  if type(message.bank) == "number" and type(message.number) == "number" then
    if message.words ~= nil then
      return {
        message = "easy_chat",
        bank = message.bank,
        number = message.number,
        words = { message.words[1], message.words[2] },
      }
    end
    return {
      message = "external",
      bank = message.bank,
      id = message.number,
    }
  end
  if message.text == "gendered_message" then
    local gender = run.services.player:gender()
    return RuntimeValues.evaluateMessage(gender == 0 and message.male or message.female, run)
  end
  Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "unknown message reference form", { message = message })
  return nil
end

-- Evaluate a condition to a boolean.
---@param condition unknown
---@param run table<string, unknown>
---@return boolean
function RuntimeValues.evaluateCondition(condition, run)
  if type(condition) ~= "table" or condition.condition == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "expected a condition descriptor",
      { scriptId = run.instance.scriptId }
    )
  end
  local kind = condition.condition
  if kind == "compare" then
    local left = RuntimeValues.evaluateValue(condition.left, run)
    local right = RuntimeValues.evaluateValue(condition.right, run)
    local op = condition.operator
    if op == "eq" then
      return left == right
    end
    if op == "ne" then
      return left ~= right
    end
    if type(left) ~= type(right) then
      return false
    end
    if op == "lt" then
      return left < right
    end
    if op == "le" then
      return left <= right
    end
    if op == "gt" then
      return left > right
    end
    if op == "ge" then
      return left >= right
    end
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "unknown compare operator " .. tostring(op),
      { scriptId = run.instance.scriptId }
    )
  elseif kind == "flag" then
    local flagId = RuntimeValues.evaluateValue(condition.id, run)
    return run.services.world:isFlagSet(flagId) == condition.expected
  elseif kind == "not" then
    return not RuntimeValues.evaluateCondition(condition.operand, run)
  elseif kind == "all" then
    for _, sub in ipairs(condition.conditions) do
      if not RuntimeValues.evaluateCondition(sub, run) then
        return false
      end
    end
    return true
  elseif kind == "any" then
    for _, sub in ipairs(condition.conditions) do
      if RuntimeValues.evaluateCondition(sub, run) then
        return true
      end
    end
    return false
  elseif kind == "actor_exists" then
    return RuntimeValues.actorExists(condition.ref, run)
  elseif kind == "truthy" then
    local value = RuntimeValues.evaluateValue(condition.value, run)
    return value ~= false and value ~= nil
  end
  Errors.raise(
    ScriptErrors.SCRIPT_INVALID_REFERENCE,
    "unknown condition kind " .. tostring(kind),
    { scriptId = run.instance.scriptId }
  )
  return false
end

-- Evaluate a numeric local map-object index reference (the pinned
-- MapObjectManager_GetFirstActiveObjectByID path).
---@param ref table<string, unknown>
---@param run table<string, unknown>
---@return integer
function RuntimeValues.evaluateMapIndex(ref, run)
  local mapIndex = ref.mapIndex
  if type(mapIndex) == "table" then
    mapIndex = RuntimeValues.evaluateValue(mapIndex, run)
  end
  if type(mapIndex) ~= "number" or mapIndex < 0 or mapIndex ~= math.floor(mapIndex) then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "map object index must evaluate to a nonnegative integer",
      { scriptId = run.instance.scriptId, mapIndex = tostring(mapIndex) }
    )
  end
  return mapIndex
end

-- Resolve an actor reference to a concrete actor id. Special references
-- resolve through the trigger context and the actor world adapter.
---@param ref unknown
---@param run table<string, unknown>
---@return string
function RuntimeValues.resolveActor(ref, run)
  if type(ref) == "string" then
    return ref
  end
  if ref.ref ~= "actor" then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "expected an actor reference",
      { scriptId = run.instance.scriptId }
    )
  end
  if ref.mapIndex ~= nil then
    local mapIndex = RuntimeValues.evaluateMapIndex(ref, run)
    local actorId = run.services.actors:actorIdForMapIndex(mapIndex)
    if actorId == nil then
      Errors.raise(
        ScriptErrors.SCRIPT_ACTOR_NOT_FOUND,
        "map object index " .. tostring(mapIndex) .. " does not resolve in the current map",
        { scriptId = run.instance.scriptId, mapIndex = mapIndex }
      )
    end
    return actorId --[[@as string]]
  end
  if ref.special ~= nil then
    local trigger = run.instance.trigger
    local actorId
    if ref.special == "player" then
      actorId = "player"
    elseif ref.special == "self" then
      actorId = trigger and trigger.selfActor or nil
    elseif ref.special == "last_talked" then
      actorId = trigger and trigger.selfActor or nil
    elseif ref.special == "partner" then
      actorId = run.services.actors:partnerId()
    elseif ref.special == "camera_target" then
      actorId = run.services.actors:cameraTargetId()
    end
    if actorId == nil then
      Errors.raise(
        ScriptErrors.SCRIPT_ACTOR_NOT_FOUND,
        "actor special " .. ref.special .. " has no target in the trigger context",
        { scriptId = run.instance.scriptId, special = ref.special }
      )
    end
    return actorId
  end
  return ref.id
end

-- Resolve and require a live actor; missing actors are attributed errors.
---@param ref unknown
---@param run table<string, unknown>
---@return string actorId
function RuntimeValues.requireActor(ref, run)
  local actorId = RuntimeValues.resolveActor(ref, run)
  if not run.services.actors:exists(actorId) then
    Errors.raise(
      ScriptErrors.SCRIPT_ACTOR_NOT_FOUND,
      "no live actor " .. tostring(actorId),
      { scriptId = run.instance.scriptId, actor = tostring(actorId) }
    )
  end
  return actorId
end

-- Resolve an actor reference that is allowed to name nothing: a numeric map
-- object index the current map does not carry and a special reference with no
-- trigger target answer nil instead of faulting, exactly as the source commands
-- that treat an absent object as a no-op require.
---@param ref unknown
---@param run table<string, unknown>
---@return string|nil actorId
function RuntimeValues.findActor(ref, run)
  if type(ref) == "string" then
    return ref
  end
  if ref.ref ~= "actor" then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "expected an actor reference",
      { scriptId = run.instance.scriptId }
    )
  end
  if ref.mapIndex ~= nil then
    return run.services.actors:actorIdForMapIndex(RuntimeValues.evaluateMapIndex(ref, run))
  end
  if ref.id ~= nil then
    return ref.id
  end
  local trigger = run.instance.trigger
  if ref.special == "player" then
    return "player"
  elseif ref.special == "self" or ref.special == "last_talked" then
    return trigger and trigger.selfActor or nil
  elseif ref.special == "partner" then
    return run.services.actors:partnerId()
  elseif ref.special == "camera_target" then
    return run.services.actors:cameraTargetId()
  end
  Errors.raise(
    ScriptErrors.SCRIPT_INVALID_REFERENCE,
    "expected an actor reference",
    { scriptId = run.instance.scriptId, special = ref.special }
  )
end

-- ShowPerson target: a numeric map-object index names an object that may be
-- absent and is created on demand; every other reference must be live.
---@param ref unknown
---@param run table<string, unknown>
---@return string actorId
function RuntimeValues.materializeActor(ref, run)
  if type(ref) == "table" and ref.ref == "actor" and ref.mapIndex ~= nil then
    return run.services.actors:materialize(RuntimeValues.evaluateMapIndex(ref, run))
  end
  return RuntimeValues.requireActor(ref, run)
end

---@param ref unknown
---@param run table<string, unknown>
---@return boolean
function RuntimeValues.actorExists(ref, run)
  local actorId = RuntimeValues.resolveActor(ref, run)
  return run.services.actors:exists(actorId)
end

return RuntimeValues
