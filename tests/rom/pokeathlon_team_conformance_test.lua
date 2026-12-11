-- Solo course team tables bound to each ready dump: the compiled team
-- data carries every opposing team the dump's own course-team archive
-- records, with species resolved to semantic keys and the name and
-- message references preserved. Expected rows are decoded here directly
-- from the raw archive members, never through the compiler under test.

local Assert = require("tests.support.Assert")
local BinaryReader = require("libs.codec.src.BinaryReader")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

local function fieldOf(record, names)
  if type(record) ~= "table" then
    return nil
  end
  for _, name in ipairs(names) do
    if record[name] ~= nil then
      return record[name]
    end
  end
  return nil
end

local function decodeTeams(romFs, versionId)
  local MonSources = require("romdump.src.config.MonSources")
  local archive = assert(romFs:openNarc("NARC_a_2_5_8"), versionId .. " carries the course team archive")
  Assert.equal(archive:memberCount(), 100, versionId .. " course team archive holds one hundred teams")
  local teams = {}
  for member = 0, 99 do
    local bytes = assert(archive:readMember(member))
    Assert.equal(#bytes, 8, versionId .. " team member " .. member .. " holds three species and two references")
    local reader = BinaryReader.new(bytes, "course team source")
    local species = {}
    for seat = 1, 3 do
      local speciesId = reader:u16le((seat - 1) * 2)
      species[seat] = MonSources.speciesKeys[speciesId]
      Assert.isTrue(species[seat] ~= nil, versionId .. " team member " .. member .. " species resolve")
    end
    teams[member] = { species = species, nameId = reader:u8(6), msgId = reader:u8(7) }
  end
  return teams
end

local function teamListOf(compiled)
  local raw = fieldOf(compiled, { "teams", "npcTeams", "members" })
  if raw == nil then
    raw = compiled
  end
  Assert.isTrue(type(raw) == "table", "the compiled course teams publish as a table")
  local out = {}
  if raw[0] ~= nil then
    for member = 0, 99 do
      out[member] = raw[member]
    end
    return out
  end
  for member = 0, 99 do
    out[member] = raw[member + 1]
  end
  return out
end

local function speciesOf(team)
  local species = fieldOf(team, { "species", "speciesKeys" })
  Assert.isTrue(type(species) == "table", "each compiled team names its three species")
  local triple = {}
  for seat = 1, 3 do
    local entry = species[seat]
    triple[seat] = type(entry) == "table" and (entry.species or entry.key) or entry
  end
  return triple
end

function T.compiled_course_teams_match_the_dump_team_archive(romFs, versionId)
  Assert.notNil(romFs, "the course team oracle runs with its ready dump open")
  local expected = decodeTeams(romFs, versionId)
  local ok, Compiler = pcall(require, "romdump.src.digest.mons.PokeathlonTeamCompiler")
  Assert.isTrue(
    ok and Compiler ~= nil,
    "a course team compiler exists at romdump.src.digest.mons.PokeathlonTeamCompiler compiling the source teams"
  )
  Compiler = assert(Compiler)

  local compiled = nil
  local compile = fieldOf(Compiler, { "compileFromDump", "compile", "build" })
  Assert.isTrue(type(compile) == "function", "the course team compiler compiles from an open dump")
  local buildOk, built = pcall(compile, romFs, versionId)
  if not buildOk then
    buildOk, built = pcall(compile, romFs, { versionId = versionId })
  end
  Assert.isTrue(buildOk, "the course team compiler runs against the ready dump: " .. tostring(built))
  compiled = built

  local actual = teamListOf(compiled)
  for member = 0, 99 do
    local team = actual[member]
    Assert.isTrue(type(team) == "table", versionId .. " team member " .. member .. " compiles")
    Assert.deepEqual(speciesOf(team), expected[member].species, versionId .. " team member " .. member .. " species")
    local nameId = fieldOf(team, { "nameId", "name", "nameIndex" })
    if type(nameId) == "number" then
      Assert.equal(nameId, expected[member].nameId, versionId .. " team member " .. member .. " name reference")
    end
    local msgId = fieldOf(team, { "msgId", "messageId", "introId" })
    if type(msgId) == "number" then
      Assert.equal(msgId, expected[member].msgId, versionId .. " team member " .. member .. " message reference")
    end
  end

  -- The teams publish through the ordinary encounter catalog build
  -- and read back through its runtime loader, never only through
  -- the leaf compiler: the course consumes exactly this record.
  local EncounterCatalogCompiler = require("romdump.src.digest.encounters.EncounterCatalogCompiler")
  local catalog = assert(EncounterCatalogCompiler.compileFromDump(romFs, { versionId = versionId }))
  Assert.isTrue(
    type(catalog.pokeathlonTeams) == "table",
    versionId .. " publishes pokeathlon teams in the encounter catalog"
  )
  local published = teamListOf(catalog.pokeathlonTeams)
  for member = 0, 99 do
    Assert.deepEqual(
      speciesOf(published[member]),
      expected[member].species,
      versionId .. " published team member " .. member .. " species"
    )
  end
  local HgssEncounterCatalog = require("libs.hgss.src.encounters.HgssEncounterCatalog")
  local loaded = HgssEncounterCatalog.new(catalog):pokeathlonTeams()
  Assert.deepEqual(teamListOf(loaded), published, versionId .. " teams read back through the encounter catalog loader")
end

return RomSuite.fromFacts(T)
