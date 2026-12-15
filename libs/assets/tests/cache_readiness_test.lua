-- Strict generated-cache readiness: a completion marker plus a malformed
-- current index/descriptor must never read as ready. Required arrays must be
-- arrays, identity fields must match, and referenced artifacts must be present
-- and loadable. Missing schema fields must not default to empty collections.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local HgssFieldEdgeColors = require("romdump.src.digest.field.HgssFieldEdgeColors")
local HgssFieldFog = require("romdump.src.digest.field.HgssFieldFog")
local CollisionFixture = require("tests.support.CollisionFixture")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local ScriptCache = require("libs.assets.src.ScriptCache")
local ScriptCacheFixture = require("tests.support.ScriptCacheFixture")
local FieldMessageFixture = require("tests.support.FieldMessageFixture")
local ResidentCache = require("libs.storage.src.ResidentCache")
local T = {}
local SCRIPT_GENERATION = string.rep("a", 40)
local APRICORN_KEYS = {
  "RED_APRICORN",
  "YLW_APRICORN",
  "BLU_APRICORN",
  "GRN_APRICORN",
  "PNK_APRICORN",
  "WHT_APRICORN",
  "BLK_APRICORN",
}

local function apricornMetadata()
  local treeSpriteIdByKey = {}
  local fruitSpriteIdByKey = {}
  for index, apricornKey in ipairs(APRICORN_KEYS) do
    treeSpriteIdByKey[apricornKey] = 262 + index
    fruitSpriteIdByKey[apricornKey] = 269 + index
  end
  return {
    depletedTreeSpriteId = 262,
    treeSpriteIdByKey = treeSpriteIdByKey,
    fruitSpriteIdByKey = fruitSpriteIdByKey,
  }
end

local function cache()
  return CacheFs.forVersion("heartgold", FakeCache.new())
end

local AVATAR_STATE_KEYS = {
  "walking",
  "cycling",
  "surfing",
  "rocket",
  "watering",
  "fishing",
  "poketch",
  "saving",
  "heal",
  "ladder",
  "rocket_heal",
  "pokeathlon",
  "apricorn_shake",
  "rocket_saving",
}

local function writeActorIndex(c, spriteIds, apricorn)
  local states = {}
  local available = 0
  if type(spriteIds) == "table" then
    available = #spriteIds
  end
  for i, name in ipairs(AVATAR_STATE_KEYS) do
    states[name] = available > 0 and spriteIds[((i - 1) % available) + 1] or 0
  end
  local function capability(id, gender)
    local own = {}
    for name, spriteId in pairs(states) do
      own[name] = spriteId
    end
    return { id = id, gender = gender, states = own }
  end
  c:writeLua(FieldActorCache.indexPath(), {
    schema = FieldActorCache.INDEX_SCHEMA,
    spriteIds = spriteIds,
    runtime = {
      avatars = { capability("hero", 0), capability("heroine", 1) },
      variableSprites = { first = 101, last = 117, variableBase = 0x4020 },
      apricorn = apricorn,
    },
  })
  c:write(FieldActorCache.markerPath(), "m")
end

local function validPose()
  return {
    frames = { { frameIndex = 1, ticks = 1, displayOffsetY = 0 } },
    loop = true,
    durationTicks = 1,
  }
end

local function validIdlePose()
  return validPose()
end

local function validDirections()
  return {
    north = { idle = validIdlePose(), walk = validIdlePose() },
    south = { idle = validIdlePose(), walk = validIdlePose() },
    west = { idle = validIdlePose(), walk = validIdlePose() },
    east = { idle = validIdlePose(), walk = validIdlePose() },
  }
end

local function validPolygon()
  return {
    cullMode = "back",
    polygonMode = "modulation",
    polygonId = 1,
    polygonAlpha = 31,
    lightMask = 0,
    translucentDepthWrite = false,
    depthEqual = false,
    fogEnabled = false,
  }
end

local function validVertices()
  return {
    { x = -1, y = 0, z = 0, u = 0, v = 0, nx = 0, ny = 1, nz = 0, r = 255, g = 0, b = 0, a = 255, colorSource = 0 },
    { x = 1, y = 0, z = 0, u = 1, v = 0, nx = 0, ny = 1, nz = 0, r = 0, g = 255, b = 0, colorSource = 1 },
    { x = 1, y = 2, z = 0, u = 1, v = 1, nx = 0, ny = 1, nz = 0, r = 0, g = 0, b = 255, colorSource = 2 },
    { x = -1, y = 2, z = 0, u = 0, v = 1, nx = 0, ny = 1, nz = 0, r = 255, g = 255, b = 255, a = 128, colorSource = 0 },
  }
end

local function validIndices()
  return { 0, 1, 2, 0, 2, 3 }
end

local function validAtlasGeometry()
  return {
    vertices = validVertices(),
    indices = validIndices(),
    anchorTiles = { x = 0, y = 0, z = 0 },
    bounds = { width = 2, height = 2, depth = 0 },
    baseTransform = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 },
  }
end

local function validStaticGeometry()
  return {
    vertices = validVertices(),
    indices = validIndices(),
    anchorTiles = { x = 0, y = 0, z = 0 },
    bounds = { width = 2, height = 2, depth = 0 },
    center = { 0, 1, 0 },
  }
end

local function validAtlasRender(spriteId, frameCount)
  return {
    kind = "atlas",
    image = FieldActorCache.atlasPath(spriteId),
    frameWidth = 32,
    frameHeight = 32,
    frameCount = frameCount or 1,
    alphaClass = "opaque",
    polygon = validPolygon(),
    geometry = validAtlasGeometry(),
  }
end

local function validStaticPart()
  return {
    textured = true,
    alphaClass = "opaque",
    polygon = validPolygon(),
    geometry = validStaticGeometry(),
  }
end

local function validStaticRender(spriteId, frameCount, parts)
  return {
    kind = "staticModel",
    image = FieldActorCache.atlasPath(spriteId),
    frameWidth = 64,
    frameHeight = 64,
    frameCount = frameCount or 1,
    parts = parts or { validStaticPart() },
  }
end

local function writeActorVisual(c, spriteId)
  c:writeLua(FieldActorCache.visualPath(spriteId), {
    schema = FieldActorCache.SCHEMA,
    spriteId = spriteId,
    render = validAtlasRender(spriteId, 1),
    idlePresentation = {
      mode = "static",
      cadence = 0,
    },
    directions = validDirections(),
    gestures = {},
  })
  c:write(FieldActorCache.atlasPath(spriteId), "atlas-bytes")
end

local function writeActorVisualWithGestures(c, spriteId, gestures, frameCount)
  c:writeLua(FieldActorCache.visualPath(spriteId), {
    schema = FieldActorCache.SCHEMA,
    spriteId = spriteId,
    render = validAtlasRender(spriteId, frameCount or 1),
    idlePresentation = {
      mode = "static",
      cadence = 0,
    },
    directions = validDirections(),
    gestures = gestures,
  })
  c:write(FieldActorCache.atlasPath(spriteId), "atlas-bytes")
end

local function writeStaticModelVisual(c, spriteId, gestures, frameCount)
  c:writeLua(FieldActorCache.visualPath(spriteId), {
    schema = FieldActorCache.SCHEMA,
    spriteId = spriteId,
    render = validStaticRender(spriteId, frameCount or 1, nil),
    idlePresentation = {
      mode = "static",
      cadence = 0,
    },
    directions = validDirections(),
    gestures = gestures or {},
  })
  c:write(FieldActorCache.atlasPath(spriteId), "atlas-bytes")
end

local function avatarStateMap(firstSpriteId)
  local states = {}
  for i, name in ipairs(AVATAR_STATE_KEYS) do
    states[name] = firstSpriteId + i - 1
  end
  return states
end

local function completeAvatarSetup()
  local heroStates = avatarStateMap(0)
  local heroineStates = avatarStateMap(20)
  local spriteIds = {}
  for _, states in ipairs({ heroStates, heroineStates }) do
    for _, name in ipairs(AVATAR_STATE_KEYS) do
      spriteIds[#spriteIds + 1] = states[name]
    end
  end
  table.sort(spriteIds)
  local avatars = {
    { id = "hero", gender = 0, states = heroStates },
    { id = "heroine", gender = 1, states = heroineStates },
  }
  return spriteIds, avatars
end

local function writeAvatarStateIndex(c, spriteIds, avatars, apricorn)
  c:writeLua(FieldActorCache.indexPath(), {
    schema = FieldActorCache.INDEX_SCHEMA,
    spriteIds = spriteIds,
    runtime = {
      avatars = avatars,
      variableSprites = { first = 101, last = 117, variableBase = 0x4020 },
      apricorn = apricorn,
    },
  })
  c:write(FieldActorCache.markerPath(), "m")
end

local function writeVisualsFor(c, spriteIds)
  for _, spriteId in ipairs(spriteIds) do
    writeActorVisual(c, spriteId)
  end
end

local function writeApricornActorBundle(c, metadata, withTreeGestures, additionalSpriteIds)
  local spriteIds = {}
  for _, spriteId in ipairs(additionalSpriteIds or {}) do
    spriteIds[#spriteIds + 1] = spriteId
  end
  for spriteId = 262, 276 do
    spriteIds[#spriteIds + 1] = spriteId
  end
  writeActorIndex(c, spriteIds, metadata)
  writeVisualsFor(c, spriteIds)
  if withTreeGestures then
    writeActorVisualWithGestures(c, 262, {
      apricorn_tree_wiggle = {
        pose = { frames = { { frameIndex = 1, ticks = 1 } }, loop = true, durationTicks = 1 },
        displayOffset = { x = 0, y = 0, z = 0 },
      },
      apricorn_tree_expel = {
        pose = { frames = { { frameIndex = 1, ticks = 1 } }, loop = false, durationTicks = 1 },
        displayOffset = { x = 0, y = 0, z = 0 },
      },
    }, 1)
  end
end

local function writeMessageIndex(c, bankIds)
  c:writeLua(FieldMessageCache.indexPath(), {
    schema = FieldMessageCache.INDEX_SCHEMA,
    version = "heartgold",
    bankIds = bankIds,
  })
end

local function messageBank(bankId)
  return FieldMessageFixture.encode(
    FieldMessageFixture.bank(bankId, { { FieldMessageFixture.glyph(0x0141, "A"), FieldMessageFixture.eos() } })
  )
end

local function mapScene(mapId)
  return {
    schema = MapAssetCache.SCENE_SCHEMA,
    mapId = mapId,
    mapBatches = {},
    materials = {},
    buildingInstances = {},
    neighbors = {},
    terrainAnimations = { textureSrt = false },
  }
end

local function writeMapScene(c, mapId, scene)
  c:writeLua(MapAssetCache.mapDir(mapId) .. "/scene.lua", scene or mapScene(mapId))
  c:writeLua(MapAssetCache.terrainPath(mapId), { schema = "g4-terrain-surfaces-v1" })
  c:write(MapAssetCache.mapDir(mapId) .. "/dependencies.lua", "return {}\n")
  c:write(MapAssetCache.collisionPath(mapId), CollisionFixture.asset(32, 32))
  c:write(MapAssetCache.mapDir(mapId) .. "/complete", "m")
end

-- The generated render-environment record every current field record
-- carries: parsed lighting, the area edge-color table, the map weather id,
-- and the helper-derived fog preset.
local function validRenderEnvironment()
  return {
    lighting = {
      records = {
        {
          endHalfSeconds = 0,
          lights = {},
          diffuseRgb555 = 0,
          ambientRgb555 = 0,
          specularRgb555 = 0,
          emissionRgb555 = 0,
        },
      },
    },
    edgeColors = HgssFieldEdgeColors.tableForAreaLightPattern(0),
    weatherId = 0,
    fog = HgssFieldFog.runtimePreset(HgssFieldFog.resolve(0)),
  }
end

local function writeFieldRecord(c, mapId, events, audioPolicy, schema)
  audioPolicy = audioPolicy
    or {
      music = { day = "SEQ_X", night = "SEQ_X", flagOverrides = {}, traversalOverrides = {} },
      soundplates = {},
    }
  c:writeLua(FieldMapDataCache.fieldPath(mapId), {
    schema = schema or FieldMapDataCache.FIELD_SCHEMA,
    mapId = mapId,
    mapSymbol = "test",
    transitionEnvironment = "outdoors",
    renderEnvironment = validRenderEnvironment(),
    -- Every compiled field record carries its catalog battle background,
    -- its encounter table member, and its native region; readiness requires
    -- all three facts.
    battleBackground = "general",
    wildEncounterMemberId = 0,
    region = "JOHTO",
    worldMap = { mainMatrix = true, x = 0, y = 0 },
    rockSmash = {
      odds = 0,
      items = {
        "MAX_ETHER",
        "REVIVE",
        "HEART_SCALE",
        "RED_SHARD",
        "BLUE_SHARD",
        "GREEN_SHARD",
        "YELLOW_SHARD",
        "STAR_PIECE",
      },
    },
    headbutt = { regularTrees = {}, secretTrees = {}, slots = { common = {}, rare = {}, secret = {} } },
    fieldUse = {
      flyAllowed = true,
      teleportAllowed = true,
      escapeAllowed = false,
      alphFlashRoom = false,
      alphEscapeRopeRoom = false,
      icePathB2F = false,
      cave = false,
      unionOrColosseum = false,
      bikeAllowed = true,
    },
    events = events,
    music = audioPolicy.music,
    soundplates = audioPolicy.soundplates,
    initScripts = {},
  })
  c:writeLua(FieldMapDataCache.dependenciesPath(mapId), { cacheFormat = FieldMapDataCache.FORMAT })
  c:write(FieldMapDataCache.markerPath(mapId), "m")
end

local function writeCurrentFieldRecord(c, mapId, transitionEnvironment)
  writeFieldRecord(
    c,
    mapId,
    { background = {}, objects = {}, warps = {}, coordinates = {} },
    nil,
    FieldMapDataCache.FIELD_SCHEMA
  )
  local field = assert(c:loadLua(FieldMapDataCache.fieldPath(mapId)))
  field.transitionEnvironment = transitionEnvironment
  c:writeLua(FieldMapDataCache.fieldPath(mapId), field)
end

local function writeFieldObjectRecord(c, object)
  writeFieldRecord(c, 60, {
    background = {},
    objects = { object },
    warps = {},
    coordinates = {},
  })
end

-- One generated script selection: a real member bundle per member plus the
-- single active index whose resource mapping and per-member closures are given
-- explicitly so malformed shapes can be staged.
local function writeScriptSelection(c, index, members)
  for memberId, source in pairs(members or {}) do
    c:write(ScriptCache.memberPath(SCRIPT_GENERATION, memberId), source)
  end
  c:writeLua(ScriptCache.activeIndexPath(), index)
end

local function scriptIndex(resources, memberAudioSequences, memberAssetNeeds)
  local closures = memberAudioSequences
  local needs = memberAssetNeeds
  if closures == nil or needs == nil then
    local empty = {}
    for _, entry in ipairs(resources) do
      if type(entry) == "table" and type(entry.member) == "number" then
        empty[tostring(entry.member)] = {}
      end
    end
    closures = closures or empty
    needs = needs or empty
  end
  return {
    schema = ScriptCache.INDEX_SCHEMA,
    version = "heartgold",
    generation = SCRIPT_GENERATION,
    marker = "m",
    memberCount = 1,
    scriptMemberCount = 1,
    skippedMemberCount = 0,
    scriptCount = #resources,
    resourceCount = #resources,
    resources = resources,
    memberAudioSequences = closures,
    memberAssetNeeds = needs,
  }
end

local function scriptMemberSource(id)
  return ScriptCacheFixture.memberSource({ { id = id, steps = "S.stop()" } })
end

function T.actor_index_with_complete_avatar_state_maps_is_ready()
  local c = cache()
  local spriteIds, avatars = completeAvatarSetup()
  for spriteId = 262, 276 do
    spriteIds[#spriteIds + 1] = spriteId
  end
  table.sort(spriteIds)
  writeAvatarStateIndex(c, spriteIds, avatars, apricornMetadata())
  writeVisualsFor(c, spriteIds)
  writeActorVisualWithGestures(c, 262, {
    apricorn_tree_wiggle = {
      pose = { frames = { { frameIndex = 1, ticks = 1 } }, loop = true, durationTicks = 1 },
      displayOffset = { x = 0, y = 0, z = 0 },
    },
    apricorn_tree_expel = {
      pose = { frames = { { frameIndex = 1, ticks = 1 } }, loop = false, durationTicks = 1 },
      displayOffset = { x = 0, y = 0, z = 0 },
    },
  }, 1)
  Assert.isTrue(FieldActorCache.isReady(c, "m"), "complete gendered state maps must be ready")
end

-- The alternate standing pose a saved shiny subject stands in is validated
-- like every other pose when present: well-formed frames admit, frames
-- outside the atlas refuse, and a visual without the pose stays valid for
-- its ordinary consumers.
function T.actor_visual_alternate_standing_pose_is_validated_when_present()
  local FieldActorFixture = require("tests.support.FieldActorFixture")
  local withPose = FieldActorFixture.visual(5, { shinyIdle = true })
  Assert.isTrue(FieldActorCache.isValidVisual(withPose), "a well-formed alternate standing pose is valid")
  local broken = FieldActorFixture.visual(5, { shinyIdle = true })
  broken.directions.south.shiny_idle.frames[1].frameIndex = 99
  Assert.isFalse(FieldActorCache.isValidVisual(broken), "an alternate standing frame outside the atlas is invalid")
  local torn = FieldActorFixture.visual(5, { shinyIdle = true })
  torn.directions.west.shiny_idle.durationTicks = 2
  Assert.isFalse(FieldActorCache.isValidVisual(torn), "an alternate standing timeline that disagrees with its frames is invalid")
end

function T.actor_visual_reflection_is_validated_when_present()
  local FieldActorFixture = require("tests.support.FieldActorFixture")
  Assert.isTrue(FieldActorCache.isValidVisual(FieldActorFixture.visual(5)), "a visual without reflection is valid")
  local visual = FieldActorFixture.visual(5, { reflection = true })
  Assert.isTrue(FieldActorCache.isValidVisual(visual), "a reflecting visual is valid")
  visual.render.reflection.geometry.center = nil
  Assert.isFalse(FieldActorCache.isValidVisual(visual), "reflection geometry requires its model-space center")
  visual = FieldActorFixture.visual(5, { reflection = true })
  visual.render.reflection.alphaClass = "translucent"
  Assert.isFalse(FieldActorCache.isValidVisual(visual), "a reflection draws as an ordinary billboard")
  visual = FieldActorFixture.visual(5, { reflection = true })
  visual.render.reflection.geometry.baseTransform = nil
  Assert.isFalse(FieldActorCache.isValidVisual(visual), "a reflection is a billboard draw")
  -- The atlas carries zero-alpha texels, so the classifier's verdict for
  -- this modulation-31 polygon is cutout; opaque is the swapped verdict.
  visual = FieldActorFixture.visual(5, { reflection = true })
  visual.render.reflection.alphaClass = "opaque"
  Assert.isFalse(FieldActorCache.isValidVisual(visual), "the reflection alpha class must match the atlas verdict")
  -- The producer guarantees one hanging quad; degenerate geometry is not a
  -- reflection the runtime can draw at the water line.
  visual = FieldActorFixture.visual(5, { reflection = true })
  visual.render.reflection.geometry.vertices = { visual.render.reflection.geometry.vertices[1] }
  visual.render.reflection.geometry.indices = { 0, 0, 0 }
  visual.render.reflection.geometry.bounds = { width = 0, height = 0, depth = 0 }
  visual.render.reflection.geometry.center = { 999, 999, 999 }
  Assert.isFalse(FieldActorCache.isValidVisual(visual), "a degenerate reflection quad is invalid")
  visual = FieldActorFixture.visual(5, { reflection = true })
  for _, vertex in ipairs(visual.render.reflection.geometry.vertices) do
    vertex.y = vertex.y + 3
  end
  visual.render.reflection.geometry.center = { 0, 2.25, 0.625 }
  Assert.isFalse(FieldActorCache.isValidVisual(visual), "a reflection above its origin does not hang below it")
  visual = FieldActorFixture.visual(5, { reflection = true })
  visual.render.reflection.geometry.vertices[1].u = 5
  Assert.isFalse(FieldActorCache.isValidVisual(visual), "reflection UVs stay inside the authored texture")
  visual = FieldActorFixture.visual(5, { reflection = true })
  visual.render.reflection.geometry.baseTransform = { 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }
  Assert.isFalse(FieldActorCache.isValidVisual(visual), "a reflection billboard needs a non-zero base scale")
  -- Static models never cast reflections: a reflection on one is malformed.
  visual = FieldActorFixture.visual(5, { reflection = true })
  visual.render.kind = "staticModel"
  visual.render.frameCount = 1
  visual.render.parts = {
    {
      textured = true,
      alphaClass = "cutout",
      polygon = visual.render.polygon,
      geometry = visual.render.geometry,
    },
  }
  Assert.isFalse(FieldActorCache.isValidVisual(visual), "a static model carries no reflection")
end

function T.actor_visual_with_wrong_identity_is_not_ready()
  local c = cache()
  writeApricornActorBundle(c, apricornMetadata(), true, { 0 })
  c:writeLua(FieldActorCache.visualPath(0), { schema = FieldActorCache.SCHEMA, spriteId = 7 })
  c:write(FieldActorCache.atlasPath(0), "atlas-bytes")
  Assert.isFalse(FieldActorCache.isReady(c, "m"), "visual file identity must match its index entry")
end

function T.actor_visual_with_malformed_idle_presentation_is_not_ready()
  local cases = {
    { mode = "unknown", cadence = 0 },
    { mode = "static", cadence = 1 },
    { mode = "animated", cadence = 0 },
    { mode = "static", cadence = "0" },
  }
  for _, idlePresentation in ipairs(cases) do
    local c = cache()
    writeApricornActorBundle(c, apricornMetadata(), true, { 0 })
    c:writeLua(FieldActorCache.visualPath(0), {
      schema = FieldActorCache.SCHEMA,
      spriteId = 0,
      render = { kind = "atlas", image = FieldActorCache.atlasPath(0), frameCount = 1 },
      idlePresentation = { mode = idlePresentation.mode, cadence = idlePresentation.cadence },
      directions = validDirections(),
    })
    c:write(FieldActorCache.atlasPath(0), "atlas-bytes")
    Assert.isFalse(FieldActorCache.isReady(c, "m"), "malformed idle presentation must fail readiness")
  end
end

function T.actor_visual_with_malformed_gesture_pose_is_not_ready()
  local c = cache()
  writeApricornActorBundle(c, apricornMetadata(), true, { 0 })
  writeActorVisualWithGestures(c, 0, {
    give = { pose = { frames = {}, loop = false, durationTicks = 1 }, displayOffset = { x = 0, y = 0, z = 1 / 32 } },
  }, 1)
  Assert.isFalse(FieldActorCache.isReady(c, "m"), "empty gesture pose must fail")

  c = cache()
  writeApricornActorBundle(c, apricornMetadata(), true, { 0 })
  writeActorVisualWithGestures(c, 0, {
    give = {
      pose = { frames = { { frameIndex = 2, ticks = 1 } }, loop = false, durationTicks = 1 },
      displayOffset = { x = 0, y = 0, z = 0 },
    },
  }, 1)
  Assert.isFalse(FieldActorCache.isReady(c, "m"), "out-of-range gesture frameIndex must fail")

  c = cache()
  writeApricornActorBundle(c, apricornMetadata(), true, { 0 })
  writeActorVisualWithGestures(c, 0, {
    give = {
      pose = { frames = { { frameIndex = 1, ticks = 0 } }, loop = false, durationTicks = 1 },
      displayOffset = { x = 0, y = 0, z = 0 },
    },
  }, 1)
  Assert.isFalse(FieldActorCache.isReady(c, "m"), "zero-tick gesture pose must fail")

  c = cache()
  writeApricornActorBundle(c, apricornMetadata(), true, { 0 })
  writeActorVisualWithGestures(c, 0, {
    give = {
      pose = { frames = { { frameIndex = 1, ticks = 1 } }, loop = false, durationTicks = 2 },
      displayOffset = { x = 0, y = 0, z = 0 },
    },
  }, 1)
  Assert.isFalse(FieldActorCache.isReady(c, "m"), "duration-mismatch gesture pose must fail")

  c = cache()
  writeApricornActorBundle(c, apricornMetadata(), true, { 0 })
  writeActorVisualWithGestures(c, 0, {
    give = { displayOffset = { x = 0, y = 0, z = 0 } },
  }, 1)
  Assert.isFalse(FieldActorCache.isReady(c, "m"), "missing gesture pose must fail")
end

function T.apricorn_tree_visual_with_source_gestures_is_ready()
  local c = cache()
  writeApricornActorBundle(c, apricornMetadata(), true)
  Assert.isTrue(FieldActorCache.isReady(c, "m"), "source Apricorn tree gestures are valid actor capabilities")
end

function T.apricorn_actor_index_requires_complete_semantic_sprite_metadata()
  local c = cache()
  writeApricornActorBundle(c, nil, true)
  Assert.isFalse(FieldActorCache.isReady(c, "m"), "field actor readiness requires Apricorn source metadata")

  local malformed = {
    apricornMetadata(),
    apricornMetadata(),
    apricornMetadata(),
    apricornMetadata(),
    apricornMetadata(),
  }
  malformed[1].treeSpriteIdByKey.RED_APRICORN = nil
  malformed[2].fruitSpriteIdByKey.PURPLE_APRICORN = 270
  malformed[3].fruitSpriteIdByKey.RED_APRICORN = 277
  malformed[4].depletedTreeSpriteId = 277
  malformed[5].treeSpriteIdByKey.RED_APRICORN = 277
  for _, metadata in ipairs(malformed) do
    c = cache()
    writeApricornActorBundle(c, metadata, true)
    Assert.isFalse(FieldActorCache.isReady(c, "m"), "incomplete or invalid source sprite metadata fails readiness")
  end
end

function T.apricorn_actor_index_requires_source_sprite_files_and_tree_gestures()
  local valid = cache()
  writeApricornActorBundle(valid, apricornMetadata(), true)
  Assert.isTrue(FieldActorCache.isReady(valid, "m"), "complete source Apricorn visuals are ready")

  local missingVisual = cache()
  writeApricornActorBundle(missingVisual, apricornMetadata(), true)
  missingVisual:remove(FieldActorCache.visualPath(276))
  Assert.isFalse(FieldActorCache.isReady(missingVisual, "m"), "every indexed Apricorn fruit visual is required")

  for _, gesture in ipairs({ "apricorn_tree_wiggle", "apricorn_tree_expel" }) do
    local missingGesture = cache()
    writeApricornActorBundle(missingGesture, apricornMetadata(), true)
    local treeVisual = assert(missingGesture:loadLua(FieldActorCache.visualPath(262)))
    treeVisual.gestures[gesture] = nil
    missingGesture:writeLua(FieldActorCache.visualPath(262), treeVisual)
    Assert.isFalse(
      FieldActorCache.isReady(missingGesture, "m"),
      "the depleted tree requires its " .. gesture .. " clip"
    )
  end
end

function T.message_index_with_missing_bank_is_not_ready()
  local c = cache()
  writeMessageIndex(c, { 542 })
  Assert.isFalse(FieldMessageCache.isReady(c), "an indexed bank file is required")
end

function T.message_bank_with_wrong_identity_is_not_ready()
  local c = cache()
  writeMessageIndex(c, { 542 })
  c:write(FieldMessageCache.bankPath(542), messageBank(999))
  Assert.isFalse(FieldMessageCache.isReady(c), "a bank payload must carry the expected bank identity")
end

function T.message_bank_with_truncated_payload_is_not_ready()
  local c = cache()
  writeMessageIndex(c, { 542 })
  c:write(FieldMessageCache.bankPath(542), messageBank(542):getString():sub(1, -2))
  Assert.isFalse(FieldMessageCache.isReady(c), "a truncated bank payload is never ready")
end

function T.message_valid_artifact_is_ready()
  local c = cache()
  writeMessageIndex(c, { 542 })
  c:write(FieldMessageCache.bankPath(542), messageBank(542))
  Assert.isTrue(FieldMessageCache.isReady(c))
end

function T.message_readiness_releases_owned_data_after_bounded_validation()
  local sourceId = "base:message-readiness-lifetime"
  local store = ResidentCache.new("heartgold", sourceId)
  local messages = {}
  for index = 1, 80 do
    messages[index] = { FieldMessageFixture.glyph(0x0141, string.rep("A", 80)), FieldMessageFixture.eos() }
  end
  local valid = FieldMessageFixture.encode(FieldMessageFixture.bank(542, messages))
  local malformed = assert(love.data.newByteData("G4MS" .. string.rep("\0", 256)))
  local borrowed = FieldMessageFixture.encode(FieldMessageFixture.bank(543, { { FieldMessageFixture.eos() } }))
  local entries = {}
  for _, item in ipairs({
    { bankId = 542, data = valid },
    { bankId = 544, data = malformed },
    { bankId = 543, data = borrowed, store = true },
  }) do
    local path = FieldMessageCache.bankPath(item.bankId)
    local packed = ResidentCache.pack(item.data, path)
    if item.store then
      if packed.body ~= item.data then
        packed.body:release()
      end
      packed.body = item.data
      packed.method = 0
      packed.compressedSha256 = (
        love.data.hash("sha256", item.data):gsub(".", function(char)
          return string.format("%02x", string.byte(char))
        end)
      )
    end
    entries[#entries + 1] = {
      path = path,
      body = packed.body,
      size = packed.size,
      method = packed.method,
      unsignedCrc32 = packed.unsignedCrc32,
      compressedSha256 = packed.compressedSha256,
      sourceId = sourceId,
      contentId = "message-readiness-lifetime\0" .. path,
    }
    if packed.method == 8 then
      item.data:release()
    end
  end
  store:commit(store:prepare(entries))
  Assert.equal(
    store:resolveAsset(FieldMessageCache.bankPath(542)).method,
    8,
    "the readiness bank is freshly materialized"
  )
  Assert.equal(
    store:resolveAsset(FieldMessageCache.bankPath(544)).method,
    8,
    "the malformed bank is freshly materialized"
  )
  Assert.equal(
    store:resolveAsset(FieldMessageCache.bankPath(543)).method,
    0,
    "the small bank remains a borrowed STORE body"
  )
  local reader = CacheFs.fromStore(store)
  local realDecompress = love.data.decompress
  local materialized = {}
  love.data.decompress = function(...)
    local data = realDecompress(...)
    materialized[#materialized + 1] = data
    return data
  end
  local function releaseIfLive(data)
    local live = pcall(data.getSize, data)
    if live then
      data:release()
    end
    return live
  end
  local ok, failure = xpcall(function()
    Assert.isTrue(FieldMessageCache.isBankReady(reader, 542), "a valid materialized bank is ready")
    Assert.isFalse(releaseIfLive(materialized[1]), "valid readiness releases its logical Data")
    Assert.isFalse(FieldMessageCache.isBankReady(reader, 544), "recognized malformed bytes are not ready")
    Assert.isFalse(releaseIfLive(materialized[2]), "failed readiness releases its logical Data")
    local body = store:resolveAsset(FieldMessageCache.bankPath(543)).body
    Assert.isTrue(FieldMessageCache.isBankReady(reader, 543), "a valid STORE bank is ready")
    Assert.equal(body:getString(), borrowed:getString(), "the borrowed STORE body keeps its exact bytes")

    local packageReader = {
      resolveAsset = function(_, path)
        return { path = path, size = store:getInfo(path).size, physicalPath = "__package/" .. path }
      end,
      readData = function(_, path)
        return store:readData(path)
      end,
    }
    Assert.isTrue(FieldMessageCache.isBankReady(packageReader, 542), "package readiness keeps the same validation")
    Assert.isFalse(releaseIfLive(materialized[3]), "package readiness releases its owned logical Data")
  end, debug.traceback)
  love.data.decompress = realDecompress
  for _, data in ipairs(materialized) do
    releaseIfLive(data)
  end
  store:close()
  borrowed:release()
  if not ok then
    error(failure, 0)
  end
end

-- Map scene, model descriptors, and neighbor cells

function T.map_scene_with_wrong_schema_is_not_ready()
  local c = cache()
  local scene = mapScene(61)
  scene.schema = "g4-map-scene-v2"
  writeMapScene(c, 61, scene)
  Assert.isFalse(MapAssetCache.isReady(c, 61, "m"), "scene identity must carry the expected schema")
end

function T.map_batch_without_geometry_is_not_ready()
  local c = cache()
  local scene = mapScene(61)
  scene.mapBatches = { { material = 0 } }
  writeMapScene(c, 61, scene)
  Assert.isFalse(MapAssetCache.isReady(c, 61, "m"), "every batch must reference a geometry path")
end

function T.map_neighbor_cell_without_batches_is_not_ready()
  local c = cache()
  local scene = mapScene(61)
  scene.neighbors = { { offsetTilesX = 0, offsetTilesY = 0, offsetTilesZ = 32, materials = {} } }
  writeMapScene(c, 61, scene)
  Assert.isFalse(MapAssetCache.isReady(c, 61, "m"), "neighbor cells must carry batches and materials arrays")
end

function T.map_valid_artifact_is_ready()
  local c = cache()
  writeMapScene(c, 61)
  Assert.isTrue(MapAssetCache.isReady(c, 61, "m"))
end

-- Field-map record collections

function T.current_field_data_requires_a_valid_transition_environment()
  for _, environment in ipairs({ "cave", "outdoors", "building" }) do
    local c = cache()
    writeCurrentFieldRecord(c, 60, environment)
    Assert.isTrue(FieldMapDataCache.isReady(c, 60, "m"), environment)
  end

  for _, case in ipairs({ { value = nil }, { value = "unknown" } }) do
    local c = cache()
    writeCurrentFieldRecord(c, 60, case.value)
    Assert.isFalse(FieldMapDataCache.isReady(c, 60, "m"), "invalid transition environment")
  end
end

function T.field_data_with_partial_events_is_not_ready()
  local c = cache()
  writeFieldRecord(c, 60, { background = {}, objects = {} })
  Assert.isFalse(FieldMapDataCache.isReady(c, 60, "m"), "all four event collections are required")
end

function T.field_data_rejects_objects_without_semantic_movement_types()
  local cases = {
    { movement = nil, xRange = 0, yRange = 0 },
    { movement = 3, xRange = 0, yRange = 0 },
    { movement = 3, movementType = "wander_around", xRange = 0, yRange = 0 },
    { movementType = "3", xRange = 0, yRange = 0 },
    { movementType = "unknown", xRange = 0, yRange = 0 },
  }
  for _, object in ipairs(cases) do
    local c = cache()
    writeFieldObjectRecord(c, object)
    Assert.isFalse(FieldMapDataCache.isReady(c, 60, "m"), "object movement type must be a known semantic string")
  end
end

function T.field_data_valid_artifact_is_ready()
  local c = cache()
  writeFieldRecord(c, 60, { background = {}, objects = {}, warps = {}, coordinates = {} })
  Assert.isTrue(FieldMapDataCache.isReady(c, 60, "m"))
end

function T.field_data_rejects_malformed_init_descriptor_union()
  local c = cache()
  writeFieldRecord(c, 60, { background = {}, objects = {}, warps = {}, coordinates = {} })
  local field = assert(c:loadLua(FieldMapDataCache.fieldPath(60)))
  field.initScripts = { { type = "on_resume", scriptId = "vanilla.hgss.scr_seq.0001.script_000", extra = true } }
  c:writeLua(FieldMapDataCache.fieldPath(60), field)
  Assert.isFalse(FieldMapDataCache.isReady(c, 60, "m"))
end

function T.script_selection_with_wrong_marker_is_not_ready()
  local c = cache()
  writeScriptSelection(c, scriptIndex({}), {})
  Assert.isFalse(ScriptCache.isReady(c, "other"))
end

function T.script_selection_with_a_missing_member_bundle_is_not_ready()
  local c = cache()
  local resources = { { id = "a.b", member = 1, scriptIndex = 0 } }
  writeScriptSelection(c, scriptIndex(resources), {})
  Assert.isFalse(ScriptCache.isReady(c, "m"))

  writeScriptSelection(c, scriptIndex(resources), { [1] = scriptMemberSource("a.b") })
  Assert.isTrue(ScriptCache.isReady(c, "m"))
end

function T.script_selection_with_duplicate_entries_is_not_ready()
  local c = cache()
  local resources = {
    { id = "a.b", member = 1, scriptIndex = 0 },
    { id = "a.b", member = 1, scriptIndex = 0 },
  }
  writeScriptSelection(c, scriptIndex(resources), { [1] = scriptMemberSource("a.b") })
  Assert.isFalse(ScriptCache.isReady(c, "m"), "duplicate index entries are not ready")
end

function T.script_selection_without_member_audio_closure_is_not_ready()
  local c = cache()
  local resources = { { id = "a.b", member = 1, scriptIndex = 0 } }
  local index = scriptIndex(resources)
  index.memberAudioSequences = nil
  writeScriptSelection(c, index, { [1] = scriptMemberSource("a.b") })
  Assert.isFalse(ScriptCache.isReady(c, "m"), "every indexed member requires a published audio closure")
end

function T.script_selection_without_member_asset_needs_is_not_ready()
  local c = cache()
  local resources = { { id = "a.b", member = 1, scriptIndex = 0 } }
  local index = scriptIndex(resources, { ["1"] = {} })
  index.memberAssetNeeds = nil
  writeScriptSelection(c, index, { [1] = scriptMemberSource("a.b") })
  Assert.isFalse(ScriptCache.isReady(c, "m"), "every indexed member requires its published asset needs")
end

function T.script_selection_with_unsorted_member_asset_needs_is_not_ready()
  local c = cache()
  local resources = { { id = "a.b", member = 1, scriptIndex = 0 } }
  writeScriptSelection(c, scriptIndex(resources, nil, { ["1"] = { "field-effect:b", "field-effect:a" } }), {
    [1] = scriptMemberSource("a.b"),
  })
  Assert.isFalse(ScriptCache.isReady(c, "m"), "unsorted needs can never attest a member")
end

function T.script_member_audio_lookup_returns_the_published_closure()
  local index = {
    schema = ScriptCache.INDEX_SCHEMA,
    memberAudioSequences = { ["1"] = { "SEQ_A", "SEQ_B" }, ["7"] = {} },
  }
  Assert.deepEqual(ScriptCache.audioSequencesForMember(index, 1), { "SEQ_A", "SEQ_B" })
  Assert.deepEqual(ScriptCache.audioSequencesForMember(index, 7), {})
  Assert.isNil(ScriptCache.audioSequencesForMember(index, 2))
  Assert.isNil(ScriptCache.audioSequencesForMember({ memberAudioSequences = { ["1"] = { "B", "A" } } }, 1))
  Assert.isNil(ScriptCache.audioSequencesForMember({}, 1))
end

function T.script_member_asset_needs_lookup_returns_the_published_closure()
  local index = {
    schema = ScriptCache.INDEX_SCHEMA,
    memberAssetNeeds = { ["1"] = { "field-effect:a", "field-effect:b" }, ["7"] = {} },
  }
  Assert.deepEqual(ScriptCache.assetNeedsForMember(index, 1), { "field-effect:a", "field-effect:b" })
  Assert.deepEqual(ScriptCache.assetNeedsForMember(index, 7), {})
end

function T.script_member_asset_needs_lookup_reports_a_cause_for_bad_data()
  local index = { memberAssetNeeds = { ["1"] = { "field-effect:b", "field-effect:a" }, ["2"] = { "nocolon" } } }
  for label, args in pairs({
    unknownMember = { index, 9 },
    unsorted = { index, 1 },
    malformedKey = { index, 2 },
    noMapping = { {}, 1 },
    badMemberId = { index, -1 },
  }) do
    local list, cause = ScriptCache.assetNeedsForMember(args[1], args[2])
    Assert.isNil(list, label)
    Assert.isTrue(type(cause) == "string" and cause ~= "", label .. " names its cause")
  end
end

function T.actor_valid_atlas_and_static_renders_are_ready()
  local c = cache()
  writeApricornActorBundle(c, apricornMetadata(), true, { 0 })
  writeActorVisual(c, 0)
  local visual = c:loadLua(FieldActorCache.visualPath(0))
  Assert.isTrue(FieldActorCache.isValidVisual(visual, 0))
  Assert.isTrue(FieldActorCache.isReady(c, "m"), "valid atlas with geometry/polygon/dimensions must be ready")

  c = cache()
  writeApricornActorBundle(c, apricornMetadata(), true, { 1 })
  writeStaticModelVisual(c, 1, {})
  visual = c:loadLua(FieldActorCache.visualPath(1))
  Assert.isTrue(FieldActorCache.isValidVisual(visual, 1))
  Assert.isTrue(FieldActorCache.isReady(c, "m"), "valid static with parts/geometry/polygon must be ready")

  -- direct validation of helpers without cache
  Assert.isTrue(FieldActorCache.isValidVisual({
    schema = FieldActorCache.SCHEMA,
    spriteId = 0,
    render = validAtlasRender(0, 2),
    idlePresentation = { mode = "static", cadence = 0 },
    directions = validDirections(),
    gestures = {},
  }, 0))
  Assert.isTrue(FieldActorCache.isValidVisual({
    schema = FieldActorCache.SCHEMA,
    spriteId = 0,
    render = validStaticRender(0, 1, { validStaticPart(), validStaticPart() }),
    idlePresentation = { mode = "static", cadence = 0 },
    directions = validDirections(),
    gestures = {},
  }, 0))
end

function T.actor_visual_with_malformed_static_render_is_not_ready()
  local function mutateStatic(mutator, label)
    local c = cache()
    writeApricornActorBundle(c, apricornMetadata(), true, { 0 })
    local visual = {
      schema = FieldActorCache.SCHEMA,
      spriteId = 0,
      render = validStaticRender(0, 1),
      idlePresentation = { mode = "static", cadence = 0 },
      directions = validDirections(),
      gestures = {},
    }
    mutator(visual.render)
    c:writeLua(FieldActorCache.visualPath(0), visual)
    c:write(FieldActorCache.atlasPath(0), "atlas-bytes")
    Assert.isFalse(FieldActorCache.isValidVisual(c:loadLua(FieldActorCache.visualPath(0)), 0), label .. " must fail")
    Assert.isFalse(FieldActorCache.isReady(c, "m"), label .. " must fail readiness")
  end

  mutateStatic(function(r)
    r.frameCount = 2
  end, "static frameCount 2")
  mutateStatic(function(r)
    r.frameCount = 0
  end, "static frameCount 0")
  mutateStatic(function(r)
    r.parts = nil
  end, "missing parts")
  mutateStatic(function(r)
    r.parts = {}
  end, "empty parts")
  mutateStatic(function(r)
    r.parts = { named = 1 }
  end, "hash parts")
  mutateStatic(function(r)
    r.frameWidth = nil
  end, "static missing frameWidth")
  mutateStatic(function(r)
    r.frameHeight = nil
  end, "static missing frameHeight")
  mutateStatic(function(r)
    r.image = nil
  end, "static missing image")
end

return { tests = T }
