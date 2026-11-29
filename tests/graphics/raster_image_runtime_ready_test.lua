-- Generated raster production composition: direct ImageData and derivative
-- requests consume canonical bytes, the real image pool shares actual pixel
-- identity, selected mods keep ordered winners, and ordinary PNG remains an
-- explicit non-generated host path. All pixels and packages are synthetic.

local Assert = require("tests.support.Assert")
local AssetPreparationQueue = require("libs.hgss.src.presentation.AssetPreparationQueue")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local ModPackageFixture = require("tests.support.ModPackageFixture")
local ModPackages = require("app.src.ModPackages")
local PngEncoder = require("tests.support.PngEncoder")
local ResidentAssetCache = require("libs.hgss.src.field.ResidentAssetCache")
local Worker = require("libs.hgss.src.presentation.asset_preparation_worker")

local T = {}
local PATH = "assets/generated/runtime-ready/icon.g4im"
local ALIAS = "assets/generated/runtime-ready/alias.g4im"
local DIFFERENT = "assets/generated/runtime-ready/different.g4im"
local BAD = "assets/generated/runtime-ready/bad.g4im"
local SAMPLER = { wrapX = "repeat", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }
local OTHER_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }
local OPAQUE = string.char(200, 10, 20, 255)
local TRANSPARENT_RGB = string.char(10, 200, 30, 0)
local FRACTIONAL = string.char(10, 20, 30, 128)
local PIXELS = OPAQUE
  .. TRANSPARENT_RGB
  .. FRACTIONAL
  .. OPAQUE
  .. TRANSPARENT_RGB
  .. FRACTIONAL
  .. OPAQUE
  .. TRANSPARENT_RGB
local OTHER_PIXELS = string.char(201, 10, 20, 255) .. PIXELS:sub(5)

local function format()
  local ok, mod = pcall(require, "libs.assets.src.RasterImageFormat")
  Assert.isTrue(ok and type(mod) == "table", "generated raster production is missing its canonical pixel format")
  return mod --[[@as table]]
end

local function bytes(value)
  if type(value) == "string" then
    return value
  end
  Assert.equal(type(value), "userdata", "raster encoding is native bytes")
  return value:getString()
end

local function channel(values)
  local index = 0
  return {
    demand = function()
      index = index + 1
      return values[index]
    end,
  }
end

local function expand(record)
  if record.representation == "r8" then
    local palette = record.paletteData:getString()
    local indices = record.indexData:getString()
    local out = {}
    for offset = 1, #indices do
      local slot = indices:byte(offset)
      out[#out + 1] = palette:sub(slot * 4 + 1, slot * 4 + 4)
    end
    return table.concat(out)
  end
  return record.indexData:getString()
end

local function releaseReply(reply)
  if reply.ok then
    if reply.indexData then
      reply.indexData:release()
    end
    if reply.paletteData then
      reply.paletteData:release()
    end
    if reply.imageData then
      reply.imageData:release()
    end
  end
end

function T.string_raster_payloads_copy_and_realize_without_native_spans()
  local encoded = bytes(format().encode(4, 2, PIXELS))
  local raster = format().read(encoded)
  Assert.equal(type(raster.indexData), "string", "string-backed raster reads return string payloads")
  Assert.equal(type(raster.paletteData), "string", "string-backed palettes remain string payloads")
  local copied = ImageDerivative.copyRaster(raster)
  local realized = ImageDerivative.imageData(raster)
  local palette = assert(copied.paletteData)
  Assert.equal(copied.indexData:getString(), raster.indexData, "copyRaster preserves string indices")
  Assert.equal(palette:getString(), assert(raster.paletteData), "copyRaster preserves the string palette")
  Assert.equal(realized:getString(), PIXELS, "string-backed raster pixels realize unchanged")
  copied.indexData:release()
  palette:release()
  realized:release()
end

function T.direct_and_derivative_workers_skip_png_decode_and_classification(scope)
  local encoded = bytes(format().encode(4, 2, PIXELS))
  Assert.equal(encoded:sub(1, 4), "G4IM", "the generated member is a canonical raster, not PNG bytes with a new suffix")
  Assert.isTrue(PATH:sub(-5) == ".g4im", "generated raster paths use the raw raster extension")
  local source = assert(love.data.newByteData(encoded))
  local replies = {}
  local originalNewImageData = love.image.newImageData
  local originalClassifyPixels = ImageDerivative.classifyPixels
  local originalClassify = ImageDerivative.classify
  local constructions = {}
  love.image.newImageData = function(...)
    constructions[#constructions + 1] = { ... }
    return originalNewImageData(...)
  end
  ImageDerivative.classifyPixels = function()
    error("generated raster runtime attempted pixel classification", 0)
  end
  ImageDerivative.classify = function()
    error("generated raster runtime attempted image classification", 0)
  end
  local ok, err = pcall(function()
    Worker.run(
      channel({
        { op = "prepare", kind = "image", token = 1, path = PATH, data = source },
        { op = "prepare", kind = "image-derivative", token = 2, path = PATH, data = source },
        { op = "shutdown" },
      }),
      {
        push = function(_, reply)
          replies[#replies + 1] = reply
        end,
      }
    )
    Assert.equal(#replies, 2, "direct and derivative requests both complete")
    Assert.isTrue(replies[1].ok, "direct raw ImageData realization succeeds")
    Assert.equal(#constructions, 1, "only the direct image request constructs ImageData")
    Assert.equal(
      #constructions[1],
      4,
      "raw realization passes width, height, format and native pixels, never a FileData"
    )
    Assert.equal(constructions[1][1], 4, "raw realization keeps width")
    Assert.equal(constructions[1][2], 2, "raw realization keeps height")
    Assert.equal(constructions[1][3], "rgba8", "indexed sources expand through the shared straight-RGBA adapter")
    Assert.equal(replies[1].imageData:getWidth(), 4, "direct ImageData keeps width")
    Assert.equal(replies[1].imageData:getHeight(), 2, "direct ImageData keeps height")
    Assert.equal(
      replies[1].imageData:getString(),
      PIXELS,
      "direct ImageData preserves transparent RGB and fractional alpha"
    )

    Assert.isTrue(replies[2].ok, "derivative realization reads prepared pixels without classification")
    Assert.equal(replies[2].representation, "r8", "the derivative keeps the persisted indexed representation")
    Assert.equal(replies[2].colors, 3, "the derivative keeps the persisted palette count")
    Assert.equal(expand(replies[2]), PIXELS, "the derivative expands byte-for-byte")
    Assert.equal(
      replies[2].pixelHash,
      love.data.hash("sha256", encoded),
      "the derivative hashes actual canonical raster bytes"
    )
    Assert.isNil(replies[2].imageData, "the derivative creates no ImageData")
    Assert.isNil(replies[2].image, "the derivative creates no GPU image")

    local actual = scope:own(love.graphics.newImage(replies[1].imageData))
    local reference = scope:own(love.graphics.newImage(love.image.newImageData(4, 2, "rgba8", PIXELS)))
    local actualCanvas = scope:own(love.graphics.newCanvas(4, 2))
    local referenceCanvas = scope:own(love.graphics.newCanvas(4, 2))
    love.graphics.setCanvas(actualCanvas)
    love.graphics.clear(0, 0, 0, 0)
    love.graphics.draw(actual, 0, 0)
    love.graphics.setCanvas(referenceCanvas)
    love.graphics.clear(0, 0, 0, 0)
    love.graphics.draw(reference, 0, 0)
    love.graphics.setCanvas()
    Assert.equal(
      actualCanvas:newImageData():getString(),
      referenceCanvas:newImageData():getString(),
      "prepared and reference RGBA render identical pixels"
    )
  end)
  love.image.newImageData = originalNewImageData
  ImageDerivative.classifyPixels = originalClassifyPixels
  ImageDerivative.classify = originalClassify
  for _, reply in ipairs(replies) do
    releaseReply(reply)
  end
  source:release()
  if not ok then
    error(err, 0)
  end
end

function T.non_generated_png_keeps_its_explicit_host_decode_path()
  local png = PngEncoder.encode(4, 2, PIXELS)
  local source = assert(love.filesystem.newFileData(png, "static-art.png"))
  local replies = {}
  local original = love.image.newImageData
  local argc
  love.image.newImageData = function(...)
    argc = select("#", ...)
    return original(...)
  end
  local ok, err = pcall(function()
    Worker.run(
      channel({
        { op = "prepare", kind = "image", token = 3, path = "assets/static/art.png", data = source },
        { op = "shutdown" },
      }),
      {
        push = function(_, reply)
          replies[#replies + 1] = reply
        end,
      }
    )
    Assert.isTrue(replies[1].ok, "ordinary non-generated PNG still decodes")
    Assert.equal(argc, 1, "the PNG path passes FileData to the host decoder instead of masquerading as G4IM")
    Assert.equal(replies[1].imageData:getString(), PIXELS, "ordinary PNG pixels are unchanged")
  end)
  love.image.newImageData = original
  for _, reply in ipairs(replies) do
    releaseReply(reply)
  end
  source:release()
  if not ok then
    error(err, 0)
  end
end

local function fakeGraphics()
  local graphics = { created = {}, formats = { r8 = true } }
  graphics.getImageFormats = function()
    return graphics.formats
  end
  graphics.newImage = function(data)
    local image = { data = data, released = false, releaseCount = 0 }
    function image:setFilter() end
    function image:setWrap() end
    function image:release()
      self.released = true
      self.releaseCount = self.releaseCount + 1
    end
    graphics.created[#graphics.created + 1] = image
    return image
  end
  return graphics
end

local function await(pool, token)
  for _ = 1, 500 do
    local status, cause = pool:poll(token)
    if status == "ready" then
      return
    end
    Assert.isTrue(status ~= "failed", "pool preparation failed: " .. tostring(cause))
    love.timer.sleep(0.005)
  end
  error("pool preparation did not reach ready state", 0)
end

function T.pool_identity_and_mod_winners_use_actual_raster_bytes()
  local Format = format()
  local encoded = bytes(Format.encode(4, 2, PIXELS))
  local different = bytes(Format.encode(4, 2, OTHER_PIXELS))
  local versionId = "raster-ready-pool"
  local view = GeneratedCacheFixture.resident(versionId, {})
  local graphics = fakeGraphics()
  local decoded = ResidentAssetCache.new({ idleByteLimit = 8 * 1024 * 1024, release = function() end })
  local queue = AssetPreparationQueue.new(view.reader, { decoded = decoded })
  local pool =
    ImageAssetPool.new(view.reader, { graphics = graphics, queue = queue, decoded = decoded, idleByteLimit = 0 })
  local packages
  local selectedPool
  local leases = {}
  local runOk, runErr = pcall(function()
    GeneratedCacheFixture.put(view, PATH, encoded)
    GeneratedCacheFixture.put(view, ALIAS, encoded)
    GeneratedCacheFixture.put(view, DIFFERENT, different)
    local identity = { versionId = versionId, assetRevision = DerivedAssetContract.revision, scriptApi = 1 }
    ModPackageFixture.writeArchive(versionId, "low.zip", identity, {
      id = "low",
      files = { [PATH] = different },
    })
    ModPackageFixture.writeArchive(versionId, "high.zip", identity, {
      id = "high",
      files = {
        [PATH] = encoded,
        [BAD] = "G4IM"
          .. string.char(1, 0, 1, 0)
          .. string.char(1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 5, 0, 0, 0)
          .. OPAQUE
          .. string.char(1),
      },
    })
    ModPackageFixture.writeConfig(versionId, { "low.zip", "high.zip" })
    packages = ModPackages.open(versionId, identity, 1)
    local selected = view.reader:withPackages(packages)
    Assert.isTrue(
      selected:resolveAsset(PATH).sourceId ~= view.reader:resolveAsset(PATH).sourceId,
      "the ordered package winner replaces the base source"
    )
    selectedPool =
      ImageAssetPool.new(selected, { graphics = graphics, queue = queue, decoded = decoded, idleByteLimit = 0 })
    local first = selectedPool:acquire((function()
      local token = selectedPool:request(PATH, SAMPLER)
      await(selectedPool, token)
      return token
    end)())
    local alias = selectedPool:acquire((function()
      local token = selectedPool:request(ALIAS, SAMPLER)
      await(selectedPool, token)
      return token
    end)())
    local other = selectedPool:acquire((function()
      local token = selectedPool:request(DIFFERENT, SAMPLER)
      await(selectedPool, token)
      return token
    end)())
    local otherSampler = selectedPool:acquire((function()
      local token = selectedPool:request(PATH, OTHER_SAMPLER)
      await(selectedPool, token)
      return token
    end)())
    leases = { first, alias, other, otherSampler }
    Assert.equal(
      first.physicalKey,
      alias.physicalKey,
      "same canonical pixels under the selected mod and base alias share one physical identity"
    )
    Assert.equal(first.image, alias.image, "pooled identity reuses the actual image object")
    Assert.isTrue(first.physicalKey ~= other.physicalKey, "different raster bytes never falsely alias")
    Assert.isTrue(
      first.physicalKey ~= otherSampler.physicalKey,
      "sampler state still participates in physical identity"
    )
    Assert.equal(#graphics.created, 6, "three indexed physical pairs create one source and one palette each")

    local bad = selectedPool:request(BAD, SAMPLER)
    local status, cause = selectedPool:poll(bad)
    while status == "pending" do
      love.timer.sleep(0.005)
      status, cause = selectedPool:poll(bad)
    end
    Assert.equal(status, "failed", "malformed mod raster data fails instead of aliasing a valid pooled image")
    Assert.notNil(cause, "malformed mod raster failure carries its cause")
    for _, lease in ipairs(leases) do
      selectedPool:release(lease)
    end
    leases = {}
    selectedPool:prune()
    selectedPool:dispose()
    selectedPool = nil
  end)
  for _, lease in ipairs(leases) do
    pcall((selectedPool or pool).release, selectedPool or pool, lease)
  end
  local selectedDisposeOk, selectedDisposeErr = pcall(function()
    if selectedPool then
      selectedPool:dispose()
    end
  end)
  local disposeOk, disposeErr = pcall(pool.dispose, pool)
  local queueOk, queueErr = pcall(queue.release, queue)
  decoded:trim()
  local closeOk, closeErr = pcall(function()
    if packages then
      packages:close()
    end
    ModPackageFixture.cleanup(versionId)
    GeneratedCacheFixture.close(view)
  end)
  if not runOk then
    error(runErr, 0)
  end
  Assert.isTrue(selectedDisposeOk, "selected pool cleanup succeeds: " .. tostring(selectedDisposeErr))
  Assert.isTrue(disposeOk, "base pool cleanup succeeds: " .. tostring(disposeErr))
  Assert.isTrue(queueOk, "queue cleanup succeeds: " .. tostring(queueErr))
  Assert.isTrue(closeOk, "mod and resident fixture cleanup succeeds: " .. tostring(closeErr))
end

return GraphicsSmoke.suite(T)
