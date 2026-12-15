-- The vanilla contest script graph executes end to end: the ceremony
-- member's guard, retire, time-left, and judging scripts lower with no
-- unsupported node, and neither reception gatehouse nor either park map
-- script member still defers a contest operation. Expected operation
-- identities are read from the decoded instructions themselves, never
-- from the lowering under test.

local Assert = require("tests.support.Assert")
local FieldScripts = require("tests.rom.support.FieldScripts")
local SemanticLowering = require("romdump.src.digest.script.SemanticLowering")
local SourceCatalog = require("romdump.src.digest.script.SourceCatalog")
local Structurer = require("romdump.src.digest.script.Structurer")
local Verifier = require("romdump.src.digest.script.Verifier")

local T = {}

local CONTEST_OPS = {
  bug_contest_action = true,
  bug_contest_winner_buffer = true,
  bug_contest_judge = true,
  bug_contest_nickname_buffer = true,
  bug_contest_time_buffer = true,
  bug_contest_registered = true,
}

local function lowerMemberScript(member, scriptIndex, script)
  local lowered = SemanticLowering.lowerScript(script, member, { stdCatalog = SourceCatalog.catalog() })
  local steps = Structurer.structure(lowered, scriptIndex)
  local report = Verifier.verifyScript(steps, script, member, lowered.omissions)
  return lowered, steps, report
end

local function opsInScript(steps)
  local found = {}
  FieldScripts.eachStep(steps, function(step)
    if CONTEST_OPS[step.op] == true or step.op == "pokemon_nickname_input" then
      found[step.op] = true
    end
  end)
  return found
end

-- The ceremony member's four contest entry scripts: the park time-left
-- prompt, the reception guard registration, the retire confirmation,
-- and the judging ceremony. Each lowers and verifies complete, and the
-- operations the retail script invokes are all present.
function T.ceremony_scripts_lower_complete_with_every_contest_operation(romFs, versionId)
  local _, members = FieldScripts.decodeMembers(romFs, { 151 })
  local member = assert(members[151], versionId .. " field-script member 151 must be present")
  local required = {
    [4] = { bug_contest_time_buffer = true },
    [5] = { bug_contest_action = true, bug_contest_registered = true },
    [6] = { bug_contest_time_buffer = true },
    [7] = {
      bug_contest_action = true,
      bug_contest_winner_buffer = true,
      bug_contest_judge = true,
      bug_contest_nickname_buffer = true,
      pokemon_nickname_input = true,
    },
  }
  for scriptIndex, wanted in pairs(required) do
    local script = assert(member.scripts[scriptIndex], "ceremony script " .. scriptIndex .. " decodes")
    local lowered, steps, report = lowerMemberScript(member, scriptIndex, script)
    Assert.equal(
      #lowered.unsupported,
      0,
      versionId .. " ceremony script " .. scriptIndex .. " carries no unsupported node"
    )
    Assert.isTrue(
      report.ok,
      report.problems[1] and report.problems[1].message or "ceremony script " .. scriptIndex .. " verifies"
    )
    Assert.isTrue(report.complete, versionId .. " ceremony script " .. scriptIndex .. " verifies complete")
    local found = opsInScript(steps)
    for op in pairs(wanted) do
      Assert.isTrue(
        found[op] == true,
        versionId .. " ceremony script " .. scriptIndex .. " invokes " .. op
      )
    end
  end
end

-- Neither reception gatehouse nor either park map member defers a
-- contest operation anywhere in its scripts, and the standard-script
-- catalog keeps the native contest entries resolvable by number.
function T.gate_and_park_members_carry_no_deferred_contest_operation(romFs, versionId)
  local archive, members = FieldScripts.decodeMembers(romFs, { 25, 26, 242, 245 })
  for memberId, member in pairs(members) do
    Assert.notNil(member, versionId .. " script member " .. memberId .. " decodes")
    for scriptIndex, script in pairs(member.scripts) do
      local lowered = SemanticLowering.lowerScript(script, member, { stdCatalog = SourceCatalog.catalog() })
      for _, node in ipairs(lowered.unsupported) do
        Assert.isTrue(
          not (node.command ~= nil and node.command >= 785 and node.command <= 790),
          versionId
            .. " member "
            .. memberId
            .. " script "
            .. scriptIndex
            .. " defers contest opcode "
            .. tostring(node.command)
        )
        Assert.isTrue(
          not (node.command == 173 and node.arguments[1] == 255),
          versionId .. " member " .. memberId .. " script " .. scriptIndex .. " defers the retained-catch naming"
        )
      end
    end
  end
  Assert.isTrue(archive:memberCount() > 245)

  local std = require("romdump.src.catalog.hgss.std_script_catalog")
  local expected = {
    [10400] = "bug_contest_time_up",
    [10401] = "bug_contest_balls_up",
    [10404] = "bug_contest_retire",
    [10405] = "bug_contest_guard_start",
    [10406] = "bug_contest_guard_ask_end",
    [10407] = "bug_contest_judging",
    [10428] = "bug_contest_held_prize",
  }
  for id, name in pairs(expected) do
    Assert.equal(std.namesById[id], name, versionId .. " standard script " .. id .. " resolves to " .. name)
  end
end

local suite = require("tests.rom.support.RomSuite").fromFacts(T)
suite.metadata.tags = { "script", "corpus", "bug-contest" }
return suite
