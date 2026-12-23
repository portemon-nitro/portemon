-- Script translation pipeline tests: decode a synthetic member, lower,
-- structure, verify, and emit the DSL resource, with
-- deterministic emission and coverage accounting. No ROM required.

local Assert = require("tests.support.Assert")
local ScriptFixture = require("tests.support.ScriptFixture")
local ScriptBinaryDecoder = require("romdump.src.digest.script.ScriptBinaryDecoder")
local SemanticLowering = require("romdump.src.digest.script.SemanticLowering")
local Structurer = require("romdump.src.digest.script.Structurer")
local LuaEmitter = require("romdump.src.digest.script.LuaEmitter")
local Verifier = require("romdump.src.digest.script.Verifier")
local Coverage = require("romdump.src.digest.script.Coverage")
local ScriptCompiler = require("romdump.src.digest.script.ScriptCompiler")
local SourceCatalog = require("romdump.src.digest.script.SourceCatalog")
local CommandCatalog = require("romdump.src.digest.script.CommandCatalog")
local Narc = require("libs.nds.src.nitro.Narc")
local S = require("gen4.script")
local ScriptIdentity = require("libs.assets.src.ScriptIdentity")
local NarcBuilder = require("tests.support.NarcBuilder")

local T = {}

-- Script-cache invalidation is owned by the producer fingerprint: any edit
-- under romdump/src (including semantic-lowering changes) changes the
-- fingerprint and forces a full derived rebuild (producer_fingerprint_test +
-- cache_builder_test's forced-rebuild case). The old per-compiler
-- COMPILER_VERSION pin is gone with the constant.

local CATALOG = {
  sounds = { [1500] = "SEQ_SE_DP_SELECT" },
  flags = { [0x6A] = "FLAG_GOT_STARTER" },
  vars = { [0x8008] = "VAR_SPECIAL_x8008", [0x800C] = "VAR_SPECIAL_RESULT" },
  maps = {},
  spawns = { [5] = "SPAWN_GOLDENROD" },
}

local function loweredActorSteps(operands)
  local instructions = {}
  for index, operand in ipairs(operands) do
    instructions[index] = {
      opcode = 94,
      operands = { operand, "@0010" },
      offset = index * 4,
    }
  end
  local lowered = SemanticLowering.lowerScript(
    { instructions = instructions },
    { member = 1, scripts = {}, movements = { [0x10] = { actions = {} } } },
    { stdCatalog = SourceCatalog.catalog() }
  )
  return lowered.items
end

-- The lab-sign shape (member 843 script 9): PlaySE; LockAll; NPCMsg 97;
-- WaitButton; CloseMsg; ReleaseAll; End.
local function labSignMember()
  return ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 73, args = { { value = 1500, width = 2 } } },
          { op = 96, args = {} },
          { op = 45, args = { { value = 97, width = 1 } } },
          { op = 50, args = {} },
          { op = 53, args = {} },
          { op = 97, args = {} },
          { op = 2, args = {} },
        },
      },
    },
  })
end

local function translate(bytes, member, scriptIndex)
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, member, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[scriptIndex], ir, { stdCatalog = SourceCatalog.catalog() })
  local steps = Structurer.structure(lowered, scriptIndex)
  local function scrub(items)
    for _, item in ipairs(items) do
      if item.op == "if" then
        scrub(item.yes)
        scrub(item.no)
      end
      item.movementComplete = nil
      item.movementUnsupported = nil
      item.yieldsNextTick = nil
      item.sourceNotes = nil
    end
  end
  scrub(steps)
  local report = Verifier.verifyScript(steps, ir.scripts[scriptIndex], ir, lowered.omissions)
  return ir, steps, report
end

-- 1. The lab-sign sequence lowers to the canonical fold shape.
T["lab sign fold shape"] = function()
  local _, steps, report = translate(labSignMember(), 843, 0)
  local ops = {}
  for _, step in ipairs(steps) do
    ops[#ops + 1] = step.op
  end
  Assert.deepEqual(ops, { "play_sound", "lock_all", "say", "release_all", "yield_tick", "stop" })
  Assert.equal(steps[1].sound, "SEQ_SE_DP_SELECT")
  Assert.equal(steps[3].message, "msg.hgss.0543.00097")
  Assert.isTrue(report.complete)
end

T["opcode 609 lowers to the follower gate"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      { offset = 0x20, instructions = { { op = 609, args = {} }, { op = 2, args = {} } } },
    },
  })
  local _, steps, report = translate(bytes, 845, 0)
  Assert.equal(steps[1].op, "follower_reset_movement")
  Assert.isTrue(report.complete)
end

T["generated movement operands preserve local and player identities"] = function()
  local items = loweredActorSteps({ 0, 1, "obj_player", 255 })
  Assert.deepEqual(items[1].actor, { ref = "actor", mapIndex = 0 })
  Assert.deepEqual(items[2].actor, { ref = "actor", mapIndex = 1 })
  Assert.deepEqual(items[3].actor, { ref = "actor", special = "player" })
  Assert.deepEqual(items[4].actor, { ref = "actor", special = "player" })
end

T["generated movement operands preserve variable-backed map indices"] = function()
  local items = loweredActorSteps({ "VAR_SPECIAL_x8007" })
  Assert.deepEqual(items[1].actor, {
    ref = "actor",
    mapIndex = { id = "VAR_SPECIAL_x8007", value = "var" },
  })
end

T["set object movement type lowers the semantic source type"] = function()
  local ir = {
    instructions = {
      {
        opcode = 340,
        operands = { { raw = 7 }, { raw = 3 } },
        offset = 0x20,
      },
    },
    scripts = {},
    movements = {},
  }
  ir.scripts[0] = { label = 0x20, instructions = ir.instructions }
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  local step = lowered.items[1]
  Assert.equal(step.op, "set_object_movement_type")
  Assert.deepEqual(step.actor, { ref = "actor", mapIndex = 7 })
  Assert.equal(step.movementType, "wander_around")
  Assert.isFalse(step.movementType == "3")
end

T["set object movement type rejects an invalid source selector"] = function()
  local ir = {
    instructions = {
      {
        opcode = 340,
        operands = { { raw = 7 }, { raw = 57 } },
        offset = 0x24,
      },
    },
    scripts = {},
    movements = {},
  }
  ir.scripts[0] = { label = 0x24, instructions = ir.instructions }
  local err = Assert.throws(function()
    SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  end)
  Assert.equal(err.code, "SCRIPT_UNKNOWN_OBJECT_MOVEMENT")
  Assert.equal(err.context.sourceOffset, 0x24)
  Assert.equal(err.context.opcode, 340)
  Assert.equal(err.context.movement, 57)
end

-- 2. Member-bundle emission is deterministic and byte-stable, the bundle
-- keeps the compiled steps in source order with their direct facts and the
-- member coverage record, and the resource validates.
T["member bundle emitter determinism and validation"] = function()
  local _, steps, report = translate(labSignMember(), 843, 0)
  local resource =
    { api = 1, id = "vanilla.hgss.scr_seq.0843.script_009", metadata = { generated = true }, steps = steps }
  local member = {
    memberId = 843,
    resources = {
      {
        id = resource.id,
        scriptIndex = 0,
        resource = resource,
        directDependencies = { audioSequences = {}, scriptTargets = {}, assetNeeds = {} },
      },
    },
    coverage = {
      source = { repository = "portemon", romSha1 = "rom-sha" },
      totals = {
        members = 1,
        scripts = 1,
        reachableInstructions = 1,
        supportedInstructions = 1,
        unsupportedInstructions = 0,
        malformedInstructions = 0,
      },
      opcodes = {},
      scripts = {},
    },
  }
  Assert.equal(LuaEmitter.emitMember(member), LuaEmitter.emitMember(member))
  local text = LuaEmitter.emitMember(member)
  Assert.equal(text:sub(-1), "\n")
  Assert.isTrue(text:find("Generated script member", 1, true) ~= nil)
  Assert.isTrue(text:find("msg.hgss.0543.00097", 1, true) ~= nil)
  Assert.isTrue(text:find('require("gen4.script")', 1, true) ~= nil)
  Assert.isTrue(
    text:find("metadata = { generated = true }", 1, true) ~= nil,
    "a generated script carries only the generated discriminator"
  )
  Assert.isNil(text:find("sourceHash", 1, true), "a member bundle stores no resource hash")
  local ok, validateErr = S.validate(resource)
  Assert.isTrue(ok, tostring(validateErr))
end

T["member emitter shares repeated step graphs across distinct resources"] = function()
  local steps = {}
  for index = 1, 300 do
    steps[index] = { op = "alias_step", marker = string.format("source-step-%03d", index), value = index }
  end
  local resources = {}
  for scriptIndex = 0, 255 do
    local id = string.format("vanilla.hgss.scr_seq.0145.script_%03d", scriptIndex)
    resources[#resources + 1] = {
      id = id,
      scriptIndex = scriptIndex,
      resource = { api = 1, id = id, steps = steps },
      directDependencies = { audioSequences = {}, scriptTargets = {}, assetNeeds = {} },
    }
  end
  local text = LuaEmitter.emitMember({ resources = resources, coverage = { scripts = {} } })
  local chunk, parseErr = loadstring(text, "alias-member")
  Assert.notNil(chunk, parseErr)
  setfenv(chunk, { require = require })
  local bundle = chunk()
  Assert.equal(#bundle.scripts, 256)
  for index, script in ipairs(bundle.scripts) do
    Assert.equal(script.id, resources[index].id)
    Assert.equal(#script.steps, 300)
    Assert.equal(script.steps, bundle.scripts[1].steps, "each resource must preserve the shared source graph")
  end
end

T["retained compiler uses injected hashing and counts coverage once"] = function()
  local member = ScriptFixture.member({
    scripts = {
      { offset = 0x20, instructions = { { op = 2, args = {} } } },
    },
  })
  local archiveBytes = NarcBuilder.build({ member, member })
  local archive = assert(Narc.open(archiveBytes, "synthetic scripts"))
  local romFs = {
    _version = "heartgold",
    _metadata = { sha1 = "rom-sha" },
    version = function()
      return "heartgold"
    end,
    metadata = function()
      return { sha1 = "rom-sha" }
    end,
    resolvedNarc = function()
      return { symbol = "scr_seq", alias = "field_scripts", narcId = 1, fileId = 7, path = "scr_seq.narc" }
    end,
    read = function(_, fileId)
      Assert.equal(fileId, 7)
      return "archive-bytes"
    end,
    openNarc = function(_, alias)
      Assert.equal(alias, "field_scripts")
      return archive
    end,
  } --[[@as RomFs]]
  local bundle = ScriptCompiler.compile(romFs, function()
    return "archive-hash"
  end, function()
    return "injected-dependency-hash"
  end)

  Assert.equal(bundle.index.generation, "injected-dependency-hash")
  Assert.equal(bundle.coverageRecord.totals.members, 2)
  Assert.equal(bundle.coverageRecord.totals.scripts, 2)
  Assert.equal(#bundle.coverageRecord.scripts, 2)
  Assert.equal(bundle.memberCoverage[0].totals.members, 1)
  Assert.equal(bundle.memberCoverage[1].totals.members, 1)
end

-- 3. An unsupported instruction (e.g. ChatotHasCry) makes the script
-- partial with an explicit unsupported node.
T["unsupported instructions stay explicit"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 89, args = { { value = 1, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.equal(#lowered.unsupported, 1)
  Assert.equal(lowered.unsupported[1].command, 89)
  Assert.equal(lowered.unsupported[1].originalName, "ScrCmd_ChatotHasCry")
  local report = Verifier.verifyScript(Structurer.structure(lowered, 0), ir.scripts[0], ir, lowered.omissions)
  Assert.isFalse(report.complete)
  Assert.equal(report.unsupportedCount, 1)
end

-- 4. The coverage record aggregates occurrence counts with the pinned names.
T["coverage record counts opcodes"] = function()
  local ir =
    assert(ScriptBinaryDecoder.parseMember(labSignMember(), 843, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  local steps = Structurer.structure(lowered, 0)
  local report = Verifier.verifyScript(steps, ir.scripts[0], ir, lowered.omissions)
  local record = Coverage.record(ir, {
    [0] = { script = ir.scripts[0], resource = { id = "x" }, report = report },
  }, { repository = "portemon", romSha1 = "rom-sha" })
  Assert.equal(record.totals.scripts, 1)
  Assert.equal(record.totals.reachableInstructions, 7)
  Assert.equal(record.opcodes[73].name, "ScrCmd_PlaySE")
  Assert.equal(record.opcodes[73].occurrences, 1)
  Assert.equal(record.opcodes[45].name, "ScrCmd_NPCMsg")
  Assert.equal(record.scripts[1].status, "complete")
  Assert.isTrue(Coverage.markdown(record):find("ScrCmd_PlaySE", 1, true) ~= nil)
end

-- 5. The std catalog resolves CallStd operands to common.<name> ids.
T["call std resolves common ids"] = function()
  local catalog = SourceCatalog.catalog()
  local name = SourceCatalog.commonPublicId(catalog, 0x30A)
  Assert.isTrue(name == "common.std_" .. tostring(0x30A) or name:match("^common%.") ~= nil)
  Assert.equal(catalog.locate(2000).member, 3)
  Assert.equal(catalog.locate(2000).scriptIndex, 0)
end

-- 6. A conditional call is never peeled into a branch region: the emitted
-- program keeps the structured if wrapping the call.
T["call_if stays a structured call"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          -- 0x20: compare (6 bytes) -> 0x26
          { op = 17, args = { { value = 1, width = 2 }, { value = 2, width = 2 } } },
          -- 0x26: CallIf (7 bytes) -> 0x2D, target 0x33 (the subroutine entry)
          { op = 29, args = { { value = 1, width = 1 }, { target = 0x33, width = 4 } } },
          -- 0x2D: SetFlag (4 bytes) -> 0x31
          { op = 30, args = { { value = 3, width = 2 } } },
          -- 0x31: End (2 bytes) -> 0x33
          { op = 2, args = {} },
          -- 0x33: subroutine entry (branch target label), SetFlag (4) -> 0x37
          { op = 30, args = { { value = 4, width = 2 } } },
          -- 0x37: Return (2 bytes) -> 0x39
          { op = 27, args = {} },
        },
      },
    },
  })
  local _, steps = translate(bytes, 5, 0)
  local function walk(list, depth, out)
    for _, step in ipairs(list) do
      if step.op == "if" then
        walk(step.yes, depth + 1, out)
        walk(step.no, depth + 1, out)
      else
        out[#out + 1] = { op = step.op, target = step.target, depth = depth }
      end
    end
  end
  local flat = {}
  walk(steps, 0, flat)
  local callSeen = false
  for _, entry in ipairs(flat) do
    if entry.op == "call" then
      callSeen = true
      Assert.equal(entry.depth, 1, "the conditional call sits inside one if")
    end
  end
  Assert.isTrue(callSeen, "the conditional call survives as a call")
end

-- 7. A label on the second instruction of a candidate fold keeps the
-- instructions separate: jumping into the fold's interior must not execute
-- the folded head.
T["fold respects interior labels"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          -- 0x20: Call (6 bytes) -> 0x26, target 0x2C (labels the GoToIf;
          -- Call never terminates the walk, so the compare at 0x26 stays
          -- reachable too -- unlike an unconditional GoTo, which redirects
          -- permanently and would leave 0x26 dead).
          { op = 26, args = { { target = 0x2C, width = 4 } } },
          -- 0x26: compare (6 bytes) -> 0x2C
          { op = 17, args = { { value = 1, width = 2 }, { value = 2, width = 2 } } },
          -- 0x2C: GoToIf (7 bytes) -> 0x33, target 0x44 (labeled entry)
          { op = 28, args = { { value = 1, width = 1 }, { target = 0x3A, width = 4 } } },
          -- 0x33: NPCMsg (3 bytes) -> 0x36
          { op = 45, args = { { value = 97, width = 1 } } },
          -- 0x36: WaitButton (2) -> 0x38
          { op = 50, args = {} },
          -- 0x38: CloseMsg (2) -> 0x3A
          { op = 53, args = {} },
          -- 0x3A: End (2) -> 0x3C
          { op = 2, args = {} },
          -- 0x3C: Goto (6) -> 0x42, target 0x42
          { op = 22, args = { { target = 0x42, width = 4 } } },
          -- 0x42: End (2) -> 0x44
          { op = 2, args = {} },
        },
      },
    },
  })
  local _, steps = translate(bytes, 5, 0)
  -- The compare and the GoToIf stay separate instructions; the label owns
  -- the branch alone.
  local ops = {}
  local function walk(list)
    for _, step in ipairs(list) do
      if step.op == "if" then
        walk(step.yes)
        walk(step.no)
      else
        ops[#ops + 1] = step.op
      end
    end
  end
  walk(steps)
  Assert.isTrue(ops[2] == "compare" or ops[3] == "compare", "the compare survives as its own instruction")
  local controlSeen = false
  for _, op in ipairs(ops) do
    if op == "goto_if" or op == "goto_compared" then
      controlSeen = true
    end
  end
  Assert.isTrue(controlSeen, "the labeled branch survives as its own control node")
end

-- 8. MovePersonFacing (opcode 339) emits position then facing: the facing
-- side effect is a canonical operation, never diagnostic data.
T["move person facing emits position and facing"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          {
            op = 339,
            args = {
              { value = 2, width = 2 },
              { value = 684, width = 2 },
              { value = 393, width = 2 },
              { value = 0, width = 2 },
              { value = 0, width = 2 },
            },
          },
          { op = 2, args = {} },
        },
      },
    },
  })
  local _, steps = translate(bytes, 5, 0)
  Assert.equal(steps[1].op, "set_object_position")
  Assert.equal(steps[2].op, "set_object_facing")
  Assert.equal(steps[2].direction, "north")
  Assert.isNil(steps[1].sourceFacing, "no diagnostic facing field survives")

  -- ScrCmd_MovePersonFacing (src/scrcmd_c.c) reads its operands in the order
  -- objectId, x, y, z, direction -- the ground-plane Z field is the fourth
  -- operand and the height is the third, even though the assembly macro
  -- names its own third parameter "z" and fourth "y". The lowering must
  -- follow the engine's read order, not the macro's cosmetic parameter
  -- names, or a stationary NPC gets placed one axis off from every other
  -- source of ground coordinates.
  Assert.equal(steps[1].fieldX, 684, "field X is the second operand")
  Assert.equal(steps[1].fieldZ, 0, "field Z is the fourth operand, not the third")
  Assert.equal(steps[1].worldY, 393, "world Y (height) is the third operand, not the fourth")
end

-- 9. The verifier runs on the final structured program: a scrub that strips
-- a step's provenance leaves the source instruction uncovered and fails.
T["verifier catches post-lowering damage"] = function()
  local bytes = labSignMember()
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 843, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  local steps = Structurer.structure(lowered, 0)
  steps[3].provenance = nil -- the say's coverage vanishes
  local report = Verifier.verifyScript(steps, ir.scripts[0], ir, lowered.omissions)
  Assert.isFalse(report.ok, "the verifier sees the final program")
end

-- 10. Every emitted step retains its source provenance: the emitted text of
-- a translated script covers every reachable instruction offset.
T["emitted steps keep provenance"] = function()
  local _, steps, report = translate(labSignMember(), 843, 0)
  Assert.isTrue(report.ok)
  for i, step in ipairs(steps) do
    if step.op ~= "label" and step.op ~= "yield_tick" then
      Assert.notNil(step.provenance, "step " .. i .. " (" .. step.op .. ") keeps provenance")
      Assert.isTrue(#step.provenance.offsets > 0)
    end
  end
end

-- 11. The touchscreen visibility and list-menu builder commands lower to
-- their own semantic operations. GetMenuChoice is an independent asynchronous
-- contextual-provider request.
T["field menu commands lower with exact semantics"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 746, args = {} },
          { op = 747, args = {} },
          { op = 748, args = { { value = 0x4001, width = 2 } } },
          {
            op = 749,
            args = {
              { value = 17, width = 1 },
              { value = 5, width = 1 },
              { value = 2, width = 1 },
              { value = 1, width = 1 },
              { value = 0x4002, width = 2 },
            },
          },
          {
            op = 750,
            args = {
              { value = 9, width = 1 },
              { value = 8, width = 1 },
              { value = 7, width = 1 },
              { value = 0, width = 1 },
              { value = 0x4003, width = 2 },
            },
          },
          {
            op = 751,
            args = {
              { value = 0x4004, width = 2 },
              { value = 0x00FF, width = 2 },
              { value = 0x8005, width = 2 },
            },
          },
          { op = 752, args = {} },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.equal(lowered.items[1].op, "set_auxiliary_ui_visible")
  Assert.isFalse(lowered.items[1].visible)
  Assert.equal(lowered.items[2].op, "set_auxiliary_ui_visible")
  Assert.isTrue(lowered.items[2].visible)
  Assert.equal(lowered.items[3].op, "context_choice")
  Assert.deepEqual(lowered.items[3].result, { value = "var", id = "VAR_0x4001" })
  Assert.equal(#lowered.unsupported, 0)
  -- The list family carries no cancellation value: B selects the last row
  -- at runtime (the mart Buy/Sell/Cancel menu's Cancel row), so only the
  -- multichoice family below keeps the source -2 cancellation result.
  Assert.deepEqual(lowered.items[4], {
    op = "menu_begin",
    messageSource = "standard",
    initialCursor = 2,
    cancellable = true,
    result = { value = "var", id = "VAR_0x4002" },
    provenance = { offsets = { 40 }, opcodes = { 749 } },
  })
  Assert.deepEqual(lowered.items[5], {
    op = "menu_begin",
    messageSource = { kind = "script", bank = 543 },
    initialCursor = 7,
    cancellable = false,
    result = { value = "var", id = "VAR_0x4003" },
    provenance = { offsets = { 48 }, opcodes = { 750 } },
  })
  Assert.deepEqual(lowered.items[6], {
    op = "menu_add",
    messageId = { value = "var", id = "VAR_0x4004" },
    vanillaMetadata = 0x00FF,
    value = { value = "var", id = "VAR_0x8005" },
    provenance = { offsets = { 56 }, opcodes = { 751 } },
  })
  Assert.deepEqual(lowered.items[7], {
    op = "menu_exec",
    provenance = { offsets = { 64 }, opcodes = { 752 } },
  })
end

-- The corpus verifier must recognize every supported field-menu lowering as
-- an intentional semantic operation rather than treating it as an uncovered
-- source instruction.
T["field menu operations verify as supported"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 746, args = {} },
          { op = 747, args = {} },
          { op = 748, args = { { value = 0x4001, width = 2 } } },
          {
            op = 749,
            args = {
              { value = 17, width = 1 },
              { value = 5, width = 1 },
              { value = 2, width = 1 },
              { value = 1, width = 1 },
              { value = 0x4002, width = 2 },
            },
          },
          {
            op = 750,
            args = {
              { value = 9, width = 1 },
              { value = 8, width = 1 },
              { value = 7, width = 1 },
              { value = 0, width = 1 },
              { value = 0x4003, width = 2 },
            },
          },
          {
            op = 751,
            args = { { value = 0x4004, width = 2 }, { value = 0x00FF, width = 2 }, { value = 0x8005, width = 2 } },
          },
          { op = 752, args = {} },
          { op = 2, args = {} },
        },
      },
    },
  })
  local _, _, report = translate(bytes, 5, 0)

  Assert.isTrue(
    report.ok,
    report.problems[1] and report.problems[1].message or "field-menu operations are verifier-supported"
  )
  Assert.equal(report.unsupportedCount, 0)
end

-- Source multichoice (ScrCmd_Multichoice*) is the foreground framed family,
-- not the touchscreen list family: Script_CreateMenuFromArgs reads four bytes
-- of native geometry then the result halfword, and the item operands are the
-- immediate message id and result byte that ScriptMenu_AddItem stores as is.
T["source multichoice commands lower with native geometry and immediate operands"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          {
            op = 64,
            args = {
              { value = 17, width = 1 },
              { value = 3, width = 1 },
              { value = 1, width = 1 },
              { value = 1, width = 1 },
              { value = 0x4002, width = 2 },
            },
          },
          { op = 841, args = { { value = 1, width = 1 } } },
          { op = 66, args = { { value = 200, width = 1 }, { value = 255, width = 1 } } },
          { op = 66, args = { { value = 7, width = 1 }, { value = 0, width = 1 } } },
          { op = 67, args = {} },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.equal(#lowered.unsupported, 0)
  Assert.deepEqual(lowered.items[1], {
    op = "menu_begin",
    kind = "multichoice",
    tileX = 17,
    tileY = 3,
    messageSource = "standard",
    initialCursor = 1,
    cancellable = true,
    cancelValue = 0xFFFE,
    result = { value = "var", id = "VAR_0x4002" },
    provenance = { offsets = { 32 }, opcodes = { 64 } },
  })
  Assert.deepEqual(lowered.items[2], {
    op = "menu_anchor_right",
    enabled = true,
    provenance = { offsets = { 40 }, opcodes = { 841 } },
  })
  Assert.deepEqual(lowered.items[3], {
    op = "menu_add",
    messageId = 200,
    value = 255,
    provenance = { offsets = { 43 }, opcodes = { 66 } },
  })
  Assert.deepEqual(lowered.items[4], {
    op = "menu_add",
    messageId = 7,
    value = 0,
    provenance = { offsets = { 47 }, opcodes = { 66 } },
  })
  Assert.deepEqual(lowered.items[5], {
    op = "menu_exec",
    provenance = { offsets = { 51 }, opcodes = { 67 } },
  })
end

-- The same family resolves labels from the current script bank (65) instead of
-- the standard message data, and each source return value keeps its own
-- execution boundary: init and the anchor request a later tick, item add stays
-- on the current tick, and exec waits for the source result variable.
T["source multichoice commands classify with their source timing"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          {
            op = 65,
            args = {
              { value = 31, width = 1 },
              { value = 6, width = 1 },
              { value = 0, width = 1 },
              { value = 0, width = 1 },
              { value = 0x4003, width = 2 },
            },
          },
          { op = 841, args = { { value = 0, width = 1 } } },
          { op = 66, args = { { value = 8, width = 1 }, { value = 1, width = 1 } } },
          { op = 67, args = {} },
          { op = 2, args = {} },
        },
      },
    },
  })
  Assert.equal(CommandCatalog.classification(64), CommandCatalog.YIELD)
  Assert.equal(CommandCatalog.classification(65), CommandCatalog.YIELD)
  Assert.equal(CommandCatalog.classification(66), CommandCatalog.CONTINUE)
  Assert.equal(CommandCatalog.classification(67), CommandCatalog.NATIVE_WAIT)
  Assert.equal(CommandCatalog.classification(841), CommandCatalog.YIELD)

  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.equal(#lowered.unsupported, 0)
  Assert.equal(lowered.items[1].messageSource.kind, "script")
  Assert.equal(lowered.items[1].messageSource.bank, 543)
  Assert.isFalse(lowered.items[1].cancellable)
  Assert.isFalse(lowered.items[2].enabled)
  local report = Verifier.verifyScript(Structurer.structure(lowered, 0), ir.scripts[0], ir, lowered.omissions)
  Assert.equal(report.unsupportedCount, 0)
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "source multichoice must verify")
  Assert.isTrue(report.complete)
end

-- 12. Opcodes 55-61 carry their execution classifications (runtime support
-- lands atomically with each; 61 is the std_signpost context end).
T["signpost 55-61 classify as supported"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          {
            op = 55,
            args = {
              { value = 0, width = 1 },
              { value = 1, width = 1 },
              { value = 4, width = 2 },
              { value = 0x8008, width = 2 },
            },
          },
          { op = 56, args = { { value = 2, width = 1 }, { value = 0, width = 2 } } },
          { op = 57, args = { { value = 3, width = 1 } } },
          { op = 58, args = {} },
          { op = 59, args = { { value = 0, width = 1 }, { value = 0x8008, width = 2 } } },
          { op = 60, args = { { value = 0x8008, width = 2 } } },
          { op = 61, args = {} },
          { op = 2, args = {} },
        },
      },
    },
  })
  for opcode = 55, 61 do
    Assert.isTrue(CommandCatalog.SUPPORTED[opcode], "opcode " .. opcode .. " is not marked supported")
  end
  Assert.equal(CommandCatalog.classification(55), CommandCatalog.YIELD)
  Assert.equal(CommandCatalog.classification(56), CommandCatalog.YIELD)
  Assert.equal(CommandCatalog.classification(57), CommandCatalog.YIELD)
  Assert.equal(CommandCatalog.classification(58), CommandCatalog.NATIVE_WAIT)
  Assert.equal(CommandCatalog.classification(59), CommandCatalog.NATIVE_WAIT)
  Assert.equal(CommandCatalog.classification(60), CommandCatalog.NATIVE_WAIT)
  Assert.equal(CommandCatalog.classification(61), CommandCatalog.STOP)
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.equal(#lowered.unsupported, 0)
  local report = Verifier.verifyScript(Structurer.structure(lowered, 0), ir.scripts[0], ir, lowered.omissions)
  Assert.equal(report.unsupportedCount, 0)
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "signpost 55-61 must verify")
  Assert.isTrue(report.complete)
end

-- 14. Opcode 57 (SetSignpostAction) lowers its raw command code 0..4 to the
-- exact semantic command enum, and opcode 58 (WaitSignpostAction) lowers to
-- the canonical wait node with no operands. Both verify as supported with
-- provenance; unknown codes >= 5 are malformed source and never default to
-- nop.
T["set signpost action and wait signpost action lower to canonical nodes"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 57, args = { { value = 0, width = 1 } } },
          { op = 57, args = { { value = 1, width = 1 } } },
          { op = 57, args = { { value = 2, width = 1 } } },
          { op = 57, args = { { value = 3, width = 1 } } },
          { op = 57, args = { { value = 4, width = 1 } } },
          { op = 58, args = {} },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  local commands = { "nop", "show", "wipe_out", "wipe_in", "hide" }
  for index, command in ipairs(commands) do
    Assert.deepEqual(lowered.items[index], {
      op = "signpost_command",
      command = command,
      provenance = { offsets = { 32 + (index - 1) * 3 }, opcodes = { 57 } },
    }, "raw command " .. (index - 1) .. " must lower to " .. command)
  end
  Assert.deepEqual(lowered.items[6], {
    op = "wait_signpost_action",
    provenance = { offsets = { 47 }, opcodes = { 58 } },
  })
  local report = Verifier.verifyScript(Structurer.structure(lowered, 0), ir.scripts[0], ir, lowered.omissions)
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "signpost 57/58 must verify")
  Assert.equal(report.unsupportedCount, 0)
  Assert.isTrue(report.complete)
end

-- 15. A raw SetSignpostAction command outside the pinned 0..4 range is
-- malformed source: lowering raises instead of defaulting to nop.
T["unknown signpost action command is malformed source"] = function()
  for _, raw in ipairs({ 5, 255 }) do
    local bytes = ScriptFixture.member({
      scripts = {
        {
          offset = 0x20,
          instructions = {
            { op = 57, args = { { value = raw, width = 1 } } },
            { op = 2, args = {} },
          },
        },
      },
    })
    local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
    local ok, err = pcall(SemanticLowering.lowerScript, ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
    Assert.isFalse(ok, "raw command " .. raw .. " must not lower silently")
    Assert.isTrue(
      tostring(err):find("signpost command", 1, true) ~= nil,
      "the malformed-command error names the signpost command, got: " .. tostring(err)
    )
  end
end

-- 17. Opcode 61 (ScrCmd_ReopenStartMenuOnEnd, the std_signpost context end): no operands,
-- ends the script context and requests the Start Menu reopen hook. It
-- lowers to the canonical terminal request_start_menu node and verifies as
-- a stop-classified supported translation, never an unsupported node.
T["request start menu (61) lowers to the canonical terminal node"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 61, args = {} },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.deepEqual(lowered.items[1], {
    op = "request_start_menu",
    provenance = { offsets = { 32 }, opcodes = { 61 } },
  })
  local report = Verifier.verifyScript(Structurer.structure(lowered, 0), ir.scripts[0], ir, lowered.omissions)
  Assert.equal(report.unsupportedCount, 0)
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "opcode 61 must verify")
  Assert.isTrue(report.complete)
end

-- 16. Opcode 59 (TrainerTips) lowers to the canonical typed-print node with
-- the member's message bank resolved and the raw result var preserved;
-- opcode 60 (WaitSignpost) lowers to the canonical wait node with its result
-- var. Both keep provenance and verify as supported blocking translations.
T["trainer tips and wait signpost lower to canonical nodes"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          -- TrainerTips: message, resultVar.
          { op = 59, args = { { value = 0, width = 1 }, { value = 0x8008, width = 2 } } },
          -- WaitSignpost: resultVar.
          { op = 60, args = { { value = 0x8008, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.deepEqual(lowered.items[1], {
    op = "trainer_tips_print",
    message = { message = "external", bank = 543, id = 0 },
    result = { value = "var", id = "VAR_SPECIAL_x8008" },
    provenance = { offsets = { 32 }, opcodes = { 59 } },
  })
  Assert.deepEqual(lowered.items[2], {
    op = "wait_signpost",
    result = { value = "var", id = "VAR_SPECIAL_x8008" },
    provenance = { offsets = { 37 }, opcodes = { 60 } },
  })
  local report = Verifier.verifyScript(Structurer.structure(lowered, 0), ir.scripts[0], ir, lowered.omissions)
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "signpost 59/60 must verify")
  Assert.equal(report.unsupportedCount, 0)
  Assert.isTrue(report.complete)
end

-- 18. Opcode 21 (signal_caller) clears the caller signal and then falls
-- through: a conditional chain that reaches the signal must preserve the
-- following source region in the structured graph.
T["signal_caller preserves the fallthrough chain"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          -- 0x20: compare (6 bytes) -> 0x26
          { op = 17, args = { { value = 1, width = 2 }, { value = 2, width = 2 } } },
          -- 0x26: GoToIf (7 bytes) -> 0x2D, target 0x2F (post-signal code)
          { op = 28, args = { { value = 1, width = 1 }, { target = 0x2F, width = 4 } } },
          -- 0x2D: signal_caller (2 bytes) -> 0x2F
          { op = 21, args = {} },
          -- 0x2F: Goto (6 bytes) -> 0x35, target 0x35 (jumps to its own
          -- fallthrough: an unconditional GoTo never leaves live code
          -- unreached, so the post-signal set_var needs its own real
          -- target to stay reachable, matching the source's "goto next").
          { op = 22, args = { { target = 0x35, width = 4 } } },
          -- 0x35: SetVar (6 bytes) -> 0x3B
          { op = 41, args = { { value = 0x4001, width = 2 }, { value = 5, width = 2 } } },
          -- 0x3B: End (2 bytes) -> 0x3D
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  local steps = Structurer.structure(lowered, 0)
  local report = Verifier.verifyScript(steps, ir.scripts[0], ir, lowered.omissions)
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "signal_caller must verify")
  Assert.isTrue(report.complete)
  -- The peel runs across signal_caller: the signal and its following goto
  -- remain in the branch, and the post-signal set_var remains reachable.
  local flat = {}
  local function walk(list)
    for _, step in ipairs(list) do
      if step.op == "if" then
        flat[#flat + 1] = "if"
        walk(step.yes)
        walk(step.no)
      elseif step.op ~= "label" then
        flat[#flat + 1] = step.op
      end
    end
  end
  walk(steps)
  Assert.deepEqual(flat, { "if", "signal_caller", "goto", "set_var", "stop" })
end

-- 19. An NPCMsg followed by WaitButton without CloseMsg never folds into
-- say: the obtain-item tail keeps its print-only message and its explicit
-- button wait, with no synthetic close.
T["unfolded npc message keeps print-only message and explicit wait"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          -- 0x20: NPCMsg (3 bytes) -> 0x23
          { op = 45, args = { { value = 31, width = 1 } } },
          -- 0x23: WaitButton (2) -> 0x25
          { op = 50, args = {} },
          -- 0x25: Return (2) -> 0x27
          { op = 27, args = {} },
          -- 0x27: End (2) -> 0x29
          { op = 2, args = {} },
        },
      },
    },
  })
  local _, steps, report = translate(bytes, 3, 0)
  local ops = {}
  for _, step in ipairs(steps) do
    ops[#ops + 1] = step.op
  end
  -- The binary script body ends at Return; the trailing End is not a
  -- separate decoded instruction.
  Assert.deepEqual(ops, { "message", "wait_input", "return" })
  Assert.equal(steps[1].waitForPrint, true)
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "unfolded message must verify")
  Assert.isTrue(report.complete)
end

-- 20. A standard-script header (Call, RestartCurrentScript, End) keeps its
-- terminal stop: the child ends after the caller handoff instead of falling
-- through into the subroutine body.
T["restart header keeps its terminal stop"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          -- 0x20: Call (6 bytes) -> 0x2A.
          { op = 26, args = { { target = 0x2A, width = 4 } } },
          -- 0x26: RestartCurrentScript (2) -> 0x28.
          { op = 21, args = {} },
          -- 0x28: End (2) -> 0x2A.
          { op = 2, args = {} },
          -- 0x2A: subroutine tail (4 bytes): WaitButton, Return.
          { op = 50, args = {} },
          { op = 27, args = {} },
        },
      },
    },
  })
  local _, steps, report = translate(bytes, 3, 0)
  local ops = {}
  for _, step in ipairs(steps) do
    ops[#ops + 1] = step.op
  end
  Assert.deepEqual(ops, { "call", "signal_caller", "stop", "label", "wait_input", "return" })
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "restart header must verify")
  Assert.isTrue(report.complete)
end

-- 13. The canonical lowering shapes for opcodes 55 and 56: the raw
-- type/map survive exactly as source data, the message id is bank-qualified
-- from the member, and both nodes verify as supported yield boundaries with
-- provenance. Opcode 55's final operand is audited as unused by the source
-- handler and is erased from the semantic node.
T["direction and set signpost lower to canonical nodes"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          -- DirectionSignpost: message, type, map, unused out.
          {
            op = 55,
            args = {
              { value = 0, width = 1 },
              { value = 1, width = 1 },
              { value = 4, width = 2 },
              { value = 0x8008, width = 2 },
            },
          },
          -- SetSignpostMap: type, map.
          { op = 56, args = { { value = 2, width = 1 }, { value = 0, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.deepEqual(lowered.items[1], {
    op = "signpost_direction",
    message = { message = "external", bank = 543, id = 0 },
    sourceAppearance = { game = "hgss", type = 1, map = 4 },
    provenance = { offsets = { 32 }, opcodes = { 55 } },
  })
  Assert.deepEqual(lowered.items[2], {
    op = "signpost_set",
    sourceAppearance = { game = "hgss", type = 2, map = 0 },
    provenance = { offsets = { 40 }, opcodes = { 56 } },
  })
  local report = Verifier.verifyScript(Structurer.structure(lowered, 0), ir.scripts[0], ir, lowered.omissions)
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "signpost 55/56 must verify")
  Assert.equal(report.unsupportedCount, 0)
  Assert.isTrue(report.complete)
end

-- FadeOutBGM/FadeInBGM are native waits in the pinned source
-- (GF_SndStartFadeOutBGM + SetupNativeScript(ScrNative_GetFadeTimer), see
-- scrcmd_sound.c), never same-tick passthroughs.
T["fade commands classify as native waits"] = function()
  Assert.equal(CommandCatalog.classification(84), CommandCatalog.NATIVE_WAIT)
  Assert.equal(CommandCatalog.classification(85), CommandCatalog.NATIVE_WAIT)
end

-- PlaySE/StopSE/WaitSE/PlayFanfare read their operand through
-- ScriptGetVar (scrcmd_sound.c), so a var-range operand must lower to a
-- value reference, not a literal sequence name.
T["se waits and fanfare var operands lower as value references"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 73, args = { { value = 0x4000, width = 2 } } },
          { op = 74, args = { { value = 0x4000, width = 2 } } },
          { op = 75, args = { { value = 0x4000, width = 2 } } },
          { op = 78, args = { { value = 0x4000, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 843, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.deepEqual(lowered.items[1].sound, { value = "var", id = "VAR_0x4000" }, "PlaySE operand is a value reference")
  Assert.deepEqual(lowered.items[2].sound, { value = "var", id = "VAR_0x4000" }, "StopSE operand is a value reference")
  Assert.deepEqual(lowered.items[3].sound, { value = "var", id = "VAR_0x4000" }, "WaitSE operand is a value reference")
  Assert.deepEqual(
    lowered.items[4].fanfare,
    { value = "var", id = "VAR_0x4000" },
    "PlayFanfare operand is a value reference"
  )
end

-- both PlayCry operands are read through ScriptGetVar
-- (PlayCryEx(var1, var0, ...) in scrcmd_sound.c), so the pattern operand must
-- lower to a value reference like the species already does.
T["play cry lowers both operands as value references"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 76, args = { { value = 0x4000, width = 2 }, { value = 0x4001, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 843, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.deepEqual(lowered.items[1].species, { value = "var", id = "VAR_0x4000" })
  Assert.deepEqual(
    lowered.items[1].pattern,
    { value = "var", id = "VAR_0x4001" },
    "the cry pattern operand is a value reference"
  )
end

-- once 84/85 are native waits, the verifier must accept the fade nodes
-- as the blocking translation; the emitted ops stay the single combined
-- start-and-block semantic nodes.
T["fade scripts verify as complete with blocking fade nodes"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 84, args = { { value = 0, width = 2 }, { value = 30, width = 2 } } },
          { op = 85, args = { { value = 30, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local _, steps, report = translate(bytes, 843, 0)
  local ops = {}
  for _, step in ipairs(steps) do
    ops[#ops + 1] = step.op
  end
  Assert.deepEqual(ops, { "fade_music_out", "fade_music_in", "stop" })
  Assert.equal(steps[1].durationTicks, 30)
  Assert.equal(steps[2].durationTicks, 30)
  Assert.isTrue(report.complete)
end

-- StopBGM reads its operand but ignores it (scrcmd_sound.c stops the
-- currently playing BGM), so the generated node never carries a music field.
T["stop bgm erases its source operand"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 81, args = { { value = 1500, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local _, steps, report = translate(bytes, 843, 0)
  Assert.equal(steps[1].op, "stop_music")
  Assert.isNil(steps[1].music, "the StopBGM operand is a documented erasure")
  Assert.isTrue(report.complete)
end

-- the not-yet-supported sound-adjacent opcodes (83/86/88/93) stay
-- explicit attributed unsupported nodes, never no-ops.
T["unclassified sound commands stay attributed unsupported"] = function()
  for _, opcode in ipairs({ 83, 86, 88, 93 }) do
    Assert.equal(CommandCatalog.classification(opcode), CommandCatalog.UNSUPPORTED, "opcode " .. tostring(opcode))
  end
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 86, args = { { value = 1, width = 1 }, { value = 2, width = 1 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 843, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.equal(#lowered.unsupported, 1)
  Assert.equal(lowered.unsupported[1].command, 86)
  Assert.equal(lowered.unsupported[1].originalName, "ScrCmd_SetSoundPlayerPause")
  local report = Verifier.verifyScript(Structurer.structure(lowered, 0), ir.scripts[0], ir, lowered.omissions)
  Assert.isFalse(report.complete)
end

-- Follower-active query semantics: opcode 729 (follower-active query)
-- reads the live controller state into its destination variable instead of
-- a constant.
T["opcode 729 reads live follower state"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 729, args = { { value = 0x8008, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.deepEqual(lowered.items[1], {
    op = "follower_is_active",
    result = { value = "var", id = "VAR_SPECIAL_x8008" },
    provenance = { offsets = { 32 }, opcodes = { 729 } },
  })
  Assert.equal(#lowered.unsupported, 0)
end

-- Opcode 604 (FollowingPokemonMovement) lowers through the object-movement
-- namespace to the semantic follower mode, never through the movement-script
-- decoder: raw 55 is the Elm transition controller, not a jump.
T["opcode 604 lowers to the semantic follower movement mode"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 604, args = { { value = 55, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.deepEqual(lowered.items[1], {
    op = "follower_set_movement_type",
    movementType = "follow_transition_a",
    provenance = { offsets = { 32 }, opcodes = { 604 } },
  })
  Assert.equal(#lowered.unsupported, 0)
  local _, steps, report = translate(bytes, 5, 0)
  Assert.equal(steps[1].op, "follower_set_movement_type")
  Assert.equal(steps[1].movementType, "follow_transition_a")
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "opcode 604 must verify")
  Assert.isTrue(report.complete)
end

-- Opcode 144 (GetFriendSprite) always has real semantics: the opposite-gender
-- friend NPC sprite constant, independent of any follower subsystem.
T["opcode 144 lowers to the friend sprite value"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 144, args = { { value = 0x8008, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.deepEqual(lowered.items[1], {
    op = "set_var",
    variable = { value = "var", id = "VAR_SPECIAL_x8008" },
    value = { value = "friend_sprite_value" },
    provenance = { offsets = { 32 }, opcodes = { 144 } },
  })
  Assert.equal(#lowered.unsupported, 0)
end

-- Opcode 294 (CheckBadge) lowers to the semantic badge check against the
-- durable progression owner; the source badge index resolves to its
-- semantic key and the result variable receives 1 or 0 at runtime.
T["opcode 294 lowers to the semantic badge check"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 294, args = { { value = 1, width = 2 }, { value = 0x8008, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.deepEqual(lowered.items[1], {
    op = "check_badge",
    badge = "hive",
    result = { value = "var", id = "VAR_SPECIAL_x8008" },
    provenance = { offsets = { 32 }, opcodes = { 294 } },
  })
  Assert.equal(#lowered.unsupported, 0)
end

T["opcodes 295 and 296 lower to award and count"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 295, args = { { value = 4, width = 2 } } },
          { op = 296, args = { { value = 0x8008, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.deepEqual(lowered.items[1], {
    op = "award_badge",
    badge = "storm",
    provenance = { offsets = { 32 }, opcodes = { 295 } },
  })
  Assert.deepEqual(lowered.items[2], {
    op = "count_badges",
    result = { value = "var", id = "VAR_SPECIAL_x8008" },
    provenance = { offsets = { 36 }, opcodes = { 296 } },
  })
  Assert.equal(#lowered.unsupported, 0)
end

T["opcode 596 reads live partner state and 600 recalls the follower"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 596, args = { { value = 0x8008, width = 2 } } },
          { op = 600, args = {} },
          { op = 2, args = {} },
        },
      },
    },
  })
  Assert.equal(CommandCatalog.classification(596), CommandCatalog.CONTINUE)
  Assert.equal(CommandCatalog.classification(600), CommandCatalog.NATIVE_WAIT)
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.deepEqual(lowered.items[1], {
    op = "follower_partner_state",
    result = { value = "var", id = "VAR_SPECIAL_x8008" },
    provenance = { offsets = { 32 }, opcodes = { 596 } },
  })
  Assert.equal(#lowered.unsupported, 0)
  Assert.equal(lowered.items[2].op, "follower_recall")
end

-- Opcode 582 (the source special-spawn setter) must lower to a named
-- `set_special_spawn` node carrying map/coordinates/warpId/direction rather
-- than disappearing as a noop.
T["opcode 582 lowers to a named special-spawn setter"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          {
            op = 582,
            args = { { value = 0x8008, width = 2 }, { value = 688, width = 2 }, { value = 393, width = 2 } },
          },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.deepEqual(lowered.items[1], {
    op = "set_special_spawn",
    map = { value = "var", id = "VAR_SPECIAL_x8008" },
    fieldX = 688,
    fieldZ = 393,
    warpId = -1,
    direction = "south",
    provenance = { offsets = { 32 }, opcodes = { 582 } },
  })
  Assert.equal(#lowered.unsupported, 0)
end

-- Opcode 188 (SetAvatarBits) unfolds its u16 mask into one semantic queue
-- operation per selected supported transition in fixed source bit order,
-- followed by exactly one scheduler yield -- even when the mask selects
-- nothing. Source bit 15 has no transition handler and vanishes; the raw mask
-- never survives into the generated graph. Unsupported bit 3 is tested below.
local AVATAR_TRANSITION_ORDER = {
  "walking",
  "cycling",
  "surfing",
  "watering",
  "fishing",
  "poketch",
  "saving",
  "heal",
  "ladder",
  "rocket",
  "rocket_heal",
  "pokeathlon",
  "apricorn_shake",
  "rocket_saving",
}

local function lowerSingleAvatar(opcode, operandRaw)
  local operands = {}
  if operandRaw ~= nil then
    operands[1] = { raw = operandRaw }
  end
  local ir = {
    instructions = { { opcode = opcode, operands = operands, offset = 0x20 } },
    scripts = {},
    movements = {},
  }
  ir.scripts[0] = { label = 0x20, instructions = ir.instructions }
  return SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
end

local function lowerAvatarMember(mask)
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 188, args = { { value = mask, width = 2 } } },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  return SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
end

T["set avatar bits unfolds to ordered queue operations with one yield"] = function()
  local cases = {
    { mask = 0, queues = {} },
    { mask = 0x8000, queues = {} },
    { mask = 0x0100, queues = { "heal" } },
    { mask = 0x0900, queues = { "heal", "rocket_heal" } },
    { mask = 0x8900, queues = { "heal", "rocket_heal" } },
    { mask = 0xFFF7, queues = AVATAR_TRANSITION_ORDER },
  }
  for _, case in ipairs(cases) do
    local lowered = lowerSingleAvatar(188, case.mask)
    Assert.equal(#lowered.unsupported, 0, string.format("mask 0x%04X must not lower as unsupported", case.mask))
    local expected = {}
    for _, transition in ipairs(case.queues) do
      expected[#expected + 1] = {
        op = "queue_avatar_transition",
        transition = transition,
        provenance = { offsets = { 0x20 }, opcodes = { 188 } },
      }
    end
    expected[#expected + 1] = { op = "yield_tick" }
    Assert.deepEqual(
      lowered.items,
      expected,
      string.format("mask 0x%04X must unfold to ordered queues plus exactly one yield", case.mask)
    )
    for _, item in ipairs(lowered.items) do
      Assert.isNil(item.mask, "the raw transition mask must not survive lowering")
      if item.op == "queue_avatar_transition" then
        Assert.equal(type(item.transition), "string", "queued transitions are semantic names")
      end
    end
  end
end

T["unsupported bit-3 avatar masks lower atomically"] = function()
  for _, case in ipairs({ { mask = 0x0008 }, { mask = 0x0109 } }) do
    local lowered = lowerAvatarMember(case.mask)
    Assert.equal(#lowered.items, 1, string.format("mask 0x%04X is one source instruction", case.mask))
    Assert.equal(#lowered.unsupported, 1, string.format("mask 0x%04X has one unsupported node", case.mask))

    local node = lowered.unsupported[1]
    Assert.isTrue(node == lowered.items[1], "the unsupported node is the lowered instruction")
    Assert.equal(node.op, "unsupported")
    Assert.equal(node.command, 188)
    Assert.equal(node.originalName, "ScrCmd_SetAvatarBits")
    Assert.deepEqual(node.arguments, { case.mask })
    Assert.equal(node.sourceOffset, 0x20)
    Assert.deepEqual(node.provenance, { offsets = { 0x20 }, opcodes = { 188 } })
    Assert.equal(type(node.reason), "string")
    Assert.isTrue(node.reason:find("PLAYER_TRANSITION_x0008", 1, true) ~= nil)
    Assert.isTrue(node.reason:find("movement side effect", 1, true) ~= nil)

    local queueCount, yieldCount = 0, 0
    for _, item in ipairs(lowered.items) do
      if item.op == "queue_avatar_transition" then
        queueCount = queueCount + 1
      elseif item.op == "yield_tick" then
        yieldCount = yieldCount + 1
      end
    end
    Assert.equal(queueCount, 0, string.format("mask 0x%04X queues no partial transitions", case.mask))
    Assert.equal(yieldCount, 0, string.format("mask 0x%04X emits no synthesized yield", case.mask))
  end
end

-- Opcode 189 (UpdateAvatarState) is one same-tick apply operation with no
-- operands and no appended yield. Adjacent 188/189 pairs are never combined:
-- the queue group, its yield, and the apply node survive as separate steps.
T["update avatar state lowers to a single same-tick apply operation"] = function()
  local lowered = lowerSingleAvatar(189, nil)
  Assert.equal(#lowered.unsupported, 0)
  Assert.deepEqual(lowered.items, {
    { op = "apply_avatar_transitions", provenance = { offsets = { 0x20 }, opcodes = { 189 } } },
  })

  local ir = {
    instructions = {
      { opcode = 188, operands = { { raw = 0x0100 } }, offset = 0x20 },
      { opcode = 189, operands = {}, offset = 0x24 },
    },
    scripts = {},
    movements = {},
  }
  ir.scripts[0] = { label = 0x20, instructions = ir.instructions }
  local adjacent = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.equal(#adjacent.unsupported, 0)
  Assert.deepEqual(adjacent.items, {
    {
      op = "queue_avatar_transition",
      transition = "heal",
      provenance = { offsets = { 0x20 }, opcodes = { 188 } },
    },
    { op = "yield_tick" },
    { op = "apply_avatar_transitions", provenance = { offsets = { 0x24 }, opcodes = { 189 } } },
  })

  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 188, args = { { value = 0x0100, width = 2 } } },
          { op = 189, args = {} },
          { op = 2, args = {} },
        },
      },
    },
  })
  local _, steps, report = translate(bytes, 5, 0)
  local ops = {}
  for _, step in ipairs(steps) do
    ops[#ops + 1] = step.op
    Assert.isNil(step.mask, "the raw transition mask must not survive compilation")
  end
  Assert.deepEqual(ops, { "queue_avatar_transition", "yield_tick", "apply_avatar_transitions", "stop" })
  Assert.equal(steps[1].transition, "heal")
  Assert.equal(report.unsupportedCount, 0)
end

-- Opcodes 177/178/179/182 (RockClimb/Surf/Waterfall/Whirlpool) lower to
-- explicit field-move nodes: the single variable operand carries the
-- zero-based mon slot and the node blocks on the shared field task.
-- Traversal execution lands later; the nodes compile honestly meanwhile.
T["field-use commands lower to explicit field-move nodes"] = function()
  local cases = {
    { op = 177, move = "rock_climb" },
    { op = 178, move = "surf" },
    { op = 179, move = "waterfall" },
    { op = 182, move = "whirlpool" },
  }
  for _, case in ipairs(cases) do
    local bytes = ScriptFixture.member({
      scripts = {
        {
          offset = 0x20,
          instructions = {
            { op = case.op, args = { { value = 0x8008, width = 2 } } },
            { op = 2, args = {} },
          },
        },
      },
    })
    local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
    local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
    Assert.deepEqual(lowered.items[1], {
      op = "field_move",
      source = "explicit",
      move = case.move,
      slot = { value = "var", id = "VAR_SPECIAL_x8008" },
      provenance = { offsets = { 32 }, opcodes = { case.op } },
    })
    Assert.equal(#lowered.unsupported, 0)
  end
end

-- Opcode 280 (SetSpawn) lowers its numeric spawn operand to the semantic
-- spawn key the travel and maps owners consume: blackout/respawn history
-- is an explicit named update, never a heal side effect.
T["spawn updates lower to named set_spawn nodes"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 280, args = { { value = 5, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.deepEqual(lowered.items[1], {
    op = "set_spawn",
    spawn = "SPAWN_GOLDENROD",
    provenance = { offsets = { 32 }, opcodes = { 280 } },
  })
  Assert.equal(#lowered.unsupported, 0)
end

-- Opcode 400 (StrengthFlagAction) has no slot operand and no place in the
-- explicit shape, so it stays an explicit unsupported node rather than
-- succeeding silently or becoming a stop.
T["strength flag action lowers to the strength permission flag"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 400, args = { { value = 1, width = 1 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.equal(#lowered.unsupported, 0)
  Assert.equal(lowered.items[1].op, "set_flag")
  Assert.equal(lowered.items[1].flag, "FLAG_STRENGTH_ACTIVE")
end

-- a label on the branch keeps both instructions separate and enterable: the
-- compare survives on its own and the branch lowers to its primitive
-- compared form behind a label step.
T["compare branch fold keeps one provenance until a label blocks it"] = function()
  local function lower(labelOn)
    local instructions = {
      { opcode = 17, operands = { { raw = 1 }, { raw = 2 } }, offset = 0x20 },
      { opcode = 28, operands = { { raw = 1 }, { raw = "_END" } }, offset = 0x26 },
      { opcode = 2, operands = {}, offset = 0x2D, label = "_END" },
    }
    if labelOn == "head" then
      instructions[1].label = "_HEAD"
    elseif labelOn == "branch" then
      instructions[2].label = "_MID"
    end
    local script = { label = "_ENTRY", instructions = instructions }
    local memberIr = { member = 5, scripts = { [0] = script }, movements = {} }
    local lowered = SemanticLowering.lowerScript(script, memberIr, { stdCatalog = SourceCatalog.catalog() })
    return script, memberIr, lowered
  end
  local function checkAccounted(script, lowered)
    local seen = {}
    for _, item in ipairs(lowered.items) do
      if item.provenance ~= nil then
        for _, offset in ipairs(item.provenance.offsets) do
          seen[offset] = true
        end
      end
    end
    for _, omission in ipairs(lowered.omissions) do
      seen[omission.offset] = true
    end
    for _, ins in ipairs(script.instructions) do
      Assert.isTrue(seen[ins.offset], "offset " .. ins.offset .. " disappears unaccounted")
    end
  end
  local function checkVerifies(script, memberIr, lowered)
    local steps = Structurer.structure(lowered, 0)
    local report = Verifier.verifyScript(steps, script, memberIr, lowered.omissions)
    Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "fold must verify")
    Assert.isTrue(report.complete)
  end
  local foldedCondition = { condition = "compare", operator = "eq", left = 1, right = 2 }
  -- No interior label: one conditional node carries both source offsets.
  do
    local script, memberIr, lowered = lower("none")
    Assert.deepEqual(lowered.items, {
      {
        op = "if_cond",
        condition = foldedCondition,
        target = "_END",
        provenance = { offsets = { 0x20, 0x26 }, opcodes = { 17, 28 } },
      },
      { op = "label", name = "_END", offset = 0x2D },
      { op = "stop", provenance = { offsets = { 0x2D }, opcodes = { 2 } } },
    })
    Assert.equal(#lowered.unsupported, 0)
    Assert.equal(#lowered.omissions, 0)
    checkAccounted(script, lowered)
    checkVerifies(script, memberIr, lowered)
  end
  -- A label on the fold head still folds, with the entry label first.
  do
    local script, memberIr, lowered = lower("head")
    Assert.deepEqual(lowered.items, {
      { op = "label", name = "_HEAD", offset = 0x20 },
      {
        op = "if_cond",
        condition = foldedCondition,
        target = "_END",
        provenance = { offsets = { 0x20, 0x26 }, opcodes = { 17, 28 } },
      },
      { op = "label", name = "_END", offset = 0x2D },
      { op = "stop", provenance = { offsets = { 0x2D }, opcodes = { 2 } } },
    })
    Assert.equal(#lowered.unsupported, 0)
    Assert.equal(#lowered.omissions, 0)
    checkAccounted(script, lowered)
    checkVerifies(script, memberIr, lowered)
  end
  -- A label on the branch blocks the fold: both sides keep their own
  -- provenance and the labeled branch stays enterable.
  do
    local script, memberIr, lowered = lower("branch")
    Assert.deepEqual(lowered.items, {
      {
        op = "compare",
        left = 1,
        right = 2,
        provenance = { offsets = { 0x20 }, opcodes = { 17 } },
      },
      { op = "label", name = "_MID", offset = 0x26 },
      {
        op = "goto_compared",
        operator = "eq",
        target = "_END",
        provenance = { offsets = { 0x26 }, opcodes = { 28 } },
      },
      { op = "label", name = "_END", offset = 0x2D },
      { op = "stop", provenance = { offsets = { 0x2D }, opcodes = { 2 } } },
    })
    Assert.equal(#lowered.unsupported, 0)
    Assert.equal(#lowered.omissions, 0)
    checkAccounted(script, lowered)
    checkVerifies(script, memberIr, lowered)
  end
end

-- The message/wait/close triplet folds into one say node with the three
-- source offsets, while a label on the wait or the close keeps the print
-- message (with its native print wait), the button wait and the close as
-- separate provenance-carrying steps.
T["message wait close folds into one say until a label blocks it"] = function()
  local function lower(labelOn)
    local instructions = {
      { opcode = 45, operands = { { raw = 97 } }, offset = 0x20 },
      { opcode = 50, operands = {}, offset = 0x23 },
      { opcode = 53, operands = {}, offset = 0x25 },
      { opcode = 2, operands = {}, offset = 0x27 },
    }
    if labelOn == "head" then
      instructions[1].label = "_HEAD"
    elseif labelOn == "wait" then
      instructions[2].label = "_MID"
    elseif labelOn == "close" then
      instructions[3].label = "_MID2"
    end
    local script = { label = "_ENTRY", instructions = instructions }
    local memberIr = { member = 5, scripts = { [0] = script }, movements = {} }
    local lowered = SemanticLowering.lowerScript(script, memberIr, { stdCatalog = SourceCatalog.catalog() })
    return script, memberIr, lowered
  end
  local function checkVerifies(script, memberIr, lowered)
    local steps = Structurer.structure(lowered, 0)
    local report = Verifier.verifyScript(steps, script, memberIr, lowered.omissions)
    Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "say fold must verify")
    Assert.isTrue(report.complete)
  end
  local foldedSay = {
    op = "say",
    message = 97,
    provenance = { offsets = { 0x20, 0x23, 0x25 }, opcodes = { 45, 50, 53 } },
  }
  local stop = { op = "stop", provenance = { offsets = { 0x27 }, opcodes = { 2 } } }
  do
    local script, memberIr, lowered = lower("none")
    Assert.deepEqual(lowered.items, { foldedSay, stop })
    checkVerifies(script, memberIr, lowered)
  end
  do
    local script, memberIr, lowered = lower("head")
    Assert.deepEqual(lowered.items, {
      { op = "label", name = "_HEAD", offset = 0x20 },
      foldedSay,
      stop,
    })
    checkVerifies(script, memberIr, lowered)
  end
  do
    local _, _, lowered = lower("wait")
    local ops = {}
    for _, item in ipairs(lowered.items) do
      ops[#ops + 1] = item.op
    end
    Assert.deepEqual(ops, { "message", "label", "wait_input", "close_message", "stop" })
    Assert.equal(lowered.items[1].waitForPrint, true)
    Assert.deepEqual(lowered.items[1].provenance, { offsets = { 0x20 }, opcodes = { 45 } })
    Assert.equal(lowered.items[2].name, "_MID")
    Assert.deepEqual(lowered.items[3].provenance, { offsets = { 0x23 }, opcodes = { 50 } })
    Assert.deepEqual(lowered.items[4].provenance, { offsets = { 0x25 }, opcodes = { 53 } })
  end
  do
    local _, _, lowered = lower("close")
    local ops = {}
    for _, item in ipairs(lowered.items) do
      ops[#ops + 1] = item.op
    end
    Assert.deepEqual(ops, { "message", "wait_input", "label", "close_message", "stop" })
    Assert.equal(lowered.items[1].waitForPrint, true)
    Assert.equal(lowered.items[3].name, "_MID2")
    Assert.deepEqual(lowered.items[4].provenance, { offsets = { 0x25 }, opcodes = { 53 } })
  end
  for _, labelOn in ipairs({ "wait", "close" }) do
    local script, memberIr, blocked = lower(labelOn)
    Assert.equal(#blocked.unsupported, 0)
    Assert.equal(#blocked.omissions, 0)
    checkVerifies(script, memberIr, blocked)
  end
end

-- Unsupported opcodes keep their attributed diagnostic node and erased
-- Nop/Dummy instructions keep omission records when they sit beside a
-- fold: every source offset stays accounted and the script verifies as
-- explicitly partial.
T["unsupported and omitted instructions stay accounted beside folds"] = function()
  local instructions = {
    { opcode = 17, operands = { { raw = 1 }, { raw = 2 } }, offset = 0x20 },
    { opcode = 28, operands = { { raw = 1 }, { raw = "_END" } }, offset = 0x26 },
    { opcode = 0, operands = {}, offset = 0x2D },
    { opcode = 1, operands = {}, offset = 0x2E },
    { opcode = 89, operands = { { raw = 1 } }, offset = 0x2F },
    { opcode = 2, operands = {}, offset = 0x33, label = "_END" },
  }
  local script = { label = "_ENTRY", instructions = instructions }
  local memberIr = { member = 5, scripts = { [0] = script }, movements = {} }
  local lowered = SemanticLowering.lowerScript(script, memberIr, { stdCatalog = SourceCatalog.catalog() })
  local ops = {}
  for _, item in ipairs(lowered.items) do
    ops[#ops + 1] = item.op
  end
  Assert.deepEqual(ops, { "if_cond", "unsupported", "label", "stop" })
  Assert.deepEqual(lowered.omissions, {
    { offset = 0x2D, opcode = 0 },
    { offset = 0x2E, opcode = 1 },
  })
  Assert.equal(#lowered.unsupported, 1)
  Assert.equal(lowered.unsupported[1].command, 89)
  Assert.equal(lowered.unsupported[1].originalName, "ScrCmd_ChatotHasCry")
  Assert.isTrue(lowered.unsupported[1] == lowered.items[2], "the diagnostic node is the emitted item")
  Assert.deepEqual(
    lowered.items[2].provenance,
    { offsets = { 0x2F }, opcodes = { 89 } },
    "the unsupported node keeps its source provenance"
  )
  local seen = {}
  for _, item in ipairs(lowered.items) do
    if item.provenance ~= nil then
      for _, offset in ipairs(item.provenance.offsets) do
        seen[offset] = true
      end
    end
  end
  for _, omission in ipairs(lowered.omissions) do
    seen[omission.offset] = true
  end
  for _, ins in ipairs(instructions) do
    Assert.isTrue(seen[ins.offset], "offset " .. ins.offset .. " disappears unaccounted")
  end
  local steps = Structurer.structure(lowered, 0)
  local report = Verifier.verifyScript(steps, script, memberIr, lowered.omissions)
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "partial script must verify")
  Assert.isFalse(report.complete)
  Assert.equal(report.unsupportedCount, 1)
end

-- 50. Source Call keeps its resolved member target and timing: a call into
-- another script's interior label is one cross-script call node naming that
-- script and label, the caller's continuation stays balanced, and a target
-- that no member instruction defines stays an attributed unsupported node
-- instead of becoming a silent no-op.
T["cross-script call resolves its target and a missing target stays unsupported"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          -- 0x20: Call (6) -> 0x26, target 0x2C in the other script
          { op = 26, args = { { target = 0x2C, width = 4 } } },
          -- 0x26: End (2) -> 0x28
          { op = 2, args = {} },
        },
      },
      {
        offset = 0x28,
        instructions = {
          -- 0x28: WaitButton (2) -> 0x2A
          { op = 50, args = {} },
          -- 0x2A: Return (2) -> 0x2C
          { op = 27, args = {} },
          -- 0x2C: the called label, SetFlag (4) -> 0x30
          { op = 30, args = { { value = 7, width = 2 } } },
          -- 0x30: Return (2) -> 0x32
          { op = 27, args = {} },
        },
      },
    },
  })
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local function translateIndex(index)
    local lowered = SemanticLowering.lowerScript(ir.scripts[index], ir, { stdCatalog = SourceCatalog.catalog() })
    local steps = Structurer.structure(lowered, index)
    local report = Verifier.verifyScript(steps, ir.scripts[index], ir, lowered.omissions)
    return lowered, steps, report
  end

  local lowered, steps, report = translateIndex(0)
  Assert.equal(#lowered.unsupported, 0)
  Assert.deepEqual(steps[1], {
    op = "call",
    target = ScriptIdentity.formatVanilla(5, 1),
    label = "_002C",
    provenance = { offsets = { 0x20 }, opcodes = { 26 } },
  })
  Assert.equal(steps[2].op, "stop")
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "cross-script call must verify")
  Assert.isTrue(report.complete)
  local warnedOpenFrame = false
  for _, warning in ipairs(report.warnings) do
    if warning.message == "script ends with a non-empty call stack" then
      warnedOpenFrame = true
    end
  end
  Assert.isFalse(warnedOpenFrame, "the call's own continuation does not run with a pushed frame")

  local missing = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          -- 0x20: Call (6) -> 0x26, target no instruction defines
          { op = 26, args = { { target = 0x900, width = 4 } } },
          -- 0x26: End (2) -> 0x28
          { op = 2, args = {} },
        },
      },
    },
  })
  local missingIr =
    assert(ScriptBinaryDecoder.parseMember(missing, 5, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local missingLowered = SemanticLowering.lowerScript(missingIr.scripts[0], missingIr, {
    stdCatalog = SourceCatalog.catalog(),
  })
  local missingSteps = Structurer.structure(missingLowered, 0)
  local missingReport = Verifier.verifyScript(missingSteps, missingIr.scripts[0], missingIr, missingLowered.omissions)
  Assert.equal(missingSteps[1].op, "unsupported", "a missing call target never becomes a call or a no-op")
  Assert.equal(missingSteps[1].command, 26)
  Assert.isTrue(
    type(missingSteps[1].reason) == "string" and missingSteps[1].reason ~= "",
    "the unresolved call stays attributed"
  )
  Assert.deepEqual(missingSteps[1].provenance, { offsets = { 0x20 }, opcodes = { 26 } })
  Assert.equal(#missingLowered.unsupported, 1)
  Assert.isTrue(missingReport.ok, missingReport.problems[1] and missingReport.problems[1].message or "reported")
  Assert.isFalse(missingReport.complete)
  Assert.equal(missingReport.unsupportedCount, 1)
end

-- NameRival blocks the script on the shared field naming screen and writes
-- the native no-input result into its destination variable, so the lowering
-- emits one blocking operation without inventing any nickname operand.
T["name rival lowers to the blocking rival naming operation"] = function()
  Assert.deepEqual(CommandCatalog.widths(143), { 2 })
  Assert.equal(CommandCatalog.classification(143), CommandCatalog.NATIVE_WAIT)
  Assert.isNil(CommandCatalog.disposition(143))
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 143, args = { { value = 0x8008, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local _, steps, report = translate(bytes, 5, 0)
  Assert.deepEqual(steps[1], {
    op = "rival_naming",
    result = { value = "var", id = "VAR_SPECIAL_x8008" },
    provenance = { offsets = { 0x20 }, opcodes = { 143 } },
  })
  Assert.isNil(steps[1].slot, "rival naming is not a party nickname slot")
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "rival naming must verify")
  Assert.isTrue(report.complete)
end

-- The source money family (scrcmd_money.c) reads its own operand shapes: the
-- u32 immediates of AddMoney/SubMoneyImmediate are true 32-bit amounts, the
-- result pointer of HasEnoughMoneyImmediate/Var is read before the amount, and
-- the variable forms take their amount through ScriptGetVar. Every command
-- returns in the same tick (ScrCmd_* all return FALSE), and the money box
-- window commands carry either the two source tile coordinates or no operand.
T["source money commands lower to the money operations"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          -- 0x20: AddMoney 999999 (6)
          { op = 110, args = { { value = 999999, width = 4 } } },
          -- 0x26: AddMoney 1000000 (6) -- over the wallet cap, still a valid source amount
          { op = 110, args = { { value = 1000000, width = 4 } } },
          -- 0x2C: SubMoneyImmediate 1000000 (6)
          { op = 111, args = { { value = 1000000, width = 4 } } },
          -- 0x32: HasEnoughMoneyImmediate(VAR_SPECIAL_x8008, 1000) (8)
          { op = 112, args = { { value = 0x8008, width = 2 }, { value = 1000, width = 4 } } },
          -- 0x3A: ShowMoneyBox(3, 5) (6)
          { op = 113, args = { { value = 3, width = 2 }, { value = 5, width = 2 } } },
          -- 0x40: HideMoneyBox (2)
          { op = 114, args = {} },
          -- 0x42: UpdateMoneyBox (2)
          { op = 115, args = {} },
          -- 0x44: SubMoneyVar(40) (4)
          { op = 360, args = { { value = 40, width = 2 } } },
          -- 0x48: SubMoneyVar(VAR_0x4000) (4)
          { op = 360, args = { { value = 0x4000, width = 2 } } },
          -- 0x4C: HasEnoughMoneyVar(VAR_SPECIAL_x8008, VAR_0x4000) (6)
          { op = 368, args = { { value = 0x8008, width = 2 }, { value = 0x4000, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  for _, opcode in ipairs({ 110, 111, 112, 113, 114, 115, 360, 368 }) do
    Assert.equal(
      CommandCatalog.classification(opcode),
      CommandCatalog.CONTINUE,
      "source money command " .. opcode .. " is a same-tick command"
    )
  end
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 843, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.equal(#lowered.unsupported, 0, "no source money command stays unsupported")
  Assert.deepEqual(lowered.items[1], {
    op = "money_change",
    action = "add",
    amount = 999999,
    provenance = { offsets = { 0x20 }, opcodes = { 110 } },
  }, "AddMoney carries its u32 immediate as an amount, not as a currency id")
  Assert.deepEqual(lowered.items[2], {
    op = "money_change",
    action = "add",
    amount = 1000000,
    provenance = { offsets = { 0x26 }, opcodes = { 110 } },
  }, "an amount over the wallet cap stays the source amount; the wallet clamps at runtime")
  Assert.deepEqual(lowered.items[3], {
    op = "money_change",
    action = "subtract",
    amount = 1000000,
    provenance = { offsets = { 0x2C }, opcodes = { 111 } },
  })
  Assert.deepEqual(lowered.items[4], {
    op = "money_check",
    amount = 1000,
    result = { value = "var", id = "VAR_SPECIAL_x8008" },
    provenance = { offsets = { 0x32 }, opcodes = { 112 } },
  }, "the money check reads its result pointer first and its amount second")
  Assert.deepEqual(lowered.items[5], {
    op = "money_box",
    action = "show",
    tileX = 3,
    tileY = 5,
    provenance = { offsets = { 0x3A }, opcodes = { 113 } },
  }, "the money box opens at its two source tile coordinates")
  Assert.deepEqual(lowered.items[6], {
    op = "money_box",
    action = "hide",
    provenance = { offsets = { 0x40 }, opcodes = { 114 } },
  })
  Assert.deepEqual(lowered.items[7], {
    op = "money_box",
    action = "update",
    provenance = { offsets = { 0x42 }, opcodes = { 115 } },
  })
  Assert.deepEqual(lowered.items[8], {
    op = "money_change",
    action = "subtract",
    amount = 40,
    provenance = { offsets = { 0x44 }, opcodes = { 360 } },
  }, "a small ScriptGetVar operand is the literal it encodes")
  Assert.deepEqual(lowered.items[9], {
    op = "money_change",
    action = "subtract",
    amount = { value = "var", id = "VAR_0x4000" },
    provenance = { offsets = { 0x48 }, opcodes = { 360 } },
  }, "a variable ScriptGetVar operand stays a value reference")
  Assert.deepEqual(lowered.items[10], {
    op = "money_check",
    amount = { value = "var", id = "VAR_0x4000" },
    result = { value = "var", id = "VAR_SPECIAL_x8008" },
    provenance = { offsets = { 0x4C }, opcodes = { 368 } },
  })
  local steps = Structurer.structure(lowered, 0)
  local report = Verifier.verifyScript(steps, ir.scripts[0], ir, lowered.omissions)
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "reported")
  Assert.isTrue(report.complete, "the whole money command slice is supported and verified")
  Assert.equal(report.unsupportedCount, 0)

  -- Both box coordinates come through ScriptGetVar, so each one may be a
  -- variable instead of a tile literal.
  local varBytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 113, args = { { value = 0x4000, width = 2 }, { value = 0x4001, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local varIr =
    assert(ScriptBinaryDecoder.parseMember(varBytes, 843, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local varLowered = SemanticLowering.lowerScript(varIr.scripts[0], varIr, {
    stdCatalog = SourceCatalog.catalog(),
  })
  Assert.deepEqual(varLowered.items[1], {
    op = "money_box",
    action = "show",
    tileX = { value = "var", id = "VAR_0x4000" },
    tileY = { value = "var", id = "VAR_0x4001" },
    provenance = { offsets = { 0x20 }, opcodes = { 113 } },
  }, "variable box coordinates stay value references")
end

-- The transient points window and the Battle Point wallet: the window takes a
-- raw type byte plus two ScriptGetVar tile operands, its update repeats the
-- type byte and its hide carries nothing, and every wallet command reads its
-- amount through ScriptGetVar before writing its result pointer.
T["points window and battle point commands lower to their source operands"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          -- 0x20: ShowPointsBox(type 1, 21, 1) (7)
          { op = 116, args = { { value = 1, width = 1 }, { value = 21, width = 2 }, { value = 1, width = 2 } } },
          -- 0x27: UpdatePointsBox(type 1) (3)
          { op = 118, args = { { value = 1, width = 1 } } },
          -- 0x2A: HidePointsBox (2)
          { op = 117, args = {} },
          -- 0x2C: GetBattlePoints(VAR_SPECIAL_x8008) (4)
          { op = 554, args = { { value = 0x8008, width = 2 } } },
          -- 0x30: GiveBattlePoints(VAR_0x4000) (4)
          { op = 555, args = { { value = 0x4000, width = 2 } } },
          -- 0x34: TakeBattlePoints(32) (4)
          { op = 556, args = { { value = 32, width = 2 } } },
          -- 0x38: CheckBattlePoints(VAR_0x4000, VAR_SPECIAL_x8009) (6)
          { op = 557, args = { { value = 0x4000, width = 2 }, { value = 0x8009, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  for _, opcode in ipairs({ 116, 117, 118, 554, 555, 556, 557 }) do
    Assert.equal(
      CommandCatalog.classification(opcode),
      CommandCatalog.CONTINUE,
      "source command " .. opcode .. " runs in the same tick"
    )
    Assert.equal(CommandCatalog.disposition(opcode), "supported", "source command " .. opcode .. " owns its consumer")
  end
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 843, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.equal(#lowered.unsupported, 0, "no points or wallet command stays unsupported")
  Assert.deepEqual(lowered.items[1], {
    op = "points_box",
    action = "show",
    valueType = 1,
    tileX = 21,
    tileY = 1,
    provenance = { offsets = { 0x20 }, opcodes = { 116 } },
  }, "the window opens with its raw type byte and its two source tiles")
  Assert.deepEqual(lowered.items[2], {
    op = "points_box",
    action = "update",
    valueType = 1,
    provenance = { offsets = { 0x27 }, opcodes = { 118 } },
  })
  Assert.deepEqual(lowered.items[3], {
    op = "points_box",
    action = "hide",
    provenance = { offsets = { 0x2A }, opcodes = { 117 } },
  }, "hiding carries no operand")
  Assert.deepEqual(lowered.items[4], {
    op = "battle_points_read",
    result = { value = "var", id = "VAR_SPECIAL_x8008" },
    provenance = { offsets = { 0x2C }, opcodes = { 554 } },
  })
  Assert.deepEqual(lowered.items[5], {
    op = "battle_points_change",
    action = "give",
    amount = { value = "var", id = "VAR_0x4000" },
    provenance = { offsets = { 0x30 }, opcodes = { 555 } },
  }, "the granted amount stays a value reference")
  Assert.deepEqual(lowered.items[6], {
    op = "battle_points_change",
    action = "take",
    amount = 32,
    provenance = { offsets = { 0x34 }, opcodes = { 556 } },
  }, "a literal charge stays the source literal")
  Assert.deepEqual(lowered.items[7], {
    op = "battle_points_check",
    amount = { value = "var", id = "VAR_0x4000" },
    result = { value = "var", id = "VAR_0x8009" },
    provenance = { offsets = { 0x38 }, opcodes = { 557 } },
  }, "the compare reads its amount before its result pointer")

  local steps = Structurer.structure(lowered, 0)
  local report = Verifier.verifyScript(steps, ir.scripts[0], ir, lowered.omissions)
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "reported")
  Assert.isTrue(report.complete, "the whole points and wallet slice is supported and verified")
end

-- The Battle Tower record-milestone pair and the FLAG_UNK_975 setters:
-- each milestone command reads one result pointer, and the flag setters
-- carry no operands.
T["battle tower milestone and flag 975 commands lower to their source operands"] = function()
  local bytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          -- 0x20: BattleTowerClaimRecordMilestone(VAR_SPECIAL_x8008) (4)
          { op = 414, args = { { value = 0x8008, width = 2 } } },
          -- 0x24: BattleTowerGetRecordMilestone(VAR_0x8000) (4)
          { op = 415, args = { { value = 0x8000, width = 2 } } },
          -- 0x28: SetFlagUnk975 (2)
          { op = 520, args = {} },
          -- 0x2A: ClearFlagUnk975 (2)
          { op = 521, args = {} },
          { op = 2, args = {} },
        },
      },
    },
  })
  for _, opcode in ipairs({ 414, 415, 520, 521 }) do
    Assert.equal(
      CommandCatalog.classification(opcode),
      CommandCatalog.CONTINUE,
      "source command " .. opcode .. " runs in the same tick"
    )
    Assert.equal(CommandCatalog.disposition(opcode), "supported", "source command " .. opcode .. " owns its consumer")
  end
  local ir = assert(ScriptBinaryDecoder.parseMember(bytes, 843, "synthetic", { msgBank = 543, catalog = CATALOG }))
  local lowered = SemanticLowering.lowerScript(ir.scripts[0], ir, { stdCatalog = SourceCatalog.catalog() })
  Assert.equal(#lowered.unsupported, 0, "no milestone or flag command stays unsupported")
  Assert.deepEqual(lowered.items[1], {
    op = "battle_tower_milestone_claim",
    result = { value = "var", id = "VAR_SPECIAL_x8008" },
    provenance = { offsets = { 0x20 }, opcodes = { 414 } },
  })
  Assert.deepEqual(lowered.items[2], {
    op = "battle_tower_milestone_read",
    result = { value = "var", id = "VAR_0x8000" },
    provenance = { offsets = { 0x24 }, opcodes = { 415 } },
  })
  Assert.deepEqual(lowered.items[3], {
    op = "set_flag",
    flag = "FLAG_UNK_975",
    provenance = { offsets = { 0x28 }, opcodes = { 520 } },
  })
  Assert.deepEqual(lowered.items[4], {
    op = "clear_flag",
    flag = "FLAG_UNK_975",
    provenance = { offsets = { 0x2A }, opcodes = { 521 } },
  })
  local steps = Structurer.structure(lowered, 0)
  local report = Verifier.verifyScript(steps, ir.scripts[0], ir, lowered.omissions)
  Assert.isTrue(report.ok, report.problems[1] and report.problems[1].message or "reported")
  Assert.isTrue(report.complete, "the whole milestone slice is supported and verified")
end

-- The source operand *kind* is the contract for a lowered field command: a
-- ScriptGetVar operand becomes a variable reference somewhere in the step,
-- an immediate operand never does. Counting the references proves that
-- without freezing where the semantic node keeps them.
local function countVariableReferences(step)
  local count = 0
  local seen = {}
  local function walk(value)
    if type(value) ~= "table" or seen[value] then
      return
    end
    seen[value] = true
    if value.value == "var" then
      count = count + 1
      return
    end
    for _, item in pairs(value) do
      walk(item)
    end
  end
  walk(step)
  return count
end

local function translateOnly(instructions)
  local bytes = ScriptFixture.member({
    scripts = { { offset = 0x20, instructions = instructions } },
  })
  return translate(bytes, 843, 0)
end

-- The emitted steps must also be a valid generated script: the semantic field
-- names the source operands lower to are part of the DSL contract.
local function validateSteps(id, steps)
  local ok, err = S.validate({ api = 1, id = id, steps = steps })
  Assert.isTrue(ok, "the emitted steps are a valid script: " .. tostring(err))
end

T["object movement and facing commands carry their distinct source operands"] = function()
  Assert.equal(CommandCatalog.classification(109), CommandCatalog.CONTINUE, "a movement change returns in its own tick")
  Assert.equal(CommandCatalog.classification(344), CommandCatalog.CONTINUE, "a facing refresh returns in its own tick")

  -- ChangeObjectMovement: the object id is a ScriptGetVar operand, the
  -- movement selector is an immediate halfword, so the step names the source
  -- movement type without a second variable read.
  local _, movementSteps, movementReport = translateOnly({
    { op = 109, args = { { value = 0x8008, width = 2 }, { value = 3, width = 2 } } },
    { op = 2, args = {} },
  })
  Assert.equal(movementSteps[1].op, "set_object_movement_type")
  Assert.equal(movementSteps[1].movementType, "wander_around", "the immediate selector lowers to its source movement")
  Assert.equal(movementSteps[1].changeMovement, true, "the source command reinitializes the object's movement")
  Assert.equal(countVariableReferences(movementSteps[1]), 1, "only the object id comes from a script variable")
  Assert.deepEqual(movementSteps[1].provenance, { offsets = { 0x20 }, opcodes = { 109 } })
  Assert.isTrue(movementReport.complete, "a movement change is a complete translation")
  validateSteps("test.source_109", movementSteps)

  -- The selector is an immediate: a value inside the variable range is an
  -- invalid movement code, never a variable dereference.
  local selectorError = Assert.throws(function()
    translateOnly({
      { op = 109, args = { { value = 0x8008, width = 2 }, { value = 0x4001, width = 2 } } },
      { op = 2, args = {} },
    })
  end)
  Assert.equal(selectorError.code, "SCRIPT_UNKNOWN_OBJECT_MOVEMENT")

  -- SetObjectFacingAndUpdateDraw: both the object id and the direction are
  -- ScriptGetVar operands, so the step reads two script variables.
  local _, facingSteps, facingReport = translateOnly({
    { op = 344, args = { { value = 0x8008, width = 2 }, { value = 0x8009, width = 2 } } },
    { op = 2, args = {} },
  })
  Assert.equal(facingSteps[1].op, "set_object_facing")
  Assert.equal(countVariableReferences(facingSteps[1]), 2, "the direction is read through a script variable")
  Assert.deepEqual(facingSteps[1].provenance, { offsets = { 0x20 }, opcodes = { 344 } })
  Assert.isTrue(facingReport.complete, "a facing refresh is a complete translation")
  validateSteps("test.source_344", facingSteps)

  -- The same command with immediate operands (the retail corpus shape): a
  -- literal object id stays an index and a literal direction code is the
  -- cardinal direction it names, not a bare source code.
  local _, literalFacingSteps, literalFacingReport = translateOnly({
    { op = 344, args = { { value = 3, width = 2 }, { value = 2, width = 2 } } },
    { op = 2, args = {} },
  })
  Assert.deepEqual(literalFacingSteps[1].actor, { ref = "actor", mapIndex = 3 })
  Assert.equal(literalFacingSteps[1].direction, "west", "a literal direction code lowers to its cardinal")
  Assert.equal(countVariableReferences(literalFacingSteps[1]), 0, "immediate operands read no script variable")
  Assert.isTrue(literalFacingReport.complete, "an immediate facing refresh is a complete translation")
  validateSteps("test.source_344_literal", literalFacingSteps)
end

T["dynamic warp and warp-event commands lower to their own travel operations"] = function()
  for _, opcode in ipairs({ 240, 241, 342 }) do
    Assert.equal(
      CommandCatalog.classification(opcode),
      CommandCatalog.CONTINUE,
      "opcode " .. opcode .. " returns same tick"
    )
  end

  local _, setSteps, setReport = translateOnly({
    {
      op = 240,
      args = {
        { value = 0x8008, width = 2 },
        { value = 0x8009, width = 2 },
        { value = 0x800A, width = 2 },
        { value = 0x800B, width = 2 },
        { value = 0x800C, width = 2 },
      },
    },
    { op = 2, args = {} },
  })
  Assert.equal(setSteps[1].op, "set_dynamic_warp")
  Assert.equal(countVariableReferences(setSteps[1]), 5, "every SetDynamicWarp operand is a script variable")
  Assert.deepEqual(setSteps[1].provenance, { offsets = { 0x20 }, opcodes = { 240 } })
  Assert.isTrue(setReport.complete)
  validateSteps("test.source_240", setSteps)

  -- The retail corpus passes the destination cells and the direction as
  -- immediates: SetDynamicWarp reads every operand through ScriptGetVar, so a
  -- literal direction code is still the semantic cardinal, never a source
  -- code the runtime would have to reinterpret.
  local _, literalSteps, literalReport = translateOnly({
    {
      op = 240,
      args = {
        { value = 60, width = 2 },
        { value = 1, width = 2 },
        { value = 5, width = 2 },
        { value = 3, width = 2 },
        { value = 2, width = 2 },
      },
    },
    { op = 2, args = {} },
  })
  Assert.equal(literalSteps[1].direction, "west", "a literal direction code lowers to its cardinal")
  Assert.equal(countVariableReferences(literalSteps[1]), 0, "immediate operands read no script variable")
  Assert.isTrue(literalReport.complete)
  validateSteps("test.source_240_literal", literalSteps)

  -- A code outside the pinned table fails with the rejected source code
  -- named, never a fallback cardinal.
  local unknownDirection = Assert.throws(function()
    translateOnly({
      {
        op = 240,
        args = {
          { value = 60, width = 2 },
          { value = 1, width = 2 },
          { value = 5, width = 2 },
          { value = 3, width = 2 },
          { value = 7, width = 2 },
        },
      },
      { op = 2, args = {} },
    })
  end)
  Assert.isTrue(
    tostring(unknownDirection):find("unknown direction code 7", 1, true) ~= nil,
    "an unknown direction code names the source operand it rejected"
  )

  local _, floorSteps, floorReport = translateOnly({
    { op = 241, args = { { value = 0x8008, width = 2 } } },
    { op = 2, args = {} },
  })
  Assert.equal(floorSteps[1].op, "get_dynamic_warp_floor")
  Assert.equal(countVariableReferences(floorSteps[1]), 1, "the floor answer is written to the result variable")
  Assert.isTrue(floorReport.complete)
  validateSteps("test.source_241", floorSteps)

  local _, moveSteps, moveReport = translateOnly({
    {
      op = 342,
      args = { { value = 0x8008, width = 2 }, { value = 0x8009, width = 2 }, { value = 0x800A, width = 2 } },
    },
    { op = 2, args = {} },
  })
  Assert.equal(moveSteps[1].op, "move_warp_event")
  Assert.equal(countVariableReferences(moveSteps[1]), 3, "the warp index and its new cell are script variables")
  Assert.isTrue(moveReport.complete)
  validateSteps("test.source_342", moveSteps)
end

-- ScrCmd_Warp reads map, the unused halfword, x, y, and direction through
-- ScriptGetVar into CallTask_ScriptWarp. The direction is therefore one value
-- read: a literal code is the cardinal it names, while a script variable stays
-- a value reference the runtime decodes from the code the variable holds.
T["script warp lowers its direction as a script-read direction operand"] = function()
  Assert.equal(CommandCatalog.classification(176), CommandCatalog.NATIVE_WAIT, "Warp blocks until the transition ends")

  local _, literalSteps, literalReport = translateOnly({
    {
      op = 176,
      args = {
        { value = 5, width = 2 },
        { value = 0, width = 2 },
        { value = 60, width = 2 },
        { value = 1, width = 2 },
        { value = 3, width = 2 },
      },
    },
    { op = 2, args = {} },
  })
  Assert.equal(literalSteps[1].op, "warp")
  Assert.equal(literalSteps[1].facing, "east", "a literal direction code lowers to its cardinal")
  Assert.equal(countVariableReferences(literalSteps[1]), 0, "immediate operands read no script variable")
  Assert.isTrue(literalReport.complete, "an immediate warp is a complete translation")
  validateSteps("test.source_176_literal", literalSteps)

  -- The retail corpus shape: the direction is the special-result variable, so
  -- the step keeps the reference instead of naming the variable a direction.
  local _, variableSteps, variableReport = translateOnly({
    {
      op = 176,
      args = {
        { value = 0x8008, width = 2 },
        { value = 0, width = 2 },
        { value = 0x8009, width = 2 },
        { value = 0x800A, width = 2 },
        { value = 0x800C, width = 2 },
      },
    },
    { op = 2, args = {} },
  })
  Assert.deepEqual(
    variableSteps[1].facing,
    { value = "var", id = "VAR_SPECIAL_RESULT" },
    "a variable direction stays a value reference"
  )
  Assert.equal(countVariableReferences(variableSteps[1]), 4, "map, x, z and the direction are script variables")
  Assert.isTrue(variableReport.complete, "a variable warp is a complete translation")
  validateSteps("test.source_176_variable", variableSteps)

  -- A code outside the pinned table fails with the rejected source code named.
  local unknownDirection = Assert.throws(function()
    translateOnly({
      {
        op = 176,
        args = {
          { value = 5, width = 2 },
          { value = 0, width = 2 },
          { value = 60, width = 2 },
          { value = 1, width = 2 },
          { value = 7, width = 2 },
        },
      },
      { op = 2, args = {} },
    })
  end)
  Assert.isTrue(
    tostring(unknownDirection):find("unknown direction code 7", 1, true) ~= nil,
    "an unknown direction code names the source operand it rejected"
  )
end

T["floor window, elevator animation and clock commands keep source timing"] = function()
  Assert.equal(CommandCatalog.classification(242), CommandCatalog.CONTINUE, "the floor window does not wait")
  Assert.equal(
    CommandCatalog.classification(488),
    CommandCatalog.NATIVE_WAIT,
    "the elevator animation blocks the script"
  )
  Assert.equal(CommandCatalog.classification(522), CommandCatalog.CONTINUE, "the clock answer is same tick")

  local _, floorWindowSteps, floorWindowReport = translateOnly({
    {
      op = 242,
      args = {
        { value = 5, width = 1 },
        { value = 6, width = 1 },
        { value = 0x8008, width = 2 },
        { value = 0x8009, width = 2 },
      },
    },
    { op = 2, args = {} },
  })
  Assert.equal(floorWindowSteps[1].op, "floor_window_show")
  Assert.equal(floorWindowSteps[1].tileX, 5, "the window tile x is a source byte")
  Assert.equal(floorWindowSteps[1].tileY, 6, "the window tile y is a source byte")
  Assert.equal(countVariableReferences(floorWindowSteps[1]), 2, "the result pointer and the floor are script variables")
  Assert.isTrue(floorWindowReport.complete)
  validateSteps("test.source_242", floorWindowSteps)

  local _, elevatorSteps, elevatorReport = translateOnly({
    { op = 488, args = { { value = 0x8008, width = 2 }, { value = 0x8009, width = 2 } } },
    { op = 2, args = {} },
  })
  Assert.equal(elevatorSteps[1].op, "elevator_anim")
  Assert.equal(countVariableReferences(elevatorSteps[1]), 2, "direction and length are script variables")
  Assert.isTrue(elevatorReport.complete)
  validateSteps("test.source_488", elevatorSteps)

  local _, clockSteps, clockReport = translateOnly({
    { op = 522, args = { { value = 0x8008, width = 2 } } },
    { op = 2, args = {} },
  })
  Assert.equal(clockSteps[1].op, "field_clock_hour")
  Assert.equal(countVariableReferences(clockSteps[1]), 1, "the hour is written to the result variable")
  Assert.isTrue(clockReport.complete)
  validateSteps("test.source_522", clockSteps)
end

T["the source overlay command lowers to an inert step with its provenance"] = function()
  Assert.equal(
    CommandCatalog.classification(784),
    CommandCatalog.CONTINUE,
    "the overlay command returns in its own tick"
  )

  local _, steps, report = translateOnly({
    { op = 784, args = { { value = 5, width = 1 }, { value = 0, width = 1 } } },
    { op = 30, args = { { value = 0x6A, width = 2 } } },
    { op = 2, args = {} },
  })
  Assert.equal(steps[1].op, "noop", "the DS-only overlay load has no gameplay effect to run")
  Assert.deepEqual(
    steps[1].provenance,
    { offsets = { 0x20 }, opcodes = { 784 } },
    "the source command stays attributed"
  )
  Assert.equal(steps[2].op, "set_flag", "the following source command keeps its own position")
  Assert.deepEqual(steps[2].provenance, { offsets = { 0x24 }, opcodes = { 30 } })
  Assert.isTrue(report.complete, "an inert source command still completes its script")
  Assert.equal(report.unsupportedCount, 0)
  validateSteps("test.source_784", steps)

  -- An unload action and a selector outside the source overlay table are the
  -- same same-tick no-effect, never a runtime overlay operation.
  for _, overlay in ipairs({ { 2, 1 }, { 4, 0 }, { 5, 0 } }) do
    local _, unloadSteps, unloadReport = translateOnly({
      { op = 784, args = { { value = overlay[1], width = 1 }, { value = overlay[2], width = 1 } } },
      { op = 30, args = { { value = 0x6A, width = 2 } } },
      { op = 2, args = {} },
    })
    Assert.equal(unloadSteps[1].op, "noop", "overlay selector " .. overlay[1] .. " is inert")
    Assert.deepEqual(unloadSteps[1].provenance, { offsets = { 0x20 }, opcodes = { 784 } })
    Assert.isTrue(unloadReport.complete)
  end
end

-- ScrCmd_BufferDeptStoreFloorNo reads both operands as source bytes and
-- buffers the storey label the floor box substitutes: the slot is the first
-- byte and the floor the second, with no script-variable read between them
-- (src/scrcmd_lottery.c -> src/message_format.c::BufferDeptStoreFloorNo).
T["the department store floor buffer lowers its byte operands into buffered text"] = function()
  local _, steps, report = translateOnly({
    { op = 852, args = { { value = 0, width = 1 }, { value = 4, width = 1 } } },
    { op = 2, args = {} },
  })
  Assert.equal(steps[1].op, "buffer_text", "the source buffer writes one message slot")
  Assert.equal(steps[1].slot, 0, "the slot is the first source byte")
  Assert.deepEqual(steps[1].value, { text = "dept_store_floor_no", floor = 4 }, "the floor is the second source byte")
  Assert.deepEqual(steps[1].provenance, { offsets = { 0x20 }, opcodes = { 852 } })
  Assert.equal(countVariableReferences(steps[1]), 0, "both operands are immediate source bytes")
  Assert.isTrue(report.complete, "a buffered floor label is a complete translation")
  Assert.equal(report.unsupportedCount, 0)
  validateSteps("test.source_852", steps)
end

-- The Violet and Azalea gym mechanism family: the two init commands return in
-- their own tick and install one closed source kind, while the lift, spider
-- ride and switch flip block on the mechanism task. The spider selector and
-- the switch number are literal source bytes, never script variables.
T["violet and azalea gym mechanism commands lower to their closed source nodes"] = function()
  Assert.equal(CommandCatalog.classification(324), CommandCatalog.CONTINUE, "the violet init returns in its own tick")
  Assert.equal(CommandCatalog.classification(326), CommandCatalog.CONTINUE, "the azalea init returns in its own tick")
  Assert.equal(CommandCatalog.classification(325), CommandCatalog.NATIVE_WAIT, "the lift blocks the script")
  Assert.equal(CommandCatalog.classification(327), CommandCatalog.NATIVE_WAIT, "the spider ride blocks the script")
  Assert.equal(CommandCatalog.classification(328), CommandCatalog.NATIVE_WAIT, "the switch waits for its sound")

  local _, violetSteps, violetReport = translateOnly({
    { op = 324, args = {} },
    { op = 325, args = {} },
    { op = 2, args = {} },
  })
  Assert.equal(violetSteps[1].op, "gym_init")
  Assert.equal(violetSteps[1].kind, "violet")
  Assert.deepEqual(violetSteps[1].provenance, { offsets = { 0x20 }, opcodes = { 324 } })
  Assert.equal(violetSteps[2].op, "gym_elevator")
  Assert.deepEqual(violetSteps[2].provenance, { offsets = { 0x22 }, opcodes = { 325 } })
  Assert.isTrue(violetReport.complete, "the violet mechanism script completes")
  validateSteps("test.source_324", violetSteps)

  local _, azaleaSteps, azaleaReport = translateOnly({
    { op = 326, args = {} },
    { op = 327, args = { { value = 7, width = 1 } } },
    { op = 328, args = { { value = 1, width = 1 } } },
    { op = 2, args = {} },
  })
  Assert.equal(azaleaSteps[1].op, "gym_init")
  Assert.equal(azaleaSteps[1].kind, "azalea")
  Assert.equal(azaleaSteps[2].op, "gym_spinarak")
  Assert.equal(azaleaSteps[2].selector, 7, "the source endpoint selector is a literal byte")
  Assert.equal(countVariableReferences(azaleaSteps[2]), 0, "the ride command dereferences no variable")
  Assert.equal(azaleaSteps[3].op, "gym_switch")
  Assert.equal(azaleaSteps[3].switchNumber, 1, "the source switch selector is a literal byte")
  Assert.equal(countVariableReferences(azaleaSteps[3]), 0)
  Assert.isTrue(azaleaReport.complete, "the azalea mechanism script completes")
  validateSteps("test.source_326", azaleaSteps)
end

-- The Ecruteak candle and Cianwood winch family: the two init commands and the
-- candle binding return in their own tick, the candle's selector is a literal
-- byte, and the winch reads the output variable its boolean lands in.
T["ecruteak and cianwood gym commands lower to their closed source nodes"] = function()
  Assert.equal(CommandCatalog.classification(314), CommandCatalog.CONTINUE, "the ecruteak init returns in its own tick")
  Assert.equal(CommandCatalog.classification(315), CommandCatalog.CONTINUE, "binding the candle is same-tick")
  Assert.equal(CommandCatalog.classification(316), CommandCatalog.CONTINUE, "unbinding the candle is same-tick")
  Assert.equal(CommandCatalog.classification(317), CommandCatalog.NATIVE_WAIT, "extinguishing blocks on its task")
  Assert.equal(CommandCatalog.classification(318), CommandCatalog.CONTINUE, "the cianwood init returns in its own tick")
  Assert.equal(CommandCatalog.classification(319), CommandCatalog.NATIVE_WAIT, "the winch blocks on its cutscene")

  local _, ecruteakSteps, ecruteakReport = translateOnly({
    { op = 314, args = {} },
    { op = 315, args = {} },
    { op = 316, args = {} },
    { op = 317, args = { { value = 1, width = 1 } } },
    { op = 2, args = {} },
  })
  Assert.equal(ecruteakSteps[1].op, "gym_init")
  Assert.equal(ecruteakSteps[1].kind, "ecruteak")
  Assert.deepEqual(ecruteakSteps[1].provenance, { offsets = { 0x20 }, opcodes = { 314 } })
  Assert.equal(ecruteakSteps[2].op, "gym_candle_bind")
  Assert.equal(ecruteakSteps[3].op, "gym_candle_unbind")
  Assert.equal(ecruteakSteps[4].op, "gym_candle_extinguish")
  Assert.equal(ecruteakSteps[4].useLastInteracted, 1, "the source selector is a literal byte")
  Assert.equal(countVariableReferences(ecruteakSteps[4]), 0, "the selector dereferences no variable")
  Assert.isTrue(ecruteakReport.complete, "the ecruteak mechanism script completes")
  validateSteps("test.source_314", ecruteakSteps)

  local _, cianwoodSteps, cianwoodReport = translateOnly({
    { op = 318, args = {} },
    { op = 319, args = { { value = 0x4000, width = 2 } } },
    { op = 2, args = {} },
  })
  -- The Blackthorn gym's own init installs its kind with no operands and returns
  -- in the same tick: its platforms act on completed player steps, not on this
  -- command.
  Assert.equal(
    CommandCatalog.classification(329),
    CommandCatalog.CONTINUE,
    "the blackthorn init returns in its own tick"
  )
  local _, blackthornSteps, blackthornReport = translateOnly({
    { op = 329, args = {} },
    { op = 2, args = {} },
  })
  Assert.equal(blackthornSteps[1].op, "gym_init")
  Assert.equal(blackthornSteps[1].kind, "blackthorn")
  Assert.deepEqual(blackthornSteps[1].provenance, { offsets = { 0x20 }, opcodes = { 329 } })
  Assert.isTrue(blackthornReport.complete, "the blackthorn mechanism script completes")
  validateSteps("test.source_329", blackthornSteps)
  Assert.equal(cianwoodSteps[1].op, "gym_init")
  Assert.equal(cianwoodSteps[1].kind, "cianwood")
  Assert.equal(cianwoodSteps[2].op, "gym_winch")
  Assert.equal(cianwoodSteps[2].result.value, "var", "the winch writes a variable, not a literal")
  Assert.isTrue(
    type(cianwoodSteps[2].result.id) == "string",
    "the winch writes the variable its command names: " .. tostring(cianwoodSteps[2].result.id)
  )
  Assert.isTrue(cianwoodReport.complete, "the cianwood mechanism script completes")
  validateSteps("test.source_318", cianwoodSteps)
end

return { tests = T }
