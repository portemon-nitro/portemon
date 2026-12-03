-- Coherent generated-asset cutover: current identity and formats agree,
-- pre-cutover snapshots/modules/packages fail explicitly, current packages keep
-- ordered selection, and a real generated-image producer stages raw rasters.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local Legacy = require("tests.support.RuntimeReadyLegacyFixture")
local MaterialCompiler = require("romdump.src.digest.model.MaterialCompiler")
local GeometryFixture = require("tests.support.RuntimeReadyGeometryFixture")
local TextureFixture = require("tests.support.RuntimeReadyTextureFixture")
local ModPackageFixture = require("tests.support.ModPackageFixture")
local ModPackages = require("app.src.ModPackages")
local NativeGxFormat = require("libs.assets.src.model.NativeGxFormat")
local NativeTextureBank = require("libs.assets.src.model.NativeTextureBank")
local SnapshotBootFixture = require("tests.support.SnapshotBootFixture")
local FakeCache = require("tests.support.FakeCache")
local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")
local StartupCacheWriter = require("romdump.src.digest.startup.StartupCacheWriter")
local WalkingPoolFixture = require("tests.support.WalkingPoolFixture")
local SplEmitterCompiler = require("romdump.src.digest.particle.SplEmitterCompiler")

local T = {}
local VERSION = "runtime-ready-contract"

local function copy(value)
  local out = {}
  for key, item in pairs(value) do
    out[key] = item
  end
  return out
end

local function currentIdentity()
  local identity = copy(SnapshotBootFixture.identity("heartgold"))
  identity.versionId = VERSION
  identity.assetRevision = DerivedAssetContract.revision
  identity.scriptApi = 1
  return identity
end

function T.current_contract_and_codecs_move_together()
  local ok, raster = pcall(require, "libs.assets.src.RasterImageFormat")
  Assert.isTrue(
    ok and type(raster) == "table",
    "the current asset contract includes the canonical generated raster codec"
  )
end

function T.pre_cutover_binary_formats_are_rejected_without_fallback()
  local gxOk, gx = pcall(NativeGxFormat.read, Legacy.g4gxV2())
  Assert.isTrue(not gxOk or gx == nil, "a version 2 source-command bank is stale and must not be decoded")
  local textureOk, texture = pcall(NativeTextureBank.read, Legacy.g4txV1())
  Assert.isTrue(not textureOk or texture == nil, "a version 1 whole texture bank is stale and must not be decoded")
  local prepareOk = pcall(require("libs.hgss.src.presentation.SceneMesh").prepareNativeBank, Legacy.g4gxV2())
  Assert.isFalse(prepareOk, "runtime geometry preparation never falls back to the source-command bank")
end

function T.stale_mod_revision_fails_while_current_ordered_winners_survive()
  local current = currentIdentity()
  local stale = copy(current)
  stale.assetRevision = current.assetRevision - 1
  local path = "assets/generated/runtime-ready/selection.g4im"
  local packages
  local ok, err = pcall(function()
    ModPackageFixture.writeArchive(VERSION, "stale.zip", stale, {
      id = "stale",
      files = { [path] = "stale" },
    })
    ModPackageFixture.writeConfig(VERSION, { "stale.zip" })
    local staleOk, staleFailure = pcall(ModPackages.open, VERSION, current, 1)
    Assert.isFalse(staleOk, "a mod compiled for the previous asset revision is rejected explicitly")
    Assert.notNil(staleFailure, "the stale mod rejection carries its cause")
    ModPackageFixture.cleanup(VERSION)

    ModPackageFixture.writeArchive(VERSION, "first.zip", current, {
      id = "first",
      files = { [path] = "first" },
    })
    ModPackageFixture.writeArchive(VERSION, "second.zip", current, {
      id = "second",
      files = { [path] = "second" },
    })
    ModPackageFixture.writeConfig(VERSION, { "first.zip", "second.zip" })
    packages = assert(ModPackages.open(VERSION, current, 2), "a current compiled mod selection opens")
    local reference = assert(packages:resolveAsset(path), "the current package winner resolves")
    local data = assert(packages:readData(reference), "the current winner is readable")
    Assert.equal(data:getString(), "second", "the last current package keeps semantic precedence")
    data:release()
    packages:close()
    packages = nil
  end)
  local cleanupOk, cleanupErr = pcall(function()
    if packages then
      packages:close()
    end
    ModPackageFixture.cleanup(VERSION)
  end)
  if not ok then
    error(err, 0)
  end
  Assert.isTrue(cleanupOk, "mod fixture cleanup succeeds: " .. tostring(cleanupErr))
end

function T.same_generation_stale_snapshot_is_rejected_and_current_snapshot_boots_offline()
  local current = currentIdentity()
  local stale = copy(current)
  stale.assetRevision = current.assetRevision - 1
  Assert.equal(stale.generationId, current.generationId, "the fixture isolates asset revision from generation identity")
  Assert.equal(stale.romSha1, current.romSha1, "the source binding is unchanged by the format cutover")
  Assert.equal(stale.producerId, current.producerId, "the producer identity is unchanged by the format cutover")
  local function cut(identity)
    return {
      versionId = VERSION,
      identity = identity,
      sequence = 1,
      entries = {},
      artifacts = {},
      milestones = {},
      firstPlay = false,
      complete = false,
    }
  end
  local ok, err = pcall(function()
    SnapshotBootFixture.save(VERSION, cut(stale))
    local candidate, failure = SnapshotBootFixture.open(VERSION, current)
    Assert.isNil(candidate, "a snapshot from the previous asset revision is not a current candidate")
    Assert.notNil(failure, "the stale snapshot rejection is typed and diagnosable")

    SnapshotBootFixture.save(VERSION, cut(current))
    local currentCandidate, currentFailure = SnapshotBootFixture.open(VERSION, current)
    Assert.notNil(currentCandidate, "the current snapshot hydrates offline: " .. tostring(currentFailure))
    Assert.equal(
      currentCandidate.identity.assetRevision,
      DerivedAssetContract.revision,
      "the hydrated snapshot carries the current revision"
    )
    Assert.equal(currentCandidate.identity.romSha1, current.romSha1, "offline hydration preserves source binding")
    Assert.equal(currentCandidate.complete, false, "the fixture does not fabricate corpus readiness")
  end)
  SnapshotBootFixture.removeRoot(VERSION)
  if not ok then
    error(err, 0)
  end
end

function T.format_owners_inspect_current_geometry_textures_and_rasters()
  local expected = GeometryFixture.terrain()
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
  local geometry = assert(NativeGxFormat.read(NativeGxFormat.encode({ draws = draws })))
  Assert.equal(geometry.drawCount, 4, "inspection reports every prepared geometry draw in order")
  Assert.equal(geometry.draws[1].vertexCount, 5, "inspection reads repaired terrain topology")
  GeometryFixture.release(expected)

  local compiled = MaterialCompiler.compile(
    { { index = 0, name = "inspect", textureName = "indexed", paletteName = "p" } },
    TextureFixture.pack()
  )
  local _, pairBytes = next(compiled.textures)
  local pair = assert(NativeTextureBank.read(pairBytes))
  Assert.equal(pair.textureName, "indexed", "inspection reports the resolved texture selector")
  Assert.equal(pair.paletteName, "p", "inspection reports the resolved palette selector")
  Assert.notNil(pair.raster, "inspection opens the shared raster through its format owner")

  local ok, Raster = pcall(require, "libs.assets.src.RasterImageFormat")
  Assert.isTrue(ok and type(Raster) == "table", "inspection owns the canonical raster reader")
  local raster = assert(Raster.read(pairBytes:sub(16 + #pair.textureName + #(pair.paletteName or "") + 1)))
  Assert.equal(raster.width, 8, "inspection reports raster dimensions")
  Assert.equal(raster.height, 8, "inspection reports raster dimensions")
  Assert.notNil(raster.pixelHash, "inspection reports identity computed from canonical pixels")
end

local function u16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function u32(value)
  return string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  )
end

function T.generated_image_producer_stages_raw_raster_members()
  local emitter = u32(2 ^ 14)
    .. string.rep("\0", 56)
    .. u16(18)
    .. u16(15)
    .. string.rep("\0", 4)
    .. string.char(1, 31, 0, 0)
    .. u32(1)
    .. u32(0)
    .. u16(0)
    .. u16(0)
    .. u32(0)
  local texels = string.rep("\0", 1024)
  local palette = string.rep("\0", 2)
  local texture = u32(0x53505420)
    .. u32(6 + 2 * 16 + 2 * 256)
    .. u32(#texels)
    .. u32(32 + #texels)
    .. u32(#palette)
    .. string.rep("\0", 8)
    .. u32(32 + #texels + #palette)
    .. texels
    .. palette
  local member = " APS12_1" .. u16(1) .. u16(1) .. string.rep("\0", 20) .. emitter .. texture
  local path = "assets/generated/runtime-ready/particle.g4im"
  local compiled, failure = SplEmitterCompiler.compile(member, {
    texturePath = function()
      return path
    end,
  })
  Assert.notNil(compiled, "the production particle image producer compiles: " .. tostring(failure))
  local bytes = assert(compiled.files[path], "the producer stages the generated raster at its raw-image path")
  if type(bytes) == "userdata" then
    bytes = bytes:getString()
  elseif type(bytes) == "table" then
    bytes = bytes.data
  end
  Assert.equal(bytes:sub(1, 4), "G4IM", "generated image bytes are canonical raster data, not PNG")
  Assert.equal(
    compiled.particles.emitters[1].textureImage,
    path,
    "the runtime descriptor selects the raw raster member"
  )
  for outputPath in pairs(compiled.files) do
    Assert.isTrue(outputPath:sub(-4) ~= ".png", "generated image production emits no parallel PNG member")
  end
end

function T.generated_image_producer_and_readiness_share_the_raw_raster_contract()
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  local artifact = ResidentArtifactFixture.new(cache, "startup-loader", "global", "runtime-ready-generation")
  local function visual()
    return {
      render = { kind = "atlas", frameWidth = 1, frameHeight = 1, frameCount = 2 },
      pivot = { x = 0.5, y = 1 },
      directions = {
        east = {
          walk = {
            frames = { { frameIndex = 1, ticks = 1 }, { frameIndex = 2, ticks = 1 } },
            loop = true,
            durationTicks = 2,
          },
        },
      },
    }
  end
  local heroes, followers, atlases = {}, {}, {}
  local pixels = string.char(200, 180, 120, 255, 0, 0, 0, 0)
  for _, heroId in ipairs({ "ethan", "lyra" }) do
    local path = "assets/generated/startup/loader/subjects/heroes/" .. heroId .. ".g4im"
    heroes[heroId] = { atlasPath = path, visual = visual() }
    atlases[path] = { width = 2, height = 1, pixels = pixels }
  end
  for _, speciesId in ipairs(WalkingPoolFixture.followerSpeciesIds()) do
    local path = "assets/generated/startup/loader/subjects/followers/" .. speciesId .. ".g4im"
    followers[tostring(speciesId)] = { atlasPath = path, visual = visual() }
    atlases[path] = { width = 2, height = 1, pixels = pixels }
  end
  local bundle = {
    manifest = { schema = "g4-startup-walker-v2", versionId = "heartgold", heroes = heroes, followers = followers },
    atlases = atlases,
    dependencies = { versionId = "heartgold" },
    sourceHash = "source-hash",
  }
  local ok, err = pcall(StartupCacheWriter.stageLoader, artifact, bundle, "runtime-ready-generation")
  Assert.isTrue(ok, "generated loader images stage and pass strict readiness as G4IM rasters: " .. tostring(err))
  for path in pairs(atlases) do
    Assert.isTrue(path:sub(-5) == ".g4im", "loader readiness selects raw generated raster paths")
    Assert.isTrue(artifact:exists(path, "file"), "the staged raw raster is present for readiness")
    Assert.equal(
      assert(artifact:readData(path), "the staged G4IM is readable"):getString():sub(1, 4),
      "G4IM",
      "loader readiness stages canonical raster bytes"
    )
  end
end

return { tests = T }
