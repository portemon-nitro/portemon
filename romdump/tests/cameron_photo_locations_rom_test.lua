-- The compiled PC family resolves every retail photo location through the
-- source map, sprite, and building-model identities.

local Assert = require("tests.support.Assert")
local Narc = require("libs.nds.src.nitro.Narc")
local RomSuite = require("tests.rom.support.RomSuite")
local PcAssetCompiler = require("romdump.src.digest.ui.PcAssetCompiler")
local PcAssetSchema = require("libs.assets.src.PcAssetSchema")
local Maps = require("romdump.src.catalog.hgss.maps")

local T = {}

local function u16le(bytes, offset)
  local low, high = string.byte(bytes, offset + 1), string.byte(bytes, offset + 2)
  return low + high * 256
end

local function sourceRows(romFs)
  local archive = assert(Narc.open(assert(romFs:read("a/2/5/4"))))
  local bytes = assert(archive:readMember(0))
  Assert.equal(#bytes % 16, 0, "the source photo table is a dense row array")
  local rows = {}
  for index = 0, #bytes / 16 - 1 do
    local base = index * 16
    rows[index] = {
      mapId = u16le(bytes, base),
      icon = u16le(bytes, base + 2),
      x = u16le(bytes, base + 4),
      y = u16le(bytes, base + 6),
      subject = u16le(bytes, base + 10),
      param1 = u16le(bytes, base + 12),
      param2 = u16le(bytes, base + 14),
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
    if map.mapType == "INTERIOR" then
      Assert.equal(location.fieldX, row.x, "photo index " .. index .. " keeps its interior local X")
      Assert.equal(location.fieldZ, row.y, "photo index " .. index .. " keeps its interior local Z")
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

local suite = RomSuite.fromFacts(T)
return suite
