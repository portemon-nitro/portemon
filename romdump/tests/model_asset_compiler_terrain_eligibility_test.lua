-- ModelAssetCompiler terrain routing: filled-surface draws of terrain roles
-- take part in producer-side boundary repair; other roles never enter it.

local Assert = require("tests.support.Assert")
local ModelAssetCompiler = require("romdump.src.digest.model.ModelAssetCompiler")
local NativeGxFormat = require("libs.assets.src.model.NativeGxFormat")
local Nsbmd = require("libs.nds.src.nitro.g3d.Nsbmd")
local NsbmdFixture = require("tests.support.NsbmdFixture")
local Nsbtx = require("libs.nds.src.nitro.g3d.Nsbtx")
local TF = require("tests.support.TextureFixtures")
local Tex0Fixture = require("tests.support.Tex0Fixture")
local TerrainBoundaryConformer = require("romdump.src.digest.model.TerrainBoundaryConformer")

local T = {}

local TEXEL = string.rep(string.char(0x11), 32)
local PALETTE = TF.palette({ TF.BLACK, TF.RED, TF.GREEN, TF.BLACK })

local function fixtures()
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
  local packBytes = Tex0Fixture.btx0({
    textures = { { name = "flower01", texel = TEXEL } },
    palettes = { { name = "map_pal", palette = PALETTE } },
  })
  local pack = assert(Nsbtx.decode(packBytes, { alias = "map_textures", memberId = 3 }))
  return model, pack
end

local function compileFor(role)
  local calls = 0
  local conform = TerrainBoundaryConformer.conform
  TerrainBoundaryConformer.conform = function(...)
    calls = calls + 1
    return conform(...)
  end
  local model, pack = fixtures()
  local meshes, textures = {}, {}
  local result = ModelAssetCompiler.compileModel(model, pack, meshes, textures, {
    mapId = 61,
    role = role,
    textureArchive = "map_textures",
    textureMemberId = 3,
    modelArchive = "land_data",
    modelMemberId = 244,
    modelName = "map0",
  })
  local key, bytes = next(meshes)
  Assert.notNil(key, "the role compiles one native model bank")
  local bank = assert(NativeGxFormat.read(assert(bytes)))
  TerrainBoundaryConformer.conform = conform
  return result, bank, calls
end

function T.terrain_roles_run_filled_draw_boundary_repair_in_the_producer()
  for _, role in ipairs({ "map", "neighbor" }) do
    local result, bank, calls = compileFor(role)
    Assert.isTrue(bank.drawCount > 0, role .. " compiles at least one draw")
    Assert.equal(bank.drawCount, #result.batches, role .. " keeps one batch per bank draw")
    Assert.equal(calls, 1, role .. " repairs its eligible draw group during compilation")
  end
end

function T.non_terrain_roles_never_take_part_in_boundary_repair()
  for _, role in ipairs({ "building", "actor" }) do
    local _, bank, calls = compileFor(role)
    Assert.isTrue(bank.drawCount > 0, role .. " compiles the model")
    Assert.equal(calls, 0, role .. " draw group stays out of producer repair")
  end
end

return { tests = T }
