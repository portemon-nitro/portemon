-- Safari object-model closure recipe: one building-model leaf per
-- semantic decoration key over the exterior build-model archive,
-- finalized into the shared descriptor bundle the preview and field
-- projection consume by semantic key.

local SafariDecorationSources = require("romdump.src.config.SafariDecorationSources")
local Hashing = require("romdump.src.build.Hashing")
local HgssArchives = require("romdump.src.config.HgssArchives")
local Field = require("romdump.src.build.recipes.Field")
local FieldEffects = require("romdump.src.config.FieldEffects")
local MapCatalog = require("romdump.src.config.MapSources").catalog
local SafariObjectModelCache = require("libs.assets.src.SafariObjectModelCache")
local ModelAsset = require("libs.assets.src.model.ModelAsset")
local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral

local SafariObjectModels = {}

local SOURCE_ALIASES = {
  mapMatrices = "map_matrices",
  areaData = "area_data",
  areaBuildConfig = "area_build_config",
  landData = "land_data",
  buildingTextures = "building_textures",
  interiorBuildModels = "interior_build_models",
  interiorBuildAnimList = "interior_build_anim_list",
  exteriorBuildModels = "exterior_build_models",
  exteriorBuildAnimList = "exterior_build_anim_list",
  buildAnim = "build_anim",
}

local function sortedModelKeys()
  local keys = {}
  for key in pairs(SafariDecorationSources.buildModels) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  return keys
end

function SafariObjectModels.families(version)
  local sources = {}
  for role, alias in pairs(SOURCE_ALIASES) do
    sources[role] = { kind = "rom_file", path = HgssArchives.resolve(alias, version.id).path }
  end
  local mapRecord = Field.mapRecord(MapCatalog.require(FieldEffects.mechanismPropModels[1].mapSymbol))
  local geometryBank = {
    kind = "key",
    directory = SafariObjectModelCache.assetDir() .. "/geometry",
    suffix = ".g4gx",
  }
  local textureBank = {
    kind = "key",
    directory = SafariObjectModelCache.assetDir() .. "/textures",
    suffix = ".g4tx",
  }
  local leaves = {}
  for _, key in ipairs(sortedModelKeys()) do
    leaves[#leaves + 1] = {
      name = "safari-object-model." .. key,
      operation = "hgss.building_model",
      sources = sources,
      parameters = {
        mapRecord = mapRecord,
        selections = {
          {
            modelMemberId = SafariDecorationSources.buildModels[key],
            placed = false,
            descriptorKey = key,
          },
        },
      },
      outputs = { geometryBanks = geometryBank, textureBanks = textureBank },
      size = "heavy",
    }
  end
  leaves[#leaves + 1] = {
    name = "safari-object-models",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = SafariObjectModelCache.manifestPath() },
      provenance = { kind = "file", path = SafariObjectModelCache.provenancePath() },
      marker = { kind = "file", path = SafariObjectModelCache.markerPath() },
    },
    size = "normal",
  }
  return leaves
end

function SafariObjectModels.buildSafariObjectModelsFinalize(results, romSha1)
  local models = {}
  for _, key in ipairs(sortedModelKeys()) do
    local leaf = assert(results["safari-object-model." .. key], "safari object model leaf is missing: " .. key)
    local selection = assert(leaf.selections[1], "safari object model leaf has no selection: " .. key)
    local descriptor = selection.descriptor
    descriptor.key = key
    ModelAsset.validate(descriptor)
    models[key] = descriptor
  end
  local manifest = {
    schema = SafariObjectModelCache.SCHEMA,
    models = models,
  }
  local dependencies = {
    {
      name = "assetContract",
      sha1 = SafariObjectModelCache.FORMAT .. ":" .. SafariObjectModelCache.SCHEMA,
    },
    { name = "safariDecorationSources", sha1 = Hashing.hashLua(SafariDecorationSources) },
  }
  local provenance = {
    cacheFormat = SafariObjectModelCache.FORMAT,
    schema = SafariObjectModelCache.SCHEMA,
    versionRomSha1 = romSha1,
    source = martCopy(SafariDecorationSources.provenance),
    dependencies = dependencies,
    dependencyHash = Hashing.hashLua(dependencies),
  }
  return {
    records = {
      { role = "manifest", kind = "lua", value = martLiteral(manifest) },
      { role = "marker", kind = "bytes", value = SafariObjectModelCache.marker(romSha1, provenance.dependencyHash) },
      { role = "provenance", kind = "lua", value = martLiteral(provenance) },
    },
    references = SafariObjectModelCache.referencedPaths(manifest),
  }
end

return SafariObjectModels
