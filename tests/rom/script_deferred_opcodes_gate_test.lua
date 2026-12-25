-- ROM-gated script coverage gate: every generated script in the produced
-- cache compiles with the script Compiler, and the set of source opcodes
-- that compile to unsupported steps is exactly the deliberately deferred
-- set. A missing lowering arm therefore fails here instead of shipping a
-- script that faults at runtime.

local Assert = require("tests.support.Assert")
local Compiler = require("libs.script.src.Compiler")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local RomSuite = require("tests.rom.support.RomSuite")
local ScriptCache = require("libs.assets.src.ScriptCache")

local T = {}

local function deferredSet()
  local deferred = require("tests.rom.script_deferred_opcodes")
  local seen = {}
  for _, opcode in ipairs(deferred) do
    Assert.isNil(seen[opcode], "deferred opcode list carries duplicates: " .. tostring(opcode))
    seen[opcode] = true
  end
  return seen
end

T["every generated script compiles and unsupported opcodes equal the deferred list"] = function(_, versionId)
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local active, reason = ScriptCache.loadActive(cacheFs)
  Assert.notNil(active, versionId .. " script selection is published: " .. tostring(reason))
  assert(active)

  local members = {}
  local seenMember = {}
  for _, entry in ipairs(active.index.resources) do
    if not seenMember[entry.member] then
      seenMember[entry.member] = true
      members[#members + 1] = entry.member
    end
  end
  Assert.isTrue(#members > 0, versionId .. " script selection carries members")

  local observed = {}
  local failures = {}
  for _, memberId in ipairs(members) do
    local bundle = cacheFs:loadModule(ScriptCache.memberPath(active.generation, memberId))
    Assert.isTrue(type(bundle) == "table", versionId .. " member " .. memberId .. " bundle loads")
    Assert.equal(bundle.schema, ScriptCache.MEMBER_SCHEMA, versionId .. " member " .. memberId .. " bundle schema")
    for position, script in ipairs(bundle.scripts) do
      if type(script) ~= "table" or type(script.metadata) ~= "table" then
        failures[#failures + 1] = "member " .. memberId .. " slot " .. position .. ": malformed resource"
      else
        script.metadata.source = { member = memberId, scriptIndex = position - 1 }
        local graph, err = Compiler.compile(script)
        if graph == nil then
          failures[#failures + 1] = tostring(script.id) .. ": " .. tostring(err and err.message or err)
        else
          for _, nodeId in ipairs(graph.unsupportedNodes or {}) do
            local node = graph.nodes[nodeId]
            Assert.isTrue(
              type(node) == "table" and node.op == "unsupported",
              versionId .. " unsupported node " .. nodeId .. " keeps its identity"
            )
            Assert.isTrue(
              type(node.command) == "number",
              versionId .. " unsupported node " .. nodeId .. " carries its source opcode"
            )
            observed[node.command] = true
          end
        end
      end
    end
  end
  Assert.equal(#failures, 0, versionId .. " every generated script compiles: " .. table.concat(failures, " || "))

  local deferred = deferredSet()
  local unexpected, missing = {}, {}
  for opcode in pairs(observed) do
    if not deferred[opcode] then
      unexpected[#unexpected + 1] = opcode
    end
  end
  for opcode in pairs(deferred) do
    if not observed[opcode] then
      missing[#missing + 1] = opcode
    end
  end
  table.sort(unexpected)
  table.sort(missing)
  Assert.equal(
    #unexpected,
    0,
    versionId .. " reachable unsupported opcodes outside the deferred list: " .. table.concat(unexpected, ", ")
  )
  Assert.equal(
    #missing,
    0,
    versionId .. " deferred opcodes no longer reached by any generated script: " .. table.concat(missing, ", ")
  )
end

local suite = RomSuite.fromFacts(T)
suite.metadata.capabilities = { "rom_dump" }
suite.metadata.derivedAssets = { "script-summary:global" }
suite.metadata.tags = { "script" }
return suite
