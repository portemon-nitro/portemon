-- The juice-stand script commands retain their source widths and lower
-- to semantic operations. Source reference: the retail ROM Dome stand
-- scripts (scr_seq_0122 scripts 019-021).

local Assert = require("tests.support.Assert")
local ScriptBinaryDecoder = require("romdump.src.digest.script.ScriptBinaryDecoder")
local ScriptCommands = require("romdump.src.catalog.hgss.script_commands")
local ScriptFixture = require("tests.support.ScriptFixture")
local SemanticLowering = require("romdump.src.digest.script.SemanticLowering")
local SourceCatalog = require("romdump.src.digest.script.SourceCatalog")

local T = {}

local WIDTHS = {
  [740] = { 2, 2 },
  [741] = { 2, 2, 2, 2 },
}

local function command(opcode, operands)
  local args = {}
  for index, width in ipairs(assert(WIDTHS[opcode])) do
    args[index] = { value = operands[index], width = width }
  end
  return { op = opcode, args = args }
end

local function sourceVar(id)
  return { value = "var", id = id }
end

local function decodeAndLower(instructions)
  local bytes = ScriptFixture.member({
    scripts = {
      { offset = 0x20, instructions = instructions },
    },
  })
  local member = assert(ScriptBinaryDecoder.parseMember(bytes, 0x124, "juice-stand-fixture", {}))
  local script = assert(member.scripts[0])
  local lowered = SemanticLowering.lowerScript(script, member, { stdCatalog = SourceCatalog.catalog() })
  return script, lowered
end

function T.juice_stand_commands_have_apricorn_timing_metadata_and_semantic_lowering()
  for _, opcode in ipairs({ 740, 741 }) do
    local entry = assert(ScriptCommands.byOpcode[opcode])
    Assert.equal(entry.disposition, "supported", "opcode " .. opcode .. " is implemented")
    Assert.equal(entry.feature, "apricorn", "opcode " .. opcode .. " belongs to the Apricorn feature")
    Assert.equal(
      entry.classification,
      opcode == 740 and "native_wait" or "continue_same_tick",
      "opcode " .. opcode .. " preserves source timing"
    )
  end

  local _, lowered = decodeAndLower({
    command(741, { 0x4007, 0x8000, 0x8001, 0x8002 }),
    command(740, { 0x8000, 0x8003 }),
    { op = 2, args = {} },
  })
  local items = lowered.items
  Assert.equal(#items, 3)
  Assert.deepEqual(items[1], {
    op = "juice_stand_offer",
    source = sourceVar(0x4007),
    juiceIndex = sourceVar(0x8000),
    price = sourceVar(0x8001),
    richness = sourceVar(0x8002),
    provenance = items[1].provenance,
  })
  Assert.deepEqual(items[2], {
    op = "juice_stand_launch",
    juiceIndex = sourceVar(0x8000),
    used = sourceVar(0x8003),
    provenance = items[2].provenance,
  })
  Assert.equal(items[3].op, "stop")
end

return { tests = T }
