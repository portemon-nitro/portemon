-- Safari zone query commands lower to closed same-tick semantics
-- and execute against the safari service through the script runtime:
-- the facing-object query and removal, the challenge provenance
-- check, the IGT unlock snapshot, the zone enter/exit action, and
-- the PC empty-space count over the live mon owner.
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
  -- Both zone actions execute: entry opens the visit and exit
  -- finishes it, so no native closing or entrance script is left
  -- with an unsupported node on the personal path.
  local entry447 = assert(ScriptCommands.byOpcode[447])
  Assert.deepEqual(entry447.widths, { 1, 1 }, "opcode 447 consumes its source operands")
  Assert.equal(entry447.classification, "continue_same_tick", "opcode 447 retains its source timing")
  Assert.equal(entry447.feature, "safari", "opcode 447 belongs to the safari feature")
  Assert.equal(entry447.disposition, "supported", "opcode 447 executes both its enter and exit variants")
  Assert.isNil(entry447.deferredReason, "opcode 447 carries no deferral once entry executes")
  local entry507 = assert(ScriptCommands.byOpcode[507])
  Assert.deepEqual(entry507.widths, { 2 }, "opcode 507 consumes its source result operand")
  Assert.equal(entry507.classification, "continue_same_tick", "opcode 507 answers in the same tick")
  Assert.equal(entry507.disposition, "supported", "opcode 507 has a closed semantic lowering")
end

function T.safari_commands_lower_to_closed_semantics_and_verify_source_operands()
  local script, member, lowered = lower({
    command(447, { 0, 1 }),
    command(447, { 1, 0 }),
    command(719, { 0x8001, 0x8002 }),
    command(720, { 0x8003 }),
    command(791, { 1, 0x8004 }),
    command(792, {}),
    command(507, { 0x8005 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local items = lowered.items
  Assert.deepEqual(
    { items[1].op, items[1].action, items[1].areaSet },
    { "safari_zone_action", 0, 1 },
    "retail entry lowers to the executable zone action"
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
  Assert.deepEqual(
    { items[7].op, items[7].result },
    { "pc_empty_space", { value = "var", id = 0x8005 } },
    "the PC empty-space count lowers to its closed query node"
  )
  Assert.equal(items[8].op, "stop")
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
  Assert.equal(
    Runtime.executeNode(lowered.items[5], exitRun),
    Runtime.OUTCOME_CONTINUE,
    "a second compiled exit re-applies the exit state like the native command"
  )
  Assert.isFalse(zone:isActive(), "a second compiled exit leaves no live visit")
end

-- The lowered PC empty-space query counts every box slot of the live
-- mon owner, including the final slot of a nonactive box, never the
-- party, and mutates nothing while answering.
function T.pc_empty_space_counts_all_boxes_of_the_live_mon_owner()
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
  local Lcrng = require("libs.mons.src.gen4.Lcrng")
  local MonsSave = require("libs.mons.src.MonsSave")
  local Party = require("libs.mons.src.Party")
  local Boxes = require("libs.mons.src.Boxes")
  local catalog = CatalogFixture.makeCatalog()
  local service = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(
      Party.new():capture(),
      Lcrng.new(0x5A17B001):capture(),
      nil,
      { configuredCount = 2 }
    ),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0x5A17B002, catalog)
  local lead = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA", level = 5 }))
  Assert.isTrue(service:addMon(lead), "the party lead joins through the live mon owner")
  local stored = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE", level = 5 }))
  local updates = {}
  for box = 0, service:boxCount() - 1 do
    for slot = 0, Boxes.SLOTS_PER_BOX - 1 do
      if not (box == 1 and slot == Boxes.SLOTS_PER_BOX - 1) then
        updates[#updates + 1] = { box = box, slot = slot, mon = stored }
      end
    end
  end
  local preparation = assert(
    service:preparePcChanges(
      { partyRevision = service:partyRevision(), boxRevision = service:boxRevision() },
      { boxUpdates = updates }
    ),
    "filling every box slot but the last prepares through the live mon owner"
  )
  preparation.publish()
  Assert.isTrue(service:boxCount() >= 2, "the fixture owns multiple boxes of slots")
  Assert.isNil(service:boxMon(1, Boxes.SLOTS_PER_BOX - 1), "only the nonactive final slot is empty")

  local _, _, lowered = lower({
    command(507, { 0x8021 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local vars = {}
  local before = service:capture()
  local outcome = Runtime.executeNode(
    lowered.items[1],
    {
      instance = { scriptId = "field.pc-count", locals = {}, textArgs = {} },
      services = { mons = service, world = worldWith(vars) },
      semantics = RuntimeValues,
    }
  )
  Assert.equal(outcome, Runtime.OUTCOME_CONTINUE, "the PC count answers in the same tick")
  Assert.equal(vars[0x8021], 1, "exactly the one empty box slot counts, party excluded")
  Assert.deepEqual(service:capture(), before, "the PC count query mutates no mon state")
end

-- The compiled enter action drives the real script host into the zone
-- owner exactly once: a second enter refuses without resetting the
-- live counter, the guest set refuses before any admission effect,
-- and the compiled exit finishes the visit.
function T.compiled_entry_admits_once_and_guest_sets_refuse_before_effects()
  local SafariScriptHost = require("game.hgss.src.field.SafariScriptHost")
  local _, _, lowered = lower({
    command(447, { 0, 0 }),
    command(447, { 0, 1 }),
    command(447, { 1, 0 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local zone = serviceWithZone().zone
  local host = SafariScriptHost.new({
    safariZone = zone,
    beginSafariVisit = function(_, setId)
      Assert.equal(setId, 0, "only the personal set may be admitted by the visit boundary")
      return zone:begin(setId)
    end,
    finishSafariVisit = function()
      return zone:finish()
    end,
  })
  local run = {
    instance = { scriptId = "field.safari-entry", locals = {}, textArgs = {} },
    services = { safari = host, world = worldWith({}) },
    semantics = RuntimeValues,
  }
  Assert.equal(
    Runtime.executeNode(lowered.items[1], run),
    Runtime.OUTCOME_CONTINUE,
    "the compiled entry action continues in the same tick"
  )
  Assert.isTrue(zone:isActive(), "the compiled entry opens a live visit")
  Assert.equal(zone:safariBalls(), 30, "entry counts thirty safari balls")
  Assert.equal(zone:visitSteps(), 0, "entry zeroes the visit step counter")
  local visitId = zone:admitBattle().sessionId
  Assert.equal(
    Runtime.executeNode(lowered.items[1], run),
    Runtime.OUTCOME_CONTINUE,
    "a duplicate entry continues like the native entry command"
  )
  Assert.isTrue(zone:isActive(), "a duplicate entry keeps the live visit")
  Assert.equal(zone:safariBalls(), 30, "a duplicate entry re-arms thirty balls")
  Assert.equal(zone:admitBattle().sessionId, visitId, "a duplicate entry keeps the same visit identity")
  Assert.equal(
    Runtime.executeNode(lowered.items[3], run),
    Runtime.OUTCOME_CONTINUE,
    "the compiled exit action continues in the same tick"
  )
  Assert.isFalse(zone:isActive(), "the compiled exit finishes the visit")

  Assert.throws(function()
    return Runtime.executeNode(lowered.items[2], run)
  end)
  Assert.isFalse(zone:isActive(), "a guest set opens no visit")
  Assert.equal(zone:safariBalls(), 0, "a guest set counts no balls")
end

function T.area_customizer_launch_is_a_supported_blocking_task()
  local entry = assert(ScriptCommands.byOpcode[716])
  Assert.deepEqual(entry.widths, {}, "opcode 716 consumes no operands")
  Assert.equal(entry.feature, "safari", "opcode 716 belongs to the safari feature")
  Assert.equal(entry.disposition, "supported", "opcode 716 has a closed semantic lowering")
  Assert.equal(
    entry.classification,
    "yield_to_task",
    "opcode 716 blocks the foreground script on the native application"
  )
  local _, _, lowered = lower({
    command(716, {}),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  Assert.equal(lowered.items[1].op, "safari_area_customizer", "716 lowers to the area customizer task node")
  Assert.equal(lowered.items[2].op, "stop", "the customizer launch is followed by the restored field script")
end

function T.decoration_launch_is_a_supported_blocking_task()
  local entry = assert(ScriptCommands.byOpcode[717])
  Assert.deepEqual(entry.widths, { 2 }, "opcode 717 consumes its result variable pointer")
  Assert.equal(entry.feature, "safari", "opcode 717 belongs to the safari feature")
  Assert.equal(entry.disposition, "supported", "opcode 717 has a closed semantic lowering")
  Assert.equal(
    entry.classification,
    "yield_to_task",
    "opcode 717 blocks the foreground script on the arrangement application"
  )
  local _, _, lowered = lower({
    command(717, { 0x8011 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  Assert.equal(lowered.items[1].op, "safari_decoration", "717 lowers to the decoration task node")
  Assert.deepEqual(
    lowered.items[1].result,
    { value = "var", id = 0x8011 },
    "717 writes the placed object identity to its result variable"
  )
end

function T.object_name_buffer_and_placement_check_lower_and_execute()
  local nameEntry = assert(ScriptCommands.byOpcode[718])
  Assert.deepEqual(nameEntry.widths, { 1, 2 }, "opcode 718 consumes its buffer slot byte and value pointer")
  Assert.equal(nameEntry.feature, "safari", "opcode 718 belongs to the safari feature")
  Assert.equal(nameEntry.disposition, "supported", "opcode 718 has a closed semantic lowering")
  Assert.equal(nameEntry.classification, "continue_same_tick", "opcode 718 buffers in the same tick")
  local checkEntry = assert(ScriptCommands.byOpcode[721])
  Assert.deepEqual(checkEntry.widths, { 2 }, "opcode 721 consumes its result variable pointer")
  Assert.equal(checkEntry.feature, "safari", "opcode 721 belongs to the safari feature")
  Assert.equal(checkEntry.disposition, "supported", "opcode 721 has a closed semantic lowering")
  Assert.equal(checkEntry.classification, "continue_same_tick", "opcode 721 answers in the same tick")

  local script, member, lowered = lower({
    command(721, { 0x8011 }),
    command(718, { 0, 0x8012 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local items = lowered.items
  Assert.deepEqual(
    { items[1].op, items[1].result },
    { "safari_placement_check", { value = "var", id = 0x8011 } },
    "721 lowers to the placement preflight node"
  )
  Assert.deepEqual(
    { items[2].op, items[2].buffer, items[2].objectId },
    { "safari_object_name_buffer", 0, { value = "var", id = 0x8012 } },
    "718 lowers to the object-name buffer node reading its variable value"
  )
  local report = Verifier.verifyScript(items, script, member, lowered.omissions)
  Assert.isTrue(report.ok, "the verifier accepts the 718 and 721 operands")

  local calls = {}
  local service = {
    checkObjectPlacement = function(_)
      calls[#calls + 1] = { "checkObjectPlacement" }
      return 2
    end,
    bufferObjectName = function(_, slot, objectId)
      calls[#calls + 1] = { "bufferObjectName", slot, objectId }
    end,
  }
  local vars = { [0x8012] = 12 }
  local run = {
    instance = { scriptId = "field.safari-decoration", locals = {}, textArgs = {} },
    services = { safari = service, world = worldWith(vars) },
    semantics = RuntimeValues,
  }
  Assert.equal(Runtime.executeNode(items[1], run), Runtime.OUTCOME_CONTINUE, "721 continues in the same tick")
  Assert.equal(vars[0x8011], 2, "721 writes the preflight code to its result variable")
  Assert.equal(Runtime.executeNode(items[2], run), Runtime.OUTCOME_CONTINUE, "718 continues in the same tick")
  Assert.deepEqual(
    calls[2],
    { "bufferObjectName", 0, 12 },
    "718 buffers the name of the object its variable values"
  )
end

return { tests = T }
