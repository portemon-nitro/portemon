-- Canonical generated-raster preparation: exact indexed/straight payloads,
-- source isolation, queue lifecycle and resolved native texture pairs.

local Assert = require("tests.support.Assert")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local NativeTextureBank = require("libs.assets.src.model.NativeTextureBank")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local ResidentAssetCache = require("libs.hgss.src.field.ResidentAssetCache")
local AssetPreparationQueue = require("libs.hgss.src.presentation.AssetPreparationQueue")

local T = {}

local function pixel(r, g, b, a)
  return string.char(r, g, b, a)
end
local function cycled(width, height, tuples)
  local out = {}
  for index = 0, width * height - 1 do
    out[#out + 1] = tuples[(index % #tuples) + 1]
  end
  return table.concat(out)
end
local function generated(relative)
  return "assets/generated/" .. relative
end
local function bytes(value)
  if type(value) == "string" then
    return value
  end
  if type(value) == "table" and type(value.toString) == "function" then
    return value:toString()
  end
  Assert.equal(type(value), "userdata", "bulk pixel payloads cross as love Data")
  return value:getString()
end
local function unpack(record)
  local kind = record.representation or record.kind
  if kind == "r8" then
    local palette, indices = bytes(record.paletteData), bytes(record.indexData)
    local out = {}
    for offset = 1, #indices do
      local slot = indices:byte(offset)
      out[#out + 1] = palette:sub(slot * 4 + 1, slot * 4 + 4)
    end
    return table.concat(out)
  end
  Assert.equal(kind, "rgba8", "raster representation is indexed or straight RGBA")
  return bytes(record.indexData)
end
local function assertBulk(record)
  for key, value in pairs(record) do
    Assert.isTrue(type(value) ~= "table", "no per-pixel table crosses the worker: " .. key)
  end
  Assert.isNil(record.image, "preparation creates no GPU image")
  Assert.isNil(record.imageData, "derivative preparation returns packed payloads")
end
local function newQueue(reader)
  local decoded = ResidentAssetCache.new({ idleByteLimit = 32 * 1024 * 1024, release = function() end })
  return AssetPreparationQueue.new(reader, { decoded = decoded })
end
local function demand(queue, path)
  return assert(queue:wait(queue:request("image-derivative", path, "demand"))).value.payload
end

function T.small_palettes_keep_first_seen_order_and_canonical_identity()
  local opaque, transparent, fractional = pixel(200, 10, 20, 255), pixel(10, 200, 30, 0), pixel(10, 20, 30, 128)
  local pixels = cycled(4, 3, { opaque, transparent, fractional })
  local encoded = RasterImageFormat.encode(4, 3, pixels)
  local record = assert(RasterImageFormat.read(encoded))
  Assert.equal(record.representation, "r8", "three exact words use indexed8")
  Assert.equal(record.colors, 3, "transparent RGB and fractional alpha stay distinct")
  Assert.equal(record.paletteData, opaque .. transparent .. fractional, "palette is first-seen row-major")
  Assert.equal(record.indexData, string.char(0, 1, 2, 0, 1, 2, 0, 1, 2, 0, 1, 2), "indices are deterministic")
  Assert.equal(unpack(record), pixels, "indexed expansion is exact")
  Assert.equal(record.pixelHash, love.data.hash("sha256", encoded), "identity covers canonical raster bytes")
end

function T.full_256_color_image_stays_indexed_while_257_falls_back()
  local tuples = {}
  for index = 0, 255 do
    tuples[#tuples + 1] = pixel(index, 255 - index, index % 17, index % 3 == 0 and 0 or 255)
  end
  local eligible = table.concat(tuples)
  local full = assert(RasterImageFormat.read(RasterImageFormat.encode(256, 1, eligible)))
  Assert.equal(full.representation, "r8", "256 colors fit indexed8")
  Assert.equal(full.indexData:byte(256), 255, "palette index 255 survives")
  Assert.equal(unpack(full), eligible, "full palette expands exactly")
  tuples[#tuples + 1] = pixel(1, 2, 3, 128)
  local crowded = table.concat(tuples)
  local wide = assert(RasterImageFormat.read(RasterImageFormat.encode(257, 1, crowded)))
  Assert.equal(wide.representation, "rgba8", "257 exact words use straight RGBA8")
  Assert.isNil(wide.paletteData, "fallback carries no stale palette")
  Assert.equal(unpack(wide), crowded, "fallback preserves every alpha and transparent RGB")
end

function T.oversized_image_uses_the_real_worker_without_pixel_tables()
  local tuples = {}
  for index = 0, 299 do
    tuples[#tuples + 1] = pixel(index % 256, math.floor(index / 256), 9, 255)
  end
  local pixels = cycled(48, 48, tuples)
  local view = GeneratedCacheFixture.resident("image-derivative-icon-test", {})
  local ok, err = pcall(function()
    local path = generated("icons/crowded.g4im")
    GeneratedCacheFixture.put(view, path, RasterImageFormat.encode(48, 48, pixels))
    local queue = newQueue(view.reader)
    local first = demand(queue, path)
    queue:release()
    local later = newQueue(view.reader)
    local second = demand(later, path)
    later:release()
    Assert.equal(first.kind, "rgba8", "crowded icon-sized raster stays straight")
    Assert.equal(unpack(first), pixels, "worker returns every exact pixel")
    Assert.equal(bytes(second.indexData), bytes(first.indexData), "later workers read identical canonical bytes")
    assertBulk(first)
  end)
  GeneratedCacheFixture.close(view)
  if not ok then
    error(err, 0)
  end
end

function T.edited_sources_change_identity_while_untouched_sources_stay_stable()
  local firstPixels = cycled(4, 4, { pixel(255, 0, 0, 255), pixel(0, 0, 255, 0) })
  local editedPixels = cycled(4, 4, { pixel(255, 0, 0, 255), pixel(0, 255, 0, 128), pixel(0, 0, 0, 0) })
  local view = GeneratedCacheFixture.resident("image-derivative-isolation-test", {})
  local a, b = generated("sprites/a.g4im"), generated("sprites/b.g4im")
  local ok, err = pcall(function()
    GeneratedCacheFixture.put(view, a, RasterImageFormat.encode(4, 4, firstPixels))
    GeneratedCacheFixture.put(view, b, RasterImageFormat.encode(4, 4, firstPixels))
    local queue = newQueue(view.reader)
    local aBefore, bBefore = demand(queue, a), demand(queue, b)
    queue:release()
    GeneratedCacheFixture.put(view, a, RasterImageFormat.encode(4, 4, editedPixels))
    local later = newQueue(view.reader)
    local aAfter, bAfter = demand(later, a), demand(later, b)
    later:release()
    Assert.isTrue(aAfter.pixelHash ~= aBefore.pixelHash, "edited canonical bytes change identity")
    Assert.equal(unpack(aAfter), editedPixels, "edited source reads exactly")
    Assert.equal(bAfter.pixelHash, bBefore.pixelHash, "untouched source keeps identity")
    Assert.equal(bytes(bAfter.indexData), bytes(bBefore.indexData), "untouched payload stays stable")
  end)
  GeneratedCacheFixture.close(view)
  if not ok then
    error(err, 0)
  end
end

function T.unreadable_sources_fail_loudly_and_the_queue_recovers()
  local view = GeneratedCacheFixture.resident("image-derivative-failure-test", {})
  local good, garbage = generated("sprites/good.g4im"), generated("sprites/garbage.g4im")
  local ok, err = pcall(function()
    GeneratedCacheFixture.put(view, good, RasterImageFormat.encode(2, 2, pixel(9, 9, 9, 255):rep(4)))
    GeneratedCacheFixture.put(view, garbage, "not-a-raster")
    local queue = newQueue(view.reader)
    local token = queue:request("image-derivative", garbage, "demand")
    local status, cause = queue:poll(token)
    if status == "pending" then
      local waited, waitErr = pcall(queue.wait, queue, token)
      Assert.isFalse(waited, "malformed raster fails: " .. tostring(waitErr))
    else
      Assert.equal(status, "failed", "malformed raster reports failure")
      Assert.notNil(cause, "failure carries its cause")
    end
    Assert.equal(unpack(demand(queue, good)), pixel(9, 9, 9, 255):rep(4), "valid work still succeeds after failure")
    queue:release()
  end)
  GeneratedCacheFixture.close(view)
  if not ok then
    error(err, 0)
  end
end

function T.derivative_requests_keep_queue_lifecycle_and_no_gpu_objects()
  local pixels = cycled(3, 2, { pixel(11, 22, 33, 255), pixel(44, 55, 66, 0) })
  local path = generated("sprites/lifecycle.g4im")
  local view = GeneratedCacheFixture.resident("image-derivative-lifecycle-test", {})
  local ok, err = pcall(function()
    GeneratedCacheFixture.put(view, path, RasterImageFormat.encode(3, 2, pixels))
    local queue = newQueue(view.reader)
    local background = queue:request("image-derivative", path, "prefetch")
    queue:promote(background, "demand")
    local cancelled = queue:request("image-derivative", path, "prefetch")
    queue:cancel(cancelled)
    local payload = assert(queue:wait(background)).value.payload
    Assert.equal(unpack(payload), pixels, "promoted work delivers exact pixels")
    assertBulk(payload)
    queue:release()
    queue:release()
    Assert.isFalse(pcall(queue.request, queue, "image-derivative", path, "demand"), "released queue rejects work")
  end)
  GeneratedCacheFixture.close(view)
  if not ok then
    error(err, 0)
  end
end

function T.warm_raster_preparation_persists_no_derivative()
  local pixels = cycled(4, 3, { pixel(200, 10, 20, 255), pixel(10, 200, 30, 0), pixel(5, 6, 7, 128) })
  local encoded = RasterImageFormat.encode(4, 3, pixels)
  local path = generated("sprites/warm.g4im")
  local view = GeneratedCacheFixture.resident("image-derivative-warm-raster-test", {})
  local ok, err = pcall(function()
    GeneratedCacheFixture.put(view, path, encoded)
    local firstQueue = newQueue(view.reader)
    local first = demand(firstQueue, path)
    firstQueue:release()
    local secondQueue = newQueue(view.reader)
    local second = demand(secondQueue, path)
    secondQueue:release()
    Assert.equal(unpack(first), pixels, "warm raster yields exact pixels")
    Assert.equal(second.pixelHash, first.pixelHash, "worker generations keep canonical identity")
    Assert.equal(view.reader:read(path), encoded, "preparation never rewrites the generated member")
  end)
  GeneratedCacheFixture.close(view)
  if not ok then
    error(err, 0)
  end
end

function T.native_texture_pairs_keep_their_own_resolved_raster()
  local red = pixel(31, 0, 0, 255)
  local green = pixel(0, 63, 0, 128)
  local path, otherPath = "assets/generated/textures/pair.g4tx", "assets/generated/textures/other.g4tx"
  local function pair(pixels)
    return NativeTextureBank.encode({
      textureName = "t",
      paletteName = "p",
      raster = RasterImageFormat.encode(2, 1, pixels),
    })
  end
  local firstBytes, otherBytes = pair(red .. green), pair(green .. red)
  local view = GeneratedCacheFixture.resident("image-derivative-native-pair-test", {})
  local ok, err = pcall(function()
    GeneratedCacheFixture.put(view, path, firstBytes)
    GeneratedCacheFixture.put(view, otherPath, otherBytes)
    local queue = newQueue(view.reader)
    local selector = { file = path, textureName = "t", paletteName = "p" }
    local first = assert(queue:wait(queue:request("g4tx", selector, "demand"))).value.payload
    GeneratedCacheFixture.put(view, path, otherBytes)
    local second = assert(queue:wait(queue:request("g4tx", selector, "demand"))).value.payload
    Assert.equal(unpack(first), red .. green, "first resolved pair keeps its pixels")
    Assert.equal(unpack(second), green .. red, "replacement content resolves new pixels")
    Assert.isTrue(first.pixelHash ~= second.pixelHash, "resolved pairs keep distinct canonical identity")
    local bad = queue:request("g4tx", { file = path, textureName = "t", paletteName = "missing" }, "demand")
    Assert.isFalse(pcall(queue.wait, queue, bad), "malformed selector fails")
    queue:release()
  end)
  GeneratedCacheFixture.close(view)
  if not ok then
    error(err, 0)
  end
end

return { tests = T }
