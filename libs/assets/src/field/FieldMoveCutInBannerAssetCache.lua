-- Readiness, paths, and strict validation for the generated HGSS
-- field-move cut-in banner class: one manifest (`banner.lua`) carrying the
-- single semantic banner key with its 256x256 BG3 surface and the hardware
-- palette slot the composition was built against; the canonical G4IM raster
-- asset under the banner asset root; and a completion marker written last with
-- the ROM SHA-1 and producer dependency hash. The manifest is the single
-- mod-facing contract: the banner key is semantic and the manifest never
-- carries NARC/member ids. The cache is per game version, so one banner
-- image per versioned cache; the compiler pins the edition through its
-- source selection instead. A class is ready only when the marker matches
-- exactly, the persisted manifest still satisfies the consumer-safe
-- contract, and the indexed file exists. Paths are cache-relative; all IO
-- goes through a CacheFs.

local Errors = require("libs.errors.src.Errors")
local Contract = require("libs.assets.src.DerivedAssetContract")
local Validate = require("libs.assets.src.Validate")

local FieldMoveCutInBannerAssetCache = {}

---@class FieldMoveCutInBannerAssetCache.Asset
---@field image string
---@field width integer
---@field height integer

---@class FieldMoveCutInBannerAssetCache.Manifest
---@field schema string
---@field reference { width: integer, height: integer }
---@field assets table<string, FieldMoveCutInBannerAssetCache.Asset>
---@field scrollSprites FieldMoveCutInBannerAssetCache.ScrollSprite[]
---@field banner string
---@field paletteSlot integer

---@class FieldMoveCutInBannerAssetCache.SpriteFrame
---@field image string
---@field width integer
---@field height integer
---@field offsetX number
---@field offsetY number
---@field duration integer

---@class FieldMoveCutInBannerAssetCache.ScrollSprite
---@field x integer
---@field y integer
---@field speed integer
---@field drawPriority integer
---@field animation integer
---@field layer "rear"|"front"
---@field frames FieldMoveCutInBannerAssetCache.SpriteFrame[]

FieldMoveCutInBannerAssetCache.FORMAT = Contract.fieldMoveCutInBanner.cacheFormat
FieldMoveCutInBannerAssetCache.SCHEMA = Contract.fieldMoveCutInBanner.schema

-- The BG3 tilemap the retail rewrite covers: a 32x32-tile (256x256-pixel)
-- surface. The producer and the validator consume this geometry from the
-- contract owner.
FieldMoveCutInBannerAssetCache.BANNER_WIDTH = 256
FieldMoveCutInBannerAssetCache.BANNER_HEIGHT = 256
-- The hardware BG palette slot the retail loader places the banner colors
-- at; the generated G4IM raster bakes those sixteen colors.
FieldMoveCutInBannerAssetCache.PALETTE_SLOT = 12
FieldMoveCutInBannerAssetCache.SCROLL_SPRITE_COUNT = 13

-- One error code for every malformed generated class: the manifest is the
-- single strict structural boundary, so all violations share the code while
-- the message names the exact broken field.
FieldMoveCutInBannerAssetCache.MANIFEST_INVALID = "FIELD_MOVE_CUT_IN_BANNER_MANIFEST_INVALID"
local MANIFEST_INVALID = FieldMoveCutInBannerAssetCache.MANIFEST_INVALID

local DATA_DIR = "data/generated/field/cutin-banner"
local ASSET_DIR = "assets/generated/field/cutin-banner"
local ASSET_PREFIX = ASSET_DIR .. "/"

local TOP_LEVEL_FIELDS = {
  schema = true,
  reference = true,
  assets = true,
  scrollSprites = true,
  banner = true,
  paletteSlot = true,
}

---@param message string
---@param context Errors.Context?
---@noreturn
local function reject(message, context)
  Errors.raise(MANIFEST_INVALID, message, context)
end

local function isPositiveInteger(value)
  return Validate.isNonNegativeInteger(value) and value >= 1
end

local function isInteger(value)
  return Validate.isNonNegativeInteger(value)
end

local function assetPath(image)
  return type(image) == "string"
    and image ~= ""
    and image:find("..", 1, true) == nil
    and image:sub(1, #ASSET_PREFIX) == ASSET_PREFIX
end

-- Strict manifest validation: the exact top-level field set, the 256x256
-- reference, exactly the semantic banner asset with finite, integral, and
-- positive dimensions confined to the banner asset root, the banner key
-- resolving to that asset, and the retail hardware palette slot. Private
-- checks reject malformed data through one owned error;
-- validateManifest is the only boundary that translates it into the public
-- false-plus-error result, so unrelated failures still propagate to the
-- caller. Validation never mutates the manifest.
function FieldMoveCutInBannerAssetCache.dir()
  return DATA_DIR
end

function FieldMoveCutInBannerAssetCache.assetDir()
  return ASSET_DIR
end

function FieldMoveCutInBannerAssetCache.manifestPath()
  return DATA_DIR .. "/banner.lua"
end

function FieldMoveCutInBannerAssetCache.provenancePath()
  return DATA_DIR .. "/provenance.lua"
end

function FieldMoveCutInBannerAssetCache.markerPath()
  return DATA_DIR .. "/complete"
end

---@param romSha1 string
---@param depHash string
---@return string
function FieldMoveCutInBannerAssetCache.marker(romSha1, depHash)
  return string.format("%s:%s:%s", FieldMoveCutInBannerAssetCache.FORMAT, romSha1, depHash)
end

local function checkManifest(manifest)
  if type(manifest) ~= "table" then
    reject("manifest is not a table", {})
  end
  for key in pairs(manifest) do
    if not TOP_LEVEL_FIELDS[key] then
      reject("manifest has an unknown top-level field", { field = key })
    end
  end
  if manifest.schema ~= FieldMoveCutInBannerAssetCache.SCHEMA then
    reject("manifest schema mismatch", {
      schema = manifest.schema,
      expected = FieldMoveCutInBannerAssetCache.SCHEMA,
    })
  end
  local reference = manifest.reference
  if
    type(reference) ~= "table"
    or reference.width ~= FieldMoveCutInBannerAssetCache.BANNER_WIDTH
    or reference.height ~= FieldMoveCutInBannerAssetCache.BANNER_HEIGHT
  then
    reject("manifest reference must be the 256x256 banner surface", { reference = reference })
  end
  local assets = manifest.assets
  if type(assets) ~= "table" then
    reject("manifest assets must be a table", {})
  end
  local count = 0
  local indexed = {}
  for key, entry in pairs(assets) do
    count = count + 1
    if key ~= "banner" and (type(key) ~= "string" or not key:match("^scroll_%d%d_%d%d$")) then
      reject("cut-in asset index has an unknown semantic key", { key = key })
    end
    if type(entry) ~= "table" or type(entry.image) ~= "string" or entry.image == "" then
      reject("a cut-in image entry must name an image path", { key = key })
    end
    local image = entry.image
    if not assetPath(image) then
      reject("cut-in images must stay under the banner asset root", { key = key, image = image })
    end
    if not image:match("%.g4im$") then
      reject("cut-in images use the canonical G4IM extension", { key = key, image = image })
    end
    if not isPositiveInteger(entry.width) or not isPositiveInteger(entry.height) then
      reject("cut-in images need positive integral dimensions", { key = key })
    end
    indexed[image] = false
  end
  if assets.banner == nil then
    reject("manifest assets require the semantic banner", {})
  end
  indexed[assets.banner.image] = true
  if
    assets.banner.width ~= FieldMoveCutInBannerAssetCache.BANNER_WIDTH
    or assets.banner.height ~= FieldMoveCutInBannerAssetCache.BANNER_HEIGHT
  then
    reject("the semantic banner must be 256x256", {})
  end
  if manifest.banner ~= "banner" then
    reject("manifest banner must reference the indexed banner", { banner = manifest.banner })
  end
  if manifest.paletteSlot ~= FieldMoveCutInBannerAssetCache.PALETTE_SLOT then
    reject("manifest paletteSlot must be the retail hardware slot", { paletteSlot = manifest.paletteSlot })
  end
  local sprites = manifest.scrollSprites
  if type(sprites) ~= "table" or #sprites ~= FieldMoveCutInBannerAssetCache.SCROLL_SPRITE_COUNT then
    reject(
      "manifest must carry all retail cut-in scroll rows",
      { count = type(sprites) == "table" and #sprites or nil }
    )
  end
  for index, sprite in ipairs(sprites) do
    if
      type(sprite) ~= "table"
      or not isInteger(sprite.x)
      or not isInteger(sprite.y)
      or not isPositiveInteger(sprite.speed)
      or not isInteger(sprite.drawPriority)
      or (sprite.drawPriority ~= 0x80 and sprite.drawPriority ~= 0x85)
      or not isInteger(sprite.animation)
      or (sprite.animation ~= 0 and sprite.animation ~= 1)
      or (sprite.layer ~= "rear" and sprite.layer ~= "front")
      or type(sprite.frames) ~= "table"
      or #sprite.frames == 0
    then
      reject("scroll row has an invalid source presentation", { index = index })
    end
    for _, frame in ipairs(sprite.frames) do
      if
        type(frame) ~= "table"
        or not assetPath(frame.image)
        or not frame.image:match("%.g4im$")
        or not isPositiveInteger(frame.width)
        or not isPositiveInteger(frame.height)
        or type(frame.offsetX) ~= "number"
        or frame.offsetX ~= frame.offsetX
        or frame.offsetX == math.huge
        or frame.offsetX == -math.huge
        or type(frame.offsetY) ~= "number"
        or frame.offsetY ~= frame.offsetY
        or frame.offsetY == math.huge
        or frame.offsetY == -math.huge
        or not isInteger(frame.duration)
      then
        reject("scroll row animation frame is malformed", { index = index })
      end
      if indexed[frame.image] == nil then
        reject("scroll row references an unindexed image", { index = index, image = frame.image })
      end
      indexed[frame.image] = true
    end
  end
  local expectedAssets = 1
  for _, sprite in ipairs(sprites) do
    expectedAssets = expectedAssets + #sprite.frames
  end
  for image, referenced in pairs(indexed) do
    if not referenced then
      reject("cut-in image is not referenced by the semantic manifest", { image = image })
    end
  end
  if count ~= expectedAssets then
    reject("cut-in asset index and scroll frame references are inconsistent", { count = count })
  end
end

---@param manifest table<string, unknown>
---@return boolean, Errors.Error?
function FieldMoveCutInBannerAssetCache.validateManifest(manifest)
  local ok, result = pcall(checkManifest, manifest)
  if ok then
    return true
  end
  if Errors.is(result) then
    ---@cast result Errors.Error
    if result.code == MANIFEST_INVALID then
      return false, result
    end
  end
  error(result, 0)
end

-- Every generated file the manifest indexes must exist for the class to be
-- ready. The marker must also match exactly and the persisted manifest must
-- still satisfy the current consumer-safe contract: publication proved the
-- staged bytes, not that the live files remain intact, so readiness
-- revalidates the persisted structure before checking file closure.
---@param cacheFs CacheFs
---@param expectedMarker string
---@return boolean
function FieldMoveCutInBannerAssetCache.isReady(cacheFs, expectedMarker)
  if cacheFs:read(FieldMoveCutInBannerAssetCache.markerPath()) ~= expectedMarker then
    return false
  end
  local manifest = cacheFs:loadLua(FieldMoveCutInBannerAssetCache.manifestPath())
  if type(manifest) ~= "table" then
    return false
  end
  local valid = FieldMoveCutInBannerAssetCache.validateManifest(manifest)
  if not valid then
    return false
  end
  for _, entry in pairs(manifest.assets) do
    if not cacheFs:exists(entry.image, "file") then
      return false
    end
  end
  return true
end

-- The validated manifest, borrowed immutable: callers must not mutate it.
---@param cacheFs CacheFs
---@return FieldMoveCutInBannerAssetCache.Manifest
function FieldMoveCutInBannerAssetCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(FieldMoveCutInBannerAssetCache.manifestPath())
  assert(type(manifest) == "table", "the cut-in banner manifest is unavailable")
  local ok, err = FieldMoveCutInBannerAssetCache.validateManifest(manifest)
  if not ok then
    error(err, 0)
  end
  ---@cast manifest FieldMoveCutInBannerAssetCache.Manifest
  return manifest
end

return FieldMoveCutInBannerAssetCache
