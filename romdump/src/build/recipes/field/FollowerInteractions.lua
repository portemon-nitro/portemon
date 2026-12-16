-- Follower-interactions family source bindings and catalog finalize:
-- the native hgss.follower_interactions leaf decodes the interaction
-- archives and name banks into a catalog projection; the emit.bundle
-- root publishes catalog, provenance and the marker whose dependency
-- hash covers the catalog itself (the preserved cache contract).

local Cache = require("libs.assets.src.field.FollowerInteractionCache")
local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
local HgssArchives = require("romdump.src.config.HgssArchives")
local Sources = require("romdump.src.config.FollowerInteractionSources")
local FieldEffects = require("romdump.src.config.FieldEffects")
local FieldMessages = require("romdump.src.config.FieldMessages")
local MonSources = require("romdump.src.config.MonSources")

local literal = require("romdump.src.build.recipes.field.FieldEntry").literal

local LEAF_NAME = "follower-interactions.catalog"

local function reactionDefinitions()
  local definitions = {}
  for selector = 1, 14 do
    local definition = "follower_reaction_" .. selector
    definitions[#definitions + 1] = {
      definition = definition,
      resourceKey = FieldEffectAssetCache.definitionPath(definition),
    }
  end
  return definitions
end

local function families(version, ctx)
  local leaf = {
    name = LEAF_NAME,
    operation = "hgss.follower_interactions",
    sources = {
      rules = { kind = "rom_file", path = HgssArchives.resolve(Sources.ARCHIVES.rules, version.id).path },
      programs = {
        kind = "rom_file",
        path = HgssArchives.resolve(Sources.ARCHIVES.programs, version.id).path,
      },
      motions = {
        kind = "rom_file",
        path = HgssArchives.resolve(Sources.ARCHIVES.motions, version.id).path,
      },
      speciesClasses = {
        kind = "rom_file",
        path = HgssArchives.resolve(Sources.ARCHIVES.speciesClasses, version.id).path,
      },
      messages = { kind = "rom_file", path = HgssArchives.resolve("messages", version.id).path },
    },
    parameters = {
      versionId = version.id,
      schema = Cache.SCHEMA,
      ruleSize = Sources.RULE_SIZE,
      commonRuleCount = Sources.COMMON_RULE_COUNT,
      sectionRuleCount = Sources.SECTION_RULE_COUNT,
      mapSectionCount = Sources.MAP_SECTION_COUNT,
      programSize = Sources.PROGRAM_SIZE,
      programCount = 1023,
      motionSize = Sources.MOTION_SIZE,
      motionCount = 108,
      speciesClassSize = Sources.SPECIES_CLASS_SOURCE_SIZE,
      speciesClassCount = 1,
      maxSpecies = MonSources.MAX_SPECIES,
      accessoryCount = Sources.ACCESSORY_COUNT,
      plainAccessoryBank = Sources.PLAIN_ACCESSORY_BANK,
      articleAccessoryBank = Sources.ARTICLE_ACCESSORY_BANK,
      locationBank = 279,
      originLocationBank = 281,
      sectionIds = ctx.sectionIds,
      reactionDefinitions = reactionDefinitions(),
      charmap = {
        version = FieldMessages.charmapVersion,
        glyphs = (function()
          local rows = {}
          for _, row in ipairs(ctx.glyphs) do
            rows[#rows + 1] = { code = row.id, text = row.value }
          end
          return rows
        end)(),
        controlNames = (function()
          local rows = {}
          for _, row in ipairs(ctx.controlNames) do
            rows[#rows + 1] = { code = row.id, name = row.value }
          end
          return rows
        end)(),
      },
    },
    outputs = {},
    size = "normal",
  }
  local root = {
    name = "follower-interactions",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      catalog = { kind = "file", path = Cache.catalogPath() },
      provenance = { kind = "file", path = Cache.dir() .. "/provenance.lua" },
      marker = { kind = "file", path = Cache.markerPath() },
    },
    size = "normal",
  }
  return { leaf, root }
end

-- Builds the follower-interactions emit.bundle finalize payload from the
-- adopted catalog projection. The marker dependency fragment is copied
-- field-for-field from the retired Lua compiler; `references` names the
-- field-effects reaction definitions the catalog points at, satisfied by
-- the declared field-effects provider edge.
local function buildFollowerInteractionsFinalize(results, romSha1, versionId)
  local Hashing = require("romdump.src.digest.Hashing")
  local result = assert(results[LEAF_NAME], "follower-interactions finalize needs the adopted catalog result")
  local catalog = result.catalog
  assert(type(catalog) == "table", "follower catalog projection is absent")
  local valid, err = Cache.validateCatalog(catalog)
  assert(valid, "compiled follower catalog satisfies its record: " .. tostring(err and err.message))
  local provenance = {
    source = "the retail ROM",
    archives = {
      rules = Sources.ARCHIVES.rules,
      programs = Sources.ARCHIVES.programs,
      motions = Sources.ARCHIVES.motions,
      speciesClasses = Sources.ARCHIVES.speciesClasses,
    },
  }
  local marker = Cache.marker(
    romSha1,
    Hashing.hashLua({
      version = versionId,
      provenance = provenance,
      memberCounts = {
        rules = Sources.MAP_SECTION_COUNT + 1,
        programs = 1023,
        motions = 108,
        speciesClasses = 1,
      },
      nameBanks = result.nameBanks,
      catalog = catalog,
      fieldReactions = FieldEffects.followerReactions,
    })
  )
  local references = {}
  for _, definition in ipairs(reactionDefinitions()) do
    references[#references + 1] = definition.resourceKey
  end
  table.sort(references)
  return {
    records = {
      { role = "catalog", kind = "lua", value = literal(catalog) },
      { role = "provenance", kind = "lua", value = literal(provenance) },
      { role = "marker", kind = "bytes", value = marker },
    },
    references = references,
  }
end

return {
  buildFollowerInteractionsFinalize = buildFollowerInteractionsFinalize,
  families = families,
  LEAF_NAME = LEAF_NAME,
}
