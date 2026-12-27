-- Safari object-model finalizer: the manifest descriptors carry the
-- semantic key, static descriptors carry no source member id, and clip ids
-- name the model key and the source animation member without provenance.

local Assert = require("tests.support.Assert")
local SafariDecorationSources = require("romdump.src.config.SafariDecorationSources")
local SafariObjectModels = require("romdump.src.build.recipes.menus.SafariObjectModels")

local T = {}

local function leafResults(descriptorFor)
  local results = {}
  for key in pairs(SafariDecorationSources.buildModels) do
    results["safari-object-model." .. key] = { selections = { { descriptor = descriptorFor(key) } } }
  end
  return results
end

function T.finalizer_names_clips_by_model_key_and_drops_static_member_ids()
  local animatedKey, staticKey
  for key in pairs(SafariDecorationSources.buildModels) do
    if animatedKey == nil then
      animatedKey = key
    else
      staticKey = key
      break
    end
  end
  local finalized = SafariObjectModels.buildSafariObjectModelsFinalize(leafResults(function(key)
    if key == animatedKey then
      return {
        kind = "nitro-dynamic",
        memberId = 211,
        animations = { { id = "build_anim-246", source = { memberId = 246, sha1 = "x" } } },
      }
    end
    return { kind = "static", memberId = 189 }
  end))
  local models = finalized.records[1].value.models
  local animated = models[animatedKey]
  Assert.equal(animated.key, animatedKey)
  Assert.equal(animated.memberId, 211)
  Assert.equal(animated.animations[1].id, animatedKey .. ".246")
  Assert.isNil(animated.animations[1].source)
  Assert.equal(models[staticKey].key, staticKey)
  Assert.isNil(models[staticKey].memberId)
end

return { tests = T }
