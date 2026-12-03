-- Synthetic upload payloads captured from the pre-cutover production geometry packer.
-- Each hex fixture is immutable expected data; no source display-list decoder is retained.
local Fixture = {}

local function data(hex)
  return assert(
    love.data.newByteData((hex:gsub("%x%x", function(pair)
      return string.char(tonumber(pair, 16))
    end))),
    "captured geometry fixture must allocate as native Data"
  )
end

local BOUNDS = { "minX", "maxX", "minY", "maxY", "minZ", "maxZ", "centerX", "centerY", "centerZ" }

local function draw(spec)
  local values = {}
  for value in spec.bounds:gmatch("[^,]+") do
    values[#values + 1] = tonumber(value)
  end
  local out = {
    vertexData = data(spec.vertices),
    indexData = data(spec.indices),
    vertexCount = tonumber(spec.vertexCount),
    indexCount = tonumber(spec.indexCount),
    indexType = spec.width == "uint16" and "uint16" or "uint32",
  }
  for index, name in ipairs(BOUNDS) do
    out[name] = values[index]
  end
  return out
end

local TERRAIN = {
  draw({
    vertexCount = 5,
    indexCount = 9,
    width = "uint16",
    bounds = "-4,0,1,1,0,4,-2,1,2",
    vertices = table.concat({
      "000080c00000803f0000000000000000000000009be8a1bee9dc723f000000000000000000000000000000000000803f",
      "0000803f000000000000803f0000000000000000000000009be8a1bee9dc723f00000000000000000000000000000000",
      "0000803f0000803f000000000000803f0000804000000000000000009be8a1bee9dc723f000000000000000000000000",
      "000000000000803f0000803f000080c00000803f0000804000000000000000009be8a1bee9dc723f0000000000000000",
      "00000000000000000000803f0000803f000000000000803f0000004000000000000000009be8a1bee9dc723f00000000",
      "0000000000000000000000000000803f0000803f",
    }),
    indices = table.concat({
      "010004000000040002000000000002000300",
    }),
  }),
  draw({
    vertexCount = 8,
    indexCount = 12,
    width = "uint16",
    bounds = "0,4,1,1,0,4,2,1,2",
    vertices = table.concat({
      "000000000000803f0000000000000000000000009be8a1bee9dc723f000000000000000000000000000000000000803f",
      "0000803f000080400000803f0000000000000000000000009be8a1bee9dc723f00000000000000000000000000000000",
      "0000803f0000803f000080400000803f0000004000000000000000009be8a1bee9dc723f000000000000000000000000",
      "000000000000803f0000803f000000000000803f0000004000000000000000009be8a1bee9dc723f0000000000000000",
      "00000000000000000000803f0000803f000000000000803f0000004000000000000000009be8a1bee9dc723f00000000",
      "0000000000000000000000000000803f0000803f000080400000803f0000004000000000000000009be8a1bee9dc723f",
      "000000000000000000000000000000000000803f0000803f000080400000803f0000804000000000000000009be8a1be",
      "e9dc723f000000000000000000000000000000000000803f0000803f000000000000803f000080400000000000000000",
      "9be8a1bee9dc723f000000000000000000000000000000000000803f0000803f",
    }),
    indices = table.concat({
      "000001000200000002000300040005000600040006000700",
    }),
  }),
  draw({
    vertexCount = 4,
    indexCount = 6,
    width = "uint16",
    bounds = "-8,-4,1,1,0,4,-6,1,2",
    vertices = table.concat({
      "000000c10000803f0000000000000000000000009be8a1bee9dc723f000000000000000000000000000000000000803f",
      "0000803f000080c00000803f0000000000000000000000009be8a1bee9dc723f00000000000000000000000000000000",
      "0000803f0000803f000080c00000803f0000804000000000000000009be8a1bee9dc723f000000000000000000000000",
      "000000000000803f0000803f000000c10000803f0000804000000000000000009be8a1bee9dc723f0000000000000000",
      "00000000000000000000803f0000803f",
    }),
    indices = table.concat({
      "000001000200000002000300",
    }),
  }),
  draw({
    vertexCount = 4,
    indexCount = 6,
    width = "uint16",
    bounds = "-8,-4,2,2,0,4,-6,2,2",
    vertices = table.concat({
      "000000c1000000400000000000000000000000009be8a1bee9dc723f000000000000000000000000000000000000803f",
      "0000803f000080c0000000400000000000000000000000009be8a1bee9dc723f00000000000000000000000000000000",
      "0000803f0000803f000080c0000000400000804000000000000000009be8a1bee9dc723f000000000000000000000000",
      "000000000000803f0000803f000000c1000000400000804000000000000000009be8a1bee9dc723f0000000000000000",
      "00000000000000000000803f0000803f",
    }),
    indices = table.concat({
      "000001000200000002000300",
    }),
  }),
}

function Fixture.terrain()
  local out = {}
  for index, expected in ipairs(TERRAIN) do
    out[index] = {
      vertexData = expected.vertexData:clone(),
      indexData = expected.indexData:clone(),
      vertexCount = expected.vertexCount,
      indexCount = expected.indexCount,
      indexType = expected.indexType,
    }
    for _, name in ipairs(BOUNDS) do
      out[index][name] = expected[name]
    end
  end
  return { draws = out }
end

local DYNAMIC = {
  draw({
    vertexCount = 4,
    indexCount = 6,
    width = "uint16",
    bounds = "0,4,1,1,0,1,2,1,0.5",
    vertices = table.concat({
      "000000000000803f0000000000000000000000009be8a1bee9dc723f000000000000000000000000000000000000803f",
      "0000803f000080400000803f0000000000000000000000009be8a1bee9dc723f00000000000000000000000000000000",
      "0000803f0000803f000080400000803f0000803f00000000000000009be8a1bee9dc723f000000000000000000000000",
      "000000000000803f0000803f000000000000803f0000803f00000000000000009be8a1bee9dc723f0000000000000000",
      "00000000000000000000803f0000803f",
    }),
    indices = table.concat({
      "000001000200000002000300",
    }),
  }),
  draw({
    vertexCount = 4,
    indexCount = 6,
    width = "uint16",
    bounds = "0,4,2,2,0,1,2,2,0.5",
    vertices = table.concat({
      "00000000000000400000000000000000000000009be8a1bee9dc723f000000000000000000000000000000000000803f",
      "0000803f00008040000000400000000000000000000000009be8a1bee9dc723f00000000000000000000000000000000",
      "0000803f0000803f00008040000000400000803f00000000000000009be8a1bee9dc723f000000000000000000000000",
      "000000000000803f0000803f00000000000000400000803f00000000000000009be8a1bee9dc723f0000000000000000",
      "00000000000000000000803f0000803f",
    }),
    indices = table.concat({
      "000001000200000002000300",
    }),
  }),
}

function Fixture.dynamic()
  local out = {}
  for index, expected in ipairs(DYNAMIC) do
    out[index] = {
      vertexData = expected.vertexData:clone(),
      indexData = expected.indexData:clone(),
      vertexCount = expected.vertexCount,
      indexCount = expected.indexCount,
      indexType = expected.indexType,
    }
    for _, name in ipairs(BOUNDS) do
      out[index][name] = expected[name]
    end
  end
  return { draws = out }
end

local STATE = {
  draw({
    vertexCount = 4,
    indexCount = 6,
    width = "uint16",
    bounds = "0,4,1,1,0,1,2,1,0.5",
    vertices = table.concat({
      "000000000000803f00000000000000000000000000000000000000000000803fa1a0203d00000000000000000000803f",
      "0000803f000080400000803f00000000000000000000000000000000000000000000803fa1a0203d0000000000000000",
      "0000803f0000803f000080400000803f0000803f000000000000000000000000000000000000803fa1a0203d00000000",
      "000000000000803f0000803f000000000000803f0000803f000000000000000000000000000000000000803fa1a0203d",
      "00000000000000000000803f0000803f",
    }),
    indices = table.concat({
      "000001000200000002000300",
    }),
  }),
  draw({
    vertexCount = 4,
    indexCount = 6,
    width = "uint16",
    bounds = "1,9,4,4,3,5,5,4,4",
    vertices = table.concat({
      "0000803f00008040000040400000000000000000000000000000803f0000000000000000a1a0a03d000000000000803f",
      "000000400000104100008040000040400000000000000000000000000000803f0000000000000000a1a0a03d00000000",
      "0000803f0000004000001041000080400000a0400000000000000000000000000000803f0000000000000000a1a0a03d",
      "000000000000803f000000400000803f000080400000a0400000000000000000000000000000803f0000000000000000",
      "a1a0a03d000000000000803f00000040",
    }),
    indices = table.concat({
      "000001000200000002000300",
    }),
  }),
}

function Fixture.state()
  local out = {}
  for index, expected in ipairs(STATE) do
    out[index] = {
      vertexData = expected.vertexData:clone(),
      indexData = expected.indexData:clone(),
      vertexCount = expected.vertexCount,
      indexCount = expected.indexCount,
      indexType = expected.indexType,
    }
    for _, name in ipairs(BOUNDS) do
      out[index][name] = expected[name]
    end
  end
  return { draws = out }
end

local COMPILED_MODEL = {
  draw({
    vertexCount = 3,
    indexCount = 3,
    width = "uint16",
    bounds = "0,0.125,0,0,0,0.1875,0.0625,0,0.09375",
    vertices = table.concat({
      "0000000000000000000000000000000000000000000000000000803f000000000000803f00000000000000000000803f",
      "000000400000003e00000000000000000000000000000000000000000000803f000000000000803f0000000000000000",
      "0000803f0000004000000000000000000000403e0000000000000000000000000000803f000000000000803f00000000",
      "000000000000803f00000040",
    }),
    indices = table.concat({
      "000001000200",
    }),
  }),
  draw({
    vertexCount = 5,
    indexCount = 9,
    width = "uint16",
    bounds = "0,0.25,0,0,0,0.375,0.125,0,0.1875",
    vertices = table.concat({
      "0000000000000000000000000000000000000000000000000000803f000000000000803f00000000000000000000803f",
      "000000400000803e00000000000000000000000000000000000000000000803f000000000000803f0000000000000000",
      "0000803f0000004000000000000000000000c03e0000000000000000000000000000803f000000000000803f00000000",
      "000000000000803f000000400000003e00000000000000000000000000000000000000000000803f000000000000803f",
      "00000000000000000000803f0000004000000000000000000000403e0000000000000000000000000000803f00000000",
      "0000803f00000000000000000000803f00000040",
    }),
    indices = table.concat({
      "020004000300040000000300030001000200",
    }),
  }),
}

function Fixture.compiledModel()
  local out = {}
  for index, expected in ipairs(COMPILED_MODEL) do
    out[index] = {
      vertexData = expected.vertexData:clone(),
      indexData = expected.indexData:clone(),
      vertexCount = expected.vertexCount,
      indexCount = expected.indexCount,
      indexType = expected.indexType,
    }
    for _, name in ipairs(BOUNDS) do
      out[index][name] = expected[name]
    end
  end
  return { draws = out }
end

function Fixture.indexBoundary(vertexCount)
  local vertices = {}
  for index = 0, vertexCount - 1 do
    vertices[index + 1] = {
      x = index % 17,
      y = math.floor(index / 17) % 13,
      z = -index % 7,
      u = 0.25,
      v = 0.75,
      nx = 0,
      ny = 1,
      nz = 0,
      r = 255,
      g = 128,
      b = 0,
      a = 255,
      colorSource = index % 3,
    }
  end
  return { vertices = vertices, indices = { 0, vertexCount - 1, 1 } }
end

function Fixture.release(bank)
  for _, packet in ipairs(bank.draws) do
    packet.vertexData:release()
    packet.indexData:release()
  end
end

return Fixture
