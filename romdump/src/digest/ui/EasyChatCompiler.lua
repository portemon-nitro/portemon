-- Compiles the shared Easy Chat family from the retail dump: the exact
-- dictionary, menu, template, interface, and consumer tables (data scope)
-- plus the standalone editor presentation (graphics scope). Two entry
-- points share one source reader: compileData joins the curated species
-- identities to the resolved mon catalog, compilePresentation rasterizes
-- the editor archive through the shared Nitro/message primitives.
-- The compiler returns staged records only; generation staging belongs
-- to the cache writer. Selector tables follow
-- romdump/src/config/EasyChatSources.lua.

local Errors = require("libs.errors.src.Errors")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local FieldMessageTokenizer = require("romdump.src.digest.ui.FieldMessageTokenizer")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local Hashing = require("romdump.src.digest.Hashing")
local Lz10 = require("romdump.src.digest.Lz10")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local EasyChatAssetSchema = require("libs.assets.src.EasyChatAssetSchema")
local EasyChatCache = require("libs.assets.src.EasyChatCache")
local EasyChatSources = require("romdump.src.config.EasyChatSources")

local EasyChatCompiler = {}

local charmap = require("romdump.src.catalog.hgss.charmap")

-- Members of the editor graphics archive that arrive LZ10-compressed;
-- the rest decode directly (overlay102 source packing).
local LZ10_MEMBERS = {
  [0] = true,
  [1] = true,
  [2] = true,
  [3] = true,
  [4] = true,
  [5] = true,
  [7] = true,
  [8] = true,
  [9] = true,
  [11] = true,
  [12] = true,
}

-- Semantic sprite roles the current source paths draw, keyed by the
-- source animation index (src/application/easy_chat_app_panels.c
-- cursor setup). Unmapped source sequences never reach the manifest.
local SEQUENCE_ROLES = {
  [0] = "wordSlotCursorActive",
  [1] = "wordSlotCursorInactive",
  [2] = "mainButtonCursorActive",
  [3] = "mainButtonCursorInactive",
  [4] = "categoryCursorActive",
  [6] = "initialCursorActive",
  [8] = "listWordCursorActive",
  [14] = "sentenceCursorActive",
  [15] = "sentenceCursorInactive",
  [16] = "backCursor",
  [18] = "sliderThumb",
  [19] = "templateArrowLeft",
  [21] = "templateArrowRight",
  [23] = "sliderBar",
  [24] = "listArrowUp",
  [26] = "listArrowDown",
}

-- Native plane bindings: the source screen/char members behind each
-- semantic layer, rasterized once per palette variant. Member 0/1 is
-- the sentence plane shared by both displays (SUB scrolls it); member
-- 2/3 is the 512-wide category plane; member 4/5 is the persistent
-- backdrop; member 11/12 is the information page.
local LAYER_ROLES = {
  { role = "controlsSentence", screenMember = 0, charMember = 1 },
  { role = "categoryPlane", screenMember = 2, charMember = 3 },
  { role = "controlsBackdrop", screenMember = 4, charMember = 5 },
  { role = "informationPage", screenMember = 11, charMember = 12 },
  { role = "informationSentence", screenMember = 0, charMember = 1 },
}

---@param romFs table<string, unknown> RomFs-shaped source filesystem
---@param versionId string
local function checkReader(romFs, versionId)
  assert(romFs and romFs.readSourcePath and romFs.openNarc and romFs.metadata, "compile requires a RomFs")
  assert(type(versionId) == "string" and versionId ~= "", "compile requires a version")
  EasyChatSources.checkVersion(versionId)
end

---@param archive table<string, unknown>
---@param memberId integer
---@param label string
---@return string bytes
---@return string sha1
local function unpackMember(archive, memberId, label)
  local bytes, err = archive:readMember(memberId)
  if not bytes then
    error(err or ("word editor source member is unavailable: " .. memberId .. ": " .. label), 0)
  end
  local raw = assert(bytes)
  if LZ10_MEMBERS[memberId] then
    local plain, decodeError = Lz10.decode(raw)
    if not plain then
      error(decodeError, 0)
    end
    return plain, Hashing.sha1hex(raw)
  end
  return raw, Hashing.sha1hex(raw)
end

---@param bank table<string, unknown>
---@param messageId integer
---@param label string
---@return table<integer, table<string, unknown>> tokens
local function tokenizeEntry(bank, messageId, label)
  local message = bank.messages[messageId + 1]
  if message == nil then
    error(label .. " message " .. messageId .. " is missing", 0)
  end
  local tokens, tokenizeError =
    FieldMessageTokenizer.tokenize(message.raw, charmap, { bankId = label, messageId = messageId })
  if not tokens then
    error(tokenizeError, 0)
  end
  return tokens
end

---@param wordId integer
---@return boolean
local function isForeignGreeting(wordId)
  return wordId >= EasyChatSources.greetingBase
    and wordId < EasyChatSources.greetingBase + EasyChatSources.greetingCount
end

---@param wordId integer
---@return boolean
local function isTrendyWord(wordId)
  return wordId >= EasyChatSources.trendyBase and wordId < EasyChatSources.trendyBase + EasyChatSources.trendyCount
end

---@param monCatalog table<string, unknown> resolved mon catalog or raw mon root
---@return fun(nativeId: integer): string species key resolver
local function speciesKeyResolver(monCatalog)
  assert(type(monCatalog) == "table", "data compile joins the resolved mon catalog")
  if type(monCatalog.speciesKeyByNativeId) == "function" then
    local function resolveByMethod(nativeId)
      return monCatalog:speciesKeyByNativeId(nativeId)
    end
    return resolveByMethod
  end
  local byNative = {}
  for key, record in pairs(assert(monCatalog.species, "raw mon roots carry their species")) do
    if type(record) == "table" and type(record.nativeId) == "number" then
      byNative[record.nativeId] = key
    end
  end
  local function resolveByNative(nativeId)
    local key = byNative[nativeId]
    if key == nil then
      error("unknown native species identity " .. nativeId, 0)
    end
    return key
  end
  return resolveByNative
end

---@param wordId integer
---@param resolveSpecies fun(nativeId: integer): string
---@return table<string, unknown> eligibility
local function eligibilityFor(wordId, resolveSpecies)
  if wordId <= 495 then
    local speciesKey = resolveSpecies(wordId)
    assert(type(speciesKey) == "string", "curated species resolve through the mon catalog")
    return { kind = "seen", speciesKey = speciesKey }
  end
  if wordId <= 963 then
    return { kind = "gameClear" }
  end
  if isForeignGreeting(wordId) then
    return { kind = "greeting", bit = wordId - EasyChatSources.greetingBase }
  end
  if isTrendyWord(wordId) then
    return { kind = "trendy", bit = wordId - EasyChatSources.trendyBase }
  end
  return { kind = "always" }
end

---@param romFs table<string, unknown>
---@return table<string, unknown> archive
---@return string sha1
local function openMessages(romFs)
  local Narc = require("libs.nds.src.nitro.Narc")
  local bytes, err = romFs:readSourcePath("a/0/2/7")
  if not bytes then
    error(err or "word editor message archive is unavailable: a/0/2/7", 0)
  end
  local archive, narcErr = Narc.open(assert(bytes), "a/0/2/7")
  if not archive then
    error(narcErr, 0)
  end
  return archive, Hashing.sha1hex(assert(bytes))
end

---@param archive table<string, unknown>
---@param memberId integer
---@param expectedCount integer?
---@param dependencies table<integer, table<string, unknown>>
---@return table<string, unknown> bank
local function decodeMessageBank(archive, memberId, expectedCount, dependencies)
  local bytes = assert(archive:readMember(memberId))
  dependencies[#dependencies + 1] = { role = "message-bank-" .. memberId, sha1 = Hashing.sha1hex(bytes) }
  local bank, decodeError = FieldMessageBank.decode(bytes, { label = "word-editor-bank-" .. memberId })
  if not bank then
    error(decodeError, 0)
  end
  if expectedCount ~= nil and #bank.messages ~= expectedCount then
    error(
      "word editor source bank " .. memberId .. " has " .. #bank.messages .. " entries; expected " .. expectedCount,
      0
    )
  end
  return bank
end

local function _compileData(romFs, versionId, monCatalog)
  checkReader(romFs, versionId)
  local resolveSpecies = speciesKeyResolver(monCatalog)
  local metadata = assert(romFs:metadata())
  assert(type(metadata.sha1) == "string", "ROM metadata carries its SHA-1")
  ---@type table<integer, unknown> mixed tag plus referenced-archive records
  local dependencies = { EasyChatCache.FORMAT .. ":" .. EasyChatCache.CATALOG_SCHEMA }

  local messages, messagesSha1 = openMessages(romFs)
  dependencies[#dependencies + 1] = { role = "message-archive", sha1 = messagesSha1 }

  local words = {}
  for _, entry in ipairs(EasyChatSources.wordBanks) do
    local bank = decodeMessageBank(messages, entry.messageBank, entry.wordCount, dependencies)
    for offset = 0, entry.wordCount - 1 do
      local wordId = entry.firstWordId + offset
      local tokens = tokenizeEntry(bank, offset, "word-bank-" .. entry.messageBank)
      assert(words[wordId + 1] == nil, "word editor dictionary repeats identity " .. wordId)
      words[wordId + 1] = { id = wordId, tokens = tokens, eligibility = eligibilityFor(wordId, resolveSpecies) }
    end
  end
  assert(#words == 1495, "word editor dictionary has " .. #words .. " rows; expected 1495")

  local templates = {}
  for logicalBank = 0, 4 do
    local physical = EasyChatSources.logicalTemplateBanks[logicalBank + 1]
    local bank = decodeMessageBank(messages, physical, 20, dependencies)
    for number = 0, 19 do
      local tokens = tokenizeEntry(bank, number, "template-bank-" .. physical)
      local slots = 0
      for _, token in ipairs(tokens) do
        if token.kind == "substitution" then
          slots = slots + 1
        end
      end
      if slots > 2 then
        error("word editor template bank " .. logicalBank .. " number " .. number .. " has " .. slots .. " slots", 0)
      end
      templates[logicalBank * 20 + number + 1] =
        { bank = logicalBank, number = number, wordCount = slots, tokens = tokens }
    end
  end

  local bank282 = decodeMessageBank(messages, 282, nil, dependencies)
  local bank283 = decodeMessageBank(messages, 283, nil, dependencies)
  local bank284 = decodeMessageBank(messages, 284, nil, dependencies)

  local groups = {}
  for index, spec in ipairs(EasyChatSources.groups) do
    local wordIds = {}
    local cursor = 1
    local raw = spec.words
    while cursor <= #raw do
      local value = raw[cursor]
      if value == 0xFFFE then
        local size = raw[cursor + 1]
        assert(type(size) == "number" and size >= 1, "category alternative group carries its size")
        wordIds[#wordIds + 1] = raw[cursor + 2]
        cursor = cursor + 2 + size
      else
        wordIds[#wordIds + 1] = value
        cursor = cursor + 1
      end
    end
    groups[index] =
      { key = spec.key, labelTokens = tokenizeEntry(bank282, index - 1, "interface-bank-282"), wordIds = wordIds }
  end

  local initials = {}
  for index, spec in ipairs(EasyChatSources.initials) do
    local cell = assert(EasyChatSources.gridCells[index], "initial list " .. index .. " maps its grid letter")
    local glyph = charmap.glyphs[cell.char]
    if glyph == nil then
      error("initial grid letter 0x" .. string.format("%04X", cell.char) .. " has no charmap glyph", 0)
    end
    local candidates = {}
    for _, candidate in ipairs(spec.candidates) do
      candidates[#candidates + 1] = candidate
    end
    initials[index] = {
      key = spec.key,
      labelTokens = { { kind = "glyph", code = cell.char, text = glyph, raw = { cell.char } } },
      candidates = candidates,
    }
  end

  local interface = {
    categoryEmpty = tokenizeEntry(bank282, 12, "interface-bank-282"),
    tabs = {
      tokenizeEntry(bank283, 11, "interface-bank-283"),
      tokenizeEntry(bank283, 12, "interface-bank-283"),
    },
    buttons = {
      tokenizeEntry(bank284, 0, "interface-bank-284"),
      tokenizeEntry(bank284, 1, "interface-bank-284"),
      tokenizeEntry(bank284, 2, "interface-bank-284"),
    },
    prompts = {
      answer = tokenizeEntry(bank283, 6, "interface-bank-283"),
      incomplete = tokenizeEntry(bank283, 7, "interface-bank-283"),
      quit = tokenizeEntry(bank283, 8, "interface-bank-283"),
    },
    ordinary = tokenizeEntry(bank283, 0, "interface-bank-283"),
  }

  local primoWords = {}
  for _, wordId in ipairs(EasyChatSources.primoWords) do
    primoWords[#primoWords + 1] = wordId
  end
  local gridCells = {}
  for _, cell in ipairs(EasyChatSources.gridCells) do
    gridCells[#gridCells + 1] = {
      char = cell.char,
      x = cell.x,
      y = cell.y,
      up = cell.up,
      down = cell.down,
      left = cell.left,
      right = cell.right,
      belowBack = cell.belowBack,
      aboveBack = cell.aboveBack,
    }
  end
  local unionAvatars = { choices = EasyChatSources.avatarChoices, rows = {} }
  for _, row in ipairs(EasyChatSources.avatarAttributes) do
    unionAvatars.rows[#unionAvatars.rows + 1] = { spriteId = row.spriteId, classId = row.classId }
  end

  local data = {
    schema = EasyChatCache.CATALOG_SCHEMA,
    versionId = versionId,
    words = words,
    templates = templates,
    groups = groups,
    initials = initials,
    interface = interface,
    primoWords = primoWords,
    unionAvatars = unionAvatars,
    gridCells = gridCells,
  }
  local validated, schemaErr = EasyChatAssetSchema.validateCatalog(data)
  if validated == nil then
    error(schemaErr, 0)
  end
  local provenance = {
    schema = EasyChatCache.CATALOG_SCHEMA,
    cacheFormat = EasyChatCache.FORMAT,
    family = "easy-chat-data",
    versionId = versionId,
    versionRomSha1 = metadata.sha1,
    source = EasyChatSources.provenance,
    dependencies = dependencies,
  }
  local dependencyHash = Hashing.hashLua(provenance)
  provenance.dependencyHash = dependencyHash
  data.provenance = provenance
  data.dependencyHash = dependencyHash
  data.marker = EasyChatCache.dataMarker(metadata.sha1, dependencyHash)
  return data
end

---@param romFs table<string, unknown>
---@return table<string, unknown> archive
---@return string sha1
local function openGraphics(romFs)
  local Narc = require("libs.nds.src.nitro.Narc")
  local spec = EasyChatSources.graphics
  local bytes, err = romFs:readSourcePath(spec.path)
  if not bytes then
    error(err or ("word editor source archive is unavailable: " .. spec.path), 0)
  end
  local archive, narcErr = Narc.open(assert(bytes), spec.path)
  if not archive then
    error(narcErr, 0)
  end
  if archive:memberCount() ~= spec.memberCount then
    error(
      "word editor source archive has an unexpected member count: " .. spec.path .. " (" .. archive:memberCount() .. ")",
      0
    )
  end
  return archive, Hashing.sha1hex(assert(bytes))
end

---@param record unknown
---@param role string
---@return table<string, unknown> decoded record or raises
local function mustDecode(record, role)
  if record == nil then
    error("word editor source member failed to decode: " .. role, 0)
  end
  return record --[[@as table]]
end

local function _compilePresentation(romFs, versionId, data)
  checkReader(romFs, versionId)
  assert(type(data) == "table", "presentation compile reads the compiled data closure")
  local metadata = assert(romFs:metadata())
  assert(type(metadata.sha1) == "string", "ROM metadata carries its SHA-1")
  ---@type table<integer, unknown> mixed tag plus referenced-archive records
  local dependencies = { EasyChatCache.FORMAT .. ":" .. EasyChatCache.SCHEMA }

  local archive, archiveSha1 = openGraphics(romFs)
  local entries = { { path = EasyChatSources.graphics.path, sha1 = archiveSha1 } }
  dependencies[#dependencies + 1] = { role = "graphics-archive", sha1 = archiveSha1 }

  local members = {}
  for memberId = 0, 16 do
    members[memberId] = { unpackMember(archive, memberId, "member-" .. memberId) }
  end

  local function decode(kind, memberId, role)
    local record, err = G2dDecoder[kind](members[memberId][1], { label = "word-editor:" .. role })
    if not record then
      if Errors.is(err) then
        local attributed = err --[[@as Errors.Error]]
        attributed.context.role = role
        error(attributed, 0)
      end
      error(err, 0)
    end
    return record
  end

  local chars, palettes, screens = {}, {}, {}
  for _, memberId in ipairs({ 1, 3, 5, 9, 12 }) do
    chars[memberId] = decode("decodeChar", memberId, "chars-" .. memberId)
  end
  for _, memberId in ipairs({ 6, 10, 13, 16 }) do
    palettes[memberId] = decode("decodePalette", memberId, "palette-" .. memberId)
  end
  for _, memberId in ipairs({ 0, 2, 4, 11, 14, 15 }) do
    screens[memberId] = decode("decodeScreen", memberId, "screen-" .. memberId)
  end
  local cells = decode("decodeCell", 7, "cells")
  -- The cell bank's OBJ VRAM mapping mode selects the tile indexing the
  -- rasterizer must use (retail sets explicit MAIN/SUB mapping modes and
  -- loads the image mapping); resolve it from the decoded cell header
  -- once and reuse it for every sprite frame.
  local cellMapping, mappingErr = G2dDecoder.decodeCellMapping(members[7][1], { label = "word-editor:cells-mapping" })
  if cellMapping == nil then
    error(mappingErr or "word editor cell bank carries no OBJ mapping mode", 0)
  end
  local animation = decode("decodeAnimation", 8, "animation")
  if #animation.anims == 0 then
    error("word editor cursor animation carries no source sequence", 0)
  end
  if #animation.anims ~= 28 then
    error("word editor animation carries " .. #animation.anims .. " sequences; expected 28", 0)
  end

  -- Palette authority (LoadPalettes/ApplyPalette): MAIN banks 0..13
  -- arrive in member 6, SUB banks 0..2 in member 13, and slot 0 of
  -- both is replaced with one 16-color variant from member 16. Variant
  -- 0 serves ordinary composition; variant bank+1 serves sentence bank
  -- modes. Member 10 carries the OBJ palette shared by every sprite.
  local mainBase = mustDecode(palettes[6], "palette").colors
  local subBase = mustDecode(palettes[13], "palette").colors
  local variantBank = mustDecode(palettes[16], "palette").colors
  if #mainBase ~= 224 then
    error("word editor MAIN palette carries " .. #mainBase .. " colors; expected 224", 0)
  end
  if #subBase ~= 48 then
    error("word editor SUB palette carries " .. #subBase .. " colors; expected 48", 0)
  end
  if #variantBank ~= 256 then
    error("word editor variant palette carries " .. #variantBank .. " colors; expected 256", 0)
  end

  ---@param base table<integer, table<string, number>> fourteen or three bank palette
  ---@param bankCount integer banks carried by the base palette
  ---@param variantIndex integer zero-based member-16 variant
  ---@return table<string, unknown> composed palette record
  local function composedPalette(base, bankCount, variantIndex)
    local colors = {}
    for index = 1, bankCount * 16 do
      colors[index] = base[index]
    end
    local first = variantIndex * 16
    for index = 1, 16 do
      colors[index] = variantBank[first + index]
    end
    return { colors = colors }
  end

  ---@param palette table<string, unknown> composed palette record
  ---@param bank integer zero-based palette bank
  ---@param index integer zero-based color index
  ---@return table<string, integer> RGB bytes
  local function slotBytes(palette, bank, index)
    local color = assert(palette.colors[bank * 16 + index + 1], "composed palette carries the role slot")
    return { r = color.r, g = color.g, b = color.b }
  end

  ---@param palette table<string, unknown> composed palette record
  ---@param bank integer zero-based palette bank
  ---@param foreground integer
  ---@param shadow integer
  ---@param background integer
  ---@param transparent boolean? background is the transparent index
  ---@return table<string, unknown> color triple with byte RGB and alpha
  local function roleTriple(palette, bank, foreground, shadow, background, transparent)
    local fill = slotBytes(palette, bank, background)
    fill.a = transparent and 0 or 1
    return {
      foreground = slotBytes(palette, bank, foreground),
      shadow = slotBytes(palette, bank, shadow),
      background = fill,
    }
  end

  local assets = {}
  local stagedByContent = {}

  ---@param key string stable semantic file stem
  ---@param width integer
  ---@param height integer
  ---@param pixels string RGBA bytes
  ---@return table<string, unknown> staged layer record
  local function stageLayer(key, width, height, pixels)
    local digest = Hashing.sha1hex(width .. "x" .. height .. ":" .. pixels)
    local known = stagedByContent[digest]
    if known ~= nil then
      return { image = known, width = width, height = height }
    end
    local path = EasyChatCache.assetDir() .. "/" .. key .. "-" .. digest:sub(1, 12) .. ".g4im"
    assets[path] = RasterEncoder.encode(width, height, pixels)
    stagedByContent[digest] = path
    return { image = path, width = width, height = height }
  end

  ---@param screen table<string, unknown> decoded source screen
  ---@param tileX integer zero-based left tile
  ---@param tileY integer zero-based top tile
  ---@param tileW integer tile columns
  ---@param tileH integer tile rows
  ---@return table<integer, table<string, unknown>> copied entries
  local function sliceEntries(screen, tileX, tileY, tileW, tileH)
    local columns = screen.width / 8
    if tileX < 0 or tileY < 0 or tileX + tileW > columns or tileY + tileH > screen.height / 8 then
      error(
        "word editor source rect ("
          .. tileX
          .. ","
          .. tileY
          .. ","
          .. tileW
          .. ","
          .. tileH
          .. ") exceeds its screen "
          .. screen.width
          .. "x"
          .. screen.height,
        0
      )
    end
    local out = {}
    for y = 0, tileH - 1 do
      for x = 0, tileW - 1 do
        local entry = screen.entries[(tileY + y) * columns + (tileX + x) + 1]
        out[#out + 1] = { tile = entry.tile, palette = entry.palette, flipH = entry.flipH, flipV = entry.flipV }
      end
    end
    return out
  end

  ---@param screen table<string, unknown> decoded source screen
  ---@return table<integer, table<string, unknown>> entries masked with tile 0 over the button rects
  local function maskButtonRects(screen)
    local columns = screen.width / 8
    local out = {}
    for index, entry in ipairs(screen.entries) do
      local tx = (index - 1) % columns
      local ty = math.floor((index - 1) / columns)
      local inMain = tx >= 23 and tx < 32 and ty >= 13 and ty < 20
      local inList = tx >= 24 and tx < 32 and ty >= 20 and ty < 24
      if inMain or inList then
        out[index] = { tile = 0, palette = entry.palette, flipH = false, flipV = false }
      else
        out[index] = { tile = entry.tile, palette = entry.palette, flipH = entry.flipH, flipV = entry.flipV }
      end
    end
    return out
  end

  local variants = {}
  for variantOrdinal = 1, 6 do
    local paletteVariant = variantOrdinal == 1 and 0 or variantOrdinal - 1
    local mainPalette = composedPalette(mainBase, 14, paletteVariant)
    local subPalette = composedPalette(subBase, 3, paletteVariant)
    local layers = {}
    for _, layer in ipairs(LAYER_ROLES) do
      local enginePalette = mainPalette
      if layer.role == "informationPage" or layer.role == "informationSentence" then
        enginePalette = subPalette
      end
      local source = mustDecode(screens[layer.screenMember], "screen")
      local layerEntries = source.entries
      if layer.role == "controlsSentence" then
        layerEntries = maskButtonRects(source)
      end
      local key = "layer-" .. layer.role
      if layer.role == "informationSentence" then
        key = key .. "-sub"
      end
      -- Independently staged layers stay transparent where no tile pixel
      -- is drawn (pixel value 0 is the reserved transparency slot): only
      -- the display backdrop is opaque. The renderer clears each display
      -- to its active backdrop color once, then composites the planes in
      -- source priority order, so lower layers show through.
      local rendered = G2dRasterizer.renderScreen(
        mustDecode(chars[layer.charMember], "chars"),
        enginePalette,
        { width = source.width, height = source.height, entries = layerEntries },
        { role = "word-editor.layer." .. layer.role },
        {}
      )
      local staged = stageLayer(key, rendered.width, rendered.height, rendered.pixels)
      layers[layer.role] = staged
    end
    -- Source tilemap patches (panels 890-926,983-1009): the button
    -- art on member 14 through char 1, the tab plates on member 15
    -- through char 5, each with its semantic destination. Clear
    -- records overwrite the same rect with source tile 0.
    ---@param tileEntries table<integer, table<string, unknown>>
    ---@param width integer pixel width
    ---@param height integer pixel height
    ---@param charMember integer
    ---@param palette table<string, unknown>
    ---@param key string
    ---@return table<string, unknown> staged patch record without destination
    local function stagePatch(tileEntries, width, height, charMember, palette, key)
      local rendered = G2dRasterizer.renderScreen(
        mustDecode(chars[charMember], "chars"),
        palette,
        { width = width, height = height, entries = tileEntries },
        { role = "word-editor.patch." .. key },
        {}
      )
      return stageLayer("patch-" .. key, rendered.width, rendered.height, rendered.pixels)
    end
    local buttonScreen = mustDecode(screens[14], "screen")
    local tabScreen = mustDecode(screens[15], "screen")
    ---@param sourceEntries table<integer, table<string, unknown>>
    ---@return table<integer, table<string, unknown>> tile-zeroed copy
    local function clearEntries(sourceEntries)
      local out = {}
      for index, entry in ipairs(sourceEntries) do
        out[index] = { tile = 0, palette = entry.palette, flipH = false, flipV = false }
      end
      return out
    end
    local mainSource = sliceEntries(buttonScreen, 0, 0, 9, 7)
    local listSource = sliceEntries(buttonScreen, 0, 7, 8, 4)
    local tabSelected = sliceEntries(tabScreen, 0, 6, 11, 6)
    local tabNormal = sliceEntries(tabScreen, 0, 0, 11, 6)
    local mainButtons = stagePatch(mainSource, 72, 56, 1, mainPalette, "main-buttons")
    mainButtons.x, mainButtons.y = 184, 104
    local mainButtonsClear = stagePatch(clearEntries(mainSource), 72, 56, 1, mainPalette, "main-buttons-clear")
    mainButtonsClear.x, mainButtonsClear.y = 184, 104
    local listButton = stagePatch(listSource, 64, 32, 1, mainPalette, "list-button")
    listButton.x, listButton.y = 192, 160
    local listButtonClear = stagePatch(clearEntries(listSource), 64, 32, 1, mainPalette, "list-button-clear")
    listButtonClear.x, listButtonClear.y = 192, 160
    local groupSelected = stagePatch(tabSelected, 88, 48, 5, mainPalette, "tab-selected")
    groupSelected.x, groupSelected.y = 16, 0
    local abcSelected = stagePatch(tabSelected, 88, 48, 5, mainPalette, "tab-selected")
    abcSelected.x, abcSelected.y = 152, 0
    local groupNormal = stagePatch(tabNormal, 88, 48, 5, mainPalette, "tab-normal")
    groupNormal.x, groupNormal.y = 16, 0
    local abcNormal = stagePatch(tabNormal, 88, 48, 5, mainPalette, "tab-normal")
    abcNormal.x, abcNormal.y = 152, 0
    local objPalette = mustDecode(palettes[10], "palette")
    local colors = {
      controlsBackdrop = slotBytes(mainPalette, 0, 0),
      informationBackdrop = slotBytes(subPalette, 0, 0),
      sentenceFill = slotBytes(mainPalette, 0, 13),
      slotFill = slotBytes(mainPalette, 0, 14),
      literal = roleTriple(mainPalette, 0, 3, 4, 13, false),
      word = roleTriple(mainPalette, 0, 5, 6, 14, false),
      instruction = roleTriple(mainPalette, 11, 1, 2, 9, false),
      buttons = roleTriple(mainPalette, 13, 3, 1, 14, false),
      categoryEnabled = roleTriple(mainPalette, 11, 1, 2, 15, false),
      categoryDisabled = roleTriple(mainPalette, 11, 3, 4, 15, false),
      listWord = roleTriple(mainPalette, 12, 1, 2, 0, true),
      tab = roleTriple(objPalette, 0, 14, 15, 0, true),
    }
    variants[variantOrdinal] = {
      layers = layers,
      patches = {
        mainButtons = mainButtons,
        mainButtonsClear = mainButtonsClear,
        listButton = listButton,
        listButtonClear = listButtonClear,
        groupSelected = groupSelected,
        groupNormal = groupNormal,
        abcSelected = abcSelected,
        abcNormal = abcNormal,
      },
      colors = colors,
    }
  end

  -- Semantic sprite sequences: only the roles the current source
  -- paths draw reach the manifest. Frames keep the decoded
  -- transformed dimensions and the signed anchor offset
  -- renderAnimationFrame returns; a source empty cell stays a
  -- legitimate 1x1 transparent frame.
  local sequences = {}
  for animationId, sourceSequence in ipairs(animation.anims) do
    local role = SEQUENCE_ROLES[animationId - 1]
    if role ~= nil then
      if type(sourceSequence.playMode) ~= "string" or sourceSequence.playMode == "" then
        error("word editor sequence " .. role .. " names no playback mode", 0)
      end
      local frames = {}
      for frameIndex, frame in ipairs(sourceSequence.frames) do
        if type(frame.duration) ~= "number" or frame.duration <= 0 or frame.duration % 1 ~= 0 then
          error("word editor sequence carries non-integral frame timing", 0)
        end
        local cell = type(frame.cell) == "number" and cells.cells[frame.cell + 1] or nil
        local width, height, pixels, offsetX, offsetY = 1, 1, string.char(0, 0, 0, 0), 0, 0
        if cell == nil or type(cell.objs) ~= "table" or #cell.objs > 0 then
          local rendered = G2dRasterizer.renderAnimationFrame(
            mustDecode(chars[9], "chars"),
            mustDecode(palettes[10], "palette"),
            cells,
            sourceSequence,
            frameIndex,
            { role = "word-editor.sequence." .. role, frame = frameIndex - 1 },
            nil,
            cellMapping
          )
          width, height, pixels = rendered.width, rendered.height, rendered.pixels
          offsetX, offsetY = rendered.offset.x, rendered.offset.y
        end
        local staged = stageLayer("sprite-" .. role, width, height, pixels)
        frames[frameIndex] = {
          image = staged.image,
          width = width,
          height = height,
          duration = frame.duration,
          offsetX = offsetX,
          offsetY = offsetY,
        }
      end
      sequences[role] = {
        playMode = sourceSequence.playMode,
        loopStartFrameIdx = sourceSequence.loopStartFrameIdx,
        frames = frames,
      }
    end
  end

  local manifest = {
    schema = EasyChatCache.SCHEMA,
    versionId = versionId,
    variants = variants,
    sequences = sequences,
  }
  local validated, schemaErr = EasyChatAssetSchema.validateManifest(manifest)
  if validated == nil then
    error(schemaErr, 0)
  end
  for _, path in ipairs(EasyChatCache.referencedPaths(manifest)) do
    if assets[path] == nil then
      error("word editor bundle is missing referenced asset " .. path, 0)
    end
  end
  local provenance = {
    schema = EasyChatCache.SCHEMA,
    cacheFormat = EasyChatCache.FORMAT,
    family = "easy-chat",
    versionId = versionId,
    versionRomSha1 = metadata.sha1,
    source = EasyChatSources.provenance,
    entries = entries,
    dependencies = dependencies,
  }
  local dependencyHash = Hashing.hashLua(provenance)
  provenance.dependencyHash = dependencyHash
  return {
    manifest = manifest,
    assets = assets,
    files = assets,
    provenance = provenance,
    dependencyHash = dependencyHash,
    marker = EasyChatCache.marker(metadata.sha1, dependencyHash),
  }
end

---@param romFs table<string, unknown> RomFs-shaped source filesystem
---@param versionId string
---@param monCatalog table<string, unknown> resolved mon catalog for the species join
---@return table<string, unknown>|nil bundle
---@return Errors.Error?
function EasyChatCompiler.compileData(romFs, versionId, monCatalog)
  local ok, result = xpcall(_compileData, function(err)
    if Errors.is(err) then
      return err
    end
    return { raw = err, trace = debug.traceback("", 2) }
  end, romFs, versionId, monCatalog)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result --[[@as Errors.Error]]
  end
  if type(result) == "table" then
    return nil, result.raw
  end
  return nil, result
end

---@param romFs table<string, unknown> RomFs-shaped source filesystem
---@param versionId string
---@param data table<string, unknown> compiled data bundle
---@return table<string, unknown>|nil bundle
---@return Errors.Error?
function EasyChatCompiler.compilePresentation(romFs, versionId, data)
  local ok, result = xpcall(_compilePresentation, function(err)
    if Errors.is(err) then
      return err
    end
    return { raw = err, trace = debug.traceback("", 2) }
  end, romFs, versionId, data)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result --[[@as Errors.Error]]
  end
  if type(result) == "table" then
    return nil, result.raw
  end
  return nil, result
end

return EasyChatCompiler
