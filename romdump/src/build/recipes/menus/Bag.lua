-- Bag recipe: Lua-owned composition over generic operations. Compose

local HgssArchives = require("romdump.src.config.HgssArchives")
local BagCache = require("libs.assets.src.BagCache")
local BagAssetSchema = require("libs.assets.src.BagAssetSchema")
local BagPresentationCompiler = require("romdump.src.build.recipes.support.BagPresentationCompiler")
local ModelAsset = require("libs.assets.src.model.ModelAsset")
local BagSources = require("romdump.src.config.BagSources")
local FieldMessages = require("romdump.src.config.FieldMessages")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martMessageCharmap = require("romdump.src.build.recipes.menus.Mart").martMessageCharmap
local martTokenize = require("romdump.src.build.recipes.menus.Mart").martTokenize

local function bankDir(examplePath, key, suffix)
  local stem = examplePath:gsub(key:gsub("%W", "%%%1") .. suffix:gsub("%W", "%%%1") .. "$", "")
  assert(stem ~= examplePath, "bank example path carries its key and suffix")
  return stem
end

-- Bag recipe: Lua-owned composition over generic operations. Compose
-- leaves realize the upper/lower pane surfaces (screen edits replay the
-- audited count blocks, palette copies replay the pocket bank remaps);
-- animation leaves realize the sprite visuals and selection clips; the
-- heroes compile through nitro.g3d.model; messages and provenance hash
-- through hgss.message_entries / hgss.source_facts. buildBagFinalize
-- assembles the geometry, text lowering, hero framing and the
-- manifest/provenance/marker emitted by the emit.bundle root.

local function bagMember(path, memberId)
  return { kind = "narc_member", path = path, memberId = memberId, lz10 = "auto" }
end

local function bagLowerCopies(pocketSlot)
  local remap = BagSources.lowerPaletteBanks
  local copies = {}
  for dest = 0, 3 do
    copies[#copies + 1] = {
      destBank = dest,
      sourceBank = pocketSlot + remap.offsets[dest + 1],
    }
  end
  return copies
end

local function bagTabCopies(pocketSlot)
  local copies = {}
  for _, transfer in ipairs(BagSources.tabPaletteState.transfers) do
    local sourceFirst = transfer.sourceBank == "pocket" and pocketSlot or transfer.sourceBank
    local destFirst = transfer.destBank == "pocket" and pocketSlot or transfer.destBank
    for offset = 0, transfer.bankCount - 1 do
      copies[#copies + 1] = {
        destBank = destFirst + offset,
        sourceBank = sourceFirst + offset,
        fromState = true,
      }
    end
  end
  return copies
end

local BAG_SCREEN_COLUMNS = 32

local function bagBlockEdits(block, edits)
  for _, op in ipairs(block) do
    if op.kind == "fill" then
      for ty = 0, op.height - 1 do
        for tx = 0, op.width - 1 do
          edits[#edits + 1] = {
            index = (op.y + ty) * BAG_SCREEN_COLUMNS + op.x + tx,
            tile = 0,
            palette = 0,
            flipH = false,
            flipV = false,
          }
        end
      end
    elseif op.kind == "copy" then
      for ty = 0, op.height - 1 do
        for tx = 0, op.width - 1 do
          edits[#edits + 1] = {
            index = (op.destY + ty) * BAG_SCREEN_COLUMNS + op.destX + tx,
            sourceIndex = (op.srcY + ty) * BAG_SCREEN_COLUMNS + op.srcX + tx,
          }
        end
      end
    end
  end
  return edits
end

local function bagBrowseEdits(count)
  if count == 6 then
    return {}
  end
  return bagBlockEdits(BagSources.browseCountBlocks[count + 1], {})
end

local function bagStampEdits(origin, edits)
  local row = BagSources.moveOriginRows[origin + 1]
  local band = origin <= 1 and BagSources.moveMarkerBands.low or BagSources.moveMarkerBands.high
  for ty = 0, row.height - 1 do
    for tx = 0, row.width - 1 do
      edits[#edits + 1] = {
        index = (row.y + ty) * BAG_SCREEN_COLUMNS + row.x + tx,
        sourceIndex = band + ty * row.width + tx,
      }
    end
  end
end

local function bagMoveEdits(count, origin)
  local edits = {}
  if count >= 1 and count <= 4 then
    bagBlockEdits(BagSources.moveCountBlocks[count], edits)
  end
  if origin ~= nil then
    bagStampEdits(origin, edits)
  end
  return edits
end

-- Provenance dependency reads in exact oracle order. Each row carries the
-- source-facts role (unique), the dependency record name/role, and the
-- fact source. The finalize builder zips rows with adopted fact hashes.
local function bagFactSelections(archivePath, messagesPath, fontPath)
  local rows = {}
  local function add(role, source, depName, depRole)
    rows[#rows + 1] = { role = role, source = source, depName = depName, depRole = depRole }
  end
  local function member(label, memberId, role)
    add(role, bagMember(archivePath, memberId), label .. ":member:" .. memberId, role)
  end
  add("archive-narc", { kind = "rom_file", path = archivePath }, BagSources.archive.alias .. ":narc", nil)
  member("bag_ui", BagSources.chars.upper, "upper-char")
  member("bag_ui", BagSources.palettes.upper, "upper-palette")
  member("bag_ui", BagSources.chars.lower, "lower-char")
  member("bag_ui", BagSources.palettes.lower, "lower-palette")
  for _, spec in ipairs(BagSources.screenRoles) do
    member("bag_ui", spec.member, spec.role)
  end
  add("message-bank-10", bagMember(messagesPath, 10), "messages:member:10", "message-bank-10")
  add("move-summary-bank-10", bagMember(messagesPath, 10), "messages:member:10", "move-summary-bank-10")
  local tabs = BagSources.sprites.tabs
  member("bag_ui", tabs.char, "tabs-char")
  member("bag_ui", tabs.palette, "tabs-palette")
  member("bag_ui", tabs.cell, "tabs-cell")
  member("bag_ui", tabs.anim, "tabs-anim")
  member("bag_ui", BagSources.palettes.tabState, "tabs-state-palette")
  add(
    "registration-marker-palette",
    bagMember(fontPath, BagSources.registration.fontPalette.member),
    "font:member:" .. BagSources.registration.fontPalette.member,
    "registration-marker-palette"
  )
  member("bag_ui", BagSources.chars.registrationMarker, "registration-marker-char")
  for _, gender in ipairs({ "male", "female" }) do
    local selection = BagSources.hero[gender]
    member("bag_ui", selection.model, "hero-" .. gender .. "-model")
    for _, state in ipairs(BagSources.hero.states) do
      member("bag_ui", selection.patternBase + state.slot, "hero-" .. gender .. "-pattern-" .. state.pocket)
      member("bag_ui", selection.jointBase + state.slot, "hero-" .. gender .. "-joint-" .. state.pocket)
    end
    member("bag_ui", selection.material, "hero-" .. gender .. "-material")
  end
  return rows
end

local function bagFamilies(version)
  local archive = HgssArchives.resolve(BagSources.archive.symbol, version.id)
  local messages = HgssArchives.resolve("messages", version.id)
  local font = HgssArchives.resolve(BagSources.registration.fontPalette.archive, version.id)
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local assetDir = BagCache.assetDir()
  local function member(memberId)
    return bagMember(archive.path, memberId)
  end
  local tabs = BagSources.sprites.tabs
  local function screenLayer(charM, palM, screenM, options)
    local layer = {
      kind = "screen",
      character = member(charM),
      palette = member(palM),
      screen = member(screenM),
      transparentZero = true,
      backdrop = false,
      crop = options.crop or { x = 0, y = 0, width = 256, height = 192 },
      composition = options.composition or "replace",
    }
    if options.edits and #options.edits > 0 then
      layer.edits = options.edits
    end
    if options.copies then
      layer.paletteCopies = options.copies
    end
    return layer
  end
  local function composeFamily(name, width, height, layers, imagePath)
    add({
      name = name,
      operation = "raster.compose",
      sources = {},
      parameters = { width = width, height = height, layers = layers },
      outputs = { image = { kind = "file", path = imagePath } },
      size = "normal",
    })
  end
  local function cancelFaceLayer()
    local selector = BagSources.spriteStates.cancelFace
    local anchor = BagSources.focusTargets.cancel
    return {
      kind = "animation",
      character = member(tabs.char),
      palette = member(tabs.palette),
      cell = member(tabs.cell),
      animation = member(tabs.anim),
      sequenceId = selector.animation,
      frameId = 0,
      paletteOverride = selector.palette,
      composition = "alpha-over",
      offset = { x = anchor.x, y = anchor.y },
      withOrigin = true,
    }
  end
  local lowerChar = BagSources.chars.lower
  local lowerPal = BagSources.palettes.lower
  local function lowerLayer(screenM, options)
    options = options or {}
    return screenLayer(lowerChar, lowerPal, screenM, options)
  end
  -- Upper pane screens, cropped to the canonical pane.
  for _, spec in ipairs(BagSources.screenRoles) do
    if spec.upper then
      composeFamily(
        "bag." .. spec.role,
        256,
        192,
        { screenLayer(BagSources.chars.upper, BagSources.palettes.upper, spec.member, {}) },
        assetDir .. "/" .. spec.role .. ".g4im"
      )
    end
  end
  for _, state in ipairs(BagSources.hero.states) do
    local pocket = state.pocket
    local copies = bagLowerCopies(state.slot)
    -- State overlays (one realized layer per pocket per state).
    for _, kind in ipairs({
      { key = "sale", stem = "background-sale-quantity", screen = BagSources.screens.saleQuantity },
      { key = "action", stem = "background-action-overlay", screen = BagSources.screens.actionOverlay },
      { key = "quantity", stem = "background-quantity-overlay", screen = BagSources.screens.quantityOverlay },
    }) do
      composeFamily(
        "bag.overlay-" .. kind.key .. "-" .. pocket,
        256,
        192,
        { lowerLayer(kind.screen, { copies = copies }) },
        assetDir .. "/" .. kind.stem .. "-" .. pocket .. ".g4im"
      )
    end
    -- Move bases per visible count, with the Cancel chrome composited.
    for count = 0, 4 do
      composeFamily("bag.move-" .. pocket .. "-" .. count, 256, 192, {
        lowerLayer(BagSources.screens.moveWash, { copies = copies }),
        lowerLayer(BagSources.screens.moveSlots, {
          copies = copies,
          composition = "alpha-over",
          edits = bagMoveEdits(count, nil),
        }),
        cancelFaceLayer(),
      }, assetDir .. "/background-move-" .. pocket .. "-count-" .. count .. ".g4im")
    end
    -- Move origin-marker patches (low band origin 0, high band origin 2).
    for _, spec in ipairs({ { band = "low", origin = 0 }, { band = "high", origin = 2 } }) do
      local row = BagSources.moveOriginRows[spec.origin + 1]
      local rect = { x = row.x * 8, y = row.y * 8, width = row.width * 8, height = row.height * 8 }
      composeFamily("bag.move-marker-" .. pocket .. "-" .. spec.band, rect.width, rect.height, {
        lowerLayer(BagSources.screens.moveWash, { copies = copies, crop = rect }),
        lowerLayer(BagSources.screens.moveSlots, {
          copies = copies,
          composition = "alpha-over",
          crop = rect,
          edits = bagMoveEdits(6, spec.origin),
        }),
      }, assetDir .. "/move-marker-" .. pocket .. "-" .. spec.band .. ".g4im")
    end
    -- Browse blank-slot base (with Cancel chrome) and row patches.
    composeFamily("bag.browse-base-" .. pocket, 256, 192, {
      lowerLayer(BagSources.screens.listWash, { copies = copies }),
      lowerLayer(BagSources.screens.listSlots, {
        copies = copies,
        composition = "alpha-over",
        edits = bagBrowseEdits(0),
      }),
      cancelFaceLayer(),
    }, assetDir .. "/background-browse-base-" .. pocket .. ".g4im")
    for row = 0, 2 do
      local rect = BagSources.browseCellRects[row * 2 + 1]
      composeFamily("bag.browse-row-" .. pocket .. "-" .. row, rect.width, rect.height, {
        lowerLayer(BagSources.screens.listWash, { copies = copies, crop = rect }),
        lowerLayer(BagSources.screens.listSlots, {
          copies = copies,
          composition = "alpha-over",
          crop = rect,
          edits = bagBrowseEdits(row * 2 + 2),
        }),
      }, assetDir .. "/background-browse-row-" .. pocket .. "-" .. row .. ".g4im")
    end
    -- Pocket tab strip: eight realized frames composited at the tab
    -- centers with the effective (state-transfer) palette per pocket.
    local tabCopies = bagTabCopies(state.slot)
    local tabLayers = {}
    for position, selector in ipairs(BagSources.spriteStates.tabs.normal) do
      local rect = BagSources.geometry.tabs[position]
      tabLayers[#tabLayers + 1] = {
        kind = "animation",
        character = member(tabs.char),
        palette = member(tabs.palette),
        cell = member(tabs.cell),
        animation = member(tabs.anim),
        sequenceId = selector.animation,
        frameId = 0,
        paletteOverride = selector.palette,
        statePalette = member(BagSources.palettes.tabState),
        paletteCopies = tabCopies,
        composition = "alpha-over",
        offset = { x = rect.x + rect.width / 2, y = rect.y + rect.height / 2 },
        withOrigin = true,
      }
    end
    composeFamily("bag.tabs-" .. pocket, 256, 32, tabLayers, assetDir .. "/tabs-" .. pocket .. ".g4im")
    if pocket == "items" or pocket == "berries" then
      composeFamily(
        "bag.tabs-single-" .. pocket,
        256,
        32,
        { tabLayers[state.slot + 1] },
        assetDir .. "/tabs-single-" .. pocket .. ".g4im"
      )
    end
  end
  local function spriteFamily(name, selector, imageName, paletteOverride)
    add({
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = member(tabs.char),
        palette = member(tabs.palette),
        cells = member(tabs.cell),
        animation = member(tabs.anim),
      },
      parameters = {
        sequenceId = selector.animation,
        frameIds = { 0 },
        paletteOverride = paletteOverride or selector.palette,
      },
      outputs = { frames = { kind = "file", file = assetDir .. "/" .. imageName .. ".g4im" } },
      size = "normal",
    })
  end
  local states = BagSources.spriteStates
  spriteFamily("bag.sprite-action-face", states.actionFace, "action-face-frame-1")
  spriteFamily("bag.sprite-quantity-confirm", states.quantity.confirm, "quantity-confirm-frame-1")
  spriteFamily("bag.sprite-quantity-cancel", states.quantity.cancel, "quantity-cancel-frame-1")
  spriteFamily("bag.sprite-focus-tabs", states.focus.tabs, "focus-tabs-frame-1")
  spriteFamily("bag.sprite-focus-items", states.focus.items, "focus-items-frame-1")
  spriteFamily("bag.sprite-focus-cancel", states.focus.cancel, "focus-cancel-frame-1")
  spriteFamily("bag.sprite-focus-actions", states.focus.actions, "focus-actions-frame-1")
  spriteFamily("bag.sprite-action-face-selected", states.actionFace, "action-face-selected-frame-1", 9)
  spriteFamily("bag.sprite-cancel-face-selected-base", states.cancelFace, "cancel-face-selected-base-frame-1")
  spriteFamily("bag.sprite-cancel-face-selected", states.cancelFace, "cancel-face-selected-frame-1", 9)
  spriteFamily("bag.sprite-quantity-confirm-selected", states.quantity.confirm, "quantity-confirm-selected-frame-1", 9)
  spriteFamily("bag.sprite-quantity-cancel-selected", states.quantity.cancel, "quantity-cancel-selected-frame-1", 9)
  spriteFamily("bag.sprite-move-cursor-original", BagSources.moveCursor.original, "move-cursor-original-frame-1")
  spriteFamily("bag.sprite-move-cursor-candidate", BagSources.moveCursor.candidate, "move-cursor-candidate-frame-1")
  spriteFamily("bag.sprite-quantity-increment-normal", states.quantity.increment.normal, "quantity-increment-normal")
  spriteFamily("bag.sprite-quantity-increment-pressed", states.quantity.increment.pressed, "quantity-increment-pressed")
  spriteFamily("bag.sprite-quantity-decrement-normal", states.quantity.decrement.normal, "quantity-decrement-normal")
  spriteFamily("bag.sprite-quantity-decrement-pressed", states.quantity.decrement.pressed, "quantity-decrement-pressed")
  spriteFamily("bag.sprite-page-arrow-previous", states.pageArrows.previous, "page-arrow-previous-frame-1")
  spriteFamily("bag.sprite-page-arrow-next", states.pageArrows.next, "page-arrow-next-frame-1")
  local function clipFamily(name, selector, stem)
    add({
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = member(tabs.char),
        palette = member(tabs.palette),
        cells = member(tabs.cell),
        animation = member(tabs.anim),
      },
      parameters = {
        sequenceId = selector.animation,
        paletteOverride = selector.palette,
        emptyCell = "transparent_pixel",
      },
      outputs = {
        frames = { kind = "id", directory = assetDir .. "/" .. stem .. "-", suffix = ".g4im", minDigits = 0 },
      },
      size = "normal",
    })
  end
  clipFamily("bag.clip-selection-entry", states.itemSelect, "selection-entry")
  clipFamily("bag.clip-move-unchanged", BagSources.moveTransition.unchanged, "move-unchanged")
  clipFamily("bag.clip-move-changed", BagSources.moveTransition.changed, "move-changed")
  add({
    name = "bag.animation-metadata",
    operation = "nitro.g2d.animation_metadata",
    sources = { animation = member(tabs.anim) },
    parameters = {},
    outputs = {},
    size = "normal",
  })
  -- Registration markers: the audited bitmap rendered through the font
  -- palette, cropped per slot.
  local registration = BagSources.registration
  for slot = 1, 2 do
    local sourceX = slot == 1 and registration.slot1X or registration.slot2X
    composeFamily("bag.registration-slot-" .. slot, registration.markerWidth, registration.markerHeight, {
      {
        kind = "tiles",
        character = member(BagSources.chars.registrationMarker),
        palette = bagMember(font.path, registration.fontPalette.member),
        firstTile = 0,
        columns = registration.bitmapWidth / 8,
        rows = registration.bitmapHeight / 8,
        paletteBank = 0,
        composition = "replace",
        crop = {
          x = sourceX,
          y = registration.sourceY,
          width = registration.markerWidth,
          height = registration.markerHeight,
        },
      },
    }, assetDir .. "/registration-slot-" .. slot .. ".g4im")
  end
  -- Semantic text: bank 10 labels/templates plus the bank-40
  -- Escape Rope refusal, lowered in the builder. Message ids are
  -- collected per bank so every selector reads its own bank.
  local messageIdsByBank, seenIds = {}, {}
  local function collectIds(selectors)
    for _, selector in pairs(selectors) do
      local bank = assert(selector.bank, "bag message selector names its bank")
      local ids = messageIdsByBank[bank]
      if ids == nil then
        ids = {}
        messageIdsByBank[bank] = ids
      end
      local key = bank .. ":" .. selector.index
      if not seenIds[key] then
        seenIds[key] = true
        ids[#ids + 1] = selector.index
      end
    end
  end
  collectIds(BagSources.messages.actionLabels)
  collectIds(BagSources.messages.saleLabels)
  collectIds(BagSources.messages.templates)
  collectIds(BagSources.moveSummary.messages)
  add({
    name = "bag.messages",
    operation = "hgss.message_entries",
    sources = { archive = bagMember(messages.path, 10) },
    parameters = {
      messageIds = (function()
        local ids = messageIdsByBank[10] or {}
        table.sort(ids)
        return ids
      end)(),
      charmapVersion = FieldMessages.charmapVersion,
      charmap = martMessageCharmap(),
    },
    outputs = {},
    size = "normal",
  })
  add({
    name = "bag.messages-40",
    operation = "hgss.message_entries",
    sources = { archive = bagMember(messages.path, 40) },
    parameters = {
      messageIds = (function()
        local ids = messageIdsByBank[40] or {}
        table.sort(ids)
        return ids
      end)(),
      charmapVersion = FieldMessages.charmapVersion,
      charmap = martMessageCharmap(),
    },
    outputs = {},
    size = "normal",
  })
  local factSelections = {}
  for _, row in ipairs(bagFactSelections(archive.path, messages.path, font.path)) do
    factSelections[#factSelections + 1] = { role = row.role, source = row.source }
  end
  add({
    name = "bag.source-facts",
    operation = "hgss.source_facts",
    sources = {},
    parameters = { facts = factSelections },
    outputs = {},
    size = "normal",
  })
  -- Heroes: one dynamic model leaf per gender; Lua selects the model
  -- member and the pocket-indexed clip pairs plus the material clip.
  local geometryDir = bankDir(MapAssetCache.modelBankPath("probe"), "probe", ".g4gx")
  local textureDir = bankDir(MapAssetCache.textureBankPath("probe"), "probe", ".g4tx")
  for _, gender in ipairs({ "male", "female" }) do
    local selection = BagSources.hero[gender]
    local clips = {}
    for _, state in ipairs(BagSources.hero.states) do
      clips[#clips + 1] = {
        id = "bag." .. gender .. ".pattern." .. state.pocket,
        semanticName = "pocket." .. state.pocket .. ".pattern",
        source = member(selection.patternBase + state.slot),
      }
      clips[#clips + 1] = {
        id = "bag." .. gender .. ".pose." .. state.pocket,
        semanticName = "pocket." .. state.pocket .. ".pose",
        source = member(selection.jointBase + state.slot),
      }
    end
    clips[#clips + 1] = {
      id = "bag." .. gender .. ".material",
      semanticName = "bag.material",
      source = member(selection.material),
    }
    add({
      name = "bag.hero-" .. gender,
      operation = "nitro.g3d.model",
      sources = { model = member(selection.model) },
      parameters = {
        key = "bag." .. gender,
        archiveAlias = BagSources.archive.alias,
        memberId = selection.model,
        clips = clips,
      },
      outputs = {
        geometryBanks = { kind = "key", directory = geometryDir, suffix = ".g4gx" },
        textureBanks = { kind = "key", directory = textureDir, suffix = ".g4tx" },
      },
      size = "heavy",
    })
  end
  add({
    name = "bag",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = BagCache.manifestPath() },
      provenance = { kind = "file", path = BagCache.provenancePath() },
      marker = { kind = "file", path = BagCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

local BAG_ITEM_SUBSTITUTION = FieldMessageText.STRVAR_1 + 8
local BAG_QUANTITY_SUBSTITUTION = FieldMessageText.STRVAR_1 + 52
local BAG_QUANTITY_SUBSTITUTION_ALIAS = FieldMessageText.STRVAR_1 + 51
local BAG_SALE_TOTAL_SUBSTITUTION = FieldMessageText.STRVAR_1 + 55
local BAG_MOVE_SUBSTITUTION = FieldMessageText.STRVAR_1 + 6
-- The bank-40 cave-rule refusal addresses the buffered player name
-- through STRVAR_1 field 3.
local BAG_PLAYER_SUBSTITUTION = FieldMessageText.STRVAR_1 + 3

local function buildBagFinalize(results, romSha1)
  local Hashing = require("romdump.src.build.Hashing")
  -- Fact rows are zipped by role below; their sources are recipe-side
  -- only, so the builder passes empty paths.
  local function resultOf(name)
    return assert(results[name], "bag finalize needs adopted results for " .. name)
  end
  local assetDir = BagCache.assetDir()
  local function composeVisual(name, imageName)
    local metadata = resultOf(name)
    local visual = { image = assetDir .. "/" .. imageName .. ".g4im", width = metadata.width, height = metadata.height }
    assert(metadata.path == visual.image, "bag compose result path does not match its binding: " .. name)
    return visual
  end
  local function spriteVisual(name, imageName)
    local metadata = resultOf(name)
    local frame = metadata.frames[1]
    assert(frame ~= nil, "bag sprite result carries no frame: " .. name)
    local visual = { image = assetDir .. "/" .. imageName .. ".g4im", width = frame.width, height = frame.height }
    assert(frame.path == visual.image, "bag sprite result path does not match its binding: " .. name)
    if not frame.emptyCell and (frame.originX ~= 0 or frame.originY ~= 0) then
      visual.offset = { x = frame.originX, y = frame.originY }
    end
    return visual
  end
  local function selectionClip(name, stem)
    local metadata = resultOf(name)
    assert(
      metadata.playMode == "forward" or metadata.playMode == "reverse",
      "bag selection clip must be a one-shot animation: " .. name
    )
    local frames, totalTicks = {}, 0
    for index, frame in ipairs(metadata.frames) do
      assert(type(frame.duration) == "number" and frame.duration > 0, "bag clip frame timing is invalid: " .. name)
      local visual = {
        image = assetDir .. "/" .. stem .. "-" .. (index - 1) .. ".g4im",
        width = frame.width,
        height = frame.height,
        durationTicks = frame.duration,
      }
      assert(frame.path == visual.image, "bag clip frame path does not match its binding: " .. name)
      if not frame.emptyCell and (frame.originX ~= 0 or frame.originY ~= 0) then
        visual.offset = { x = frame.originX, y = frame.originY }
      end
      frames[index] = visual
      totalTicks = totalTicks + frame.duration
    end
    assert(#frames > 0, "bag clip carries no frames: " .. name)
    return { frames = frames, playback = "once", totalTicks = totalTicks }
  end
  -- Sequence-shape assertions the single-frame leaves cannot prove.
  local sequencesById = {}
  for _, sequence in ipairs(resultOf("bag.animation-metadata").sequences) do
    sequencesById[sequence.sequenceId] = sequence
  end
  local function assertSequenceFrames(selector, expected, what)
    local sequence = assert(sequencesById[selector.animation], "bag metadata lacks sequence for " .. what)
    assert(#sequence.frames == expected, "bag " .. what .. " sequence shape is not the audited one")
    return sequence
  end
  local spriteStates = BagSources.spriteStates
  for _, selector in ipairs(spriteStates.tabs.normal) do
    assertSequenceFrames(selector, 1, "tab")
  end
  assertSequenceFrames(spriteStates.actionFace, 1, "action face")
  assertSequenceFrames(spriteStates.quantity.confirm, 1, "quantity confirm")
  assertSequenceFrames(spriteStates.quantity.cancel, 1, "quantity cancel")
  assertSequenceFrames(spriteStates.cancelFace, 1, "cancel face")
  for _, key in ipairs({ "tabs", "items", "cancel", "actions" }) do
    assertSequenceFrames(spriteStates.focus[key], 1, "focus " .. key)
  end
  assertSequenceFrames(spriteStates.quantity.increment.normal, 1, "increment normal")
  assertSequenceFrames(spriteStates.quantity.decrement.normal, 1, "decrement normal")
  local incrementPressed = assertSequenceFrames(spriteStates.quantity.increment.pressed, 2, "increment pressed")
  local decrementPressed = assertSequenceFrames(spriteStates.quantity.decrement.pressed, 2, "decrement pressed")
  assert(
    incrementPressed.frames[1].duration > 0 and decrementPressed.frames[1].duration > 0,
    "bag pressed sequences carry no press duration"
  )
  assert(
    incrementPressed.frames[1].duration == decrementPressed.frames[1].duration,
    "bag quantity controls have mismatched press durations"
  )
  local cursorSequence =
    assert(sequencesById[BagSources.moveCursor.original.animation], "bag metadata lacks the cursor sequence")
  assert(#cursorSequence.frames >= 1, "bag cursor carries no frames")
  -- Semantic text lowering over the per-bank word streams.
  local entriesByBankId = {}
  for _, entry in ipairs(resultOf("bag.messages").entries) do
    entriesByBankId["10:" .. entry.id] = entry
  end
  for _, entry in ipairs(resultOf("bag.messages-40").entries) do
    entriesByBankId["40:" .. entry.id] = entry
  end
  local function tokensFor(selector, what)
    local bank = assert(selector.bank, "bag message selector names its bank: " .. what)
    local entry = assert(entriesByBankId[bank .. ":" .. selector.index], "bag message entry is absent: " .. what)
    return martTokenize(entry.tokens)
  end
  local function lowerLabel(selector, what)
    local parts = {}
    for _, token in ipairs(tokensFor(selector, what)) do
      if token.kind == "eos" then
        break
      elseif token.kind == "glyph" then
        parts[#parts + 1] = token.text
      elseif token.kind == "line_break" then
        parts[#parts + 1] = "\n"
      else
        error("bag label carries a non-display token: " .. what)
      end
    end
    local label = table.concat(parts)
    assert(label ~= "", "bag label has no display text: " .. what)
    return label
  end
  local function lowerTemplate(selector, what)
    local segments, pending = {}, {}
    local function flush()
      if #pending > 0 then
        segments[#segments + 1] = { kind = "text", value = table.concat(pending) }
        pending = {}
      end
    end
    for _, token in ipairs(tokensFor(selector, what)) do
      if token.kind == "eos" then
        break
      elseif token.kind == "glyph" then
        pending[#pending + 1] = token.text
      elseif token.kind == "line_break" or token.kind == "page_break" or token.kind == "prompt_break" then
        pending[#pending + 1] = "\n"
      elseif token.kind == "pause" or token.kind == "printer_callback" then
        -- Timed message waits are owned by the controller acknowledgement;
        -- they never split the surrounding printable text.
      elseif token.kind == "substitution" and token.control == BAG_MOVE_SUBSTITUTION then
        flush()
        segments[#segments + 1] = { kind = "move" }
      elseif token.kind == "substitution" and token.control == BAG_ITEM_SUBSTITUTION then
        flush()
        segments[#segments + 1] = { kind = "item" }
      elseif
        token.kind == "substitution"
        and (token.control == BAG_QUANTITY_SUBSTITUTION or token.control == BAG_QUANTITY_SUBSTITUTION_ALIAS)
      then
        flush()
        segments[#segments + 1] = { kind = "quantity" }
      elseif token.kind == "substitution" and token.control == BAG_SALE_TOTAL_SUBSTITUTION then
        flush()
        segments[#segments + 1] = { kind = "total" }
      elseif token.kind == "substitution" and token.control == BAG_PLAYER_SUBSTITUTION then
        flush()
        segments[#segments + 1] = { kind = "player" }
      else
        error("bag template carries an unsupported token: " .. what)
      end
    end
    flush()
    assert(#segments > 0, "bag template has no segments: " .. what)
    return { segments = segments }
  end
  local text = { actions = {} }
  for action, selector in pairs(BagSources.messages.actionLabels) do
    text.actions[action] = lowerLabel(selector, "label:" .. action)
  end
  text.movePrompt = lowerTemplate(BagSources.messages.templates.movePrompt, "template:movePrompt")
  text.tossConfirm = lowerTemplate(BagSources.messages.templates.tossConfirm, "template:tossConfirm")
  text.tossResult = lowerTemplate(BagSources.messages.templates.tossResult, "template:tossResult")
  text.selectedItem = lowerTemplate(BagSources.messages.templates.selectedItem, "template:selectedItem")
  text.tmBoot = lowerTemplate(BagSources.messages.templates.tmBoot, "template:tmBoot")
  text.hmBoot = lowerTemplate(BagSources.messages.templates.hmBoot, "template:hmBoot")
  text.teachConfirm = lowerTemplate(BagSources.messages.templates.teachConfirm, "template:teachConfirm")
  text.berryPotsCannotChoose =
    lowerTemplate(BagSources.messages.templates.berryPotsCannotChoose, "template:berryPotsCannotChoose")
  text.escapeRopeHaveFollower =
    lowerTemplate(BagSources.messages.templates.escapeRopeHaveFollower, "template:escapeRopeHaveFollower")
  text.escapeRopeNotNow = lowerTemplate(BagSources.messages.templates.escapeRopeNotNow, "template:escapeRopeNotNow")
  text.escapeRopeNotHere = lowerTemplate(BagSources.messages.templates.escapeRopeNotHere, "template:escapeRopeNotHere")
  local saleMessages = {
    notSellable = lowerTemplate(BagSources.messages.templates.saleNotSellable, "template:saleNotSellable"),
    quantity = lowerTemplate(BagSources.messages.templates.saleQuantity, "template:saleQuantity"),
    offer = lowerTemplate(BagSources.messages.templates.saleOffer, "template:saleOffer"),
    result = lowerTemplate(BagSources.messages.templates.saleResult, "template:saleResult"),
  }
  local saleLabels = {
    money = lowerLabel(BagSources.messages.saleLabels.money, "sale-label:money"),
    sell = lowerLabel(BagSources.messages.saleLabels.sell, "sale-label:sell"),
  }
  local moveSummaryLabels = {}
  for key, selector in pairs(BagSources.moveSummary.messages) do
    moveSummaryLabels[key] = lowerLabel(selector, "move-summary-label:" .. key)
  end
  -- Hero descriptors: strip the projection identity the bag contract
  -- never carried, then validate through the owning model contract.
  local function heroDescriptor(gender)
    local metadata = resultOf("bag.hero-" .. gender)
    local descriptor = martCopy(metadata.descriptor)
    assert(type(descriptor) == "table", "bag hero descriptor is absent: " .. gender)
    descriptor.key = nil
    descriptor.memberId = nil
    local ok, err = pcall(ModelAsset.validate, descriptor)
    assert(ok, "bag hero descriptor is invalid: " .. gender .. ": " .. tostring(err))
    return descriptor
  end
  local geometry = BagPresentationCompiler.compileGeometry(BagSources)
  local states = BagPresentationCompiler.compileStates(BagSources)
  local materials = BagPresentationCompiler.compileMaterials(BagSources)
  local function modelUnits(raw)
    return raw / 16
  end
  local function normalizeEdgeColors(words)
    assert(type(words) == "table" and #words == 8, "bag hero edge facts carry no eight-entry table")
    local out = {}
    for index, word in ipairs(words) do
      assert(
        type(word) == "number" and word % 1 == 0 and word >= 0 and word <= 0x7FFF,
        "bag hero edge entry is not an RGB555 word"
      )
      out[index] = { r = word % 32, g = math.floor(word / 32) % 32, b = math.floor(word / 1024) % 32 }
    end
    return out
  end
  local function normalizeFramingRecord(raw)
    for _, field in ipairs({ "angleX", "angleY", "distance", "modelY" }) do
      assert(type(raw[field]) == "number" and raw[field] % 1 == 0, "bag hero framing record is malformed")
    end
    return {
      angleXDegrees = raw.angleX / 65536 * 360,
      angleYDegrees = raw.angleY / 65536 * 360,
      distance = modelUnits(raw.distance / 4096),
      modelY = modelUnits(raw.modelY / 4096),
    }
  end
  local function compileFraming()
    local facts = BagSources.presentation.framing
    assert(facts.transitionTicks == 7, "bag hero framing transition duration is not the audited seven ticks")
    local baseline, byGender = {}, {}
    for _, gender in ipairs({ "male", "female" }) do
      local records = facts[gender]
      assert(type(records) == "table" and #records == 9, "bag hero framing carries incomplete gender records")
      baseline[gender] = normalizeFramingRecord(records[1])
      local pockets = {}
      for index, state in ipairs(BagSources.hero.states) do
        pockets[state.pocket] = normalizeFramingRecord(records[index + 1])
      end
      byGender[gender] = pockets
    end
    return { transitionTicks = 7, baseline = baseline, byGender = byGender }
  end
  local presentation = BagSources.presentation
  local function upperVisual(role)
    return composeVisual("bag." .. role, role)
  end
  local backgrounds = {
    saleOverlay = {},
    actionOverlay = {},
    quantityOverlay = {},
    move = {},
    moveMarker = { images = {}, rects = geometry.moveMarkerRects },
    browse = {},
    browseCells = geometry.browseCellRects,
  }
  for _, state in ipairs(BagSources.hero.states) do
    local pocket = state.pocket
    backgrounds.saleOverlay[pocket] =
      composeVisual("bag.overlay-sale-" .. pocket, "background-sale-quantity-" .. pocket)
    backgrounds.actionOverlay[pocket] =
      composeVisual("bag.overlay-action-" .. pocket, "background-action-overlay-" .. pocket)
    backgrounds.quantityOverlay[pocket] =
      composeVisual("bag.overlay-quantity-" .. pocket, "background-quantity-overlay-" .. pocket)
    local counts = {}
    for count = 0, 4 do
      counts[count] =
        composeVisual("bag.move-" .. pocket .. "-" .. count, "background-move-" .. pocket .. "-count-" .. count)
    end
    counts[5] = counts[0]
    counts[6] = counts[0]
    backgrounds.move[pocket] = counts
    backgrounds.moveMarker.images[pocket] = {
      low = composeVisual("bag.move-marker-" .. pocket .. "-low", "move-marker-" .. pocket .. "-low"),
      high = composeVisual("bag.move-marker-" .. pocket .. "-high", "move-marker-" .. pocket .. "-high"),
    }
    local rows = {}
    for row = 0, 2 do
      rows[row + 1] =
        composeVisual("bag.browse-row-" .. pocket .. "-" .. row, "background-browse-row-" .. pocket .. "-" .. row)
    end
    backgrounds.browse[pocket] = {
      base = composeVisual("bag.browse-base-" .. pocket, "background-browse-base-" .. pocket),
      rows = rows,
    }
  end
  local strips = {}
  local singlePocketStrips = {}
  for _, state in ipairs(BagSources.hero.states) do
    strips[state.pocket] = composeVisual("bag.tabs-" .. state.pocket, "tabs-" .. state.pocket)
    if state.pocket == "items" or state.pocket == "berries" then
      singlePocketStrips[state.pocket] =
        composeVisual("bag.tabs-single-" .. state.pocket, "tabs-single-" .. state.pocket)
    end
  end
  local actionFace = spriteVisual("bag.sprite-action-face", "action-face-frame-1")
  local quantityConfirm = spriteVisual("bag.sprite-quantity-confirm", "quantity-confirm-frame-1")
  local quantityCancel = spriteVisual("bag.sprite-quantity-cancel", "quantity-cancel-frame-1")
  local increment = {
    normal = spriteVisual("bag.sprite-quantity-increment-normal", "quantity-increment-normal"),
    pressed = spriteVisual("bag.sprite-quantity-increment-pressed", "quantity-increment-pressed"),
  }
  local decrement = {
    normal = spriteVisual("bag.sprite-quantity-decrement-normal", "quantity-decrement-normal"),
    pressed = spriteVisual("bag.sprite-quantity-decrement-pressed", "quantity-decrement-pressed"),
  }
  local pressTicks = incrementPressed.frames[1].duration
  local tossTemplate = BagSources.tossPrompt
  assert(tossTemplate.shapeParam == 0 and tossTemplate.initialCursorPos == 0, "bag toss prompt is unsupported")
  local manifest = {
    schema = BagCache.SCHEMA,
    logicalSize = { width = 256, height = 192 },
    hero = {
      background = {
        male = upperVisual("upper-backdrop-male"),
        female = upperVisual("upper-backdrop-female"),
      },
      description = {
        frame = { image = upperVisual("upper-base").image, rect = geometry.descriptionFrame },
        textRect = geometry.descriptionText,
      },
      moveSummary = {
        labels = moveSummaryLabels,
        text = martCopy(BagSources.moveSummary.text),
        typeCenter = martCopy(BagSources.moveSummary.typeCenter),
        categoryCenter = martCopy(BagSources.moveSummary.categoryCenter),
        background = upperVisual("upper-alternate"),
      },
      model = { male = heroDescriptor("male"), female = heroDescriptor("female") },
      animations = {
        states = states,
        material = { male = "bag.male.material", female = "bag.female.material" },
      },
      presentation = {
        camera = {
          target = {
            x = modelUnits(presentation.camera.target.x),
            y = modelUnits(presentation.camera.target.y),
            z = modelUnits(presentation.camera.target.z),
          },
          distance = modelUnits(presentation.camera.distance),
          angleXDegrees = presentation.camera.angleXDegrees,
          angleYDegrees = presentation.camera.angleYDegrees,
          perspectiveType = presentation.camera.perspectiveType,
          perspectiveAngle = presentation.camera.perspectiveAngle,
          clipNear = modelUnits(presentation.camera.clipNear),
          clipFar = modelUnits(presentation.camera.clipFar),
        },
        transform = {
          translation = {
            x = modelUnits(presentation.transform.translation.x),
            y = modelUnits(presentation.transform.translation.y),
            z = modelUnits(presentation.transform.translation.z),
          },
          rotation = martCopy(presentation.transform.rotation),
          scale = martCopy(presentation.transform.scale),
        },
        lights = martCopy(presentation.lights),
        materials = materials,
        framing = compileFraming(),
        edgeColors = normalizeEdgeColors(presentation.edgeColors),
      },
    },
    interactive = {
      backgrounds = backgrounds,
      pocketTabs = { rects = geometry.tabs, strips = strips, singlePocketStrips = singlePocketStrips },
      itemSlots = {
        slots = geometry.slots,
        registration = {
          slot1 = composeVisual("bag.registration-slot-1", "registration-slot-1"),
          slot2 = composeVisual("bag.registration-slot-2", "registration-slot-2"),
          offset = martCopy(BagSources.registration.offset),
        },
      },
      focus = {
        tabs = { visual = spriteVisual("bag.sprite-focus-tabs", "focus-tabs-frame-1"), targets = geometry.focus.tabs },
        items = {
          visual = spriteVisual("bag.sprite-focus-items", "focus-items-frame-1"),
          targets = geometry.focus.items,
        },
        cancel = {
          visual = spriteVisual("bag.sprite-focus-cancel", "focus-cancel-frame-1"),
          target = geometry.focus.cancel,
        },
        actions = {
          visual = spriteVisual("bag.sprite-focus-actions", "focus-actions-frame-1"),
          targets = geometry.focus.actions,
        },
      },
      pageIndicator = geometry.pageIndicator,
      pageArrows = {
        previous = {
          visual = spriteVisual("bag.sprite-page-arrow-previous", "page-arrow-previous-frame-1"),
          center = geometry.pageArrows.previous.center,
          hitRect = geometry.pageArrows.previous.hitRect,
        },
        next = {
          visual = spriteVisual("bag.sprite-page-arrow-next", "page-arrow-next-frame-1"),
          center = geometry.pageArrows.next.center,
          hitRect = geometry.pageArrows.next.hitRect,
        },
      },
      cancel = geometry.cancel,
      text = text,
      sale = {
        pressTicks = geometry.sale.pressTicks,
        digits = geometry.sale.digits,
        controls = geometry.sale.controls,
        confirm = {
          visual = quantityConfirm,
          center = geometry.sale.confirm.center,
          hitRect = geometry.sale.confirm.hitRect,
          labelAt = geometry.sale.confirm.labelAt,
        },
        cancel = {
          visual = quantityCancel,
          center = geometry.sale.cancel.center,
          hitRect = geometry.sale.cancel.hitRect,
          labelAt = geometry.sale.cancel.labelAt,
        },
        selectedItem = geometry.sale.selectedItem,
        money = geometry.sale.money,
        moneyLabelAt = geometry.sale.moneyLabelAt,
        labels = { money = saleLabels.money, sell = saleLabels.sell },
        total = geometry.sale.total,
        compactPrompt = geometry.sale.compactPrompt,
        messages = saleMessages,
      },
      selectionEntry = selectionClip("bag.clip-selection-entry", "selection-entry"),
      feedback = {
        totalTicks = BagSources.feedback.totalTicks,
        actionFace = {
          normal = actionFace,
          selected = spriteVisual("bag.sprite-action-face-selected", "action-face-selected-frame-1"),
        },
        cancelFace = {
          normal = spriteVisual("bag.sprite-cancel-face-selected-base", "cancel-face-selected-base-frame-1"),
          selected = spriteVisual("bag.sprite-cancel-face-selected", "cancel-face-selected-frame-1"),
        },
        quantityConfirm = {
          normal = quantityConfirm,
          selected = spriteVisual("bag.sprite-quantity-confirm-selected", "quantity-confirm-selected-frame-1"),
        },
        quantityCancel = {
          normal = quantityCancel,
          selected = spriteVisual("bag.sprite-quantity-cancel-selected", "quantity-cancel-selected-frame-1"),
        },
      },
      moveTransition = {
        unchanged = selectionClip("bag.clip-move-unchanged", "move-unchanged"),
        changed = selectionClip("bag.clip-move-changed", "move-changed"),
      },
      moveCursor = {
        original = spriteVisual("bag.sprite-move-cursor-original", "move-cursor-original-frame-1"),
        candidate = spriteVisual("bag.sprite-move-cursor-candidate", "move-cursor-candidate-frame-1"),
      },
      overlays = {
        actionMenu = { face = actionFace, slots = geometry.actionSlots },
        quantity = {
          digits = geometry.quantityDigits,
          controls = geometry.quantityControls,
          visuals = { increment = increment, decrement = decrement },
          pressTicks = pressTicks,
          confirm = {
            visual = quantityConfirm,
            center = geometry.quantityConfirm.center,
            hitRect = geometry.quantityConfirm.hitRect,
            labelAt = geometry.quantityConfirm.labelAt,
          },
          cancel = {
            visual = quantityCancel,
            center = geometry.focus.cancel,
            labelAt = geometry.quantityCancelLabelAt,
          },
          cancelHitRect = geometry.quantityCancelHitRect,
        },
        descriptionFallback = { frame = geometry.descriptionFrame, textRect = geometry.descriptionText },
        tossPrompt = {
          x = tossTemplate.x * 8,
          y = tossTemplate.y * 8,
          shape = "compact",
          initialSelection = "yes",
        },
        selectedItem = {
          iconCenter = martCopy(BagSources.selectedItem.iconCenter),
          textRect = martCopy(BagSources.selectedItem.textRect),
          nameAt = martCopy(BagSources.selectedItem.nameAt),
          quantityAt = martCopy(BagSources.selectedItem.quantityAt),
        },
        messages = {
          selected = { contentRect = martCopy(BagSources.lowerMessages.selected.contentRect) },
          modal = { contentRect = martCopy(BagSources.lowerMessages.modal.contentRect) },
          wide = { contentRect = martCopy(BagSources.lowerMessages.wide.contentRect) },
        },
      },
    },
  }
  local ok, err = pcall(BagAssetSchema.assertManifest, manifest)
  assert(ok, "compiled bag manifest is invalid: " .. tostring(err))
  local factByRole = {}
  for _, fact in ipairs(resultOf("bag.source-facts").facts) do
    factByRole[fact.role] = fact.sha1
  end
  local dependencies = {
    {
      name = "assetContract",
      sha1 = BagCache.FORMAT .. ":" .. BagCache.SCHEMA .. ":" .. ModelAsset.SCHEMA,
    },
  }
  for _, row in ipairs(bagFactSelections("", "", "")) do
    local dependency =
      { name = row.depName, sha1 = assert(factByRole[row.role], "bag source fact is absent: " .. row.role) }
    if row.depRole ~= nil then
      dependency.role = row.depRole
    end
    dependencies[#dependencies + 1] = dependency
  end
  local dependencyRecord = {
    cacheFormat = BagCache.FORMAT,
    schema = BagCache.SCHEMA,
    modelSchema = ModelAsset.SCHEMA,
    versionRomSha1 = romSha1,
    source = martCopy(BagSources.provenance),
    selection = {
      archive = martCopy(BagSources.archive),
      moveSummary = martCopy(BagSources.moveSummary),
      screens = martCopy(BagSources.screens),
      chars = martCopy(BagSources.chars),
      palettes = martCopy(BagSources.palettes),
      sprites = martCopy(BagSources.sprites),
      spriteStates = martCopy(BagSources.spriteStates),
      tabPaletteState = martCopy(BagSources.tabPaletteState),
      focusTargets = martCopy(BagSources.focusTargets),
      itemIconCenters = martCopy(BagSources.itemIconCenters),
      lowerLayers = martCopy(BagSources.lowerLayers),
      browseCountBlocks = martCopy(BagSources.browseCountBlocks),
      moveCountBlocks = martCopy(BagSources.moveCountBlocks),
      moveOriginRows = martCopy(BagSources.moveOriginRows),
      moveMarkerBands = martCopy(BagSources.moveMarkerBands),
      moveTransition = martCopy(BagSources.moveTransition),
      moveCursor = martCopy(BagSources.moveCursor),
      selectedItem = martCopy(BagSources.selectedItem),
      lowerMessages = martCopy(BagSources.lowerMessages),
      feedback = martCopy(BagSources.feedback),
      hero = martCopy(BagSources.hero),
      messages = martCopy(BagSources.messages),
      tossPrompt = martCopy(BagSources.tossPrompt),
      registration = martCopy(BagSources.registration),
    },
    presentation = martCopy(BagSources.presentation),
    geometry = martCopy(BagSources.geometry),
    dependencies = dependencies,
  }
  local marker = BagCache.marker(romSha1, Hashing.hashLua(dependencyRecord))
  local references, seenReferences = {}, {}
  for _, path in ipairs(BagCache.referencedPaths(manifest)) do
    if not seenReferences[path] then
      seenReferences[path] = true
      references[#references + 1] = path
    end
  end
  table.sort(references)
  return {
    records = {
      { role = "manifest", kind = "lua", value = manifest },
      { role = "marker", kind = "bytes", value = marker },
      { role = "provenance", kind = "lua", value = dependencyRecord },
    },
    references = references,
  }
end

-- The leaf inventory the plan must request is exactly the families this
-- recipe declares, so the two can never drift apart again.
---@param version table<string, unknown> game version record
---@return string[] declared leaf family names in declaration order
local function bagLeafNames(version)
  local names = {}
  for _, family in ipairs(bagFamilies(version)) do
    -- The emit.bundle root family "bag" finalizes these leaves; it is
    -- not its own leaf (the plan prerequisites would self-reference).
    if family.name ~= "bag" then
      names[#names + 1] = family.name
    end
  end
  return names
end

return {
  families = bagFamilies,
  leafNames = bagLeafNames,
  buildBagFinalize = buildBagFinalize,
}
