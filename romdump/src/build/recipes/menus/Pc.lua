-- PC recipe: Lua-owned composition over generic operations. Screen,

local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldMessages = require("romdump.src.config.FieldMessages")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local PcCache = require("libs.assets.src.PcCache")
local PcSources = require("romdump.src.config.PcSources")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral

-- PC recipe: Lua-owned composition over generic operations. Screen,
-- tile, cell, animation, palette, message and source-fact leaves publish
-- the images and compact projections buildPcFinalize consumes to
-- assemble the manifest, provenance and marker emitted by the
-- emit.bundle root. The field-font/items/mon-catalog plan edges are
-- preserved exactly; no adopted bytes are read.

local function pcMember(path, memberId)
  return { kind = "narc_member", path = path, memberId = memberId, lz10 = "auto" }
end

local function pcArchivePath(key)
  return PcSources.archives[key].path
end

-- Screen leaves in metrics order: the metrics leaf renders the same
-- screen layers to project each image size the manifest visuals carry.
local function pcScreenSpecs()
  local specs = {}
  local function add(spec)
    specs[#specs + 1] = spec
  end
  local storage = pcArchivePath("storage")
  for _, role in ipairs(PcSources.storageUiRoles) do
    local members = PcSources.storageUiMembers[role]
    add({
      leaf = "pc.screen-storage-" .. role,
      image = "storage-" .. role,
      path = storage,
      character = members.character,
      palette = members.palette,
      screen = members.screen,
      backdrop = false,
    })
  end
  add({
    leaf = "pc.screen-storage-base",
    image = "storage-base",
    path = storage,
    character = PcSources.storageBaseMembers.character,
    palette = PcSources.storageBaseMembers.palette,
    screen = PcSources.storageBaseMembers.screen,
    backdrop = true,
  })
  for _, wallpaperId in ipairs(PcSources.wallpaperIds) do
    local ordinal = PcSources.geometry.wallpaperArtOrdinals(wallpaperId)
    add({
      leaf = "pc.screen-wallpaper-" .. wallpaperId,
      image = "wallpaper-" .. wallpaperId,
      path = storage,
      character = PcSources.wallpaperMembers.characterBase + ordinal,
      palette = PcSources.wallpaperMembers.paletteBase + ordinal,
      screen = PcSources.wallpaperMembers.screen,
      backdrop = false,
    })
  end
  local stationery = pcArchivePath("stationery")
  for _, stationeryType in ipairs(PcSources.stationeryTypes) do
    add({
      leaf = "pc.screen-stationery-" .. stationeryType,
      image = "stationery-" .. stationeryType,
      path = stationery,
      character = PcSources.stationeryMembers.characterBase + stationeryType,
      palette = PcSources.stationeryMembers.paletteBase + stationeryType,
      screen = PcSources.stationeryMembers.screenBase + stationeryType,
      backdrop = false,
    })
  end
  local mailbox = pcArchivePath("mailbox")
  local mailboxMembers = PcSources.mailboxBackground
  add({
    leaf = "pc.screen-mailbox-main",
    image = "mailbox-background",
    path = mailbox,
    character = mailboxMembers.character,
    palette = mailboxMembers.palette,
    screen = mailboxMembers.screen,
    backdrop = false,
  })
  for _, role in ipairs(PcSources.mailboxLoaderRoles.ov103_021ECC1C) do
    if role.screen ~= nil and role.palette ~= nil and role.role ~= mailboxMembers.role then
      add({
        leaf = "pc.screen-mailbox-" .. role.role,
        image = "mailbox-" .. role.role,
        path = mailbox,
        character = role.character,
        palette = role.palette,
        screen = role.screen,
        backdrop = false,
      })
    end
  end
  local prompt = pcArchivePath("touch_subwindow")
  for _, button in ipairs(PcSources.storageYesNo.buttons) do
    add({
      leaf = "pc.screen-yesno-" .. button.key,
      image = "storage-yesno-" .. button.key,
      path = prompt,
      character = PcSources.storageYesNo.charMember,
      palette = PcSources.storageYesNo.paletteMember,
      screen = button.screen,
      backdrop = false,
      paletteBank = button.paletteBank,
    })
  end
  local photo = pcArchivePath("photoAlbum")
  for _, background in ipairs(PcSources.photoAlbumBackgrounds) do
    add({
      leaf = "pc.screen-photo-" .. background.role,
      image = "photo-album-" .. background.role,
      path = photo,
      character = background.character,
      palette = background.palette,
      screen = background.screen,
      backdrop = false,
    })
  end
  local captureViewfinder = PcSources.photoCaptureViewfinder
  add({
    leaf = "pc.screen-photo-capture-viewfinder",
    image = "photo-capture-viewfinder",
    path = pcArchivePath("viewfinder"),
    character = captureViewfinder.character,
    palette = captureViewfinder.palette,
    screen = captureViewfinder.screen,
    backdrop = false,
    region = { x = 0, y = 0, widthTiles = 32, heightTiles = 24 },
  })
  local captureIdle = PcSources.photoCaptureIdleChoice
  add({
    leaf = "pc.screen-photo-capture-idle-choice",
    image = "photo-capture-idle-choice",
    path = pcArchivePath("touchChoice"),
    character = captureIdle.character,
    palette = captureIdle.palette,
    screen = captureIdle.screen,
    backdrop = false,
    region = { x = 0, y = 0, widthTiles = 32, heightTiles = 24 },
  })
  return specs
end

local function pcScreenLayer(spec)
  local layer = {
    kind = "screen",
    character = pcMember(spec.path, spec.character),
    palette = pcMember(spec.path, spec.palette),
    screen = pcMember(spec.path, spec.screen),
    transparentZero = true,
    backdrop = spec.backdrop,
  }
  if spec.paletteBank ~= nil then
    layer.paletteBank = spec.paletteBank
  end
  return layer
end

local function pcCharmap()
  local charmap = require("romdump.src.catalog.hgss.charmap")
  local glyphs = {}
  for code, text in pairs(charmap.glyphs) do
    glyphs[#glyphs + 1] = { id = code, value = text }
  end
  table.sort(glyphs, function(left, right)
    return left.id < right.id
  end)
  local controls = {}
  for code, name in pairs(FieldMessageText.controlNames) do
    controls[#controls + 1] = { id = code, value = name }
  end
  table.sort(controls, function(left, right)
    return left.id < right.id
  end)
  return { schema = 1, glyphs = glyphs, controlNames = controls }
end

-- Reconstructs the oracle tokenizer records (with raw code units) from
-- one normalized message_entries word stream.
local function pcTokenize(words)
  local charmap = require("romdump.src.catalog.hgss.charmap")
  local tokens = {}
  local index = 1
  while index <= #words do
    local word = words[index]
    if word == 0xFFFF then
      local kind = assert(words[index + 1], "pc message token is truncated")
      if kind == 1 then
        tokens[#tokens + 1] = { kind = "eos", raw = { 0xFFFF } }
        index = index + 2
      elseif kind == 2 then
        tokens[#tokens + 1] = { kind = "line_break", raw = { 0xE000 } }
        index = index + 2
      elseif kind == 3 then
        tokens[#tokens + 1] = { kind = "prompt_break", raw = { 0x25BC } }
        index = index + 2
      elseif kind == 4 then
        tokens[#tokens + 1] = { kind = "page_break", raw = { 0x25BD } }
        index = index + 2
      elseif kind == 5 then
        local control = assert(words[index + 2], "pc message control is truncated")
        local argumentCount = assert(words[index + 3], "pc message control is truncated")
        local args, raw = {}, { 0xFFFE, control, argumentCount }
        for offset = 1, argumentCount do
          local argument = assert(words[index + 3 + offset], "pc message argument is truncated")
          args[offset] = argument
          raw[#raw + 1] = argument
        end
        tokens[#tokens + 1] = {
          kind = FieldMessageText.controlKind(control),
          control = control,
          name = FieldMessageText.controlName(control),
          args = args,
          raw = raw,
        }
        index = index + 4 + argumentCount
      elseif kind == 6 then
        local length = assert(words[index + 2], "pc trainer name is truncated")
        local raw = {}
        for offset = 2, length do
          raw[#raw + 1] = assert(words[index + 2 + offset], "pc trainer name payload is truncated")
        end
        tokens[#tokens + 1] = {
          kind = "substitution",
          control = FieldMessageText.TRNAME,
          name = "TRNAME",
          args = {},
          raw = raw,
        }
        index = index + 3 + length
      elseif kind == 7 then
        local control = assert(words[index + 2], "pc unsupported control is truncated")
        tokens[#tokens + 1] = {
          kind = "unsupported_control",
          control = control,
          args = {},
          raw = { control },
        }
        index = index + 3
      else
        error("pc message token kind is unknown: " .. tostring(kind))
      end
    else
      local text = charmap.glyphs[word]
      assert(text ~= nil, "pc message glyph is absent from the charmap")
      tokens[#tokens + 1] = { kind = "glyph", code = word, text = text, raw = { word } }
      index = index + 1
    end
  end
  return tokens
end

local function pcFamilies(version)
  local assetDir = PcCache.assetDir()
  local storage = pcArchivePath("storage")
  local mailbox = pcArchivePath("mailbox")
  local stationery = pcArchivePath("stationery")
  local photo = pcArchivePath("photoAlbum")
  local font = pcArchivePath("font")
  local messagesArchive = HgssArchives.resolve("messages", version.id)
  local listMenuArchive = HgssArchives.resolve("sbox_gra", version.id)
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function member(path, memberId)
    return pcMember(path, memberId)
  end
  local function imagePath(imageName)
    return assetDir .. "/" .. imageName .. ".g4im"
  end

  -- Screens.
  local specs = pcScreenSpecs()
  local metricsImages = {}
  for _, spec in ipairs(specs) do
    local parameters = { transparentZero = true, backdrop = spec.backdrop }
    if spec.paletteBank ~= nil then
      parameters.paletteBank = spec.paletteBank
    end
    if spec.region ~= nil then
      parameters.region = spec.region
    end
    add({
      name = spec.leaf,
      operation = "nitro.g2d.screen",
      sources = {
        character = member(spec.path, spec.character),
        palette = member(spec.path, spec.palette),
        screen = member(spec.path, spec.screen),
      },
      parameters = parameters,
      outputs = { image = { kind = "file", path = imagePath(spec.image) } },
      size = "normal",
    })
    metricsImages[#metricsImages + 1] = pcScreenLayer(spec)
  end
  add({
    name = "pc.metrics-screens",
    operation = "raster.metrics",
    sources = {},
    parameters = { images = metricsImages },
    outputs = {},
    size = "normal",
  })

  -- Tile grids: window frames (byte-offset first tile), info glyphs,
  -- marking tiles and the wallpaper gap fill.
  local function tileGridLeaf(name, path, character, palette, first, columns, rows, paletteBank, imageName, recolor)
    local parameters = { columns = columns, rows = rows, paletteBank = paletteBank }
    if first.byteOffset ~= nil then
      parameters.firstTileByteOffset = first.byteOffset
    else
      parameters.firstTile = first.tile
    end
    if recolor ~= nil then
      parameters.paletteRecolor = recolor
    end
    add({
      name = name,
      operation = "nitro.g2d.tile_grid",
      sources = { character = member(path, character), palette = member(path, palette) },
      parameters = parameters,
      outputs = { image = { kind = "file", path = imagePath(imageName) } },
      size = "normal",
    })
  end
  local windowFrames = PcSources.storageWindowFrames
  for _, styleName in ipairs({ "standard", "accent" }) do
    for bank = 0, windowFrames.paletteBankCount - 1 do
      tileGridLeaf(
        "pc.tiles-window-frame-" .. styleName .. "-" .. bank,
        storage,
        windowFrames.character,
        windowFrames.palette,
        { byteOffset = windowFrames.styles[styleName].characterByteOffset },
        windowFrames.tileCount,
        1,
        bank,
        "storage-window-frame-" .. styleName .. "-palette-" .. bank
      )
    end
  end
  local infoGlyphs = PcSources.storageInfoGlyphs
  local infoRoles = {}
  for role in pairs(infoGlyphs.tiles) do
    infoRoles[#infoRoles + 1] = role
  end
  table.sort(infoRoles)
  for _, role in ipairs(infoRoles) do
    local tiles = infoGlyphs.tiles[role]
    tileGridLeaf(
      "pc.tiles-info-" .. role,
      font,
      infoGlyphs.character,
      infoGlyphs.palette,
      { tile = tiles[1] },
      tiles[2],
      1,
      infoGlyphs.paletteBank,
      "storage-info-" .. role
    )
  end
  local function markingLeaves(source, leafPrefix, imagePrefix)
    for bit = 0, source.count - 1 do
      tileGridLeaf(
        leafPrefix .. bit .. "-clear",
        storage,
        source.character,
        source.palette,
        { tile = source.clearTileBase + bit },
        1,
        1,
        source.paletteBank,
        imagePrefix .. "-" .. bit .. "-clear"
      )
      tileGridLeaf(
        leafPrefix .. bit .. "-set",
        storage,
        source.character,
        source.palette,
        { tile = source.setTileBase + bit },
        1,
        1,
        source.paletteBank,
        imagePrefix .. "-" .. bit .. "-set"
      )
    end
  end
  markingLeaves(PcSources.storagePanelMarkings, "pc.tiles-panel-marking-", "storage-panel-marking")
  markingLeaves(PcSources.storageMarkings, "pc.tiles-marking-", "storage-marking")

  -- Explicit tile arrangements: plates and the wallpaper gap fill.
  local function tilesLeaf(name, path, character, palette, widthTiles, heightTiles, entries, imageName)
    add({
      name = name,
      operation = "nitro.g2d.tiles",
      sources = { character = member(path, character), palette = member(path, palette) },
      parameters = { widthTiles = widthTiles, heightTiles = heightTiles, entries = entries },
      outputs = { image = { kind = "file", path = imagePath(imageName) } },
      size = "normal",
    })
  end
  for _, roleName in ipairs(PcSources.storagePlateRoleOrder) do
    local role = PcSources.storagePlateRoles[roleName]
    for _, part in ipairs({ "left", "middle", "right" }) do
      local rows = role[part]
      local entries = {}
      for y, row in ipairs(rows) do
        for x, tile in ipairs(row) do
          entries[#entries + 1] = {
            sourceIndex = tile,
            destX = x - 1,
            destY = y - 1,
            bank = role.paletteBank,
          }
        end
      end
      tilesLeaf(
        "pc.tiles-plate-" .. roleName .. "-" .. part,
        storage,
        role.character or 14,
        role.palette,
        #rows[1],
        3,
        entries,
        "storage-plate-" .. roleName .. "-" .. part
      )
    end
  end
  do
    local gap = PcSources.storageWallpaperGap
    local entries = {}
    for y = 0, gap.rows - 1 do
      for x = 0, gap.columns - 1 do
        entries[#entries + 1] = {
          sourceIndex = gap.tile,
          destX = x,
          destY = y,
          bank = gap.paletteBank,
        }
      end
    end
    tilesLeaf(
      "pc.tiles-wallpaper-gap",
      storage,
      gap.character,
      gap.palette,
      gap.columns,
      gap.rows,
      entries,
      "storage-wallpaper-gap"
    )
  end

  -- Box thumbnails and wallpaper swatch art: one fill entry recolored
  -- from the swatch palette band per logical wallpaper.
  local swatches = PcSources.storageWallpaperSwatches
  local function bandRecolor(index, bandBase, logicalId, clamp)
    local recolor = {
      index = index,
      palette = member(storage, swatches.palette),
      bandBase = bandBase,
      logicalId = logicalId,
    }
    if clamp then
      recolor.clamp = true
    end
    return recolor
  end
  local thumbnail = PcSources.storageBoxThumbnail
  for logicalId = 0, swatches.count - 1 do
    tileGridLeaf(
      "pc.box-thumbnail-" .. logicalId,
      storage,
      thumbnail.character,
      thumbnail.palette,
      { tile = 0 },
      thumbnail.columns,
      thumbnail.rows,
      0,
      "storage-box-thumbnail-" .. logicalId,
      bandRecolor(thumbnail.fillIndex, swatches.colorBase, logicalId, false)
    )
  end
  tileGridLeaf(
    "pc.box-thumbnail-locked",
    storage,
    thumbnail.character,
    thumbnail.palette,
    { tile = 0 },
    thumbnail.columns,
    thumbnail.rows,
    0,
    "storage-box-thumbnail-locked",
    bandRecolor(thumbnail.fillIndex, 0, swatches.lockedColorIndex, true)
  )
  local swatchArt = PcSources.storageWallpaperSwatch
  local function swatchArtLeaf(name, imageName, recolor)
    add({
      name = name,
      operation = "nitro.g2d.cell",
      sources = {
        character = member(storage, swatchArt.character),
        palette = member(storage, swatchArt.palette),
        cells = member(storage, swatchArt.cell),
      },
      parameters = { cellId = 0, paletteRecolor = recolor },
      outputs = { image = { kind = "file", path = imagePath(imageName) } },
      size = "normal",
    })
  end
  for logicalId = 0, swatches.count - 1 do
    swatchArtLeaf(
      "pc.swatch-art-" .. logicalId,
      "storage-wallpaper-swatch-" .. logicalId,
      bandRecolor(swatchArt.fillIndex, swatches.colorBase, logicalId, false)
    )
  end
  swatchArtLeaf(
    "pc.swatch-art-locked",
    "storage-wallpaper-swatch-locked",
    bandRecolor(swatchArt.fillIndex, 0, swatches.lockedColorIndex, true)
  )

  -- Sprite animations: storage arrows/tray first frames, cursor
  -- sequences, mailbox and photo-album sequences.
  local function animationLeaf(name, path, members, sequenceId, frameIds, binding)
    local parameters = { sequenceId = sequenceId }
    if frameIds ~= nil then
      parameters.frameIds = frameIds
    end
    add({
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = member(path, members.character),
        palette = member(path, members.palette),
        cells = member(path, members.cell),
        animation = member(path, members.animation),
      },
      parameters = parameters,
      outputs = { frames = binding },
      size = "normal",
    })
  end
  local arrowSet = PcSources.storageArrows
  local arrowSides = {}
  for side in pairs(arrowSet.animations) do
    arrowSides[#arrowSides + 1] = side
  end
  table.sort(arrowSides)
  for _, side in ipairs(arrowSides) do
    local animationId = arrowSet.animations[side]
    animationLeaf("pc.sprite-arrow-" .. side, storage, arrowSet, animationId, { 0 }, {
      kind = "file",
      file = imagePath("storage-arrow-" .. side),
    })
  end
  local trayRoles = {}
  for role in pairs(PcSources.storageTrayAnimations) do
    trayRoles[#trayRoles + 1] = role
  end
  table.sort(trayRoles)
  for _, role in ipairs(trayRoles) do
    local animationId = PcSources.storageTrayAnimations[role]
    animationLeaf("pc.sprite-tray-" .. role, storage, arrowSet, animationId, { 0 }, {
      kind = "file",
      file = imagePath("storage-tray-" .. role),
    })
  end
  local cursorPoses = {}
  for pose in pairs(PcSources.storageCursorAnimations) do
    cursorPoses[#cursorPoses + 1] = pose
  end
  table.sort(cursorPoses)
  for _, pose in ipairs(cursorPoses) do
    local animationId = PcSources.storageCursorAnimations[pose]
    animationLeaf("pc.sprite-cursor-" .. pose, storage, arrowSet, animationId, nil, {
      kind = "id",
      directory = assetDir .. "/storage-cursor-" .. pose .. "-",
      suffix = ".g4im",
      minDigits = 1,
    })
  end
  for animationId = 0, 5 do
    animationLeaf("pc.mailbox-animation-" .. animationId, mailbox, PcSources.mailboxUiMembers, animationId, nil, {
      kind = "id",
      directory = assetDir .. "/mailbox-animation-" .. animationId .. "-",
      suffix = ".g4im",
      minDigits = 1,
    })
  end
  for animationId = 0, PcSources.photoAlbumExpectations.animationCount - 1 do
    animationLeaf("pc.photo-animation-" .. animationId, photo, PcSources.photoAlbumSpriteMembers, animationId, nil, {
      kind = "id",
      directory = assetDir .. "/photo-album-animation-" .. animationId .. "-",
      suffix = ".g4im",
      minDigits = 1,
    })
  end

  -- Photo album page art: the grid screen with the page-arrow stamps
  -- composited at their canonical placements, cropped to the visible
  -- 256x192 band (mirrors the retired page-art compiler).
  local pageArtSource = PcSources.photoAlbumPageArt
  for page = 0, 2 do
    local function pageArtLayer(screenMember, crop, offset)
      local layer = {
        kind = "screen",
        character = member(photo, pageArtSource.character),
        palette = member(photo, pageArtSource.palette),
        screen = member(photo, screenMember),
        transparentZero = true,
        backdrop = false,
        composition = "replace",
      }
      if crop ~= nil then
        layer.crop = crop
      end
      if offset ~= nil then
        layer.offset = offset
      end
      return layer
    end
    add({
      name = "pc.photo-pageart-" .. page,
      operation = "raster.compose",
      sources = {},
      parameters = {
        width = 256,
        height = 192,
        layers = {
          pageArtLayer(pageArtSource.gridScreen, { x = 0, y = 0, width = 256, height = 192 }, nil),
          pageArtLayer(
            pageArtSource.screen,
            { x = (page * 2 + 1) * 8, y = 192, width = 16, height = 16 },
            { x = 24, y = 120 }
          ),
          pageArtLayer(
            pageArtSource.screen,
            { x = (page * 2 + 2) * 8, y = 192, width = 16, height = 16 },
            { x = 224, y = 120 }
          ),
        },
      },
      outputs = { image = { kind = "file", path = assetDir .. "/photo-album-page-" .. page .. ".g4im" } },
      size = "normal",
    })
  end

  -- Photo album viewer background and location icon sheet entries: the
  -- viewer screen's visible 256x192 band and each used icon's 40x40
  -- sheet cell (plus the blank entry), as region-cropped screens.
  local albumViewer = PcSources.photoAlbumViewer
  add({
    name = "pc.screen-photo-viewer",
    operation = "nitro.g2d.screen",
    sources = {
      character = member(photo, albumViewer.character),
      palette = member(photo, albumViewer.palette),
      screen = member(photo, albumViewer.screen),
    },
    parameters = {
      transparentZero = true,
      backdrop = false,
      region = { x = 0, y = 0, widthTiles = 32, heightTiles = 24 },
    },
    outputs = { image = { kind = "file", path = assetDir .. "/photo-album-viewer.g4im" } },
    size = "normal",
  })
  local iconSheet = PcSources.photoAlbumIconSheet
  local function iconLeaf(name, sheetIndex, imageName)
    add({
      name = name,
      operation = "nitro.g2d.screen",
      sources = {
        character = member(photo, iconSheet.character),
        palette = member(photo, iconSheet.palette),
        screen = member(photo, iconSheet.screen),
      },
      parameters = {
        transparentZero = true,
        backdrop = false,
        region = {
          x = (sheetIndex % iconSheet.columns) * 5,
          y = math.floor(sheetIndex / iconSheet.columns) * 5,
          widthTiles = 5,
          heightTiles = 5,
        },
      },
      outputs = { image = { kind = "file", path = assetDir .. "/" .. imageName .. ".g4im" } },
      size = "normal",
    })
  end
  iconLeaf("pc.photo-icon-blank", 0, "photo-album-icon-blank")
  for _, iconId in ipairs({ 0, 1, 4, 5, 6, 7, 8, 9 }) do
    iconLeaf("pc.photo-icon-" .. iconId, iconId + 1, "photo-album-icon-" .. iconId)
  end

  -- Photo-location facts and hidden-prop building leaves: the photo
  -- data rows ride as a values projection; each distinct nonzero
  -- (map, hidden-prop parameter) pair compiles its building model so
  -- the finalize can name the descriptor key the field scene places.
  local photoDataPath = pcArchivePath("photoData")
  local photoDataFacts = {}
  for index = 0, 92 do
    photoDataFacts[#photoDataFacts + 1] = {
      role = "photo-row-" .. index,
      -- Photo rows are raw records; a leading 0x10 byte must never be
      -- mistaken for an LZ10 header.
      source = { kind = "narc_member", path = photoDataPath, memberId = index, lz10 = false },
      values = true,
    }
  end
  add({
    name = "pc.photo-data",
    operation = "hgss.source_facts",
    sources = {},
    parameters = { facts = photoDataFacts, maxValueBytes = 4096 },
    outputs = {},
    size = "normal",
  })
  local pcMapCatalog = require("romdump.src.build.recipes.support.MapCatalog")
  local function pcPhotoMapRecord(mapId)
    local map = pcMapCatalog.require(mapId)
    return {
      id = map.id,
      symbol = map.symbol,
      mapCode = map.mapCode,
      matrixMemberId = map.matrixMemberId,
      areaDataMemberId = map.areaDataMemberId,
      mapSection = map.mapSection,
      mapSectionNativeId = map.mapSectionNativeId,
      followMode = map.followMode,
    }
  end
  local pcBuildingSources = {}
  for sourceName, alias in pairs({
    mapMatrices = "map_matrices",
    areaData = "area_data",
    areaBuildConfig = "area_build_config",
    landData = "land_data",
    buildingTextures = "building_textures",
    interiorBuildModels = "interior_build_models",
    interiorBuildAnimList = "interior_build_anim_list",
    exteriorBuildModels = "exterior_build_models",
    exteriorBuildAnimList = "exterior_build_anim_list",
    buildAnim = "build_anim",
  }) do
    pcBuildingSources[sourceName] = { kind = "rom_file", path = HgssArchives.resolve(alias, version.id).path }
  end
  for _, pair in ipairs({
    { mapId = 51, param = 294 },
    { mapId = 52, param = 32 },
    { mapId = 56, param = 246 },
    { mapId = 59, param = 252 },
    { mapId = 59, param = 253 },
    { mapId = 67, param = 22 },
    { mapId = 75, param = 90 },
    { mapId = 199, param = 131 },
    { mapId = 280, param = 184 },
  }) do
    add({
      name = "pc.photo-prop-" .. pair.mapId .. "-" .. pair.param,
      operation = "hgss.building_model",
      sources = pcBuildingSources,
      parameters = {
        mapRecord = pcPhotoMapRecord(pair.mapId),
        selections = { { modelMemberId = pair.param, placed = false } },
      },
      outputs = {
        geometryBanks = { kind = "key", directory = assetDir .. "/photo-prop-geometry/", suffix = ".g4gx" },
        textureBanks = { kind = "key", directory = assetDir .. "/photo-prop-textures/", suffix = ".g4tx" },
      },
      size = "heavy",
    })
  end

  -- Stationery write chrome: blended composite, tiled backdrop, and
  -- the indexed highlight/mask effect per type.
  local write = PcSources.stationeryWrite
  local writeSourceBank = math.floor(write.writePaletteByteBase / 2 / 16)
  for _, stationeryType in ipairs(PcSources.stationeryTypes) do
    local paletteMemberId = PcSources.stationeryMembers.paletteBase + stationeryType
    local characterMemberId = PcSources.stationeryMembers.characterBase + stationeryType
    local screenMemberId = PcSources.stationeryMembers.screenBase + stationeryType
    local copies = { { destBank = write.writePaletteBank, sourceBank = writeSourceBank } }
    local function writeScreenLayer(screenMemberId2, composition, blend)
      local layer = {
        kind = "screen",
        character = member(stationery, characterMemberId),
        palette = member(stationery, paletteMemberId),
        screen = member(stationery, screenMemberId2),
        transparentZero = true,
        backdrop = false,
        paletteCopies = copies,
        composition = composition,
      }
      if blend ~= nil then
        layer.blend = blend
      end
      return layer
    end
    add({
      name = "pc.stationery-write-bg-" .. stationeryType,
      operation = "raster.compose",
      sources = {},
      parameters = {
        width = 256,
        height = 192,
        layers = {
          {
            kind = "solid",
            palette = member(stationery, paletteMemberId),
            width = 256,
            height = 192,
            bank = 0,
            index = 0,
            composition = "replace",
          },
          writeScreenLayer(screenMemberId, "replace", nil),
          writeScreenLayer(
            write.buttonScreen,
            "blend",
            { evA = write.blendEvA, evB = write.blendEvB, divisor = write.blendDivisor }
          ),
        },
      },
      outputs = {
        image = { kind = "file", path = imagePath("stationery-" .. stationeryType .. "-write-background") },
      },
      size = "normal",
    })
    local backdropEntries = {}
    for destY = 0, 23 do
      for destX = 0, 31 do
        backdropEntries[#backdropEntries + 1] = {
          sourceIndex = write.backdropTile,
          destX = destX,
          destY = destY,
          bank = write.backdropPalette,
        }
      end
    end
    add({
      name = "pc.stationery-backdrop-" .. stationeryType,
      operation = "nitro.g2d.tiles",
      sources = {
        character = member(stationery, characterMemberId),
        palette = member(stationery, paletteMemberId),
      },
      parameters = { widthTiles = 32, heightTiles = 24, entries = backdropEntries },
      outputs = {
        image = { kind = "file", path = imagePath("stationery-" .. stationeryType .. "-write-backdrop") },
      },
      size = "normal",
    })
    local controls = {}
    for _, control in ipairs(write.controls) do
      controls[#controls + 1] = {
        x = control.x,
        y = control.y,
        width = control.width,
        height = control.height,
      }
    end
    add({
      name = "pc.stationery-highlights-" .. stationeryType,
      operation = "raster.indexed_highlights",
      sources = {
        character = member(stationery, characterMemberId),
        palette = member(stationery, paletteMemberId),
        baseScreen = member(stationery, screenMemberId),
        overlayScreen = member(stationery, write.buttonScreen),
      },
      parameters = {
        paletteCopies = copies,
        entryBase = write.highlightEntryBase,
        entryCount = 5,
        levelMax = write.highlightLevelMax,
        blendEvA = write.blendEvA,
        blendEvB = write.blendEvB,
        blendDivisor = write.blendDivisor,
        touchRejectIndex = write.touchRejectIndex,
        controls = controls,
      },
      outputs = {
        frames = {
          kind = "pair",
          directory = assetDir .. "/stationery-" .. stationeryType .. "-highlight-",
          separator = "-",
          suffix = ".g4im",
          minDigits = 1,
        },
      },
      size = "normal",
    })
  end

  -- Palette projections.
  local function paletteLeaf(name, path, paletteMemberId, parameters)
    add({
      name = name,
      operation = "nitro.g2d.palette",
      sources = { palette = member(path, paletteMemberId) },
      parameters = parameters,
      outputs = {},
      size = "normal",
    })
  end
  paletteLeaf("pc.palette-labels-member4", storage, 4, { banks = { 1, 2 }, entries = { 9, 10, 13 } })
  paletteLeaf("pc.palette-labels-member65", storage, 65, { banks = { 0 }, entries = { 4, 11, 14, 15 } })
  paletteLeaf(
    "pc.palette-labels-member69",
    storage,
    69,
    { banks = { 1, 2 }, entries = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 } }
  )
  paletteLeaf("pc.palette-item-panel-fill", storage, PcSources.storageItemPanelFill.palette, {
    banks = { PcSources.storageItemPanelFill.paletteBank },
    entries = { PcSources.storageItemPanelFill.entry },
  })
  for _, wallpaperId in ipairs(PcSources.wallpaperIds) do
    local ordinal = PcSources.geometry.wallpaperArtOrdinals(wallpaperId)
    paletteLeaf(
      "pc.palette-wallpaper-name-" .. wallpaperId,
      storage,
      PcSources.wallpaperMembers.paletteBase + ordinal,
      {
        banks = { 0 },
        entries = { PcSources.storageWallpaperNameColor.ink, PcSources.storageWallpaperNameColor.shadow },
      }
    )
  end
  paletteLeaf("pc.palette-swatches", storage, swatches.palette, { banks = { 0 }, allEntries = true })
  paletteLeaf("pc.palette-thumbnail-dots", storage, thumbnail.palette, { banks = { 0 }, allEntries = true })
  paletteLeaf("pc.palette-list-menu", listMenuArchive.path, PcSources.listMenu.palette, {
    banks = { 0 },
    entries = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 },
  })

  -- List-menu tiles: every tile of the character set in one row.
  add({
    name = "pc.list-menu-tiles",
    operation = "nitro.g2d.tiles",
    sources = {
      character = member(listMenuArchive.path, PcSources.listMenu.char),
      palette = member(listMenuArchive.path, PcSources.listMenu.palette),
    },
    parameters = { allTiles = true, paletteBank = 0 },
    outputs = { image = { kind = "file", path = imagePath("list-menu-tiles") } },
    size = "normal",
  })

  -- Message banks: every message of each chrome bank.
  local charmap = pcCharmap()
  local bankIds = {
    PcSources.mailText.albumBank,
    PcSources.mailText.landmarkBank,
    PcSources.mailText.storageBanks[1],
    PcSources.mailText.storageBanks[2],
    PcSources.mailText.mailboxBank,
    PcSources.mailText.mailViewBank,
    PcSources.mailText.partyMailBank,
  }
  table.sort(bankIds)
  for _, bankId in ipairs(bankIds) do
    add({
      name = "pc.messages-" .. bankId,
      operation = "hgss.message_entries",
      sources = { archive = { kind = "rom_file", path = messagesArchive.path } },
      parameters = {
        bankId = bankId,
        charmapVersion = FieldMessages.charmapVersion,
        charmap = charmap,
      },
      outputs = {},
      size = "normal",
    })
  end

  -- Provenance facts: whole-archive sweeps in oracle open order, then
  -- the message-bank and list-menu member hashes.
  for _, key in ipairs({ "storage", "mailbox", "stationery", "photoAlbum", "font", "touch_subwindow" }) do
    local spec = PcSources.archives[key]
    local facts = { { role = key .. ".archive", source = { kind = "rom_file", path = spec.path } } }
    for memberId = 0, spec.memberCount - 1 do
      facts[#facts + 1] = {
        role = key .. ".member." .. memberId,
        source = member(spec.path, memberId),
      }
    end
    add({
      name = "pc.source-facts-" .. key,
      operation = "hgss.source_facts",
      sources = {},
      parameters = { facts = facts },
      outputs = {},
      size = "normal",
    })
  end
  do
    local facts = {}
    for _, bankId in ipairs(bankIds) do
      facts[#facts + 1] = {
        role = "message-bank-" .. bankId,
        source = member(messagesArchive.path, bankId),
      }
    end
    add({
      name = "pc.source-facts-messages",
      operation = "hgss.source_facts",
      sources = {},
      parameters = { facts = facts },
      outputs = {},
      size = "normal",
    })
    add({
      name = "pc.source-facts-list-menu",
      operation = "hgss.source_facts",
      sources = {},
      parameters = {
        facts = {
          {
            role = "listMenu.character",
            source = member(listMenuArchive.path, PcSources.listMenu.char),
          },
          {
            role = "listMenu.palette",
            source = member(listMenuArchive.path, PcSources.listMenu.palette),
          },
        },
      },
      outputs = {},
      size = "normal",
    })
  end

  add({
    name = "pc",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = PcCache.manifestPath() },
      provenance = { kind = "file", path = PcCache.provenancePath() },
      marker = { kind = "file", path = PcCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

local function buildPcFinalize(results, romSha1, sourcePlan)
  local function resultOf(name)
    return assert(results[name], "pc finalize needs adopted results for " .. name)
  end
  local assetDir = PcCache.assetDir()
  local storagePath = pcArchivePath("storage")
  local mailboxPath = pcArchivePath("mailbox")
  local stationeryPath = pcArchivePath("stationery")
  local photoPath = pcArchivePath("photoAlbum")
  local fontPath = pcArchivePath("font")
  local promptPath = pcArchivePath("touch_subwindow")

  local function visual(path, width, height, anchorX, anchorY, duration)
    local record = { image = path, width = width, height = height, anchorX = anchorX, anchorY = anchorY }
    if duration ~= nil then
      record.duration = duration
    end
    return record
  end
  local function imageVisual(imageName, width, height)
    return visual(assetDir .. "/" .. imageName .. ".g4im", width, height, 0, 0)
  end
  local function screenRecord(leafName, expectedPath)
    local metadata = resultOf(leafName)
    assert(metadata.path == expectedPath, "pc screen result path does not match its binding: " .. leafName)
    return visual(expectedPath, metadata.width, metadata.height, 0, 0)
  end

  -- Source hashes by archive/member from the upfront sweeps, plus the
  -- archive file identities the provenance records carry.
  local sweepSha1, archiveFileId = {}, {}
  for _, key in ipairs({ "storage", "mailbox", "stationery", "photoAlbum", "font", "touch_subwindow" }) do
    local byMember = {}
    for _, fact in ipairs(resultOf("pc.source-facts-" .. key).facts) do
      if fact.role == key .. ".archive" then
        archiveFileId[key] = assert(fact.fileId, "pc archive fact carries its file id: " .. key)
      else
        local memberId = tonumber(fact.role:match("%.member%.(%d+)$"))
        assert(memberId ~= nil, "pc sweep fact role is a member: " .. fact.role)
        byMember[memberId] = fact.sha1
      end
    end
    sweepSha1[key] = byMember
  end
  ---@type (string|table<string, string>)[]
  local dependencies = { PcCache.FORMAT .. ":" .. PcCache.SCHEMA }
  local function depend(role, archiveKey, memberId)
    dependencies[#dependencies + 1] = {
      role = role,
      sha1 = assert(sweepSha1[archiveKey][memberId], "pc sweep covers " .. role),
    }
  end
  for _, key in ipairs({ "storage", "mailbox", "stationery", "photoAlbum", "font", "touch_subwindow" }) do
    local archiveSha1
    for _, fact in ipairs(resultOf("pc.source-facts-" .. key).facts) do
      if fact.role == key .. ".archive" then
        archiveSha1 = fact.sha1
      end
    end
    dependencies[#dependencies + 1] = { role = key .. ".archive", sha1 = assert(archiveSha1) }
    for memberId = 0, PcSources.archives[key].memberCount - 1 do
      dependencies[#dependencies + 1] = {
        role = key .. ".member." .. memberId,
        sha1 = assert(sweepSha1[key][memberId]),
      }
    end
  end

  local selections = {}
  local function tripleSelection(role, path, fileId, members, extra)
    local selection = { path = path, fileId = fileId, members = members }
    if extra ~= nil then
      for key, value in pairs(extra) do
        selection[key] = value
      end
    end
    selections[role] = selection
  end

  -- Screen visuals sized by the metrics leaf, in spec order.
  local screenSizes = resultOf("pc.metrics-screens").imageSizes
  local screenVisual = {}
  for index, spec in ipairs(pcScreenSpecs()) do
    local size = assert(screenSizes[index], "pc metrics covers screen " .. spec.leaf)
    screenVisual[spec.leaf] = imageVisual(spec.image, size.width, size.height)
  end

  local storageUi = {}
  for _, role in ipairs(PcSources.storageUiRoles) do
    local members = PcSources.storageUiMembers[role]
    tripleSelection("storage.ui." .. role, storagePath, archiveFileId.storage, {
      character = members.character,
      palette = members.palette,
      screen = members.screen,
    })
    depend("storage-" .. role .. ".character", "storage", members.character)
    depend("storage-" .. role .. ".palette", "storage", members.palette)
    depend("storage-" .. role .. ".screen", "storage", members.screen)
    storageUi[role] = screenVisual["pc.screen-storage-" .. role]
  end

  local function animationFrames(name)
    local metadata = resultOf(name)
    local frames = {}
    for index, frame in ipairs(metadata.frames) do
      frames[index] = visual(frame.path, frame.width, frame.height, frame.originX, frame.originY, frame.duration)
    end
    return metadata, frames
  end
  local function singleFrame(name, withDuration)
    local metadata = resultOf(name)
    local frame = assert(metadata.frames[1], "pc sprite leaf carries one frame: " .. name)
    assert(#metadata.frames == 1, "pc sprite leaf carries exactly one frame: " .. name)
    return visual(
      frame.path,
      frame.width,
      frame.height,
      frame.originX,
      frame.originY,
      withDuration and frame.duration or nil
    )
  end
  do
    local arrowSet = PcSources.storageArrows
    depend("storage.sprites.character", "storage", arrowSet.character)
    depend("storage.sprites.palette", "storage", arrowSet.palette)
    depend("storage.sprites.cell", "storage", arrowSet.cell)
    depend("storage.sprites.animation", "storage", arrowSet.animation)
    local arrows = {}
    for side in pairs(arrowSet.animations) do
      arrows[side] = singleFrame("pc.sprite-arrow-" .. side, false)
    end
    storageUi.arrows = arrows
    local cursors = {}
    for pose in pairs(PcSources.storageCursorAnimations) do
      local metadata, frames = animationFrames("pc.sprite-cursor-" .. pose)
      cursors[pose] = { frames = frames, loop = metadata.playMode == "forward_loop" }
    end
    storageUi.cursors = cursors
    local tray = {}
    for role in pairs(PcSources.storageTrayAnimations) do
      tray[role] = singleFrame("pc.sprite-tray-" .. role, false)
    end
    storageUi.tray = tray
  end

  do
    local source = PcSources.storageInfoGlyphs
    depend("storage.infoGlyphs.character", "font", source.character)
    depend("storage.infoGlyphs.palette", "font", source.palette)
    local glyphs = {}
    for role, tiles in pairs(source.tiles) do
      selections["storage.infoGlyphs." .. role] = {
        path = fontPath,
        fileId = archiveFileId.font,
        members = { character = source.character, palette = source.palette },
        tileId = tiles[1],
        tileCount = tiles[2],
        paletteBank = source.paletteBank,
      }
      glyphs[role] = imageVisual("storage-info-" .. role, tiles[2] * 8, 8)
    end
    storageUi.infoGlyphs = glyphs
  end

  do
    local source = PcSources.storageYesNo
    depend("storage.yesNo.palette", "touch_subwindow", source.paletteMember)
    depend("storage.yesNo.character", "touch_subwindow", source.charMember)
    local buttons = {}
    for _, button in ipairs(source.buttons) do
      depend("storage.yesNo." .. button.key, "touch_subwindow", button.screen)
      selections["storage.yesNo." .. button.key] = {
        path = promptPath,
        fileId = archiveFileId.touch_subwindow,
        members = { character = source.charMember, palette = source.paletteMember, screen = button.screen },
        paletteBank = button.paletteBank,
      }
      buttons[button.key] = screenVisual["pc.screen-yesno-" .. button.key]
    end
    storageUi.yesNo = buttons
  end

  do
    local source = PcSources.storageWindowFrames
    depend("storage.windowFrames.character", "storage", source.character)
    depend("storage.windowFrames.palette", "storage", source.palette)
    local frames = {}
    for styleName, style in pairs(source.styles) do
      local styleFrames = {}
      for bank = 0, source.paletteBankCount - 1 do
        selections["storage.windowFrames." .. styleName .. ".paletteBank" .. bank] = {
          path = storagePath,
          fileId = archiveFileId.storage,
          members = { character = source.character, palette = source.palette },
          characterByteOffset = style.characterByteOffset,
          sourcePaletteBank = bank,
          destinationPaletteSlot = source.destinationPaletteBase + bank,
        }
        styleFrames["paletteBank" .. bank] =
          imageVisual("storage-window-frame-" .. styleName .. "-palette-" .. bank, source.tileCount * 8, 8)
      end
      frames[styleName] = styleFrames
    end
    local palette65 = {}
    for _, entry in ipairs(resultOf("pc.palette-labels-member65").entries) do
      palette65[entry.index] = { r = entry.r, g = entry.g, b = entry.b }
    end
    frames.fill = assert(palette65[source.fillEntry], "pc window fill color is projected")
    frames.accentFill = assert(palette65[source.accentFillEntry], "pc window accent color is projected")
    storageUi.windowFrames = frames
  end

  do
    local decodedPalettes = {}
    local plates = {}
    for _, roleName in ipairs(PcSources.storagePlateRoleOrder) do
      local role = PcSources.storagePlateRoles[roleName]
      if decodedPalettes[role.palette] == nil then
        depend("storage.plates." .. roleName .. ".palette", "storage", role.palette)
        decodedPalettes[role.palette] = true
      end
      depend("storage.plates." .. roleName .. ".character", "storage", role.character or 14)
      local plate = {}
      for _, part in ipairs({ "left", "middle", "right" }) do
        local rows = role[part]
        selections["storage.plates." .. roleName .. "." .. part] = {
          path = storagePath,
          fileId = archiveFileId.storage,
          members = { character = role.character or 14, palette = role.palette },
          tiles = martCopy(rows),
          paletteBank = role.paletteBank,
        }
        local metadata = resultOf("pc.tiles-plate-" .. roleName .. "-" .. part)
        assert(metadata.path == assetDir .. "/storage-plate-" .. roleName .. "-" .. part .. ".g4im")
        plate[part] = visual(metadata.path, metadata.width, metadata.height, 0, 0)
      end
      plates[roleName] = plate
    end
    storageUi.plates = plates
  end

  local function compileMarkings(source, dependencyPrefix, selectionPrefix, imagePrefix, _)
    depend(dependencyPrefix .. ".character", "storage", source.character)
    depend(dependencyPrefix .. ".palette", "storage", source.palette)
    local markings = {}
    for bit = 0, source.count - 1 do
      local pair = {}
      for _, state in ipairs({ "clear", "set" }) do
        local tileId = (state == "clear" and source.clearTileBase or source.setTileBase) + bit
        selections[selectionPrefix .. "." .. bit .. "." .. state] = {
          path = storagePath,
          fileId = archiveFileId.storage,
          members = { character = source.character, palette = source.palette },
          tileId = tileId,
          paletteBank = source.paletteBank,
        }
        pair[state] = imageVisual(imagePrefix .. "-" .. bit .. "-" .. state, 8, 8)
      end
      markings[bit] = pair
    end
    return markings
  end
  storageUi.panelMarkings = compileMarkings(
    PcSources.storagePanelMarkings,
    "storage.panelMarkings",
    "storage.panelMarkings",
    "storage-panel-marking",
    "pc.tiles-panel-marking-"
  )
  storageUi.markings = compileMarkings(
    PcSources.storageMarkings,
    "storage.markings",
    "storage.markings",
    "storage-marking",
    "pc.tiles-marking-"
  )

  local function paletteEntry(leafName, bank, index)
    for _, entry in ipairs(resultOf(leafName).entries) do
      if entry.bank == bank and entry.index == bank * 16 + index then
        return { r = entry.r, g = entry.g, b = entry.b }
      end
    end
    error("pc palette entry is absent: " .. leafName .. " bank " .. bank .. " index " .. index, 0)
  end
  do
    local leafByMember = {
      [4] = "pc.palette-labels-member4",
      [65] = "pc.palette-labels-member65",
      [69] = "pc.palette-labels-member69",
    }
    local decoded = {}
    local colors = {}
    for _, roleName in ipairs(PcSources.storageLabelColorOrder) do
      local role = PcSources.storageLabelColors[roleName]
      if not decoded[role.palette] then
        depend("storage.labelColors." .. roleName .. ".palette", "storage", role.palette)
        decoded[role.palette] = true
      end
      local leafName = leafByMember[role.palette]
      assert(leafName ~= nil, "pc label palette leaf covers member " .. role.palette)
      colors[roleName] = {
        ink = paletteEntry(leafName, role.paletteBank, role.ink),
        shadow = paletteEntry(leafName, role.paletteBank, role.shadow),
        background = role.background ~= nil and paletteEntry(leafName, role.paletteBank, role.background) or nil,
      }
    end
    storageUi.labelColors = colors
    local outline = PcSources.storageSelectionOutline
    local color = paletteEntry("pc.palette-labels-member69", outline.paletteBank, 1)
    for index = 2, 15 do
      local other = paletteEntry("pc.palette-labels-member69", outline.paletteBank, index)
      assert(
        other.r == color.r and other.g == color.g and other.b == color.b,
        "Storage outline palette bank is not one silhouette colour"
      )
    end
    storageUi.selectionOutline = color
  end

  do
    local source = PcSources.storageWallpaperGap
    depend("storage.wallpaperGap.character", "storage", source.character)
    depend("storage.wallpaperGap.palette", "storage", source.palette)
    selections["storage.ui.wallpaperGap"] = {
      path = storagePath,
      fileId = archiveFileId.storage,
      members = { character = source.character, palette = source.palette },
      tile = source.tile,
      paletteBank = source.paletteBank,
    }
    local metadata = resultOf("pc.tiles-wallpaper-gap")
    storageUi.wallpaperGap = visual(metadata.path, metadata.width, metadata.height, 0, 0)
  end

  do
    local source = PcSources.storageItemPanelFill
    depend("storage.itemPanelFill.palette", "storage", source.palette)
    storageUi.itemPanelFill = paletteEntry("pc.palette-item-panel-fill", source.paletteBank, source.entry)
  end

  local swatchColors, boxThumbnailRecord, wallpaperSwatchArtRecord
  do
    local source = PcSources.storageWallpaperSwatches
    depend("storage.wallpaperSwatches.palette", "storage", source.palette)
    local colors = {}
    for _, entry in ipairs(resultOf("pc.palette-swatches").entries) do
      colors[entry.index + 1] = { r = entry.r, g = entry.g, b = entry.b }
    end
    local count = #colors
    local available = count - source.colorBase
    assert(available > 0, "wallpaper colour palette carries its wallpaper band")
    local function entryFor(logicalId)
      local index = source.colorBase + logicalId
      if index >= count then
        index = source.colorBase + (logicalId % available)
      end
      return index
    end
    local projected = {}
    for logicalId = 0, source.count - 1 do
      projected[logicalId] = assert(colors[entryFor(logicalId) + 1])
    end
    local lockedIndex = source.lockedColorIndex
    if lockedIndex >= count then
      lockedIndex = count - 1
    end
    swatchColors = { colors = projected, locked = assert(colors[lockedIndex + 1]) }
  end

  do
    local source = PcSources.storageBoxThumbnail
    depend("storage.boxThumbnail.character", "storage", source.character)
    depend("storage.boxThumbnail.palette", "storage", source.palette)
    local variants = {}
    for logicalId = 0, PcSources.storageWallpaperSwatches.count - 1 do
      variants[logicalId] = imageVisual("storage-box-thumbnail-" .. logicalId, source.columns * 8, source.rows * 8)
    end
    local locked = imageVisual("storage-box-thumbnail-locked", source.columns * 8, source.rows * 8)
    local palette = {}
    for _, entry in ipairs(resultOf("pc.palette-thumbnail-dots").entries) do
      palette[entry.index + 1] = { r = entry.r, g = entry.g, b = entry.b }
    end
    local function isZero(entry)
      return entry == nil or (entry.r == 0 and entry.g == 0 and entry.b == 0)
    end
    local dots = {}
    for color = 0, #source.dotColors - 1 do
      local base = source.dotColors[color + 1] + 1
      local entry = palette[base + source.dotPaletteBase]
      if isZero(entry) then
        entry = palette[base]
      end
      local resolved = assert(entry)
      dots[color] = { r = resolved.r, g = resolved.g, b = resolved.b }
    end
    boxThumbnailRecord = {
      variants = variants,
      locked = locked,
      dots = dots,
      dotOrigin = { x = source.dotOrigin.x, y = source.dotOrigin.y },
      dotStep = source.dotStep,
    }
  end

  do
    local source = PcSources.storageWallpaperSwatch
    depend("storage.wallpaperSwatch.character", "storage", source.character)
    depend("storage.wallpaperSwatch.palette", "storage", source.palette)
    depend("storage.wallpaperSwatch.cell", "storage", source.cell)
    local variants = {}
    for logicalId = 0, PcSources.storageWallpaperSwatches.count - 1 do
      local metadata = resultOf("pc.swatch-art-" .. logicalId)
      variants[logicalId] = visual(metadata.path, metadata.width, metadata.height, metadata.originX, metadata.originY)
    end
    local lockedMetadata = resultOf("pc.swatch-art-locked")
    wallpaperSwatchArtRecord = {
      variants = variants,
      locked = visual(
        lockedMetadata.path,
        lockedMetadata.width,
        lockedMetadata.height,
        lockedMetadata.originX,
        lockedMetadata.originY
      ),
    }
  end

  local wallpapers, wallpaperNameColors = {}, {}
  for _, wallpaperId in ipairs(PcSources.wallpaperIds) do
    local ordinal = PcSources.geometry.wallpaperArtOrdinals(wallpaperId)
    local members = {
      character = PcSources.wallpaperMembers.characterBase + ordinal,
      palette = PcSources.wallpaperMembers.paletteBase + ordinal,
      screen = PcSources.wallpaperMembers.screen,
    }
    tripleSelection("storage.wallpapers." .. wallpaperId, storagePath, archiveFileId.storage, {
      character = members.character,
      palette = members.palette,
      screen = members.screen,
    })
    depend("wallpaper-" .. wallpaperId .. ".character", "storage", members.character)
    depend("wallpaper-" .. wallpaperId .. ".palette", "storage", members.palette)
    depend("wallpaper-" .. wallpaperId .. ".screen", "storage", members.screen)
    wallpapers[wallpaperId] = screenVisual["pc.screen-wallpaper-" .. wallpaperId]
    -- The name palette re-read appends no dependency in the oracle.
    local nameColor = PcSources.storageWallpaperNameColor
    wallpaperNameColors[wallpaperId] = {
      ink = paletteEntry("pc.palette-wallpaper-name-" .. wallpaperId, 0, nameColor.ink),
      shadow = paletteEntry("pc.palette-wallpaper-name-" .. wallpaperId, 0, nameColor.shadow),
    }
  end

  selections["storage.backgrounds.default"] = {
    path = storagePath,
    fileId = archiveFileId.storage,
    members = {
      character = PcSources.storageBaseMembers.character,
      palette = PcSources.storageBaseMembers.palette,
      screen = PcSources.storageBaseMembers.screen,
    },
  }
  depend("storage-base.character", "storage", PcSources.storageBaseMembers.character)
  depend("storage-base.palette", "storage", PcSources.storageBaseMembers.palette)
  depend("storage-base.screen", "storage", PcSources.storageBaseMembers.screen)
  local storageBase = screenVisual["pc.screen-storage-base"]

  local stationery = {}
  for _, stationeryType in ipairs(PcSources.stationeryTypes) do
    local members = {
      palette = PcSources.stationeryMembers.paletteBase + stationeryType,
      character = PcSources.stationeryMembers.characterBase + stationeryType,
      screen = PcSources.stationeryMembers.screenBase + stationeryType,
    }
    tripleSelection("mail.stationery." .. stationeryType, stationeryPath, archiveFileId.stationery, {
      palette = members.palette,
      character = members.character,
      screen = members.screen,
    })
    depend("stationery-" .. stationeryType .. ".character", "stationery", members.character)
    depend("stationery-" .. stationeryType .. ".palette", "stationery", members.palette)
    depend("stationery-" .. stationeryType .. ".screen", "stationery", members.screen)
    local writeRole = "mail.write." .. stationeryType
    depend(writeRole .. ".palette", "stationery", members.palette)
    depend(writeRole .. ".character", "stationery", members.character)
    depend(writeRole .. ".background", "stationery", members.screen)
    depend(writeRole .. ".buttons", "stationery", PcSources.stationeryWrite.buttonScreen)
    selections[writeRole] = {
      path = stationeryPath,
      fileId = archiveFileId.stationery,
      members = {
        palette = members.palette,
        character = members.character,
        screen = members.screen,
        buttons = PcSources.stationeryWrite.buttonScreen,
      },
    }
    local writeResult = resultOf("pc.stationery-highlights-" .. stationeryType)
    local highlights = {}
    for position, highlight in ipairs(writeResult.highlights) do
      local frames = {}
      for level, frame in ipairs(highlight.frames) do
        frames[level] = visual(frame.path, frame.width, frame.height, 0, 0)
      end
      highlights[position] = {
        x = highlight.x,
        y = highlight.y,
        width = highlight.width,
        height = highlight.height,
        frames = frames,
      }
    end
    local hitMasks = {}
    for index, mask in ipairs(writeResult.hitMasks) do
      hitMasks[index] = {
        x = mask.x,
        y = mask.y,
        width = mask.width,
        height = mask.height,
        rows = martCopy(mask.rows),
      }
    end
    stationery[stationeryType] = {
      background = screenVisual["pc.screen-stationery-" .. stationeryType],
      itemKey = assert(PcSources.stationeryItemKeys[stationeryType + 1]),
      write = {
        background = imageVisual("stationery-" .. stationeryType .. "-write-background", 256, 192),
        backdrop = visual(assert(resultOf("pc.stationery-backdrop-" .. stationeryType).path), 256, 192, 0, 0),
        highlights = highlights,
        hitMasks = hitMasks,
      },
    }
  end

  do
    local mailboxMembers = PcSources.mailboxBackground
    selections["mailbox.background"] = {
      path = mailboxPath,
      fileId = archiveFileId.mailbox,
      members = {
        character = mailboxMembers.character,
        screen = mailboxMembers.screen,
        palette = mailboxMembers.palette,
      },
      engine = mailboxMembers.engine,
      bg = mailboxMembers.bg,
    }
    for _, role in ipairs(PcSources.mailboxLoaderRoles.ov103_021ECC1C) do
      selections["mailbox.loader.ov103_021ECC1C." .. role.role] = {
        path = mailboxPath,
        fileId = archiveFileId.mailbox,
        members = { character = role.character, screen = role.screen, palette = role.palette },
        engine = role.engine,
        bg = role.bg,
      }
    end
    depend("mailbox-background.character", "mailbox", mailboxMembers.character)
    depend("mailbox-background.palette", "mailbox", mailboxMembers.palette)
    depend("mailbox-background.screen", "mailbox", mailboxMembers.screen)
  end
  local mailboxBackground = screenVisual["pc.screen-mailbox-main"]
  local mailboxUi, mailboxSequences = {}, {}
  do
    local members = PcSources.mailboxUiMembers
    for _, role in ipairs(PcSources.spriteMemberRoles) do
      depend("mailbox.sprite." .. role, "mailbox", members[role])
    end
    local animations = {}
    for animationId = 0, 5 do
      local metadata, frames = animationFrames("pc.mailbox-animation-" .. animationId)
      animations[animationId] = { frames = frames }
      local loops = metadata.playMode == "forward_loop" or metadata.playMode == "reverse_loop"
      mailboxSequences["mailbox.animation." .. animationId] = { frames = frames, loop = loops }
    end
    mailboxUi.animations = animations
    local backgrounds = {}
    for _, role in ipairs(PcSources.mailboxLoaderRoles.ov103_021ECC1C) do
      if role.screen ~= nil and role.palette ~= nil and role.role ~= PcSources.mailboxBackground.role then
        depend("mailbox-" .. role.role .. ".character", "mailbox", role.character)
        depend("mailbox-" .. role.role .. ".palette", "mailbox", role.palette)
        depend("mailbox-" .. role.role .. ".screen", "mailbox", role.screen)
        backgrounds[role.role] = screenVisual["pc.screen-mailbox-" .. role.role]
      end
    end
    mailboxUi.backgrounds = backgrounds
  end
  do
    local messageFacts = {}
    for _, fact in ipairs(resultOf("pc.source-facts-list-menu").facts) do
      messageFacts[fact.role] = fact.sha1
    end
    dependencies[#dependencies + 1] = {
      role = "listMenu.character",
      sha1 = assert(messageFacts["listMenu.character"]),
    }
    dependencies[#dependencies + 1] = {
      role = "listMenu.palette",
      sha1 = assert(messageFacts["listMenu.palette"]),
    }
    selections["mailbox.listMenu"] = {
      path = PcSources.listMenu.path,
      members = { char = PcSources.listMenu.char, palette = PcSources.listMenu.palette },
    }
    local tilesMetadata = resultOf("pc.list-menu-tiles")
    local palette = {}
    for _, entry in ipairs(resultOf("pc.palette-list-menu").entries) do
      palette[entry.index + 1] = { r = entry.r, g = entry.g, b = entry.b }
    end
    mailboxUi.listMenu = {
      tiles = visual(tilesMetadata.path, tilesMetadata.width, tilesMetadata.height, 0, 0),
      palette = palette,
    }
  end

  local albumUi, albumSequences = {}, {}
  do
    local members = PcSources.photoAlbumSpriteMembers
    for _, role in ipairs(PcSources.spriteMemberRoles) do
      depend("photoAlbum.sprite." .. role, "photoAlbum", members[role])
    end
    local animations = {}
    local frameCount, totalDuration = 0, 0
    for animationId = 0, PcSources.photoAlbumExpectations.animationCount - 1 do
      local metadata, frames = animationFrames("pc.photo-animation-" .. animationId)
      animations[animationId] = { frames = frames }
      local loops = metadata.playMode == "forward_loop" or metadata.playMode == "reverse_loop"
      albumSequences["photoAlbum.animation." .. animationId] = { frames = frames, loop = loops }
      frameCount = frameCount + #frames
      for _, frame in ipairs(metadata.frames) do
        totalDuration = totalDuration + frame.duration
      end
    end
    local expectations = PcSources.photoAlbumExpectations
    assert(
      frameCount == expectations.frameCount and totalDuration == expectations.totalDuration,
      "photo album animations do not match the source frame/tick table"
    )
    albumUi.animations = animations
    local sprites = {}
    for index, policy in ipairs(PcSources.photoAlbumSprites) do
      sprites[index] = {
        animationSpeed = policy.animationSpeed,
        initiallyAnimating = policy.initiallyAnimating,
        initiallyVisible = policy.initiallyVisible,
      }
    end
    albumUi.sprites = sprites
    local backgrounds = {}
    for _, background in ipairs(PcSources.photoAlbumBackgrounds) do
      local members2 = { character = background.character, palette = background.palette, screen = background.screen }
      selections["photoAlbum.background." .. background.role] = {
        path = photoPath,
        fileId = archiveFileId.photoAlbum,
        members = members2,
        bg = background.bg,
      }
      depend("photo-album-" .. background.role .. ".character", "photoAlbum", members2.character)
      depend("photo-album-" .. background.role .. ".palette", "photoAlbum", members2.palette)
      depend("photo-album-" .. background.role .. ".screen", "photoAlbum", members2.screen)
      backgrounds[background.role] = screenVisual["pc.screen-photo-" .. background.role]
    end
    albumUi.backgrounds = backgrounds
    local pageArt = {}
    for page = 0, 2 do
      local metadata = resultOf("pc.photo-pageart-" .. page)
      local expectedPath = assetDir .. "/photo-album-page-" .. page .. ".g4im"
      assert(metadata.path == expectedPath, "pc page-art result path does not match its binding: " .. page)
      pageArt[page] = visual(expectedPath, metadata.width, metadata.height, 0, 0)
    end
    albumUi.pageArt = pageArt
    albumUi.viewerBackground = screenRecord("pc.screen-photo-viewer", assetDir .. "/photo-album-viewer.g4im")
    albumUi.blankIcon = screenRecord("pc.photo-icon-blank", assetDir .. "/photo-album-icon-blank.g4im")
    local locationIcons = {}
    for _, iconId in ipairs({ 0, 1, 4, 5, 6, 7, 8, 9 }) do
      locationIcons[iconId] =
        screenRecord("pc.photo-icon-" .. iconId, assetDir .. "/photo-album-icon-" .. iconId .. ".g4im")
    end
    albumUi.locationIcons = locationIcons
  end

  local text, boxNames, expansionNameFormat
  do
    local messageFacts = {}
    for _, fact in ipairs(resultOf("pc.source-facts-messages").facts) do
      messageFacts[fact.role] = fact.sha1
    end
    local bankIds = {
      PcSources.mailText.albumBank,
      PcSources.mailText.landmarkBank,
      PcSources.mailText.storageBanks[1],
      PcSources.mailText.storageBanks[2],
      PcSources.mailText.mailboxBank,
      PcSources.mailText.mailViewBank,
      PcSources.mailText.partyMailBank,
    }
    table.sort(bankIds)
    local banks, boxLabels = {}, {}
    for _, bankId in ipairs(bankIds) do
      dependencies[#dependencies + 1] = {
        role = "message-bank-" .. bankId,
        sha1 = assert(messageFacts["message-bank-" .. bankId]),
      }
      local output = {}
      for _, entry in ipairs(resultOf("pc.messages-" .. bankId).entries) do
        local tokens = pcTokenize(entry.tokens)
        local textParts = {}
        for _, token in ipairs(tokens) do
          if token.kind == "glyph" then
            textParts[#textParts + 1] = token.text
          elseif token.kind == "line_break" then
            textParts[#textParts + 1] = "\n"
          end
        end
        local entryText = table.concat(textParts)
        if bankId == PcSources.mailText.storageBanks[1] and entryText:find("BOX", 1, true) then
          local prefix, ordinal, suffix = entryText:match("^(.-)(%d+)(.-)$")
          if prefix and ordinal and suffix then
            boxLabels[tonumber(ordinal)] = { text = entryText, prefix = prefix, suffix = suffix }
          end
        end
        output[entry.id] = tokens
      end
      banks[bankId] = output
    end
    assert(#boxLabels == PcSources.mailText.boxLabelCount, "PC BOX labels resolve to the audited count")
    local first = assert(boxLabels[1], "source BOX labels start at 1")
    boxNames = {}
    for ordinal = 1, PcSources.mailText.boxLabelCount do
      local label = boxLabels[ordinal]
      assert(
        label ~= nil and label.prefix == first.prefix and label.suffix == first.suffix,
        "PC source BOX labels do not share one ordinal template"
      )
      boxNames[ordinal] = label.text
    end
    text = { banks = banks }
    expansionNameFormat = { prefix = first.prefix, suffix = first.suffix, firstNumber = 1 }
  end

  local sequences = {}
  for key, value in pairs(albumSequences) do
    sequences[key] = value
  end
  for key, value in pairs(mailboxSequences) do
    sequences[key] = value
  end

  local manifest = {
    schema = PcCache.SCHEMA,
    storage = {
      backgrounds = { default = storageBase },
      wallpapers = wallpapers,
      wallpaperNameColors = wallpaperNameColors,
      wallpaperSwatches = { colors = swatchColors.colors, locked = swatchColors.locked },
      wallpaperSwatchArt = wallpaperSwatchArtRecord,
      boxThumbnail = boxThumbnailRecord,
      ui = storageUi,
      boxNames = boxNames,
      expansionNameFormat = expansionNameFormat,
      geometry = { wallpaperMap = martCopy(PcSources.geometry.wallpaperMap) },
    },
    mailbox = {
      background = { main = mailboxBackground },
      ui = mailboxUi,
      geometry = { visibleLetters = PcSources.geometry.mailboxPageSize },
      pageSize = PcSources.geometry.mailboxPageSize,
    },
    mail = {
      stationery = stationery,
      geometry = { iconSlots = 3, iconLocations = martCopy(PcSources.geometry.stationeryIconLocations) },
    },
    photoAlbum = {
      ui = albumUi,
      photoLocations = (function()
        local PcMapCatalog = require("romdump.src.build.recipes.support.MapCatalog")
        local chosenByMapId = {}
        if sourcePlan ~= nil then
          local matrixByMemberId = {}
          for _, candidate in ipairs(sourcePlan.cellIndex or {}) do
            matrixByMemberId[candidate.matrixMemberId] = candidate
          end
          for _, group in ipairs(sourcePlan.mapCells or {}) do
            local selector = group.cells ~= nil and group.cells[1] or nil
            local matrix = selector ~= nil and matrixByMemberId[selector.matrixMemberId] or nil
            if matrix ~= nil and selector ~= nil then
              for _, cell in ipairs(matrix.cells) do
                if cell.index == selector.index then
                  chosenByMapId[group.mapId] = cell
                end
              end
            end
          end
        end
        local function u16le(values, offset)
          return values[offset + 1] + values[offset + 2] * 256
        end
        local factsByRole = {}
        for _, fact in ipairs(resultOf("pc.photo-data").facts) do
          factsByRole[fact.role] = fact.values
        end
        local locations = {}
        for index = 0, 92 do
          local values = assert(factsByRole["photo-row-" .. index], "photo data row is missing: " .. index)
          assert(#values == 16, "photo data row is not one sixteen-byte record: " .. index)
          local mapId = u16le(values, 0)
          local chosen = chosenByMapId[mapId]
          local originX = chosen ~= nil and chosen.x * 32 or 0
          local originZ = chosen ~= nil and chosen.z * 32 or 0
          local function propKey(param)
            if param == 0 then
              return false
            end
            local leaf = resultOf("pc.photo-prop-" .. mapId .. "-" .. param)
            local selection = assert(leaf.selections[1], "photo hidden prop selection is missing")
            local key = assert(selection.descriptor.key, "photo hidden prop descriptor key is missing")
            return key
          end
          local subject = u16le(values, 10)
          locations[index] = {
            icon = u16le(values, 2),
            mapSymbol = PcMapCatalog.require(mapId).symbol,
            fieldX = u16le(values, 4) - originX,
            fieldZ = u16le(values, 6) - originZ,
            hiddenPropModels = { propKey(u16le(values, 12)), propKey(u16le(values, 14)) },
            subjectSprite = subject ~= 0 and tostring(subject) or nil,
          }
        end
        return locations
      end)(),
      capture = {
        viewfinder = screenRecord(
          "pc.screen-photo-capture-viewfinder",
          PcCache.assetDir() .. "/photo-capture-viewfinder.g4im"
        ),
        idleChoiceBackground = screenRecord(
          "pc.screen-photo-capture-idle-choice",
          PcCache.assetDir() .. "/photo-capture-idle-choice.g4im"
        ),
      },
    },
    text = text,
    sequences = sequences,
    terminal = { slots = martCopy(PcSources.terminal.slots) },
  }
  local PcAssetSchema = require("libs.assets.src.PcAssetSchema")
  local ok, err = pcall(PcAssetSchema.assertManifest, manifest)
  assert(ok, "compiled pc manifest is invalid: " .. tostring(err))

  local archives = {}
  for _, key in ipairs({ "storage", "mailbox", "stationery", "photoAlbum", "font", "touch_subwindow" }) do
    local spec = PcSources.archives[key]
    archives[key] = {
      path = spec.path,
      fileId = archiveFileId[key],
      memberCount = spec.memberCount,
      selectedMemberCount = spec.selectedMemberCount,
    }
  end
  local provenance = {
    schema = PcCache.SCHEMA,
    cacheFormat = PcCache.FORMAT,
    versionRomSha1 = romSha1,
    source = martCopy(PcSources.provenance),
    archives = archives,
    selections = selections,
    dependencies = dependencies,
  }
  local Hashing = require("romdump.src.build.Hashing")
  local dependencyHash = Hashing.hashLua(provenance)
  provenance.dependencyHash = dependencyHash
  local marker = PcCache.marker(romSha1, dependencyHash)
  local references = PcCache.referencedPaths(manifest)
  table.sort(references)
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
  families = pcFamilies,
  buildPcFinalize = buildPcFinalize,
}
