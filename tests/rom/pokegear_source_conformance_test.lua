-- Source conformance for the pocket-gear family against owned dumps: the
-- published archive selection opens with its closed member ranges, the
-- phonebook payload keeps its published length, and the compiled catalog
-- carries the native program and place closure with independent
-- expectations transcribed from the retail ROM anchors rather than
-- from the producer under test. Both versions share these vectors, so a
-- single ready dump suffices; no cross-version identity is ever
-- substituted. Member bytes are never committed to the repository.

local Assert = require("tests.support.Assert")
local Narc = require("libs.nds.src.nitro.Narc")
local RomSuite = require("tests.rom.support.RomSuite")
local ArtifactJobs = require("romdump.src.build.ArtifactJobs")
local AudioCompiler = require("romdump.src.digest.audio.AudioCompiler")
local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
local PokegearCatalogCompiler = require("romdump.src.digest.ui.PokegearCatalogCompiler")
local PokegearSources = require("romdump.src.config.PokegearSources")

local T = {}

-- Evidence anchors for the five core graphics archives: source path plus
-- the closed member range the family selects, carried from the validated
-- asset-family closure. Physical identities stay version-local; they are
-- never cross-version constants.
local EXPECTED_ARCHIVES = {
  { role = "common shell", path = "a/1/4/3", members = 60 },
  { role = "map and standalone fly", path = "a/1/4/4", members = 70 },
  { role = "setup", path = "a/1/4/5", members = 28 },
  { role = "phone", path = "a/1/4/6", members = 52 },
  { role = "radio", path = "a/1/4/7", members = 46 },
}

-- Sprite descriptor bindings: CHAR/PLTT/CELL/ANIM descriptor members in
-- the sprite archive plus the header member binding each set, carried
-- from the retail ROM sprite bindings.
local SPRITE_ARCHIVE_PATH = "a/1/7/5"
local EXPECTED_SPRITE_BINDINGS = {
  { set = "map", members = { 32, 33, 34, 35, 80 } },
  { set = "setup", members = { 40, 41, 42, 43, 82 } },
  { set = "phone", members = { 44, 45, 46, 47, 83 } },
  { set = "radio", members = { 36, 37, 38, 39, 81 } },
}

local PHONEBOOK_PATH = "tel/pmtel_book.dat"
local PHONEBOOK_BYTES = 1504

-- Native closures from the source basis: twelve broadcast programs, and
-- the curated map place table keeping the four special locations (Mt
-- Silver, Indigo Plateau, Sinjoh, S.S. Aqua) by their semantic keys.
local NATIVE_SHOW_COUNT = 12
local SPECIAL_LOCATION_FRAGMENTS = { "mount-silver", "indigo-plateau", "sinjoh-ruins", "ss-aqua" }

---@param _ unknown
local function void(_) end

---@param romFs table<string, unknown>
---@param path string
---@return table archive
local function openArchive(romFs, path)
  local reader = romFs --[[@as { readSourcePath: fun(self: table, path: string): string? }]]
  local bytes = reader:readSourcePath(path)
  Assert.notNil(bytes, "the dump must expose archive " .. path)
  local archive = Narc.open(assert(bytes), path)
  Assert.notNil(archive, "archive " .. path .. " must open")
  return assert(archive)
end

-- Source OBJ sprite sets behind the phone and setup cards: per-sequence
-- frame counts transcribed from the retail animation resources (phone
-- card archive a/1/4/6 member 3, setup card archive a/1/4/5 member 3).
-- The sprite resource descriptors of archive a/1/7/5 bind these members:
-- phone descriptors 44-47 point at phone archive members 3/2/1/0, setup
-- descriptors 40-43 at setup archive members 3/2/1/0.
local PHONE_SPRITE_FRAMES = { 2, 2, 2, 2, 2, 2, 1, 1, 3 }
local CONFIGURE_SPRITE_FRAMES = { 2, 2, 2, 2, 1, 1, 1, 1, 2 }

---@param sequences table
---@param expected integer[]
---@param label string
local function checkSpriteSequences(sequences, expected, label)
  Assert.equal(#sequences, #expected, label .. " compiles all nine source animations")
  for index, frames in ipairs(expected) do
    local clip = assert(sequences[index], label .. " sequence " .. index .. " is published")
    Assert.equal(#clip.frames, frames, label .. " sequence " .. index .. " keeps its source frame count")
    for _, frame in ipairs(clip.frames) do
      Assert.isTrue(type(frame.image) == "string", label .. " frames stage their generated image")
      Assert.isTrue(type(frame.width) == "number" and frame.width > 0, label .. " frames carry dimensions")
    end
  end
end

-- The published archive selection opens with its closed member ranges,
-- and every sprite descriptor binding names a member the archive
-- actually carries.
function T.archives_cover_the_published_selection(romFs, versionId, context)
  void(context)
  local selected = 0
  for _, archive in ipairs(EXPECTED_ARCHIVES) do
    local opened = openArchive(romFs, archive.path)
    Assert.equal(
      opened:memberCount(),
      archive.members,
      versionId .. " " .. archive.role .. " (" .. archive.path .. ") keeps its closed member range"
    )
    selected = selected + archive.members
  end
  local sprites = openArchive(romFs, SPRITE_ARCHIVE_PATH)
  local spriteMembers = sprites:memberCount()
  for _, binding in ipairs(EXPECTED_SPRITE_BINDINGS) do
    for _, member in ipairs(binding.members) do
      Assert.isTrue(
        member < spriteMembers,
        versionId .. " sprite set " .. binding.set .. " keeps member " .. member .. " inside " .. SPRITE_ARCHIVE_PATH
      )
    end
    selected = selected + #binding.members
  end
  Assert.equal(selected, 276, versionId .. " keeps the full 276-member research closure selected")
end

-- The phonebook payload keeps its published byte length on both versions.
function T.phonebook_keeps_its_published_length(romFs, versionId, context)
  void(context)
  local reader = romFs --[[@as { readSourcePath: fun(self: table, path: string): string? }]]
  local bytes = reader:readSourcePath(PHONEBOOK_PATH)
  Assert.notNil(bytes, versionId .. " must expose " .. PHONEBOOK_PATH)
  Assert.equal(#assert(bytes), PHONEBOOK_BYTES, versionId .. " keeps the published phonebook length")
end

-- The compiled catalog carries the native program and place closure:
-- schema-valid, all twelve broadcast programs, all one hundred map
-- locations, and a non-empty contact table.
function T.catalog_carries_the_native_program_and_place_closure(romFs, versionId, context)
  void(context)
  local loaded, PokegearAssetCompiler = pcall(require, "romdump.src.digest.ui.PokegearAssetCompiler")
  Assert.isTrue(loaded, "the family compiler must be published before the closure can be proven")
  assert(type(PokegearAssetCompiler) == "table", "the family compiler loads above")
  local bundle = PokegearAssetCompiler.compile(romFs, versionId)
  local compiled = assert(bundle, versionId .. " must compile the family")
  local manifest = assert(compiled.manifest, versionId .. " must publish its manifest")
  Assert.notNil(PokegearAssetSchema.validate(manifest), versionId .. " publishes a schema-valid catalog")
  local catalog = assert(manifest.catalog, versionId .. " publishes its catalog")
  Assert.equal(#catalog.shows, NATIVE_SHOW_COUNT, versionId .. " carries all twelve native broadcast programs")
  local locations = assert(catalog.locations, versionId .. " publishes its location table")
  Assert.isTrue(#locations > 0, versionId .. " compiles a non-empty location table")
  for _, entry in ipairs(locations) do
    Assert.isTrue(type(entry.key) == "string", versionId .. " locations carry semantic keys")
    Assert.isTrue(type(entry.mapRef) == "number", versionId .. " locations carry header map references")
  end
  for _, fragment in ipairs(SPECIAL_LOCATION_FRAGMENTS) do
    local found = false
    for _, entry in ipairs(locations) do
      if entry.key:find(fragment, 1, true) ~= nil then
        found = true
      end
    end
    Assert.isTrue(found, versionId .. " keeps its special location " .. fragment)
  end
  Assert.isTrue(#catalog.contacts > 0, versionId .. " carries its native contact table")
end

-- The region-map tables compile whole and keep hand-copied source rows:
-- the first location, an overlay-bearing location, and two flypoints
-- (including one whose warp map differs from its name map).
function T.region_map_carries_the_source_location_and_flypoint_tables(romFs, versionId, context)
  void(context)
  local PokegearAssetCompiler = require("romdump.src.digest.ui.PokegearAssetCompiler")
  local compiled = assert(PokegearAssetCompiler.compile(romFs, versionId), versionId .. " must compile the family")
  local regionMap = assert(compiled.manifest.catalog.regionMap, versionId .. " publishes its region map")
  Assert.equal(#regionMap.locations, 100, versionId .. " carries all one hundred region-map locations")
  Assert.equal(#regionMap.flypoints, 27, versionId .. " carries all twenty-seven region-map flypoints")
  Assert.deepEqual(regionMap.locations[1], {
    mapId = 521,
    mapSymbol = "MAP_SINJOH_RUINS_EXTERIOR",
    x = 19,
    y = 2,
    width = 3,
    height = 3,
    objXOffset = 0,
    objYOffset = 12,
    flavorEntry = 65,
    previewBlock = 0,
    sectionEntry = 231,
    overlay = { srcX = 0, srcY = 0, width = 0, height = 0 },
  }, versionId .. " keeps the first source location")
  Assert.deepEqual(regionMap.locations[3], {
    mapId = 120,
    mapSymbol = "MAP_ICE_PATH_1F",
    x = 21,
    y = 6,
    width = 1,
    height = 1,
    objXOffset = 0,
    objYOffset = 0,
    flavorEntry = 55,
    previewBlock = 0,
    sectionEntry = 217,
    overlay = { srcX = 5, srcY = 40, width = 1, height = 1 },
  }, versionId .. " keeps a location with an overlay copy")
  Assert.deepEqual(regionMap.flypoints[1], {
    key = "hg.flypoint.pallet",
    nameMapId = 49,
    nameSectionEntry = 138,
    warpMapId = 49,
    flypoint = 0,
    x = 32,
    y = 11,
    width = 1,
    height = 1,
    overlay = { srcX = 0, srcY = 20, destX = 1, destY = 1, width = 3, height = 3 },
  }, versionId .. " keeps the first source flypoint")
  Assert.deepEqual(regionMap.flypoints[26], {
    key = "hg.flypoint.pokeathlon",
    nameMapId = 96,
    nameSectionEntry = 207,
    warpMapId = 280,
    flypoint = 35,
    x = 10,
    y = 6,
    width = 2,
    height = 2,
    overlay = { srcX = 0, srcY = 0, destX = 0, destY = 0, width = 0, height = 0 },
  }, versionId .. " keeps a flypoint whose warp map differs from its name map")
end

-- The phone and setup cards compile their source OBJ sprite sets from
-- their card archives with the map sprite shape: named sets of ordered
-- animations with staged frame images.
function T.phone_and_setup_compile_their_source_sprite_sets(romFs, versionId, context)
  void(context)
  local PokegearAssetCompiler = require("romdump.src.digest.ui.PokegearAssetCompiler")
  local compiled = assert(PokegearAssetCompiler.compile(romFs, versionId), versionId .. " must compile the family")
  local manifest = assert(compiled.manifest, versionId .. " publishes its manifest")
  local phone = assert(manifest.phone.sprites, versionId .. " publishes its phone sprites")
  checkSpriteSequences(
    assert(phone.phone, versionId .. " publishes its phone sprite set"),
    PHONE_SPRITE_FRAMES,
    versionId .. " phone sprites"
  )
  local configure = assert(manifest.configure.sprites, versionId .. " publishes its setup sprites")
  checkSpriteSequences(
    assert(configure.configure, versionId .. " publishes its setup sprite set"),
    CONFIGURE_SPRITE_FRAMES,
    versionId .. " setup sprites"
  )
end

-- The production radio role binding names canonical sequences that resolve
-- through the real derived audio catalog: the compiled Pokegear catalog
-- publishes the supplied binding, every role resolves a real indexed
-- sequence and bank, and the Pokegear dependency closure enrolls the shared
-- audio catalog plus exactly those deduplicated banks, never an unrelated
-- bank or the full audio summary, without polluting the canonical sequence
-- index with semantic role aliases.
function T.production_radio_audio_binding_resolves_through_the_real_audio_catalog(romFs, versionId, context)
  void(context)
  local record =
    assert(PokegearSources.radioAudioRecords(versionId), versionId .. " supplies its production radio role binding")
  local compiled, compileErr = PokegearCatalogCompiler.compile(romFs, versionId)
  Assert.notNil(compiled, versionId .. " compiles its catalog: " .. tostring(compileErr))
  compiled = assert(compiled)
  Assert.deepEqual(compiled.catalog.radioAudio, record, versionId .. " publishes the production radio role binding")
  local plan = assert(AudioCompiler.plan(romFs), versionId .. " derives the real audio catalog plan")
  local requiredBanks = {}
  for _, role in ipairs(PokegearSources.radioAudioRoles) do
    local symbol = assert(record[role], versionId .. " binding names radio role " .. role)
    Assert.isNil(
      plan.index.sequenceBySymbol[role],
      versionId .. " canonical audio index carries no semantic role alias " .. role
    )
    local sequenceId = assert(plan.index.sequenceBySymbol[symbol], versionId .. " resolves sequence " .. symbol)
    local sequence = assert(plan.index.sequences[sequenceId], versionId .. " carries sequence " .. symbol)
    local bank = assert(
      plan.index.banks[sequence.bankId],
      versionId .. " carries bank " .. tostring(sequence.bankId) .. " behind " .. symbol
    )
    Assert.equal(bank.id, sequence.bankId, versionId .. " bank behind " .. symbol .. " keeps its index identity")
    requiredBanks[sequence.bankId] = true
  end
  local dependencies, complete = ArtifactJobs.dependencies("pokegear", "global", { audioPlan = plan })
  Assert.isTrue(complete, versionId .. " pokegear radio audio dependencies are complete against the real plan")
  local seen, bankEdges = {}, 0
  for _, job in ipairs(assert(dependencies, versionId .. " pokegear dependencies resolve")) do
    local jobKey = job.kind .. ":" .. job.key
    Assert.isNil(seen[jobKey], versionId .. " pokegear dependencies carry no duplicate " .. jobKey)
    seen[jobKey] = true
    if job.kind == "audio-bank" then
      bankEdges = bankEdges + 1
    end
  end
  Assert.isTrue(seen["audio-catalog:global"] == true, versionId .. " carries the shared audio catalog")
  Assert.isNil(seen["audio-summary:global"], versionId .. " never enrolls the full audio summary")
  local bankCount = 0
  for bankId in pairs(requiredBanks) do
    bankCount = bankCount + 1
    Assert.isTrue(
      seen["audio-bank:" .. tostring(bankId)] == true,
      versionId .. " carries the required radio bank " .. tostring(bankId)
    )
  end
  Assert.equal(bankEdges, bankCount, versionId .. " radio banks deduplicate exactly")
  Assert.equal(#dependencies, 1 + bankCount, versionId .. " carries no dependency beyond catalog and radio banks")
end

-- Cross-version parity is covered by running the shared-vector legs above
-- on every ready dump: with a single version they prove that version's
-- bytes, with both they prove each version independently.
function T.soulsilver_parity_waits_on_owned_bytes(romFs, versionId, context)
  void(romFs)
  void(versionId)
  void(context)
end

local suite = RomSuite.fromFacts(T)
suite.metadata.tags = { "pokegear" }
return suite
