-- Builds the field-font emit.bundle finalize payload from adopted leaf

local FieldMessages = require("romdump.src.config.FieldMessages")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local FieldFontCache = require("libs.assets.src.field.FieldFontCache")

local literal = require("romdump.src.build.recipes.field.FieldEntry").literal
local FieldFontDecoder = require("romdump.src.build.recipes.support.FieldFontDecoder")

-- Builds the field-font emit.bundle finalize payload from adopted leaf
-- projections: per-font definitions, the provenance dependency record in
-- oracle order, and the completion marker.
-- `results` maps leaf family names to their typed projections;
-- `romSha1` is the verified source identity from the frozen profile.
local function buildFieldFontFinalize(results, romSha1)
  local Hashing = require("romdump.src.build.Hashing")
  local function result(name)
    return assert(results[name], "field-font finalize needs adopted results for " .. name)
  end
  local slots = assert(FieldMessages.fontFocusPaletteSlots, "field-font focus palette slots are not configured")
  local records = {}
  local references = {}
  local glyphMembers = {}
  local first = nil
  for _, fontId in ipairs(FieldFontCache.REQUIRED_FONT_IDS) do
    local leaf = result("field-font.font-" .. fontId)
    assert(leaf.fontId == fontId, "field-font leaf result has the wrong font id: " .. fontId)
    assert(leaf.atlasPath == FieldFontCache.atlasPath(fontId), "field-font atlas path disagrees: " .. fontId)
    assert(
      leaf.maskAtlasPath == FieldFontCache.maskAtlasPath(fontId),
      "field-font mask atlas path disagrees: " .. fontId
    )
    assert(
      leaf.focusIndicatorsPath == FieldFontCache.focusIndicatorsPath(fontId),
      "field-font focus path disagrees: " .. fontId
    )
    if first == nil then
      first = leaf
    else
      assert(leaf.archiveSha1 == first.archiveSha1, "field-font leaves disagree on the archive hash")
      assert(leaf.archiveFileId == first.archiveFileId, "field-font leaves disagree on the archive file id")
      assert(leaf.archiveSymbol == first.archiveSymbol, "field-font leaves disagree on the archive symbol")
      assert(leaf.archiveAlias == first.archiveAlias, "field-font leaves disagree on the archive alias")
      assert(leaf.archiveNarcId == first.archiveNarcId, "field-font leaves disagree on the archive id")
      assert(leaf.archivePath == first.archivePath, "field-font leaves disagree on the archive path")
      assert(
        leaf.focusIndicatorMemberSha1 == first.focusIndicatorMemberSha1,
        "field-font leaves disagree on the focus member hash"
      )
      assert(leaf.paletteMemberSha1 == first.paletteMemberSha1, "field-font leaves disagree on the palette hash")
    end
    local glyphs = {}
    for _, glyph in ipairs(leaf.glyphs) do
      local record = {
        x = glyph.x,
        y = glyph.y,
        w = glyph.width,
        h = glyph.height,
        bearingX = 0,
        bearingY = 0,
      }
      if glyph.advance ~= nil then
        record.advance = glyph.advance
      end
      glyphs[glyph.code] = record
    end
    local frames = {}
    for field = 0, FieldMessageText.FOCUS_INDICATOR_COUNT - 1 do
      local layers = {}
      for index, paletteSlot in ipairs(slots) do
        layers[index] = {
          paletteSlot = paletteSlot,
          rect = {
            x = (index - 1) * FieldFontCache.FOCUS_FRAME_WIDTH,
            y = field * FieldFontCache.FOCUS_FRAME_HEIGHT,
            width = FieldFontCache.FOCUS_FRAME_WIDTH,
            height = FieldFontCache.FOCUS_FRAME_HEIGHT,
          },
        }
      end
      frames[field] = { layers = layers }
    end
    local definition = {
      schema = FieldFontCache.SCHEMA,
      fontId = fontId,
      atlasPath = leaf.atlasPath,
      maskAtlasPath = leaf.maskAtlasPath,
      lineHeight = leaf.lineHeight,
      maxLetterHeight = leaf.lineHeight,
      letterSpacing = 0,
      glyphCount = leaf.glyphCount,
      fallbackCode = leaf.fallbackCode,
      atlas = {
        width = leaf.atlasWidth,
        height = leaf.atlasHeight,
        baseHeight = leaf.atlasBaseHeight,
        glyphsPerRow = leaf.glyphsPerRow,
        glyphWidth = 16,
        glyphHeight = 16,
      },
      colorVariants = {
        count = FieldMessageText.COLOR_VARIANT_COUNT,
        strideY = leaf.atlasBaseHeight,
      },
      focusIndicators = {
        imagePath = leaf.focusIndicatorsPath,
        count = FieldMessageText.FOCUS_INDICATOR_COUNT,
        width = FieldFontCache.FOCUS_FRAME_WIDTH,
        height = FieldFontCache.FOCUS_FRAME_HEIGHT,
        frames = frames,
      },
      glyphs = glyphs,
      charmap = leaf.charmap,
      palette = leaf.palette,
    }
    local valid, reason = FieldFontCache.validateDefinition(definition)
    assert(valid, "field-font definition is invalid for font " .. fontId .. ": " .. tostring(reason))
    records[#records + 1] = { role = "def-" .. fontId, kind = "lua", value = literal(definition) }
    references[#references + 1] = leaf.atlasPath
    references[#references + 1] = leaf.maskAtlasPath
    references[#references + 1] = leaf.focusIndicatorsPath
    glyphMembers[#glyphMembers + 1] = {
      fontId = fontId,
      memberId = leaf.memberId,
      sha1 = leaf.sha1,
      focusIndicatorMemberSha1 = leaf.focusIndicatorMemberSha1,
      paletteMemberSha1 = leaf.paletteMemberSha1,
    }
  end
  first = assert(first, "field-font finalize needs at least one font leaf")
  local dependencies = {
    cacheFormat = FieldFontCache.FORMAT,
    charmapVersion = FieldMessages.charmapVersion,
    manifestSchema = FieldMessages.schema,
    versionRomSha1 = romSha1,
    fontNarc = {
      symbol = first.archiveSymbol,
      alias = first.archiveAlias,
      narcId = first.archiveNarcId,
      fileId = first.archiveFileId,
      path = first.archivePath,
      sha1 = first.archiveSha1,
    },
    glyphMembers = glyphMembers,
    focusIndicatorMemberId = FieldMessages.fontFocusIndicatorMember,
    focusIndicatorMemberSha1 = first.focusIndicatorMemberSha1,
    paletteMemberId = FieldMessages.fontPaletteMember,
    paletteMemberSha1 = first.paletteMemberSha1,
  }
  local marker = FieldFontCache.marker(romSha1, Hashing.hashLua(dependencies))
  local provenance = { schema = "g4-field-font-provenance-v1", dependencies = dependencies }
  records[#records + 1] = { role = "provenance", kind = "lua", value = literal(provenance) }
  records[#records + 1] = { role = "marker", kind = "bytes", value = marker }
  table.sort(references)
  return { records = records, references = references }
end

local function families(_, ctx)
  local glyphs = ctx.glyphs
  local fontArchiveInfo = ctx.fontArchiveInfo
  -- Field-font recipe: one native leaf per required font decodes the
  -- glyph member and renders the composited atlas, the categorical mask
  -- atlas and the focus-indicator mask, projecting the definition,
  -- charmap, palette and source facts the emit.bundle root finalizes
  -- into definitions, provenance and marker (buildFieldFontFinalize).
  -- Font membership, glyph members, focus slots and atlas packing are
  -- selected here from the FieldMessages/FieldFontCache owners.
  local fieldFontRecipe = {}
  local function addFieldFont(family)
    fieldFontRecipe[#fieldFontRecipe + 1] = family
  end
  for _, fontId in ipairs(FieldMessages.fontIds) do
    addFieldFont({
      name = "field-font.font-" .. fontId,
      operation = "hgss.field_font",
      sources = { font = { kind = "rom_file", path = fontArchiveInfo.path } },
      parameters = {
        archive = {
          symbol = fontArchiveInfo.symbol,
          alias = fontArchiveInfo.alias,
          narcId = fontArchiveInfo.narcId,
        },
        fontId = fontId,
        glyphMemberId = assert(FieldMessages.fontGlyphMembers[fontId], "field font glyph member is not configured"),
        focusIndicatorMemberId = FieldMessages.fontFocusIndicatorMember,
        paletteMemberId = FieldMessages.fontPaletteMember,
        atlasGlyphsPerRow = FieldMessages.atlasGlyphsPerRow,
        focusFrameWidth = FieldFontCache.FOCUS_FRAME_WIDTH,
        focusFrameHeight = FieldFontCache.FOCUS_FRAME_HEIGHT,
        focusFrameCount = FieldMessageText.FOCUS_INDICATOR_COUNT,
        colorVariantCount = FieldMessageText.COLOR_VARIANT_COUNT,
        foregroundPaletteIndex = FieldFontDecoder.FG_PALETTE_INDEX,
        shadowPaletteIndex = FieldFontDecoder.SHADOW_PALETTE_INDEX,
        focusPaletteSlots = FieldMessages.fontFocusPaletteSlots,
        glyphs = glyphs,
      },
      outputs = {
        atlas = { kind = "file", path = FieldFontCache.atlasPath(fontId) },
        maskAtlas = { kind = "file", path = FieldFontCache.maskAtlasPath(fontId) },
        focusIndicators = { kind = "file", path = FieldFontCache.focusIndicatorsPath(fontId) },
      },
      size = "heavy",
    })
  end
  local fieldFontRootOutputs = {
    provenance = { kind = "file", path = FieldFontCache.provenancePath() },
    marker = { kind = "file", path = FieldFontCache.markerPath() },
  }
  for _, fontId in ipairs(FieldFontCache.REQUIRED_FONT_IDS) do
    fieldFontRootOutputs["def-" .. fontId] = { kind = "file", path = FieldFontCache.defPath(fontId) }
  end
  addFieldFont({
    name = "field-font",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = fieldFontRootOutputs,
    size = "normal",
  })
  return fieldFontRecipe
end
return {
  buildFieldFontFinalize = buildFieldFontFinalize,
  families = families,
}
