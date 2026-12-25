-- ROM conformance for the produced catalogs: the native mon, item and
-- pokedex catalogs in the prepared cache pass their Lua asset schemas and
-- carry the source facts the runtime gates on (the marsh rate, field-use
-- projection, pokedex area geometry and shape lists, and the follower
-- shiny idle pose). Reads the produced cache only; no commercial bytes
-- appear here.

local Assert = require("tests.support.Assert")
local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local ItemAssetSchema = require("libs.assets.src.ItemAssetSchema")
local ItemCache = require("libs.assets.src.ItemCache")
local MonAssetSchema = require("libs.assets.src.MonAssetSchema")
local MonBucket = require("tests.support.MonBucket")
local MonCache = require("libs.assets.src.MonCache")
local PokedexAssetSchema = require("libs.assets.src.PokedexAssetSchema")
local PokedexCache = require("libs.assets.src.PokedexCache")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

local function isU8(value)
  return type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 255
end

T["mon catalog passes its schema and every species carries a marsh rate"] = function(_, versionId)
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local catalog = MonCache.loadCatalog(cacheFs)
  local ok, err = pcall(MonAssetSchema.assertCatalog, catalog)
  Assert.isTrue(ok, versionId .. " mon catalog passes MonAssetSchema: " .. tostring(err))
  local count = 0
  for key, species in pairs(catalog.species) do
    count = count + 1
    Assert.isTrue(isU8(species.marshRate), versionId .. " species " .. key .. " marshRate is a byte")
  end
  Assert.isTrue(count > 400, versionId .. " mon catalog carries the species closure")
end

T["item catalog passes its schema and repels project their direct field use"] = function(_, versionId)
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local catalog = ItemCache.loadCatalog(cacheFs)
  local ok, err = pcall(ItemAssetSchema.assertCatalog, catalog)
  Assert.isTrue(ok, versionId .. " item catalog passes ItemAssetSchema: " .. tostring(err))
  Assert.equal(catalog.schema, "g4-item-catalog-v7", versionId .. " item catalog schema")
  local repel = assert(catalog.items.REPEL, versionId .. " REPEL is catalogued")
  Assert.equal(repel.fieldUseFunc, 19, versionId .. " REPEL carries the repel field-use function")
  Assert.deepEqual(repel.directUse, { kind = "repel", steps = 100 }, versionId .. " REPEL projects its direct use")
  local potion = assert(catalog.items.POTION, versionId .. " POTION is catalogued")
  Assert.isTrue(type(potion.fieldUseFunc) == "number", versionId .. " POTION carries a field-use function")
  Assert.isNil(potion.directUse, versionId .. " ordinary medicine carries no direct use")
end

T["pokedex catalog passes its schema and carries areas and shape lists"] = function(_, versionId)
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local monCatalog = MonCache.loadCatalog(cacheFs)
  local catalog = PokedexCache.loadCatalog(cacheFs)
  local validated, err = PokedexAssetSchema.validateCatalog(catalog, monCatalog)
  Assert.notNil(validated, versionId .. " pokedex catalog passes PokedexAssetSchema: " .. tostring(err))
  Assert.isNil(err, versionId .. " pokedex catalog validation is error-free")

  local dungeon = assert(catalog.areaGeometry["dex-dungeon-1"], versionId .. " publishes Sprout Tower geometry")
  Assert.deepEqual(dungeon.position, { x = 15, y = 7 }, versionId .. " Sprout Tower position")
  local route2 = assert(catalog.areaGeometry["dex-outdoor-44"], versionId .. " publishes Route 2 geometry")
  Assert.deepEqual(route2.rect, { x = 32, y = 4, width = 1, height = 3 }, versionId .. " Route 2 marker rect")

  local pikaShaped = false
  for profileName, profile in pairs(catalog.measurementProfiles) do
    Assert.isTrue(
      type(profile.shapes) == "table",
      versionId .. " measurement profile " .. profileName .. " carries shape lists"
    )
    local entries = 0
    for _, list in pairs(profile.shapes) do
      entries = entries + #list
      for _, key in ipairs(list) do
        if key == "PIKACHU" then
          pikaShaped = true
        end
      end
    end
    Assert.isTrue(entries > 0, versionId .. " measurement profile " .. profileName .. " shape lists are populated")
  end
  Assert.isTrue(pikaShaped, versionId .. " PIKACHU appears in a measurement shape list")
end

T["follower visuals carry a shiny idle pose in every direction"] = function(_, versionId)
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local catalog = MonBucket.openCatalogs(versionId)
  for _, species in ipairs({ "CHIKORITA", "CYNDAQUIL", "TOTODILE", "PIKACHU" }) do
    local descriptor =
      assert(catalog:followerSelection({ species = species, form = 0 }), species .. " carries a follower descriptor")
    local visual = cacheFs:loadLua(FieldActorCache.visualPath(descriptor.visualId))
    Assert.isTrue(type(visual) == "table", species .. " follower visual loads")
    Assert.isTrue(type(visual.directions) == "table", species .. " follower visual carries directions")
    local directions = 0
    for direction, set in pairs(visual.directions) do
      directions = directions + 1
      Assert.notNil(set.shiny_idle, species .. " direction " .. direction .. " carries a shiny_idle pose")
    end
    Assert.equal(directions, 4, species .. " follower visual carries four directions")
  end
end

local suite = RomSuite.fromFacts(T)
suite.metadata.capabilities = { "rom_dump" }
suite.metadata.derivedAssets = { "mon-catalog:global", "items:global", "pokedex-data:global", "actors:global" }
suite.metadata.tags = { "catalog", "pokedex", "following-mon" }
return suite
