-- Internal graph node execution: the runtime executes compiled graphs, never
-- authoring tables. Every node handler returns exactly one outcome:
-- `continue`, `yield_tick`, `block`, or `stop`. Attributed faults (missing
-- actors, background-forbidden operations, lock violations, task failures)
-- raise Errors objects that the scheduler's run loop converts into faulted
-- instances. Value and condition evaluation are supplied by the owning
-- runtime package, while this module owns graph execution. Pure domain
-- module: no love dependency.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")
local ScriptEnvironment = require("libs.script.src.ScriptEnvironment")

local Runtime = {}

-- Game meaning is supplied by the owning runtime package. The core executor
-- only knows the evaluator contract and never constructs HGSS services.
---@param run table<string, unknown>
---@return table<string, unknown>
local function semanticsFor(run)
  local semantics = run.semantics
  if semantics == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_SERVICE_MISSING,
      "script semantics are unavailable",
      { scriptId = run.instance.scriptId }
    )
  end
  return semantics --[[@as table]]
end

Runtime.OUTCOME_CONTINUE = "continue"
Runtime.OUTCOME_YIELD_TICK = "yield_tick"
Runtime.OUTCOME_BLOCK = "block"
Runtime.OUTCOME_STOP = "stop"

-- The opposite facing, for `facePlayer` (the actor turns toward the player).
local OPPOSITE_FACING = { north = "south", south = "north", west = "east", east = "west" }

-- Background-mode restriction: background scripts may never lock player
-- input, open foreground dialogue, warp, or move the player.
---@param run table<string, unknown>
---@param op string
local function requireForeground(run, op)
  if run.instance.mode == "background" then
    Errors.raise(
      ScriptErrors.SCRIPT_BACKGROUND_FORBIDDEN,
      op .. " is not allowed in a background script",
      { scriptId = run.instance.scriptId, op = op, instanceId = run.instance.instanceId }
    )
  end
end

-- The player is never a script-controlled actor in a background script.
---@param run table<string, unknown>
---@param actorId string
local function requireForegroundPlayer(run, actorId)
  if actorId == "player" and run.instance.mode == "background" then
    Errors.raise(
      ScriptErrors.SCRIPT_BACKGROUND_FORBIDDEN,
      "background scripts may not move the player",
      { scriptId = run.instance.scriptId, instanceId = run.instance.instanceId }
    )
  end
end

local function requireScriptMenu(run)
  local host = run.services.scriptMenu
  if host == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_SERVICE_MISSING,
      "scriptMenu service is unavailable",
      { scriptId = run.instance.scriptId }
    )
  end
  return host
end

-- Create a blocking task through the scheduler and return the block outcome.
-- The blocking node's `result` ref (ask_yes_no) rides along so the
-- scheduler can write the completed task result on continuation.
---@param run table<string, unknown>
---@param taskType string
---@param spec table<string, unknown>
---@param resultRef table<string, unknown>|nil
---@return string outcome
local function blockOnTask(run, taskType, spec, resultRef)
  local taskId = run.scheduler:createTask(taskType, spec, run.instance, run.tick, run.input)
  run.blockTaskId = taskId
  run.blockResultRef = resultRef or (run.node and run.node.result or nil)
  return Runtime.OUTCOME_BLOCK
end

-- Advance the composition chain: pop the current chain frame and push the
-- next entry's frame. With no next entry, return to the caller or complete.
-- Used by the `next` node and by falling off a linear tail.
---@param run table<string, unknown>
---@param frame table<string, unknown>
---@return string outcome
local function advanceChain(run, frame)
  local entries = frame.chain
  -- entryIndex is zero-based; the chain is a 1-based Lua array.
  local nextIndex = frame.composition.entryIndex + 1
  if nextIndex < #entries then
    local popped = run.instance:popFrame()
    local entry = entries[nextIndex + 1]
    run.instance:pushFrame(run.instance:makeFrame(entry.graph, entry.graph.entry, {
      returnNodeId = popped.returnNodeId,
      resultRef = popped.resultRef,
      args = frame.args,
      chain = entries,
      chainScriptId = frame.chainScriptId,
      chainRevision = frame.chainRevision,
      composition = {
        entryIndex = nextIndex,
        operation = entry.operation,
        owner = entry.owner,
      },
    }))
    return Runtime.OUTCOME_CONTINUE
  end
  local popped = run.instance:popFrame()
  if run.instance:topFrame() ~= nil then
    run.instance:resumeCaller(popped)
    return Runtime.OUTCOME_CONTINUE
  end
  return Runtime.OUTCOME_STOP
end

-- Evaluate a call's args against the current frame and store them on a fresh
-- frame (values are evaluated at call time).
---@param node table<string, unknown>
---@param run table<string, unknown>
---@return table<string, unknown>
local function evaluatedArgs(node, run)
  local args = {}
  for name, ref in pairs(node.args or {}) do
    args[name] = semanticsFor(run).evaluateValue(ref, run)
  end
  return args
end

-- Push the entry frame of a composed script (the first chain entry),
-- entering at `nodeId` when given (a label inside the entry graph) or at
-- the composed entry otherwise.
---@param run table<string, unknown>
---@param composed table<string, unknown>
---@param args table<string, unknown>
---@param returnNodeId string|nil
---@param nodeId string|nil
local function pushComposedFrame(run, composed, args, returnNodeId, nodeId)
  local entries = composed.entries
  assert(#entries > 0, "composed script has no entries")
  local entry = entries[1]
  run.instance:pushFrame(run.instance:makeFrame(entry.graph, nodeId or entry.graph.entry, {
    returnNodeId = returnNodeId,
    resultRef = returnNodeId ~= nil and run.node.result or nil,
    args = args,
    chain = entries,
    chainScriptId = composed.scriptId,
    chainRevision = composed.revision,
    composition = {
      entryIndex = 0,
      operation = entry.operation,
      owner = entry.owner,
    },
  }))
end

-- The graph and entry node id of a composed script, entering at `label`
-- when given (a label inside the composed entry graph) or at the entry
-- otherwise. A missing label is an attributed label error.
---@param _ table<string, unknown>
---@param composed table<string, unknown>
---@param label string|nil
---@return table<string, unknown> graph, string nodeId
local function composedEntryAt(_, composed, label)
  local entries = composed.entries
  assert(#entries > 0, "composed script has no entries")
  local entry = entries[1]
  if label == nil then
    return entry.graph, entry.graph.entry
  end
  local nodeId = entry.graph.labels[label]
  if nodeId == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_LABEL_MISSING,
      "composed script has no label " .. label,
      { scriptId = composed.scriptId, label = label }
    )
  end
  return entry.graph, nodeId --[[@as string]]
end

-- Resolve a call target through the scheduler's composition resolver; a
-- missing target is an attributed call error.
---@param run table<string, unknown>
---@param target string
---@return table<string, unknown> composed
local function resolveCallTarget(run, target)
  local composed = run.scheduler:resolveComposition(target)
  if composed == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_CALL_TARGET_MISSING,
      "no composed script for call target " .. target,
      { scriptId = run.instance.scriptId, target = target }
    )
  end
  return composed --[[@as table]]
end

-- --- Node handlers ------------------------------------------------------------

-- Same-tick audio, camera, dialogue-primitive, and open/close operations:
-- they apply their side effect and continue. A missing service is an
-- attributed fault, never a silent skip: the platform must not count an
-- unsupported operation as successfully executed.
local function requireService(run, name)
  local service = run.services[name]
  if service == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_SERVICE_MISSING,
      name .. " service is unavailable",
      { scriptId = run.instance.scriptId }
    )
  end
  ---@cast service -nil
  return service
end

local HANDLERS = {}

-- The step budget consumes one unit per continue outcome; handlers below that
-- continue set the frame's pc or push frames themselves.

local function handleNoop(_, _)
  return Runtime.OUTCOME_CONTINUE
end

local function handleLabel(_, _)
  return Runtime.OUTCOME_CONTINUE
end

local function handleStop(_, _)
  return Runtime.OUTCOME_STOP
end

-- ScrCmd_ReopenStartMenuOnEnd (std_signpost's hide-branch tail): no operands. The source
-- installs the Start Menu reopen end callback (sub_0204031C ->
-- sub_0203BD64) and returns FALSE, ending the script context. The reopen
-- request routes through the startMenuReopen service, which the Start Menu
-- application host consumes when the environment ends; a missing
-- service is an attributed fault, never a silent close. The STOP outcome
-- ends this script context (a child context ending resumes the caller
-- through the child-slot mechanics).
local function handleRequestStartMenu(_, run)
  requireService(run, "startMenuReopen"):request()
  return Runtime.OUTCOME_STOP
end

local function handleYieldTick(_, _)
  return Runtime.OUTCOME_YIELD_TICK
end

local function handleSetAuxiliaryUiVisible(node, run)
  requireForeground(run, "set_auxiliary_ui_visible")
  local auxiliary = run.services.auxiliaryUi
  if auxiliary == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_SERVICE_MISSING,
      "auxiliaryUi service is unavailable",
      { scriptId = run.instance.scriptId }
    )
  end
  assert(auxiliary, "auxiliaryUi service is unavailable")
  if not node.visible and auxiliary:status().state == "hidden" then
    return Runtime.OUTCOME_CONTINUE
  end
  return blockOnTask(run, "auxiliary_ui", { node = node })
end

local function handleContextChoice(node, run)
  requireForeground(run, "context_choice")
  if run.services.contextChoice == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_SERVICE_MISSING,
      "contextChoice service is unavailable",
      { scriptId = run.instance.scriptId }
    )
  end
  return blockOnTask(run, "context_choice", { node = node })
end

local function handleIf(node, run)
  local frame = run.instance:topFrame()
  if semanticsFor(run).evaluateCondition(node.condition, run) then
    frame.nodeId = node.yes
  else
    frame.nodeId = node.no
  end
  return Runtime.OUTCOME_CONTINUE
end

local function handleSwitch(node, run)
  local frame = run.instance:topFrame()
  local value = semanticsFor(run).evaluateValue(node.value, run)
  frame.nodeId = node.cases[value] or node.default
  return Runtime.OUTCOME_CONTINUE
end

local function handleGoto(node, run)
  run.instance:topFrame().nodeId = node.targetNode
  return Runtime.OUTCOME_CONTINUE
end

local function handleGotoIf(node, run)
  local frame = run.instance:topFrame()
  if semanticsFor(run).evaluateCondition(node.condition, run) then
    frame.nodeId = node.targetNode
  else
    frame.nodeId = node.next
  end
  return Runtime.OUTCOME_CONTINUE
end

local function handleCompare(node, run)
  run.instance.compare = {
    left = semanticsFor(run).evaluateValue(node.left, run),
    right = semanticsFor(run).evaluateValue(node.right, run),
  }
  return Runtime.OUTCOME_CONTINUE
end

local function compareLessThan(left, right)
  return left < right
end

local function compareEqual(left, right)
  return left == right
end

local function compareGreaterThan(left, right)
  return left > right
end

local function compareLessThanOrEqual(left, right)
  return left <= right
end

local function compareGreaterThanOrEqual(left, right)
  return left >= right
end

local function compareNotEqual(left, right)
  return left ~= right
end

local COMPARE_OPS = {
  lt = compareLessThan,
  eq = compareEqual,
  gt = compareGreaterThan,
  le = compareLessThanOrEqual,
  ge = compareGreaterThanOrEqual,
  ne = compareNotEqual,
}

-- Evaluate the low-level compare state against an operator.
---@param operator string
---@param run table<string, unknown>
---@return boolean
local function compared(operator, run)
  local compare = run.instance.compare
  if compare == nil then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "compare state is unset", { scriptId = run.instance.scriptId })
  end
  local fn = assert(COMPARE_OPS[operator], "unknown compare operator " .. tostring(operator))
  local cmp = compare --[[@as { left: unknown, right: unknown }]]
  return fn(cmp.left, cmp.right)
end

-- Switch the top frame onto a composed target at its entry (or a label
-- inside it), replacing the frame's graph identity and chain attribution so
-- save pinning and ownership follow the target. Shared by the cross-script
-- compare-state jump and `goto_script`; the jump continues in the same tick,
-- matching the source `ScriptJump` semantics.
---@param _ table<string, unknown>
---@param frame table<string, unknown>
---@param composed table<string, unknown>
---@param nodeId string
local function switchFrameToComposed(_, frame, composed, nodeId)
  local entries = composed.entries
  local entry = entries[1]
  frame.graph = entry.graph
  frame.graphRevision = entry.graph.revision
  frame.nodeId = nodeId
  frame.chain = entries
  frame.chainScriptId = composed.scriptId
  frame.chainRevision = composed.revision
  frame.composition = {
    entryIndex = 0,
    operation = entry.operation,
    owner = entry.owner,
  }
end

local function handleGotoCompared(node, run)
  local frame = run.instance:topFrame()
  if compared(node.operator, run) then
    if node.script ~= nil then
      -- Cross-script compare-state jump (shared script tails): resolve the
      -- composed target and switch the frame, consuming the compare state
      -- exactly as the source engine does.
      local composed = resolveCallTarget(run, node.script)
      local _, nodeId = composedEntryAt(run, composed, node.label)
      switchFrameToComposed(run, frame, composed, nodeId)
    else
      frame.nodeId = node.targetNode
    end
  else
    frame.nodeId = node.next
  end
  return Runtime.OUTCOME_CONTINUE
end

local function handleCallCompared(node, run)
  if compared(node.operator, run) then
    return HANDLERS.call(node, run)
  end
  return Runtime.OUTCOME_CONTINUE
end

local function handleCall(node, run)
  local frame = run.instance:topFrame()
  local args = evaluatedArgs(node, run)
  local returnNodeId = node.returnNode
  if node.targetNode ~= nil then
    run.instance:pushFrame(run.instance:makeFrame(frame.graph, node.targetNode, {
      returnNodeId = returnNodeId,
      resultRef = node.result,
      args = args,
      chain = frame.chain,
      chainScriptId = frame.chainScriptId,
      chainRevision = frame.chainRevision,
      composition = frame.composition,
    }))
    return Runtime.OUTCOME_CONTINUE
  end
  local composed = resolveCallTarget(run, node.target or node.script)
  local _, nodeId = composedEntryAt(run, composed, node.label)
  pushComposedFrame(run, composed, args, returnNodeId, nodeId)
  return Runtime.OUTCOME_CONTINUE
end

-- A cross-script same-context jump (shared script tails): switches the top
-- frame to the composed target at its label (or its entry) and continues in
-- the same tick, matching the source `ScriptJump` semantics.
local function handleGotoScript(node, run)
  local composed = resolveCallTarget(run, node.script)
  local _, nodeId = composedEntryAt(run, composed, node.label)
  switchFrameToComposed(run, run.instance:topFrame(), composed, nodeId)
  return Runtime.OUTCOME_CONTINUE
end

local function handleReturn(node, run)
  -- The value is evaluated against the callee frame (its own args), so it
  -- must be resolved before the frame is popped.
  local value
  if node.value ~= nil then
    value = semanticsFor(run).evaluateValue(node.value, run)
  end
  local frame = run.instance:popFrame()
  assert(frame ~= nil, "return with an empty frame stack")
  if value ~= nil then
    if frame.resultRef ~= nil then
      semanticsFor(run).writeRef(frame.resultRef, value, run)
    end
  end
  if run.instance:topFrame() ~= nil then
    run.instance:resumeCaller(frame)
    return Runtime.OUTCOME_CONTINUE
  end
  return Runtime.OUTCOME_STOP
end

local function handleNext(_, run)
  local frame = run.instance:topFrame()
  if frame.chain == nil or frame.composition == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_WRAPPER_INVALID,
      "next outside a wrapper composition",
      { scriptId = run.instance.scriptId }
    )
  end
  return advanceChain(run, frame)
end

-- The source `ScrCmd_RestartCurrentScript` (opcode 21) clears the caller
-- signal bit and returns FALSE to its interpreter loop. The common child
-- therefore continues through its following command; the caller's
-- child_script task observes the cleared signal on its next poll.
local function handleSignalCaller(_, run)
  local slot = run.instance.contextSlot
  if slot <= 0 then
    Errors.raise(
      ScriptErrors.SCRIPT_CALLER_SIGNAL_INVALID,
      "signal_caller is only valid inside a common-script child context",
      { scriptId = run.instance.scriptId, contextSlot = slot }
    )
  end
  run.environment:setCallerSignal(slot - 1, false)
  return Runtime.OUTCOME_CONTINUE
end

local function handleCallCommon(node, run)
  local composed = resolveCallTarget(run, node.target)
  local args = evaluatedArgs(node, run)
  local child, slot, parentSlot = run.scheduler:createCommonChild(composed, args, run)
  local taskId = run.scheduler:createTask("child_script", {
    childInstanceId = child.instanceId,
    childSlot = slot,
    parentSlot = parentSlot,
  }, run.instance, run.tick, run.input)
  run.blockTaskId = taskId
  return Runtime.OUTCOME_BLOCK
end

local function handleSetFlag(node, run)
  local flagId = semanticsFor(run).evaluateValue(node.flag, run)
  run.services.world:setFlag(flagId)
  if run.services.actors and run.services.actors.syncPresence then
    run.services.actors:syncPresence()
  end
  return Runtime.OUTCOME_CONTINUE
end

local function handleClearFlag(node, run)
  local flagId = semanticsFor(run).evaluateValue(node.flag, run)
  run.services.world:clearFlag(flagId)
  if run.services.actors and run.services.actors.syncPresence then
    run.services.actors:syncPresence()
  end
  return Runtime.OUTCOME_CONTINUE
end

local function handleChangeWeather(node, run)
  requireService(run, "weather"):change(node.weatherId)
  return Runtime.OUTCOME_CONTINUE
end

local function handleSetVar(node, run)
  local variableId = semanticsFor(run).resolveIdOperand(node.variable, run)
  local value = semanticsFor(run).evaluateValue(node.value, run)
  run.services.world:setVar(variableId, value)
  return Runtime.OUTCOME_CONTINUE
end

local function handleCopyVar(node, run)
  local destination = semanticsFor(run).resolveIdOperand(node.destination, run)
  local source = semanticsFor(run).resolveIdOperand(node.source, run)
  run.services.world:setVar(destination, run.services.world:getVar(source))
  return Runtime.OUTCOME_CONTINUE
end

local function handleAddVar(node, run)
  local variableId = semanticsFor(run).resolveIdOperand(node.variable, run)
  local amount = semanticsFor(run).evaluateValue(node.amount, run)
  run.services.world:addVar(variableId, amount)
  return Runtime.OUTCOME_CONTINUE
end

local function handleSubVar(node, run)
  local variableId = semanticsFor(run).resolveIdOperand(node.variable, run)
  local amount = semanticsFor(run).evaluateValue(node.amount, run)
  run.services.world:subVar(variableId, amount)
  return Runtime.OUTCOME_CONTINUE
end

local function handleSetLocal(node, run)
  run.instance.locals[node.name] = node.value
  return Runtime.OUTCOME_CONTINUE
end

local function handleCopyLocal(node, run)
  run.instance.locals[node.destination] = run.instance.locals[node.source]
  return Runtime.OUTCOME_CONTINUE
end

local function handleAddLocal(node, run)
  run.instance.locals[node.name] = (run.instance.locals[node.name] or 0) + node.amount
  return Runtime.OUTCOME_CONTINUE
end

local function handleSubLocal(node, run)
  run.instance.locals[node.name] = (run.instance.locals[node.name] or 0) - node.amount
  return Runtime.OUTCOME_CONTINUE
end

local function handleBufferText(node, run)
  run.instance.textArgs[node.slot] = node.value
  return Runtime.OUTCOME_CONTINUE
end

-- Mon and party operations. Each handler evaluates its semantic operands
-- through the run semantics, calls exactly one named operation on the
-- injected mons service, and writes the source result convention to the
-- result reference: 1 or 0 for booleans, an exact script integer for the
-- source-shaped queries (whose sentinels differ by command: move search
-- leaves the party size 6, nature/species search leaves 255, nature lookup
-- reads 0), and the zero-based slot or 6 for the remaining searches and
-- leads. No handler dispatches on a source opcode; the node op already
-- names the behavior.
local function monsFor(run)
  return requireService(run, "mons")
end

local function evalField(node, run, name)
  return semanticsFor(run).evaluateValue(node[name], run)
end

local function evalOptional(node, run, name)
  if node[name] == nil then
    return nil
  end
  return semanticsFor(run).evaluateValue(node[name], run)
end

local function writeMonsResult(node, run, value)
  semanticsFor(run).writeRef(node.result, value, run)
end

local function writeMonsBool(node, run, value)
  writeMonsResult(node, run, value and 1 or 0)
end

local function writeMonsSlot(node, run, slot)
  writeMonsResult(node, run, slot == nil and 6 or slot)
end

local function handleGiveMon(node, run)
  local added = monsFor(run):giveMon({
    species = evalField(node, run, "species"),
    level = evalField(node, run, "level"),
    heldItem = evalOptional(node, run, "heldItem"),
    form = evalOptional(node, run, "form"),
    ability = evalOptional(node, run, "ability"),
  })
  writeMonsBool(node, run, added)
  return Runtime.OUTCOME_CONTINUE
end

-- Blocking starter selection: the foreground script owns the field until
-- the starter task publishes the confirmed candidate and restores the
-- field presentation. The task carries no result ref; the party holds the
-- published mon and the resumed script owns its story flags.
local function handleChooseStarter(node, run)
  requireForeground(run, "choose_starter")
  return blockOnTask(run, "choose_starter", { node = node })
end

-- The main chunk is at LuaJIT's 200-local limit; new handlers live in a
-- block so their name never becomes another file-scoped local.
do
  local function handleMonNicknameInput(node, run)
    requireForeground(run, "pokemon_nickname_input")
    monsFor(run)
    return blockOnTask(run, "pokemon_nickname_input", { slot = evalField(node, run, "slot") }, node.result)
  end
  HANDLERS.pokemon_nickname_input = handleMonNicknameInput

  -- Rival naming blocks on the shared field naming host, which writes an
  -- accepted name straight to the live player profile; the task result is
  -- the source no-input code.
  local function handleRivalNaming(node, run)
    requireForeground(run, "rival_naming")
    requireService(run, "player")
    requireService(run, "monNaming")
    return blockOnTask(run, "rival_naming", {}, node.result)
  end
  HANDLERS.rival_naming = handleRivalNaming
end

-- Dex count, rating, grant, and alphabet operations. Each handler
-- evaluates its semantic operands through the run semantics, calls
-- exactly one named operation on the injected dex or mon service, and
-- writes the source result convention to the result reference: counts
-- and alphabet queries write exact integers, boolean queries write 1
-- or 0, and evaluation writes the music value before an aliased
-- message value. The Deoxys change and the alphabet check yield one
-- tick after completing; the rest continue the same tick. A missing
-- service is an attributed fault, never a silent skip.
do
  local function dexFor(run)
    return requireService(run, "pokedex")
  end

  local function writeDexBool(node, run, value)
    semanticsFor(run).writeRef(node.result, value and 1 or 0, run)
  end

  local function handlePokedexCount(node, run)
    local count = dexFor(run):count(node.mode, node.kind)
    semanticsFor(run).writeRef(node.result, count, run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handlePokedexEvaluate(node, run)
    local messageId, musicId = dexFor(run):evaluate(node.mode)
    semanticsFor(run).writeRef(node.musicResult, musicId, run)
    semanticsFor(run).writeRef(node.result, messageId, run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleHasPokedex(node, run)
    writeDexBool(node, run, dexFor(run):hasPokedex())
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleGivePokedex(node, run)
    local _ = node
    dexFor(run):givePokedex()
    return Runtime.OUTCOME_CONTINUE
  end

  local function handlePokedexComplete(node, run)
    writeDexBool(node, run, dexFor(run):isComplete(node.mode))
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleEnablePokedexFormDetection(node, run)
    local _ = node
    dexFor(run):enableFormDetection()
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleNationalPokedex(node, run)
    local result = dexFor(run):nationalAction(node.action)
    semanticsFor(run).writeRef(node.result, result, run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleCaughtUnownCount(node, run)
    semanticsFor(run).writeRef(node.result, dexFor(run):caughtUnownCount(), run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleCaughtAllUnownLetters(node, run)
    writeDexBool(node, run, dexFor(run):caughtAllUnownLetters())
    return Runtime.OUTCOME_YIELD_TICK
  end

  local function handleObserveSpecies(node, run)
    monsFor(run):markSpeciesSeen(semanticsFor(run).evaluateValue(node.species, run))
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleHasSeenSpecies(node, run)
    local seen = monsFor(run):hasSeenSpecies(semanticsFor(run).evaluateValue(node.species, run))
    writeDexBool(node, run, seen)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleSetPartyDeoxysForm(node, run)
    monsFor(run):setPartyDeoxysForm(semanticsFor(run).evaluateValue(node.form, run))
    return Runtime.OUTCOME_YIELD_TICK
  end

  local function handleUpdateRotomForm(node, run)
    local semantics = semanticsFor(run)
    local slot = semantics.evaluateValue(node.slot, run)
    local defaultMoveSlot = semantics.evaluateValue(node.defaultMoveSlot, run)
    local unused = semantics.evaluateValue(node.unused, run)
    local form = semantics.evaluateValue(node.form, run)
    monsFor(run):updateRotomForm(slot, defaultMoveSlot, unused, form)
    return Runtime.OUTCOME_CONTINUE
  end

  HANDLERS.pokedex_count = handlePokedexCount
  HANDLERS.pokedex_evaluate = handlePokedexEvaluate
  HANDLERS.has_pokedex = handleHasPokedex
  HANDLERS.give_pokedex = handleGivePokedex
  HANDLERS.pokedex_complete = handlePokedexComplete
  HANDLERS.enable_pokedex_form_detection = handleEnablePokedexFormDetection
  HANDLERS.national_pokedex = handleNationalPokedex
  HANDLERS.caught_unown_count = handleCaughtUnownCount
  HANDLERS.caught_all_unown_letters = handleCaughtAllUnownLetters
  HANDLERS.observe_species = handleObserveSpecies
  HANDLERS.has_seen_species = handleHasSeenSpecies
  HANDLERS.set_party_deoxys_form = handleSetPartyDeoxysForm
  HANDLERS.update_rotom_form = handleUpdateRotomForm
end

-- Word editor, learned-word, and deferred-parent operations. Each handler
-- evaluates its semantic operands in source order through the run
-- semantics, calls exactly one named operation on the injected word
-- service, and writes the source result convention: cancellation and
-- unchanged acceptance write zero, changed acceptance writes one, and
-- the editor words follow in source order through the blocking task.
-- Synchronous parent commands merge their buffer effects into the
-- instance text arguments only; the editor, greeting, and printed
-- introductions block on their tasks while the rest continue same tick
-- and the fashion title yields one tick. A missing service or parent
-- context is an attributed fault, never a silent skip.
do
  local function easyChatFor(run)
    return requireService(run, "easyChatService")
  end

  local function mergeBufferEffects(run, effects)
    for slot, descriptor in pairs(effects or {}) do
      run.instance.textArgs[slot] = descriptor
    end
  end

  local function handleEasyChatEdit(node, run)
    requireForeground(run, node.op)
    requireService(run, "easyChatService")
    return blockOnTask(run, "easy_chat", { node = node })
  end

  local function handleEasyChatBuffer(node, run)
    local semantics = semanticsFor(run)
    local slot = semantics.evaluateValue(node.slot, run)
    local word = semantics.evaluateValue(node.word, run)
    if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 or slot > 7 then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "word buffer slot names slots 0..7",
        { scriptId = run.instance.scriptId, slot = slot }
      )
    end
    run.instance.textArgs[slot] = { text = "easy_chat_word", value = word }
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleEasyChatUnlockTrendy(node, run)
    local semantics = semanticsFor(run)
    local slot = semantics.evaluateValue(node.slot, run)
    local index, effects = easyChatFor(run):unlockTrendy(slot)
    semantics.writeRef(node.result, index, run)
    mergeBufferEffects(run, effects)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleEasyChatAllTrendy(node, run)
    local learned = easyChatFor(run):allTrendyUnlocked()
    semanticsFor(run).writeRef(node.result, learned, run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleEasyChatFixedPhrase(node, run)
    local semantics = semanticsFor(run)
    local words = {
      semantics.evaluateValue(node.word1, run),
      semantics.evaluateValue(node.word2, run),
      semantics.evaluateValue(node.word3, run),
      semantics.evaluateValue(node.word4, run),
    }
    local match = easyChatFor(run):fixedPhraseMatches(words)
    semantics.writeRef(node.result, match, run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleEasyChatGreeting(node, run)
    requireForeground(run, node.op)
    requireService(run, "easyChatService")
    return blockOnTask(run, "easy_chat", { node = node })
  end

  local function handleFrontierIntroMessage(node, run)
    requireForeground(run, node.op)
    local outcome = easyChatFor(run):frontierIntro(node.index)
    if outcome == nil then
      return Runtime.OUTCOME_CONTINUE
    end
    return blockOnTask(run, "dialogue", {
      node = { op = "message", message = outcome.message, waitForPrint = true },
    })
  end

  local function handleFashionTitleWord(node, run)
    requireForeground(run, node.op)
    local word = semanticsFor(run).evaluateValue(node.word, run)
    easyChatFor(run):fashionTitleWord(word)
    return Runtime.OUTCOME_YIELD_TICK
  end

  local function handleUnionOwnChatMessage(node, run)
    local outcome = easyChatFor(run):unionOwnChatMessage()
    semanticsFor(run).writeRef(node.result, outcome.message.number, run)
    mergeBufferEffects(run, outcome.buffers)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleUnionPartnerLanguage(node, run)
    local trigger = run.instance and run.instance.trigger
    local objectId = type(trigger) == "table" and trigger.selfActor or nil
    local outcome = easyChatFor(run):unionPartnerLanguage(node.mode, objectId)
    if outcome == nil then
      return Runtime.OUTCOME_CONTINUE
    end
    mergeBufferEffects(run, outcome.buffers)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleTrainerHouseIntroMessage(node, run)
    requireForeground(run, node.op)
    local index = semanticsFor(run).evaluateValue(node.index, run)
    local outcome = easyChatFor(run):trainerHouseIntro(index)
    return blockOnTask(run, "dialogue", {
      node = { op = "message", message = outcome.message, waitForPrint = true },
    })
  end

  local function handleGiveEgg(node, run)
    monsFor(run):giveEgg({
      species = evalField(node, run, "species"),
      locationOffset = evalField(node, run, "locationOffset"),
    })
    return Runtime.OUTCOME_CONTINUE
  end

  local function handlePrimoPassword(node, run)
    -- The result operand doubles as a possible input, so every word
    -- evaluates before anything writes, exactly like the source
    -- same-tick commands under aliasing.
    local semantics = semanticsFor(run)
    local words = {
      semantics.evaluateValue(node.word1, run),
      semantics.evaluateValue(node.word2, run),
      semantics.evaluateValue(node.word3, run),
      semantics.evaluateValue(node.word4, run),
    }
    local answer
    if node.kind == "wallpaper" then
      answer = easyChatFor(run):checkPrimoWallpaper(words)
    elseif node.kind == "egg" then
      answer = easyChatFor(run):checkPrimoEgg(words)
    else
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "primo checks name their reward family", { kind = node.kind })
    end
    assert(answer ~= nil, "primo checks answer their reward code")
    semantics.writeRef(node.result, answer, run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleBufferUnionAvatarClass(node, run)
    local classId = easyChatFor(run):unionAvatarClass()
    run.instance.textArgs[node.slot] = { text = "trainer_class_name_indefinite", value = classId }
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleBufferUnionAvatarChoices(_, run)
    local offered = easyChatFor(run):unionAvatarChoices()
    local effects = {}
    for index, record in ipairs(offered) do
      effects[index - 1] = { text = "trainer_class_name", value = record.classId }
    end
    mergeBufferEffects(run, effects)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleUnionAvatarChoice(node, run)
    local semantics = semanticsFor(run)
    local choice = semantics.evaluateValue(node.choice, run)
    local record = easyChatFor(run):unionAvatarChoice(choice)
    local answer
    if node.attribute == "class" then
      answer = record.classId
    elseif node.attribute == "sprite" then
      answer = record.spriteId
    else
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "avatar choices project one owned attribute",
        { attribute = node.attribute }
      )
    end
    assert(answer ~= nil, "avatar choices project their attribute")
    semantics.writeRef(node.result, answer, run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleSetUnionAvatar(node, run)
    local sprite = semanticsFor(run).evaluateValue(node.sprite, run)
    easyChatFor(run):setUnionAvatar(sprite)
    return Runtime.OUTCOME_CONTINUE
  end

  HANDLERS.easy_chat_edit = handleEasyChatEdit
  HANDLERS.easy_chat_buffer = handleEasyChatBuffer
  HANDLERS.easy_chat_unlock_trendy = handleEasyChatUnlockTrendy
  HANDLERS.easy_chat_all_trendy = handleEasyChatAllTrendy
  HANDLERS.easy_chat_fixed_phrase = handleEasyChatFixedPhrase
  HANDLERS.easy_chat_greeting = handleEasyChatGreeting
  HANDLERS.frontier_intro_message = handleFrontierIntroMessage
  HANDLERS.fashion_title_word = handleFashionTitleWord
  HANDLERS.union_own_chat_message = handleUnionOwnChatMessage
  HANDLERS.union_partner_language = handleUnionPartnerLanguage
  HANDLERS.trainer_house_intro_message = handleTrainerHouseIntroMessage
  HANDLERS.give_egg = handleGiveEgg
  HANDLERS.primo_password = handlePrimoPassword
  HANDLERS.buffer_union_avatar_class = handleBufferUnionAvatarClass
  HANDLERS.buffer_union_avatar_choices = handleBufferUnionAvatarChoices
  HANDLERS.union_avatar_choice = handleUnionAvatarChoice
  HANDLERS.set_union_avatar = handleSetUnionAvatar
end

local function handleReturnLoanMon(node, run)
  monsFor(run):returnLoanMon(evalField(node, run, "slot"))
  if node.result ~= nil then
    writeMonsBool(node, run, true)
  end
  return Runtime.OUTCOME_CONTINUE
end

local function handleSetMonMove(node, run)
  monsFor(run):setMove(evalField(node, run, "slot"), evalField(node, run, "moveSlot"), evalField(node, run, "move"))
  return Runtime.OUTCOME_CONTINUE
end

local function handleMonHasMove(node, run)
  writeMonsBool(node, run, monsFor(run):scriptMonHasMove(evalField(node, run, "slot"), evalField(node, run, "move")))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartySlotWithMove(node, run)
  writeMonsResult(node, run, monsFor(run):scriptSlotWithMove(evalField(node, run, "move")))
  return Runtime.OUTCOME_CONTINUE
end

local function handleCountMonMoves(node, run)
  writeMonsResult(node, run, monsFor(run):countMonMoves(evalField(node, run, "slot")))
  return Runtime.OUTCOME_CONTINUE
end

local function handleMonForgetMove(node, run)
  monsFor(run):deleteMove(evalField(node, run, "slot"), evalField(node, run, "moveSlot"))
  return Runtime.OUTCOME_CONTINUE
end

local function handleMonGetMove(node, run)
  writeMonsResult(node, run, monsFor(run):monMove(evalField(node, run, "slot"), evalField(node, run, "moveSlot")))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyCount(node, run)
  writeMonsResult(node, run, monsFor(run):partyCount())
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyCountNotEgg(node, run)
  writeMonsResult(node, run, monsFor(run):partyCountNotEgg())
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyCountEgg(node, run)
  writeMonsResult(node, run, monsFor(run):partyCountEgg())
  return Runtime.OUTCOME_CONTINUE
end

local function handleCountAliveMons(node, run)
  writeMonsResult(node, run, monsFor(run):countAliveMons(evalOptional(node, run, "excludeSlot")))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyCountAtOrBelowLevel(node, run)
  writeMonsResult(node, run, monsFor(run):scriptCountAtOrBelowLevel(evalField(node, run, "level")))
  return Runtime.OUTCOME_CONTINUE
end

local function handleCountSpecies(node, run)
  writeMonsResult(node, run, monsFor(run):scriptCountSpecies(evalField(node, run, "species")))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartySlotWithSpecies(node, run)
  writeMonsResult(node, run, monsFor(run):scriptSlotWithSpecies(evalField(node, run, "species")))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartySlotWithNature(node, run)
  writeMonsResult(node, run, monsFor(run):scriptSlotWithNature(evalField(node, run, "nature")))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartySlotWithFatefulEncounter(node, run)
  writeMonsSlot(node, run, monsFor(run):partySlotWithFatefulEncounter(evalOptional(node, run, "species")))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyMonSpecies(node, run)
  writeMonsResult(node, run, monsFor(run):scriptPartyMonSpecies(evalField(node, run, "slot")))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyMonTypes(node, run)
  local type1, type2 = monsFor(run):monTypes(evalField(node, run, "slot"))
  semanticsFor(run).writeRef(node.type1, type1, run)
  semanticsFor(run).writeRef(node.type2, type2, run)
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyMonLevel(node, run)
  writeMonsResult(node, run, monsFor(run):scriptMonLevel(evalField(node, run, "slot")))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyMonIsMine(node, run)
  writeMonsResult(node, run, monsFor(run):scriptPartyMonOwnershipResult(evalField(node, run, "slot")))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyMonNature(node, run)
  writeMonsResult(node, run, monsFor(run):scriptMonNature(evalField(node, run, "slot")))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyMonFriendship(node, run)
  writeMonsResult(node, run, monsFor(run):monFriendship(evalField(node, run, "slot")))
  return Runtime.OUTCOME_CONTINUE
end

local function handleMonAddFriendship(node, run)
  monsFor(run):scriptAddFriendship(evalField(node, run, "slot"), evalField(node, run, "amount"))
  return Runtime.OUTCOME_CONTINUE
end

local function handleMonSubFriendship(node, run)
  monsFor(run):monSubFriendship(evalField(node, run, "slot"), evalField(node, run, "amount"))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyMonGender(node, run)
  writeMonsResult(node, run, monsFor(run):monGender(evalField(node, run, "slot")))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyMonContestValue(node, run)
  writeMonsResult(
    node,
    run,
    monsFor(run):monContestValue(evalField(node, run, "slot"), evalField(node, run, "contestType"))
  )
  return Runtime.OUTCOME_CONTINUE
end

local function handleMonAddContestValue(node, run)
  monsFor(run):scriptAddContestValue(
    evalField(node, run, "slot"),
    evalField(node, run, "contestType"),
    evalField(node, run, "amount")
  )
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyMonForm(node, run)
  writeMonsResult(node, run, monsFor(run):monForm(evalField(node, run, "slot")))
  return Runtime.OUTCOME_CONTINUE
end

local function handleSetMonForm(node, run)
  monsFor(run):setMonForm(evalField(node, run, "slot"), evalField(node, run, "form"))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyMonRibbonCount(node, run)
  writeMonsResult(node, run, monsFor(run):monRibbonCount(evalField(node, run, "slot")))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyRibbonCount(node, run)
  writeMonsResult(node, run, monsFor(run):scriptPartyRibbonCount())
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyHasPokerus(node, run)
  writeMonsBool(node, run, monsFor(run):partyHasPokerus())
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyHasHeldItem(node, run)
  writeMonsBool(node, run, monsFor(run):partyHasHeldItem(evalField(node, run, "item")))
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyLead(node, run)
  writeMonsSlot(node, run, monsFor(run):leadSlot())
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyLeadAlive(node, run)
  writeMonsSlot(node, run, monsFor(run):leadAliveSlot())
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartyLegalCheck(node, run)
  writeMonsResult(node, run, monsFor(run):scriptPartyLegalResult())
  return Runtime.OUTCOME_CONTINUE
end

local function handleCheckKyogreGroudon(node, run)
  writeMonsBool(node, run, monsFor(run):hasKyogreGroudon())
  return Runtime.OUTCOME_CONTINUE
end

-- Durable badge progression. Each handler evaluates its badge operand
-- through the run semantics, calls exactly one named operation on the
-- required injected progression service with the semantic badge key, and
-- writes the numeric source result to the declared result variable: 1 or
-- 0 for the check, the exact owned count for the counter. A missing
-- service raises; it never reads as zero badges.
local function progressionFor(run)
  return requireService(run, "progression")
end

local function handleCheckBadge(node, run)
  local has = progressionFor(run):hasBadge(evalField(node, run, "badge"))
  semanticsFor(run).writeRef(node.result, has and 1 or 0, run)
  return Runtime.OUTCOME_CONTINUE
end

local function handleAwardBadge(node, run)
  progressionFor(run):awardBadge(evalField(node, run, "badge"))
  return Runtime.OUTCOME_CONTINUE
end

local function handleCountBadges(node, run)
  semanticsFor(run).writeRef(node.result, progressionFor(run):badgeCount(), run)
  return Runtime.OUTCOME_CONTINUE
end

local function handleAwardRunningShoes(_, run)
  progressionFor(run):awardRunningShoes()
  return Runtime.OUTCOME_CONTINUE
end

local function handleCheckRunningShoes(node, run)
  local has = progressionFor(run):hasRunningShoes()
  semanticsFor(run).writeRef(node.result, has and 1 or 0, run)
  return Runtime.OUTCOME_CONTINUE
end

local function handleHealParty(_, run)
  monsFor(run):healParty()
  return Runtime.OUTCOME_CONTINUE
end

-- Bag and item operations. Each handler evaluates its item/quantity
-- operands through the run semantics, calls exactly one named operation on
-- the injected Bag service with native identities, and writes the numeric
-- source result to the declared result variable: 1 or 0 for the boolean
-- commands, the native pocket id for the pocket query, and the exact owned
-- count for the quantity query. Every node continues in the same tick and
-- never mutates world variables other than its result. No handler switches
-- on a source opcode; the node op already names the behavior. An unknown
-- native identity fails through the catalog's structured record validation
-- instead of reading as an absent item.
local function itemsFor(run)
  return requireService(run, "items")
end

local function writeItemsBool(node, run, value)
  semanticsFor(run).writeRef(node.result, value and 1 or 0, run)
end

local function handleBagAddItem(node, run)
  writeItemsBool(node, run, itemsFor(run):addNative(evalField(node, run, "item"), evalField(node, run, "quantity")))
  return Runtime.OUTCOME_CONTINUE
end

local function handleBagTakeItem(node, run)
  writeItemsBool(node, run, itemsFor(run):takeNative(evalField(node, run, "item"), evalField(node, run, "quantity")))
  return Runtime.OUTCOME_CONTINUE
end

local function handleBagHasSpace(node, run)
  writeItemsBool(
    node,
    run,
    itemsFor(run):hasSpaceNative(evalField(node, run, "item"), evalField(node, run, "quantity"))
  )
  return Runtime.OUTCOME_CONTINUE
end

local function handleBagHasItem(node, run)
  writeItemsBool(node, run, itemsFor(run):hasNative(evalField(node, run, "item"), evalField(node, run, "quantity")))
  return Runtime.OUTCOME_CONTINUE
end

local function handleItemIsTmhm(node, run)
  writeItemsBool(node, run, itemsFor(run):isTMHMNative(evalField(node, run, "item")))
  return Runtime.OUTCOME_CONTINUE
end

local function handleItemGetPocket(node, run)
  semanticsFor(run).writeRef(node.result, itemsFor(run):pocketNativeIdNative(evalField(node, run, "item")), run)
  return Runtime.OUTCOME_CONTINUE
end

local function handleBagGetQuantity(node, run)
  semanticsFor(run).writeRef(node.result, itemsFor(run):quantityNative(evalField(node, run, "item")), run)
  return Runtime.OUTCOME_CONTINUE
end

local function handlePartySelect(node, run)
  requireForeground(run, "party_select")
  monsFor(run)
  -- The source selection policy names the concrete party-menu context: the
  -- ordinary occupied-slot pick (PARTY_MENU_CONTEXT_3) or the Day Care store
  -- context, where every occupied slot is eligible, B cancels, and the
  -- completed action tells Store from Summary. The completed slot parks on
  -- the script instance for the companion result node; no game variable is
  -- touched here.
  local policy = node.policy or "occupied"
  local initialSlot = 0
  if node.initialSlot ~= nil then
    initialSlot = evalField(node, run, "initialSlot")
    if type(initialSlot) ~= "number" or initialSlot % 1 ~= 0 or initialSlot < 0 or initialSlot > 5 then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "party selection opening slot must be a party position",
        { scriptId = run.instance.scriptId, slot = initialSlot }
      )
    end
  end
  return blockOnTask(run, "party_select", {
    request = {
      mode = "select",
      initialSlot = initialSlot,
      eligibility = { policy = policy },
      allowCancel = true,
    },
  })
end
local function handlePartySelectResult(node, run)
  requireForeground(run, "party_select_result")
  -- The instance-scoped handoff the selection task parked: a completed
  -- zero-based slot or the source cancellation value. Anything else means
  -- the result command ran without its launch, and raw args sentinels
  -- never reach script variables. The Day Care context also reports the
  -- source action, which the task parks beside the slot.
  local value = run.instance.locals.__party_selection
  if type(value) ~= "number" or value % 1 ~= 0 or (value > 5 and value ~= 255) or value < 0 then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "party selection holds no completed slot",
      { scriptId = run.instance.scriptId, value = value }
    )
  end
  local semantics = semanticsFor(run)
  semantics.writeRef(node.result, value, run)
  if node.action ~= nil then
    local action = run.instance.locals.__party_selection_action
    if action ~= 0 and action ~= 1 then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "party selection holds no completed action",
        { scriptId = run.instance.scriptId, action = action }
      )
    end
    semantics.writeRef(node.action, action, run)
  end
  return Runtime.OUTCOME_CONTINUE
end

-- Battle launch and result. The launch suspends the script on the battle
-- task: the injected battle host owns the lifetime and the commit, and
-- the completed task writes the script-visible outcome code into the
-- launch result variable. The result read answers from the host's latest
-- committed outcome without touching battle internals. Neither handler
-- executes mechanics inline.
--
-- The main chunk is at LuaJIT's 200-local limit; these handlers live in
-- a block so their names never become more file-scoped locals.
do
  local function battleHostFor(run)
    local host = run.services.battle
    if host == nil then
      Errors.raise(
        ScriptErrors.SCRIPT_SERVICE_MISSING,
        "battle service is unavailable",
        { scriptId = run.instance.scriptId }
      )
    end
    return host
  end

  -- Resolves kind-specific launch details with value references evaluated
  -- through the run semantics. Plain data rides through untouched; only
  -- reference records evaluate, so static payloads never change shape.
  local function resolveBattleDetail(value, run)
    if type(value) ~= "table" then
      return value
    end
    local record = value --[[@as table<string, unknown>]]
    if type(record.value) == "string" then
      return semanticsFor(run).evaluateValue(record, run)
    end
    local out = {}
    for key, item in pairs(record) do
      out[key] = resolveBattleDetail(item, run)
    end
    return out
  end

  local function handleBattleLaunch(node, run)
    requireForeground(run, "battle_launch")
    battleHostFor(run)
    local details = {}
    if node.details ~= nil then
      assert(type(node.details) == "table", "battle launch details stay a record")
      details = resolveBattleDetail(node.details, run) --[[@as table<string, unknown>]]
    end
    local spec = { kind = node.kind, details = details }
    if node.launchId ~= nil then
      spec.launchId = semanticsFor(run).evaluateValue(node.launchId, run)
    end
    return blockOnTask(run, "battle", spec, node.result)
  end

  -- HGSS outcome words live behind the injected game semantics: the generic
  -- interpreter only dispatches, evaluates the selected authority, writes
  -- back and yields. An unrecorded battle reads back not-won (the
  -- zero-initialized result), never a guessed victory.
  local function handleBattleResult(node, run)
    local host = battleHostFor(run)
    assert(host ~= nil, "the host check carries the battle host")
    local semantics = semanticsFor(run)
    if type(semantics.evaluateBattleResult) ~= "function" then
      Errors.raise(
        ScriptErrors.SCRIPT_SERVICE_MISSING,
        "battle result semantics are unavailable",
        { scriptId = run.instance.scriptId }
      )
    end
    local latest = host:lastBattleResult()
    local code, shouldYield = semantics.evaluateBattleResult(node, latest, run)
    semantics.writeRef(node.result, code, run)
    -- The source queries return TRUE, so the script resumes one tick later.
    if shouldYield == true then
      return Runtime.OUTCOME_YIELD_TICK
    end
    return Runtime.OUTCOME_CONTINUE
  end

  HANDLERS.battle_launch = handleBattleLaunch
  HANDLERS.battle_result = handleBattleResult
end

-- Follower operations. Each handler calls exactly one named operation on
-- the injected following-mon collaborator (the field controller behind the
-- `followingMon` service) and writes its source-shaped result. No handler
-- switches on a source opcode; the node op already names the behavior.
---@class RuntimeFollowingMon
---@field isActive fun(self: RuntimeFollowingMon): boolean
---@field partnerSourceState fun(self: RuntimeFollowingMon): unknown
---@field facePlayer fun(self: RuntimeFollowingMon)
---@field isSourceActive fun(self: RuntimeFollowingMon): boolean
---@field setMovementPaused fun(self: RuntimeFollowingMon, paused: boolean)
---@field setMovementType fun(self: RuntimeFollowingMon, movementType: string)
---@field repositionRelativeToPlayer fun(self: RuntimeFollowingMon, offsetSelector: integer, directionRaw: integer)
---@field releaseNextToPlayer fun(self: RuntimeFollowingMon): boolean
---@field moveToPlayer (fun(self: RuntimeFollowingMon): boolean)|nil
---@field swapPositionsWithPlayer fun(self: RuntimeFollowingMon)
---@field recallToPlayer fun(self: RuntimeFollowingMon): boolean
---@field isNextToPlayer fun(self: RuntimeFollowingMon): boolean
---@field isInactiveOrVisible fun(self: RuntimeFollowingMon): boolean
---@field hopIntoBall fun(self: RuntimeFollowingMon): boolean
---@field isEventTrigger fun(self: RuntimeFollowingMon, kind: string, param: unknown): boolean

do
  ---@class RuntimeFollowerTransition
  ---@field start fun(self: RuntimeFollowerTransition)

  ---@param run table<string, unknown>
  ---@return RuntimeFollowingMon
  local function followingMonFor(run)
    return requireService(run, "followingMon") --[[@as RuntimeFollowingMon]]
  end

  local function handleFollowerIsActive(node, run)
    writeMonsBool(node, run, followingMonFor(run):isActive())
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleFollowerPartnerState(node, run)
    writeMonsResult(node, run, followingMonFor(run):partnerSourceState())
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleFollowerFacePlayer(_, run)
    followingMonFor(run):facePlayer()
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleFollowerSetPaused(node, run)
    if not followingMonFor(run):isSourceActive() then
      return Runtime.OUTCOME_CONTINUE
    end
    assert(node.paused ~= nil, "follower pause requires its source operand")
    local paused = semanticsFor(run).evaluateValue(node.paused, run)
    followingMonFor(run):setMovementPaused(paused ~= 0 and paused ~= false)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleFollowerWait(node, run)
    return blockOnTask(run, "follower_wait", { node = node })
  end

  local function handleFollowerSetMovementType(node, run)
    if not followingMonFor(run):isSourceActive() then
      return Runtime.OUTCOME_CONTINUE
    end
    followingMonFor(run):setMovementType(node.movementType)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleFollowerReposition(node, run)
    local offset = semanticsFor(run).evaluateValue(node.a, run)
    local direction = semanticsFor(run).evaluateValue(node.b, run)
    followingMonFor(run):repositionRelativeToPlayer(offset, direction)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleFollowerIsEventTrigger(node, run)
    local kind = semanticsFor(run).evaluateValue(node.kind, run)
    local slot = semanticsFor(run).evaluateValue(node.param, run)
    writeMonsBool(node, run, monsFor(run):followerEventTrigger(kind, slot))
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleFollowerTransition(_, run)
    local follower = followingMonFor(run)
    if not follower:isSourceActive() then
      return Runtime.OUTCOME_CONTINUE
    end
    local owner = requireService(run, "followerTransition") --[[@as RuntimeFollowerTransition]]
    owner:start()
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleFollowerHopIntoBall(_, run)
    followingMonFor(run):hopIntoBall()
    return Runtime.OUTCOME_YIELD_TICK
  end

  local function handleFollowerRecall(_, run)
    return blockOnTask(run, "follower_recall", {})
  end

  local function handleFollowerReleaseNextToPlayer(_, run)
    followingMonFor(run):releaseNextToPlayer()
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleFollowerMoveToPlayer(_, run)
    -- Retail ScrCmd_FollowMonMoveToPlayer (607): with an active permitted
    -- follower, place it on the player tile in the same tick. No
    -- release-ball pending flag and no hide-until-step bit ride along.
    followingMonFor(run):moveToPlayer()
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleGameVersion(node, run)
    -- Retail ScrCmd_GetGameVersion (495): HeartGold 7, SoulSilver 8.
    -- The composition wires the same version identity under both keys;
    -- either one answers. A missing or unknown identity is a
    -- programming invariant, never a silent default.
    local versionId = run.services.gameVersion
    if versionId == nil then
      versionId = run.services.versionId
    end
    local number = versionId == "heartgold" and 7 or versionId == "soulsilver" and 8 or nil
    assert(number == 7 or number == 8, "game version requires a known version identity")
    semanticsFor(run).writeRef(node.result, number, run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleSetMysteryGiftActive(_, run)
    -- Retail ScrCmd_SetMysteryGiftActive (573) latches the durable SysInfo
    -- flag and continues in the same tick (the source FALSE return).
    -- There is no clear counterpart: the flag only ever turns on.
    requireService(run, "sysInfo"):setMysteryGiftActive()
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleLoadEventSoundEffects(_, _)
    return Runtime.OUTCOME_CONTINUE
  end

  ---@class RuntimeFieldMoveCue
  ---@field startCutIn fun(self: RuntimeFieldMoveCue, partySlot: integer, variant: string?): integer
  ---@field startFollowerGesture fun(self: RuntimeFieldMoveCue, gesture: string, a: integer?, b: integer?): integer
  ---@field startEmoteMark fun(self: RuntimeFieldMoveCue, onFollower: boolean, onFinished: fun()?): integer
  ---@field addFollowerMood fun(self: RuntimeFieldMoveCue, amount: integer)
  ---@field isBlockingCueFinished fun(self: RuntimeFieldMoveCue, id: integer?): boolean
  ---@field cancelBlockingCue fun(self: RuntimeFieldMoveCue, id: integer): boolean

  ---@param run table<string, unknown>
  ---@return RuntimeFieldMoveCue
  local function cueFor(run)
    return requireService(run, "fieldMoveCue") --[[@as RuntimeFieldMoveCue]]
  end

  -- The cut-in and follower gestures are blocking cues: the script resumes
  -- once the cue service reports the started cue finished.
  local function continueWhenCueFinished(run, id)
    if cueFor(run):isBlockingCueFinished(id) then
      return Runtime.OUTCOME_CONTINUE
    end
    return blockOnTask(run, "field_move_cue_wait", { id = id })
  end

  local function handleFieldMoveCutIn(node, run)
    local id = cueFor(run):startCutIn(semanticsFor(run).evaluateValue(node.slot, run))
    return continueWhenCueFinished(run, id)
  end

  local function handleFieldMoveEffect(node, run)
    assert(node.done.value == "var", "field-move effect completes a variable")
    local scheduler = assert(run.scheduler, "field-move effects need their script scheduler") --[[@as Scheduler]]
    scheduler:createTask(
      "field_move_effect_wait",
      { effect = node.effect, doneVariable = node.done.id },
      run.instance,
      run.tick,
      run.input
    )
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleFollowerGesture(node, run)
    local id = cueFor(run):startFollowerGesture(node.gesture, node.a, node.b)
    return continueWhenCueFinished(run, id)
  end

  local function handleFollowerAddMood(node, run)
    cueFor(run):addFollowerMood(node.amount)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleFollowerSwapWithPlayer(_, run)
    followingMonFor(run):swapPositionsWithPlayer()
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleFollowerInactiveOrVisible(node, run)
    writeMonsBool(node, run, followingMonFor(run):isInactiveOrVisible())
    return Runtime.OUTCOME_CONTINUE
  end

  ---@class RuntimeFieldMoveAftermath
  ---@field rockSmash fun(self: RuntimeFieldMoveAftermath, followerUsing: boolean): table<string, unknown>
  ---@field headbutt fun(self: RuntimeFieldMoveAftermath): table<string, unknown>

  ---@param run table<string, unknown>
  ---@return RuntimeFieldMoveAftermath
  local function aftermathFor(run)
    return requireService(run, "fieldMoveAftermath") --[[@as RuntimeFieldMoveAftermath]]
  end

  -- A wild battle the aftermath prepared suspends the script on the battle
  -- task, exactly like an explicit wild launch.
  local function blockOnAftermathBattle(result, run)
    requireForeground(run, "field_move_aftermath")
    assert(type(result.details) == "table", "an aftermath battle carries its launch details")
    return blockOnTask(run, "battle", { kind = "wild", details = result.details })
  end

  local function handleRockSmashItemCheck(node, run)
    local semantics = semanticsFor(run)
    local followerUsing = semantics.evaluateValue(node.followerUsing, run) ~= 0
    local result = aftermathFor(run):rockSmash(followerUsing)
    if result.kind == "battle" then
      semantics.writeRef(node.found, 0, run)
      semantics.writeRef(node.item, 0, run)
      return blockOnAftermathBattle(result, run)
    end
    if result.kind == "item_pending" then
      semantics.writeRef(node.found, 0, run)
      semantics.writeRef(node.item, 0, run)
      local id = cueFor(run):startEmoteMark(followerUsing, function()
        local item = result.complete()
        semantics.writeRef(node.found, 1, run)
        semantics.writeRef(node.item, item.item, run)
      end)
      return continueWhenCueFinished(run, id)
    end
    semantics.writeRef(node.found, 0, run)
    semantics.writeRef(node.item, 0, run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleTryHeadbuttEncounter(node, run)
    local result = aftermathFor(run):headbutt()
    semanticsFor(run).writeRef(node.result, result.kind == "battle" and 1 or 0, run)
    if result.kind == "battle" then
      return blockOnAftermathBattle(result, run)
    end
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleSweetScent(node, run)
    requireForeground(run, "sweet_scent")
    local args = {}
    if node.slot ~= nil then
      args.slot = semanticsFor(run).evaluateValue(node.slot, run)
    end
    if node.honey == true then
      args.honey = true
    end
    return blockOnTask(run, "sweet_scent", args, node.result)
  end

  local function handleIceBlockPush(_, run)
    requireForeground(run, "ice_block_push")
    return blockOnTask(run, "ice_block_push", {})
  end

  local function handleFishing(node, run)
    requireForeground(run, "fishing")
    if node.stage == "cast" then
      assert(type(node.rod) == "string" and node.result ~= nil, "a fishing cast names its rod and result")
      return blockOnTask(run, "fishing", { stage = "cast", rod = node.rod }, node.result)
    end
    assert(node.stage == "put_away", "fishing stages are cast and put_away")
    return blockOnTask(run, "fishing", { stage = "put_away" })
  end

  HANDLERS.sweet_scent = handleSweetScent
  HANDLERS.ice_block_push = handleIceBlockPush
  HANDLERS.fishing = handleFishing
  HANDLERS.rock_smash_item_check = handleRockSmashItemCheck
  HANDLERS.try_headbutt_encounter = handleTryHeadbuttEncounter
  HANDLERS.field_move_cut_in = handleFieldMoveCutIn
  HANDLERS.field_move_effect = handleFieldMoveEffect
  HANDLERS.follower_gesture = handleFollowerGesture
  HANDLERS.follower_add_mood = handleFollowerAddMood
  HANDLERS.follower_swap_with_player = handleFollowerSwapWithPlayer
  HANDLERS.follower_inactive_or_visible = handleFollowerInactiveOrVisible
  HANDLERS.follower_is_active = handleFollowerIsActive
  HANDLERS.follower_partner_state = handleFollowerPartnerState
  HANDLERS.follower_face_player = handleFollowerFacePlayer
  HANDLERS.follower_set_paused = handleFollowerSetPaused
  HANDLERS.follower_wait = handleFollowerWait
  HANDLERS.follower_set_movement_type = handleFollowerSetMovementType
  HANDLERS.follower_reposition = handleFollowerReposition
  HANDLERS.follower_is_event_trigger = handleFollowerIsEventTrigger
  HANDLERS.follower_transition = handleFollowerTransition
  HANDLERS.follower_hop_into_ball = handleFollowerHopIntoBall
  HANDLERS.follower_recall = handleFollowerRecall
  HANDLERS.follower_move_to_player = handleFollowerMoveToPlayer
  HANDLERS.game_version = handleGameVersion
  HANDLERS.set_mystery_gift_active = handleSetMysteryGiftActive
  HANDLERS.load_event_sound_effects = handleLoadEventSoundEffects
  local function handleFollowerRecallToPlayer(_, run)
    followingMonFor(run):recallToPlayer()
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleFollowerIsNextToPlayer(node, run)
    writeMonsBool(node, run, followingMonFor(run):isNextToPlayer())
    return Runtime.OUTCOME_CONTINUE
  end

  HANDLERS.follower_recall_to_player = handleFollowerRecallToPlayer
  HANDLERS.follower_is_next_to_player = handleFollowerIsNextToPlayer
  HANDLERS.follower_release_next_to_player = handleFollowerReleaseNextToPlayer
end

local function handlePlaceStarterBalls(_, run)
  requireService(run, "starterBalls"):placeStarterBalls()
  return Runtime.OUTCOME_CONTINUE
end

local function handleLockPlayer(_, run)
  requireForeground(run, "lock_player")
  run.environment:acquireLock(ScriptEnvironment.LOCK_PLAYER, nil, run.instance.instanceId)
  return Runtime.OUTCOME_CONTINUE
end

local function handleReleasePlayer(_, run)
  run.environment:releaseLock(ScriptEnvironment.LOCK_PLAYER, nil, run.instance.instanceId)
  return Runtime.OUTCOME_CONTINUE
end

local function handleLockAll(_, run)
  requireForeground(run, "lock_all")
  local followingMon = run.services.followingMon
  if followingMon ~= nil then
    followingMon:setMovementPaused(true)
  end
  run.environment:acquireLock(ScriptEnvironment.LOCK_PLAYER, nil, run.instance.instanceId)
  run.environment:acquireLock(ScriptEnvironment.LOCK_AUTONOMOUS, nil, run.instance.instanceId)
  assert(run.services.actors and type(run.services.actors.allPausable) == "function", "actor pause service required")
  local followerSettled = followingMon == nil or followingMon:isMovementSettled()
  if run.environment:hasOutstandingMovement() or not run.services.actors:allPausable() or not followerSettled then
    return blockOnTask(run, "movement_pause", {})
  end
  return Runtime.OUTCOME_YIELD_TICK
end

local function handleReleaseAll(_, run)
  local followingMon = run.services.followingMon
  if followingMon ~= nil then
    followingMon:setMovementPaused(false)
  end
  run.environment:releaseLock(ScriptEnvironment.LOCK_PLAYER, nil, run.instance.instanceId)
  run.environment:releaseLock(ScriptEnvironment.LOCK_AUTONOMOUS, nil, run.instance.instanceId)
  return Runtime.OUTCOME_CONTINUE
end

-- ScrCmd_Lock/ScrCmd_Release resolve their object and no-op when it is
-- absent, which the source asserts is only ever the walking partner: the
-- follower is unpublished while stowed on the Bicycle or surfing, yet
-- still answers follower_is_active, so a trainer scene releasing the
-- partner mid-ride must continue. Every other absent actor keeps the
-- strict requireActor fault. Returns nil only for the absent partner.
-- The block keeps this chunk inside LuaJIT's main-function local budget.
do
  ---@param run table<string, unknown>
  ---@param ref unknown
  ---@return string? actorId
  local function lockReleaseActorId(run, ref)
    local semantics = semanticsFor(run)
    local actorId = semantics.findActor(ref, run)
    if actorId ~= nil and run.services.actors:exists(actorId) then
      return actorId
    end
    if
      type(ref) == "table" and (ref --[[@as table<string, unknown>]]).special == "partner"
    then
      return nil
    end
    return semantics.requireActor(ref, run)
  end

  local function handleLockActor(node, run)
    local actorId = lockReleaseActorId(run, node.actor)
    if actorId == nil then
      return Runtime.OUTCOME_CONTINUE
    end
    run.environment:acquireLock(ScriptEnvironment.LOCK_ACTOR_PREFIX .. actorId, actorId, run.instance.instanceId)
    if node.waitUntilPausable then
      -- The pause task watches the actor's movement and completes when the
      -- actor is at a pausable boundary (or is not moving at all).
      return blockOnTask(run, "actor_pause", { actor = actorId })
    end
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleReleaseActor(node, run)
    local actorId = lockReleaseActorId(run, node.actor)
    if actorId ~= nil then
      run.environment:releaseLock(ScriptEnvironment.LOCK_ACTOR_PREFIX .. actorId, actorId, run.instance.instanceId)
    end
    -- Retail Release unpauses any object including the walking partner: the
    -- guide-gent tour leaves the follower paused (Toggle 1) and only releases
    -- the partner actor, so the release itself must resume the trail. An
    -- absent partner (stowed follower) unpauses through the follower service
    -- the same way, since its hidden object still exists in the source.
    local followingMon = run.services.followingMon
    if followingMon ~= nil and type(followingMon.setMovementPaused) == "function" then
      local partnerId
      if run.services.actors ~= nil and type(run.services.actors.partnerId) == "function" then
        partnerId = run.services.actors:partnerId()
      end
      if actorId == nil or (partnerId ~= nil and actorId == partnerId) then
        followingMon:setMovementPaused(false)
      end
    end
    return Runtime.OUTCOME_CONTINUE
  end

  HANDLERS.lock_actor = handleLockActor
  HANDLERS.release_actor = handleReleaseActor
end

local function handleFacePlayer(node, run)
  -- An interaction without an object (background and coordinate triggers)
  -- has nothing to turn toward the player: the default self-facing is a
  -- no-op instead of a missing-actor fault. An explicit actor reference
  -- still resolves strictly below.
  local actorRef = node.actor
  local trigger = run.instance and run.instance.trigger
  if
    (actorRef == nil or actorRef == "self" or (type(actorRef) == "table" and actorRef.special == "self"))
    and (trigger == nil or trigger.selfActor == nil)
  then
    return Runtime.OUTCOME_CONTINUE
  end
  local actorId = semanticsFor(run).requireActor(node.actor, run)
  local facing = run.services.player:facing()
  run.services.actors:setFacing(actorId, OPPOSITE_FACING[facing])
  return Runtime.OUTCOME_CONTINUE
end

local function handleFace(node, run)
  local actorId = semanticsFor(run).requireActor(node.actor, run)
  run.services.actors:setFacing(actorId, node.direction)
  return Runtime.OUTCOME_CONTINUE
end

local function handleShowObject(node, run)
  local actorId = semanticsFor(run).materializeActor(node.actor, run)
  run.services.actors:show(actorId)
  return Runtime.OUTCOME_CONTINUE
end

local function handleHideObject(node, run)
  -- ScrCmd_HidePerson removes the object carrying that map-local identity. The
  -- source routinely sets the object's own hide flag first, which already
  -- retires the live object, so an absent target is the native no-op that the
  -- explicit remove tolerates rather than a fault.
  local actorId = semanticsFor(run).findActor(node.actor, run)
  if actorId ~= nil and run.services.actors:exists(actorId) then
    run.services.actors:remove(actorId)
  end
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.set_object_hidden(node, run)
  local actorId = semanticsFor(run).requireActor(node.actor, run)
  if node.hidden then
    run.services.actors:hide(actorId)
  else
    run.services.actors:show(actorId)
  end
  return Runtime.OUTCOME_CONTINUE
end

local function handleSetObjectPosition(node, run)
  local actorId = semanticsFor(run).requireActor(node.actor, run)
  run.services.actors:setPosition(actorId, {
    fieldX = semanticsFor(run).evaluateValue(node.fieldX, run),
    fieldZ = semanticsFor(run).evaluateValue(node.fieldZ, run),
    worldY = semanticsFor(run).evaluateValue(node.worldY, run),
  })
  return Runtime.OUTCOME_CONTINUE
end

-- Source SetObjectFacing (341) writes the map object's default facing
-- (Field_SetEventDefaultDirection): the event template, never the live
-- actor. Source SetObjectFacingAndUpdateDraw (344) and the authored
-- set_object_facing operation turn the live actor immediately: they assert
-- the object exists and update its current facing/draw. One handler
-- dispatches on the node operation so the module stays under LuaJIT's
-- 200-local ceiling: the default writer never turns a live actor early,
-- and the immediate writer never stages a future default.
local function handleSetObjectFacing(node, run)
  local semantics = semanticsFor(run)
  local direction = semantics.decodeDirection(semantics.evaluateValue(node.direction, run), run)
  if node.op == "set_object_default_facing" then
    local mapIndex = semantics.evaluateMapIndex(node.actor, run)
    if run.services.actors:setEventDefaultFacing(mapIndex, direction) then
      return Runtime.OUTCOME_CONTINUE
    end
    Errors.raise(
      ScriptErrors.SCRIPT_ACTOR_NOT_FOUND,
      "map object index " .. tostring(mapIndex) .. " does not resolve in the current map",
      { scriptId = run.instance.scriptId, mapIndex = mapIndex }
    )
  end
  local actorId = semantics.requireActor(node.actor, run)
  run.services.actors:setFacing(actorId, direction)
  return Runtime.OUTCOME_CONTINUE
end

-- Source ChangeObjectMovement (109) reinitializes the object's own movement
-- through the same manager call the plain movement-type setter (340) uses, and
-- an object the current map does not carry is an intentional same-tick no-op.
-- Source SetDynamicWarp, GetDynamicWarpFloor, MoveWarp, ElevatorCurFloorBox,
-- ElevatorAnim and GetCurrentHour are the remaining source field operations
-- over the injected HGSS services; only the elevator animation owns frames.
function HANDLERS.set_dynamic_warp(node, run)
  local semantics = semanticsFor(run)
  requireService(run, "maps"):setDynamicWarp({
    map = semantics.evaluateValue(node.map, run),
    warpId = semantics.evaluateValue(node.warpId, run),
    fieldX = semantics.evaluateValue(node.fieldX, run),
    fieldZ = semantics.evaluateValue(node.fieldZ, run),
    direction = semantics.evaluateValue(node.direction, run),
  })
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.get_dynamic_warp_floor(node, run)
  semanticsFor(run).writeRef(node.result, requireService(run, "maps"):dynamicWarpFloor(), run)
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.move_warp_event(node, run)
  local semantics = semanticsFor(run)
  requireService(run, "maps"):moveWarpEvent(
    semantics.evaluateValue(node.warpId, run),
    semantics.evaluateValue(node.fieldX, run),
    semantics.evaluateValue(node.fieldZ, run)
  )
  return Runtime.OUTCOME_CONTINUE
end

-- The source floor box shows a non-modal window and returns in its own tick:
-- the window observes the result variable and releases itself once the script
-- writes the closing sentinel, so the command never writes it and never blocks.
-- Its messages expand through the calling script's buffered text, exactly like
-- the source MessageFormat the floor label substitution reads.
function HANDLERS.floor_window_show(node, run)
  requireService(run, "floorWindow"):show({
    tileX = node.tileX,
    tileY = node.tileY,
    floor = semanticsFor(run).evaluateValue(node.floor, run),
    textArgs = run.instance.textArgs or {},
    result = node.result,
  })
  return Runtime.OUTCOME_CONTINUE
end

-- The gym mechanism family. The init command installs one closed source kind
-- and returns in its own tick, exactly like the source FALSE return; every
-- ride and switch command hands its evaluated source operands to the one
-- registered mechanism task and blocks until the transport or sound settled.
function HANDLERS.gym_init(node, run)
  requireService(run, "gymMechanism"):initialize(node.kind)
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.gym_elevator(_, run)
  requireService(run, "gymMechanism")
  return blockOnTask(run, "gym_mechanism", { action = "elevator" })
end

function HANDLERS.gym_spinarak(node, run)
  requireService(run, "gymMechanism")
  return blockOnTask(run, "gym_mechanism", { action = "spinarak", selector = node.selector })
end

function HANDLERS.gym_switch(node, run)
  requireService(run, "gymMechanism")
  return blockOnTask(run, "gym_mechanism", { action = "switch", switchNumber = node.switchNumber })
end

-- The Ecruteak candle commands. Binding and unbinding are same-tick calls on
-- the mechanism, and the extinguish command blocks on the source shrink task.
-- The source reads its trainer attribute from the script environment, so the
-- interacted actor this frame carries the last-interacted selector through.
function HANDLERS.gym_candle_bind(_, run)
  requireService(run, "gymMechanism"):bindCandle()
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.gym_candle_unbind(_, run)
  requireService(run, "gymMechanism"):unbindCandle()
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.gym_candle_extinguish(node, run)
  requireService(run, "gymMechanism")
  local trigger = run.instance.trigger
  local lastInteractedActor = type(trigger) == "table" and trigger.selfActor or nil
  return blockOnTask(run, "gym_mechanism", {
    action = "candle_extinguish",
    useLastInteracted = node.useLastInteracted ~= 0,
    lastInteractedActor = lastInteractedActor,
  })
end

-- The native trainer engagement family. Slot indices, trainer identities and
-- message kinds evaluate before any output is written; the one trainer
-- engagement service owns the engagement slots, the source approach state and
-- the trainer catalog lookups. Queries answer in their own tick, the approach
-- start returns in its own tick, the approach poll yields exactly one source
-- tick, and the field message blocks only until its print completes.
--
-- The source reads the running script's own trainer identity, message
-- parameters and double mark from the script environment its launch carried,
-- so those handlers hand the detached launch trigger to the service instead
-- of an operand.
do
  local function trainerFor(run)
    return requireService(run, "trainerEncounter")
  end

  local function triggerFor(run)
    return run.instance.trigger
  end

  local function handleTrainerApproachStart(node, run)
    requireForeground(run, "trainer_approach_start")
    trainerFor(run):startApproach(semanticsFor(run).evaluateValue(node.index, run))
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleTrainerApproachStep(node, run)
    requireForeground(run, "trainer_approach_step")
    local index = semanticsFor(run).evaluateValue(node.index, run)
    semanticsFor(run).writeRef(node.result, trainerFor(run):stepApproach(index), run)
    return Runtime.OUTCOME_YIELD_TICK
  end

  local function handleTrainerEncounterType(node, run)
    semanticsFor(run).writeRef(node.result, trainerFor(run):encounterType(), run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleTrainerEngagementNumber(node, run)
    local index = semanticsFor(run).evaluateValue(node.index, run)
    semanticsFor(run).writeRef(node.result, trainerFor(run):engagementTrainer(index), run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleTrainerActiveNumber(node, run)
    semanticsFor(run).writeRef(node.result, trainerFor(run):activeTrainerNumber(triggerFor(run)), run)
    return Runtime.OUTCOME_CONTINUE
  end

  -- The source trainer message prints the pair's field speech with the
  -- print-only native wait. A missing pair has no readable speech, so the
  -- command spends its own tick without a print.
  local function handleTrainerMessage(node, run)
    requireForeground(run, "trainer_message")
    local semantics = semanticsFor(run)
    local trainer = semantics.evaluateValue(node.trainer, run)
    local kind = semantics.evaluateValue(node.kind, run)
    local location = trainerFor(run):fieldMessage(trainer, kind)
    if location == nil then
      return Runtime.OUTCOME_YIELD_TICK
    end
    local message = { message = "external", bank = location.bank, id = location.id }
    return blockOnTask(run, "dialogue", {
      node = { op = "message", message = message, bindings = node.bindings },
    })
  end

  local function writeMessageParams(node, run, params)
    local semantics = semanticsFor(run)
    semantics.writeRef(node.intro, params.intro, run)
    semantics.writeRef(node.after, params.after, run)
    semantics.writeRef(node.shortIntro, params.shortIntro, run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleTrainerMessageParams(node, run)
    writeMessageParams(node, run, trainerFor(run):messageParams(triggerFor(run), false))
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleTrainerRematchMessageParams(node, run)
    writeMessageParams(node, run, trainerFor(run):messageParams(triggerFor(run), true))
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleTrainerIsDouble(node, run)
    local isDouble = trainerFor(run):isDoubleTrainer(triggerFor(run))
    semanticsFor(run).writeRef(node.result, isDouble and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleTrainerEncounterMusic(node, run)
    local trainer = semanticsFor(run).evaluateValue(node.trainer, run)
    requireForeground(run, "trainer_encounter_music")
    requireService(run, "audio"):pauseMusicAndPlay(trainerFor(run):encounterMusic(trainer))
    return Runtime.OUTCOME_YIELD_TICK
  end

  local function handlePartyCanDoubleBattle(node, run)
    semanticsFor(run).writeRef(node.result, monsFor(run):countAliveMons() >= 2 and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleTrainerLastTalkedMovement(_, run)
    requireForeground(run, "trainer_last_talked_movement")
    trainerFor(run):lastTalkedMovement(triggerFor(run))
    return Runtime.OUTCOME_CONTINUE
  end

  local function handleObjectMovementType(node, run)
    local semantics = semanticsFor(run)
    local actorId = semantics.requireActor(node.actor, run)
    semantics.writeRef(node.result, trainerFor(run):movementSelector(actorId), run)
    return Runtime.OUTCOME_CONTINUE
  end

  HANDLERS.trainer_approach_start = handleTrainerApproachStart
  HANDLERS.trainer_approach_step = handleTrainerApproachStep
  HANDLERS.trainer_encounter_type = handleTrainerEncounterType
  HANDLERS.trainer_engagement_number = handleTrainerEngagementNumber
  HANDLERS.trainer_active_number = handleTrainerActiveNumber
  HANDLERS.trainer_message = handleTrainerMessage
  HANDLERS.trainer_message_params = handleTrainerMessageParams
  HANDLERS.trainer_rematch_message_params = handleTrainerRematchMessageParams
  HANDLERS.trainer_is_double = handleTrainerIsDouble
  HANDLERS.trainer_encounter_music = handleTrainerEncounterMusic
  HANDLERS.party_can_double_battle = handlePartyCanDoubleBattle
  HANDLERS.trainer_last_talked_movement = handleTrainerLastTalkedMovement
  HANDLERS.object_movement_type = handleObjectMovementType
end

-- The Cianwood winch answers its own output variable with the source boolean:
-- the task carries the completed write, so the value lands before the next
-- command runs.
function HANDLERS.gym_winch(node, run)
  requireService(run, "gymMechanism")
  return blockOnTask(run, "gym_mechanism", { action = "winch" }, node.result)
end

-- The Vermilion trash-can commands. The lock action blocks on the gate task
-- with its raw selector bytes; the can check answers the settled verdict
-- into its output variable and the resample re-places the switches, both in
-- their own tick like the source FALSE returns.
function HANDLERS.gym_vermilion_lock(node, run)
  requireService(run, "gymMechanism")
  return blockOnTask(run, "gym_mechanism", {
    action = "vermilion_lock",
    lockno = node.lockno,
    relock = node.relock ~= 0,
  })
end

function HANDLERS.gym_vermilion_can_check(node, run)
  local verdict = requireService(run, "gymMechanism"):vermilionCanCheck(node.canId)
  semanticsFor(run).writeRef(node.result, verdict, run)
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.gym_vermilion_resample(_, run)
  requireService(run, "gymMechanism"):resampleVermilion()
  return Runtime.OUTCOME_CONTINUE
end

-- ScrCmd_LighthouseLightUp blocks on the lighthouse cinematic task, which
-- the field-effects owner drives through the shared native-action task.
function HANDLERS.lighthouse_light_up(_, run)
  requireService(run, "fieldEffects")
  return blockOnTask(run, "gym_mechanism", { action = "lighthouse" })
end

-- The Rocket hideout's own source commands. The trap effect and the alarm are
-- blocking native animations: they hand their evaluated source kind to the one
-- registered effect owner through the shared native-action task and block until
-- the trap clips and sound or the two alarm pulses and siren finished. The
-- powered prop projection, the map event key write and the costume commands
-- settle in their own tick. None of them touches the avatar: the source changes
-- the costume flag only, and the authored avatar commands stay the sole
-- appearance authority.
function HANDLERS.rocket_trap_effect(node, run)
  local kind = semanticsFor(run).evaluateValue(node.kind, run)
  requireService(run, "rocketHideout")
  return blockOnTask(run, "gym_mechanism", { action = "rocket_trap", kind = kind })
end

function HANDLERS.rocket_alarm(_, run)
  requireService(run, "rocketHideout")
  return blockOnTask(run, "gym_mechanism", { action = "rocket_alarm" })
end

function HANDLERS.rocket_power_props(_, run)
  requireService(run, "rocketHideout"):syncPowerProps()
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.map_event_key(node, run)
  local slot = semanticsFor(run).evaluateValue(node.slot, run)
  requireService(run, "rocketHideout"):writeMapEventKey(slot, node.action)
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.rocket_costume_check(node, run)
  local flag = semanticsFor(run).resolveIdOperand(node.flag, run)
  semanticsFor(run).writeRef(node.result, requireService(run, "world"):isFlagSet(flag) and 1 or 0, run)
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.rocket_costume_action(node, run)
  local flag = semanticsFor(run).resolveIdOperand(node.flag, run)
  -- A missing world service is the requireService fault, never a nil dereference
  -- here.
  local world = assert(requireService(run, "world"))
  if node.mode ~= 0 then
    world:setFlag(flag)
  else
    world:clearFlag(flag)
  end
  if run.services.actors ~= nil and run.services.actors.syncPresence ~= nil then
    run.services.actors:syncPresence()
  end
  return Runtime.OUTCOME_CONTINUE
end

-- ScrCmd_SetFollowMonInhibitState reads one raw byte and writes the durable
-- follower inhibit bit in the same tick it is asked for.
function HANDLERS.follower_set_inhibited(node, run)
  requireService(run, "followingMon"):setInhibited(node.inhibited ~= 0)
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.elevator_anim(node, run)
  local semantics = semanticsFor(run)
  requireService(run, "propAnimations")
  return blockOnTask(run, "elevator_anim", {
    direction = semantics.evaluateValue(node.direction, run),
    length = semantics.evaluateValue(node.length, run),
  })
end

function HANDLERS.field_clock_hour(node, run)
  semanticsFor(run).writeRef(node.result, requireService(run, "clock"):nowLocal().hour, run)
  return Runtime.OUTCOME_CONTINUE
end

-- ChangeObjectMovement (109) reinitializes a live object's own movement and an
-- object the current map does not carry is an intentional same-tick no-op.
-- SetObjectMovementType (340) writes the map's object-event default
-- (Field_SetEventDefaultMovement), which the field applies when it creates the
-- object: the on-transition lifecycle runs before the map's objects exist, so a
-- live actor is not required. An identity the entering map does not declare
-- still faults like the source's own assertion.
local function handleSetObjectMovementType(node, run)
  local semantics = semanticsFor(run)
  if node.changeMovement == true then
    local actorId = semantics.findActor(node.actor, run)
    if actorId == nil or not run.services.actors:exists(actorId) then
      return Runtime.OUTCOME_CONTINUE
    end
    run.services.actors:setMovementType(actorId, node.movementType)
    return Runtime.OUTCOME_CONTINUE
  end
  local mapIndex = semantics.evaluateMapIndex(node.actor, run)
  if run.services.actors:setEventDefaultMovementType(mapIndex, node.movementType) then
    return Runtime.OUTCOME_CONTINUE
  end
  Errors.raise(
    ScriptErrors.SCRIPT_ACTOR_NOT_FOUND,
    "map object index " .. tostring(mapIndex) .. " does not resolve in the current map",
    { scriptId = run.instance.scriptId, mapIndex = mapIndex }
  )
end

local function handleGetPlayerCoords(node, run)
  local position = run.services.player:position()
  semanticsFor(run).writeRef(node.x, position.fieldX, run)
  semanticsFor(run).writeRef(node.z, position.fieldZ, run)
  return Runtime.OUTCOME_CONTINUE
end

local function handleGetObjectCoords(node, run)
  local actorId = semanticsFor(run).requireActor(node.actor, run)
  local position = run.services.actors:getPosition(actorId)
  semanticsFor(run).writeRef(node.x, position.fieldX, run)
  semanticsFor(run).writeRef(node.z, position.fieldZ, run)
  return Runtime.OUTCOME_CONTINUE
end

local function handleGetPlayerFacing(node, run)
  local semantics = semanticsFor(run)
  if type(semantics.encodePlayerFacing) ~= "function" then
    Errors.raise(
      ScriptErrors.SCRIPT_SERVICE_MISSING,
      "script semantics cannot encode the player facing",
      { scriptId = run.instance.scriptId }
    )
  end
  local code = semantics.encodePlayerFacing(run.services.player:facing(), run)
  semantics.writeRef(node.result, code, run)
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.get_object_facing(node, run)
  local semantics = semanticsFor(run)
  if type(semantics.encodeFacing) ~= "function" then
    Errors.raise(
      ScriptErrors.SCRIPT_SERVICE_MISSING,
      "script semantics cannot encode the object facing",
      { scriptId = run.instance.scriptId }
    )
  end
  local actorId = semantics.requireActor(node.actor, run)
  local facing = run.services.actors:getFacing(actorId)
  local code = semantics.encodeFacing(facing, run)
  semantics.writeRef(node.result, code, run)
  return Runtime.OUTCOME_CONTINUE
end

-- The avatar-transition carriers delegate opaque semantic names to the
-- injected player service without learning any game transition vocabulary.
-- Both require foreground execution like every other player-mutating op.
---@param run table<string, unknown>
---@param op string
---@return table<string, unknown> player
local function requireAvatarPlayer(run, op)
  requireForeground(run, op)
  local player = run.services.player
  if player == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_SERVICE_MISSING,
      "player service is unavailable",
      { scriptId = run.instance.scriptId }
    )
  end
  return player --[[@as table]]
end

local function handleQueueAvatarTransition(node, run)
  requireAvatarPlayer(run, "queue_avatar_transition"):queueAvatarTransition(node.transition)
  return Runtime.OUTCOME_CONTINUE
end

local function handleApplyAvatarTransitions(_, run)
  requireAvatarPlayer(run, "apply_avatar_transitions"):applyAvatarTransitions()
  return Runtime.OUTCOME_CONTINUE
end

-- One roll owner for both random nodes: `random` writes the modulo
-- draw itself, while `random_chance` writes whether the modulo-101
-- draw is at most its clamped inclusive limit. This chunk is at Lua's
-- local limit, so the second registration below reuses this handler
-- instead of borrowing another local binding.
local function handleRandom(node, run)
  local semantics = semanticsFor(run)
  if node.op == "random_chance" then
    local chance = semantics.evaluateValue(node.chance, run)
    assert(
      type(chance) == "number" and chance % 1 == 0 and chance >= 0,
      "random chance limit must be a nonnegative integer"
    )
    if chance > 100 then
      chance = 100
    end
    local roll = run.services.world.rng:nextInt(101)
    semantics.writeRef(node.result, roll <= chance and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  local roll = run.services.world.rng:nextInt(node.maxExclusive)
  semantics.writeRef(node.result, roll, run)
  return Runtime.OUTCOME_CONTINUE
end

-- The single movement-start path shared by the asynchronous
-- (`apply_movement`) and blocking (`move`) forms: resolve the actor,
-- enforce foreground-player and actor-busy ownership, create the task, and
-- register it in the environment's movement generation so barriers and
-- pause logic observe it. The blocking form records the task id and returns
-- the block outcome. Completion cleanup for both forms lives in the task's
-- poll: the nonblocking form completes through the scheduler, the blocking
-- form unregisters before reporting its completion result.
---@param run table<string, unknown>
---@param node table<string, unknown>
---@param blocking boolean
---@return string outcome
local function startMovement(run, node, blocking)
  local actorId = semanticsFor(run).requireActor(node.actor, run)
  requireForegroundPlayer(run, actorId)
  -- The actor-busy check and the movement-generation registration are owned
  -- by the task-creation boundary (MovementTask.create + Scheduler:createTask),
  -- so both the blocking and nonblocking move forms share them.
  local taskId = run.scheduler:createTask("movement", {
    actor = actorId,
    sequence = node.movement,
    movementId = node.movementId,
    blocking = blocking,
  }, run.instance, run.tick, run.input)
  if blocking then
    run.blockTaskId = taskId
    return Runtime.OUTCOME_BLOCK
  end
  return Runtime.OUTCOME_CONTINUE
end

local function handleApplyMovement(node, run)
  return startMovement(run, node, false)
end

-- Generic blocking ops: dispatch through the task registry. The task types
-- and their implementations land with their owning task modules (dialogue,
-- movement, audio, fade, warp); an unregistered type is an attributed fault.
local function handleWaitSound(node, run)
  return blockOnTask(run, "sound_wait", { node = node })
end

local function handleWaitCry(node, run)
  return blockOnTask(run, "sound_wait", { node = node })
end

local function handleWaitFanfare(node, run)
  return blockOnTask(run, "sound_wait", { node = node })
end

local function handleWaitFade(node, run)
  return blockOnTask(run, "fade", { node = node })
end

local function handleWaitTicks(node, run)
  if node.countdownVariable ~= nil then
    -- Observable countdown mirror: the source command writes the frame count
    -- into the destination variable at execution time (ScrCmd_Wait); write it
    -- now and let the task decrement it on each poll so later reads see the
    -- live countdown.
    local id = semanticsFor(run).resolveIdOperand(node.countdownVariable, run)
    run.services.world:setVar(id, node.ticks)
    return blockOnTask(run, "wait_ticks", { node = node, countdownVariable = id })
  end
  return blockOnTask(run, "wait_ticks", { node = node })
end
local function handleWaitInput(node, run)
  return blockOnTask(run, "wait_input", { node = node })
end
local function handleWaitInputOrTicks(node, run)
  return blockOnTask(run, "wait_input_or_ticks", { node = node })
end
local function handleSay(node, run)
  requireForeground(run, "say")
  return blockOnTask(run, "dialogue", { node = node })
end
local function handleMessage(node, run)
  requireForeground(run, "message")
  if node.waitForPrint == false then
    -- Nonblocking print: open and start the printer same tick, then continue.
    -- A missing dialogue service is an attributed fault, never a silent skip,
    -- and the instance's buffered text args ride alongside node bindings
    -- exactly as on the blocking DialogueTask path.
    local host = requireService(run, "dialogue")
    local message = semanticsFor(run).evaluateMessage(node.message, run)
    -- LuaLS cannot see through Errors.raise; requireService never returns nil.
    ---@cast host table<string, unknown>
    if host:isOpen() then
      -- A print-only message leaves its box open while later source work runs;
      -- the next print replaces that content before acquiring the same modal
      -- owner again, exactly like the blocking dialogue task does.
      host:close(true)
    end
    host:openMessage(node)
    host:startPrint(message, node.bindings or {}, run.instance.textArgs or {})
    return Runtime.OUTCOME_CONTINUE
  end
  return blockOnTask(run, "dialogue", { node = node })
end
local function handleAskYesNo(node, run)
  requireForeground(run, "ask_yes_no")
  return blockOnTask(run, "ask_yes_no", { node = node })
end
local function handleChoose(node, run)
  requireForeground(run, "choose")
  local items = {}
  for luaIndex, item in ipairs(node.items) do
    items[luaIndex] = {
      text = semanticsFor(run).evaluateMessage(item.text, run),
      value = semanticsFor(run).evaluateValue(item.value, run),
      metadata = item.metadata,
    }
  end
  local cancelValue = nil
  if node.cancelValue ~= nil then
    cancelValue = semanticsFor(run).evaluateValue(node.cancelValue, run)
  end
  local request = requireScriptMenu(run):choose({
    items = items,
    cancellable = node.cancellable,
    cancelValue = cancelValue,
    initialCursor = node.initialCursor,
    result = node.result,
    textArgs = run.instance.textArgs or {},
  })
  assert(type(request) == "table" and type(request.items) == "table", "script menu host returned an invalid request")
  return blockOnTask(run, "menu", { menu = request }, request.result)
end
local function handleMenuBegin(node, run)
  requireForeground(run, "menu_begin")
  if run.instance.menuBuilder ~= nil then
    Errors.raise(ScriptErrors.SCRIPT_MENU_ALREADY_BUILDING, "a script menu is already being built")
  end
  local cancelValue = nil
  if node.cancelValue ~= nil then
    cancelValue = semanticsFor(run).evaluateValue(node.cancelValue, run)
  end
  run.instance.menuBuilder = requireScriptMenu(run):beginMenu({
    kind = node.kind,
    tileX = node.tileX,
    tileY = node.tileY,
    messageSource = node.messageSource,
    initialCursor = node.initialCursor,
    cancellable = node.cancellable,
    cancelValue = cancelValue,
    result = node.result,
  })
  return Runtime.OUTCOME_YIELD_TICK
end
local function handleMenuAdd(node, run)
  requireForeground(run, "menu_add")
  local vanillaMetadata = nil
  if node.vanillaMetadata ~= nil then
    vanillaMetadata = semanticsFor(run).evaluateValue(node.vanillaMetadata, run)
  end
  requireScriptMenu(run):addItem(run.instance.menuBuilder, {
    messageId = node.messageId ~= nil and semanticsFor(run).evaluateValue(node.messageId, run) or nil,
    text = node.text ~= nil and semanticsFor(run).evaluateValue(node.text, run) or nil,
    vanillaMetadata = vanillaMetadata,
    value = semanticsFor(run).evaluateValue(node.value, run),
  })
  return Runtime.OUTCOME_CONTINUE
end
local function handleMenuExec(_, run)
  requireForeground(run, "menu_exec")
  local request = requireScriptMenu(run):execute(run.instance.menuBuilder, run.instance.textArgs)
  assert(type(request) == "table" and type(request.items) == "table", "script menu host returned an invalid request")
  run.instance.menuBuilder = nil
  return blockOnTask(run, "menu", { menu = request }, request.result)
end
local function handleWaitMovement(node, run)
  return blockOnTask(run, "movement_barrier", { node = node })
end
local function handleMove(node, run)
  return startMovement(run, node, true)
end
local function handleWarp(node, run)
  requireForeground(run, "warp")
  return blockOnTask(run, "warp", { node = node })
end

local function handleActorOscillate(node, run)
  local actorId = semanticsFor(run).requireActor(node.actor, run)
  local cycles = semanticsFor(run).evaluateValue(node.cycles, run)
  local degreesPerTick = semanticsFor(run).evaluateValue(node.degreesPerTick, run)
  local amplitudeX = semanticsFor(run).evaluateValue(node.amplitudeX, run)
  local amplitudeZ = semanticsFor(run).evaluateValue(node.amplitudeZ, run)
  return blockOnTask(run, "actor_oscillation", {
    actor = actorId,
    cycles = cycles,
    degreesPerTick = degreesPerTick,
    amplitudeX = amplitudeX,
    amplitudeZ = amplitudeZ,
  })
end

local function handleUnsupported(node, run)
  Errors.raise(ScriptErrors.SCRIPT_UNSUPPORTED_REACHABLE, "reachable unsupported node", {
    scriptId = run.instance.scriptId,
    command = node.command,
    originalName = node.originalName,
    sourceOffset = node.sourceOffset,
  })
end

local function handlePlaySound(node, run)
  requireService(run, "audio"):play(semanticsFor(run).evaluateValue(node.sound, run))
  return Runtime.OUTCOME_CONTINUE
end
local function handleStopSound(node, run)
  requireService(run, "audio"):stop(semanticsFor(run).evaluateValue(node.sound, run))
  return Runtime.OUTCOME_CONTINUE
end
local function handlePlayMusic(node, run)
  requireService(run, "audio"):playMusic(node.music)
  return Runtime.OUTCOME_CONTINUE
end
local function handleStopMusic(_, run)
  -- The semantic stop_music operation takes no operand (the StopBGM
  -- operand is an erasure at lowering); the currently playing BGM stops.
  requireService(run, "audio"):stopMusic()
  return Runtime.OUTCOME_CONTINUE
end
local function handleResetMusic(_, run)
  requireService(run, "audio"):resetMusic()
  return Runtime.OUTCOME_CONTINUE
end
local function handleTemporaryMusic(node, run)
  requireService(run, "audio"):temporaryMusic(node.music)
  return Runtime.OUTCOME_CONTINUE
end
local function handlePlayCry(node, run)
  requireService(run, "audio"):playCry(
    semanticsFor(run).evaluateValue(node.species, run),
    semanticsFor(run).evaluateValue(node.pattern, run)
  )
  return Runtime.OUTCOME_CONTINUE
end
local function handlePlayFanfare(node, run)
  requireService(run, "audio"):playFanfare(semanticsFor(run).evaluateValue(node.fanfare, run))
  return Runtime.OUTCOME_CONTINUE
end
local function handleFadeScreen(node, run)
  requireService(run, "screen"):startFade({
    duration = node.duration,
    speed = node.speed,
    direction = node.direction,
    color = node.color,
  })
  return Runtime.OUTCOME_CONTINUE
end
local function handleFadeMusicOut(node, run)
  -- The fade node starts the fade in its execution tick and blocks until
  -- the audio service reports the global music fade inactive (the source
  -- command's combined start-and-native-wait semantics).
  return blockOnTask(run, "music_fade", { node = node })
end
local function handleFadeMusicIn(node, run)
  return blockOnTask(run, "music_fade", { node = node })
end
local function handleProcessSoundplate(_, run)
  requireService(run, "fieldAudio"):processSoundplate()
  return Runtime.OUTCOME_CONTINUE
end
local function handleShakeCamera(node, run)
  requireService(run, "camera"):startShake(node)
  return Runtime.OUTCOME_CONTINUE
end
local function handleSetSpawn(node, run)
  requireService(run, "maps"):setSpawn(node.spawn)
  -- The explicit respawn command owns durable history: the maps service
  -- keeps its spawn string and the travel service records the named
  -- history a later Teleport resolves. A missing travel service faults
  -- loudly instead of silently keeping the old spawn.
  requireService(run, "travel"):setLastHealSpawn(node.spawn)
  return Runtime.OUTCOME_CONTINUE
end
local function handleSetSpecialSpawn(node, run)
  requireService(run, "maps"):setSpecialSpawn({
    map = semanticsFor(run).evaluateValue(node.map, run),
    fieldX = semanticsFor(run).evaluateValue(node.fieldX, run),
    fieldZ = semanticsFor(run).evaluateValue(node.fieldZ, run),
    warpId = node.warpId,
    direction = node.direction,
  })
  return Runtime.OUTCOME_CONTINUE
end
local function handleOpenMessage(node, run)
  requireService(run, "dialogue"):openMessage(node)
  return Runtime.OUTCOME_CONTINUE
end

-- DirectionSignpost (55): store the source appearance, select SHOW and
-- execute it in-handler exactly like the source command's inline
-- Signpost_DoCurrentCommand call, then read/expand and print the message
-- instantly in the signpost window. The unused out operand is never written.
-- Yields one tick (the source returns TRUE without installing a waiter).
local function handleSignpostDirection(node, run)
  requireForeground(run, "signpost_direction")
  local host = requireService(run, "signpost")
  -- LuaLS cannot see through Errors.raise; requireService never returns nil.
  ---@cast host ScriptSignpostHost
  host:setSourceAppearance(node.sourceAppearance)
  host:setCommand("show")
  host:advance()
  host:printInstant(node.message, nil, run.instance.textArgs or {})
  return Runtime.OUTCOME_YIELD_TICK
end

-- SetSignpostMap (56): store the source appearance and queue SHOW without
-- executing it (the field signpost update runs the queued command later).
-- Yields one tick.
local function handleSignpostSet(node, run)
  requireForeground(run, "signpost_set")
  local host = requireService(run, "signpost")
  ---@cast host ScriptSignpostHost
  host:setSourceAppearance(node.sourceAppearance)
  host:setCommand("show")
  return Runtime.OUTCOME_YIELD_TICK
end

-- SetSignpostAction (57): assign the semantic command to the signpost
-- window. Signpost_SetCommand is a bare assignment with no busy guard, so a
-- running action is superseded; the fixed-tick controller executes it at the
-- next field update (never in-handler) and returns the command to nop when
-- the action completes. Yields one tick.
local function handleSignpostCommand(node, run)
  requireForeground(run, "signpost_command")
  local host = requireService(run, "signpost")
  ---@cast host ScriptSignpostHost
  host:setCommand(node.command)
  return Runtime.OUTCOME_YIELD_TICK
end

-- WaitSignpostAction (58): block until the signpost command is idle. On
-- entry the command may already be idle (the source returns immediately), in
-- which case the script continues in the same tick; otherwise a registered
-- task polls the host's semantic idle query each tick and completes only
-- when the command is idle again. Opcode 58 has no result operand, so no
-- result reference rides along.
local function handleWaitSignpostAction(_, run)
  requireForeground(run, "wait_signpost_action")
  local host = requireService(run, "signpost")
  ---@cast host ScriptSignpostHost
  if host:isCommandIdle() then
    return Runtime.OUTCOME_CONTINUE
  end
  return blockOnTask(run, "wait_signpost_action", {})
end

-- TrainerTips (59): print the resolved message into the existing signpost
-- window at the player's configured text speed and block on the registered
-- task. The task owns the source input semantics (directional interrupt
-- stops the printer, turns the player, and completes 0; A/B fills the
-- print and completes 2; normal completion writes 2 through the scheduler
-- result reference) and never writes world variables directly.
local function handleTrainerTipsPrint(node, run)
  requireForeground(run, "trainer_tips_print")
  requireService(run, "signpost")
  return blockOnTask(run, "trainer_tips_print", { node = node })
end

-- WaitSignpost (60): always install a waiter for the A/B/directional
-- dismissal of the presented signpost window. The task completes 0 through
-- the scheduler result reference on any dismissal edge.
local function handleWaitSignpost(node, run)
  requireForeground(run, "wait_signpost")
  requireService(run, "signpost")
  return blockOnTask(run, "wait_signpost", { node = node })
end

-- The high-level sign ops route their requested appearance (a semantic
-- value or a catalogued style id) through the window style catalogue
-- service: the style id is stamped into the controller, and a style that
-- does not exist is an attributed script fault, never a presentation crash
-- at draw time.
---@param run table<string, unknown>
---@param appearance string
---@return string styleId
local function resolveSignpostStyle(run, appearance)
  local styles = requireService(run, "windowStyles")
  ---@cast styles table<string, unknown>
  -- LuaLS cannot see through Errors.raise; requireService never returns nil.
  local styleId = semanticsFor(run).semanticStyleId(appearance) or appearance
  if styles:resolve(styleId) == nil then
    Errors.raise(
      ScriptErrors.SCRIPT_STYLE_UNKNOWN,
      "window style is not registered: " .. tostring(styleId),
      { scriptId = run.instance.scriptId, styleId = styleId }
    )
  end
  return styleId
end

-- The high-level S.sign operation: present the signpost window with the
-- requested style id (no source type/map data), print the message
-- instantly, and block on the registered sign task until an A/B or
-- directional dismissal closes the window. The open composes the same
-- host/controller primitives the imported operations use; the sign task
-- owns the complete open -> dismiss -> close lifecycle, so the sign is
-- always blocking.
local function handleSign(node, run)
  requireForeground(run, "sign")
  local host = requireService(run, "signpost")
  ---@cast host ScriptSignpostHost
  host:setStyleId(resolveSignpostStyle(run, node.appearance))
  host:setCommand("show")
  host:advance()
  host:printInstant(node.message, nil, run.instance.textArgs or {})
  return blockOnTask(run, "sign", { node = node })
end

-- The high-level S.trainerTip operation: present the signpost window with
-- the requested style id, type the message at the player's configured text
-- speed, and block on the registered sign task. The task waits for the
-- print and then for an A/B/directional dismissal; a direction pressed
-- while the print is live is the source interruption (printer stops, player
-- turns, window closes).
local function handleTrainerTip(node, run)
  requireForeground(run, "trainer_tip")
  local host = requireService(run, "signpost")
  ---@cast host ScriptSignpostHost
  host:setStyleId(resolveSignpostStyle(run, node.appearance))
  host:setCommand("show")
  host:advance()
  host:printTyped(node.message, nil, run.instance.textArgs or {})
  return blockOnTask(run, "sign", { node = node })
end
local function handleCloseMessage(node, run)
  requireService(run, "dialogue"):close(node.erase ~= false)
  return Runtime.OUTCOME_CONTINUE
end
local function handleHoldMessage(_, run)
  requireService(run, "dialogue"):hold()
  return Runtime.OUTCOME_CONTINUE
end
local function handleShowWaitingIcon(_, run)
  requireService(run, "dialogue"):showWaitingIcon()
  return Runtime.OUTCOME_CONTINUE
end
local function handleHideWaitingIcon(_, run)
  requireService(run, "dialogue"):hideWaitingIcon()
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.follower_interact(node, run)
  requireForeground(run, "follower_interact")
  requireService(run, "followerInteraction")
  return blockOnTask(run, "follower_interaction", { node = node })
end

function HANDLERS.party_mon_shiny_leaf_count(node, run)
  writeMonsResult(node, run, monsFor(run):shinyLeafCount(evalField(node, run, "slot")))
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.try_give_shiny_leaf_crown(node, run)
  monsFor(run):tryGiveShinyLeafCrown(evalField(node, run, "slot"))
  return Runtime.OUTCOME_CONTINUE
end

HANDLERS.noop = handleNoop
HANDLERS.label = handleLabel
HANDLERS.stop = handleStop
HANDLERS.request_start_menu = handleRequestStartMenu
HANDLERS.yield_tick = handleYieldTick
HANDLERS.set_auxiliary_ui_visible = handleSetAuxiliaryUiVisible
-- ScrCmd_SetSavedBottomScreenApp only names the display-return target:
-- it changes no current visibility and never blocks the script.
function HANDLERS.set_saved_auxiliary_ui_visible(node, run)
  requireForeground(run, "set_saved_auxiliary_ui_visible")
  requireService(run, "auxiliaryUi"):setSavedVisible(node.visible)
  return Runtime.OUTCOME_CONTINUE
end
HANDLERS.context_choice = handleContextChoice
function HANDLERS.mart_open(node, run)
  requireForeground(run, "mart_open")
  return blockOnTask(run, "mart", semanticsFor(run).martTaskSpec(node, run))
end
function HANDLERS.mart_query(node, run)
  local semantics = semanticsFor(run)
  semantics.writeRef(node.result, semantics.martQuery(node.kind, run), run)
  return Runtime.OUTCOME_CONTINUE
end
---@class RuntimeApricornKurt
---@field pendingQuantity fun(self: RuntimeApricornKurt): integer
---@field pendingBallNativeId fun(self: RuntimeApricornKurt, scriptId: string): integer
---@field total fun(self: RuntimeApricornKurt): integer
---@field clear fun(self: RuntimeApricornKurt)
function HANDLERS.apricorn_kurt_quantity(node, run)
  local service = requireService(run, "apricornKurt") --[[@as RuntimeApricornKurt]]
  semanticsFor(run).writeRef(node.result, service:pendingQuantity(), run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.apricorn_kurt_ball(node, run)
  local service = requireService(run, "apricornKurt") --[[@as RuntimeApricornKurt]]
  semanticsFor(run).writeRef(node.result, service:pendingBallNativeId(run.instance.scriptId), run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.apricorn_kurt_clear(_, run)
  requireService(run, "apricornKurt"):clear()
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.apricorn_total(node, run)
  local service = requireService(run, "apricornKurt") --[[@as RuntimeApricornKurt]]
  semanticsFor(run).writeRef(node.result, service:total(), run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.apricorn_box_select(_, run)
  requireForeground(run, "apricorn_box_select")
  requireService(run, "kurtBoxHost")
  return blockOnTask(run, "kurt_apricorn_box", {})
end
---@class RuntimeApricornJuice
---@field offer fun(self: RuntimeApricornJuice, arg: integer, weekday: integer): table<string, unknown>
---@field juiceName fun(self: RuntimeApricornJuice, index: integer): string
---@field flavorName fun(self: RuntimeApricornJuice, index: integer): string
function HANDLERS.juice_stand_offer(node, run)
  local semantics = semanticsFor(run)
  local service = requireService(run, "apricornJuice") --[[@as RuntimeApricornJuice]]
  local arg = semantics.evaluateValue(node.source, run)
  local weekday = requireService(run, "timeOfDay"):weekday()
  local offer = service:offer(arg, weekday)
  semantics.writeRef(node.juiceIndex, offer.index, run)
  semantics.writeRef(node.price, offer.price, run)
  semantics.writeRef(node.richness, offer.richness, run)
  run.instance.textArgs[0] = { text = "literal_text", value = service:juiceName(offer.index) }
  run.instance.textArgs[1] = { text = "literal_text", value = service:flavorName(offer.index) }
  run.instance.textArgs[2] = { text = "integer", value = node.price }
  run.instance.textArgs[3] = { text = "integer", value = node.richness }
  run.instance.textArgs[4] = { text = "literal_text", value = tostring(offer.mildness) }
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.juice_stand_launch(node, run)
  requireForeground(run, "juice_stand_launch")
  requireService(run, "kurtBoxHost")
  local juiceIndex = semanticsFor(run).evaluateValue(node.juiceIndex, run)
  return blockOnTask(run, "juice_stand", { juiceIndex = juiceIndex }, node.used)
end
function HANDLERS.pc_open(node, run)
  requireForeground(run, "pc_open")
  requireService(run, "pcApplications")
  local mode = nil
  if node.mode ~= nil then
    mode = semanticsFor(run).evaluateValue(node.mode, run)
  end
  return blockOnTask(run, "pc_application", { kind = "application", app = node.app, mode = mode })
end
function HANDLERS.voltorb_flip(node, run)
  requireForeground(run, "voltorb_flip")
  requireService(run, "voltorbFlip")
  return blockOnTask(run, "voltorb_flip", { machine = node.machine, city = node.city }, nil)
end
function HANDLERS.cameron_photo(node, run)
  requireForeground(run, "cameron_photo")
  requireService(run, "photoCapture")
  return blockOnTask(run, "cameron_photo", { photoId = node.photoId }, nil)
end
function HANDLERS.pc_count(node, run)
  local count = requireService(run, "pcTerminal"):count(node.kind)
  semanticsFor(run).writeRef(node.result, count, run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.pc_capsules(_, run)
  requireForeground(run, "pc_capsules")
  requireService(run, "pcTerminal"):openCapsules()
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.pc_terminal_effect(node, run)
  requireForeground(run, "pc_terminal_effect")
  local terminal = assert(requireService(run, "pcTerminal"))
  if node.action == "wait" then
    return blockOnTask(run, "pc_application", { kind = "terminal_wait" })
  elseif node.action == "release" then
    terminal:releaseEffect()
  else
    terminal:effect(node.action, node.prop)
  end
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.pc_photo_full(node, run)
  local full = requireService(run, "pcTerminal"):photoAlbumFull()
  semanticsFor(run).writeRef(node.result, full and 1 or 0, run)
  return Runtime.OUTCOME_CONTINUE
end
-- The source statistic query reads its id as one byte and writes the
-- owner's clamped answer into the result reference in the same tick.
function HANDLERS.pokeathlon_stat(node, run)
  local statId = semanticsFor(run).evaluateValue(node.stat, run)
  if type(statId) ~= "number" or statId % 1 ~= 0 or statId < 0 then
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "pokeathlon statistic queries read a whole statistic id",
      { scriptId = run.instance.scriptId, op = "pokeathlon_stat" }
    )
  end
  local value = requireService(run, "pokeathlon"):stat(statId % 256)
  semanticsFor(run).writeRef(node.result, value, run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.pokeathlon_adjust_fan_count(node, run)
  local amount = semanticsFor(run).evaluateValue(node.amount, run)
  requireService(run, "pokeathlon"):adjustFanCount(amount, node.subtract)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.pc_hof_status(node, run)
  local status = requireService(run, "pcTerminal"):hallOfFameStatus()
  semanticsFor(run).writeRef(node.result, status, run)
  return Runtime.OUTCOME_CONTINUE
end
-- ScrCmd_GetHallOfFameEntryCount (550) reads the newest recorded number and
-- returns TRUE in the source, so it costs its one source tick before the
-- result lands. ScrCmd_OpenHallOfFameShowcase (164) launches the showcase and
-- waits for it, so the operation blocks on the existing PC application task.
function HANDLERS.give_ribbon(node, run)
  local slot = semanticsFor(run).evaluateValue(node.slot, run)
  requireService(run, "mons"):giveRibbon(slot, node.ribbonField, node.ribbonBit)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.pc_hof_count(node, run)
  local count = requireService(run, "pcTerminal"):hallOfFameCount()
  semanticsFor(run).writeRef(node.result, count, run)
  return Runtime.OUTCOME_YIELD_TICK
end
function HANDLERS.pc_hof_open(_, run)
  requireForeground(run, "pc_hof_open")
  requireService(run, "pcApplications")
  return blockOnTask(run, "pc_application", { kind = "application", app = "hallOfFame" })
end

-- The main chunk is at LuaJIT's 200-local limit; the foreground phone
-- lane lives in a block so its names never become more file-scoped
-- locals. Setup stages one evaluated request without blocking, run
-- consumes it and blocks, queries and updates resolve synchronously
-- through the injected companion service, and open enters an explicit
-- application mode. No handler names a concrete caller program, source
-- number, or renderer: game meaning stays in the injected service.
do
  local PHONE_DIRECTIONS = { incoming = true, outgoing = true }
  local PHONE_KINDS = { ordinary = true, rematch = true, predefined = true, incoming = true }

  local function phoneService(run)
    local host = requireService(run, "pokegearApplications")
    assert(host ~= nil, "companion service is available after the missing-service error")
    return host
  end

  -- Shared source-operand evaluators for the extended companion lane.
  -- One table (not one local per helper) because the main chunk sits at
  -- LuaJIT's local budget: contacts resolve catalogued keys untouched and
  -- source phonebook numbers through the compiled index, while the
  -- staged direction/kind codes map only their observed source values.
  -- Anything else fails loudly instead of staging a plausible request.
  local GearEval = {
    directionCodes = { [2] = "incoming" },
    kindCodes = { [0] = "ordinary" },
  }

  -- One evaluated source integer operand inside its native width: the
  -- staged call markers are an unsigned byte and a phone-script number.
  ---@param node table<string, unknown>
  ---@param run table<string, unknown>
  ---@param name string
  ---@param op string
  ---@param limit integer inclusive
  ---@return integer
  function GearEval.evalSourceCode(node, run, name, op, limit)
    local value = semanticsFor(run).evaluateValue(node[name], run)
    if type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value > limit then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "phone setup names a source " .. name .. " inside its native width",
        { scriptId = run.instance.scriptId, op = op, field = name, value = value }
      )
    end
    return value --[[@as integer]]
  end

  -- The field's phone call manager (source GearPhoneRingManager): it holds
  -- the one pending caller request a script setup writes and the launch
  -- consumes.
  ---@param run table<string, unknown>
  ---@return table<string, unknown>
  function GearEval.calls(run)
    local calls = requireService(run, "phoneCalls")
    assert(calls ~= nil, "phone call manager is available after the missing-service error")
    return calls
  end

  ---@param value unknown
  ---@param run table<string, unknown>
  ---@param op string
  ---@return string the semantic contact key
  function GearEval.resolveContactKey(value, run, op)
    if type(value) == "string" then
      if value == "" then
        Errors.raise(
          ScriptErrors.SCRIPT_INVALID_REFERENCE,
          "phone contact must name a semantic key",
          { scriptId = run.instance.scriptId, op = op }
        )
      end
      return value
    end
    if type(value) == "number" and value % 1 == 0 and value >= 0 then
      local index = requireService(run, "phoneContactIndex")
      local byId = (index --[[@as table<string, unknown>]]).byId
      assert(type(byId) == "table", "contact resolution reads the compiled contact index")
      local key = (byId --[[@as table<integer, string>]])[value]
      if type(key) ~= "string" then
        Errors.raise(
          ScriptErrors.SCRIPT_INVALID_REFERENCE,
          "phone contact number names no catalogued contact",
          { scriptId = run.instance.scriptId, op = op, contact = value }
        )
      end
      return key --[[@as string]]
    end
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "phone contact must name a semantic key or number",
      { scriptId = run.instance.scriptId, op = op }
    )
    return ""
  end

  ---@param node table<string, unknown>
  ---@param run table<string, unknown>
  ---@param name string
  ---@param op string
  ---@return string the semantic contact key
  function GearEval.evalContact(node, run, name, op)
    return GearEval.resolveContactKey(semanticsFor(run).evaluateValue(node[name], run), run, op)
  end

  ---@param node table<string, unknown>
  ---@param run table<string, unknown>
  ---@param name string
  ---@param op string
  ---@return string the semantic direction
  function GearEval.evalDirection(node, run, name, op)
    local value = semanticsFor(run).evaluateValue(node[name], run)
    if type(value) == "string" then
      if PHONE_DIRECTIONS[value] ~= true then
        Errors.raise(
          ScriptErrors.SCRIPT_INVALID_REFERENCE,
          "phone setup names an incoming or outgoing direction",
          { scriptId = run.instance.scriptId, op = op, direction = value }
        )
      end
      return value
    end
    if type(value) == "number" then
      local direction = GearEval.directionCodes[value]
      if direction == nil then
        Errors.raise(
          ScriptErrors.SCRIPT_INVALID_REFERENCE,
          "phone setup names a known source direction code",
          { scriptId = run.instance.scriptId, op = op, direction = value }
        )
      end
      return direction --[[@as string]]
    end
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "phone setup names an incoming or outgoing direction",
      { scriptId = run.instance.scriptId, op = op }
    )
    return ""
  end

  ---@param node table<string, unknown>
  ---@param run table<string, unknown>
  ---@param name string
  ---@param op string
  ---@return string the semantic call kind
  function GearEval.evalKind(node, run, name, op)
    local value = semanticsFor(run).evaluateValue(node[name], run)
    if type(value) == "string" then
      if PHONE_KINDS[value] ~= true then
        Errors.raise(
          ScriptErrors.SCRIPT_INVALID_REFERENCE,
          "phone setup names a known source call kind",
          { scriptId = run.instance.scriptId, op = op, kind = value }
        )
      end
      return value
    end
    if type(value) == "number" then
      local kind = GearEval.kindCodes[value]
      if kind == nil then
        Errors.raise(
          ScriptErrors.SCRIPT_INVALID_REFERENCE,
          "phone setup names a known source call kind code",
          { scriptId = run.instance.scriptId, op = op, kind = value }
        )
      end
      return kind --[[@as string]]
    end
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "phone setup names a known source call kind",
      { scriptId = run.instance.scriptId, op = op }
    )
    return ""
  end

  local function handlePhoneSetCall(node, run)
    requireForeground(run, "phone_set_call")
    local calls = GearEval.calls(run)
    local contact = GearEval.evalContact(node, run, "contact", "phone_set_call")
    local scriptedCall = GearEval.evalSourceCode(node, run, "scriptedCall", "phone_set_call", 0xFF)
    local callScriptID = GearEval.evalSourceCode(node, run, "callScriptID", "phone_set_call", 0xFFFF)
    -- The source setup stores the caller parameters on the ring manager,
    -- which the launch reads back as an incoming call whose selector sees
    -- the scripted marker and predefined script identity. Staging keeps
    -- those source facts intact instead of collapsing them into a
    -- direction and kind.
    calls:stageCall({ contact = contact, isScriptedCall = scriptedCall, callScriptID = callScriptID })
    return Runtime.OUTCOME_CONTINUE
  end

  local function handlePhoneRunCall(_, run)
    requireForeground(run, "phone_run_call")
    local calls = GearEval.calls(run)
    local pending = calls:takePendingCall()
    if pending == nil then
      Errors.raise(
        ScriptErrors.FEATURE_UNAVAILABLE,
        "phone run has no pending call request",
        { scriptId = run.instance.scriptId, op = "phone_run_call" }
      )
    end
    assert(type(pending) == "table", "pending phone requests stay records")
    local manager = pending --[[@as table<string, unknown>]]
    local scriptId = run.instance.scriptId
    assert(type(scriptId) == "string", "phone runs carry their script context")
    -- Every launch is an incoming call, and the conversation selector reads
    -- the source scripted marker and predefined script identity.
    local request = {
      id = "phone:" .. tostring(run.instance.instanceId) .. ":" .. tostring(run.tick),
      contact = manager.contactKey,
      direction = "incoming",
      kind = "incoming",
      isScriptedCall = manager.isScriptedCall,
      callScriptID = manager.callScriptID,
    }
    return blockOnTask(run, "pokegear_application", {
      kind = "call",
      request = request,
      parentOwner = "script:" .. tostring(scriptId),
    })
  end

  local function handlePokegearQuery(node, run)
    local host = phoneService(run)
    local semantics = semanticsFor(run)
    local answer = nil
    if node.kind == "rematch_trainer" then
      local contact = GearEval.evalContact(node, run, "contact", "pokegear_query")
      local status = host:queryRematch(contact)
      answer = status.trainerId
      assert(
        type(answer) == "number" and answer % 1 == 0 and answer >= 0,
        "rematch queries answer a native trainer identity"
      )
    elseif node.kind == "contact_registered" then
      local contact = GearEval.evalContact(node, run, "contact", "pokegear_query")
      answer = host:isContactRegistered(contact) and 1 or 0
    else
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "companion query names a known query kind",
        { scriptId = run.instance.scriptId, op = "pokegear_query" }
      )
    end
    semantics.writeRef(node.result, answer, run)
    return Runtime.OUTCOME_CONTINUE
  end

  local function handlePokegearUpdate(node, run)
    requireForeground(run, "pokegear_update")
    local host = phoneService(run)
    if node.kind == "register_contact" then
      host:registerContact(GearEval.evalContact(node, run, "contact", "pokegear_update"))
    elseif node.kind == "clear_rematch_seeking" then
      host:clearRematchSeeking(GearEval.evalContact(node, run, "contact", "pokegear_update"))
    else
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "companion update names a known update kind",
        { scriptId = run.instance.scriptId, op = "pokegear_update" }
      )
    end
    return Runtime.OUTCOME_CONTINUE
  end

  function GearEval.handlePokegearOpen(node, run)
    requireForeground(run, "pokegear_open")
    phoneService(run)
    local scriptId = run.instance.scriptId
    if node.mode == "call" then
      local contact = GearEval.evalContact(node, run, "contact", "pokegear_open")
      local direction = GearEval.evalDirection(node, run, "direction", "pokegear_open")
      local kind = GearEval.evalKind(node, run, "kind", "pokegear_open")
      local request = {
        id = "phone:" .. tostring(run.instance.instanceId) .. ":" .. tostring(run.tick),
        contact = contact,
        direction = direction,
        kind = kind,
      }
      for _, name in ipairs({ "isScriptedCall", "scriptedCall", "callScriptID", "scriptId" }) do
        if node[name] ~= nil then
          local value = semanticsFor(run).evaluateValue(node[name], run)
          if type(value) ~= "number" or value % 1 ~= 0 then
            Errors.raise(
              ScriptErrors.SCRIPT_INVALID_REFERENCE,
              "scripted call fields carry integer values when present",
              { scriptId = scriptId, op = "pokegear_open", field = name, value = value }
            )
          end
          if name == "isScriptedCall" or name == "scriptedCall" then
            request.isScriptedCall = value
          else
            request.callScriptID = value
          end
        end
      end
      return blockOnTask(run, "pokegear_application", {
        kind = "call",
        request = request,
        parentOwner = "script:" .. tostring(scriptId),
      })
    end
    if node.mode ~= "townMap" and node.mode ~= "fly" then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "pokegear_open names a known companion mode",
        { scriptId = scriptId, op = "pokegear_open", mode = node.mode }
      )
    end
    return blockOnTask(run, "pokegear_application", {
      kind = node.mode,
      parentOwner = "script:" .. tostring(scriptId),
    })
  end

  -- Resolves one trigger operand to its durable key: preformed slot keys
  -- pass through and source slot numbers fold to the same canon. A table
  -- field (not a second local) for the same local-budget reason as above.
  ---@param node table<string, unknown>
  ---@param run table<string, unknown>
  ---@return string the durable trigger key
  function GearEval.evalTrigger(node, run)
    local value = semanticsFor(run).evaluateValue(node.trigger, run)
    if type(value) == "string" then
      if value == "" then
        Errors.raise(
          ScriptErrors.SCRIPT_INVALID_REFERENCE,
          "phone trigger must name a trigger key",
          { scriptId = run.instance.scriptId, op = "pokegear_set_trigger" }
        )
      end
      return value
    end
    if type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 255 then
      return string.format("gear.trigger.%d", value)
    end
    Errors.raise(
      ScriptErrors.SCRIPT_INVALID_REFERENCE,
      "phone trigger must name a key or source slot",
      { scriptId = run.instance.scriptId, op = "pokegear_set_trigger", trigger = value }
    )
    return ""
  end

  -- The remaining companion operations register named handlers on the
  -- shared evaluator table: the main chunk sits at LuaJIT's local
  -- budget, so no new file-scoped or block-scoped names are introduced
  -- here.
  ---@param run table<string, unknown>
  ---@return table<string, unknown> the durable companion state
  function GearEval.gearState(run)
    local state = requireService(run, "pokegearState")
    assert(state ~= nil, "companion service is available after the missing-service error")
    return state
  end
  HANDLERS.phone_set_call = handlePhoneSetCall
  HANDLERS.phone_run_call = handlePhoneRunCall
  HANDLERS.pokegear_query = handlePokegearQuery
  HANDLERS.pokegear_update = handlePokegearUpdate
  HANDLERS.pokegear_open = GearEval.handlePokegearOpen
  function GearEval.handlePokegearRegisterCard(node, run)
    requireForeground(run, "pokegear_register_card")
    local state = GearEval.gearState(run)
    assert(type(state.registerCard) == "function", "card registration commits through the companion state")
    state:registerCard(node.card)
    return Runtime.OUTCOME_CONTINUE
  end
  -- The source ScrCmd_SetPhoneCallTrigger always sets its flag: its second
  -- byte is the ring-manager ringSoon hurry, while clearing is the separate
  -- unset row. A set with ringSoon hurries the transient incoming-call clock
  -- through the phoneTriggerSoon service; a set without it only stages the
  -- durable flag, and a clear never hurries.
  function GearEval.handlePokegearSetTrigger(node, run)
    requireForeground(run, "pokegear_set_trigger")
    local state = GearEval.gearState(run)
    assert(type(state.setTrigger) == "function", "trigger switches commit through the companion state")
    local key = GearEval.evalTrigger(node, run)
    if node.active ~= true then
      state:setTrigger(key, false)
      return Runtime.OUTCOME_CONTINUE
    end
    state:setTrigger(key, true)
    if node.ringSoon == true then
      local hurry = requireService(run, "phoneTriggerSoon")
      assert(type(hurry) == "function", "trigger hurries commit through the phone line")
      hurry(key)
    end
    return Runtime.OUTCOME_CONTINUE
  end
  function GearEval.handlePhoneResolveContact(node, run)
    local trainer = semanticsFor(run).evaluateValue(node.trainer, run)
    if type(trainer) ~= "number" or trainer % 1 ~= 0 or trainer < 0 then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "phonebook resolution reads a trainer number",
        { scriptId = run.instance.scriptId, op = "phone_resolve_contact", trainer = trainer }
      )
    end
    local index = requireService(run, "phoneContactIndex")
    local byTrainer = (index --[[@as table<string, unknown>]]).byTrainer
    assert(type(byTrainer) == "table", "contact resolution reads the compiled trainer index")
    local contact = (byTrainer --[[@as table<integer, integer>]])[trainer]
    if contact == nil then
      -- The source none sentinel: scripts guard the resolved entry
      -- against this value before use.
      contact = 255
    end
    semanticsFor(run).writeRef(node.result, contact, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function GearEval.handlePhoneContactMessage(node, run)
    local contact = GearEval.evalContact(node, run, "contact", "phone_contact_message")
    local kind = semanticsFor(run).evaluateValue(node.kind, run)
    if type(kind) ~= "number" or kind % 1 ~= 0 or kind < 0 or kind > 4 then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "contact messages name a source message kind",
        { scriptId = run.instance.scriptId, op = "phone_contact_message", kind = kind }
      )
    end
    local contacts = requireService(run, "phoneContacts")
    assert(contacts ~= nil, "companion service is available after the missing-service error")
    local bank, entry = contacts:messageIds(contact, kind)
    semanticsFor(run).writeRef(node.bank, bank, run)
    semanticsFor(run).writeRef(node.entry, entry, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function GearEval.handlePhoneContactGift(node, run)
    local gifts = requireService(run, "phoneContacts")
    assert(gifts ~= nil, "companion service is available after the missing-service error")
    if node.kind ~= "berry" and node.kind ~= "item" then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "contact gifts name a known gift kind",
        { scriptId = run.instance.scriptId, op = "phone_contact_gift" }
      )
    end
    -- The source reads the caller entry the phonebook load left behind. Its
    -- none sentinel names the empty entry, which holds no gift of either kind.
    local loaded = semanticsFor(run).evaluateValue(node.contact, run)
    local answer = 0
    if not (type(loaded) == "number" and loaded == 255) then
      local contact = GearEval.resolveContactKey(loaded, run, "phone_contact_gift")
      answer = node.kind == "berry" and gifts:berry(contact) or gifts:giftItem(contact)
    end
    semanticsFor(run).writeRef(node.result, answer, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function GearEval.handleRadioMusicQuery(node, run)
    local radio = requireService(run, "radioMusic")
    assert(radio ~= nil, "companion service is available after the missing-service error")
    local playing = radio:musicIs(node.effect)
    if playing == nil then
      Errors.raise(
        ScriptErrors.FEATURE_UNAVAILABLE,
        "radio music queries need the audio latch",
        { scriptId = run.instance.scriptId, op = "radio_music_query", effect = node.effect }
      )
    end
    semanticsFor(run).writeRef(node.result, playing == true and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function GearEval.handleMomGiftCheck(node, run)
    local gifts = requireService(run, "phoneContacts")
    assert(gifts ~= nil, "companion service is available after the missing-service error")
    semanticsFor(run).writeRef(node.result, gifts:momGift(), run)
    return Runtime.OUTCOME_CONTINUE
  end
  -- The Mystery Gift queue check answers through the source FALSE convention:
  -- this product runs no distribution system, so no gift can be queued and
  -- there is no gift data to consult.
  function GearEval.handleMysteryGiftHasGift(node, run)
    semanticsFor(run).writeRef(node.result, 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function GearEval.handleMomGiftHead(node, run)
    local gifts = requireService(run, "phoneContacts")
    assert(gifts ~= nil, "companion service is available after the missing-service error")
    local nativeItemId, quantity = gifts:peekMom()
    semanticsFor(run).writeRef(node.item, nativeItemId, run)
    semanticsFor(run).writeRef(node.quantity, quantity, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function GearEval.handleMomGiftTake(_, run)
    local gifts = requireService(run, "phoneContacts")
    assert(gifts ~= nil, "companion service is available after the missing-service error")
    gifts:takeMomAfterGive()
    return Runtime.OUTCOME_CONTINUE
  end
  function GearEval.handleBuenaPassword(node, run)
    local password = semanticsFor(run).evaluateValue(node.password, run)
    if type(password) ~= "number" or password % 1 ~= 0 or password < 0 then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "broadcast passwords read the numeric password variable",
        { scriptId = run.instance.scriptId, op = "buena_password" }
      )
    end
    -- The thirty daily passwords form ten consecutive triples; the
    -- winning word is the announced password entry, so the first shown
    -- word backs off by the winning offset inside its triple.
    local index = password % 30
    local correct = index % 3
    local firstWord = 40 + index - correct
    semanticsFor(run).writeRef(node.firstWord, firstWord, run)
    semanticsFor(run).writeRef(node.correct, correct, run)
    return Runtime.OUTCOME_CONTINUE
  end
  HANDLERS.pokegear_register_card = GearEval.handlePokegearRegisterCard
  -- The source setter reads one byte and ignores levels at or above
  -- three; valid tiers commit through the durable companion state.
  function GearEval.handlePokegearSetMapUnlockLevel(node, run)
    requireForeground(run, "pokegear_set_map_unlock_level")
    local level = semanticsFor(run).evaluateValue(node.level, run)
    if type(level) ~= "number" or level % 1 ~= 0 or level < 0 or level > 255 then
      Errors.raise(
        ScriptErrors.SCRIPT_INVALID_REFERENCE,
        "map unlock levels carry a source byte",
        { scriptId = run.instance.scriptId, op = "pokegear_set_map_unlock_level", level = level }
      )
    end
    if level < 3 then
      local state = GearEval.gearState(run)
      assert(type(state.setPreference) == "function", "map unlock tiers commit through the companion state")
      state:setPreference("mapUnlockLevel", level)
    end
    return Runtime.OUTCOME_CONTINUE
  end
  HANDLERS.pokegear_set_map_unlock_level = GearEval.handlePokegearSetMapUnlockLevel
  HANDLERS.pokegear_set_trigger = GearEval.handlePokegearSetTrigger
  HANDLERS.phone_resolve_contact = GearEval.handlePhoneResolveContact
  HANDLERS.phone_contact_message = GearEval.handlePhoneContactMessage
  HANDLERS.phone_contact_gift = GearEval.handlePhoneContactGift
  HANDLERS.radio_music_query = GearEval.handleRadioMusicQuery
  HANDLERS.mom_gift_check = GearEval.handleMomGiftCheck
  HANDLERS.mystery_gift_has_gift = GearEval.handleMysteryGiftHasGift
  HANDLERS.mom_gift_head = GearEval.handleMomGiftHead
  HANDLERS.mom_gift_take = GearEval.handleMomGiftTake
  HANDLERS.buena_password = GearEval.handleBuenaPassword
end

---@class RuntimeOverworld
---@field phase fun(self: RuntimeOverworld): string
---@field requestRestore fun(self: RuntimeOverworld)

function HANDLERS.restore_overworld(_, run)
  requireForeground(run, "restore_overworld")
  -- ScrCmd_RestoreOverworld closes the source application's return
  -- boundary. Retail scripts issue it unconditionally after sequences
  -- that hid the overworld (such as Elm's healing 436/150 pair) as well
  -- as on paths that never hid it, so the restore is synchronous and
  -- best-effort: an absent overworld is asked to restore on the next
  -- field tick while a present one is left untouched.
  local overworld = requireService(run, "overworld") --[[@as RuntimeOverworld]]
  if overworld:phase() == "absent" then
    overworld:requestRestore()
  end
  -- Recreating the field also recreates its bottom screen from the
  -- saved app (ScrCmd_SetSavedBottomScreenApp): compositions that own
  -- an auxiliary UI return it to the saved target here. The restore
  -- itself stays best-effort and synchronous, so applying the target
  -- only requests the visibility transition.
  local auxiliary = run.services.auxiliaryUi
  if type(auxiliary) == "table" and type(auxiliary.applySavedVisibility) == "function" then
    auxiliary:applySavedVisibility()
  end
  return Runtime.OUTCOME_CONTINUE
end
HANDLERS["if"] = handleIf
HANDLERS.switch = handleSwitch
HANDLERS["goto"] = handleGoto
HANDLERS.goto_if = handleGotoIf
HANDLERS.compare = handleCompare
HANDLERS.goto_compared = handleGotoCompared
HANDLERS.call_compared = handleCallCompared
HANDLERS.call = handleCall
HANDLERS.goto_script = handleGotoScript
HANDLERS["return"] = handleReturn
HANDLERS.next = handleNext
HANDLERS.signal_caller = handleSignalCaller
HANDLERS.call_common = handleCallCommon
HANDLERS.set_flag = handleSetFlag
HANDLERS.clear_flag = handleClearFlag
HANDLERS.change_weather = handleChangeWeather
HANDLERS.set_var = handleSetVar
HANDLERS.copy_var = handleCopyVar
-- Retail ScrCmd_GetStdMsgNaix (opcode 438): the destination variable
-- receives the msgdata bank for the std index, or zero when the index falls
-- outside the retail table. Source authority: pokeheartgold
-- src/field/scrcmd_message.c gScriptStdMsgBanks (day-of-week siblings, field
-- moves, Cameron the photographer, pokemart and various shops). The
-- companion MsgBoxExtern reads the destination variable back as its message
-- bank. Declared inline: this chunk is at LuaJIT's 200-local budget, so
-- the handler declares no main-chunk local.
function HANDLERS.get_std_message(node, run)
  local semantics = semanticsFor(run)
  if type(semantics.stdMessageBank) ~= "function" then
    Errors.raise(
      ScriptErrors.SCRIPT_SERVICE_MISSING,
      "standard message semantics are unavailable",
      { scriptId = run.instance.scriptId }
    )
  end
  local index = semantics.evaluateValue(node.index, run)
  local bank = semantics.stdMessageBank(index)
  run.services.world:setVar(semantics.resolveIdOperand(node.result, run), bank)
  return Runtime.OUTCOME_CONTINUE
end
HANDLERS.add_var = handleAddVar
HANDLERS.sub_var = handleSubVar
HANDLERS.set_local = handleSetLocal
HANDLERS.copy_local = handleCopyLocal
HANDLERS.add_local = handleAddLocal
HANDLERS.sub_local = handleSubLocal
HANDLERS.buffer_text = handleBufferText
-- ScrCmd_Capitalize: the buffered text keeps resolving lazily; the wrapper
-- upper-cases the first character of what it resolves to.
function HANDLERS.buffer_capitalize(node, run)
  run.instance.textArgs[node.slot] = { text = "capitalized", source = run.instance.textArgs[node.slot] }
  return Runtime.OUTCOME_CONTINUE
end
HANDLERS.give_mon = handleGiveMon
HANDLERS.choose_starter = handleChooseStarter
HANDLERS.return_loan_mon = handleReturnLoanMon
HANDLERS.set_mon_move = handleSetMonMove
HANDLERS.mon_has_move = handleMonHasMove
HANDLERS.party_slot_with_move = handlePartySlotWithMove
HANDLERS.count_mon_moves = handleCountMonMoves
HANDLERS.mon_forget_move = handleMonForgetMove
HANDLERS.mon_get_move = handleMonGetMove
HANDLERS.party_count = handlePartyCount
HANDLERS.party_count_not_egg = handlePartyCountNotEgg
HANDLERS.party_count_egg = handlePartyCountEgg
HANDLERS.count_alive_mons = handleCountAliveMons
HANDLERS.party_count_at_or_below_level = handlePartyCountAtOrBelowLevel
HANDLERS.count_species = handleCountSpecies
HANDLERS.party_slot_with_species = handlePartySlotWithSpecies
-- ScrCmd_PlayerHasSpecies (src/scrcmd_party.c): the party holds a non-egg member
-- of the named native species. Declared inline: this chunk is at LuaJIT's
-- 200-local budget, so the handler adds no main-chunk local.
function HANDLERS.player_has_species(node, run)
  local species = evalField(node, run, "species")
  writeMonsBool(node, run, monsFor(run):scriptPlayerHasSpecies(species))
  return Runtime.OUTCOME_CONTINUE
end
HANDLERS.party_slot_with_nature = handlePartySlotWithNature
HANDLERS.party_slot_with_fateful_encounter = handlePartySlotWithFatefulEncounter
HANDLERS.party_mon_species = handlePartyMonSpecies
HANDLERS.party_mon_types = handlePartyMonTypes
HANDLERS.party_mon_level = handlePartyMonLevel
HANDLERS.party_mon_is_mine = handlePartyMonIsMine
HANDLERS.party_mon_nature = handlePartyMonNature
HANDLERS.party_mon_friendship = handlePartyMonFriendship
HANDLERS.mon_add_friendship = handleMonAddFriendship
HANDLERS.mon_sub_friendship = handleMonSubFriendship
HANDLERS.party_mon_gender = handlePartyMonGender
HANDLERS.party_mon_contest_value = handlePartyMonContestValue
HANDLERS.mon_add_contest_value = handleMonAddContestValue
HANDLERS.party_mon_form = handlePartyMonForm
HANDLERS.set_mon_form = handleSetMonForm
HANDLERS.party_mon_ribbon_count = handlePartyMonRibbonCount
HANDLERS.party_ribbon_count = handlePartyRibbonCount
HANDLERS.party_has_pokerus = handlePartyHasPokerus
HANDLERS.party_has_held_item = handlePartyHasHeldItem
HANDLERS.party_lead = handlePartyLead
HANDLERS.party_lead_alive = handlePartyLeadAlive
-- ScrCmd_FirstAliveMonHasType: either native type of the first alive mon.
function HANDLERS.party_lead_has_type(node, run)
  local slot = assert(monsFor(run):leadAliveSlot(), "the first-alive type query requires an alive party mon")
  local type1, type2 = monsFor(run):monTypes(slot)
  writeMonsBool(node, run, type1 == node.type or type2 == node.type)
  return Runtime.OUTCOME_CONTINUE
end
HANDLERS.party_legal_check = handlePartyLegalCheck
HANDLERS.check_kyogre_groudon = handleCheckKyogreGroudon
HANDLERS.check_badge = handleCheckBadge
HANDLERS.award_badge = handleAwardBadge
HANDLERS.count_badges = handleCountBadges
HANDLERS.award_running_shoes = handleAwardRunningShoes
HANDLERS.check_running_shoes = handleCheckRunningShoes
HANDLERS.heal_party = handleHealParty
function HANDLERS.pokemon_center_heal(node, run)
  return blockOnTask(run, "pokemon_center_heal", { count = evalField(node, run, "count") })
end
-- Fashion Case inventory and gift operations: operands evaluate before the
-- injected Fashion Case owner applies its source caps and receipt order;
-- boolean queries write 1 or 0 and every operation continues in the same tick.
-- The main chunk sits at LuaJIT's 200-local budget, so these handlers are
-- declared directly on HANDLERS without main-chunk locals.
---@class ScriptFashionCaseService
---@field giveAccessory fun(self: ScriptFashionCaseService, accessory: integer, quantity: integer)
---@field canGiveAccessory fun(self: ScriptFashionCaseService, accessory: integer, quantity: integer): boolean
---@field hasAccessoryCount fun(self: ScriptFashionCaseService, accessory: integer, quantity: integer): boolean
---@field giveContestBackground fun(self: ScriptFashionCaseService, background: integer)
---@field hasWallpaper fun(self: ScriptFashionCaseService, background: integer): boolean
---@field takeAccessory fun(self: ScriptFashionCaseService, accessory: integer, quantity: integer)
---@field getRandomGivableAccessory fun(self: ScriptFashionCaseService, rng: table<string, unknown>): integer
---@field giftAccessoriesFull fun(self: ScriptFashionCaseService): boolean
---@field getRandomGiftAccessory fun(self: ScriptFashionCaseService, rng: table<string, unknown>): integer
---@field hasAllBackdrops fun(self: ScriptFashionCaseService): boolean
---@field getRandomMissingBackdrop fun(self: ScriptFashionCaseService, rng: table<string, unknown>): integer

function HANDLERS.give_accessory(node, run)
  local fashion = requireService(run, "fashionCase") --[[@as ScriptFashionCaseService]]
  fashion:giveAccessory(evalField(node, run, "accessory"), evalField(node, run, "quantity"))
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.can_give_accessory(node, run)
  local fashion = requireService(run, "fashionCase") --[[@as ScriptFashionCaseService]]
  local allowed = fashion:canGiveAccessory(evalField(node, run, "accessory"), evalField(node, run, "quantity"))
  semanticsFor(run).writeRef(node.result, allowed and 1 or 0, run)
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.has_accessory_count(node, run)
  local fashion = requireService(run, "fashionCase") --[[@as ScriptFashionCaseService]]
  local has = fashion:hasAccessoryCount(evalField(node, run, "accessory"), evalField(node, run, "quantity"))
  semanticsFor(run).writeRef(node.result, has and 1 or 0, run)
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.give_contest_background(node, run)
  local fashion = requireService(run, "fashionCase") --[[@as ScriptFashionCaseService]]
  fashion:giveContestBackground(evalField(node, run, "background"))
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.has_wallpaper(node, run)
  local fashion = requireService(run, "fashionCase") --[[@as ScriptFashionCaseService]]
  local has = fashion:hasWallpaper(evalField(node, run, "background"))
  semanticsFor(run).writeRef(node.result, has and 1 or 0, run)
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.take_fashion_accessory(node, run)
  local fashion = requireService(run, "fashionCase") --[[@as ScriptFashionCaseService]]
  fashion:takeAccessory(evalField(node, run, "accessory"), evalField(node, run, "quantity"))
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.get_random_givable_accessory(node, run)
  local fashion = requireService(run, "fashionCase") --[[@as ScriptFashionCaseService]]
  local rng = assert(requireService(run, "world").rng, "script world requires its RNG")
  local accessory = fashion:getRandomGivableAccessory(
    rng --[[@as { nextInt: fun(self: table<string, unknown>, maxExclusive: integer): integer }]]
  )
  semanticsFor(run).writeRef(node.result, accessory, run)
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.check_gift_accessories_full(node, run)
  local fashion = requireService(run, "fashionCase") --[[@as ScriptFashionCaseService]]
  local full = fashion:giftAccessoriesFull()
  semanticsFor(run).writeRef(node.result, full and 1 or 0, run)
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.get_random_gift_accessory(node, run)
  local fashion = requireService(run, "fashionCase") --[[@as ScriptFashionCaseService]]
  local rng = assert(requireService(run, "world").rng, "script world requires its RNG")
  local accessory = fashion:getRandomGiftAccessory(
    rng --[[@as { nextInt: fun(self: table<string, unknown>, maxExclusive: integer): integer }]]
  )
  semanticsFor(run).writeRef(node.result, accessory, run)
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.check_has_all_backdrops(node, run)
  local fashion = requireService(run, "fashionCase") --[[@as ScriptFashionCaseService]]
  local all = fashion:hasAllBackdrops()
  semanticsFor(run).writeRef(node.result, all and 1 or 0, run)
  return Runtime.OUTCOME_CONTINUE
end

function HANDLERS.get_random_missing_backdrop(node, run)
  local fashion = requireService(run, "fashionCase") --[[@as ScriptFashionCaseService]]
  local rng = assert(requireService(run, "world").rng, "script world requires its RNG")
  local background = fashion:getRandomMissingBackdrop(
    rng --[[@as { nextInt: fun(self: table<string, unknown>, maxExclusive: integer): integer }]]
  )
  semanticsFor(run).writeRef(node.result, background, run)
  return Runtime.OUTCOME_CONTINUE
end
HANDLERS.bag_add_item = handleBagAddItem
HANDLERS.bag_take_item = handleBagTakeItem
HANDLERS.bag_has_space = handleBagHasSpace
HANDLERS.bag_has_item = handleBagHasItem
HANDLERS.item_is_tmhm = handleItemIsTmhm
HANDLERS.item_get_pocket = handleItemGetPocket
HANDLERS.bag_get_quantity = handleBagGetQuantity
-- The Day Care family (opcodes 312/313/358/361/365/366/367/371/372/373/385/387/388/690/715):
-- each handler evaluates its ScriptGetVar operands, calls exactly one named
-- Day Care operation, writes the buffered display text the following message
-- reads, and publishes its source output in the same tick. The main chunk is
-- at LuaJIT's 200-local budget, so these handlers live in a block and close
-- over the two helpers below.
do
  local function daycareFor(run)
    return requireService(run, "daycare")
  end
  -- Buffered display text is resolved in the command's own tick and stored as
  -- a literal, because the message that reads it follows later and must never
  -- observe a changed Day Care.
  local function writeCareBuffer(run, slot, text)
    if type(slot) ~= "number" or text == nil then
      return
    end
    run.instance.textArgs[slot] = { text = "literal_text", value = text }
  end
  function HANDLERS.daycare_mon_nicknames(_, run)
    for slot, text in pairs(daycareFor(run):storedNicknames()) do
      writeCareBuffer(run, slot, text)
    end
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.daycare_state(node, run)
    semanticsFor(run).writeRef(node.result, daycareFor(run):state(), run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.count_alive_mons_and_pc(node, run)
    local mons = monsFor(run)
    semanticsFor(run).writeRef(node.result, mons:countAliveMons() + mons:storedMonCount(), run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.daycare_retrieve_mon(node, run)
    local withdrawn = daycareFor(run):withdraw(evalField(node, run, "slot"))
    writeCareBuffer(run, 0, withdrawn.nickname)
    semanticsFor(run).writeRef(node.result, withdrawn.species, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.daycare_withdraw_cost(node, run)
    local cost = daycareFor(run):withdrawCost(evalField(node, run, "slot"))
    writeCareBuffer(run, 0, cost.nickname)
    writeCareBuffer(run, 1, cost.bufferedPrice)
    semanticsFor(run).writeRef(node.result, cost.price, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.daycare_growth(node, run)
    local growth = daycareFor(run):growth(evalField(node, run, "slot"))
    writeCareBuffer(run, 0, growth.nickname)
    writeCareBuffer(run, 1, growth.bufferedGrowth)
    semanticsFor(run).writeRef(node.result, growth.growth, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.daycare_tail_mon(node, run)
    local tail = daycareFor(run):tailMon()
    writeCareBuffer(run, 0, tail.nickname)
    semanticsFor(run).writeRef(node.result, tail.species, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.daycare_deposit(node, run)
    daycareFor(run):deposit(evalField(node, run, "slot"))
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.daycare_mon_stats(node, run)
    local stats = daycareFor(run):monStats(evalField(node, run, "slot"))
    if stats ~= nil then
      writeCareBuffer(run, evalField(node, run, "nicknameBuffer"), stats.nickname)
      writeCareBuffer(run, evalField(node, run, "levelBuffer"), stats.level)
      writeCareBuffer(run, evalField(node, run, "genderBuffer"), stats.gender)
    end
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.daycare_sanitize_mon(node, run)
    local result = daycareFor(run):sanitizeMon(evalField(node, run, "slot"))
    semanticsFor(run).writeRef(node.result, result, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.daycare_update_objects(_, run)
    daycareFor(run):updateYardObjects()
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.daycare_reset_egg(_, run)
    daycareFor(run):resetEgg()
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.daycare_give_egg(_, run)
    daycareFor(run):receiveEgg()
    return Runtime.OUTCOME_CONTINUE
  end
  -- The source hatch scene blocks the script until the care application, the
  -- hatch receipt, the optional nickname question and the field restore all
  -- finished; only then does the next source command run.
  function HANDLERS.egg_hatch_anim(_, run)
    requireForeground(run, "egg_hatch_anim")
    return blockOnTask(run, "egg_hatch", {})
  end
  function HANDLERS.give_togepi_egg(_, run)
    daycareFor(run):giveTogepiEgg()
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.mon_is_from_togepi_egg(node, run)
    local slot = evalField(node, run, "slot")
    local mon = requireService(run, "mons"):partyMon(slot)
    semanticsFor(run).writeRef(node.result, daycareFor(run):isTogepiGift(mon) and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.daycare_compatibility(node, run)
    semanticsFor(run).writeRef(node.result, daycareFor(run):compatibilityCategory(), run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.daycare_check_egg(node, run)
    semanticsFor(run).writeRef(node.result, daycareFor(run):hasEgg() and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
end
HANDLERS.party_select = handlePartySelect
HANDLERS.party_select_result = handlePartySelectResult
HANDLERS.place_starter_balls = handlePlaceStarterBalls
HANDLERS.lock_player = handleLockPlayer
HANDLERS.release_player = handleReleasePlayer
HANDLERS.lock_all = handleLockAll
HANDLERS.release_all = handleReleaseAll
HANDLERS.face_player = handleFacePlayer
HANDLERS.face = handleFace
HANDLERS.show_object = handleShowObject
HANDLERS.hide_object = handleHideObject
-- ScrCmd_ShowPokemonPicWindow (452): the field's own picture-window owner
-- draws the species picture, records the species as seen and returns without
-- a wait, so the script continues in the same source tick. ScrCmd_
-- ClosePokemonPicWindow (453) releases the open window and returns TRUE, so
-- the script resumes on the next source tick. ScrCmd_CreateRoamer (464)
-- materializes and activates the source roamer slot in the same tick. The main
-- chunk is at LuaJIT's local budget, so these handlers live in a block.
do
  local function handleMonPictureShow(node, run)
    local semantics = semanticsFor(run)
    local picture = requireService(run, "monPicture")
    picture:show({
      species = semantics.evaluateValue(node.species, run),
      gender = semantics.evaluateValue(node.gender, run),
    })
    -- The window lives exactly as long as the environment that opened it: the
    -- owner task holds it open and a cancelled scene takes it down.
    run.scheduler:createTask("mon_picture", {}, run.instance, run.tick, run.input)
    return Runtime.OUTCOME_CONTINUE
  end
  local function handleMonPictureClose(_, run)
    requireService(run, "monPicture"):close()
    return Runtime.OUTCOME_YIELD_TICK
  end
  local function handleCreateRoamer(node, run)
    requireService(run, "roamers"):create(node.slot)
    return Runtime.OUTCOME_CONTINUE
  end
  -- ScrCmd_CheckEventKey (546): the save's own event key is a script variable
  -- whose stored value must equal the key's source magic word; the answer
  -- lands in the caller's output variable in the same tick. ScrCmd_
  -- CheckGameClearFlag (305) and ScrCmd_SetGameClearFlag (306) read and set
  -- the game-clear flag they name, also in their own tick.
  local function handleCheckEventKey(node, run)
    local stored = requireService(run, "world"):getVar(node.variable)
    semanticsFor(run).writeRef(node.result, stored == node.magic and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  local function handleCheckGameClear(node, run)
    local flag = semanticsFor(run).resolveIdOperand(node.flag, run)
    local cleared = requireService(run, "world"):isFlagSet(flag)
    semanticsFor(run).writeRef(node.result, cleared and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  local function handleSetGameClear(node, run)
    requireService(run, "world"):setFlag(semanticsFor(run).resolveIdOperand(node.flag, run))
    return Runtime.OUTCOME_CONTINUE
  end
  HANDLERS.mon_picture_show = handleMonPictureShow
  HANDLERS.mon_picture_close = handleMonPictureClose
  HANDLERS.create_roamer = handleCreateRoamer
  HANDLERS.check_event_key = handleCheckEventKey
  HANDLERS.check_game_clear = handleCheckGameClear
  HANDLERS.set_game_clear = handleSetGameClear
end

-- The NPC exchange family: ScrCmd_LoadNPCTrade parks the trade identity on the
-- script instance, but only after the generated record resolved, so an unknown
-- identity faults where it was named. The three queries publish the parked
-- record's native identities in the same tick, ScrCmd_NPCTradeExec blocks the
-- script on the exchange application, and ScrCmd_NPCTradeEnd releases the
-- parked context. GiveLoanMon hands the loaned record out in the same tick and
-- CheckReturnLoanMon writes the source priority code. The main chunk is at
-- LuaJIT's local budget, so these handlers live in a block.
do
  local PARKED_TRADE_KEY = "__npc_trade"

  -- The script instance's own trade context: the parked identity or a typed
  -- fault, so a script that reads the record without loading it cannot resolve
  -- a plausible default.
  local function parkedTrade(run)
    local instance = assert(run.instance, "NPC trade commands run on a script instance")
    local tradeId = instance.locals[PARKED_TRADE_KEY]
    if type(tradeId) ~= "number" then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "the script holds no NPC trade context", {
        scriptId = instance.scriptId,
      })
    end
    return tradeId --[[@as integer]]
  end

  function HANDLERS.npc_trade_load(node, run)
    local tradeId = node.tradeId
    if type(tradeId) ~= "number" or tradeId % 1 ~= 0 then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "the NPC trade identity must be a byte", {
        scriptId = run.instance.scriptId,
        tradeId = tradeId,
      })
    end
    assert(run.instance.locals ~= nil, "the script instance carries locals")
    -- The generated record resolves before the context exists.
    requireService(run, "npcTrade"):tradeIdentity(tradeId)
    run.instance.locals[PARKED_TRADE_KEY] = tradeId
    return Runtime.OUTCOME_CONTINUE
  end

  function HANDLERS.npc_trade_offered_species(node, run)
    local identity = requireService(run, "npcTrade"):tradeIdentity(parkedTrade(run))
    local species = requireService(run, "mons"):catalog():species(identity.offeredSpecies)
    semanticsFor(run).writeRef(node.result, species.nativeId, run)
    return Runtime.OUTCOME_CONTINUE
  end

  function HANDLERS.npc_trade_requested_species(node, run)
    local identity = requireService(run, "npcTrade"):tradeIdentity(parkedTrade(run))
    local species = requireService(run, "mons"):catalog():species(identity.requestedSpecies)
    semanticsFor(run).writeRef(node.result, species.nativeId, run)
    return Runtime.OUTCOME_CONTINUE
  end

  function HANDLERS.npc_trade_unused_flag(node, run)
    local identity = requireService(run, "npcTrade"):tradeIdentity(parkedTrade(run))
    semanticsFor(run).writeRef(node.result, identity.unusedFlag, run)
    return Runtime.OUTCOME_CONTINUE
  end

  function HANDLERS.npc_trade_exec(node, run)
    requireForeground(run, "npc_trade_exec")
    local tradeId = parkedTrade(run)
    local slot = evalField(node, run, "slot")
    if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 or slot > 5 then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "the NPC exchange names a party position", {
        scriptId = run.instance.scriptId,
        slot = slot,
      })
    end
    return blockOnTask(run, "npc_trade", { tradeId = tradeId, slot = slot })
  end

  function HANDLERS.npc_trade_end(_, run)
    local tradeId = parkedTrade(run)
    assert(type(tradeId) == "number", "a parked NPC trade context resolved")
    run.instance.locals[PARKED_TRADE_KEY] = nil
    return Runtime.OUTCOME_CONTINUE
  end

  function HANDLERS.give_loan_mon(node, run)
    requireService(run, "npcTrade"):giveLoan({ tradeId = node.tradeId, level = node.level, mapId = node.mapId })
    return Runtime.OUTCOME_CONTINUE
  end

  function HANDLERS.check_return_loan_mon(node, run)
    local result = requireService(run, "npcTrade"):checkReturn(node.tradeId, evalField(node, run, "slot"))
    semanticsFor(run).writeRef(node.result, result, run)
    return Runtime.OUTCOME_CONTINUE
  end
end

-- The scripted Summary and move-reminder family. ScrCmd_PokemonSummaryScreen
-- and ScrCmd_OpenLearnForgetMove block the script on the native Summary
-- application; the paired result commands read the answer the blocking task
-- parked on the script instance exactly once, in the same tick. The reminder
-- application blocks the same way and answers 0 only after its own
-- publication, and ScrCmd_MonHasRelearnableMoves is a same-tick query. The main
-- chunk is at LuaJIT's local budget, so these handlers live in a block.
do
  local SUMMARY_KEY = "__summary_application"
  local RELEARNER_KEY = "__move_relearner"

  ---@param run table<string, unknown>
  ---@param key string
  ---@param what string
  ---@return table<string, unknown>
  local function parked(run, key, what)
    local instance = assert(run.instance, "the application commands run on a script instance")
    local value = instance.locals[key]
    if type(value) ~= "table" then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "the script holds no " .. what .. " answer", {
        scriptId = instance.scriptId,
      })
    end
    return value --[[@as table<string, unknown>]]
  end

  ---@param run table<string, unknown>
  ---@param value unknown
  ---@param what string
  ---@return integer
  local function partySlot(run, value, what)
    if type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value > 5 then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, what .. " names a party slot", {
        scriptId = run.instance and run.instance.scriptId,
        slot = value,
      })
    end
    return value
  end

  -- ScrCmd_PokemonSummaryScreen: byte page selector, party slot through
  -- ScriptGetVar, prospective move through ScriptGetVar. Page 0 opens the plain
  -- Summary; page 1 opens the learn/forget page, whose MOVE_NONE prospective
  -- move is the deletion picker.
  function HANDLERS.pokemon_summary_screen(node, run)
    requireForeground(run, "pokemon_summary_screen")
    requireService(run, "pokemonCare")
    local mode = node.mode
    local slot = partySlot(run, evalField(node, run, "slot"), "the script Summary")
    local moveToLearn = evalField(node, run, "moveToLearn")
    if type(moveToLearn) ~= "number" or moveToLearn % 1 ~= 0 then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "the script Summary names its prospective move", {
        scriptId = run.instance.scriptId,
        move = moveToLearn,
      })
    end
    local request = { slot = slot }
    if mode == 0 then
      if moveToLearn ~= 0 then
        Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "a plain Summary previews no move", {
          scriptId = run.instance.scriptId,
          move = moveToLearn,
        })
      end
      request.mode = "summary"
    elseif mode == 1 then
      if moveToLearn == 0 then
        request.mode = "delete_move"
      else
        request.mode = "move_picker"
        request.moveToLearn = requireService(run, "mons"):catalog():moveKeyByNativeId(moveToLearn)
      end
    else
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "the script Summary names its page", {
        scriptId = run.instance.scriptId,
        mode = mode,
      })
    end
    return blockOnTask(run, "summary_application", { request = request })
  end

  -- ScrCmd_GetMoveSelection: mode 1 answers the picker's move row (4 is the
  -- source cancellation row) and mode 0 the final party slot; the parked
  -- answer is consumed here.
  function HANDLERS.get_move_selection(node, run)
    local instance = assert(run.instance, "the application commands run on a script instance")
    local answer = parked(run, SUMMARY_KEY, "Summary application")
    instance.locals[SUMMARY_KEY] = nil
    local mode = node.mode
    local value
    if mode == 1 then
      value = answer.moveSlot
      if value == nil then
        Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "the Summary application answered no move row", {
          scriptId = instance.scriptId,
        })
      end
    elseif mode == 0 then
      value = answer.partySlot
    else
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "the move-selection read names its mode", {
        scriptId = instance.scriptId,
        mode = mode,
      })
    end
    semanticsFor(run).writeRef(node.result, value, run)
    return Runtime.OUTCOME_CONTINUE
  end

  -- ScrCmd_OpenLearnForgetMove: the deletion picker over one party slot.
  function HANDLERS.open_learn_forget_move(node, run)
    requireForeground(run, "open_learn_forget_move")
    requireService(run, "pokemonCare")
    local slot = partySlot(run, evalField(node, run, "slot"), "the deletion picker")
    return blockOnTask(run, "summary_application", { request = { mode = "delete_move", slot = slot } })
  end

  -- ScrCmd_GetLearnForgetMoveResult: the picker's move row, with the source
  -- cancellation row 4 reported as 255, consumed once.
  function HANDLERS.get_learn_forget_move_result(node, run)
    local instance = assert(run.instance, "the application commands run on a script instance")
    local answer = parked(run, SUMMARY_KEY, "Summary application")
    instance.locals[SUMMARY_KEY] = nil
    local value = answer.moveSlot
    if type(value) ~= "number" then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "the deletion picker answered no move row", {
        scriptId = instance.scriptId,
      })
    end
    if value == 4 then
      value = 255
    end
    semanticsFor(run).writeRef(node.result, value, run)
    return Runtime.OUTCOME_CONTINUE
  end

  -- ScrCmd_MonHasRelearnableMoves: the source's eligible level-up query in the
  -- same tick, output variable first.
  function HANDLERS.mon_has_relearnable_moves(node, run)
    local slot = partySlot(run, evalField(node, run, "slot"), "the relearn query")
    local eligible = requireService(run, "moveTutor"):hasRelearnableMoves(slot)
    semanticsFor(run).writeRef(node.result, eligible and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end

  -- ScrCmd_MoveRelearnerInit: the level-up reminder over one party slot.
  function HANDLERS.move_relearner_init(node, run)
    requireForeground(run, "move_relearner_init")
    requireService(run, "pokemonCare")
    local slot = partySlot(run, evalField(node, run, "slot"), "the move reminder")
    return blockOnTask(run, "move_relearner", { request = { mode = "relearn", slot = slot } })
  end

  -- ScrCmd_MoveTutorInit: the same application for one offered move.
  function HANDLERS.move_tutor_init(node, run)
    requireForeground(run, "move_tutor_init")
    requireService(run, "pokemonCare")
    local slot = partySlot(run, evalField(node, run, "slot"), "the move tutor lesson")
    local move = evalField(node, run, "move")
    if type(move) ~= "number" or move % 1 ~= 0 or move <= 0 then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "the move tutor lesson names its offered move", {
        scriptId = run.instance.scriptId,
        move = move,
      })
    end
    return blockOnTask(run, "move_relearner", { request = { mode = "tutor", slot = slot, move = move } })
  end

  -- ScrCmd_MoveRelearnerGetResult: 0 when the application published a move,
  -- 255 when it was cancelled or refused; consumed once.
  function HANDLERS.move_relearner_get_result(node, run)
    local instance = assert(run.instance, "the application commands run on a script instance")
    local answer = parked(run, RELEARNER_KEY, "reminder application")
    instance.locals[RELEARNER_KEY] = nil
    semanticsFor(run).writeRef(node.result, answer.learned == true and 0 or 255, run)
    return Runtime.OUTCOME_CONTINUE
  end

  -- The Frontier move tutor family (src/field/scrcmd_move_tutor.c). The page
  -- count, the price and the Headbutt eligibility answer in the same tick; the
  -- list menu blocks the script on the generated page and writes the native
  -- move identity the row carries, its Next row 0xfffd or its Cancel row
  -- 0xfffe, while the open menu owns the source's pending 0xeeee.

  ---@param run table<string, unknown>
  ---@param value unknown
  ---@param what string
  ---@return integer
  local function tutorSelector(run, value, what)
    if type(value) ~= "number" or value % 1 ~= 0 then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, what .. " names a source tutor", {
        scriptId = run.instance and run.instance.scriptId,
        tutorNpc = value,
      })
    end
    return value --[[@as integer]]
  end

  function HANDLERS.tutor_move_page_count(node, run)
    local slot = partySlot(run, evalField(node, run, "slot"), "the tutor list")
    local tutorNpc = tutorSelector(run, evalField(node, run, "tutorNpc"), "the tutor list")
    local pages = requireService(run, "moveTutor"):tutorPageCount(slot, tutorNpc)
    semanticsFor(run).writeRef(node.result, pages, run)
    return Runtime.OUTCOME_CONTINUE
  end

  -- ScrCmd_MoveTutorChooseMove opens the generated list at ScriptMenu_Create's
  -- own tile origin and blocks on it: its result pointer carries the source's
  -- pending answer until the row commits.
  function HANDLERS.tutor_choose_move(node, run)
    requireForeground(run, "tutor_choose_move")
    local service = requireService(run, "moveTutor")
    local slot = partySlot(run, evalField(node, run, "slot"), "the tutor list")
    local tutorNpc = tutorSelector(run, evalField(node, run, "tutorNpc"), "the tutor list")
    local page = evalField(node, run, "page")
    if type(page) ~= "number" or page % 1 ~= 0 or page < 0 then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "the tutor list names its source page", {
        scriptId = run.instance.scriptId,
        page = page,
      })
    end
    local resolved = service:tutorPage(slot, tutorNpc, page)
    local items = {}
    for _, row in ipairs(resolved.rows) do
      local definition = requireService(run, "mons"):catalog():move(row.move)
      items[#items + 1] = {
        text = string.format("%s %2d", assert(definition.name, "a catalog move carries its display name"), row.cost),
        value = row.nativeId,
      }
    end
    if resolved.hasNext then
      items[#items + 1] = { text = "Next", value = 0xFFFD }
    end
    items[#items + 1] = { text = "Cancel", value = 0xFFFE }
    semanticsFor(run).writeRef(node.result, 0xEEEE, run)
    return blockOnTask(run, "menu", {
      menu = {
        kind = "multichoice",
        tileX = 1,
        tileY = 1,
        items = items,
        initialCursor = 0,
        cancellable = true,
        cancelValue = 0xFFFE,
        result = node.result,
      },
    }, node.result)
  end

  -- ScrCmd_TutorMoveTeachInSlot: the selected move lands in the answered row
  -- with its base PP and no PP Ups.
  function HANDLERS.tutor_move_teach(node, run)
    local slot = partySlot(run, evalField(node, run, "slot"), "the tutor lesson")
    local moveSlot = evalField(node, run, "moveSlot")
    if type(moveSlot) ~= "number" or moveSlot % 1 ~= 0 or moveSlot < 0 or moveSlot > 3 then
      Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "the tutor lesson names its move row", {
        scriptId = run.instance.scriptId,
        moveSlot = moveSlot,
      })
    end
    local move = evalField(node, run, "move")
    requireService(run, "mons"):setMove(slot, moveSlot, move)
    return Runtime.OUTCOME_CONTINUE
  end

  -- ScrCmd_TutorMoveGetPrice: the inventory price of the selected move. A move
  -- the inventory does not offer is an attributed fault, never a zero price.
  function HANDLERS.tutor_move_price(node, run)
    local move = evalField(node, run, "move")
    local row = requireService(run, "moveTutor"):tutorPrice(move)
    if row == nil then
      Errors.raise(ScriptErrors.SCRIPT_TUTOR_MOVE_UNKNOWN, "the move tutor inventory does not offer that move", {
        scriptId = run.instance.scriptId,
        move = move,
      })
    end
    ---@cast row -nil
    semanticsFor(run).writeRef(node.result, row.cost, run)
    return Runtime.OUTCOME_CONTINUE
  end

  -- ScrCmd_MonCanLearnHeadbuttFromTutor: the Headbutt tutor's own offer list.
  function HANDLERS.headbutt_tutor_eligible(node, run)
    local slot = partySlot(run, evalField(node, run, "slot"), "the Headbutt lesson")
    local eligible = requireService(run, "moveTutor"):canLearnHeadbutt(slot)
    semanticsFor(run).writeRef(node.result, eligible and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
end

-- The source legendary-story scenes: ScrCmd_ShowLegendaryWing, ScrCmd_
-- LanceFlyAway, ScrCmd_Cinematic, ScrCmd_UnownCircle and ScrCmd_
-- SinjohGetEggCutscene all return TRUE in the source, so they block the script
-- on the field's one legend scene owner. ScrCmd_SinjohFreezeAllModels settles
-- in the same tick it is asked for, and ScrCmd_SinjohSetChosenLegend blocks on
-- the stage's own common animation boundary. The main chunk is at LuaJIT's
-- local budget, so these handlers live in a block.
do
  local function handleLegendWing(node, run)
    requireForeground(run, node.op)
    requireService(run, "legendEvents")
    return blockOnTask(run, "legend_event", {
      action = "wing",
      kind = semanticsFor(run).evaluateValue(node.kind, run),
    })
  end
  local function handleHallOfFameAnim(node, run)
    requireForeground(run, node.op)
    requireService(run, "legendEvents")
    return blockOnTask(run, "legend_event", {
      action = "hall_of_fame",
      count = semanticsFor(run).evaluateValue(node.count, run),
    })
  end
  local function handleLanceDeparture(node, run)
    requireForeground(run, node.op)
    requireService(run, "legendEvents")
    return blockOnTask(run, "legend_event", {
      action = "lance_departure",
      first = semanticsFor(run).evaluateValue(node.first, run),
      second = semanticsFor(run).evaluateValue(node.second, run),
    })
  end
  local function handleUnownCircle(_, run)
    requireForeground(run, "sinjoh_unown_circle")
    requireService(run, "legendEvents")
    return blockOnTask(run, "legend_event", { action = "unown_circle" })
  end
  local function handleEggCutscene(node, run)
    requireForeground(run, node.op)
    requireService(run, "legendEvents")
    return blockOnTask(run, "legend_event", { action = "egg_cutscene", choice = node.choice })
  end
  local function handleSinjohFreeze(_, run)
    requireService(run, "gymMechanism"):freezeSinjohStage()
    return Runtime.OUTCOME_CONTINUE
  end
  local function handleSinjohChoose(node, run)
    requireService(run, "gymMechanism")
    return blockOnTask(run, "gym_mechanism", { action = "sinjoh_choose", choice = node.choice })
  end
  HANDLERS.legend_wing = handleLegendWing
  local function handleHofCredits(node, run)
    requireForeground(run, node.op)
    requireService(run, "gameClear")
    return blockOnTask(run, "game_clear", { vsRed = node.vsRed })
  end
  HANDLERS.hall_of_fame_anim = handleHallOfFameAnim
  HANDLERS.hof_credits = handleHofCredits
  HANDLERS.lance_departure = handleLanceDeparture
  HANDLERS.sinjoh_unown_circle = handleUnownCircle
  HANDLERS.sinjoh_egg_cutscene = handleEggCutscene
  HANDLERS.gym_sinjoh_freeze = handleSinjohFreeze
  HANDLERS.gym_sinjoh_choose = handleSinjohChoose
end
HANDLERS.set_object_position = handleSetObjectPosition
HANDLERS.set_object_facing = handleSetObjectFacing
HANDLERS.set_object_facing_draw = handleSetObjectFacing
HANDLERS.set_object_default_facing = handleSetObjectFacing
HANDLERS.set_object_movement_type = handleSetObjectMovementType
HANDLERS.get_player_coords = handleGetPlayerCoords
HANDLERS.get_object_coords = handleGetObjectCoords
HANDLERS.get_player_facing = handleGetPlayerFacing
HANDLERS.queue_avatar_transition = handleQueueAvatarTransition
HANDLERS.apply_avatar_transitions = handleApplyAvatarTransitions
HANDLERS.random = handleRandom
HANDLERS.random_chance = handleRandom
HANDLERS.apply_movement = handleApplyMovement
HANDLERS.wait_ticks = handleWaitTicks
HANDLERS.wait_input = handleWaitInput
HANDLERS.wait_input_or_ticks = handleWaitInputOrTicks
HANDLERS.say = handleSay
HANDLERS.message = handleMessage
HANDLERS.ask_yes_no = handleAskYesNo
HANDLERS.choose = handleChoose
HANDLERS.menu_begin = handleMenuBegin
HANDLERS.menu_add = handleMenuAdd
-- ScrCmd_MultichoiceSetAnchorRight mutates the pending foreground builder and
-- returns TRUE, so the operation yields one source phase. The main chunk is at
-- LuaJIT's local budget, so the handler lives in a block.
do
  local function handleMenuAnchorRight(node, run)
    requireForeground(run, "menu_anchor_right")
    requireScriptMenu(run):setAnchorRight(run.instance.menuBuilder, node.enabled)
    return Runtime.OUTCOME_YIELD_TICK
  end
  HANDLERS.menu_anchor_right = handleMenuAnchorRight
end
HANDLERS.menu_exec = handleMenuExec
HANDLERS.wait_movement = handleWaitMovement
HANDLERS.move = handleMove
HANDLERS.wait_sound = handleWaitSound
HANDLERS.wait_cry = handleWaitCry
HANDLERS.wait_fanfare = handleWaitFanfare
HANDLERS.wait_fade = handleWaitFade
HANDLERS.warp = handleWarp
function HANDLERS.overworld_leave(node, run)
  requireForeground(run, node.op)
  return blockOnTask(run, "overworld_lifecycle", { action = "leave" })
end
function HANDLERS.overworld_restore(node, run)
  requireForeground(run, node.op)
  return blockOnTask(run, "overworld_lifecycle", { action = "restore" })
end
function HANDLERS.whiteout(node, run)
  requireForeground(run, node.op)
  return blockOnTask(run, "whiteout", {})
end
function HANDLERS.celebi_time_travel(_, run)
  return blockOnTask(run, "celebi_time_travel", {})
end
local LEGEND_CUTSCENE_TASKS = {
  legend_cutscene_bell_shimmer = true,
  legend_cutscene_camera_wait = true,
  legend_cutscene_bird_approach = true,
  legend_cutscene_lugia_eye_glimmer = true,
  legend_cutscene_lugia_arrives_camera_pan = true,
  legend_cinematic = true,
}
local function handleLegendCutscene(node, run)
  requireForeground(run, node.op)
  -- ScrCmd_Cinematic scene 2 is the Arceus montage, which this field drives
  -- through its own legend scene owner; scenes 0 and 1 are the Bell Tower and
  -- Whirl Islands cinematics the appearance scene runs.
  if node.op == "legend_cinematic" and node.destination == 2 then
    requireService(run, "legendEvents")
    return blockOnTask(run, "legend_event", { action = "arceus_cinematic", kind = 2 })
  end
  local scene = assert(requireService(run, "legendCutscene"))
  scene:command(node.op, node.destination)
  if LEGEND_CUTSCENE_TASKS[node.op] then
    local ticks = scene:taskTicks(node.op)
    if node.op == "legend_cutscene_bell_shimmer" and ticks == 1 then
      -- The source command only yields; there is no task to wait on.
      return Runtime.OUTCOME_YIELD_TICK
    end
    return blockOnTask(run, "wait_ticks", { ticks = ticks })
  end
  return Runtime.OUTCOME_CONTINUE
end
HANDLERS.legend_cutscene_bell_begin = handleLegendCutscene
HANDLERS.legend_cutscene_bell_end = handleLegendCutscene
HANDLERS.legend_cutscene_bell_rise = handleLegendCutscene
HANDLERS.legend_cutscene_bell_shimmer = handleLegendCutscene
HANDLERS.legend_cutscene_camera_move = handleLegendCutscene
HANDLERS.legend_cutscene_camera_pan = handleLegendCutscene
HANDLERS.legend_cutscene_camera_wait = handleLegendCutscene
HANDLERS.legend_cutscene_bird_approach = handleLegendCutscene
HANDLERS.legend_cutscene_effect_begin = handleLegendCutscene
HANDLERS.legend_cutscene_effect_end = handleLegendCutscene
HANDLERS.legend_cutscene_lugia_eye_glimmer = handleLegendCutscene
HANDLERS.legend_cutscene_lugia_arrives_begin = handleLegendCutscene
HANDLERS.legend_cutscene_lugia_arrives_end = handleLegendCutscene
HANDLERS.legend_cutscene_lugia_arrives_camera_pan = handleLegendCutscene
HANDLERS.legend_cinematic = handleLegendCutscene
function HANDLERS.follower_reset_movement(_, run)
  requireService(run, "followingMon"):resetMovement()
  return Runtime.OUTCOME_YIELD_TICK
end
function HANDLERS.give_spiky_ear_pichu(_, run)
  requireService(run, "specialMonGifts"):giveSpikyEarPichu()
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.camera_focus_set(node, run)
  requireService(run, "actors"):createCameraTarget(evalField(node, run, "fieldX"), evalField(node, run, "fieldZ"))
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.camera_focus_clear(_, run)
  requireService(run, "actors"):clearCameraTarget()
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.current_map_id(node, run)
  semanticsFor(run).writeRef(node.result, requireService(run, "maps"):currentId(), run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.player_state(node, run)
  semanticsFor(run).writeRef(node.result, requireService(run, "player"):stateCode(), run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.player_on_bike_check(node, run)
  -- Retail ROM ScrCmd_PlayerOnBikeCheck: the result
  -- is 1 exactly when the live avatar state is cycling (state code 1).
  local onBike = requireService(run, "player"):stateCode() == 1
  semanticsFor(run).writeRef(node.result, onBike and 1 or 0, run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.player_on_bike_set(node, run)
  requireService(run, "bicycle"):setRiding(node.riding)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.bike_state_lock(node, run)
  requireService(run, "bicycle"):setLocked(node.locked)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.time_of_day(node, run)
  semanticsFor(run).writeRef(node.result, requireService(run, "timeOfDay"):currentCode(), run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.weekday(node, run)
  semanticsFor(run).writeRef(node.result, requireService(run, "timeOfDay"):weekday(), run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.discard_value(node, run)
  semanticsFor(run).evaluateValue(node.value, run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.trainer_card_stars(node, run)
  semanticsFor(run).writeRef(node.result, requireService(run, "trainerCardStars"):count(), run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.prop_animation_load(node, run)
  local semantics = semanticsFor(run)
  requireService(run, "propAnimations"):load(
    node.slot,
    semantics.evaluateValue(node.fieldX, run),
    semantics.evaluateValue(node.fieldZ, run)
  )
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.prop_animation_play(node, run)
  local slot = semanticsFor(run).evaluateValue(node.slot, run)
  local propAnimations = requireService(run, "propAnimations")
  assert(propAnimations ~= nil, "prop animation service is required")
  propAnimations:play(slot, node.direction)
  local sound = propAnimations:takeSound(slot)
  if sound ~= nil then
    requireService(run, "audio"):play(sound)
  end
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.prop_animation_wait(node, run)
  local slot = semanticsFor(run).evaluateValue(node.slot, run)
  return blockOnTask(run, "prop_animation_wait", { slot = slot })
end
function HANDLERS.prop_animation_unload(node, run)
  requireService(run, "propAnimations"):unload(semanticsFor(run).evaluateValue(node.slot, run))
  return Runtime.OUTCOME_CONTINUE
end
-- Defined as a field statement without a chunk local: this translation unit
-- is at Lua's local budget, and the handler needs no upvalue beyond the
-- shared helpers.
function HANDLERS.field_move(node, run)
  requireForeground(run, "field_move")
  if node.source == "pending" then
    return blockOnTask(run, "field_move", { source = "pending" })
  end
  return blockOnTask(run, "field_move", { source = "explicit", node = node })
end
function HANDLERS.apricorn_tree_anim(node, run)
  requireForeground(run, "apricorn_tree_anim")
  local trigger = run.instance.trigger
  local actorId = type(trigger) == "table" and trigger.selfActor or nil
  if type(actorId) ~= "string" or actorId == "" then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "Apricorn animation requires its interacted actor", {
      scriptId = run.instance.scriptId,
    })
  end
  return blockOnTask(run, "apricorn_tree", { actorId = actorId }, node.result)
end
function HANDLERS.apricorn_tree_color(node, run)
  local trigger = run.instance.trigger
  local actorId = type(trigger) == "table" and trigger.selfActor or nil
  if type(actorId) ~= "string" or actorId == "" then
    Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "Apricorn color requires its interacted actor", {
      scriptId = run.instance.scriptId,
    })
  end
  local colorCode = requireService(run, "apricorn"):colorForActor(actorId)
  semanticsFor(run).writeRef(node.result, colorCode, run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.apricorn_give(node, run)
  local colorCode = semanticsFor(run).evaluateValue(node.color, run)
  local quantity = semanticsFor(run).evaluateValue(node.quantity, run)
  local given = requireService(run, "apricorn"):give(colorCode, quantity)
  semanticsFor(run).writeRef(node.result, given and 1 or 0, run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.apricorn_name(node, run)
  local colorCode = semanticsFor(run).evaluateValue(node.color, run)
  run.instance.textArgs[node.slot] = requireService(run, "apricorn"):displayName(colorCode)
  return Runtime.OUTCOME_CONTINUE
end
HANDLERS.unsupported = handleUnsupported
HANDLERS.play_sound = handlePlaySound
HANDLERS.stop_sound = handleStopSound
HANDLERS.play_music = handlePlayMusic
HANDLERS.stop_music = handleStopMusic
HANDLERS.reset_music = handleResetMusic
HANDLERS.temporary_music = handleTemporaryMusic
HANDLERS.play_cry = handlePlayCry
HANDLERS.play_fanfare = handlePlayFanfare
HANDLERS.fade_screen = handleFadeScreen
HANDLERS.fade_music_out = handleFadeMusicOut
HANDLERS.fade_music_in = handleFadeMusicIn
HANDLERS.process_soundplate = handleProcessSoundplate
HANDLERS.shake_camera = handleShakeCamera
HANDLERS.set_spawn = handleSetSpawn
HANDLERS.set_special_spawn = handleSetSpecialSpawn
-- AddSpecialGameStat (515): the source command names one score event and
-- returns in the same tick; the live game-stats owner resolves the event's
-- weight and caps the total, so the node never carries an amount. The main
-- chunk is at LuaJIT's local budget, so the handler lives in a block.
do
  local function handleGameScoreEvent(node, run)
    requireService(run, "gameStats"):awardScriptScoreEvent(node.event)
    return Runtime.OUTCOME_CONTINUE
  end
  HANDLERS.game_score_event = handleGameScoreEvent
end
-- The wallet capability the source money commands borrow from the composed
-- field platform: the generic runtime knows only these operations, while the
-- live wallet and its source arithmetic stay with the injected owner.
---@class ScriptMoneyService
---@field add fun(self: ScriptMoneyService, amount: integer)
---@field subtract fun(self: ScriptMoneyService, amount: integer)
---@field hasEnough fun(self: ScriptMoneyService, amount: integer): boolean
---@field showBox fun(self: ScriptMoneyService, tileX: integer, tileY: integer)
---@field updateBox fun(self: ScriptMoneyService)
---@field hideBox fun(self: ScriptMoneyService)
-- Source money commands (scrcmd_money.c): every amount and tile operand is
-- evaluated before the injected wallet owner is called, a money check writes
-- its 0/1 answer instead of moving the balance, and all three commands return
-- in the same tick. A missing wallet owner is an attributed fault, never a
-- silent no-op. The main chunk is at LuaJIT's local budget, so the handlers
-- live in a block.
do
  local function handleMoneyChange(node, run)
    local amount = semanticsFor(run).evaluateValue(node.amount, run)
    local money = requireService(run, "money") --[[@as ScriptMoneyService]]
    if node.action == "add" then
      money:add(amount)
    else
      money:subtract(amount)
    end
    return Runtime.OUTCOME_CONTINUE
  end
  local function handleMoneyCheck(node, run)
    local amount = semanticsFor(run).evaluateValue(node.amount, run)
    local money = requireService(run, "money") --[[@as ScriptMoneyService]]
    local affordable = money:hasEnough(amount)
    semanticsFor(run).writeRef(node.result, affordable and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  local function handleMoneyBox(node, run)
    local money = requireService(run, "money") --[[@as ScriptMoneyService]]
    if node.action == "show" then
      local tileX = semanticsFor(run).evaluateValue(node.tileX, run)
      local tileY = semanticsFor(run).evaluateValue(node.tileY, run)
      money:showBox(tileX, tileY)
    elseif node.action == "update" then
      money:updateBox()
    else
      money:hideBox()
    end
    return Runtime.OUTCOME_CONTINUE
  end
  HANDLERS.money_change = handleMoneyChange
  HANDLERS.money_check = handleMoneyCheck
  HANDLERS.money_box = handleMoneyBox
end
-- The Battle Point wallet capability the source Frontier commands borrow from
-- the composed field platform: the generic runtime knows only these
-- operations, while the live balance, its source saturation and the transient
-- points window stay with the injected owner.
---@class ScriptBattlePointsService
---@field balance fun(self: ScriptBattlePointsService): integer
---@field give fun(self: ScriptBattlePointsService, amount: integer)
---@field take fun(self: ScriptBattlePointsService, amount: integer)
---@field hasEnough fun(self: ScriptBattlePointsService, amount: integer): boolean
---@field showBox fun(self: ScriptBattlePointsService, valueType: integer, tileX: integer, tileY: integer)
---@field updateBox fun(self: ScriptBattlePointsService, valueType: integer)
---@field hideBox fun(self: ScriptBattlePointsService)
-- Source Battle Point commands (src/scrcmd_9.c): the read and the
-- affordability check write their answer, give and take charge the requested
-- amount, and every command returns in the same tick. A missing wallet owner
-- is an attributed fault, never a silent no-op; the points window shares the
-- same owner because it paints the same balance. The main chunk is at LuaJIT's
-- local budget, so the handlers are published inline.
function HANDLERS.battle_points_read(node, run)
  local wallet = requireService(run, "battlePoints") --[[@as ScriptBattlePointsService]]
  semanticsFor(run).writeRef(node.result, wallet:balance(), run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.battle_points_change(node, run)
  local amount = semanticsFor(run).evaluateValue(node.amount, run)
  local wallet = requireService(run, "battlePoints") --[[@as ScriptBattlePointsService]]
  if node.action == "give" then
    wallet:give(amount)
  else
    wallet:take(amount)
  end
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.battle_points_check(node, run)
  local amount = semanticsFor(run).evaluateValue(node.amount, run)
  local wallet = requireService(run, "battlePoints") --[[@as ScriptBattlePointsService]]
  local affordable = wallet:hasEnough(amount)
  semanticsFor(run).writeRef(node.result, affordable and 1 or 0, run)
  return Runtime.OUTCOME_CONTINUE
end

-- The Battle Tower record-milestone capability (src/frontier_field_support.c:
-- BattleTower_GetRecordMilestone / BattleTower_ClaimRecordMilestone): the
-- generic runtime knows only these operations, while the streak counter and
-- claim flags stay with the injected frontier-records owner.
---@class ScriptBattleTowerMilestoneService
---@field milestone fun(self: ScriptBattleTowerMilestoneService): integer
---@field claimMilestone fun(self: ScriptBattleTowerMilestoneService): integer
function HANDLERS.battle_tower_milestone_read(node, run)
  local records = requireService(run, "battleTowerMilestone") --[[@as ScriptBattleTowerMilestoneService]]
  semanticsFor(run).writeRef(node.result, records:milestone(), run)
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.battle_tower_milestone_claim(node, run)
  local records = requireService(run, "battleTowerMilestone") --[[@as ScriptBattleTowerMilestoneService]]
  semanticsFor(run).writeRef(node.result, records:claimMilestone(), run)
  return Runtime.OUTCOME_CONTINUE
end
-- The saved Game Corner wallet capability the source coin commands borrow from
-- the composed field platform: the generic runtime knows only these
-- operations, while the live balance and its source u16 arithmetic stay with
-- the injected owner.
---@class ScriptCoinsService
---@field balance fun(self: ScriptCoinsService): integer
---@field give fun(self: ScriptCoinsService, amount: integer)
---@field take fun(self: ScriptCoinsService, amount: integer)
---@field canGive fun(self: ScriptCoinsService, amount: integer): boolean
-- Source coin commands (src/overlay_22.c): every amount is evaluated before the
-- wallet owner is called, a check writes its 0/1 answer instead of moving the
-- balance, and all of them return in the same tick. TakeCoinsVar reads its
-- amount through ScriptGetVar, so one variable may be the amount and the
-- result of the same command. The main chunk is at LuaJIT's local budget, so
-- the handlers live in a block.
do
  local function handleCoinRead(node, run)
    local coins = requireService(run, "coins") --[[@as ScriptCoinsService]]
    semanticsFor(run).writeRef(node.result, coins:balance(), run)
    return Runtime.OUTCOME_CONTINUE
  end
  local function handleCoinChange(node, run)
    local amount = semanticsFor(run).evaluateValue(node.amount, run)
    local coins = requireService(run, "coins") --[[@as ScriptCoinsService]]
    if node.action == "give" then
      coins:give(amount)
    else
      coins:take(amount)
    end
    return Runtime.OUTCOME_CONTINUE
  end
  local function handleCoinCheck(node, run)
    local amount = semanticsFor(run).evaluateValue(node.amount, run)
    local coins = requireService(run, "coins") --[[@as ScriptCoinsService]]
    local answer
    if node.action == "can_give" then
      answer = coins:canGive(amount)
    else
      answer = coins:balance() >= amount
    end
    semanticsFor(run).writeRef(node.result, answer and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  HANDLERS.coin_read = handleCoinRead
  HANDLERS.coin_change = handleCoinChange
  HANDLERS.coin_check = handleCoinCheck
end
-- The Pokéathlon Athlete Point wallet capability: the same injected owner the
-- Pokéathlon Dome prices read, exposed as its own two script operations.
---@class ScriptAthletePointsService
---@field balance fun(self: ScriptAthletePointsService): integer
---@field give fun(self: ScriptAthletePointsService, amount: integer): boolean
---@field take fun(self: ScriptAthletePointsService, amount: integer): boolean
function HANDLERS.athlete_points_change(node, run)
  local amount = semanticsFor(run).evaluateValue(node.amount, run)
  local wallet = requireService(run, "athletePoints") --[[@as ScriptAthletePointsService]]
  if node.action == "give" then
    wallet:give(amount)
  else
    wallet:take(amount)
  end
  return Runtime.OUTCOME_CONTINUE
end
function HANDLERS.athlete_points_check(node, run)
  local amount = semanticsFor(run).evaluateValue(node.amount, run)
  local wallet = requireService(run, "athletePoints") --[[@as ScriptAthletePointsService]]
  local affordable = wallet:balance() >= amount
  semanticsFor(run).writeRef(node.result, affordable and 1 or 0, run)
  return Runtime.OUTCOME_CONTINUE
end
-- The transient savings window and the bank commands: the window shares the
-- money box's actions, and the bank transfer blocks on its own modal task while
-- the two balance queries answer in the same tick. ScrCmd_BankOrWalletIsFull
-- yields the next tick even though its query is synchronous.
---@class ScriptSafariService
---@field zoneAction fun(self: ScriptSafariService, action: integer, areaSet: integer)
---@field challengeCompleted fun(self: ScriptSafariService, stage: integer): boolean
---@field updateIGT fun(self: ScriptSafariService)
---@field facingObject fun(self: ScriptSafariService): (integer, integer)
---@field removeFacingObject fun(self: ScriptSafariService, objectIndex: integer)
---@field isLinked fun(self: ScriptSafariService): boolean
---@field checkObjectPlacement fun(self: ScriptSafariService): integer
---@field bufferObjectName fun(self: ScriptSafariService, slot: integer, objectId: integer): string?

---@class ScriptBugContestService
---@field action fun(self: ScriptBugContestService, action: integer, weekday: integer)
---@field winner fun(self: ScriptBugContestService, rank: integer): table<integer, string>
---@field judge fun(self: ScriptBugContestService): { placement: integer, prize: integer, species: integer }
---@field nicknameBuffer fun(self: ScriptBugContestService): { text: string?, fullParty: boolean }
---@field timeLeft fun(self: ScriptBugContestService): integer
---@field isRegistered fun(self: ScriptBugContestService, npcId: integer): boolean

---@class ScriptBankService
---@field savingsBox table<string, unknown>
---@field open fun(self: ScriptBankService): boolean
---@field savings fun(self: ScriptBankService): integer
---@field wallet fun(self: ScriptBankService): integer
---@field isFull fun(self: ScriptBankService, kind: string): boolean
do
  function HANDLERS.savings_box(node, run)
    local bank = requireService(run, "bank") --[[@as ScriptBankService]]
    local box = assert(bank.savingsBox, "the bank service carries the savings window")
    if node.action == "show" then
      local tileX = semanticsFor(run).evaluateValue(node.tileX, run)
      local tileY = semanticsFor(run).evaluateValue(node.tileY, run)
      box:show(tileX, tileY)
    elseif node.action == "update" then
      box:update()
    else
      box:hide()
    end
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.bank_transaction(node, run)
    requireForeground(run, "bank_transaction")
    return blockOnTask(run, "bank_transaction", { mode = node.mode }, node.result)
  end
  function HANDLERS.bank_balance_check(node, run)
    local amount = semanticsFor(run).evaluateValue(node.amount, run)
    local bank = requireService(run, "bank") --[[@as ScriptBankService]]
    local savings = bank:savings()
    semanticsFor(run).writeRef(node.result, savings >= amount and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.bank_overflow_check(node, run)
    local bank = requireService(run, "bank") --[[@as ScriptBankService]]
    local full = bank:isFull(node.action == 0 and "bank" or "wallet")
    semanticsFor(run).writeRef(node.result, full and 1 or 0, run)
    return Runtime.OUTCOME_YIELD_TICK
  end
  -- The source safari family: the zone action opens or finishes the
  -- visit through its owner, the challenge and facing queries answer
  -- in written variables, the removal reads its stored index, and
  -- the IGT snapshot writes the unlock moment. All answer in the
  -- same tick like the native commands.
  function HANDLERS.safari_zone_action(node, run)
    local safari = requireService(run, "safari") --[[@as ScriptSafariService]]
    safari:zoneAction(node.action, node.areaSet)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.safari_challenge_check(node, run)
    local safari = requireService(run, "safari") --[[@as ScriptSafariService]]
    local done = safari:challengeCompleted(node.stage)
    semanticsFor(run).writeRef(node.result, done and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  -- The area customizer launch blocks on its script-owned editor task;
  -- the task publishes the committed set and flag, never a scalar.
  function HANDLERS.safari_area_customizer(node, run)
    requireForeground(run, node.op)
    requireService(run, "safariAreaCustomizerScriptHost")
    return blockOnTask(run, "safari_area_customizer", { node = node })
  end
  -- The inscription display blocks on its field-overlay task; the task
  -- owns the clue wait and never a scalar result.
  function HANDLERS.alph_inscription(node, run)
    requireForeground(run, node.op)
    requireService(run, "alphInscriptionHost")
    return blockOnTask(run, "alph_inscription", { node = node })
  end
  -- The picture puzzle blocks on its field-leaving task; the task owns
  -- the world suspension and the host publishes the solved flag only
  -- after a solved close, never a scalar result.
  function HANDLERS.alph_puzzle(node, run)
    requireForeground(run, node.op)
    requireService(run, "alphPuzzleScriptHost")
    return blockOnTask(run, "alph_puzzle", { node = node })
  end
  -- The registered report launch blocks on its field-leaving task;
  -- the task owns the world suspension and the host publishes the
  -- shared input modality after a normal close, never a scalar.
  function HANDLERS.open_unown_report(node, run)
    requireForeground(run, node.op)
    requireService(run, "unownReportScriptHost")
    return blockOnTask(run, "unown_report", { node = node })
  end
  -- The arrangement launch blocks on its script-owned task; the task
  -- publishes the placement (or nothing on cancel) and the scheduler
  -- writes the object identity to the result variable.
  function HANDLERS.safari_decoration(node, run)
    requireForeground(run, node.op)
    requireService(run, "safariDecorationScriptHost")
    return blockOnTask(run, "safari_decoration", { node = node }, node.result)
  end
  function HANDLERS.safari_placement_check(node, run)
    local safari = requireService(run, "safari") --[[@as ScriptSafariService]]
    local code = safari:checkObjectPlacement()
    semanticsFor(run).writeRef(node.result, code, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.safari_object_name_buffer(node, run)
    local safari = requireService(run, "safari") --[[@as ScriptSafariService]]
    local semantics = semanticsFor(run)
    local objectId = semantics.evaluateValue(node.objectId, run)
    local text = safari:bufferObjectName(node.buffer, objectId)
    if type(text) == "string" then
      run.instance.textArgs[node.buffer] = { text = "literal_text", value = text }
    end
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.safari_igt_update(_, run)
    local safari = requireService(run, "safari") --[[@as ScriptSafariService]]
    safari:updateIGT()
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.safari_facing_object(node, run)
    local safari = requireService(run, "safari") --[[@as ScriptSafariService]]
    local objectId, objectIndex = safari:facingObject()
    local semantics = semanticsFor(run)
    semantics.writeRef(node.resultId, objectId, run)
    semantics.writeRef(node.resultIndex, objectIndex, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.safari_remove_object(node, run)
    local safari = requireService(run, "safari") --[[@as ScriptSafariService]]
    local index = semanticsFor(run).evaluateValue(node.objectIndex, run)
    safari:removeFacingObject(index)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.safari_linked_check(node, run)
    local safari = requireService(run, "safari") --[[@as ScriptSafariService]]
    local linked = safari:isLinked()
    semanticsFor(run).writeRef(node.result, linked and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  -- The source bug-catching contest family: every operand evaluates
  -- before the injected contest service answers, winner records
  -- buffer only the slots the service fills (the player winner omits
  -- the trainer-class record), and the queries answer in written
  -- variables in the same tick.
  function HANDLERS.bug_contest_action(node, run)
    local contest = requireService(run, "bugContest") --[[@as ScriptBugContestService]]
    local weekday = semanticsFor(run).evaluateValue(node.weekday, run)
    contest:action(node.action, weekday)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.bug_contest_winner_buffer(node, run)
    local contest = requireService(run, "bugContest") --[[@as ScriptBugContestService]]
    local records = contest:winner(node.rank)
    assert(type(records) == "table", "contest winner buffering returns its records")
    -- The native buffer always writes name, species, and score; only
    -- the trainer-class slot is optional (player winner). A partial
    -- record faults here instead of leaving stale text buffered.
    for _, slot in ipairs({ 0, 1, 3 }) do
      assert(type(records[slot]) == "string", "contest winner buffering fills slot " .. slot)
    end
    for slot = 0, 3 do
      local text = records[slot]
      if text ~= nil then
        run.instance.textArgs[slot] = { text = "literal_text", value = text }
      end
    end
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.bug_contest_judge(node, run)
    local contest = requireService(run, "bugContest") --[[@as ScriptBugContestService]]
    local judged = contest:judge()
    local semantics = semanticsFor(run)
    semantics.writeRef(node.placement, judged.placement, run)
    semantics.writeRef(node.prize, judged.prize, run)
    semantics.writeRef(node.species, judged.species, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.bug_contest_nickname_buffer(node, run)
    local contest = requireService(run, "bugContest") --[[@as ScriptBugContestService]]
    local buffered = contest:nicknameBuffer()
    assert(type(buffered) == "table", "contest nickname buffering returns its record")
    if buffered.text ~= nil then
      run.instance.textArgs[node.buffer] = { text = "literal_text", value = buffered.text }
    end
    semanticsFor(run).writeRef(node.result, buffered.fullParty == true and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.bug_contest_time_buffer(node, run)
    local contest = requireService(run, "bugContest") --[[@as ScriptBugContestService]]
    local minutes = contest:timeLeft()
    assert(type(minutes) == "number", "contest time-left reads whole minutes")
    run.instance.textArgs[node.buffer] = { text = "literal_text", value = string.format("%-2d", minutes) }
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.bug_contest_registered(node, run)
    local contest = requireService(run, "bugContest") --[[@as ScriptBugContestService]]
    local semantics = semanticsFor(run)
    local npcId = semantics.evaluateValue(node.npcId, run)
    local registered = contest:isRegistered(npcId)
    semantics.writeRef(node.result, registered == true and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  -- ScrCmd_CountPCEmptySpace answers in the same tick from the live
  -- mon owner: every PC box slot counts, the party never does, and
  -- the query mutates nothing.
  function HANDLERS.pc_empty_space(node, run)
    local empty = requireService(run, "mons"):pcEmptySpace()
    semanticsFor(run).writeRef(node.result, empty, run)
    return Runtime.OUTCOME_CONTINUE
  end
end
-- ScrCmd_ShowPointsBox/HidePointsBox/UpdatePointsBox: the type selector is a
-- raw source byte, so it reaches the owner as the value the lowering read.
function HANDLERS.points_box(node, run)
  local wallet = requireService(run, "battlePoints") --[[@as ScriptBattlePointsService]]
  if node.action == "show" then
    local tileX = semanticsFor(run).evaluateValue(node.tileX, run)
    local tileY = semanticsFor(run).evaluateValue(node.tileY, run)
    wallet:showBox(node.valueType, tileX, tileY)
  elseif node.action == "update" then
    wallet:updateBox(node.valueType)
  else
    wallet:hideBox()
  end
  return Runtime.OUTCOME_CONTINUE
end
-- The specialty-NPC query family (src/scrcmd_size_record.c,
-- src/scrcmd_party.c, src/field/scrcmd_pokemon_misc.c, src/scrcmd_strbuf.c):
-- every operand is evaluated before the injected leaf answers, buffered display
-- names are resolved to literals in the command's own tick, and the size-record
-- comparison's source quirk -- an equal height returns TRUE without writing the
-- result, so the script yields a tick -- is preserved. The main chunk is at
-- LuaJIT's local budget, so these handlers live in a block.
---@class ScriptNpcServices
---@field sizeCompare fun(self: ScriptNpcServices, slot0: integer): string
---@field sizeRecordUpdate fun(self: ScriptNpcServices, slot0: integer)
---@field monSizeText fun(self: ScriptNpcServices, slot0: integer): { whole: string, fraction: string }
---@field recordSizeText fun(self: ScriptNpcServices, speciesId: integer): { whole: string, fraction: string }
---@field monHasRibbon fun(self: ScriptNpcServices, slot0: integer, ribbonId: integer): boolean
---@field ribbonName fun(self: ScriptNpcServices, ribbonId: integer): string
---@field evTotal fun(self: ScriptNpcServices, slot0: integer): integer
---@field kenyaCheck fun(self: ScriptNpcServices, slot0: integer, exact: boolean): boolean
---@field kenyaCheckPartyOrMailbox fun(self: ScriptNpcServices): boolean
---@field statJudge fun(self: ScriptNpcServices, slot0: integer): { total: integer, messageId: integer, highest: integer }
---@field statJudgeMessageText fun(self: ScriptNpcServices, messageId: integer): string
---@field statName fun(self: ScriptNpcServices, statId: integer): string
---@field typeName fun(self: ScriptNpcServices, typeId: integer): string
---@field hiddenPowerType fun(self: ScriptNpcServices, slot0: integer): integer
---@field fossilCount fun(self: ScriptNpcServices): integer
---@field fossilForAmount fun(self: ScriptNpcServices, needed: integer): integer, integer
---@field fossilSpecies fun(self: ScriptNpcServices, itemId: integer): integer
do
  local function npcFor(run)
    return requireService(run, "npcServices") --[[@as ScriptNpcServices]]
  end
  -- Buffered display text is resolved in the command's own tick: the message
  -- that reads it follows later and must observe the value the command wrote.
  local function writeNpcBuffer(run, slot, text)
    if type(slot) ~= "number" or text == nil then
      return
    end
    run.instance.textArgs[slot] = { text = "literal_text", value = text }
  end
  local function writeSizeBuffers(run, wholeSlot, fractionSlot, size)
    writeNpcBuffer(run, wholeSlot, size.whole)
    writeNpcBuffer(run, fractionSlot, size.fraction)
  end
  function HANDLERS.size_record_compare(node, run)
    local slot0 = semanticsFor(run).evaluateValue(node.slot, run)
    local comparison = npcFor(run):sizeCompare(slot0)
    if comparison == "equal" then
      -- ScrCmd_SizeRecordCompare returns before writing its result when the
      -- record and the mon are the same height: the script yields one tick.
      return Runtime.OUTCOME_YIELD_TICK
    end
    semanticsFor(run).writeRef(node.result, comparison == "larger" and 2 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.size_record_update(node, run)
    npcFor(run):sizeRecordUpdate(semanticsFor(run).evaluateValue(node.slot, run))
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.buffer_mon_size(node, run)
    local wholeSlot = semanticsFor(run).evaluateValue(node.wholeBuffer, run)
    local fractionSlot = semanticsFor(run).evaluateValue(node.fractionBuffer, run)
    local slot0 = semanticsFor(run).evaluateValue(node.slot, run)
    writeSizeBuffers(run, wholeSlot, fractionSlot, npcFor(run):monSizeText(slot0))
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.buffer_record_size(node, run)
    local wholeSlot = semanticsFor(run).evaluateValue(node.wholeBuffer, run)
    local fractionSlot = semanticsFor(run).evaluateValue(node.fractionBuffer, run)
    local speciesId = semanticsFor(run).evaluateValue(node.species, run)
    writeSizeBuffers(run, wholeSlot, fractionSlot, npcFor(run):recordSizeText(speciesId))
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.mon_has_ribbon(node, run)
    local slot0 = semanticsFor(run).evaluateValue(node.slot, run)
    local ribbonId = semanticsFor(run).evaluateValue(node.ribbon, run)
    local has = npcFor(run):monHasRibbon(slot0, ribbonId)
    semanticsFor(run).writeRef(node.result, has and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.buffer_ribbon_name(node, run)
    local ribbonId = semanticsFor(run).evaluateValue(node.ribbon, run)
    writeNpcBuffer(run, node.buffer, npcFor(run):ribbonName(ribbonId))
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.ev_total(node, run)
    local slot0 = semanticsFor(run).evaluateValue(node.slot, run)
    semanticsFor(run).writeRef(node.result, npcFor(run):evTotal(slot0), run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.kenya_check(node, run)
    local slot0 = semanticsFor(run).evaluateValue(node.slot, run)
    local held = npcFor(run):kenyaCheck(slot0, node.exact ~= 0)
    semanticsFor(run).writeRef(node.result, held and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.kenya_check_party(node, run)
    local found = npcFor(run):kenyaCheckPartyOrMailbox()
    semanticsFor(run).writeRef(node.result, found and 1 or 0, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.stat_judge(node, run)
    local slot0 = semanticsFor(run).evaluateValue(node.slot, run)
    local judge = npcFor(run):statJudge(slot0)
    local semantics = semanticsFor(run)
    semantics.writeRef(node.total, judge.total, run)
    semantics.writeRef(node.message, judge.messageId, run)
    semantics.writeRef(node.highest, judge.highest, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.buffer_stat_name(node, run)
    local statId = semanticsFor(run).evaluateValue(node.stat, run)
    writeNpcBuffer(run, node.buffer, npcFor(run):statName(statId))
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.buffer_type_name(node, run)
    local typeId = semanticsFor(run).evaluateValue(node.type, run)
    writeNpcBuffer(run, node.buffer, npcFor(run):typeName(typeId))
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.count_fossils(node, run)
    semanticsFor(run).writeRef(node.result, npcFor(run):fossilCount(), run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.fossil_minimum_amount(node, run)
    local semantics = semanticsFor(run)
    local needed = semantics.evaluateValue(node.amount, run)
    local itemId, index = npcFor(run):fossilForAmount(needed)
    semantics.writeRef(node.item, itemId, run)
    semantics.writeRef(node.index, index, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.fossil_species(node, run)
    local semantics = semanticsFor(run)
    local itemId = semantics.evaluateValue(node.item, run)
    semantics.writeRef(node.result, npcFor(run):fossilSpecies(itemId), run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.hidden_power_type(node, run)
    local slot0 = semanticsFor(run).evaluateValue(node.slot, run)
    semanticsFor(run).writeRef(node.result, npcFor(run):hiddenPowerType(slot0), run)
    return Runtime.OUTCOME_CONTINUE
  end
end
-- The source lottery family (src/scrcmd_lottery.c, src/sys_vars.c). Every node
-- is same-tick: the get and the shared daily variable answer through one result
-- variable, the set consumes the two linear values of the source roll, and the
-- search reads its lottery identity before writing the three source results --
-- the zero-based slot, the matched digit count and the container kind.
---@class ScriptLotteryService
---@field lotoId fun(self: ScriptLotteryService): integer
---@field rollLotoId fun(self: ScriptLotteryService)
---@field searchLotoId fun(self: ScriptLotteryService, lotoId: integer): { position: integer, count: integer, kind: integer }
---@field var4041 fun(self: ScriptLotteryService): integer
do
  local function lotteryFor(run)
    return requireService(run, "lottery") --[[@as ScriptLotteryService]]
  end
  function HANDLERS.loto_id_get(node, run)
    -- ScrCmd_LotoIDGet assigns the u32 identity into the u16 ScriptGetVarPointer
    -- result, so only the low halfword reaches the script variable.
    semanticsFor(run).writeRef(node.result, lotteryFor(run):lotoId() % 0x10000, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.loto_id_set(_, run)
    lotteryFor(run):rollLotoId()
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.loto_id_search(node, run)
    local semantics = semanticsFor(run)
    local lotoId = semantics.evaluateValue(node.id, run)
    local result = lotteryFor(run):searchLotoId(lotoId)
    semantics.writeRef(node.position, result.position, run)
    semantics.writeRef(node.count, result.count, run)
    semantics.writeRef(node.kind, result.kind, run)
    return Runtime.OUTCOME_CONTINUE
  end
  function HANDLERS.get_var_4041(node, run)
    semanticsFor(run).writeRef(node.result, lotteryFor(run):var4041(), run)
    return Runtime.OUTCOME_CONTINUE
  end
end
HANDLERS.open_message = handleOpenMessage
HANDLERS.signpost_direction = handleSignpostDirection
HANDLERS.signpost_set = handleSignpostSet
HANDLERS.signpost_command = handleSignpostCommand
HANDLERS.wait_signpost_action = handleWaitSignpostAction
HANDLERS.trainer_tips_print = handleTrainerTipsPrint
HANDLERS.wait_signpost = handleWaitSignpost
HANDLERS.sign = handleSign
HANDLERS.trainer_tip = handleTrainerTip
HANDLERS.actor_oscillate = handleActorOscillate
HANDLERS.close_message = handleCloseMessage
HANDLERS.hold_message = handleHoldMessage
HANDLERS.show_waiting_icon = handleShowWaitingIcon
HANDLERS.hide_waiting_icon = handleHideWaitingIcon

-- Execute one graph node against the run state. The outcome is one of the
-- outcome constants; a blocking node records its task id in run.blockTaskId.
---@param node table<string, unknown>
---@param run table<string, unknown>
---@return string
function Runtime.executeNode(node, run)
  run.node = node
  local handler = assert(HANDLERS[node.op], "no runtime handler for op " .. tostring(node.op))
  return handler(node, run)
end

-- The run loop calls this when a linear tail has no successor node: a
-- composition frame advances to the next chain entry, a call frame behaves
-- like `return`, and a plain script tail completes the instance.
---@param run table<string, unknown>
---@return string
function Runtime.fallOffEnd(run)
  local instance = run.instance
  local frame = instance:topFrame()
  if frame.composition ~= nil and frame.chain ~= nil then
    return advanceChain(run, frame)
  end
  if frame.returnNodeId ~= nil then
    local popped = instance:popFrame()
    instance:resumeCaller(popped)
    return Runtime.OUTCOME_CONTINUE
  end
  return Runtime.OUTCOME_STOP
end

return Runtime
