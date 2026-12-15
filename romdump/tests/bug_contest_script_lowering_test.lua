-- The bug-catching contest script family (opcodes 785-790) lowers to
-- closed same-tick service operations and executes against the injected
-- contest service through the script runtime: registration and finish
-- actions, winner buffer records, judging outputs, the held-mon nickname
-- buffer, the time-left buffer, and contestant registration queries.
-- Source: src/field/scrcmd_pokemon_misc.c::ScrCmd_BugContest* and
-- src/overlay_bug_contest.c.

local Assert = require("tests.support.Assert")
local CommandCatalog = require("romdump.src.digest.script.CommandCatalog")
local Runtime = require("libs.script.src.Runtime")
local RuntimeValues = require("libs.hgss.src.script.RuntimeValues")
local SemanticLowering = require("romdump.src.digest.script.SemanticLowering")
local ScriptCommands = require("romdump.src.catalog.hgss.script_commands")
local SourceCatalog = require("romdump.src.digest.script.SourceCatalog")
local Verifier = require("romdump.src.digest.script.Verifier")

local T = {}

local function command(opcode, operands)
  local widths = assert(CommandCatalog.widths(opcode))
  local decodedOperands = {}
  for index, width in ipairs(widths) do
    decodedOperands[index] = { raw = operands[index], width = width }
  end
  return { opcode = opcode, operands = decodedOperands, offset = opcode * 4 }
end

local function lower(commands)
  for index, ins in ipairs(commands) do
    ins.offset = index * 4
  end
  local script = { instructions = commands }
  local member = { member = 151, scripts = {}, movements = {} }
  local lowered = SemanticLowering.lowerScript(script, member, { stdCatalog = SourceCatalog.catalog() })
  return script, member, lowered
end

local function worldWith(vars)
  return {
    getVar = function(_, id)
      return vars[id]
    end,
    setVar = function(_, id, value)
      vars[id] = value
    end,
  }
end

-- A contest service double speaking the injected service contract: every
-- operation records its call, and the query answers are programmable per
-- test. The double never decides contest outcomes itself.
local function contestService()
  local calls = {}
  local service = { calls = calls }
  local function record(name, ...)
    calls[#calls + 1] = { name, ... }
  end
  function service:action(action, weekday)
    record("action", action, weekday)
  end
  function service:winner(rank)
    record("winner", rank)
    return self.winnerRecords[rank]
  end
  function service:judge()
    record("judge")
    return self.judgeResult
  end
  function service:nicknameBuffer()
    record("nicknameBuffer")
    return self.nicknameResult
  end
  function service:timeLeft()
    record("timeLeft")
    return self.timeLeftValue
  end
  function service:isRegistered(npcId)
    record("isRegistered", npcId)
    return self.registered[npcId] == true
  end
  return service
end

local function runWith(service, vars, textArgs)
  return {
    instance = { scriptId = "field.contest", locals = {}, textArgs = textArgs or {} },
    services = { bugContest = service, world = worldWith(vars) },
    semantics = RuntimeValues,
  }
end

function T.contest_commands_are_catalogued_as_supported_same_tick_operations()
  local expected = {
    [785] = { 1, 2 },
    [786] = { 1 },
    [787] = { 2, 2, 2 },
    [788] = { 1, 2 },
    [789] = { 1 },
    [790] = { 2, 2 },
  }
  for opcode, widths in pairs(expected) do
    local entry = assert(ScriptCommands.byOpcode[opcode], "opcode " .. opcode .. " is catalogued")
    Assert.deepEqual(entry.widths, widths, "opcode " .. opcode .. " consumes its source operands")
    Assert.equal(
      entry.classification,
      "continue_same_tick",
      "opcode " .. opcode .. " answers in the source tick like the native command"
    )
    Assert.equal(entry.disposition, "supported", "opcode " .. opcode .. " has a closed semantic lowering")
    Assert.isNil(entry.deferredReason, "opcode " .. opcode .. " carries no deferral")
  end
end

function T.contest_commands_lower_to_closed_semantics_and_verify_source_operands()
  local script, member, lowered = lower({
    command(785, { 0, 0x8001 }),
    command(785, { 1, 0 }),
    command(786, { 2 }),
    command(787, { 0x8002, 0x8003, 0x8004 }),
    command(788, { 5, 0x8005 }),
    command(789, { 0 }),
    command(790, { 3, 0x8006 }),
    command(790, { 0x8007, 0x8008 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local items = lowered.items
  Assert.deepEqual(
    { items[1].op, items[1].action, items[1].weekday },
    { "bug_contest_action", 0, { value = "var", id = 0x8001 } },
    "registration reads its action byte and evaluated weekday"
  )
  Assert.deepEqual(
    { items[2].op, items[2].action, items[2].weekday },
    { "bug_contest_action", 1, 0 },
    "finish reads its action byte and literal weekday"
  )
  Assert.deepEqual(
    { items[3].op, items[3].rank },
    { "bug_contest_winner_buffer", 2 },
    "winner buffering reads its literal rank byte"
  )
  Assert.deepEqual(
    { items[4].op, items[4].placement, items[4].prize, items[4].species },
    {
      "bug_contest_judge",
      { value = "var", id = 0x8002 },
      { value = "var", id = 0x8003 },
      { value = "var", id = 0x8004 },
    },
    "judging writes placement, prize, and species in source order"
  )
  Assert.deepEqual(
    { items[5].op, items[5].buffer, items[5].result },
    { "bug_contest_nickname_buffer", 5, { value = "var", id = 0x8005 } },
    "the nickname buffer reads its slot byte and writable result"
  )
  Assert.deepEqual(
    { items[6].op, items[6].buffer },
    { "bug_contest_time_buffer", 0 },
    "the time buffer reads its literal slot byte"
  )
  Assert.deepEqual(
    { items[7].op, items[7].npcId, items[7].result },
    { "bug_contest_registered", 3, { value = "var", id = 0x8006 } },
    "registration reads its literal contestant identity"
  )
  Assert.deepEqual(
    { items[8].op, items[8].npcId, items[8].result },
    { "bug_contest_registered", { value = "var", id = 0x8007 }, { value = "var", id = 0x8008 } },
    "registration reads its evaluated contestant identity"
  )
  Assert.equal(items[9].op, "stop")
  Assert.equal(#lowered.unsupported, 0, "no contest operation stays unsupported")
  local report = Verifier.verifyScript(items, script, member, lowered.omissions)
  Assert.isTrue(report.ok, "the verifier accepts every translated contest operand and timing boundary")
  Assert.isTrue(report.complete, "the contest script verifies complete")
end

function T.lowered_contest_commands_drive_the_contest_service_in_source_order()
  local _, _, lowered = lower({
    command(785, { 0, 0x8011 }),
    command(790, { 0x8012, 0x8013 }),
    command(787, { 0x8014, 0x8015, 0x8016 }),
    command(786, { 0 }),
    command(788, { 5, 0x8017 }),
    command(789, { 0 }),
    command(785, { 1, 0 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local service = contestService()
  service.registered = { [3] = true }
  service.judgeResult = { placement = 1, prize = 94, species = 133 }
  service.winnerRecords = {
    [0] = { [0] = "WINNER", [1] = "SPECIES", [2] = "CLASS", [3] = "42 " },
  }
  service.nicknameResult = { text = "BUGGY", fullParty = true }
  service.timeLeftValue = 7
  local vars = { [0x8011] = 2, [0x8012] = 3 }
  local textArgs = { [2] = { text = "literal_text", value = "PRIOR" } }
  local run = runWith(service, vars, textArgs)
  for index = 1, 7 do
    Assert.equal(
      Runtime.executeNode(lowered.items[index], run),
      Runtime.OUTCOME_CONTINUE,
      "lowered contest step " .. index .. " continues in the same tick"
    )
    if index == 4 then
      Assert.equal(textArgs[0].value, "WINNER", "winner buffering writes the name record")
      Assert.equal(textArgs[1].value, "SPECIES", "winner buffering writes the species record")
      Assert.equal(textArgs[2].value, "CLASS", "winner buffering writes the trainer class record")
      Assert.equal(textArgs[3].value, "42 ", "winner buffering writes the formatted score record")
    end
  end
  Assert.deepEqual(
    service.calls,
    {
      { "action", 0, 2 },
      { "isRegistered", 3 },
      { "judge" },
      { "winner", 0 },
      { "nicknameBuffer" },
      { "timeLeft" },
      { "action", 1, 0 },
    },
    "every contest operation reaches the service once in source order"
  )
  Assert.equal(vars[0x8013], 1, "a registered contestant answers one")
  Assert.equal(vars[0x8014], 1, "judging writes the placement")
  Assert.equal(vars[0x8015], 94, "judging writes the native prize identity")
  Assert.equal(vars[0x8016], 133, "judging writes the native species identity")
  Assert.equal(textArgs[5].value, "BUGGY", "the nickname buffer writes the held mon nickname")
  Assert.equal(vars[0x8017], 1, "a full original party answers one")
  Assert.equal(textArgs[0].value, "7 ", "the time buffer overwrites slot zero with the left-aligned reading")
end

function T.player_winner_buffering_leaves_the_class_record_untouched()
  local _, _, lowered = lower({
    command(786, { 1 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local service = contestService()
  service.winnerRecords = {
    [1] = { [0] = "GOLD", [1] = "SPECIES", [3] = "7  " },
  }
  local textArgs = { [2] = { text = "literal_text", value = "PRIOR" } }
  local run = runWith(service, {}, textArgs)
  Assert.equal(Runtime.executeNode(lowered.items[1], run), Runtime.OUTCOME_CONTINUE)
  Assert.equal(textArgs[0].value, "GOLD", "the player winner buffers the player name")
  Assert.equal(textArgs[1].value, "SPECIES", "the player winner buffers the held species")
  Assert.equal(textArgs[2].value, "PRIOR", "the player winner leaves the class record exactly as it stood")
  Assert.equal(textArgs[3].value, "7  ", "the player winner buffers the formatted score record")
end

function T.time_buffer_formats_left_aligned_at_the_source_width()
  local _, _, lowered = lower({
    command(789, { 0 }),
    command(789, { 1 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local service = contestService()
  local textArgs = {}
  local run = runWith(service, {}, textArgs)
  service.timeLeftValue = 7
  Runtime.executeNode(lowered.items[1], run)
  Assert.equal(textArgs[0].value, "7 ", "seven minutes fill the two-wide left-aligned field")
  service.timeLeftValue = 20
  Runtime.executeNode(lowered.items[2], run)
  Assert.equal(textArgs[1].value, "20", "twenty minutes keep both digits")
  service.timeLeftValue = 1
  Runtime.executeNode(lowered.items[1], run)
  Assert.equal(textArgs[0].value, "1 ", "the final minute still shows one")
end

function T.nickname_buffer_without_a_held_catch_writes_no_text_and_answers_not_full()
  local _, _, lowered = lower({
    command(788, { 5, 0x8021 }),
    command(790, { 4, 0x8022 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local service = contestService()
  service.nicknameResult = { fullParty = false }
  service.registered = {}
  local vars = {}
  local textArgs = { [5] = { text = "literal_text", value = "PRIOR" } }
  local run = runWith(service, vars, textArgs)
  Assert.equal(Runtime.executeNode(lowered.items[1], run), Runtime.OUTCOME_CONTINUE)
  Assert.equal(vars[0x8021], 0, "no held catch answers not-full")
  Assert.equal(textArgs[5].value, "PRIOR", "no held catch writes no nickname record")
  Assert.equal(Runtime.executeNode(lowered.items[2], run), Runtime.OUTCOME_CONTINUE)
  Assert.equal(vars[0x8022], 0, "an unregistered contestant answers zero")
end

return { tests = T }
