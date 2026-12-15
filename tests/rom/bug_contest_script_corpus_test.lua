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
-- contest operation anywhere in its scripts: every script in these
-- members lowers completely. The standard-script catalog keeps the
-- native contest entries resolvable by number.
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

-- The transitively reachable contest graph lowers complete: seeds
-- are the native contest standard entries (time-up 10400, balls-up
-- 10401, retire/guard/judging 10404-10407 in member 151) plus every
-- gate/park script invoking a contest operation. Edges come from the
-- production compiler's own target discovery
-- (ScriptCompileSession.directDependencies: call_common, goto_script,
-- compared branches, and nonlocal calls), resolved through the std
-- catalog locator and the canonical vanilla script ids. Members load
-- on demand, so a reachable edge into any member is followed; a
-- target that resolves to no decoded script fails explicitly instead
-- of being dropped. Every reachable script must verify complete:
-- zero reachable unsupported instructions on its entry path.
function T.reachable_contest_graph_lowers_without_unsupported_nodes(romFs, versionId)
  local catalog = SourceCatalog.catalog()
  local Session = require("romdump.src.digest.script.ScriptCompileSession")
  local sounds = require("romdump.src.catalog.hgss.sndseq").byId
  local loadedMembers = {}
  local function memberOf(memberId)
    if loadedMembers[memberId] == nil then
      local _, members = FieldScripts.decodeMembers(romFs, { memberId })
      loadedMembers[memberId] =
        assert(members[memberId], versionId .. " reachable member " .. memberId .. " decodes")
    end
    return loadedMembers[memberId]
  end
  local loweredByKey = {}
  local function loweredFor(memberId, scriptIndex)
    local key = memberId .. ":" .. scriptIndex
    if loweredByKey[key] == nil then
      local member = memberOf(memberId)
      local script = assert(member.scripts[scriptIndex], versionId .. " script " .. key .. " decodes")
      local lowered, steps, report = lowerMemberScript(member, scriptIndex, script)
      loweredByKey[key] = { lowered = lowered, steps = steps, report = report }
    end
    return loweredByKey[key]
  end
  local nameToId = {}
  for id, name in pairs(catalog.namesById) do
    nameToId[name] = id
  end
  local function targetKey(memberId, scriptIndex)
    return "member:" .. memberId .. ":" .. scriptIndex
  end
  -- Resolves one production script-target id to its physical script:
  -- canonical vanilla ids name member/index directly, and common ids
  -- resolve through the same std locator the compiler uses.
  local function resolveTarget(target, fromKey)
    local memberId, scriptIndex = target:match("^vanilla%.hgss%.scr_seq%.(%d+)%.script_(%d+)$")
    if memberId ~= nil then
      return tonumber(memberId), tonumber(scriptIndex)
    end
    local name = target:match("^common%.(.+)$")
    Assert.isTrue(name ~= nil, versionId .. " script " .. fromKey .. " targets an unrecognized script id: " .. target)
    local id = nameToId[name]
    Assert.notNil(id, versionId .. " script " .. fromKey .. " calls unknown common script: " .. target)
    local located = catalog.locate(id)
    Assert.notNil(located, versionId .. " script " .. fromKey .. " common script has no member: " .. target)
    return located.member, located.scriptIndex
  end
  local seeds = { targetKey(151, 0), targetKey(151, 1), targetKey(151, 4), targetKey(151, 5), targetKey(151, 6), targetKey(151, 7) }
  for _, memberId in ipairs({ 25, 26, 242, 245 }) do
    local member = memberOf(memberId)
    for scriptIndex in pairs(member.scripts) do
      local entry = loweredFor(memberId, scriptIndex)
      local invokes = false
      FieldScripts.eachStep(entry.steps, function(step)
        if CONTEST_OPS[step.op] == true then
          invokes = true
        end
        if step.op == "call_common" and type(step.target) == "string" then
          local name = step.target:match("^common%.(.+)$")
          if name ~= nil and name:lower():find("bug_contest", 1, true) ~= nil then
            invokes = true
          end
        end
      end)
      if invokes then
        seeds[#seeds + 1] = targetKey(memberId, scriptIndex)
      end
    end
  end
  local reachable, queue = {}, {}
  local function enqueue(key)
    if not reachable[key] then
      reachable[key] = true
      queue[#queue + 1] = key
    end
  end
  for _, seed in ipairs(seeds) do
    enqueue(seed)
  end
  local cursor = 1
  while cursor <= #queue do
    local key = queue[cursor]
    cursor = cursor + 1
    local memberId, scriptIndex = key:match("^member:(%d+):(%d+)$")
    memberId, scriptIndex = tonumber(memberId), tonumber(scriptIndex)
    local entry = loweredFor(memberId, scriptIndex)
    -- Executable closure, not mere verification: `ok` proves the
    -- generated program accounts for its source instructions
    -- (explicit unsupported nodes included), while `complete`
    -- additionally requires zero reachable unsupported instructions
    -- on this script's own entry path. Every transitively reachable
    -- contest script must be complete, so no reachable helper or
    -- shared tail can strand the player on an unsupported operation;
    -- unsupported instructions in regions this entry never reaches
    -- stay outside this contract by the verifier's own accounting.
    Assert.isTrue(
      entry.report.ok,
      versionId .. " reachable contest script " .. key .. " verifies: " .. tostring(entry.report.problems[1] and entry.report.problems[1].message)
    )
    local firstUnsupported = entry.report.unsupported[1]
    Assert.isTrue(
      entry.report.complete,
      versionId
        .. " reachable contest script "
        .. key
        .. " verifies complete (reachableUnsupported="
        .. tostring(entry.report.unsupportedCount)
        .. ")"
        .. (
          firstUnsupported ~= nil
            and " first unsupported opcode "
              .. tostring(firstUnsupported.command)
              .. " ("
              .. tostring(firstUnsupported.originalName)
              .. ") at offset "
              .. tostring(firstUnsupported.sourceOffset)
            or ""
        )
    )
    local dependencies =
      Session.directDependencies(entry.steps, sounds, { memberId = memberId, id = key })
    for _, target in ipairs(dependencies.scriptTargets) do
      local targetMember, targetIndex = resolveTarget(target, key)
      local targetScript = memberOf(targetMember).scripts[targetIndex]
      Assert.notNil(
        targetScript,
        versionId .. " script " .. key .. " reaches missing script " .. target .. " (" .. targetMember .. ":" .. targetIndex .. ")"
      )
      enqueue(targetKey(targetMember, targetIndex))
    end
  end
  -- The judging ceremony's item award reaches outside the seed
  -- universe: std 2033 (give_item_verbose) is member 3 script 33.
  Assert.isTrue(
    reachable[targetKey(3, 33)],
    versionId .. " the reachable graph follows the judging award into member 3 script 33"
  )
end

local suite = require("tests.rom.support.RomSuite").fromFacts(T)
suite.metadata.tags = { "script", "corpus", "bug-contest" }
return suite
