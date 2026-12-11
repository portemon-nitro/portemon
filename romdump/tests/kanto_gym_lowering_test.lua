-- Lowering coverage for the Kanto gym mechanisms' own script commands and
-- Cerulean's surf-music flag write: each command keeps its source operand
-- class (raw bytes for the lock and can selectors, an output variable for
-- the can check), its own-tick or blocking return, and its typed semantic
-- node. Nothing here names a source opcode at runtime.

local Assert = require("tests.support.Assert")
local CommandCatalog = require("romdump.src.digest.script.CommandCatalog")
local SemanticLowering = require("romdump.src.digest.script.SemanticLowering")
local SourceCatalog = require("romdump.src.digest.script.SourceCatalog")

local T = {}

local function lowerSingle(opcode, operands)
  local widths = CommandCatalog.widths(opcode) or {}
  local raw = {}
  for index = 1, #widths do
    raw[index] = operands[index] ~= nil and operands[index] or 0
  end
  local lowered = SemanticLowering.lowerScript(
    { instructions = { { opcode = opcode, operands = raw, offset = 0 } } },
    { member = 778, scripts = {}, movements = {} },
    { stdCatalog = SourceCatalog.catalog() }
  )
  Assert.equal(#lowered.items, 1, "opcode " .. opcode .. " lowers to one step")
  return lowered.items[1]
end

-- One table-driven pass over every Kanto command: the varied dimension is
-- the opcode, and each row's operand shapes and tick class are the contract
-- the runtime dispatch below them relies on.
function T.kanto_commands_lower_with_their_source_operands_and_ticks()
  local cases = {
    {
      label = "vermilion init",
      opcode = 320,
      operands = {},
      op = "gym_init",
      kind = "vermilion",
      classification = "continue_same_tick",
      disposition = "supported",
    },
    {
      label = "fuchsia init",
      opcode = 330,
      operands = {},
      op = "gym_init",
      kind = "fuchsia",
      classification = "continue_same_tick",
    },
    {
      label = "viridian init",
      opcode = 331,
      operands = {},
      op = "gym_init",
      kind = "viridian",
      classification = "continue_same_tick",
    },
    {
      label = "vermilion lock",
      opcode = 321,
      operands = { 1, 0 },
      op = "gym_vermilion_lock",
      fields = { lockno = 1, relock = 0 },
      classification = "native_wait",
      secondOperands = { 0, 1 },
      secondFields = { lockno = 0, relock = 1 },
    },
    {
      label = "vermilion can check",
      opcode = 322,
      operands = { 7, 0x8001 },
      op = "gym_vermilion_can_check",
      fields = { canId = 7 },
      classification = "continue_same_tick",
    },
    {
      label = "vermilion resample",
      opcode = 323,
      operands = {},
      op = "gym_vermilion_resample",
      classification = "continue_same_tick",
    },
    {
      label = "lighthouse light-up",
      opcode = 459,
      operands = {},
      op = "lighthouse_light_up",
      classification = "native_wait",
      disposition = "supported",
    },
    {
      label = "cerulean surf-music flag",
      opcode = 814,
      operands = {},
      op = "set_flag",
      fields = { flag = "FLAG_UNK_99A" },
      classification = "continue_same_tick",
      disposition = "supported",
    },
  }
  for _, case in ipairs(cases) do
    local lowered = lowerSingle(case.opcode, case.operands)
    Assert.equal(lowered.op, case.op, case.label .. " lowers to its semantic node")
    if case.kind ~= nil then
      Assert.equal(lowered.kind, case.kind, case.label .. " installs its own kind")
    end
    if case.fields ~= nil then
      for field, expected in pairs(case.fields) do
        Assert.equal(lowered[field], expected, case.label .. " carries its source operand in " .. field)
      end
    end
    if case.secondOperands ~= nil then
      local second = lowerSingle(case.opcode, case.secondOperands)
      for field, expected in pairs(case.secondFields) do
        Assert.equal(second[field], expected, case.label .. " second draw carries " .. field)
      end
    end
    Assert.equal(
      CommandCatalog.classification(case.opcode),
      case.classification,
      case.label .. " keeps its tick class"
    )
    if case.disposition ~= nil then
      Assert.equal(CommandCatalog.disposition(case.opcode), case.disposition, case.label .. " stays supported")
    end
  end

  local check = lowerSingle(322, { 7, 0x8001 })
  Assert.equal(check.result.value, "var", "the can check writes its output variable")
  Assert.equal(check.result.id, 0x8001)
end

return { tests = T }
