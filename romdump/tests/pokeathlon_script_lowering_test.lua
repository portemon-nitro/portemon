-- Pure pokeathlon statistic, fan-count, and course-name commands lower to
-- closed same-tick semantics and execute against the real achievements
-- owner through the script runtime.
-- Source: the retail ROM command handlers for opcodes 724, 725, and 745.

local Assert = require("tests.support.Assert")
local CommandCatalog = require("romdump.src.digest.script.CommandCatalog")
local SemanticLowering = require("romdump.src.digest.script.SemanticLowering")
local PokeathlonSave = require("libs.hgss.src.save.PokeathlonSave")
local Runtime = require("libs.script.src.Runtime")
local RuntimeValues = require("libs.hgss.src.script.RuntimeValues")
local S = require("gen4.script")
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
  local member = { member = 3, scripts = {}, movements = {} }
  local lowered = SemanticLowering.lowerScript(script, member, { stdCatalog = SourceCatalog.catalog() })
  return script, member, lowered
end

local function seededOwner()
  local bucket = PokeathlonSave.initial()
  bucket.statistics.eventFirstPlaces[3] = 7
  bucket.statistics.courseFirstPlaces = 4
  bucket.statistics.coursesJoined = 70000
  bucket.statistics.monJumps = 12
  bucket.statistics.fanCount = 65530
  return PokeathlonSave.new(bucket)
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

function T.pure_pokeathlon_commands_are_catalogued_as_supported_same_tick_operations()
  local expected = {
    [724] = { 2, 2 },
    [725] = { 1, 2 },
    [745] = { 1, 2 },
  }
  for opcode, widths in pairs(expected) do
    local entry = assert(ScriptCommands.byOpcode[opcode])
    Assert.deepEqual(entry.widths, widths, "opcode " .. opcode .. " consumes its source operands")
    Assert.equal(entry.classification, "continue_same_tick", "opcode " .. opcode .. " retains its source timing")
    Assert.equal(entry.feature, "pokeathlon", "opcode " .. opcode .. " belongs to the pokeathlon feature")
    Assert.equal(entry.disposition, "supported", "opcode " .. opcode .. " has a closed semantic lowering")
  end
end

function T.pure_pokeathlon_commands_lower_to_closed_semantics_and_verify_source_operands()
  local script, member, lowered = lower({
    command(724, { 0x8001, 0x8004 }),
    command(725, { 1, 0x8002 }),
    command(725, { 0, 10 }),
    command(745, { 1, 0x8003 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local items = lowered.items
  Assert.deepEqual(
    { items[1].op, items[1].stat, items[1].result },
    { "pokeathlon_stat", { value = "var", id = 0x8001 }, { value = "var", id = 0x8004 } }
  )
  Assert.deepEqual(
    { items[2].op, items[2].subtract, items[2].amount },
    { "pokeathlon_adjust_fan_count", true, { value = "var", id = 0x8002 } }
  )
  Assert.deepEqual({ items[3].op, items[3].subtract, items[3].amount }, { "pokeathlon_adjust_fan_count", false, 10 })
  Assert.deepEqual(
    { items[4].op, items[4].slot, items[4].value },
    { "buffer_text", 1, { text = "pokeathlon_course_name", value = { value = "var", id = 0x8003 } } }
  )
  Assert.equal(items[5].op, "stop")
  local report = Verifier.verifyScript(items, script, member, lowered.omissions)
  Assert.isTrue(report.ok, "the verifier accepts every translated operand and timing boundary")
  Assert.deepEqual(S.pokeathlonStat({ stat = 3, result = { id = "out" } }), {
    op = "pokeathlon_stat",
    stat = 3,
    result = { id = "out" },
  })
  Assert.deepEqual(S.pokeathlonAdjustFanCount({ subtract = true, amount = 5 }), {
    op = "pokeathlon_adjust_fan_count",
    subtract = true,
    amount = 5,
  })
  Assert.deepEqual(S.pokeathlonCourseName(2), { text = "pokeathlon_course_name", value = 2 })
end

function T.lowered_commands_read_and_adjust_the_real_achievements_owner()
  local _, _, lowered = lower({
    command(724, { 0x8001, 0x8011 }),
    command(724, { 12, 0x8012 }),
    command(724, { 18, 0x8013 }),
    command(724, { 0x8014, 0x8015 }),
    command(724, { 10, 0x8016 }),
    command(724, { 14, 0x8017 }),
    command(725, { 0, 0x8009 }),
    command(724, { 11, 0x8018 }),
    command(725, { 1, 10 }),
    command(725, { 1, 0x8019 }),
    command(745, { 1, 0x8003 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local owner = seededOwner()
  local vars = { [0x8001] = 3, [0x8014] = 259, [0x8009] = 10, [0x8019] = 65535, [0x8003] = 2 }
  local run = {
    instance = { scriptId = "field.pokeathlon", locals = {}, textArgs = {} },
    services = { pokeathlon = owner, world = worldWith(vars) },
    semantics = RuntimeValues,
  }
  for index = 1, 11 do
    Assert.equal(
      Runtime.executeNode(lowered.items[index], run),
      Runtime.OUTCOME_CONTINUE,
      "lowered pokeathlon step " .. index .. " continues in the same tick"
    )
  end
  Assert.equal(vars[0x8011], 7, "a variable statistic id reads the matching event first-place count")
  Assert.equal(vars[0x8012], 65535, "the courses-joined answer clamps to the source result width")
  Assert.equal(vars[0x8013], 0, "an unknown statistic id answers zero")
  Assert.equal(vars[0x8015], 7, "the statistic id reads as one source byte")
  Assert.equal(vars[0x8016], 4, "course first places follow their source id")
  Assert.equal(vars[0x8017], 12, "mon jumps follow their source id")
  Assert.equal(vars[0x8018], 65535, "adding fans saturates at the source width")
  Assert.equal(owner:capture().statistics.fanCount, 0, "subtracting past zero floors the persisted fan count")
  Assert.deepEqual(run.instance.textArgs[1], {
    text = "pokeathlon_course_name",
    value = { value = "var", id = 0x8003 },
  })
end

return { tests = T }
