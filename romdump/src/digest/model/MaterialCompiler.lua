-- Compiles model materials and resolves each actually referenced native
-- texture/palette pair once into a G4TX v2 envelope containing canonical G4IM
-- pixels. Nintendo texel decoding and material alpha classification happen on
-- the producer from the same exact RGBA buffer; runtime receives prepared
-- pixels and never repeats source interpretation.

local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.digest.Hashing")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local NativeTextureBank = require("libs.assets.src.model.NativeTextureBank")
local Nsbtx = require("libs.nds.src.nitro.g3d.Nsbtx")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local TextureDecoder = require("libs.nds.src.gx.TextureDecoder")

local MaterialCompiler = {}
local DECODER_VERSION = "texdec-v4"
local NO_PALETTE = "no-palette"

---@class MaterialCompiler.AlphaUsage
---@field hasZero boolean
---@field hasPartial boolean
---@field hasOpaque boolean

---@class MaterialCompiler.DecoderOptions
---@field format integer
---@field width integer
---@field height integer
---@field color0Transparent boolean
---@field texel string
---@field palette string
---@field indexData string?

---@class MaterialCompiler.DecoderPack
---@field bytes string
---@field offsets { plttDataEnd: integer? }

---@class MaterialCompiler.TexturePack : MaterialCompiler.DecoderPack
---@field textureByName table<string, MaterialCompiler.Texture>
---@field paletteByName table<string, MaterialCompiler.Palette>

---@class MaterialCompiler.Texture
---@field name string
---@field formatRaw integer
---@field width integer
---@field height integer
---@field color0Transparent boolean
---@field dataAbsolute integer
---@field dataSize integer
---@field compressedInfoOffset integer?

---@class MaterialCompiler.Palette
---@field name string
---@field dataAbsolute integer

---@class MaterialCompiler.SourceContext
---@field textureArchive string?
---@field textureMemberId integer?

---@class MaterialCompiler.MaterialBinding
---@field name string
---@field textureName string?
---@field paletteName string?

---@class MaterialCompiler.Material : MaterialCompiler.MaterialBinding
---@field index integer
---@field repeatX boolean?
---@field repeatY boolean?
---@field flipX boolean?
---@field flipY boolean?
---@field origWidth integer?
---@field origHeight integer?

---@class MaterialCompiler.CachedPair
---@field selector ModelAsset.TextureReference
---@field bankKey string
---@field bytes string
---@field alphaUsage MaterialCompiler.AlphaUsage?
---@field formatRaw integer?
---@field width integer?
---@field height integer?

---@class MaterialCompiler.PairMemo
---@field base? table<MaterialCompiler.TexturePack, table<MaterialCompiler.Texture, table<MaterialCompiler.Palette|string, MaterialCompiler.CachedPair>>>
---@field derived? table<string, MaterialCompiler.CachedPair>

---@class MaterialCompiler.ResolveOptions
---@field context MaterialCompiler.SourceContext?
---@field pairs MaterialCompiler.PairMemo?
---@field scratch TextureDecoder.Scratch?

---@class MaterialCompiler.DerivedTextureBankOptions
---@field pairs MaterialCompiler.PairMemo?
---@field scratch TextureDecoder.Scratch?

---@class MaterialCompiler.CompileOptions : MaterialCompiler.ResolveOptions
---@field textures table<string, string>?

---@class MaterialCompiler.ResolvedMaterial
---@field texture ModelAsset.TextureReference?
---@field textureFormat integer?
---@field texWidth integer?
---@field texHeight integer?
---@field alphaUsage MaterialCompiler.AlphaUsage?

---@class MaterialCompiler.CompiledMaterial : MaterialCompiler.ResolvedMaterial
---@field id integer
---@field name string
---@field wrap { x: "clamp"|"repeat", y: "clamp"|"repeat" }
---@field flip { x: boolean, y: boolean }
---@field diffuse { r: integer, g: integer, b: integer, a: integer }

---@class MaterialCompiler.UnresolvedBinding
---@field material string
---@field kind "texture"|"palette"
---@field name string?
---@field source string

---@class MaterialCompiler.CompileResult
---@field materials MaterialCompiler.CompiledMaterial[]
---@field textures table<string, string>
---@field unresolved MaterialCompiler.UnresolvedBinding[]

---@param formatRaw integer
---@return boolean
local function needsPalette(formatRaw)
  return formatRaw >= 1 and formatRaw <= 6
end

---@param repeats boolean?
---@return "clamp"|"repeat"
local function wrapMode(repeats)
  return repeats and "repeat" or "clamp"
end

---@param context MaterialCompiler.SourceContext?
---@return string
local function describeSource(context)
  if not (context and context.textureArchive) then
    return "the supplied pack"
  end
  if not context.textureMemberId then
    return context.textureArchive
  end
  return context.textureArchive .. " member " .. context.textureMemberId
end

---@param opts MaterialCompiler.DecoderOptions
---@param texture MaterialCompiler.Texture
---@param scratch TextureDecoder.Scratch?
---@return love.Data
---@return MaterialCompiler.AlphaUsage
local function decodePair(opts, texture, scratch)
  if
    type(texture.width) ~= "number"
    or texture.width % 1 ~= 0
    or texture.width < 1
    or type(texture.height) ~= "number"
    or texture.height % 1 ~= 0
    or texture.height < 1
  then
    Errors.raise("NATIVE_TEX_BAD_FIELD", "texture dimensions must be positive integers", {
      width = texture.width,
      height = texture.height,
    })
  end
  local decodeScratch = scratch or TextureDecoder.newScratch()
  local rgba = love.data.newByteData(texture.width * texture.height * 4)
  local size = rgba:getSize()
  ---@cast size integer
  local ok, usage =
    pcall(TextureDecoder.decodeInto, opts, rgba:getFFIPointer(), size, decodeScratch, { name = texture.name })
  if not ok then
    rgba:release()
    error(usage, 0)
  end
  return rgba, usage --[[@as MaterialCompiler.AlphaUsage]]
end

---@param textureName string
---@param paletteName string?
---@param texture MaterialCompiler.Texture
---@param decoderOpts MaterialCompiler.DecoderOptions
---@param textures table<string, string>
---@param scratch TextureDecoder.Scratch?
---@return ModelAsset.TextureReference
---@return MaterialCompiler.AlphaUsage
---@return string bankKey
---@return string bytes
local function publishPair(textureName, paletteName, texture, decoderOpts, textures, scratch)
  local rgba, alphaUsage = decodePair(decoderOpts, texture, scratch)
  local ok, raster = pcall(RasterImageFormat.encode, texture.width, texture.height, rgba)
  rgba:release()
  if not ok then
    error(raster, 0)
  end
  local bytes = NativeTextureBank.encode({ textureName = textureName, paletteName = paletteName, raster = raster })
  local key = Hashing.sha1hex(DECODER_VERSION .. bytes)
  textures[key] = bytes
  return {
    file = MapAssetCache.textureBankPath(key),
    textureName = textureName,
    paletteName = paletteName,
  },
    alphaUsage,
    key,
    bytes
end

---@param pairs MaterialCompiler.PairMemo
---@return table<MaterialCompiler.TexturePack, table<MaterialCompiler.Texture, table<MaterialCompiler.Palette|string, MaterialCompiler.CachedPair>>> base
---@return table<string, MaterialCompiler.CachedPair> derived
local function memoTables(pairs)
  local base = pairs.base
  if base == nil then
    base = {}
    pairs.base = base
  end
  local derived = pairs.derived
  if derived == nil then
    derived = {}
    pairs.derived = derived
  end
  return base, derived
end

---@param mat MaterialCompiler.MaterialBinding
---@param pack MaterialCompiler.TexturePack
---@param textures table<string, string>
---@param unresolved MaterialCompiler.UnresolvedBinding[]|nil
---@param opts MaterialCompiler.ResolveOptions?
---@return MaterialCompiler.ResolvedMaterial
function MaterialCompiler.resolveTexture(mat, pack, textures, unresolved, opts)
  opts = opts or {}
  local pairs = opts.pairs or {} ---@type MaterialCompiler.PairMemo
  local record = { texture = nil } ---@type MaterialCompiler.ResolvedMaterial
  local tex = mat.textureName and pack.textureByName[mat.textureName] or nil
  local pal ---@type MaterialCompiler.Palette?
  if mat.textureName and not tex then
    if unresolved then
      unresolved[#unresolved + 1] =
        { material = mat.name, kind = "texture", name = mat.textureName, source = describeSource(opts.context) }
    end
  elseif tex and needsPalette(tex.formatRaw) then
    pal = mat.paletteName and pack.paletteByName[mat.paletteName] or nil
    if not pal then
      if unresolved then
        unresolved[#unresolved + 1] = {
          material = mat.name,
          kind = "palette",
          name = mat.paletteName,
          source = describeSource(opts.context),
        }
      end
      tex = nil
    end
  end

  if tex then
    local baseMemo, _ = memoTables(pairs)
    local byTexture = baseMemo[pack]
    if byTexture == nil then
      byTexture = {}
      baseMemo[pack] = byTexture
    end
    local byPalette = byTexture[tex]
    if byPalette == nil then
      byPalette = {}
      byTexture[tex] = byPalette
    end
    local paletteKey = pal or NO_PALETTE
    local paletteMemo = byPalette --[[@as table<MaterialCompiler.Palette|string, MaterialCompiler.CachedPair>]]
    local cached = paletteMemo[paletteKey]
    if cached == nil then
      local decoderOpts = Nsbtx.decoderOpts(pack, tex, pal) --[[@as MaterialCompiler.DecoderOptions]]
      local selector, alphaUsage, bankKey, bytes =
        publishPair(tex.name, pal and pal.name or nil, tex, decoderOpts, textures, opts.scratch)
      cached = {
        selector = selector,
        bankKey = bankKey,
        bytes = bytes,
        alphaUsage = alphaUsage,
        formatRaw = tex.formatRaw,
        width = tex.width,
        height = tex.height,
      }
      paletteMemo[paletteKey] = cached
    elseif textures[cached.bankKey] == nil then
      textures[cached.bankKey] = cached.bytes
    end
    record.texture = cached.selector
    record.textureFormat = cached.formatRaw
    record.texWidth = cached.width
    record.texHeight = cached.height
    record.alphaUsage = cached.alphaUsage
  end
  return record
end

---@param texture MaterialCompiler.Texture
---@param texels string
---@param indexData string?
---@param paletteName string?
---@param paletteData string?
---@param textures table<string, string>
---@param opts MaterialCompiler.DerivedTextureBankOptions?
---@return ModelAsset.TextureReference
function MaterialCompiler.derivedTextureBank(texture, texels, indexData, paletteName, paletteData, textures, opts)
  opts = opts or {}
  local indexBytes = indexData or ""
  local paletteBytes = paletteData or ""
  local sourceBytes = texels .. indexBytes .. paletteBytes
  local identity = table.concat({
    "derived",
    tostring(texture.formatRaw),
    tostring(texture.width),
    tostring(texture.height),
    texture.color0Transparent == true and "1" or "0",
    texture.name,
    paletteName == nil and "0" or "1" .. paletteName,
    tostring(#texels),
    tostring(#indexBytes),
    tostring(#paletteBytes),
  }, "\0") .. "\0" .. sourceBytes
  local pairKey = Hashing.sha1hex(identity)
  local pairs = opts.pairs or {}
  local _, derivedMemo = memoTables(pairs)
  local cached = derivedMemo[pairKey]
  if cached ~= nil then
    if textures[cached.bankKey] == nil then
      textures[cached.bankKey] = cached.bytes
    end
    return cached.selector
  end
  local paletteOffset = #texels + #indexBytes
  ---@type MaterialCompiler.DecoderPack
  local pack = {
    bytes = sourceBytes,
    offsets = { plttDataEnd = #sourceBytes },
  }
  ---@type MaterialCompiler.Texture
  local replacement = {
    name = texture.name,
    formatRaw = texture.formatRaw,
    width = texture.width,
    height = texture.height,
    color0Transparent = texture.color0Transparent,
    dataAbsolute = 0,
    dataSize = #texels,
    compressedInfoOffset = #texels,
  }
  ---@type MaterialCompiler.Palette?
  local palette = paletteName ~= nil and { name = paletteName, dataAbsolute = paletteOffset } or nil
  local selector, _, bankKey, bankBytes = publishPair(
    texture.name,
    paletteName,
    replacement,
    Nsbtx.decoderOpts(pack, replacement, palette) --[[@as MaterialCompiler.DecoderOptions]],
    textures,
    opts.scratch
  )
  derivedMemo[pairKey] = { selector = selector, bankKey = bankKey, bytes = bankBytes }
  return selector
end

---@param materials MaterialCompiler.Material[]
---@param pack MaterialCompiler.TexturePack
---@param opts MaterialCompiler.CompileOptions?
---@return MaterialCompiler.CompileResult
function MaterialCompiler.compile(materials, pack, opts)
  opts = opts or {}
  local records = {} ---@type MaterialCompiler.CompiledMaterial[]
  local textures = opts.textures or {} ---@type table<string, string>
  local unresolved = {} ---@type MaterialCompiler.UnresolvedBinding[]
  local pairs = opts.pairs or {} ---@type MaterialCompiler.PairMemo
  local scratch = opts.scratch or TextureDecoder.newScratch()
  for _, mat in ipairs(materials) do
    local record = {
      id = mat.index,
      name = mat.name,
      texture = nil,
      wrap = { x = "clamp", y = "clamp" },
      flip = { x = false, y = false },
      diffuse = { r = 255, g = 255, b = 255, a = 255 },
    } ---@type MaterialCompiler.CompiledMaterial
    if mat.textureName then
      record.wrap = { x = wrapMode(mat.repeatX), y = wrapMode(mat.repeatY) }
      record.flip = { x = mat.flipX or false, y = mat.flipY or false }
    end
    local resolved = MaterialCompiler.resolveTexture(mat, pack, textures, unresolved, {
      context = opts.context,
      pairs = pairs,
      scratch = scratch,
    })
    record.texture = resolved.texture
    record.textureFormat = resolved.textureFormat
    record.texWidth = resolved.texWidth
    record.texHeight = resolved.texHeight
    record.alphaUsage = resolved.alphaUsage
    if resolved.texture and mat.origWidth then
      local textureName = mat.textureName --[[@as string]]
      local tex = pack.textureByName[textureName] --[[@as MaterialCompiler.Texture]]
      assert(
        mat.origWidth == tex.width and mat.origHeight == tex.height,
        "material " .. mat.name .. " origWH does not match bound texture " .. mat.textureName
      )
    end
    records[#records + 1] = record
  end
  return { materials = records, textures = textures, unresolved = unresolved }
end

MaterialCompiler.DECODER_VERSION = DECODER_VERSION
return MaterialCompiler
