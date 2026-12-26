-- Compiles HGSS field effects from the curated model and animation archives.
-- Nitro decoding ends here; the runtime receives only normalized model data
-- and content-addressed mesh/texture references.

local Errors = require("libs.errors.src.Errors")
local Nsbmd = require("libs.nds.src.nitro.g3d.Nsbmd")
local Nsbtx = require("libs.nds.src.nitro.g3d.Nsbtx")
local NitroAnimation = require("libs.nds.src.nitro.g3d.NitroAnimation")
local FieldEffectPatternAnimation = require("romdump.src.digest.field.FieldEffectPatternAnimation")
local ModelAssetCompiler = require("romdump.src.digest.model.ModelAssetCompiler")
local DynamicModelCompiler = require("romdump.src.digest.model.DynamicModelCompiler")
local MapPropAnimCompiler = require("romdump.src.digest.model.MapPropAnimCompiler")
local MapUnits = require("romdump.src.digest.map.MapUnits")
local ModelAsset = require("libs.assets.src.model.ModelAsset")
local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
local Hashing = require("romdump.src.digest.Hashing")
local FieldEffects = require("romdump.src.config.FieldEffects")
local Contract = require("libs.assets.src.DerivedAssetContract")
local MapResolver = require("romdump.src.digest.map.MapResolver")
local AreaData = require("romdump.src.digest.map.AreaData")
local LandData = require("romdump.src.digest.map.LandData")
local BuildingModelCompiler = require("romdump.src.digest.map.BuildingModelCompiler")
local CelebiTimeTravelAssetCompiler = require("romdump.src.digest.field.CelebiTimeTravelAssetCompiler")
local HoOhAppearanceAssetCompiler = require("romdump.src.digest.field.HoOhAppearanceAssetCompiler")
local LugiaAppearanceAssetCompiler = require("romdump.src.digest.field.LugiaAppearanceAssetCompiler")
local StoryEffectAssetCompiler = require("romdump.src.digest.field.StoryEffectAssetCompiler")

local Compiler = {}

local function member(narc, memberId, archive)
  if memberId < 0 or memberId >= narc:memberCount() then
    Errors.raise("FIELD_EFFECT_SOURCE_MISSING", "field-effect source member is unavailable", {
      archive = archive or "field_static_models",
      memberId = memberId,
      count = narc:memberCount(),
    })
  end
  return assert(narc:readMember(memberId))
end

local function sourceHashes(narc, members, archive)
  local hashes = {}
  for _, memberId in ipairs(members) do
    hashes[#hashes + 1] = { memberId = memberId, sha1 = Hashing.sha1hex(member(narc, memberId, archive)) }
  end
  return hashes
end

local function compileModel(narc, memberId, key, section, role)
  local bytes = member(narc, memberId)
  local decoded = assert(Nsbmd.decode(bytes, {
    alias = "field_static_models",
    memberId = memberId,
    section = section,
  }))
  local model = decoded.models[1]
  if not model or not decoded.embeddedTextures then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "field-effect model has no decodable model textures", {
      archive = "field_static_models",
      memberId = memberId,
    })
  end
  local meshes, textures = {}, {}
  local compiled = ModelAssetCompiler.compileModel(model, decoded.embeddedTextures, meshes, textures, {
    role = role,
    modelArchive = "field_static_models",
    modelMemberId = memberId,
    modelName = model.name,
    textureArchive = "field_static_models",
    textureMemberId = memberId,
    finalizeMeshes = true,
  })
  if #compiled.unresolved > 0 then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "field-effect model has unresolved materials", {
      archive = "field_static_models",
      memberId = memberId,
      unresolved = compiled.unresolved,
    })
  end
  local descriptor = {
    schema = ModelAsset.SCHEMA,
    key = key,
    kind = "static",
    batches = compiled.batches,
    materials = compiled.materials,
  }
  for _, batch in ipairs(descriptor.batches) do
    batch.geometry = ModelAsset.retargetGeometry(batch.geometry, FieldEffectAssetCache.geometryPath)
  end
  for _, material in ipairs(descriptor.materials) do
    if material.texture then
      material.texture = ModelAsset.retargetTexture(material.texture, FieldEffectAssetCache.texturePath)
    end
  end
  ModelAsset.validate(descriptor)
  return descriptor, meshes, textures, Hashing.sha1hex(bytes)
end

-- Compile scripted and traversal field-move models. Source clips with no
-- tracks are omitted only when the remaining bound clips preserve the full
-- source completion duration.
local function compileScriptMoveEffects(romFs)
  local source = assert(FieldEffects.scriptMoveEffects, "script field-move source selection is required")
  local archive = source.archive
  local narc, openErr = romFs:openNarc(archive.alias)
  if narc == nil then
    Errors.raise("FIELD_EFFECT_SOURCE_MISSING", "script field-move archive is unavailable", {
      archive = archive.alias,
      error = tostring(openErr),
    })
  end
  narc = assert(narc)
  local models, meshes, textures, memberHashes = {}, {}, {}, {}
  local modelByMove = {}
  local narcByAlias = { [archive.alias] = narc }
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
    local selection = assert(source.models[move], "script field-move model is missing: " .. move)
    local modelArchive = selection.archive or archive
    local modelNarc = narcByAlias[modelArchive.alias]
    if modelNarc == nil then
      local openError
      modelNarc, openError = romFs:openNarc(modelArchive.alias)
      if modelNarc == nil then
        Errors.raise("FIELD_EFFECT_SOURCE_MISSING", "script field-move model archive is unavailable", {
          archive = modelArchive.alias,
          error = tostring(openError),
        })
      end
      narcByAlias[modelArchive.alias] = assert(modelNarc)
    end
    local modelBytes = member(modelNarc, selection.modelMemberId, modelArchive.alias)
    local decodedModel, modelErr = Nsbmd.decode(modelBytes, {
      alias = modelArchive.alias,
      memberId = selection.modelMemberId,
      section = "script-field-move-" .. move,
    })
    if decodedModel == nil or decodedModel.models[1] == nil or decodedModel.embeddedTextures == nil then
      Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "script field-move model is incomplete", {
        move = move,
        archive = modelArchive.alias,
        memberId = selection.modelMemberId,
        error = tostring(modelErr),
      })
    end
    decodedModel = assert(decodedModel)
    local model = assert(decodedModel.models[1])
    local clips = {}
    local sourceFrameCount = 0
    memberHashes[#memberHashes + 1] = {
      archive = modelArchive.alias,
      memberId = selection.modelMemberId,
      sha1 = Hashing.sha1hex(modelBytes),
    }
    for animationIndex, memberId in ipairs(selection.animationMembers) do
      local animationBytes = member(modelNarc, memberId, modelArchive.alias)
      local decoded, animationErr = NitroAnimation.decode(animationBytes, {
        alias = modelArchive.alias,
        memberId = memberId,
      })
      if decoded == nil or type(decoded.animations) ~= "table" or #decoded.animations ~= 1 then
        Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "script field-move animation has an unexpected resource count", {
          move = move,
          archive = modelArchive.alias,
          memberId = memberId,
          count = decoded and type(decoded.animations) == "table" and #decoded.animations or 0,
          error = tostring(animationErr),
        })
      end
      decoded = assert(decoded)
      local animation = assert(decoded.animations[1])
      local clipId = "script-move." .. move .. "." .. (animationIndex - 1)
      local clip = MapPropAnimCompiler.compileDecoded(decoded, {
        name = animation.name,
        id = clipId,
        source = {
          type = "field-effect",
          format = decoded.format,
          archive = modelArchive.alias,
          memberId = memberId,
          sha1 = Hashing.sha1hex(animationBytes),
        },
      })
      clip.id = clipId
      clip.semanticNames = { clipId }
      clip.source = nil
      sourceFrameCount = math.max(sourceFrameCount, clip.frameCount)
      if #clip.tracks > 0 then
        clips[#clips + 1] = clip
      end
      memberHashes[#memberHashes + 1] =
        { archive = modelArchive.alias, memberId = memberId, sha1 = Hashing.sha1hex(animationBytes) }
    end
    local boundFrameCount = 0
    for _, clip in ipairs(clips) do
      boundFrameCount = math.max(boundFrameCount, clip.frameCount)
    end
    if #selection.animationMembers > 0 and boundFrameCount ~= sourceFrameCount then
      Errors.raise(
        "FIELD_EFFECT_SOURCE_INVALID",
        "unbound script field-move clips change the source completion duration",
        {
          move = move,
          sourceFrameCount = sourceFrameCount,
          boundFrameCount = boundFrameCount,
        }
      )
    end
    local modelKey = "field-effect:script-move:" .. move
    local descriptor, unresolved = DynamicModelCompiler.compile(
      model,
      decodedModel,
      decodedModel.embeddedTextures,
      { clips = clips },
      {
        role = "field-move-effect",
        modelArchive = modelArchive.alias,
        modelMemberId = selection.modelMemberId,
        modelName = model.name,
        textureArchive = modelArchive.alias,
        textureMemberId = selection.modelMemberId,
      },
      selection.modelMemberId,
      textures,
      meshes
    )
    if #unresolved > 0 then
      Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "script field-move model has unresolved materials", {
        move = move,
        archive = modelArchive.alias,
        memberId = selection.modelMemberId,
        unresolved = unresolved,
      })
    end
    descriptor.key = modelKey
    FieldEffectAssetCache.rewriteModelPaths(descriptor)
    ModelAsset.validate(descriptor)
    models[#models + 1] = descriptor
    modelByMove[move] = modelKey
  end
  modelByMove.rock_debris = modelByMove.rock_smash
  return {
    definition = { models = models, modelByMove = modelByMove },
    meshes = meshes,
    textures = textures,
    memberHashes = memberHashes,
  }
end

local function compileDynamicEffect(
  narc,
  animationNarc,
  animationArchive,
  modelMemberId,
  animationMemberId,
  key,
  section,
  role,
  source
)
  local modelBytes = member(narc, modelMemberId)
  local decodedModel = assert(Nsbmd.decode(modelBytes, {
    alias = "field_static_models",
    memberId = modelMemberId,
    section = section,
  }))
  local model = decodedModel.models[1]
  if not model or not decodedModel.embeddedTextures then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "field-effect dynamic model is incomplete", {
      archive = "field_static_models",
      memberId = modelMemberId,
    })
  end

  local animationBytes = member(animationNarc, animationMemberId, animationArchive)
  local decodedPattern, err = FieldEffectPatternAnimation.decode(animationBytes, {
    alias = animationArchive,
    memberId = animationMemberId,
    section = "field-effect-grass-animation",
  })
  if not decodedPattern then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "field-effect animation could not be decoded", {
      archive = animationArchive,
      memberId = animationMemberId,
      error = err,
    })
  end
  assert(decodedPattern)
  assert(source.lifecycle and source.lifecycle.mode, "effect source semantics are required")
  local material = model.materials[1]
  if not material then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "field-effect model has no material target", {
      archive = "field_static_models",
      memberId = modelMemberId,
    })
  end
  local textureNames, paletteNames = {}, {}
  for _, texture in ipairs(decodedModel.embeddedTextures.textures) do
    textureNames[#textureNames + 1] = texture.name
  end
  for _, palette in ipairs(decodedModel.embeddedTextures.palettes) do
    paletteNames[#paletteNames + 1] = palette.name
  end
  local keys = {}
  for index, keyFrame in ipairs(decodedPattern.keys) do
    local function validateSelector(selector, names, selectorName)
      if selector < 0 or selector >= #names then
        Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "field-effect animation selector is out of range", {
          effect = key,
          archive = animationArchive,
          memberId = animationMemberId,
          keyIndex = index - 1,
          frame = keyFrame.frame,
          selector = selectorName,
          value = selector,
          count = #names,
        })
      end
    end
    validateSelector(keyFrame.texIdx, textureNames, "texture")
    validateSelector(keyFrame.plttIdx, paletteNames, "palette")
    keys[#keys + 1] = {
      frame = keyFrame.frame,
      texIdx = keyFrame.texIdx,
      plttIdx = keyFrame.plttIdx,
    }
  end
  local mode = source.lifecycle.mode
  local lastFrame = decodedPattern.lastFrame
  assert(type(lastFrame) == "number", "effect source frame metadata is required")
  local frameCount
  if source.lifecycle.playSpeeds ~= nil then
    -- The source effect replays its billboard sequence at a per-play speed,
    -- resetting the frame before each play and finishing a play on the
    -- advance that would pass the sequence end (BillboardSequence_Step
    -- with stopAtEnd). Expand that schedule into pattern keys over the
    -- whole once lifecycle so the runtime clip needs no replay policy;
    -- each tick draws the frame its advance landed on.
    assert(mode == "once", "played field effects use the once lifecycle")
    local sequenceEnd = source.lifecycle.sequenceEnd
    assert(
      type(sequenceEnd) == "number" and sequenceEnd == math.floor(sequenceEnd) and sequenceEnd >= 0,
      "played field effects require the sequence end frame"
    )
    local function selectorAt(frame)
      local selected = keys[1]
      for _, candidate in ipairs(keys) do
        if candidate.frame > frame then
          break
        end
        selected = candidate
      end
      return selected
    end
    local expanded = {}
    local tick = 0
    local previousTexIdx, previousPlttIdx
    for _, speed in ipairs(source.lifecycle.playSpeeds) do
      assert(type(speed) == "number" and speed == math.floor(speed) and speed >= 1, "play speeds are positive")
      local frame = 0
      while true do
        local finished = false
        if sequenceEnd < frame + speed then
          finished = true
          frame = sequenceEnd
        else
          frame = frame + speed
        end
        local selected = selectorAt(frame)
        if selected.texIdx ~= previousTexIdx or selected.plttIdx ~= previousPlttIdx then
          expanded[#expanded + 1] = { frame = tick, texIdx = selected.texIdx, plttIdx = selected.plttIdx }
          previousTexIdx, previousPlttIdx = selected.texIdx, selected.plttIdx
        end
        tick = tick + 1
        if finished then
          break
        end
      end
    end
    keys = expanded
    lastFrame = tick - 1
  end
  if mode == "hold_until_owner_moves" then
    local holdFrame = source.lifecycle.holdFrame
    assert(type(holdFrame) == "number", "grass source frame metadata is required")
    assert(source.placementOffset, "grass placement is required")
    frameCount = math.max(holdFrame + 1, lastFrame + 1)
  elseif mode == "once" then
    local onceCount = source.lifecycle.frameCount
    assert(
      type(onceCount) == "number" and onceCount == math.floor(onceCount) and onceCount >= 1,
      "once frame count is required"
    )
    if lastFrame + 1 < onceCount then
      Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "field-effect animation has too few frames", {
        archive = animationArchive,
        memberId = animationMemberId,
        expected = onceCount,
        actual = lastFrame + 1,
      })
    end
    frameCount = onceCount
  else
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "unknown field-effect lifecycle mode", {
      mode = mode,
    })
  end
  local normalizedAnimation = {
    format = "NSBTP",
    bytes = animationBytes,
    animations = {
      {
        name = "field-effect-pattern",
        resource = {
          numFrame = frameCount,
          textureNames = textureNames,
          paletteNames = paletteNames,
          targets = {
            {
              index = 0,
              name = material.name,
              rate = 1,
              keys = keys,
            },
          },
        },
      },
    },
  }
  local clip = MapPropAnimCompiler.compileDecoded(normalizedAnimation, {
    name = normalizedAnimation.animations[1].name,
    id = key .. ":animation",
    source = {
      type = "field-effect",
      format = FieldEffectPatternAnimation.FORMAT,
      archive = animationArchive,
      memberId = animationMemberId,
      sha1 = Hashing.sha1hex(animationBytes),
    },
  })
  local meshes, textures = {}, {}
  local descriptor, unresolved = DynamicModelCompiler.compile(
    model,
    decodedModel,
    decodedModel.embeddedTextures,
    { clips = { clip } },
    {
      role = role,
      modelArchive = "field_static_models",
      modelMemberId = modelMemberId,
      modelName = model.name,
      textureArchive = "field_static_models",
      textureMemberId = modelMemberId,
    },
    modelMemberId,
    textures,
    meshes
  )
  if #unresolved > 0 then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "field-effect dynamic model has unresolved materials", {
      archive = "field_static_models",
      memberId = modelMemberId,
      unresolved = unresolved,
    })
  end
  descriptor.key = key
  FieldEffectAssetCache.rewriteModelPaths(descriptor)
  ModelAsset.validate(descriptor)
  return descriptor, meshes, textures, Hashing.sha1hex(modelBytes)
end

local compileDynamicModel = compileDynamicEffect

-- Compile one follower reaction as the renderer consumes it: the common model
-- and its frame-zero texture binding come from the base resources, while the
-- selector schedule animates against that reaction's texture pack. The
-- common pattern's later frames belong to other callers and are not played
-- by this renderer path.
local function compileFollowerReaction(narc, source, basePack, basePattern)
  local modelMemberId = FieldEffects.followerReactionBase.modelMember
  local modelBytes = member(narc, modelMemberId)
  local decodedModel = assert(Nsbmd.decode(modelBytes, {
    alias = FieldEffects.archive.alias,
    memberId = modelMemberId,
    section = "follower-reaction-model",
  }))
  local model = decodedModel.models[1]
  if not model then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "follower-reaction model has no model record", {
      archive = FieldEffects.archive.alias,
      memberId = modelMemberId,
    })
  end
  if #model.materials ~= 1 then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "follower-reaction model must have one material", {
      archive = FieldEffects.archive.alias,
      memberId = modelMemberId,
      materialCount = #model.materials,
    })
  end
  local baseKey = basePattern.keys[1]
  if baseKey.frame ~= 0 or baseKey.texIdx ~= 0 or baseKey.plttIdx ~= 0 then
    Errors.raise(
      "FIELD_EFFECT_SOURCE_INVALID",
      "follower-reaction base binding is not frame-zero texture and palette 0",
      {
        archive = FieldEffects.archive.alias,
        memberId = FieldEffects.followerReactionBase.patternMember,
        frame = baseKey.frame,
        texture = baseKey.texIdx,
        palette = baseKey.plttIdx,
      }
    )
  end

  local selectorPackBytes = member(narc, source.textureMember)
  local selectorPack, packErr = Nsbtx.decode(selectorPackBytes, {
    alias = FieldEffects.archive.alias,
    memberId = source.textureMember,
    section = source.key,
  })
  if not selectorPack then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "follower-reaction texture pack could not be decoded", {
      archive = FieldEffects.archive.alias,
      memberId = source.textureMember,
      error = packErr,
    })
  end
  assert(selectorPack)

  local animationMemberId = source.descriptorMember
  local animationBytes = member(narc, animationMemberId)
  local decodedPattern, patternErr = FieldEffectPatternAnimation.decode(animationBytes, {
    alias = FieldEffects.archive.alias,
    memberId = animationMemberId,
    section = source.key,
  })
  if not decodedPattern then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "follower-reaction pattern could not be decoded", {
      archive = FieldEffects.archive.alias,
      memberId = animationMemberId,
      error = patternErr,
    })
  end
  assert(decodedPattern)

  local textureNames, paletteNames = {}, {}
  for _, texture in ipairs(selectorPack.textures) do
    textureNames[#textureNames + 1] = texture.name
  end
  for _, palette in ipairs(selectorPack.palettes) do
    paletteNames[#paletteNames + 1] = palette.name
  end
  -- The retail ROM steps the reaction's own schedule: the source frame table
  -- holds per-texture durations, counted before comparison so that a zero
  -- duration still lasts one update.
  local keys = {}
  local keyStart = 0
  for keyIndex, key in ipairs(decodedPattern.keys) do
    if key.texIdx < 0 or key.texIdx >= #textureNames then
      Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "follower-reaction texture selector is out of range", {
        effect = source.key,
        memberId = animationMemberId,
        keyIndex = keyIndex - 1,
        selector = key.texIdx,
        textureCount = #textureNames,
      })
    end
    if #paletteNames < 1 then
      Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "follower-reaction texture pack has no palette", {
        effect = source.key,
        memberId = source.textureMember,
      })
    end
    keys[#keys + 1] = { frame = keyStart, texIdx = key.texIdx, plttIdx = 0 }
    keyStart = keyStart + math.max(key.frame, 1)
  end

  local material = model.materials[1]
  local normalizedAnimation = {
    format = "NSBTP",
    bytes = animationBytes,
    animations = {
      {
        name = "follower-reaction-pattern",
        resource = {
          numFrame = keyStart,
          textureNames = textureNames,
          paletteNames = paletteNames,
          targets = {
            { index = 0, name = material.name, rate = 1, keys = keys },
          },
        },
      },
    },
  }
  local clip = MapPropAnimCompiler.compileDecoded(normalizedAnimation, {
    name = normalizedAnimation.animations[1].name,
    id = source.key .. ":animation",
    source = {
      type = "field-effect",
      format = FieldEffectPatternAnimation.FORMAT,
      archive = FieldEffects.archive.alias,
      memberId = animationMemberId,
      sha1 = Hashing.sha1hex(animationBytes),
    },
  })
  local meshes, textures = {}, {}
  -- The model has its own TEX0, but the reaction clip resolves against its
  -- selector pack while regular material bindings come from `basePack`.
  local variantModel = { embeddedTextures = selectorPack }
  local descriptor, unresolved = DynamicModelCompiler.compile(model, variantModel, basePack, { clips = { clip } }, {
    role = "field-effect-follower-reaction",
    modelArchive = FieldEffects.archive.alias,
    modelMemberId = modelMemberId,
    modelName = model.name,
    textureArchive = FieldEffects.archive.alias,
    textureMemberId = FieldEffects.followerReactionBase.textureMember,
    finalizeMeshes = true,
  }, modelMemberId, textures, meshes)
  if #unresolved > 0 then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "follower-reaction model has unresolved materials", {
      archive = FieldEffects.archive.alias,
      memberId = modelMemberId,
      unresolved = unresolved,
    })
  end
  descriptor.key = "field-effect:" .. source.key:gsub("_", "-")
  FieldEffectAssetCache.rewriteModelPaths(descriptor)
  ModelAsset.validate(descriptor)
  return descriptor,
    meshes,
    textures,
    Hashing.sha1hex(modelBytes),
    Hashing.sha1hex(selectorPackBytes),
    Hashing.sha1hex(animationBytes)
end

-- Compile the transient follower effect from its two source models and the
-- single animation member. The animation rides the shared Nitro dispatch
-- (member 164 decodes on the NSBTA path, unlike the pattern animations of
-- the grass/trainer effects), and the clip attaches to the selection's
-- animated model. The companion model compiles static through the same path
-- as the warp entrance. The traced source-model-unit placement offset
-- normalizes through MapUnits, and the lifecycle carries the exact compiled
-- clip frame count with the traced two-tick prelude.
local function compileTransitionEffect(narc, animationNarc, animationArchive, key, section, role, source)
  if #source.modelMembers ~= 2 then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "the follower transition requires exactly two source models", {
      effect = key,
      modelMembers = source.modelMembers,
    })
  end
  if #source.animationMembers ~= 1 then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "the follower transition requires exactly one source animation", {
      effect = key,
      animationMembers = source.animationMembers,
    })
  end
  if source.lifecycle == nil or source.lifecycle.mode ~= "once" then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "the follower transition requires a once lifecycle", {
      effect = key,
      lifecycle = source.lifecycle,
    })
  end
  local preludeTicks = source.lifecycle.preludeTicks
  if type(preludeTicks) ~= "number" or preludeTicks % 1 ~= 0 or preludeTicks < 1 then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "the follower transition requires a positive prelude tick count", {
      effect = key,
      preludeTicks = preludeTicks,
    })
  end
  if type(source.placementOffset) ~= "table" then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "the follower transition requires a placement offset", {
      effect = key,
    })
  end
  assert(
    type(source.placementOffset.x) == "number"
      and type(source.placementOffset.y) == "number"
      and type(source.placementOffset.z) == "number",
    "follower-transition placement offset must carry numeric axes"
  )

  local animationMemberId = source.animationMembers[1]
  local animationBytes = member(animationNarc, animationMemberId, animationArchive)
  local decoded, decodeErr = NitroAnimation.decode(animationBytes, {
    alias = animationArchive,
    memberId = animationMemberId,
  })
  if not decoded then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "follower-transition animation could not be decoded", {
      archive = animationArchive,
      memberId = animationMemberId,
      error = decodeErr,
    })
  end
  assert(decoded)
  local clip = MapPropAnimCompiler.compileDecoded(decoded, {
    name = assert(decoded.animations[1]).name,
    id = key .. ":animation",
    source = {
      type = "field-effect",
      format = decoded.format,
      archive = animationArchive,
      memberId = animationMemberId,
      sha1 = Hashing.sha1hex(animationBytes),
    },
  })

  local animatedMemberId = source.animatedModelMember
  local animatedSelected = false
  for _, memberId in ipairs(source.modelMembers) do
    if memberId == animatedMemberId then
      animatedSelected = true
      break
    end
  end
  if not animatedSelected then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "the follower-transition animated model is not selected", {
      effect = key,
      animatedModelMember = animatedMemberId,
    })
  end

  -- Decode both source models once: the animated member takes the clip, the
  -- companion compiles static.
  local decodedModels = {}
  for _, memberId in ipairs(source.modelMembers) do
    local modelBytes = member(narc, memberId)
    decodedModels[memberId] = {
      bytes = modelBytes,
      decoded = assert(Nsbmd.decode(modelBytes, {
        alias = "field_static_models",
        memberId = memberId,
        section = section,
      })),
    }
  end

  local meshes, textures = {}, {}
  local descriptors = {}
  local modelSha1s = {}
  for _, memberId in ipairs(source.modelMembers) do
    local modelBytes = decodedModels[memberId].bytes
    if memberId == animatedMemberId then
      local decodedModel = decodedModels[memberId].decoded
      local model = decodedModel.models[1]
      if not model or not decodedModel.embeddedTextures then
        Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "field-effect dynamic model is incomplete", {
          archive = "field_static_models",
          memberId = memberId,
        })
      end
      local descriptor, unresolved = DynamicModelCompiler.compile(
        model,
        decodedModel,
        decodedModel.embeddedTextures,
        { clips = { clip } },
        {
          role = role,
          modelArchive = "field_static_models",
          modelMemberId = memberId,
          modelName = model.name,
          textureArchive = "field_static_models",
          textureMemberId = memberId,
          finalizeMeshes = true,
        },
        memberId,
        textures,
        meshes
      )
      if #unresolved > 0 then
        Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "field-effect dynamic model has unresolved materials", {
          archive = "field_static_models",
          memberId = memberId,
          unresolved = unresolved,
        })
      end
      descriptor.key = key .. "-" .. model.name
      FieldEffectAssetCache.rewriteModelPaths(descriptor)
      ModelAsset.validate(descriptor)
      descriptors[#descriptors + 1] = descriptor
      modelSha1s[#modelSha1s + 1] = Hashing.sha1hex(modelBytes)
    else
      local probe = assert(Nsbmd.decode(modelBytes, {
        alias = "field_static_models",
        memberId = memberId,
        section = section,
      }))
      local probeModel = probe.models[1]
      assert(probeModel, "field-effect companion model is missing")
      local descriptor, staticMeshes, staticTextures, sha =
        compileModel(narc, memberId, key .. "-" .. probeModel.name, section, role)
      for sha1, mesh in pairs(staticMeshes) do
        meshes[sha1] = mesh
      end
      for sha1, texture in pairs(staticTextures) do
        textures[sha1] = texture
      end
      descriptors[#descriptors + 1] = descriptor
      modelSha1s[#modelSha1s + 1] = sha
    end
  end
  local offsetX, offsetY, offsetZ =
    MapUnits.toTiles(source.placementOffset.x, source.placementOffset.y, source.placementOffset.z)
  return {
    models = descriptors,
    lifecycle = {
      mode = "once",
      frameCount = clip.frameCount,
      preludeTicks = preludeTicks,
    },
    placementOffset = { x = offsetX, y = offsetY, z = offsetZ },
  },
    meshes,
    textures,
    modelSha1s
end

local function compilePokemonCenterHeal(romFs, meshes, textures)
  local source = assert(FieldEffects.effects.pokemon_center_heal, "center-healing source selection is required")
  local resolved, resolveErr = MapResolver.resolve(romFs, source.mapSymbol)
  if not resolved then
    error(resolveErr, 0)
  end
  local areaBytes = member(assert(romFs:openNarc("area_data")), resolved.areaDataMemberId, "area_data")
  local area = assert(AreaData.decode(areaBytes, { alias = "area_data", memberId = resolved.areaDataMemberId }))
  local landBytes = member(assert(romFs:openNarc("land_data")), resolved.landDataMemberId, "land_data")
  local land = assert(LandData.decode(landBytes, {
    mapId = resolved.map.id,
    alias = "land_data",
    memberId = resolved.landDataMemberId,
  }))

  -- Compile the two placed center props with their real placements so the
  -- generated model keys match the map scene. The ball model is selected as
  -- an additional model because its appearance is spawned transiently.
  local selectedMembers = {
    [source.anchorModelMemberId] = true,
    [source.machineModelMemberId] = true,
  }
  local selectedLand = {}
  for key, value in pairs(land) do
    selectedLand[key] = value
  end
  selectedLand.buildings = {}
  local placementIndices = {}
  for _, placement in ipairs(land.buildings) do
    if selectedMembers[placement.modelMemberId] then
      selectedLand.buildings[#selectedLand.buildings + 1] = placement
      local indices = placementIndices[placement.modelMemberId] or {}
      indices[#indices + 1] = placement.index
      placementIndices[placement.modelMemberId] = indices
    end
  end
  for modelMemberId in pairs(selectedMembers) do
    local indices = placementIndices[modelMemberId]
    if not indices or #indices ~= 1 then
      Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "center-healing prop must have exactly one map placement", {
        mapId = resolved.map.id,
        modelMemberId = modelMemberId,
        placementCount = indices and #indices or 0,
      })
    end
  end

  local compiled = BuildingModelCompiler.compile(romFs, area, selectedLand, {
    mapId = resolved.map.id,
    mapSymbol = resolved.map.symbol,
    areaDataMemberId = resolved.areaDataMemberId,
    landDataMemberId = resolved.landDataMemberId,
    meshes = meshes,
    textures = textures,
    finalizeMeshes = true,
    requiredModelMembers = { source.ballModelMemberId },
  })
  local anchorModelKey = assert(compiled.modelKeyOf[source.anchorModelMemberId])
  local machineModelKey = assert(compiled.modelKeyOf[source.machineModelMemberId])
  local ballModelKey = assert(compiled.modelKeyOf[source.ballModelMemberId])
  local ballModel = assert(compiled.models[ballModelKey])

  local function clipNamed(model, name, role)
    for _, clip in ipairs(model.animations or {}) do
      if clip.name == name then
        return clip
      end
    end
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "center-healing model is missing its source animation", {
      role = role,
      animation = name,
      modelKey = model.key,
    })
  end

  local machineAnimation = "moniter_mb"
  local ballAnimation = "pc_mb"
  local machineClip = clipNamed(assert(compiled.models[machineModelKey]), machineAnimation, "machine")
  clipNamed(ballModel, ballAnimation, "ball")
  FieldEffectAssetCache.rewriteModelPaths(ballModel)

  local ballPositions = {}
  for index, point in ipairs(source.ballPositionsFx32) do
    local fx32UnitsPerModelUnit = 0x1000
    local x, y, z = MapUnits.toTiles(
      point.x / fx32UnitsPerModelUnit,
      point.y / fx32UnitsPerModelUnit,
      point.z / fx32UnitsPerModelUnit
    )
    ballPositions[index] = { role = point.role, offset = { x = x, y = y, z = z } }
  end
  if #ballPositions ~= 6 then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "center-healing source must define six ball positions", {
      count = #ballPositions,
    })
  end
  return {
    models = { ballModel },
    anchorModelKey = anchorModelKey,
    machineModelKey = machineModelKey,
    machineAnimation = machineAnimation,
    machineAnimationFrameCount = machineClip.frameCount,
    ballAnimation = ballAnimation,
    ballPositions = ballPositions,
    spawnIntervalSourceFrames = source.spawnIntervalSourceFrames,
    placementSound = source.placementSound,
    fanfare = source.fanfare,
  }, {
    models = compiled.buildingModelShas,
    animations = compiled.animationListMemberSha1s,
  }
end

-- The League ending's Hall of Fame machine (src/field/field_move_effects.c::
-- HallOfFame_StartBallAnim): the room's own placement provides the machine's
-- world translation, and each registered party member pops one Poké Ball prop
-- out of that model's single source one-shot clip before the animation plays.
-- Only the ball model travels here; the machine itself is the map placement the
-- scene resolves by its build model.
---@param storyEffects table<string, table<string, unknown>>
---@return table<string, unknown> definition
local function compileHallOfFameMachine(storyEffects)
  local source = assert(FieldEffects.hallOfFame, "Hall of Fame source selection is required")
  local ball = assert(storyEffects.definitions[source.ballModelKey], "Hall of Fame ball model did not compile")
  local descriptor = assert(ball.model, "Hall of Fame ball definition carries its model")
  local clips = descriptor.animations
  if type(clips) ~= "table" or #clips ~= 1 then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "Hall of Fame ball model must carry its one source clip", {
      modelKey = descriptor.key,
      animationCount = type(clips) == "table" and #clips or 0,
    })
  end
  local clip = clips[1]
  local positions = {}
  for index, point in ipairs(source.ballPositionsFx32) do
    local fx32UnitsPerModelUnit = 0x1000
    local x, y, z = MapUnits.toTiles(
      point.x / fx32UnitsPerModelUnit,
      point.y / fx32UnitsPerModelUnit,
      point.z / fx32UnitsPerModelUnit
    )
    positions[index] = { role = point.role, offset = { x = x, y = y, z = z } }
  end
  if #positions ~= 6 then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "Hall of Fame source must define six ball positions", {
      count = #positions,
    })
  end
  -- Provenance rides the story-effect family's own member hashes: the ball
  -- model is compiled by that producer, so its sources are already recorded.
  return {
    machineModelMemberId = source.machineModelMemberId,
    models = { descriptor },
    ballAnimation = clip.name,
    ballAnimationFrameCount = clip.frameCount,
    ballPositions = positions,
    spawnIntervalSourceFrames = source.spawnIntervalSourceFrames,
    placementSound = source.placementSound,
  }
end

function Compiler.compile(romFs, hashLua)
  assert(romFs and romFs.openNarc, "field-effect compiler requires RomFs")
  hashLua = hashLua or Hashing.hashLua
  local narc = assert(romFs:openNarc(FieldEffects.archive.alias))
  local animationNarc = assert(romFs:openNarc(FieldEffects.animationArchive.alias))
  local sourceHashesByKind = {}
  for kind, source in pairs(FieldEffects.effects) do
    if source.modelMembers then
      sourceHashesByKind[kind] = {
        model = sourceHashes(narc, source.modelMembers, FieldEffects.archive.alias),
        animation = sourceHashes(animationNarc, source.animationMembers, FieldEffects.animationArchive.alias),
      }
    end
  end
  local scriptMoveEffects = compileScriptMoveEffects(romFs)
  sourceHashesByKind.script_move_effects = scriptMoveEffects.memberHashes
  local basePack, basePackErr = Nsbtx.decode(member(narc, FieldEffects.followerReactionBase.textureMember), {
    alias = FieldEffects.archive.alias,
    memberId = FieldEffects.followerReactionBase.textureMember,
    section = "follower-reaction-base-texture",
  })
  if not basePack then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "follower-reaction base texture pack could not be decoded", {
      archive = FieldEffects.archive.alias,
      memberId = FieldEffects.followerReactionBase.textureMember,
      error = basePackErr,
    })
  end
  assert(basePack)
  local basePatternBytes = member(narc, FieldEffects.followerReactionBase.patternMember)
  local basePattern, basePatternErr = FieldEffectPatternAnimation.decode(basePatternBytes, {
    alias = FieldEffects.archive.alias,
    memberId = FieldEffects.followerReactionBase.patternMember,
    section = "follower-reaction-base-pattern",
  })
  if not basePattern then
    Errors.raise("FIELD_EFFECT_SOURCE_INVALID", "follower-reaction base pattern could not be decoded", {
      archive = FieldEffects.archive.alias,
      memberId = FieldEffects.followerReactionBase.patternMember,
      error = basePatternErr,
    })
  end
  assert(basePattern)
  sourceHashesByKind.follower_reactions = {
    model = sourceHashes(narc, { FieldEffects.followerReactionBase.modelMember }, FieldEffects.archive.alias),
    baseTexture = sourceHashes(narc, { FieldEffects.followerReactionBase.textureMember }, FieldEffects.archive.alias),
    basePattern = sourceHashes(narc, { FieldEffects.followerReactionBase.patternMember }, FieldEffects.archive.alias),
    selectors = {},
  }
  for _, source in ipairs(FieldEffects.followerReactions) do
    sourceHashesByKind.follower_reactions.selectors[#sourceHashesByKind.follower_reactions.selectors + 1] = {
      key = source.key,
      texture = sourceHashes(narc, { source.textureMember }, FieldEffects.archive.alias),
      pattern = sourceHashes(narc, { source.descriptorMember }, FieldEffects.archive.alias),
    }
  end
  local model, meshes, textures, warpSha = compileModel(
    narc,
    FieldEffects.effects.warp_entrance.modelMembers[1],
    "field-effect:warp-entrance",
    "warp-entrance-effect",
    "field-effect"
  )
  local tall, tallMeshes, tallTextures, tallSha = compileDynamicModel(
    narc,
    animationNarc,
    FieldEffects.animationArchive.alias,
    FieldEffects.effects.tall_grass.modelMembers[1],
    FieldEffects.effects.tall_grass.animationMembers[1],
    "field-effect:tall-grass",
    "tall-grass-renderer-8",
    "field-effect-grass",
    FieldEffects.effects.tall_grass
  )
  local veryTall, veryTallMeshes, veryTallTextures, veryTallSha = compileDynamicModel(
    narc,
    animationNarc,
    FieldEffects.animationArchive.alias,
    FieldEffects.effects.very_tall_grass.modelMembers[1],
    FieldEffects.effects.very_tall_grass.animationMembers[1],
    "field-effect:very-tall-grass",
    "tall-grass-renderer-12",
    "field-effect-grass",
    FieldEffects.effects.very_tall_grass
  )
  local trainerReveal, trainerRevealMeshes, trainerRevealTextures, trainerRevealSha = compileDynamicModel(
    narc,
    animationNarc,
    FieldEffects.animationArchive.alias,
    FieldEffects.effects.trainer_reveal.modelMembers[1],
    FieldEffects.effects.trainer_reveal.animationMembers[1],
    "field-effect:trainer-reveal",
    "trainer-reveal-effect",
    "field-effect-trainer",
    FieldEffects.effects.trainer_reveal
  )
  local regrowth, regrowthMeshes, regrowthTextures, regrowthSha = compileDynamicModel(
    narc,
    animationNarc,
    FieldEffects.animationArchive.alias,
    FieldEffects.effects.apricorn_regrowth.modelMembers[1],
    FieldEffects.effects.apricorn_regrowth.animationMembers[1],
    "field-effect:apricorn-regrowth",
    "apricorn-regrowth-effect",
    "field-effect-apricorn",
    FieldEffects.effects.apricorn_regrowth
  )
  local surfSelection = assert(FieldEffects.effects.surf_attachment, "surf attachment source selection is required")
  local surfModel, surfMeshes, surfTextures, surfSha = compileModel(
    narc,
    surfSelection.modelMembers[1],
    "field-effect:surf-attachment",
    "surf-attachment-effect",
    "field-effect"
  )
  local flashDarkness, flashMeshes, flashTextures, _ = compileModel(
    narc,
    FieldEffects.effects.flash_darkness.modelMembers[1],
    "field-effect:flash-darkness",
    "flash-darkness-effect",
    "field-effect"
  )
  local transition, transitionMeshes, transitionTextures, transitionSha1s = compileTransitionEffect(
    narc,
    animationNarc,
    FieldEffects.animationArchive.alias,
    "follower-transition",
    "follower-transition-effect",
    "field-effect-transition",
    FieldEffects.effects.follower_transition
  )
  local centerHeal, centerHealModelShas = compilePokemonCenterHeal(romFs, meshes, textures)
  sourceHashesByKind.pokemon_center_heal = centerHealModelShas
  -- The gym mechanisms' runtime-loaded map props: the Violet car and the
  -- Azalea Spinarak have no generated placement, so their models travel with
  -- this bundle.
  local storyEffects = StoryEffectAssetCompiler.compile(romFs, meshes, textures)
  sourceHashesByKind.story_effects = storyEffects.memberHashes
  local hallOfFameMachine = compileHallOfFameMachine(storyEffects)
  local celebi = CelebiTimeTravelAssetCompiler.compile(romFs)
  sourceHashesByKind.celebi_time_travel = celebi.memberHashes
  local hoOhAppearance = HoOhAppearanceAssetCompiler.compile(romFs)
  sourceHashesByKind.ho_oh_appearance = hoOhAppearance.memberHashes
  local lugiaAppearance = LugiaAppearanceAssetCompiler.compile(romFs)
  sourceHashesByKind.lugia_appearance = lugiaAppearance.memberHashes
  for sha1, mesh in pairs(tallMeshes) do
    meshes[sha1] = mesh
  end
  for sha1, texture in pairs(tallTextures) do
    textures[sha1] = texture
  end
  for sha1, mesh in pairs(veryTallMeshes) do
    meshes[sha1] = mesh
  end
  for sha1, texture in pairs(veryTallTextures) do
    textures[sha1] = texture
  end
  for sha1, mesh in pairs(trainerRevealMeshes) do
    meshes[sha1] = mesh
  end
  for sha1, texture in pairs(trainerRevealTextures) do
    textures[sha1] = texture
  end
  for sha1, mesh in pairs(regrowthMeshes) do
    meshes[sha1] = mesh
  end
  for sha1, texture in pairs(regrowthTextures) do
    textures[sha1] = texture
  end
  for sha1, mesh in pairs(surfMeshes) do
    meshes[sha1] = mesh
  end
  for sha1, texture in pairs(surfTextures) do
    textures[sha1] = texture
  end
  for sha1, mesh in pairs(flashMeshes) do
    meshes[sha1] = mesh
  end
  for sha1, texture in pairs(flashTextures) do
    textures[sha1] = texture
  end
  for sha1, mesh in pairs(transitionMeshes) do
    meshes[sha1] = mesh
  end
  for sha1, texture in pairs(transitionTextures) do
    textures[sha1] = texture
  end
  for sha1, mesh in pairs(celebi.meshes) do
    meshes[sha1] = mesh
  end
  for sha1, texture in pairs(celebi.textures) do
    textures[sha1] = texture
  end
  for sha1, mesh in pairs(hoOhAppearance.meshes) do
    meshes[sha1] = mesh
  end
  for sha1, texture in pairs(hoOhAppearance.textures) do
    textures[sha1] = texture
  end
  for sha1, mesh in pairs(lugiaAppearance.meshes) do
    meshes[sha1] = mesh
  end
  for sha1, texture in pairs(lugiaAppearance.textures) do
    textures[sha1] = texture
  end
  local surfPresentation = assert(surfSelection.presentation, "surf attachment presentation is required")
  local effects = {
    warp_entrance = {
      model = model,
      lifetime = 1,
    },
    tall_grass = {
      model = tall,
      lifecycle = {
        mode = FieldEffects.effects.tall_grass.lifecycle.mode,
        holdFrame = FieldEffects.effects.tall_grass.lifecycle.holdFrame,
      },
      placementOffset = FieldEffects.effects.tall_grass.placementOffset,
    },
    very_tall_grass = {
      model = veryTall,
      lifecycle = {
        mode = FieldEffects.effects.very_tall_grass.lifecycle.mode,
        holdFrame = FieldEffects.effects.very_tall_grass.lifecycle.holdFrame,
      },
      placementOffset = FieldEffects.effects.very_tall_grass.placementOffset,
    },
    trainer_reveal = {
      model = trainerReveal,
      lifecycle = {
        mode = FieldEffects.effects.trainer_reveal.lifecycle.mode,
        frameCount = FieldEffects.effects.trainer_reveal.lifecycle.frameCount,
      },
      placementOffset = FieldEffects.effects.trainer_reveal.placementOffset,
    },
    apricorn_regrowth = {
      model = regrowth,
      lifecycle = {
        mode = FieldEffects.effects.apricorn_regrowth.lifecycle.mode,
        frameCount = FieldEffects.effects.apricorn_regrowth.lifecycle.frameCount,
      },
      placementOffset = FieldEffects.effects.apricorn_regrowth.placementOffset,
    },
    surf_attachment = {
      model = surfModel,
      presentation = {
        initialPlayerOffset = {
          x = surfPresentation.initialPlayerOffset.x,
          y = surfPresentation.initialPlayerOffset.y,
          z = surfPresentation.initialPlayerOffset.z,
        },
        oscillator = {
          initialY = surfPresentation.oscillator.initialY,
          minY = surfPresentation.oscillator.minY,
          maxY = surfPresentation.oscillator.maxY,
          stepY = surfPresentation.oscillator.stepY,
        },
        playerBaseOffset = {
          x = surfPresentation.playerBaseOffset.x,
          y = surfPresentation.playerBaseOffset.y,
          z = surfPresentation.playerBaseOffset.z,
        },
        attachmentBaseOffset = {
          x = surfPresentation.attachmentBaseOffset.x,
          y = surfPresentation.attachmentBaseOffset.y,
          z = surfPresentation.attachmentBaseOffset.z,
        },
        yawDegrees = {
          north = surfPresentation.yawDegrees.north,
          south = surfPresentation.yawDegrees.south,
          west = surfPresentation.yawDegrees.west,
          east = surfPresentation.yawDegrees.east,
        },
      },
    },
    flash_darkness = { model = flashDarkness },
    script_move_effects = scriptMoveEffects.definition,
    follower_transition = transition,
    pokemon_center_heal = centerHeal,
    hall_of_fame_machine = hallOfFameMachine,
    celebi_time_travel = celebi.definition,
    lugia_appearance = lugiaAppearance.definition,
  }
  for sha1, mesh in pairs(scriptMoveEffects.meshes) do
    meshes[sha1] = mesh
  end
  for sha1, texture in pairs(scriptMoveEffects.textures) do
    textures[sha1] = texture
  end
  for _, source in ipairs(FieldEffects.mechanismPropModels) do
    effects[source.key] = assert(storyEffects.definitions[source.key], "mechanism prop definition is missing")
  end
  -- The Rocket hideout's own script-driven effects: the three trap models and
  -- the alarm overlay.
  for _, source in ipairs(FieldEffects.hideoutTrapModels) do
    effects[source.key] = assert(storyEffects.definitions[source.key], "hideout trap definition is missing")
  end
  effects[FieldEffects.hideoutAlarmOverlay.key] =
    assert(storyEffects.definitions[FieldEffects.hideoutAlarmOverlay.key], "hideout alarm overlay is missing")
  effects.lance_departure = assert(storyEffects.definitions.lance_departure, "Lance departure definition is missing")
  -- The legendary-story scenes: the wing effect, the Mystri Stage, the Sinjoh
  -- Unown circle and egg cutscenes and the Arceus montage application.
  for _, kind in ipairs(FieldEffectAssetCache.LEGEND_SCENE_KINDS) do
    effects[kind] = assert(storyEffects.definitions[kind], "legend scene definition is missing: " .. kind)
  end
  -- The Ho-Oh appearance record is published in parts (core, and per
  -- cinematic shot a shared part plus per-variant overlays).
  for kind, definition in pairs(hoOhAppearance.definitions) do
    effects[kind] = definition
  end
  local reactionMeshes, reactionTextures, reactionSha1s = {}, {}, {}
  for _, source in ipairs(FieldEffects.followerReactions) do
    local descriptor, reactionSourceMeshes, reactionSourceTextures, modelSha1, textureSha1, patternSha1 =
      compileFollowerReaction(narc, source, basePack, basePattern)
    effects[source.key] = {
      definition = source.key,
      model = descriptor,
      lifecycle = { mode = "once", frameCount = descriptor.animations[1].frameCount },
    }
    for sha1, mesh in pairs(reactionSourceMeshes) do
      reactionMeshes[sha1] = mesh
    end
    for sha1, texture in pairs(reactionSourceTextures) do
      reactionTextures[sha1] = texture
    end
    reactionSha1s[#reactionSha1s + 1] = modelSha1
    reactionSha1s[#reactionSha1s + 1] = textureSha1
    reactionSha1s[#reactionSha1s + 1] = patternSha1
  end
  local index = {
    schema = Contract.fieldEffects.indexSchema,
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
      lance_departure = {
        kind = "lance_departure",
        definition = "lance_departure",
        path = FieldEffectAssetCache.definitionPath("lance_departure"),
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
      celebi_time_travel = {
        kind = "cinematic",
        definition = "celebi_time_travel",
        path = FieldEffectAssetCache.definitionPath("celebi_time_travel"),
      },
      lugia_appearance = {
        kind = "cinematic",
        definition = "lugia_appearance",
        path = FieldEffectAssetCache.definitionPath("lugia_appearance"),
      },
    },
  }
  for _, source in ipairs(FieldEffects.hideoutTrapModels) do
    index.effects[source.key] = {
      kind = "animated_model",
      definition = source.key,
      path = FieldEffectAssetCache.definitionPath(source.key),
    }
  end
  index.effects[FieldEffects.hideoutAlarmOverlay.key] = {
    kind = "overlay",
    definition = FieldEffects.hideoutAlarmOverlay.key,
    path = FieldEffectAssetCache.definitionPath(FieldEffects.hideoutAlarmOverlay.key),
  }
  for _, kind in ipairs(FieldEffectAssetCache.LEGEND_SCENE_KINDS) do
    index.effects[kind] = {
      kind = FieldEffectAssetCache.legendSceneEntryKind(kind),
      definition = kind,
      path = FieldEffectAssetCache.definitionPath(kind),
    }
  end
  for kind in pairs(hoOhAppearance.definitions) do
    index.effects[kind] = {
      kind = "cinematic",
      definition = kind,
      path = FieldEffectAssetCache.definitionPath(kind),
    }
  end
  for _, source in ipairs(FieldEffects.followerReactions) do
    index.effects[source.key] = {
      kind = "reaction",
      definition = source.key,
      path = FieldEffectAssetCache.definitionPath(source.key),
    }
  end
  local memberSha1 = { warpSha, tallSha, veryTallSha, trainerRevealSha, regrowthSha, surfSha }
  for _, source in ipairs(scriptMoveEffects.memberHashes) do
    memberSha1[#memberSha1 + 1] = source.sha1
  end
  for _, sha1 in ipairs(transitionSha1s) do
    memberSha1[#memberSha1 + 1] = sha1
  end
  for _, sha1 in ipairs(reactionSha1s) do
    memberSha1[#memberSha1 + 1] = sha1
  end
  for sha1, mesh in pairs(reactionMeshes) do
    meshes[sha1] = mesh
  end
  for sha1, texture in pairs(reactionTextures) do
    textures[sha1] = texture
  end
  for _, source in ipairs(centerHealModelShas.models) do
    memberSha1[#memberSha1 + 1] = source.sha1
  end
  for _, source in ipairs(storyEffects.memberHashes) do
    memberSha1[#memberSha1 + 1] = source.sha1
  end
  for _, source in ipairs(centerHealModelShas.animations) do
    memberSha1[#memberSha1 + 1] = source.sha1
  end
  for _, source in ipairs(celebi.memberHashes) do
    memberSha1[#memberSha1 + 1] = source.sha1
  end
  for _, source in ipairs(hoOhAppearance.memberHashes) do
    memberSha1[#memberSha1 + 1] = source.sha1
  end
  local depHash = hashLua({
    memberSha1 = memberSha1,
    sourceHashes = sourceHashesByKind,
    index = index,
    effects = effects,
  })
  return {
    model = model,
    index = index,
    effects = effects,
    meshes = meshes,
    textures = textures,
    marker = FieldEffectAssetCache.marker(romFs:metadata().sha1, depHash),
  }
end

return Compiler
