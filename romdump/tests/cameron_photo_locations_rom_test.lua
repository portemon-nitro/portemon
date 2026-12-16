-- The compiled PC family resolves every retail photo location through the
-- source map, sprite, and building-model identities.

local Assert = require("tests.support.Assert")
local RomSuite = require("tests.rom.support.RomSuite")
local PcAssetCompiler = require("romdump.src.digest.ui.PcAssetCompiler")
local PcAssetSchema = require("libs.assets.src.PcAssetSchema")
local Maps = require("romdump.src.catalog.hgss.maps")
local MapResolver = require("romdump.src.digest.map.MapResolver")

local T = {}

local function u16le(bytes, offset)
  local low, high = string.byte(bytes, offset + 1), string.byte(bytes, offset + 2)
  return low + high * 256
end

local function sourceRows(romFs)
  local archive = assert(romFs:openNarc("NARC_data_photo_data"))
  local rows = {}
  for index = 0, archive:memberCount() - 1 do
    local bytes = assert(archive:readMember(index))
    Assert.equal(#bytes, 16, "source photo member " .. index .. " is one PhotoData row")
    rows[index] = {
      mapId = u16le(bytes, 0),
      icon = u16le(bytes, 2),
      x = u16le(bytes, 4),
      y = u16le(bytes, 6),
      subject = u16le(bytes, 10),
      param1 = u16le(bytes, 12),
      param2 = u16le(bytes, 14),
    }
  end
  return rows
end

function T.compiled_pc_family_resolves_every_source_photo_location(romFs, _)
  local bundle = assert(PcAssetCompiler.compile(romFs), "the PC presentation bundle compiles")
  local photoAlbum = assert(bundle.manifest.photoAlbum, "the compiled family publishes the photo album family")
  local locations = photoAlbum.photoLocations
  Assert.isTrue(type(locations) == "table", "the compiled PC family publishes normalized photo locations")

  local rows = sourceRows(romFs)
  local count = 0
  for _ in pairs(rows) do
    count = count + 1
  end
  Assert.isTrue(count > 0, "the source photo table carries photo locations")
  for index, row in pairs(rows) do
    local location = locations[index]
    Assert.isTrue(type(location) == "table", "source photo index " .. index .. " resolves to a compiled location")
    local map = assert(Maps.byId[row.mapId], "source photo index " .. index .. " names a catalogued map")
    Assert.equal(location.icon, row.icon, "photo index " .. index .. " keeps its source icon")
    Assert.equal(location.mapSymbol, map.symbol, "photo index " .. index .. " resolves its semantic map")
    for _, axis in ipairs({ "fieldX", "fieldZ" }) do
      local value = location[axis]
      Assert.isTrue(
        type(value) == "number" and value % 1 == 0 and value >= -65535 and value <= 65535,
        "photo index " .. index .. " carries a signed local " .. axis
      )
    end
    local resolved = MapResolver.resolve(romFs, row.mapId)
    if resolved == nil then
      Assert.equal(location.fieldX, row.x, "photo index " .. index .. " keeps raw X without a chosen-cell origin")
      Assert.equal(location.fieldZ, row.y, "photo index " .. index .. " keeps raw Z without a chosen-cell origin")
    else
      Assert.equal(
        location.fieldX + resolved.worldOriginX,
        row.x,
        "photo index " .. index .. " chosen-cell local X inverts to the source coordinate"
      )
      Assert.equal(
        location.fieldZ + resolved.worldOriginZ,
        row.y,
        "photo index " .. index .. " chosen-cell local Z inverts to the source coordinate"
      )
    end
    Assert.isTrue(
      type(location.hiddenPropModels) == "table" and #location.hiddenPropModels == 2,
      "photo index " .. index .. " carries both hidden prop selectors"
    )
    for position, param in ipairs({ row.param1, row.param2 }) do
      local model = location.hiddenPropModels[position]
      if param == 0 then
        Assert.isFalse(model, "photo index " .. index .. " records no hidden prop for an empty source selector")
      else
        Assert.isTrue(
          type(model) == "string" and model:match("^[^:]+:" .. param .. ":") ~= nil,
          "photo index "
            .. index
            .. " resolves hidden prop "
            .. param
            .. " through its semantic building model identity"
        )
      end
    end
    if row.subject == 0 then
      Assert.isNil(location.subjectSprite, "photo index " .. index .. " has no special subject")
    else
      Assert.equal(
        location.subjectSprite,
        tostring(row.subject),
        "photo index " .. index .. " resolves its special subject sprite"
      )
    end
  end

  local first = assert(locations[0], "the first source photo index resolves")
  Assert.equal(first.mapSymbol, "MAP_NEW_BARK", "the first photo resolves the starting town")
  Assert.deepEqual(
    { first.fieldX, first.fieldZ },
    { 23, 15 },
    "an outdoor photo stores chosen-cell local coordinates, not the source global position"
  )
  local interior = assert(locations[2], "the department-store photo index resolves")
  Assert.equal(interior.mapSymbol, "MAP_CELADON_DEPARTMENT_STORE_4F", "the interior photo resolves its map")
  Assert.deepEqual({ interior.fieldX, interior.fieldZ }, { 12, 5 }, "the interior photo keeps its local position")
  Assert.equal(interior.subjectSprite, "352", "the department-store photo keeps its leader subject")
  Assert.isTrue(PcAssetSchema.isValidManifest(bundle.manifest), "the complete PC family passes its strict schema")
end

-- Every source row survives compilation field-for-field: the full archive
-- counts, the special-subject split, the hidden selectors of every row
-- (both selectors on the double-cull row), and chosen-cell locals that invert
-- back to the raw matrix coordinates through the resolved map origin.
function T.every_source_photo_row_survives_compilation_exactly(romFs, _)
  local bundle = assert(PcAssetCompiler.compile(romFs), "the PC presentation bundle compiles")
  local locations = assert(bundle.manifest.photoAlbum.photoLocations, "the compiled family carries photo locations")
  Assert.isTrue(PcAssetSchema.isValidManifest(bundle.manifest), "the complete PC family passes its strict schema")

  local archive = assert(romFs:openNarc("NARC_data_photo_data"))
  Assert.equal(archive:memberCount(), 93, "the source photo archive carries every compiled row")
  local ordinary, special, culled = 0, 0, 0
  local negatives = 0
  for index = 0, archive:memberCount() - 1 do
    local bytes = assert(archive:readMember(index))
    Assert.equal(#bytes, 16, "photo row " .. index .. " is one sixteen-byte source record")
    Assert.equal(string.byte(bytes, 9), 1, "photo row " .. index .. " carries the source constant byte")
    Assert.equal(string.byte(bytes, 10), 255, "photo row " .. index .. " carries the source constant byte")
    local location = assert(locations[index], "photo row " .. index .. " compiles")
    local mapId = u16le(bytes, 0)
    local map = assert(Maps.byId[mapId], "photo row " .. index .. " names a catalogued map")
    Assert.equal(location.mapSymbol, map.symbol, "photo row " .. index .. " keeps its semantic map")
    Assert.equal(location.icon, u16le(bytes, 2), "photo row " .. index .. " keeps its source icon")
    local resolved = MapResolver.resolve(romFs, mapId)
    if resolved ~= nil then
      Assert.equal(
        location.fieldX + resolved.worldOriginX,
        u16le(bytes, 4),
        "photo row " .. index .. " chosen-cell local X inverts to the raw global X"
      )
      Assert.equal(
        location.fieldZ + resolved.worldOriginZ,
        u16le(bytes, 6),
        "photo row " .. index .. " chosen-cell local Z inverts to the raw global Z"
      )
    else
      Assert.equal(location.fieldX, u16le(bytes, 4), "unrooted photo row " .. index .. " keeps its raw X")
      Assert.equal(location.fieldZ, u16le(bytes, 6), "unrooted photo row " .. index .. " keeps its raw Z")
    end
    if location.fieldX < 0 or location.fieldZ < 0 then
      negatives = negatives + 1
    end
    local subject = u16le(bytes, 10)
    if subject == 0 then
      ordinary = ordinary + 1
      Assert.isNil(location.subjectSprite, "photo row " .. index .. " is an ordinary capture")
    else
      special = special + 1
      Assert.equal(location.subjectSprite, tostring(subject), "photo row " .. index .. " keeps its special subject")
    end
    local selectorAny = false
    for position, offset in ipairs({ 12, 14 }) do
      local param = u16le(bytes, offset)
      local model = location.hiddenPropModels[position]
      if param == 0 then
        Assert.isFalse(model, "photo row " .. index .. " selector " .. position .. " stays empty")
      else
        selectorAny = true
        Assert.isTrue(
          type(model) == "string" and model:match("^[^:]+:" .. param .. ":") ~= nil,
          "photo row " .. index .. " selector " .. position .. " resolves its building model"
        )
      end
    end
    if selectorAny then
      culled = culled + 1
    end
  end
  Assert.equal(ordinary, 56, "ordinary source rows keep their count")
  Assert.equal(special, 37, "special-subject source rows keep their count")
  Assert.equal(culled, 9, "rows carrying a hidden-prop selector keep their count")
  Assert.isTrue(negatives > 0, "chosen-cell locals past a cell edge stay negative")
  Assert.deepEqual(
    { locations[8].fieldX, locations[8].fieldZ },
    { 11, -12 },
    "the forest row keeps its negative chosen-cell local"
  )
  Assert.deepEqual(
    { locations[18].fieldX, locations[18].fieldZ },
    { 12, -4 },
    "the cell-edge route row keeps its negative chosen-cell local"
  )
  Assert.deepEqual(
    { locations[45].fieldX, locations[45].fieldZ },
    { 11, -28 },
    "the interior gym row at a nonzero chosen-cell origin keeps its relative local"
  )
  local row53 = assert(locations[53], "the double-cull row compiles")
  for position, param in ipairs({ 253, 252 }) do
    local model = row53.hiddenPropModels[position]
    Assert.isTrue(
      type(model) == "string" and model:match("^[^:]+:" .. param .. ":") ~= nil,
      "the double-cull row keeps selector " .. param .. " in slot " .. position
    )
  end
end

local suite = RomSuite.fromFacts(T)
return suite
