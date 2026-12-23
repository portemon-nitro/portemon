-- Easy Chat recipe: the semantic data catalog is the native

local EasyChatCache = require("libs.assets.src.EasyChatCache")
local EasyChatAssetSchema = require("libs.assets.src.EasyChatAssetSchema")
local EasyChatSources = require("romdump.src.config.EasyChatSources")

local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral
local martMessageCharmap = require("romdump.src.build.recipes.menus.Mart").martMessageCharmap

-- Easy Chat recipe: the semantic data catalog is the native
-- hgss.easy_chat_data domain operation (dictionary/word/template
-- extraction joined to the typed mon-catalog result); the editor
-- presentation is generic G2D leaves under one emit.bundle root.
-- Variant palettes compose the member-16 slot replacement through
-- the screen palette overlay; content-addressed pixels_file leaves
-- publish at the staged paths the Lua finalize deduplicates in
-- source staging order. buildEasyChatFinalize assembles the
-- manifest, provenance and marker in Lua.
local EASY_CHAT_PATCHES = {
  {
    key = "mainButtons",
    stem = "patch-main-buttons",
    screenMember = 14,
    charMember = 1,
    region = { x = 0, y = 0, widthTiles = 9, heightTiles = 7 },
    x = 184,
    y = 104,
  },
  {
    key = "listButton",
    stem = "patch-list-button",
    screenMember = 14,
    charMember = 1,
    region = { x = 0, y = 7, widthTiles = 8, heightTiles = 4 },
    x = 192,
    y = 160,
  },
  {
    key = "tabSelected",
    stem = "patch-tab-selected",
    screenMember = 15,
    charMember = 5,
    region = { x = 0, y = 6, widthTiles = 11, heightTiles = 6 },
  },
  {
    key = "tabNormal",
    stem = "patch-tab-normal",
    screenMember = 15,
    charMember = 5,
    region = { x = 0, y = 0, widthTiles = 11, heightTiles = 6 },
  },
}

local function easyChatLeafNames()
  local names = {}
  local function add(name)
    names[#names + 1] = name
  end
  for variant = 1, 6 do
    for _, layer in ipairs(EasyChatSources.presentation.layers) do
      add("easy-chat.layer-" .. layer.role .. "-v" .. variant)
    end
    for _, patch in ipairs(EASY_CHAT_PATCHES) do
      add("easy-chat.patch-" .. patch.key .. "-v" .. variant)
    end
  end
  add("easy-chat.palette-variants")
  add("easy-chat.palette-main")
  add("easy-chat.palette-obj")
  for _, selection in ipairs(EasyChatSources.presentation.sequences) do
    add("easy-chat.sequence-" .. selection.role)
  end
  add("easy-chat.animation-metadata")
  add("easy-chat.source-facts")
  return names
end

local function easyChatGroupWords(raw)
  local wordIds = {}
  local cursor = 1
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
  return wordIds
end

local function easyChatFamilies(version)
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local graphicsPath = EasyChatSources.graphics.path
  local compressed = {}
  for _, memberId in ipairs(EasyChatSources.presentation.compressedMembers) do
    compressed[memberId] = true
  end
  local function member(memberId)
    local ref = { kind = "narc_member", path = graphicsPath, memberId = memberId, lz10 = "auto" }
    if compressed[memberId] then
      ref.lz10 = true
    end
    return ref
  end

  do
    local groups = {}
    for _, spec in ipairs(EasyChatSources.groups) do
      groups[#groups + 1] = { key = spec.key, wordIds = easyChatGroupWords(spec.words) }
    end
    local initials = {}
    for _, spec in ipairs(EasyChatSources.initials) do
      local candidates = {}
      for _, candidate in ipairs(spec.candidates) do
        candidates[#candidates + 1] = candidate
      end
      initials[#initials + 1] = { key = spec.key, candidates = candidates }
    end
    local avatarRows = {}
    for _, row in ipairs(EasyChatSources.avatarAttributes) do
      avatarRows[#avatarRows + 1] = { spriteId = row.spriteId, classId = row.classId }
    end
    add({
      name = "easy-chat-data",
      operation = "hgss.easy_chat_data",
      sources = {
        messages = { kind = "rom_file", path = "a/0/2/7" },
      },
      parameters = {
        versionId = version.id,
        cacheFormat = EasyChatCache.FORMAT,
        catalogSchema = EasyChatCache.CATALOG_SCHEMA,
        provenanceSource = EasyChatSources.provenance,
        charmap = martMessageCharmap(),
        wordBanks = EasyChatSources.wordBanks,
        templateBanks = EasyChatSources.logicalTemplateBanks,
        templateMessages = 20,
        interfaceBanks = { 282, 283, 284 },
        groupLabelBank = 282,
        categoryEmpty = { bankId = 282, messageId = 12 },
        tabs = {
          { bankId = 283, messageId = 11 },
          { bankId = 283, messageId = 12 },
        },
        buttons = {
          { bankId = 284, messageId = 0 },
          { bankId = 284, messageId = 1 },
          { bankId = 284, messageId = 2 },
        },
        promptAnswer = { bankId = 283, messageId = 6 },
        promptIncomplete = { bankId = 283, messageId = 7 },
        promptQuit = { bankId = 283, messageId = 8 },
        ordinary = { bankId = 283, messageId = 0 },
        greetingBase = EasyChatSources.greetingBase,
        greetingCount = EasyChatSources.greetingCount,
        trendyBase = EasyChatSources.trendyBase,
        trendyCount = EasyChatSources.trendyCount,
        seenMaxWordId = EasyChatSources.seenMaxWordId,
        gameClearMaxWordId = EasyChatSources.gameClearMaxWordId,
        groups = groups,
        initials = initials,
        gridCells = EasyChatSources.gridCells,
        primoWords = EasyChatSources.primoWords,
        avatarChoices = EasyChatSources.avatarChoices,
        avatarRows = avatarRows,
      },
      outputs = {
        catalog = { kind = "file", path = EasyChatCache.catalogPath() },
        provenance = { kind = "file", path = EasyChatCache.provenancePath("data") },
        marker = { kind = "file", path = EasyChatCache.dataMarkerPath() },
      },
      size = "normal",
    })
  end

  local function variantParameters(variant, edits, region, layout)
    local parameters = {
      transparentZero = true,
      backdrop = false,
      pixelsSha1 = true,
      paletteCopies = {
        { destBank = 0, sourceBank = variant - 1, fromState = true },
      },
    }
    if edits ~= nil then
      parameters.edits = edits
    end
    if region ~= nil then
      parameters.region = region
    end
    if layout ~= nil then
      parameters.layout = layout
    end
    return parameters
  end

  local function maskedButtonEdits()
    local edits = {}
    for ty = 13, 19 do
      for tx = 23, 31 do
        edits[#edits + 1] = { index = ty * 32 + tx, tile = 0, flipH = false, flipV = false }
      end
    end
    for ty = 20, 23 do
      for tx = 24, 31 do
        edits[#edits + 1] = { index = ty * 32 + tx, tile = 0, flipH = false, flipV = false }
      end
    end
    return edits
  end

  for variant = 1, 6 do
    for _, layer in ipairs(EasyChatSources.presentation.layers) do
      local stem = "layer-" .. layer.role
      if layer.role == "informationSentence" then
        stem = stem .. "-sub"
      end
      add({
        name = "easy-chat.layer-" .. layer.role .. "-v" .. variant,
        operation = "nitro.g2d.screen",
        sources = {
          character = member(layer.charMember),
          palette = member(layer.engine == "sub" and 13 or 6),
          paletteOverlay = member(16),
          screen = member(layer.screenMember),
        },
        parameters = variantParameters(
          variant,
          layer.role == "controlsSentence" and maskedButtonEdits() or nil,
          nil,
          layer.layout
        ),
        outputs = {
          image = {
            kind = "pixels_file",
            directory = EasyChatCache.assetDir() .. "/",
            stem = stem,
            suffix = ".g4im",
          },
        },
        size = "normal",
      })
    end
    for _, patch in ipairs(EASY_CHAT_PATCHES) do
      add({
        name = "easy-chat.patch-" .. patch.key .. "-v" .. variant,
        operation = "nitro.g2d.screen",
        sources = {
          character = member(patch.charMember),
          palette = member(6),
          paletteOverlay = member(16),
          screen = member(patch.screenMember),
        },
        parameters = variantParameters(variant, nil, patch.region),
        outputs = {
          image = {
            kind = "pixels_file",
            directory = EasyChatCache.assetDir() .. "/",
            stem = patch.stem,
            suffix = ".g4im",
          },
        },
        size = "normal",
      })
    end
  end

  add({
    name = "easy-chat.palette-variants",
    operation = "nitro.g2d.palette",
    sources = { palette = member(16) },
    parameters = { banks = { 0, 1, 2, 3, 4, 5 } },
    outputs = {},
    size = "normal",
  })
  add({
    name = "easy-chat.palette-main",
    operation = "nitro.g2d.palette",
    sources = { palette = member(6) },
    parameters = { banks = { 11, 12, 13 } },
    outputs = {},
    size = "normal",
  })
  add({
    name = "easy-chat.palette-obj",
    operation = "nitro.g2d.palette",
    sources = { palette = member(10) },
    parameters = { banks = { 0 } },
    outputs = {},
    size = "normal",
  })

  for _, selection in ipairs(EasyChatSources.presentation.sequences) do
    add({
      name = "easy-chat.sequence-" .. selection.role,
      operation = "nitro.g2d.animation",
      sources = {
        character = member(9),
        palette = member(10),
        cells = member(7),
        animation = member(8),
      },
      parameters = {
        sequenceId = selection.sequenceId,
        emptyCell = "transparent_pixel",
        pixelsSha1 = true,
      },
      outputs = {
        frames = {
          kind = "pixels_file",
          directory = EasyChatCache.assetDir() .. "/",
          stem = "sprite-" .. selection.role,
          suffix = ".g4im",
        },
      },
      size = "normal",
    })
  end

  add({
    name = "easy-chat.animation-metadata",
    operation = "nitro.g2d.animation_metadata",
    sources = { animation = member(8) },
    parameters = {},
    outputs = {},
    size = "normal",
  })
  add({
    name = "easy-chat.source-facts",
    operation = "hgss.source_facts",
    sources = {},
    parameters = {
      facts = {
        {
          role = "graphics-archive",
          source = { kind = "rom_file", path = graphicsPath },
        },
      },
    },
    outputs = {},
    size = "normal",
  })
  add({
    name = "easy-chat",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = EasyChatCache.manifestPath() },
      provenance = { kind = "file", path = EasyChatCache.provenancePath("presentation") },
      marker = { kind = "file", path = EasyChatCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

local function buildEasyChatFinalize(results, romSha1, versionId)
  local function resultOf(name)
    return assert(results[name], "easy-chat finalize needs adopted results for " .. name)
  end
  local Hashing = require("romdump.src.build.Hashing")

  local metadata = resultOf("easy-chat.animation-metadata")
  assert(
    #metadata.sequences == EasyChatSources.presentation.sequenceCount,
    "word editor animation carries "
      .. #metadata.sequences
      .. " sequences; expected "
      .. EasyChatSources.presentation.sequenceCount
  )

  local stagedByContent = {}
  local function stagedImage(result)
    local key = result.width
      .. "x"
      .. result.height
      .. ":"
      .. assert(result.pixelsSha1, "easy-chat leaf result carries its pixel hash")
    local known = stagedByContent[key]
    if known ~= nil then
      return known
    end
    stagedByContent[key] = result.path
    return result.path
  end

  local function paletteMap(name)
    local map = {}
    for _, entry in ipairs(resultOf(name).entries) do
      map[entry.bank .. ":" .. (entry.index - entry.bank * 16)] = entry
    end
    return map
  end
  local variantColors = paletteMap("easy-chat.palette-variants")
  local mainColors = paletteMap("easy-chat.palette-main")
  local objColors = paletteMap("easy-chat.palette-obj")

  local function rgb(entry)
    return { r = entry.r, g = entry.g, b = entry.b }
  end
  local function slot(map, bank, index)
    return assert(map[bank .. ":" .. index], "easy-chat palette slot is missing")
  end
  local function triple(map, bank, foreground, shadow, background, transparent)
    local fill = rgb(slot(map, bank, background))
    fill.a = transparent and 0 or 1
    return {
      foreground = rgb(slot(map, bank, foreground)),
      shadow = rgb(slot(map, bank, shadow)),
      background = fill,
    }
  end

  local variants = {}
  for variant = 1, 6 do
    local layers = {}
    for _, layer in ipairs(EasyChatSources.presentation.layers) do
      local result = resultOf("easy-chat.layer-" .. layer.role .. "-v" .. variant)
      layers[layer.role] = { image = stagedImage(result), width = result.width, height = result.height }
    end
    local function patchRecord(leafName, x, y)
      local result = resultOf(leafName)
      return {
        image = stagedImage(result),
        width = result.width,
        height = result.height,
        x = x,
        y = y,
      }
    end
    local mainButtonsPatch = patchRecord("easy-chat.patch-mainButtons-v" .. variant, 184, 104)
    local listButtonPatch = patchRecord("easy-chat.patch-listButton-v" .. variant, 192, 160)
    local groupSelected = patchRecord("easy-chat.patch-tabSelected-v" .. variant, 16, 0)
    local abcSelected = patchRecord("easy-chat.patch-tabSelected-v" .. variant, 152, 0)
    local groupNormal = patchRecord("easy-chat.patch-tabNormal-v" .. variant, 16, 0)
    local abcNormal = patchRecord("easy-chat.patch-tabNormal-v" .. variant, 152, 0)
    local variantBank = variant - 1
    local function variantSlot(index)
      return slot(variantColors, variantBank, index)
    end
    local colors = {
      controlsBackdrop = rgb(variantSlot(0)),
      informationBackdrop = rgb(variantSlot(0)),
      sentenceFill = rgb(variantSlot(13)),
      slotFill = rgb(variantSlot(14)),
      literal = triple(variantColors, variantBank, 3, 4, 13, false),
      word = triple(variantColors, variantBank, 5, 6, 14, false),
      instruction = triple(mainColors, 11, 1, 2, 9, false),
      buttons = triple(mainColors, 13, 3, 1, 14, false),
      categoryEnabled = triple(mainColors, 11, 1, 2, 15, false),
      categoryDisabled = triple(mainColors, 11, 3, 4, 15, false),
      listWord = triple(mainColors, 12, 1, 2, 0, true),
      tab = triple(objColors, 0, 14, 15, 0, true),
    }
    variants[variant] = {
      layers = layers,
      patches = {
        mainButtons = mainButtonsPatch,
        listButton = listButtonPatch,
        groupSelected = groupSelected,
        groupNormal = groupNormal,
        abcSelected = abcSelected,
        abcNormal = abcNormal,
      },
      colors = colors,
    }
  end

  local sequences = {}
  for _, selection in ipairs(EasyChatSources.presentation.sequences) do
    local result = resultOf("easy-chat.sequence-" .. selection.role)
    assert(
      type(result.playMode) == "string" and result.playMode ~= "",
      "word editor sequence " .. selection.role .. " names no playback mode"
    )
    local frames = {}
    for index, frame in ipairs(result.frames) do
      assert(
        type(frame.duration) == "number" and frame.duration > 0 and frame.duration % 1 == 0,
        "word editor sequence carries non-integral frame timing"
      )
      frames[index] = {
        image = stagedImage(frame),
        width = frame.width,
        height = frame.height,
        duration = frame.duration,
        offsetX = frame.emptyCell and 0 or frame.originX,
        offsetY = frame.emptyCell and 0 or frame.originY,
      }
    end
    sequences[selection.role] = {
      playMode = result.playMode,
      loopStartFrameIdx = result.loopStartFrameIdx,
      frames = frames,
    }
  end

  local manifest = {
    schema = EasyChatCache.SCHEMA,
    versionId = versionId,
    variants = variants,
    sequences = sequences,
  }
  local validated, schemaErr = EasyChatAssetSchema.validateManifest(manifest)
  assert(validated ~= nil, "easy-chat manifest is invalid: " .. tostring(schemaErr))

  local archiveSha1
  for _, fact in ipairs(resultOf("easy-chat.source-facts").facts) do
    if fact.role == "graphics-archive" then
      archiveSha1 = fact.sha1
    end
  end
  archiveSha1 = assert(archiveSha1, "easy-chat graphics archive fact is missing")
  local provenance = {
    schema = EasyChatCache.SCHEMA,
    cacheFormat = EasyChatCache.FORMAT,
    family = "easy-chat",
    versionId = manifest.versionId,
    versionRomSha1 = romSha1,
    source = EasyChatSources.provenance,
    entries = { { path = EasyChatSources.graphics.path, sha1 = archiveSha1 } },
    dependencies = {
      EasyChatCache.FORMAT .. ":" .. EasyChatCache.SCHEMA,
      { role = "graphics-archive", sha1 = archiveSha1 },
    },
  }
  local dependencyHash = Hashing.hashLua(provenance)
  provenance.dependencyHash = dependencyHash
  local marker = EasyChatCache.marker(romSha1, dependencyHash)
  local references = EasyChatCache.referencedPaths(manifest)
  return {
    records = {
      { role = "manifest", kind = "lua", value = martLiteral(manifest) },
      { role = "marker", kind = "bytes", value = marker },
      { role = "provenance", kind = "lua", value = martLiteral(provenance) },
    },
    references = references,
  }
end

return {
  families = easyChatFamilies,
  buildEasyChatFinalize = buildEasyChatFinalize,
  easyChatLeafNames = easyChatLeafNames,
}
