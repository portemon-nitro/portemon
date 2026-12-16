-- A restored typed field-cell result is the only geometry input available to map composition.

local Assert = require("tests.support.Assert")
local AnimationFixture = require("tests.support.AnimationFixture")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local FieldCellCache = require("libs.assets.src.field.FieldCellCache")
local Hashing = require("romdump.src.digest.Hashing")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local MapCatalog = require("romdump.src.digest.map.MapCatalog")
local MapRomFixture = require("tests.support.MapRomFixture")
local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")
local Schema = require("libs.script.src.Schema")
local SdatFixture = require("tests.support.SdatFixture")
local ScriptFixture = require("tests.support.ScriptFixture")
local ScriptCache = require("libs.assets.src.ScriptCache")
local ScriptCompiler = require("romdump.src.digest.script.ScriptCompiler")
local ScriptSourceCatalog = require("romdump.src.digest.script.SourceCatalog")
local ProductionPlan = require("romdump.src.build.ProductionPlan")

local T = {}

function T.production_plan_contains_script_member_and_summary_families()
  local runtime = require("portemon.runtime")
  local plan = ProductionPlan.create("heartgold")
  local profileData = plan:profile("d" .. string.rep("a", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local recipes = {}
  for _, candidate in ipairs(profileData.families) do recipes[candidate.name] = candidate end

  Assert.isTrue(recipes["script-member"] ~= nil,
    "ProductionPlan publishes the source-selected script-member family")
  Assert.isTrue(recipes["script-summary"] ~= nil,
    "ProductionPlan publishes the script-summary receipt family")
  Assert.equal(recipes["script-member"].operation, "hgss.script_member")
  Assert.equal(recipes["script-summary"].operation, "hgss.script_summary")
  Assert.equal(recipes["script-member"].sources.scripts.path,
    require("romdump.src.config.HgssArchives").resolve("field_scripts", "heartgold").path)
  Assert.equal(recipes["script-member"].outputs.bundle.directory,
    ScriptCache.generationsDir() .. "/")
  Assert.equal(recipes["script-summary"].outputs.index.path, ScriptCache.activeIndexPath())
  Assert.equal(recipes["script-summary"].outputs.coverage.path, ScriptCache.coverageReportPath())
end

local function nativeNarc(members)
  local value = NarcBuilder.build(members)
  return value:sub(1, 4) .. string.char(0xFF, 0xFE) .. value:sub(7)
end

local function archive(byId)
  local highest = 0
  for memberId in pairs(byId) do highest = math.max(highest, memberId) end
  local members = {}
  for memberId = 0, highest do members[memberId + 1] = byId[memberId] or "" end
  return nativeNarc(members)
end

local function lowerHex(bytes)
  return bytes:gsub(".", function(value) return string.format("%02x", value:byte()) end)
end

local function mapCatalogRecord(map)
  return {
    id = map.id,
    symbol = map.symbol,
    mapCode = map.mapCode,
    wildEncounterMemberId = map.wildEncounterMemberId,
    areaDataMemberId = map.areaDataMemberId,
    moveModelBank = map.moveModelBank,
    worldMapX = map.worldMapX,
    worldMapY = map.worldMapY,
    matrixMemberId = map.matrixMemberId,
    scriptsMemberId = map.scriptsMemberId,
    scriptHeaderMemberId = map.scriptHeaderMemberId,
    messageMemberId = map.messageMemberId,
    dayMusic = map.dayMusic,
    nightMusic = map.nightMusic,
    eventMemberId = map.eventMemberId,
    mapSection = map.mapSection,
    mapSectionNativeId = map.mapSectionNativeId,
    areaIcon = map.areaIcon,
    momCallIntroParam = map.momCallIntroParam,
    region = map.region,
    weather = map.weather,
    mapType = map.mapType,
    cameraType = map.cameraType,
    followMode = map.followMode,
    battleBackground = map.battleBackground,
    bikeAllowed = map.bikeAllowed,
    runningAllowedUnused = map.runningAllowedUnused,
    escapeRopeAllowed = map.escapeRopeAllowed,
    flyAllowed = map.flyAllowed,
    outgoingCalls = map.outgoingCalls,
    incomingCalls = map.incomingCalls,
    radioSignal = map.radioSignal,
  }
end

local function mapFiles(matrix, areaTypeRaw, dynamicTextureType, fieldAreaTextureSrt)
  local _, members = MapRomFixture.build({
    areaTypeRaw = areaTypeRaw or 1,
    dynamicTextureType = dynamicTextureType,
    fieldAreaTextureSrt = fieldAreaTextureSrt,
  })
  if matrix then
    members.map_matrices[MapRomFixture.MATRIX_MEMBER_ID] = MapRomFixture.gridMatrix(matrix)
  end
  members.exterior_build_models = members.interior_build_models
  members.exterior_build_anim_list = members.interior_build_anim_list
  local files = {}
  for alias, byId in pairs(members) do
    files[#files + 1] = { name = alias .. ".narc", content = archive(byId) }
  end
  files[#files + 1] = { name = "scripts.narc", content = nativeNarc({ "" }) }
  files[#files + 1] = { name = "sound.sdat", content = SdatFixture.build(SdatFixture.DEFAULT) }
  files[#files + 1] = { name = "area01light.txt", content = table.concat({
    "0,", "1,11,11,11,-296,-296,-296,", "0,0,0,0,0,0,0,", "0,0,0,0,0,0,0,",
    "0,0,0,0,0,0,0,", "14,14,16,", "10,10,10,", "14,14,16,", "8,8,11,", "",
  }, "\r\n") .. "\r\nEOF\r\n" }
  return files
end

local function sourcePlanTree(files)
  local scripts = nil
  for _, file in ipairs(files) do
    if file.name == "scripts.narc" then scripts = file.content end
  end
  assert(scripts ~= nil, "map fixture includes its script archive")
  return {
    files = files,
    dirs = {
      { name = "a", dirs = {
        { name = "0", dirs = {
          { name = "1", files = { { name = "2", content = scripts } } },
        } },
      } },
    },
  }
end

local function family(name, operation, sources, parameters, outputs, size)
  return { name = name, operation = operation, sources = sources, parameters = parameters,
    outputs = outputs, size = size or "jumbo" }
end

local function profile(runtime, sha1, map, includeScripts)
  local mapRecord = mapCatalogRecord(map)
  local source = function(path) return { kind = "rom_file", path = path } end
  local mapSources = {
    mapMatrices = source("map_matrices.narc"),
    areaData = source("area_data.narc"),
    areaBuildConfig = source("area_build_config.narc"),
    landData = source("land_data.narc"),
    mapTextures = source("map_textures.narc"),
    buildingTextures = source("building_textures.narc"),
    interiorBuildModels = source("interior_build_models.narc"),
    interiorBuildAnimList = source("interior_build_anim_list.narc"),
    exteriorBuildModels = source("exterior_build_models.narc"),
    exteriorBuildAnimList = source("exterior_build_anim_list.narc"),
    buildAnim = source("build_anim.narc"),
    fieldTextureAnimations = source("field_texture_animations.narc"),
    fieldAreaTextureSrt = source("field_area_texture_srt.narc"),
  }
  local cellSources = {}
  for key, value in pairs(mapSources) do cellSources[key] = value end
  local cellOutput = function(suffix)
    return { kind = "id", directory = FieldCellCache.dir(), suffix = suffix, minDigits = 0 }
  end
  local cellOutputs = {
    cell = cellOutput("/cell.lua"),
    collision = cellOutput("/collision.g4collision"),
    terrain = cellOutput("/terrain.lua"),
    dependencies = cellOutput("/dependencies.lua"),
    marker = cellOutput("/complete"),
    modelBank = { kind = "key", directory = "assets/generated/maps/models/", suffix = ".g4gx" },
    textureBank = { kind = "key", directory = "assets/generated/maps/texture-banks/", suffix = ".g4tx" },
    model = { kind = "key", directory = "data/generated/models/", suffix = ".lua" },
  }
  local sourceMap = {
    id = map.id, symbol = map.symbol, mapCode = map.mapCode,
    matrixMemberId = map.matrixMemberId, areaDataMemberId = map.areaDataMemberId,
    mapSection = map.mapSection, mapSectionNativeId = map.mapSectionNativeId,
    followMode = map.followMode,
  }
  local scriptCatalog = ScriptSourceCatalog.catalog()
  local scriptNames = {}
  for id, value in pairs(scriptCatalog.namesById) do
    scriptNames[#scriptNames + 1] = { id = id, value = value }
  end
  table.sort(scriptNames, function(left, right) return left.id < right.id end)
  local scriptGroups = {}
  for _, group in ipairs(scriptCatalog.groups) do
    scriptGroups[#scriptGroups + 1] = { threshold = group.threshold, member = group.member }
  end
  local productionRecipes
  if includeScripts then
    productionRecipes = ProductionPlan.create("heartgold"):profile("d" .. string.rep("a", 64), {
      revision = DerivedAssetContract.revision,
      scriptApi = Schema.API_VERSION,
      sourceDigest = runtime.info().assetContractSourceDigest,
      definitions = NativeAssetContract,
    })
  end
  local sequenceSymbols = {}
  if productionRecipes ~= nil then
    for _, candidate in ipairs(productionRecipes.families) do
      if candidate.name == "source-plan" then
        sequenceSymbols = candidate.parameters.sequenceSymbols
        break
      end
    end
    Assert.isTrue(#sequenceSymbols > 0,
      "production SourcePlan recipe supplies sequence symbols to the fixture")
  end
  local families = {
      family("source-plan", "hgss.source_plan", {
        mapMatrices = source("map_matrices.narc"), scripts = source("a/0/1/2"), sound = source("sound.sdat"),
      }, {
        mapCatalog = { sourceMap }, messageBankIds = {}, mapDataIds = {},
        stdScriptCatalog = { names = scriptNames, groups = scriptGroups },
        scriptMemberBanks = {}, sequenceSymbols = sequenceSymbols,
        scriptConfig = {
          cacheFormat = ScriptCache.FORMAT,
          indexSchema = ScriptCache.INDEX_SCHEMA,
          memberSchema = ScriptCache.MEMBER_SCHEMA,
          commandCatalog = ScriptCompiler.commandCatalogVersion(),
          stdCatalog = ScriptCompiler.stdCatalogVersion(),
          memberBanks = ScriptCompiler.memberBanksVersion(),
          archiveSymbol = "NARC_fielddata_script_scr_seq",
          archiveAlias = "field_scripts",
          archiveNarcId = 12,
        },
      }, {}, "normal"),
      family("field-cell", "hgss.field_cell", cellSources, { mapCatalog = { mapRecord } }, cellOutputs),
      family("map", "hgss.map", {
        areaData = source("area_data.narc"), lightProfile = source("data/area01light.txt"),
      }, { mapCatalog = { mapRecord } }, {
        mapDirectory = { kind = "id", directory = "data/generated/maps/", suffix = "", minDigits = 4 },
      }),
      family("field-cell-index", "hgss.field_cell_index", { mapMatrices = source("map_matrices.narc") },
        { mapCatalog = { sourceMap } }, { index = { kind = "file", path = FieldCellCache.indexPath() } }, "heavy"),
      family("world-catalog", "hgss.world_catalog", { mapMatrices = source("map_matrices.narc") },
        { mapCatalog = { sourceMap } }, { world = { kind = "file", path = MapAssetCache.worldPath() } }, "heavy"),
  }
  if includeScripts then
    for _, candidate in ipairs(productionRecipes.families) do
      if candidate.name == "script-member" or candidate.name == "script-summary" then
        families[#families + 1] = candidate
      end
    end
  end
  return {
    versionId = "native-field-snapshot",
    romSha1 = sha1,
    luaDigest = "d" .. string.rep("a", 64),
    assetContract = {
      revision = DerivedAssetContract.revision,
      scriptApi = Schema.API_VERSION,
      sourceDigest = runtime.info().assetContractSourceDigest,
      definitions = NativeAssetContract,
    },
    families = families,
  }
end

local function awaitActive(session)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = session:status()
    if status.state == "active" then return end
    Assert.isTrue(status.state ~= "failed", "native field profile activates: " .. tostring(status.error))
    Assert.isTrue(love.timer.getTime() < deadline, "native field profile activation settles")
    love.timer.sleep(0.001)
  end
end

local function awaitReady(session, ticket, label)
  local deadline = love.timer.getTime() + 30
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      local diagnostic = observation.error and observation.error.message or observation.error
      Assert.equal(observation.state, "ready", label .. ": " .. tostring(diagnostic))
      return observation
    end
    Assert.isTrue(love.timer.getTime() < deadline, label .. " settles")
    love.timer.sleep(0.001)
  end
end

local function awaitSnapshot(session, revision)
  local deadline = love.timer.getTime() + 30
  while true do
    local status = session:snapshotStatus()
    if status.state == "clean" and status.durableRevision >= revision then return end
    Assert.isTrue(status.state ~= "failed", "field-cell projection snapshot is durable: " .. tostring(status.error))
    Assert.isTrue(love.timer.getTime() < deadline,
      "field-cell projection snapshot settles: state=" .. tostring(status.state) ..
        ", durable=" .. tostring(status.durableRevision) .. ", revision=" .. tostring(revision) ..
        ", error=" .. tostring(status.error and status.error.message))
    love.timer.sleep(0.001)
  end
end

local function request(jobs, root)
  return { roots = { root }, jobs = jobs }
end

local function definitions(cellSelector, mapId)
  local sourcePlan = { family = "source-plan", selector = {} }
  local index = { family = "field-cell-index", selector = {} }
  local world = { family = "world-catalog", selector = {} }
  local cell = { family = "field-cell", selector = cellSelector }
  local map = { family = "map", selector = { mapId = mapId } }
  return sourcePlan, index, world, cell, map
end

local function admitSource(producer, romBytes, romSha1, meta)
  local ticket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = "field-snapshot.nds", format = "nds",
  }, {{
    id = "field-snapshot", label = "Field snapshot fixture", displayName = "Synthetic field snapshot source",
    sha1 = romSha1, gameCode = meta.gameCode, expectedSize = meta.romSize,
  }}, "field-snapshot")
  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "verified" do
    Assert.isTrue(ticket:status().state ~= "failed", "synthetic field source verifies")
    Assert.isTrue(love.timer.getTime() < deadline, "synthetic field source admission settles")
    love.timer.sleep(0.001)
  end
  return ticket:takeSource().source
end

local function run_restored_field_cell_map(matrix, areaTypeRaw, dynamicTextureType, fieldAreaTextureSrt, includeScripts)
  local runtime = require("portemon.runtime")
  local map = MapCatalog.require(MapRomFixture.MAP_ID)
  local fixtureFiles = mapFiles(matrix, areaTypeRaw, dynamicTextureType, fieldAreaTextureSrt)
  local scriptMembers = {
    ScriptFixture.member({ scripts = {
      { offset = 0x20, instructions = {
        { op = 22, args = { { value = 0, width = 4 } } },
        { op = 4, args = { { value = 12, width = 1 }, { value = 34, width = 1 } } },
        { op = 17, args = { { value = 0x8000, width = 2 }, { value = 1, width = 2 } } },
        { op = 28, args = { { value = 1, width = 1 }, { target = 0x3F, width = 4 } } },
        { op = 80, args = { { value = 0, width = 2 } } },
        { op = 20, args = { { value = 2000, width = 2 } } },
        { op = 73, args = { { value = 2, width = 2 } } },
        { op = 2, args = {} },
      } },
    } }),
    ScriptFixture.member({}),
    ScriptFixture.member({}),
    ScriptFixture.member({ scripts = {
      { offset = 0x20, instructions = {
        { op = 80, args = { { value = 2, width = 2 } } },
        { op = 3, args = { { value = 3, width = 2 }, { value = 0x8000, width = 2 } } },
        { op = 755, args = {} },
        { op = 756, args = {} },
        { op = 2, args = {} },
      } },
      { offset = 0x40, instructions = {
        { op = 80, args = { { value = 0, width = 2 } } },
        { op = 3, args = { { value = 2, width = 2 }, { value = 0, width = 2 } } },
        { op = 2, args = {} },
      } },
    } }),
  }
  local scriptArchive = nativeNarc(scriptMembers)
  local ScriptCacheBuildFixture = require("tests.support.ScriptCacheBuildFixture")
  local scriptRomFs = ScriptCacheBuildFixture.romFs(scriptMembers)
  local scriptPlan = ScriptCacheBuildFixture.plan(scriptRomFs, string.rep("c", 40))
  local luaMember = ScriptCacheBuildFixture.compileMember(scriptRomFs, scriptPlan, 0)
  local luaScript = luaMember.resources[1].resource
  Assert.deepEqual(luaScript.steps, {
    { op = "goto", target = "_0026", provenance = { offsets = { 32 }, opcodes = { 22 } } },
    { op = "label", name = "_0026" },
    { op = "unsupported", command = 4, originalName = "ScrCmd_LoadByte", arguments = { 12, 34 },
      sourceOffset = 38, reason = "opcode has no semantic lowering",
      provenance = { offsets = { 38 }, opcodes = { 4 } } },
    { op = "goto_if", condition = {
      condition = "compare", operator = "eq",
        left = { value = "var", id = "VAR_SPECIAL_x8000" }, right = 1,
      }, target = "_003F", provenance = { offsets = { 42, 48 }, opcodes = { 17, 28 } } },
    { op = "play_music", music = "SEQ_NONE", provenance = { offsets = { 55 }, opcodes = { 80 } } },
    { op = "call_common", target = "common.signpost", provenance = { offsets = { 59 }, opcodes = { 20 } } },
    { op = "label", name = "_003F" },
    { op = "play_sound", sound = "SEQ_PV", provenance = { offsets = { 63 }, opcodes = { 73 } } },
    { op = "stop", provenance = { offsets = { 67 }, opcodes = { 2 } } },
  }, "Lua oracle lowers conditional and audio dependencies while preserving unsupported provenance")
  Assert.deepEqual(luaMember.resources[1].directDependencies, {
    audioSequences = { "SEQ_NONE", "SEQ_PV" }, scriptTargets = { "common.signpost" },
    assetNeeds = {},
  }, "Lua oracle records direct PlayBGM and PlaySE dependencies with the call target")
  Assert.equal(luaMember.coverage.opcodes[4].status, "unsupported",
    "Lua coverage marks the reachable LoadByte opcode unsupported")
  Assert.equal(luaMember.coverage.opcodes[17].status, "supported",
    "Lua coverage recognizes the compare opcode")
  Assert.equal(luaMember.coverage.opcodes[28].status, "supported",
    "Lua coverage recognizes the conditional branch opcode")
  Assert.equal(luaMember.coverage.opcodes[80].status, "supported",
    "Lua coverage recognizes the music dependency opcode")
  Assert.equal(luaMember.coverage.opcodes[73].status, "supported",
    "Lua coverage recognizes the literal PlaySE dependency opcode")
  local gen4Script = require("gen4.script")
  local luaValid, luaValidationError = gen4Script.validate(luaScript)
  Assert.isTrue(luaValid, "Lua source output validates through gen4.script: " .. tostring(luaValidationError))
  local hasCallTarget = false
  for _, planned in ipairs(scriptPlan.resources) do
    if planned.id == "common.signpost" then hasCallTarget = true end
  end
  Assert.isTrue(hasCallTarget, "Lua plan includes the called standard script resource")
  local luaTargetMember = ScriptCacheBuildFixture.compileMember(scriptRomFs, scriptPlan, 3)
  Assert.equal(#luaTargetMember.resources, 2,
    "Lua compiles both source scripts from one selected archive member")
  Assert.equal(luaTargetMember.resources[1].id, "common.signpost",
    "Lua oracle maps standard script id 2000 to selected member 3")
  Assert.equal(luaTargetMember.resources[1].scriptIndex, 0,
    "Lua member resources preserve the first source slot")
  Assert.equal(luaTargetMember.resources[2].scriptIndex, 1,
    "Lua member resources preserve the second source slot")
  Assert.deepEqual(luaTargetMember.resources[1].directDependencies, {
    audioSequences = { "SEQ_PV" }, scriptTargets = {},
    assetNeeds = { "field-effect:ho_oh_appearance" },
  }, "the called resource contributes direct audio and schema-declared asset needs")
  Assert.deepEqual(luaTargetMember.resources[1].resource.steps[2], {
    op = "wait_ticks", ticks = 3,
    countdownVariable = { value = "var", id = "VAR_SPECIAL_x8000" },
    provenance = { offsets = { 36 }, opcodes = { 3 } },
  }, "Lua oracle preserves literal Wait ticks and observable countdown destination")
  Assert.deepEqual(luaTargetMember.resources[2].directDependencies, {
    audioSequences = { "SEQ_NONE" }, scriptTargets = {}, assetNeeds = {},
  }, "each source script has its own direct dependency facts")
  Assert.deepEqual(luaTargetMember.resources[2].resource.steps[2], {
    op = "wait_ticks", ticks = 2, provenance = { offsets = { 68 }, opcodes = { 3 } },
  }, "Lua oracle preserves literal Wait ticks without a countdown destination")
  Assert.equal(luaTargetMember.coverage.totals.scripts, 2,
    "member coverage aggregates both source scripts")
  Assert.equal(luaTargetMember.coverage.opcodes[80].occurrences, 2,
    "member coverage aggregates opcode occurrences across source scripts")
  Assert.equal(luaTargetMember.coverage.opcodes[3].occurrences, 2,
    "member coverage aggregates both Wait commands")
  Assert.equal(luaTargetMember.coverage.opcodes[3].status, "supported",
    "Lua coverage recognizes the Wait command")
  Assert.equal(luaTargetMember.coverage.opcodes[755].status, "supported",
    "Lua coverage recognizes the called resource's field-effect operation")
  Assert.equal(luaTargetMember.coverage.opcodes[756].status, "supported",
    "Lua coverage recognizes the legend cutscene end operation")
  local malformedMember = ScriptFixture.member({ scripts = {
    { offset = 0x20, instructions = {
      { op = 73, args = { { value = 0x4000, width = 2 } } },
      { op = 2, args = {} },
    } },
  } })
  local malformedRomFs = ScriptCacheBuildFixture.romFs({
    malformedMember, ScriptFixture.member({}), ScriptFixture.member({}), scriptMembers[4],
  })
  local malformedPlan = ScriptCacheBuildFixture.plan(malformedRomFs, string.rep("e", 40))
  local malformedOk, malformedError = pcall(
    ScriptCacheBuildFixture.compileMember, malformedRomFs, malformedPlan, 0)
  Assert.isFalse(malformedOk, "Lua oracle rejects a variable-valued sound dependency")
  Assert.isTrue(malformedError ~= nil, "Lua oracle reports malformed audio dependency provenance")
  local romBytes, meta = NdsBuilder.build({
    gameCode = "TST1", title = "FIELD SNAPSHOT", makerCode = "00",
    tree = {
      files = fixtureFiles,
      dirs = {
        { name = "data", files = {
          { name = "area01light.txt", content = fixtureFiles[#fixtureFiles].content },
        } },
        { name = "a", dirs = {
          { name = "0", dirs = {
            { name = "1", files = { { name = "2", content = scriptArchive } } },
          } },
        } },
      },
    },
  })
  local sha1 = lowerHex(love.data.hash("sha1", romBytes))
  local profileData = profile(runtime, sha1, map, includeScripts)
  local producer = runtime.newProducer()

  -- This is the pre-implementation red: the real session must accept the closed
  -- field operation profile before it can publish or restore the typed result.
  local selected, session = pcall(producer.select, producer, profileData, nil, "interactive")
  Assert.isTrue(selected, "native FieldCell and Map operation descriptors are accepted: " .. tostring(session))
  local source = admitSource(producer, romBytes, sha1, meta)
  session:offerSource(source)
  awaitActive(session)

  local matrix_width = matrix and matrix.width or 1
  local matrix_height = matrix and matrix.height or 1
  local selected_index = matrix and matrix_width % 2 == 1 and matrix_height % 2 == 1
    and (math.floor(matrix_width / 2) + math.floor(matrix_height / 2) * matrix_width) or 0
  local selected_x = selected_index % matrix_width
  local selected_z = math.floor(selected_index / matrix_width)
  local sourcePlan, index, world, cell, mapRef = definitions(
    { matrixMemberId = MapRomFixture.MATRIX_MEMBER_ID, index = selected_index }, MapRomFixture.MAP_ID)
  local discovery = awaitReady(session, session:request(request({
    { family = sourcePlan.family, selector = {}, depends = {} },
  }, sourcePlan), "required"), "source discovery")
  local cellCount = matrix_width * matrix_height
  Assert.equal(#discovery.metadata.cells, cellCount,
    "native discovery identifies every physical map cell")
  local scriptMember
  local scriptTargetMember
  local scriptSummary
  local scriptPlan
  if includeScripts then
    local scriptMemberRecipe
    for _, candidate in ipairs(profileData.families) do
      if candidate.name == "script-member" then scriptMemberRecipe = candidate end
    end
    local variableNameFound = false
    for _, variable in ipairs(assert(scriptMemberRecipe).parameters.variableNames) do
      if variable.id == 0x8000 and variable.value == "VAR_SPECIAL_x8000" then
        variableNameFound = true
      end
    end
    Assert.isTrue(variableNameFound,
      "ProductionPlan supplies the FieldScriptSymbols name for the countdown destination")
    Assert.deepEqual(discovery.metadata.scriptMemberIds, { 0, 3 },
      "source discovery identifies caller and standard-script target members")
    local sourceSelectedSeqNone = false
    for _, sequence in ipairs(discovery.metadata.audioSequences) do
      if sequence.sequenceId == 0 and sequence.symbol == "SEQ_NONE" then
        sourceSelectedSeqNone = true
      end
    end
    Assert.isTrue(sourceSelectedSeqNone,
      "production SourcePlan selects the Lua oracle's SEQ_NONE dependency; got " ..
        table.concat((function()
          local rows = {}
          for _, sequence in ipairs(discovery.metadata.audioSequences) do
            rows[#rows + 1] = tostring(sequence.sequenceId) .. ":" .. tostring(sequence.symbol)
          end
          return rows
        end)(), ","))
    local sourceSelectedPlaySound = false
    for _, sequence in ipairs(discovery.metadata.audioSequences) do
      if sequence.sequenceId == 2 and sequence.symbol == "SEQ_PV" then
        sourceSelectedPlaySound = true
      end
    end
    Assert.isTrue(sourceSelectedPlaySound,
      "production SourcePlan selects the Lua oracle's literal PlaySE sequence")
    Assert.equal(#discovery.metadata.scriptGenerationKey, 40,
      "SourcePlan preserves the script compiler dependency digest")
    Assert.equal(string.sub(discovery.metadata.scriptMarker, -#discovery.metadata.scriptGenerationKey),
      discovery.metadata.scriptGenerationKey,
      "SourcePlan preserves the current ScriptCache marker")
    scriptPlan = ProductionPlan.create("heartgold")
    Assert.isTrue(scriptPlan:adopt("source-plan", discovery.metadata),
      "the production request graph adopts the native source discovery result")
    scriptMember = scriptPlan:reference("script-member", { memberId = 0 })
    scriptTargetMember = scriptPlan:reference("script-member", { memberId = 3 })
    scriptSummary = scriptPlan:reference("script-summary", {})
    local memberRequest = assert(scriptPlan:request("script-member", { memberId = 0 }))
    Assert.deepEqual(memberRequest.jobs[1], {
      family = "source-plan", selector = {}, depends = {},
    }, "script member request graph begins at source discovery")
    awaitReady(session, session:request(memberRequest, "required"),
      "ProductionPlan requests the source-selected script member")
    local compiledMember = assert(session:lookup(scriptMember).metadata,
      "script-member publishes its typed dependency result")
    Assert.equal(compiledMember.memberId, 0, "member result keeps the selected member identity")
    Assert.equal(compiledMember.generationKey, discovery.metadata.scriptGenerationKey,
      "member result keeps its source-plan generation identity")
    Assert.equal(compiledMember.resources[1].resourceId, luaMember.resources[1].id,
      "member result keeps the Lua-selected script slot")
    Assert.equal(compiledMember.instructionCount, 8, "member result counts reachable instructions: " ..
      tostring(compiledMember.instructionCount))
    Assert.deepEqual(compiledMember.unsupported, {
      { opcode = 4, originalName = "ScrCmd_LoadByte", sourceOffset = 38 },
    }, "typed result retains unsupported command provenance")
    Assert.deepEqual(compiledMember.scriptTargets, { "common.signpost" },
      "typed member result retains its used call dependency")
    Assert.deepEqual(compiledMember.audioSequences, { "SEQ_NONE", "SEQ_PV" },
      "typed member result retains its sorted music and sound dependencies")
    Assert.deepEqual(compiledMember.assetNeeds, {},
      "typed caller result keeps its own direct asset needs empty")
    local targetRequest = assert(scriptPlan:request("script-member", { memberId = 3 }))
    awaitReady(session, session:request(targetRequest, "required"),
      "ProductionPlan requests the source-selected standard script target")
    local targetResult = assert(session:lookup(scriptTargetMember).metadata,
      "the called source resource has a typed member result")
    Assert.equal(targetResult.resources[1].resourceId, "common.signpost",
      "typed target result matches the Lua standard-script identity")
    Assert.deepEqual(targetResult.assetNeeds, { "field-effect:ho_oh_appearance" },
      "typed target result carries its schema-declared asset dependency")
    Assert.deepEqual(targetResult.sourceOffsets, { 32, 64 },
      "typed member facts preserve source order and each entry offset")
    Assert.equal(#targetResult.resourceFacts, 2,
      "typed result retains facts for both planned resources")
    Assert.deepEqual(targetResult.resourceFacts[1].audioSequences, { "SEQ_PV" },
      "first resource retains its direct audio fact")
    Assert.deepEqual(targetResult.resourceFacts[1].assetNeeds,
      { "field-effect:ho_oh_appearance" }, "first resource retains its direct asset fact")
    Assert.deepEqual(targetResult.resourceFacts[2].audioSequences, { "SEQ_NONE" },
      "second resource retains its separate direct audio fact")
    Assert.deepEqual(targetResult.audioSequences, { "SEQ_NONE", "SEQ_PV" },
      "member result exposes the sorted union of resource audio facts")
  end

  local cellRefs = {}
  local cellJobs = {}
  for cellIndex = 0, cellCount - 1 do
    local ref = { family = cell.family, selector = {
      matrixMemberId = MapRomFixture.MATRIX_MEMBER_ID, index = cellIndex,
    } }
    cellRefs[#cellRefs + 1] = ref
    cellJobs[#cellJobs + 1] = {
      family = ref.family, selector = ref.selector, depends = { index, sourcePlan },
    }
  end
  local prerequisites = {
    { family = index.family, selector = {}, depends = { sourcePlan } },
    { family = world.family, selector = {}, depends = { sourcePlan } },
  }
  local cellRoots = { index, world }
  for _, job in ipairs(cellJobs) do prerequisites[#prerequisites + 1] = job end
  for _, ref in ipairs(cellRefs) do cellRoots[#cellRoots + 1] = ref end
  local cellTicket = session:request({ roots = cellRoots, jobs = prerequisites }, "required")
  awaitReady(session, cellTicket, "field-cell and catalog prerequisite compilation")
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local descriptor = {
    matrixMemberId = MapRomFixture.MATRIX_MEMBER_ID, index = selected_index,
    x = selected_x, z = selected_z,
    mapHeaderId = MapRomFixture.MAP_ID, altitude = 0,
    landDataMemberId = MapRomFixture.LAND_DATA_MEMBER_ID,
    areaDataMemberId = MapRomFixture.AREA_DATA_MEMBER_ID,
    file = FieldCellCache.cellPath(MapRomFixture.MATRIX_MEMBER_ID, selected_index),
  }
  local storedCell = assert(cache:loadLua(descriptor.file), "native field cell is readable by FieldCellCache")
  Assert.isTrue(FieldCellCache.validateCell(cache, storedCell, descriptor),
    "the current FieldCellCache reader accepts native output")
  Assert.isTrue(#storedCell.batches > 0, "native field-cell result retains geometry batches")
  if dynamicTextureType ~= nil and dynamicTextureType ~= 0xFFFF then
    local clip = storedCell.terrainAnimations.textureSrt
    Assert.equal(clip.id, "map_tex", "field-cell stores the selected clip identity")
    Assert.equal(clip.category, "material", "field-cell stores the material clip category")
    Assert.equal(clip.kind, "texsrt", "field-cell stores the texture-SRT clip kind")
    Assert.equal(clip.frameCount, 2, "field-cell stores the selected frame count")
    Assert.equal(clip.compiled.targets[1].name, "en_sp1_3", "field-cell stores the material target")
    Assert.equal(clip.compiled.targets[1].channels.transT.source, "curve",
      "field-cell preserves the selected translation curve")
    Assert.equal(clip.compiled.targets[1].channels.transT.keys[1], -1,
      "field-cell preserves signed fx16 keys")
    Assert.equal(clip.compiled.targets[1].channels.transT.keys[2], 1,
      "field-cell preserves all selected curve keys")
  end

  local revision = session:flush()
  awaitSnapshot(session, revision)
  session = producer:select(profileData, nil, "interactive")
  awaitActive(session)
  local restoredCellLookup = session:lookup(cell)
  local restoredSnapshotStatus = session:snapshotStatus()
  Assert.equal(restoredCellLookup.state, "ready",
    "the field-cell fact and typed result restore: lookup=" .. tostring(restoredCellLookup.state) ..
      ", snapshot=" .. tostring(restoredSnapshotStatus.state) .. ", error=" ..
      tostring(restoredSnapshotStatus.error and restoredSnapshotStatus.error.message))
  if includeScripts then
    local restoredScriptLookup = session:lookup(scriptMember)
    Assert.equal(restoredScriptLookup.state, "ready",
      "the script-member fact and typed result restore without reoffering the ROM")
    local restoredMember = assert(restoredScriptLookup.metadata,
      "snapshot restores the script-member dependency result")
    Assert.equal(restoredMember.generationKey, discovery.metadata.scriptGenerationKey,
      "snapshot preserves the script generation dependency identity")
    Assert.deepEqual(restoredMember.sourceOffsets, { 32 },
      "snapshot preserves the script entry source location")
    Assert.equal(restoredMember.instructionCount, 8,
      "snapshot preserves the decoded reachable instruction count")
    Assert.deepEqual(restoredMember.unsupported, {
      { opcode = 4, originalName = "ScrCmd_LoadByte", sourceOffset = 38 },
    }, "snapshot preserves unsupported command provenance")
    Assert.deepEqual(restoredMember.scriptTargets, { "common.signpost" },
      "snapshot preserves the used call dependency")
    Assert.deepEqual(restoredMember.audioSequences, { "SEQ_NONE", "SEQ_PV" },
      "snapshot preserves sorted music and sound dependencies")
    Assert.deepEqual(restoredMember.assetNeeds, {},
      "snapshot preserves the caller's empty direct asset list")
    Assert.equal(restoredMember.resources[1].resourceId, luaMember.resources[1].id,
      "snapshot preserves the Lua-selected script resource identity")
    local restoredPlan = assert(session:lookup(sourcePlan).metadata,
      "snapshot restores the SourcePlan script identity")
    Assert.equal(restoredPlan.scriptGenerationKey, restoredMember.generationKey,
      "restored SourcePlan and member share one exact generation digest")
    Assert.equal(session:lookup(scriptTargetMember).state, "ready",
      "snapshot restores the called standard-script member")
    local restoredTarget = assert(session:lookup(scriptTargetMember).metadata,
      "snapshot restores the target member's per-resource facts")
    Assert.deepEqual(restoredTarget.sourceOffsets, { 32, 64 },
      "snapshot preserves both ordered script entry offsets")
    Assert.deepEqual(restoredTarget.resourceFacts[1].audioSequences, { "SEQ_PV" },
      "snapshot preserves first-resource audio facts")
    Assert.deepEqual(restoredTarget.resourceFacts[1].assetNeeds,
      { "field-effect:ho_oh_appearance" }, "snapshot preserves first-resource asset facts")
    Assert.deepEqual(restoredTarget.resourceFacts[2].audioSequences, { "SEQ_NONE" },
      "snapshot preserves second-resource audio facts")
    Assert.deepEqual(restoredTarget.audioSequences, { "SEQ_NONE", "SEQ_PV" },
      "snapshot preserves sorted dependency union")
    local summaryRequest = assert(scriptPlan:request("script-summary", {}))
    Assert.equal(#summaryRequest.jobs, 4,
      "summary request graph contains its root, source-plan, and both selected script members: " ..
        tostring(#summaryRequest.jobs))
    local summaryTicket = session:request(summaryRequest, "required")
    awaitReady(session, summaryTicket, "script summary compiles from restored source and member results")
    local summaryLookup = session:lookup(scriptSummary)
    local summaryFact = assert(summaryLookup.fact, "script summary commits a dependency fact")
    local summaryResult = assert(summaryLookup.metadata,
      "script summary commits its typed result and receipt marker")
    local ScriptCacheValue = require("libs.assets.src.ScriptCache")
    local ScriptCacheWriter = require("romdump.src.digest.script.ScriptCacheWriter")
    local scriptCache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
    local active = assert(ScriptCacheValue.loadActive(scriptCache), "script summary commits the active index")
    Assert.equal(active.marker, summaryResult.marker,
      "summary receipt matches the ScriptCache index marker")
    Assert.equal(active.generation, summaryResult.generationKey,
      "summary result preserves the exact generation digest")
    Assert.keySet(summaryResult, "generationKey,marker,memberIds",
      "summary result keeps its strict persisted projection")
    local dependencyFamilies = {}
    for _, dependency in ipairs(summaryFact.depends) do
      dependencyFamilies[dependency.family] = true
    end
    Assert.equal(#summaryFact.depends, 3,
      "summary fact records its source-plan and both selected member dependencies")
    Assert.isTrue(dependencyFamilies["source-plan"],
      "summary fact records the source-plan dependency")
    Assert.isTrue(dependencyFamilies["script-member"],
      "summary fact records the restored member dependency")
    Assert.deepEqual(active.index.memberAudioSequences["0"], { "SEQ_NONE", "SEQ_PV" },
      "summary unions direct music/sound with the caller's selected script target closure")
    Assert.deepEqual(active.index.memberAssetNeeds["0"], { "field-effect:ho_oh_appearance" },
      "summary reaches the called resource's field-effect asset closure")
    Assert.deepEqual(active.index.memberAssetNeeds["3"], { "field-effect:ho_oh_appearance" },
      "summary retains the called resource's direct asset closure")
    Assert.deepEqual(restoredTarget.assetNeeds, { "field-effect:ho_oh_appearance" },
      "restored CallStd target retains its schema-declared asset need")
    Assert.deepEqual(active.index.memberAudioSequences["3"], { "SEQ_NONE", "SEQ_PV" },
      "summary carries the standard target's union of per-resource audio dependencies")
    Assert.isTrue(ScriptCacheWriter.isMemberReady(scriptCache, {
      generationKey = active.generation,
      members = {
        { memberId = 0, marker = active.generation .. ":member:0" },
        { memberId = 3, marker = active.generation .. ":member:3" },
      },
      resources = {
        { id = luaMember.resources[1].id, member = 0, scriptIndex = 0 },
        { id = "common.signpost", member = 3, scriptIndex = 0 },
        { id = luaTargetMember.resources[2].id, member = 3, scriptIndex = 1 },
      },
    }, 0), "current ScriptCache member reader validates persisted dependency and coverage facts")
    Assert.isTrue(ScriptCacheValue.isReady(scriptCache, summaryResult.marker),
      "ScriptCache accepts restored member output and the new summary")
    local memberPath = ScriptCacheValue.memberPath(active.generation, 0)
    local memberBundle = assert(scriptCache:loadModule(memberPath),
      "ScriptCache reads the restored member bundle")
    Assert.equal(memberBundle.schema, ScriptCacheValue.MEMBER_SCHEMA,
      "the restored script member retains the current bundle schema")
    Assert.equal(#memberBundle.scripts, 1,
      "the summary consumes the one restored script resource")
    Assert.deepEqual(memberBundle.scripts[1].steps, luaScript.steps,
      "native member output matches the Lua conditional/audio/CallStd projection")
    Assert.deepEqual(memberBundle.direct[0], luaMember.resources[1].directDependencies,
      "ScriptCache persists the same audio and call dependencies as the Lua compiler")
    local targetBundle, targetBundleError =
      scriptCache:loadModule(ScriptCacheValue.memberPath(active.generation, 3))
    Assert.isTrue(targetBundle ~= nil,
      "ScriptCache reads the called member bundle: " .. tostring(targetBundleError))
    Assert.deepEqual(targetBundle.scripts[1].steps, luaTargetMember.resources[1].resource.steps,
      "native target script matches the Lua asset-operation lowering")
    Assert.deepEqual(targetBundle.scripts[2].steps, luaTargetMember.resources[2].resource.steps,
      "native second target script matches the Lua lowering")
    Assert.deepEqual(targetBundle.direct[0], luaTargetMember.resources[1].directDependencies,
      "ScriptCache persists the called resource's direct asset need")
    Assert.deepEqual(targetBundle.direct[1], luaTargetMember.resources[2].directDependencies,
      "zero-based direct slot preserves second-resource dependency facts")
    Assert.equal(targetBundle.coverage.opcodes[755].status, "supported",
      "ScriptCache coverage records the profile-backed asset operation")
    Assert.equal(targetBundle.coverage.totals.scripts, 2,
      "ScriptCache coverage aggregates both source scripts")
    Assert.equal(targetBundle.coverage.opcodes[80].occurrences, 2,
      "ScriptCache opcode totals aggregate both source slots")
    Assert.equal(memberBundle.coverage.opcodes[73].status, "supported",
      "ScriptCache coverage records the source-selected literal PlaySE command")
    Assert.equal(memberBundle.coverage.opcodes[17].status, "supported",
      "ScriptCache coverage records native compare support")
    Assert.equal(memberBundle.coverage.opcodes[28].status, "supported",
      "ScriptCache coverage records native conditional branch support")
    Assert.equal(memberBundle.coverage.opcodes[80].status, "supported",
      "ScriptCache coverage records native music dependency support")
    local nativeScriptValid, nativeScriptError = gen4Script.validate(memberBundle.scripts[1])
    Assert.isTrue(nativeScriptValid,
      "native cached script validates through gen4.script: " .. tostring(nativeScriptError))
  end
  local restoredCache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local restoredCell = assert(restoredCache:loadLua(descriptor.file), "restored field-cell output remains readable")
  Assert.isTrue(FieldCellCache.validateCell(restoredCache, restoredCell, descriptor),
    "the restored cell retains its current reader contract")
  if dynamicTextureType ~= nil and dynamicTextureType ~= 0xFFFF then
    Assert.equal(restoredCell.terrainAnimations.textureSrt.compiled.targets[1].channels.transT.keys[1], -1,
      "snapshot restore retains signed SRT curve keys")
  end

  -- Map has only its own area/light sources. It cannot recompile the restored
  -- cell from ROM; its explicit prerequisite carries the private typed result.
  local mapFamily
  for _, candidate in ipairs(profileData.families) do
    if candidate.name == "map" then mapFamily = candidate end
  end
  Assert.keySet(assert(mapFamily).sources, "areaData,lightProfile",
    "map receives only its own source reads")
  local transferred = admitSource(producer, romBytes, sha1, meta)
  session:offerSource(transferred)
  local mapDependencies = {}
  for _, ref in ipairs(cellRefs) do mapDependencies[#mapDependencies + 1] = ref end
  mapDependencies[#mapDependencies + 1] = index
  mapDependencies[#mapDependencies + 1] = sourcePlan
  mapDependencies[#mapDependencies + 1] = world
  local mapTicket = session:request(request({
    { family = mapRef.family, selector = mapRef.selector, depends = mapDependencies },
  }, mapRef), "required")
  awaitReady(session, mapTicket, "map composition from the restored field cell")
  local MapAssetCacheFs = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local scene = assert(MapAssetCacheFs:loadLua(MapAssetCache.mapDir(MapRomFixture.MAP_ID) .. "/scene.lua"),
    "current map scene is published")
  Assert.equal(scene.schema, MapAssetCache.SCENE_SCHEMA, "the current map schema reads native output")
  Assert.isTrue(#scene.mapBatches > 0, "map composition includes the restored central cell geometry")
  Assert.equal(scene.matrix.x, selected_x, "map resolver selects the expected matrix X")
  Assert.equal(scene.matrix.z, selected_z, "map resolver preserves row-major matrix Z")
  Assert.equal(scene.matrix.worldOriginX, selected_x * 32, "map scene carries the central cell world origin")
  local expectedNeighborCount = 0
  for neighborZ = math.max(0, selected_z - 1), math.min(matrix_height - 1, selected_z + 1) do
    for neighborX = math.max(0, selected_x - 1), math.min(matrix_width - 1, selected_x + 1) do
      if neighborX ~= selected_x or neighborZ ~= selected_z then expectedNeighborCount = expectedNeighborCount + 1 end
    end
  end
  Assert.equal(#scene.neighbors, expectedNeighborCount, "map scene carries the selected neighbor projections")
  Assert.isTrue(MapAssetCache.isReady(MapAssetCacheFs, MapRomFixture.MAP_ID,
    assert(MapAssetCacheFs:read(MapAssetCache.mapDir(MapRomFixture.MAP_ID) .. "/complete"))),
    "the full MapAssetCache reader accepts the published scene and its reference closure")
  Assert.isTrue(#scene.lighting.records > 0, "map scene carries parsed field-light records")
  Assert.equal(#scene.edgeColors, 8, "map scene carries the selected edge-color table")
  Assert.equal(#scene.fog.table, 32, "map scene carries the resolved weather fog table")
  if dynamicTextureType ~= nil and dynamicTextureType ~= 0xFFFF then
    local sceneClip = scene.terrainAnimations.textureSrt
    Assert.equal(sceneClip.id, "map_tex", "map scene reuses the restored clip identity")
    Assert.equal(sceneClip.compiled.targets[1].name, "en_sp1_3", "map scene reuses the restored target")
    Assert.equal(sceneClip.compiled.targets[1].channels.transT.keys[1], -1,
      "map scene reuses the restored SRT curve without recompiling")
  end
  Assert.equal(session:lookup(cell).state, "ready", "map composition reuses the restored cell fact")
  producer:shutdown()
end

function T.restored_field_cell_result_is_consumed_by_a_map_request()
  run_restored_field_cell_map(nil)
end

function T.restored_field_cell_and_script_member_results_feed_map_and_summary()
  run_restored_field_cell_map(nil, nil, nil, nil, true)
end

function T.script_member_rejects_variable_valued_audio_operand()
  local runtime = require("portemon.runtime")
  local map = MapCatalog.require(MapRomFixture.MAP_ID)
  local fixtureFiles = mapFiles(nil, nil, nil, nil)
  local malformed = ScriptFixture.member({ scripts = {
    { offset = 0x20, instructions = {
      { op = 73, args = { { value = 0x4000, width = 2 } } },
      { op = 2, args = {} },
    } },
  } })
  local ScriptCacheBuildFixture = require("tests.support.ScriptCacheBuildFixture")
  local luaRomFs = ScriptCacheBuildFixture.romFs({
    malformed, ScriptFixture.member({}), ScriptFixture.member({}),
    ScriptFixture.member({ scripts = {
      { offset = 0x20, instructions = { { op = 2, args = {} } } },
    } }),
  })
  local luaPlan = ScriptCacheBuildFixture.plan(luaRomFs, string.rep("e", 40))
  local luaOk, luaError = pcall(ScriptCacheBuildFixture.compileMember, luaRomFs, luaPlan, 0)
  Assert.isFalse(luaOk, "current Lua ScriptCompileSession rejects variable-valued PlaySE dependency")
  Assert.isTrue(luaError ~= nil, "Lua reports an invalid direct audio dependency")
  local target = ScriptFixture.member({ scripts = {
    { offset = 0x20, instructions = { { op = 2, args = {} } } },
  } })
  local scriptArchive = nativeNarc({ malformed, ScriptFixture.member({}), ScriptFixture.member({}), target })
  local romBytes, meta = NdsBuilder.build({
    gameCode = "TST1", title = "BAD SCRIPT AUDIO", makerCode = "00",
    tree = {
      files = fixtureFiles,
      dirs = {
        { name = "data", files = {
          { name = "area01light.txt", content = fixtureFiles[#fixtureFiles].content },
        } },
        { name = "a", dirs = {
          { name = "0", dirs = {
            { name = "1", files = { { name = "2", content = scriptArchive } } },
          } },
        } },
      },
    },
  })
  local sha1 = lowerHex(love.data.hash("sha1", romBytes))
  local producer = runtime.newProducer()
  local selected, session = pcall(producer.select, producer, profile(runtime, sha1, map, true), nil, "interactive")
  Assert.isTrue(selected, "malformed audio fixture profile is accepted: " .. tostring(session))
  local source = admitSource(producer, romBytes, sha1, meta)
  session:offerSource(source)
  awaitActive(session)
  local sourcePlanRef = { family = "source-plan", selector = {} }
  local discovery = awaitReady(session, session:request(request({
    { family = sourcePlanRef.family, selector = sourcePlanRef.selector, depends = {} },
  }, sourcePlanRef), "required"), "malformed source plan")
  local scriptPlan = ProductionPlan.create("heartgold")
  Assert.isTrue(scriptPlan:adopt("source-plan", discovery.metadata),
    "malformed script request adopts its real source discovery")
  local memberRef = scriptPlan:reference("script-member", { memberId = 0 })
  local summaryRef = scriptPlan:reference("script-summary", {})
  local summaryRequest = assert(scriptPlan:request("script-summary", {}))
  local ticket = session:request(summaryRequest, "required")
  local deadline = love.timer.getTime() + 30
  local observation
  repeat
    observation = session:observe(ticket)
    if observation.state == "pending" then
      Assert.isTrue(love.timer.getTime() < deadline, "malformed PlaySE summary request settles")
      love.timer.sleep(0.001)
    end
  until observation.state ~= "pending"
  Assert.equal(observation.state, "failed",
    "native script operation rejects a variable-valued audio dependency")
  Assert.isTrue(observation.error ~= nil and observation.error.message ~= "",
    "malformed audio dependency returns a structured operation error")
  Assert.isTrue(string.find(observation.error.message, "variable-valued PlaySE", 1, true) ~= nil,
    "structured failure identifies the unsupported dynamic audio operand")
  Assert.isFalse(session:lookup(memberRef).state == "ready",
    "failed malformed script member publishes no ready typed result")
  Assert.isFalse(session:lookup(summaryRef).state == "ready",
    "failed variable-valued PlaySE leaves no partially published script summary")
end

function T.script_variable_wait_ticks_prevent_summary_publication()
  local runtime = require("portemon.runtime")
  local map = MapCatalog.require(MapRomFixture.MAP_ID)
  local malformed = ScriptFixture.member({ scripts = {
    { offset = 0x20, instructions = {
      { op = 3, args = { { value = 0x8000, width = 2 }, { value = 0, width = 2 } } },
      { op = 2, args = {} },
    } },
  } })
  local valid = ScriptFixture.member({ scripts = {
    { offset = 0x20, instructions = { { op = 2, args = {} } } },
  } })
  local ScriptCacheBuildFixture = require("tests.support.ScriptCacheBuildFixture")
  local luaRomFs = ScriptCacheBuildFixture.romFs({
    malformed, ScriptFixture.member({}), ScriptFixture.member({}), valid,
  })
  local luaPlan = ScriptCacheBuildFixture.plan(luaRomFs, string.rep("e", 40))
  local luaOk, luaError = pcall(ScriptCacheBuildFixture.compileMember, luaRomFs, luaPlan, 0)
  Assert.isFalse(luaOk, "Lua ScriptCompileSession rejects a variable-valued Wait tick count")
  Assert.isTrue(luaError ~= nil, "Lua reports the malformed Wait tick operand")

  local fixtureFiles = mapFiles(nil, nil, nil, nil)
  local scriptArchive = nativeNarc({ malformed, ScriptFixture.member({}), ScriptFixture.member({}), valid })
  for _, file in ipairs(fixtureFiles) do
    if file.name == "scripts.narc" then file.content = scriptArchive end
  end
  local romBytes, meta = NdsBuilder.build({
    gameCode = "TST1", title = "VARIABLE SCRIPT WAIT", makerCode = "00",
    tree = sourcePlanTree(fixtureFiles),
  })
  local sha1 = lowerHex(love.data.hash("sha1", romBytes))
  local producer = runtime.newProducer()
  local selected, session = pcall(producer.select, producer, profile(runtime, sha1, map, true), nil,
    "interactive")
  Assert.isTrue(selected, "variable Wait fixture profile is accepted: " .. tostring(session))
  local source = admitSource(producer, romBytes, sha1, meta)
  session:offerSource(source)
  awaitActive(session)
  local sourcePlanRef = { family = "source-plan", selector = {} }
  local discovery = awaitReady(session, session:request(request({
    { family = sourcePlanRef.family, selector = sourcePlanRef.selector, depends = {} },
  }, sourcePlanRef), "required"), "variable Wait source discovery")
  local scriptPlan = ProductionPlan.create("heartgold")
  Assert.isTrue(scriptPlan:adopt("source-plan", discovery.metadata),
    "script summary adopts the production SourcePlan result")
  local memberRef = scriptPlan:reference("script-member", { memberId = 0 })
  local summaryRef = scriptPlan:reference("script-summary", {})
  local summaryRequest = assert(scriptPlan:request("script-summary", {}))
  local ticket = session:request(summaryRequest, "required")
  local deadline = love.timer.getTime() + 30
  local observation
  repeat
    observation = session:observe(ticket)
    if observation.state == "pending" then
      Assert.isTrue(love.timer.getTime() < deadline, "variable Wait summary request settles")
      love.timer.sleep(0.001)
    end
  until observation.state ~= "pending"
  Assert.equal(observation.state, "failed",
    "summary dependency closure fails on a variable-valued Wait tick")
  Assert.isTrue(observation.error ~= nil and observation.error.message ~= "",
    "variable Wait returns a structured source error")
  Assert.isTrue(string.find(observation.error.message, "Wait tick count", 1, true) ~= nil,
    "structured failure identifies the malformed variable-valued tick operand")
  Assert.isFalse(session:lookup(memberRef).state == "ready",
    "variable-valued Wait member must fail before publication; state=" ..
      tostring(session:lookup(memberRef).state) .. ", summary=" .. tostring(observation.error.message))
  Assert.isFalse(session:lookup(summaryRef).state == "ready",
    "failed Wait member prevents script summary publication")
  producer:shutdown()
end

function T.multi_cell_map_uses_centroid_and_neighbor_field_cell_results()
  local headers = {}
  for index = 1, 9 do headers[index] = MapRomFixture.MAP_ID end
  run_restored_field_cell_map({ width = 3, height = 3, headers = headers })
end

function T.boundary_map_scene_reads_selected_edge_neighbors()
  local headers = {}
  for index = 1, 4 do headers[index] = MapRomFixture.MAP_ID end
  run_restored_field_cell_map({ width = 2, height = 2, headers = headers })
end

function T.indoor_map_scene_reads_map_scoped_collision_and_terrain()
  run_restored_field_cell_map(nil, 0)
end

function T.selected_area_srt_clip_is_shared_by_cell_and_map_scene()
  run_restored_field_cell_map(nil, 1, 0, { [0] = AnimationFixture.srtMember({ "map_tex" }, {
    numFrame = 2,
    channels = {
      scaleS = { const = 0x1000 }, scaleT = { const = 0x1000 },
      rot = { const = 0x10000000 }, transS = { const = 0 },
      transT = { fx16 = true, limit = 2, keys = { 0xffff, 1 } },
    },
  }) })
end

function T.field_cell_selector_crosses_the_native_session_bridge()
  local runtime = require("portemon.runtime")
  local map = MapCatalog.require(MapRomFixture.MAP_ID)
  local fixtureFiles = mapFiles()
  local romBytes, meta = NdsBuilder.build({
    gameCode = "TST1", title = "FIELD SELECTOR", makerCode = "00",
    tree = sourcePlanTree(fixtureFiles),
  })
  local sha1 = lowerHex(love.data.hash("sha1", romBytes))
  local profileData = profile(runtime, sha1, map)
  for index = #profileData.families, 1, -1 do
    if profileData.families[index].name ~= "field-cell" then
      table.remove(profileData.families, index)
    end
  end
  local producer = runtime.newProducer()
  local session = producer:select(profileData, nil, "interactive")
  local source = admitSource(producer, romBytes, sha1, meta)
  session:offerSource(source)
  awaitActive(session)

  local ref = { family = "field-cell", selector = {
    matrixMemberId = MapRomFixture.MATRIX_MEMBER_ID, index = 0,
  } }
  local called, ticket = pcall(session.request, session, request({
    { family = ref.family, selector = ref.selector, depends = {} },
  }, ref), "required")
  Assert.isTrue(called, "structured field-cell selector reaches Session:request: " .. tostring(ticket))
  Assert.isTrue(ticket ~= nil, "structured selector request returns a ticket")
  producer:shutdown()
end

function T.field_cell_index_is_emitted_from_source_plan_result()
  local runtime = require("portemon.runtime")
  local map = MapCatalog.require(MapRomFixture.MAP_ID)
  local fixtureFiles = mapFiles()
  local romBytes, meta = NdsBuilder.build({
    gameCode = "TST1", title = "FIELD INDEX", makerCode = "00",
    tree = sourcePlanTree(fixtureFiles),
  })
  local sha1 = lowerHex(love.data.hash("sha1", romBytes))
  local profileData = profile(runtime, sha1, map)
  local selectedFamilies = {}
  for _, candidate in ipairs(profileData.families) do
    if candidate.name == "source-plan" or candidate.name == "field-cell-index" then
      selectedFamilies[#selectedFamilies + 1] = candidate
    end
  end
  profileData.families = selectedFamilies
  local producer = runtime.newProducer()
  local session = producer:select(profileData, nil, "interactive")
  local source = admitSource(producer, romBytes, sha1, meta)
  session:offerSource(source)
  awaitActive(session)

  local sourcePlan, index = definitions({ matrixMemberId = MapRomFixture.MATRIX_MEMBER_ID, index = 0 },
    MapRomFixture.MAP_ID)
  local sourceTicket = session:request(request({
    { family = sourcePlan.family, selector = {}, depends = {} },
  }, sourcePlan), "required")
  awaitReady(session, sourceTicket, "source-plan dependency for field-cell index")
  local indexTicket = session:request(request({
    { family = sourcePlan.family, selector = {}, depends = {} },
    { family = index.family, selector = {}, depends = { sourcePlan } },
  }, index), "required")
  awaitReady(session, indexTicket, "native field-cell index projection")

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local indexData = assert(FieldCellCache.loadIndex(cache), "FieldCellCache reads native index.lua")
  Assert.isTrue(FieldCellCache.validateIndex(indexData), "current index reader validates native projection")
  Assert.equal(#indexData.matrices, 1, "index includes the configured matrix")
  Assert.equal(#indexData.matrices[1].cells, 1, "index includes the physical fixture cell")
  producer:shutdown()
end

function T.world_catalog_is_emitted_from_source_plan_result()
  local runtime = require("portemon.runtime")
  local map = MapCatalog.require(MapRomFixture.MAP_ID)
  local fixtureFiles = mapFiles()
  local romBytes, meta = NdsBuilder.build({
    gameCode = "TST1", title = "WORLD CATALOG", makerCode = "00",
    tree = sourcePlanTree(fixtureFiles),
  })
  local sha1 = lowerHex(love.data.hash("sha1", romBytes))
  local profileData = profile(runtime, sha1, map)
  local selectedFamilies = {}
  for _, candidate in ipairs(profileData.families) do
    if candidate.name == "source-plan" or candidate.name == "world-catalog" then
      selectedFamilies[#selectedFamilies + 1] = candidate
    end
  end
  profileData.families = selectedFamilies
  local producer = runtime.newProducer()
  local selected, session = pcall(producer.select, producer, profileData, nil, "interactive")
  Assert.isTrue(selected, "native world-catalog profile is accepted: " .. tostring(session))
  local source = admitSource(producer, romBytes, sha1, meta)
  session:offerSource(source)
  awaitActive(session)

  local sourcePlan, _, world = definitions({ matrixMemberId = MapRomFixture.MATRIX_MEMBER_ID, index = 0 },
    MapRomFixture.MAP_ID)
  local sourceTicket = session:request(request({
    { family = sourcePlan.family, selector = {}, depends = {} },
  }, sourcePlan), "required")
  awaitReady(session, sourceTicket, "source-plan dependency for world catalog")
  local worldTicket = session:request(request({
    { family = sourcePlan.family, selector = {}, depends = {} },
    { family = world.family, selector = {}, depends = { sourcePlan } },
  }, world), "required")
  awaitReady(session, worldTicket, "native world catalog projection")

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local catalog = assert(cache:loadLua(MapAssetCache.worldPath()), "MapAssetCache reads native world.lua")
  Assert.isTrue(MapAssetCache.isStructuralWorld(catalog), "current world reader validates native projection")
  Assert.equal(#catalog.maps, 1, "world catalog includes the configured source map")
  Assert.equal(catalog.maps[1].id, MapRomFixture.MAP_ID, "world catalog retains the map identity")
  producer:shutdown()
end

function T.field_cell_compiles_from_native_source_plan_and_index_results()
  local runtime = require("portemon.runtime")
  local map = MapCatalog.require(MapRomFixture.MAP_ID)
  local fixtureFiles = mapFiles()
  local romBytes, meta = NdsBuilder.build({
    gameCode = "TST1", title = "FIELD CELL", makerCode = "00",
    tree = sourcePlanTree(fixtureFiles),
  })
  local sha1 = lowerHex(love.data.hash("sha1", romBytes))
  local profileData = profile(runtime, sha1, map)
  local selectedFamilies = {}
  for _, candidate in ipairs(profileData.families) do
    if candidate.name == "source-plan" or candidate.name == "field-cell-index" or
      candidate.name == "field-cell" then
      selectedFamilies[#selectedFamilies + 1] = candidate
    end
  end
  profileData.families = selectedFamilies
  local producer = runtime.newProducer()
  local session = producer:select(profileData, nil, "interactive")
  local source = admitSource(producer, romBytes, sha1, meta)
  session:offerSource(source)
  awaitActive(session)

  local sourcePlan, index, _, cell = definitions({
    matrixMemberId = MapRomFixture.MATRIX_MEMBER_ID, index = 0,
  }, MapRomFixture.MAP_ID)
  local cellTicket = session:request(request({
    { family = sourcePlan.family, selector = {}, depends = {} },
    { family = index.family, selector = {}, depends = { sourcePlan } },
    { family = cell.family, selector = cell.selector, depends = { index, sourcePlan } },
  }, cell), "required")
  local cellObservation = awaitReady(session, cellTicket, "native physical field-cell compilation")
  Assert.isNil(cellObservation.metadata,
    "only source-plan results expose source-inventory metadata")

  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local descriptor = {
    matrixMemberId = MapRomFixture.MATRIX_MEMBER_ID, index = 0, x = 0, z = 0,
    mapHeaderId = MapRomFixture.MAP_ID, altitude = 0,
    landDataMemberId = MapRomFixture.LAND_DATA_MEMBER_ID,
    areaDataMemberId = MapRomFixture.AREA_DATA_MEMBER_ID,
    file = FieldCellCache.cellPath(MapRomFixture.MATRIX_MEMBER_ID, 0),
  }
  local storedCell = assert(cache:loadLua(descriptor.file), "FieldCellCache reads native cell output")
  Assert.isTrue(FieldCellCache.validateCell(cache, storedCell, descriptor),
    "current physical-cell reader validates native projection")
  Assert.isTrue(#storedCell.batches > 0, "native physical cell retains generated geometry")
  local identity = session:status().identity
  local expectedDependencyHash = Hashing.hashLua({
    producerFingerprint = identity.producerId,
    cacheFormat = FieldCellCache.FORMAT,
    indexSchema = FieldCellCache.INDEX_SCHEMA,
    cellSchema = FieldCellCache.CELL_SCHEMA,
    descriptor = {
      matrixMemberId = descriptor.matrixMemberId,
      index = descriptor.index,
      x = descriptor.x,
      z = descriptor.z,
      mapHeaderId = descriptor.mapHeaderId,
      altitude = descriptor.altitude,
      landDataMemberId = descriptor.landDataMemberId,
      areaDataMemberId = descriptor.areaDataMemberId,
    },
  })
  local dependencies = assert(cache:loadLua(FieldCellCache.dependenciesPath(
    descriptor.matrixMemberId, descriptor.index)), "FieldCellCache reads cell dependency record")
  Assert.equal(dependencies.dependencyHash, expectedDependencyHash,
    "native dependency hash matches the selected generation and descriptor")
  Assert.equal(dependencies.marker,
    FieldCellCache.cellMarker(sha1, descriptor.matrixMemberId, descriptor.index, expectedDependencyHash),
    "native cell marker matches the current Lua recipe")
  Assert.equal(cache:read(FieldCellCache.cellMarkerPath(descriptor.matrixMemberId, descriptor.index)),
    dependencies.marker, "native completion marker is committed with the cell")
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
