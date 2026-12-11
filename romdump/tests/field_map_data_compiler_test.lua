-- Deterministic field-map compilation, cache readiness/rollback, and inspector
-- output using a synthetic zone-event member.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local Builder = require("tests.support.ZoneEventsBuilder")
local FieldMapDataCompiler = require("romdump.src.digest.field.FieldMapDataCompiler")
local FieldMapDataCacheWriter = require("romdump.src.digest.field.FieldMapDataCacheWriter")
local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local FieldMapDataInspector = require("romdump.src.digest.field.FieldMapDataInspector")
local FieldMapDataFixture = require("tests.support.FieldMapDataFixture")
local MapCatalog = require("romdump.src.digest.map.MapCatalog")
local HgssFieldEdgeColors = require("romdump.src.digest.field.HgssFieldEdgeColors")
local HgssFieldFog = require("romdump.src.digest.field.HgssFieldFog")
local HgssFieldLightProfile = require("romdump.src.digest.field.HgssFieldLightProfile")
local Hashing = require("romdump.src.digest.Hashing")
local NB = require("tests.support.NitroBuilder")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local LuaWriter = require("libs.codec.src.LuaWriter")
local PreparedArtifact = require("romdump.src.build.PreparedArtifact")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local DerivedCacheState = require("romdump.src.DerivedCacheState")
local GameVersion = require("romdump.src.source.GameVersion")
local Schema = require("libs.script.src.Schema")
local Sha256 = require("libs.script.src.Sha256")
local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")

local T = {}

-- A structural copy of a compiled bundle so one case can mutate it without
-- touching the compiled record.
local function deepCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local copy = {}
  for key, entry in pairs(value) do
    copy[key] = deepCopy(entry)
  end
  return copy
end

-- Publish one compiled field record through its real stage function.
local function publishFieldRecord(cache, bundle)
  local marker = ResidentArtifactFixture.publish(cache, "map-data", tostring(bundle.mapId), function(artifact)
    return FieldMapDataCacheWriter.stage(artifact, bundle)
  end)
  return marker
end

local function fixture()
  local member = Builder.build({
    warps = { { x = 684, z = 393, destinationMapId = 61, destinationWarpId = 0, y = 0 } },
  })
  local romFs = FieldMapDataFixture.build({ zoneEventsMember = member })
  local function sha1(bytes)
    return bytes == member and "member-sha" or "archive-sha"
  end
  local function hashLua()
    return "dependency-sha"
  end
  return romFs, sha1, hashLua
end

local function allMapsFixture()
  local romFs = FieldMapDataFixture.build()
  local function sha1()
    return "archive-sha"
  end
  local function hashLua()
    return "dependency-sha"
  end
  return romFs, sha1, hashLua
end

local function hiddenItemTableBytes()
  local function u16(value)
    return string.char(value % 256, math.floor(value / 256) % 256)
  end
  local function row(itemId, index)
    return u16(itemId) .. string.char(1, 0) .. u16(0) .. u16(index)
  end
  local rows = { row(17, 0), row(92, 1), row(92, 225) }
  for index = 2, 230 do
    if index ~= 225 then
      rows[#rows + 1] = row(index == 230 and 53 or index + 1, index)
    end
  end
  return "arm9-prefix" .. table.concat(rows) .. "arm9-suffix"
end

local function playerHouseHeader()
  return string.char(
    0x01,
    0x01,
    0x00,
    0x00,
    0x00,
    0x00,
    0x06,
    0x41,
    0x03,
    0x00,
    0x07,
    0x00,
    0x06,
    0x41,
    0x00,
    0x00,
    0x01,
    0x00,
    0x00,
    0x00
  )
end

function T.compiles_catalog_identity_source_and_events()
  local romFs, sha1, hashLua = fixture()
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60, sha1, hashLua))
  Assert.equal(bundle.mapId, 60)
  Assert.equal(bundle.field.mapSymbol, "MAP_NEW_BARK")
  Assert.equal(bundle.field.cameraType, 0)
  -- Source identity lives only in the dependency record; the runtime asset
  -- carries normalized events plus the semantic bank associations.
  Assert.isNil(bundle.field.source)
  Assert.equal(bundle.field.battleBackground, "general", "the field record lowers its catalog battle background")
  Assert.isTrue(
    FieldMapDataCache.hasBattleBackground(bundle.field.battleBackground),
    "the lowered background satisfies the readiness rule"
  )
  Assert.equal(bundle.field.wildEncounterMemberId, 0, "the field record carries its catalog encounter member")
  Assert.isTrue(
    FieldMapDataCache.hasEncounterMember(bundle.field.wildEncounterMemberId),
    "the carried member satisfies the readiness rule"
  )
  Assert.equal(bundle.field.events.warps[1].x, 684)
  Assert.equal(bundle.dependencies.eventMemberId, 57)
  Assert.equal(bundle.dependencies.eventMemberSha1, "member-sha")
  Assert.equal(bundle.dependencies.eventNarc.fileId, 99)
  Assert.equal(bundle.dependencies.eventNarc.sha1, "archive-sha")
  -- The audio policy resolves through the map matrix: the matrix cell of map
  -- 60 names land member 244, whose BGS payload feeds the soundplates array.
  Assert.equal(bundle.dependencies.landDataMemberId, 244)
  Assert.equal(bundle.marker, "g4-field-map-cache-v2:rom-sha:60:dependency-sha")

  local again = assert(FieldMapDataCompiler.compile(romFs, "MAP_NEW_BARK", sha1, hashLua))
  Assert.equal(LuaWriter.encode(bundle.field), LuaWriter.encode(again.field))
end

function T.normalizes_hidden_item_source_rows_before_script_identity()
  local member = Builder.build({
    backgroundEvents = {
      { scriptId = 8000, type = 2, x = 682, z = 391, y = 0, direction = 7 },
      { scriptId = 10, type = 11, x = 1, z = 2, y = 0, direction = 3 },
    },
  })
  local romFs = FieldMapDataFixture.build({ zoneEventsMember = member })
  local arm9Reads = 0
  romFs.readArm9 = function()
    arm9Reads = arm9Reads + 1
    return hiddenItemTableBytes()
  end

  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60))
  Assert.equal(bundle.field.schema, "g4-field-map-v20")
  Assert.equal(arm9Reads, 1)
  Assert.deepEqual(bundle.field.events.background[1].hiddenItem, { itemId = 17, quantity = 1, flagId = 800 })
  Assert.equal(bundle.field.events.background[1].scriptId, "common.hiddenitem_t20_potion")
  Assert.isNil(bundle.field.events.background[1].hiddenItemIndex)
  Assert.isNil(bundle.field.events.background[1].hiddenItemFlagId)
  Assert.isNil(bundle.field.events.background[2].hiddenItem)
  Assert.isTrue(FieldMapDataCache.hasRequiredEvents(bundle.field.events))
end

function T.loads_hidden_item_source_lazily_once_per_map_session()
  local plainRomFs = FieldMapDataFixture.build()
  plainRomFs.readArm9 = function()
    error("a map without hidden items must not read ARM9")
  end
  Assert.notNil(FieldMapDataCompiler.compile(plainRomFs, 60))

  local member = Builder.build({
    backgroundEvents = {
      { scriptId = 8000, type = 2, x = 0, z = 0, y = 0, direction = 0 },
    },
  })
  local romFs = FieldMapDataFixture.build({ zoneEventsMember = member })
  local arm9Reads = 0
  romFs.readArm9 = function()
    arm9Reads = arm9Reads + 1
    return hiddenItemTableBytes()
  end
  local session = assert(FieldMapDataCompiler.newSession(romFs))
  Assert.notNil(session:compile(60))
  Assert.notNil(session:compile(61))
  Assert.equal(arm9Reads, 1)
  session:close()
end

function T.emits_strict_init_script_array_for_every_map()
  local romFs, sha1, hashLua = fixture()
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60, sha1, hashLua))
  Assert.deepEqual(bundle.field.initScripts, {})
end

-- The lightweight field record carries the normalized renderer environment
-- without compiling a full visual scene: parsed lighting records, the
-- helper-derived edge-color table, the catalog weather id with its
-- helper-derived fog preset, plus area/light source provenance.
function T.emits_normalized_render_environment_without_a_visual_scene()
  local romFs, sha1, hashLua = fixture()
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60, sha1, hashLua))
  local environment = bundle.field.renderEnvironment
  Assert.notNil(environment, "the field record carries its render environment")
  environment = assert(environment)
  Assert.isTrue(
    type(environment.lighting) == "table"
      and type(environment.lighting.records) == "table"
      and #environment.lighting.records >= 1,
    "the environment carries parsed lighting records"
  )
  Assert.deepEqual(
    environment.edgeColors,
    HgssFieldEdgeColors.tableForAreaLightPattern(0),
    "edge colors derive from the area light pattern"
  )
  Assert.equal(environment.weatherId, MapCatalog.require(60).weather, "the environment carries the map weather")
  Assert.deepEqual(
    environment.fog,
    HgssFieldFog.runtimePreset(HgssFieldFog.resolve(MapCatalog.require(60).weather)),
    "fog is the helper-derived preset for the map weather"
  )
  Assert.equal(bundle.dependencies.areaDataMemberId, 2, "the area source member is provenanced")
  Assert.isTrue(
    type(bundle.dependencies.areaDataMemberSha1) == "string" and #bundle.dependencies.areaDataMemberSha1 > 0,
    "the area source hash is provenanced"
  )
  Assert.isTrue(
    type(bundle.dependencies.fieldLightSourcePath) == "string" and #bundle.dependencies.fieldLightSourcePath > 0,
    "the field-light source path is provenanced"
  )
  Assert.isTrue(
    type(bundle.dependencies.fieldLightSourceSha1) == "string" and #bundle.dependencies.fieldLightSourceSha1 > 0,
    "the field-light source hash is provenanced"
  )
  Assert.isNil(environment.lighting.secondDungeonRecords, "a non-dungeon area carries no second-dungeon lighting")
  Assert.isNil(bundle.dependencies.secondDungeonFieldLightSourcePath, "a non-dungeon area provenances no second profile")
  Assert.isNil(bundle.dependencies.secondDungeonFieldLightSourceSha1, "a non-dungeon area provenances no second hash")
end

-- One field-light record block (CRLF) whose diffuse line distinguishes the
-- first dungeon profile from the second.
local function dungeonProfileText(diffuseLine)
  local off = "0,0,0,0,0,0,0,"
  return table.concat({
    "0,",
    "1,11,11,11,-296,-296,-296,",
    off,
    off,
    off,
    diffuseLine,
    "10,10,10,",
    "14,14,16,",
    "8,8,11,",
    "",
  }, "\r\n") .. "\r\nEOF\r\n"
end

-- A dungeon area (raw light type 2) carries BOTH dungeon profiles: the
-- first as the lighting the map starts with, the second (dun20_02) as the
-- optional records the lighthouse light switch swaps in, each provenanced
-- in the dependency record so a source change rebuilds the map record.
function T.dungeon_area_emits_the_second_dungeon_lighting_and_provenance()
  local firstText = dungeonProfileText("14,14,16,")
  local secondText = dungeonProfileText("1,2,3,")
  local areaBytes = NB.u16(0) .. NB.u16(0) .. NB.u16(0xFFFF) .. NB.u8(1) .. NB.u8(2)
  local romFs = FieldMapDataFixture.build({ areaDataMember = areaBytes })
  romFs.readSourcePath = function(_, path)
    if path == "data/dun20_01light.txt" then
      return firstText
    end
    Assert.equal(path, "data/dun20_02light.txt", "the second dungeon profile is dun20_02")
    return secondText
  end
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60, Hashing.sha1hex, function()
    return "dependency-sha"
  end))
  local lighting = bundle.field.renderEnvironment.lighting
  Assert.deepEqual(
    lighting.records,
    HgssFieldLightProfile.parse(firstText).records,
    "the dungeon map starts under the first dungeon profile"
  )
  Assert.deepEqual(
    lighting.secondDungeonRecords,
    HgssFieldLightProfile.parse(secondText).records,
    "the dungeon map carries the second dungeon profile for the light switch"
  )
  Assert.equal(bundle.dependencies.fieldLightSourcePath, "data/dun20_01light.txt")
  Assert.equal(bundle.dependencies.secondDungeonFieldLightSourcePath, "data/dun20_02light.txt")
  Assert.equal(bundle.dependencies.secondDungeonFieldLightSourceSha1, Hashing.sha1hex(secondText))
end

function T.player_house_header_618_resolves_scripts_in_body_bank_845()
  local romFs = FieldMapDataFixture.build({ scriptHeaderMember = playerHouseHeader() })
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 63, function()
    return "archive-sha"
  end, function()
    return "dependency-sha"
  end))
  Assert.equal(bundle.field.scriptBankId, 845)
  Assert.deepEqual(bundle.field.initScripts[1].rules, {
    {
      variableId = 0x4106,
      equals = 3,
      scriptId = "vanilla.hgss.scr_seq.0845.script_006",
    },
    {
      variableId = 0x4106,
      equals = 0,
      scriptId = "vanilla.hgss.scr_seq.0845.script_000",
    },
  })
end

function T.map_init_standard_scripts_keep_their_cataloged_common_identity()
  local header = string.char(3, 0x28, 0x23, 0, 0, 0)
  local romFs = FieldMapDataFixture.build({ scriptHeaderMember = header })
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 63, function()
    return "archive-sha"
  end, function()
    return "dependency-sha"
  end))
  Assert.equal(bundle.field.scriptBankId, 845)
  Assert.equal(bundle.field.initScripts[1].scriptId, "common.wireless_reset_state")
end

function T.normalizes_retail_unbound_script_markers()
  local member = Builder.build({
    objectEvents = {
      {
        objectEventId = 1,
        spriteId = 1,
        movement = 0,
        type = 0,
        eventFlag = 0,
        scriptId = 0xFFFF,
        facingDirection = 0,
        param0 = 0,
        param1 = 0,
        param2 = 0,
        xRange = 0,
        yRange = 0,
        x = 0,
        z = 0,
        y = 0,
      },
    },
  })
  local romFs = FieldMapDataFixture.build({ zoneEventsMember = member })
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60, function()
    return "hash"
  end, function()
    return "dependency"
  end))
  Assert.equal(bundle.field.events.objects[1].scriptId, 0)
end

function T.canonicalizes_std_script_sentinels_to_their_global_identity_regardless_of_the_map_script_bank()
  local member = Builder.build({
    backgroundEvents = {
      {
        scriptId = 2800, -- _std_apricorn_tree (src/script_manager.c sScriptBankMapping)
        type = 1,
        x = 0,
        z = 0,
        y = 0,
        direction = 4,
      },
    },
    objectEvents = {
      {
        objectEventId = 8,
        spriteId = 87,
        movement = 0,
        type = 0,
        eventFlag = 1081,
        scriptId = 7000, -- std_itemball_r29_potion (src/script_manager.c sScriptBankMapping)
        facingDirection = 0,
        param0 = 0,
        param1 = 0,
        param2 = 0,
        xRange = 0,
        yRange = 0,
        x = 0,
        z = 0,
        y = 0,
      },
    },
  })
  local romFs = FieldMapDataFixture.build({ zoneEventsMember = member })
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60, function()
    return "hash"
  end, function()
    return "dependency"
  end))
  -- The map's own scriptBankId (60's scriptsMemberId) must play no part: a std
  -- sentinel addresses a different, global scr_seq member than the map's own.
  Assert.equal(bundle.field.events.background[1].scriptId, "common.apricorn_tree")
  Assert.equal(bundle.field.events.objects[1].scriptId, "common.itemball_r29_potion")
end

function T.annotates_only_verified_source_apricorn_tree_objects()
  local member = Builder.build({
    objectEvents = {
      {
        objectEventId = 8,
        spriteId = 262,
        movement = 0,
        type = 0,
        eventFlag = 1081,
        scriptId = 2800,
        facingDirection = 0,
        param0 = 6,
        param1 = 0,
        param2 = 0,
        xRange = 0,
        yRange = 0,
        x = 0,
        z = 0,
        y = 0,
      },
    },
  })
  local romFs = FieldMapDataFixture.build({ zoneEventsMember = member })
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60, function()
    return "hash"
  end, function()
    return "dependency"
  end))
  local object = bundle.field.events.objects[1]
  Assert.equal(object.scriptId, "common.apricorn_tree")
  Assert.deepEqual(object.apricorn, { treeIndex = 6, apricornKey = "GRN_APRICORN" })
  Assert.equal(object.spriteId, 266, "the normalized field actor uses the tree's source Apricorn color")
end

function T.rejects_a_source_apricorn_tree_with_an_unexpected_sprite()
  local member = Builder.build({
    objectEvents = {
      {
        objectEventId = 8,
        spriteId = 263,
        movement = 0,
        type = 0,
        eventFlag = 1081,
        scriptId = 2800,
        facingDirection = 0,
        param0 = 6,
        param1 = 0,
        param2 = 0,
        xRange = 0,
        yRange = 0,
        x = 0,
        z = 0,
        y = 0,
      },
    },
  })
  local romFs = FieldMapDataFixture.build({ zoneEventsMember = member })
  local bundle, err = FieldMapDataCompiler.compile(romFs, 60, function()
    return "hash"
  end, function()
    return "dependency"
  end)
  Assert.isNil(bundle)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "FIELD_MAP_APRICORN_SOURCE_INVALID")
end

function T.publishes_semantic_object_movement_without_raw_source_movement()
  local member = Builder.build({
    objectEvents = {
      {
        objectEventId = 21,
        spriteId = 22,
        movement = 3,
        type = 24,
        eventFlag = 25,
        scriptId = 26,
        facingDirection = 0,
        param0 = 27,
        param1 = 28,
        param2 = 29,
        xRange = 30,
        yRange = 31,
        x = 32,
        z = 33,
        y = 34,
      },
    },
  })
  local romFs = FieldMapDataFixture.build({ zoneEventsMember = member })
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60, function()
    return "hash"
  end, function()
    return "dependency"
  end))
  local object = bundle.field.events.objects[1]
  Assert.equal(object.movementType, "wander_around")
  Assert.isNil(object.movement)
  Assert.deepEqual(object, {
    index = 0,
    objectEventId = 21,
    spriteId = 22,
    movementType = "wander_around",
    type = 24,
    eventFlag = 25,
    scriptId = 26,
    facingDirectionRaw = 0,
    facingDirection = "north",
    param0 = 27,
    param1 = 28,
    param2 = 29,
    xRange = 30,
    yRange = 31,
    x = 32,
    z = 33,
    y = 34,
  })
end

function T.rejects_unknown_object_movement_with_map_and_object_context()
  local member = Builder.build({
    objectEvents = {
      {
        objectEventId = 91,
        spriteId = 1,
        movement = 57,
        type = 0,
        eventFlag = 0,
        scriptId = 0,
        facingDirection = 0,
        param0 = 0,
        param1 = 0,
        param2 = 0,
        xRange = 0,
        yRange = 0,
        x = 0,
        z = 0,
        y = 0,
      },
    },
  })
  local romFs = FieldMapDataFixture.build({ zoneEventsMember = member })
  local bundle, err = FieldMapDataCompiler.compile(romFs, 60, function()
    return "hash"
  end, function()
    return "dependency"
  end)
  Assert.isNil(bundle)
  err = assert(err)
  Assert.equal(err.code, "FIELD_MAP_UNKNOWN_OBJECT_MOVEMENT")
  Assert.equal(err.context.mapId, 60)
  Assert.equal(err.context.mapSymbol, "MAP_NEW_BARK")
  Assert.equal(err.context.objectEventIndex, 0)
  Assert.equal(err.context.objectEventId, 91)
  Assert.equal(err.context.movement, 57)
end

function T.compiles_map_header_types_to_transition_environments_and_rejects_unknown_types()
  local cases = {
    { sourceType = "CAVE", expected = "cave" },
    { sourceType = "CITY_TOWN", expected = "outdoors" },
    { sourceType = "ROUTE", expected = "outdoors" },
    { sourceType = "INTERIOR", expected = "building" },
    { sourceType = "POKEMON_CENTER", expected = "building" },
  }
  for _, case in ipairs(cases) do
    local record = MapCatalog.require(60)
    local originalMapType = record.mapType
    record.mapType = case.sourceType
    local romFs, sha1, hashLua = fixture()
    local ok, bundle = pcall(function()
      return assert(FieldMapDataCompiler.compile(romFs, 60, sha1, hashLua))
    end)
    record.mapType = originalMapType
    assert(ok, bundle)
    Assert.equal(bundle.field.transitionEnvironment, case.expected, case.sourceType)
  end

  local record = MapCatalog.require(60)
  local originalMapType = record.mapType
  for _, sourceType in ipairs({ "UNDERGROUND", "UNKNOWN" }) do
    record.mapType = sourceType
    local ok, bundle, err = pcall(function()
      local romFs, sha1, hashLua = fixture()
      return FieldMapDataCompiler.compile(romFs, 60, sha1, hashLua)
    end)
    record.mapType = originalMapType
    Assert.isTrue(ok, "unmapped map types must cross the compiler error boundary")
    Assert.isNil(bundle, sourceType)
    Assert.notNil(err, sourceType)
    err = assert(err)
    Assert.equal(err.code, "FIELD_MAP_UNKNOWN_MAP_TYPE", sourceType)
    Assert.equal(err.context.mapId, 60, sourceType)
    Assert.equal(err.context.mapSymbol, "MAP_NEW_BARK", sourceType)
    Assert.equal(err.context.mapType, sourceType, sourceType)
  end
end

function T.map_header_music_fields_are_emitted_as_canonical_sequence_references()
  -- The frozen catalog's dayMusic/nightMusic become canonical audio sequence
  -- references (map 60 = SEQ_GS_T_WAKABA, map 61 = SEQ_GS_UTSUGI_RABO) in the
  -- generated field record, so runtime music policy never branches on map ids
  -- and never decorates a bare source suffix. The music record also carries
  -- the generated policy blocks: ordered flag overrides (empty for maps with
  -- no source rule) and the source surfing traversal override on every record.
  local romFs, sha1, hashLua = fixture()
  local newBark = assert(FieldMapDataCompiler.compile(romFs, 60, sha1, hashLua))
  Assert.deepEqual(newBark.field.music, {
    day = "SEQ_GS_T_WAKABA",
    night = "SEQ_GS_T_WAKABA",
    flagOverrides = {},
    traversalOverrides = {
      { traversal = "surfing", sequence = "SEQ_GS_NAMINORI", unlessFlagId = 0x99A },
    },
  })
  Assert.deepEqual(newBark.field.soundplates, {}, "an empty land BGS payload emits no soundplates")
  local elmsLab = assert(FieldMapDataCompiler.compile(romFs, 61, sha1, hashLua))
  Assert.equal(elmsLab.field.music.day, "SEQ_GS_UTSUGI_RABO")
  Assert.equal(elmsLab.field.music.night, "SEQ_GS_UTSUGI_RABO")
end

function T.map_header_message_and_script_banks_are_emitted()
  -- Maps 60/61 associate to message banks 542/543 through the frozen map
  -- catalog; the artifact must carry them so runtime
  -- code never branches on map ids.
  local romFs, sha1, hashLua = fixture()
  local newBark = assert(FieldMapDataCompiler.compile(romFs, 60, sha1, hashLua))
  Assert.equal(newBark.field.messageBankId, 542)
  Assert.equal(newBark.field.scriptBankId, 842)
  local elmsLab = assert(FieldMapDataCompiler.compile(romFs, 61, sha1, hashLua))
  Assert.equal(elmsLab.field.messageBankId, 543)
  Assert.equal(elmsLab.field.scriptBankId, 843)
end

function T.writer_commits_its_marker_and_inspector_is_stable()
  local romFs, sha1, hashLua = fixture()
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60, sha1, hashLua))
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  Assert.equal(publishFieldRecord(cache, bundle), bundle.marker)
  Assert.isTrue(FieldMapDataCache.isReady(cache, 60, bundle.marker))
  Assert.isFalse(FieldMapDataCache.isReady(cache, 60, bundle.marker .. "-old"))

  local report = FieldMapDataInspector.inspect(bundle.field, bundle.dependencies)
  Assert.deepEqual(report.counts, { background = 0, objects = 0, warps = 1, coordinates = 0 })
  local lines = FieldMapDataInspector.lines(report)
  Assert.equal(lines[1], "field-map\tmap=60\tsymbol=MAP_NEW_BARK\tcamera=0\tmember=57\tcounts=0/0/1/0")
  Assert.equal(lines[2], "warp\tmap=60\tindex=0\tx=684\tz=393\ty=0\tdestination=61:0")
end

function T.writer_failure_publishes_nothing_for_its_map()
  local romFs, sha1, hashLua = fixture()
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60, sha1, hashLua))
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  cache:write("rom-dump.complete", "raw")
  -- A bundle the stage refuses publishes neither payload nor marker.
  local refused = deepCopy(bundle)
  refused.field = nil
  Assert.throws(function()
    publishFieldRecord(cache, refused)
  end)
  Assert.isFalse(cache:exists(FieldMapDataCache.mapDir(60)))
  Assert.isTrue(cache:exists("rom-dump.complete"))
end

function T.failed_rebuild_preserves_the_previous_record()
  local romFs, sha1, hashLua = fixture()
  local first = assert(FieldMapDataCompiler.compile(romFs, 60, sha1, hashLua))
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  publishFieldRecord(cache, first)
  local second = assert(FieldMapDataCompiler.compile(romFs, 60, sha1, hashLua))
  second.marker = FieldMapDataCache.marker(sha1, 60, "new-dep-hash")
  local refused = deepCopy(second)
  refused.field.schema = "g4-field-map-v0"
  Assert.throws(function()
    publishFieldRecord(cache, refused)
  end)
  Assert.isTrue(FieldMapDataCache.isReady(cache, 60, first.marker), "the previous record remains ready")
  Assert.equal(cache:read(FieldMapDataCache.markerPath(60)), first.marker, "no new marker leaked")
  publishFieldRecord(cache, second)
  Assert.isTrue(FieldMapDataCache.isReady(cache, 60, second.marker), "a retry publishes the new record")
end

function T.compile_all_skips_non_field_placeholders_but_keeps_actual_records()
  local romFs, sha1, hashLua = allMapsFixture()
  local bundles, compileErr = FieldMapDataCompiler.compileAll(romFs, sha1, hashLua)
  assert(bundles ~= nil, compileErr)
  ---@cast bundles table
  Assert.equal(#bundles, 538)

  local byId = {}
  for _, bundle in ipairs(bundles) do
    byId[bundle.mapId] = bundle
  end
  Assert.isNil(byId[1], "MAP_NOTHING is a catalog placeholder, not a field record")
  Assert.isNil(byId[3], "MAP_UNDERGROUND has no field data, not a field record")
  Assert.notNil(byId[0])
  Assert.notNil(byId[2])
end

local HEARTGOLD_SHA1 = GameVersion.VERSIONS.heartgold.sha1

local function generationIdFor(producerBody)
  local identity = DerivedCacheState.current({
    versionId = "heartgold",
    romSha1 = HEARTGOLD_SHA1,
    mode = "development",
    producerId = "d" .. producerBody,
    assetRevision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
  })
  return assert(identity.generationId)
end

-- One worker source session compiles maps one at a time: each record matches
-- the one-shot normalization exactly, repeated compiles stay independent (no
-- shared per-map mutation leaks between bundles), and the session closes
-- idempotently and compiles nothing afterwards.
function T.field_map_data_session_compiles_one_map_at_a_time()
  Assert.equal(type(FieldMapDataCompiler.newSession), "function", "per-map production reuses one source session")
  local romFs = FieldMapDataFixture.build()
  local session = assert(FieldMapDataCompiler.newSession(romFs))
  local first = assert(session:compile(60))
  local direct = assert(FieldMapDataCompiler.compile(romFs, 60))
  Assert.equal(LuaWriter.encode(first.field), LuaWriter.encode(direct.field), "one-map field record matches")
  Assert.equal(
    LuaWriter.encode(first.dependencies),
    LuaWriter.encode(direct.dependencies),
    "one-map dependencies match"
  )
  local bySymbol = assert(session:compile("MAP_NEW_BARK"))
  Assert.equal(LuaWriter.encode(bySymbol.field), LuaWriter.encode(first.field), "symbol and id resolve alike")
  first.field.events.warps = "mutated"
  local fresh = assert(session:compile(60))
  Assert.equal(LuaWriter.encode(fresh.field), LuaWriter.encode(direct.field), "bundles share no per-map mutation")
  session:close()
  session:close()
  local ok, leftover = pcall(function()
    return session:compile(60)
  end)
  Assert.isTrue(not ok or leftover == nil, "a closed session compiles nothing")
end

-- The writer stages exactly its normalized field record through a
-- caller-owned stage: field, dependencies, and marker land under the map's
-- own directory with readback validation, never a sibling map's, and a
-- malformed record fails the stage while the previous publication stands.
function T.field_map_data_stage_writes_exactly_its_own_map_record()
  Assert.equal(type(FieldMapDataCacheWriter.stage), "function", "field records stage through the stage-only boundary")
  local romFs = FieldMapDataFixture.build()
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60))
  local backend = FakeCache.new()
  local cache = CacheFs.forVersion("heartgold", backend)
  local generation = generationIdFor(Sha256.hex("field map data stage"))
  local artifact = PreparedArtifact.new({
    cacheFs = cache,
    generationId = generation,
    epoch = 1,
    kind = "map-data",
    key = "60",
    jobKey = "map-data:60",
  })
  FieldMapDataCacheWriter.stage(artifact, bundle)
  local stage = artifact
  Assert.deepEqual(stage:loadLua(FieldMapDataCache.fieldPath(60)), bundle.field, "the staged record matches")
  Assert.deepEqual(
    stage:loadLua(FieldMapDataCache.dependenciesPath(60)),
    bundle.dependencies,
    "the staged dependencies match"
  )
  Assert.equal(stage:read(FieldMapDataCache.markerPath(60)), bundle.marker, "the marker stages with the record")
  Assert.isFalse(stage:exists(FieldMapDataCache.mapDir(61)), "no sibling map record is staged")
  artifact:finishSuccess({ marker = bundle.marker })
  ResidentArtifactFixture.materialize(artifact)
  Assert.isTrue(FieldMapDataCache.isReady(cache, 60, bundle.marker), "the staged record publishes ready")

  local malformed = {
    mapId = 60,
    marker = "malformed-marker",
    field = { schema = "not-a-field-schema", mapId = 60 },
    dependencies = {},
  }
  local retry = PreparedArtifact.new({
    cacheFs = cache,
    generationId = generation,
    epoch = 1,
    kind = "map-data",
    key = "60",
    jobKey = "map-data:60",
  })
  local ok, stageErr = pcall(FieldMapDataCacheWriter.stage, retry, malformed)
  Assert.isFalse(ok, "a malformed record fails its stage: " .. tostring(stageErr))
  retry:abort()
  Assert.isTrue(
    FieldMapDataCache.isReady(cache, 60, bundle.marker),
    "the failed stage leaves the previous record ready"
  )
  Assert.equal(cache:read(FieldMapDataCache.markerPath(60)), bundle.marker, "no malformed marker leaked")
end

-- A session rejection is a per-map diagnostic, not session poison: an
-- unknown map fails with its structured identity and the same session keeps
-- compiling known maps afterwards.
function T.field_map_data_session_rejects_unknown_maps_without_poisoning_the_session()
  local romFs = FieldMapDataFixture.build()
  local session = assert(FieldMapDataCompiler.newSession(romFs))
  local missing, err = session:compile("MAP_DOES_NOT_EXIST")
  Assert.isNil(missing)
  err = assert(err)
  Assert.equal(err.code, "MAP_CATALOG_UNKNOWN")
  local bundle = assert(session:compile(60))
  Assert.equal(bundle.mapId, 60, "the session stays usable after a rejection")
  session:close()
end

local function objectEvent(overrides)
  local event = {
    objectEventId = 5,
    spriteId = 348,
    movement = 0,
    type = 0,
    eventFlag = 0,
    scriptId = 0,
    facingDirection = 0,
    param0 = 0,
    param1 = 0,
    param2 = 0,
    xRange = 0,
    yRange = 0,
    x = 0,
    z = 0,
    y = 0,
  }
  for key, value in pairs(overrides or {}) do
    event[key] = value
  end
  return event
end

-- Retail reuses a handful of object-event ids for two unrelated events (six
-- maps in the shipped data, e.g. Olivine's object 5). The runtime keys
-- actors, saves, and script addressing by that id, so the generated record
-- keeps the first declaration and drops the later unscripted duplicate.
function T.deduplicates_reused_object_event_ids_keeping_the_first_declaration()
  local member = Builder.build({
    objectEvents = {
      objectEvent({ spriteId = 348, x = 273, z = 284 }),
      objectEvent({ objectEventId = 6, spriteId = 326 }),
      objectEvent({ spriteId = 328, eventFlag = 94, scriptId = 0xFFFF, x = 252, z = 271 }),
    },
  })
  local romFs = FieldMapDataFixture.build({ zoneEventsMember = member })
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60, function()
    return "hash"
  end, function()
    return "dependency"
  end))
  local objects = bundle.field.events.objects
  Assert.equal(#objects, 2)
  Assert.equal(objects[1].objectEventId, 5)
  Assert.equal(objects[1].spriteId, 348)
  Assert.equal(objects[2].objectEventId, 6)
end

-- A dropped duplicate that carries a script would silently change game
-- behavior (script addressing resolves by id to the kept declaration), so
-- it fails the compile instead of being dropped.
function T.rejects_a_scripted_reuse_of_an_object_event_id()
  local member = Builder.build({
    objectEvents = {
      objectEvent({ spriteId = 348 }),
      objectEvent({ spriteId = 328, eventFlag = 94, scriptId = 9 }),
    },
  })
  local romFs = FieldMapDataFixture.build({ zoneEventsMember = member })
  local bundle, err = FieldMapDataCompiler.compile(romFs, 60, function()
    return "hash"
  end, function()
    return "dependency"
  end)
  Assert.isNil(bundle)
  err = assert(err)
  Assert.equal(err.code, "FIELD_MAP_DUPLICATE_OBJECT_SCRIPT")
  Assert.equal(err.context.mapId, 60)
  Assert.equal(err.context.mapSymbol, "MAP_NEW_BARK")
  Assert.equal(err.context.objectEventId, 5)
end

-- include/constants/std_script.h trainer groups: an object whose raw script id
-- sits in a trainer group addresses that group's shared trainer scripts, so the
-- produced record carries the native trainer identity, the engagement-pair
-- slot, the authored sight, the shared approach scene identity, and the shared
-- talk body as its peer interaction script. The approach sentinel at
-- LAST_TRAINER_INDEX is a scene, never a trainer, and objects outside the
-- groups keep their own script identity.
function T.publishes_native_trainer_subject_and_shared_scripts()
  local member = Builder.build({
    objectEvents = {
      objectEvent({
        objectEventId = 0,
        type = 1,
        scriptId = 3046,
        facingDirection = 1,
        param0 = 3,
        x = 10,
        z = 20,
      }),
      objectEvent({ objectEventId = 1, type = 2, scriptId = 5046, param0 = 5, x = 11, z = 21 }),
      objectEvent({ objectEventId = 2, spriteId = 99, scriptId = 9 }),
      objectEvent({ objectEventId = 3, type = 1, scriptId = 3739, param0 = 1 }),
    },
  })
  local romFs = FieldMapDataFixture.build({ zoneEventsMember = member })
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60, function()
    return "hash"
  end, function()
    return "dependency"
  end))
  local objects = bundle.field.events.objects
  Assert.equal(#objects, 4)

  local lead = objects[1]
  Assert.equal(lead.scriptId, "vanilla.hgss.scr_seq.0953.script_738", "a trainer talks through the shared body")
  Assert.deepEqual(lead.trainer, {
    trainerId = 47,
    partner = "first",
    sightType = 1,
    sightRange = 3,
    approachScript = "vanilla.hgss.scr_seq.0953.script_739",
  })

  local partner = objects[2]
  Assert.equal(partner.trainer.trainerId, 47, "the second group names the same native trainer")
  Assert.equal(partner.trainer.partner, "second", "the second group fills the pair's second slot")
  Assert.equal(partner.trainer.sightType, 2, "an all-direction sight type survives as itself")

  Assert.isNil(objects[3].trainer, "a non-trainer object carries no trainer subject")
  Assert.equal(objects[3].scriptId, 9, "a non-trainer object keeps its own script identity")

  Assert.equal(
    objects[4].scriptId,
    "vanilla.hgss.scr_seq.0953.script_739",
    "the approach sentinel addresses the approach scene"
  )
  Assert.isNil(objects[4].trainer, "the approach sentinel is never a trainer")
end

-- The map's native region rides the field record so the encounter-music policy
-- can pick the source's Johto or Kanto variant.
function T.publishes_the_map_region()
  local romFs = FieldMapDataFixture.build()
  local bundle = assert(FieldMapDataCompiler.compile(romFs, 60, function()
    return "hash"
  end, function()
    return "dependency"
  end))
  Assert.equal(bundle.field.region, "JOHTO")
  Assert.isTrue(FieldMapDataCache.hasRegion(bundle.field.region))
end

-- The header's world-map cell and main-matrix membership ride the field
-- record for the region-map player position, and a retail fly map names
-- the flypoint flag entering it sets (sSpawnPoints isFlyPoint rows only).
function T.publishes_the_world_map_position_and_entry_flypoint()
  local romFs = FieldMapDataFixture.build()
  local function compile(mapId)
    return assert(FieldMapDataCompiler.compile(romFs, mapId, function()
      return "hash"
    end, function()
      return "dependency"
    end)).field
  end
  local newBark = compile(60)
  Assert.deepEqual(newBark.worldMap, { mainMatrix = true, x = 0, y = 0 })
  Assert.equal(newBark.entryFlypoint, 11)
  local house = compile(63)
  Assert.deepEqual(house.worldMap, { mainMatrix = false, x = 21, y = 12 })
  Assert.isNil(house.entryFlypoint, "a map no spawn row flies to sets no flypoint")
  -- The source row order differs from the flypoint names around Cianwood:
  -- the Cianwood row carries flypoint fifteen.
  Assert.equal(compile(75).entryFlypoint, 15)
  -- The Union Cave spawn is a fly landing but not a fly point.
  Assert.isNil(compile(36).entryFlypoint)
  Assert.isTrue(FieldMapDataCache.hasWorldMap(house.worldMap))
  Assert.isTrue(FieldMapDataCache.hasEntryFlypoint(newBark.entryFlypoint))
  Assert.isTrue(FieldMapDataCache.hasEntryFlypoint(nil))
end

return { tests = T }
