-- Builds the field-ui emit.bundle finalize payload from adopted leaf

local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
local OptionsSources = require("romdump.src.config.OptionsSources")
local charmap = require("romdump.src.catalog.hgss.charmap")

local literal = require("romdump.src.build.recipes.field.FieldEntry").literal
local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldMessages = require("romdump.src.config.FieldMessages")

-- Builds the field-ui emit.bundle finalize payload from adopted leaf
-- projections: the single ui.lua manifest carrying every section, the
-- provenance dependency list in oracle read order, and the marker.
-- `results` maps leaf family names to their typed projections;
-- `romSha1` is the verified source identity from the frozen profile.
local function buildFieldUiFinalize(results, romSha1)
  local Hashing = require("romdump.src.build.Hashing")
  local InputGlyphMaskSource = require("romdump.src.build.recipes.support.InputGlyphMaskSource")
  local function result(name)
    return assert(results[name], "field-ui finalize needs adopted results for " .. name)
  end
  local factSha = {}
  for _, leafName in ipairs({
    "field-ui-source-facts-naming",
    "field-ui-source-facts-start-menu",
    "field-ui-source-facts-dialogue",
    "field-ui-source-facts-signposts",
    "field-ui-source-facts-trainer",
    "field-ui-source-facts-yes-no",
    "field-ui-source-facts-options",
    "field-ui-source-facts-input-glyphs",
  }) do
    for _, fact in ipairs(result(leafName).facts) do
      assert(fact.sha1 ~= nil, "field-ui source fact is missing its hash: " .. fact.role)
      factSha[fact.role] = fact.sha1
    end
  end
  local function sha(role)
    return assert(factSha[role], "field-ui source fact is absent: " .. role)
  end
  local function dep(name)
    return { name = name, sha1 = sha(name) }
  end

  local assets = {}
  local function stage(assetId, image, width, height)
    assets[assetId] = { image = image, width = width, height = height }
  end
  local function screenAsset(assetId, leafName)
    local screen = result(leafName)
    stage(assetId, screen.path, screen.width, screen.height)
    return screen
  end

  -- Naming screen section.
  local namingCfg = FieldUiAssets.namingScreen
  local namingAssets = FieldUiAssetCache.ASSET
  local baseScreen = screenAsset(namingAssets.NAMING_SCREEN_BASE, "field-ui-naming-base")
  local pages = {}
  for _, key in ipairs({ "upper", "lower", "symbols" }) do
    local assetId = namingAssets["NAMING_SCREEN_PAGE_" .. key:upper()]
    local image = FieldUiAssetCache.assetDir() .. "/naming-screen-page-" .. key .. ".g4im"
    stage(assetId, image, 256, 112)
    pages[key] = { asset = assetId, width = 256, height = 112 }
  end
  local function controlRecord(leafName, assetId, anchor)
    local frame = result(leafName).frames[1]
    stage(assetId, frame.path, frame.width, frame.height)
    return {
      asset = assetId,
      image = frame.path,
      width = frame.width,
      height = frame.height,
      anchor = { x = anchor.x, y = anchor.y },
      offset = { x = frame.originX, y = frame.originY },
    }
  end
  local function animationRecord(leafName, assetId, maskAssetId)
    local animation = result(leafName)
    local atlasWidth, atlasHeight = 0, 0
    for _, frame in ipairs(animation.frames) do
      atlasWidth = atlasWidth + frame.width
      if frame.height > atlasHeight then
        atlasHeight = frame.height
      end
    end
    local atlasPath = assert(animation.frames[1]).path
    stage(assetId, atlasPath, atlasWidth, atlasHeight)
    local record = { playMode = animation.playMode, loopStartFrameIdx = animation.loopStartFrameIdx, frames = {} }
    if maskAssetId ~= nil then
      local maskPath = atlasPath:gsub("%.g4im$", "-mask.g4im")
      stage(maskAssetId, maskPath, atlasWidth, atlasHeight)
      record.pulseAsset = maskAssetId
    end
    local cursorX = 0
    for index, frame in ipairs(animation.frames) do
      local entry = {
        asset = assetId,
        rect = { x = cursorX, y = 0, width = frame.width, height = frame.height },
        offset = { x = frame.originX, y = frame.originY },
        duration = frame.duration,
      }
      if maskAssetId ~= nil then
        entry.pulseRect = { x = cursorX, y = 0, width = frame.width, height = frame.height }
      end
      record.frames[index] = entry
      cursorX = cursorX + frame.width
    end
    return record
  end
  local controls = {}
  for _, id in ipairs({ "upper", "lower", "symbols", "back", "ok", "backing" }) do
    controls[id] = controlRecord(
      "field-ui-naming-control-" .. id,
      namingAssets["NAMING_SCREEN_CONTROL_" .. id:upper()],
      namingCfg.objAnchors[id]
    )
  end
  local pageSelected = {}
  for _, id in ipairs({ "upper", "lower", "symbols" }) do
    pageSelected[id] = controlRecord(
      "field-ui-naming-control-" .. id .. "-selected",
      namingAssets["NAMING_SCREEN_CONTROL_" .. id:upper() .. "_SELECTED"],
      namingCfg.objAnchors[id]
    )
  end
  local pressed = {}
  for _, id in ipairs({ "back", "ok" }) do
    local record = animationRecord(
      "field-ui-naming-control-" .. id .. "-pressed",
      namingAssets["NAMING_SCREEN_CONTROL_" .. id:upper() .. "_PRESSED"],
      nil
    )
    record.anchor = { x = namingCfg.objAnchors[id].x, y = namingCfg.objAnchors[id].y }
    pressed[id] = record
  end
  local keyboardCursor = animationRecord(
    "field-ui-naming-cursor-keyboard",
    namingAssets.NAMING_SCREEN_CURSOR_KEYBOARD,
    namingAssets.NAMING_SCREEN_CURSOR_KEYBOARD_MASK
  )
  keyboardCursor.origin = { x = namingCfg.cursorOrigin.x, y = namingCfg.cursorOrigin.y }
  keyboardCursor.stepX = namingCfg.cursorStepX
  keyboardCursor.stepY = namingCfg.cursorStepY
  local homeCursor = {}
  for _, id in ipairs({ "upper", "lower", "symbols", "back", "ok" }) do
    local record = animationRecord(
      "field-ui-naming-cursor-home-" .. id,
      namingAssets["NAMING_SCREEN_CURSOR_HOME_" .. id:upper()],
      namingAssets["NAMING_SCREEN_CURSOR_HOME_" .. id:upper() .. "_MASK"]
    )
    record.anchor = { x = namingCfg.homeCursorAnchors[id].x, y = namingCfg.homeCursorAnchors[id].y }
    homeCursor[id] = record
  end
  local slotNormal =
    controlRecord("field-ui-naming-slot-normal", namingAssets.NAMING_SCREEN_SLOT_NORMAL, namingCfg.entryOrigin)
  local slotSelected = animationRecord("field-ui-naming-slot-selected", namingAssets.NAMING_SCREEN_SLOT_SELECTED, nil)
  local function subjectRecord(leafName, assetId)
    local record = animationRecord(leafName, assetId, nil)
    record.anchor = { x = namingCfg.objAnchors.subject.x, y = namingCfg.objAnchors.subject.y }
    return record
  end
  local subjectMale = subjectRecord("field-ui-naming-subject-male", namingAssets.NAMING_SCREEN_SUBJECT_MALE)
  local subjectFemale = subjectRecord("field-ui-naming-subject-female", namingAssets.NAMING_SCREEN_SUBJECT_FEMALE)
  local rivalSubject = subjectRecord("field-ui-naming-subject-rival", namingAssets.NAMING_SCREEN_SUBJECT_RIVAL)
  local pokemonMetadata = result("field-ui-naming-pokemon-subject").sequences[1]
  local pokemonFrames = {}
  for index, frame in ipairs(pokemonMetadata.frames) do
    assert(
      frame.cell == namingCfg.pokemonSubjectCells[index],
      "naming pokemon subject animation selects an unsupported cell"
    )
    assert(
      (frame.element == "none" or frame.element == "translate")
        and frame.scaleX == 1
        and frame.scaleY == 1
        and frame.rotation == 0,
      "naming pokemon subject animation transform is unsupported"
    )
    assert(#frame.objects == 2, "naming pokemon subject cell does not carry its two source objects")
    local front, underlay = frame.objects[1], frame.objects[2]
    local function validObject(object)
      return object.tile == 703
        and object.width == 32
        and object.height == 32
        and not object.affine
        and not object.disabled
        and object.mode == 0
        and not object.mosaic
        and not object.color256
    end
    assert(
      validObject(front) and front.palette == 6 and not front.flipH and not front.flipV,
      "naming pokemon subject front object disagrees with the icon composition"
    )
    assert(
      validObject(underlay)
        and underlay.palette == 5
        and front.x == underlay.x
        and front.y == underlay.y
        and front.tile == underlay.tile
        and front.flipH == underlay.flipH
        and front.flipV == underlay.flipV
        and front.width == underlay.width
        and front.height == underlay.height
        and front.priority == underlay.priority,
      "naming pokemon subject underlay disagrees with the icon composition"
    )
    pokemonFrames[index] = {
      duration = frame.duration,
      parts = { { iconFrame = 1, offset = { x = front.x + frame.translateX, y = front.y + frame.translateY } } },
    }
  end
  local pokemonSubject = {
    playMode = pokemonMetadata.playMode,
    loopStartFrameIdx = pokemonMetadata.loopStartFrameIdx,
    anchor = { x = namingCfg.objAnchors.subject.x, y = namingCfg.objAnchors.subject.y },
    frames = pokemonFrames,
  }
  local pokemonGenderMarkers = {
    anchor = { x = namingCfg.pokemonGenderMarkerAnchor.x, y = namingCfg.pokemonGenderMarkerAnchor.y },
    male = animationRecord("field-ui-naming-pokemon-gender-male", namingAssets.NAMING_SCREEN_POKEMON_GENDER_MALE, nil),
    female = animationRecord(
      "field-ui-naming-pokemon-gender-female",
      namingAssets.NAMING_SCREEN_POKEMON_GENDER_FEMALE,
      nil
    ),
  }
  local keyboardWindow = namingCfg.keyboardWindow
  local keyboardCells = {}
  for row = 1, keyboardWindow.rows do
    keyboardCells[row] = {}
    for column = 1, keyboardWindow.columns do
      keyboardCells[row][column] = {
        x = namingCfg.pagePlacement.x + keyboardWindow.x + (column - 1) * keyboardWindow.cellWidth,
        y = namingCfg.pagePlacement.y
          + keyboardWindow.y
          + keyboardWindow.textInsetY
          + (row - 1) * keyboardWindow.rowHeight,
        width = keyboardWindow.cellWidth,
      }
    end
  end
  local namingSection = {
    base = { asset = namingAssets.NAMING_SCREEN_BASE, width = baseScreen.width, height = baseScreen.height },
    pages = pages,
    placement = {
      x = namingCfg.pagePlacement.x,
      y = namingCfg.pagePlacement.y,
      width = namingCfg.pagePlacement.width,
      height = namingCfg.pagePlacement.height,
    },
    text = {
      name = { x = namingCfg.nameOrigin.x, y = namingCfg.nameOrigin.y, advanceX = namingCfg.nameAdvanceX },
      keyboard = { cells = keyboardCells },
    },
    controls = controls,
    pageSelected = pageSelected,
    pressed = pressed,
    cursor = { keyboard = keyboardCursor, home = homeCursor },
    entrySlots = {
      origin = { x = namingCfg.entryOrigin.x, y = namingCfg.entryOrigin.y },
      stepX = namingCfg.entryStepX,
      normal = slotNormal,
      selected = slotSelected,
    },
    playerSubjects = { male = subjectMale, female = subjectFemale },
    rivalSubject = rivalSubject,
    pokemonSubject = pokemonSubject,
    pokemonGenderMarkers = pokemonGenderMarkers,
  }

  -- Input glyphs section: placements recomputed from the mask source
  -- geometry the recipe packed by.
  local glyphCfg = FieldUiAssets.inputGlyphs
  local function glyphKeyRows(key)
    local crop = glyphCfg.keyCrops[key]
    local rows = {}
    for row = 0, crop.rows * 16 - 1 do
      local line = {}
      for column = 0, crop.columns * 16 - 1 do
        local cellKey = (crop.x + math.floor(column / 16)) .. ":" .. (crop.y + math.floor(row / 16))
        local cell = InputGlyphMaskSource.cells[cellKey]
        line[#line + 1] = cell[math.floor(row % 16) + 1]:sub(math.floor(column % 16) + 1, math.floor(column % 16) + 1)
      end
      rows[#rows + 1] = table.concat(line)
    end
    return rows, crop
  end
  local function glyphKeyTrimmedSize(rows)
    local height = #rows
    local width = #rows[1]
    local left, top, right, bottom = width, height, -1, -1
    local function mark(column, row)
      if column < left then
        left = column
      end
      if column > right then
        right = column
      end
      if row < top then
        top = row
      end
      if row > bottom then
        bottom = row
      end
    end
    for row = 0, height - 1 do
      for column = 0, width - 1 do
        if rows[row + 1]:sub(column + 1, column + 1) == "#" then
          mark(column, row)
          if column + 1 < width and row + 1 < height and rows[row + 2]:sub(column + 2, column + 2) ~= "#" then
            mark(column + 1, row + 1)
          end
        end
      end
    end
    left = math.max(0, left - 1)
    top = math.max(0, top - 1)
    right = math.min(width - 1, right + 1)
    bottom = math.min(height - 1, bottom + 1)
    return right - left + 1, bottom - top + 1
  end
  local glyphRects = {}
  local glyphCursorX = 0
  for _, key in ipairs({ "a", "b", "x", "y", "psCross", "psCircle", "psSquare", "psTriangle" }) do
    glyphRects[key] = { x = glyphCursorX, y = 0, width = 16, height = 16 }
    glyphCursorX = glyphCursorX + 16 + 1
  end
  local glyphFaceRowEnd = glyphCursorX - 1
  local glyphKeyCursorX = 0
  local glyphKeyRowHeight = 0
  for _, key in ipairs({ "keyTab", "keyEscape", "keyReturn", "keyY", "keyU" }) do
    local rows, crop = glyphKeyRows(key)
    local width, height = crop.columns * 16, crop.rows * 16
    if key == "keyTab" then
      width, height = glyphKeyTrimmedSize(rows)
    end
    glyphRects[key] = { x = glyphKeyCursorX, y = 17, width = width, height = height }
    glyphKeyCursorX = glyphKeyCursorX + width + 1
    if height > glyphKeyRowHeight then
      glyphKeyRowHeight = height
    end
  end
  local glyphAtlasWidth = math.max(glyphFaceRowEnd, glyphKeyCursorX - 1)
  local glyphAtlasHeight = 17 + glyphKeyRowHeight
  stage(
    FieldUiAssetCache.ASSET.INPUT_GLYPHS,
    FieldUiAssetCache.assetDir() .. "/input-glyphs.g4im",
    glyphAtlasWidth,
    glyphAtlasHeight
  )
  local inputGlyphsSection = { asset = FieldUiAssetCache.ASSET.INPUT_GLYPHS, glyphs = glyphRects }

  -- Start menu section.
  local startMenuCfg = FieldUiAssets.startMenu
  local mainScreen = screenAsset(FieldUiAssetCache.ASSET.START_MENU_BACKGROUND, "field-ui-start-menu-main")
  local subScreen = screenAsset(FieldUiAssetCache.ASSET.START_MENU_CHROME_SUB, "field-ui-start-menu-sub")
  local iconPack = result("field-ui-start-menu-icons")
  stage(FieldUiAssetCache.ASSET.START_MENU_ICONS, iconPack.path, iconPack.width, iconPack.height)
  stage(
    FieldUiAssetCache.ASSET.START_MENU_ICON_PALETTE,
    FieldUiAssetCache.assetDir() .. "/start-menu-icon-palette.g4im",
    16,
    2
  )
  local bubblePalette = result("field-ui-start-menu-caller-bubble-palette")
  local function bankSlotColor(paletteResult, bank, slot)
    for _, entry in ipairs(paletteResult.entries) do
      if entry.bank == bank and entry.index == bank * 16 + slot then
        return entry
      end
    end
    error("field-ui palette leaf is missing bank " .. bank .. " slot " .. slot, 0)
  end
  local function roleColor(entry, alpha)
    return { r = entry.r, g = entry.g, b = entry.b, a = alpha }
  end
  local notification = startMenuCfg.phoneNotification
  local labelCfg = startMenuCfg.labelPalette
  local labelPalette = {
    foreground = roleColor(bankSlotColor(bubblePalette, labelCfg.bank, labelCfg.foreground), 1),
    shadow = roleColor(bankSlotColor(bubblePalette, labelCfg.bank, labelCfg.shadow), 1),
    background = roleColor(bankSlotColor(bubblePalette, labelCfg.bank, labelCfg.background), 0),
  }
  stage(
    FieldUiAssetCache.ASSET.START_MENU_CALLER_BUBBLE,
    FieldUiAssetCache.assetDir() .. "/start-menu-caller-bubble.g4im",
    40,
    32
  )
  local callerBubble = {
    asset = FieldUiAssetCache.ASSET.START_MENU_CALLER_BUBBLE,
    left = { rect = { x = 0, y = 0, width = 24, height = 32 } },
    right = { rect = { x = 24, y = 0, width = 8, height = 32 } },
    top = { rect = { x = 32, y = 0, width = 8, height = 8 } },
    bottom = { rect = { x = 32, y = 8, width = 8, height = 8 } },
    plate = roleColor(bankSlotColor(bubblePalette, notification.textPaletteBank, notification.textColor.background), 1),
    name = {
      foreground = roleColor(
        bankSlotColor(bubblePalette, notification.textPaletteBank, notification.textColor.foreground),
        1
      ),
      shadow = roleColor(bankSlotColor(bubblePalette, notification.textPaletteBank, notification.textColor.shadow), 1),
    },
  }
  local iconCursorX = 0
  local function iconVisual(leafName)
    local frame = result(leafName).frames[1]
    local record = {
      asset = FieldUiAssetCache.ASSET.START_MENU_ICONS,
      rect = { x = iconCursorX, y = 0, width = frame.width, height = frame.height },
      offset = { x = frame.originX, y = frame.originY },
    }
    iconCursorX = iconCursorX + frame.width
    return record
  end
  local iconVisualsByChar = {}
  local spriteRowIndex = 0
  for _, row in ipairs(startMenuCfg.iconRows) do
    if row.art == "sprite" then
      spriteRowIndex = spriteRowIndex + 1
      iconVisualsByChar[row.char] = {
        normal = iconVisual("field-ui-start-menu-icon-" .. spriteRowIndex .. "-normal"),
        selected = iconVisual("field-ui-start-menu-icon-" .. spriteRowIndex .. "-selected"),
      }
      if row.femaleChar then
        iconVisualsByChar[row.femaleChar] = {
          normal = iconVisual("field-ui-start-menu-icon-" .. spriteRowIndex .. "-female-normal"),
          selected = iconVisual("field-ui-start-menu-icon-" .. spriteRowIndex .. "-female-selected"),
        }
      end
    end
  end
  local shoesVisuals = {
    button = {
      off = iconVisual("field-ui-start-menu-shoes-button-off"),
      on = iconVisual("field-ui-start-menu-shoes-button-on"),
    },
    indicator = {
      off = iconVisual("field-ui-start-menu-shoes-indicator-off"),
      on = iconVisual("field-ui-start-menu-shoes-indicator-on"),
    },
  }
  local tabVisuals = {}
  for slot = 1, #startMenuCfg.registeredItems do
    tabVisuals[slot] = iconVisual("field-ui-start-menu-icon-tab-" .. slot)
  end
  assert(iconCursorX == iconPack.width, "start menu icon pack width disagrees with its frame leaves")
  local shakeMetadata = result("field-ui-start-menu-icon-shake-metadata")
  local shakeSequences = {}
  for _, sequence in ipairs(shakeMetadata.sequences) do
    shakeSequences[sequence.sequenceId] = sequence
  end
  local staticSequence = assert(shakeSequences[startMenuCfg.iconAnim], "shake metadata lacks the static icon sequence")
  local baseObjects = assert(staticSequence.frames[1]).objects
  local function shakeTrack(sequenceId)
    local sequence = assert(shakeSequences[sequenceId], "shake metadata lacks sequence " .. sequenceId)
    local frames = {}
    for index, frame in ipairs(sequence.frames) do
      assert(#frame.objects == #baseObjects, "start menu shake cell disagrees with the static cell")
      local dx = frame.objects[1].x - baseObjects[1].x
      local dy = frame.objects[1].y - baseObjects[1].y
      for objectIndex, object in ipairs(frame.objects) do
        assert(
          object.x - baseObjects[objectIndex].x == dx and object.y - baseObjects[objectIndex].y == dy,
          "start menu shake cell shifts its objects unevenly"
        )
      end
      frames[index] = { dx = dx, dy = dy, duration = frame.duration }
    end
    return { frames = frames }
  end
  local focusShake = {
    horizontal = shakeTrack(startMenuCfg.focusShakeSeqs.horizontal),
    vertical = shakeTrack(startMenuCfg.focusShakeSeqs.vertical),
  }
  local confirmHop = shakeTrack(startMenuCfg.confirmHopSeq)
  local ringing = result("field-ui-start-menu-ringing")
  local ringingWidth, ringingHeight = 0, 0
  for _, frame in ipairs(ringing.frames) do
    ringingWidth = ringingWidth + frame.width
    if frame.height > ringingHeight then
      ringingHeight = frame.height
    end
  end
  stage(FieldUiAssetCache.ASSET.START_MENU_RINGING, assert(ringing.frames[1]).path, ringingWidth, ringingHeight)
  local ringingRecord = {
    asset = FieldUiAssetCache.ASSET.START_MENU_RINGING,
    playMode = ringing.playMode,
    loopStartFrameIdx = ringing.loopStartFrameIdx,
    frames = {},
  }
  do
    local cursorX = 0
    for index, frame in ipairs(ringing.frames) do
      ringingRecord.frames[index] = {
        rect = { x = cursorX, y = 0, width = frame.width, height = frame.height },
        offset = { x = frame.originX, y = frame.originY },
        duration = frame.duration,
      }
      cursorX = cursorX + frame.width
    end
  end
  local iconTable = {}
  for index, row in ipairs(startMenuCfg.iconRows) do
    local entry = { art = row.art, label = row.label, labelKind = row.labelKind }
    if row.art == "sprite" then
      entry.visual = assert(iconVisualsByChar[row.char], "icon row references an uncompiled char")
      if row.femaleChar then
        entry.variants =
          { female = assert(iconVisualsByChar[row.femaleChar], "icon row references an uncompiled char") }
      end
    end
    iconTable[index] = entry
  end
  local positions = {}
  for position = 0, 6 do
    local anchor = startMenuCfg.actionAnchors[position]
    local labelWindow = startMenuCfg.labelWindows[position]
    local hitRect = startMenuCfg.touchRegions[position]
    local navigation = startMenuCfg.navigationCandidates[position]
    positions[position] = {
      anchor = { x = anchor.x, y = anchor.y },
      labelWindow = { x = labelWindow.x, y = labelWindow.y, width = labelWindow.width, height = labelWindow.height },
      hitRect = { x = hitRect.x, y = hitRect.y, width = hitRect.width, height = hitRect.height },
      navigation = {
        up = { navigation.up[1], navigation.up[2], navigation.up[3] },
        down = { navigation.down[1], navigation.down[2], navigation.down[3] },
        left = { navigation.left[1], navigation.left[2], navigation.left[3] },
        right = { navigation.right[1], navigation.right[2], navigation.right[3] },
      },
    }
  end
  local registeredItems = {}
  for slot, tab in ipairs(startMenuCfg.registeredItems) do
    registeredItems[slot] = {
      button = {
        anchor = { x = tab.button.anchor.x, y = tab.button.anchor.y },
        visual = assert(tabVisuals[slot], "every registered-item tab compiles its visual"),
      },
      iconAnchor = { x = tab.iconAnchor.x, y = tab.iconAnchor.y },
    }
  end
  local actionIcons = {}
  for actionId, icon in pairs(startMenuCfg.actionIcons) do
    actionIcons[actionId] = icon
  end
  local contexts = {}
  for index, row in ipairs(startMenuCfg.contexts) do
    local entries = {}
    for slot, icon in ipairs(row) do
      entries[slot] = icon
    end
    contexts[index] = entries
  end
  local startMenuSection = {
    background = { x = 0, y = 0, width = mainScreen.width, height = mainScreen.height },
    focusShake = focusShake,
    confirmHop = confirmHop,
    interactive = {
      cancelHitRect = {
        x = startMenuCfg.cancelTouchRegion.x,
        y = startMenuCfg.cancelTouchRegion.y,
        width = startMenuCfg.cancelTouchRegion.width,
        height = startMenuCfg.cancelTouchRegion.height,
      },
      positions = positions,
    },
    iconTable = iconTable,
    runningShoes = {
      hitRect = {
        x = startMenuCfg.runningShoes.touchRegion.x,
        y = startMenuCfg.runningShoes.touchRegion.y,
        width = startMenuCfg.runningShoes.touchRegion.width,
        height = startMenuCfg.runningShoes.touchRegion.height,
      },
      button = {
        anchor = { x = startMenuCfg.runningShoes.button.anchor.x, y = startMenuCfg.runningShoes.button.anchor.y },
        off = shoesVisuals.button.off,
        on = shoesVisuals.button.on,
      },
      indicator = {
        anchor = {
          x = startMenuCfg.runningShoes.indicator.anchor.x,
          y = startMenuCfg.runningShoes.indicator.anchor.y,
        },
        off = shoesVisuals.indicator.off,
        on = shoesVisuals.indicator.on,
      },
    },
    registeredItems = registeredItems,
    contexts = contexts,
    actionIcons = actionIcons,
    iconPalette = { asset = FieldUiAssetCache.ASSET.START_MENU_ICON_PALETTE, banks = 2, selectionBank = 2 },
    labelPalette = labelPalette,
    chrome = {
      main = { asset = FieldUiAssetCache.ASSET.START_MENU_BACKGROUND, transparentAboveY = 136 },
      sub = { asset = FieldUiAssetCache.ASSET.START_MENU_CHROME_SUB },
    },
    phoneNotification = {
      window = {
        tileLeft = notification.tileLeft,
        top = notification.top,
        height = notification.height,
        maxWidth = notification.maxWidthTiles,
      },
      ringing = ringingRecord,
      bubble = callerBubble,
    },
  }
  assert(subScreen.width ~= nil, "start menu sub screen projection is present")

  -- Dialogue frames section.
  local dialogueCfg = FieldUiAssets.dialogueFrames
  local function paletteRecord(paletteResult, bank)
    local record = {}
    for slot = 0, 15 do
      local entry = bankSlotColor(paletteResult, bank, slot)
      record[slot] = { r = entry.r, g = entry.g, b = entry.b }
    end
    return record
  end
  local frameTiles = {}
  local palettes = {}
  for frame = 0, dialogueCfg.frameCount - 1 do
    frameTiles[frame] = { x = 0, y = frame * 8, width = FieldUiAssetCache.GEOMETRY.FRAME_TILES * 8, height = 8 }
    palettes[frame] = paletteRecord(result("field-ui-dialogue-frame-palette-" .. frame), 0)
  end
  stage(
    FieldUiAssetCache.ASSET.DIALOGUE_FRAME_TILES,
    FieldUiAssetCache.assetDir() .. "/dialogue-frame-tiles.g4im",
    FieldUiAssetCache.GEOMETRY.FRAME_TILES * 8,
    (dialogueCfg.frameCount + 1) * 8
  )
  stage(
    FieldUiAssetCache.ASSET.DIALOGUE_CONTINUE_CURSOR,
    FieldUiAssetCache.assetDir() .. "/dialogue-continue-cursor.g4im",
    48,
    dialogueCfg.frameCount * 16
  )
  local cursorStyles = {}
  for style = 0, dialogueCfg.frameCount - 1 do
    cursorStyles[style] = { phases = {} }
    for phase = 0, 2 do
      cursorStyles[style].phases[phase] = { x = phase * 16, y = style * 16, width = 16, height = 16 }
    end
  end
  local dialogueSection = {
    count = dialogueCfg.frameCount,
    frameTiles = frameTiles,
    palettes = palettes,
    standardFrame = {
      frameTiles = { x = 0, y = dialogueCfg.frameCount * 8, width = 72, height = 8 },
      palette = paletteRecord(result("field-ui-dialogue-standard-palette"), 0),
    },
    continueCursor = {
      asset = FieldUiAssetCache.ASSET.DIALOGUE_CONTINUE_CURSOR,
      cycle = { 0, 1, 2, 1 },
      framePrinterTicks = 9,
      placement = { x = 240, y = 168, width = 16, height = 16 },
      styles = cursorStyles,
    },
  }

  -- Signposts section.
  stage(
    FieldUiAssetCache.ASSET.SIGNPOST_TILES,
    FieldUiAssetCache.assetDir() .. "/signpost-tiles.g4im",
    FieldUiAssetCache.GEOMETRY.FRAME_TILES * 8,
    #FieldUiAssets.signposts.sourceTypes * 8
  )
  local wayfindingRowCount = 0
  for _, sourceType in ipairs(FieldUiAssets.signposts.sourceTypes) do
    local spec = FieldUiAssets.signposts.wayfinding[sourceType]
    if spec then
      wayfindingRowCount = wayfindingRowCount + #spec.maps
    end
  end
  stage(
    FieldUiAssetCache.ASSET.SIGNPOST_WAYFINDING,
    FieldUiAssetCache.assetDir() .. "/wayfinding-tiles.g4im",
    FieldUiAssetCache.GEOMETRY.WAYFINDING_WIDTH,
    wayfindingRowCount * FieldUiAssetCache.GEOMETRY.WAYFINDING_HEIGHT
  )
  local signpostPalette = result("field-ui-signpost-palette")
  local signpostTypes = {}
  do
    local rowIndex = 0
    for _, sourceType in ipairs(FieldUiAssets.signposts.sourceTypes) do
      local typeEntry = {
        sourceType = sourceType,
        palette = paletteRecord(signpostPalette, sourceType),
        frameTiles = {
          x = 0,
          y = rowIndex * 8,
          width = FieldUiAssetCache.GEOMETRY.FRAME_TILES * 8,
          height = 8,
        },
      }
      rowIndex = rowIndex + 1
      local spec = FieldUiAssets.signposts.wayfinding[sourceType]
      if spec then
        local mapRects = {}
        for _, map in ipairs(spec.maps) do
          mapRects[map] = {
            x = 0,
            y = 0,
            width = FieldUiAssetCache.GEOMETRY.WAYFINDING_WIDTH,
            height = FieldUiAssetCache.GEOMETRY.WAYFINDING_HEIGHT,
          }
        end
        typeEntry.wayfinding = mapRects
      end
      signpostTypes[sourceType] = typeEntry
    end
  end
  -- Wayfinding rects follow the stacked row order across source types.
  do
    local index = 0
    for _, sourceType in ipairs(FieldUiAssets.signposts.sourceTypes) do
      local spec = FieldUiAssets.signposts.wayfinding[sourceType]
      if spec then
        for _, map in ipairs(spec.maps) do
          signpostTypes[sourceType].wayfinding[map].y = index * FieldUiAssetCache.GEOMETRY.WAYFINDING_HEIGHT
          index = index + 1
        end
      end
    end
  end
  local signpostSection = {
    textColors = { foreground = 2, shadow = 10, background = 15 },
    types = signpostTypes,
  }

  -- Trainer card and yes/no prompt sections. The atlas stacks the six
  -- star-count backgrounds, the no-dex background, and the male/female
  -- portraits as 256x192 rows in that order.
  local trainerScreen = screenAsset(FieldUiAssetCache.ASSET.TRAINER_CARD_FRONT, "field-ui-trainer-card")
  local cardGeometry = FieldUiAssetCache.GEOMETRY
  assert(
    trainerScreen.width == cardGeometry.TRAINER_CARD_WIDTH
      and trainerScreen.height == cardGeometry.TRAINER_CARD_HEIGHT * (cardGeometry.TRAINER_CARD_STAR_STATES + 3),
    "trainer card atlas must stack every background and portrait variant"
  )
  local function cardRect(row)
    return {
      x = 0,
      y = row * cardGeometry.TRAINER_CARD_HEIGHT,
      width = cardGeometry.TRAINER_CARD_WIDTH,
      height = cardGeometry.TRAINER_CARD_HEIGHT,
    }
  end
  local starRects = {}
  for star = 0, cardGeometry.TRAINER_CARD_STAR_STATES - 1 do
    starRects[star] = cardRect(star)
  end
  local trainerSection = {
    background = {
      stars = starRects,
      noDex = cardRect(cardGeometry.TRAINER_CARD_STAR_STATES),
    },
    portrait = {
      male = cardRect(cardGeometry.TRAINER_CARD_STAR_STATES + 1),
      female = cardRect(cardGeometry.TRAINER_CARD_STAR_STATES + 2),
    },
  }
  local yesNoStates = {
    {
      key = "yesNormal",
      asset = FieldUiAssetCache.ASSET.YES_NO_PROMPT_YES_NORMAL,
      leaf = "field-ui-yes-no-yes-normal",
    },
    {
      key = "yesSelected",
      asset = FieldUiAssetCache.ASSET.YES_NO_PROMPT_YES_SELECTED,
      leaf = "field-ui-yes-no-yes-selected",
    },
    { key = "noNormal", asset = FieldUiAssetCache.ASSET.YES_NO_PROMPT_NO_NORMAL, leaf = "field-ui-yes-no-no-normal" },
    {
      key = "noSelected",
      asset = FieldUiAssetCache.ASSET.YES_NO_PROMPT_NO_SELECTED,
      leaf = "field-ui-yes-no-no-selected",
    },
  }
  local yesNoVisuals = {}
  for _, state in ipairs(yesNoStates) do
    local screen = screenAsset(state.asset, state.leaf)
    assert(
      screen.width == FieldUiAssetCache.GEOMETRY.PROMPT_BUTTON_WIDTH
        and screen.height == FieldUiAssetCache.GEOMETRY.PROMPT_BUTTON_HEIGHT,
      "yes/no prompt screen must be the compact 48x32 surface"
    )
    yesNoVisuals[state.key] = {
      asset = state.asset,
      rect = {
        x = 0,
        y = 0,
        width = FieldUiAssetCache.GEOMETRY.PROMPT_BUTTON_WIDTH,
        height = FieldUiAssetCache.GEOMETRY.PROMPT_BUTTON_HEIGHT,
      },
    }
  end
  local yesNoSection = {
    shapes = {
      compact = {
        width = FieldUiAssetCache.GEOMETRY.PROMPT_BUTTON_WIDTH,
        height = FieldUiAssetCache.GEOMETRY.PROMPT_BUTTON_HEIGHT,
        yes = { normal = yesNoVisuals.yesNormal, selected = yesNoVisuals.yesSelected },
        no = { normal = yesNoVisuals.noNormal, selected = yesNoVisuals.noSelected },
      },
    },
  }

  -- Options section.
  local headerScreen =
    screenAsset(FieldUiAssetCache.ASSET.OPTIONS_HEADER_BACKGROUND, "field-ui-options-header-background")
  local footerScreen =
    screenAsset(FieldUiAssetCache.ASSET.OPTIONS_FOOTER_BACKGROUND, "field-ui-options-footer-background")
  local previewScreen =
    screenAsset(FieldUiAssetCache.ASSET.OPTIONS_PREVIEW_BACKGROUND, "field-ui-options-preview-background")
  assert(headerScreen.width == 256 and headerScreen.height == 24, "options header band must be 256x24")
  assert(footerScreen.width == 256 and footerScreen.height == 24, "options footer band must be 256x24")
  assert(previewScreen.width == 256 and previewScreen.height == 192, "options preview must be 256x192")
  stage(
    FieldUiAssetCache.ASSET.OPTIONS_SELECTION_OVERLAY,
    FieldUiAssetCache.assetDir() .. "/options-selection-overlay.g4im",
    256,
    30
  )
  stage(FieldUiAssetCache.ASSET.OPTIONS_ROW_ODD, FieldUiAssetCache.assetDir() .. "/options-row-odd.g4im", 256, 24)
  stage(FieldUiAssetCache.ASSET.OPTIONS_ROW_EVEN, FieldUiAssetCache.assetDir() .. "/options-row-even.g4im", 256, 24)
  stage(FieldUiAssetCache.ASSET.OPTIONS_ROW_FRAME, FieldUiAssetCache.assetDir() .. "/options-row-frame.g4im", 256, 72)
  local chromePack = result("field-ui-options-chrome")
  stage(FieldUiAssetCache.ASSET.OPTIONS_CHROME, chromePack.path, chromePack.width, chromePack.height)
  local chromeImage = chromePack.path
  local chromeCursorX = 0
  local chromeSequences = {}
  for slot = 0, 9 do
    local animation = result("field-ui-options-chrome-seq-" .. slot)
    local loop = animation.playMode == "forward_loop" or animation.playMode == "reverse_loop"
    assert(
      loop or animation.playMode == "forward" or animation.playMode == "reverse",
      "options animation carries an unsupported play mode"
    )
    local frames = {}
    local minX, minY, maxX, maxY
    for index, frame in ipairs(animation.frames) do
      frames[index] = {
        image = chromeImage,
        atlas = { x = chromeCursorX, y = 0, width = frame.width, height = frame.height },
        offset = { x = frame.originX, y = frame.originY },
        ticks = frame.duration,
      }
      chromeCursorX = chromeCursorX + frame.width
      local x1, y1 = frame.originX, frame.originY
      local x2, y2 = x1 + frame.width, y1 + frame.height
      if minX == nil or x1 < minX then
        minX = x1
      end
      if minY == nil or y1 < minY then
        minY = y1
      end
      if maxX == nil or x2 > maxX then
        maxX = x2
      end
      if maxY == nil or y2 > maxY then
        maxY = y2
      end
    end
    chromeSequences[slot] = {
      frames = frames,
      loop = loop,
      bounds = { x = minX, y = minY, width = maxX - minX, height = maxY - minY },
    }
  end
  local function faceSequence(slot)
    local firstFrame = result("field-ui-options-chrome-seq-" .. slot).frames[1]
    local record = {
      frames = {
        {
          image = chromeImage,
          atlas = { x = chromeCursorX, y = 0, width = firstFrame.width, height = firstFrame.height },
          offset = { x = 0, y = 0 },
          ticks = 1,
        },
      },
      loop = true,
      bounds = { x = 0, y = 0, width = firstFrame.width, height = firstFrame.height },
    }
    chromeCursorX = chromeCursorX + firstFrame.width
    return record
  end
  local unselectedSmall = faceSequence(0)
  local unselectedWide = faceSequence(1)
  assert(chromeCursorX == chromePack.width, "options chrome pack width disagrees with its sequence leaves")
  local function fieldUiTokenize(words)
    local tokens = {}
    local index = 1
    while index <= #words do
      local word = words[index]
      if word == 0xFFFF then
        local kind = assert(words[index + 1], "options label token is truncated")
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
          local control = assert(words[index + 2], "options label control is truncated")
          local argumentCount = assert(words[index + 3], "options label control is truncated")
          local args, raw = {}, { 0xFFFE, control, argumentCount }
          for offset = 1, argumentCount do
            local argument = assert(words[index + 3 + offset], "options label argument is truncated")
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
          local length = assert(words[index + 2], "options label trainer name is truncated")
          local raw = {}
          for offset = 2, length do
            raw[#raw + 1] = assert(words[index + 2 + offset], "options label trainer name payload is truncated")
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
          local control = assert(words[index + 2], "options label unsupported control is truncated")
          tokens[#tokens + 1] = {
            kind = "unsupported_control",
            control = control,
            args = {},
            raw = { control },
          }
          index = index + 3
        else
          error("options label token kind is unknown: " .. tostring(kind), 0)
        end
      else
        local text = charmap.glyphs[word]
        assert(text ~= nil, "options label glyph is absent from the charmap")
        tokens[#tokens + 1] = { kind = "glyph", code = word, text = text, raw = { word } }
        index = index + 1
      end
    end
    return tokens
  end
  local labelEntries = {}
  for _, entry in ipairs(result("field-ui-options-labels").entries) do
    labelEntries[entry.id] = entry
  end
  local function lowerLabel(messageId)
    local entry = assert(labelEntries[messageId], "options label entry is missing: " .. messageId)
    local tokens = fieldUiTokenize(entry.tokens)
    return { text = FieldMessageText.tokensToText(tokens), tokens = tokens }
  end
  local slots = OptionsSources.messages
  local labels = {
    title = lowerLabel(slots.title),
    textSpeed = lowerLabel(slots.textSpeed),
    battleScene = lowerLabel(slots.battleScene),
    battleStyle = lowerLabel(slots.battleStyle),
    soundMode = lowerLabel(slots.soundMode),
    textFrame = lowerLabel(slots.textFrame),
    confirm = lowerLabel(slots.confirm),
    quit = lowerLabel(slots.quit),
    textSpeedValues = { mid = lowerLabel(slots.textSpeedValues.mid), fast = lowerLabel(slots.textSpeedValues.fast) },
    battleSceneValues = { on = lowerLabel(slots.battleSceneValues.on), off = lowerLabel(slots.battleSceneValues.off) },
    battleStyleValues = {
      shift = lowerLabel(slots.battleStyleValues.shift),
      set = lowerLabel(slots.battleStyleValues.set),
    },
    soundModeValues = {
      stereo = lowerLabel(slots.soundModeValues.stereo),
      mono = lowerLabel(slots.soundModeValues.mono),
    },
    frameValues = {},
  }
  for frame = 0, slots.frameValueCount - 1 do
    labels.frameValues[frame] = lowerLabel(slots.firstFrameValue + frame)
  end
  local framePreviewText = {}
  for frame = 0, slots.framePreviewCount - 1 do
    framePreviewText[frame] = lowerLabel(slots.firstFramePreview + frame)
  end
  local DisplayTiming = require("libs.nds.src.gx.DisplayTiming")
  local optionsSection = {
    version = 7,
    backdrops = {
      header = FieldUiAssetCache.ASSET.OPTIONS_HEADER_BACKGROUND,
      footer = FieldUiAssetCache.ASSET.OPTIONS_FOOTER_BACKGROUND,
      preview = FieldUiAssetCache.ASSET.OPTIONS_PREVIEW_BACKGROUND,
    },
    rowBackings = {
      odd = FieldUiAssetCache.ASSET.OPTIONS_ROW_ODD,
      even = FieldUiAssetCache.ASSET.OPTIONS_ROW_EVEN,
      frame = FieldUiAssetCache.ASSET.OPTIONS_ROW_FRAME,
    },
    selectionOverlay = FieldUiAssetCache.ASSET.OPTIONS_SELECTION_OVERLAY,
    labels = labels,
    choices = {
      small = { unselected = unselectedSmall, selected = chromeSequences[0] },
      wide = { unselected = unselectedWide, selected = chromeSequences[1] },
    },
    arrows = {
      left = { idle = chromeSequences[2], pressed = chromeSequences[3] },
      right = { idle = chromeSequences[4], pressed = chromeSequences[5] },
    },
    actions = {
      normal = chromeSequences[6],
      focused = chromeSequences[7],
      pressed = chromeSequences[8],
      pressedFocused = chromeSequences[9],
    },
    framePreviewText = framePreviewText,
    animationTickSeconds = 1 / DisplayTiming.REFRESH_HZ,
  }

  -- Provenance dependencies in oracle read order.
  local dependencies = {
    { name = "assetContract", sha1 = FieldUiAssetCache.FORMAT .. ":" .. FieldUiAssetCache.SCHEMA },
  }
  local function addDep(entry)
    dependencies[#dependencies + 1] = entry
  end
  addDep({ name = "input-glyphs:cc0-source", sha1 = InputGlyphMaskSource.sourceSha1 })
  addDep({
    name = FieldUiAssets.inputGlyphs.archiveAlias .. ":member:" .. FieldUiAssets.inputGlyphs.charMember,
    role = "badge char",
    sha1 = sha(FieldUiAssets.inputGlyphs.archiveAlias .. ":member:" .. FieldUiAssets.inputGlyphs.charMember),
  })
  addDep({
    name = FieldUiAssets.inputGlyphs.archiveAlias .. ":member:" .. FieldUiAssets.inputGlyphs.paletteMember,
    role = "badge palette",
    sha1 = sha(FieldUiAssets.inputGlyphs.archiveAlias .. ":member:" .. FieldUiAssets.inputGlyphs.paletteMember),
  })
  addDep(dep(FieldUiAssets.inputGlyphs.archiveAlias .. ":narc"))
  do
    local alias = FieldUiAssets.startMenu.alias
    local cfg = FieldUiAssets.startMenu
    for _, memberId in ipairs({
      cfg.backgroundCharMember,
      cfg.backgroundScreenMember,
      cfg.backgroundPaletteMember,
      cfg.subBackgroundCharMember,
      cfg.subBackgroundScreenMember,
      cfg.subBackgroundPaletteMember,
    }) do
      addDep(dep(alias .. ":member:" .. memberId))
    end
    for _, memberId in ipairs(cfg.iconCharMembers) do
      addDep(dep(alias .. ":member:" .. memberId))
    end
    for _, memberId in ipairs({
      cfg.iconCellMember,
      cfg.iconAnimMember,
      cfg.iconPaletteMember,
      cfg.runningShoes.charMember,
      cfg.runningShoes.cellMember,
      cfg.runningShoes.animMember,
      cfg.runningShoes.paletteMember,
    }) do
      addDep(dep(alias .. ":member:" .. memberId))
    end
    addDep(dep(alias .. ":narc"))
  end
  do
    local alias = FieldUiAssets.dialogueFrames.alias
    local cfg = FieldUiAssets.dialogueFrames
    for frame = 0, cfg.frameCount - 1 do
      addDep(dep(alias .. ":member:" .. (cfg.firstFrameMember + frame)))
      addDep(dep(alias .. ":palette:" .. (cfg.firstPaletteMember + frame)))
    end
    addDep(dep(alias .. ":member:" .. cfg.standardFrameMember))
    addDep(dep(alias .. ":palette:" .. cfg.standardPaletteMember))
    addDep(dep(alias .. ":narc"))
    addDep(dep(alias .. ":member:" .. cfg.continueCursorMember))
  end
  do
    local alias = FieldUiAssets.signposts.alias
    addDep(dep(alias .. ":narc"))
    for _, sourceType in ipairs(FieldUiAssets.signposts.sourceTypes) do
      local spec = FieldUiAssets.signposts.wayfinding[sourceType]
      if spec then
        for _, map in ipairs(spec.maps) do
          addDep(dep(alias .. ":wayfinding:" .. sourceType .. "." .. map))
        end
      end
    end
  end
  addDep(dep(FieldUiAssets.trainerCard.alias .. ":narc"))
  do
    local alias = FieldUiAssets.yesNoPrompt.alias
    for _, key in ipairs({ "yes.normal", "yes.selected", "no.normal", "no.selected" }) do
      addDep(dep(alias .. ":prompt:" .. key))
    end
    addDep(dep(alias .. ":narc"))
  end
  do
    local alias = FieldUiAssets.namingScreen.alias
    local cfg = FieldUiAssets.namingScreen
    addDep(dep(alias .. ":palette:" .. cfg.paletteMember))
    addDep(dep(alias .. ":member:" .. cfg.charMember))
    addDep(dep(alias .. ":member:" .. cfg.baseScreenMember))
    for _, key in ipairs({ "upper", "lower", "symbols" }) do
      addDep(dep(alias .. ":member:" .. cfg.pageScreenMembers[key]))
    end
    addDep(dep(alias .. ":narc"))
    for _, memberId in ipairs({ cfg.objCharMember, cfg.objPaletteMember, cfg.objCellMember, cfg.objAnimMember }) do
      addDep(dep(alias .. ":member:" .. memberId))
    end
  end
  do
    local resdatSymbol = OptionsSources.resdat.symbol
    local archiveSymbol = OptionsSources.archive.symbol
    for _, memberId in ipairs({
      OptionsSources.resdat.lists.animation,
      OptionsSources.resdat.lists.cell,
      OptionsSources.resdat.lists.char,
      OptionsSources.resdat.lists.palette,
      OptionsSources.resdat.headers,
    }) do
      addDep(dep(resdatSymbol .. ":member:" .. memberId))
    end
    addDep(dep(resdatSymbol .. ":narc"))
    addDep(dep(archiveSymbol .. ":narc"))
    for _, memberId in ipairs({
      OptionsSources.members.facePalette,
      OptionsSources.members.previewPalette,
      OptionsSources.members.palettes[1],
      OptionsSources.members.palettes[2],
      OptionsSources.members.faceChar,
      OptionsSources.members.previewChar,
      OptionsSources.members.chars[1],
      OptionsSources.members.chars[2],
      OptionsSources.members.chars[3],
      OptionsSources.members.cells[1],
      OptionsSources.members.cells[2],
      OptionsSources.members.cells[3],
      OptionsSources.members.cells[4],
      OptionsSources.members.animations[1],
      OptionsSources.members.animations[2],
      OptionsSources.members.animations[3],
      OptionsSources.members.animations[4],
    }) do
      addDep(dep(archiveSymbol .. ":member:" .. memberId))
    end
    addDep(dep(archiveSymbol .. ":member:" .. OptionsSources.members.faceScreen))
    addDep({
      name = "messages:member:" .. OptionsSources.messageBank,
      role = "options-labels",
      sha1 = sha("messages:member:" .. OptionsSources.messageBank),
    })
    addDep(dep(archiveSymbol .. ":member:" .. OptionsSources.members.faceScreen))
    addDep(dep(archiveSymbol .. ":member:" .. OptionsSources.members.previewScreen))
    addDep(dep(archiveSymbol .. ":member:" .. OptionsSources.selectionOverlayScreen))
  end

  local manifest = {
    schema = FieldUiAssetCache.SCHEMA,
    reference = { width = 256, height = 192 },
    assets = assets,
    inputGlyphs = inputGlyphsSection,
    dialogueFrames = dialogueSection,
    signposts = signpostSection,
    startMenu = startMenuSection,
    trainerCard = trainerSection,
    yesNoPrompt = yesNoSection,
    namingScreen = namingSection,
    options = optionsSection,
  }
  local valid, manifestErr = FieldUiAssetCache.validateManifest(manifest)
  if not valid then
    error(manifestErr, 0)
  end
  local dependencyHash = Hashing.hashLua(dependencies)
  local marker = FieldUiAssetCache.marker(romSha1, dependencyHash)
  local provenance = { schema = "g4-field-ui-provenance-v1", dependencies = dependencies }
  local references = {}
  for _, entry in pairs(assets) do
    references[#references + 1] = entry.image
  end
  table.sort(references)
  return {
    records = {
      { role = "manifest", kind = "lua", value = literal(manifest) },
      { role = "marker", kind = "bytes", value = marker },
      { role = "provenance", kind = "lua", value = literal(provenance) },
    },
    references = references,
  }
end

local function families(version, ctx)
  local glyphs = ctx.glyphs
  local controlNames = ctx.controlNames
  local dialogueFrameRows = ctx.dialogueFrameRows
  local dialogueCursorRows = ctx.dialogueCursorRows
  -- Field-UI naming recipe: Lua-owned composition over generic
  -- operations. One screen leaf renders the base layer; one compose
  -- leaf per keyboard page replays the retail window fill (frame slot
  -- over the window, companion slot on odd-parity cells) over the
  -- rendered page screen; control sprites render their first frame;
  -- pressed/cursor/subject animations publish tight-row atlases from
  -- the generic animation atlas output (cursors also publish the
  -- entry-29 pulse mask); the pokemon subject projects cell geometry
  -- from the animation metadata leaf. Source-facts and the remaining
  -- field-ui sections are declared with their own batches below; the
  -- emit.bundle root and finalize builder follow in the same recipe.
  local fieldUiRecipe = {}
  local function addFieldUi(family)
    fieldUiRecipe[#fieldUiRecipe + 1] = family
  end
  local namingPath = HgssArchives.resolve(FieldUiAssets.namingScreen.alias, version.id).path
  local function namingMember(memberId)
    return { kind = "narc_member", path = namingPath, memberId = memberId, lz10 = "auto" }
  end
  local namingCfg = FieldUiAssets.namingScreen
  addFieldUi({
    name = "field-ui-naming-base",
    operation = "nitro.g2d.screen",
    sources = {
      character = namingMember(namingCfg.charMember),
      palette = namingMember(namingCfg.paletteMember),
      screen = namingMember(namingCfg.baseScreenMember),
    },
    parameters = { transparentZero = false, backdrop = false },
    outputs = {
      image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/naming-screen-base.g4im" },
    },
    size = "normal",
  })
  local namingWindow = namingCfg.keyboardWindow
  for _, page in ipairs({ "lower", "upper", "symbols" }) do
    local role = namingWindow.pages[page]
    local layers = {
      {
        kind = "screen",
        character = namingMember(namingCfg.charMember),
        palette = namingMember(namingCfg.paletteMember),
        screen = namingMember(namingCfg.pageScreenMembers[page]),
        transparentZero = true,
        backdrop = false,
        composition = "replace",
      },
      {
        kind = "solid",
        palette = namingMember(namingCfg.paletteMember),
        width = namingWindow.width,
        height = namingWindow.height,
        bank = 1,
        index = role.base,
        offset = { x = namingWindow.x, y = namingWindow.y },
        composition = "replace",
      },
    }
    for row = 0, namingWindow.rows - 1 do
      for column = 0, namingWindow.columns - 1 do
        if (row + column) % 2 == 1 then
          layers[#layers + 1] = {
            kind = "solid",
            palette = namingMember(namingCfg.paletteMember),
            width = namingWindow.cellWidth,
            height = namingWindow.rowHeight,
            bank = 1,
            index = role.alternate,
            offset = {
              x = namingWindow.x + column * namingWindow.cellWidth,
              y = namingWindow.y + row * namingWindow.rowHeight,
            },
            composition = "replace",
          }
        end
      end
    end
    addFieldUi({
      name = "field-ui-naming-page-" .. page,
      operation = "raster.compose",
      sources = {},
      parameters = { width = 256, height = 112, layers = layers },
      outputs = {
        image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/naming-screen-page-" .. page .. ".g4im" },
      },
      size = "normal",
    })
  end
  local function namingAnimationFamily(name, animationKey, imageName, withMask)
    local outputs = { atlas = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/" .. imageName .. ".g4im" } }
    local parameters = { sequenceId = namingCfg.objAnims[animationKey] }
    if withMask then
      outputs.maskAtlas = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/" .. imageName .. "-mask.g4im" }
      parameters.maskEntry = 29
    end
    addFieldUi({
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = namingMember(namingCfg.objCharMember),
        palette = namingMember(namingCfg.objPaletteMember),
        cells = namingMember(namingCfg.objCellMember),
        animation = namingMember(namingCfg.objAnimMember),
      },
      parameters = parameters,
      outputs = outputs,
      size = "normal",
    })
  end
  local function namingControlFamily(name, animationKey, imageName)
    addFieldUi({
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = namingMember(namingCfg.objCharMember),
        palette = namingMember(namingCfg.objPaletteMember),
        cells = namingMember(namingCfg.objCellMember),
        animation = namingMember(namingCfg.objAnimMember),
      },
      parameters = { sequenceId = namingCfg.objAnims[animationKey], frameIds = { 0 } },
      outputs = {
        frames = { kind = "file", file = FieldUiAssetCache.assetDir() .. "/" .. imageName .. ".g4im" },
      },
      size = "normal",
    })
  end
  namingControlFamily("field-ui-naming-control-upper", "upper", "naming-screen-control-upper")
  namingControlFamily("field-ui-naming-control-lower", "lower", "naming-screen-control-lower")
  namingControlFamily("field-ui-naming-control-symbols", "symbols", "naming-screen-control-symbols")
  namingControlFamily("field-ui-naming-control-back", "back", "naming-screen-control-back")
  namingControlFamily("field-ui-naming-control-ok", "ok", "naming-screen-control-ok")
  namingControlFamily("field-ui-naming-control-backing", "backing", "naming-screen-control-backing")
  namingControlFamily("field-ui-naming-control-upper-selected", "upperSelected", "naming-screen-control-upper-selected")
  namingControlFamily("field-ui-naming-control-lower-selected", "lowerSelected", "naming-screen-control-lower-selected")
  namingControlFamily(
    "field-ui-naming-control-symbols-selected",
    "symbolsSelected",
    "naming-screen-control-symbols-selected"
  )
  namingControlFamily("field-ui-naming-slot-normal", "slotNormal", "naming-screen-slot-normal")
  namingAnimationFamily(
    "field-ui-naming-control-back-pressed",
    "backPressed",
    "naming-screen-control-back-pressed",
    false
  )
  namingAnimationFamily("field-ui-naming-control-ok-pressed", "okPressed", "naming-screen-control-ok-pressed", false)
  namingAnimationFamily("field-ui-naming-cursor-keyboard", "cursorKeyboard", "naming-screen-cursor-keyboard", true)
  namingAnimationFamily("field-ui-naming-cursor-home-upper", "cursorHomePage", "naming-screen-cursor-home-upper", true)
  namingAnimationFamily("field-ui-naming-cursor-home-lower", "cursorHomePage", "naming-screen-cursor-home-lower", true)
  namingAnimationFamily(
    "field-ui-naming-cursor-home-symbols",
    "cursorHomePage",
    "naming-screen-cursor-home-symbols",
    true
  )
  namingAnimationFamily("field-ui-naming-cursor-home-back", "cursorHomeConfirm", "naming-screen-cursor-home-back", true)
  namingAnimationFamily("field-ui-naming-cursor-home-ok", "cursorHomeConfirm", "naming-screen-cursor-home-ok", true)
  namingAnimationFamily("field-ui-naming-slot-selected", "slotSelected", "naming-screen-slot-selected", false)
  namingAnimationFamily("field-ui-naming-subject-male", "subjectMale", "naming-screen-subject-male", false)
  namingAnimationFamily("field-ui-naming-subject-female", "subjectFemale", "naming-screen-subject-female", false)
  namingAnimationFamily("field-ui-naming-subject-rival", "rivalSubject", "naming-screen-subject-rival", false)
  namingAnimationFamily(
    "field-ui-naming-pokemon-gender-male",
    "pokemonGenderMale",
    "naming-screen-pokemon-gender-male",
    false
  )
  namingAnimationFamily(
    "field-ui-naming-pokemon-gender-female",
    "pokemonGenderFemale",
    "naming-screen-pokemon-gender-female",
    false
  )
  addFieldUi({
    name = "field-ui-naming-pokemon-subject",
    operation = "nitro.g2d.animation_metadata",
    sources = {
      cells = namingMember(namingCfg.objCellMember),
      animation = namingMember(namingCfg.objAnimMember),
    },
    parameters = { sequenceIds = { namingCfg.objAnims.pokemonSubject } },
    outputs = {},
    size = "normal",
  })

  -- Input-glyph atlas: two native face badges from tile grids, the
  -- fallback X/Y and PlayStation symbols stamped onto the blank A
  -- bezel (charcoal interior fill, stepped bevel slots), and the bound
  -- keyboard keys rendered from the offline mask cells (white ink with
  -- the text-style shadow; TAB trimmed to its art bounds plus one
  -- transparent margin). The public leaf composes the two packing rows
  -- (faces, then keys, one transparent pixel between neighbors) at the
  -- geometry the mask source determines.
  local InputGlyphMaskSource = require("romdump.src.build.recipes.support.InputGlyphMaskSource")
  local glyphCfg = FieldUiAssets.inputGlyphs
  local glyphPath = HgssArchives.resolve(glyphCfg.archiveAlias, version.id).path
  local function glyphMember(memberId)
    return { kind = "narc_member", path = glyphPath, memberId = memberId, lz10 = "auto" }
  end
  local function glyphFaceLayer(firstTile)
    return {
      kind = "tiles",
      character = glyphMember(glyphCfg.charMember),
      palette = glyphMember(glyphCfg.paletteMember),
      firstTile = firstTile,
      columns = 2,
      rows = 2,
      paletteBank = glyphCfg.paletteBank,
    }
  end
  local glyphFaceImages = {}
  for _, face in ipairs({ { key = "a", tile = glyphCfg.tileA }, { key = "b", tile = glyphCfg.tileB } }) do
    local imagePath = FieldUiAssetCache.assetDir() .. "/input-glyph-face-" .. face.key .. ".g4im"
    glyphFaceImages[face.key] = imagePath
    addFieldUi({
      name = "field-ui-input-glyph-face-" .. face.key,
      operation = "raster.compose",
      sources = {},
      parameters = {
        width = 16,
        height = 16,
        layers = {
          (function()
            local layer = glyphFaceLayer(face.tile)
            layer.composition = "replace"
            return layer
          end)(),
        },
      },
      outputs = { image = { kind = "file", path = imagePath } },
      size = "normal",
    })
  end
  local function glyphBankSlot(index)
    return { palette = glyphMember(glyphCfg.paletteMember), bank = glyphCfg.paletteBank, index = index }
  end
  local function glyphInteriorRows(cellKey)
    local cell = assert(InputGlyphMaskSource.cells[cellKey], "the mask source contains the badge cell")
    local rows = {}
    for row = 4, 11 do
      rows[#rows + 1] = cell[row + 1]:sub(5, 12)
    end
    return rows
  end
  local glyphSymbolRows = {
    x = glyphInteriorRows(glyphCfg.xCell.x .. ":" .. glyphCfg.xCell.y),
    y = glyphInteriorRows(glyphCfg.yCell.x .. ":" .. glyphCfg.yCell.y),
    psCircle = glyphCfg.psMasks.psCircle,
    psSquare = glyphCfg.psMasks.psSquare,
    psTriangle = glyphCfg.psMasks.psTriangle,
  }
  glyphSymbolRows.psCross = glyphSymbolRows.x
  local glyphSymbolImages = {}
  for _, symbol in ipairs({ "x", "y", "psCross", "psCircle", "psSquare", "psTriangle" }) do
    local imagePath = FieldUiAssetCache.assetDir() .. "/input-glyph-symbol-" .. symbol .. ".g4im"
    glyphSymbolImages[symbol] = imagePath
    local layer = glyphFaceLayer(glyphCfg.tileA)
    layer.composition = "replace"
    layer.stamp = {
      rows = glyphSymbolRows[symbol],
      interior = { x = 4, y = 4, width = 8, height = 8 },
      fill = glyphBankSlot(1),
      bevels = { glyphBankSlot(15), glyphBankSlot(14), glyphBankSlot(13) },
    }
    addFieldUi({
      name = "field-ui-input-glyph-symbol-" .. symbol,
      operation = "raster.compose",
      sources = {},
      parameters = { width = 16, height = 16, layers = { layer } },
      outputs = { image = { kind = "file", path = imagePath } },
      size = "normal",
    })
  end
  local function glyphKeyRows(key)
    local crop = assert(glyphCfg.keyCrops[key], "the field-UI config selects every keyboard crop")
    local rows = {}
    for row = 0, crop.rows * 16 - 1 do
      local line = {}
      for column = 0, crop.columns * 16 - 1 do
        local cellKey = (crop.x + math.floor(column / 16)) .. ":" .. (crop.y + math.floor(row / 16))
        local cell = assert(InputGlyphMaskSource.cells[cellKey], "the mask source contains the key cell")
        line[#line + 1] = cell[math.floor(row % 16) + 1]:sub(math.floor(column % 16) + 1, math.floor(column % 16) + 1)
      end
      rows[#rows + 1] = table.concat(line)
    end
    return rows, crop
  end
  local function glyphKeyTrimmedSize(rows)
    local height = #rows
    local width = #rows[1]
    local left, top, right, bottom = width, height, -1, -1
    local function mark(column, row)
      if column < left then
        left = column
      end
      if column > right then
        right = column
      end
      if row < top then
        top = row
      end
      if row > bottom then
        bottom = row
      end
    end
    for row = 0, height - 1 do
      for column = 0, width - 1 do
        if rows[row + 1]:sub(column + 1, column + 1) == "#" then
          mark(column, row)
          if column + 1 < width and row + 1 < height and rows[row + 2]:sub(column + 2, column + 2) ~= "#" then
            mark(column + 1, row + 1)
          end
        end
      end
    end
    assert(right >= left, "a trimmed keyboard key carries art")
    left = math.max(0, left - 1)
    top = math.max(0, top - 1)
    right = math.min(width - 1, right + 1)
    bottom = math.min(height - 1, bottom + 1)
    return right - left + 1, bottom - top + 1
  end
  local glyphKeyImages = {}
  local glyphKeySizes = {}
  for _, key in ipairs({ "keyTab", "keyEscape", "keyReturn", "keyY", "keyU" }) do
    local rows, crop = glyphKeyRows(key)
    local trim = key == "keyTab"
    local canvasWidth, canvasHeight = crop.columns * 16, crop.rows * 16
    if trim then
      canvasWidth, canvasHeight = glyphKeyTrimmedSize(rows)
    end
    glyphKeySizes[key] = { width = canvasWidth, height = canvasHeight }
    local imagePath = FieldUiAssetCache.assetDir() .. "/input-glyph-key-" .. key .. ".g4im"
    glyphKeyImages[key] = imagePath
    addFieldUi({
      name = "field-ui-input-glyph-key-" .. key,
      operation = "raster.compose",
      sources = {},
      parameters = {
        width = canvasWidth,
        height = canvasHeight,
        layers = {
          {
            kind = "ink",
            rows = rows,
            ink = { r = 251, g = 251, b = 251 },
            shadow = { r = 105, g = 105, b = 105 },
            trim = trim,
            composition = "replace",
          },
        },
      },
      outputs = { image = { kind = "file", path = imagePath } },
      size = "normal",
    })
  end
  local glyphAtlasLayers = {}
  local glyphCursorX = 0
  local glyphPlacements = {}
  for _, key in ipairs({ "a", "b", "x", "y", "psCross", "psCircle", "psSquare", "psTriangle" }) do
    glyphPlacements[key] = { x = glyphCursorX, y = 0, width = 16, height = 16 }
    glyphCursorX = glyphCursorX + 16 + 1
  end
  local faceRowEnd = glyphCursorX - 1
  local keyCursorX = 0
  local keyRowHeight = 0
  for _, key in ipairs({ "keyTab", "keyEscape", "keyReturn", "keyY", "keyU" }) do
    local size = glyphKeySizes[key]
    glyphPlacements[key] = { x = keyCursorX, y = 17, width = size.width, height = size.height }
    keyCursorX = keyCursorX + size.width + 1
    if size.height > keyRowHeight then
      keyRowHeight = size.height
    end
  end
  local glyphFamilies = {
    a = "field-ui-input-glyph-face-a",
    b = "field-ui-input-glyph-face-b",
    x = "field-ui-input-glyph-symbol-x",
    y = "field-ui-input-glyph-symbol-y",
    psCross = "field-ui-input-glyph-symbol-psCross",
    psCircle = "field-ui-input-glyph-symbol-psCircle",
    psSquare = "field-ui-input-glyph-symbol-psSquare",
    psTriangle = "field-ui-input-glyph-symbol-psTriangle",
    keyTab = "field-ui-input-glyph-key-keyTab",
    keyEscape = "field-ui-input-glyph-key-keyEscape",
    keyReturn = "field-ui-input-glyph-key-keyReturn",
    keyY = "field-ui-input-glyph-key-keyY",
    keyU = "field-ui-input-glyph-key-keyU",
  }
  local glyphPaths = {
    a = glyphFaceImages.a,
    b = glyphFaceImages.b,
    x = glyphSymbolImages.x,
    y = glyphSymbolImages.y,
    psCross = glyphSymbolImages.psCross,
    psCircle = glyphSymbolImages.psCircle,
    psSquare = glyphSymbolImages.psSquare,
    psTriangle = glyphSymbolImages.psTriangle,
    keyTab = glyphKeyImages.keyTab,
    keyEscape = glyphKeyImages.keyEscape,
    keyReturn = glyphKeyImages.keyReturn,
    keyY = glyphKeyImages.keyY,
    keyU = glyphKeyImages.keyU,
  }
  for _, key in ipairs({
    "a",
    "b",
    "x",
    "y",
    "psCross",
    "psCircle",
    "psSquare",
    "psTriangle",
    "keyTab",
    "keyEscape",
    "keyReturn",
    "keyY",
    "keyU",
  }) do
    local place = glyphPlacements[key]
    glyphAtlasLayers[#glyphAtlasLayers + 1] = {
      kind = "asset",
      asset = { job = { family = glyphFamilies[key], selector = "" }, path = glyphPaths[key] },
      offset = { x = place.x, y = place.y },
      composition = "replace",
    }
  end
  addFieldUi({
    name = "field-ui-input-glyphs",
    operation = "raster.compose",
    sources = {},
    parameters = {
      width = math.max(faceRowEnd, keyCursorX - 1),
      height = 17 + keyRowHeight,
      layers = glyphAtlasLayers,
    },
    outputs = {
      image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/input-glyphs.g4im" },
    },
    size = "normal",
  })

  -- Start-menu icons: one animation leaf per packed frame (row
  -- normal/selected/female variants, Running Shoes button and
  -- indicator states, registered-item tab glyphs), one compose leaf
  -- for the two-bank palette strip, and one metadata leaf carrying
  -- the focus-shake and confirm-hop cell tracks. The public leaf
  -- packs every frame into the tight atlas row in oracle order.
  local startMenuCfg = FieldUiAssets.startMenu
  local startMenuPath = HgssArchives.resolve(startMenuCfg.alias, version.id).path
  local function startMenuMember(memberId)
    return { kind = "narc_member", path = startMenuPath, memberId = memberId, lz10 = "auto" }
  end
  local function startMenuFrameLeaf(
    name,
    charMember,
    paletteMember,
    cellMember,
    animMember,
    sequenceId,
    paletteOverride,
    imageName
  )
    local parameters = { sequenceId = sequenceId, frameIds = { 0 } }
    if paletteOverride ~= nil then
      parameters.paletteOverride = paletteOverride
    end
    addFieldUi({
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = startMenuMember(charMember),
        palette = startMenuMember(paletteMember),
        cells = startMenuMember(cellMember),
        animation = startMenuMember(animMember),
      },
      parameters = parameters,
      outputs = {
        frames = { kind = "file", file = FieldUiAssetCache.assetDir() .. "/" .. imageName .. ".g4im" },
      },
      size = "normal",
    })
    return FieldUiAssetCache.assetDir() .. "/" .. imageName .. ".g4im"
  end
  local iconPackImages = {}
  local function iconPackImage(family, imagePath)
    iconPackImages[#iconPackImages + 1] = {
      kind = "asset",
      asset = { job = { family = family, selector = "" }, path = imagePath },
    }
  end
  local spriteRowIndex = 0
  for _, row in ipairs(startMenuCfg.iconRows) do
    if row.art == "sprite" then
      spriteRowIndex = spriteRowIndex + 1
      local variants = {
        { suffix = "normal", char = row.char },
        { suffix = "selected", char = row.char, paletteOverride = startMenuCfg.iconSelectedPalette },
      }
      if row.femaleChar then
        variants[#variants + 1] = { suffix = "female-normal", char = row.femaleChar }
        variants[#variants + 1] = {
          suffix = "female-selected",
          char = row.femaleChar,
          paletteOverride = startMenuCfg.iconSelectedPalette,
        }
      end
      for _, variant in ipairs(variants) do
        local family = "field-ui-start-menu-icon-" .. spriteRowIndex .. "-" .. variant.suffix
        local imagePath = startMenuFrameLeaf(
          family,
          variant.char,
          startMenuCfg.iconPaletteMember,
          startMenuCfg.iconCellMember,
          startMenuCfg.iconAnimMember,
          startMenuCfg.iconAnim,
          variant.paletteOverride,
          "start-menu-icon-" .. spriteRowIndex .. "-" .. variant.suffix
        )
        iconPackImage(family, imagePath)
      end
    end
  end
  local shoesCfg = startMenuCfg.runningShoes
  for _, shoeState in ipairs({
    { suffix = "button-off", sequenceId = shoesCfg.button.offAnim },
    { suffix = "button-on", sequenceId = shoesCfg.button.onAnim },
    { suffix = "indicator-off", sequenceId = shoesCfg.indicator.offAnim },
    { suffix = "indicator-on", sequenceId = shoesCfg.indicator.onAnim },
  }) do
    local family = "field-ui-start-menu-shoes-" .. shoeState.suffix
    local imagePath = startMenuFrameLeaf(
      family,
      shoesCfg.charMember,
      shoesCfg.paletteMember,
      shoesCfg.cellMember,
      shoesCfg.animMember,
      shoeState.sequenceId,
      nil,
      "start-menu-shoes-" .. shoeState.suffix
    )
    iconPackImage(family, imagePath)
  end
  for tabIndex, item in ipairs(startMenuCfg.registeredItems) do
    local family = "field-ui-start-menu-icon-tab-" .. tabIndex
    local imagePath = startMenuFrameLeaf(
      family,
      shoesCfg.charMember,
      shoesCfg.paletteMember,
      shoesCfg.cellMember,
      shoesCfg.animMember,
      item.button.anim,
      nil,
      "start-menu-icon-tab-" .. tabIndex
    )
    iconPackImage(family, imagePath)
  end
  local iconPaletteLayers = {}
  for bank = 0, 1 do
    for slot = 0, 15 do
      iconPaletteLayers[#iconPaletteLayers + 1] = {
        kind = "solid",
        palette = startMenuMember(startMenuCfg.iconPaletteMember),
        width = 1,
        height = 1,
        bank = bank,
        index = slot,
        offset = { x = slot, y = bank },
        composition = "replace",
      }
    end
  end
  addFieldUi({
    name = "field-ui-start-menu-icon-palette",
    operation = "raster.compose",
    sources = {},
    parameters = { width = 16, height = 2, layers = iconPaletteLayers },
    outputs = {
      image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/start-menu-icon-palette.g4im" },
    },
    size = "normal",
  })
  addFieldUi({
    name = "field-ui-start-menu-icon-shake-metadata",
    operation = "nitro.g2d.animation_metadata",
    sources = {
      cells = startMenuMember(startMenuCfg.iconCellMember),
      animation = startMenuMember(startMenuCfg.iconAnimMember),
    },
    parameters = {
      sequenceIds = {
        startMenuCfg.iconAnim,
        startMenuCfg.focusShakeSeqs.horizontal,
        startMenuCfg.focusShakeSeqs.vertical,
        startMenuCfg.confirmHopSeq,
      },
    },
    outputs = {},
    size = "normal",
  })
  addFieldUi({
    name = "field-ui-start-menu-icons",
    operation = "raster.pack",
    sources = {},
    parameters = { width = 0, images = iconPackImages },
    outputs = {
      image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/start-menu-icons.g4im" },
    },
    size = "normal",
  })
  addFieldUi({
    name = "field-ui-start-menu-ringing",
    operation = "nitro.g2d.animation",
    sources = {
      character = startMenuMember(startMenuCfg.iconRows[startMenuCfg.actionIcons["vanilla.pokegear"] + 1].char),
      palette = startMenuMember(startMenuCfg.iconPaletteMember),
      cells = startMenuMember(startMenuCfg.iconCellMember),
      animation = startMenuMember(startMenuCfg.iconAnimMember),
    },
    parameters = { sequenceId = startMenuCfg.iconRingingAnim },
    outputs = {
      atlas = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/start-menu-ringing.g4im" },
    },
    size = "normal",
  })

  -- Caller bubble: the four frame slices render through the tiles op
  -- at the frame palette bank, keyed on the frame background slot in
  -- the composed atlas; text and label color roles project from one
  -- palette leaf over the shared window bank.
  local bubbleCfg = startMenuCfg.phoneNotification
  local function bubbleSliceLeaf(name, tiles, columns, rows, imageName)
    local entries = {}
    for index, tile in ipairs(tiles) do
      entries[#entries + 1] = {
        sourceIndex = tile,
        destX = (index - 1) % columns,
        destY = math.floor((index - 1) / columns),
        bank = bubbleCfg.framePaletteBank,
      }
    end
    addFieldUi({
      name = name,
      operation = "nitro.g2d.tiles",
      sources = {
        character = startMenuMember(startMenuCfg.subBackgroundCharMember),
        palette = startMenuMember(startMenuCfg.subBackgroundPaletteMember),
      },
      parameters = { widthTiles = columns, heightTiles = rows, entries = entries },
      outputs = { image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/" .. imageName .. ".g4im" } },
      size = "normal",
    })
    return FieldUiAssetCache.assetDir() .. "/" .. imageName .. ".g4im"
  end
  local bubbleLeft = bubbleSliceLeaf(
    "field-ui-start-menu-caller-bubble-left",
    bubbleCfg.frameLeftTiles,
    3,
    4,
    "start-menu-caller-bubble-left"
  )
  local bubbleRight = bubbleSliceLeaf(
    "field-ui-start-menu-caller-bubble-right",
    bubbleCfg.frameRightTiles,
    1,
    4,
    "start-menu-caller-bubble-right"
  )
  local bubbleTop = bubbleSliceLeaf(
    "field-ui-start-menu-caller-bubble-top",
    { bubbleCfg.frameTopTile },
    1,
    1,
    "start-menu-caller-bubble-top"
  )
  local bubbleBottom = bubbleSliceLeaf(
    "field-ui-start-menu-caller-bubble-bottom",
    { bubbleCfg.frameBottomTile },
    1,
    1,
    "start-menu-caller-bubble-bottom"
  )
  local bubbleKey = {
    palette = startMenuMember(startMenuCfg.subBackgroundPaletteMember),
    bank = bubbleCfg.framePaletteBank,
    index = bubbleCfg.frameBackgroundSlot,
  }
  local function bubblePlace(family, imagePath, x, y)
    return {
      kind = "asset",
      asset = { job = { family = family, selector = "" }, path = imagePath },
      key = bubbleKey,
      offset = { x = x, y = y },
      composition = "replace",
    }
  end
  addFieldUi({
    name = "field-ui-start-menu-caller-bubble",
    operation = "raster.compose",
    sources = {},
    parameters = {
      width = 40,
      height = 32,
      layers = {
        bubblePlace("field-ui-start-menu-caller-bubble-left", bubbleLeft, 0, 0),
        bubblePlace("field-ui-start-menu-caller-bubble-right", bubbleRight, 24, 0),
        bubblePlace("field-ui-start-menu-caller-bubble-top", bubbleTop, 32, 0),
        bubblePlace("field-ui-start-menu-caller-bubble-bottom", bubbleBottom, 32, 8),
      },
    },
    outputs = {
      image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/start-menu-caller-bubble.g4im" },
    },
    size = "normal",
  })
  addFieldUi({
    name = "field-ui-start-menu-caller-bubble-palette",
    operation = "nitro.g2d.palette",
    sources = { palette = startMenuMember(startMenuCfg.subBackgroundPaletteMember) },
    parameters = { banks = { bubbleCfg.textPaletteBank } },
    outputs = {},
    size = "normal",
  })

  -- Signpost atlases: one tiles layer per source type (frame strip) and
  -- per wayfinding member, each through its source-type palette bank,
  -- stacked over the fixed member geometry.
  local signpostPath = HgssArchives.resolve(FieldUiAssets.signposts.alias, version.id).path
  local function signpostMember(memberId)
    return { kind = "narc_member", path = signpostPath, memberId = memberId, lz10 = "auto" }
  end
  local signpostLayers = {}
  for rowIndex, sourceType in ipairs(FieldUiAssets.signposts.sourceTypes) do
    signpostLayers[#signpostLayers + 1] = {
      kind = "tiles",
      character = signpostMember(FieldUiAssets.signposts.frameMember),
      palette = signpostMember(FieldUiAssets.signposts.paletteMember),
      firstTile = 0,
      columns = FieldUiAssetCache.GEOMETRY.FRAME_TILES,
      rows = 1,
      paletteBank = sourceType,
      offset = { x = 0, y = (rowIndex - 1) * 8 },
      composition = "replace",
    }
  end
  addFieldUi({
    name = "field-ui-signpost-tiles",
    operation = "raster.compose",
    sources = {},
    parameters = {
      width = FieldUiAssetCache.GEOMETRY.FRAME_TILES * 8,
      height = #FieldUiAssets.signposts.sourceTypes * 8,
      layers = signpostLayers,
    },
    outputs = {
      image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/signpost-tiles.g4im" },
    },
    size = "normal",
  })
  local wayfindingLayers = {}
  local wayfindingRowIndex = 0
  for _, sourceType in ipairs(FieldUiAssets.signposts.sourceTypes) do
    local spec = FieldUiAssets.signposts.wayfinding[sourceType]
    if spec then
      for _, map in ipairs(spec.maps) do
        wayfindingRowIndex = wayfindingRowIndex + 1
        wayfindingLayers[#wayfindingLayers + 1] = {
          kind = "tiles",
          character = signpostMember(spec.memberBase + map),
          palette = signpostMember(FieldUiAssets.signposts.paletteMember),
          firstTile = 0,
          columns = FieldUiAssetCache.GEOMETRY.WAYFINDING_COLUMNS,
          rows = FieldUiAssetCache.GEOMETRY.WAYFINDING_ROWS,
          paletteBank = sourceType,
          offset = { x = 0, y = (wayfindingRowIndex - 1) * FieldUiAssetCache.GEOMETRY.WAYFINDING_HEIGHT },
          composition = "replace",
        }
      end
    end
  end
  addFieldUi({
    name = "field-ui-signpost-wayfinding",
    operation = "raster.compose",
    sources = {},
    parameters = {
      width = FieldUiAssetCache.GEOMETRY.WAYFINDING_WIDTH,
      height = wayfindingRowIndex * FieldUiAssetCache.GEOMETRY.WAYFINDING_HEIGHT,
      layers = wayfindingLayers,
    },
    outputs = {
      image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/wayfinding-tiles.g4im" },
    },
    size = "normal",
  })

  -- Dialogue frame atlas: one tiles layer per frame member stack entry
  -- at bank zero; the continue cursor composes each frame's backing
  -- strip under the three cursor phases at their payload offsets.
  local dialoguePath = HgssArchives.resolve(FieldUiAssets.dialogueFrames.alias, version.id).path
  local function dialogueMember(memberId)
    return { kind = "narc_member", path = dialoguePath, memberId = memberId, lz10 = "auto" }
  end
  local dialogueLayers = {}
  for rowIndex, row in ipairs(dialogueFrameRows) do
    dialogueLayers[#dialogueLayers + 1] = {
      kind = "tiles",
      character = dialogueMember(row.characterMember),
      palette = dialogueMember(row.paletteMember),
      firstTile = 0,
      columns = row.columns,
      rows = 1,
      paletteBank = 0,
      offset = { x = 0, y = (rowIndex - 1) * 8 },
      composition = "replace",
    }
  end
  addFieldUi({
    name = "field-ui-dialogue-frame-tiles",
    operation = "raster.compose",
    sources = {},
    parameters = {
      width = FieldUiAssetCache.GEOMETRY.FRAME_TILES * 8,
      height = #dialogueFrameRows * 8,
      layers = dialogueLayers,
    },
    outputs = {
      image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/dialogue-frame-tiles.g4im" },
    },
    size = "normal",
  })
  local dialogueCursorLayers = {}
  for rowIndex, row in ipairs(dialogueCursorRows) do
    local frameY = (rowIndex - 1) * 16
    for phase = 0, 2 do
      for copy = 0, 1 do
        dialogueCursorLayers[#dialogueCursorLayers + 1] = {
          kind = "tiles",
          character = dialogueMember(row.characterMember),
          palette = dialogueMember(row.paletteMember),
          firstTile = 10,
          columns = 2,
          rows = 1,
          paletteBank = 0,
          offset = { x = phase * 16, y = frameY + copy * 8 },
          composition = "replace",
        }
      end
      dialogueCursorLayers[#dialogueCursorLayers + 1] = {
        kind = "tiles",
        character = dialogueMember(FieldUiAssets.dialogueFrames.continueCursorMember),
        palette = dialogueMember(row.paletteMember),
        firstTile = phase * 4,
        columns = 2,
        rows = 2,
        paletteBank = 0,
        crop = { x = 3, y = 0, width = 13, height = 16 },
        offset = { x = phase * 16, y = frameY },
        composition = "alpha-over",
      }
    end
  end
  addFieldUi({
    name = "field-ui-dialogue-continue-cursor",
    operation = "raster.compose",
    sources = {},
    parameters = {
      width = 48,
      height = #dialogueCursorRows * 16,
      layers = dialogueCursorLayers,
    },
    outputs = {
      image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/dialogue-continue-cursor.g4im" },
    },
    size = "normal",
  })

  -- Options section: the selection overlay crops its strip from the
  -- rendered overlay screen; header/footer bands and the preview are
  -- tile-aligned regions of their bases; row plates scrub each audited
  -- tile row's control span behind its filler entry, stack the rows,
  -- and level the interior to the mid-band filler color.
  local optionsPath = HgssArchives.resolve(OptionsSources.archive.symbol, version.id).path
  local function optionsMember(memberId)
    return { kind = "narc_member", path = optionsPath, memberId = memberId, lz10 = "auto" }
  end
  local function optionsScreenLeaf(name, charMember, paletteMember, screenMember, parameters, imageName)
    addFieldUi({
      name = name,
      operation = "nitro.g2d.screen",
      sources = {
        character = optionsMember(charMember),
        palette = optionsMember(paletteMember),
        screen = optionsMember(screenMember),
      },
      parameters = parameters,
      outputs = { image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/" .. imageName .. ".g4im" } },
      size = "normal",
    })
  end
  addFieldUi({
    name = "field-ui-options-selection-overlay",
    operation = "raster.compose",
    sources = {},
    parameters = {
      width = 256,
      height = 30,
      layers = {
        {
          kind = "screen",
          character = optionsMember(OptionsSources.members.faceChar),
          palette = optionsMember(OptionsSources.members.facePalette),
          screen = optionsMember(OptionsSources.selectionOverlayScreen),
          transparentZero = true,
          backdrop = false,
          crop = { x = 0, y = 13, width = 256, height = 30 },
          composition = "replace",
        },
      },
    },
    outputs = {
      image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/options-selection-overlay.g4im" },
    },
    size = "normal",
  })
  optionsScreenLeaf(
    "field-ui-options-header-background",
    OptionsSources.members.faceChar,
    OptionsSources.members.facePalette,
    OptionsSources.members.faceScreen,
    {
      transparentZero = true,
      backdrop = true,
      region = { x = 0, y = 0, widthTiles = 32, heightTiles = 3 },
    },
    "options-header-background"
  )
  optionsScreenLeaf(
    "field-ui-options-footer-background",
    OptionsSources.members.faceChar,
    OptionsSources.members.facePalette,
    OptionsSources.members.faceScreen,
    {
      transparentZero = true,
      backdrop = true,
      region = { x = 0, y = 21, widthTiles = 32, heightTiles = 3 },
    },
    "options-footer-background"
  )
  optionsScreenLeaf(
    "field-ui-options-preview-background",
    OptionsSources.members.previewChar,
    OptionsSources.members.previewPalette,
    OptionsSources.members.previewScreen,
    {
      transparentZero = true,
      backdrop = true,
      region = { x = 0, y = 0, widthTiles = 32, heightTiles = 24 },
    },
    "options-preview-background"
  )
  local function optionsRowLeaf(name, tileRow, imageName)
    local edits = {}
    for column = OptionsSources.rowPlates.faceFirstColumn, OptionsSources.rowPlates.faceLastColumn do
      edits[#edits + 1] = {
        index = tileRow * 32 + column,
        sourceIndex = tileRow * 32 + OptionsSources.rowPlates.fillerColumn,
      }
    end
    addFieldUi({
      name = name,
      operation = "raster.compose",
      sources = {},
      parameters = {
        width = 256,
        height = 8,
        layers = {
          {
            kind = "screen",
            character = optionsMember(OptionsSources.members.faceChar),
            palette = optionsMember(OptionsSources.members.facePalette),
            screen = optionsMember(OptionsSources.members.faceScreen),
            transparentZero = true,
            backdrop = true,
            edits = edits,
            crop = { x = 0, y = tileRow * 8, width = 256, height = 8 },
            composition = "replace",
          },
        },
      },
      outputs = { image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/" .. imageName .. ".g4im" } },
      size = "normal",
    })
    return FieldUiAssetCache.assetDir() .. "/" .. imageName .. ".g4im"
  end
  local function optionsRowPlate(name, tileRows, imageName)
    local stackLayers = {}
    for rowIndex, tileRow in ipairs(tileRows) do
      local rowFamily = name .. "-row-" .. rowIndex
      local rowImage = optionsRowLeaf(rowFamily, tileRow, imageName .. "-row-" .. rowIndex)
      stackLayers[#stackLayers + 1] = {
        kind = "asset",
        asset = { job = { family = rowFamily, selector = "" }, path = rowImage },
        offset = { x = 0, y = (rowIndex - 1) * 8 },
        composition = "replace",
      }
    end
    local height = #tileRows * 8
    local stackFamily = name .. "-stack"
    addFieldUi({
      name = stackFamily,
      operation = "raster.compose",
      sources = {},
      parameters = { width = 256, height = height, layers = stackLayers },
      outputs = {
        image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/" .. imageName .. "-stack.g4im" },
      },
      size = "normal",
    })
    addFieldUi({
      name = name,
      operation = "raster.compose",
      sources = {},
      parameters = {
        width = 256,
        height = height,
        layers = {
          {
            kind = "asset",
            asset = {
              job = { family = stackFamily, selector = "" },
              path = FieldUiAssetCache.assetDir() .. "/" .. imageName .. "-stack.g4im",
            },
            flatten = {
              insetLeft = 4,
              insetTop = 1,
              insetRight = 4,
              insetBottom = 1,
              sampleX = 8,
              sampleY = math.floor(height / 2),
            },
            composition = "replace",
          },
        },
      },
      outputs = { image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/" .. imageName .. ".g4im" } },
      size = "normal",
    })
  end
  local oddRows = {
    OptionsSources.rowPlates.oddBand.topTileRow,
    OptionsSources.rowPlates.oddBand.midTileRow,
    OptionsSources.rowPlates.oddBand.bottomTileRow,
  }
  local evenRows = {
    OptionsSources.rowPlates.evenBand.topTileRow,
    OptionsSources.rowPlates.evenBand.midTileRow,
    OptionsSources.rowPlates.evenBand.bottomTileRow,
  }
  optionsRowPlate("field-ui-options-row-odd", oddRows, "options-row-odd")
  optionsRowPlate("field-ui-options-row-even", evenRows, "options-row-even")
  optionsRowPlate(
    "field-ui-options-row-frame",
    { oddRows[1], oddRows[2], oddRows[3], oddRows[2], oddRows[2], oddRows[2], oddRows[2], oddRows[2], oddRows[3] },
    "options-row-frame"
  )

  -- Options chrome: the resdat resource lists and header set validate
  -- as count/sentinel facts; ten sequence atlas leaves render the pill,
  -- arrow and action animations; the public pack concatenates the
  -- sequence atlases tight and appends the two baseline face patches
  -- cropped to the selected pill footprints with the sampled backing
  -- trim keyed out.
  local resdatPath = HgssArchives.resolve(OptionsSources.resdat.symbol, version.id).path
  local function resdatMember(memberId)
    return { kind = "narc_member", path = resdatPath, memberId = memberId, lz10 = "auto" }
  end
  addFieldUi({
    name = "field-ui-options-chrome-resdat",
    operation = "nitro.g2d.resdat_validate",
    sources = {
      lists = {
        resdatMember(OptionsSources.resdat.lists.animation),
        resdatMember(OptionsSources.resdat.lists.cell),
        resdatMember(OptionsSources.resdat.lists.char),
        resdatMember(OptionsSources.resdat.lists.palette),
      },
      header = resdatMember(OptionsSources.resdat.headers),
    },
    parameters = {
      listWords = 6,
      headerWords = 8,
      sentinelU32 = 4294967294,
      supportedTransferModes = { 0, 1, 2, 3 },
    },
    outputs = {},
    size = "normal",
  })
  local chromeSets = {
    OptionsSources.sets.pills,
    OptionsSources.sets.leftArrow,
    OptionsSources.sets.rightArrow,
    OptionsSources.sets.actions,
  }
  local chromeSequenceSets = { 0, 0, 1, 1, 2, 2, 3, 3, 3, 3 }
  local chromeSequenceIds = { 0, 1, 0, 1, 0, 1, 0, 1, 2, 3 }
  local chromePackImages = {}
  for slot = 0, 9 do
    local set = chromeSets[chromeSequenceSets[slot + 1] + 1]
    local family = "field-ui-options-chrome-seq-" .. slot
    local imagePath = FieldUiAssetCache.assetDir() .. "/options-chrome-seq-" .. slot .. ".g4im"
    addFieldUi({
      name = family,
      operation = "nitro.g2d.animation",
      sources = {
        character = optionsMember(OptionsSources.members.chars[set.char + 1]),
        palette = optionsMember(OptionsSources.members.palettes[set.palette + 1]),
        cells = optionsMember(OptionsSources.members.cells[set.cell + 1]),
        animation = optionsMember(OptionsSources.members.animations[set.animation + 1]),
      },
      parameters = { sequenceId = chromeSequenceIds[slot + 1] },
      outputs = { atlas = { kind = "file", path = imagePath } },
      size = "normal",
    })
    chromePackImages[#chromePackImages + 1] = {
      kind = "asset",
      asset = { job = { family = family, selector = "" }, path = imagePath },
    }
  end
  for faceIndex, origin in ipairs({ OptionsSources.faceOrigins.small, OptionsSources.faceOrigins.wide }) do
    local seqFamily = "field-ui-options-chrome-seq-" .. (faceIndex - 1)
    chromePackImages[#chromePackImages + 1] = {
      kind = "screen",
      character = optionsMember(OptionsSources.members.faceChar),
      palette = optionsMember(OptionsSources.members.facePalette),
      screen = optionsMember(OptionsSources.members.faceScreen),
      transparentZero = true,
      backdrop = false,
      cropTo = {
        asset = {
          job = { family = seqFamily, selector = "" },
          path = FieldUiAssetCache.assetDir() .. "/options-chrome-seq-" .. (faceIndex - 1) .. ".g4im",
        },
        frameId = 0,
        x = origin.x,
        y = origin.y,
      },
      key = { sample = { x = -1, y = 4 } },
    }
  end
  addFieldUi({
    name = "field-ui-options-chrome",
    operation = "raster.pack",
    sources = {},
    parameters = { width = 0, images = chromePackImages },
    outputs = {
      image = { kind = "file", path = FieldUiAssetCache.assetDir() .. "/options-chrome.g4im" },
    },
    size = "normal",
  })

  -- Options labels: the curated message slots project through the
  -- generic message-entries leaf; the finalize builder lowers them
  -- into the manifest label records.
  local optionsMessageIds = {
    OptionsSources.messages.title,
    OptionsSources.messages.textSpeed,
    OptionsSources.messages.battleScene,
    OptionsSources.messages.battleStyle,
    OptionsSources.messages.soundMode,
    OptionsSources.messages.textFrame,
    OptionsSources.messages.confirm,
    OptionsSources.messages.quit,
    OptionsSources.messages.textSpeedValues.mid,
    OptionsSources.messages.textSpeedValues.fast,
    OptionsSources.messages.battleSceneValues.on,
    OptionsSources.messages.battleSceneValues.off,
    OptionsSources.messages.battleStyleValues.shift,
    OptionsSources.messages.battleStyleValues.set,
    OptionsSources.messages.soundModeValues.stereo,
    OptionsSources.messages.soundModeValues.mono,
  }
  for frame = 0, OptionsSources.messages.frameValueCount - 1 do
    optionsMessageIds[#optionsMessageIds + 1] = OptionsSources.messages.firstFrameValue + frame
  end
  for frame = 0, OptionsSources.messages.framePreviewCount - 1 do
    optionsMessageIds[#optionsMessageIds + 1] = OptionsSources.messages.firstFramePreview + frame
  end
  addFieldUi({
    name = "field-ui-options-labels",
    operation = "hgss.message_entries",
    sources = {
      archive = {
        kind = "narc_member",
        path = HgssArchives.resolve("messages", version.id).path,
        memberId = OptionsSources.messageBank,
        lz10 = "auto",
      },
    },
    parameters = {
      messageIds = optionsMessageIds,
      charmapVersion = FieldMessages.charmapVersion,
      charmap = { schema = charmap.schema, glyphs = glyphs, controlNames = controlNames },
    },
    outputs = {},
    size = "normal",
  })

  -- Dialogue frame palettes and the signpost per-type palette banks
  -- project as palette leaves; the finalize builder splits them into
  -- the manifest palette records.
  for frame = 0, FieldUiAssets.dialogueFrames.frameCount - 1 do
    addFieldUi({
      name = "field-ui-dialogue-frame-palette-" .. frame,
      operation = "nitro.g2d.palette",
      sources = { palette = dialogueMember(FieldUiAssets.dialogueFrames.firstPaletteMember + frame) },
      parameters = { banks = { 0 } },
      outputs = {},
      size = "normal",
    })
  end
  addFieldUi({
    name = "field-ui-dialogue-standard-palette",
    operation = "nitro.g2d.palette",
    sources = { palette = dialogueMember(FieldUiAssets.dialogueFrames.standardPaletteMember) },
    parameters = { banks = { 0 } },
    outputs = {},
    size = "normal",
  })
  addFieldUi({
    name = "field-ui-signpost-palette",
    operation = "nitro.g2d.palette",
    sources = { palette = signpostMember(FieldUiAssets.signposts.paletteMember) },
    parameters = { banks = FieldUiAssets.signposts.sourceTypes },
    outputs = {},
    size = "normal",
  })

  -- Provenance source facts: one hgss.source_facts leaf per archive
  -- group hashing every consumed member (and whole archive) in oracle
  -- dependency order; the finalize builder replays those hashes into
  -- the provenance dependency list.
  local function fieldUiFactsLeaf(name, facts)
    addFieldUi({
      name = name,
      operation = "hgss.source_facts",
      sources = {},
      parameters = { facts = facts },
      outputs = {},
      size = "normal",
    })
  end
  local function factArchive(role, archivePath)
    return { role = role, source = { kind = "rom_file", path = archivePath } }
  end
  local function factMember(role, archivePath, memberId)
    return { role = role, source = { kind = "narc_member", path = archivePath, memberId = memberId, lz10 = "auto" } }
  end
  do
    local alias = FieldUiAssets.namingScreen.alias
    local cfg = FieldUiAssets.namingScreen
    local facts = {
      factMember(alias .. ":palette:" .. cfg.paletteMember, namingPath, cfg.paletteMember),
      factMember(alias .. ":member:" .. cfg.charMember, namingPath, cfg.charMember),
      factMember(alias .. ":member:" .. cfg.baseScreenMember, namingPath, cfg.baseScreenMember),
    }
    for _, key in ipairs({ "upper", "lower", "symbols" }) do
      facts[#facts + 1] =
        factMember(alias .. ":member:" .. cfg.pageScreenMembers[key], namingPath, cfg.pageScreenMembers[key])
    end
    facts[#facts + 1] = factArchive(alias .. ":narc", namingPath)
    for _, memberId in ipairs({ cfg.objCharMember, cfg.objPaletteMember, cfg.objCellMember, cfg.objAnimMember }) do
      facts[#facts + 1] = factMember(alias .. ":member:" .. memberId, namingPath, memberId)
    end
    fieldUiFactsLeaf("field-ui-source-facts-naming", facts)
  end
  do
    local alias = FieldUiAssets.startMenu.alias
    local cfg = FieldUiAssets.startMenu
    local facts = {}
    for _, memberId in ipairs({
      cfg.backgroundCharMember,
      cfg.backgroundScreenMember,
      cfg.backgroundPaletteMember,
      cfg.subBackgroundCharMember,
      cfg.subBackgroundScreenMember,
      cfg.subBackgroundPaletteMember,
    }) do
      facts[#facts + 1] = factMember(alias .. ":member:" .. memberId, startMenuPath, memberId)
    end
    for _, memberId in ipairs(cfg.iconCharMembers) do
      facts[#facts + 1] = factMember(alias .. ":member:" .. memberId, startMenuPath, memberId)
    end
    for _, memberId in ipairs({
      cfg.iconCellMember,
      cfg.iconAnimMember,
      cfg.iconPaletteMember,
      cfg.runningShoes.charMember,
      cfg.runningShoes.cellMember,
      cfg.runningShoes.animMember,
    }) do
      facts[#facts + 1] = factMember(alias .. ":member:" .. memberId, startMenuPath, memberId)
    end
    assert(
      cfg.runningShoes.paletteMember == cfg.subBackgroundPaletteMember,
      "the Running Shoes palette is the SUB palette fact"
    )
    facts[#facts + 1] = factArchive(alias .. ":narc", startMenuPath)
    fieldUiFactsLeaf("field-ui-source-facts-start-menu", facts)
  end
  do
    local alias = FieldUiAssets.dialogueFrames.alias
    local cfg = FieldUiAssets.dialogueFrames
    local facts = {}
    for frame = 0, cfg.frameCount - 1 do
      facts[#facts + 1] =
        factMember(alias .. ":member:" .. (cfg.firstFrameMember + frame), dialoguePath, cfg.firstFrameMember + frame)
      facts[#facts + 1] = factMember(
        alias .. ":palette:" .. (cfg.firstPaletteMember + frame),
        dialoguePath,
        cfg.firstPaletteMember + frame
      )
    end
    facts[#facts + 1] =
      factMember(alias .. ":member:" .. cfg.standardFrameMember, dialoguePath, cfg.standardFrameMember)
    facts[#facts + 1] =
      factMember(alias .. ":palette:" .. cfg.standardPaletteMember, dialoguePath, cfg.standardPaletteMember)
    facts[#facts + 1] = factArchive(alias .. ":narc", dialoguePath)
    facts[#facts + 1] =
      factMember(alias .. ":member:" .. cfg.continueCursorMember, dialoguePath, cfg.continueCursorMember)
    fieldUiFactsLeaf("field-ui-source-facts-dialogue", facts)
  end
  do
    local alias = FieldUiAssets.signposts.alias
    local facts = { factArchive(alias .. ":narc", signpostPath) }
    for _, sourceType in ipairs(FieldUiAssets.signposts.sourceTypes) do
      local spec = FieldUiAssets.signposts.wayfinding[sourceType]
      if spec then
        for _, map in ipairs(spec.maps) do
          facts[#facts + 1] =
            factMember(alias .. ":wayfinding:" .. sourceType .. "." .. map, signpostPath, spec.memberBase + map)
        end
      end
    end
    fieldUiFactsLeaf("field-ui-source-facts-signposts", facts)
  end
  do
    local trainerPath = HgssArchives.resolve(FieldUiAssets.trainerCard.alias, version.id).path
    fieldUiFactsLeaf(
      "field-ui-source-facts-trainer",
      { factArchive(FieldUiAssets.trainerCard.alias .. ":narc", trainerPath) }
    )
  end
  do
    local alias = FieldUiAssets.yesNoPrompt.alias
    local cfg = FieldUiAssets.yesNoPrompt
    local promptPath = HgssArchives.resolve(alias, version.id).path
    local facts = {}
    for _, state in ipairs({
      { key = "yes.normal", member = cfg.yesNormalScreen },
      { key = "yes.selected", member = cfg.yesSelectedScreen },
      { key = "no.normal", member = cfg.noNormalScreen },
      { key = "no.selected", member = cfg.noSelectedScreen },
    }) do
      facts[#facts + 1] = factMember(alias .. ":prompt:" .. state.key, promptPath, state.member)
    end
    facts[#facts + 1] = factArchive(alias .. ":narc", promptPath)
    fieldUiFactsLeaf("field-ui-source-facts-yes-no", facts)
  end
  do
    local resdatSymbol = OptionsSources.resdat.symbol
    local archiveSymbol = OptionsSources.archive.symbol
    local facts = {}
    for _, memberId in ipairs({
      OptionsSources.resdat.lists.animation,
      OptionsSources.resdat.lists.cell,
      OptionsSources.resdat.lists.char,
      OptionsSources.resdat.lists.palette,
      OptionsSources.resdat.headers,
    }) do
      facts[#facts + 1] = factMember(resdatSymbol .. ":member:" .. memberId, resdatPath, memberId)
    end
    facts[#facts + 1] = factArchive(resdatSymbol .. ":narc", resdatPath)
    facts[#facts + 1] = factArchive(archiveSymbol .. ":narc", optionsPath)
    for _, memberId in ipairs({
      OptionsSources.members.facePalette,
      OptionsSources.members.previewPalette,
      OptionsSources.members.palettes[1],
      OptionsSources.members.palettes[2],
      OptionsSources.members.faceChar,
      OptionsSources.members.previewChar,
      OptionsSources.members.chars[1],
      OptionsSources.members.chars[2],
      OptionsSources.members.chars[3],
      OptionsSources.members.cells[1],
      OptionsSources.members.cells[2],
      OptionsSources.members.cells[3],
      OptionsSources.members.cells[4],
      OptionsSources.members.animations[1],
      OptionsSources.members.animations[2],
      OptionsSources.members.animations[3],
      OptionsSources.members.animations[4],
      OptionsSources.members.faceScreen,
      OptionsSources.members.previewScreen,
      OptionsSources.selectionOverlayScreen,
    }) do
      facts[#facts + 1] = factMember(archiveSymbol .. ":member:" .. memberId, optionsPath, memberId)
    end
    facts[#facts + 1] = {
      role = "messages:member:" .. OptionsSources.messageBank,
      source = {
        kind = "narc_member",
        path = HgssArchives.resolve("messages", version.id).path,
        memberId = OptionsSources.messageBank,
        lz10 = "auto",
      },
    }
    fieldUiFactsLeaf("field-ui-source-facts-options", facts)
  end
  do
    local glyphArchivePath = HgssArchives.resolve(FieldUiAssets.inputGlyphs.archiveAlias, version.id).path
    local glyphAlias = FieldUiAssets.inputGlyphs.archiveAlias
    fieldUiFactsLeaf("field-ui-source-facts-input-glyphs", {
      factMember(
        glyphAlias .. ":member:" .. FieldUiAssets.inputGlyphs.charMember,
        glyphArchivePath,
        FieldUiAssets.inputGlyphs.charMember
      ),
      factMember(
        glyphAlias .. ":member:" .. FieldUiAssets.inputGlyphs.paletteMember,
        glyphArchivePath,
        FieldUiAssets.inputGlyphs.paletteMember
      ),
      factArchive(glyphAlias .. ":narc", glyphArchivePath),
    })
  end
  addFieldUi({
    name = "field-ui",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = FieldUiAssetCache.manifestPath() },
      provenance = { kind = "file", path = FieldUiAssetCache.provenancePath() },
      marker = { kind = "file", path = FieldUiAssetCache.markerPath() },
    },
    size = "normal",
  })
  return fieldUiRecipe
end
return {
  buildFieldUiFinalize = buildFieldUiFinalize,
  families = families,
}
