-- Actors family source bindings and bundle finalize: the native
-- hgss.field_actor_visuals leaf compiles every selected sprite (map actors
-- plus remapped follower visuals) into visual definitions and atlases at
-- their final cache paths; the emit.bundle root publishes the index,
-- provenance and the marker whose dependency hash covers the actor inputs
-- and the follower inputs exactly as the retired Lua compilers built it.

local Cache = require("libs.assets.src.field.FieldActorCache")
local HgssArchives = require("romdump.src.config.HgssArchives")
local Manifest = require("romdump.src.config.FieldActors")
local MonSources = require("romdump.src.config.MonSources")
local MapCatalog = require("romdump.src.config.MapSources").catalog
local PlayerAvatar = require("romdump.src.catalog.hgss.player_avatar")
local ApricornSources = require("romdump.src.config.ApricornSources")

local literal = require("romdump.src.build.recipes.field.FieldEntry").literal

local LEAF_NAME = "actors.visuals"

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

local function avatarCapabilities()
  local capabilities = {}
  for _, avatar in ipairs(Manifest.avatars) do
    local states = {}
    local stateMap = PlayerAvatar.statesForGender(avatar.gender)
    for _, stateName in ipairs(PlayerAvatar.visualStates) do
      states[#states + 1] = { state = stateName, spriteId = stateMap[stateName] }
    end
    table.sort(states, function(a, b)
      return a.state < b.state
    end)
    capabilities[#capabilities + 1] = { id = avatar.id, gender = avatar.gender, states = states }
  end
  return capabilities
end

local function avatarSpriteIds()
  local seen, ids = {}, {}
  for _, capability in ipairs(avatarCapabilities()) do
    for _, entry in ipairs(capability.states) do
      if not seen[entry.spriteId] then
        seen[entry.spriteId] = true
        ids[#ids + 1] = entry.spriteId
      end
    end
  end
  table.sort(ids)
  return ids
end

local function apricornPairs(byKey)
  local result = {}
  for key, spriteId in pairs(byKey) do
    result[#result + 1] = { key = key, spriteId = spriteId }
  end
  table.sort(result, function(a, b)
    return a.key < b.key
  end)
  return result
end

-- Every tp_param index reachable from native species/forms/gender
-- combinations, in ascending order (mirrors the retired follower compiler).
local function reachableParamIndexes()
  local seen, ordered = {}, {}
  local function add(paramIndex)
    if paramIndex ~= nil and not seen[paramIndex] then
      seen[paramIndex] = true
      ordered[#ordered + 1] = paramIndex
    end
  end
  for speciesId = 1, MonSources.MAX_SPECIES do
    for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
      add(MonSources.followerParamIndex(speciesId, form, false))
      if MonSources.followerFemaleFlags[speciesId] == true then
        add(MonSources.followerParamIndex(speciesId, form, true))
      end
    end
  end
  table.sort(ordered)
  return ordered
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

local function families(version, ctx)
  local tables = Manifest.tables
  local ripeSpriteIds = {}
  for _, spriteId in pairs(ApricornSources.treeSpriteIdByKey) do
    ripeSpriteIds[spriteId] = true
  end
  local selectionSet = {}
  for spriteId in pairs(ripeSpriteIds) do
    selectionSet[spriteId] = true
  end
  selectionSet[ApricornSources.depletedTreeSpriteId] = true
  for _, spriteId in pairs(ApricornSources.fruitSpriteIdByKey) do
    selectionSet[spriteId] = true
  end
  local selectionIds = {}
  for spriteId in pairs(selectionSet) do
    selectionIds[#selectionIds + 1] = spriteId
  end
  table.sort(selectionIds)
  local ripeIds = {}
  for spriteId in pairs(ripeSpriteIds) do
    ripeIds[#ripeIds + 1] = spriteId
  end
  table.sort(ripeIds)

  local leaf = {
    name = LEAF_NAME,
    operation = "hgss.field_actor_visuals",
    sources = {
      overlay = { kind = "overlay", cpu = Manifest.overlay.cpu, overlayId = Manifest.overlay.overlayId },
      models = { kind = "rom_file", path = archivePath(Manifest.archive.alias, version.id) },
      statics = {
        kind = "rom_file",
        path = archivePath(Manifest.staticModels.archive.alias, version.id),
      },
      followerParams = { kind = "rom_file", path = archivePath("follower_params", version.id) },
      zoneEvents = { kind = "rom_file", path = archivePath("zone_events", version.id) },
    },
    parameters = {
      cacheFormat = Cache.FORMAT,
      mapCatalogVersion = MapCatalog.VERSION,
      visualSchema = Cache.SCHEMA,
      indexSchema = Cache.INDEX_SCHEMA,
      provenanceSchema = "g4-field-actor-provenance-v1",
      provenanceRepo = Manifest.provenance.repo,
      romVersionId = version.id,
      manifestSchema = Manifest.schema,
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
      largeReflectionMemberId = Manifest.reflection.largeMemberId,
      noVisualSpriteId = Manifest.noVisualSpriteId,
      variableFirst = Manifest.variableSpriteRange.first,
      variableLast = Manifest.variableSpriteRange.last,
      variableBase = Manifest.variableVarBase,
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
      avatarSpriteIds = avatarSpriteIds(),
      ripeApricornSpriteIds = ripeIds,
      apricornSelectionSpriteIds = selectionIds,
      mapEventMemberIds = ctx.mapEventMemberIds,
      paramIndexes = reachableParamIndexes(),
      followerSpriteBase = MonSources.FOLLOWER_SPRITE_BASE,
      followerVisualBase = MonSources.FOLLOWER_VISUAL_ID_BASE,
      idleModes = idleModes(),
      legendBirdKeys = sortedKeys(Manifest.gestures.legendBirdKeys),
      gestureBindings = gestureBindings(),
      facingShiftsLarge = facingShifts(Manifest.facingShiftUnits.large),
      facingShiftsStandard = facingShifts(Manifest.facingShiftUnits.standard),
      largeModelKey = Manifest.largePokemonModelKey,
      avatars = avatarCapabilities(),
      apricornDepletedTreeSpriteId = ApricornSources.depletedTreeSpriteId,
      apricornTreePairs = apricornPairs(ApricornSources.treeSpriteIdByKey),
      apricornFruitPairs = apricornPairs(ApricornSources.fruitSpriteIdByKey),
      modelsInfo = archiveInfo(Manifest.archive.alias, version.id),
      staticsInfo = archiveInfo(Manifest.staticModels.archive.alias, version.id),
      followerParamsInfo = archiveInfo("follower_params", version.id),
    },
    outputs = {
      visuals = {
        kind = "id",
        directory = Cache.dir() .. "/visuals/",
        suffix = ".lua",
        minDigits = 4,
      },
      atlases = {
        kind = "id",
        directory = Cache.assetDir() .. "/",
        suffix = ".g4im",
        minDigits = 4,
      },
    },
    size = "heavy",
  }
  local root = {
    name = "actors",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      index = { kind = "file", path = Cache.indexPath() },
      provenance = { kind = "file", path = Cache.provenancePath() },
      marker = { kind = "file", path = Cache.markerPath() },
    },
    size = "heavy",
  }
  return { leaf, root }
end

local function archiveFactTable(fact)
  return {
    symbol = fact.symbol,
    alias = fact.alias,
    narcId = fact.narcId,
    fileId = fact.fileId,
    path = fact.path,
    sha1 = fact.sha1,
  }
end

-- Builds the actors emit.bundle finalize payload from the adopted visuals
-- projection. The marker dependency fragments are copied field-for-field
-- from the retired Lua compilers (actor inputs plus the follower block);
-- the follower capability and collision contracts are asserted here over
-- the returned facts, mirroring the retired compiler's hard failures.
local function buildActorsFinalize(results, romSha1, versionId)
  local Hashing = require("romdump.src.build.Hashing")
  local result = assert(results[LEAF_NAME], "actors finalize needs the adopted visuals result")
  local index = result.index
  local provenance = result.provenance
  assert(type(index) == "table" and type(provenance) == "table", "actors projection is absent")
  assert(versionId ~= nil, "actors finalize requires the frozen version")

  local actorSet = {}
  for _, spriteId in ipairs(result.actorSpriteIds) do
    actorSet[spriteId] = true
  end
  for _, visualId in ipairs(result.followerVisualIds) do
    assert(not actorSet[visualId], "follower visual " .. visualId .. " collides with a map actor")
    actorSet[visualId] = true
  end
  for _, fact in ipairs(result.followerFacts) do
    assert(
      fact.kind == "atlas",
      "follower visual " .. fact.visualId .. " cannot face and walk: render kind " .. tostring(fact.kind)
    )
    assert(fact.allDirectionsIdleWalk, "follower visual " .. fact.visualId .. " cannot face and walk")
    assert(
      fact.allDirectionsShinyIdle,
      "follower visual " .. fact.visualId .. " is missing a shiny_idle pose"
    )
    assert(
      fact.distinctIdleWalkFrames > 1,
      "follower visual " .. fact.visualId .. " aliases every idle and walk pose to one frame"
    )
  end

  local fragment = {
    cacheFormat = Cache.FORMAT,
    schema = Cache.SCHEMA,
    manifestSchema = Manifest.schema,
    versionRomSha1 = romSha1,
    overlay = {
      cpu = result.overlayCpu,
      overlayId = result.overlayId,
      ramAddress = result.ramAddress,
      tableOffset = result.tableOffset,
      spanBytes = result.spanBytes,
      spanSha1 = result.overlaySpanSha1,
      effectFlagsSha1 = result.effectFlagsSha1,
    },
    reflectionMembers = {
      memberId = Manifest.reflection.memberId,
      largeMemberId = Manifest.reflection.largeMemberId,
    },
    archive = archiveFactTable(result.archive),
    staticArchive = archiveFactTable(result.staticArchive),
  }
  local dependencies = {}
  for key, value in pairs(fragment) do
    dependencies[key] = value
  end
  dependencies.mapCatalogVersion = MapCatalog.VERSION
  local mergedSpriteIds = {}
  for _, spriteId in ipairs(result.actorSpriteIds) do
    mergedSpriteIds[#mergedSpriteIds + 1] = spriteId
  end
  for _, visualId in ipairs(result.followerVisualIds) do
    mergedSpriteIds[#mergedSpriteIds + 1] = visualId
  end
  dependencies.spriteIds = mergedSpriteIds
  dependencies.follower = {
    cacheFormat = Cache.FORMAT,
    schema = Cache.SCHEMA,
    followerRangeBase = MonSources.FOLLOWER_VISUAL_ID_BASE,
    spriteBase = MonSources.FOLLOWER_SPRITE_BASE,
    paramIndexes = result.paramIndexes,
    actorInputs = fragment,
    followerParams = archiveFactTable(result.followerParams),
  }
  local marker = Cache.marker(romSha1, Hashing.hashLua(dependencies))

  local references = {}
  for _, path in ipairs(result.visualPaths) do
    references[#references + 1] = path
  end
  for _, path in ipairs(result.atlasPaths) do
    references[#references + 1] = path
  end
  table.sort(references)
  return {
    records = {
      { role = "index", kind = "lua", value = literal(index) },
      { role = "provenance", kind = "lua", value = literal(provenance) },
      { role = "marker", kind = "bytes", value = marker },
    },
    references = references,
  }
end

return {
  buildActorsFinalize = buildActorsFinalize,
  families = families,
  LEAF_NAME = LEAF_NAME,
}
