-- Animated and camera-facing model draws keep their pose/billboard semantics
-- while their geometry moves into the source model's native bank: the draw
-- record keeps the transform mode, the pose-derived position source (absent for
-- an already-baked billboard) and the material/polygon state the renderer
-- already reads, and the geometry it points at is a draw index into one shared
-- bank instead of an expanded mesh file.
--
-- The bank must also carry everything the reference mesh compile baked into the
-- vertices, so the runtime replay reproduces the same geometry: a billboard's
-- pose-independent post-BB matrix and the geometry-engine color/normal state
-- each draw's commands inherit.

local Assert = require("tests.support.Assert")
local DynamicModelCompiler = require("romdump.src.digest.model.DynamicModelCompiler")
local NativeGxFormat = require("libs.assets.src.model.NativeGxFormat")
local Nsbmd = require("libs.nds.src.nitro.g3d.Nsbmd")
local NsbmdDynamicModel = require("romdump.src.digest.model.NsbmdDynamicModel")
local NsbmdFixture = require("tests.support.NsbmdFixture")
local Tex0Fixture = require("tests.support.Tex0Fixture")
local ffi = require("ffi")

local T = {}

local MATCH_TOLERANCE = 1e-4

---@param value unknown
---@return string
local function rawBytes(value)
  if type(value) == "string" then
    return value
  end
  if type(value) == "table" and value.data ~= nil then
    return rawBytes(value.data)
  end
  Assert.equal(type(value), "userdata", "compiled geometry travels as bytes")
  ---@cast value love.Data
  return value:getString()
end

local function compiledBanks(meshes)
  local banks = {}
  for key, value in pairs(meshes) do
    local ok, bytes = pcall(rawBytes, value)
    if ok and type(bytes) == "string" then
      Assert.isNil(
        bytes:sub(1, 4) == "G4M2" and "expanded mesh" or nil,
        "a source model draw persists a native bank record, not an expanded mesh: " .. tostring(key)
      )
      if bytes:sub(1, 4) == "G4GX" then
        banks[#banks + 1] = bytes
      end
    end
  end
  return banks
end

local function billboardFixture()
  return assert(Nsbmd.decode(NsbmdFixture.buildBillboardQuad({
    origWidth = 8,
    origHeight = 8,
    embeddedTex0 = Tex0Fixture.block({ textures = { "tex0" }, palettes = { "pal0" } }),
  })))
end

-- The bank's replay contract is the reference mesh compile: one native bank
-- carries every draw of the animated source model, the descriptor keeps the
-- camera-facing transform, the animated binding and the material/node
-- bindings, and replaying each bank record lands on the same vertices the
-- compile baked (positions including the billboard bake, normals, UVs, vertex
-- colors and color sources).
---@param label string
---@param segment table the pose segment the draw keeps
---@param mesh table reference mesh compiled from the same source model
---@param draw NativeGxFormat.Draw bank record under test
---@param texture { width: integer, height: integer } the reference material's extent
local function assertSegmentMatchesReference(label, mesh, draw, texture)
  Assert.equal(draw.vertexCount, mesh.batch.vertexCount, label .. " keeps its vertex count")
  Assert.equal(draw.indexCount, mesh.batch.indexCount, label .. " keeps its index count")
  local floats = ffi.cast("const float *", draw.vertexData --[[@as string]])
  for offset = 0, draw.vertexCount - 1 do
    local expected = mesh.batch.arena.numeric[mesh.batch.vertexOffset + offset]
    local expectedAttrib = mesh.batch.arena.attrib[mesh.batch.vertexOffset + offset]
    local base = offset * 13
    Assert.near(floats[base], expected.x, MATCH_TOLERANCE, label .. " position x")
    Assert.near(floats[base + 1], expected.y, MATCH_TOLERANCE, label .. " position y")
    Assert.near(floats[base + 2], expected.z, MATCH_TOLERANCE, label .. " position z")
    Assert.near(floats[base + 3], expected.u / texture.width, MATCH_TOLERANCE, label .. " normalized u")
    Assert.near(floats[base + 4], expected.v / texture.height, MATCH_TOLERANCE, label .. " normalized v")
    Assert.near(floats[base + 8], expectedAttrib.r / 255, MATCH_TOLERANCE, label .. " seeded red")
    Assert.near(floats[base + 9], expectedAttrib.g / 255, MATCH_TOLERANCE, label .. " seeded green")
    Assert.near(floats[base + 10], expectedAttrib.b / 255, MATCH_TOLERANCE, label .. " seeded blue")
    Assert.equal(floats[base + 12], expectedAttrib.colorSource, label .. " color source")
  end
end

function T.billboard_draws_survive_the_native_bank_as_replayable_geometry()
  local decoded = billboardFixture()
  local model = decoded.models[1]
  local poseClip = {
    id = "fixture:pose",
    name = "pose",
    category = "model",
    kind = "pose",
    frameCount = 2,
    tracks = {},
    semanticNames = {},
  }
  local meshes, textures = {}, {}
  local descriptor = DynamicModelCompiler.compile(
    model,
    decoded,
    decoded.embeddedTextures,
    { clips = { poseClip } },
    { role = "actor", modelArchive = "fixture", modelMemberId = 1, modelName = "billboard" },
    1,
    textures,
    meshes
  )

  local batches = descriptor.dynamic.batches
  Assert.isTrue(#batches > 0, "the dynamic model compiles at least one visible draw")
  local seen = {}
  for _, batch in ipairs(batches) do
    local geometry = batch.geometry
    Assert.equal(type(geometry), "table", "a dynamic draw references its model bank by selector")
    Assert.isTrue(
      tostring(geometry.file):sub(-5) == ".g4gx",
      "a dynamic draw selects its native model bank rather than an expanded mesh"
    )
    Assert.equal(type(geometry.drawIndex), "number", "a dynamic draw keeps its zero-based draw index")
    Assert.isNil(seen[geometry.drawIndex], "each dynamic draw keeps its own bank record")
    seen[geometry.drawIndex] = true
    Assert.equal(batch.transformMode, "billboard", "the camera-facing transform mode is preserved")
    Assert.isNil(batch.positionSource, "a billboard draw is fully baked, so it names no runtime position source")
    Assert.notNil(batch.nodeIndex, "the node binding is preserved")
    Assert.notNil(batch.materialIndex, "the material binding is preserved")
  end

  Assert.equal(descriptor.kind, "nitro-dynamic", "animated models keep their dynamic descriptor kind")
  Assert.notNil(descriptor.dynamic.transformProgram, "the pose transform program is preserved")
  Assert.isTrue(#descriptor.dynamic.nodes > 0, "the pose node graph is preserved")
  Assert.equal(descriptor.animations[1].id, "fixture:pose", "the compiled animation binding is preserved")

  local banks = compiledBanks(meshes)
  Assert.equal(#banks, 1, "one native model bank carries every draw of the animated source model")
  local bank = assert(NativeGxFormat.read(banks[1]))
  local reference = NsbmdDynamicModel.compile(model)
  Assert.equal(bank.drawCount, #reference.meshes, "the bank keeps one draw record per compiled segment")

  local referenceByDraw = {}
  for _, mesh in ipairs(reference.meshes) do
    referenceByDraw[mesh.id] = mesh
  end
  for index, draw in ipairs(bank.draws) do
    local record = descriptor.dynamic.batches[index]
    local mesh = assert(referenceByDraw[record.id], "bank draw " .. index .. " matches a compiled mesh")
    local label = "bank draw " .. record.id
    Assert.equal(record.segmentIndex, reference.meshes[index].segmentIndex, label .. " keeps its pose segment")
    Assert.isNil(record.positionSource, label .. " keeps the fully baked billboard contract")
    local texture = assert(reference.textureSizes[mesh.materialIndex])
    assertSegmentMatchesReference(label, mesh, draw, texture)
  end
end

return { tests = T }
