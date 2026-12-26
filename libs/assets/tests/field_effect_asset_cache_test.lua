-- Field-effect readiness is defined by the strict current index and every
-- generated definition it references.

local Assert = require("tests.support.Assert")
local Contract = require("libs.assets.src.DerivedAssetContract")
local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
local HoOhCinematicParts = require("libs.assets.src.field.HoOhCinematicParts")
local ModelAsset = require("libs.assets.src.model.ModelAsset")

local T = { tests = {} }
local EXPECTED_MARKER = FieldEffectAssetCache.marker("rom", "dep")

local function validModel()
  return {
    schema = ModelAsset.SCHEMA,
    key = "field-effect:warp-entrance",
    kind = "static",
    batches = {
      {
        geometry = "mesh-a",
        cullMode = "back",
        polygonMode = "modulation",
        polygonId = 0,
        translucentDepthWrite = false,
        depthEqual = false,
        polygonAlpha = 31,
        lightMask = 5,
        fogEnabled = false,
      },
    },
    materials = {
      {
        id = 0,
        name = "effect",
        texture = "texture-a",
        textureFormat = 3,
        wrap = { x = "clamp", y = "clamp" },
        flip = { x = false, y = false },
        diffuse = { r = 255, g = 255, b = 255, a = 255 },
        variants = {
          {
            name = "pattern.1",
            texture = "texture-variant",
            width = 1,
            height = 1,
            textureFormat = 3,
            alphaUsage = { hasZero = false, hasPartial = false, hasOpaque = true },
          },
        },
      },
    },
  }
end

local function validDynamicModel()
  return {
    schema = ModelAsset.SCHEMA,
    key = "field-effect:tall-grass",
    kind = "nitro-dynamic",
    dynamic = {
      nodes = { { name = "root" } },
      transformProgram = {},
      batches = {
        {
          id = "draw0",
          drawIndex = 0,
          nodeIndex = 0,
          materialIndex = 0,
          geometry = "grass.mesh",
          cullMode = "back",
          polygonMode = "modulation",
          polygonId = 0,
          translucentDepthWrite = false,
          depthEqual = false,
          polygonAlpha = 31,
          lightMask = 5,
          fogEnabled = false,
        },
      },
    },
    materials = {
      {
        id = 0,
        name = "grass",
        baseColor = { r = 255, g = 255, b = 255, a = 255 },
        alphaMode = "opaque",
        polygonMode = "modulation",
        doubleSided = false,
        polygonAlpha = 31,
        texMtxMode = 0,
        texWidth = 0,
        texHeight = 0,
        wrap = { x = "clamp", y = "clamp" },
        flip = { x = false, y = false },
        diffuse = { r = 255, g = 255, b = 255, a = 255 },
        colors = {
          diffuse = { r = 255, g = 255, b = 255 },
          ambient = { r = 255, g = 255, b = 255 },
          specular = { r = 255, g = 255, b = 255 },
          emission = { r = 0, g = 0, b = 0 },
        },
      },
    },
    animations = {
      {
        id = "grass-animation",
        name = "grass",
        category = "joint",
        kind = "trs",
        frameCount = 4,
        tracks = { { target = 0, targetIndex = 0 } },
        semanticNames = {},
        compiled = {
          anmFlags = 0,
          rotData = { { control = 0, a = 0, b = 0 } },
          pivotData = { { 0, 0, 0, 0, 0 } },
          targets = {
            {
              nodeIndex = 0,
              channels = {
                trans = { x = { source = "model" }, y = { source = "model" }, z = { source = "model" } },
                rot = { source = "curve", rate = 1, limit = 4, storage = "fx16", keys = { 0, 0, 0, 0 } },
                scale = { x = { source = "model" }, y = { source = "model" }, z = { source = "model" } },
              },
            },
          },
        },
      },
    },
  }
end

local function validScriptMoveEffects()
  local models, modelByMove = {}, {}
  local clipCounts = {
    cut = 3,
    rock_smash = 4,
    headbutt = 2,
    sweet_scent = 3,
    waterfall_splash = 2,
    waterfall_loop = 2,
    whirlpool = 1,
    rock_climb_attachment = 0,
    fly_with_follower = 2,
  }
  for _, move in ipairs({
    "cut",
    "rock_smash",
    "headbutt",
    "sweet_scent",
    "waterfall_splash",
    "waterfall_loop",
    "whirlpool",
    "rock_climb_attachment",
    "fly_with_follower",
  }) do
    local clipCount = clipCounts[move]
    local model = validDynamicModel()
    local animations = {}
    for index = 1, clipCount do
      local animation = model.animations[1]
      animations[index] = {
        id = "script-move." .. move .. "." .. (index - 1),
        name = animation.name,
        category = animation.category,
        kind = animation.kind,
        frameCount = animation.frameCount,
        tracks = animation.tracks,
        semanticNames = { "script-move." .. move .. "." .. (index - 1) },
        compiled = animation.compiled,
      }
    end
    model.key = "field-effect:script-move:" .. move
    model.animations = animations
    models[#models + 1] = model
    modelByMove[move] = model.key
  end
  modelByMove.rock_debris = modelByMove.rock_smash
  return { models = models, modelByMove = modelByMove }
end

-- A mechanism prop: one dynamic model carrying its single source clip.
local function validMechanismPropDefinition(key)
  local model = validDynamicModel()
  model.key = "field-effect:" .. key
  return { model = model }
end

-- A mechanism prop the source registers no anim-list record for: one plain
-- static build model, since the mechanism owns all of its motion.
local function validStaticMechanismPropDefinition(key)
  local model = validModel()
  model.key = "field-effect:" .. key
  return { model = model }
end

-- The Rocket hideout's script-driven traps keep every clip their own source
-- records declare: the joint program as a trs clip, and the colour and
-- texture-srt programs as material clips of the same model
-- (sElectricTrapAnims, sPoisonTrapAnims, sRockTrapAnims).
local TRAP_CLIP_KINDS = {
  rocket_trap_electric = { "trs" },
  rocket_trap_poison = { "trs", "color" },
  rocket_trap_rock = { "trs", "color", "texsrt" },
}

local TRAP_MATERIAL_PAYLOADS = {
  color = {
    targets = {
      {
        index = 0,
        name = "grass",
        channels = {
          diffuse = { source = "constant", value = 0x3FFFFFFF },
          ambient = { source = "constant", value = 0 },
          specular = { source = "constant", value = 0 },
          emission = { source = "constant", value = 0 },
          alpha = { source = "constant", value = 0x1F },
        },
      },
    },
  },
  texsrt = {
    targets = {
      {
        index = 0,
        name = "grass",
        channels = {
          transS = { source = "constant", value = 0 },
          transT = { source = "constant", value = 0 },
          rot = { source = "constant", value = 0x10000000 },
          scaleS = { source = "constant", value = 0x1000 },
          scaleT = { source = "constant", value = 0x1000 },
        },
      },
    },
  },
}

local function validTrapDefinition(key, kinds)
  local model = validDynamicModel()
  model.key = "field-effect:" .. key
  local template = model.animations[1]
  model.animations = {}
  for index, kind in ipairs(kinds) do
    local clip = {}
    for field, value in pairs(template) do
      clip[field] = value
    end
    clip.id = key .. ".clip-" .. index
    clip.name = clip.id
    clip.semanticNames = { clip.id }
    if kind ~= "trs" then
      clip.category = "material"
      clip.kind = kind
      clip.tracks = { { target = "grass", targetIndex = 0 } }
      clip.compiled = TRAP_MATERIAL_PAYLOADS[kind]
    end
    model.animations[index] = clip
  end
  return { model = model }
end

local function validReactionModel(selector)
  local model = validDynamicModel()
  model.key = "field-effect:follower-reaction-" .. selector
  local clip = model.animations[1]
  clip.category = "material"
  clip.kind = "pattern"
  clip.tracks = { { target = "grass", targetIndex = 0 } }
  clip.compiled = {
    textureNames = { "reaction.1" },
    paletteNames = { "reaction" },
    targets = {
      {
        index = 0,
        name = "grass",
        rate = 1,
        keys = { { frame = 0, texIdx = 0, plttIdx = 0 } },
      },
    },
  }
  return model
end

local function validCelebiDefinition()
  local model = validDynamicModel()
  model.key = "field-effect:celebi-time-travel"
  local joint = model.animations[1]
  joint.id = "celebi.joint"
  joint.name = "source-joint"
  joint.semanticNames = { "celebi.joint" }
  local pattern = validReactionModel("1").animations[1]
  pattern.id = "celebi.pattern"
  pattern.name = "source-pattern"
  pattern.semanticNames = { "celebi.pattern" }
  local srt = {
    id = "celebi.srt",
    name = "source-srt",
    category = "material",
    kind = "texsrt",
    frameCount = 4,
    tracks = { { target = "grass", targetIndex = 0 } },
    semanticNames = { "celebi.srt" },
    compiled = {
      targets = {
        {
          index = 0,
          name = "grass",
          channels = {
            transS = { source = "constant", value = 0 },
            transT = { source = "constant", value = 0 },
            rot = { source = "constant", value = 0x10000000 },
            scaleS = { source = "constant", value = 0x1000 },
            scaleT = { source = "constant", value = 0x1000 },
          },
        },
      },
    },
  }
  model.animations = { joint, pattern, srt }
  return { model = model }
end

local HOOH_CORE_MODELS = {
  { key = "bellRising", clips = 6 },
  { key = "bellShimmer", clips = 2 },
  { key = "cornerBells", clips = 1 },
  { key = "birdApproach", clips = 3 },
  { key = "wavesEffect", clips = 2 },
}
local HOOH_SHOT_CLIPS = { first = 4, second = 3 }
local LUGIA_MODEL_CLIPS = {
  { key = "eyeGlimmer", clips = 3 },
  { key = "cinematic.lugia.0", clips = 4 },
  { key = "cinematic.lugia.1", clips = 1 },
}

local function hoOhModel(key, clips, idPrefix)
  local model = validDynamicModel()
  model.key = "field-effect:ho-oh-appearance:" .. key
  local template = model.animations[1]
  model.animations = {}
  for clip = 1, clips do
    local animation = {}
    for field, value in pairs(template) do
      animation[field] = value
    end
    animation.id = idPrefix .. "." .. clip
    animation.name = idPrefix .. ".name." .. clip
    animation.semanticNames = { animation.id }
    model.animations[clip] = animation
  end
  return model
end

local function validHoOhParts()
  local parts = {}
  local models, frames = {}, {}
  for index, spec in ipairs(HOOH_CORE_MODELS) do
    models[index] = hoOhModel(spec.key, spec.clips, "hooh." .. spec.key)
    for _, clip in ipairs(models[index].animations) do
      frames[clip.id] = clip.frameCount
    end
  end
  local cinematic = {}
  for shot, clips in pairs(HOOH_SHOT_CLIPS) do
    local variantModels = {}
    cinematic[shot] = {}
    for variant = 0, 2 do
      variantModels[variant + 1] =
        hoOhModel("cinematic." .. shot .. "." .. variant, clips, "hooh.cin." .. shot .. "." .. variant)
      local longest = 0
      for _, clip in ipairs(variantModels[variant + 1].animations) do
        longest = math.max(longest, clip.frameCount)
      end
      cinematic[shot][variant + 1] = longest
    end
    local shared, overlays = HoOhCinematicParts.split(shot, variantModels)
    parts[FieldEffectAssetCache.hoOhCinematicKind(shot)] = shared
    for variant = 0, 2 do
      parts[FieldEffectAssetCache.hoOhCinematicKind(shot, variant)] = overlays[variant + 1]
    end
  end
  parts.ho_oh_appearance = { models = models, clips = { frames = frames, cinematic = cinematic } }
  return parts
end

local function validLugiaDefinition()
  local models = {}
  for index, spec in ipairs(LUGIA_MODEL_CLIPS) do
    local model = validDynamicModel()
    model.key = "field-effect:lugia-appearance:" .. spec.key
    local template = model.animations[1]
    model.animations = {}
    for clip = 1, spec.clips do
      local animation = {}
      for field, value in pairs(template) do
        animation[field] = value
      end
      animation.id = "lugia." .. index .. "." .. clip
      model.animations[clip] = animation
    end
    models[index] = model
  end
  return { models = models }
end

-- The legendary-story scene definitions this family publishes: the model scenes
-- and the montage application.
local function validLegendSceneDefinition(partCount)
  local parts = {}
  for index = 1, partCount do
    local model = validDynamicModel()
    model.key = "field-effect:legend-part-" .. index
    parts[index] = {
      model = model,
      clips = { joint = { ids = { "joint.trs" }, frames = 3, frameCounts = { ["joint.trs"] = 3 } } },
    }
  end
  return { parts = parts }
end

local MONTAGE_TEXTURE = "assets/generated/field/effects/textures/0123456789abcdef.g4im"

local function validArceusDefinition()
  return {
    bgm = "SEQ_GS_E_ARCEUS",
    timeline = { { 12 }, { 6, 0, 58 }, { 0, 2 }, { 19 } },
    layers = {
      [58] = { path = MONTAGE_TEXTURE, width = 256, height = 256 },
    },
    sprite = { path = MONTAGE_TEXTURE, width = 64, height = 64 },
  }
end

local function legendSceneDefinition(kind)
  if kind == "arceus_cinematic" then
    return validArceusDefinition()
  end
  local parts = kind == "legend_wing" and 2
    or kind == "lighthouse_beam" and 1
    or kind == "fuchsia_wall" and 12
    or kind == "viridian_arrow" and 4
    or 3
  return validLegendSceneDefinition(parts)
end

local function isHoOhKind(kind)
  return kind == "ho_oh_appearance" or kind:match("^ho_oh_cinematic_") ~= nil
end

-- The League ending's Hall of Fame machine definition: the ball model with its
-- one source clip, the machine's build model, the six source ball placements and
-- the source 15-frame spacing.
local function hallOfFameDefinition()
  local ballModel = validDynamicModel()
  ballModel.key = "field-effect:hall-of-fame-ball"
  ballModel.animations[1].id = "hf_mb"
  ballModel.animations[1].name = "hf_mb"
  return {
    machineModelMemberId = 38,
    models = { ballModel },
    ballAnimation = "hf_mb",
    ballAnimationFrameCount = 67,
    ballPositions = {
      { role = "northwest", offset = { x = -0.28125, y = 0.75, z = -0.28125 } },
      { role = "northeast", offset = { x = 0.28125, y = 0.75, z = -0.28125 } },
      { role = "west", offset = { x = -0.28125, y = 0.75, z = 0 } },
      { role = "east", offset = { x = 0.28125, y = 0.75, z = 0 } },
      { role = "southwest", offset = { x = -0.28125, y = 0.75, z = 0.28125 } },
      { role = "southeast", offset = { x = 0.28125, y = 0.75, z = 0.28125 } },
    },
    spawnIntervalSourceFrames = 15,
    placementSound = "SEQ_SE_DP_BOWA",
  }
end

local function lanceDepartureFrame(path, duration)
  return {
    path = path or MONTAGE_TEXTURE,
    width = 64,
    height = 64,
    offsetX = -32,
    offsetY = -64,
    duration = duration or 1,
  }
end

local function lanceDepartureDefinition()
  local model = validDynamicModel()
  model.key = "field-effect:lance-departure"
  model.animations[1].id = "lance.departure.joint"
  model.animations[1].name = "lance.departure.joint"
  local function flyTrainer()
    return {
      sequences = {
        [1] = { frames = { lanceDepartureFrame(MONTAGE_TEXTURE, 1) }, playMode = "forward", loopStartFrameIdx = 0 },
        [2] = { frames = { lanceDepartureFrame(MONTAGE_TEXTURE, 1) }, playMode = "forward", loopStartFrameIdx = 0 },
        [3] = { frames = { lanceDepartureFrame(MONTAGE_TEXTURE, 1) }, playMode = "forward", loopStartFrameIdx = 0 },
        [6] = { frames = { lanceDepartureFrame(MONTAGE_TEXTURE, 1) }, playMode = "forward", loopStartFrameIdx = 0 },
      },
    }
  end
  return {
    model = model,
    clipIds = { "lance.departure.joint" },
    trainerSequences = {
      [1] = { frames = { lanceDepartureFrame(MONTAGE_TEXTURE, 1) }, playMode = "forward", loopStartFrameIdx = 0 },
      [3] = { frames = { lanceDepartureFrame(MONTAGE_TEXTURE, 1) }, playMode = "forward", loopStartFrameIdx = 0 },
    },
    flyer = { path = MONTAGE_TEXTURE, width = 64, height = 64, offsetX = -32, offsetY = -32 },
    flyCutIn = {
      trainers = { male = flyTrainer(), female = flyTrainer() },
      flyer = { path = MONTAGE_TEXTURE, width = 64, height = 64, offsetX = -32, offsetY = -32 },
    },
  }
end

local function cache(model, present, marker, omitLifecycle, omitPlacement, extra)
  extra = extra or {}
  local index = {
    schema = extra.indexSchema or Contract.fieldEffects.indexSchema,
    effects = {},
  }
  for _, kind in ipairs({
    "warp_entrance",
    "tall_grass",
    "very_tall_grass",
    "trainer_reveal",
    "apricorn_regrowth",
    "surf_attachment",
    "flash_darkness",
    "script_move_effects",
    "follower_transition",
    "pokemon_center_heal",
    "hall_of_fame_machine",
    "lance_departure",
    "violet_gym_car",
    "azalea_gym_spinarak",
    "ecruteak_gym_candle",
    "blackthorn_gym_platform_wide",
    "blackthorn_gym_platform_narrow",
    "rocket_trap_electric",
    "rocket_trap_poison",
    "rocket_trap_rock",
    "rocket_alarm_overlay",
    "celebi_time_travel",
    "ho_oh_appearance",
    "lugia_appearance",
    "legend_wing",
    "sinjoh_stage",
    "sinjoh_unown",
    "sinjoh_egg",
    "lighthouse_beam",
    "fuchsia_wall",
    "viridian_arrow",
    "arceus_cinematic",
  }) do
    index.effects[kind] = {
      kind = (
        kind == "warp_entrance"
        or kind == "surf_attachment"
        or kind == "flash_darkness"
        or kind:match("^blackthorn_gym_platform_")
      )
          and "model"
        or kind == "script_move_effects" and "script_move_effects"
        or kind == "follower_transition" and "transition"
        or kind == "pokemon_center_heal" and "healing"
        or kind == "hall_of_fame_machine" and "hall_of_fame"
        or kind == "lance_departure" and "lance_departure"
        or kind == "rocket_alarm_overlay" and "overlay"
        or (kind == "celebi_time_travel" or kind == "ho_oh_appearance" or kind == "lugia_appearance") and "cinematic"
        or kind == "arceus_cinematic" and "montage"
        or (kind == "legend_wing" or kind == "sinjoh_stage" or kind == "sinjoh_unown" or kind == "sinjoh_egg" or kind == "lighthouse_beam" or kind == "fuchsia_wall" or kind == "viridian_arrow") and "scene"
        or "animated_model",
      definition = kind,
      path = FieldEffectAssetCache.definitionPath(kind),
    }
  end
  for _, kind in ipairs(FieldEffectAssetCache.hoOhPartKinds()) do
    index.effects[kind] = { kind = "cinematic", definition = kind, path = FieldEffectAssetCache.definitionPath(kind) }
  end
  for selector = 1, 14 do
    local kind = "follower_reaction_" .. selector
    index.effects[kind] = {
      kind = "reaction",
      definition = kind,
      path = FieldEffectAssetCache.definitionPath(kind),
    }
  end
  if extra.omitReaction then
    index.effects.follower_reaction_14 = nil
  end
  if extra.omitTrainerReveal then
    index.effects.trainer_reveal = nil
  end
  if extra.omitKinds ~= nil then
    for _, kind in ipairs(extra.omitKinds) do
      index.effects[kind] = nil
    end
  end
  if extra.extraKind ~= nil then
    index.effects[extra.extraKind] = {
      kind = "model",
      definition = extra.extraKind,
      path = FieldEffectAssetCache.definitionPath(extra.extraKind),
    }
  end
  if extra.entryOverrides ~= nil then
    for kind, entry in pairs(extra.entryOverrides) do
      index.effects[kind] = entry
    end
  end
  -- When extra.unknownLifecycleMode is set, keep the index unchanged;
  -- the definition will have the unknown mode.
  return {
    read = function(_, path)
      return path == FieldEffectAssetCache.markerPath() and (marker or EXPECTED_MARKER) or nil
    end,
    loadLua = function(_, path)
      if path == FieldEffectAssetCache.indexPath() then
        return index
      end
      local kind = path:match("/([^/]+)%.lua$")
      if kind == "warp_entrance" then
        return { model = model, lifetime = extra.warpLifetime or 1, kind = "model" }
      end
      if kind == "surf_attachment" then
        local surfModel = validModel()
        surfModel.key = "field-effect:surf-attachment"
        return {
          model = surfModel,
          kind = "model",
          presentation = {
            initialPlayerOffset = { x = 0, y = 4 / 16, z = 4 / 16 },
            oscillator = { initialY = 1 / 16, minY = 1 / 16, maxY = 4 / 16, stepY = (1 / 4) / 16 },
            playerBaseOffset = { x = 0, y = 4 / 16, z = 4 / 16 },
            attachmentBaseOffset = { x = 0, y = -1 / 16, z = 0 },
            yawDegrees = { north = 180, south = 0, west = 270, east = 90 },
          },
        }
      end
      if kind == "flash_darkness" then
        local darkness = validModel()
        darkness.key = "field-effect:flash-darkness"
        return { model = darkness }
      end
      if kind == "script_move_effects" then
        return extra.scriptMoveEffects or validScriptMoveEffects()
      end
      if kind == "follower_transition" then
        local transition = {
          models = { validModel(), validDynamicModel() },
          lifecycle = { mode = "once", frameCount = 4, preludeTicks = 2 },
          placementOffset = { x = 0, y = 0.375, z = 0 },
        }
        if extra.omitTransitionLifecycle then
          transition.lifecycle = nil
        end
        if extra.omitTransitionPlacement then
          transition.placementOffset = nil
        end
        return transition
      end
      local selector = kind:match("^follower_reaction_(%d+)$")
      if selector then
        local reaction = validReactionModel(selector)
        if extra.malformedReaction and selector == "14" then
          reaction.key = "field-effect:follower-reaction-13"
        end
        return {
          definition = kind,
          model = reaction,
          lifecycle = { mode = "once", frameCount = 4 },
        }
      end
      if kind == "pokemon_center_heal" then
        local ballModel = validDynamicModel()
        ballModel.key = "field-effect:pokemon-center-healing-ball"
        ballModel.animations[1].id = "pc_mb"
        ballModel.animations[1].name = "pc_mb"
        return extra.healingDefinition
          or {
            models = { ballModel },
            anchorModelKey = "indoor:36:anchor",

            machineModelKey = "indoor:37:machine",

            ballAnimation = "pc_mb",
            machineAnimation = "moniter_mb",
            machineAnimationFrameCount = 73,
            ballPositions = {
              { role = "northwest", offset = { x = -0.28125, y = 0.75, z = -0.28125 } },
              { role = "northeast", offset = { x = 0.28125, y = 0.75, z = -0.28125 } },
              { role = "west", offset = { x = -0.28125, y = 0.75, z = 0 } },
              { role = "east", offset = { x = 0.28125, y = 0.75, z = 0 } },
              { role = "southwest", offset = { x = -0.28125, y = 0.75, z = 0.28125 } },
              { role = "southeast", offset = { x = 0.28125, y = 0.75, z = 0.28125 } },
            },
            spawnIntervalSourceFrames = 12,
            placementSound = "SEQ_SE_DP_BOWA",
            fanfare = "SEQ_ME_ASA",
          }
      end
      if kind == "hall_of_fame_machine" then
        return hallOfFameDefinition()
      end
      if kind == "celebi_time_travel" then
        return extra.celebiDefinition or validCelebiDefinition()
      end
      if isHoOhKind(kind) then
        return (extra.hoOhParts or validHoOhParts())[kind]
      end
      if kind == "lugia_appearance" then
        return extra.lugiaDefinition or validLugiaDefinition()
      end
      if kind == "legend_wing" or kind == "sinjoh_stage" or kind == "sinjoh_unown" or kind == "sinjoh_egg" or kind == "lighthouse_beam" or kind == "fuchsia_wall" or kind == "viridian_arrow" then
        if kind == "legend_wing" and extra.legendDefinition ~= nil then
          return extra.legendDefinition
        end
        return legendSceneDefinition(kind)
      end
      if kind == "lance_departure" then
        return extra.lanceDefinition or lanceDepartureDefinition()
      end
      if kind == "arceus_cinematic" then
        return validArceusDefinition()
      end
      if kind == "violet_gym_car" or kind == "azalea_gym_spinarak" or kind == "ecruteak_gym_candle" then
        return validMechanismPropDefinition(kind)
      end
      if kind:match("^blackthorn_gym_platform_") ~= nil then
        return extra.staticPropDefinition or validStaticMechanismPropDefinition(kind)
      end
      if TRAP_CLIP_KINDS[kind] ~= nil then
        return extra.trapDefinition or validTrapDefinition(kind, TRAP_CLIP_KINDS[kind])
      end
      if kind == "rocket_alarm_overlay" then
        return {
          overlay = {
            texture = "assets/generated/field/effects/textures/0123456789abcdef.g4im",
            width = 256,
            height = 256,
          },
        }
      end
      if kind == "trainer_reveal" or kind == "apricorn_regrowth" then
        if extra.unknownLifecycleMode then
          return {
            model = validDynamicModel(),
            kind = "animated_model",
            lifecycle = { mode = "unknown" },
          }
        end
        if extra.malformedOnceFrameCount then
          return {
            model = validDynamicModel(),
            kind = "animated_model",
            lifecycle = { mode = "once", frameCount = 999 },
          }
        end
        local trainerDefinition = {
          model = validDynamicModel(),
          kind = "animated_model",
          lifecycle = { mode = "once", frameCount = 4 },
          placementOffset = { x = 0, y = 0, z = 0.5 },
        }
        if extra.omitTrainerPlacement then
          trainerDefinition.placementOffset = nil
        elseif extra.trainerPlacement ~= nil then
          trainerDefinition.placementOffset = extra.trainerPlacement
        end
        return trainerDefinition
      end
      local definition = {
        model = validDynamicModel(),
        kind = "animated_model",
      }
      if not omitLifecycle then
        definition.lifecycle = { mode = "hold_until_owner_moves", holdFrame = 3 }
      end
      if not omitPlacement then
        definition.placementOffset = { x = 0.25, y = 0, z = -0.5 }
      end
      if extra.missingTrainerReveal and kind == "trainer_reveal" then
        return nil
      end
      return definition
    end,
    exists = function(_, path)
      return present[path] == true or path == MONTAGE_TEXTURE
    end,
  }
end

T.tests["field-move cache readiness includes every scripted and water-effect clip"] = function()
  local definition = validScriptMoveEffects()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  for _, model in ipairs(definition.models) do
    local valid, modelError = pcall(ModelAsset.validate, model)
    Assert.isTrue(valid, tostring(modelError))
  end
  local ready, err = FieldEffectAssetCache.isReady(
    cache(validModel(), present, nil, nil, nil, { scriptMoveEffects = definition }),
    EXPECTED_MARKER
  )
  Assert.isTrue(ready, tostring(err))

  local omittedNoTrackClip = validScriptMoveEffects()
  table.remove(omittedNoTrackClip.models[4].animations, 3)
  ready = FieldEffectAssetCache.isReady(
    cache(validModel(), present, nil, nil, nil, { scriptMoveEffects = omittedNoTrackClip }),
    EXPECTED_MARKER
  )
  Assert.isTrue(ready, "a source animation without tracks may be omitted when the compiled duration is preserved")

  definition.models[4] = nil
  ready = FieldEffectAssetCache.isReady(
    cache(validModel(), present, nil, nil, nil, { scriptMoveEffects = definition }),
    EXPECTED_MARKER
  )
  Assert.isFalse(ready, "a compiled Sweet Scent model is required for production readiness")
end

T.tests["requires all three Celebi clip selectors and their exact semantic bindings"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local definition = validCelebiDefinition()
  local ready, err = FieldEffectAssetCache.isReady(
    cache(validModel(), present, nil, nil, nil, { celebiDefinition = definition }),
    EXPECTED_MARKER
  )
  Assert.isTrue(ready, tostring(err))

  local missingSrt = validCelebiDefinition()
  missingSrt.model.animations[3] = nil
  ready = FieldEffectAssetCache.isReady(
    cache(validModel(), present, nil, nil, nil, { celebiDefinition = missingSrt }),
    EXPECTED_MARKER
  )
  Assert.isFalse(ready)

  local wrongSemantic = validCelebiDefinition()
  wrongSemantic.model.animations[2].semanticNames[1] = "celebi.joint"
  ready = FieldEffectAssetCache.isReady(
    cache(validModel(), present, nil, nil, nil, { celebiDefinition = wrongSemantic }),
    EXPECTED_MARKER
  )
  Assert.isFalse(ready)
end

T.tests["requires the Lugia reveal models with their exact roles"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local ready, err = FieldEffectAssetCache.isReady(
    cache(validModel(), present, nil, nil, nil, { lugiaDefinition = validLugiaDefinition() }),
    EXPECTED_MARKER
  )
  Assert.isTrue(ready, tostring(err))

  local missing = FieldEffectAssetCache.isReady(
    cache(validModel(), present, EXPECTED_MARKER, false, false, { omitKinds = { "lugia_appearance" } }),
    EXPECTED_MARKER
  )
  Assert.isFalse(missing, "a bundle without the Lugia index entry must not be ready")

  local wrongKey = validLugiaDefinition()
  wrongKey.models[2].key = "field-effect:lugia-appearance:cinematic.lugia.9"
  Assert.isFalse(
    FieldEffectAssetCache.isReady(
      cache(validModel(), present, nil, nil, nil, { lugiaDefinition = wrongKey }),
      EXPECTED_MARKER
    ),
    "a Lugia model with the wrong role must not be ready"
  )

  local wrongClips = validLugiaDefinition()
  wrongClips.models[1].animations[3] = nil
  Assert.isFalse(
    FieldEffectAssetCache.isReady(
      cache(validModel(), present, nil, nil, nil, { lugiaDefinition = wrongClips }),
      EXPECTED_MARKER
    ),
    "a Lugia model with the wrong clip count must not be ready"
  )
end

T.tests["accepts the current format and rejects the previous format"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local currentReady, currentErr = FieldEffectAssetCache.isReady(cache(validModel(), present), EXPECTED_MARKER)
  Assert.isTrue(currentReady, tostring(currentErr))

  local staleReady = FieldEffectAssetCache.isReady(
    cache(validModel(), {
      ["mesh-a"] = true,
      ["texture-a"] = true,
      ["texture-variant"] = true,
      ["grass.mesh"] = true,
    }, "field-effect-cache-v14:rom:dep"),
    EXPECTED_MARKER
  )
  Assert.isFalse(staleReady, "the pre-Lugia cache format must not be ready")
  local oldIndexReady = FieldEffectAssetCache.isReady(
    cache(validModel(), {
      ["mesh-a"] = true,
      ["texture-a"] = true,
      ["texture-variant"] = true,
      ["grass.mesh"] = true,
    }, nil, false, false, { indexSchema = "g4-field-effect-index-v3" }),
    EXPECTED_MARKER
  )
  Assert.isFalse(oldIndexReady)
end

T.tests["accepts a complete runtime definition without source metadata"] = function()
  local ready, err = FieldEffectAssetCache.isReady(
    cache(validModel(), {
      ["mesh-a"] = true,
      ["texture-a"] = true,
      ["texture-variant"] = true,
      ["grass.mesh"] = true,
    }),
    EXPECTED_MARKER
  )
  Assert.isTrue(ready, tostring(err))
end

T.tests["rejects a missing referenced asset"] = function()
  local ready =
    FieldEffectAssetCache.isReady(cache(validModel(), { ["mesh-a"] = true, ["grass.mesh"] = true }), EXPECTED_MARKER)
  Assert.isFalse(ready)
end

T.tests["requires each legendary channel's own duration"] = function()
  local definition = legendSceneDefinition("legend_wing")
  definition.parts[1].clips.joint.frameCounts = nil
  local present = { ["mesh-a"] = true, ["texture-a"] = true, ["texture-variant"] = true, ["grass.mesh"] = true }
  Assert.isTrue(
    FieldEffectAssetCache.isReady(
      cache(
        validModel(),
        present,
        EXPECTED_MARKER,
        nil,
        nil,
        { legendDefinition = legendSceneDefinition("legend_wing") }
      ),
      EXPECTED_MARKER
    ),
    "the complete fixture is ready before the channel duration is removed"
  )
  Assert.isFalse(
    FieldEffectAssetCache.isReady(
      cache(validModel(), present, EXPECTED_MARKER, nil, nil, { legendDefinition = definition }),
      EXPECTED_MARKER
    ),
    "a scene without per-channel durations cannot drive independent loop completion"
  )
end

T.tests["requires static mechanism props without a source clip"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local ready, err = FieldEffectAssetCache.isReady(cache(validModel(), present), EXPECTED_MARKER)
  Assert.isTrue(ready, tostring(err))

  local dynamicProp = FieldEffectAssetCache.isReady(
    cache(validModel(), present, EXPECTED_MARKER, false, false, {
      staticPropDefinition = { model = validDynamicModel() },
    }),
    EXPECTED_MARKER
  )
  Assert.isFalse(dynamicProp, "a static mechanism prop must not carry a clipped model")

  local animatedProp = validStaticMechanismPropDefinition("blackthorn_gym_platform_wide")
  animatedProp.model.animations = { { id = "platform.clip" } }
  local animatedReady = FieldEffectAssetCache.isReady(
    cache(validModel(), present, EXPECTED_MARKER, false, false, { staticPropDefinition = animatedProp }),
    EXPECTED_MARKER
  )
  Assert.isFalse(animatedReady, "a static mechanism prop must not publish an animation list")
end

T.tests["requires every source clip of a script-driven trap"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local ready, err = FieldEffectAssetCache.isReady(cache(validModel(), present), EXPECTED_MARKER)
  Assert.isTrue(ready, tostring(err))

  local clip = validTrapDefinition("rocket_trap_poison", TRAP_CLIP_KINDS.rocket_trap_poison)
  clip.model.animations = {}
  local readyWithoutClips = FieldEffectAssetCache.isReady(
    cache(validModel(), present, EXPECTED_MARKER, false, false, { trapDefinition = clip }),
    EXPECTED_MARKER
  )
  Assert.isFalse(readyWithoutClips, "a trap without its source clips must not read ready")
end

T.tests["requires all source reaction resources with matching semantic identities"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local missing = FieldEffectAssetCache.isReady(
    cache(validModel(), present, EXPECTED_MARKER, false, false, { omitReaction = true }),
    EXPECTED_MARKER
  )
  Assert.isFalse(missing, "each compiled reaction must be indexed")
  local malformed = FieldEffectAssetCache.isReady(
    cache(validModel(), present, EXPECTED_MARKER, false, false, { malformedReaction = true }),
    EXPECTED_MARKER
  )
  Assert.isFalse(malformed, "reaction definition key must match its cache resource")
end

T.tests["rejects grass definitions missing lifecycle metadata"] = function()
  local ready = FieldEffectAssetCache.isReady(
    cache(validModel(), {
      ["mesh-a"] = true,
      ["texture-a"] = true,
      ["texture-variant"] = true,
      ["grass.mesh"] = true,
    }, EXPECTED_MARKER, true, false),
    EXPECTED_MARKER
  )
  Assert.isFalse(ready)
end

T.tests["rejects grass definitions missing placement metadata"] = function()
  local ready = FieldEffectAssetCache.isReady(
    cache(validModel(), {
      ["mesh-a"] = true,
      ["texture-a"] = true,
      ["texture-variant"] = true,
      ["grass.mesh"] = true,
    }, EXPECTED_MARKER, false, true),
    EXPECTED_MARKER
  )
  Assert.isFalse(ready)
end

T.tests["rejects missing trainer reveal"] = function()
  local ready = FieldEffectAssetCache.isReady(
    cache(validModel(), {
      ["mesh-a"] = true,
      ["texture-a"] = true,
      ["texture-variant"] = true,
      ["grass.mesh"] = true,
    }, EXPECTED_MARKER, false, false, { omitTrainerReveal = true }),
    EXPECTED_MARKER
  )
  Assert.isFalse(ready)
end

-- The departure's two trainer sequences are required states of one sprite:
-- a missing or malformed pickup sequence never passes the asset gate, and a
-- a G4IM raster referenced only by sequence 3 is still a hard readiness dependency.
T.tests["rejects lance departure sequences missing or exclusive to sequence 3"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local EXCLUSIVE = "assets/generated/field/effects/textures/aaaaaaaaaaaaaaaa.g4im"
  local function definitionWith(mutator)
    local definition = lanceDepartureDefinition()
    definition.trainerSequences[3].frames = { lanceDepartureFrame(EXCLUSIVE, 3) }
    mutator(definition)
    return definition
  end
  local function readyWith(definition, presentOverride)
    return FieldEffectAssetCache.isReady(
      cache(validModel(), presentOverride or present, EXPECTED_MARKER, false, false, { lanceDefinition = definition }),
      EXPECTED_MARKER
    )
  end
  Assert.isFalse(readyWith(definitionWith(function(definition)
    definition.trainerSequences[3] = nil
  end)), "a missing pickup sequence is not ready")
  Assert.isFalse(readyWith(definitionWith(function(definition)
    definition.trainerSequences[3].frames = {}
  end)), "an empty pickup sequence is not ready")
  Assert.isFalse(readyWith(definitionWith(function(definition)
    definition.trainerSequences[3].frames[1].duration = -1
  end)), "an invalid pickup duration is not ready")
  Assert.isFalse(readyWith(definitionWith(function(definition)
    definition.trainerSequences[3].frames[1].path = "assets/generated/field/effects/textures/zzz.g4im"
  end)), "an invalid pickup path is not ready")
  -- The exclusive raster exists only for the valid case: without it the bundle
  -- is not ready even though sequence 1 is complete.
  Assert.isFalse(
    readyWith(definitionWith(function() end)),
    "a pickup raster absent from the bundle is not ready"
  )
  local withExclusive = {}
  for key, value in pairs(present) do
    withExclusive[key] = value
  end
  withExclusive[EXCLUSIVE] = true
  local ready, err = readyWith(definitionWith(function() end), withExclusive)
  Assert.isTrue(ready, "the complete two-sequence bundle is ready: " .. tostring(err))
end

T.tests["rejects unknown lifecycle mode"] = function()
  local ready = FieldEffectAssetCache.isReady(
    cache(validModel(), {
      ["mesh-a"] = true,
      ["texture-a"] = true,
      ["texture-variant"] = true,
      ["grass.mesh"] = true,
    }, EXPECTED_MARKER, false, false, { unknownLifecycleMode = true }),
    EXPECTED_MARKER
  )
  Assert.isFalse(ready)
end

T.tests["rejects malformed one-shot frame count"] = function()
  local ready = FieldEffectAssetCache.isReady(
    cache(validModel(), {
      ["mesh-a"] = true,
      ["texture-a"] = true,
      ["texture-variant"] = true,
      ["grass.mesh"] = true,
    }, EXPECTED_MARKER, false, false, { malformedOnceFrameCount = true }),
    EXPECTED_MARKER
  )
  Assert.isFalse(ready)
end

T.tests["accepts trainer reveal with the normalized source placement"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local ready, err = FieldEffectAssetCache.isReady(
    cache(validModel(), present, EXPECTED_MARKER, false, false, {
      trainerPlacement = { x = 0, y = 0, z = 0.5 },
    }),
    EXPECTED_MARKER
  )
  Assert.isTrue(ready, tostring(err))
end

T.tests["rejects trainer reveal with missing or malformed placement"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local missing = FieldEffectAssetCache.isReady(
    cache(validModel(), present, EXPECTED_MARKER, false, false, { omitTrainerPlacement = true }),
    EXPECTED_MARKER
  )
  Assert.isFalse(missing, "trainer reveal without placement must not be ready")
  local malformed = FieldEffectAssetCache.isReady(
    cache(validModel(), present, EXPECTED_MARKER, false, false, {
      trainerPlacement = { x = 0, y = 0, z = 0 / 0 },
    }),
    EXPECTED_MARKER
  )
  Assert.isFalse(malformed, "trainer reveal with non-finite placement must not be ready")
end

local SURF_MARKER = EXPECTED_MARKER
local SURF_INDEX_SCHEMA = Contract.fieldEffects.indexSchema
T.tests["requires the complete generated Pokémon Center healing definition"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local ready, err = FieldEffectAssetCache.isReady(cache(validModel(), present), EXPECTED_MARKER)
  Assert.isTrue(ready, tostring(err))

  local incomplete = {
    models = { validDynamicModel() },
    anchorModelKey = "indoor:36:anchor",

    machineModelKey = "indoor:37:machine",

    ballAnimation = "pc_mb",
    machineAnimation = "moniter_mb",
    machineAnimationFrameCount = 73,
    ballPositions = {},
    spawnIntervalSourceFrames = 12,
    placementSound = "SEQ_SE_DP_BOWA",
    fanfare = "SEQ_ME_ASA",
  }
  local missingRole = FieldEffectAssetCache.isReady(
    cache(validModel(), present, EXPECTED_MARKER, false, false, { healingDefinition = incomplete }),
    EXPECTED_MARKER
  )
  Assert.isFalse(missingRole, "healing readiness requires every ordered retail ball position")

  incomplete.sourceMemberId = 107
  local sourceLeak = FieldEffectAssetCache.isReady(
    cache(validModel(), present, EXPECTED_MARKER, false, false, { healingDefinition = incomplete }),
    EXPECTED_MARKER
  )
  Assert.isFalse(sourceLeak, "runtime definition must not publish physical source identities")
end

local function validSurfModel()
  local model = validModel()
  model.key = "field-effect:surf-attachment"
  return model
end

local function validSurfPresentation()
  return {
    initialPlayerOffset = { x = 0, y = 4 / 16, z = 4 / 16 },
    oscillator = { initialY = 1 / 16, minY = 1 / 16, maxY = 4 / 16, stepY = (1 / 4) / 16 },
    playerBaseOffset = { x = 0, y = 4 / 16, z = 4 / 16 },
    attachmentBaseOffset = { x = 0, y = -1 / 16, z = 0 },
    yawDegrees = { north = 180, south = 0, west = 270, east = 90 },
  }
end

local function validSurfDefinition()
  return { model = validSurfModel(), kind = "model", presentation = validSurfPresentation() }
end

local function surfCache(surfDefinition, mutateIndex)
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local index = {
    schema = SURF_INDEX_SCHEMA,
    effects = {
      warp_entrance = {
        kind = "model",
        definition = "warp_entrance",
        path = FieldEffectAssetCache.definitionPath("warp_entrance"),
      },
      tall_grass = {
        kind = "animated_model",
        definition = "tall_grass",
        path = FieldEffectAssetCache.definitionPath("tall_grass"),
      },
      very_tall_grass = {
        kind = "animated_model",
        definition = "very_tall_grass",
        path = FieldEffectAssetCache.definitionPath("very_tall_grass"),
      },
      trainer_reveal = {
        kind = "animated_model",
        definition = "trainer_reveal",
        path = FieldEffectAssetCache.definitionPath("trainer_reveal"),
      },
      apricorn_regrowth = {
        kind = "animated_model",
        definition = "apricorn_regrowth",
        path = FieldEffectAssetCache.definitionPath("apricorn_regrowth"),
      },
      surf_attachment = {
        kind = "model",
        definition = "surf_attachment",
        path = FieldEffectAssetCache.definitionPath("surf_attachment"),
      },
      flash_darkness = {
        kind = "model",
        definition = "flash_darkness",
        path = FieldEffectAssetCache.definitionPath("flash_darkness"),
      },
      script_move_effects = {
        kind = "script_move_effects",
        definition = "script_move_effects",
        path = FieldEffectAssetCache.definitionPath("script_move_effects"),
      },
      follower_transition = {
        kind = "transition",
        definition = "follower_transition",
        path = FieldEffectAssetCache.definitionPath("follower_transition"),
      },
      pokemon_center_heal = {
        kind = "healing",
        definition = "pokemon_center_heal",
        path = FieldEffectAssetCache.definitionPath("pokemon_center_heal"),
      },
      hall_of_fame_machine = {
        kind = "hall_of_fame",
        definition = "hall_of_fame_machine",
        path = FieldEffectAssetCache.definitionPath("hall_of_fame_machine"),
      },
      violet_gym_car = {
        kind = "animated_model",
        definition = "violet_gym_car",
        path = FieldEffectAssetCache.definitionPath("violet_gym_car"),
      },
      azalea_gym_spinarak = {
        kind = "animated_model",
        definition = "azalea_gym_spinarak",
        path = FieldEffectAssetCache.definitionPath("azalea_gym_spinarak"),
      },
      ecruteak_gym_candle = {
        kind = "animated_model",
        definition = "ecruteak_gym_candle",
        path = FieldEffectAssetCache.definitionPath("ecruteak_gym_candle"),
      },
      blackthorn_gym_platform_wide = {
        kind = "model",
        definition = "blackthorn_gym_platform_wide",
        path = FieldEffectAssetCache.definitionPath("blackthorn_gym_platform_wide"),
      },
      blackthorn_gym_platform_narrow = {
        kind = "model",
        definition = "blackthorn_gym_platform_narrow",
        path = FieldEffectAssetCache.definitionPath("blackthorn_gym_platform_narrow"),
      },
      rocket_trap_electric = {
        kind = "animated_model",
        definition = "rocket_trap_electric",
        path = FieldEffectAssetCache.definitionPath("rocket_trap_electric"),
      },
      rocket_trap_poison = {
        kind = "animated_model",
        definition = "rocket_trap_poison",
        path = FieldEffectAssetCache.definitionPath("rocket_trap_poison"),
      },
      rocket_trap_rock = {
        kind = "animated_model",
        definition = "rocket_trap_rock",
        path = FieldEffectAssetCache.definitionPath("rocket_trap_rock"),
      },
      rocket_alarm_overlay = {
        kind = "overlay",
        definition = "rocket_alarm_overlay",
        path = FieldEffectAssetCache.definitionPath("rocket_alarm_overlay"),
      },
      celebi_time_travel = {
        kind = "cinematic",
        definition = "celebi_time_travel",
        path = FieldEffectAssetCache.definitionPath("celebi_time_travel"),
      },
      ho_oh_appearance = {
        kind = "cinematic",
        definition = "ho_oh_appearance",
        path = FieldEffectAssetCache.definitionPath("ho_oh_appearance"),
      },
      lugia_appearance = {
        kind = "cinematic",
        definition = "lugia_appearance",
        path = FieldEffectAssetCache.definitionPath("lugia_appearance"),
      },
      legend_wing = {
        kind = "scene",
        definition = "legend_wing",
        path = FieldEffectAssetCache.definitionPath("legend_wing"),
      },
      sinjoh_stage = {
        kind = "scene",
        definition = "sinjoh_stage",
        path = FieldEffectAssetCache.definitionPath("sinjoh_stage"),
      },
      sinjoh_unown = {
        kind = "scene",
        definition = "sinjoh_unown",
        path = FieldEffectAssetCache.definitionPath("sinjoh_unown"),
      },
      sinjoh_egg = {
        kind = "scene",
        definition = "sinjoh_egg",
        path = FieldEffectAssetCache.definitionPath("sinjoh_egg"),
      },
      lighthouse_beam = {
        kind = "scene",
        definition = "lighthouse_beam",
        path = FieldEffectAssetCache.definitionPath("lighthouse_beam"),
      },
      fuchsia_wall = {
        kind = "scene",
        definition = "fuchsia_wall",
        path = FieldEffectAssetCache.definitionPath("fuchsia_wall"),
      },
      viridian_arrow = {
        kind = "scene",
        definition = "viridian_arrow",
        path = FieldEffectAssetCache.definitionPath("viridian_arrow"),
      },
      lance_departure = {
        kind = "lance_departure",
        definition = "lance_departure",
        path = FieldEffectAssetCache.definitionPath("lance_departure"),
      },
      arceus_cinematic = {
        kind = "montage",
        definition = "arceus_cinematic",
        path = FieldEffectAssetCache.definitionPath("arceus_cinematic"),
      },
    },
  }
  for _, kind in ipairs(FieldEffectAssetCache.hoOhPartKinds()) do
    index.effects[kind] = { kind = "cinematic", definition = kind, path = FieldEffectAssetCache.definitionPath(kind) }
  end
  for selector = 1, 14 do
    local kind = "follower_reaction_" .. selector
    index.effects[kind] = {
      kind = "reaction",
      definition = kind,
      path = FieldEffectAssetCache.definitionPath(kind),
    }
  end
  if mutateIndex ~= nil then
    mutateIndex(index)
  end
  return {
    read = function(_, path)
      return path == FieldEffectAssetCache.markerPath() and SURF_MARKER or nil
    end,
    loadLua = function(_, path)
      if path == FieldEffectAssetCache.indexPath() then
        return index
      end
      local kind = path:match("/([^/]+)%.lua$")
      if kind == "warp_entrance" then
        return { model = validModel(), lifetime = 1, kind = "model" }
      end
      if kind == "surf_attachment" then
        return surfDefinition
      end
      if kind == "flash_darkness" then
        local darkness = validModel()
        darkness.key = "field-effect:flash-darkness"
        return { model = darkness }
      end
      if kind == "script_move_effects" then
        return validScriptMoveEffects()
      end
      if kind == "celebi_time_travel" then
        return validCelebiDefinition()
      end
      if isHoOhKind(kind) then
        return validHoOhParts()[kind]
      end
      if kind == "lugia_appearance" then
        return validLugiaDefinition()
      end
      if kind == "legend_wing" or kind == "sinjoh_stage" or kind == "sinjoh_unown" or kind == "sinjoh_egg" or kind == "lighthouse_beam" or kind == "fuchsia_wall" or kind == "viridian_arrow" then
        return legendSceneDefinition(kind)
      end
      if kind == "lance_departure" then
        return lanceDepartureDefinition()
      end
      if kind == "arceus_cinematic" then
        return validArceusDefinition()
      end
      if kind == "follower_transition" then
        return {
          models = { validModel(), validDynamicModel() },
          lifecycle = { mode = "once", frameCount = 4, preludeTicks = 2 },
          placementOffset = { x = 0, y = 0.375, z = 0 },
        }
      end
      local selector = kind:match("^follower_reaction_(%d+)$")
      if selector then
        local reaction = validReactionModel(selector)
        return {
          definition = kind,
          model = reaction,
          lifecycle = { mode = "once", frameCount = 4 },
        }
      end
      if kind == "hall_of_fame_machine" then
        return hallOfFameDefinition()
      end
      if kind == "pokemon_center_heal" then
        local ballModel = validDynamicModel()
        ballModel.animations[1].id = "pc_mb"
        ballModel.animations[1].name = "pc_mb"
        return {
          models = { ballModel },
          anchorModelKey = "indoor:36:anchor",

          machineModelKey = "indoor:37:machine",

          ballAnimation = "pc_mb",
          machineAnimation = "moniter_mb",
          machineAnimationFrameCount = 73,
          ballPositions = {
            { role = "northwest", offset = { x = -0.28125, y = 0.75, z = -0.28125 } },
            { role = "northeast", offset = { x = 0.28125, y = 0.75, z = -0.28125 } },
            { role = "west", offset = { x = -0.28125, y = 0.75, z = 0 } },
            { role = "east", offset = { x = 0.28125, y = 0.75, z = 0 } },
            { role = "southwest", offset = { x = -0.28125, y = 0.75, z = 0.28125 } },
            { role = "southeast", offset = { x = 0.28125, y = 0.75, z = 0.28125 } },
          },
          spawnIntervalSourceFrames = 12,
          placementSound = "SEQ_SE_DP_BOWA",
          fanfare = "SEQ_ME_ASA",
        }
      end
      if kind == "violet_gym_car" or kind == "azalea_gym_spinarak" or kind == "ecruteak_gym_candle" then
        return validMechanismPropDefinition(kind)
      end
      if kind:match("^blackthorn_gym_platform_") ~= nil then
        return validStaticMechanismPropDefinition(kind)
      end
      if TRAP_CLIP_KINDS[kind] ~= nil then
        return validTrapDefinition(kind, TRAP_CLIP_KINDS[kind])
      end
      if kind == "rocket_alarm_overlay" then
        return {
          overlay = {
            texture = "assets/generated/field/effects/textures/0123456789abcdef.g4im",
            width = 256,
            height = 256,
          },
        }
      end
      if kind == "trainer_reveal" or kind == "apricorn_regrowth" then
        return {
          model = validDynamicModel(),
          kind = "animated_model",
          lifecycle = { mode = "once", frameCount = 4 },
          placementOffset = { x = 0, y = 0, z = 0.5 },
        }
      end
      if kind == "tall_grass" or kind == "very_tall_grass" then
        return {
          model = validDynamicModel(),
          kind = "animated_model",
          lifecycle = { mode = "hold_until_owner_moves", holdFrame = 3 },
          placementOffset = { x = 0.25, y = 0, z = -0.5 },
        }
      end
      error("unexpected field-effect cache path " .. path)
    end,
    exists = function(_, path)
      return present[path] == true or path == MONTAGE_TEXTURE
    end,
  }
end

T.tests["requires the surf attachment with normalized presentation"] = function()
  local ready, err = FieldEffectAssetCache.isReady(surfCache(validSurfDefinition()), SURF_MARKER)
  Assert.isTrue(ready, tostring(err))
end

T.tests["rejects a field-effect bundle without the surf attachment"] = function()
  local missingEntry = FieldEffectAssetCache.isReady(
    surfCache(validSurfDefinition(), function(index)
      index.effects.surf_attachment = nil
    end),
    SURF_MARKER
  )
  Assert.isFalse(missingEntry, "a bundle without the surf index entry must not be ready")
  local missingDefinition = FieldEffectAssetCache.isReady(surfCache(nil), SURF_MARKER)
  Assert.isFalse(missingDefinition, "a bundle without the surf definition must not be ready")
end

T.tests["rejects a surf attachment without a static model"] = function()
  local definition = validSurfDefinition()
  definition.model.kind = "nitro-dynamic"
  local ready = FieldEffectAssetCache.isReady(surfCache(definition), SURF_MARKER)
  Assert.isFalse(ready, "surf attachment must be a static model")
end

T.tests["rejects malformed surf oscillator bounds and steps"] = function()
  local function readyWithOscillator(oscillator)
    local definition = validSurfDefinition()
    definition.presentation.oscillator = oscillator
    return FieldEffectAssetCache.isReady(surfCache(definition), SURF_MARKER)
  end
  Assert.isFalse(
    readyWithOscillator({ initialY = 1 / 16, minY = 1 / 16, maxY = 4 / 16, stepY = 0 }),
    "a zero oscillator step must not be ready"
  )
  Assert.isFalse(
    readyWithOscillator({ initialY = 1 / 16, minY = 1 / 16, maxY = 4 / 16, stepY = -0.015625 }),
    "a negative oscillator step must not be ready"
  )
  Assert.isFalse(
    readyWithOscillator({ initialY = 1 / 16, minY = 4 / 16, maxY = 1 / 16, stepY = (1 / 4) / 16 }),
    "inverted oscillator bounds must not be ready"
  )
  Assert.isFalse(
    readyWithOscillator({ initialY = 0 / 0, minY = 1 / 16, maxY = 4 / 16, stepY = (1 / 4) / 16 }),
    "a non-finite oscillator bound must not be ready"
  )
end

T.tests["rejects a surf attachment with incomplete facing yaw"] = function()
  local definition = validSurfDefinition()
  definition.presentation.yawDegrees.east = nil
  local ready = FieldEffectAssetCache.isReady(surfCache(definition), SURF_MARKER)
  Assert.isFalse(ready, "surf attachment must yaw for all four facings")
end

T.tests["rejects non-finite surf offsets"] = function()
  local notANumber = validSurfDefinition()
  notANumber.presentation.initialPlayerOffset.y = 0 / 0
  Assert.isFalse(
    FieldEffectAssetCache.isReady(surfCache(notANumber), SURF_MARKER),
    "surf attachment with a NaN offset must not be ready"
  )
  local infinite = validSurfDefinition()
  infinite.presentation.attachmentBaseOffset.y = math.huge
  Assert.isFalse(
    FieldEffectAssetCache.isReady(surfCache(infinite), SURF_MARKER),
    "surf attachment with an infinite offset must not be ready"
  )
end

T.tests["rejects the transition without lifecycle or placement metadata"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local missingLifecycle = FieldEffectAssetCache.isReady(
    cache(validModel(), present, EXPECTED_MARKER, false, false, { omitTransitionLifecycle = true }),
    EXPECTED_MARKER
  )
  Assert.isFalse(missingLifecycle, "the transition without lifecycle metadata must not be ready")
  local missingPlacement = FieldEffectAssetCache.isReady(
    cache(validModel(), present, EXPECTED_MARKER, false, false, { omitTransitionPlacement = true }),
    EXPECTED_MARKER
  )
  Assert.isFalse(missingPlacement, "the transition without placement metadata must not be ready")
end

T.tests["rejects individually omitted effect kinds without staging partial state"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local omitted = {
    "warp_entrance",
    "flash_darkness",
    "tall_grass",
    "follower_reaction_7",
    "follower_transition",
    "pokemon_center_heal",
  }
  for _, kind in ipairs(omitted) do
    local ready = FieldEffectAssetCache.isReady(
      cache(validModel(), present, EXPECTED_MARKER, false, false, { omitKinds = { kind } }),
      EXPECTED_MARKER
    )
    Assert.isFalse(ready, "omitting " .. kind .. " must not be ready")
  end
  local restored, restoredErr = FieldEffectAssetCache.isReady(cache(validModel(), present), EXPECTED_MARKER)
  Assert.isTrue(restored, tostring(restoredErr))
end

T.tests["rejects a non-positive or non-finite warp lifetime"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local function readyWithWarpLifetime(lifetime)
    return FieldEffectAssetCache.isReady(
      cache(validModel(), present, EXPECTED_MARKER, false, false, { warpLifetime = lifetime }),
      EXPECTED_MARKER
    )
  end
  Assert.isFalse(readyWithWarpLifetime(0), "a zero warp lifetime must not be ready")
  Assert.isFalse(readyWithWarpLifetime(-2), "a negative warp lifetime must not be ready")
  Assert.isFalse(readyWithWarpLifetime(0 / 0), "a non-numeric warp lifetime must not be ready")
end

T.tests["rejects an extra undeclared effect kind"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local ready = FieldEffectAssetCache.isReady(
    cache(validModel(), present, EXPECTED_MARKER, false, false, { extraKind = "follower_reaction_15" }),
    EXPECTED_MARKER
  )
  Assert.isFalse(ready, "a reaction beyond the published fourteen must not be ready")
end

T.tests["rejects mismatched or duplicated index entries"] = function()
  local present = {
    ["mesh-a"] = true,
    ["texture-a"] = true,
    ["texture-variant"] = true,
    ["grass.mesh"] = true,
  }
  local function readyWithEntry(kind, entry)
    return FieldEffectAssetCache.isReady(
      cache(validModel(), present, EXPECTED_MARKER, false, false, { entryOverrides = { [kind] = entry } }),
      EXPECTED_MARKER
    )
  end
  local function entryFor(kind, entryKind, definition, path)
    return {
      kind = entryKind,
      definition = definition,
      path = path or FieldEffectAssetCache.definitionPath(kind),
    }
  end
  Assert.isFalse(
    readyWithEntry("tall_grass", entryFor("tall_grass", "model", "tall_grass")),
    "a grass entry with the wrong entry kind must not be ready"
  )
  Assert.isFalse(
    readyWithEntry("tall_grass", entryFor("tall_grass", "animated_model", "very_tall_grass")),
    "a grass entry pointing at another definition must not be ready"
  )
  Assert.isFalse(
    readyWithEntry(
      "tall_grass",
      entryFor("tall_grass", "animated_model", "tall_grass", FieldEffectAssetCache.definitionPath("very_tall_grass"))
    ),
    "a grass entry with the wrong definition path must not be ready"
  )
  Assert.isFalse(
    readyWithEntry(
      "very_tall_grass",
      entryFor("very_tall_grass", "animated_model", "tall_grass", FieldEffectAssetCache.definitionPath("tall_grass"))
    ),
    "a duplicated definition reference must not be ready"
  )
  Assert.isFalse(
    readyWithEntry("follower_transition", entryFor("follower_transition", "reaction", "follower_transition")),
    "a transition entry with the wrong entry kind must not be ready"
  )
  Assert.isFalse(
    readyWithEntry("follower_reaction_3", entryFor("follower_reaction_3", "transition", "follower_reaction_3")),
    "a reaction entry with the wrong entry kind must not be ready"
  )
end

local PRESENT = {
  ["mesh-a"] = true,
  ["texture-a"] = true,
  ["texture-variant"] = true,
  ["grass.mesh"] = true,
}

local function readyWithHoOhParts(parts)
  return FieldEffectAssetCache.isReady(
    cache(validModel(), PRESENT, nil, nil, nil, { hoOhParts = parts }),
    EXPECTED_MARKER
  )
end

T.tests["the published Ho-Oh parts make the cache ready"] = function()
  local ready, err = readyWithHoOhParts(validHoOhParts())
  Assert.isTrue(ready, tostring(err))
  Assert.equal(#FieldEffectAssetCache.hoOhPartKinds(), 8, "two shots, each with a shared part and three variants")
end

T.tests["requires every Ho-Oh part"] = function()
  for _, kind in ipairs(FieldEffectAssetCache.hoOhPartKinds()) do
    local parts = validHoOhParts()
    parts[kind] = nil
    Assert.isFalse(readyWithHoOhParts(parts), kind .. " is required")
  end
end

T.tests["rejects Ho-Oh parts that do not describe their shot"] = function()
  local variantKey = FieldEffectAssetCache.hoOhCinematicKind("first", 1)
  local sharedKey = FieldEffectAssetCache.hoOhCinematicKind("second")
  local parts = validHoOhParts()
  parts[variantKey].key = "field-effect:ho-oh-appearance:cinematic.first.2"
  Assert.isFalse(readyWithHoOhParts(parts), "a variant overlay keeps its own key")
  parts = validHoOhParts()
  parts[sharedKey].animations[3] = nil
  Assert.isFalse(readyWithHoOhParts(parts), "a shared part keeps the shot's clip count")
  parts = validHoOhParts()
  parts[FieldEffectAssetCache.hoOhCinematicKind("first", 0)].clipStrings[1] = nil
  Assert.isFalse(readyWithHoOhParts(parts), "an overlay keeps one string record per shared clip")
  parts = validHoOhParts()
  parts.ho_oh_appearance.clips.frames["hooh.bellRising.1"] = 999
  Assert.isFalse(readyWithHoOhParts(parts), "the clip summary matches the core models")
  parts = validHoOhParts()
  parts.ho_oh_appearance.clips.cinematic.second = { 1, 2 }
  Assert.isFalse(readyWithHoOhParts(parts), "the summary carries all three variants of each shot")
  parts = validHoOhParts()
  parts.ho_oh_appearance.models[6] = parts.ho_oh_appearance.models[1]
  Assert.isFalse(readyWithHoOhParts(parts), "the core holds exactly the five non-cinematic models")
end

local function partsCacheFs(parts)
  return {
    loadLua = function(_, path)
      local kind = path:match("/([^/]+)%.lua$")
      return parts[kind]
    end,
  }
end

T.tests["loads the Ho-Oh core record"] = function()
  local parts = validHoOhParts()
  Assert.deepEqual(FieldEffectAssetCache.loadHoOhCore(partsCacheFs(parts)), parts.ho_oh_appearance)
end

T.tests["reassembles one Ho-Oh cinematic variant to its full model"] = function()
  local fs = partsCacheFs(validHoOhParts())
  for variant = 0, 2 do
    local expected = hoOhModel("cinematic.first." .. variant, 4, "hooh.cin.first." .. variant)
    local model = FieldEffectAssetCache.loadHoOhCinematic(fs, "first", variant)
    Assert.deepEqual(model, expected, "first shot variant " .. variant)
    ModelAsset.validate(model)
  end
  local second = FieldEffectAssetCache.loadHoOhCinematic(fs, "second", 2)
  Assert.deepEqual(second, hoOhModel("cinematic.second.2", 3, "hooh.cin.second.2"))
end

T.tests["refuses an unknown Ho-Oh shot or variant and a missing part"] = function()
  local fs = partsCacheFs(validHoOhParts())
  for _, args in ipairs({ { "third", 0 }, { "first", 3 }, { "first", -1 }, { "first", 1.5 } }) do
    Assert.throws(function()
      FieldEffectAssetCache.loadHoOhCinematic(fs, args[1], args[2])
    end, "shot " .. tostring(args[1]) .. " variant " .. tostring(args[2]))
  end
  local parts = validHoOhParts()
  parts[FieldEffectAssetCache.hoOhCinematicKind("first", 1)] = nil
  Assert.throws(function()
    FieldEffectAssetCache.loadHoOhCinematic(partsCacheFs(parts), "first", 1)
  end, "a missing overlay is a fault")
  Assert.throws(function()
    FieldEffectAssetCache.loadHoOhCore(partsCacheFs({}))
  end, "a missing core is a fault")
end

return T
