-- Apricorn-box recipe: Lua-owned composition over generic operations.

local HgssArchives = require("romdump.src.config.HgssArchives")
local ApricornBoxAssetCache = require("libs.assets.src.ApricornBoxAssetCache")
local ApricornBoxSources = require("romdump.src.config.ApricornBoxSources")
local ItemSources = require("romdump.src.config.ItemSources")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martNarcMember = require("romdump.src.build.recipes.menus.Mart").martNarcMember

-- Apricorn-box recipe: Lua-owned composition over generic operations.
-- Leaf jobs render the two display panes, the quantity panel and the
-- action-menu tiles, animate the seven row icons, resolve the shared
-- cursor resource set through the resdat lists/header, and project the
-- compact facts (palette ink, full frame records) that
-- buildApricornFinalize consumes to assemble the manifest emitted by the
-- emit.bundle root.

local APRICORN_DISPLAY_WIDTH = 256
local APRICORN_DISPLAY_HEIGHT = 192

local function apricornFamilies(version)
  local backgrounds = HgssArchives.resolve(ApricornBoxSources.backgroundArchive.alias, version.id)
  local resdat = HgssArchives.resolve(ApricornBoxSources.resdatArchive.alias, version.id)
  local actionMenu = HgssArchives.resolve(ApricornBoxSources.actionMenuArchive.alias, version.id)
  for rowIndex, itemId in ipairs(ApricornBoxSources.itemIds) do
    assert(
      ItemSources.itemKeys[itemId] == ApricornBoxSources.itemKeys[rowIndex],
      "the Box row item identity matches the item catalog"
    )
  end
  local bgMembers = ApricornBoxSources.backgroundArchive.members
  local sprite = bgMembers.apricornSprite
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function bgMember(memberId)
    return martNarcMember(backgrounds.path, memberId)
  end
  local function displayFamily(name, characterId, paletteId, screenId, transparentZero, imageName)
    add({
      name = name,
      operation = "raster.compose",
      sources = {},
      parameters = {
        width = APRICORN_DISPLAY_WIDTH,
        height = APRICORN_DISPLAY_HEIGHT,
        layers = {
          {
            kind = "screen",
            character = bgMember(characterId),
            palette = bgMember(paletteId),
            screen = bgMember(screenId),
            transparentZero = transparentZero,
            backdrop = false,
            composition = "replace",
            crop = { x = 0, y = 0, width = APRICORN_DISPLAY_WIDTH, height = APRICORN_DISPLAY_HEIGHT },
          },
        },
      },
      outputs = { image = { kind = "file", path = ApricornBoxAssetCache.assetDir() .. "/" .. imageName .. ".g4im" } },
      size = "normal",
    })
  end
  for _, paneName in ipairs(ApricornBoxSources.paneOrder) do
    local pane = bgMembers[paneName]
    displayFamily("apricorn.pane-" .. paneName, pane.char, pane.palette, pane.screen, false, paneName .. "-background")
  end
  displayFamily(
    "apricorn.quantity-panel",
    bgMembers.lower.char,
    bgMembers.lower.palette,
    bgMembers.quantityPanel,
    true,
    "quantity-panel"
  )

  local tileEntries = {}
  for tileIndex = 0, 26 do
    tileEntries[#tileEntries + 1] = { sourceIndex = tileIndex, destX = tileIndex, destY = 0 }
  end
  add({
    name = "apricorn.action-menu-tiles",
    operation = "nitro.g2d.tiles",
    sources = {
      character = martNarcMember(actionMenu.path, ApricornBoxSources.actionMenuArchive.members.char),
      palette = martNarcMember(actionMenu.path, ApricornBoxSources.actionMenuArchive.members.palette),
    },
    parameters = { widthTiles = 27, heightTiles = 1, entries = tileEntries },
    outputs = {
      image = { kind = "file", path = ApricornBoxAssetCache.assetDir() .. "/action-menu-tiles.g4im" },
    },
    size = "normal",
  })

  for rowIndex, rowIcon in ipairs(ApricornBoxSources.geometry.rowIcons) do
    add({
      name = "apricorn.row-" .. rowIndex,
      operation = "nitro.g2d.animation",
      sources = {
        character = bgMember(sprite.char),
        palette = bgMember(sprite.palette),
        cells = bgMember(sprite.cell),
        animation = bgMember(sprite.animation),
      },
      parameters = { sequenceId = rowIcon.animation },
      outputs = {
        frames = {
          kind = "id",
          directory = ApricornBoxAssetCache.assetDir() .. "/apricorn-" .. rowIndex .. "-frame-",
          suffix = ".g4im",
          minDigits = 1,
          idBase = 1,
        },
      },
      size = "normal",
    })
  end
  local cursorSequences = {}
  for _, sequenceId in ipairs(ApricornBoxSources.selectionSequences) do
    local selection = { sequenceId = sequenceId }
    if (sequenceId >= 3 and sequenceId <= 5) or (sequenceId >= 24 and sequenceId <= 27) then
      selection.paletteOverride = 0
    end
    cursorSequences[#cursorSequences + 1] = selection
  end
  local resdatMembers = ApricornBoxSources.resdatArchive.members
  add({
    name = "apricorn.cursor",
    operation = "nitro.g2d.resdat_frames",
    sources = {
      characterList = martNarcMember(resdat.path, resdatMembers.char),
      paletteList = martNarcMember(resdat.path, resdatMembers.palette),
      cellList = martNarcMember(resdat.path, resdatMembers.cell),
      animationList = martNarcMember(resdat.path, resdatMembers.animation),
      header = martNarcMember(resdat.path, resdatMembers.header),
      archive = { kind = "rom_file", path = backgrounds.path },
    },
    parameters = {
      setIndex = ApricornBoxSources.geometry.selectionCursorResourceSet,
      expectedNarcId = ApricornBoxSources.backgroundArchive.narcId,
      sequences = cursorSequences,
    },
    outputs = {
      frames = {
        kind = "id",
        directory = ApricornBoxAssetCache.assetDir() .. "/selection-cursor-sequence-",
        separator = "-frame-",
        suffix = ".g4im",
        minDigits = 1,
        idBase = 1,
      },
      firstFrame = { kind = "file", path = ApricornBoxAssetCache.assetDir() .. "/selection-cursor.g4im" },
    },
    size = "normal",
  })

  local closeInk = ApricornBoxSources.geometry.closeInk
  add({
    name = "apricorn.palette-close",
    operation = "nitro.g2d.palette",
    sources = { palette = bgMember(bgMembers.lower.palette) },
    parameters = { banks = { closeInk.palette }, entries = { closeInk.foreground, closeInk.shadow } },
    outputs = {},
    size = "normal",
  })

  add({
    name = "apricorn-box",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = ApricornBoxAssetCache.manifestPath() },
    },
    size = "normal",
  })
  return families
end

-- Builds the apricorn-box emit.bundle finalize payload from adopted leaf
-- projections. `results` maps leaf family names to their typed metadata.
local function buildApricornFinalize(results)
  local function result(name)
    return assert(results[name], "apricorn finalize needs adopted results for " .. name)
  end
  local geometry = ApricornBoxSources.geometry
  local emittedPaths, emittedSeen = {}, {}
  local function noteEmitted(path)
    if not emittedSeen[path] then
      emittedSeen[path] = true
      emittedPaths[#emittedPaths + 1] = path
    end
  end
  local function frameVisuals(frames)
    local visuals, totalTicks = {}, 0
    for _, frame in ipairs(frames) do
      noteEmitted(frame.path)
      visuals[#visuals + 1] = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        offsetX = frame.originX,
        offsetY = frame.originY,
        durationTicks = frame.duration,
      }
      totalTicks = totalTicks + frame.duration
    end
    return visuals, totalTicks
  end

  local rows = {}
  for rowIndex, rowIcon in ipairs(geometry.rowIcons) do
    local animation = result("apricorn.row-" .. rowIndex)
    assert(
      animation.playMode == "forward" or animation.playMode == "forward_loop",
      "apricorn row sequence has an unsupported playback mode: " .. rowIndex
    )
    local frames, totalTicks = {}, 0
    for _, frame in ipairs(animation.frames) do
      local expected = ApricornBoxAssetCache.assetDir()
        .. "/apricorn-"
        .. rowIndex
        .. "-frame-"
        .. (frame.frameId + 1)
        .. ".g4im"
      assert(frame.path == expected, "apricorn row frame path does not match its binding: " .. frame.path)
      noteEmitted(frame.path)
      frames[#frames + 1] = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        offsetX = frame.originX,
        offsetY = frame.originY,
        durationTicks = frame.duration,
      }
      totalTicks = totalTicks + frame.duration
    end
    local itemId = assert(ApricornBoxSources.itemIds[rowIndex], "the Box row carries its native item identity")
    assert(
      ItemSources.itemKeys[itemId] == ApricornBoxSources.itemKeys[rowIndex],
      "the Box row item identity matches the item catalog"
    )
    rows[rowIndex] = {
      apricornKey = ApricornBoxSources.itemKeys[rowIndex],
      itemId = itemId,
      nameMessageId = ApricornBoxSources.messages.itemNames[rowIndex],
      descriptionMessageId = ApricornBoxSources.messages.itemDescriptions[rowIndex],
      icon = {
        x = rowIcon.x,
        y = rowIcon.y,
        playMode = animation.playMode,
        frames = frames,
        totalTicks = totalTicks,
      },
      quantity = {
        window = martCopy(geometry.countWindows[rowIndex]),
        alignment = geometry.countText.alignment,
        textWidth = geometry.countText.width,
        textHeight = geometry.countText.height,
        color = geometry.countText.color,
      },
    }
  end

  local cursor = result("apricorn.cursor")
  for _, kindField in ipairs({
    { "char", "character" },
    { "palette", "palette" },
    { "cell", "cell" },
    { "animation", "animation" },
  }) do
    local kind, record = kindField[1], cursor[kindField[2]]
    assert(record ~= nil, "apricorn cursor result is missing its " .. kind .. " record")
    assert(
      record.narcId == ApricornBoxSources.backgroundArchive.narcId,
      "apricorn cursor " .. kind .. " record lives outside the backgrounds archive"
    )
  end
  local firstFramePath = ApricornBoxAssetCache.assetDir() .. "/selection-cursor.g4im"
  assert(cursor.firstFramePath == firstFramePath, "apricorn cursor initial frame path does not match its binding")
  noteEmitted(firstFramePath)
  local cursorBySequence = {}
  for _, sequence in ipairs(cursor.sequences) do
    cursorBySequence[sequence.sequenceId] = sequence
  end
  local states = {}
  for _, sequenceId in ipairs(ApricornBoxSources.selectionSequences) do
    local sequence = assert(cursorBySequence[sequenceId], "apricorn cursor sequence is absent: " .. sequenceId)
    local frames, totalTicks = frameVisuals(sequence.frames)
    states[sequenceId] = { frames = frames, totalTicks = totalTicks, playMode = sequence.playMode }
  end
  local initial = assert(states[0].frames[1], "apricorn cursor sequence 0 is missing its first frame")
  local selectionCursor = {
    image = firstFramePath,
    width = initial.width,
    height = initial.height,
    offsetX = initial.offsetX,
    offsetY = initial.offsetY,
    states = states,
  }

  local function displayVisual(familyName, imageName)
    local metadata = result(familyName)
    local path = ApricornBoxAssetCache.assetDir() .. "/" .. imageName .. ".g4im"
    assert(metadata.path == path, "apricorn display result path does not match its binding: " .. familyName)
    assert(
      metadata.width == APRICORN_DISPLAY_WIDTH and metadata.height == APRICORN_DISPLAY_HEIGHT,
      "apricorn display render is not one native display: " .. familyName
    )
    noteEmitted(path)
    return { image = path, width = metadata.width, height = metadata.height, offsetX = 0, offsetY = 0 }
  end
  local panes = {}
  for _, paneName in ipairs(ApricornBoxSources.paneOrder) do
    panes[paneName] = displayVisual("apricorn.pane-" .. paneName, paneName .. "-background")
  end
  local quantityPanel = displayVisual("apricorn.quantity-panel", "quantity-panel")

  local tiles = result("apricorn.action-menu-tiles")
  local tilesPath = ApricornBoxAssetCache.assetDir() .. "/action-menu-tiles.g4im"
  assert(tiles.path == tilesPath, "apricorn action-menu result path does not match its binding")
  assert(tiles.width == 27 * 8 and tiles.height == 8, "apricorn action-menu tiles are not the ordered tile strip")
  noteEmitted(tilesPath)

  local paletteEntries = result("apricorn.palette-close").entries
  assert(#paletteEntries == 2, "apricorn close ink needs foreground and shadow palette entries")
  local function inkColor(entry)
    return { r = entry.r, g = entry.g, b = entry.b }
  end
  local closeInk = { foreground = inkColor(paletteEntries[1]), shadow = inkColor(paletteEntries[2]) }

  local touchMenu = geometry.touchMenu
  local manifest = {
    schema = ApricornBoxAssetCache.SCHEMA,
    upper = panes.upper,
    lower = panes.lower,
    actionMenu = {
      image = tilesPath,
      width = tiles.width,
      height = tiles.height,
      offsetX = 0,
      offsetY = 0,
      charOffset = touchMenu.actionCharOffset,
    },
    messageBankId = ApricornBoxSources.messages.bankId,
    pluralBankId = ItemSources.messageBanks.namePlural,
    rows = rows,
    selectionCursor = selectionCursor,
    quantityPanel = quantityPanel,
    quantityLayout = martCopy(geometry.quantityLayout),
    panelMessageId = ApricornBoxSources.messages.panelMessage,
    rowHitboxes = martCopy(geometry.rowHitboxes),
    closeButton = martCopy(geometry.closeButton),
    headerWindow = martCopy(geometry.headerWindow),
    titleWindow = martCopy(geometry.titleWindow),
    closeWindow = martCopy(geometry.closeWindow),
    closeInk = closeInk,
    titleMessageId = ApricornBoxSources.messages.title,
    closeMessageId = ApricornBoxSources.messages.close,
    browseHeaderMessageId = ApricornBoxSources.messages.browseHeader,
    selectedDetail = martCopy(geometry.selectedDetail),
    controls = {
      sourceTable = martCopy(touchMenu.sourceTable),
      windowCount = touchMenu.windowCount,
      windowOriginTiles = martCopy(touchMenu.windowOriginTiles),
      windowWidthTiles = touchMenu.windowWidthTiles,
      selection = touchMenu.selection,
      quantityHitboxes = martCopy(touchMenu.quantityHitboxes),
      actions = martCopy(touchMenu.actions),
    },
    actionMessageIds = martCopy(ApricornBoxSources.messages.actionLabels),
    flowMessageIds = martCopy(ApricornBoxSources.messages.flowMessages),
    modeMessages = martCopy(ApricornBoxSources.messages.modeMessages),
  }
  for _, path in ipairs(ApricornBoxAssetCache.referencedPaths(manifest)) do
    assert(emittedSeen[path], "apricorn manifest references an image no leaf emitted: " .. path)
  end
  local references, seenReferences = {}, {}
  for _, path in ipairs(ApricornBoxAssetCache.referencedPaths(manifest)) do
    if not seenReferences[path] then
      seenReferences[path] = true
      references[#references + 1] = path
    end
  end
  table.sort(references)
  return {
    records = {
      { role = "manifest", kind = "lua", value = manifest },
    },
    references = references,
  }
end

return {
  families = apricornFamilies,
  buildApricornFinalize = buildApricornFinalize,
}
