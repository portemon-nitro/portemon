-- The photographer command (615) carries one immediate halfword through
-- lowering: the source waits like the other native launches, the literal
-- photo index crosses unchanged with no result reference, and an index
-- outside the authored rows or a variable-shaped operand is rejected
-- rather than becoming a capture.

local Assert = require("tests.support.Assert")
local CommandCatalog = require("romdump.src.digest.script.CommandCatalog")
local SemanticLowering = require("romdump.src.digest.script.SemanticLowering")
local ScriptCommands = require("romdump.src.catalog.hgss.script_commands")
local SourceCatalog = require("romdump.src.digest.script.SourceCatalog")
local Verifier = require("romdump.src.digest.script.Verifier")

local T = {}

local function command(operand)
  local widths = assert(CommandCatalog.widths(615))
  return { opcode = 615, operands = { { raw = operand, width = widths[1] } }, offset = 615 * 4 }
end

local function lower(commands)
  local script = { instructions = commands }
  local member = { member = 3, scripts = {}, movements = {} }
  local lowered = SemanticLowering.lowerScript(script, member, { stdCatalog = SourceCatalog.catalog() })
  return script, member, lowered
end

local function unsupportedPhoto(lowered)
  for _, node in ipairs(lowered.unsupported or {}) do
    if node.command == 615 then
      return true
    end
  end
  return false
end

function T.photographer_catalog_entry_keeps_its_immediate_width_and_native_wait_timing()
  local entry = assert(ScriptCommands.byOpcode[615], "opcode 615 is catalogued")
  Assert.equal(entry.name, "ScrCmd_CameronPhoto", "the source name is unchanged")
  Assert.deepEqual(entry.widths, { 2 }, "opcode 615 consumes one immediate halfword")
  Assert.equal(
    CommandCatalog.classification(615),
    CommandCatalog.NATIVE_WAIT,
    "the source command waits for the capture to return"
  )
  Assert.equal(entry.disposition, "supported", "opcode 615 has a closed semantic lowering")
end

function T.photographer_operands_lower_unchanged_for_every_authored_row_edge()
  for _, photoId in ipairs({ 0, 53, 92 }) do
    local script, member, lowered = lower({
      command(photoId),
      { opcode = 2, operands = {}, offset = 0x4000 },
    })
    local node = lowered.items[1]
    Assert.equal(node.op, "cameron_photo", "opcode 615 lowers to the photographer operation")
    Assert.equal(node.photoId, photoId, "the immediate photo index survives unchanged")
    Assert.isNil(node.result, "the source command publishes no result reference")
    Assert.isFalse(unsupportedPhoto(lowered), "a source-shaped command is never unsupported")
    local report = Verifier.verifyScript(lowered.items, script, member, lowered.omissions)
    Assert.isTrue(report.ok, "the photo " .. photoId .. " node verifies")
    Assert.isTrue(report.complete, "the lowered script verifies complete")
  end
end

function T.an_index_no_photo_row_carries_is_rejected_not_a_capture()
  local script, member, lowered = lower({
    command(93),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local rejected = unsupportedPhoto(lowered)
  if not rejected and lowered.items[1] ~= nil and lowered.items[1].op == "cameron_photo" then
    local report = Verifier.verifyScript(lowered.items, script, member, lowered.omissions)
    rejected = not report.ok
  end
  Assert.isTrue(rejected, "photo index 93 is rejected explicitly instead of opening a capture")
end

function T.a_variable_shaped_operand_is_rejected_not_read_variables()
  -- 0x4000 is the first numeric variable id: the retail command reads a
  -- literal halfword, so a variable-shaped operand can never be a photo.
  local script, member, lowered = lower({
    command(0x4000),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local node = lowered.items[1]
  Assert.isTrue(
    node == nil or node.op ~= "cameron_photo" or node.photoId == nil or type(node.photoId) ~= "number",
    "the variable-shaped operand never becomes a literal photo index"
  )
  local rejected = unsupportedPhoto(lowered)
  if not rejected and node ~= nil and node.op == "cameron_photo" then
    local report = Verifier.verifyScript(lowered.items, script, member, lowered.omissions)
    rejected = not report.ok
  end
  Assert.isTrue(rejected, "a variable-shaped operand is rejected instead of resolving a variable")
end

return { tests = T }
