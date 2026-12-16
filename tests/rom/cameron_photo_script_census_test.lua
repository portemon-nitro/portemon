-- ROM conformance census for the photographer command: every decoded
-- occurrence in the representative field-script banks lowers to the
-- blocking capture operation with its literal operand unchanged, the
-- containing scripts verify without a photographer complaint, and the
-- authored operand sets match the pinned source assembly inventory.

local Assert = require("tests.support.Assert")
local FieldScripts = require("tests.rom.support.FieldScripts")
local Verifier = require("romdump.src.digest.script.Verifier")

local T = {}

local PHOTO_COMMAND = 615

-- scr_seq member id -> the literal photo indices its assembly authors.
local EXPECTED_OPERANDS = {
  [5] = { 86 },
  [22] = { 20 },
  [25] = { 7, 16, 17 },
  [37] = { 3 },
  [48] = { 4, 4 },
  [94] = { 10 },
  [122] = { 13, 14 },
  [153] = { 88 },
  [249] = { 28, 80 },
  [785] = { 57, 81 },
  [815] = { 85, 92 },
  [827] = { 52, 53 },
  [842] = { 0 },
  [919] = { 25, 89 },
}

-- Authored single-site scripts: each carries its photographer command
-- at exactly this script index.
local PHOTO_SITES = {
  ["37:4"] = true,
  ["48:2"] = true,
  ["48:4"] = true,
  ["94:6"] = true,
  ["842:17"] = true,
}

local function sorted(values)
  table.sort(values)
  return values
end

local function photoNodes(steps, found)
  found = found or {}
  if type(steps) ~= "table" then
    return found
  end
  if steps.op == "cameron_photo" then
    found[#found + 1] = steps
  end
  for _, child in pairs(steps) do
    if type(child) == "table" then
      photoNodes(child, found)
    end
  end
  return found
end

local function mentionsPhoto(message)
  local text = tostring(message):lower()
  return text:find("cameron", 1, true) ~= nil or text:find("photo", 1, true) ~= nil or text:find("615", 1, true) ~= nil
end

function T.photographer_sites_lower_with_their_literal_indices(romFs)
  local members = {}
  for memberId in pairs(EXPECTED_OPERANDS) do
    members[#members + 1] = memberId
  end
  table.sort(members)
  local archive, memberIrs = FieldScripts.decodeMembers(romFs, members)
  local operandsByMember = {}
  local sitesWithPhoto = {}
  local problems = {}
  FieldScripts.eachScript(archive, memberIrs, function(member, index, steps, lowered)
    local ir = memberIrs[member]
    local script = ir.scripts[index]
    local label = member .. ":" .. index
    local rawOperands = {}
    for _, ins in ipairs(script.instructions) do
      if ins.opcode == PHOTO_COMMAND then
        rawOperands[#rawOperands + 1] = ins.operands[1] and ins.operands[1].raw
        sitesWithPhoto[label] = (sitesWithPhoto[label] or 0) + 1
      end
    end
    if #rawOperands == 0 then
      return
    end
    operandsByMember[member] = operandsByMember[member] or {}
    for _, raw in ipairs(rawOperands) do
      operandsByMember[member][#operandsByMember[member] + 1] = raw
    end
    for _, node in ipairs(lowered.unsupported or {}) do
      if node.command == PHOTO_COMMAND then
        problems[#problems + 1] = label .. " leaves the photographer command unsupported"
      end
    end
    local nodes = photoNodes(steps)
    if #nodes ~= #rawOperands then
      problems[#problems + 1] = "script "
        .. label
        .. " lowers "
        .. #nodes
        .. " of "
        .. #rawOperands
        .. " photographer commands"
    end
    local loweredIds = {}
    for _, node in ipairs(nodes) do
      loweredIds[#loweredIds + 1] = node.photoId
    end
    local expectedIds = sorted(rawOperands)
    local actualIds = sorted(loweredIds)
    if #actualIds ~= #expectedIds then
      problems[#problems + 1] = "script " .. label .. " literal photo indices changed by lowering"
    else
      for position, photoId in ipairs(expectedIds) do
        if actualIds[position] ~= photoId then
          problems[#problems + 1] = "script " .. label .. " literal photo indices changed by lowering"
          break
        end
      end
    end
    local report = Verifier.verifyScript(steps, script, ir, lowered.omissions)
    for _, problem in ipairs(report.problems or {}) do
      local message = tostring(type(problem) == "table" and problem.message or problem)
      if mentionsPhoto(message) then
        problems[#problems + 1] = label .. " verifier: " .. message
      end
    end
  end)
  for memberId, expected in pairs(EXPECTED_OPERANDS) do
    local actual = sorted(operandsByMember[memberId] or {})
    local wanted = expected
    local matches = #actual == #wanted
    if matches then
      for position, photoId in ipairs(wanted) do
        if actual[position] ~= photoId then
          matches = false
          break
        end
      end
    end
    if not matches then
      problems[#problems + 1] = "scr_seq member "
        .. memberId
        .. " authors photo indices {"
        .. table.concat(actual, ",")
        .. "} instead of {"
        .. table.concat(wanted, ",")
        .. "}"
    end
  end
  Assert.deepEqual(problems, {}, "photographer sites must lower and verify: " .. table.concat(problems, " | "))
  for label in pairs(PHOTO_SITES) do
    Assert.equal(sitesWithPhoto[label], 1, "script " .. label .. " carries its photo command")
  end
  Assert.isNil(sitesWithPhoto["37:5"], "the Ruins of Alph outside init script authors no photo command")
  Assert.isNil(sitesWithPhoto["94:5"], "the Rocket costume prelude script authors no duplicate photo command")
  Assert.isNil(sitesWithPhoto["842:16"], "the New Bark init script authors no duplicate photo command")
end

return require("tests.rom.support.RomSuite").fromFacts(T)
