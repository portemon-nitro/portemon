-- Native model textures are compiled as one resolved texture/palette pair, not
-- as a source bank expanded again on demand. Exact RGBA and alpha fixtures were
-- captured from the source decoder before the format cutover.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.RuntimeReadyTextureFixture")
local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local MaterialCompiler = require("romdump.src.digest.model.MaterialCompiler")
local NativeTextureBank = require("libs.assets.src.model.NativeTextureBank")
local TextureDecoder = require("libs.nds.src.gx.TextureDecoder")
local Worker = require("libs.hgss.src.presentation.asset_preparation_worker")

local T = {}

local function bytes(value)
  if type(value) == "string" then
    return value
  end
  if type(value) == "table" and type(value.toString) == "function" then
    return value:toString()
  end
  Assert.equal(type(value), "userdata", "texture payloads cross as native bytes")
  return value:getString()
end

local function unpack(record)
  if record.representation == "r8" then
    local palette = bytes(record.paletteData)
    local indices = bytes(record.indexData)
    local out = {}
    for offset = 1, #indices do
      local slot = indices:byte(offset)
      out[#out + 1] = palette:sub(slot * 4 + 1, slot * 4 + 4)
    end
    return table.concat(out)
  end
  Assert.equal(record.representation, "rgba8", "prepared textures are indexed or straight RGBA")
  return bytes(record.indexData)
end

local function pairBank()
  Assert.equal(NativeTextureBank.HEADER_SIZE, 16, "a resolved pair has a fixed sixteen-byte envelope")
  return NativeTextureBank
end

local function compilePairs()
  local pack = Fixture.pack()
  local out = MaterialCompiler.compile({
    { index = 0, name = "indexed", textureName = "indexed", paletteName = "p", repeatX = true, flipY = true },
    { index = 1, name = "alternate", textureName = "indexed", paletteName = "alternate" },
    { index = 2, name = "direct", textureName = "direct" },
    { index = 3, name = "compressed", textureName = "compressed", paletteName = "p" },
    { index = 4, name = "indexed-repeat", textureName = "indexed", paletteName = "p" },
  }, pack)
  Assert.deepEqual(out.unresolved, {}, "every representative source pair resolves exactly")
  Assert.equal(
    out.materials[1].texture.file,
    out.materials[5].texture.file,
    "an identical selected pair reuses one member"
  )
  Assert.isTrue(
    out.materials[1].texture.file ~= out.materials[2].texture.file,
    "alternate palettes are distinct effective pairs"
  )
  Assert.isTrue(
    out.materials[1].texture.file ~= out.materials[3].texture.file,
    "direct color is its own effective pair"
  )
  Assert.isTrue(
    out.materials[1].texture.file ~= out.materials[4].texture.file,
    "compressed 4x4 source is its own effective pair"
  )
  Assert.equal(out.materials[1].wrap.x, "repeat", "pair compilation preserves sampler wrap")
  Assert.isTrue(out.materials[1].flip.y, "pair compilation preserves sampler flip")

  local replacement = {}
  local selector = MaterialCompiler.derivedTextureBank(
    pack.textureByName.indexed,
    string.rep(string.char(0x22), 32),
    nil,
    "alternate",
    require("tests.support.TextureFixtures").palette({
      require("tests.support.TextureFixtures").BLUE,
      require("tests.support.TextureFixtures").GREEN,
      require("tests.support.TextureFixtures").RED,
      require("tests.support.TextureFixtures").BLACK,
    }),
    replacement
  )
  Assert.equal(selector.textureName, "indexed", "the replacement frame keeps the source texture selector")
  Assert.equal(selector.paletteName, "alternate", "the replacement frame keeps its effective palette selector")
  local count = 0
  for _ in pairs(out.textures) do
    count = count + 1
  end
  for key, value in pairs(replacement) do
    out.textures[key] = value
  end
  count = count + 1
  Assert.equal(count, 5, "only five referenced effective pairs are emitted, never the full texture/palette product")
  return out, out.textures, selector, replacement
end

local function assertRaster(raster, expected, raw, colors)
  Assert.equal(raster.width, 8, "the resolved raster keeps source width")
  Assert.equal(raster.height, 8, "the resolved raster keeps source height")
  Assert.equal(raster.pixelHash, love.data.hash("sha256", raw), "pixel identity hashes actual canonical raster bytes")
  Assert.equal(
    unpack({
      representation = raster.representation,
      colors = raster.colors,
      indexData = raster.indexData,
      paletteData = raster.paletteData,
    }),
    expected,
    "the resolved raster expands to the captured source RGBA bytes"
  )
  if raster.representation == "r8" then
    Assert.equal(raster.colors, colors, "the representative raster keeps its exact first-seen palette size")
    local indices = bytes(raster.indexData)
    Assert.equal(#indices, 64, "indexed rasters keep one byte per pixel")
    for offset = 1, #indices do
      Assert.isTrue(indices:byte(offset) < raster.colors, "every persisted palette index is in range")
    end
  else
    Assert.equal(#bytes(raster.indexData), 8 * 8 * 4, "straight rasters keep exact RGBA storage")
  end
end

function T.compiler_emits_only_exact_resolved_pairs_with_source_alpha_facts()
  local Bank = pairBank()
  local out, textures, replacementSelector, replacement = compilePairs()
  local cases = {
    { material = out.materials[1], fixture = "i" },
    { material = out.materials[2], fixture = "a" },
    { material = out.materials[3], fixture = "d" },
    { material = out.materials[4], fixture = "c" },
  }
  for _, case in ipairs(cases) do
    local selector = assert(case.material.texture, "a compiled material keeps its pair selector")
    local encoded =
      assert(textures[selector.file:match("([^/]+)%.g4tx$")], "the selector resolves its compiled pair member")
    local expected, alpha = Fixture.expected(case.fixture)
    Assert.deepEqual(case.material.alphaUsage, alpha, case.fixture .. " preserves source-derived alpha usage")
    Assert.equal(case.material.texWidth, 8, case.fixture .. " keeps UV normalization width")
    Assert.equal(case.material.texHeight, 8, case.fixture .. " keeps UV normalization height")
    local bank = assert(Bank.read(encoded))
    Assert.equal(bank.textureName, selector.textureName, case.fixture .. " persists the selected texture name")
    Assert.equal(bank.paletteName, selector.paletteName, case.fixture .. " persists the selected palette name")
    Assert.notNil(bank.raster, case.fixture .. " carries one prepared raster")
    local reader = require("libs.codec.src.BinaryReader").new(encoded, "resolved texture pair")
    local rasterAt = 16 + reader:u16le(8) + reader:u16le(10)
    local raw = encoded:sub(rasterAt + 1, rasterAt + reader:u32le(12))
    assertRaster(bank.raster, expected, raw, case.fixture == "d" and 2 or 4)
  end

  local replacementKey = assert(replacementSelector.file:match("([^/]+)%.g4tx$"))
  local replacementBytes = assert(replacement[replacementKey])
  local replacement = assert(Bank.read(replacementBytes))
  local expected = Fixture.expected("replacement")
  Assert.equal(replacement.textureName, "indexed", "the animated replacement keeps its texture identity")
  Assert.equal(replacement.paletteName, "alternate", "the animated replacement keeps its palette identity")
  local reader = require("libs.codec.src.BinaryReader").new(replacementBytes, "replacement texture pair")
  local rasterAt = 16 + reader:u16le(8) + reader:u16le(10)
  assertRaster(replacement.raster, expected, replacementBytes:sub(rasterAt + 1, rasterAt + reader:u32le(12)), 1)
end

function T.resolved_pair_wraps_fractional_alpha_without_inventing_a_palette()
  local Bank = pairBank()
  local ok, Raster = pcall(require, "libs.assets.src.RasterImageFormat")
  Assert.isTrue(ok and type(Raster) == "table", "resolved texture pairs share the canonical raster owner")
  local transparent = string.char(19, 87, 203, 0)
  local fractional = string.char(4, 5, 6, 128)
  local opaque = string.char(240, 30, 11, 255)
  local pixels = transparent .. fractional .. opaque .. transparent
  local rasterBytes = bytes(Raster.encode(2, 2, pixels))
  local encoded = bytes(Bank.encode({ textureName = "fractional", raster = rasterBytes }))
  local bank = assert(Bank.read(encoded))
  Assert.equal(bank.textureName, "fractional", "the envelope keeps the selected synthetic texture name")
  Assert.isNil(bank.paletteName, "a direct prepared raster invents no source palette")
  Assert.equal(bank.raster.width, 2, "the wrapped raster keeps width")
  Assert.equal(bank.raster.height, 2, "the wrapped raster keeps height")
  Assert.equal(unpack(bank.raster), pixels, "the pair preserves nonzero transparent RGB and fractional alpha exactly")
  Assert.equal(bank.raster.colors, 3, "the shared classifier keeps exact alpha variants distinct")
  Assert.equal(
    bank.raster.pixelHash,
    love.data.hash("sha256", rasterBytes),
    "pair identity hashes the actual wrapped raster bytes"
  )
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

function T.worker_and_synchronous_reader_use_prepared_pixels_without_source_decode()
  local Bank = pairBank()
  local out, textures = compilePairs()
  local decode = TextureDecoder.decode
  local decodeInto = TextureDecoder.decodeInto
  local classifyPixels = ImageDerivative.classifyPixels
  TextureDecoder.decode = function()
    error("runtime attempted source texture decoding", 0)
  end
  TextureDecoder.decodeInto = function()
    error("runtime attempted source texture decoding", 0)
  end
  ImageDerivative.classifyPixels = function()
    error("runtime attempted generated-image pixel classification", 0)
  end

  local requests, replies = {}, {}
  local cases = {
    { material = out.materials[1], fixture = "i" },
    { material = out.materials[2], fixture = "a" },
    { material = out.materials[3], fixture = "d" },
    { material = out.materials[4], fixture = "c" },
  }
  for index, case in ipairs(cases) do
    local selector = assert(case.material.texture)
    local key = assert(selector.file:match("([^/]+)%.g4tx$"))
    requests[#requests + 1] = {
      op = "prepare",
      kind = "g4tx",
      token = index,
      path = selector.file,
      data = assert(love.data.newByteData(textures[key])),
      selector = selector,
    }
  end
  requests[#requests + 1] = { op = "shutdown" }
  local selector = assert(out.materials[1].texture)
  local sourceKey = assert(selector.file:match("([^/]+)%.g4tx$"))
  local source = assert(love.data.newByteData(textures[sourceKey]))

  local ok, err = pcall(function()
    Worker.run(channel(requests), {
      push = function(_, reply)
        replies[#replies + 1] = reply
      end,
    })
    Assert.equal(#replies, #cases, "the worker answers every selected pair")
    for index, case in ipairs(cases) do
      local reply = replies[index]
      Assert.isTrue(reply.ok, "prepared pair " .. case.fixture .. " succeeds without a source decoder")
      Assert.equal(reply.kind, "image-derivative", "the worker keeps the existing prepared-image reply contract")
      Assert.equal(reply.path, case.material.texture.file, "the reply keeps the selected logical path")
      Assert.equal(unpack(reply), Fixture.expected(case.fixture), "the worker returns the captured exact pixels")
      Assert.equal(reply.width, 8, "the worker keeps texture width")
      Assert.equal(reply.height, 8, "the worker keeps texture height")
      local key = assert(case.material.texture.file:match("([^/]+)%.g4tx$"))
      local reader = require("libs.codec.src.BinaryReader").new(textures[key], "prepared texture pair")
      local rasterAt = 16 + reader:u16le(8) + reader:u16le(10)
      Assert.equal(
        reply.pixelHash,
        love.data.hash("sha256", textures[key]:sub(rasterAt + 1, rasterAt + reader:u32le(12))),
        "the worker hashes actual canonical raster bytes"
      )
      Assert.isNil(reply.image, "the worker creates no GPU image")
      Assert.isNil(reply.imageData, "the worker returns packed native payloads")
      for key, value in pairs(reply) do
        Assert.isTrue(
          type(value) ~= "table" or key == "selector",
          "no per-pixel table crosses the worker reply: " .. key
        )
      end
    end

    local key = sourceKey
    local bank = assert(Bank.view(source))
    Assert.equal(bank.textureName, "indexed", "the synchronous reader verifies the selected texture name")
    Assert.equal(bank.paletteName, "p", "the synchronous reader verifies the selected palette name")
    local reader = require("libs.codec.src.BinaryReader").new(textures[key], "resolved texture pair")
    local rasterAt = 16 + reader:u16le(8) + reader:u16le(10)
    assertRaster(bank.raster, Fixture.expected("i"), textures[key]:sub(rasterAt + 1, rasterAt + reader:u32le(12)), 4)

    local badReplies = {}
    Worker.run(
      channel({
        {
          op = "prepare",
          kind = "g4tx",
          token = 99,
          path = selector.file,
          data = source,
          selector = { file = selector.file, textureName = "indexed", paletteName = "missing" },
        },
        { op = "shutdown" },
      }),
      {
        push = function(_, reply)
          badReplies[#badReplies + 1] = reply
        end,
      }
    )
    Assert.isFalse(badReplies[1].ok, "a malformed pair selector fails instead of substituting another palette")
    Assert.isTrue(
      tostring(badReplies[1].error):find(selector.file, 1, true) ~= nil,
      "the selector failure names its logical member"
    )
  end)
  TextureDecoder.decode = decode
  TextureDecoder.decodeInto = decodeInto
  ImageDerivative.classifyPixels = classifyPixels
  for _, reply in ipairs(replies) do
    if reply.ok then
      reply.indexData:release()
      if reply.paletteData then
        reply.paletteData:release()
      end
    end
  end
  for _, request in ipairs(requests) do
    if request.data then
      request.data:release()
    end
  end
  source:release()
  if not ok then
    error(err, 0)
  end
end

return { tests = T }
