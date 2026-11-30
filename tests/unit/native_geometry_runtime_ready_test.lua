-- Runtime-ready native geometry: the persisted bank is the exact upload packet
-- stream, including repaired terrain, pose segments, per-draw state and index
-- width. Expected packets were captured from the production packer before the
-- format cutover; runtime preparation must only frame/copy them, never replay GX.

local Assert = require("tests.support.Assert")
local BinaryReader = require("libs.codec.src.BinaryReader")
local CompiledAsset = require("tests.rom.support.CompiledAsset")
local Fixture = require("tests.support.RuntimeReadyGeometryFixture")
local GxDisplayList = require("libs.nds.src.gx.GxDisplayList")
local MeshWriter = require("libs.assets.src.model.MeshWriter")
local NativeGeometryCompiler = require("romdump.src.digest.model.NativeGeometryCompiler")
local NativeGxFormat = require("libs.assets.src.model.NativeGxFormat")
local Nsbmd = require("libs.nds.src.nitro.g3d.Nsbmd")
local NsbmdFixture = require("tests.support.NsbmdFixture")
local NsbmdModelFixture = require("tests.support.NsbmdModelFixture")
local Nsbtx = require("libs.nds.src.nitro.g3d.Nsbtx")
local SceneMesh = require("libs.hgss.src.presentation.SceneMesh")
local Tex0Fixture = require("tests.support.Tex0Fixture")
local TF = require("tests.support.TextureFixtures")
local ModelAssetCompiler = require("romdump.src.digest.model.ModelAssetCompiler")
local ffi = require("ffi")

local T = {}
local BOUNDS = { "minX", "maxX", "minY", "maxY", "minZ", "maxZ", "centerX", "centerY", "centerZ" }

local function bytes(value)
  if type(value) == "string" then
    return value
  end
  Assert.equal(type(value), "userdata", "geometry payloads are native bytes")
  return value:getString()
end

local function format()
  Assert.equal(NativeGxFormat.HEADER_SIZE, 16, "the packed bank has a fixed sixteen-byte header")
  Assert.equal(NativeGxFormat.DRAW_RECORD_SIZE, 92, "each packed draw has a fixed ninety-two-byte record")
  return NativeGxFormat
end

local function record(packet)
  local out = {
    vertexData = packet.vertexData,
    indexData = packet.indexData,
    vertexCount = packet.vertexCount,
    indexCount = packet.indexCount,
    indexWidth = packet.indexType == "uint16" and 2 or 4,
  }
  for _, name in ipairs(BOUNDS) do
    out[name] = packet[name]
  end
  return out
end

local function encode(packets)
  local draws = {}
  for index, packet in ipairs(packets.draws) do
    draws[index] = record(packet)
  end
  return format().encode({ draws = draws })
end

local function assertPackets(actual, expected)
  Assert.equal(#actual.draws, #expected.draws, "prepared draw order and count stay exact")
  for index, wanted in ipairs(expected.draws) do
    local got = actual.draws[index]
    Assert.notNil(got, "draw " .. (index - 1) .. " keeps its original position")
    Assert.equal(got.vertexCount, wanted.vertexCount, "draw " .. index .. " vertex count")
    Assert.equal(got.indexCount, wanted.indexCount, "draw " .. index .. " index count")
    Assert.equal(got.indexType, wanted.indexType, "draw " .. index .. " index width")
    Assert.equal(bytes(got.vertexData), bytes(wanted.vertexData), "draw " .. index .. " exact vertex upload bytes")
    Assert.equal(bytes(got.indexData), bytes(wanted.indexData), "draw " .. index .. " exact index upload bytes")
    for _, name in ipairs(BOUNDS) do
      Assert.equal(got[name], wanted[name], "draw " .. index .. " preserves " .. name)
    end
    Assert.isNil(got.mesh, "preparation creates no GPU mesh")
    Assert.isNil(got.image, "preparation creates no GPU image")
  end
end

local function withoutRuntimeReplay(fn)
  local decode = GxDisplayList.decode
  GxDisplayList.decode = function()
    error("runtime attempted source GX replay instead of consuming prepared geometry", 0)
  end
  local ok, result = pcall(fn)
  GxDisplayList.decode = decode
  if not ok then
    error(result, 0)
  end
  return result
end

local function assertFraming(encoded, expected)
  Assert.equal(encoded:sub(1, 4), "G4GX", "packed geometry keeps its format magic")
  local reader = BinaryReader.new(encoded, "packed geometry")
  Assert.equal(reader:u16le(6), 0, "reserved header bits are zero")
  Assert.equal(reader:u32le(8), #encoded, "the header declares the exact file length")
  Assert.equal(reader:u32le(12), #expected.draws, "the header preserves draw order and count")
  for index, packet in ipairs(expected.draws) do
    local at = 16 + (index - 1) * 92
    Assert.equal(reader:u32le(at), packet.vertexCount, "record " .. index .. " vertex count")
    Assert.equal(reader:u32le(at + 4), packet.indexCount, "record " .. index .. " index count")
    Assert.equal(reader:u32le(at + 8), packet.indexType == "uint16" and 2 or 4, "record " .. index .. " index width")
    Assert.equal(reader:u32le(at + 12) % 4, 0, "record " .. index .. " vertex offset is aligned")
    Assert.equal(reader:u32le(at + 16) % 4, 0, "record " .. index .. " index offset is aligned")
    local vertexLength = packet.vertexCount * 13 * 4
    local indexLength = packet.indexCount * (packet.indexType == "uint16" and 2 or 4)
    Assert.equal(
      encoded:sub(reader:u32le(at + 12) + 1, reader:u32le(at + 12) + vertexLength),
      bytes(packet.vertexData),
      "record " .. index .. " points at the exact captured vertex stream"
    )
    Assert.equal(
      encoded:sub(reader:u32le(at + 16) + 1, reader:u32le(at + 16) + indexLength),
      bytes(packet.indexData),
      "record " .. index .. " points at the exact captured index stream"
    )
  end
end

function T.terrain_seams_are_persisted_as_exact_upload_packets()
  local empty = encode({ draws = {} })
  local emptyPrepared = withoutRuntimeReplay(function()
    return SceneMesh.prepareNativeBank(empty, "empty-ready-bank")
  end)
  Assert.equal(#emptyPrepared.draws, 0, "a valid zero-draw bank stays explicitly empty")
  local expected = Fixture.terrain()
  local encoded = encode(expected)
  assertFraming(encoded, expected)
  local actual = withoutRuntimeReplay(function()
    return SceneMesh.prepareNativeBank(assert(love.data.newByteData(encoded)), "terrain-ready")
  end)
  assertPackets(actual, expected)
  Assert.equal(actual.draws[1].vertexCount, 5, "the coarse terrain draw retains the repaired seam breakpoint")
  Assert.equal(actual.draws[1].indexCount, 9, "the repaired seam topology is already persisted")
  Assert.equal(actual.draws[4].vertexCount, 4, "the ineligible draw is not altered by sibling repair")
  Fixture.release(actual)
  Fixture.release(expected)
end

function T.animated_segments_and_repeated_gx_state_keep_distinct_packets()
  for _, case in ipairs({
    { name = "pose segments", expected = Fixture.dynamic() },
    { name = "state and matrix", expected = Fixture.state() },
  }) do
    local expected = case.expected
    local encoded = encode(expected)
    local actual = withoutRuntimeReplay(function()
      return SceneMesh.prepareNativeBank(encoded, case.name)
    end)
    assertPackets(actual, expected)
    Assert.isTrue(
      bytes(actual.draws[1].vertexData) ~= bytes(actual.draws[2].vertexData),
      case.name .. " never merge distinct draw state"
    )
    local decoded = withoutRuntimeReplay(function()
      return SceneMesh.decodeNativeBank(encoded, case.name)
    end)
    Assert.equal(decoded.drawCount, 2, "the synchronous table view keeps both immutable segments")
    Assert.equal(
      #decoded.draws[1].vertices,
      expected.draws[1].vertexCount,
      "the synchronous view reads packed vertices"
    )
    Assert.deepEqual(decoded.draws[1].indices, { 0, 1, 2, 0, 2, 3 }, "packed indices stay zero-based and ordered")
    Fixture.release(actual)
    Fixture.release(expected)
  end
end

function T.native_bank_synchronous_view_matches_exact_upload_bytes()
  local expected = Fixture.state()
  local encoded = encode(expected)
  local prepared = SceneMesh.prepareNativeBank(encoded, "prepared-state")
  local decoded = SceneMesh.decodeNativeBank(encoded, "decoded-state")
  assertPackets(prepared, expected)
  Assert.equal(decoded.drawCount, #prepared.draws, "the synchronous view keeps every prepared draw")
  local componentNames = {
    "x",
    "y",
    "z",
    "u",
    "v",
    "nx",
    "ny",
    "nz",
    "red",
    "green",
    "blue",
    "alpha",
    "colorSource",
  }
  for drawIndex, packet in ipairs(prepared.draws) do
    local draw = decoded.draws[drawIndex]
    Assert.equal(draw.vertexCount, packet.vertexCount, "draw " .. drawIndex .. " keeps its vertex count")
    Assert.equal(draw.indexCount, packet.indexCount, "draw " .. drawIndex .. " keeps its index count")
    local floats = ffi.cast("const float *", packet.vertexData:getFFIPointer())
    for vertexIndex, vertex in ipairs(draw.vertices) do
      local base = (vertexIndex - 1) * #componentNames
      Assert.equal(
        vertex[4],
        floats[base + 3],
        "draw " .. drawIndex .. " vertex " .. vertexIndex .. " u uses the native stride"
      )
      Assert.equal(
        vertex[5],
        floats[base + 4],
        "draw " .. drawIndex .. " vertex " .. vertexIndex .. " v uses the native stride"
      )
    end
    for vertexIndex, vertex in ipairs(draw.vertices) do
      local base = (vertexIndex - 1) * #componentNames
      Assert.equal(
        vertex[13],
        floats[base + 12],
        "draw " .. drawIndex .. " vertex " .. vertexIndex .. " colorSource is the final upload float"
      )
      for component, name in ipairs(componentNames) do
        Assert.equal(
          vertex[component],
          floats[base + component - 1],
          "draw " .. drawIndex .. " vertex " .. vertexIndex .. " " .. name .. " matches the exact upload float"
        )
      end
    end
    local indices = ffi.cast(
      packet.indexType == "uint16" and "const uint16_t *" or "const uint32_t *",
      packet.indexData:getFFIPointer()
    )
    for index, value in ipairs(draw.indices) do
      Assert.equal(value, indices[index - 1], "draw " .. drawIndex .. " index " .. index .. " matches upload bytes")
    end
  end
  Fixture.release(prepared)
  Fixture.release(expected)
end

function T.index_width_boundary_and_malformed_records_are_exact()
  for _, vertexCount in ipairs({ 65535, 65536 }) do
    local source = Fixture.indexBoundary(vertexCount)
    local packed = SceneMesh.prepareUpload(MeshWriter.encode(source))
    local expected = { draws = { packed } }
    local encoded = encode(expected)
    Assert.equal(
      packed.indexType,
      vertexCount == 65535 and "uint16" or "uint32",
      "the boundary selects the original index width"
    )
    local actual = withoutRuntimeReplay(function()
      return SceneMesh.prepareNativeBank(encoded, "index-boundary")
    end)
    assertPackets(actual, expected)
    local indices =
      ffi.cast(vertexCount == 65535 and "uint16_t *" or "uint32_t *", actual.draws[1].indexData:getFFIPointer())
    Assert.equal(indices[0], 0, "the first boundary index stays zero-based")
    Assert.equal(indices[1], vertexCount - 1, "the highest representable vertex index survives")
    Fixture.release(actual)
    Fixture.release(expected)
  end

  local valid = encode(Fixture.dynamic())
  local function u32(value)
    return string.char(
      value % 256,
      math.floor(value / 256) % 256,
      math.floor(value / 65536) % 256,
      math.floor(value / 16777216) % 256
    )
  end
  local malformed = {
    valid:sub(1, 4) .. string.char(2, 0) .. valid:sub(7),
    valid:sub(1, 6) .. string.char(1, 0) .. valid:sub(9),
    valid:sub(1, 8) .. u32(#valid - 1) .. valid:sub(13),
    valid:sub(1, 12) .. u32(0xFFFFFFFF) .. valid:sub(17),
    valid:sub(1, 28) .. u32(3) .. valid:sub(33),
    valid:sub(1, 108),
    valid .. "\0",
  }
  local firstIndexOffset = 16 + 16 + 1
  malformed[#malformed + 1] = valid:sub(1, firstIndexOffset) .. u32(0xFFFFFFFF) .. valid:sub(firstIndexOffset + 5)
  local vertexOffset = 16 + 92 * 2
  malformed[#malformed + 1] = valid:sub(1, vertexOffset) .. string.char(0, 0, 192, 127) .. valid:sub(vertexOffset + 5)
  malformed[#malformed + 1] = valid:sub(1, vertexOffset + 48)
    .. string.char(0, 0, 64, 64)
    .. valid:sub(vertexOffset + 53)
  for index, candidate in ipairs(malformed) do
    local ok, err = pcall(SceneMesh.prepareNativeBank, candidate, "malformed-packed-bank")
    Assert.isFalse(ok, "malformed packed bank " .. index .. " is rejected instead of partially uploaded")
    Assert.notNil(err, "malformed packed bank " .. index .. " reports its failure")
  end
end

function T.partial_pack_allocation_failure_releases_the_vertex_buffer()
  local realNewByteData = love.data.newByteData
  local vertices
  love.data.newByteData = function(size, ...)
    if size == 6 then
      error("injected index allocation failure", 0)
    end
    local allocated = realNewByteData(size, ...)
    if size == 3 * 13 * 4 then
      vertices = allocated
    end
    return allocated
  end
  local ok, failure = pcall(NativeGeometryCompiler.compile, {
    { commands = NsbmdModelFixture.triangleDL(), seedColorSource = 0 },
  })
  love.data.newByteData = realNewByteData
  Assert.isFalse(ok, "a failed index allocation fails the whole compile")
  Assert.isTrue(
    tostring(failure):find("injected index allocation failure", 1, true) ~= nil,
    "the allocation cause survives"
  )
  Assert.notNil(vertices, "the compile acquired its vertex buffer before the index failure")
  Assert.isFalse(
    pcall(vertices.getSize, vertices),
    "the unpublished vertex buffer is released on partial acquisition failure"
  )
end

function T.compiled_asset_reads_the_v3_float_vertex_layout()
  local expected = Fixture.state()
  local encoded = encode(expected)
  local assets = { meshes = { synthetic = encoded } }
  for drawIndex, packet in ipairs(expected.draws) do
    local actual = CompiledAsset.draw(assets, { file = "synthetic.g4gx", drawIndex = drawIndex - 1 })
    Assert.equal(actual.vertexCount, packet.vertexCount, "compiled asset keeps the prepared vertex count")
    Assert.equal(actual.indexCount, packet.indexCount, "compiled asset keeps the prepared index count")
    local floats = ffi.cast("const float *", packet.vertexData:getFFIPointer())
    for vertexIndex, vertex in ipairs(actual.vertices) do
      local base = (vertexIndex - 1) * 13
      Assert.equal(vertex[1], floats[base], "prepared x stays on the thirteen-float vertex stride")
      Assert.equal(vertex[4], floats[base + 3], "prepared u stays on the thirteen-float vertex stride")
      Assert.equal(vertex[5], floats[base + 4], "prepared v stays on the thirteen-float vertex stride")
      Assert.equal(vertex[9], floats[base + 8], "prepared red stays on the thirteen-float vertex stride")
      Assert.equal(vertex[13], floats[base + 12], "color source is the packed float, not a G4M2 byte")
    end
  end
  Fixture.release(expected)
end

function T.model_compiler_emits_the_captured_runtime_ready_bank()
  local modelBytes = NsbmdFixture.build({
    modelName = "map0",
    materialName = "m_grass",
    textureName = "flower01",
    paletteName = "map_pal",
    origWidth = 8,
    origHeight = 8,
    triangle = { { 0, 0, 0 }, { 2, 0, 0 }, { 0, 0, 3 } },
  })
  local model = assert(Nsbmd.decode(modelBytes, { alias = "land_data", memberId = 244 })).models[1]
  local pack = assert(Nsbtx.decode(
    Tex0Fixture.btx0({
      textures = { { name = "flower01", texel = string.rep(string.char(0x11), 32) } },
      palettes = { { name = "map_pal", palette = TF.palette({ TF.BLACK, TF.RED, TF.GREEN, TF.BLACK }) } },
    }),
    { alias = "map_textures", memberId = 3 }
  ))
  local meshes, textures = {}, {}
  local result = ModelAssetCompiler.compileModel(model, pack, meshes, textures, {
    mapId = 61,
    role = "map",
    textureArchive = "map_textures",
    textureMemberId = 3,
    modelArchive = "land_data",
    modelMemberId = 244,
    modelName = "map0",
  })
  Assert.equal(#result.batches, 2, "the source model keeps both submitted draws")
  Assert.equal(result.batches[1].geometry.drawIndex, 0, "the first selector keeps zero-based draw order")
  Assert.equal(result.batches[2].geometry.drawIndex, 1, "the second selector keeps zero-based draw order")
  Assert.equal(
    result.batches[1].geometry.file,
    result.batches[2].geometry.file,
    "both selectors share one immutable bank"
  )
  Assert.equal(
    result.batches[1].material,
    result.batches[2].material,
    "sharing geometry never merges material bindings"
  )
  local _, bank = next(meshes)
  Assert.notNil(bank, "the compiler publishes the model's native bank")
  local encoded = bytes(bank.data or bank)
  Assert.equal(encoded:sub(1, 4), "G4GX", "the compiler emits the native geometry format")
  Assert.equal(encoded:byte(5), 3, "the compiler emits upload-ready geometry rather than source commands")
  local expected = Fixture.compiledModel()
  assertFraming(encoded, expected)
  local actual = withoutRuntimeReplay(function()
    return SceneMesh.prepareNativeBank(encoded, "compiled-ready-model")
  end)
  assertPackets(actual, expected)
  Fixture.release(actual)
  Fixture.release(expected)
end

return { tests = T }
