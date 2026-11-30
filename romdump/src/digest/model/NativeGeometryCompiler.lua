-- Producer-side replay and packing for immutable native model draws. This is
-- the former runtime G4GX replay path, moved behind the compiler boundary:
-- source commands are resolved under their canonical binary32 state, terrain
-- seams are repaired at the same scaled-coordinate stage, and each draw is
-- packed once into the exact VertexFormat upload layout persisted by G4GX v3.

local ffi = require("ffi")
local BinaryReader = require("libs.codec.src.BinaryReader")
local Errors = require("libs.errors.src.Errors")
local Float32 = require("libs.codec.src.Float32")
local GxDisplayList = require("libs.nds.src.gx.GxDisplayList")
local GxGeometryBuffer = require("libs.nds.src.gx.GxGeometryBuffer")
local NativeGxFormat = require("libs.assets.src.model.NativeGxFormat")
local TerrainBoundaryConformer = require("romdump.src.digest.model.TerrainBoundaryConformer")
local VertexFormat = require("libs.assets.src.model.VertexFormat")

local NativeGeometryCompiler = {}

local function f32(value)
  local bits = Float32.bits(value)
  local bytes = string.char(
    bits % 256,
    math.floor(bits / 256) % 256,
    math.floor(bits / 65536) % 256,
    math.floor(bits / 16777216) % 256
  )
  return BinaryReader.new(bytes, "canonical f32"):f32le(0)
end

local function canonicalArray(values)
  if values == nil then
    return nil
  end
  local out = {}
  for index = 1, #values do
    out[index] = f32(values[index])
  end
  return out
end

local function canonicalDraw(draw)
  local out = {}
  for key, value in pairs(draw) do
    out[key] = value
  end
  out.matrix = canonicalArray(draw.matrix)
  out.seedNormal = canonicalArray(draw.seedNormal)
  if draw.positionScale ~= nil then
    out.positionScale = f32(draw.positionScale)
  end
  if draw.restoreStack then
    out.restoreStack = {}
    for slot, values in pairs(draw.restoreStack) do
      out.restoreStack[slot] = canonicalArray(values)
    end
  end
  return out
end

local function seededState(draw)
  if draw.seedColorSource == nil and draw.seedNormal == nil then
    return nil
  end
  return { color = draw.seedColor, normal = draw.seedNormal, colorSource = draw.seedColorSource }
end

local function scalePositions(arena, slice, scale)
  if scale == 1 then
    return
  end
  for offset = slice.vertexOffset, slice.vertexOffset + slice.vertexCount - 1 do
    local vertex = arena.numeric[offset]
    vertex.x, vertex.y, vertex.z = vertex.x * scale, vertex.y * scale, vertex.z * scale
  end
end

local function stateKey(draw)
  local parts = {}
  if draw.matrix then
    for _, value in ipairs(draw.matrix) do
      parts[#parts + 1] = string.format("%.17g", value)
    end
  end
  if draw.seedColorSource ~= nil or draw.seedNormal ~= nil then
    parts[#parts + 1] = tostring(draw.seedColorSource)
    for _, value in ipairs(draw.seedColor or {}) do
      parts[#parts + 1] = tostring(value)
    end
    for _, value in ipairs(draw.seedNormal or {}) do
      parts[#parts + 1] = string.format("%.17g", value)
    end
  end
  return table.concat(parts, "\0")
end

local components = 0
for _, attribute in ipairs(VertexFormat.LAYOUT) do
  components = components + attribute[3]
end
assert(components == 13, "native geometry packing follows VertexFormat.LAYOUT")

local function packDraw(draw, slice)
  local arena = slice.arena
  local numeric, attrib, indices = arena.numeric, arena.attrib, arena.indices
  local vertexCount, indexCount = slice.vertexCount, slice.indexCount
  if vertexCount == 0 or indexCount == 0 then
    Errors.raise("NATIVE_GEOMETRY_EMPTY_DRAW", "a native draw must contain geometry", {})
  end
  local positionScale = slice.preScaled and 1 or (draw.positionScale or 1)
  local uScale = draw.texWidth and draw.texWidth > 0 and 1 / draw.texWidth or 1
  local vScale = draw.texHeight and draw.texHeight > 0 and 1 / draw.texHeight or 1
  local indexWidth = vertexCount <= 65535 and 2 or 4
  local vertexAllocated, vertexData = pcall(love.data.newByteData, vertexCount * components * ffi.sizeof("float"))
  if not vertexAllocated then
    error(vertexData, 0)
  end
  ---@cast vertexData love.ByteData
  local indexAllocated, indexData = pcall(love.data.newByteData, indexCount * indexWidth)
  if not indexAllocated then
    vertexData:release()
    error(indexData, 0)
  end
  ---@cast indexData love.ByteData
  local floats = ffi.cast("float *", vertexData:getFFIPointer())
  local minx, miny, minz = math.huge, math.huge, math.huge
  local maxx, maxy, maxz = -math.huge, -math.huge, -math.huge
  local ok, err = pcall(function()
    for offset = 0, vertexCount - 1 do
      local vertex = numeric[slice.vertexOffset + offset]
      local color = attrib[slice.vertexOffset + offset]
      if color.colorSource == nil then
        Errors.raise("NATIVE_GEOMETRY_COLOR_SOURCE", "native draw has a vertex without a color source", {})
      end
      local x, y, z = vertex.x * positionScale, vertex.y * positionScale, vertex.z * positionScale
      local base = offset * components
      floats[base], floats[base + 1], floats[base + 2] = x, y, z
      floats[base + 3], floats[base + 4] = vertex.u * uScale, vertex.v * vScale
      floats[base + 5], floats[base + 6], floats[base + 7] = vertex.nx, vertex.ny, vertex.nz
      floats[base + 8], floats[base + 9], floats[base + 10], floats[base + 11] =
        color.r / 255, color.g / 255, color.b / 255, color.a / 255
      floats[base + 12] = color.colorSource
      minx, maxx = math.min(minx, x), math.max(maxx, x)
      miny, maxy = math.min(miny, y), math.max(maxy, y)
      minz, maxz = math.min(minz, z), math.max(maxz, z)
    end
    if indexWidth == 2 then
      local out = ffi.cast("uint16_t *", indexData:getFFIPointer())
      for offset = 0, indexCount - 1 do
        out[offset] = indices[slice.indexOffset + offset]
      end
    else
      local out = ffi.cast("uint32_t *", indexData:getFFIPointer())
      for offset = 0, indexCount - 1 do
        out[offset] = indices[slice.indexOffset + offset]
      end
    end
  end)
  if not ok then
    vertexData:release()
    indexData:release()
    error(err, 0)
  end
  return {
    vertexData = vertexData,
    indexData = indexData,
    vertexCount = vertexCount,
    indexCount = indexCount,
    indexWidth = indexWidth,
    indexType = indexWidth == 2 and "uint16" or "uint32",
    centerX = (minx + maxx) / 2,
    centerY = (miny + maxy) / 2,
    centerZ = (minz + maxz) / 2,
    minX = minx,
    maxX = maxx,
    minY = miny,
    maxY = maxy,
    minZ = minz,
    maxZ = maxz,
  }
end

---@param sourceDraws table[]
---@return string
function NativeGeometryCompiler.compile(sourceDraws)
  local draws = {}
  for index, draw in ipairs(sourceDraws) do
    draws[index] = canonicalDraw(draw)
  end
  local arena = GxGeometryBuffer.new()
  local scratch = GxDisplayList.newScratch()
  local slices, eligible, dynamicGroups = {}, {}, {}
  for index, draw in ipairs(draws) do
    local slice
    if draw.segmentIndex == nil then
      local geom = assert(GxDisplayList.decode(draw.commands, {
        arena = arena,
        scratch = scratch,
        collectCommands = false,
        requireColorSource = true,
        matrix = draw.matrix,
        restoreStack = draw.restoreStack,
        initialState = seededState(draw),
      }))
      slice = geom.slice
      scalePositions(slice.arena, slice, draw.positionScale or 1)
      slice = {
        arena = slice.arena,
        vertexOffset = slice.vertexOffset,
        vertexCount = slice.vertexCount,
        indexOffset = slice.indexOffset,
        indexCount = slice.indexCount,
        preScaled = true,
      }
    else
      local key = draw.commands .. "\0" .. stateKey(draw)
      local segments = dynamicGroups[key]
      if segments == nil then
        segments = assert(GxDisplayList.decode(draw.commands, {
          arena = arena,
          scratch = scratch,
          collectCommands = false,
          dynamic = true,
          matrix = draw.matrix,
          initialState = seededState(draw),
          requireColorSource = true,
        })).segments
        dynamicGroups[key] = segments
      end
      local segment = assert(segments[draw.segmentIndex + 1], "native draw names a missing pose segment")
      if segment.indexCount == 0 then
        Errors.raise("NATIVE_GEOMETRY_EMPTY_SEGMENT", "native draw names an empty pose segment", {})
      end
      slice = {
        arena = segment.arena,
        vertexOffset = segment.vertexOffset,
        vertexCount = segment.vertexCount,
        indexOffset = segment.indexOffset,
        indexCount = segment.indexCount,
        preScaled = false,
      }
    end
    slices[index] = slice
    if draw.terrainBoundaryEligible then
      eligible[#eligible + 1] = slice
    end
  end
  if #eligible > 1 then
    TerrainBoundaryConformer.conform(eligible)
  end
  local packets = {}
  local ok, encoded = pcall(function()
    for index, draw in ipairs(draws) do
      packets[index] = packDraw(draw, slices[index])
    end
    return NativeGxFormat.encode({ draws = packets })
  end)
  for _, packet in ipairs(packets) do
    packet.vertexData:release()
    packet.indexData:release()
  end
  if not ok then
    error(encoded, 0)
  end
  return encoded
end

return NativeGeometryCompiler
