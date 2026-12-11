-- Every retail photo-data member compiles to one normalized location.
-- Rows are decoded independently member by member, matching the native
-- per-index archive reads the capture script command performs.

local Assert = require("tests.support.Assert")
local RomSuite = require("tests.rom.support.RomSuite")
local PcAssetCompiler = require("romdump.src.digest.ui.PcAssetCompiler")
local Maps = require("romdump.src.catalog.hgss.maps")

local T = {}

local function u16le(bytes, offset)
  return string.byte(bytes, offset + 1) + string.byte(bytes, offset + 2) * 256
end

function T.every_photo_data_member_resolves(romFs)
  local bundle = assert(PcAssetCompiler.compile(romFs), "the PC presentation bundle compiles")
  local locations = assert(bundle.manifest.photoAlbum.photoLocations, "the compiled family carries photo locations")
  local archive = assert(romFs:openNarc("NARC_data_photo_data"))
  local count = archive:memberCount()
  Assert.isTrue(count > 0, "the source photo table carries rows")

  local indexed = 0
  for _ in pairs(locations) do
    indexed = indexed + 1
  end
  Assert.equal(indexed, count, "one compiled location per source photo member")

  for index = 0, count - 1 do
    local bytes = assert(archive:readMember(index))
    Assert.equal(#bytes, 16, "photo member " .. index .. " is one PhotoData row")
    local location = assert(locations[index], "photo member " .. index .. " compiles")
    local map = assert(Maps.byId[u16le(bytes, 0)], "photo member " .. index .. " names a catalogued map")
    Assert.equal(location.mapSymbol, map.symbol, "photo member " .. index .. " keeps its semantic map")
    Assert.equal(location.icon, u16le(bytes, 2), "photo member " .. index .. " keeps its icon")
    for _, axis in ipairs({ "fieldX", "fieldZ" }) do
      local value = location[axis]
      Assert.isTrue(
        type(value) == "number" and value % 1 == 0 and value >= -65535 and value <= 65535,
        "photo member " .. index .. " keeps a signed local " .. axis
      )
    end
    local subject = u16le(bytes, 10)
    if subject == 0 then
      Assert.isNil(location.subjectSprite, "photo member " .. index .. " has no subject")
    else
      Assert.equal(location.subjectSprite, tostring(subject), "photo member " .. index .. " keeps its subject")
    end
    for position, offset in ipairs({ 12, 14 }) do
      local param = u16le(bytes, offset)
      local model = location.hiddenPropModels[position]
      if param == 0 then
        Assert.isFalse(model, "photo member " .. index .. " selector " .. position .. " stays empty")
      else
        Assert.isTrue(
          type(model) == "string" and model:match("^[^:]+:" .. param .. ":") ~= nil,
          "photo member " .. index .. " selector " .. position .. " resolves its building model"
        )
      end
    end
  end

  Assert.deepEqual(
    { locations[0].fieldX, locations[0].fieldZ },
    { 23, 15 },
    "the opening-town photo is map-local, not the source global position"
  )
  Assert.deepEqual(
    { locations[8].fieldX, locations[8].fieldZ },
    { 11, -12 },
    "the forest photo keeps its chosen-cell local position, negative past the cell edge"
  )
  Assert.deepEqual(
    { locations[18].fieldX, locations[18].fieldZ },
    { 12, -4 },
    "the route photo at a cell edge keeps its chosen-cell local position, negative past the cell edge"
  )
end

return RomSuite.fromFacts(T)
