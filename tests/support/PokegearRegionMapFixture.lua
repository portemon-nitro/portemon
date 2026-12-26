-- Minimal valid catalog.regionMap for synthetic Pokegear manifests:
-- the full source-sized tables (100 locations, 27 flypoints) with the
-- first records carrying the fixture identities other suites name.

local PokegearRegionMapFixture = {}

function PokegearRegionMapFixture.build()
  local locations = {
    {
      mapId = 1,
      mapSymbol = "MAP_FIXTURE",
      x = 1,
      y = 2,
      width = 3,
      height = 3,
      objXOffset = 0,
      objYOffset = 12,
      flavorEntry = 4,
      previewBlock = 0,
      sectionEntry = 3,
      overlay = { srcX = 0, srcY = 0, width = 0, height = 0 },
    },
  }
  for index = 2, 100 do
    locations[index] = {
      mapId = index,
      mapSymbol = "MAP_FIXTURE_" .. index,
      x = index % 47,
      y = index % 20,
      width = 1,
      height = 1,
      objXOffset = 0,
      objYOffset = 0,
      flavorEntry = 0,
      previewBlock = 0,
      sectionEntry = index,
      overlay = { srcX = 0, srcY = 0, width = 0, height = 0 },
    }
  end
  local flypoints = {
    {
      nameMapId = 1,
      nameSectionEntry = 3,
      warpMapId = 1,
      key = "test.fly.fixture",
      flypoint = 0,
      x = 1,
      y = 2,
      width = 1,
      height = 1,
      overlay = { srcX = 0, srcY = 20, destX = 1, destY = 1, width = 3, height = 3 },
    },
  }
  for index = 2, 27 do
    flypoints[index] = {
      nameMapId = index,
      nameSectionEntry = index,
      warpMapId = index,
      key = "test.fly.fixture" .. index,
      flypoint = index - 1,
      x = index % 47,
      y = index % 20,
      width = 1,
      height = 1,
      overlay = { srcX = 0, srcY = 0, destX = 0, destY = 0, width = 0, height = 0 },
    }
  end
  return { locations = locations, flypoints = flypoints }
end

return PokegearRegionMapFixture
