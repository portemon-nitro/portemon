-- Safari zone query commands lower to closed same-tick semantics
-- and execute against the safari service through the script runtime:
-- the facing-object query and removal, the challenge provenance
-- check, and the IGT unlock snapshot. Opcode 447 is partial: the
-- exit variant (action one, every native closing script) lowers to
-- the executable zone action, while retail entry (action zero)
-- stays an explicit unsupported node until a live visit can save
-- and resolve honestly.
-- Source: src/scrcmd_c.c::ScrCmd_SafariZoneAction and
-- src/overlay_03/overlay_03_scrcmds.c for opcodes 447, 719, 720, 791,
-- and 792.

local Assert = require("tests.support.Assert")
local CommandCatalog = require("romdump.src.digest.script.CommandCatalog")
local Runtime = require("libs.script.src.Runtime")
local RuntimeValues = require("libs.hgss.src.script.RuntimeValues")
local SafariZone = require("libs.hgss.src.field.SafariZone")
local SafariZoneSave = require("libs.hgss.src.save.SafariZoneSave")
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
  local member = { member = 3, scripts = {}, movements = {} }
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

-- A safari service backed by the real zone owner over a party whose
-- lead is a provenanced Geodude challenge catch.
local function serviceWithZone()
  local bucket = SafariZoneSave.initial(0)
  bucket.unlockLevel = 1
  local zone = SafariZone.new({ saved = bucket, encounterData = { areas = {} }, objectData = {}, trainerId = 5 })
  local calls = {}
  local caught = {
    species = "GEODUDE",
    isEgg = false,
    origin = { trainerId = 5 },
    egg = { location = 0 },
    met = { location = 202 },
  }
  return {
    calls = calls,
    zone = zone,
    zoneAction = function(_, action, areaSet)
      calls[#calls + 1] = { "zoneAction", action, areaSet }
      if action == 0 then
        zone:begin(areaSet)
      else
        zone:finish()
      end
    end,
    challengeCompleted = function(_, stage)
      calls[#calls + 1] = { "challengeCompleted", stage }
      return zone:challengeCompleted(stage, { trainerId = 5, safariMapSection = 202, party = { caught } })
    end,
    updateIGT = function(_)
      calls[#calls + 1] = { "updateIGT" }
      zone:noteUnlockTime(240)
    end,
    facingObject = function(_)
      calls[#calls + 1] = { "facingObject" }
      return 7, 2
    end,
    removeFacingObject = function(_, index)
      calls[#calls + 1] = { "removeFacingObject", index }
    end,
  }
end

function T.safari_commands_are_catalogued_as_supported_same_tick_operations()
  local expected = {
    [719] = { 2, 2 },
    [720] = { 2 },
    [791] = { 1, 2 },
    [792] = {},
  }
  for opcode, widths in pairs(expected) do
    local entry = assert(ScriptCommands.byOpcode[opcode])
    Assert.deepEqual(entry.widths, widths, "opcode " .. opcode .. " consumes its source operands")
    Assert.equal(entry.classification, "continue_same_tick", "opcode " .. opcode .. " retains its source timing")
    Assert.equal(entry.feature, "safari", "opcode " .. opcode .. " belongs to the safari feature")
    Assert.equal(entry.disposition, "supported", "opcode " .. opcode .. " has a closed semantic lowering")
  end
  -- Opcode 447 is partial: the exit variant executes (every native
  -- closing script finishes through it), while retail entry stays
  -- deferred so no scripted entrance opens a visit the runtime
  -- cannot yet save, restore, or resolve topologically.
  local entry447 = assert(ScriptCommands.byOpcode[447])
  Assert.deepEqual(entry447.widths, { 1, 1 }, "opcode 447 consumes its source operands")
  Assert.equal(entry447.classification, "continue_same_tick", "opcode 447 retains its source timing")
  Assert.equal(entry447.feature, "safari", "opcode 447 belongs to the safari feature")
  Assert.equal(entry447.disposition, "partial", "opcode 447 executes only its exit variant")
  Assert.equal(entry447.deferredReason, "safari_visit_lifecycle", "opcode 447 names its deferral dependency")
end

function T.safari_commands_lower_to_closed_semantics_and_verify_source_operands()
  local script, member, lowered = lower({
    command(447, { 0, 1 }),
    command(447, { 1, 0 }),
    command(719, { 0x8001, 0x8002 }),
    command(720, { 0x8003 }),
    command(791, { 1, 0x8004 }),
    command(792, {}),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local items = lowered.items
  Assert.equal(items[1].op, "unsupported", "deferred retail entry lowers to the explicit unsupported node")
  Assert.equal(items[1].command, 447, "the unsupported node names opcode 447")
  Assert.isTrue(
    type(items[1].reason) == "string" and items[1].reason:find("safari_visit_lifecycle", 1, true) ~= nil,
    "the unsupported node attributes the safari deferral"
  )
  Assert.deepEqual({ items[2].op, items[2].action, items[2].areaSet }, { "safari_zone_action", 1, 0 })
  Assert.deepEqual(
    { items[3].op, items[3].resultId, items[3].resultIndex },
    { "safari_facing_object", { value = "var", id = 0x8001 }, { value = "var", id = 0x8002 } }
  )
  Assert.deepEqual({ items[4].op, items[4].objectIndex }, { "safari_remove_object", { value = "var", id = 0x8003 } })
  Assert.deepEqual(
    { items[5].op, items[5].stage, items[5].result },
    { "safari_challenge_check", 1, { value = "var", id = 0x8004 } }
  )
  Assert.equal(items[6].op, "safari_igt_update")
  Assert.equal(items[7].op, "stop")
  local report = Verifier.verifyScript(items, script, member, lowered.omissions)
  Assert.isTrue(report.ok, "the verifier accepts every translated operand and timing boundary")
end

function T.lowered_safari_commands_drive_the_zone_service()
  local _, _, lowered = lower({
    command(791, { 0, 0x8011 }),
    command(792, {}),
    command(719, { 0x8012, 0x8013 }),
    command(720, { 0x8014 }),
    command(447, { 1, 0 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  Assert.equal(
    lowered.items[5].op,
    "safari_zone_action",
    "the compiled exit variant lowers to the executable zone action"
  )
  local service = serviceWithZone()
  -- The headless visit begins through the zone owner directly; the
  -- retail opcode that would begin it stays deferred above.
  service.zone:begin(0)
  local vars = { [0x8014] = 2 }
  local run = {
    instance = { scriptId = "field.safari", locals = {}, textArgs = {} },
    services = { safari = service, world = worldWith(vars) },
    semantics = RuntimeValues,
  }
  for index = 1, 4 do
    Assert.equal(
      Runtime.executeNode(lowered.items[index], run),
      Runtime.OUTCOME_CONTINUE,
      "lowered safari step " .. index .. " continues in the same tick"
    )
  end
  Assert.equal(vars[0x8011], 1, "the provenanced challenge catch answers complete")
  Assert.equal(service.zone:capture().unlockTime, 240, "the IGT snapshot lands on the zone owner")
  Assert.equal(vars[0x8012], 7, "the facing query writes the object id")
  Assert.equal(vars[0x8013], 2, "the facing query writes the stored index")
  Assert.deepEqual(service.calls[4], { "removeFacingObject", 2 }, "the removal reads the stored index var")
  -- The compiled exit node executes against the real script host
  -- (not a hand-built node): lowering, runtime handler, host, and
  -- zone owner compose into one real finish of the headless visit.
  local SafariScriptHost = require("game.hgss.src.field.SafariScriptHost")
  local zone = service.zone
  local host = SafariScriptHost.new({
    safariZone = zone,
    finishSafariVisit = function()
      return zone:finish()
    end,
  })
  local exitRun = {
    instance = { scriptId = "field.safari-exit", locals = {}, textArgs = {} },
    services = { safari = host, world = worldWith(vars) },
    semantics = RuntimeValues,
  }
  Assert.equal(
    Runtime.executeNode(lowered.items[5], exitRun),
    Runtime.OUTCOME_CONTINUE,
    "the compiled exit action continues in the same tick"
  )
  Assert.isFalse(zone:isActive(), "the compiled exit action finishes the visit through the real host")
  local secondOk = pcall(function()
    return Runtime.executeNode(lowered.items[5], exitRun)
  end)
  Assert.isFalse(secondOk, "a second compiled exit refuses: the visit finished exactly once")
end

return { tests = T }
