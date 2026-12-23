-- Compiled Pokegear region-map records for producer recipes: locations
-- and flypoints joined with their map-header section entries. Pure
-- catalog composition extracted from the retired catalog compiler.

local MapReference = require("romdump.src.catalog.hgss.maps")
local PokegearMapReference = require("romdump.src.catalog.hgss.pokegear_map")

local PokegearRegionMap = {}

local function copyOverlay(overlay, keys)
  local out = {}
  for _, key in ipairs(keys) do
    out[key] = overlay[key]
  end
  return out
end

-- The landmark-name message entry of a map header: its map section.
---@param mapId integer
---@return integer
local function sectionEntry(mapId)
  local header = assert(MapReference.byId[mapId], "the region map names a known map header: " .. tostring(mapId))
  return assert(header.mapSectionNativeId, "map headers carry their section identity")
end

local function compileRegionMap()
  local locations = {}
  for index, source in ipairs(PokegearMapReference.locations) do
    locations[index] = {
      mapId = source.mapId,
      mapSymbol = source.mapSymbol,
      x = source.x,
      y = source.y,
      width = source.width,
      height = source.height,
      objXOffset = source.objXOffset,
      objYOffset = source.objYOffset,
      flavorEntry = source.flavorEntry,
      previewBlock = source.previewBlock,
      sectionEntry = sectionEntry(source.mapId),
      overlay = copyOverlay(source.overlay, { "srcX", "srcY", "width", "height" }),
    }
  end
  local flypoints = {}
  for index, source in ipairs(PokegearMapReference.flypoints) do
    flypoints[index] = {
      nameMapId = source.nameMapId,
      nameSectionEntry = sectionEntry(source.nameMapId),
      warpMapId = source.warpMapId,
      key = assert(source.key, "source flypoint rows carry semantic destination identities"),
      flypoint = source.flypoint,
      x = source.x,
      y = source.y,
      width = source.width,
      height = source.height,
      overlay = copyOverlay(source.overlay, { "srcX", "srcY", "destX", "destY", "width", "height" }),
    }
  end
  return { locations = locations, flypoints = flypoints }
end

-- The compiled region-map records (locations and flypoints joined with

-- The compiled region-map records (locations and flypoints joined with
-- their map-header section entries) for producer recipes.
function PokegearRegionMap.regionMapRecords()
  return compileRegionMap()
end

return PokegearRegionMap
