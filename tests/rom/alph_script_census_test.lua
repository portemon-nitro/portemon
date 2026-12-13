-- ROM conformance census for the Ruins of Alph script banks: every
-- compiled script in the outside, lab, chamber, hidden-room, hall,
-- hall-entrance, and second-room banks lowers and verifies cleanly,
-- apart from the picture-puzzle application command whose owning app is
-- not part of this census and the photo-button scripts, which are
-- intentionally unsupported pending a dedicated photo implementation.
-- The four inscription commands appear exactly once each, in their
-- chamber opening scripts.

local Assert = require("tests.support.Assert")
local FieldScripts = require("tests.rom.support.FieldScripts")
local Verifier = require("romdump.src.digest.script.Verifier")

local T = {}

-- scr_seq member ids 37 (outside) through 52 (southwest second room).
local MEMBERS = {}
for memberId = 37, 52 do
  MEMBERS[#MEMBERS + 1] = memberId
end

local PUZZLE_COMMAND = 713
local INSCRIPTION_COMMAND = 714
local PHOTO_COMMAND = 615
-- The puzzle application is launched once by each chamber's puzzle
-- script (script 0); those are its only authored sites in this graph.
local PUZZLE_SITES = {
  ["39:0"] = true,
  ["41:0"] = true,
  ["43:0"] = true,
  ["45:0"] = true,
}
-- The photo-button scripts are intentionally unsupported pending a
-- dedicated photo implementation; these are their only authored sites
-- in this graph.
local PHOTO_SITES = {
  ["37:4"] = true,
  ["37:5"] = true,
  ["48:2"] = true,
  ["48:4"] = true,
}
-- The inscription opening script (script 1) of each first room.
local INSCRIPTION_SITES = {
  ["39:1"] = true,
  ["41:1"] = true,
  ["43:1"] = true,
  ["45:1"] = true,
}

function T.alph_banks_lower_cleanly_apart_from_the_puzzle_and_photo_commands(romFs)
  local archive, memberIrs = FieldScripts.decodeMembers(romFs, MEMBERS)
  local problems = {}
  local inscriptionSites = {}
  local puzzleSites = {}
  local photoSites = {}
  local scriptCount = 0
  FieldScripts.eachScript(archive, memberIrs, function(member, index, steps, lowered)
    scriptCount = scriptCount + 1
    local label = member .. ":" .. index
    local ir = memberIrs[member]
    local script = ir.scripts[index]
    local report = Verifier.verifyScript(steps, script, ir, lowered.omissions)
    if not report.ok then
      local messages = {}
      for _, problem in ipairs(report.problems or {}) do
        messages[#messages + 1] = tostring(type(problem) == "table" and problem.message or problem)
      end
      problems[#problems + 1] = label .. " verifier: " .. table.concat(messages, " | ")
    end
    for _, ins in ipairs(script.instructions) do
      if ins.opcode == INSCRIPTION_COMMAND then
        inscriptionSites[label] = (inscriptionSites[label] or 0) + 1
      elseif ins.opcode == PUZZLE_COMMAND then
        puzzleSites[label] = (puzzleSites[label] or 0) + 1
      elseif ins.opcode == PHOTO_COMMAND then
        photoSites[label] = (photoSites[label] or 0) + 1
      end
    end
    for _, node in ipairs(lowered.unsupported or {}) do
      local allowedPuzzle = node.command == PUZZLE_COMMAND and PUZZLE_SITES[label] == true
      local allowedPhoto = node.command == PHOTO_COMMAND and PHOTO_SITES[label] == true
      if not (allowedPuzzle or allowedPhoto) then
        problems[#problems + 1] = label
          .. " unsupported command "
          .. tostring(node.command)
          .. " ("
          .. tostring(node.op or node.name or "?")
          .. ")"
      end
    end
  end)
  Assert.isTrue(scriptCount > 30, "the census decodes the Alph script banks, got " .. scriptCount)
  Assert.deepEqual(
    problems,
    {},
    "reachable Alph scripts must lower and verify cleanly apart from the puzzle and photo-button commands: "
      .. table.concat(problems, " | ")
  )
  for label in pairs(INSCRIPTION_SITES) do
    Assert.equal(inscriptionSites[label], 1, "script " .. label .. " carries exactly one inscription command")
  end
  local extraInscriptions = 0
  for label, count in pairs(inscriptionSites) do
    if not INSCRIPTION_SITES[label] then
      extraInscriptions = extraInscriptions + count
    end
  end
  Assert.equal(extraInscriptions, 0, "no other Alph script carries an inscription command")
  for label in pairs(PUZZLE_SITES) do
    Assert.equal(puzzleSites[label], 1, "script " .. label .. " carries its puzzle command")
  end
  for label in pairs(PHOTO_SITES) do
    Assert.equal(photoSites[label], 1, "script " .. label .. " carries its photo command")
  end
  local extraPhotos = 0
  for label, count in pairs(photoSites) do
    if not PHOTO_SITES[label] then
      extraPhotos = extraPhotos + count
    end
  end
  Assert.equal(extraPhotos, 0, "no other Alph script carries a photo command")
end

return require("tests.rom.support.RomSuite").fromFacts(T)
