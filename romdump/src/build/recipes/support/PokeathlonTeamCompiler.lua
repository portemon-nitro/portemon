-- Compiles the source solo-course opposing teams from the dump's course
-- team archive (NARC a/2/5/8): one hundred members, each three species
-- halfwords followed by the trainer name and message references the
-- course reads for an opposing team (PokeathlonCourse_SetupNpcTeams and
-- PokeathlonCourse_GetNpcTeamMsgId in the retail decompilation). Species
-- resolve to the shared semantic keys; form zero is the only form the
-- source teams field. Performance bounds stay with the mon catalog,
-- which already compiles them per species and form.

local BinaryReader = require("libs.codec.src.BinaryReader")
local Errors = require("libs.errors.src.Errors")
local MonSources = require("romdump.src.config.MonSources")

---@class PokeathlonTeamCompiler
local PokeathlonTeamCompiler = {}

local TEAM_ARCHIVE = "NARC_a_2_5_8"
local TEAM_COUNT = 100
local TEAM_SIZE = 3
local MEMBER_SIZE = 8

---@param message string
---@param context table<string, unknown>
local function fail(message, context)
  Errors.raise("POKEATHLON_TEAM_SOURCE_INVALID", message, context)
end

-- Compiles every opposing team the dump carries, keyed by the zero-based
-- member index the course pools draw from.
---@param romFs table<string, unknown> the open ready dump
---@param versionId string|table<string, unknown>? the edition being compiled
---@return { teams: table<integer, table<string, unknown>> }
function PokeathlonTeamCompiler.compileFromDump(romFs, versionId)
  assert(type(romFs) == "table" and type(romFs.openNarc) == "function", "course teams compile from an open dump")
  local edition = nil
  if type(versionId) == "string" then
    edition = versionId
  elseif type(versionId) == "table" and type(versionId.versionId) == "string" then
    edition = versionId.versionId
  end
  local archive = romFs.openNarc(romFs, TEAM_ARCHIVE)
  if archive == nil then
    fail("the dump carries no course team archive", { archive = TEAM_ARCHIVE, versionId = edition })
  end
  assert(type(archive) == "table", "the course team archive opens")
  local memberCount = archive.memberCount(archive)
  if memberCount ~= TEAM_COUNT then
    fail("the course team archive holds one hundred teams", {
      archive = TEAM_ARCHIVE,
      versionId = edition,
      memberCount = memberCount,
    })
  end
  local teams = {}
  for member = 0, TEAM_COUNT - 1 do
    local bytes = archive.readMember(archive, member)
    if type(bytes) ~= "string" or #bytes ~= MEMBER_SIZE then
      fail("a course team member holds three species and two references", {
        archive = TEAM_ARCHIVE,
        versionId = edition,
        member = member,
        size = type(bytes) == "string" and #bytes or nil,
      })
    end
    local reader = BinaryReader.new(bytes, "course team source")
    local species = {}
    for seat = 1, TEAM_SIZE do
      local speciesId = reader:u16le((seat - 1) * 2)
      local speciesKey = MonSources.speciesKeys[speciesId]
      if speciesKey == nil then
        fail("a course team species resolves", {
          archive = TEAM_ARCHIVE,
          versionId = edition,
          member = member,
          speciesId = speciesId,
        })
      end
      species[seat] = speciesKey --[[@as string]]
    end
    teams[member] = {
      species = species,
      form = 0,
      nameId = reader:u8(6),
      msgId = reader:u8(7),
    }
  end
  return { teams = teams }
end

return PokeathlonTeamCompiler
