-- MaterialCompiler: textured materials get a content hash + finalized asset,
-- untextured materials get none, identical texture references deduplicate, and a
-- name the bound pack does not define yields an untextured material plus a
-- reported unresolved binding -- what the DS draws, since no HGSS material stores
-- a texture format or address of its own for a failed bind to fall back on.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local MaterialCompiler = require("romdump.src.digest.model.MaterialCompiler")
local NativeTextureBank = require("libs.assets.src.model.NativeTextureBank")
local Nsbtx = require("libs.nds.src.nitro.g3d.Nsbtx")
local TexFixture = require("tests.support.Tex0Fixture")
local TextureDecoder = require("libs.nds.src.gx.TextureDecoder")

local T = {}

-- The one compiled bank in a texture accumulator, found by its own magic so
-- the accumulator's internal key spelling stays the producer's.
---@param textures table
---@return string key
---@return string bytes
local function compiledBank(textures)
  local key, value = next(textures)
  Assert.notNil(key, "a bound material produces one texture pair")
  Assert.equal(type(value), "string", "the pair travels as bytes")
  Assert.equal(value:sub(1, 4), "G4TX", "the compiled bank carries the native texture magic")
  return key, value
end

-- One 8x8 palette16 texture "t" (all texels index 1) + palette "p".
local function buildPack()
  return TexFixture.pack({ textures = { "t" }, palettes = { "p" } })
end

local function countKeys(t)
  local n = 0
  for _ in pairs(t) do
    n = n + 1
  end
  return n
end

function T.textured_untextured_and_dedup()
  local out = MaterialCompiler.compile({
    { index = 0, name = "m0", textureName = "t", paletteName = "p" },
    { index = 1, name = "m1" }, -- untextured
    { index = 2, name = "m2", textureName = "t", paletteName = "p" }, -- same texture -> dedup
  }, buildPack())

  Assert.equal(#out.materials, 3)
  Assert.equal(type(out.materials[1].texture), "table", "a bound material names its texture bank selector")
  Assert.isNil(out.materials[2].texture)
  Assert.equal(out.materials[1].texture.file, out.materials[3].texture.file)
  Assert.equal(out.materials[1].texture.textureName, "t")
  Assert.equal(out.materials[1].texture.paletteName, "p")
  Assert.equal(countKeys(out.textures), 1) -- deduplicated

  local _, bytes = compiledBank(out.textures)
  local bank = assert(NativeTextureBank.read(bytes))
  Assert.equal(bank.textureName, "t", "the pair keeps the selected texture")
  Assert.equal(bank.paletteName, "p", "the pair keeps the selected palette")
  Assert.notNil(bank.raster, "the pair carries prepared raster pixels")
  Assert.isTrue(out.materials[1].alphaUsage.hasOpaque)
  Assert.isFalse(out.materials[1].alphaUsage.hasZero)
  Assert.isFalse(out.materials[1].alphaUsage.hasPartial)
  Assert.equal(out.materials[1].textureFormat, 3)
  Assert.isNil(out.materials[1].alphaMode)
  Assert.isNil(out.materials[1].cullMode)
end

function T.resolved_materials_report_nothing_unresolved()
  local out = MaterialCompiler.compile({ { index = 0, name = "m", textureName = "t", paletteName = "p" } }, buildPack())
  Assert.deepEqual(out.unresolved, {})
end

function T.missing_texture_compiles_untextured_and_is_reported()
  local out = MaterialCompiler.compile(
    { { index = 0, name = "m", textureName = "nope", paletteName = "p" } },
    buildPack(),
    { context = { textureArchive = "map_textures", textureMemberId = 42 } }
  )

  Assert.isNil(out.materials[1].texture)
  Assert.equal(#out.unresolved, 1)
  Assert.equal(out.unresolved[1].material, "m")
  Assert.equal(out.unresolved[1].kind, "texture")
  Assert.equal(out.unresolved[1].name, "nope")
  Assert.equal(out.unresolved[1].source, "map_textures member 42")
  Assert.equal(countKeys(out.textures), 0, "an unresolved bind stages no bank")
end

function T.missing_palette_compiles_untextured_and_is_reported()
  -- Paletted format with no palette name: the texture exists but cannot be
  -- decoded, so the DS has nothing bound either.
  local out = MaterialCompiler.compile({ { index = 0, name = "m", textureName = "t" } }, buildPack())

  Assert.isNil(out.materials[1].texture)
  Assert.equal(#out.unresolved, 1)
  Assert.equal(out.unresolved[1].kind, "palette")
end

function T.an_unresolved_material_keeps_its_wrap_and_flip()
  -- Wrap/flip come from the material's own register, which a failed bind leaves
  -- untouched; only the texture reference is lost.
  local out = MaterialCompiler.compile(
    { { index = 0, name = "m", textureName = "nope", repeatX = true, flipY = true } },
    buildPack()
  )
  Assert.equal(out.materials[1].wrap.x, "repeat")
  Assert.isTrue(out.materials[1].flip.y)
end

function T.one_pair_encodes_one_shared_resolved_texture()
  -- The same selected pair resolves to one immutable member whatever material
  -- asked for it; the envelope names the selected texture and palette.
  local pack = buildPack()
  local first = MaterialCompiler.compile({ { index = 0, name = "a", textureName = "t", paletteName = "p" } }, pack)
  local second = MaterialCompiler.compile({ { index = 0, name = "b", textureName = "t", paletteName = "p" } }, pack)
  local firstKey = compiledBank(first.textures)
  local secondKey = compiledBank(second.textures)
  Assert.equal(secondKey, firstKey, "the same source pack keeps one bank identity")

  local bank = assert(NativeTextureBank.read(first.textures[firstKey]))
  Assert.equal(bank.textureName, "t", "the pair resolves the bound texture name")
  Assert.equal(bank.paletteName, "p", "the pair resolves the bound palette name")
  Assert.notNil(bank.raster, "the pair carries prepared pixels")
end

function T.bank_identity_is_the_pack_content_not_the_material_binding()
  local function keyFor(pack)
    local out = MaterialCompiler.compile({ { index = 0, name = "a", textureName = "t", paletteName = "p" } }, pack)
    return compiledBank(out.textures)
  end

  local firstKey = keyFor(buildPack())
  local otherKey = keyFor(
    TexFixture.pack({ textures = { { name = "t", texel = string.rep(string.char(0x22), 32) } }, palettes = { "p" } })
  )
  Assert.isTrue(otherKey ~= firstKey, "different texel content is a different bank")
end

function T.texture_dimensions_are_rejected_before_rgba_allocation()
  local pack = buildPack()
  pack.textures[1].width = -1
  local ok, result = pcall(function()
    MaterialCompiler.compile({ { index = 0, name = "m", textureName = "t", paletteName = "p" } }, pack)
  end)
  Assert.isFalse(ok)
  Assert.isTrue(Errors.is(result), "invalid dimensions remain structured")
  ---@cast result Errors.Error
  Assert.equal(result.code, "NATIVE_TEX_BAD_FIELD")
end

function T.derived_pair_uses_the_shared_decoder_scratch()
  local pack = buildPack()
  local scratch = TextureDecoder.newScratch()
  local originalNewScratch = TextureDecoder.newScratch
  TextureDecoder.newScratch = function()
    error("a derived pair with shared scratch must not allocate another decoder scratch", 0)
  end
  local ok, selector = pcall(
    MaterialCompiler.derivedTextureBank,
    pack.textureByName.t,
    string.rep(string.char(0x11), 32),
    nil,
    "p",
    string.rep(string.char(0x1F, 0), 16),
    {},
    { scratch = scratch }
  )
  TextureDecoder.newScratch = originalNewScratch
  Assert.isTrue(ok, tostring(selector))
  Assert.equal(selector.textureName, "t", "the derived pair keeps its selected texture")
  Assert.equal(selector.paletteName, "p", "the derived pair keeps its selected palette")
end

-- One source texture pack persists as one named texture bank: a material
-- selects a texture name and a palette name independently, so the same
-- texels bound to two palettes stay two visible results of one compact bank
-- instead of two expanded images.
local function nativeTextureBank()
  local ok, mod = pcall(require, "libs.assets.src.model.NativeTextureBank")
  Assert.isTrue(
    ok and type(mod) == "table",
    "the native texture bank format is missing: a 3D material cannot bind compact named texels and palettes"
  )
  Assert.equal(type(mod.read), "function", "the native texture bank format must expose read(bytes)")
  return mod --[[@as table]]
end

---@param value unknown
---@return string
local function bankBytes(value)
  if type(value) == "string" then
    return value
  end
  if type(value) == "table" and value.data ~= nil then
    return bankBytes(value.data)
  end
  Assert.equal(type(value), "userdata", "a texture bank travels as bytes")
  ---@cast value love.Data
  return value:getString()
end

local function twoPalettePack()
  return TexFixture.pack({
    textures = { { name = "t", texel = string.rep(string.char(0x11), 32) }, { name = "d", format = 7 } },
    palettes = {
      { name = "p1", palette = string.rep(string.char(0x1F, 0x00), 16) },
      { name = "p2", palette = string.rep(string.char(0xE0, 0x03), 16) },
    },
  })
end

function T.one_named_texture_pair_serves_every_palette_pairing()
  local out = MaterialCompiler.compile({
    { index = 0, name = "day", textureName = "t", paletteName = "p1" },
    { index = 1, name = "dusk", textureName = "t", paletteName = "p2" },
    { index = 2, name = "plain", textureName = "d" },
  }, twoPalettePack())
  Assert.equal(#out.unresolved, 0, "both palette pairings bind against the source pack")

  local banks = {}
  for key, asset in pairs(out.textures) do
    local bytes = bankBytes(asset)
    Assert.isNil(
      bytes:sub(1, 4) == "\137PNG" and "expanded image" or nil,
      "a 3D texture pack persists one named bank rather than a PNG per material pairing: " .. tostring(key)
    )
    if bytes:sub(1, 4) == "G4TX" then
      banks[#banks + 1] = bytes
    end
  end
  Assert.equal(#banks, 3, "each effective texture/palette pair compiles once")

  local day = assert(out.materials[1].texture, "a bound material keeps its texture binding")
  local dusk = assert(out.materials[2].texture, "a bound material keeps its texture binding")
  local plain = assert(out.materials[3].texture, "a bound material keeps its texture binding")
  for label, selector in pairs({ day = day, dusk = dusk, plain = plain }) do
    Assert.equal(type(selector), "table", "a material binds its texture by bank selector (" .. label .. ")")
    Assert.isTrue(
      tostring(selector.file):sub(-5) == ".g4tx",
      "a material selector names the native texture bank (" .. label .. ")"
    )
  end
  Assert.isTrue(day.file ~= dusk.file, "different effective palettes are distinct prepared pairs")
  Assert.equal(day.textureName, "t", "the selector keeps the source texture name")
  Assert.equal(day.paletteName, "p1", "the selector keeps the source palette name")
  Assert.equal(dusk.paletteName, "p2", "the same texels resolve through a different named palette")
  Assert.isNil(plain.paletteName, "a direct-colour texture selects no palette")

  local Bank = nativeTextureBank()
  for _, selector in ipairs({ day, dusk, plain }) do
    local key = assert(selector.file:match("([^/]+)%.g4tx$"))
    local bank = assert(Bank.read(out.textures[key]))
    Assert.equal(bank.textureName, selector.textureName, "each pair keeps its selected texture")
    Assert.equal(bank.paletteName, selector.paletteName, "each pair keeps its selected palette")
    Assert.notNil(bank.raster, "each pair carries prepared pixels")
  end
  local indexed = assert(out.materials[1], "the indexed material record survives")
  Assert.equal(indexed.textureFormat, 3, "the material keeps its resolved DS texture format")
  Assert.equal(indexed.texWidth, 8, "the material keeps the texture extent used to normalize UVs")
  Assert.equal(indexed.texHeight, 8, "the material keeps the texture extent used to normalize UVs")
  Assert.equal(indexed.wrap.x, "clamp", "the material keeps its sampler wrap state")
  Assert.equal(indexed.flip.x, false, "the material keeps its sampler flip state")
end

-- Memo identity is the complete effective decoder input. Names and raw
-- texel/palette bytes alone cannot distinguish transparency, dimensions or
-- format, and a hit must emit the selected raster into the active accumulator.
function T.derived_pair_memo_distinguishes_every_effective_decode_input()
  local pack = buildPack()
  local base = pack.textureByName.t
  local palette = pack.paletteByName.p
  local decoder = Nsbtx.decoderOpts(pack, base, palette)
  local pairMemo, firstTextures, secondTextures = {}, {}, {}
  local opaque = {}
  for key, value in pairs(base) do
    opaque[key] = value
  end
  opaque.color0Transparent = false
  local transparent = {}
  for key, value in pairs(opaque) do
    transparent[key] = value
  end
  transparent.color0Transparent = true
  local texels = string.rep("\0", 32)
  local first = MaterialCompiler.derivedTextureBank(
    opaque,
    texels,
    nil,
    palette.name,
    decoder.palette,
    firstTextures,
    { pairs = pairMemo }
  )
  local second = MaterialCompiler.derivedTextureBank(
    transparent,
    texels,
    nil,
    palette.name,
    decoder.palette,
    secondTextures,
    { pairs = pairMemo }
  )
  Assert.isTrue(first.file ~= second.file, "color-zero transparency changes the prepared raster identity")
  local function alpha0(textures, selector)
    local key = assert(selector.file:match("([^/]+)%.g4tx$"))
    local bank = assert(NativeTextureBank.read(assert(textures[key], "a memo hit emits its member")))
    local raster = assert(bank.raster)
    Assert.equal(raster.representation, "r8")
    return raster.paletteData:byte(4)
  end
  Assert.equal(alpha0(firstTextures, first), 255, "opaque index zero keeps its palette alpha")
  Assert.equal(alpha0(secondTextures, second), 0, "transparent index zero decodes to transparent pixels")

  local repeatedTextures = {}
  local repeated = MaterialCompiler.derivedTextureBank(
    opaque,
    texels,
    nil,
    palette.name,
    decoder.palette,
    repeatedTextures,
    { pairs = pairMemo }
  )
  Assert.equal(repeated.file, first.file, "an identical effective frame reuses its selector")
  local repeatedKey = assert(first.file:match("([^/]+)%.g4tx$"))
  Assert.equal(
    repeatedTextures[repeatedKey],
    firstTextures[repeatedKey],
    "the hit re-emits the same encoded member into an independent output scope"
  )
  local repeatedBank = assert(NativeTextureBank.read(assert(repeatedTextures[repeatedKey])))
  local repeatedRaster = assert(repeatedBank.raster)
  Assert.equal(repeatedRaster.representation, "r8")
  Assert.equal(repeatedRaster.paletteData:byte(4), 255, "the re-emitted member keeps decoded pixels")

  local resized = {}
  for key, value in pairs(opaque) do
    resized[key] = value
  end
  resized.width, resized.height = 4, 16
  local resizedTextures = {}
  local resizedSelector = MaterialCompiler.derivedTextureBank(
    resized,
    texels,
    nil,
    palette.name,
    decoder.palette,
    resizedTextures,
    { pairs = pairMemo }
  )
  Assert.isTrue(resizedSelector.file ~= first.file, "equal byte length with different dimensions is a different decode")

  local formatA = {}
  for key, value in pairs(opaque) do
    formatA[key] = value
  end
  formatA.formatRaw, formatA.width, formatA.height = 1, 8, 8
  local formatB = {}
  for key, value in pairs(formatA) do
    formatB[key] = value
  end
  formatB.formatRaw = 4
  local formatTexels = string.rep(string.char(0x11), 64)
  local formatPalette = string.rep(string.char(0x1F, 0), 256)
  local formatATextures = {}
  local formatASelector = MaterialCompiler.derivedTextureBank(
    formatA,
    formatTexels,
    nil,
    palette.name,
    formatPalette,
    formatATextures,
    { pairs = pairMemo }
  )
  local formatBTextures = {}
  local formatBSelector = MaterialCompiler.derivedTextureBank(
    formatB,
    formatTexels,
    nil,
    palette.name,
    formatPalette,
    formatBTextures,
    { pairs = pairMemo }
  )
  Assert.isTrue(
    formatBSelector.file ~= formatASelector.file,
    "the same dimensions and byte length with a different format is a different decode"
  )
end

-- Base materials and pattern variants share one real accumulator and memo.
-- Each distinct effective pair decodes once, every selector is backed by bytes
-- in each output scope, and reusing the memo never relies on stringified table
-- identities.
function T.compile_scope_reuses_pairs_without_losing_emitted_members()
  local pack = twoPalettePack()
  local textures, independent, pairs = {}, {}, {}
  local scratch = TextureDecoder.newScratch()
  local decodeInto = TextureDecoder.decodeInto
  local decodes = 0
  TextureDecoder.decodeInto = function(...)
    decodes = decodes + 1
    return decodeInto(...)
  end
  local ok, failure = xpcall(function()
    local base = MaterialCompiler.compile({
      { index = 0, name = "base", textureName = "t", paletteName = "p1" },
    }, pack, { textures = textures, pairs = pairs, scratch = scratch })
    Assert.equal(countKeys(textures), 1, "base compilation writes into the caller's accumulator")
    local baseKey = assert(base.materials[1].texture.file:match("([^/]+)%.g4tx$"))
    Assert.isTrue(textures[baseKey] ~= nil, "the base selector has emitted bytes")

    local variant = MaterialCompiler.resolveTexture(
      { name = "same", textureName = "t", paletteName = "p1" },
      pack,
      textures,
      nil,
      { pairs = pairs, scratch = scratch }
    )
    Assert.equal(variant.texture.file, base.materials[1].texture.file, "the variant joins the base pair")
    Assert.equal(decodes, 1, "an overlapping variant does not decode the base pair again")

    MaterialCompiler.resolveTexture(
      { name = "other-palette", textureName = "t", paletteName = "p2" },
      pack,
      textures,
      nil,
      { pairs = pairs, scratch = scratch }
    )
    Assert.equal(decodes, 2, "a distinct effective pair decodes once")
    Assert.equal(countKeys(textures), 2, "both referenced pairs are emitted")

    local direct = MaterialCompiler.resolveTexture(
      { name = "direct", textureName = "d" },
      pack,
      textures,
      nil,
      { pairs = pairs, scratch = scratch }
    )
    Assert.equal(direct.texture.textureName, "d", "a differently named pair resolves independently")
    Assert.equal(decodes, 3, "the differently named effective pair decodes once")
    Assert.equal(countKeys(textures), 3, "every referenced selector has emitted bytes")

    MaterialCompiler.compile({
      { index = 0, name = "independent", textureName = "t", paletteName = "p1" },
    }, pack, { textures = independent, pairs = pairs, scratch = scratch })
    Assert.equal(decodes, 3, "an independent output scope reuses decoded pair bytes")
    Assert.equal(countKeys(independent), 1, "the independent selector is backed by its own emitted member")
    Assert.equal(independent[baseKey], textures[baseKey], "the emitted member is the same immutable content")
  end, debug.traceback)
  TextureDecoder.decodeInto = decodeInto
  if not ok then
    error(failure, 0)
  end
end

return { tests = T }
