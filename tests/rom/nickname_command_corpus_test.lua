-- Opcode 173's retained-catch target in the vanilla contest judging
-- script lowers to the executable blocking naming operation and the
-- script verifies complete.

local Assert = require("tests.support.Assert")
local FieldScripts = require("tests.rom.support.FieldScripts")
local SemanticLowering = require("romdump.src.digest.script.SemanticLowering")
local SourceCatalog = require("romdump.src.digest.script.SourceCatalog")
local Structurer = require("romdump.src.digest.script.Structurer")
local Verifier = require("romdump.src.digest.script.Verifier")

local T = {}

function T.retained_catch_nickname_target_is_executable_in_the_judging_script(romFs)
  local archive, members = FieldScripts.decodeMembers(romFs, { 151 })
  local member = assert(members[151], "field-script member 151 must be present")
  local found = false

  for scriptIndex, script in pairs(member.scripts) do
    local hasRetainedCatchTarget = false
    for _, instruction in ipairs(script.instructions) do
      if instruction.opcode == 173 and instruction.operands[1].raw == 255 then
        hasRetainedCatchTarget = true
        break
      end
    end
    if hasRetainedCatchTarget then
      found = true
      local lowered = SemanticLowering.lowerScript(script, member, { stdCatalog = SourceCatalog.catalog() })
      local steps = Structurer.structure(lowered, scriptIndex)
      local report = Verifier.verifyScript(steps, script, member, lowered.omissions)
      Assert.equal(#lowered.unsupported, 0, "the judging script carries no unsupported node")
      local naming = nil
      FieldScripts.eachStep(steps, function(step)
        if step.op == "pokemon_nickname_input" then
          naming = step
        end
      end)
      Assert.notNil(naming, "the retained-catch target reaches the blocking naming operation")
      Assert.equal(naming.slot, 255, "the naming operation keeps the retained-catch slot")
      Assert.isTrue(
        report.ok,
        report.problems[1] and report.problems[1].message or "the judging script verifies"
      )
      Assert.isTrue(report.complete, "the judging script verifies complete")
    end
  end

  Assert.isTrue(found, "vanilla field-script member 151 must contain NicknameInput 255")
  Assert.isTrue(archive:memberCount() > 151)
end

local suite = require("tests.rom.support.RomSuite").fromFacts(T)
suite.metadata.tags = { "script", "corpus", "nickname" }
return suite
