local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local ModelAsset = require("libs.assets.src.model.ModelAsset")
local SourceFieldEffects = require("romdump.src.config.FieldEffects")

local T = { tests = {} }

-- Reduce one section's observed model member ids to a sorted distinct set
-- so duplicate decodes and call order never affect the source contract.
local function distinctMembers(observations, section)
  local seen = {}
  for _, memberId in ipairs(observations[section] or {}) do
    seen[memberId] = true
  end
  local ids = {}
  for memberId in pairs(seen) do
    ids[#ids + 1] = memberId
  end
  table.sort(ids)
  return ids
end

local function installCenterHealingMocks()
  package.loaded["romdump.src.digest.map.MapResolver"] = {
    resolve = function(_, mapSymbol)
      assert(mapSymbol == "MAP_CHERRYGROVE_POKECENTER_1F")
      return { map = { id = 69, symbol = mapSymbol }, areaDataMemberId = 8, landDataMemberId = 61 }
    end,
  }
  package.loaded["romdump.src.digest.map.AreaData"] = {
    decode = function()
      return { buildingTexturePackId = 4 }
    end,
  }
  package.loaded["romdump.src.digest.map.LandData"] = {
    decode = function()
      return {
        buildings = {
          { index = 4, modelMemberId = 36 },
          { index = 5, modelMemberId = 37 },
          { index = 6, modelMemberId = 999 },
        },
      }
    end,
  }
  package.loaded["romdump.src.digest.map.BuildingModelCompiler"] = {
    compile = function(_, area, land, opts)
      assert(area.buildingTexturePackId == 4)
      assert(#land.buildings == 2, "only center props are compiled as placements")
      Assert.equal(opts.requiredModelMembers[1], 107, "the ball model is compiled without a map placement")
      local function descriptor(key, name, memberId)
        return {
          schema = ModelAsset.SCHEMA,
          key = key,
          memberId = memberId,
          kind = "nitro-dynamic",
          dynamic = {
            nodes = {},
            transformProgram = {},
            batches = { { geometry = { file = MapAssetCache.modelBankPath("mesh"), drawIndex = 0 } } },
          },
          materials = {
            {
              id = 0,
              name = "effect",
              texture = { file = MapAssetCache.textureBankPath("texture"), textureName = "effect" },
            },
          },
          animations = { { name = name, frameCount = name == "moniter_mb" and 32 or 16 } },
        }
      end
      opts.meshes.mesh = {}
      opts.textures.texture = { width = 1, height = 1, pixels = "pixel" }
      local models = {
        anchor = descriptor("anchor", "anchor", 36),
        machine = descriptor("machine", "moniter_mb", 37),
        ball = descriptor("ball", "pc_mb", 107),
      }
      return {
        modelKeyOf = { [36] = "anchor", [37] = "machine", [107] = "ball" },
        models = models,
        buildingModelShas = { { memberId = 36, sha1 = "anchor-hash" }, { memberId = 37, sha1 = "machine-hash" } },
        animationListMemberSha1s = {
          { memberId = 37, sha1 = "machine-list-hash" },
          { resourceId = 8, sha1 = "machine-animation-hash" },
        },
      }
    end,
  }
end

local function installCelebiCompilerMock()
  package.loaded["romdump.src.digest.field.CelebiTimeTravelAssetCompiler"] = {
    compile = function()
      return {
        definition = { model = { kind = "nitro-dynamic", key = "field-effect:celebi-time-travel", animations = {} } },
        meshes = {},
        textures = {},
        memberHashes = {
          { memberId = 75, sha1 = "celebi-model" },
          { memberId = 76, sha1 = "celebi-joint" },
          { memberId = 78, sha1 = "celebi-pattern" },
          { memberId = 77, sha1 = "celebi-srt" },
        },
      }
    end,
  }
end

local function installHoOhCompilerMock()
  package.loaded["romdump.src.digest.field.HoOhAppearanceAssetCompiler"] = {
    compile = function()
      return {
        definitions = {
          ho_oh_appearance = { models = {} },
          ho_oh_cinematic_first_shared = { shot = "first" },
          ho_oh_cinematic_first_0 = { shot = "first", variant = 0 },
        },
        meshes = {},
        textures = {},
        memberHashes = { { memberId = 1, sha1 = "ho-oh-model" } },
      }
    end,
  }
end

-- The mechanism-prop compiler decodes its own map archives; this suite owns
-- the bundle merge, so the source compilation is mocked here and covered
-- against the real archive by the ROM source suites.
local function installStoryEffectCompilerMock()
  local function descriptor(key)
    return {
      schema = "g4-model-v1",
      key = "field-effect:" .. key,
      kind = "nitro-dynamic",
      dynamic = {
        nodes = {},
        transformProgram = {},
        batches = { { geometry = "assets/generated/maps/geometry/mesh.g4mesh" } },
      },
      materials = { { id = 0, name = "effect", texture = "assets/generated/maps/textures/texture.png" } },
      animations = { { id = key, name = key, category = "joint", kind = "trs", frameCount = 8 } },
    }
  end
  -- The mock answers every mechanism prop the source selection declares, so the
  -- compiler's own coverage of that list never has to be restated here.
  package.loaded["romdump.src.digest.field.StoryEffectAssetCompiler"] = {
    compile = function(_, meshes, textures)
      assert(type(meshes) == "table" and type(textures) == "table", "mechanism props share the asset accumulators")
      local definitions, memberHashes = {}, {}
      for _, source in ipairs(SourceFieldEffects.mechanismPropModels) do
        definitions[source.key] = { model = descriptor(source.key) }
        memberHashes[#memberHashes + 1] = { memberId = source.modelMemberId, sha1 = source.key .. "-model" }
      end
      for _, source in ipairs(SourceFieldEffects.hideoutTrapModels) do
        definitions[source.key] = { model = descriptor(source.key) }
        memberHashes[#memberHashes + 1] = { memberId = source.memberId, sha1 = source.key .. "-model" }
      end
      local overlay = SourceFieldEffects.hideoutAlarmOverlay
      definitions[overlay.key] = {
        overlay = {
          texture = "assets/generated/maps/textures/overlay.png",
          width = 256,
          height = 256,
        },
      }
      memberHashes[#memberHashes + 1] = { memberId = overlay.screenMemberId, sha1 = "alarm-overlay" }
      -- The legendary-story scenes travel in the same story-effect bundle with
      -- their own member provenance, so the mock answers every kind the effect
      -- root publishes.
      for index, kind in ipairs(FieldEffectAssetCache.LEGEND_SCENE_KINDS) do
        definitions[kind] = { parts = { { model = descriptor(kind), clips = {} } } }
        memberHashes[#memberHashes + 1] = { memberId = 900 + index, sha1 = kind .. "-source" }
      end
      definitions.lance_departure = {
        model = descriptor("lance_departure"),
        clipIds = { "lance.departure.joint" },
        trainerSequences = {
          [1] = { frames = { {} } },
          [3] = { frames = { {} } },
        },
        flyer = {},
      }
      memberHashes[#memberHashes + 1] = { memberId = 950, sha1 = "lance-departure-source" }
      return { definitions = definitions, memberHashes = memberHashes }
    end,
  }
end

local function installLugiaCompilerMock()
  package.loaded["romdump.src.digest.field.LugiaAppearanceAssetCompiler"] = {
    compile = function()
      return {
        definition = { models = {} },
        meshes = {},
        textures = {},
        memberHashes = { { memberId = 2, sha1 = "lugia-model" } },
      }
    end,
  }
end

T.tests["compiles source-derived renderer 8 and 12 resources"] = function()
  local names = {
    "romdump.src.digest.field.FieldEntranceIndicatorCompiler",
    "romdump.src.digest.field.CelebiTimeTravelAssetCompiler",
    "romdump.src.digest.field.HoOhAppearanceAssetCompiler",
    "romdump.src.digest.field.LugiaAppearanceAssetCompiler",
    "romdump.src.digest.field.StoryEffectAssetCompiler",
    "libs.nds.src.nitro.g3d.Nsbmd",
    "libs.nds.src.nitro.g3d.Nsbtx",
    "libs.nds.src.nitro.g3d.NitroAnimation",
    "romdump.src.digest.field.FieldEffectPatternAnimation",
    "romdump.src.digest.model.ModelAssetCompiler",
    "romdump.src.digest.model.DynamicModelCompiler",
    "romdump.src.digest.model.MapPropAnimCompiler",
    "libs.assets.src.model.ModelAsset",
    "romdump.src.digest.Hashing",
    "romdump.src.config.FieldEffects",
    "romdump.src.digest.map.MapResolver",
    "romdump.src.digest.map.AreaData",
    "romdump.src.digest.map.LandData",
    "romdump.src.digest.map.BuildingModelCompiler",
  }
  local saved = {}
  for _, name in ipairs(names) do
    saved[name] = package.loaded[name]
  end

  local modelMembersBySection = {}
  local invalidSelector = false
  package.loaded["romdump.src.config.FieldEffects"] = {
    archive = { alias = "field_static_models" },
    animationArchive = { alias = "field_static_models" },
    scriptMoveEffects = {
      archive = { alias = "script_field_move_models" },
      models = {
        cut = { modelMemberId = 3, animationMembers = { 0, 1, 2 } },
        rock_smash = { modelMemberId = 8, animationMembers = { 4, 5, 6, 7 } },
        headbutt = { modelMemberId = 19, animationMembers = { 17, 18 } },
        sweet_scent = { modelMemberId = 23, animationMembers = { 21, 22, 20 } },
        waterfall_splash = { modelMemberId = 14, animationMembers = { 12, 13 } },
        waterfall_loop = { modelMemberId = 11, animationMembers = { 9, 10 } },
        whirlpool = { modelMemberId = 16, animationMembers = { 15 } },
        rock_climb_attachment = {
          archive = { alias = "field_static_models", path = "a/1/0/3" },
          modelMemberId = 0x57,
          animationMembers = {},
        },
        fly_with_follower = {
          archive = { alias = "field_static_models", path = "a/1/0/3" },
          modelMemberId = 0x83,
          animationMembers = { 0xA7, 0xA5 },
        },
      },
    },
    effects = {
      warp_entrance = { renderer = 3, modelMembers = { 85 }, animationMembers = {} },
      tall_grass = {
        renderer = 8,
        modelMembers = { 126 },
        animationMembers = { 140 },
        lifecycle = { mode = "hold_until_owner_moves", holdFrame = 12 },
        placementOffset = { x = 0, y = 0, z = 0.625 },
      },
      very_tall_grass = {
        renderer = 12,
        modelMembers = { 122 },
        animationMembers = { 146 },
        lifecycle = { mode = "hold_until_owner_moves", holdFrame = 12 },
        placementOffset = { x = 0, y = 0, z = 0.625 },
      },
      trainer_reveal = {
        renderer = 1,
        modelMembers = { 124 },
        animationMembers = { 148 },
        lifecycle = { mode = "once", frameCount = 7 },
        placementOffset = { x = 0, y = 0, z = 0.5 },
      },
      apricorn_regrowth = {
        renderer = 13,
        modelMembers = { 128 },
        animationMembers = { 149 },
        lifecycle = { mode = "once", frameCount = 40, sequenceEnd = 9, playSpeeds = { 1, 1, 2, 2, 1 } },
        placementOffset = { x = 0, y = 0, z = 0.5 },
      },
      surf_attachment = {
        modelMembers = { 86 },
        animationMembers = {},
        presentation = {
          initialPlayerOffset = { x = 0, y = 4 / 16, z = 4 / 16 },
          oscillator = { initialY = 1 / 16, minY = 1 / 16, maxY = 4 / 16, stepY = (1 / 4) / 16 },
          playerBaseOffset = { x = 0, y = 4 / 16, z = 4 / 16 },
          attachmentBaseOffset = { x = 0, y = -1 / 16, z = 0 },
          yawDegrees = { north = 180, south = 0, west = 270, east = 90 },
        },
      },
      flash_darkness = { modelMembers = { 0x6A }, animationMembers = {} },
      follower_transition = {
        modelMembers = { 129, 104 },
        animationMembers = { 164 },
        animatedModelMember = 104,
        lifecycle = { mode = "once", preludeTicks = 2 },
        placementOffset = { x = 0, y = 6, z = 0 },
      },
      pokemon_center_heal = {
        mapSymbol = "MAP_CHERRYGROVE_POKECENTER_1F",
        anchorModelMemberId = 36,
        machineModelMemberId = 37,
        ballModelMemberId = 107,
        spawnIntervalSourceFrames = 12,
        placementSound = "SEQ_SE_DP_BOWA",
        fanfare = "SEQ_ME_ASA",
        ballPositionsFx32 = {
          { role = "northwest", x = -0x4800, y = 0xC000, z = -0x4800 },
          { role = "northeast", x = 0x4800, y = 0xC000, z = -0x4800 },
          { role = "west", x = -0x4800, y = 0xC000, z = 0 },
          { role = "east", x = 0x4800, y = 0xC000, z = 0 },
          { role = "southwest", x = -0x4800, y = 0xC000, z = 0x4800 },
          { role = "southeast", x = 0x4800, y = 0xC000, z = 0x4800 },
        },
      },
    },
    hallOfFame = SourceFieldEffects.hallOfFame,
    mechanismPropModels = {
      { key = "violet_gym_car", mapSymbol = "MAP_VIOLET_GYM", modelMemberId = 111 },
      { key = "azalea_gym_spinarak", mapSymbol = "MAP_AZALEA_GYM", modelMemberId = 118 },
      { key = "hall_of_fame_ball", mapSymbol = "MAP_POKEMON_LEAGUE_HALL_OF_FAME", modelMemberId = 107 },
    },
    hideoutEffectArchive = SourceFieldEffects.hideoutEffectArchive,
    hideoutTrapModels = {
      {
        key = "rocket_trap_electric",
        id = "electric",
        memberId = 10,
        animations = {
          { memberId = 11, format = "NSBCA", id = "rocket.trap.electric.joint", category = "joint", kind = "trs" },
        },
      },
    },
    hideoutAlarmOverlay = SourceFieldEffects.hideoutAlarmOverlay,
    followerReactions = SourceFieldEffects.followerReactions,
    followerReactionBase = SourceFieldEffects.followerReactionBase,
  }
  installCenterHealingMocks()
  installCelebiCompilerMock()
  installHoOhCompilerMock()
  installLugiaCompilerMock()
  installStoryEffectCompilerMock()
  package.loaded["libs.nds.src.nitro.g3d.Nsbmd"] = {
    decode = function(_, context)
      assert(context and context.section, "Nsbmd.decode context.section is required")
      local bucket = modelMembersBySection[context.section]
      if not bucket then
        bucket = {}
        modelMembersBySection[context.section] = bucket
      end
      bucket[#bucket + 1] = context.memberId
      return {
        models = { { name = "model-" .. context.memberId, materials = { { name = "effect" } } } },
        embeddedTextures = context.memberId == 128
            and {
              textures = { { name = "seed_kira.1" }, { name = "seed_kira.2" } },
              palettes = { { name = "seed_kira.1_pl" }, { name = "seed_kira.2_pl" } },
            }
          or {
            textures = { { name = "texture" } },
            palettes = { { name = "palette" } },
          },
      }
    end,
  }
  package.loaded["libs.nds.src.nitro.g3d.Nsbtx"] = {
    decode = function()
      return {
        textures = { { name = "texture" } },
        palettes = { { name = "palette" } },
      }
    end,
  }
  package.loaded["libs.nds.src.nitro.g3d.NitroAnimation"] = {
    decode = function(bytes)
      return {
        format = "NSBTA",
        bytes = bytes,
        animations = { { name = "mb_out", recordOffset = 0, resource = { numFrame = 8 } } },
      }
    end,
  }
  package.loaded["romdump.src.digest.field.FieldEffectPatternAnimation"] = {
    FORMAT = "FIELD_EFFECT_PATTERN",
    decode = function(_, context)
      if context.memberId == 149 then
        return {
          lastFrame = 5,
          keys = {
            { frame = 0, texIdx = 0, plttIdx = 0 },
            { frame = 5, texIdx = 1, plttIdx = 1 },
          },
        }
      end
      local lastFrame
      if context.memberId == 146 then
        lastFrame = 119
      elseif context.memberId == 148 then
        lastFrame = 6
      else
        lastFrame = 1
      end
      return {
        lastFrame = lastFrame,
        keys = { { frame = 0, texIdx = invalidSelector and 1 or 0, plttIdx = 0 } },
      }
    end,
  }
  package.loaded["romdump.src.digest.model.ModelAssetCompiler"] = {
    compileModel = function(_, _, _, _, context)
      return {
        unresolved = {},
        batches = { { geometry = { file = MapAssetCache.modelBankPath("mesh"), drawIndex = 0 } } },
        materials = {
          {
            name = context.modelName,
            texture = { file = MapAssetCache.textureBankPath("texture"), textureName = context.modelName },
          },
        },
      }
    end,
  }
  package.loaded["romdump.src.digest.model.MapPropAnimCompiler"] = {
    compileDecoded = function(decoded, opts)
      return {
        id = opts.id,
        name = opts.name,
        category = "material",
        kind = "pattern",
        frameCount = decoded.animations[1].resource.numFrame,
        tracks = { { target = "effect", targetIndex = 0 } },
        semanticNames = {},
        source = opts.source,
        compiled = {
          targets = {
            {
              name = "effect",
              index = 0,
              keys = decoded.animations[1].resource.targets
                and decoded.animations[1].resource.targets[1].keys,
            },
          },
        },
      }
    end,
  }
  package.loaded["romdump.src.digest.model.DynamicModelCompiler"] = {
    compile = function(_, _, _, animResult, _, memberId, meshes, textures)
      meshes["mesh"] = "G4GX-bank-bytes"
      textures["texture"] = "G4TX-bank-bytes"
      return {
        schema = "g4-model-v1",
        memberId = memberId,
        kind = "nitro-dynamic",
        dynamic = {
          nodes = {},
          transformProgram = {},
          batches = { { geometry = { file = MapAssetCache.modelBankPath("mesh"), drawIndex = 0 } } },
        },
        materials = {
          {
            id = 0,
            name = "effect",
            texture = { file = MapAssetCache.textureBankPath("texture"), textureName = "effect" },
            wrap = { x = "clamp", y = "clamp" },
            flip = { x = false, y = false },
          },
        },
        animations = animResult.clips,
      }, {}
    end,
  }
  package.loaded["libs.assets.src.model.ModelAsset"] = {
    SCHEMA = "g4-model-v1",
    validate = function() end,
    retargetGeometry = ModelAsset.retargetGeometry,
    retargetTexture = ModelAsset.retargetTexture,
  }
  package.loaded["romdump.src.digest.Hashing"] = {
    sha1hex = function(bytes)
      return "hash-" .. bytes
    end,
    hashLua = function()
      return "dependency-hash"
    end,
  }
  package.loaded["romdump.src.digest.field.FieldEntranceIndicatorCompiler"] = nil

  local ok, result, compiler, romFs = pcall(function()
    local compiler = require("romdump.src.digest.field.FieldEntranceIndicatorCompiler")
    local modelNarc = {
      memberCount = function()
        return 169
      end,
      readMember = function(_, memberId)
        return "model-" .. memberId
      end,
    }
    local animationNarc = {
      memberCount = function()
        return 169
      end,
      readMember = function(_, memberId)
        return "animation-" .. memberId
      end,
    }
    local openCount = 0
    local romFs = {
      openNarc = function()
        openCount = openCount + 1
        return openCount == 1 and modelNarc or animationNarc
      end,
      metadata = function()
        return { sha1 = "rom-sha1" }
      end,
    }
    return compiler.compile(romFs), compiler, romFs
  end)

  for _, name in ipairs(names) do
    package.loaded[name] = saved[name]
  end
  package.loaded["romdump.src.digest.field.FieldEntranceIndicatorCompiler"] = nil

  Assert.isTrue(ok, tostring(result))
  Assert.notNil(result.effects.script_move_effects, "source script move models compile into the field-effect bundle")
  Assert.notNil(
    result.effects.script_move_effects.modelByMove.sweet_scent,
    "the Sweet Scent follower prelude consumes its source model"
  )
  Assert.notNil(result.effects.script_move_effects.modelByMove.waterfall_splash)
  Assert.notNil(result.effects.script_move_effects.modelByMove.waterfall_loop)
  Assert.notNil(result.effects.script_move_effects.modelByMove.whirlpool)
  Assert.notNil(result.effects.script_move_effects.modelByMove.rock_climb_attachment)
  Assert.notNil(result.effects.script_move_effects.modelByMove.fly_with_follower)
  Assert.equal(
    result.effects.script_move_effects.modelByMove.rock_debris,
    result.effects.script_move_effects.modelByMove.rock_smash,
    "Dig and climbing debris reuse Rock Smash's source model and four clips"
  )
  local climbModelKey = result.effects.script_move_effects.modelByMove.rock_climb_attachment
  local climbModel
  for _, model in ipairs(result.effects.script_move_effects.models) do
    if model.key == climbModelKey then
      climbModel = model
      break
    end
  end
  Assert.notNil(climbModel, "the Rock Climb attachment is included in the prepared model bundle")
  Assert.equal(#climbModel.animations, 0, "the source attachment is a static model with no animation clips")
  Assert.deepEqual(distinctMembers(modelMembersBySection, "warp-entrance-effect"), { 85 }, "warp-entrance-effect")
  Assert.deepEqual(distinctMembers(modelMembersBySection, "tall-grass-renderer-8"), { 126 }, "tall-grass-renderer-8")
  Assert.deepEqual(distinctMembers(modelMembersBySection, "tall-grass-renderer-12"), { 122 }, "tall-grass-renderer-12")
  Assert.deepEqual(distinctMembers(modelMembersBySection, "trainer-reveal-effect"), { 124 }, "trainer-reveal-effect")
  Assert.deepEqual(
    distinctMembers(modelMembersBySection, "follower-reaction-model"),
    { 130 },
    "follower-reaction-model"
  )
  Assert.deepEqual(distinctMembers(modelMembersBySection, "surf-attachment-effect"), { 86 }, "surf-attachment-effect")
  Assert.deepEqual(distinctMembers(modelMembersBySection, "flash-darkness-effect"), { 0x6A }, "flash-darkness-effect")
  Assert.deepEqual(
    distinctMembers(modelMembersBySection, "follower-transition-effect"),
    { 104, 129 },
    "follower-transition-effect"
  )
  Assert.equal(result.effects.violet_gym_car.model.key, "field-effect:violet_gym_car")
  Assert.equal(result.effects.azalea_gym_spinarak.model.key, "field-effect:azalea_gym_spinarak")
  Assert.equal(result.index.effects.violet_gym_car.kind, "animated_model")
  Assert.equal(result.index.effects.azalea_gym_spinarak.kind, "animated_model")
  Assert.equal(
    result.index.effects.violet_gym_car.path,
    FieldEffectAssetCache.definitionPath("violet_gym_car"),
    "the mechanism props publish their own definition paths"
  )
  Assert.equal(result.effects.warp_entrance.model.kind, "static")
  Assert.isNil(result.effects.warp_entrance.model.animations)
  local animation = result.effects.tall_grass.model.animations[1]
  Assert.equal(animation.source.memberId, 140)
  Assert.equal(animation.frameCount, 13)
  Assert.equal(animation.source.type, "field-effect")
  Assert.equal(animation.source.format, "FIELD_EFFECT_PATTERN")
  Assert.equal(result.effects.tall_grass.model.kind, "nitro-dynamic")
  Assert.equal(result.effects.tall_grass.lifecycle.mode, "hold_until_owner_moves")
  Assert.equal(result.effects.tall_grass.lifecycle.holdFrame, 12)
  for _, kind in ipairs({ "ho_oh_appearance", "ho_oh_cinematic_first_shared", "ho_oh_cinematic_first_0" }) do
    Assert.notNil(result.effects[kind], kind .. " is published as an effect definition")
    Assert.deepEqual(
      result.index.effects[kind],
      { kind = "cinematic", definition = kind, path = FieldEffectAssetCache.definitionPath(kind) },
      kind .. " is indexed as a cinematic definition"
    )
  end
  Assert.isNil(result.effects.tall_grass.source)
  Assert.isNil(result.effects.tall_grass.animationSourceSha1)
  Assert.isNil(result.effects.tall_grass.lifetime)
  Assert.equal(result.effects.very_tall_grass.model.animations[1].source.memberId, 146)
  Assert.equal(result.effects.very_tall_grass.model.animations[1].frameCount, 120)
  Assert.equal(result.effects.very_tall_grass.model.kind, "nitro-dynamic")
  Assert.isNil(result.effects.very_tall_grass.lifetime)
  Assert.equal(result.effects.trainer_reveal.model.animations[1].source.memberId, 148)
  Assert.equal(result.effects.trainer_reveal.model.kind, "nitro-dynamic")
  Assert.equal(result.effects.trainer_reveal.lifecycle.mode, "once")
  Assert.equal(result.effects.trainer_reveal.lifecycle.frameCount, 7)
  Assert.equal(result.effects.trainer_reveal.placementOffset.x, 0)
  Assert.equal(result.effects.trainer_reveal.placementOffset.y, 0)
  Assert.equal(result.effects.trainer_reveal.placementOffset.z, 0.5)
  Assert.equal(result.effects.apricorn_regrowth.model.animations[1].source.memberId, 149)
  Assert.equal(result.effects.apricorn_regrowth.model.kind, "nitro-dynamic")
  Assert.equal(result.effects.apricorn_regrowth.lifecycle.mode, "once")
  Assert.equal(result.effects.apricorn_regrowth.lifecycle.frameCount, 40)
  Assert.equal(result.effects.apricorn_regrowth.placementOffset.z, 0.5)
  Assert.equal(result.index.effects.apricorn_regrowth.kind, "animated_model")
  Assert.deepEqual(result.effects.apricorn_regrowth.model.animations[1].compiled.targets[1].keys, {
    { frame = 0, texIdx = 0, plttIdx = 0 },
    { frame = 4, texIdx = 1, plttIdx = 1 },
    { frame = 10, texIdx = 0, plttIdx = 0 },
    { frame = 14, texIdx = 1, plttIdx = 1 },
    { frame = 20, texIdx = 0, plttIdx = 0 },
    { frame = 22, texIdx = 1, plttIdx = 1 },
    { frame = 25, texIdx = 0, plttIdx = 0 },
    { frame = 27, texIdx = 1, plttIdx = 1 },
    { frame = 30, texIdx = 0, plttIdx = 0 },
    { frame = 34, texIdx = 1, plttIdx = 1 },
  }, "the five source plays at speeds 1, 1, 2, 2, 1 expand to one 40-tick schedule")
  Assert.equal(result.effects.follower_reaction_1.model.key, "field-effect:follower-reaction-1")
  Assert.equal(result.effects.follower_reaction_1.model.animations[1].source.memberId, 150)
  Assert.equal(result.effects.follower_reaction_1.lifecycle.mode, "once")
  local surf = result.effects.surf_attachment
  Assert.notNil(surf)
  Assert.equal(surf.model.kind, "static")
  Assert.isNil(surf.model.animations)
  Assert.isNil(surf.lifecycle)
  Assert.isNil(surf.source)
  Assert.equal(surf.presentation.initialPlayerOffset.x, 0)
  Assert.equal(surf.presentation.initialPlayerOffset.y, 4 / 16)
  Assert.equal(surf.presentation.initialPlayerOffset.z, 4 / 16)
  Assert.equal(surf.presentation.oscillator.initialY, 1 / 16)
  Assert.equal(surf.presentation.oscillator.minY, 1 / 16)
  Assert.equal(surf.presentation.oscillator.maxY, 4 / 16)
  Assert.equal(surf.presentation.oscillator.stepY, (1 / 4) / 16)
  Assert.equal(surf.presentation.playerBaseOffset.x, 0)
  Assert.equal(surf.presentation.playerBaseOffset.y, 4 / 16)
  Assert.equal(surf.presentation.playerBaseOffset.z, 4 / 16)
  Assert.equal(surf.presentation.attachmentBaseOffset.x, 0)
  Assert.equal(surf.presentation.attachmentBaseOffset.y, -1 / 16)
  Assert.equal(surf.presentation.attachmentBaseOffset.z, 0)
  Assert.equal(surf.presentation.yawDegrees.north, 180)
  Assert.equal(surf.presentation.yawDegrees.south, 0)
  Assert.equal(surf.presentation.yawDegrees.west, 270)
  Assert.equal(surf.presentation.yawDegrees.east, 90)
  Assert.equal(result.index.effects.surf_attachment.kind, "model")
  Assert.equal(result.index.effects.surf_attachment.definition, "surf_attachment")
  Assert.equal(result.effects.flash_darkness.model.kind, "static")
  Assert.equal(result.effects.flash_darkness.model.key, "field-effect:flash-darkness")
  Assert.equal(result.index.effects.flash_darkness.kind, "model")
  local transition = result.effects.follower_transition
  Assert.notNil(transition, "the transition must compile from the traced members")
  Assert.equal(#transition.models, 2)
  Assert.equal(transition.models[1].key, "follower-transition-model-129")
  Assert.equal(transition.models[1].kind, "static")
  Assert.equal(transition.models[2].key, "follower-transition-model-104")
  Assert.equal(transition.models[2].kind, "nitro-dynamic")
  local transitionClip = assert(transition.models[2].animations[1])
  Assert.equal(transitionClip.source.memberId, 164)
  Assert.equal(transitionClip.source.format, "NSBTA")
  Assert.equal(transitionClip.frameCount, 8)
  Assert.equal(transition.lifecycle.mode, "once")
  Assert.equal(transition.lifecycle.frameCount, 8)
  Assert.equal(transition.lifecycle.preludeTicks, 2)
  Assert.equal(transition.placementOffset.x, 0)
  Assert.equal(transition.placementOffset.y, 0.375)
  Assert.equal(transition.placementOffset.z, 0)
  local centerHeal = result.effects.pokemon_center_heal
  Assert.equal(#centerHeal.models, 1)
  Assert.equal(centerHeal.models[1].key, "ball")
  Assert.equal(result.index.effects.pokemon_center_heal.kind, "healing")
  Assert.equal(result.index.effects.pokemon_center_heal.definition, "pokemon_center_heal")
  Assert.equal(centerHeal.anchorModelKey, "anchor")
  Assert.equal(centerHeal.machineModelKey, "machine")
  Assert.equal(centerHeal.machineAnimation, "moniter_mb")
  Assert.equal(centerHeal.machineAnimationFrameCount, 32)
  Assert.equal(centerHeal.ballAnimation, "pc_mb")
  Assert.equal(centerHeal.spawnIntervalSourceFrames, 12)
  Assert.equal(centerHeal.placementSound, "SEQ_SE_DP_BOWA")
  Assert.equal(centerHeal.fanfare, "SEQ_ME_ASA")
  Assert.equal(#centerHeal.ballPositions, 6)
  Assert.equal(centerHeal.ballPositions[1].role, "northwest")
  Assert.deepEqual(centerHeal.ballPositions[1].offset, { x = -0.28125, y = 0.75, z = -0.28125 })
  Assert.equal(centerHeal.ballPositions[2].role, "northeast")
  Assert.deepEqual(centerHeal.ballPositions[2].offset, { x = 0.28125, y = 0.75, z = -0.28125 })
  Assert.equal(centerHeal.ballPositions[3].role, "west")
  Assert.deepEqual(centerHeal.ballPositions[3].offset, { x = -0.28125, y = 0.75, z = 0 })
  Assert.equal(centerHeal.ballPositions[4].role, "east")
  Assert.deepEqual(centerHeal.ballPositions[4].offset, { x = 0.28125, y = 0.75, z = 0 })
  Assert.equal(centerHeal.ballPositions[5].role, "southwest")
  Assert.deepEqual(centerHeal.ballPositions[5].offset, { x = -0.28125, y = 0.75, z = 0.28125 })
  Assert.equal(centerHeal.ballPositions[6].role, "southeast")
  Assert.deepEqual(centerHeal.ballPositions[6].offset, { x = 0.28125, y = 0.75, z = 0.28125 })
  Assert.deepEqual(centerHeal.models[1].dynamic.batches[1].geometry, {
    file = FieldEffectAssetCache.geometryPath("mesh"),
    drawIndex = 0,
  })

  -- The League ending's Hall of Fame machine: the ball model travels alone
  -- with its one source clip, and the machine itself is the room's placement.
  local hallOfFame = result.effects.hall_of_fame_machine
  Assert.equal(result.index.effects.hall_of_fame_machine.kind, "hall_of_fame")
  Assert.equal(result.index.effects.hall_of_fame_machine.definition, "hall_of_fame_machine")
  Assert.equal(result.index.effects.lance_departure.kind, "lance_departure")
  Assert.equal(result.index.effects.lance_departure.definition, "lance_departure")
  Assert.equal(hallOfFame.machineModelMemberId, 38)
  Assert.equal(#hallOfFame.models, 1)
  Assert.equal(hallOfFame.models[1].key, "field-effect:hall_of_fame_ball")
  Assert.equal(hallOfFame.ballAnimation, "hall_of_fame_ball")
  Assert.equal(hallOfFame.ballAnimationFrameCount, 8)
  Assert.equal(hallOfFame.spawnIntervalSourceFrames, 15)
  Assert.equal(hallOfFame.placementSound, "SEQ_SE_DP_BOWA")
  Assert.equal(#hallOfFame.ballPositions, 6)
  Assert.deepEqual(
    hallOfFame.ballPositions[1],
    { role = "northwest", offset = { x = -0.28125, y = 0.75, z = -0.28125 } }
  )
  for _, kind in ipairs(FieldEffectAssetCache.LEGEND_SCENE_KINDS) do
    Assert.notNil(result.effects[kind], kind .. " is published as an effect definition")
  end

  invalidSelector = true
  local invalidOk, invalidErr = pcall(compiler.compile, romFs)
  Assert.isFalse(invalidOk)
  Assert.isTrue(Errors.is(invalidErr))
  Assert.equal(invalidErr.code, "FIELD_EFFECT_SOURCE_INVALID")
end

T.tests["rewrites compiled geometry and texture references into the effect root"] = function()
  local names = {
    "romdump.src.digest.field.FieldEntranceIndicatorCompiler",
    "romdump.src.digest.field.CelebiTimeTravelAssetCompiler",
    "romdump.src.digest.field.HoOhAppearanceAssetCompiler",
    "romdump.src.digest.field.LugiaAppearanceAssetCompiler",
    "romdump.src.digest.field.StoryEffectAssetCompiler",
    "libs.nds.src.nitro.g3d.Nsbmd",
    "libs.nds.src.nitro.g3d.Nsbtx",
    "libs.nds.src.nitro.g3d.NitroAnimation",
    "romdump.src.digest.field.FieldEffectPatternAnimation",
    "romdump.src.digest.model.ModelAssetCompiler",
    "romdump.src.digest.model.DynamicModelCompiler",
    "romdump.src.digest.model.MapPropAnimCompiler",
    "libs.assets.src.model.ModelAsset",
    "romdump.src.digest.Hashing",
    "romdump.src.digest.map.MapResolver",
    "romdump.src.digest.map.AreaData",
    "romdump.src.digest.map.LandData",
    "romdump.src.digest.map.BuildingModelCompiler",
  }
  local saved = {}
  for _, name in ipairs(names) do
    saved[name] = package.loaded[name]
  end
  package.loaded["libs.nds.src.nitro.g3d.Nsbmd"] = {
    decode = function()
      return {
        models = { { name = "mock-effect", materials = { { name = "target" } } } },
        embeddedTextures = {
          textures = { { name = "texture" } },
          palettes = { { name = "palette" } },
        },
      }
    end,
  }
  package.loaded["libs.nds.src.nitro.g3d.Nsbtx"] = {
    decode = function()
      return {
        textures = { { name = "texture" } },
        palettes = { { name = "palette" } },
      }
    end,
  }
  package.loaded["libs.nds.src.nitro.g3d.NitroAnimation"] = {
    decode = function(bytes)
      return {
        format = "NSBTA",
        bytes = bytes,
        animations = { { name = "mb_out", recordOffset = 0, resource = { numFrame = 8 } } },
      }
    end,
  }
  package.loaded["romdump.src.digest.field.FieldEffectPatternAnimation"] = {
    FORMAT = "FIELD_EFFECT_PATTERN",
    decode = function(_, context)
      local memberId = context and context.memberId or 0
      local lastFrame = memberId == 148 and 6 or 0
      return {
        frameCount = 1,
        keys = { { frame = 0, texIdx = 0, plttIdx = 0 } },
        lastFrame = lastFrame,
      }
    end,
  }
  package.loaded["romdump.src.digest.model.ModelAssetCompiler"] = {
    compileModel = function(_, _, meshes, textures)
      meshes.mesh = "G4GX-bank-bytes"
      textures.texture = "G4TX-bank-bytes"
      return {
        unresolved = {},
        batches = { { geometry = { file = MapAssetCache.modelBankPath("mesh"), drawIndex = 0 } } },
        materials = {
          { name = "effect", texture = { file = MapAssetCache.textureBankPath("texture"), textureName = "effect" } },
        },
      }
    end,
  }
  package.loaded["romdump.src.digest.model.MapPropAnimCompiler"] = {
    compileDecoded = function(decoded, opts)
      return {
        id = opts.id,
        name = opts.name,
        category = "joint",
        kind = "trs",
        frameCount = decoded.animations[1].resource.numFrame,
        tracks = { { target = "target", targetIndex = 0 } },
        semanticNames = {},
        source = opts.source,
        compiled = {},
      }
    end,
  }
  package.loaded["romdump.src.digest.model.DynamicModelCompiler"] = {
    compile = function(_, _, _, animResult, _, memberId, meshes, textures)
      meshes.mesh = "G4GX-bank-bytes"
      textures.texture = "G4TX-bank-bytes"
      return {
        schema = "g4-model-v1",
        memberId = memberId,
        kind = "nitro-dynamic",
        dynamic = {
          nodes = {},
          transformProgram = {},
          batches = { { geometry = { file = MapAssetCache.modelBankPath("mesh"), drawIndex = 0 } } },
        },
        materials = {
          {
            id = 0,
            name = "effect",
            texture = { file = MapAssetCache.textureBankPath("texture"), textureName = "effect" },
          },
        },
        animations = animResult.clips,
      }, {}
    end,
  }
  package.loaded["libs.assets.src.model.ModelAsset"] = {
    SCHEMA = "g4-model-v1",
    validate = function() end,
    retargetGeometry = ModelAsset.retargetGeometry,
    retargetTexture = ModelAsset.retargetTexture,
  }
  package.loaded["romdump.src.digest.Hashing"] = {
    sha1hex = function()
      return "rom-hash"
    end,
    hashLua = function()
      return "dependency-hash"
    end,
  }
  installCenterHealingMocks()
  installCelebiCompilerMock()
  installHoOhCompilerMock()
  installLugiaCompilerMock()
  installStoryEffectCompilerMock()
  package.loaded["romdump.src.digest.field.FieldEntranceIndicatorCompiler"] = nil

  local ok, result = pcall(function()
    local compiler = require("romdump.src.digest.field.FieldEntranceIndicatorCompiler")
    local romFs = {
      openNarc = function()
        return {
          memberCount = function()
            return 169
          end,
          readMember = function()
            return "member-85"
          end,
        }
      end,
      metadata = function()
        return { sha1 = "rom-sha1" }
      end,
    }
    return compiler.compile(romFs)
  end)
  for _, name in ipairs(names) do
    package.loaded[name] = saved[name]
  end
  package.loaded["romdump.src.digest.field.FieldEntranceIndicatorCompiler"] = nil
  Assert.isTrue(ok, tostring(result))
  Assert.deepEqual(result.model.batches[1].geometry, {
    file = FieldEffectAssetCache.geometryPath("mesh"),
    drawIndex = 0,
  })
  Assert.deepEqual(result.model.materials[1].texture, {
    file = FieldEffectAssetCache.texturePath("texture"),
    textureName = "effect",
  })
  Assert.notNil(result.effects.follower_transition, "the transition compiles alongside the entrance effects")
  Assert.isNil(result.model.memberId)
  Assert.isNil(result.manifest)
  Assert.isNil(result.archive)
  Assert.isNil(result.memberId)
  Assert.isNil(result.romSha1)
end

return T
