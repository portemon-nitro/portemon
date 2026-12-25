-- Startup-cluster source bindings for the production plan: the
-- fresh-game initializer and walking-loader roots and the leaves they
-- finalize from. This module is the home for the startup/new-game
-- roots (title, opening scenes, intro, starter choice, ending land
-- here as their slices arrive).

local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local NewGameInitCache = require("libs.assets.src.newgame.NewGameInitCache")
local StartupAssetCache = require("libs.assets.src.StartupAssetCache")
local IntroAssetCache = require("libs.assets.src.newgame.IntroAssetCache")
local IntroAssets = require("romdump.src.config.IntroAssets")
local EndingAssetCache = require("libs.assets.src.ending.EndingAssetCache")
local EndingSources = require("romdump.src.config.EndingSources")
local SummarySources = require("romdump.src.config.SummarySources")
local HgssArchives = require("romdump.src.config.HgssArchives")
local Manifest = require("romdump.src.config.FieldActors")
local ScriptMembers = require("romdump.src.catalog.hgss.script_members")
local StartupSources = require("romdump.src.config.StartupSources")
local OpeningMovieSources = require("romdump.src.config.OpeningMovieSources")
local StdScriptCatalog = require("romdump.src.catalog.hgss.std_script_catalog")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local ModelAsset = require("libs.assets.src.model.ModelAsset")
local StarterChoiceAssetCache = require("libs.assets.src.StarterChoiceAssetCache")
local StarterChoiceSources = require("romdump.src.config.StarterChoiceSources")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local FieldMessages = require("romdump.src.config.FieldMessages")

local literal = require("romdump.src.build.recipes.field.FieldEntry").literal

local Startup = {}

local LEAF_NAME = "new-game-init.source"
local LEAF_ROLE = "standard-init"
local LOADER_LEAF_NAME = "startup-loader.visuals"

-- The standard-init script member is selected through the frozen
-- standard-script catalog, exactly as the retired compiler selected it:
-- the group whose threshold names `init` carries the member.
local function standardInitMember()
  local stdCatalog = StdScriptCatalog
  for _, group in ipairs(stdCatalog.groups) do
    if stdCatalog.namesById[group.threshold] == "init" then
      return group.member
    end
  end
  error("standard-script catalog has no 'init' group")
end

-- Builds the new-game-init emit.bundle finalize payload from the adopted
-- source fact. The leaf carries the standard-init member's stored bytes
-- and their sha1; the payload decodes that one member (through the
-- extracted scr_seq decoder shared with the retired compiler), compiles
-- the ordered operations, and stamps the marker exactly as the oracle
-- did: hashLua over the whole artifact under the profile romSha1.
function Startup.buildNewGameInitFinalize(results, romSha1, versionId)
  local metadata = assert(results[LEAF_NAME], "new-game-init finalize needs the adopted source leaf result")
  local fact = assert(metadata.facts and metadata.facts[1], "new-game-init source fact is absent")
  assert(fact.role == LEAF_ROLE, "new-game-init source fact role mismatch: " .. tostring(fact.role))
  assert(type(fact.sha1) == "string" and fact.sha1 ~= "", "new-game-init source fact carries no sha1")
  assert(type(fact.values) == "table", "new-game-init source fact carries no member values")
  local parts = {}
  for i, byte in ipairs(fact.values) do
    parts[i] = string.char(byte)
  end
  local bytes = table.concat(parts)
  assert(#bytes == fact.size, "new-game-init source fact size mismatch")

  local member = standardInitMember()
  local sourcePath = "romfs/" .. HgssArchives.resolve("field_scripts", versionId).path
  local ScriptBinaryDecoder = require("romdump.src.build.recipes.StartupScriptDecoder")
  local memberIr = assert(
    ScriptBinaryDecoder.parseMember(bytes, member, sourcePath, {
      msgBank = ScriptMembers.banks[member],
      catalog = { flags = require("romdump.src.catalog.hgss.flags").byId },
    }),
    "standard init script member is not decodable"
  )
  local script = assert(memberIr.scripts[0], "standard init script has no script index 0")

  local instructions = {}
  for _, ins in ipairs(script.instructions) do
    local operands = {}
    for operandIndex, operand in ipairs(ins.operands) do
      operands[operandIndex] = operand.raw
    end
    instructions[#instructions + 1] = { mnemonic = ins.name:gsub("^ScrCmd_", ""), operands = operands }
  end

  local NewGameInitCompiler = require("romdump.src.build.recipes.support.NewGameInitCompiler")
  local artifact = NewGameInitCompiler.compile({
    versionId = versionId,
    standardScriptMember = member,
    instructions = instructions,
    symbolTable = FieldScriptSymbols.flagsByName,
    variableSymbols = FieldScriptSymbols.variablesByName,
    sourceSha1 = fact.sha1,
  })

  local Hashing = require("romdump.src.build.Hashing")
  local marker = NewGameInitCache.marker(romSha1, Hashing.hashLua(artifact))
  return {
    records = {
      { role = "init", kind = "lua", value = literal(artifact) },
      { role = "marker", kind = "bytes", value = marker },
    },
    references = {},
  }
end

local function archiveInfo(alias, versionId)
  local resolved = HgssArchives.resolve(alias, versionId)
  return { symbol = resolved.symbol, alias = resolved.alias, narcId = resolved.narcId }
end

local function archivePath(alias, versionId)
  return HgssArchives.resolve(alias, versionId).path
end

local function sortedKeys(set)
  local keys = {}
  for key in pairs(set) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  return keys
end

local function idleModes()
  local modes = {}
  for family, mode in pairs(Manifest.idleModeByActorFamily) do
    modes[#modes + 1] = { family = family, mode = mode }
  end
  table.sort(modes, function(a, b)
    return a.family < b.family
  end)
  return modes
end

local function gestureBindings()
  local groups = {}
  for _, key in ipairs(sortedKeys(Manifest.gestures.bindings)) do
    local gestures = {}
    for _, binding in ipairs(Manifest.gestures.bindings[key]) do
      gestures[#gestures + 1] = {
        rangeIndex = binding.rangeIndex,
        name = binding.name,
        displayOffset = {
          x = binding.displayOffset.x,
          y = binding.displayOffset.y,
          z = binding.displayOffset.z,
        },
      }
    end
    groups[#groups + 1] = { key = key, gestures = gestures }
  end
  return groups
end

local function facingShifts(units)
  local shifts = {}
  for _, direction in ipairs(Manifest.directionOrder) do
    shifts[#shifts + 1] = { direction = direction, x = units[direction].x, z = units[direction].z }
  end
  return shifts
end

local function loaderSubjects()
  local subjects = {}
  for _, subject in ipairs(StartupSources.loaderSubjects()) do
    subjects[#subjects + 1] = { key = subject.key, spriteId = subject.spriteId }
  end
  return subjects
end

local function loaderLeaf(version)
  local tables = Manifest.tables
  return {
    name = LOADER_LEAF_NAME,
    operation = "hgss.startup_loader_visuals",
    sources = {
      overlay = { kind = "overlay", cpu = Manifest.overlay.cpu, overlayId = Manifest.overlay.overlayId },
      models = { kind = "rom_file", path = archivePath(Manifest.archive.alias, version.id) },
      statics = {
        kind = "rom_file",
        path = archivePath(Manifest.staticModels.archive.alias, version.id),
      },
    },
    parameters = {
      graphicsAddress = tables.graphics.address,
      expectedRecordCount = tables.graphics.expectedRecordCount,
      expectedTerminatorOffset = tables.graphics.expectedTerminatorOffset,
      descriptorsAddress = tables.descriptors.address,
      descriptorCount = tables.descriptors.count,
      modelKeysAddress = tables.modelKeys.address,
      timelineKeysAddress = tables.timelineKeys.address,
      effectFlagsAddress = tables.effectFlags.address,
      effectFlagsCount = tables.effectFlags.count,
      staticDescriptor = Manifest.staticModels.descriptor,
      staticTableAddress = Manifest.staticModels.table.address,
      staticTableCount = Manifest.staticModels.table.count,
      reflectionMemberId = Manifest.reflection.memberId,
      directionOrder = Manifest.directionOrder,
      pivotX = Manifest.placement.pivot.x,
      pivotY = Manifest.placement.pivot.y,
      modelOffsetX = Manifest.placement.modelOffset.x,
      modelOffsetY = Manifest.placement.modelOffset.y,
      modelOffsetZ = Manifest.placement.modelOffset.z,
      billboardMode = Manifest.placement.billboardMode,
      mirrorEastWest = Manifest.placement.mirrorEastWest,
      sourceUnitsPerTile = 16,
      followerDisplayOffset = -(2 * 4096) / (16 * 4096),
      largeModelKey = Manifest.largePokemonModelKey,
      idleModes = idleModes(),
      legendBirdKeys = sortedKeys(Manifest.gestures.legendBirdKeys),
      gestureBindings = gestureBindings(),
      facingShiftsLarge = facingShifts(Manifest.facingShiftUnits.large),
      facingShiftsStandard = facingShifts(Manifest.facingShiftUnits.standard),
      subjects = loaderSubjects(),
      modelsInfo = archiveInfo(Manifest.archive.alias, version.id),
      staticsInfo = archiveInfo(Manifest.staticModels.archive.alias, version.id),
    },
    outputs = {
      atlases = {
        kind = "key",
        directory = "assets/generated/startup/loader/subjects/",
        suffix = ".g4im",
      },
    },
    size = "normal",
  }
end

-- Mirrors the retired compiler's east-walk gate over the adopted subject
-- facts: an atlas render whose east walk carries at least two distinct
-- frames. The cache validator re-checks the same contract at readback.
local function assertEastWalk(fact)
  local walk = fact.eastWalk
  assert(fact.kind == "atlas", "startup subject " .. fact.key .. " is not an atlas visual")
  assert(
    type(walk) == "table" and type(walk.frames) == "table",
    "startup subject " .. fact.key .. " has no east-facing walk clip"
  )
  local distinct = {}
  for _, segment in ipairs(walk.frames) do
    distinct[segment.frameIndex] = true
  end
  local count = 0
  for _ in pairs(distinct) do
    count = count + 1
  end
  assert(count >= 2, "startup subject " .. fact.key .. " walk clip has fewer than two distinct frames")
end

-- Builds the startup-loader emit.bundle finalize payload from the adopted
-- visuals projection. The catalog is the oracle manifest field-for-field
-- (east-only visuals at the bottom-center pivot) plus a generation stamp
-- derived deterministically from the adopted facts under the profile
-- romSha1: the reader requires a non-empty generation identity and the
-- runtime consumer compares it only against its own adopted stamp, so
-- identical facts always restamp identically. No marker is published:
-- loader readiness is the catalog reader plus its generation.
function Startup.buildStartupLoaderFinalize(results, romSha1, versionId)
  local result = assert(results[LOADER_LEAF_NAME], "startup-loader finalize needs the adopted visuals result")
  local subjects = assert(result.subjects, "startup-loader visuals projection is absent")
  assert(type(result.atlasPaths) == "table", "startup-loader visuals paths are absent")
  local heroes, followers = {}, {}
  local stampSubjects = {}
  for _, fact in ipairs(subjects) do
    assertEastWalk(fact)
    local visual = {
      render = {
        kind = "atlas",
        frameWidth = fact.frameWidth,
        frameHeight = fact.frameHeight,
        frameCount = fact.frameCount,
      },
      pivot = { x = 0.5, y = 1 },
      directions = { east = { walk = fact.eastWalk } },
    }
    local entry = { atlasPath = fact.atlasPath, visual = visual }
    local bucket, name = fact.key:match("^(heroes)/(.+)$")
    if bucket == nil then
      bucket, name = fact.key:match("^(followers)/(.+)$")
    end
    assert(bucket ~= nil, "startup subject key is malformed: " .. tostring(fact.key))
    if bucket == "heroes" then
      heroes[name] = entry
    else
      followers[name] = entry
    end
    stampSubjects[#stampSubjects + 1] = {
      key = fact.key,
      spriteId = fact.spriteId,
      kind = fact.kind,
      frameWidth = fact.frameWidth,
      frameHeight = fact.frameHeight,
      frameCount = fact.frameCount,
      atlasSha1 = fact.atlasSha1,
      eastWalk = fact.eastWalk,
    }
  end
  local Hashing = require("romdump.src.build.Hashing")
  local generationId = "startup-loader-"
    .. Hashing.hashLua({ romSha1 = romSha1, versionId = versionId, subjects = stampSubjects })
  local manifest = {
    schema = DerivedAssetContract.startupWalker.schema,
    versionId = versionId,
    generationId = generationId,
    heroes = heroes,
    followers = followers,
  }
  local references = {}
  for _, path in ipairs(result.atlasPaths) do
    references[#references + 1] = path
  end
  table.sort(references)
  return {
    records = {
      { role = "catalog", kind = "lua", value = literal(manifest) },
    },
    references = references,
  }
end

local INTRO_FACTS_LEAF = "intro.source-facts"
local INTRO_BACKGROUND_LEAF = "intro.background"
local INTRO_TONE_LEAF = "intro.gender-selector-tone"

local INTRO_LEAF_NAMES = {
  INTRO_FACTS_LEAF,
  INTRO_BACKGROUND_LEAF,
  "intro.oak",
  "intro.male",
  "intro.female",
  INTRO_TONE_LEAF,
  "intro.shrink_male",
  "intro.shrink_female",
  "intro.gender_male",
  "intro.gender_female",
  "intro.naming_male",
  "intro.naming_male.metadata",
  "intro.naming_female",
  "intro.naming_female.metadata",
  "intro.ball_open",
  "intro.marill_appear",
  "intro.marill",
}

local function introMember(path, memberId)
  return { kind = "narc_member", path = path, memberId = memberId, lz10 = "auto" }
end

local function introFramesOutput(id)
  return {
    kind = "id",
    directory = IntroAssetCache.assetDir() .. "/" .. id .. "-",
    suffix = ".g4im",
    minDigits = 1,
    idBase = 1,
  }
end

local function introFamilies(version)
  local cfg = IntroAssets
  local res = cfg.ball_open.resourceResolution
  local introPath = archivePath(cfg.archive, version.id)
  local resdatPath = archivePath(res.archive, version.id)
  local namingPath = archivePath(cfg.naming.archive, version.id)
  local variantMember = cfg.variant(version.id)
  local genderBgPalette = cfg.genderBackground.palettes[version.id]
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end

  local facts = {}
  local function fact(role, path, memberId)
    facts[#facts + 1] = { role = role, source = introMember(path, memberId) }
  end
  fact("intro-palette-layout", resdatPath, res.paletteTable)
  fact("background:char", introPath, cfg.background.char)
  fact("background:palette", introPath, variantMember)
  fact("background:screen", introPath, cfg.background.screen)
  for _, entry in ipairs({
    { "oak", cfg.oak },
    { "male", cfg.gender.male },
    { "female", cfg.gender.female },
  }) do
    local id, spec = entry[1], entry[2]
    fact(id .. ":char", introPath, spec.char)
    fact(id .. ":palette", introPath, spec.palette)
    fact(id .. ":screen", introPath, spec.screen)
  end
  fact("gender-selector:char", introPath, cfg.genderBackground.char)
  fact("gender-selector:palette", introPath, genderBgPalette)
  for _, gender in ipairs({ "male", "female" }) do
    local spec = cfg.shrink[gender]
    local prefix = "shrink_" .. gender
    fact(prefix .. ":screen", introPath, spec.screen)
    fact(prefix .. ":palette", introPath, spec.palette)
    for index, charMember in ipairs(spec.chars) do
      fact(prefix .. ":char:" .. index, introPath, charMember)
    end
  end
  for _, gender in ipairs({ "male", "female" }) do
    local prefix = "naming-" .. gender
    fact(prefix .. ":char", namingPath, cfg.naming.char)
    fact(prefix .. ":palette", namingPath, cfg.naming.palette)
    fact(prefix .. ":cell", namingPath, cfg.naming.cell)
    fact(prefix .. ":animation", namingPath, cfg.naming.animation)
  end
  for _, id in ipairs({ "gender_male", "gender_female", "ball_open", "marill_appear", "marill" }) do
    fact(id .. ":resdat-header", resdatPath, res.header)
    fact(id .. ":resdat-char-table", resdatPath, res.charTable)
    fact(id .. ":resdat-palette-table", resdatPath, res.paletteTable)
    fact(id .. ":resdat-cell-table", resdatPath, res.cellTable)
    fact(id .. ":resdat-animation-table", resdatPath, res.animationTable)
  end
  add({
    name = INTRO_FACTS_LEAF,
    operation = "hgss.source_facts",
    sources = {},
    parameters = { facts = facts },
    outputs = {},
    size = "normal",
  })

  add({
    name = INTRO_BACKGROUND_LEAF,
    operation = "nitro.g2d.screen",
    sources = {
      character = introMember(introPath, cfg.background.char),
      palette = introMember(introPath, variantMember),
      screen = introMember(introPath, cfg.background.screen),
    },
    parameters = { transparentZero = true, backdrop = false, gradientReduce = true },
    outputs = {
      image = { kind = "file", path = IntroAssetCache.assetDir() .. "/background.g4im" },
    },
    size = "normal",
  })

  local function screenLeaf(id, charMembers, paletteMember, screenMember)
    local characters = {}
    for _, memberId in ipairs(charMembers) do
      characters[#characters + 1] = introMember(introPath, memberId)
    end
    add({
      name = "intro." .. id,
      operation = "nitro.g2d.screen",
      sources = {
        characters = characters,
        palette = introMember(introPath, paletteMember),
        screen = introMember(introPath, screenMember),
      },
      parameters = { transparentZero = true, backdrop = false, alphaCropUnion = true },
      outputs = { frames = introFramesOutput(id) },
      size = "normal",
    })
  end
  screenLeaf("oak", { cfg.oak.char }, cfg.oak.palette, cfg.oak.screen)
  screenLeaf("male", { cfg.gender.male.char }, cfg.gender.male.palette, cfg.gender.male.screen)
  screenLeaf("female", { cfg.gender.female.char }, cfg.gender.female.palette, cfg.gender.female.screen)
  screenLeaf("shrink_male", cfg.shrink.male.chars, cfg.shrink.male.palette, cfg.shrink.male.screen)
  screenLeaf("shrink_female", cfg.shrink.female.chars, cfg.shrink.female.palette, cfg.shrink.female.screen)

  add({
    name = INTRO_TONE_LEAF,
    operation = "nitro.g2d.palette",
    sources = { palette = introMember(introPath, genderBgPalette) },
    parameters = { banks = { 0 }, entries = { cfg.genderSelector.defaultToneEntry } },
    outputs = {},
    size = "normal",
  })

  local function resdatLeaf(id, spec, projectRecords)
    add({
      name = "intro." .. id,
      operation = "nitro.g2d.resdat_frames",
      sources = {
        characterList = introMember(resdatPath, res.charTable),
        paletteList = introMember(resdatPath, res.paletteTable),
        cellList = introMember(resdatPath, res.cellTable),
        animationList = introMember(resdatPath, res.animationTable),
        header = introMember(resdatPath, res.header),
        archive = { kind = "rom_file", path = archivePath(spec.archive, version.id) },
      },
      parameters = {
        setIndex = spec.resourceSet,
        expectedNarcId = res.sourceNarcId,
        sequences = { { sequenceId = spec.animationIndex, name = id } },
        projectRecords = projectRecords or nil,
        unionCanvas = true,
        absolutePalette = { engine = spec.vram, paletteNumber = spec.paletteNumber },
      },
      outputs = {
        frames = {
          kind = "id",
          directory = IntroAssetCache.assetDir() .. "/",
          separator = "-",
          suffix = ".g4im",
          minDigits = 1,
          idBase = 1,
        },
      },
      size = "normal",
    })
  end
  resdatLeaf("gender_male", cfg.genderSelectors.male, true)
  resdatLeaf("gender_female", cfg.genderSelectors.female, false)
  resdatLeaf("ball_open", cfg.ball_open, false)
  resdatLeaf("marill_appear", cfg.marill_appear, false)
  resdatLeaf("marill", cfg.marill, false)

  for _, gender in ipairs({ "male", "female" }) do
    local id = "naming_" .. gender
    add({
      name = "intro." .. id,
      operation = "nitro.g2d.animation",
      sources = {
        character = introMember(namingPath, cfg.naming.char),
        palette = introMember(namingPath, cfg.naming.palette),
        cells = introMember(namingPath, cfg.naming.cell),
        animation = introMember(namingPath, cfg.naming.animation),
      },
      parameters = {
        sequenceId = cfg.naming.animationIndexes[gender],
        paletteOverride = cfg.naming.paletteNumber,
        unionCanvas = true,
      },
      outputs = { frames = introFramesOutput(id) },
      size = "normal",
    })
    add({
      name = "intro." .. id .. ".metadata",
      operation = "nitro.g2d.animation_metadata",
      sources = { animation = introMember(namingPath, cfg.naming.animation) },
      parameters = { sequenceIds = { cfg.naming.animationIndexes[gender] } },
      outputs = {},
      size = "normal",
    })
  end

  add({
    name = "intro",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = IntroAssetCache.manifestPath() },
      provenance = { kind = "file", path = IntroAssetCache.provenancePath() },
      marker = { kind = "file", path = IntroAssetCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

-- Builds the intro emit.bundle finalize payload from the adopted leaf
-- projections. The dependency list, widget assembly and marker mirror
-- the retired compiler field-for-field; the palette layout is rebuilt
-- in Lua over the projected resdat records and cross-checked against
-- each rendering leaf's absolute-palette projection.
function Startup.buildIntroFinalize(results, romSha1, versionId)
  local cfg = IntroAssets
  local res = cfg.ball_open.resourceResolution
  local Hashing = require("romdump.src.build.Hashing")
  local IntroObjPaletteResolver = require("romdump.src.build.recipes.support.IntroObjPaletteResolver")

  local function result(name)
    return assert(results[name], "intro finalize needs the adopted leaf result for " .. name)
  end
  local factSha = {}
  for _, fact in ipairs(assert(result(INTRO_FACTS_LEAF).facts, "intro source facts are absent")) do
    assert(
      type(fact.sha1) == "string" and fact.sha1 ~= "",
      "intro source fact carries no sha1: " .. tostring(fact.role)
    )
    factSha[fact.role] = fact.sha1
  end
  local function shaOf(role)
    return assert(factSha[role], "intro source fact is absent: " .. role)
  end

  local variantMember = cfg.variant(versionId)
  local genderBgPalette = cfg.genderBackground.palettes[versionId]
  local dependencies = {}
  local function dep(archive, memberId, role, sha1)
    dependencies[#dependencies + 1] = { archive = archive, memberId = memberId, role = role, sha1 = sha1 }
  end
  dep(res.archive, res.paletteTable, "intro-palette-layout", shaOf("intro-palette-layout"))
  dep(cfg.archive, cfg.background.char, "background:char", shaOf("background:char"))
  dep(cfg.archive, variantMember, "background:palette", shaOf("background:palette"))
  dep(cfg.archive, cfg.background.screen, "background:screen", shaOf("background:screen"))
  for _, entry in ipairs({
    { "oak", cfg.oak },
    { "male", cfg.gender.male },
    { "female", cfg.gender.female },
  }) do
    local id, spec = entry[1], entry[2]
    dep(cfg.archive, spec.char, id .. ":char", shaOf(id .. ":char"))
    dep(cfg.archive, spec.palette, id .. ":palette", shaOf(id .. ":palette"))
    dep(cfg.archive, spec.screen, id .. ":screen", shaOf(id .. ":screen"))
  end
  dep(cfg.archive, cfg.genderBackground.char, "gender-selector:char", shaOf("gender-selector:char"))
  dep(cfg.archive, genderBgPalette, "gender-selector:palette", shaOf("gender-selector:palette"))

  local function resolveDeps(id)
    dep(res.archive, res.header, id .. ":resdat-header", shaOf(id .. ":resdat-header"))
    dep(res.archive, res.charTable, id .. ":resdat-char-table", shaOf(id .. ":resdat-char-table"))
    dep(res.archive, res.paletteTable, id .. ":resdat-palette-table", shaOf(id .. ":resdat-palette-table"))
    dep(res.archive, res.cellTable, id .. ":resdat-cell-table", shaOf(id .. ":resdat-cell-table"))
    dep(res.archive, res.animationTable, id .. ":resdat-animation-table", shaOf(id .. ":resdat-animation-table"))
  end
  local function cellAnimDeps(id, specArchive, leafResult)
    local dash = id:gsub("_", "-")
    dep(specArchive, leafResult.character.fileId, dash .. ":char", leafResult.character.decodedSha1)
    dep(specArchive, leafResult.absolutePalette.fileId, dash .. ":palette", leafResult.absolutePalette.decodedSha1)
    dep(specArchive, leafResult.cell.fileId, dash .. ":cell", leafResult.cell.decodedSha1)
    dep(specArchive, leafResult.animation.fileId, dash .. ":animation", leafResult.animation.decodedSha1)
  end
  resolveDeps("gender_male")
  cellAnimDeps("gender_male", cfg.genderSelectors.male.archive, result("intro.gender_male"))
  resolveDeps("gender_female")
  cellAnimDeps("gender_female", cfg.genderSelectors.female.archive, result("intro.gender_female"))
  for _, gender in ipairs({ "male", "female" }) do
    local spec = cfg.shrink[gender]
    local prefix = "shrink_" .. gender
    dep(cfg.archive, spec.screen, prefix .. ":screen", shaOf(prefix .. ":screen"))
    dep(cfg.archive, spec.palette, prefix .. ":palette", shaOf(prefix .. ":palette"))
    for index, charMember in ipairs(spec.chars) do
      dep(cfg.archive, charMember, prefix .. ":char:" .. index, shaOf(prefix .. ":char:" .. index))
    end
  end
  for _, gender in ipairs({ "male", "female" }) do
    local prefix = "naming-" .. gender
    dep(cfg.naming.archive, cfg.naming.char, prefix .. ":char", shaOf(prefix .. ":char"))
    dep(cfg.naming.archive, cfg.naming.palette, prefix .. ":palette", shaOf(prefix .. ":palette"))
    dep(cfg.naming.archive, cfg.naming.cell, prefix .. ":cell", shaOf(prefix .. ":cell"))
    dep(cfg.naming.archive, cfg.naming.animation, prefix .. ":animation", shaOf(prefix .. ":animation"))
  end
  for _, id in ipairs({ "ball_open", "marill_appear", "marill" }) do
    resolveDeps(id)
    cellAnimDeps(id, cfg[id].archive, result("intro." .. id))
  end

  -- Lua palette layout over the projected palette records, cross-checked
  -- against every rendering leaf's native absolute-palette projection
  -- and the header-resolved object ids.
  local projectionSource = result("intro.gender_male")
  local paletteRecords = {}
  for _, record in
    ipairs(assert(projectionSource.lists and projectionSource.lists[2], "intro palette records projection is absent"))
  do
    paletteRecords[#paletteRecords + 1] = {
      objectId = record.objectId,
      narcId = record.narcId,
      fileId = record.fileId,
      compressed = record.compressed and 1 or 0,
      vram = record.vram,
      bankCount = record.bankCount,
    }
  end
  local layout = IntroObjPaletteResolver.build(paletteRecords)
  local resdatSpecs = {
    { "gender_male", cfg.genderSelectors.male },
    { "gender_female", cfg.genderSelectors.female },
    { "ball_open", cfg.ball_open },
    { "marill_appear", cfg.marill_appear },
    { "marill", cfg.marill },
  }
  for _, entry in ipairs(resdatSpecs) do
    local id, spec = entry[1], entry[2]
    local leafResult = result("intro." .. id)
    local owner, localBank = IntroObjPaletteResolver.owner(layout, spec.vram, spec.paletteNumber)
    local projected = assert(leafResult.absolutePalette, "intro absolute palette projection is absent: " .. id)
    assert(owner.narcId == res.sourceNarcId, "intro palette owner leaves the source archive: " .. id)
    assert(projected.objectId == owner.objectId, "intro palette owner disagrees with the Lua layout: " .. id)
    assert(projected.fileId == owner.fileId, "intro palette owner file disagrees with the Lua layout: " .. id)
    assert(projected.localBank == localBank, "intro palette local bank disagrees with the Lua layout: " .. id)
    local row = assert(
      projectionSource.headerSets and projectionSource.headerSets[spec.resourceSet + 1],
      "intro header set projection is absent: " .. id
    )
    assert(row.characterId == leafResult.character.objectId, "intro header char id disagrees: " .. id)
    assert(row.paletteId == leafResult.palette.objectId, "intro header palette id disagrees: " .. id)
    assert(row.cellId == leafResult.cell.objectId, "intro header cell id disagrees: " .. id)
    assert(row.animationId == leafResult.animation.objectId, "intro header animation id disagrees: " .. id)
  end

  local references = {}
  local function noteReference(path)
    references[#references + 1] = path
  end

  local function screenWidget(leafName, duration, provenance)
    local leafResult = result(leafName)
    local frames = assert(leafResult.frames, "intro screen frames are absent: " .. leafName)
    local first = assert(frames[1], "intro screen has no frames: " .. leafName)
    local anchor = {
      x = clamp(first.sourceWidth / 2 - first.originX, 0, first.width),
      y = clamp(first.sourceHeight - first.originY, 0, first.height),
    }
    local widget = {
      image = first.path,
      width = first.width,
      height = first.height,
      anchor = anchor,
      sourceBounds = { x = first.originX, y = first.originY, width = first.width, height = first.height },
      sampling = "nearest",
      provenance = provenance,
      frames = {},
    }
    for index, frame in ipairs(frames) do
      noteReference(frame.path)
      widget.frames[index] = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        duration = duration,
        anchor = anchor,
        element = "none",
        translateX = 0,
        translateY = 0,
        scaleX = 1,
        scaleY = 1,
        rotation = 0,
      }
    end
    return widget
  end

  local function animationWidget(leafName, provenance, sourceCenter, metadataLeafName)
    local leafResult = result(leafName)
    local sequence = (leafResult.sequences and leafResult.sequences[1]) or leafResult
    assert(sequence.frames, "intro animation sequence is absent: " .. leafName)
    local frames = assert(sequence.frames, "intro animation frames are absent: " .. leafName)
    local first = assert(frames[1], "intro animation has no frames: " .. leafName)
    local anchor = {
      x = clamp(-first.originX, 0, first.width),
      y = clamp(-first.originY, 0, first.height),
    }
    local metadataFrames
    if metadataLeafName then
      local metadata = result(metadataLeafName)
      local metadataSequence = assert(
        metadata.sequences and metadata.sequences[1],
        "intro animation metadata sequence is absent: " .. metadataLeafName
      )
      metadataFrames = assert(metadataSequence.frames, "intro animation metadata frames are absent")
      assert(#metadataFrames == #frames, "intro animation metadata frame count disagrees: " .. leafName)
    end
    local widget = {
      image = first.path,
      width = first.width,
      height = first.height,
      anchor = anchor,
      sourceBounds = { x = first.originX, y = first.originY, width = first.width, height = first.height },
      sampling = "nearest",
      provenance = provenance,
      playMode = sequence.playMode,
      loopStartFrameIdx = sequence.loopStartFrameIdx,
      frames = {},
    }
    if sourceCenter then
      widget.sourceCenter = { x = sourceCenter.x, y = sourceCenter.y }
    end
    for index, frame in ipairs(frames) do
      noteReference(frame.path)
      local transform = metadataFrames and metadataFrames[index] or frame
      widget.frames[index] = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        duration = transform.duration,
        anchor = anchor,
        element = transform.element,
        translateX = transform.translateX,
        translateY = transform.translateY,
        scaleX = transform.scaleX,
        scaleY = transform.scaleY,
        rotation = transform.rotation,
      }
    end
    return widget
  end

  local backgroundResult = result(INTRO_BACKGROUND_LEAF)
  assert(backgroundResult.width == 1, "intro background did not reduce to one pixel wide")
  assert(backgroundResult.height == 192, "intro background height is not one screen")
  local backgroundPath = IntroAssetCache.assetDir() .. "/background.g4im"
  assert(backgroundResult.path == backgroundPath, "intro background path does not match its binding")
  noteReference(backgroundPath)

  local toneResult = result(INTRO_TONE_LEAF)
  local toneEntry = assert(toneResult.entries and toneResult.entries[1], "intro selector tone entry is absent")
  local buttons = {}
  for _, gender in ipairs({ "male", "female" }) do
    local bounds = cfg.genderSelector.buttons[gender].bounds
    buttons[gender] = { bounds = { x = bounds.x, y = bounds.y, width = bounds.width, height = bounds.height } }
  end

  local function resdatProvenance(spec)
    return { resourceSet = spec.resourceSet, paletteNumber = spec.paletteNumber, rule = "stable-oam-origin" }
  end
  local widgets = {
    oak = screenWidget("intro.oak", 1, { rule = "alpha-crop-bottom-center" }),
    male = screenWidget("intro.male", 1, { rule = "alpha-crop-bottom-center" }),
    female = screenWidget("intro.female", 1, { rule = "alpha-crop-bottom-center" }),
    shrink_male = screenWidget("intro.shrink_male", 9, {
      rule = "portrait-screen-alpha-union",
      screenMember = cfg.shrink.male.screen,
      paletteMember = cfg.shrink.male.palette,
    }),
    shrink_female = screenWidget("intro.shrink_female", 9, {
      rule = "portrait-screen-alpha-union",
      screenMember = cfg.shrink.female.screen,
      paletteMember = cfg.shrink.female.palette,
    }),
    gender_male = animationWidget(
      "intro.gender_male",
      resdatProvenance(cfg.genderSelectors.male),
      cfg.genderSelectors.male.sourceCenter
    ),
    gender_female = animationWidget(
      "intro.gender_female",
      resdatProvenance(cfg.genderSelectors.female),
      cfg.genderSelectors.female.sourceCenter
    ),
    ball_open = animationWidget("intro.ball_open", resdatProvenance(cfg.ball_open), cfg.ball_open.sourceCenter),
    marill_appear = animationWidget(
      "intro.marill_appear",
      resdatProvenance(cfg.marill_appear),
      cfg.marill_appear.sourceCenter
    ),
    marill = animationWidget("intro.marill", resdatProvenance(cfg.marill), cfg.marill.sourceCenter),
    naming_male = animationWidget("intro.naming_male", {
      animationSequence = cfg.naming.animationIndexes.male,
      paletteMember = cfg.naming.palette,
      rule = "naming-source-animation",
    }, nil, "intro.naming_male.metadata"),
    naming_female = animationWidget("intro.naming_female", {
      animationSequence = cfg.naming.animationIndexes.female,
      paletteMember = cfg.naming.palette,
      rule = "naming-source-animation",
    }, nil, "intro.naming_female.metadata"),
  }

  local manifest = {
    schemaVersion = IntroAssetCache.SCHEMA_VERSION,
    variant = versionId,
    sourceReference = { width = 256, height = 192 },
    background = {
      image = backgroundPath,
      width = 1,
      height = 192,
      sampling = "linear",
      provenance = {
        charMember = cfg.background.char,
        screenMember = cfg.background.screen,
        paletteMember = variantMember,
      },
    },
    genderSelector = {
      defaultTone = { r = toneEntry.r, g = toneEntry.g, b = toneEntry.b },
      buttons = buttons,
    },
    widgets = widgets,
  }
  local valid, manifestErr = IntroAssetCache.validateManifest(manifest)
  assert(valid, "compiled intro manifest is invalid: " .. tostring(manifestErr and manifestErr.message))

  local provenance = {
    schema = "g4-intro-provenance-v1",
    source = cfg.provenance,
    dependencies = dependencies,
  }
  local provenanceValid, provenanceErr = IntroAssetCache.validateProvenance(provenance)
  assert(provenanceValid, "compiled intro provenance is invalid: " .. tostring(provenanceErr and provenanceErr.message))

  table.sort(references)
  return {
    records = {
      { role = "manifest", kind = "lua", value = literal(manifest) },
      { role = "provenance", kind = "lua", value = literal(provenance) },
      { role = "marker", kind = "bytes", value = IntroAssetCache.marker(romSha1, Hashing.hashLua(dependencies)) },
    },
    references = references,
  }
end

local ENDING_HEIGHT_CHUNK = EndingSources.HEIGHT_CHUNK

local function endingFamilies(version)
  local cfg = EndingSources
  local creditsPath = archivePath(cfg.creditArchive.symbol, version.id)
  local regPath = archivePath(cfg.REGISTRATION_ARCHIVE.symbol, version.id)
  local spritePath = archivePath(cfg.REGISTRATION_SPRITE_ARCHIVE.symbol, version.id)
  local trainerPath = archivePath(cfg.REGISTRATION_TRAINER_ARCHIVE.symbol, version.id)
  local showcasePath = archivePath(cfg.SHOWCASE_BACKGROUND_ARCHIVE, version.id)
  local mmodelPath = archivePath(cfg.MMODEL_ARCHIVE, version.id)
  local tpParamPath = archivePath(cfg.TP_PARAM_ARCHIVE, version.id)
  local animPath = archivePath(cfg.REGISTRATION_ANIM_ARCHIVE.symbol, version.id)
  local motionPath = archivePath(SummarySources.archives.motion.symbol, version.id)
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function screenLeaf(name, archiveP, charMember, paletteMember, screenMember)
    add({
      name = name,
      operation = "nitro.g2d.screen",
      sources = {
        character = introMember(archiveP, charMember),
        palette = introMember(archiveP, paletteMember),
        screen = introMember(archiveP, screenMember),
      },
      parameters = { transparentZero = true, backdrop = true },
      outputs = {
        image = {
          kind = "sha1_file",
          directory = EndingAssetCache.DIR .. "/images/",
          suffix = ".g4im",
        },
      },
      size = "normal",
    })
  end
  local function animLeaf(name, charRef, paletteRef, cellRef, animRef, seqNo)
    add({
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = introMember(charRef[1], charRef[2]),
        palette = introMember(paletteRef[1], paletteRef[2]),
        cells = introMember(cellRef[1], cellRef[2]),
        animation = introMember(animRef[1], animRef[2]),
      },
      parameters = { sequenceId = seqNo, emptyCell = "blank" },
      outputs = {
        frames = {
          kind = "sha1_file",
          directory = EndingAssetCache.DIR .. "/images/",
          suffix = ".g4im",
        },
      },
      size = "normal",
    })
  end

  for sceneIndex = 1, #cfg.BG2_SCREEN_MEMBERS do
    screenLeaf(
      "ending.credits-bg-" .. sceneIndex .. "-lower",
      creditsPath,
      cfg.BG_CHAR_MEMBER,
      cfg.BG_PALETTE_MEMBER,
      cfg.BG2_SCREEN_MEMBERS[sceneIndex]
    )
    screenLeaf(
      "ending.credits-bg-" .. sceneIndex .. "-upper",
      creditsPath,
      cfg.BG_CHAR_MEMBER,
      cfg.BG_PALETTE_MEMBER,
      cfg.BG3_SCREEN_MEMBERS[sceneIndex]
    )
  end
  screenLeaf("ending.the-end", creditsPath, cfg.THE_END_CHAR_MEMBER, cfg.BG_PALETTE_MEMBER, cfg.THE_END_SCREEN_MEMBER)
  screenLeaf("ending.showcase-main", showcasePath, 1, 2, 0)
  screenLeaf("ending.showcase-sub", showcasePath, 4, 5, 3)
  for index, memberId in ipairs(cfg.REGISTRATION_INDIV_SCREENS) do
    screenLeaf(
      "ending.reg-indiv-" .. index,
      regPath,
      cfg.REGISTRATION_INDIV_CHAR,
      cfg.REGISTRATION_INDIV_PALETTE,
      memberId
    )
  end
  for index, memberId in ipairs(cfg.REGISTRATION_WHOLE_SCREENS) do
    screenLeaf(
      "ending.reg-whole-" .. index,
      regPath,
      cfg.REGISTRATION_WHOLE_CHAR,
      cfg.REGISTRATION_WHOLE_PALETTE,
      memberId
    )
  end

  local dance = cfg.CREDIT_SPRITE_RESOURCES
  for seqNo = 0, 7 do
    animLeaf(
      "ending.dance-" .. seqNo,
      { creditsPath, dance.charMember },
      { creditsPath, dance.paletteMember },
      { creditsPath, dance.cellMember },
      { creditsPath, dance.animMember },
      seqNo
    )
  end
  for _, pair in ipairs(cfg.referencedSequences()) do
    local ids = cfg.CUTSCENE_SPRITE_FILE_IDS[pair.spriteId + 1]
    animLeaf(
      "ending.cutscene-" .. pair.spriteId .. "-" .. pair.seqNo,
      { creditsPath, ids.charMember },
      { creditsPath, ids.paletteMember },
      { creditsPath, ids.cellMember },
      { creditsPath, ids.animMember },
      pair.seqNo
    )
    local donorId = cfg.FEMALE_VARIANT_DONOR[pair.spriteId]
    if donorId ~= nil then
      local donor = cfg.CUTSCENE_SPRITE_FILE_IDS[donorId + 1]
      animLeaf(
        "ending.cutscene-" .. pair.spriteId .. "-" .. pair.seqNo .. "-female",
        { creditsPath, donor.charMember },
        { creditsPath, donor.paletteMember },
        { creditsPath, ids.cellMember },
        { creditsPath, ids.animMember },
        pair.seqNo
      )
    end
  end
  local twinkle = cfg.REGISTRATION_TWINKLE
  animLeaf(
    "ending.twinkle",
    { regPath, twinkle.charMember },
    { regPath, twinkle.paletteMember },
    { regPath, twinkle.cellMember },
    { regPath, twinkle.animMember },
    0
  )
  animLeaf(
    "ending.twinkle-shadow",
    { regPath, twinkle.charMember },
    { spritePath, cfg.REGISTRATION_SHADOW.paletteMember },
    { regPath, twinkle.cellMember },
    { regPath, twinkle.animMember },
    0
  )
  animLeaf(
    "ending.player-ethan",
    { trainerPath, cfg.TRAINER_ETHAN_CLASS * cfg.TRAINER_MEMBERS_PER_CLASS + cfg.TRAINER_CHAR_OFFSET },
    { trainerPath, cfg.TRAINER_ETHAN_CLASS * cfg.TRAINER_MEMBERS_PER_CLASS + cfg.TRAINER_PALETTE_OFFSET },
    { regPath, twinkle.cellMember },
    { regPath, twinkle.animMember },
    0
  )
  animLeaf(
    "ending.player-lyra",
    { trainerPath, cfg.TRAINER_LYRA_CLASS * cfg.TRAINER_MEMBERS_PER_CLASS + cfg.TRAINER_CHAR_OFFSET },
    { trainerPath, cfg.TRAINER_LYRA_CLASS * cfg.TRAINER_MEMBERS_PER_CLASS + cfg.TRAINER_PALETTE_OFFSET },
    { regPath, twinkle.cellMember },
    { regPath, twinkle.animMember },
    0
  )
  local shadow = cfg.REGISTRATION_SHADOW
  animLeaf(
    "ending.shadow",
    { spritePath, shadow.charMember },
    { spritePath, shadow.paletteMember },
    { spritePath, shadow.cellMember },
    { spritePath, shadow.animMember },
    0
  )
  local cursor = cfg.SHOWCASE_CURSOR_GROUP
  for seqNo = 0, 4 do
    animLeaf(
      "ending.showcase-cursor-" .. seqNo,
      { showcasePath, cursor.charMember },
      { showcasePath, cursor.paletteMember },
      { showcasePath, cursor.cellMember },
      { showcasePath, cursor.animMember },
      seqNo
    )
  end

  add({
    name = "ending.mon-tracks",
    operation = "nitro.g2d.picture_tracks",
    sources = {
      metadata = { kind = "rom_file", path = animPath },
      motion = { kind = "rom_file", path = motionPath },
    },
    parameters = { selections = cfg.monSelections(), projectScript = true },
    outputs = {},
    size = "normal",
  })

  local heightEntries = cfg.heightEntries()
  for chunkStart = 1, #heightEntries, ENDING_HEIGHT_CHUNK do
    local chunkIndex = math.floor((chunkStart - 1) / ENDING_HEIGHT_CHUNK)
    local facts = {}
    for offset = 0, ENDING_HEIGHT_CHUNK - 1 do
      local entry = heightEntries[chunkStart + offset]
      if entry == nil then
        break
      end
      facts[#facts + 1] = {
        role = entry.role,
        source = {
          kind = "narc_member",
          path = archivePath(entry.symbol, version.id),
          memberId = entry.memberId,
          lz10 = "auto",
        },
        values = true,
      }
    end
    add({
      name = "ending.heights-" .. chunkIndex,
      operation = "hgss.source_facts",
      sources = {},
      parameters = { facts = facts, maxValueBytes = ENDING_HEIGHT_CHUNK },
      outputs = {},
      size = "normal",
    })
  end

  local followerEntries = cfg.followerEntries()
  for chunkStart = 1, #followerEntries, cfg.FOLLOWER_CHUNK do
    local chunkIndex = math.floor((chunkStart - 1) / cfg.FOLLOWER_CHUNK)
    local chunkEntries = {}
    for offset = 0, cfg.FOLLOWER_CHUNK - 1 do
      local entry = followerEntries[chunkStart + offset]
      if entry == nil then
        break
      end
      chunkEntries[#chunkEntries + 1] = entry
    end
    add({
      name = "ending.follower-textures-" .. chunkIndex,
      operation = "hgss.follower_model_textures",
      sources = {
        models = { kind = "rom_file", path = mmodelPath },
        params = { kind = "rom_file", path = tpParamPath },
        owSmallCells = introMember(regPath, cfg.REGISTRATION_OW_SMALL.cellMember),
        owSmallAnim = introMember(regPath, cfg.REGISTRATION_OW_SMALL.animMember),
        owLargeCells = introMember(regPath, cfg.REGISTRATION_OW_LARGE.cellMember),
        owLargeAnim = introMember(regPath, cfg.REGISTRATION_OW_LARGE.animMember),
        iconSmallCells = introMember(showcasePath, cfg.SHOWCASE_ICON_SMALL.cellMember),
        iconSmallAnim = introMember(showcasePath, cfg.SHOWCASE_ICON_SMALL.animMember),
        iconLargeCells = introMember(showcasePath, cfg.SHOWCASE_ICON_LARGE.cellMember),
        iconLargeAnim = introMember(showcasePath, cfg.SHOWCASE_ICON_LARGE.animMember),
      },
      parameters = { entries = chunkEntries },
      outputs = {
        frames = {
          kind = "sha1_file",
          directory = EndingAssetCache.DIR .. "/images/",
          suffix = ".g4im",
        },
      },
      size = "normal",
    })
  end

  add({
    name = "ending",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      registration = { kind = "file", path = EndingAssetCache.DIR .. "/registration.lua" },
      showcase = { kind = "file", path = EndingAssetCache.DIR .. "/showcase.lua" },
      credits = { kind = "file", path = EndingAssetCache.DIR .. "/credits.lua" },
      index = { kind = "file", path = EndingAssetCache.indexPath() },
      marker = { kind = "file", path = EndingAssetCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

-- Builds the ending emit.bundle finalize payload from the adopted leaf
-- projections. Sections, provenance and marker mirror the retired
-- compiler field-for-field: screens are content-addressed image
-- records, sprite groups are realized sequences (blank cells carry
-- only their mark and duration), mon tracks join the projected raw
-- picture scripts with the per-form/gender height bytes, and the
-- dependency list is the frozen message-bank fact list.
function Startup.buildEndingFinalize(results, romSha1, versionId)
  local cfg = EndingSources
  local Hashing = require("romdump.src.build.Hashing")
  local MonSources = require("romdump.src.config.MonSources")
  local references = {}
  local seenReferences = {}
  local function result(name)
    return assert(results[name], "ending finalize needs the adopted leaf result for " .. name)
  end
  local function noteReference(path)
    if not seenReferences[path] then
      seenReferences[path] = true
      references[#references + 1] = path
    end
  end
  local function screenRecord(leafName)
    local leafResult = result(leafName)
    local path = assert(leafResult.path, "ending screen leaf carries no path: " .. leafName)
    local sha1 = assert(path:match("/images/(%x+)%.g4im$"), "ending screen path is not content-addressed: " .. path)
    assert(EndingAssetCache.imagePath(sha1) == path, "ending screen path disagrees with its digest: " .. path)
    noteReference(path)
    return { path = path, sha1 = sha1 }
  end
  local function sequenceFromResult(sequence, what)
    local frames = {}
    for index, frame in ipairs(assert(sequence.frames, "ending sequence frames are absent: " .. what)) do
      if frame.emptyCell then
        frames[index] = { blank = true, durationTicks = frame.duration }
      else
        local path = assert(frame.path, "ending frame carries no path: " .. what)
        noteReference(path)
        frames[index] = {
          path = path,
          width = frame.width,
          height = frame.height,
          origin = { x = frame.originX, y = frame.originY },
          durationTicks = frame.duration,
        }
      end
    end
    return {
      playMode = sequence.playMode,
      loopStart = sequence.loopStartFrameIdx,
      frames = frames,
    }
  end
  local function sequenceRecord(leafName)
    local leafResult = result(leafName)
    local sequence = (leafResult.sequences and leafResult.sequences[1]) or leafResult
    return sequenceFromResult(sequence, leafName)
  end
  local function sequenceSet(sequences, what)
    local set = {}
    for seqNo = 0, 3 do
      set[seqNo] = sequenceFromResult(assert(sequences[seqNo + 1], "ending sequence is absent: " .. what .. seqNo), what .. seqNo)
    end
    return set
  end

  local scenes = {}
  for sceneIndex = 1, #cfg.BG2_SCREEN_MEMBERS do
    scenes[sceneIndex] = {
      index = sceneIndex - 1,
      lower = screenRecord("ending.credits-bg-" .. sceneIndex .. "-lower"),
      upper = screenRecord("ending.credits-bg-" .. sceneIndex .. "-upper"),
    }
  end
  local danceSequences = {}
  for seqNo = 0, 7 do
    danceSequences[seqNo] = sequenceRecord("ending.dance-" .. seqNo)
  end
  local cutsceneSprites = {}
  for _, pair in ipairs(cfg.referencedSequences()) do
    local entry = cutsceneSprites[pair.spriteId]
    if entry == nil then
      entry = { sequences = {} }
      cutsceneSprites[pair.spriteId] = entry
    end
    entry.sequences[pair.seqNo] = sequenceRecord("ending.cutscene-" .. pair.spriteId .. "-" .. pair.seqNo)
    if cfg.FEMALE_VARIANT_DONOR[pair.spriteId] ~= nil then
      entry.femaleSequences = entry.femaleSequences or {}
      entry.femaleSequences[pair.seqNo] =
        sequenceRecord("ending.cutscene-" .. pair.spriteId .. "-" .. pair.seqNo .. "-female")
    end
  end
  local pages = {}
  for index, timing in ipairs(cfg.PAGE_TIMINGS) do
    pages[index] = { page = index - 1, startTime = timing.startTime, duration = timing.duration, lines = {} }
  end
  for _, line in ipairs(cfg.CREDIT_LINES) do
    local page = assert(pages[line.page + 1], "a credit line names a source page")
    page.lines[#page.lines + 1] = { x = line.x, y = line.y, message = line.message }
  end
  local credits = {
    frames = cfg.CREDITS_FRAMES,
    musicBoxWaitFrames = cfg.MUSIC_BOX_WAIT_FRAMES,
    messageBank = cfg.CREDITS_MESSAGE_BANK,
    titleMessages = { heartgold = cfg.TITLE_MESSAGE.heartgold, soulsilver = cfg.TITLE_MESSAGE.soulsilver },
    sceneTransitionTimings = cfg.SCENE_TRANSITION_TIMINGS,
    screenFlipTimings = cfg.SCREEN_FLIP_TIMINGS,
    danceSequences = danceSequences,
    danceSeqsByScene = cfg.DANCE_SEQS_BY_SCENE,
    cloudSeq = cfg.CLOUD_SEQ,
    cutsceneSprites = cutsceneSprites,
    cutscenes = cfg.CUTSCENES,
    pages = pages,
    scenes = scenes,
    theEnd = screenRecord("ending.the-end"),
  }

  -- Mon tracks: projected raw scripts joined with height fact bytes.
  local trackByKey = {}
  for _, track in ipairs(assert(result("ending.mon-tracks").tracks, "ending mon tracks are absent")) do
    trackByKey[track.key] = track
  end
  local heightValues = {}
  local heightEntries = cfg.heightEntries()
  for chunkIndex = 0, math.ceil(#heightEntries / ENDING_HEIGHT_CHUNK) - 1 do
    local metadata = result("ending.heights-" .. chunkIndex)
    for _, fact in ipairs(assert(metadata.facts, "ending height facts are absent")) do
      heightValues[fact.role] = fact.values
    end
  end
  local function bakeScript(script, what)
    local steps = {}
    for index, step in ipairs(assert(script.steps, "ending mon script carries steps: " .. what)) do
      steps[index] = { next = step.next, duration = step.duration, xOffset = step.xOffset }
    end
    return { cryDelay = script.cryDelay, steps = steps }
  end
  local followerByEntry = {}
  local followerChunkCount =
    math.ceil(#cfg.followerEntries() / cfg.FOLLOWER_CHUNK)
  for chunkIndex = 0, followerChunkCount - 1 do
    local chunk = result("ending.follower-textures-" .. chunkIndex)
    for _, entry in ipairs(assert(chunk.entries, "ending follower texture entries are absent")) do
      followerByEntry[entry.key .. "/" .. entry.form .. "/" .. entry.gender] = entry
    end
  end
  local function followerEntry(key, form, gender)
    return assert(
      followerByEntry[key .. "/" .. form .. "/" .. gender],
      "ending follower texture entry is absent: " .. key
    )
  end
  local monTracks = {}
  for _, selection in ipairs(cfg.monSelections()) do
    local track = assert(trackByKey[selection.key], "ending mon track is missing: " .. selection.key)
    local front = assert(track.frontScript, "ending mon track front script is absent: " .. selection.key)
    local back = assert(track.backScript, "ending mon track back script is absent: " .. selection.key)
    local ow = {}
    for _, form in ipairs(MonSources.runtimeForms(selection.species)) do
      local byGender = {}
      for _, gender in ipairs({ "male", "female" }) do
        local entry = followerEntry(selection.key, form, gender)
        byGender[gender] = {
          normal = sequenceSet(entry.owNormal, selection.key .. " ow "),
          shiny = sequenceSet(entry.owShiny, selection.key .. " ow shiny "),
        }
      end
      ow[form] = byGender
    end
    monTracks[selection.key] = {
      front = bakeScript(front, selection.key),
      back = bakeScript(back, selection.key),
      heights = {},
      ow = ow,
    }
  end
  for _, entry in ipairs(heightEntries) do
    local values = heightValues[entry.role]
    assert(values ~= nil, "ending picture height fact is absent: " .. entry.role)
    if #values == 1 then
      local heights = assert(monTracks[entry.speciesKey], "ending height species track is absent").heights
      heights[entry.form] = heights[entry.form] or {}
      heights[entry.form][entry.gender] = values[1]
    elseif #values ~= 0 then
      error("ending picture height member carries at most one byte: " .. entry.role)
    end
  end

  local function registrationScreens(prefix, count)
    local layers = {}
    for index = 1, count do
      layers[index] = screenRecord(prefix .. index)
    end
    return layers
  end
  local registration = {
    messageBank = cfg.REGISTRATION_MESSAGE_BANK,
    bgIndiv = registrationScreens("ending.reg-indiv-", #cfg.REGISTRATION_INDIV_SCREENS),
    bgWhole = registrationScreens("ending.reg-whole-", #cfg.REGISTRATION_WHOLE_SCREENS),
    twinkle = { [0] = sequenceRecord("ending.twinkle") },
    twinkleShadow = { [0] = sequenceRecord("ending.twinkle-shadow") },
    playerEthan = { [0] = sequenceRecord("ending.player-ethan") },
    playerLyra = { [0] = sequenceRecord("ending.player-lyra") },
    shadow = { [0] = sequenceRecord("ending.shadow") },
    monTracks = monTracks,
    spotlightColors = cfg.SPOTLIGHT_COLORS,
    confettiColors = cfg.CONFETTI_COLORS,
    flashFrames = cfg.REGISTRATION_FLASH_FRAMES,
    reflashFrames = cfg.REGISTRATION_REFLASH_FRAMES,
    fadeFrames = cfg.REGISTRATION_FADE_FRAMES,
    flashSe = cfg.REGISTRATION_FLASH_SE,
    kanseiSe = cfg.REGISTRATION_KANSEI_SE,
    bgm = cfg.REGISTRATION_BGM,
  }
  local icons = {}
  for _, selection in ipairs(cfg.monSelections()) do
    local byForm = {}
    for _, form in ipairs(MonSources.runtimeForms(selection.species)) do
      local byGender = {}
      for _, gender in ipairs({ "male", "female" }) do
        local entry = followerEntry(selection.key, form, gender)
        byGender[gender] = {
          large = entry.large,
          normal = sequenceFromResult(entry.iconNormal, selection.key .. " icon "),
          shiny = sequenceFromResult(entry.iconShiny, selection.key .. " icon shiny "),
        }
      end
      byForm[form] = byGender
    end
    icons[selection.key] = byForm
  end
  local cursorSprites = {}
  for seqNo = 0, 4 do
    cursorSprites[seqNo] = sequenceRecord("ending.showcase-cursor-" .. seqNo)
  end
  local showcase = {
    messageBank = cfg.SHOWCASE_MESSAGE_BANK,
    mainBg = screenRecord("ending.showcase-main"),
    subBg = screenRecord("ending.showcase-sub"),
    icons = icons,
    cursorSprites = cursorSprites,
    shadow = { [0] = sequenceRecord("ending.shadow") },
  }

  local dependencies = {}
  for _, bankId in ipairs(cfg.MESSAGE_BANK_DEPENDENCIES) do
    dependencies[#dependencies + 1] = { kind = "message-bank", key = tostring(bankId) }
  end
  local function resolved(symbol)
    return HgssArchives.resolve(symbol, versionId)
  end
  local creditsInfo = resolved(cfg.creditArchive.symbol)
  -- Mirrors the oracle constructor exactly: its mid-list unpack calls
  -- contribute only their first screen member each.
  local backgroundMembers = {
    cfg.REGISTRATION_INDIV_SCREENS[1],
    cfg.REGISTRATION_INDIV_CHAR,
    cfg.REGISTRATION_INDIV_PALETTE,
    cfg.REGISTRATION_WHOLE_SCREENS[1],
    cfg.REGISTRATION_WHOLE_CHAR,
  }
  backgroundMembers[#backgroundMembers + 1] = cfg.REGISTRATION_WHOLE_PALETTE
  backgroundMembers[#backgroundMembers + 1] = cfg.REGISTRATION_TWINKLE.charMember
  backgroundMembers[#backgroundMembers + 1] = cfg.REGISTRATION_TWINKLE.cellMember
  backgroundMembers[#backgroundMembers + 1] = cfg.REGISTRATION_TWINKLE.animMember
  backgroundMembers[#backgroundMembers + 1] = cfg.REGISTRATION_TWINKLE.paletteMember
  local provenance = {
    cacheFormat = EndingAssetCache.FORMAT,
    schema = EndingAssetCache.SCHEMA,
    versionRomSha1 = romSha1,
    dependencyHash = Hashing.hashLua(dependencies),
    source = {
      credits = {
        alias = cfg.creditArchive.symbol,
        narcId = creditsInfo.narcId,
        path = creditsInfo.path,
      },
      registrationArt = {
        backgroundArchive = cfg.REGISTRATION_ARCHIVE.symbol,
        backgroundMembers = backgroundMembers,
        backgroundNarcId = resolved(cfg.REGISTRATION_ARCHIVE.symbol).narcId,
        spriteArchive = cfg.REGISTRATION_SPRITE_ARCHIVE.symbol,
        spriteMembers = {
          cfg.REGISTRATION_SHADOW.charMember,
          cfg.REGISTRATION_SHADOW.cellMember,
          cfg.REGISTRATION_SHADOW.animMember,
          cfg.REGISTRATION_SHADOW.paletteMember,
        },
        spriteNarcId = resolved(cfg.REGISTRATION_SPRITE_ARCHIVE.symbol).narcId,
        overworldMembers = {
          cfg.REGISTRATION_OW_SMALL.charMember,
          cfg.REGISTRATION_OW_SMALL.cellMember,
          cfg.REGISTRATION_OW_SMALL.animMember,
          cfg.REGISTRATION_OW_LARGE.charMember,
          cfg.REGISTRATION_OW_LARGE.cellMember,
          cfg.REGISTRATION_OW_LARGE.animMember,
          cfg.REGISTRATION_OW_SMALL.paletteMember,
        },
        followerModelArchive = cfg.MMODEL_ARCHIVE,
        followerParamArchive = cfg.TP_PARAM_ARCHIVE,
        animArchive = cfg.REGISTRATION_ANIM_ARCHIVE.symbol,
        animNarcId = resolved(cfg.REGISTRATION_ANIM_ARCHIVE.symbol).narcId,
        trainerArchive = cfg.REGISTRATION_TRAINER_ARCHIVE.symbol,
        trainerNarcId = resolved(cfg.REGISTRATION_TRAINER_ARCHIVE.symbol).narcId,
      },
      showcaseArt = {
        backgroundArchive = cfg.SHOWCASE_BACKGROUND_ARCHIVE,
        backgroundMembers = { 0, 1, 2, 3, 4, 5 },
        spriteMembers = {
          cfg.SHOWCASE_CURSOR_GROUP.charMember,
          cfg.SHOWCASE_CURSOR_GROUP.cellMember,
          cfg.SHOWCASE_CURSOR_GROUP.animMember,
          cfg.SHOWCASE_CURSOR_GROUP.paletteMember,
          cfg.SHOWCASE_ICON_SMALL.charMember,
          cfg.SHOWCASE_ICON_SMALL.cellMember,
          cfg.SHOWCASE_ICON_SMALL.animMember,
          cfg.SHOWCASE_ICON_LARGE.charMember,
          cfg.SHOWCASE_ICON_LARGE.cellMember,
          cfg.SHOWCASE_ICON_LARGE.animMember,
        },
        shadowArchive = cfg.REGISTRATION_SPRITE_ARCHIVE.symbol,
        shadowMembers = {
          cfg.REGISTRATION_SHADOW.paletteMember,
          cfg.REGISTRATION_SHADOW.charMember,
          cfg.REGISTRATION_SHADOW.cellMember,
          cfg.REGISTRATION_SHADOW.animMember,
        },
        followerModelArchive = cfg.MMODEL_ARCHIVE,
        followerParamArchive = cfg.TP_PARAM_ARCHIVE,
      },
      creditSprites = cfg.CREDIT_SPRITE_RESOURCES,
      creditCutscenes = cfg.CUTSCENE_RESOURCES,
    },
    dependencies = dependencies,
  }
  local marker = EndingAssetCache.marker(romSha1, Hashing.hashLua(dependencies))
  local index = {
    schema = EndingAssetCache.SCHEMA,
    marker = marker,
    sections = {
      registration = EndingAssetCache.DIR .. "/registration.lua",
      showcase = EndingAssetCache.DIR .. "/showcase.lua",
      credits = EndingAssetCache.DIR .. "/credits.lua",
    },
    provenance = provenance,
  }
  -- Validate the built bundle with the runtime's own contract checker
  -- before anything publishes: a missing follower/icon/cursor part
  -- fails the build here instead of at ending load time.
  local sectionsByName = { registration = registration, showcase = showcase, credits = credits }
  local function loadBundleSection(_, path)
    if path == EndingAssetCache.indexPath() then
      return index
    end
    for name, section in pairs(sectionsByName) do
      if path == index.sections[name] then
        return section
      end
    end
    return nil
  end
  EndingAssetCache.load({ loadLua = loadBundleSection })
  table.sort(references)
  return {
    records = {
      { role = "registration", kind = "lua", value = literal(registration) },
      { role = "showcase", kind = "lua", value = literal(showcase) },
      { role = "credits", kind = "lua", value = literal(credits) },
      { role = "index", kind = "lua", value = literal(index) },
      { role = "marker", kind = "bytes", value = marker },
    },
    references = references,
  }
end

local function starterMember(path, memberId)
  return { kind = "narc_member", path = path, memberId = memberId, lz10 = "auto" }
end

local function starterCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, entry in pairs(value) do
    result[key] = starterCopy(entry)
  end
  return result
end

local function starterBankDir(examplePath, key, suffix)
  local stem = examplePath:gsub(key:gsub("%W", "%%%1") .. suffix:gsub("%W", "%%%1") .. "$", "")
  assert(stem ~= examplePath, "starter-choice bank example path carries its key and suffix")
  return stem
end

local function starterCharmap()
  local charmap = require("romdump.src.catalog.hgss.charmap")
  local glyphs = {}
  for code, text in pairs(charmap.glyphs) do
    glyphs[#glyphs + 1] = { id = code, value = text }
  end
  table.sort(glyphs, function(a, b)
    return a.id < b.id
  end)
  local controls = {}
  for code, name in pairs(FieldMessageText.controlNames) do
    controls[#controls + 1] = { id = code, value = name }
  end
  table.sort(controls, function(a, b)
    return a.id < b.id
  end)
  return { schema = 1, glyphs = glyphs, controlNames = controls }
end

-- Decodes one normalized message word stream (the message-entries
-- projection) into token records mirroring the field tokenizer kinds.
local function starterTokenize(words)
  local tokens = {}
  local index = 1
  while index <= #words do
    local word = words[index]
    if word == 0xFFFF then
      local kind = assert(words[index + 1], "starter-choice message token is truncated")
      if kind == 1 then
        tokens[#tokens + 1] = { kind = "eos" }
        index = index + 2
      elseif kind == 2 then
        tokens[#tokens + 1] = { kind = "line_break" }
        index = index + 2
      elseif kind == 3 then
        tokens[#tokens + 1] = { kind = "prompt_break" }
        index = index + 2
      elseif kind == 4 then
        tokens[#tokens + 1] = { kind = "page_break" }
        index = index + 2
      elseif kind == 5 then
        local control = assert(words[index + 2], "starter-choice message control is truncated")
        local argumentCount = assert(words[index + 3], "starter-choice message control is truncated")
        local args = {}
        for offset = 1, argumentCount do
          args[offset] = assert(words[index + 3 + offset], "starter-choice message control argument is truncated")
        end
        tokens[#tokens + 1] = {
          kind = FieldMessageText.controlKind(control),
          control = control,
          name = FieldMessageText.controlName(control),
          args = args,
        }
        index = index + 4 + argumentCount
      elseif kind == 6 then
        local length = assert(words[index + 2], "starter-choice message trainer name is truncated")
        tokens[#tokens + 1] = { kind = "substitution", control = FieldMessageText.TRNAME, name = "TRNAME", args = {} }
        index = index + 3 + length
      elseif kind == 7 then
        tokens[#tokens + 1] = {
          kind = "unsupported_control",
          control = assert(words[index + 2], "starter-choice message control is truncated"),
          args = {},
        }
        index = index + 3
      else
        error("starter-choice message token kind is unknown: " .. tostring(kind))
      end
    else
      tokens[#tokens + 1] = { kind = "glyph", code = word }
      index = index + 1
    end
  end
  return tokens
end

-- The prepared-message normalization the retired compiler applied over
-- the decoded bank: glyph lines with COLOR-variant selection carried
-- per glyph, at most two non-empty lines, EOS-terminated.
local function starterPreparedMessage(tokens, role)
  local currentColor = 0
  local lines = { {} }
  local line = lines[1]
  for position, token in ipairs(tokens) do
    if token.kind == "glyph" then
      line[#line + 1] = {
        kind = "glyph",
        code = token.code,
        colorIndex = currentColor,
      }
    elseif token.kind == "line_break" then
      assert(#lines < 2, "starter-choice message " .. role .. " carries more than two lines")
      assert(#line > 0, "starter-choice message " .. role .. " carries an empty line")
      line = {}
      lines[#lines + 1] = line
    elseif token.kind == "style" and token.control == FieldMessageText.COLOR then
      local args = token.args or {}
      local value = args[1]
      assert(
        #args == 1
          and type(value) == "number"
          and value % 1 == 0
          and value >= 0
          and value < FieldMessageText.COLOR_VARIANT_COUNT,
        "starter-choice message " .. role .. " carries an unsupported color selection at token " .. position
      )
      currentColor = value
    elseif token.kind == "eos" then
      break
    else
      assert(false, "starter-choice message " .. role .. " carries an unsupported control at token " .. position)
    end
  end
  assert(#line > 0, "starter-choice message " .. role .. " has no decoded text")
  return { lines = lines }
end

local function starterChoiceFamilies(version)
  local cfg = StarterChoiceSources
  local mainPath = archivePath(cfg.MAIN_ARCHIVE, version.id)
  local messagesPath = archivePath("messages", version.id)
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end

  local facts = {}
  local function fact(role, source)
    facts[#facts + 1] = { role = role, source = source }
  end
  for _, role in ipairs({ "tabletop", "turntable", "ball", "ballEffect" }) do
    fact("model:" .. role, starterMember(mainPath, cfg.MODEL_MEMBERS[role]))
  end
  for _, role in ipairs({ "effect", "open", "rock", "turntable" }) do
    fact("animation:" .. role, starterMember(mainPath, cfg.ANIM_MEMBERS[role]))
  end
  fact("message-archive", { kind = "rom_file", path = messagesPath })
  fact("message-bank", starterMember(messagesPath, cfg.MESSAGE_BANK))
  fact("chooser-text-palette", starterMember(mainPath, cfg.CHOOSER_WINDOW_PALETTE_MEMBER))
  for _, bg in ipairs({
    { "info-base", cfg.INFO_BG_BASE },
    { "info-overlay", cfg.INFO_BG_OVERLAY },
    { "machine", cfg.MACHINE_BG },
  }) do
    fact("background:" .. bg[1] .. ":char", starterMember(mainPath, bg[2].char))
    fact("background:" .. bg[1] .. ":screen", starterMember(mainPath, bg[2].screen))
    fact("background:" .. bg[1] .. ":palette", starterMember(mainPath, bg[2].palette))
  end
  add({
    name = "starter-choice.source-facts",
    operation = "hgss.source_facts",
    sources = {},
    parameters = { facts = facts },
    outputs = {},
    size = "normal",
  })

  local geometryDir = starterBankDir(MapAssetCache.modelBankPath("probe"), "probe", ".g4gx")
  local textureDir = starterBankDir(MapAssetCache.textureBankPath("probe"), "probe", ".g4tx")
  local function clip(id, memberId)
    return {
      id = id,
      semanticName = id,
      source = starterMember(mainPath, memberId),
      nameFromSource = true,
      noSemanticNames = true,
    }
  end
  local function modelLeaf(name, memberId, role, clips, isStatic)
    local parameters = {
      key = "starter-choice:" .. role,
      archiveAlias = cfg.MAIN_ARCHIVE,
      memberId = memberId,
      clips = clips,
    }
    if isStatic then
      parameters.static = true
    end
    add({
      name = name,
      operation = "nitro.g3d.model",
      sources = { model = starterMember(mainPath, memberId) },
      parameters = parameters,
      outputs = {
        geometryBanks = { kind = "key", directory = geometryDir, suffix = ".g4gx" },
        textureBanks = { kind = "key", directory = textureDir, suffix = ".g4tx" },
      },
      size = "heavy",
    })
  end
  modelLeaf("starter-choice.model-tabletop", cfg.MODEL_MEMBERS.tabletop, "tabletop", {}, true)
  modelLeaf(
    "starter-choice.model-turntable",
    cfg.MODEL_MEMBERS.turntable,
    "turntable",
    { clip("turntable", cfg.ANIM_MEMBERS.turntable) }
  )
  modelLeaf("starter-choice.model-ball", cfg.MODEL_MEMBERS.ball, "ball", {
    clip("ball-rock", cfg.ANIM_MEMBERS.rock),
    clip("ball-open", cfg.ANIM_MEMBERS.open),
  })
  modelLeaf(
    "starter-choice.model-ball-effect",
    cfg.MODEL_MEMBERS.ballEffect,
    "ball-effect",
    { clip("ball-effect", cfg.ANIM_MEMBERS.effect) }
  )

  local function bgLeaf(name, spec, stem)
    add({
      name = name,
      operation = "nitro.g2d.screen",
      sources = {
        character = introMember(mainPath, spec.char),
        palette = introMember(mainPath, spec.palette),
        screen = introMember(mainPath, spec.screen),
      },
      parameters = { transparentZero = true, backdrop = false, forcePaletteZero = true },
      outputs = {
        image = { kind = "file", path = StarterChoiceAssetCache.assetDir() .. "/" .. stem .. ".g4im" },
      },
      size = "normal",
    })
  end
  bgLeaf("starter-choice.background-info-base", cfg.INFO_BG_BASE, "info-base")
  bgLeaf("starter-choice.background-info-overlay", cfg.INFO_BG_OVERLAY, "info-overlay")
  bgLeaf("starter-choice.background-machine", cfg.MACHINE_BG, "machine-background")

  add({
    name = "starter-choice.messages",
    operation = "hgss.message_entries",
    sources = { archive = starterMember(messagesPath, cfg.MESSAGE_BANK) },
    parameters = {
      messageIds = { 0, 1, 2, 3, 4, 5, 6, 7, 8 },
      charmapVersion = FieldMessages.charmapVersion,
      charmap = starterCharmap(),
    },
    outputs = {},
    size = "normal",
  })

  local paletteEntries = {}
  for entry = 0, 15 do
    paletteEntries[#paletteEntries + 1] = entry
  end
  add({
    name = "starter-choice.text-palette",
    operation = "nitro.g2d.palette",
    sources = { palette = introMember(mainPath, cfg.CHOOSER_WINDOW_PALETTE_MEMBER) },
    parameters = { banks = { 0 }, entries = paletteEntries },
    outputs = {},
    size = "normal",
  })

  add({
    name = "starter-choice",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = StarterChoiceAssetCache.manifestPath() },
      marker = { kind = "file", path = StarterChoiceAssetCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

-- Builds the starter-choice emit.bundle finalize payload from the
-- adopted leaf projections. The manifest, dependency record, and
-- marker mirror the retired compiler field-for-field: model
-- descriptors shed their projection identity, the ball descriptor
-- serves all three slots, scene lengths cross the single
-- model-units boundary in Lua, prepared messages normalize the
-- adopted token streams, and the dependency hash covers the stored
-- member hashes in the oracle read order.
function Startup.buildStarterChoiceFinalize(results, romSha1, _)
  local cfg = StarterChoiceSources
  local Hashing = require("romdump.src.build.Hashing")
  local MapUnits = require("romdump.src.build.recipes.support.MapUnits")
  local function result(name)
    return assert(results[name], "starter-choice finalize needs the adopted leaf result for " .. name)
  end

  local factSha = {}
  for _, fact in ipairs(assert(result("starter-choice.source-facts").facts, "starter-choice source facts are absent")) do
    assert(
      type(fact.sha1) == "string" and fact.sha1 ~= "",
      "starter-choice source fact carries no sha1: " .. tostring(fact.role)
    )
    factSha[fact.role] = fact.sha1
  end
  local function shaOf(role)
    return assert(factSha[role], "starter-choice source fact is absent: " .. role)
  end
  local dependencies = {}
  local function dep(archive, memberId, role, sha1)
    dependencies[#dependencies + 1] = { archive = archive, memberId = memberId, role = role, sha1 = sha1 }
  end
  for _, role in ipairs({ "tabletop", "turntable", "ball", "ballEffect" }) do
    dep(cfg.MAIN_ARCHIVE, cfg.MODEL_MEMBERS[role], "model:" .. role, shaOf("model:" .. role))
  end
  for _, role in ipairs({ "effect", "open", "rock", "turntable" }) do
    dep(cfg.MAIN_ARCHIVE, cfg.ANIM_MEMBERS[role], "animation:" .. role, shaOf("animation:" .. role))
  end
  dep("messages", -1, "message-archive", shaOf("message-archive"))
  dep("messages", cfg.MESSAGE_BANK, "message-bank", shaOf("message-bank"))
  dep(cfg.MAIN_ARCHIVE, cfg.CHOOSER_WINDOW_PALETTE_MEMBER, "chooser-text-palette", shaOf("chooser-text-palette"))
  for _, bg in ipairs({
    { "info-base", cfg.INFO_BG_BASE },
    { "info-overlay", cfg.INFO_BG_OVERLAY },
    { "machine", cfg.MACHINE_BG },
  }) do
    dep(cfg.MAIN_ARCHIVE, bg[2].char, "background:" .. bg[1] .. ":char", shaOf("background:" .. bg[1] .. ":char"))
    dep(cfg.MAIN_ARCHIVE, bg[2].screen, "background:" .. bg[1] .. ":screen", shaOf("background:" .. bg[1] .. ":screen"))
    dep(
      cfg.MAIN_ARCHIVE,
      bg[2].palette,
      "background:" .. bg[1] .. ":palette",
      shaOf("background:" .. bg[1] .. ":palette")
    )
  end

  local function descriptorOf(leafName)
    local descriptor =
      starterCopy(assert(result(leafName).descriptor, "starter-choice model descriptor is absent: " .. leafName))
    descriptor.key = nil
    descriptor.memberId = nil
    return descriptor
  end
  local ball = descriptorOf("starter-choice.model-ball")

  local entriesById = {}
  for _, entry in ipairs(assert(result("starter-choice.messages").entries, "starter-choice message entries are absent")) do
    entriesById[entry.id] = entry
  end
  local function prepared(index, role)
    local entry = assert(entriesById[index], "starter-choice message entry is absent: " .. role)
    return starterPreparedMessage(starterTokenize(entry.tokens), role)
  end
  local inspect, confirm = {}, {}
  for slot = 1, 3 do
    inspect[slot] = prepared(cfg.MESSAGE_INSPECT[slot], "inspect:" .. slot)
    confirm[slot] = prepared(cfg.MESSAGE_CONFIRM[slot], "confirm:" .. slot)
  end

  local paletteByIndex = {}
  for _, entry in ipairs(assert(result("starter-choice.text-palette").entries, "starter-choice text palette is absent")) do
    paletteByIndex[entry.index] = entry
  end
  local function byteRgb(index, what)
    local entry = assert(paletteByIndex[index], "starter-choice chooser palette slot is absent: " .. what)
    return { r = entry.r, g = entry.g, b = entry.b }
  end
  local variants = {}
  for colorIndex = 0, FieldMessageText.COLOR_VARIANT_COUNT - 1 do
    variants[colorIndex + 1] = {
      foreground = byteRgb(colorIndex * 2 + 1, "variant " .. colorIndex .. " foreground"),
      shadow = byteRgb(colorIndex * 2 + 2, "variant " .. colorIndex .. " shadow"),
    }
  end
  local textColors = {
    variants = variants,
    infoBackground = byteRgb(15, "info background"),
    machineBackground = byteRgb(0, "machine background"),
  }

  local function bgRecord(leafName, stem)
    local leafResult = result(leafName)
    local path = StarterChoiceAssetCache.assetDir() .. "/" .. stem .. ".g4im"
    assert(leafResult.path == path, "starter-choice background path does not match its binding: " .. leafName)
    assert(
      leafResult.width == 256 and leafResult.height == 192,
      "starter-choice background is not one screen: " .. leafName
    )
    return { image = path, width = leafResult.width, height = leafResult.height }
  end

  local function modelUnits(raw)
    return raw / MapUnits.MODEL_UNITS_PER_TILE
  end
  local function cameraEnd(endSpec)
    return {
      angleX = endSpec.angleX,
      perspective = endSpec.perspective,
      target = {
        x = modelUnits(endSpec.target.x),
        y = modelUnits(endSpec.target.y),
        z = modelUnits(endSpec.target.z),
      },
      distance = modelUnits(endSpec.distance),
    }
  end

  local manifest = {
    schema = StarterChoiceAssetCache.SCHEMA,
    reference = { width = 256, height = 192 },
    models = {
      tabletop = descriptorOf("starter-choice.model-tabletop"),
      turntable = descriptorOf("starter-choice.model-turntable"),
      ballEffect = descriptorOf("starter-choice.model-ball-effect"),
      ball1 = ball,
      ball2 = ball,
      ball3 = ball,
    },
    animations = {
      ballRock = { "ball-rock", "ball-rock", "ball-rock" },
      ballOpen = "ball-open",
      ballEffect = "ball-effect",
      turntable = "turntable",
    },
    scene = {
      ballLayout = {
        radius = modelUnits(cfg.BALL_LAYOUT.radius),
        modelY = modelUnits(cfg.BALL_LAYOUT.modelY),
        touchYOffsetY = modelUnits(cfg.BALL_LAYOUT.touchYOffsetY),
        inspectPivotYOffsetY = modelUnits(cfg.BALL_LAYOUT.inspectPivotYOffsetY),
        slotAnglesDegrees = {
          cfg.BALL_LAYOUT.slotAnglesDegrees[1],
          cfg.BALL_LAYOUT.slotAnglesDegrees[2],
          cfg.BALL_LAYOUT.slotAnglesDegrees[3],
        },
        inspectArcDegrees = cfg.BALL_LAYOUT.inspectArcDegrees,
      },
      turntable = {
        selectionStepDegrees = cfg.TURNTABLE.selectionStepDegrees,
        rotationDegreesPerTick = cfg.TURNTABLE.rotationDegreesPerTick,
      },
      camera = {
        near = modelUnits(cfg.CAMERA_CLIP.near),
        far = modelUnits(cfg.CAMERA_CLIP.far),
        out = cameraEnd(cfg.CAMERA.out),
        inside = cameraEnd(cfg.CAMERA.inside),
      },
      timing = {
        cameraTicks = cfg.TIMING.cameraTicks,
        ballArcTicks = cfg.TIMING.ballArcTicks,
        smallWobbleFrame = cfg.TIMING.smallWobbleFrame,
        infoFadeTicks = cfg.TIMING.infoFadeTicks,
        machineFadeTicks = cfg.TIMING.machineFadeTicks,
      },
    },
    messages = {
      topInitial = prepared(cfg.MESSAGE_TOP_INITIAL, "topInitial"),
      inspect = inspect,
      confirm = confirm,
      bottom = {
        normal = prepared(cfg.MESSAGE_BOTTOM_NORMAL, "bottom:normal"),
        confirm = prepared(cfg.MESSAGE_BOTTOM_CONFIRM, "bottom:confirm"),
      },
    },
    backgrounds = {
      machine = bgRecord("starter-choice.background-machine", "machine-background"),
      info = {
        base = bgRecord("starter-choice.background-info-base", "info-base"),
        overlay = bgRecord("starter-choice.background-info-overlay", "info-overlay"),
        overlayAlpha = cfg.INFO_BLEND.overlayNumerator / cfg.INFO_BLEND.overlayDenominator,
      },
    },
    surfaces = {
      machine = {
        clearColor = {
          r = cfg.MACHINE_CLEAR.r / 31,
          g = cfg.MACHINE_CLEAR.g / 31,
          b = cfg.MACHINE_CLEAR.b / 31,
          a = 1,
        },
        prompt = cfg.MACHINE_PROMPT,
      },
      info = {
        message = cfg.INFO_MESSAGE,
        portrait = cfg.INFO_PORTRAIT,
      },
    },
    textColors = textColors,
  }
  local valid, manifestErr = StarterChoiceAssetCache.validateManifest(manifest)
  assert(valid, "compiled starter-choice manifest is invalid: " .. tostring(manifestErr and manifestErr.message))

  local dependencyRecord = {
    cacheFormat = StarterChoiceAssetCache.FORMAT,
    schema = StarterChoiceAssetCache.SCHEMA,
    modelSchema = ModelAsset.SCHEMA,
    charmapVersion = FieldMessages.charmapVersion,
    versionRomSha1 = romSha1,
    sceneConstants = {
      camera = cfg.CAMERA,
      cameraClipping = cfg.CAMERA_CLIP,
      ballLayout = cfg.BALL_LAYOUT,
      turntable = cfg.TURNTABLE,
      timing = cfg.TIMING,
    },
    presentationConstants = {
      machineClear = cfg.MACHINE_CLEAR,
      overlayBlend = cfg.INFO_BLEND,
      machinePrompt = cfg.MACHINE_PROMPT,
      infoMessage = cfg.INFO_MESSAGE,
      infoPortrait = cfg.INFO_PORTRAIT,
      infoBackgrounds = { base = cfg.INFO_BG_BASE, overlay = cfg.INFO_BG_OVERLAY },
      machineBackground = cfg.MACHINE_BG,
    },
    messageSelection = {
      bank = cfg.MESSAGE_BANK,
      topInitial = cfg.MESSAGE_TOP_INITIAL,
      inspect = cfg.MESSAGE_INSPECT,
      confirm = cfg.MESSAGE_CONFIRM,
      bottomNormal = cfg.MESSAGE_BOTTOM_NORMAL,
      bottomConfirm = cfg.MESSAGE_BOTTOM_CONFIRM,
    },
    unresolvedMaterials = {},
    dependencies = dependencies,
  }
  local marker = StarterChoiceAssetCache.marker(romSha1, Hashing.hashLua(dependencyRecord))

  local references = {}
  local seenReferences = {}
  for _, path in ipairs(StarterChoiceAssetCache.referencedPaths(manifest)) do
    if not seenReferences[path] then
      seenReferences[path] = true
      references[#references + 1] = path
    end
  end
  table.sort(references)
  return {
    records = {
      { role = "manifest", kind = "lua", value = literal(manifest) },
      { role = "marker", kind = "bytes", value = marker },
    },
    references = references,
  }
end

local function titleMember(path, memberId)
  return { kind = "narc_member", path = path, memberId = memberId, lz10 = "auto" }
end

-- Rebuilds the prompt token stream from the message-entries word
-- stream in the oracle tokenizer's lossless shape (glyph text and raw
-- code units ride along), so the stored prompt renders exactly the
-- retail centered instruction it was compiled from.
local function titleTokenize(words)
  local charmap = require("romdump.src.catalog.hgss.charmap")
  local tokens = {}
  local index = 1
  while index <= #words do
    local word = words[index]
    if word == 0xFFFF then
      local kind = assert(words[index + 1], "startup-title prompt token is truncated")
      if kind == 1 then
        tokens[#tokens + 1] = { kind = "eos", raw = { FieldMessageText.EOS } }
        index = index + 2
      elseif kind == 2 then
        tokens[#tokens + 1] = { kind = "line_break", raw = { FieldMessageText.CHAR_LF } }
        index = index + 2
      elseif kind == 3 then
        tokens[#tokens + 1] = { kind = "prompt_break", raw = { FieldMessageText.PROMPT_BREAK } }
        index = index + 2
      elseif kind == 4 then
        tokens[#tokens + 1] = { kind = "page_break", raw = { FieldMessageText.PAGE_BREAK } }
        index = index + 2
      elseif kind == 5 then
        local control = assert(words[index + 2], "startup-title prompt control is truncated")
        local argumentCount = assert(words[index + 3], "startup-title prompt control is truncated")
        local args = {}
        local raw = { FieldMessageText.EXT_CTRL_CODE_BEGIN, control, argumentCount }
        for offset = 1, argumentCount do
          local argument = assert(words[index + 3 + offset], "startup-title prompt control argument is truncated")
          args[offset] = argument
          raw[#raw + 1] = argument
        end
        tokens[#tokens + 1] = {
          kind = FieldMessageText.controlKind(control),
          control = control,
          name = FieldMessageText.controlName(control),
          args = args,
          raw = raw,
        }
        index = index + 4 + argumentCount
      else
        error("startup-title prompt token kind is unknown: " .. tostring(kind))
      end
    else
      local text = assert(charmap.glyphs[word], "startup-title prompt glyph is unmapped: " .. tostring(word))
      tokens[#tokens + 1] = { kind = "glyph", code = word, text = text, raw = { word } }
      index = index + 1
    end
  end
  return tokens
end

local function titleFamilies(version)
  local cfg = StartupSources
  local resources = assert(cfg.TITLE_RESOURCES[version.id], "startup-title has no resources for this edition")
  local titlePath = archivePath(cfg.TITLE_ARCHIVE, version.id)
  local messagesPath = archivePath("messages", version.id)
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end

  local facts = {}
  local function fact(role, source)
    facts[#facts + 1] = { role = role, source = source }
  end
  fact("title-model", titleMember(titlePath, resources.model))
  for _, spec in ipairs(cfg.TITLE_CLIPS) do
    fact("title-" .. spec.field, titleMember(titlePath, resources.clips[spec.field]))
  end
  fact("title-sparkle-model", titleMember(titlePath, resources.sparkle.model))
  fact("title-sparkle-joint", titleMember(titlePath, resources.sparkle.joint))
  fact("title-sparkle-pattern", titleMember(titlePath, resources.sparkle.pattern))
  for _, role in ipairs({ "editionLogo", "subscreenLower" }) do
    local spec = resources.surfaces[role]
    fact(role .. "-characters", titleMember(titlePath, spec.char))
    fact(role .. "-screen", titleMember(titlePath, spec.screen))
    fact(role .. "-palette", titleMember(titlePath, spec.palette))
  end
  fact("touch-to-start-message", titleMember(messagesPath, cfg.TITLE_MESSAGE_BANK))
  add({
    name = "startup-title.source-facts",
    operation = "hgss.source_facts",
    sources = {},
    parameters = { facts = facts },
    outputs = {},
    size = "normal",
  })

  local function clip(field, dropEmpty)
    local bound = {
      id = "title:" .. field,
      semanticName = "title:" .. field,
      source = titleMember(titlePath, resources.clips[field]),
      nameFromSource = true,
      noSemanticNames = true,
      stripSource = true,
    }
    if dropEmpty then
      bound.dropEmpty = true
    end
    return bound
  end
  local function modelsLeaf(name, memberId, role, clips)
    add({
      name = name,
      operation = "nitro.g3d.model",
      sources = { model = titleMember(titlePath, memberId) },
      parameters = {
        key = "startup-title:" .. role,
        archiveAlias = cfg.TITLE_ARCHIVE,
        memberId = memberId,
        clips = clips,
      },
      outputs = {
        geometryBanks = { kind = "key", directory = "assets/generated/startup/title/geometry/", suffix = ".g4gx" },
        textureBanks = { kind = "key", directory = "assets/generated/startup/title/textures/", suffix = ".g4tx" },
      },
      size = "heavy",
    })
  end
  -- Channel order mirrors the oracle animationClips assembly exactly:
  -- joint, srt, pattern (dropped when trackless), color.
  modelsLeaf("startup-title.model", resources.model, "legendary", {
    clip("joint", false),
    clip("srt", false),
    clip("pattern", true),
    clip("color", false),
  })
  local sparklePattern = {
    id = "title:pattern",
    semanticName = "title:pattern",
    source = titleMember(titlePath, resources.sparkle.pattern),
    nameFromSource = true,
    noSemanticNames = true,
    stripSource = true,
  }
  local sparkleJoint = {
    id = "title:joint",
    semanticName = "title:joint",
    source = titleMember(titlePath, resources.sparkle.joint),
    nameFromSource = true,
    noSemanticNames = true,
    stripSource = true,
  }
  modelsLeaf("startup-title.sparkle", resources.sparkle.model, "sparkle", { sparkleJoint, sparklePattern })

  for _, role in ipairs({ "editionLogo", "subscreenLower" }) do
    local spec = resources.surfaces[role]
    add({
      name = "startup-title.surface-" .. role,
      operation = "raster.compose",
      sources = {},
      parameters = {
        width = 256,
        height = 192,
        layers = {
          {
            kind = "screen",
            character = introMember(titlePath, spec.char),
            palette = introMember(titlePath, spec.palette),
            screen = introMember(titlePath, spec.screen),
            transparentZero = true,
            backdrop = false,
            crop = { x = 0, y = 0, width = 256, height = 192 },
            composition = "replace",
          },
        },
      },
      outputs = {
        image = { kind = "file", path = "assets/generated/startup/title/surfaces/" .. role .. ".g4im" },
      },
      size = "normal",
    })
  end

  add({
    name = "startup-title.prompt",
    operation = "hgss.message_entries",
    sources = { archive = titleMember(messagesPath, cfg.TITLE_MESSAGE_BANK) },
    parameters = {
      messageIds = { 0 },
      charmapVersion = FieldMessages.charmapVersion,
      charmap = starterCharmap(),
    },
    outputs = {},
    size = "normal",
  })

  add({
    name = "startup-title",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = StartupAssetCache.titlePath() },
    },
    size = "normal",
  })
  return families
end

-- Builds the startup-title emit.bundle finalize payload from the
-- adopted leaf projections. The manifest mirrors the retired compiler
-- field-for-field: model descriptors shed their projection identity,
-- animation channels are the descriptor clips (the main pattern
-- channel survives only when it carries targets, exactly as the
-- oracle omitted a trackless pattern channel), surface records carry
-- the stored-byte source hash, and the prompt tokens render the
-- retail centered instruction. The generation stamp is derived
-- deterministically from the manifest under the profile romSha1 (the
-- oracle writer stamped the session generation; the reader requires
-- only a non-empty identity). No marker is published: title
-- readiness is the loadTitle reader itself.
function Startup.buildStartupTitleFinalize(results, romSha1, versionId)
  local cfg = StartupSources
  local resources = assert(cfg.TITLE_RESOURCES[versionId], "startup-title has no resources for this edition")
  local Hashing = require("romdump.src.build.Hashing")
  local function result(name)
    return assert(results[name], "startup-title finalize needs the adopted leaf result for " .. name)
  end

  local factSha = {}
  for _, fact in ipairs(assert(result("startup-title.source-facts").facts, "startup-title source facts are absent")) do
    assert(
      type(fact.sha1) == "string" and fact.sha1 ~= "",
      "startup-title source fact carries no sha1: " .. tostring(fact.role)
    )
    factSha[fact.role] = fact.sha1
  end
  local function shaOf(role)
    return assert(factSha[role], "startup-title source fact is absent: " .. role)
  end

  local function descriptorOf(leafName)
    local descriptor =
      starterCopy(assert(result(leafName).descriptor, "startup-title model descriptor is absent: " .. leafName))
    descriptor.key = nil
    descriptor.memberId = nil
    return descriptor
  end
  local specByField = {}
  for _, spec in ipairs(cfg.TITLE_CLIPS) do
    specByField[spec.field] = spec
  end
  local function clipsOf(descriptor, leafName, fields)
    local byId = {}
    for _, clip in ipairs(assert(descriptor.animations, "startup-title descriptor carries no animations: " .. leafName)) do
      assert(byId[clip.id] == nil, "startup-title descriptor repeats a clip id: " .. tostring(clip.id))
      assert(clip.source == nil, "startup-title clip carries source identity: " .. tostring(clip.id))
      byId[clip.id] = clip
    end
    local clips = {}
    for _, field in ipairs(fields) do
      local clip = byId["title:" .. field]
      if clip ~= nil then
        local spec = specByField[field]
        assert(
          clip.category == spec.category and clip.kind == spec.kind,
          "startup-title " .. field .. " channel compiled with an unexpected channel"
        )
        clips[field] = clip
      end
    end
    return clips
  end

  local model = descriptorOf("startup-title.model")
  local clips = clipsOf(model, "startup-title.model", { "joint", "srt", "pattern", "color" })
  assert(clips.joint ~= nil and clips.srt ~= nil and clips.color ~= nil, "startup-title main channels are compiled")
  local patternDropped = false
  for _, dropped in ipairs(result("startup-title.model").droppedClips or {}) do
    if dropped.id == "title:pattern" then
      patternDropped = true
    end
  end
  assert(
    (clips.pattern ~= nil) == not patternDropped,
    "startup-title pattern channel disagrees with its dropped projection"
  )

  local sparkleModel = descriptorOf("startup-title.sparkle")
  local sparkleClips = clipsOf(sparkleModel, "startup-title.sparkle", { "joint", "pattern" })
  assert(sparkleClips.joint ~= nil and sparkleClips.pattern ~= nil, "startup-title sparkle channels are compiled")

  local surfaces = {}
  for _, role in ipairs({ "editionLogo", "subscreenLower" }) do
    local leafResult = result("startup-title.surface-" .. role)
    local path = "assets/generated/startup/title/surfaces/" .. role .. ".g4im"
    assert(leafResult.path == path, "startup-title surface path does not match its binding: " .. role)
    assert(leafResult.width == 256 and leafResult.height == 192, "startup-title surface is not one screen: " .. role)
    surfaces[role] = {
      width = leafResult.width,
      height = leafResult.height,
      image = path,
      sourceHash = Hashing.hashLua({
        characters = shaOf(role .. "-characters"),
        screen = shaOf(role .. "-screen"),
        palette = shaOf(role .. "-palette"),
      }),
    }
  end

  local entries = assert(result("startup-title.prompt").entries, "startup-title prompt entries are absent")
  local promptEntry = assert(entries[1], "startup-title prompt entry is absent")
  local tokens = titleTokenize(assert(promptEntry.tokens, "startup-title prompt tokens are absent"))
  local parsedText = FieldMessageText.tokensToText(tokens)
  assert(
    parsedText == "{ALN_CENTER}TOUCH TO START",
    "startup-title prompt differs from the retail centered start instruction"
  )
  local prompt = {
    text = parsedText:sub(#"{ALN_CENTER}" + 1),
    alignment = "center",
    tokens = tokens,
    color = cfg.titlePromptColor(versionId),
    flash = cfg.titlePromptFlash(),
  }

  local manifest = {
    schema = DerivedAssetContract.startupTitle.schema,
    versionId = versionId,
    kind = "animated-title",
    legendary = resources.legendary,
    crySpeciesId = resources.crySpeciesId,
    sequence = "SEQ_GS_POKEMON_THEME",
    menuSelectSequence = "SEQ_SE_DP_SELECT",
    model = model,
    clips = clips,
    surfaces = surfaces,
    sparkle = { model = sparkleModel, clips = sparkleClips },
    timeline = cfg.titleTimeline(versionId),
    prompt = prompt,
    projection = cfg.titleProjection(),
    lighting = cfg.titleLighting(),
  }
  manifest.generationId = "startup-title-" .. Hashing.hashLua({ romSha1 = romSha1, manifest = manifest })

  local references = {}
  local seenReferences = {}
  local function collectReferences(value)
    if type(value) == "table" then
      for _, child in pairs(value) do
        collectReferences(child)
      end
    elseif
      type(value) == "string"
      and value:sub(1, 31) == "assets/generated/startup/title/"
      and not seenReferences[value]
    then
      seenReferences[value] = true
      references[#references + 1] = value
    end
  end
  collectReferences(manifest)
  table.sort(references)
  return {
    records = {
      { role = "manifest", kind = "lua", value = literal(manifest) },
    },
    references = references,
  }
end

-- Opening scenes: one selector-scoped emit.bundle root per scene
-- (canonical opening-scene:<sceneNumber>) over frozen-config leaves:
-- screen leaves per background triple, atlas leaves per played sprite
-- sequence, dynamic town models on scene 3, and the SPL starter set
-- on scene 4. The per-scene event programs are authored Lua policy
-- (OpeningMovieCompiler.program, shared with the retired compiler);
-- native ops own only the shared 2D/3D/SPL mechanics. No source-plan
-- gate: the retired baseline job decoded straight from the dump.
local function openingFamilies(version)
  local cfg = OpeningMovieSources
  local archiveP = archivePath(cfg.ARCHIVE, version.id)
  local particleP = archivePath(cfg.PARTICLE_ARCHIVE, version.id)
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  -- Background/sprite members unwrap a 0x10 lead like the oracle;
  -- town model/clip and particle members stay raw like the oracle.
  local function wrappedMember(memberId)
    return { kind = "narc_member", path = archiveP, memberId = memberId, lz10 = "auto" }
  end
  local function rawMember(path, memberId)
    return { kind = "narc_member", path = path, memberId = memberId, lz10 = "auto" }
  end
  for sceneNumber = 1, 5 do
    local root = "assets/generated/startup/opening/" .. sceneNumber
    local prefix = "opening-scene-" .. sceneNumber .. "."
    for _, background in ipairs(cfg.backgrounds(version.id, sceneNumber)) do
      local base = background.engine .. "-bg" .. background.bgSlot
      local function layerLeaf(name, charId, screenId, paletteId, path)
        add({
          name = name,
          operation = "nitro.g2d.screen",
          sources = {
            character = wrappedMember(charId),
            palette = wrappedMember(paletteId),
            screen = wrappedMember(screenId),
          },
          parameters = { transparentZero = true, backdrop = false },
          outputs = { image = { kind = "file", path = path } },
          size = "normal",
        })
      end
      layerLeaf(
        prefix .. "layer-" .. base,
        background.char,
        background.screen,
        background.palette,
        root .. "/layers/" .. base .. ".g4im"
      )
      for index, alternate in ipairs(background.alternates or {}) do
        layerLeaf(
          prefix .. "layer-" .. base .. "-alt" .. index,
          alternate.char,
          alternate.screen,
          background.palette,
          root .. "/layers/" .. base .. "-alt" .. index .. ".g4im"
        )
      end
    end
    for _, bank in ipairs(cfg.objects(version.id, sceneNumber)) do
      for _, sequence in ipairs(bank.sequences) do
        add({
          name = prefix .. "sprite-" .. bank.name .. "-seq" .. sequence,
          operation = "nitro.g2d.animation",
          sources = {
            character = wrappedMember(bank.char),
            palette = wrappedMember(bank.palette),
            cells = wrappedMember(bank.cell),
            animation = wrappedMember(bank.animation),
          },
          parameters = { sequenceId = sequence, emptyCell = "transparent_pixel" },
          outputs = {
            atlas = { kind = "file", path = root .. "/sprites/" .. bank.name .. "-seq" .. sequence .. ".g4im" },
          },
          size = "normal",
        })
      end
    end
    if sceneNumber == 3 then
      for _, town in ipairs(cfg.townSet().models) do
        local clips = {}
        for index, clipMember in ipairs(town.clips) do
          local clipId = "opening-scene-3:" .. town.name .. ":" .. index
          clips[#clips + 1] = {
            id = clipId,
            semanticName = clipId,
            name = town.name,
            source = rawMember(archiveP, clipMember),
            stripSource = true,
            noSemanticNames = true,
          }
        end
        add({
          name = prefix .. "town-" .. town.name,
          operation = "nitro.g3d.model",
          sources = { model = rawMember(archiveP, town.model) },
          parameters = {
            key = "opening-scene-3-model:" .. town.name,
            archiveAlias = cfg.ARCHIVE,
            memberId = town.model,
            clips = clips,
          },
          outputs = {
            geometryBanks = { kind = "key", directory = root .. "/geometry/", suffix = ".g4gx" },
            textureBanks = { kind = "key", directory = root .. "/textures/", suffix = ".g4tx" },
          },
          size = "heavy",
        })
      end
    elseif sceneNumber == 4 then
      add({
        name = prefix .. "particles",
        operation = "nitro.spl.particles",
        sources = { source = rawMember(particleP, cfg.PARTICLE_MEMBER) },
        parameters = { emitterCount = cfg.PARTICLE_EMITTER_COUNT, shape = "staged" },
        outputs = {
          textures = {
            kind = "id",
            directory = root .. "/particles/texture",
            suffix = ".g4im",
            minDigits = 0,
          },
        },
        size = "normal",
      })
    end
  end
  add({
    name = "opening-scene",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "id", directory = "data/generated/startup/opening/", suffix = ".lua" },
    },
    size = "normal",
  })
  return families
end

-- Builds the opening-scene emit.bundle finalize payload for one
-- selected scene from its adopted leaf projections. Layers, sprite
-- clips, town models, and the particle set mirror the retired
-- compiler field-for-field; steps/events come from the shared
-- authored program builders. No marker is published (the oracle
-- writer published the manifest only, generation-stamped with the
-- epoch generation, supplied here by the coordinator through the
-- plan; direct callers without one keep the per-scene content hash).
function Startup.buildOpeningSceneFinalize(results, romSha1, versionId, sceneNumber, generationId)
  local cfg = OpeningMovieSources
  local Hashing = require("romdump.src.build.Hashing")
  local prefix = "opening-scene-" .. sceneNumber .. "."
  local root = "assets/generated/startup/opening/" .. sceneNumber
  local function result(name)
    return assert(results[name], "opening-scene finalize needs the adopted leaf result for " .. name)
  end
  local assets = {}
  local function addAsset(path)
    assets[path] = true
  end

  local layers = { main = {}, sub = {} }
  for _, background in ipairs(cfg.backgrounds(versionId, sceneNumber)) do
    local base = background.engine .. "-bg" .. background.bgSlot
    local leaf = result(prefix .. "layer-" .. base)
    local image = root .. "/layers/" .. base .. ".g4im"
    assert(leaf.path == image, "opening-scene layer path does not match its binding: " .. base)
    local variants = {}
    for index in ipairs(background.alternates or {}) do
      local altLeaf = result(prefix .. "layer-" .. base .. "-alt" .. index)
      local altPath = root .. "/layers/" .. base .. "-alt" .. index .. ".g4im"
      assert(altLeaf.path == altPath, "opening-scene layer alternate path does not match its binding: " .. base)
      variants[index] = { image = altPath, width = altLeaf.width, height = altLeaf.height }
      addAsset(altPath)
    end
    layers[background.engine][#layers[background.engine] + 1] = {
      bgSlot = background.bgSlot,
      priority = background.priority,
      image = image,
      variants = variants,
      width = leaf.width,
      height = leaf.height,
      sourceHash = Hashing.sha1hex(
        tostring(background.char) .. tostring(background.screen) .. tostring(background.palette)
      ),
      initialVisible = cfg.initialVisible(sceneNumber, background.engine, background.bgSlot),
    }
    addAsset(image)
  end

  local clips = {}
  for _, bank in ipairs(cfg.objects(versionId, sceneNumber)) do
    for _, sequence in ipairs(bank.sequences) do
      local leaf = result(prefix .. "sprite-" .. bank.name .. "-seq" .. sequence)
      local path = root .. "/sprites/" .. bank.name .. "-seq" .. sequence .. ".g4im"
      local frames = {}
      local cursor = 0
      for _, frame in ipairs(assert(leaf.frames, "opening-scene sprite atlas carries no frames")) do
        frames[#frames + 1] = {
          x = cursor,
          y = 0,
          width = frame.width,
          height = frame.height,
          offsetX = frame.emptyCell and 0 or frame.originX,
          offsetY = frame.emptyCell and 0 or frame.originY,
          duration = frame.duration,
        }
        cursor = cursor + frame.width
      end
      assert(#frames > 0, "opening-scene sprite sequence carries no frames: " .. bank.name)
      local clip = {
        id = path,
        bank = bank.name,
        sequence = sequence,
        frameCount = #frames,
        playMode = leaf.playMode,
        loopStartFrameIdx = leaf.loopStartFrameIdx,
        frames = frames,
      }
      if bank.speciesId ~= nil then
        clip.speciesId = bank.speciesId
      end
      clips[#clips + 1] = clip
      addAsset(path)
    end
  end

  local models = {}
  local camera, lighting
  if sceneNumber == 3 then
    local towns = cfg.townSet()
    camera = towns.camera
    lighting = { edgeColors = towns.edgeColors, towns = towns.lighting }
    for index, town in ipairs(towns.models) do
      local leaf = result(prefix .. "town-" .. town.name)
      local descriptor = starterCopy(assert(leaf.descriptor, "opening-scene town descriptor is absent: " .. town.name))
      -- Mirror the oracle sanitize: strip source-identity keys
      -- recursively and refuse any remaining archive identity.
      local function clean(value, seen)
        if type(value) ~= "table" or seen[value] then
          return
        end
        seen[value] = true
        for key, child in pairs(value) do
          if key == "fileId" or key == "narcId" or key == "memberId" then
            value[key] = nil
          else
            assert(
              not (type(key) == "string" and key:find("NARC_", 1, true)),
              "opening-scene town descriptor carries a source archive identity"
            )
            assert(
              not (type(child) == "string" and child:find("NARC_", 1, true)),
              "opening-scene town descriptor carries a source archive identity"
            )
            clean(child, seen)
          end
        end
      end
      descriptor.key = nil
      clean(descriptor, {})
      local townClips =
        assert(descriptor.animations, "opening-scene town descriptor carries no animations: " .. town.name)
      assert(#townClips == #town.clips, "opening-scene town channel count disagrees: " .. town.name)
      for _, clip in ipairs(townClips) do
        clip.id = "opening-scene-3:" .. town.name
        assert(clip.source == nil, "opening-scene town clip carries source identity: " .. town.name)
      end
      for _, path in ipairs(ModelAsset.referencedPaths(descriptor)) do
        addAsset(path)
      end
      models[#models + 1] = { name = town.name, index = index - 1, descriptor = descriptor, clips = townClips }
    end
  end

  local particles = { emitters = {} }
  if sceneNumber == 4 then
    local leaf = result(prefix .. "particles")
    local emitters = {}
    for _, emitter in ipairs(assert(leaf.emitters, "opening-scene particles carry no emitters")) do
      local group = cfg.emitterGroup(emitter.id)
      assert(group ~= nil, "opening-scene 4 emitter is outside the starter set: " .. tostring(emitter.id))
      local stamped = {}
      for key, value in pairs(emitter) do
        stamped[key] = value
      end
      stamped.group = group
      emitters[#emitters + 1] = stamped
    end
    assert(#emitters == cfg.PARTICLE_EMITTER_COUNT, "opening-scene 4 keeps all nine starter emitters")
    particles = { emitters = emitters, textures = assert(leaf.textures, "opening-scene particles carry no textures") }
    for _, path in ipairs(leaf.texturePaths or {}) do
      addAsset(path)
    end
  end

  local OpeningMovieProgram = require("romdump.src.build.recipes.support.OpeningMovieProgram")
  local steps, events = OpeningMovieProgram.program(sceneNumber, clips, layers, versionId)
  local manifest = {
    schema = cfg.SCHEMA,
    versionId = versionId,
    sceneNumber = sceneNumber,
    sourceTickRate = cfg.TICK_RATE,
    initialDisplay = cfg.initialDisplay(sceneNumber),
    layers = layers,
    spriteClips = clips,
    models = models,
    particles = particles,
    timeline = { steps = steps, events = events },
    assets = assets,
  }
  if camera ~= nil then
    manifest.camera = camera
  end
  if lighting ~= nil then
    manifest.lighting = lighting
  end
  manifest.generationId = generationId
    or ("opening-scene-" .. sceneNumber .. "-" .. Hashing.hashLua({ romSha1 = romSha1, manifest = manifest }))
  return {
    records = {
      { role = "manifest", kind = "lua", value = literal(manifest) },
    },
    references = sortedKeys(assets),
  }
end

function Startup.families(version)
  local families = {
    {
      name = LEAF_NAME,
      operation = "hgss.source_facts",
      sources = {},
      parameters = {
        facts = {
          {
            role = LEAF_ROLE,
            source = {
              kind = "narc_member",
              path = HgssArchives.resolve("field_scripts", version.id).path,
              memberId = standardInitMember(),
              lz10 = "auto",
            },
            values = true,
          },
        },
        maxValueBytes = 4096,
      },
      outputs = {},
      size = "normal",
    },
    {
      name = "new-game-init",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        init = { kind = "file", path = NewGameInitCache.path() },
        marker = { kind = "file", path = NewGameInitCache.markerPath() },
      },
      size = "normal",
    },
    loaderLeaf(version),
    {
      name = "startup-loader",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        catalog = { kind = "file", path = StartupAssetCache.walkerCatalogPath() },
      },
      size = "normal",
    },
  }
  for _, family in ipairs(introFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(endingFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(starterChoiceFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(titleFamilies(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(openingFamilies(version)) do
    families[#families + 1] = family
  end
  return families
end

Startup.LOADER_LEAF_NAME = LOADER_LEAF_NAME
Startup.INTRO_LEAF_NAMES = INTRO_LEAF_NAMES
Startup.ENDING_LEAF_NAMES = EndingSources.leafNames()
Startup.STARTER_CHOICE_LEAF_NAMES = StarterChoiceSources.leafNames()
Startup.STARTUP_TITLE_LEAF_NAMES = StartupSources.titleLeafNames()
Startup.OPENING_SCENE_LEAF_NAMES = {
  OpeningMovieSources.leafNames(1),
  OpeningMovieSources.leafNames(2),
  OpeningMovieSources.leafNames(3),
  OpeningMovieSources.leafNames(4),
  OpeningMovieSources.leafNames(5),
}

-- Explicit-audit helpers: the marker is self-read from the cache (payload
-- self-consistency is what an audit can prove; generation currency is the
-- native lookup's job), then the unchanged cache owner's reader walks the
-- payload. Returns true, or false plus a diagnostic.
local function auditReady(cacheFs, family, markerPath, isReady)
  local marker = cacheFs:read(markerPath)
  if type(marker) ~= "string" or marker == "" then
    return false, family .. " audit: marker is missing"
  end
  local ok, ready = pcall(isReady, cacheFs, marker)
  if not ok then
    return false, family .. " audit: " .. tostring(ready)
  end
  if ready == true then
    return true
  end
  return false, family .. " audit: cached payload is not ready"
end

local function auditSimple(_, family, run)
  local ok, result, diagnostic = pcall(run)
  if not ok then
    return false, family .. " audit: " .. tostring(result)
  end
  if result == true then
    return true
  end
  return false, diagnostic or (family .. " audit: cached payload is not ready")
end

local function validateEnding(cacheFs)
  return auditReady(cacheFs, "ending", EndingAssetCache.markerPath(), EndingAssetCache.isReady)
end

local function validateIntro(cacheFs)
  return auditReady(cacheFs, "intro", IntroAssetCache.markerPath(), IntroAssetCache.isReady)
end

local function validateNewGameInit(cacheFs)
  return auditReady(cacheFs, "new-game-init", NewGameInitCache.markerPath(), NewGameInitCache.isReady)
end

local function validateStarterChoice(cacheFs)
  return auditReady(cacheFs, "starter-choice", StarterChoiceAssetCache.markerPath(), StarterChoiceAssetCache.isReady)
end

local function validateStartupLoader(cacheFs, _, versionId)
  return auditSimple(cacheFs, "startup-loader", function()
    local bundle = StartupAssetCache.loadWalker(cacheFs, versionId)
    if type(bundle) ~= "table" or type(bundle.generationId) ~= "string" or bundle.generationId == "" then
      return false, "startup-loader audit: walker bundle is not usable"
    end
    return true
  end)
end

local function validateStartupTitle(cacheFs, _, versionId)
  return auditSimple(cacheFs, "startup-title", function()
    local bundle = StartupAssetCache.loadTitle(cacheFs, versionId)
    if type(bundle) ~= "table" or type(bundle.generationId) ~= "string" or bundle.generationId == "" then
      return false, "startup-title audit: title bundle is not usable"
    end
    return true
  end)
end

local function validateOpeningScene(cacheFs, selector, versionId)
  return auditSimple(cacheFs, "opening-scene", function()
    local bundle = StartupAssetCache.loadOpeningScene(cacheFs, selector.sceneNumber, versionId)
    if type(bundle) ~= "table" or type(bundle.generationId) ~= "string" or bundle.generationId == "" then
      return false, "opening-scene audit: scene bundle is not usable"
    end
    return true
  end)
end

Startup.validators = {
  ending = validateEnding,
  intro = validateIntro,
  ["new-game-init"] = validateNewGameInit,
  ["starter-choice"] = validateStarterChoice,
  ["startup-loader"] = validateStartupLoader,
  ["startup-title"] = validateStartupTitle,
  ["opening-scene"] = validateOpeningScene,
}

return Startup
