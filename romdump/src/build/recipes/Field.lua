-- Field-family source bindings and catalog projection for native operations.

local FieldCellCache = require("libs.assets.src.field.FieldCellCache")
local FieldCameraCache = require("libs.assets.src.field.FieldCameraCache")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldCameras = require("romdump.src.config.FieldCameras")
local FieldWeatherSources = require("romdump.src.config.FieldWeatherSources")
local MapCatalog = require("romdump.src.config.MapSources").catalog
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldWeatherCache = require("libs.assets.src.field.FieldWeatherCache")
local FieldEffects = require("romdump.src.config.FieldEffects")
local FieldActors = require("romdump.src.config.FieldActors")
local FieldEmoteAssetCache = require("libs.assets.src.field.FieldEmoteAssetCache")
local FieldMessages = require("romdump.src.config.FieldMessages")
local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
local FollowerInteractionCache = require("libs.assets.src.field.FollowerInteractionCache")
local FieldEntryAssetCache = require("libs.assets.src.field.FieldEntryAssetCache")
local FieldMoveCutInBannerAssetCache = require("libs.assets.src.field.FieldMoveCutInBannerAssetCache")
local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local AudioCacheValidator = require("libs.assets.src.audio.AudioCacheValidator")
local AudioBank = require("libs.assets.src.audio.AudioBank")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local AudioCache = require("libs.assets.src.audio.AudioCache")
local AudioSources = require("romdump.src.config.AudioSources")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
local charmap = require("romdump.src.catalog.hgss.charmap")
local MapSources = require("romdump.src.config.MapSources")
local FieldMoveSources = require("romdump.src.config.FieldMoveSources")
local fieldAudio = require("romdump.src.catalog.hgss.field_audio")
local ApricornSources = require("romdump.src.config.ApricornSources")
local StdScriptCatalog = require("romdump.src.catalog.hgss.std_script_catalog")
local MonSources = require("romdump.src.config.MonSources")
local FieldObjectMovement = require("libs.assets.src.field.FieldObjectMovement")
local StarterLab = require("romdump.src.catalog.hgss.starter_lab")

local Field = {}

local FieldEffectsRecipe = require("romdump.src.build.recipes.field.FieldEffects")
Field.buildFieldEffectsFinalize = FieldEffectsRecipe.buildFieldEffectsFinalize
Field.fieldEffectsLeafNames = FieldEffectsRecipe.fieldEffectsLeafNames

local FieldUi = require("romdump.src.build.recipes.field.FieldUi")
Field.buildFieldUiFinalize = FieldUi.buildFieldUiFinalize

local FieldFont = require("romdump.src.build.recipes.field.FieldFont")
Field.buildFieldFontFinalize = FieldFont.buildFieldFontFinalize

local CutInBanner = require("romdump.src.build.recipes.field.CutInBanner")
Field.buildFieldMoveCutInBannerFinalize = CutInBanner.buildFieldMoveCutInBannerFinalize

local FieldEntry = require("romdump.src.build.recipes.field.FieldEntry")
Field.buildFieldEntryFinalize = FieldEntry.buildFieldEntryFinalize

local Spawns = require("romdump.src.build.recipes.field.Spawns")
Field.buildSpawnsFinalize = Spawns.buildSpawnsFinalize

local FollowerInteractions = require("romdump.src.build.recipes.field.FollowerInteractions")
Field.buildFollowerInteractionsFinalize = FollowerInteractions.buildFollowerInteractionsFinalize

local Actors = require("romdump.src.build.recipes.field.Actors")
Field.buildActorsFinalize = Actors.buildActorsFinalize

-- The single HGSS fog preset table, indexed by weather id + 1 for the
-- native map/map-data parameters and by weather id for the published
-- weather catalog. Colors are packed RGB555.
local function rgb555(r, g, b)
  return r + g * 32 + b * 1024
end

local function fogPreset(enabled, slope, offset, color, alpha, flashTable)
  return {
    enabled = enabled,
    slope = slope,
    offset = offset,
    color = color,
    alpha = alpha,
    flashTable = flashTable == true,
  }
end

local FOG_PRESETS = {
  fogPreset(false, 0, 0, 0, 0),
  fogPreset(true, 3, 0x726f, rgb555(26, 26, 26), 31),
  fogPreset(true, 3, 0x726f, rgb555(26, 26, 26), 31),
  fogPreset(true, 3, 0x726f, rgb555(26, 26, 26), 31),
  fogPreset(true, 3, 0x726f, rgb555(24, 24, 24), 31),
  fogPreset(true, 3, 0x726f, rgb555(24, 24, 24), 31),
  fogPreset(true, 3, 0x726f, rgb555(24, 24, 24), 31),
  fogPreset(false, 0, 0, 0, 0),
  fogPreset(true, 3, 0x716f, rgb555(26, 26, 26), 31),
  fogPreset(true, 6, 0x7555, rgb555(31, 31, 31), 31),
  fogPreset(true, 6, 0x7555, rgb555(31, 31, 31), 31),
  fogPreset(true, 10, 0, 0, 0, true),
  fogPreset(true, 10, 0, 0, 0, true),
  fogPreset(true, 1, 0x4b6f, rgb555(1, 1, 1), 31),
}

local function fogCatalogPreset(preset)
  local density = {}
  for index = 1, 32 do
    density[index] = preset.flashTable and 255 or (index - 1) * 4
  end
  return {
    enabled = preset.enabled,
    slope = preset.slope,
    offset = preset.offset,
    color = preset.color,
    alpha = preset.alpha,
    table = density,
  }
end

-- Builds the field-weather emit.bundle finalize payload: the catalog
-- (fog presets plus ordered effective-weather rules), its provenance,
-- and the completion marker. The catalog is pure recipe data, so the
-- bundle has no leaves; `romSha1` is the verified source identity from
-- the frozen profile.
---@param _ table<string, unknown> leaf results (unused: the bundle has no leaves)
---@param romSha1 string verified source identity from the frozen profile
---@return table<string, unknown> finalize payload with catalog/provenance/marker records
local function buildFieldWeatherFinalize(_, romSha1)
  local Hashing = require("romdump.src.build.Hashing")
  local presets = {}
  for index, preset in ipairs(FOG_PRESETS) do
    presets[index - 1] = fogCatalogPreset(preset)
  end
  local dates = {}
  for _, date in ipairs(FieldWeatherSources.diamondDustDates) do
    dates[#dates + 1] = { month = date.month, day = date.day }
  end
  local catalog = {
    schema = FieldWeatherCache.SCHEMA,
    presets = presets,
    rules = {
      {
        kind = "calendar_map_override",
        mapId = MapCatalog.idForSymbol(FieldWeatherSources.mtSilverSummitMapSymbol)
          or FieldWeatherSources.mtSilverSummitMapId,
        weatherId = 8,
        requireNoPenalty = true,
        dates = dates,
      },
      {
        kind = "map_var_equals",
        mapId = MapCatalog.idForSymbol(FieldWeatherSources.lakeOfRageMapSymbol) or FieldWeatherSources.lakeOfRageMapId,
        varId = 0x4037,
        value = 0xf229,
        weatherId = 0,
      },
      {
        kind = "weather_flag_override",
        fromWeatherId = 9,
        flagId = FieldScriptSymbols.flagsByName[FieldWeatherSources.defogFlagName] or FieldWeatherSources.defogFlagId,
        weatherId = 0,
      },
      {
        kind = "weather_flag_override",
        fromWeatherId = 11,
        flagId = FieldScriptSymbols.flagsByName[FieldWeatherSources.flashFlagName] or FieldWeatherSources.flashFlagId,
        weatherId = 12,
      },
    },
  }
  local valid, reason = FieldWeatherCache.validateCatalog(catalog)
  assert(valid, "field-weather catalog is invalid: " .. tostring(reason))
  local depHash = Hashing.hashLua(catalog)
  local provenance = {
    schema = "g4-field-weather-provenance-v1",
    dependencies = {
      { name = "HgssFieldFog", sha1 = Hashing.sha1hex("HgssFieldFog-v1") },
      { name = "catalog", sha1 = depHash },
    },
  }
  local marker = FieldWeatherCache.marker(romSha1, depHash)
  return {
    records = {
      { role = "catalog", kind = "lua", value = catalog },
      { role = "provenance", kind = "lua", value = provenance },
      { role = "marker", kind = "bytes", value = marker },
    },
    references = {},
  }
end

Field.buildFieldWeatherFinalize = buildFieldWeatherFinalize

local function keyBinding(path, key, suffix)
  local ending = key .. suffix
  assert(path:sub(-#ending) == ending, "MapAssetCache output path has an unexpected key suffix")
  return { kind = "key", directory = path:sub(1, #path - #ending), suffix = suffix }
end

local function effectKeyBinding(path, key, suffix)
  local ending = key .. suffix
  assert(path:sub(-#ending) == ending, "FieldEffectAssetCache output path has an unexpected key suffix")
  return { kind = "key", directory = path:sub(1, #path - #ending), suffix = suffix }
end

-- The source-plan map record shape shared by building-model leaves.
function Field.mapRecord(map)
  return {
    id = map.id,
    symbol = map.symbol,
    mapCode = map.mapCode,
    matrixMemberId = map.matrixMemberId,
    areaDataMemberId = map.areaDataMemberId,
    mapSection = map.mapSection,
    mapSectionNativeId = map.mapSectionNativeId,
    followMode = map.followMode,
    momCallIntroParam = map.momCallIntroParam,
    outgoingCalls = map.outgoingCalls,
    incomingCalls = map.incomingCalls,
  }
end

function Field.families(version, catalog)
  local mapCatalog = {}
  local map_record = Field.mapRecord
  for _, map in ipairs(catalog) do
    mapCatalog[#mapCatalog + 1] = map_record(map)
  end
  local function full_map_record(map)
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
  local fullMapCatalog = {}
  for _, map in ipairs(catalog) do
    fullMapCatalog[#fullMapCatalog + 1] = full_map_record(map)
  end
  local mechanismMaps, mechanismMapSymbols = {}, {}
  for _, prop in ipairs(FieldEffects.mechanismPropModels) do
    if not mechanismMapSymbols[prop.mapSymbol] then
      mechanismMapSymbols[prop.mapSymbol] = true
      mechanismMaps[#mechanismMaps + 1] = map_record(MapCatalog.require(prop.mapSymbol))
    end
  end
  for _, mapSymbol in ipairs({
    FieldEffects.hallOfFame.mapSymbol,
    FieldEffects.effects.pokemon_center_heal.mapSymbol,
  }) do
    if not mechanismMapSymbols[mapSymbol] then
      mechanismMapSymbols[mapSymbol] = true
      mechanismMaps[#mechanismMaps + 1] = map_record(MapCatalog.require(mapSymbol))
    end
  end

  local sources = {}
  local source_aliases = {
    mapMatrices = "map_matrices",
    areaData = "area_data",
    areaBuildConfig = "area_build_config",
    landData = "land_data",
    mapTextures = "map_textures",
    buildingTextures = "building_textures",
    interiorBuildModels = "interior_build_models",
    interiorBuildAnimList = "interior_build_anim_list",
    exteriorBuildModels = "exterior_build_models",
    exteriorBuildAnimList = "exterior_build_anim_list",
    buildAnim = "build_anim",
    fieldTextureAnimations = "field_texture_animations",
    fieldAreaTextureSrt = "field_area_texture_srt",
  }
  for name, alias in pairs(source_aliases) do
    sources[name] = { kind = "rom_file", path = HgssArchives.resolve(alias, version.id).path }
  end
  local model_key = "field-cell-output-key"
  local model_bank_key = "field-cell-bank-key"
  local texture_bank_key = "field-cell-texture-key"
  local camera = assert(FieldCameras[version.id], "FieldCameras requires the selected version")
  local camera_pointer_offsets = {}
  for index, offset in ipairs(camera.pointerFileOffsets) do
    camera_pointer_offsets[index] = offset
  end

  local function archive_source(alias)
    return { kind = "rom_file", path = HgssArchives.resolve(alias, version.id).path }
  end
  local effect_hash_key = string.rep("0", 40)

  local glyphs, controlNames = {}, {}
  local allMapRecords = {}
  for record in MapCatalog.all() do
    allMapRecords[#allMapRecords + 1] = record
  end
  local messageBankIds =
    FieldMessages.requiredBankIds(allMapRecords, require("romdump.src.catalog.hgss.script_members").banks)
  local fontArchiveInfo = HgssArchives.resolve("font", version.id)
  for id, value in pairs(charmap.glyphs) do
    glyphs[#glyphs + 1] = { id = id, value = value }
  end
  for id, value in pairs(charmap.controlNames) do
    assert(
      FieldMessageText.controlNames[id] == value,
      "message charmap control name disagrees with the published text registry"
    )
    controlNames[#controlNames + 1] = { id = id, value = value }
  end
  table.sort(glyphs, function(left, right)
    return left.id < right.id
  end)
  table.sort(controlNames, function(left, right)
    return left.id < right.id
  end)

  local signpostWayfindingRows = {}
  for _, sourceType in ipairs(FieldUiAssets.signposts.sourceTypes) do
    local spec = FieldUiAssets.signposts.wayfinding[sourceType]
    if spec then
      for _, map in ipairs(spec.maps) do
        signpostWayfindingRows[#signpostWayfindingRows + 1] = {
          sourceType = sourceType,
          memberId = spec.memberBase + map,
        }
      end
    end
  end
  local dialogueFrameRows = {}
  for frame = 0, FieldUiAssets.dialogueFrames.frameCount - 1 do
    dialogueFrameRows[#dialogueFrameRows + 1] = {
      characterMember = FieldUiAssets.dialogueFrames.firstFrameMember + frame,
      paletteMember = FieldUiAssets.dialogueFrames.firstPaletteMember + frame,
      columns = FieldUiAssetCache.GEOMETRY.FRAME_TILES,
    }
  end
  dialogueFrameRows[#dialogueFrameRows + 1] = {
    characterMember = FieldUiAssets.dialogueFrames.standardFrameMember,
    paletteMember = FieldUiAssets.dialogueFrames.standardPaletteMember,
    columns = 9,
  }
  local dialogueCursorRows = {}
  for frame = 0, FieldUiAssets.dialogueFrames.frameCount - 1 do
    dialogueCursorRows[#dialogueCursorRows + 1] = {
      characterMember = FieldUiAssets.dialogueFrames.firstFrameMember + frame,
      paletteMember = FieldUiAssets.dialogueFrames.firstPaletteMember + frame,
    }
  end

  local mapDataCatalog = {}
  for record in MapCatalog.all() do
    mapDataCatalog[#mapDataCatalog + 1] = {
      id = record.id,
      symbol = record.symbol,
      mapCode = record.mapCode,
      wildEncounterMemberId = record.wildEncounterMemberId,
      areaDataMemberId = record.areaDataMemberId,
      moveModelBank = record.moveModelBank,
      worldMapX = record.worldMapX,
      worldMapY = record.worldMapY,
      matrixMemberId = record.matrixMemberId,
      scriptsMemberId = record.scriptsMemberId,
      scriptHeaderMemberId = record.scriptHeaderMemberId,
      messageMemberId = record.messageMemberId,
      dayMusic = record.dayMusic,
      nightMusic = record.nightMusic,
      eventMemberId = record.eventMemberId,
      mapSection = record.mapSection,
      mapSectionNativeId = record.mapSectionNativeId,
      areaIcon = record.areaIcon,
      momCallIntroParam = record.momCallIntroParam,
      region = record.region,
      weather = record.weather,
      mapType = record.mapType,
      cameraType = record.cameraType,
      followMode = record.followMode,
      battleBackground = record.battleBackground,
      bikeAllowed = record.bikeAllowed,
      runningAllowedUnused = record.runningAllowedUnused,
      escapeRopeAllowed = record.escapeRopeAllowed,
      flyAllowed = record.flyAllowed,
      outgoingCalls = record.outgoingCalls,
      incomingCalls = record.incomingCalls,
      radioSignal = record.radioSignal,
    }
  end
  local mapDataTrainerRanges = {}
  for _, range in ipairs(MapSources.TRAINER_RANGES) do
    mapDataTrainerRanges[#mapDataTrainerRanges + 1] = { rangeStart = range.rangeStart, partner = range.partner }
  end
  local mapDataSightTypes = {}
  do
    local ids = {}
    for id in pairs(MapSources.TRAINER_SIGHT_TYPES) do
      ids[#ids + 1] = id
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
      mapDataSightTypes[#mapDataSightTypes + 1] = { id = id, value = MapSources.TRAINER_SIGHT_TYPES[id] }
    end
  end
  local mapDataTransitionEnvironments = {}
  do
    local types = {}
    for mapType in pairs(MapSources.TRANSITION_ENVIRONMENT_BY_MAP_TYPE) do
      types[#types + 1] = mapType
    end
    table.sort(types)
    for _, mapType in ipairs(types) do
      mapDataTransitionEnvironments[#mapDataTransitionEnvironments + 1] = {
        mapType = mapType,
        environment = MapSources.TRANSITION_ENVIRONMENT_BY_MAP_TYPE[mapType],
      }
    end
  end
  local mapDataBattleBackgrounds = {}
  do
    local backgrounds = {}
    for background in pairs(MapSources.BATTLE_BACKGROUNDS) do
      backgrounds[#backgrounds + 1] = background
    end
    table.sort(backgrounds)
    mapDataBattleBackgrounds = backgrounds
  end
  local mapDataUnionColosseum = {}
  do
    local symbols = {}
    for symbol in pairs(FieldMoveSources.UNION_COLOSSEUM_SYMBOLS) do
      symbols[#symbols + 1] = symbol
    end
    table.sort(symbols)
    mapDataUnionColosseum = symbols
  end
  local mapDataEntryFlypoints = {}
  do
    local symbols = {}
    for symbol in pairs(FieldMoveSources.ENTRY_FLYPOINTS) do
      symbols[#symbols + 1] = symbol
    end
    table.sort(symbols)
    for _, symbol in ipairs(symbols) do
      mapDataEntryFlypoints[#mapDataEntryFlypoints + 1] =
        { symbol = symbol, index = FieldMoveSources.ENTRY_FLYPOINTS[symbol] }
    end
  end
  local mapDataObstacleKinds = {}
  do
    local spriteIds = {}
    for spriteId in pairs(FieldMoveSources.SPRITE_OBSTACLE_KINDS) do
      spriteIds[#spriteIds + 1] = spriteId
    end
    table.sort(spriteIds)
    for _, spriteId in ipairs(spriteIds) do
      mapDataObstacleKinds[#mapDataObstacleKinds + 1] = {
        spriteId = spriteId,
        kind = FieldMoveSources.SPRITE_OBSTACLE_KINDS[spriteId],
      }
    end
  end
  local mapDataApricornTreeByIndex = {}
  for index = 0, 30 do
    local key = ApricornSources.treeByIndex[index]
    assert(type(key) == "string", "apricorn tree index is configured: " .. index)
    mapDataApricornTreeByIndex[#mapDataApricornTreeByIndex + 1] = { index = index, key = key }
  end
  local mapDataApricornSpriteByKey = {}
  do
    local keys = {}
    for key in pairs(ApricornSources.treeSpriteIdByKey) do
      keys[#keys + 1] = key
    end
    table.sort(keys)
    for _, key in ipairs(keys) do
      mapDataApricornSpriteByKey[#mapDataApricornSpriteByKey + 1] = {
        key = key,
        spriteId = ApricornSources.treeSpriteIdByKey[key],
      }
    end
  end
  local mapDataMovementTypes = {}
  for _, row in ipairs(MapSources.objectMovementTypes) do
    assert(FieldObjectMovement.isType(row.value), "movement name stays valid: " .. row.value)
    mapDataMovementTypes[row.id + 1] = row.value
  end
  local stdScriptCatalog = StdScriptCatalog
  local mapDataStdScriptNames = {}
  do
    local ids = {}
    for id in pairs(stdScriptCatalog.namesById) do
      ids[#ids + 1] = id
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
      mapDataStdScriptNames[#mapDataStdScriptNames + 1] = { id = id, value = stdScriptCatalog.namesById[id] }
    end
  end
  local mapDataStdScriptGroups = {}
  for _, group in ipairs(stdScriptCatalog.groups) do
    mapDataStdScriptGroups[#mapDataStdScriptGroups + 1] = { threshold = group.threshold, member = group.member }
  end
  local mapDataSpeciesKeys = {}
  do
    local ids = {}
    for nativeId in pairs(MonSources.speciesKeys) do
      if type(nativeId) == "number" then
        ids[#ids + 1] = nativeId
      end
    end
    table.sort(ids)
    for _, nativeId in ipairs(ids) do
      mapDataSpeciesKeys[#mapDataSpeciesKeys + 1] = { id = nativeId, key = MonSources.speciesKeys[nativeId] }
    end
  end
  local mapDataFlagOverrides = {}
  for _, rule in ipairs(fieldAudio.flagMusicOverrides) do
    mapDataFlagOverrides[#mapDataFlagOverrides + 1] = { map = rule.map, flagId = rule.flagId, sequence = rule.sequence }
  end
  local mapDataTraversalOverrides = {}
  for _, rule in ipairs(fieldAudio.traversalOverrides) do
    local entry = { traversal = rule.traversal, sequence = rule.sequence }
    if rule.unlessFlagId ~= nil then
      entry.unlessFlagId = rule.unlessFlagId
    end
    mapDataTraversalOverrides[#mapDataTraversalOverrides + 1] = entry
  end
  local mapDataSoundplates = {}
  for soundId, ref in ipairs(fieldAudio.soundplates) do
    local entry = {
      soundId = soundId - 1,
      sequence = ref.sequence,
      useFieldMusicBank = ref.useFieldMusicBank,
      ambientLevels = { ref.ambientLevels[1], ref.ambientLevels[2], ref.ambientLevels[3] },
    }
    if ref.disableWhen ~= nil then
      local rule = { flagId = ref.disableWhen.flagId }
      if ref.disableWhen.map ~= nil then
        rule.map = ref.disableWhen.map
      end
      entry.disableWhen = rule
    end
    mapDataSoundplates[#mapDataSoundplates + 1] = entry
  end
  local mapDataRockSmashTables = {}
  for tableType = 0, 2 do
    local items = {}
    for _, key in ipairs(FieldMoveSources.ROCK_SMASH_ITEM_TABLES[tableType][version.id]) do
      items[#items + 1] = key
    end
    mapDataRockSmashTables[#mapDataRockSmashTables + 1] = { tableType = tableType, items = items }
  end

  local fieldEntryRecipe = FieldEntry.families(version, { sources = sources })

  local cutInBannerRecipe = CutInBanner.families(version, { sources = sources })

  local fieldUiRecipe = FieldUi.families(version, {
    sources = sources,
    glyphs = glyphs,
    controlNames = controlNames,
    dialogueFrameRows = dialogueFrameRows,
    dialogueCursorRows = dialogueCursorRows,
  })

  local fieldFontRecipe =
    FieldFont.families(version, { sources = sources, glyphs = glyphs, fontArchiveInfo = fontArchiveInfo })

  local fieldEffectsRecipe = FieldEffectsRecipe.families(
    version,
    { sources = sources, mechanismMaps = mechanismMaps, effect_hash_key = effect_hash_key }
  )

  local spawnsRecipe = Spawns.families(version)

  local followerSectionIds = {}
  do
    local seen = {}
    for map in MapCatalog.all() do
      if not seen[map.mapSectionNativeId] then
        seen[map.mapSectionNativeId] = true
        followerSectionIds[#followerSectionIds + 1] = map.mapSectionNativeId
      end
    end
    table.sort(followerSectionIds)
  end
  local followerInteractionsRecipe = FollowerInteractions.families(
    version,
    { glyphs = glyphs, controlNames = controlNames, sectionIds = followerSectionIds }
  )

  local actorEventMemberIds = {}
  do
    local seen = {}
    for map in MapCatalog.all() do
      if not seen[map.eventMemberId] then
        seen[map.eventMemberId] = true
        actorEventMemberIds[#actorEventMemberIds + 1] = map.eventMemberId
      end
    end
    table.sort(actorEventMemberIds)
  end
  local actorsRecipe = Actors.families(version, { mapEventMemberIds = actorEventMemberIds })

  -- Starter-lab runtime-prop selection shared by the map and field-cell
  -- profiles: the native owners fire it only for the catalogued map symbol.
  local function terminalModelsParam()
    local models = {}
    for _, selector in ipairs(require("romdump.src.config.PcSources").terminal.buildModels) do
      models[#models + 1] = { archiveAlias = selector.archiveAlias, memberId = selector.memberId }
    end
    table.sort(models, function(left, right)
      return left.memberId < right.memberId
    end)
    return models
  end

  local function starterLabParam()
    local positions = {}
    for _, position in ipairs(StarterLab.positions) do
      positions[#positions + 1] = { x = position.x, y = position.y, z = position.z }
    end
    return { symbol = StarterLab.mapSymbol, modelMemberId = StarterLab.modelMemberId, positions = positions }
  end

  local families = {
    {
      name = "map",
      operation = "hgss.map",
      sources = {
        areaData = { kind = "rom_file", path = HgssArchives.resolve("area_data", version.id).path },
        lightProfile = { kind = "rom_file", path = "data/area01light.txt" },
      },
      parameters = { mapCatalog = fullMapCatalog, starterLab = starterLabParam(), fogPresets = FOG_PRESETS },
      outputs = {
        mapDirectory = { kind = "id", directory = "data/generated/maps/", suffix = "", minDigits = 4 },
      },
      size = "jumbo",
    },
    {
      name = "field-cell-index",
      operation = "hgss.field_cell_index",
      sources = {
        mapMatrices = { kind = "rom_file", path = HgssArchives.resolve("map_matrices", version.id).path },
      },
      parameters = { mapCatalog = mapCatalog },
      outputs = { index = { kind = "file", path = FieldCellCache.indexPath() } },
      size = "heavy",
    },
    {
      name = "world-catalog",
      operation = "hgss.world_catalog",
      sources = {
        mapMatrices = { kind = "rom_file", path = HgssArchives.resolve("map_matrices", version.id).path },
      },
      parameters = { mapCatalog = mapCatalog },
      outputs = { world = { kind = "file", path = MapAssetCache.worldPath() } },
      size = "heavy",
    },
    {
      name = "field-cell",
      operation = "hgss.field_cell",
      sources = sources,
      parameters = {
        mapCatalog = fullMapCatalog,
        starterLab = starterLabParam(),
        terminalModels = terminalModelsParam(),
        -- Cianwood Gym (src/field/gymmick/cianwood.c): the waterfall
        -- records of interior model 174 rebind onto model 173 with
        -- per-record `cianwood.water.<n>.` ids, and model 175's first
        -- clip takes the `cianwood.winch.0.` id.
        extraClipBindings = {
          {
            targetMemberId = 173,
            sourceMemberId = 174,
            idPrefix = "cianwood.water.",
            perRecordIndex = true,
            interiorOnly = true,
          },
          {
            targetMemberId = 175,
            idPrefix = "cianwood.winch.0.",
            firstClipOnly = true,
            interiorOnly = true,
          },
        },
      },
      outputs = {
        cell = { kind = "id", directory = FieldCellCache.dir(), suffix = "/cell.lua", minDigits = 0 },
        collision = {
          kind = "id",
          directory = FieldCellCache.dir(),
          suffix = "/collision.g4collision",
          minDigits = 0,
        },
        terrain = { kind = "id", directory = FieldCellCache.dir(), suffix = "/terrain.lua", minDigits = 0 },
        dependencies = {
          kind = "id",
          directory = FieldCellCache.dir(),
          suffix = "/dependencies.lua",
          minDigits = 0,
        },
        marker = { kind = "id", directory = FieldCellCache.dir(), suffix = "/complete", minDigits = 0 },
        modelBank = keyBinding(MapAssetCache.modelBankPath(model_bank_key), model_bank_key, ".g4gx"),
        textureBank = keyBinding(MapAssetCache.textureBankPath(texture_bank_key), texture_bank_key, ".g4tx"),
        model = keyBinding(MapAssetCache.modelPath(model_key), model_key, ".lua"),
      },
      size = "jumbo",
    },
    {
      name = "field-camera",
      operation = "hgss.field_camera",
      sources = {
        overlay = { kind = "overlay", cpu = camera.cpu, overlayId = camera.overlayId },
      },
      parameters = {
        pointerFileOffsets = camera_pointer_offsets,
        recordCount = camera.recordCount,
        recordSize = camera.recordSize,
        expectedTableRamAddress = camera.expectedTableRamAddress,
      },
      outputs = {
        profiles = { kind = "file", path = FieldCameraCache.profilesPath() },
        provenance = { kind = "file", path = FieldCameraCache.provenancePath() },
        marker = { kind = "file", path = FieldCameraCache.markerPath() },
      },
      size = "heavy",
    },
    {
      name = "field-weather",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        catalog = { kind = "file", path = FieldWeatherCache.catalogPath() },
        provenance = { kind = "file", path = FieldWeatherCache.provenancePath() },
        marker = { kind = "file", path = FieldWeatherCache.markerPath() },
      },
      size = "normal",
    },
    {
      name = "field-emotes",
      operation = "hgss.field_emotes",
      sources = {
        fieldStaticModels = {
          kind = "rom_file",
          path = FieldActors.staticModels.archive.path,
        },
      },
      parameters = { exclamationMemberId = FieldActors.emotes.exclamationMemberId },
      outputs = {
        model = { kind = "file", path = FieldEmoteAssetCache.exclamationDescriptorPath() },
        marker = { kind = "file", path = FieldEmoteAssetCache.markerPath() },
        geometry = effectKeyBinding(
          FieldEmoteAssetCache.geometryPath("field-emote-output-key"),
          "field-emote-output-key",
          ".g4gx"
        ),
        textures = effectKeyBinding(
          FieldEmoteAssetCache.texturePath("field-emote-output-key"),
          "field-emote-output-key",
          ".g4tx"
        ),
      },
      size = "normal",
    },
    {
      name = "message-bank",
      operation = "hgss.message_bank",
      sources = {
        archive = { kind = "rom_file", path = HgssArchives.resolve("messages", version.id).path },
      },
      parameters = {
        charmapVersion = FieldMessages.charmapVersion,
        charmap = { schema = charmap.schema, glyphs = glyphs, controlNames = controlNames },
      },
      outputs = {
        bank = {
          kind = "id",
          directory = FieldMessageCache.dir() .. "/banks/",
          suffix = ".g4msg",
          minDigits = 4,
        },
      },
      size = "normal",
    },
    {
      name = "message-summary",
      operation = "emit.lua_data",
      sources = {},
      parameters = {
        value = {
          schema = FieldMessageCache.INDEX_SCHEMA,
          version = version.id,
          bankIds = messageBankIds,
        },
      },
      outputs = { file = { kind = "file", path = FieldMessageCache.indexPath() } },
      size = "normal",
    },
    {
      name = "audio-bank",
      operation = "hgss.audio_bank",
      sources = {
        sound = { kind = "rom_file", path = AudioSources.sdatPath },
      },
      parameters = {},
      outputs = {
        bank = {
          kind = "id",
          directory = AudioCache.dir() .. "/banks/",
          suffix = ".lua",
          minDigits = 4,
        },
        sequences = {
          kind = "id",
          directory = AudioCache.dir() .. "/sequences/",
          suffix = ".lua",
          minDigits = 4,
        },
        samples = {
          kind = "key",
          directory = AudioCache.dir() .. "/samples/",
          suffix = ".pcm16le",
        },
        sampleMetadata = {
          kind = "key",
          directory = AudioCache.dir() .. "/sample-metadata/",
          suffix = ".lua",
        },
      },
      size = "normal",
    },
    {
      name = "audio-catalog",
      operation = "hgss.audio_catalog",
      sources = { sound = { kind = "rom_file", path = AudioSources.sdatPath } },
      parameters = {},
      outputs = { file = { kind = "file", path = AudioCache.indexPath() } },
      size = "normal",
    },
    {
      name = "audio-summary",
      operation = "hgss.audio_summary",
      sources = {},
      parameters = {},
      outputs = {},
      size = "normal",
    },
    {
      name = "field-ui-start-menu-main",
      operation = "nitro.g2d.screen",
      sources = {
        character = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.startMenu.alias, version.id).path,
          memberId = FieldUiAssets.startMenu.backgroundCharMember,
          lz10 = "auto",
        },
        palette = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.startMenu.alias, version.id).path,
          memberId = FieldUiAssets.startMenu.backgroundPaletteMember,
          lz10 = "auto",
        },
        screen = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.startMenu.alias, version.id).path,
          memberId = FieldUiAssets.startMenu.backgroundScreenMember,
          lz10 = "auto",
        },
      },
      parameters = { transparentZero = true, backdrop = false },
      outputs = {
        image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/start-menu.g4im" },
      },
      size = "normal",
    },
    {
      name = "field-ui-start-menu-sub",
      operation = "nitro.g2d.screen",
      sources = {
        character = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.startMenu.alias, version.id).path,
          memberId = FieldUiAssets.startMenu.subBackgroundCharMember,
          lz10 = "auto",
        },
        palette = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.startMenu.alias, version.id).path,
          memberId = FieldUiAssets.startMenu.subBackgroundPaletteMember,
          lz10 = "auto",
        },
        screen = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.startMenu.alias, version.id).path,
          memberId = FieldUiAssets.startMenu.subBackgroundScreenMember,
          lz10 = "auto",
        },
      },
      parameters = { transparentZero = true, backdrop = false },
      outputs = {
        image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/start-menu-chrome-sub.g4im" },
      },
      size = "normal",
    },
    {
      name = "field-ui-yes-no-yes-normal",
      operation = "nitro.g2d.screen",
      sources = {
        character = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.yesNoPrompt.alias, version.id).path,
          memberId = FieldUiAssets.yesNoPrompt.charMember,
          lz10 = "auto",
        },
        palette = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.yesNoPrompt.alias, version.id).path,
          memberId = FieldUiAssets.yesNoPrompt.paletteMember,
          lz10 = "auto",
        },
        screen = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.yesNoPrompt.alias, version.id).path,
          memberId = FieldUiAssets.yesNoPrompt.yesNormalScreen,
          lz10 = "auto",
        },
      },
      parameters = { transparentZero = true, backdrop = false, paletteBank = 0 },
      outputs = {
        image = {
          kind = "file",
          path = FieldUiAssetCache.assetDir() .. "/yes-no-prompt-yes-normal.g4im",
        },
      },
      size = "normal",
    },
    {
      name = "field-ui-yes-no-yes-selected",
      operation = "nitro.g2d.screen",
      sources = {
        character = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.yesNoPrompt.alias, version.id).path,
          memberId = FieldUiAssets.yesNoPrompt.charMember,
          lz10 = "auto",
        },
        palette = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.yesNoPrompt.alias, version.id).path,
          memberId = FieldUiAssets.yesNoPrompt.paletteMember,
          lz10 = "auto",
        },
        screen = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.yesNoPrompt.alias, version.id).path,
          memberId = FieldUiAssets.yesNoPrompt.yesSelectedScreen,
          lz10 = "auto",
        },
      },
      parameters = { transparentZero = true, backdrop = false, paletteBank = 0 },
      outputs = {
        image = {
          kind = "file",
          path = FieldUiAssetCache.assetDir() .. "/yes-no-prompt-yes-selected.g4im",
        },
      },
      size = "normal",
    },
    {
      name = "field-ui-yes-no-no-normal",
      operation = "nitro.g2d.screen",
      sources = {
        character = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.yesNoPrompt.alias, version.id).path,
          memberId = FieldUiAssets.yesNoPrompt.charMember,
          lz10 = "auto",
        },
        palette = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.yesNoPrompt.alias, version.id).path,
          memberId = FieldUiAssets.yesNoPrompt.paletteMember,
          lz10 = "auto",
        },
        screen = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.yesNoPrompt.alias, version.id).path,
          memberId = FieldUiAssets.yesNoPrompt.noNormalScreen,
          lz10 = "auto",
        },
      },
      parameters = { transparentZero = true, backdrop = false, paletteBank = 1 },
      outputs = {
        image = {
          kind = "file",
          path = FieldUiAssetCache.assetDir() .. "/yes-no-prompt-no-normal.g4im",
        },
      },
      size = "normal",
    },
    {
      name = "field-ui-yes-no-no-selected",
      operation = "nitro.g2d.screen",
      sources = {
        character = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.yesNoPrompt.alias, version.id).path,
          memberId = FieldUiAssets.yesNoPrompt.charMember,
          lz10 = "auto",
        },
        palette = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.yesNoPrompt.alias, version.id).path,
          memberId = FieldUiAssets.yesNoPrompt.paletteMember,
          lz10 = "auto",
        },
        screen = {
          kind = "narc_member",
          path = HgssArchives.resolve(FieldUiAssets.yesNoPrompt.alias, version.id).path,
          memberId = FieldUiAssets.yesNoPrompt.noSelectedScreen,
          lz10 = "auto",
        },
      },
      parameters = { transparentZero = true, backdrop = false, paletteBank = 1 },
      outputs = {
        image = {
          kind = "file",
          path = FieldUiAssetCache.assetDir() .. "/yes-no-prompt-no-selected.g4im",
        },
      },
      size = "normal",
    },
    {
      name = "map-data",
      operation = "hgss.map_data",
      sources = {
        zoneEvents = archive_source("zone_events"),
        scriptHeaders = archive_source("field_script_headers"),
        mapMatrices = archive_source("map_matrices"),
        landData = archive_source("land_data"),
        areaData = archive_source("area_data"),
        rockSmash = archive_source("rock_smash_items"),
        headbutt = archive_source("headbutt_encounters"),
      },
      parameters = {
        mapCatalog = mapDataCatalog,
        fogPresets = FOG_PRESETS,
        archives = (function()
          local identities = {}
          for _, alias in ipairs({
            "zone_events",
            "field_script_headers",
            "map_matrices",
            "land_data",
            "area_data",
            "rock_smash_items",
            "headbutt_encounters",
          }) do
            local info = HgssArchives.resolve(alias, version.id)
            identities[#identities + 1] = { symbol = info.symbol, alias = info.alias, narcId = info.narcId }
          end
          return identities
        end)(),
        trainerRanges = mapDataTrainerRanges,
        trainerSightTypes = mapDataSightTypes,
        transitionEnvironments = mapDataTransitionEnvironments,
        battleBackgrounds = mapDataBattleBackgrounds,
        fieldMovePolicy = {
          alphFlashRoom = FieldMoveSources.ALPH_FLASH_ROOM_SYMBOL,
          alphEscapeRopeRoom = FieldMoveSources.ALPH_ESCAPE_ROPE_ROOM_SYMBOL,
          icePathB2F = FieldMoveSources.ICE_PATH_B2F_SYMBOL,
          unionColosseum = mapDataUnionColosseum,
          entryFlypoints = mapDataEntryFlypoints,
        },
        obstacleKinds = mapDataObstacleKinds,
        apricorn = {
          treeByIndex = mapDataApricornTreeByIndex,
          treeSpriteIdByKey = mapDataApricornSpriteByKey,
          depletedTreeSpriteId = ApricornSources.depletedTreeSpriteId,
        },
        movementTypes = mapDataMovementTypes,
        stdScripts = { names = mapDataStdScriptNames, groups = mapDataStdScriptGroups },
        monSpeciesKeys = mapDataSpeciesKeys,
        audio = {
          flagMusicOverrides = mapDataFlagOverrides,
          traversalOverrides = mapDataTraversalOverrides,
          soundplates = mapDataSoundplates,
          bgmDuckTargets = { fieldAudio.bgmDuckTargets[1], fieldAudio.bgmDuckTargets[2], fieldAudio.bgmDuckTargets[3] },
        },
        rockSmashTables = mapDataRockSmashTables,
        headbuttSlotWeights = {
          FieldMoveSources.HEADBUTT_SLOT_WEIGHTS[1],
          FieldMoveSources.HEADBUTT_SLOT_WEIGHTS[2],
          FieldMoveSources.HEADBUTT_SLOT_WEIGHTS[3],
          FieldMoveSources.HEADBUTT_SLOT_WEIGHTS[4],
          FieldMoveSources.HEADBUTT_SLOT_WEIGHTS[5],
          FieldMoveSources.HEADBUTT_SLOT_WEIGHTS[6],
        },
      },
      outputs = {
        field = { kind = "id", directory = "data/generated/field/maps/", suffix = "/field.lua", minDigits = 4 },
        dependencies = {
          kind = "id",
          directory = "data/generated/field/maps/",
          suffix = "/dependencies.lua",
          minDigits = 4,
        },
        marker = { kind = "id", directory = "data/generated/field/maps/", suffix = "/complete", minDigits = 4 },
      },
      size = "jumbo",
    },
  }
  for _, family in ipairs(fieldEntryRecipe) do
    families[#families + 1] = family
  end
  for _, family in ipairs(cutInBannerRecipe) do
    families[#families + 1] = family
  end
  for _, family in ipairs(fieldUiRecipe) do
    families[#families + 1] = family
  end
  for _, family in ipairs(fieldFontRecipe) do
    families[#families + 1] = family
  end
  for _, family in ipairs(fieldEffectsRecipe) do
    families[#families + 1] = family
  end
  for _, family in ipairs(spawnsRecipe) do
    families[#families + 1] = family
  end
  for _, family in ipairs(followerInteractionsRecipe) do
    families[#families + 1] = family
  end
  for _, family in ipairs(actorsRecipe) do
    families[#families + 1] = family
  end
  -- Trainer card atlas: the background screen under every star-count
  -- palette (plus the no-dex look) and both gender portraits under the
  -- shared first palette, stacked as 256x192 rows in source order
  -- (overlay_trainer_card_main.c TrainerCardMain_LoadBgGraphics /
  -- LoadCardColorPalette). Later rows replace earlier overflow, which
  -- crops each screen to the card surface exactly as the retail loader
  -- presents it.
  do
    local cfg = FieldUiAssets.trainerCard
    local path = HgssArchives.resolve(cfg.alias, version.id).path
    local function member(memberId)
      return { kind = "narc_member", path = path, memberId = memberId, lz10 = "auto" }
    end
    local layers = {}
    local function addRow(character, palette, screen, row)
      layers[#layers + 1] = {
        kind = "screen",
        character = member(character),
        palette = member(palette),
        screen = member(screen),
        transparentZero = true,
        backdrop = false,
        composition = "replace",
        offset = { x = 0, y = row * FieldUiAssetCache.GEOMETRY.TRAINER_CARD_HEIGHT },
      }
    end
    for star = 0, FieldUiAssetCache.GEOMETRY.TRAINER_CARD_STAR_STATES - 1 do
      addRow(cfg.backgroundCharMember, cfg.backgroundPaletteMembers.stars[star + 1], cfg.backgroundScreenMember, star)
    end
    addRow(
      cfg.backgroundCharMember,
      cfg.backgroundPaletteMembers.noDex,
      cfg.backgroundScreenMember,
      FieldUiAssetCache.GEOMETRY.TRAINER_CARD_STAR_STATES
    )
    local portraitRow = FieldUiAssetCache.GEOMETRY.TRAINER_CARD_STAR_STATES + 1
    for _, gender in ipairs({ "male", "female" }) do
      addRow(
        cfg.portraitCharMember,
        cfg.backgroundPaletteMembers.stars[1],
        cfg.portraitScreenMembers[gender],
        portraitRow
      )
      portraitRow = portraitRow + 1
    end
    families[#families + 1] = {
      name = "field-ui-trainer-card",
      operation = "raster.compose",
      sources = {},
      parameters = {
        width = FieldUiAssetCache.GEOMETRY.TRAINER_CARD_WIDTH,
        height = FieldUiAssetCache.GEOMETRY.TRAINER_CARD_HEIGHT
          * (FieldUiAssetCache.GEOMETRY.TRAINER_CARD_STAR_STATES + 3),
        layers = layers,
      },
      outputs = {
        image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/trainer-card.g4im" },
      },
      size = "normal",
    }
  end
  return families
end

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

local function validateWorldCatalog(cacheFs)
  return auditSimple(cacheFs, "world-catalog", function()
    local index = cacheFs:loadLua(MapAssetCache.worldPath())
    return MapAssetCache.isStructuralWorld(index) == true
  end)
end

local function validateFieldCellIndex(cacheFs)
  local marker = cacheFs:read(FieldCellCache.indexMarkerPath())
  if type(marker) ~= "string" or marker == "" then
    return false, "field-cell-index audit: marker is missing"
  end
  return auditSimple(cacheFs, "field-cell-index", function()
    local index = cacheFs:loadLua(FieldCellCache.indexPath())
    return FieldCellCache.validateIndex(index) == true
  end)
end

local function validateFieldCell(cacheFs, selector)
  return auditSimple(cacheFs, "field-cell", function()
    local index = FieldCellCache.loadIndex(cacheFs)
    local descriptor
    for _, matrix in ipairs(index.matrices) do
      if matrix.matrixMemberId == selector.matrixMemberId then
        for _, cell in ipairs(matrix.cells) do
          if cell.index == selector.index then
            descriptor = cell
          end
        end
      end
    end
    if descriptor == nil then
      return false, "field-cell audit: cell is not in the published index"
    end
    local marker = cacheFs:read(FieldCellCache.cellMarkerPath(selector.matrixMemberId, selector.index))
    if type(marker) ~= "string" or marker == "" then
      return false, "field-cell audit: marker is missing"
    end
    return FieldCellCache.isCellReady(cacheFs, descriptor, marker) == true
  end)
end

local function validateFieldCamera(cacheFs)
  return auditReady(cacheFs, "field-camera", FieldCameraCache.markerPath(), FieldCameraCache.isReady)
end

local function validateFieldWeather(cacheFs)
  return auditReady(cacheFs, "field-weather", FieldWeatherCache.markerPath(), FieldWeatherCache.isReady)
end

local function validateFieldEffects(cacheFs)
  return auditReady(cacheFs, "field-effects", FieldEffectAssetCache.markerPath(), FieldEffectAssetCache.isReady)
end

local function validateFieldEmotes(cacheFs)
  return auditReady(cacheFs, "field-emotes", FieldEmoteAssetCache.markerPath(), FieldEmoteAssetCache.isReady)
end

local function validateFollowerInteractions(cacheFs)
  return auditReady(
    cacheFs,
    "follower-interactions",
    FollowerInteractionCache.markerPath(),
    FollowerInteractionCache.isReady
  )
end

local function validateFieldUi(cacheFs)
  return auditReady(cacheFs, "field-ui", FieldUiAssetCache.markerPath(), FieldUiAssetCache.isReady)
end

local function validateFieldEntry(cacheFs)
  return auditReady(cacheFs, "field-entry", FieldEntryAssetCache.markerPath(), FieldEntryAssetCache.isReady)
end

local function validateFieldMoveCutInBanner(cacheFs)
  return auditReady(
    cacheFs,
    "field-move-cut-in-banner",
    FieldMoveCutInBannerAssetCache.markerPath(),
    FieldMoveCutInBannerAssetCache.isReady
  )
end

local function validateFieldFont(cacheFs)
  return auditReady(cacheFs, "field-font", FieldFontCache.markerPath(), FieldFontCache.isReady)
end

local function validateActors(cacheFs)
  return auditReady(cacheFs, "actors", FieldActorCache.markerPath(), FieldActorCache.isReady)
end

local function validateMapData(cacheFs, selector)
  local marker = cacheFs:read(FieldMapDataCache.markerPath(selector.mapId))
  if type(marker) ~= "string" or marker == "" then
    return false, "map-data audit: marker is missing"
  end
  return auditSimple(cacheFs, "map-data", function()
    return FieldMapDataCache.isReady(cacheFs, selector.mapId, marker) == true
  end)
end

local function validateMap(cacheFs, selector)
  local marker = cacheFs:read(MapAssetCache.mapDir(selector.mapId) .. "/complete")
  if type(marker) ~= "string" or marker == "" then
    return false, "map audit: marker is missing"
  end
  return auditSimple(cacheFs, "map", function()
    return MapAssetCache.isReady(cacheFs, selector.mapId, marker) == true
  end)
end

local function validateMessageBank(cacheFs, selector)
  return auditSimple(cacheFs, "message-bank", function()
    return FieldMessageCache.isBankReady(cacheFs, selector.bankId) == true
  end)
end

local function validateMessageSummary(cacheFs)
  return auditSimple(cacheFs, "message-summary", function()
    if not FieldMessageCache.isReady(cacheFs) then
      return false, "message-summary audit: message index is not ready"
    end
    local fullMaps = {}
    for record in MapSources.catalog.all() do
      fullMaps[#fullMaps + 1] = record
    end
    local scriptBanks = require("romdump.src.catalog.hgss.script_members").banks
    for _, bankId in ipairs(FieldMessages.requiredBankIds(fullMaps, scriptBanks)) do
      if not FieldMessageCache.isBankReady(cacheFs, bankId) then
        return false, "message-summary audit: bank " .. bankId .. " is not ready"
      end
    end
    return true
  end)
end

local function validateSpawns(cacheFs)
  return auditReady(cacheFs, "spawns", FieldMapDataCache.spawnIndexMarkerPath(), FieldMapDataCache.isSpawnIndexReady)
end

local function validateAudioCatalog(cacheFs)
  return auditSimple(cacheFs, "audio-catalog", function()
    local problem = AudioCacheValidator.validate(cacheFs)
    if problem ~= nil then
      return false, "audio-catalog audit: " .. tostring(problem)
    end
    return true
  end)
end

local function validateAudioBank(cacheFs, selector)
  return auditSimple(cacheFs, "audio-bank", function()
    local bank = cacheFs:loadLua(AudioCache.bankPath(selector.bankId))
    if type(bank) ~= "table" then
      return false, "audio-bank audit: bank payload is missing"
    end
    local ok = pcall(AudioBank.validate, bank)
    if not ok then
      return false, "audio-bank audit: bank payload is malformed"
    end
    return true
  end)
end

local function validateAudioSummary(cacheFs)
  return auditSimple(cacheFs, "audio-summary", function()
    local problem = AudioCacheValidator.validate(cacheFs)
    if problem ~= nil then
      return false, "audio-summary audit: " .. tostring(problem)
    end
    return true
  end)
end

Field.validators = {
  ["world-catalog"] = validateWorldCatalog,
  ["field-cell-index"] = validateFieldCellIndex,
  ["field-cell"] = validateFieldCell,
  ["field-camera"] = validateFieldCamera,
  ["field-weather"] = validateFieldWeather,
  ["field-effects"] = validateFieldEffects,
  ["field-emotes"] = validateFieldEmotes,
  ["follower-interactions"] = validateFollowerInteractions,
  ["field-ui"] = validateFieldUi,
  ["field-entry"] = validateFieldEntry,
  ["field-move-cut-in-banner"] = validateFieldMoveCutInBanner,
  ["field-font"] = validateFieldFont,
  actors = validateActors,
  ["map-data"] = validateMapData,
  map = validateMap,
  ["message-bank"] = validateMessageBank,
  ["message-summary"] = validateMessageSummary,
  spawns = validateSpawns,
  ["audio-catalog"] = validateAudioCatalog,
  ["audio-bank"] = validateAudioBank,
  ["audio-summary"] = validateAudioSummary,
}

return Field
