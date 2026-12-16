-- Party recipe: Lua-owned composition over generic operations. Leaf jobs

local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldMessages = require("romdump.src.config.FieldMessages")
local PartyCache = require("libs.assets.src.PartyCache")
local PartySources = require("romdump.src.config.PartySources")
local PartyAssetSchema = require("libs.assets.src.PartyAssetSchema")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral
local martNarcMember = require("romdump.src.build.recipes.menus.Mart").martNarcMember
local martMessageCharmap = require("romdump.src.build.recipes.menus.Mart").martMessageCharmap
local martTokenize = require("romdump.src.build.recipes.menus.Mart").martTokenize

-- Party recipe: Lua-owned composition over generic operations. Leaf jobs
-- render the backdrops, panels, sprite sequences, glyphs and frames and
-- project the compact facts (sizes, palette colors, message words, source
-- hashes, icon timelines) that buildPartyFinalize consumes to assemble
-- the manifest, provenance and marker emitted by the emit.bundle root.

local function partyFactSelections()
  local screens = PartySources.screens
  local facts = {}
  local function add(role, label, archiveKey, memberId)
    facts[#facts + 1] = { role = role, label = label, archiveKey = archiveKey, memberId = memberId }
  end
  local headers = PartySources.headers
  for _, spec in ipairs({
    { member = headers.animation },
    { member = headers.cell },
    { member = headers.char },
    { member = headers.palette },
  }) do
    add("header-" .. spec.member, "headers", "headers", spec.member)
  end
  add("header-graphics", "headers", "headers", headers.graphics)
  add("main-char", "party", "archive", screens.mainChar)
  add("main-palette", "party", "archive", screens.mainPalette)
  add("sub-char", "party", "archive", screens.subChar)
  add("sub-palette", "party", "archive", screens.subPalette)
  add("detail-char", "party", "archive", screens.detailChar)
  add("backdrop-main", "party", "archive", screens.backdropMain)
  add("backdrop-sub", "party", "archive", screens.backdropSub)
  add("detail-sub", "party", "archive", screens.detailSub)
  add("panel-screen", "party", "archive", screens.panelScreen)
  for _, group in ipairs(PartySources.spriteGroups) do
    add(group.name .. "-char", "party", "archive", group.char)
    add(group.name .. "-palette", "party", "archive", group.palette)
    add(group.name .. "-cell", "party", "archive", group.cell)
    add(group.name .. "-anim", "party", "archive", group.anim)
  end
  local status = PartySources.status
  add("status-char", "status", "status", status.charMember)
  add("status-palette", "status", "status", status.paletteMember)
  add("status-cell", "status", "status", status.cellMember)
  add("status-anim", "status", "status", status.animationMember)
  local feedback = PartySources.feedback
  add("feedback-char", "feedback", "feedback", feedback.charMember)
  add("feedback-palette", "party", "archive", feedback.paletteMember)
  add("feedback-cell", "feedback", "feedback", feedback.cellMember)
  add("feedback-anim", "feedback", "feedback", feedback.animationMember)
  add("icon-animation", "icons", "icons", PartySources.iconShared.animationMember)
  add("context-frame-char", "party", "archive", PartySources.contextFrames.member)
  add("numeric-font", "font", "font", PartySources.numeric.member)
  local badges = PartySources.badges
  add("badge-palette", "badges", "badges", badges.paletteMember)
  add("badge-char", "badges", "badges", badges.charMember)
  add("badge-cell", "badges", "badges", badges.cellMember)
  add("badge-anim", "badges", "badges", badges.animationMember)
  add("message-bank-300", "messages", "messages", PartySources.messages.bank)
  add("message-role-palette", "font", "font", PartySources.messageRole.paletteMember)
  add("decoration-char", "party", "archive", PartySources.decoration.member)
  return facts
end

local function partyGeometry()
  local sources = PartySources
  local geometry = sources.geometry
  local panelWindows = sources.panelWindows
  local function shift(rect, origin)
    return { x = origin.x + rect.x, y = origin.y + rect.y, width = rect.width, height = rect.height }
  end
  local function neighbor(value, count)
    if value == nil or value == -1 then
      return nil
    end
    assert(
      type(value) == "number" and value % 1 == 0 and value >= 0 and value < count,
      "party context menu neighbor escapes its layout"
    )
    return value + 1
  end
  local function tileRect(tile)
    return { x = tile.x * 8, y = tile.y * 8, width = tile.width * 8, height = tile.height * 8 }
  end
  local function touchCopy(box)
    return { top = box.top, bottom = box.bottom, left = box.left, right = box.right }
  end
  local buttons = sources.contextButtons
  local topLevel = {}
  for _, count in ipairs(buttons.topCounts) do
    local ids = buttons.windowIds.top[count]
    local nav = buttons.navTopLevel[count]
    assert(
      type(ids) == "table" and #ids == count and type(nav) == "table" and #nav == count,
      "party top-level menu lacks a complete source mapping"
    )
    local layout = {}
    for index = 1, count do
      local buttonId = ids[index]
      assert(
        type(buttonId) == "number" and buttonId >= 0 and buttonId < #buttons.textWindows,
        "party top-level entry selects no source button"
      )
      local navRow = nav[index]
      local lateral = navRow[3]
      if lateral ~= nil and lateral ~= -1 then
        assert(lateral >= 0 and lateral < count, "party top-level lateral escapes its layout")
      end
      local across = (lateral == nil or lateral == -1) and index or (lateral + 1)
      local cancel = buttonId == buttons.cancelButton
      layout[index] = {
        textRect = tileRect(buttons.textWindows[buttonId + 1]),
        frameRect = tileRect(buttons.frames[buttonId + 1]),
        frameShape = cancel and "cancel" or "standard",
        style = cancel and "cancel" or ((index - 1) < buttons.commandStyleLimit and "command" or "field"),
        touch = touchCopy(buttons.hitboxes[buttonId + 1]),
        up = neighbor(navRow[1], count),
        down = neighbor(navRow[2], count),
        left = across,
        right = across,
      }
    end
    topLevel[count] = layout
  end
  local subcontext = {}
  for _, count in ipairs(buttons.subCounts) do
    local ids = buttons.windowIds.sub[count]
    local nav = buttons.navSubcontext[count]
    assert(
      type(ids) == "table" and #ids == count and type(nav) == "table" and #nav == count,
      "party subcontext menu lacks a complete source mapping"
    )
    local layout = {}
    for index = 1, count do
      local buttonId = ids[index]
      assert(
        type(buttonId) == "number" and buttonId >= 0 and buttonId < #buttons.textWindows,
        "party subcontext entry selects no source button"
      )
      local navRow = nav[index]
      local touch = buttonId == buttons.cancelButton and buttons.subHitboxes[5] or buttons.subHitboxes[index]
      assert(touch ~= nil, "party subcontext entry has no source touch mapping")
      local cancel = buttonId == buttons.cancelButton
      layout[index] = {
        textRect = tileRect(buttons.textWindows[buttonId + 1]),
        frameRect = tileRect(buttons.frames[buttonId + 1]),
        frameShape = cancel and "cancel" or "standard",
        style = cancel and "cancel" or ((index - 1) < buttons.commandStyleLimit and "command" or "field"),
        touch = touchCopy(touch),
        up = neighbor(navRow[1], count),
        down = neighbor(navRow[2], count),
      }
    end
    subcontext[count] = layout
  end
  local panels = {}
  for slot, placement in ipairs(geometry.panels) do
    local origin = placement.origin
    local selector = geometry.cursorSequenceSelectors[slot]
    assert(selector ~= nil, "every party slot has a source cursor sequence")
    local iconAnchor = geometry.monAnchors[slot]
    local heldAnchor = {
      x = iconAnchor.x + geometry.indicatorOffsets.heldFromIcon.x,
      y = iconAnchor.y + geometry.indicatorOffsets.heldFromIcon.y,
    }
    local nameRect = shift(panelWindows.name, origin)
    panels[slot] = {
      origin = { x = origin.x, y = origin.y },
      size = { width = geometry.panelSize.width, height = geometry.panelSize.height },
      iconAnchor = iconAnchor,
      ballAnchor = geometry.ballAnchors[slot],
      heldAnchor = heldAnchor,
      capsuleAnchor = {
        x = heldAnchor.x + geometry.indicatorOffsets.capsuleFromHeld.x,
        y = heldAnchor.y + geometry.indicatorOffsets.capsuleFromHeld.y,
      },
      statusRect = geometry.statusRects[slot],
      cursorSequence = selector + 1,
      text = {
        name = nameRect,
        level = shift(panelWindows.level, origin),
        gender = { x = nameRect.x + sources.genderOffset.x, y = nameRect.y + sources.genderOffset.y },
      },
      hp = {
        bar = shift(panelWindows.bar, origin),
        number = shift(panelWindows.number, origin),
      },
      compat = shift(panelWindows.compat, origin),
    }
  end
  local cancelSource = geometry.controls.cancel
  return {
    panels = panels,
    controls = {
      cancel = {
        anchor = {
          x = cancelSource.templateAnchor.x + cancelSource.normalSetupOffset.x,
          y = cancelSource.templateAnchor.y + cancelSource.normalSetupOffset.y,
        },
        textRect = {
          x = cancelSource.textRect.x,
          y = cancelSource.textRect.y,
          width = cancelSource.textRect.width,
          height = cancelSource.textRect.height,
        },
        align = cancelSource.align,
      },
    },
    contextMenu = { topLevel = topLevel, subcontext = subcontext },
  }
end

local function partyFamilies(version)
  local archives = {
    archive = HgssArchives.resolve(PartySources.archive.symbol, version.id),
    headers = HgssArchives.resolve(PartySources.headerArchive.symbol, version.id),
    messages = HgssArchives.resolve(PartySources.messages.archiveSymbol, version.id),
    font = HgssArchives.resolve(PartySources.numeric.fontSymbol, version.id),
    status = HgssArchives.resolve(PartySources.statusArchive.symbol, version.id),
    feedback = HgssArchives.resolve(PartySources.feedbackArchive.symbol, version.id),
    badges = HgssArchives.resolve(PartySources.badges.archiveSymbol, version.id),
    icons = HgssArchives.resolve(PartySources.iconArchive.symbol, version.id),
  }
  local mainPath = archives.archive.path
  local screens = PartySources.screens
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function member(archiveKey, memberId)
    return martNarcMember(archives[archiveKey].path, memberId)
  end
  local function imagePath(imageName)
    return PartyCache.assetDir() .. "/" .. imageName .. ".g4im"
  end
  local function screenFamily(name, characterId, paletteId, screenId, imageName, extraParameters)
    local parameters = { transparentZero = true, backdrop = false }
    for key, value in pairs(extraParameters or {}) do
      parameters[key] = value
    end
    add({
      name = name,
      operation = "nitro.g2d.screen",
      sources = {
        character = martNarcMember(mainPath, characterId),
        palette = martNarcMember(mainPath, paletteId),
        screen = martNarcMember(mainPath, screenId),
      },
      parameters = parameters,
      outputs = { image = { kind = "file", path = imagePath(imageName) } },
      size = "normal",
    })
  end
  local function screenLayer(characterId, paletteId, screenId, paletteBank)
    local layer = {
      kind = "screen",
      character = martNarcMember(mainPath, characterId),
      palette = martNarcMember(mainPath, paletteId),
      screen = martNarcMember(mainPath, screenId),
      transparentZero = true,
      backdrop = false,
    }
    if paletteBank ~= nil then
      layer.paletteBank = paletteBank
    end
    return layer
  end
  screenFamily("party.backdrop-main", screens.mainChar, screens.mainPalette, screens.backdropMain, "backdrop-main")
  screenFamily("party.backdrop-sub", screens.subChar, screens.subPalette, screens.backdropSub, "backdrop-sub")
  screenFamily("party.detail-sub", screens.detailChar, screens.subPalette, screens.detailSub, "detail-sub")
  add({
    name = "party.metrics-screens",
    operation = "raster.metrics",
    sources = {},
    parameters = {
      images = {
        screenLayer(screens.mainChar, screens.mainPalette, screens.backdropMain),
        screenLayer(screens.subChar, screens.subPalette, screens.backdropSub),
        screenLayer(screens.detailChar, screens.subPalette, screens.detailSub),
      },
    },
    outputs = {},
    size = "normal",
  })

  local panelPalette = PartySources.panelPalette
  local function absoluteBank(firstColor, relativeBank)
    local start = firstColor + relativeBank * 16
    assert(start % 16 == 0, "party panel palette slice is not bank aligned")
    return start / 16
  end
  for _, row in ipairs(PartySources.panelTemplates.rows) do
    local region = {
      x = 0,
      y = row.tileRow,
      widthTiles = PartySources.panelTemplates.tilesWide,
      heightTiles = PartySources.panelTemplates.tilesHigh,
    }
    if row.use == "aux" then
      screenFamily(
        "party.panel-aux",
        screens.mainChar,
        screens.mainPalette,
        screens.panelScreen,
        "panel-aux",
        { paletteBank = panelPalette.emptyBank, region = region }
      )
    else
      for _, state in ipairs(panelPalette.stateOrder) do
        screenFamily(
          "party.panel-" .. row.use .. "-" .. state,
          screens.mainChar,
          screens.mainPalette,
          screens.panelScreen,
          "panel-" .. row.use .. "-" .. state,
          {
            paletteBank = absoluteBank(panelPalette.firstColor, panelPalette.stateBanks[state]),
            region = region,
          }
        )
      end
    end
  end

  for _, name in ipairs(panelPalette.hpBarOrder) do
    local bar = panelPalette.hpBars[name]
    local bank = absoluteBank(panelPalette.firstColor, bar.bank)
    local width = panelPalette.hpBarWidth
    local height = panelPalette.hpBarHeight
    local function solidLayer(index, layerWidth, layerHeight, offset)
      return {
        kind = "solid",
        palette = martNarcMember(mainPath, screens.mainPalette),
        bank = bank,
        index = index,
        width = layerWidth,
        height = layerHeight,
        composition = "replace",
        offset = offset,
      }
    end
    add({
      name = "party.hp-" .. name,
      operation = "raster.compose",
      sources = {},
      parameters = {
        width = width,
        height = height,
        layers = {
          solidLayer(bar.edge, width, 1, { x = 0, y = 0 }),
          solidLayer(bar.body, width, height - 2, { x = 0, y = 1 }),
          solidLayer(bar.edge, width, 1, { x = 0, y = height - 1 }),
        },
      },
      outputs = { image = { kind = "file", path = imagePath("hp-" .. name) } },
      size = "normal",
    })
  end

  local function animationFamily(name, sources, sequenceId, prefix, paletteOverride, frameIds)
    local parameters = { sequenceId = sequenceId }
    if paletteOverride ~= nil then
      parameters.paletteOverride = paletteOverride
    end
    if frameIds ~= nil then
      parameters.frameIds = frameIds
    end
    add({
      name = name,
      operation = "nitro.g2d.animation",
      sources = sources,
      parameters = parameters,
      outputs = {
        frames = {
          kind = "id",
          directory = PartyCache.assetDir() .. "/" .. prefix .. "-",
          suffix = ".g4im",
          minDigits = 1,
        },
      },
      size = "normal",
    })
  end
  local function groupSources(archiveKey, group)
    return {
      character = member(archiveKey, group.char),
      palette = member(archiveKey, group.palette),
      cells = member(archiveKey, group.cell),
      animation = member(archiveKey, group.anim),
    }
  end
  for _, group in ipairs(PartySources.spriteGroups) do
    for _, sequenceNo in ipairs(group.sequences) do
      animationFamily(
        "party." .. group.name .. "-" .. sequenceNo,
        groupSources("archive", group),
        sequenceNo,
        group.name .. "-" .. sequenceNo,
        group.paletteBank
      )
    end
  end
  local status = PartySources.status
  local statusSources = {
    character = member("status", status.charMember),
    palette = member("status", status.paletteMember),
    cells = member("status", status.cellMember),
    animation = member("status", status.animationMember),
  }
  for _, record in ipairs(status.semanticSequences) do
    animationFamily(
      "party.status-" .. record.key,
      statusSources,
      record.sequence,
      "status-" .. record.key,
      status.paletteBank
    )
  end
  local feedback = PartySources.feedback
  local feedbackFrameIds = {}
  for frameId = 0, math.max(feedback.frameCount, #feedback.durations) - 1 do
    feedbackFrameIds[#feedbackFrameIds + 1] = frameId
  end
  animationFamily("party.feedback", {
    character = member("feedback", feedback.charMember),
    palette = member("archive", feedback.paletteMember),
    cells = member("feedback", feedback.cellMember),
    animation = member("feedback", feedback.animationMember),
  }, feedback.sequence, "feedback", 0, feedbackFrameIds)
  add({
    name = "party.icon-metadata",
    operation = "nitro.g2d.animation_metadata",
    sources = { animation = member("icons", PartySources.iconShared.animationMember) },
    parameters = {},
    outputs = {},
    size = "normal",
  })

  local paletteEntriesByBank = {}
  local function collectPaletteEntries(bank, slots)
    local entries = paletteEntriesByBank[bank] or {}
    local seen = {}
    for _, entry in ipairs(entries) do
      seen[entry] = true
    end
    for _, slot in ipairs(slots) do
      if not seen[slot] then
        seen[slot] = true
        entries[#entries + 1] = slot
      end
    end
    paletteEntriesByBank[bank] = entries
  end
  collectPaletteEntries(PartySources.textRoles.bank, PartySources.textRoles.ordinary)
  collectPaletteEntries(PartySources.textRoles.bank, PartySources.textRoles.male)
  collectPaletteEntries(PartySources.textRoles.bank, PartySources.textRoles.female)
  for _, roleName in ipairs({ "command", "field", "cancel" }) do
    for _, stateName in ipairs({ "raised", "depressed" }) do
      collectPaletteEntries(PartySources.contextRoles.bank, PartySources.contextRoles[roleName][stateName])
    end
  end
  local textBanks, textEntries = {}, {}
  local entrySeen = {}
  for bank in pairs(paletteEntriesByBank) do
    textBanks[#textBanks + 1] = bank
  end
  table.sort(textBanks)
  for _, bank in ipairs(textBanks) do
    for _, slot in ipairs(paletteEntriesByBank[bank]) do
      if not entrySeen[slot] then
        entrySeen[slot] = true
        textEntries[#textEntries + 1] = slot
      end
    end
  end
  table.sort(textEntries)
  add({
    name = "party.palette-text",
    operation = "nitro.g2d.palette",
    sources = { palette = member("archive", screens.mainPalette) },
    parameters = { banks = textBanks, entries = textEntries },
    outputs = {},
    size = "normal",
  })
  local messageRoleEntries = {
    PartySources.messageRole.foreground,
    PartySources.messageRole.shadow,
    PartySources.messageRole.background,
  }
  table.sort(messageRoleEntries)
  add({
    name = "party.palette-message-role",
    operation = "nitro.g2d.palette",
    sources = { palette = member("font", PartySources.messageRole.paletteMember) },
    parameters = { banks = { 0 }, entries = messageRoleEntries },
    outputs = {},
    size = "normal",
  })

  local contextFrames = PartySources.contextFrames
  for _, shape in ipairs(contextFrames.shapes) do
    assert(shape.width % 8 == 0 and shape.height % 8 == 0, "party context frame shape is not tile aligned")
    local tilesWide, tilesHigh = shape.width / 8, shape.height / 8
    for _, state in ipairs(contextFrames.states) do
      local base = contextFrames.tileBases[state]
      local tileIds = {}
      for position, offset in ipairs(contextFrames.tileOffsets) do
        tileIds[position] = base + offset
      end
      local entries = {
        { sourceIndex = tileIds[1], destX = 0, destY = 0, bank = contextFrames.paletteBank },
        {
          sourceIndex = tileIds[2],
          destX = tilesWide - 1,
          destY = 0,
          bank = contextFrames.paletteBank,
        },
        {
          sourceIndex = tileIds[3],
          destX = 0,
          destY = tilesHigh - 1,
          bank = contextFrames.paletteBank,
        },
        {
          sourceIndex = tileIds[4],
          destX = tilesWide - 1,
          destY = tilesHigh - 1,
          bank = contextFrames.paletteBank,
        },
      }
      for destY = 1, tilesHigh - 2 do
        entries[#entries + 1] = {
          sourceIndex = tileIds[5],
          destX = 0,
          destY = destY,
          bank = contextFrames.paletteBank,
        }
        entries[#entries + 1] = {
          sourceIndex = tileIds[6],
          destX = tilesWide - 1,
          destY = destY,
          bank = contextFrames.paletteBank,
        }
      end
      for destX = 1, tilesWide - 2 do
        entries[#entries + 1] = {
          sourceIndex = tileIds[7],
          destX = destX,
          destY = 0,
          bank = contextFrames.paletteBank,
        }
        entries[#entries + 1] = {
          sourceIndex = tileIds[8],
          destX = destX,
          destY = tilesHigh - 1,
          bank = contextFrames.paletteBank,
        }
      end
      add({
        name = "party.context-" .. shape.name .. "-" .. state,
        operation = "nitro.g2d.tiles",
        sources = {
          character = member("archive", contextFrames.member),
          palette = martNarcMember(mainPath, screens.mainPalette),
        },
        parameters = { widthTiles = tilesWide, heightTiles = tilesHigh, entries = entries },
        outputs = {
          image = { kind = "file", path = imagePath("context-" .. shape.name .. "-" .. state) },
        },
        size = "normal",
      })
    end
  end

  local numeric = PartySources.numeric
  assert(
    numeric.digitWidth == 8 and numeric.digitHeight == 8 and numeric.levelWidth == numeric.levelTiles * 8,
    "party numeric glyph geometry is not tile aligned"
  )
  local glyphRemap = {
    { value = 1, mapped = PartySources.textRoles.ordinary[1] },
    { value = 2, mapped = PartySources.textRoles.ordinary[2] },
  }
  local function glyphFamily(name, firstTile, widthTiles, imageName)
    local entries = {}
    for offset = 0, widthTiles - 1 do
      entries[#entries + 1] = {
        sourceIndex = firstTile + offset,
        destX = offset,
        destY = 0,
        bank = PartySources.textRoles.bank,
        remap = glyphRemap,
      }
    end
    add({
      name = name,
      operation = "nitro.g2d.tiles",
      sources = {
        character = member("font", numeric.member),
        palette = martNarcMember(mainPath, screens.mainPalette),
      },
      parameters = { widthTiles = widthTiles, heightTiles = 1, entries = entries },
      outputs = { image = { kind = "file", path = imagePath(imageName) } },
      size = "normal",
    })
  end
  for digit = 0, numeric.digitCount - 1 do
    glyphFamily("party.digit-" .. digit, digit, 1, "digit-" .. digit)
  end
  glyphFamily("party.slash", numeric.slashTile, 1, "slash")
  glyphFamily("party.level", numeric.levelTile, numeric.levelTiles, "level")

  local badges = PartySources.badges
  local badgeSources = {
    character = member("badges", badges.charMember),
    palette = member("badges", badges.paletteMember),
    cells = member("badges", badges.cellMember),
    animation = member("badges", badges.animationMember),
  }
  animationFamily("party.leaf", badgeSources, badges.leafSequence, "leaf", badges.paletteBank)
  animationFamily("party.crown", badgeSources, badges.crownSequence, "crown", badges.paletteBank)

  local decoration = PartySources.decoration
  local decorationRows = math.ceil(decoration.tileCount / decoration.columns)
  local decorationStride = math.min(decoration.tileCount, decoration.columns)
  local decorationEntries = {}
  for tile = 0, decoration.tileCount - 1 do
    decorationEntries[#decorationEntries + 1] = {
      sourceIndex = tile,
      destX = tile % decoration.columns,
      destY = math.floor(tile / decoration.columns),
      bank = 0,
    }
  end
  add({
    name = "party.decoration",
    operation = "nitro.g2d.tiles",
    sources = {
      character = member("archive", decoration.member),
      palette = martNarcMember(mainPath, screens.mainPalette),
    },
    parameters = {
      widthTiles = decorationStride,
      heightTiles = decorationRows,
      entries = decorationEntries,
    },
    outputs = { image = { kind = "file", path = imagePath("decoration") } },
    size = "normal",
  })

  local messageIds, messageIdSeen = {}, {}
  local function collectMessageId(messageId)
    if not messageIdSeen[messageId] then
      messageIdSeen[messageId] = true
      messageIds[#messageIds + 1] = messageId
    end
  end
  for _, name in ipairs(PartySources.messages.labelOrder) do
    collectMessageId(PartySources.messages.labels[name].index)
  end
  for _, name in ipairs(PartySources.messages.templateOrder) do
    collectMessageId(PartySources.messages.templates[name].index)
  end
  table.sort(messageIds)
  add({
    name = "party.messages",
    operation = "hgss.message_entries",
    sources = { archive = member("messages", PartySources.messages.bank) },
    parameters = {
      messageIds = messageIds,
      charmapVersion = FieldMessages.charmapVersion,
      charmap = martMessageCharmap(),
    },
    outputs = {},
    size = "normal",
  })

  local factSelections = {}
  for _, fact in ipairs(partyFactSelections()) do
    factSelections[#factSelections + 1] = {
      role = fact.role,
      source = member(fact.archiveKey, fact.memberId),
    }
  end
  add({
    name = "party.source-facts",
    operation = "hgss.source_facts",
    sources = {},
    parameters = { facts = factSelections },
    outputs = {},
    size = "normal",
  })

  add({
    name = "party",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = PartyCache.manifestPath() },
      provenance = { kind = "file", path = PartyCache.provenancePath() },
      marker = { kind = "file", path = PartyCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

local function partyLowerSegments(results, messageId, role, allowFlow)
  local metadata = assert(results["party.messages"], "party finalize needs the message projection")
  local entry
  for _, candidate in ipairs(metadata.entries) do
    if candidate.id == messageId then
      entry = candidate
      break
    end
  end
  entry = assert(entry, "party message role is absent: " .. role)
  local tokens = martTokenize(entry.tokens)
  local segments, pending = {}, {}
  local function flush()
    if #pending > 0 then
      segments[#segments + 1] = { kind = "text", value = table.concat(pending) }
      pending = {}
    end
  end
  local function lineBreak(flow)
    flush()
    if allowFlow then
      segments[#segments + 1] = { kind = "lineBreak", flow = flow }
    else
      segments[#segments + 1] = { kind = "text", value = "\n" }
    end
  end
  local slots = { item = {}, move = {}, quantity = {} }
  local function substitute(kind, token)
    flush()
    local buffer = token.args and token.args[1]
    assert(type(buffer) == "number", "party substitution names no string buffer: " .. role)
    local byBuffer = slots[kind]
    if byBuffer[buffer] == nil then
      local count = 0
      for _ in pairs(byBuffer) do
        count = count + 1
      end
      byBuffer[buffer] = count + 1
    end
    segments[#segments + 1] = { kind = kind, slot = byBuffer[buffer] }
  end
  local function itemRoleAllowed()
    for _, name in ipairs(PartySources.messages.itemSubstitutionRoles) do
      if role == "template:" .. name then
        return true
      end
    end
    return false
  end
  local substitutions = PartySources.messages.substitutions
  for _, token in ipairs(tokens) do
    if token.kind == "eos" then
      break
    elseif token.kind == "glyph" then
      pending[#pending + 1] = token.text
    elseif token.kind == "line_break" then
      lineBreak(nil)
    elseif token.kind == "prompt_break" then
      lineBreak("prompt")
    elseif token.kind == "page_break" then
      lineBreak("page")
    elseif token.kind == "substitution" and token.control == substitutions.name then
      flush()
      segments[#segments + 1] = { kind = "name" }
    elseif token.kind == "substitution" and token.control == substitutions.item and itemRoleAllowed() then
      substitute("item", token)
    elseif token.kind == "substitution" and token.control == substitutions.move then
      substitute("move", token)
    elseif token.kind == "substitution" and token.control == substitutions.quantity then
      substitute("quantity", token)
    elseif token.kind == "pause" or token.kind == "printer_callback" then
      flush()
    else
      error("party text carries an unsupported token " .. tostring(token.kind) .. ": " .. role)
    end
  end
  flush()
  assert(#segments > 0, "party text has no segments: " .. role)
  return segments
end

-- Builds the party emit.bundle finalize payload from adopted leaf
-- projections. `results` maps leaf family names to their typed metadata;
-- `romSha1` is the verified source identity from the frozen profile.
local function buildPartyFinalize(results, romSha1)
  local Hashing = require("romdump.src.digest.Hashing")
  local function result(name)
    return assert(results[name], "party finalize needs adopted results for " .. name)
  end
  local function fact(role)
    local metadata = result("party.source-facts")
    for _, candidate in ipairs(metadata.facts) do
      if candidate.role == role then
        return candidate
      end
    end
    error("party source fact is absent: " .. role)
  end
  local dependencies = {
    { name = "assetContract", sha1 = PartyCache.FORMAT .. ":" .. PartyCache.SCHEMA },
  }
  for _, selection in ipairs(partyFactSelections()) do
    local found = fact(selection.role)
    dependencies[#dependencies + 1] = {
      name = selection.label .. ":member:" .. selection.memberId,
      role = selection.role,
      sha1 = found.sha1,
    }
  end
  local headers = PartySources.headers
  for _, spec in ipairs({
    { member = headers.animation, records = headers.animationRecords },
    { member = headers.cell, records = headers.cellRecords },
    { member = headers.char, records = headers.charRecords },
    { member = headers.palette, records = headers.paletteRecords },
  }) do
    assert(
      fact("header-" .. spec.member).size == 4 + spec.records * 12,
      "party resource header carries an unexpected record census: " .. spec.member
    )
  end
  assert(fact("header-graphics").size == headers.graphicsBytes, "party graphics header carries an unexpected size")
  local provenance = {
    cacheFormat = PartyCache.FORMAT,
    schema = PartyCache.SCHEMA,
    versionRomSha1 = romSha1,
    source = martCopy(PartySources.provenance),
    selection = martCopy(PartySources),
    dependencies = dependencies,
  }

  local function assetPath(imageName)
    return PartyCache.assetDir() .. "/" .. imageName .. ".g4im"
  end
  local function checkedVisual(familyName, imageName, width, height)
    local metadata = result(familyName)
    local visual = { image = assetPath(imageName), width = width, height = height }
    assert(metadata.path == visual.image, "party result path does not match its binding: " .. familyName)
    assert(
      metadata.width == width and metadata.height == height,
      "party result size does not match its binding: " .. familyName
    )
    return visual
  end
  local function sequenceRecord(familyName, prefix)
    local metadata = result(familyName)
    local playback = PartySources.playbacks[metadata.playMode]
    assert(playback ~= nil, "party play mode is unsupported: " .. familyName)
    local frames = {}
    for playbackIndex, frame in ipairs(metadata.frames) do
      assert(
        frame.path == assetPath(prefix .. "-" .. frame.frameId),
        "party animation frame path does not match its binding: " .. familyName
      )
      assert(frame.duration > 0, "party frame timing is not integral: " .. familyName)
      local visual = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        durationTicks = frame.duration,
      }
      if frame.originX ~= 0 or frame.originY ~= 0 then
        visual.offset = { x = frame.originX, y = frame.originY }
      end
      frames[playbackIndex] = visual
    end
    if #frames == 1 then
      playback = "static"
    end
    return {
      frames = frames,
      loopFrom = metadata.loopStartFrameIdx + 1,
      playback = playback,
    }
  end

  local geometry = partyGeometry()
  local panelPalette = PartySources.panelPalette
  local templates = {}
  for _, row in ipairs(PartySources.panelTemplates.rows) do
    if row.use == "aux" then
      templates.aux = {
        image = assetPath("panel-aux"),
        width = PartySources.panelTemplates.tilesWide * 8,
        height = PartySources.panelTemplates.tilesHigh * 8,
      }
    else
      local variants = {}
      for _, state in ipairs(panelPalette.stateOrder) do
        variants[state] = {
          image = assetPath("panel-" .. row.use .. "-" .. state),
          width = PartySources.panelTemplates.tilesWide * 8,
          height = PartySources.panelTemplates.tilesHigh * 8,
        }
      end
      templates[row.use] = variants
    end
  end
  local panels = {}
  for slot, panel in ipairs(geometry.panels) do
    local record = martCopy(panel)
    local templateRole = assert(PartySources.geometry.panels[slot].template, "party panel template role is absent")
    record.chrome = templates[templateRole]
    assert(record.chrome ~= nil, "party panel template is missing: " .. templateRole)
    panels[slot] = record
  end

  local hpBars = {}
  for _, name in ipairs(panelPalette.hpBarOrder) do
    hpBars[name] = checkedVisual("party.hp-" .. name, "hp-" .. name, panelPalette.hpBarWidth, panelPalette.hpBarHeight)
  end

  local function groupRecord(groupName)
    local group
    for _, candidate in ipairs(PartySources.spriteGroups) do
      if candidate.name == groupName then
        group = candidate
      end
    end
    group = assert(group, "party sprite group is absent: " .. groupName)
    local sequences = {}
    for _, sequenceNo in ipairs(group.sequences) do
      sequences[#sequences + 1] =
        sequenceRecord("party." .. groupName .. "-" .. sequenceNo, groupName .. "-" .. sequenceNo)
    end
    return { sequences = sequences }
  end

  local metrics = result("party.metrics-screens")
  assert(#metrics.imageSizes == 3, "party screen metrics carry three backdrops")
  local function screenVisual(imageName, metricIndex)
    local size = metrics.imageSizes[metricIndex]
    return { image = assetPath(imageName), width = size.width, height = size.height }
  end

  local statusVisuals = {}
  for _, record in ipairs(PartySources.status.semanticSequences) do
    local metadata = result("party.status-" .. record.key)
    assert(#metadata.frames == 1, "party status carries an animated sequence: " .. record.key)
    local frame = metadata.frames[1]
    assert(
      frame.path == assetPath("status-" .. record.key .. "-0"),
      "party status frame path does not match its binding: " .. record.key
    )
    assert(
      frame.width == PartySources.status.labelWidth and frame.height == PartySources.status.labelHeight,
      "party status label escapes its bounds: " .. record.key
    )
    statusVisuals[record.key] = { image = frame.path, width = frame.width, height = frame.height }
  end

  local feedbackMeta = result("party.feedback")
  for index, want in ipairs(PartySources.feedback.durations) do
    local frame = feedbackMeta.frames[index]
    assert(frame ~= nil and frame.duration == want, "party feedback breaks its cadence")
  end
  local feedbackFrames = {}
  for index = 1, PartySources.feedback.frameCount do
    local frame = assert(feedbackMeta.frames[index], "party feedback selects a missing frame")
    assert(
      frame.path == assetPath("feedback-" .. frame.frameId),
      "party feedback frame path does not match its binding"
    )
    local visual = {
      image = frame.path,
      width = frame.width,
      height = frame.height,
      durationTicks = frame.duration,
    }
    if frame.originX ~= 0 or frame.originY ~= 0 then
      visual.offset = { x = frame.originX, y = frame.originY }
    end
    feedbackFrames[index] = visual
  end
  local feedbackVisual = {
    frames = feedbackFrames,
    loopFrom = 1,
    playback = "once",
    hideAtFrame = PartySources.feedback.hideAtFrame,
  }

  local iconMeta = result("party.icon-metadata")
  assert(#iconMeta.sequences == #PartySources.iconPeriods, "party icon animation carries an unexpected sequence census")
  local iconSequences = {}
  for sequenceIndex, sequence in ipairs(iconMeta.sequences) do
    local playback = PartySources.playbacks[sequence.playMode]
    assert(playback ~= nil, "party icon animation carries an unsupported play mode")
    local timeline = {}
    local total = 0
    for frameIndex, frame in ipairs(sequence.frames) do
      assert(frame.cell == 0 or frame.cell == 1, "party icon animation selects a cell outside its contract")
      assert(frame.duration > 0, "party icon animation carries non-integral frame timing")
      total = total + frame.duration
      timeline[frameIndex] = {
        iconFrame = frame.cell + 1,
        durationTicks = frame.duration,
        translateX = frame.translateX,
        translateY = frame.translateY,
      }
    end
    assert(total == PartySources.iconPeriods[sequenceIndex], "party icon animation breaks its audited period")
    if #sequence.frames == 1 then
      playback = "static"
    end
    assert(
      sequence.loopStartFrameIdx >= 0 and sequence.loopStartFrameIdx < #sequence.frames,
      "party icon animation carries an unreachable loop origin"
    )
    timeline.loopFrom = sequence.loopStartFrameIdx + 1
    timeline.playback = playback
    iconSequences[sequenceIndex] = timeline
  end

  local function paletteByIndex(familyName)
    local metadata = result(familyName)
    local byIndex = {}
    for _, entry in ipairs(metadata.entries) do
      byIndex[entry.index] = { r = entry.r, g = entry.g, b = entry.b, a = entry.a }
    end
    return byIndex
  end
  local textPalette = paletteByIndex("party.palette-text")
  local textBank = PartySources.textRoles.bank
  local function textRole(slots)
    local colors = {}
    for position, slot in ipairs(slots) do
      local color = assert(textPalette[textBank * 16 + slot], "party text role slot is unavailable: " .. slot)
      colors[position] = {
        r = color.r,
        g = color.g,
        b = color.b,
        a = position == 3 and 0 or 255,
      }
    end
    return { foreground = colors[1], shadow = colors[2], background = colors[3] }
  end
  local textRoles = {
    ordinary = textRole(PartySources.textRoles.ordinary),
    male = textRole(PartySources.textRoles.male),
    female = textRole(PartySources.textRoles.female),
  }
  local contextBank = PartySources.contextRoles.bank
  local function contextPick(slot)
    return assert(textPalette[contextBank * 16 + slot], "party context role slot is unavailable: " .. slot)
  end
  local function contextRole(triples)
    local resolved = {}
    for _, state in ipairs({ "raised", "depressed" }) do
      local slots = triples[state]
      resolved[state] = {
        foreground = contextPick(slots[1]),
        shadow = contextPick(slots[2]),
        background = contextPick(slots[3]),
      }
    end
    return resolved
  end
  local contextTextRoles = {
    command = contextRole(PartySources.contextRoles.command),
    field = contextRole(PartySources.contextRoles.field),
    cancel = contextRole(PartySources.contextRoles.cancel),
  }
  local messagePalette = paletteByIndex("party.palette-message-role")
  local function messagePick(slot)
    return assert(messagePalette[slot], "party message role slot is unavailable: " .. slot)
  end
  local messageRole = {
    foreground = messagePick(PartySources.messageRole.foreground),
    shadow = messagePick(PartySources.messageRole.shadow),
    background = messagePick(PartySources.messageRole.background),
  }

  local contextFrames = {}
  for _, shape in ipairs(PartySources.contextFrames.shapes) do
    local group = {}
    for _, state in ipairs(PartySources.contextFrames.states) do
      group[state] = checkedVisual(
        "party.context-" .. shape.name .. "-" .. state,
        "context-" .. shape.name .. "-" .. state,
        shape.width,
        shape.height
      )
    end
    contextFrames[shape.name] = group
  end

  local decoration = PartySources.decoration
  local decorationVisual = checkedVisual(
    "party.decoration",
    "decoration",
    math.min(decoration.tileCount, decoration.columns) * 8,
    math.ceil(decoration.tileCount / decoration.columns) * 8
  )

  local labels = {}
  for _, name in ipairs(PartySources.messages.labelOrder) do
    local selector = PartySources.messages.labels[name]
    local segments = partyLowerSegments(results, selector.index, "label:" .. name, false)
    assert(#segments == 1 and segments[1].kind == "text", "party label carries a non-display segment: " .. name)
    labels[name] = segments[1].value
  end
  local messageTemplates = {}
  for _, name in ipairs(PartySources.messages.templateOrder) do
    local selector = PartySources.messages.templates[name]
    messageTemplates[name] = {
      segments = partyLowerSegments(results, selector.index, "template:" .. name, true),
    }
  end

  local numeric = PartySources.numeric
  local digits = {}
  for digit = 0, numeric.digitCount - 1 do
    digits[digit + 1] =
      checkedVisual("party.digit-" .. digit, "digit-" .. digit, numeric.digitWidth, numeric.digitHeight)
  end
  local numberGlyphs = {
    advance = numeric.digitWidth,
    height = numeric.digitHeight,
    digits = digits,
    slash = checkedVisual("party.slash", "slash", numeric.digitWidth, numeric.digitHeight),
    level = checkedVisual("party.level", "level", numeric.levelWidth, numeric.digitHeight),
    placement = {
      level = martCopy(numeric.placement.level),
      current = martCopy(numeric.placement.current),
      slash = martCopy(numeric.placement.slash),
      max = martCopy(numeric.placement.max),
    },
  }

  local badges = PartySources.badges
  local shinyLeaves = {
    anchors = martCopy(badges.leafAnchors),
    crownAnchor = martCopy(badges.crownAnchor),
    leafSequence = badges.leafSequence,
    crownSequence = badges.crownSequence,
    paletteBank = badges.paletteBank,
    leaves = sequenceRecord("party.leaf", "leaf"),
    crown = sequenceRecord("party.crown", "crown"),
  }

  local cancelGeometry = geometry.controls.cancel
  local manifest = {
    schema = PartyAssetSchema.SCHEMA,
    panes = {
      main = { width = PartyAssetSchema.PANE_WIDTH, height = PartyAssetSchema.PANE_HEIGHT },
      sub = { width = PartyAssetSchema.PANE_WIDTH, height = PartyAssetSchema.PANE_HEIGHT },
    },
    panels = panels,
    controls = {
      cancel = {
        anchor = martCopy(cancelGeometry.anchor),
        label = labels.cancel,
        textRect = martCopy(cancelGeometry.textRect),
        align = cancelGeometry.align,
      },
    },
    detail = martCopy(PartySources.geometry.detail),
    windows = martCopy(PartySources.windows),
    visuals = {
      cursor = groupRecord("cursor"),
      balls = groupRecord("ball"),
      buttons = groupRecord("button"),
      held = groupRecord("held"),
      status = statusVisuals,
      feedback = feedbackVisual,
      hpBars = hpBars,
      backdropMain = screenVisual("backdrop-main", 1),
      backdropSub = screenVisual("backdrop-sub", 2),
      detailSub = screenVisual("detail-sub", 3),
      decoration = decorationVisual,
      auxPanel = templates.aux,
    },
    iconAnimations = { sequences = iconSequences },
    contextMenu = {
      topLevel = geometry.contextMenu.topLevel,
      subcontext = geometry.contextMenu.subcontext,
      textRoles = contextTextRoles,
      frames = contextFrames,
    },
    navigation = { dpad = martCopy(PartySources.geometry.dpad) },
    hitboxes = { touch = martCopy(PartySources.geometry.touch) },
    text = {
      labels = labels,
      templates = messageTemplates,
      roles = textRoles,
      messageRole = messageRole,
    },
    numberGlyphs = numberGlyphs,
    shinyLeaves = shinyLeaves,
  }
  local function validateWith(schemaFn, record, roleName)
    local ok, err = pcall(schemaFn, record)
    assert(ok, "party " .. roleName .. " violates its generated contract: " .. tostring(err))
  end
  validateWith(PartyAssetSchema.assertManifest, manifest, "manifest")
  local marker = PartyCache.marker(romSha1, Hashing.hashLua(provenance))
  local references, seenReferences = {}, {}
  for _, path in ipairs(PartyCache.referencedPaths(manifest)) do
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
  families = partyFamilies,
  buildPartyFinalize = buildPartyFinalize,
}
