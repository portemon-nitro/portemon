-- Apricorn-box recipe: Lua-owned composition over generic operations.

local HgssArchives = require("romdump.src.config.HgssArchives")
local ApricornBoxAssetCache = require("libs.assets.src.ApricornBoxAssetCache")
local ApricornBoxSources = require("romdump.src.config.ApricornBoxSources")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local ItemSources = require("romdump.src.config.ItemSources")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral
local martNarcMember = require("romdump.src.build.recipes.menus.Mart").martNarcMember

-- Apricorn-box recipe: Lua-owned composition over generic operations.
-- Leaf jobs render the two display panes, the quantity panel and the
-- action-menu tiles, animate the seven row icons, resolve the shared
-- cursor resource set through the resdat lists/header, and project the
-- compact facts (palette ink, full frame records, source hashes) that
-- buildApricornFinalize consumes to assemble the manifest, provenance
-- and marker emitted by the emit.bundle root.

local APRICORN_DISPLAY_WIDTH = 256
local APRICORN_DISPLAY_HEIGHT = 192

-- Fixed member reads in oracle order (archive key into
-- ApricornBoxSources, member id, provenance role). The dynamically
-- selected cursor members ride the resdat leaf result instead.
local function apricornMemberFacts()
  local backgrounds = ApricornBoxSources.backgroundArchive.members
  local resdat = ApricornBoxSources.resdatArchive.members
  local actionMenu = ApricornBoxSources.actionMenuArchive.members
  local sprite = backgrounds.apricornSprite
  local facts = {
    { archive = "actionMenu", memberId = actionMenu.palette, role = "action-menu-palette" },
    { archive = "actionMenu", memberId = actionMenu.char, role = "action-menu-char" },
  }
  for _, memberId in ipairs({ resdat.animation, resdat.cell, resdat.char, resdat.palette, resdat.header }) do
    facts[#facts + 1] = { archive = "resdat", memberId = memberId, role = "sprite-resdat-" .. memberId }
  end
  facts[#facts + 1] = { archive = "backgrounds", memberId = sprite.char, role = "apricorn-sprite-char" }
  facts[#facts + 1] = { archive = "backgrounds", memberId = sprite.palette, role = "apricorn-sprite-palette" }
  facts[#facts + 1] = { archive = "backgrounds", memberId = sprite.cell, role = "apricorn-sprite-cell" }
  facts[#facts + 1] = { archive = "backgrounds", memberId = sprite.animation, role = "apricorn-sprite-animation" }
  for _, paneName in ipairs(ApricornBoxSources.paneOrder) do
    local pane = backgrounds[paneName]
    facts[#facts + 1] = { archive = "backgrounds", memberId = pane.palette, role = paneName .. "-palette" }
    facts[#facts + 1] = { archive = "backgrounds", memberId = pane.char, role = paneName .. "-char" }
    facts[#facts + 1] = { archive = "backgrounds", memberId = pane.screen, role = paneName .. "-screen" }
  end
  facts[#facts + 1] = {
    archive = "backgrounds",
    memberId = backgrounds.quantityPanel,
    role = "quantity-panel-screen",
  }
  return facts
end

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

  local rowSequences = {}
  for rowIndex, rowIcon in ipairs(ApricornBoxSources.geometry.rowIcons) do
    rowSequences[#rowSequences + 1] = rowIcon.animation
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
  add({
    name = "apricorn.row-metadata",
    operation = "nitro.g2d.animation_metadata",
    sources = { animation = bgMember(sprite.animation) },
    parameters = { sequenceIds = rowSequences },
    outputs = {},
    size = "normal",
  })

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

  local archivePaths = { backgrounds = backgrounds.path, resdat = resdat.path, actionMenu = actionMenu.path }
  local factSelections = {
    { role = "backgrounds-narc", source = { kind = "rom_file", path = backgrounds.path } },
    { role = "resdat-narc", source = { kind = "rom_file", path = resdat.path } },
    { role = "action-menu-narc", source = { kind = "rom_file", path = actionMenu.path } },
  }
  for _, fact in ipairs(apricornMemberFacts()) do
    factSelections[#factSelections + 1] = {
      role = fact.role,
      source = martNarcMember(archivePaths[fact.archive], fact.memberId),
    }
  end
  add({
    name = "apricorn.source-facts",
    operation = "hgss.source_facts",
    sources = {},
    parameters = { facts = factSelections },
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
      provenance = { kind = "file", path = ApricornBoxAssetCache.provenancePath() },
      marker = { kind = "file", path = ApricornBoxAssetCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

-- Builds the apricorn-box emit.bundle finalize payload from adopted leaf
-- projections. `results` maps leaf family names to their typed metadata;
-- `romSha1` is the verified source identity from the frozen profile.
local function buildApricornFinalize(results, romSha1)
  local Hashing = require("romdump.src.digest.Hashing")
  local function result(name)
    return assert(results[name], "apricorn finalize needs adopted results for " .. name)
  end
  local function factSha1(role)
    for _, fact in ipairs(result("apricorn.source-facts").facts) do
      if fact.role == role then
        return assert(fact.sha1, "apricorn source fact is missing its hash: " .. role)
      end
    end
    error("apricorn source fact is absent: " .. role)
  end
  local function archiveAlias(archiveKey)
    local fields = {
      backgrounds = "backgroundArchive",
      resdat = "resdatArchive",
      actionMenu = "actionMenuArchive",
    }
    return ApricornBoxSources[fields[archiveKey]].alias
  end
  local geometry = ApricornBoxSources.geometry
  local dependencies = {
    {
      name = "assetContract",
      sha1 = ApricornBoxAssetCache.FORMAT .. ":" .. ApricornBoxAssetCache.SCHEMA,
    },
    { name = archiveAlias("backgrounds") .. ":narc", sha1 = factSha1("backgrounds-narc") },
    { name = archiveAlias("resdat") .. ":narc", sha1 = factSha1("resdat-narc") },
    { name = archiveAlias("actionMenu") .. ":narc", sha1 = factSha1("action-menu-narc") },
    { name = "sourceConfig", sha1 = Hashing.hashLua(ApricornBoxSources) },
    { name = "assetContractIdentity", sha1 = Hashing.hashLua(DerivedAssetContract.apricornBox) },
  }
  for _, fact in ipairs(apricornMemberFacts()) do
    dependencies[#dependencies + 1] = {
      name = archiveAlias(fact.archive) .. ":member:" .. fact.memberId,
      role = fact.role,
      sha1 = factSha1(fact.role),
    }
  end

  local emittedPaths, emittedSeen = {}, {}
  local function noteEmitted(path)
    if not emittedSeen[path] then
      emittedSeen[path] = true
      emittedPaths[#emittedPaths + 1] = path
    end
  end
  local function frameRecords(frames)
    local records = {}
    for _, frame in ipairs(frames) do
      records[#records + 1] = {
        cell = frame.cell,
        duration = frame.duration,
        element = frame.element,
        rotation = frame.rotation,
        scaleX = frame.scaleX,
        scaleY = frame.scaleY,
        translateX = frame.translateX,
        translateY = frame.translateY,
      }
    end
    return records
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
  local rowMetadataBySequence = {}
  for _, sequence in ipairs(result("apricorn.row-metadata").sequences) do
    rowMetadataBySequence[sequence.sequenceId] = sequence
  end
  for rowIndex, rowIcon in ipairs(geometry.rowIcons) do
    local animation = result("apricorn.row-" .. rowIndex)
    assert(
      animation.playMode == "forward" or animation.playMode == "forward_loop",
      "apricorn row sequence has an unsupported playback mode: " .. rowIndex
    )
    local sequence = assert(
      rowMetadataBySequence[rowIcon.animation],
      "apricorn row metadata is absent for sequence " .. rowIcon.animation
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
    dependencies[#dependencies + 1] = {
      name = "overlay59:row-animation:" .. rowIcon.animation,
      sha1 = Hashing.hashLua({
        playMode = sequence.playMode,
        frames = frameRecords(sequence.frames),
        palette = "cell",
      }),
    }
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
  local backgroundsAlias = archiveAlias("backgrounds")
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
    dependencies[#dependencies + 1] = {
      name = backgroundsAlias .. ":member:" .. record.fileId,
      role = "selection-cursor-" .. kind,
      sha1 = record.sha1,
    }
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
    local paletteTag = "source"
    if (sequenceId >= 3 and sequenceId <= 5) or (sequenceId >= 24 and sequenceId <= 27) then
      paletteTag = "slot0"
    end
    dependencies[#dependencies + 1] = {
      name = archiveAlias("resdat")
        .. ":selection-cursor:header:"
        .. ApricornBoxSources.resdatArchive.members.header
        .. ":animation:"
        .. sequenceId,
      sha1 = Hashing.hashLua({
        playMode = sequence.playMode,
        frames = frameRecords(sequence.frames),
        palette = paletteTag,
      }),
    }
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

  local dependencyHash = Hashing.hashLua(dependencies)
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
  local provenance = {
    cacheFormat = ApricornBoxAssetCache.FORMAT,
    schema = ApricornBoxAssetCache.SCHEMA,
    versionRomSha1 = romSha1,
    dependencyHash = dependencyHash,
    source = {
      backgrounds = {
        alias = ApricornBoxSources.backgroundArchive.alias,
        narcId = ApricornBoxSources.backgroundArchive.narcId,
        path = ApricornBoxSources.backgroundArchive.path,
      },
      resources = {
        alias = ApricornBoxSources.resdatArchive.alias,
        narcId = ApricornBoxSources.resdatArchive.narcId,
        path = ApricornBoxSources.resdatArchive.path,
      },
      actionMenu = {
        alias = ApricornBoxSources.actionMenuArchive.alias,
        narcId = ApricornBoxSources.actionMenuArchive.narcId,
        path = ApricornBoxSources.actionMenuArchive.path,
      },
    },
    dependencies = dependencies,
  }
  local marker = ApricornBoxAssetCache.marker(romSha1, dependencyHash)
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
      { role = "manifest", kind = "lua", value = martLiteral(manifest) },
      { role = "marker", kind = "bytes", value = marker },
      { role = "provenance", kind = "lua", value = martLiteral(provenance) },
    },
    references = references,
  }
end

return {
  families = apricornFamilies,
  buildApricornFinalize = buildApricornFinalize,
}
