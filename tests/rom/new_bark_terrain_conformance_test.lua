-- ROM conformance: the New Bark central map and its neighbor models carry no
-- unmatched cross-batch boundary T-junctions once their prepared draw packets
-- are compiled into their native model banks.
--
-- Separately rendered terrain batches of one model can segment a shared
-- boundary span differently. The runtime decodes every terrain-eligible draw of
-- one source model bank together and repairs the group before any of them
-- reaches the GPU, so this suite compiles the real New Bark map through the
-- production compiler, inspects the persisted grouped draw packets, and
-- checks the invariant over the central scene batches and each neighbor model.
-- Material names identify the known grass02_r/grass01 exemplar only; production
-- behavior takes no per-material branch.

local Assert = require("tests.support.Assert")
local GxGeometryBuffer = require("libs.nds.src.gx.GxGeometryBuffer")
local MapAssetCompiler = require("romdump.src.digest.map.MapAssetCompiler")
local NativeGxFormat = require("libs.assets.src.model.NativeGxFormat")
local ffi = require("ffi")

local T = {}

---@class NewBarkGeometrySlice: G4GxGeometrySlice
---@field materialIndex integer

local CONFORMER_MODULE = "romdump.src.digest.model.TerrainBoundaryConformer"

local function conformer()
  local ok, mod = pcall(require, CONFORMER_MODULE)
  Assert.isTrue(
    ok and type(mod) == "table" and type(mod.findTJunctions) == "function",
    "terrain boundary repair is missing: compiled New Bark batches keep unmatched T-junctions"
  )
  return mod --[[@as table]]
end

local bundles = {}

local function bundleFor(romFs, versionId)
  if bundles[versionId] == nil then
    bundles[versionId] = assert(MapAssetCompiler.compile(romFs, "MAP_NEW_BARK"))
  end
  return bundles[versionId]
end

-- Adapt persisted upload packets to the conformance inspector's geometry
-- slices. This reads packed floats/indices only; it performs no source replay.
local function conformedSlices(bundle, records)
  local arena = GxGeometryBuffer.new()
  local groups, order = {}, {}
  for _, record in ipairs(records) do
    local selector = record.geometry
    local key = assert(tostring(selector.file):match("([^/]+)%.g4gx$"), "terrain geometry names a model bank")
    if groups[key] == nil then
      groups[key] = {}
      order[#order + 1] = key
    end
    local bank = assert(NativeGxFormat.read(assert(bundle.meshes[key], "the shared bank pool holds " .. key)))
    local draw = assert(bank.draws[selector.drawIndex + 1], "terrain batch selects a persisted draw")
    arena:reserve(draw.vertexCount, draw.indexCount)
    local slice = arena:beginSlice()
    local floats = ffi.cast("const float *", draw.vertexData)
    for index = 0, draw.vertexCount - 1 do
      local vertex = arena.numeric[slice.vertexOffset + index]
      local base = index * 13
      vertex.x, vertex.y, vertex.z = floats[base], floats[base + 1], floats[base + 2]
      vertex.u, vertex.v = floats[base + 3], floats[base + 4]
      vertex.nx, vertex.ny, vertex.nz = floats[base + 5], floats[base + 6], floats[base + 7]
      local color = arena.attrib[slice.vertexOffset + index]
      color.r, color.g, color.b =
        math.floor(floats[base + 8] * 255 + 0.5),
        math.floor(floats[base + 9] * 255 + 0.5),
        math.floor(floats[base + 10] * 255 + 0.5)
      color.a, color.colorSource = math.floor(floats[base + 11] * 255 + 0.5), floats[base + 12]
    end
    if draw.indexWidth == 2 then
      local indices = ffi.cast("const uint16_t *", draw.indexData)
      for index = 0, draw.indexCount - 1 do
        arena.indices[slice.indexOffset + index] = indices[index]
      end
    else
      local indices = ffi.cast("const uint32_t *", draw.indexData)
      for index = 0, draw.indexCount - 1 do
        arena.indices[slice.indexOffset + index] = indices[index]
      end
    end
    arena.vertexCount = slice.vertexOffset + draw.vertexCount
    arena.indexCount = slice.indexOffset + draw.indexCount
    arena:finishSlice(slice)
    slice.materialIndex = record.material
    groups[key][#groups[key] + 1] = slice
  end
  local out = {}
  for _, key in ipairs(order) do
    for _, slice in ipairs(groups[key]) do
      out[#out + 1] = slice
    end
  end
  return out
end

local function meshBatches(bundle, records)
  return conformedSlices(bundle, records)
end

function T.grass_exemplar_seam_has_matching_breakpoints(romFs, versionId)
  local bundle = bundleFor(romFs, versionId)
  local wanted = { grass02_r = false, grass01 = false }
  local ids = {}
  for _, material in ipairs(bundle.scene.materials) do
    if wanted[material.name] ~= nil then
      wanted[material.name] = true
      ids[material.id] = true
    end
  end
  Assert.isTrue(wanted.grass02_r and wanted.grass01, "both exemplar materials are present in the scene")
  local pair = {}
  for _, record in ipairs(bundle.scene.mapBatches) do
    if ids[record.material] then
      pair[#pair + 1] = record
    end
  end
  Assert.isTrue(#pair > 0, "the exemplar materials draw batches")
  Assert.equal(
    #conformer().findTJunctions(meshBatches(bundle, pair)),
    0,
    "the grass02_r/grass01 seam shares matching breakpoints after compilation"
  )
end

function T.production_map_batches_have_no_unmatched_t_junctions(romFs, versionId)
  local bundle = bundleFor(romFs, versionId)
  Assert.isTrue(#bundle.scene.mapBatches > 0, "the central scene draws terrain batches")
  Assert.equal(
    #conformer().findTJunctions(meshBatches(bundle, bundle.scene.mapBatches)),
    0,
    "zero unmatched cross-batch T-junctions in the production map batches"
  )
end

function T.compiled_neighbor_models_have_no_unmatched_t_junctions(romFs, versionId)
  local bundle = bundleFor(romFs, versionId)
  Assert.isTrue(#bundle.scene.neighbors > 0, "the central scene carries compiled neighbors")
  for index, neighbor in ipairs(bundle.scene.neighbors) do
    Assert.equal(
      #conformer().findTJunctions(meshBatches(bundle, neighbor.batches)),
      0,
      "neighbor descriptor " .. index .. " has zero unmatched cross-batch T-junctions"
    )
  end
end

return require("tests.rom.support.RomSuite").fromFacts(T)
