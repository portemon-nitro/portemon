-- The chamber picture command lowers to one typed blocking node
-- carrying its authored puzzle byte, verifies as a task yield, and
-- rejects puzzle bytes outside the four authored boards before any
-- runtime task can open.
-- Source: src/field/scrcmd_pokemon_misc.c::ScrCmd_AlphPuzzle and
-- src/alph_puzzle.c (the four-board application behind overlay 110).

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

function T.the_puzzle_command_is_catalogued_as_a_supported_task_yield()
  local entry = assert(ScriptCommands.byOpcode[713])
  Assert.deepEqual(entry.widths, { 1 }, "the puzzle command consumes its one puzzle byte")
  Assert.equal(entry.classification, "yield_to_task", "the puzzle retains its source blocking wait")
  Assert.equal(entry.feature, "alph", "the puzzle belongs to the Alph feature")
  Assert.equal(entry.disposition, "supported", "the puzzle has a closed lowering")
end

function T.every_authored_puzzle_lowers_to_its_typed_node_and_verifies()
  for puzzleId = 0, 3 do
    local script, member, lowered = lower({
      command(713, { puzzleId }),
      { opcode = 2, operands = {}, offset = 0x4000 },
    })
    Assert.deepEqual(
      { lowered.items[1].op, lowered.items[1].puzzleId },
      { "alph_puzzle", puzzleId },
      "puzzle " .. puzzleId .. " lowers to its typed puzzle node"
    )
    Assert.equal(lowered.items[2].op, "stop", "the lowered puzzle is followed by the source terminator")
    local report = Verifier.verifyScript(lowered.items, script, member, lowered.omissions)
    Assert.isTrue(report.ok, "the verifier accepts puzzle " .. puzzleId .. " as a task yield")
  end
end

-- Puzzle bytes outside the authored four (the retail boundary byte
-- included, which its unchecked four-entry table cannot serve) never
-- produce a clean supported result: lowering refuses, lowers
-- unsupported, or verification fails.
function T.unauthored_puzzles_never_lower_cleanly()
  for _, operand in ipairs({ 4, 255, 0x8001 }) do
    local ok, script, member, lowered = pcall(lower, {
      command(713, { operand }),
      { opcode = 2, operands = {}, offset = 0x4000 },
    })
    if ok then
      local report = Verifier.verifyScript(lowered.items, script, member, lowered.omissions)
      local clean = report.ok
        and lowered.items[1] ~= nil
        and lowered.items[1].op == "alph_puzzle"
        and lowered.unsupported == nil
      Assert.isFalse(clean, "puzzle operand " .. operand .. " must not verify as a supported puzzle")
    end
  end
end

return { tests = T }
