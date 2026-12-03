-- Persists a compiled field-font bundle through the shared staged
-- publication primitive: the provenance record, the font definition Lua, and
-- the three generated images (composited glyph atlas, semantic glyph mask
-- atlas, and focus indicators) are written into a disposable staging root,
-- readback-validated there, and only then is the completed stage published
-- with the marker last. The owning compiler worker encodes each image as a
-- canonical G4IM raster in the same private artifact. Staging and validation
-- are one step; publication happens outside that step's error handler, so a
-- publish failure never triggers writer-level stage cleanup that could delete
-- the last remaining copy of the previous artifact.

local Errors = require("libs.errors.src.Errors")
local FieldFontCache = require("libs.assets.src.field.FieldFontCache")

local FieldFontCacheWriter = {}

function FieldFontCacheWriter.isReady(cacheFs, marker)
  return FieldFontCache.isReady(cacheFs, marker)
end

---@param stage table<string, unknown>
---@param bundle table<string, unknown>
---@param present fun(path: string): boolean
local function writeDefinitions(stage, bundle, present)
  stage:writeLua(FieldFontCache.provenancePath(), {
    schema = "g4-field-font-provenance-v1",
    dependencies = bundle.dependencies,
  })
  for _, fontId in ipairs(FieldFontCache.REQUIRED_FONT_IDS) do
    local font = assert(bundle.fonts[fontId], "font bundle is missing required font " .. fontId)
    stage:writeLua(FieldFontCache.defPath(fontId), font.font)
    local def = stage:loadLua(FieldFontCache.defPath(fontId))
    if type(def) ~= "table" or def.schema ~= FieldFontCache.SCHEMA or def.fontId ~= fontId then
      Errors.raise("FIELD_FONT_CACHE_READBACK_FAILED", "font def readback failed", { fontId = fontId })
    end
    if not present(FieldFontCache.atlasPath(fontId)) then
      Errors.raise("FIELD_FONT_CACHE_READBACK_FAILED", "font atlas readback failed", { fontId = fontId })
    end
    if not present(FieldFontCache.maskAtlasPath(fontId)) then
      Errors.raise("FIELD_FONT_CACHE_READBACK_FAILED", "font mask atlas readback failed", { fontId = fontId })
    end
    if not present(FieldFontCache.focusIndicatorsPath(fontId)) then
      Errors.raise("FIELD_FONT_CACHE_READBACK_FAILED", "font focus-indicator readback failed", { fontId = fontId })
    end
  end
  stage:write(FieldFontCache.markerPath(), bundle.marker)
end

-- The owning compiler worker writes every image as a canonical G4IM raster
-- before readback validates its presence.
local function writeImages(artifact, bundle)
  for _, fontId in ipairs(FieldFontCache.REQUIRED_FONT_IDS) do
    local font = assert(bundle.fonts[fontId], "font bundle is missing required font " .. fontId)
    artifact:writeImage(FieldFontCache.atlasPath(fontId), font.atlas.width, font.atlas.height, font.atlas.pixels)
    artifact:writeImage(
      FieldFontCache.maskAtlasPath(fontId),
      font.maskAtlas.width,
      font.maskAtlas.height,
      font.maskAtlas.pixels
    )
    artifact:writeImage(
      FieldFontCache.focusIndicatorsPath(fontId),
      font.focusIndicators.width,
      font.focusIndicators.height,
      font.focusIndicators.pixels
    )
  end
end

---@param artifact PreparedArtifact
---@param bundle table<string, unknown>
---@return string
function FieldFontCacheWriter.stage(artifact, bundle)
  assert(artifact and artifact.write, "field-font staging requires a PreparedArtifact")
  assert(bundle and bundle.marker and bundle.fonts, "stage requires a font bundle")
  for _, fontId in ipairs(FieldFontCache.REQUIRED_FONT_IDS) do
    local font = assert(bundle.fonts[fontId], "font bundle is missing required font " .. fontId)
    assert(font.font.schema == FieldFontCache.SCHEMA, "font def schema mismatch")
  end
  artifact:addOwnedRoot(FieldFontCache.assetDir())
  artifact:addOwnedRoot(FieldFontCache.dir())
  writeImages(artifact, bundle)
  writeDefinitions(artifact, bundle, function(path)
    return artifact:exists(path) or artifact:exists(path, "file")
  end)
  return bundle.marker
end

return FieldFontCacheWriter
