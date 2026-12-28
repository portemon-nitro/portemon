-- The entrance-effect runtime composition loads every required field-effect
-- definition from the current generated bundle, including the persistent
-- player surf attachment.

local Assert = require("tests.support.Assert")
local Contract = require("libs.assets.src.DerivedAssetContract")
local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
local FieldEntranceIndicatorRuntime = require("game.hgss.src.field.FieldEntranceIndicatorRuntime")
local ModelAsset = require("libs.assets.src.model.ModelAsset")

local T = { tests = {} }

local KINDS = {
  "warp_entrance",
  "tall_grass",
  "very_tall_grass",
  "trainer_reveal",
  "apricorn_regrowth",
  "surf_attachment",
  "flash_darkness",
  "script_move_effects",
  "pokemon_center_heal",
  "violet_gym_car",
  "azalea_gym_spinarak",
  "ecruteak_gym_candle",
  "blackthorn_gym_platform_wide",
  "blackthorn_gym_platform_narrow",
  "hall_of_fame_machine",
  "lance_departure",
}
-- The legendary-story effects the runtime loads, keyed by their index entry kind
-- (the model scenes and the Arceus montage application).
local LEGEND_SCENES = {}
for _, kind in ipairs(FieldEffectAssetCache.LEGEND_SCENE_KINDS) do
  LEGEND_SCENES[kind] = FieldEffectAssetCache.legendSceneEntryKind(kind)
  KINDS[#KINDS + 1] = kind
end
for selector = 1, 14 do
  KINDS[#KINDS + 1] = "follower_reaction_" .. selector
end

local function staticModel(key)
  return {
    schema = ModelAsset.SCHEMA,
    key = key,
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
      },
    },
  }
end

local function cacheWithIndexSchema(schema)
  local index = { schema = schema, effects = {} }
  for _, kind in ipairs(KINDS) do
    index.effects[kind] = { definition = kind, path = FieldEffectAssetCache.definitionPath(kind) }
  end
  index.effects.script_move_effects = {
    kind = "script_move_effects",
    definition = "script_move_effects",
    path = FieldEffectAssetCache.definitionPath("script_move_effects"),
  }
  index.effects.pokemon_center_heal = {
    kind = "healing",
    definition = "pokemon_center_heal",
    path = FieldEffectAssetCache.definitionPath("pokemon_center_heal"),
  }
  index.effects.hall_of_fame_machine = {
    kind = "hall_of_fame",
    definition = "hall_of_fame_machine",
    path = FieldEffectAssetCache.definitionPath("hall_of_fame_machine"),
  }
  index.effects.lance_departure = {
    kind = "lance_departure",
    definition = "lance_departure",
    path = FieldEffectAssetCache.definitionPath("lance_departure"),
  }
  for kind, entryKind in pairs(LEGEND_SCENES) do
    index.effects[kind] = {
      kind = entryKind,
      definition = kind,
      path = FieldEffectAssetCache.definitionPath(kind),
    }
  end
  return {
    loadLua = function(_, path)
      if path == FieldEffectAssetCache.indexPath() then
        return index
      end
      local kind = path:match("/([^/]+)%.lua$")
      if kind == "surf_attachment" then
        return {
          model = staticModel("field-effect:surf-attachment"),
          presentation = {
            initialPlayerOffset = { x = 0, y = 4 / 16, z = 4 / 16 },
            oscillator = { initialY = 1 / 16, minY = 1 / 16, maxY = 4 / 16, stepY = (1 / 4) / 16 },
            playerBaseOffset = { x = 0, y = 4 / 16, z = 4 / 16 },
            attachmentBaseOffset = { x = 0, y = -1 / 16, z = 0 },
            yawDegrees = { north = 180, south = 0, west = 270, east = 90 },
          },
        }
      end
      if kind == "script_move_effects" then
        return { models = {} }
      end
      if kind == "flash_darkness" then
        return { model = staticModel("field-effect:flash-darkness") }
      end
      if kind == "warp_entrance" then
        return { model = staticModel("field-effect:warp-entrance"), lifetime = 1 }
      end
      if kind:match("^follower_reaction_%d+$") then
        return { definition = kind, model = staticModel("field-effect:follower-reaction-" .. kind:match("(%d+)$")) }
      end
      if kind == "pokemon_center_heal" then
        return { models = { staticModel("field-effect:pokemon-center-heal-ball") } }
      end
      if kind == "hall_of_fame_machine" then
        return { models = { staticModel("field-effect:hall-of-fame-ball") } }
      end
      if kind == "lance_departure" then
        return {
          model = staticModel("field-effect:lance-departure"),
          clipIds = { "lance.departure.joint" },
          trainerSequences = {
            [1] = { frames = { {} } },
            [3] = { frames = { {} } },
          },
          flyer = {},
        }
      end
      local sceneKind = LEGEND_SCENES[kind]
      if sceneKind == "scene" then
        return { parts = { { model = staticModel("field-effect:" .. kind .. "-part"), clips = {} } } }
      end
      if sceneKind == "montage" then
        return {
          bgm = "SEQ_GS_E_ARCEUS",
          timeline = { { 0 } },
          layers = { [1] = { path = "layer", width = 8, height = 8 } },
          sprite = { path = "sprite", width = 8, height = 8 },
        }
      end
      return { model = staticModel("field-effect:" .. kind) }
    end,
  }
end

T.tests["loads current field effects including all follower reactions"] = function()
  local bundle = FieldEntranceIndicatorRuntime.load(cacheWithIndexSchema(Contract.fieldEffects.indexSchema))
  Assert.equal(bundle.schema, Contract.fieldEffects.indexSchema)
  for _, kind in ipairs(KINDS) do
    Assert.notNil(bundle.effects[kind], "runtime must load " .. kind)
  end
  local surf = assert(bundle.effects.surf_attachment)
  ModelAsset.validate(surf.model)
  Assert.equal(surf.model.kind, "static")
  Assert.equal(surf.presentation.oscillator.stepY, (1 / 4) / 16)
  Assert.equal(surf.presentation.yawDegrees.north, 180)
  Assert.equal(surf.presentation.yawDegrees.south, 0)
  Assert.equal(surf.presentation.yawDegrees.west, 270)
  Assert.equal(surf.presentation.yawDegrees.east, 90)
  Assert.notNil(bundle.model)
end

T.tests["loads healing models as their own generated effect definition"] = function()
  local bundle = FieldEntranceIndicatorRuntime.load(cacheWithIndexSchema(Contract.fieldEffects.indexSchema))
  local healing = assert(bundle.effects.pokemon_center_heal)
  Assert.equal(#healing.models, 1)
  Assert.equal(healing.models[1].key, "field-effect:pokemon-center-heal-ball")
  Assert.isNil(healing.model, "the healing definition does not pretend to be a static entrance effect")
end

T.tests["rejects a stale field-effect index schema"] = function()
  local ok = pcall(FieldEntranceIndicatorRuntime.load, cacheWithIndexSchema("g4-field-effect-index-v1"))
  Assert.isFalse(ok, "a stale index schema must not load")
end

return T
