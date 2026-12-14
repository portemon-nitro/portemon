-- The hidden-room inscription command lowers to one typed blocking node
-- carrying its authored clue byte, verifies as a task yield, and rejects
-- clue bytes outside the four authored inscriptions before any runtime
-- task can open.
-- Source: src/field/scrcmd_pokemon_misc.c::ScrCmd_OpenAlphHiddenRoom and
-- src/field/script_field_effects.c (Task_OpenAlphHiddenRoom).

local Assert = require("tests.support.Assert")
local CommandCatalog = require("romdump.src.digest.script.CommandCatalog")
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
  local member = { member = 39, scripts = {}, movements = {} }
  local lowered = SemanticLowering.lowerScript(script, member, { stdCatalog = SourceCatalog.catalog() })
  return script, member, lowered
end

function T.the_inscription_command_is_catalogued_as_a_supported_task_yield()
  local entry = assert(ScriptCommands.byOpcode[714])
  Assert.deepEqual(entry.widths, { 1 }, "the inscription command consumes its one clue byte")
  Assert.equal(entry.classification, "yield_to_task", "the inscription retains its source blocking wait")
  Assert.equal(entry.feature, "alph", "the inscription belongs to the Alph feature")
  Assert.equal(entry.disposition, "supported", "the inscription has a closed lowering")
end

function T.every_authored_clue_lowers_to_its_typed_node_and_verifies()
  for clueId = 0, 3 do
    local script, member, lowered = lower({
      command(714, { clueId }),
      { opcode = 2, operands = {}, offset = 0x4000 },
    })
    Assert.deepEqual(
      { lowered.items[1].op, lowered.items[1].clueId },
      { "alph_inscription", clueId },
      "clue " .. clueId .. " lowers to its typed inscription node"
    )
    Assert.equal(lowered.items[2].op, "stop", "the lowered inscription is followed by the source terminator")
    local report = Verifier.verifyScript(lowered.items, script, member, lowered.omissions)
    Assert.isTrue(report.ok, "the verifier accepts clue " .. clueId .. " as a task yield")
  end
end

-- Clue bytes outside the authored four (and variable-shaped operands,
-- which the source byte cannot carry) refuse at lowering itself,
-- mirroring the puzzle command: no supported inscription node and no
-- reliance on a downstream verifier or runtime assert to catch them.
function T.unauthored_clues_never_lower_cleanly()
  for _, operand in ipairs({ 4, 255, 0x8001 }) do
    local ok, script, member, lowered = pcall(lower, {
      command(714, { operand }),
      { opcode = 2, operands = {}, offset = 0x4000 },
    })
    if ok then
      Assert.isTrue(
        lowered.items[1] == nil
          or lowered.items[1].op ~= "alph_inscription"
          or (lowered.unsupported ~= nil and #lowered.unsupported > 0),
        "clue operand " .. operand .. " must refuse at lowering, not downstream"
      )
      local report = Verifier.verifyScript(lowered.items, script, member, lowered.omissions)
      local clean = report.ok
        and lowered.items[1] ~= nil
        and lowered.items[1].op == "alph_inscription"
        and lowered.unsupported == nil
      Assert.isFalse(clean, "clue operand " .. operand .. " must not verify as a supported inscription")
    end
  end
end

return { tests = T }
