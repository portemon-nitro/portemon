-- SceneMesh.decode is the inverse of MeshWriter.encode: round-trip a known
-- batch and confirm every field survives, then exercise each validation guard.

local Assert = require("tests.support.Assert")
local ffi = require("ffi")
local MeshWriter = require("libs.assets.src.model.MeshWriter")
local G4MeshFormat = require("libs.assets.src.model.G4MeshFormat")
local SceneMesh = require("libs.hgss.src.presentation.SceneMesh")
local VertexFormat = require("libs.assets.src.model.VertexFormat")

-- The prepared vertex float count is derived from VertexFormat.LAYOUT (never
-- hand-copied), so a future layout change fails this test loudly instead of
-- silently packing the wrong stride.
local function componentsPerVertex()
  local total = 0
  for _, attribute in ipairs(VertexFormat.LAYOUT) do
    total = total + attribute[3]
  end
  return total
end

local function throwsCode(code, fn)
  local ok, err = pcall(fn)
  Assert.isFalse(ok, "expected error " .. code)
  Assert.equal(type(err) == "table" and err.code or err, code)
end

-- Two triangles (a quad), colors chosen so /255 round-trips exactly.
local function sampleBatch()
  local vertices = {}
  for i = 0, 3 do
    vertices[i + 1] = {
      x = i,
      y = i * 2,
      z = -i,
      u = 0.5,
      v = 0.25,
      nx = 0,
      ny = 1,
      nz = 0,
      r = 255,
      g = 0,
      b = 128,
      a = 255,
      colorSource = i % 3,
    }
  end
  return { vertices = vertices, indices = { 0, 1, 2, 0, 2, 3 } }
end

-- Overwrite one byte at a zero-based offset, keeping the total length fixed.
local function patchByte(bytes, zeroBasedOffset, value)
  return bytes:sub(1, zeroBasedOffset) .. string.char(value) .. bytes:sub(zeroBasedOffset + 2)
end

-- Probe shape for the negative GPU-object assertions below: prepareUpload
-- returns the packed upload buffers only, so the love handles must be absent.
---@class SceneMeshPreparedProbe : SceneMesh.PreparedMesh
---@field mesh unknown?
---@field image unknown?

-- ---- native model banks -------------------------------------------------
--
-- A G4GX bank persists ordered upload-ready draw packets. These fixtures pin
-- the runtime's framing/copy work: every selected draw keeps its exact vertex
-- and index bytes, and preparation never replays source commands or repairs
-- terrain a second time.

local NativeGxFormat = require("libs.assets.src.model.NativeGxFormat")
local GxDisplayList = require("libs.nds.src.gx.GxDisplayList")

return {
  tests = {
    ["round-trips a batch through encode/decode"] = function()
      local decoded = SceneMesh.decode(MeshWriter.encode(sampleBatch()))
      Assert.equal(decoded.vertexCount, 4)
      Assert.equal(decoded.indexCount, 6)
      Assert.equal(decoded.indexWidth, 2)
      Assert.deepEqual(decoded.indices, { 0, 1, 2, 0, 2, 3 })
      local v = decoded.vertices[2]
      Assert.equal(v[1], 1) -- x
      Assert.equal(v[2], 2) -- y
      Assert.equal(v[3], -1) -- z
      Assert.equal(v[4], 0.5) -- u
      Assert.equal(v[6], 0) -- nx
      Assert.equal(v[7], 1) -- ny
      Assert.equal(v[9], 1) -- r 255/255
      Assert.equal(v[11], 128 / 255) -- b
      Assert.equal(v[12], 1) -- a
      Assert.equal(v[13], 1) -- colorSource (vertex 2 -> i=1)
    end,

    ["rejects a bad magic"] = function()
      local bytes = MeshWriter.encode(sampleBatch())
      throwsCode("MESH_BAD_MAGIC", function()
        SceneMesh.decode("XXXX" .. bytes:sub(5))
      end)
    end,

    ["rejects a truncated file"] = function()
      local bytes = MeshWriter.encode(sampleBatch())
      throwsCode("MESH_BAD_LENGTH", function()
        SceneMesh.decode(bytes:sub(1, #bytes - 4))
      end)
    end,

    ["rejects trailing bytes"] = function()
      throwsCode("MESH_BAD_LENGTH", function()
        SceneMesh.decode(MeshWriter.encode(sampleBatch()) .. "\0\0\0\0")
      end)
    end,

    ["rejects a header-only truncation"] = function()
      throwsCode("MESH_TOO_SMALL", function()
        SceneMesh.decode("G4M2")
      end)
    end,

    ["rejects a G4M1 file as a stale version"] = function()
      local bytes = MeshWriter.encode(sampleBatch())
      throwsCode("MESH_BAD_MAGIC", function()
        SceneMesh.decode("G4M1" .. bytes:sub(5))
      end)
    end,

    ["rejects a G4M3 file as an unknown magic"] = function()
      local bytes = MeshWriter.encode(sampleBatch())
      throwsCode("MESH_BAD_MAGIC", function()
        SceneMesh.decode("G4M3" .. bytes:sub(5))
      end)
    end,

    ["prepareUpload packs the same vertices/indices/geometry as decode, without a GPU object"] = function()
      local bytes = MeshWriter.encode(sampleBatch())
      local decoded = SceneMesh.decode(bytes)
      local prepared = SceneMesh.prepareUpload(bytes)
      ---@cast prepared SceneMeshPreparedProbe

      Assert.equal(prepared.vertexCount, decoded.vertexCount)
      Assert.equal(prepared.indexCount, decoded.indexCount)
      Assert.equal(prepared.indexType, "uint16", "a 2-byte decoded index width packs as uint16")
      Assert.isNil(prepared.mesh, "prepareUpload never creates a love Mesh")
      Assert.isNil(prepared.image, "prepareUpload never creates a love Image")

      local components = componentsPerVertex()
      Assert.equal(prepared.vertexData:getSize(), decoded.vertexCount * components * ffi.sizeof("float"))
      local floats = ffi.cast("float *", prepared.vertexData:getFFIPointer())
      for vertexIndex = 1, decoded.vertexCount do
        local vertex = decoded.vertices[vertexIndex]
        for component = 1, components do
          Assert.near(
            floats[(vertexIndex - 1) * components + (component - 1)],
            vertex[component],
            1e-6,
            "packed component " .. component .. " of vertex " .. vertexIndex .. " matches decode"
          )
        end
      end

      Assert.equal(prepared.indexData:getSize(), decoded.indexCount * 2)
      local indices = ffi.cast("uint16_t *", prepared.indexData:getFFIPointer())
      for i = 1, decoded.indexCount do
        Assert.equal(indices[i - 1], decoded.indices[i], "packed index " .. i .. " stays zero-based like decode")
      end

      Assert.deepEqual(
        { prepared.centerX, prepared.centerY, prepared.centerZ },
        { 1.5, 3, -1.5 },
        "prepared center matches the geometry fold over decode's vertices"
      )
      Assert.equal(prepared.minX, 0)
      Assert.equal(prepared.maxX, 3)
      Assert.equal(prepared.minY, 0)
      Assert.equal(prepared.maxY, 6)
      Assert.equal(prepared.minZ, -3)
      Assert.equal(prepared.maxZ, 0)
    end,

    ["prepareUpload packs a 32-bit index width as uint32"] = function()
      local vertices = {}
      -- A vertex count above the 16-bit index encoder ceiling forces
      -- MeshWriter to emit 4-byte indices.
      for i = 0, 70000 do
        vertices[i + 1] = {
          x = 0,
          y = 0,
          z = 0,
          u = 0,
          v = 0,
          nx = 0,
          ny = 1,
          nz = 0,
          r = 0,
          g = 0,
          b = 0,
          a = 0,
          colorSource = 0,
        }
      end
      local bytes = MeshWriter.encode({ vertices = vertices, indices = { 0, 70000, 1 } })
      local decoded = SceneMesh.decode(bytes)
      Assert.equal(decoded.indexWidth, 4, "the fixture forces a 32-bit index width")
      local prepared = SceneMesh.prepareUpload(bytes)
      Assert.equal(prepared.indexType, "uint32")
      Assert.equal(prepared.indexData:getSize(), decoded.indexCount * 4)
      local indices = ffi.cast("uint32_t *", prepared.indexData:getFFIPointer())
      for i = 1, decoded.indexCount do
        Assert.equal(indices[i - 1], decoded.indices[i])
      end
    end,

    ["prepareUpload rejects the same malformed input decode rejects"] = function()
      local bytes = MeshWriter.encode(sampleBatch())
      throwsCode("MESH_BAD_MAGIC", function()
        SceneMesh.prepareUpload("XXXX" .. bytes:sub(5))
      end)
    end,

    ["prepareUpload rejects every malformed shape decode rejects with the same code"] = function()
      local valid = MeshWriter.encode(sampleBatch())
      local indexAt = G4MeshFormat.HEADER_SIZE + 4 * G4MeshFormat.STRIDE
      local header = G4MeshFormat.HEADER_SIZE
      local miscounted = patchByte(valid, 12, 4):sub(1, #valid - 4)
      local malformed = {
        "XXXX" .. valid:sub(5),
        patchByte(valid, 4, 9),
        patchByte(valid, 16, 41),
        patchByte(valid, 18, 8),
        valid:sub(1, #valid - 4),
        valid .. "\0",
        valid:sub(1, 10),
        patchByte(valid, indexAt, 4),
        patchByte(valid, header + 36, 7),
        patchByte(patchByte(patchByte(patchByte(valid, 8, 255), 9, 255), 10, 255), 11, 255),
        miscounted,
      }
      for caseIndex, malformedBytes in ipairs(malformed) do
        local decodeOk, decodeErr = pcall(SceneMesh.decode, malformedBytes)
        Assert.isFalse(decodeOk, "decode rejects malformed case " .. caseIndex)
        local decodeCode = type(decodeErr) == "table" and decodeErr.code or decodeErr
        local prepareOk, prepareErr = pcall(SceneMesh.prepareUpload, malformedBytes)
        Assert.isFalse(prepareOk, "direct preparation rejects malformed case " .. caseIndex)
        local prepareCode = type(prepareErr) == "table" and prepareErr.code or prepareErr
        Assert.equal(prepareCode, decodeCode, "direct preparation keeps the decode error for case " .. caseIndex)
      end
      Assert.equal(#malformed, 11, "every malformed shape stays covered")
    end,

    ["prepareUpload keeps non-finite positions exactly like decode"] = function()
      local bytes = MeshWriter.encode(sampleBatch())
      local at = G4MeshFormat.HEADER_SIZE + 1
      local patched = bytes:sub(1, at - 1) .. string.char(0, 0, 0x80, 0x7F) .. bytes:sub(at + 4)
      local decoded = SceneMesh.decode(patched)
      Assert.equal(decoded.vertices[1][1], math.huge)
      local prepared = SceneMesh.prepareUpload(patched)
      Assert.equal(prepared.vertexCount, decoded.vertexCount)
      Assert.equal(prepared.minX, 1)
      Assert.equal(prepared.maxX, math.huge)
      Assert.equal(prepared.centerX, math.huge)
      Assert.equal(prepared.minY, 0)
      Assert.equal(prepared.maxY, 6)
      Assert.equal(prepared.centerY, 3)
      local floats = ffi.cast("float *", prepared.vertexData:getFFIPointer())
      Assert.equal(floats[0], math.huge, "the packed x of the patched vertex stays infinite")
    end,

    ["prepareUpload rejects an empty batch with the geometry error"] = function()
      local headerBytes = "G4M2" .. string.char(2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 40, 0, 2, 0, 0, 0, 0, 0)
      Assert.equal(#headerBytes, G4MeshFormat.HEADER_SIZE)
      local decoded = SceneMesh.decode(headerBytes)
      Assert.equal(decoded.vertexCount, 0)
      Assert.equal(decoded.indexCount, 0)
      throwsCode("SCENE_DESC_EMPTY_MESH", function()
        SceneMesh.prepareUpload(headerBytes)
      end)
    end,

    ["decode trusts producer-validated vertices without a per-vertex finiteness rescan"] = function()
      local bytes = MeshWriter.encode(sampleBatch())
      -- Patch vertex 1 x (first float of the vertex payload) to +inf bits.
      local at = G4MeshFormat.HEADER_SIZE + 1
      local patched = bytes:sub(1, at - 1) .. string.char(0, 0, 0x80, 0x7F) .. bytes:sub(at + 4)
      local decoded = SceneMesh.decode(patched)
      Assert.equal(decoded.vertices[1][1], math.huge)
    end,

    ["encode rejects an out-of-range color source at the producer"] = function()
      local batch = sampleBatch()
      batch.vertices[1].colorSource = 7
      throwsCode("MESH_UNRESOLVED_COLOR_SOURCE", function()
        MeshWriter.encode(batch)
      end)
    end,

    ["rejects a bad stride before allocating"] = function()
      local bytes = patchByte(patchByte(MeshWriter.encode(sampleBatch()), 16, 41), 17, 0)
      throwsCode("MESH_BAD_STRIDE", function()
        SceneMesh.decode(bytes)
      end)
    end,

    ["rejects a bad index width before allocating"] = function()
      local bytes = patchByte(patchByte(MeshWriter.encode(sampleBatch()), 18, 8), 19, 0)
      throwsCode("MESH_BAD_INDEX_WIDTH", function()
        SceneMesh.decode(bytes)
      end)
    end,

    ["rejects an out-of-range index before GPU upload"] = function()
      local bytes = MeshWriter.encode(sampleBatch())
      local indexAt = G4MeshFormat.HEADER_SIZE + 4 * G4MeshFormat.STRIDE
      bytes = patchByte(patchByte(bytes, indexAt, 244), indexAt + 1, 1)
      throwsCode("MESH_INDEX_OUT_OF_RANGE", function()
        SceneMesh.decode(bytes)
      end)
    end,

    ["rejects a huge advertised count before allocating"] = function()
      local bytes = MeshWriter.encode(sampleBatch())
      bytes = patchByte(patchByte(patchByte(patchByte(bytes, 8, 255), 9, 255), 10, 255), 11, 255)
      throwsCode("MESH_BAD_LENGTH", function()
        SceneMesh.decode(bytes)
      end)
    end,

    ["rejects an out-of-range color source"] = function()
      local bytes = patchByte(MeshWriter.encode(sampleBatch()), G4MeshFormat.HEADER_SIZE + 36, 7)
      throwsCode("MESH_BAD_COLOR_SOURCE", function()
        SceneMesh.decode(bytes)
      end)
    end,

    ["prepared native banks preserve repaired terrain packets without runtime replay"] = function()
      local Fixture = require("tests.support.RuntimeReadyGeometryFixture")
      local expected = Fixture.terrain()
      local draws = {}
      for _, packet in ipairs(expected.draws) do
        draws[#draws + 1] = {
          vertexData = packet.vertexData,
          indexData = packet.indexData,
          vertexCount = packet.vertexCount,
          indexCount = packet.indexCount,
          indexWidth = 2,
          minX = packet.minX,
          maxX = packet.maxX,
          minY = packet.minY,
          maxY = packet.maxY,
          minZ = packet.minZ,
          maxZ = packet.maxZ,
          centerX = packet.centerX,
          centerY = packet.centerY,
          centerZ = packet.centerZ,
        }
      end
      local bytes = NativeGxFormat.encode({ draws = draws })
      local decode = GxDisplayList.decode
      GxDisplayList.decode = function()
        error("runtime replayed prepared geometry", 0)
      end
      local ok, prepared = pcall(SceneMesh.prepareNativeBank, bytes, "prepared-terrain")
      GxDisplayList.decode = decode
      Assert.isTrue(ok, "prepared terrain needs no runtime GX replay")
      Assert.equal(#prepared.draws, 4, "every repaired draw keeps its position")
      Assert.equal(prepared.draws[1].vertexCount, 5, "the coarse draw keeps the persisted seam breakpoint")
      Assert.equal(prepared.draws[1].indexCount, 9, "the repaired topology is already persisted")
      Assert.equal(prepared.draws[4].indexCount, 6, "the ineligible draw stays unchanged")
      for index, packet in ipairs(expected.draws) do
        Assert.equal(
          prepared.draws[index].vertexData:getString(),
          type(packet.vertexData) == "string" and packet.vertexData or packet.vertexData:getString(),
          "draw " .. index .. " vertex bytes"
        )
        Assert.equal(
          prepared.draws[index].indexData:getString(),
          type(packet.indexData) == "string" and packet.indexData or packet.indexData:getString(),
          "draw " .. index .. " index bytes"
        )
      end
      Fixture.release(prepared)
      Fixture.release(expected)
    end,

    ["prepared pose segments keep distinct packets and a synchronous view"] = function()
      local Fixture = require("tests.support.RuntimeReadyGeometryFixture")
      local expected = Fixture.dynamic()
      local draws = {}
      for _, packet in ipairs(expected.draws) do
        draws[#draws + 1] = {
          vertexData = packet.vertexData,
          indexData = packet.indexData,
          vertexCount = packet.vertexCount,
          indexCount = packet.indexCount,
          indexWidth = 2,
          minX = packet.minX,
          maxX = packet.maxX,
          minY = packet.minY,
          maxY = packet.maxY,
          minZ = packet.minZ,
          maxZ = packet.maxZ,
          centerX = packet.centerX,
          centerY = packet.centerY,
          centerZ = packet.centerZ,
        }
      end
      local bytes = NativeGxFormat.encode({ draws = draws })
      local prepared = SceneMesh.prepareNativeBank(bytes, "prepared-segments")
      local decoded = SceneMesh.decodeNativeBank(bytes, "prepared-segments")
      Assert.equal(#prepared.draws, 2, "both immutable pose segments stay distinct")
      Assert.isTrue(
        prepared.draws[1].vertexData:getString() ~= prepared.draws[2].vertexData:getString(),
        "segment state never merges"
      )
      Assert.deepEqual(
        decoded.draws[1].indices,
        { 0, 1, 2, 0, 2, 3 },
        "the synchronous view reads zero-based packed indices"
      )
      Fixture.release(prepared)
      Fixture.release(expected)
    end,

    ["prepared native bank allocation failures release every acquired draw buffer"] = function()
      local Fixture = require("tests.support.RuntimeReadyGeometryFixture")
      local expected = Fixture.dynamic()
      local draws = {}
      for _, packet in ipairs(expected.draws) do
        draws[#draws + 1] = {
          vertexData = packet.vertexData,
          indexData = packet.indexData,
          vertexCount = packet.vertexCount,
          indexCount = packet.indexCount,
          indexWidth = 2,
          minX = packet.minX,
          maxX = packet.maxX,
          minY = packet.minY,
          maxY = packet.maxY,
          minZ = packet.minZ,
          maxZ = packet.maxZ,
          centerX = packet.centerX,
          centerY = packet.centerY,
          centerZ = packet.centerZ,
        }
      end
      local bytes = NativeGxFormat.encode({ draws = draws })
      local scenarios = {}
      -- Allocation 2 is the first draw's index; allocation 3 is the next
      -- draw's vertex after one complete draw must roll back.
      for _, failureAt in ipairs({ 2, 3 }) do
        local realNewByteData = love.data.newByteData
        local allocations = {}
        love.data.newByteData = function(size)
          if #allocations + 1 == failureAt then
            error("injected native allocation failure", 0)
          end
          local data = assert(realNewByteData(size))
          allocations[#allocations + 1] = data
          return data
        end
        local prepared
        local ok, failure = pcall(SceneMesh.prepareNativeBank, bytes, "native-allocation-failure")
        love.data.newByteData = realNewByteData
        local live = {}
        for index, data in ipairs(allocations) do
          live[index] = pcall(data.getSize, data)
          if live[index] then
            data:release()
          end
        end
        if ok then
          Fixture.release(prepared)
        end
        scenarios[#scenarios + 1] = { failureAt = failureAt, ok = ok, failure = failure, live = live }
      end
      Fixture.release(expected)
      for _, scenario in ipairs(scenarios) do
        Assert.isFalse(scenario.ok, "native allocation " .. scenario.failureAt .. " fails preparation")
        Assert.equal(scenario.failure, "injected native allocation failure", "the allocation failure propagates")
        Assert.equal(#scenario.live, scenario.failureAt - 1, "only allocations before the injected failure succeed")
        for index, stillLive in ipairs(scenario.live) do
          Assert.isFalse(stillLive, "failed preparation releases native Data allocation " .. index)
        end
      end
    end,

    ["packed geometry and native banks prepare from resident Data with string parity"] = function()
      local Fixture = require("tests.support.RuntimeReadyGeometryFixture")
      local expected = Fixture.terrain()
      local draws = {}
      for _, packet in ipairs(expected.draws) do
        draws[#draws + 1] = {
          vertexData = packet.vertexData,
          indexData = packet.indexData,
          vertexCount = packet.vertexCount,
          indexCount = packet.indexCount,
          indexWidth = 2,
          minX = packet.minX,
          maxX = packet.maxX,
          minY = packet.minY,
          maxY = packet.maxY,
          minZ = packet.minZ,
          maxZ = packet.maxZ,
          centerX = packet.centerX,
          centerY = packet.centerY,
          centerZ = packet.centerZ,
        }
      end
      local bank = NativeGxFormat.encode({ draws = draws })
      local fromString = SceneMesh.prepareNativeBank(bank, "native-data")
      local fromData = SceneMesh.prepareNativeBank(assert(love.data.newByteData(bank)), "native-data")
      for index = 1, #fromString.draws do
        Assert.equal(
          fromData.draws[index].vertexData:getString(),
          fromString.draws[index].vertexData:getString(),
          "Data vertices match string vertices"
        )
        Assert.equal(
          fromData.draws[index].indexData:getString(),
          fromString.draws[index].indexData:getString(),
          "Data indices match string indices"
        )
      end
      Assert.isFalse(pcall(SceneMesh.prepareNativeBank, bank:sub(1, #bank - 4)), "a truncated prepared bank fails")
      Fixture.release(fromString)
      Fixture.release(fromData)
      Fixture.release(expected)
    end,
  },
}
