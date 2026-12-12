-- The casino game command (780) retains its two source bytes through
-- lowering: the machine and city operands cross into the semantic node
-- unchanged, the command blocks like the other native waits, and a city
-- the source never sends is rejected rather than becoming a game mode.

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
  local script = { instructions = commands }
  local member = { member = 3, scripts = {}, movements = {} }
  local lowered = SemanticLowering.lowerScript(script, member, { stdCatalog = SourceCatalog.catalog() })
  return script, member, lowered
end

function T.casino_game_catalog_entry_keeps_its_source_widths_and_native_wait_timing()
  local entry = assert(ScriptCommands.byOpcode[780], "opcode 780 is catalogued")
  Assert.equal(entry.name, "ScrCmd_CasinoGame", "the source name is unchanged")
  Assert.deepEqual(entry.widths, { 1, 1 }, "opcode 780 consumes two source bytes")
  Assert.equal(
    CommandCatalog.classification(780),
    CommandCatalog.NATIVE_WAIT,
    "the source command waits on the launched application"
  )
  Assert.equal(entry.disposition, "supported", "opcode 780 has a closed semantic lowering")
end

function T.casino_game_operands_lower_unchanged_for_every_source_site_shape()
  -- The observed source shapes: the Goldenrod and Celadon machines ride
  -- machine zero in their own cities, and the machine rows carry every
  -- machine index in one city.
  for _, operands in ipairs({ { 0, 0 }, { 0, 1 }, { 11, 1 }, { 21, 0 } }) do
    local script, member, lowered = lower({
      command(780, operands),
      { opcode = 2, operands = {}, offset = 0x4000 },
    })
    local node = lowered.items[1]
    Assert.equal(node.op, "voltorb_flip", "opcode 780 lowers to the card game operation")
    Assert.equal(node.machine, operands[1], "the machine byte survives unchanged")
    Assert.equal(node.city, operands[2], "the city byte survives unchanged")
    Assert.isNil(node.result, "the source command publishes no result reference")
    Assert.equal(#lowered.unsupported, 0, "a source-shaped command is never unsupported")
    local report = Verifier.verifyScript(lowered.items, script, member, lowered.omissions)
    Assert.isTrue(report.ok, "the machine " .. operands[1] .. " city " .. operands[2] .. " node verifies")
    Assert.isTrue(report.complete, "the lowered script verifies complete")
  end
end

function T.a_city_the_source_never_sends_is_rejected_not_a_new_mode()
  local script, member, lowered = lower({
    command(780, { 0, 2 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local isCardGame = lowered.items[1] ~= nil and lowered.items[1].op == "voltorb_flip"
  local rejected = false
  if isCardGame then
    local report = Verifier.verifyScript(lowered.items, script, member, lowered.omissions)
    rejected = not report.ok
  else
    rejected = #lowered.unsupported > 0
  end
  Assert.isTrue(rejected, "city 2 is rejected explicitly instead of opening a distinct game")
end

return { tests = T }
