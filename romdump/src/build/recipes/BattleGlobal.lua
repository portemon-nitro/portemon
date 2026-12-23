-- Battle-presentation global recipe: grouped leaves over the shared
-- lower-screen/scene/message sources plus the emit.bundle root whose
-- finalize builder assembles the singleton manifest, provenance, and
-- marker from the adopted leaf projections. Selection tables live in
-- BattlePresentationSources; format mechanics stay in native ops.

local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local BattlePresentationSources = require("romdump.src.config.BattlePresentationSources")
local FieldMessages = require("romdump.src.config.FieldMessages")
local HgssArchives = require("romdump.src.config.HgssArchives")
local MonSources = require("romdump.src.config.MonSources")
local charmap = require("romdump.src.catalog.hgss.charmap")

local Sources = BattlePresentationSources
local ROLES = Sources.ROLES
local LOWER = Sources.LOWER_NARC
local SCENE = Sources.SCENE_NARC

local BattleGlobal = {}

local function sortedKeys(tree)
  local keys = {}
  for key in pairs(tree) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  return keys
end

local function charmapRecords()
  local glyphs = {}
  for code, text in pairs(charmap.glyphs) do
    glyphs[#glyphs + 1] = { code = code, text = text }
  end
  table.sort(glyphs, function(left, right)
    return left.code < right.code
  end)
  local controls = {}
  for code, name in pairs(charmap.controlNames) do
    controls[#controls + 1] = { code = code, name = name }
  end
  table.sort(controls, function(left, right)
    return left.code < right.code
  end)
  return glyphs, controls
end

local function rectRegion(rect)
  return {
    x = rect.left,
    y = rect.top,
    widthTiles = rect.right - rect.left + 1,
    heightTiles = rect.bottom - rect.top + 1,
  }
end

local function rectOffsetEdits(rect, offset, columns)
  local edits = {}
  if offset == 0 then
    return edits
  end
  for tileY = rect.top, rect.bottom do
    for tileX = rect.left, rect.right do
      edits[#edits + 1] = { index = tileY * columns + tileX, addOffset = offset }
    end
  end
  return edits
end

-- Menu compositions in oracle compile order: role members, staged
-- slice names, and feedback keys.
local MENU_GROUPS = {
  {
    groupKey = "command",
    members = ROLES.commandScreens,
    names = { "menu-command-1", "menu-command-2", "menu-command-3" },
    feedbackKey = "command",
  },
  {
    groupKey = "moves",
    members = ROLES.fightScreens,
    names = { "menu-fight-1", "menu-fight-2" },
    feedbackKey = "moves",
  },
  {
    groupKey = "target",
    members = ROLES.targetScreens,
    names = { "menu-target-1", "menu-target-2", "menu-target-3" },
    feedbackKey = "target",
  },
  {
    groupKey = "twoOption",
    members = ROLES.twoOptionScreens,
    names = { "menu-two-option-1", "menu-two-option-2" },
    feedbackKey = "twoOption",
  },
}

local function menuTilemapKey(name)
  return "menu/tilemap/" .. name:sub(#"menu-" + 1):gsub("-", "/")
end

local function literalValue(value)
  local valueType = type(value)
  if valueType == "boolean" or valueType == "number" or valueType == "string" then
    return { kind = valueType, value = value }
  end
  assert(valueType == "table", "battle-global literal contains an unsupported value")
  local keys = {}
  for key in pairs(value) do
    assert(type(key) == "number" or type(key) == "string", "battle-global literal has an unsupported key")
    keys[#keys + 1] = key
  end
  table.sort(keys, function(left, right)
    if type(left) ~= type(right) then
      return type(left) == "number"
    end
    return left < right
  end)
  local entries = {}
  for _, key in ipairs(keys) do
    local keyType = type(key)
    entries[#entries + 1] = {
      key = { kind = keyType, value = key },
      value = literalValue(value[key]),
    }
  end
  return { kind = "table", entries = entries }
end

function BattleGlobal.families(version)
  local function archivePath(symbol)
    return HgssArchives.resolve(symbol, version.id).path
  end
  local function member(archiveSymbol, memberId)
    return { kind = "narc_member", path = archivePath(archiveSymbol), memberId = memberId, lz10 = "auto" }
  end
  local function romFile(symbol)
    return { kind = "rom_file", path = archivePath(symbol) }
  end
  local function imageFile(name)
    return { kind = "file", path = BattlePresentationCache.globalImagePath(name) }
  end
  local function sourceIndexFile(name)
    return { kind = "file", path = BattlePresentationCache.globalSourceIndexPath(name) }
  end
  local function rendersKeyBinding(suffix)
    return { kind = "key", directory = BattlePresentationCache.assetDir() .. "/", suffix = suffix }
  end

  local families = {}
  local leafNames = {}
  local function addLeaf(family)
    families[#families + 1] = family
    leafNames[#leafNames + 1] = family.name
    return family
  end

  -- Shared lower strip: the first LOWER_USED_TILES of the shared lower
  -- characters in one row through the base lower palette.
  do
    local entries = {}
    for index = 0, Sources.LOWER_USED_TILES - 1 do
      entries[#entries + 1] = { sourceIndex = index, destX = index, destY = 0 }
    end
    addLeaf({
      name = "battle-global.lower-strip",
      operation = "nitro.g2d.tiles",
      sources = {
        character = member(LOWER, ROLES.lowerChars),
        palette = member(LOWER, ROLES.lowerPalette),
      },
      parameters = {
        widthTiles = Sources.LOWER_USED_TILES,
        heightTiles = 1,
        entries = entries,
        pixelsSha1 = true,
      },
      outputs = { image = imageFile("lower-chars") },
      size = "normal",
    })
  end
  addLeaf({
    name = "battle-global.lower-palette",
    operation = "nitro.g2d.palette",
    sources = { palette = member(LOWER, ROLES.lowerPalette) },
    parameters = { banks = { 0 }, allEntries = true },
    outputs = {},
    size = "normal",
  })
  -- Pokepic shadow atlas through the scanned-surface unscan form.
  do
    local regions = {}
    for _, region in ipairs(Sources.POKE_SHADOW.regions) do
      regions[#regions + 1] = { x = region.x, y = region.y, width = region.width, height = region.height }
    end
    addLeaf({
      name = "battle-global.shadow",
      operation = "nitro.g2d.tiles",
      sources = {
        character = member(Sources.POKE_SHADOW.archive, Sources.POKE_SHADOW.characterMember),
        palette = member(Sources.POKE_SHADOW.archive, Sources.POKE_SHADOW.paletteMember),
      },
      parameters = {
        pixelsSha1 = true,
        shadowUnscan = {
          textureWidth = Sources.POKE_SHADOW.textureWidth,
          textureHeight = Sources.POKE_SHADOW.textureHeight,
          textureRowBytes = Sources.POKE_SHADOW.textureRowBytes,
          sourceRowBytes = Sources.POKE_SHADOW.sourceRowBytes,
          sourceRows = Sources.POKE_SHADOW.sourceRows,
          copiedRowBytes = Sources.POKE_SHADOW.copiedRowBytes,
          textureOriginByteOffset = Sources.POKE_SHADOW.textureOriginByteOffset,
          regions = regions,
        },
      },
      outputs = { image = imageFile("pokepic-shadow") },
      size = "normal",
    })
  end
  -- Menu pulse mask: the pulse screen rendered through the mask-entry
  -- derivation (palette entry 2 white, everything else black).
  addLeaf({
    name = "battle-global.pulse",
    operation = "nitro.g2d.screen",
    sources = {
      character = member(LOWER, ROLES.lowerChars),
      palette = member(LOWER, ROLES.lowerPalette),
      screen = member(LOWER, Sources.MENU_PULSE_SCREEN),
    },
    parameters = { transparentZero = true, backdrop = false, maskEntry = 1 },
    outputs = {
      image = imageFile("menu-pulse-screen"),
      mask = { kind = "file", path = BattlePresentationCache.globalImagePath("menu-pulse-mask") },
    },
    size = "normal",
  })

  -- The frame screen stages cleared over every target button; each
  -- hit button draws its own frame back over the cleared rectangle.
  local function targetClearEdits()
    local edits = {}
    local buttonSource = Sources.TARGET_BUTTONS
    for _, button in ipairs(buttonSource.empty) do
      for tileY = button.top, button.bottom do
        for tileX = button.left, button.right do
          edits[#edits + 1] = {
            index = tileY * 32 + tileX,
            tile = buttonSource.clearTile,
            palette = 0,
            flipH = false,
            flipV = false,
          }
        end
      end
    end
    return edits
  end

  -- Menus: one grouped multi-render job over every composition screen
  -- and feedback patch, each with its identity source-index sidecar.
  do
    local renders = {}
    for _, group in ipairs(MENU_GROUPS) do
      for index, memberId in ipairs(group.members) do
        renders[#renders + 1] = {
          key = group.names[index],
          screen = member(LOWER, memberId),
          sourceIndex = { paletteBase = 0 },
        }
      end
      local feedback = Sources.MENU_FEEDBACK[group.feedbackKey]
      if feedback ~= nil then
        local screenMember = group.members[feedback.screenIndex]
        local screenName = group.names[feedback.screenIndex]
        for _, button in ipairs(feedback.buttons) do
          local stateKeys = {}
          for state in pairs(feedback.states) do
            stateKeys[#stateKeys + 1] = state
          end
          table.sort(stateKeys)
          for _, state in ipairs(stateKeys) do
            local offset = feedback.states[state]
            renders[#renders + 1] = {
              key = screenName .. "-" .. button.id:gsub("[^%w]+", "-"):gsub("%-+$", "") .. "-" .. state,
              screen = member(LOWER, screenMember),
              edits = rectOffsetEdits(button, offset, 32),
              region = rectRegion(button),
              sourceIndex = { paletteBase = 0 },
            }
          end
        end
      end
      if group.groupKey == "target" then
        local buttonSource = Sources.TARGET_BUTTONS
        local frameName = group.names[buttonSource.frameScreenIndex]
        renders[#renders + 1] = {
          key = frameName .. "-cleared",
          screen = member(LOWER, group.members[buttonSource.frameScreenIndex]),
          edits = targetClearEdits(),
          sourceIndex = { paletteBase = 0 },
        }
        for _, button in ipairs(buttonSource.empty) do
          local slug = button.id:gsub("[^%w]+", "-")
          renders[#renders + 1] = {
            key = "menu-target-empty-" .. slug,
            screen = member(LOWER, group.members[buttonSource.buttonScreenIndex]),
            region = rectRegion(button),
            paletteOverlay = member(LOWER, ROLES.lowerPalette),
            paletteLoads = {
              { source = buttonSource.emptyBank * 16, colors = 16, dest = button.bank * 16 },
            },
            sourceIndex = { paletteBase = 0 },
          }
          renders[#renders + 1] = {
            key = "menu-target-frame-" .. slug,
            screen = member(LOWER, group.members[buttonSource.frameScreenIndex]),
            region = rectRegion(button),
            sourceIndex = { paletteBase = 0 },
          }
        end
        for _, link in ipairs(buttonSource.links) do
          renders[#renders + 1] = {
            key = "menu-target-link-" .. link.id:gsub("[^%w]+", "-"),
            screen = member(LOWER, group.members[buttonSource.frameScreenIndex]),
            edits = rectOffsetEdits(link, buttonSource.linkTile, 32),
            region = rectRegion(link),
            sourceIndex = { paletteBase = 0 },
          }
        end
      end
    end
    addLeaf({
      name = "battle-global.menus",
      operation = "nitro.g2d.screen",
      sources = {
        character = member(LOWER, ROLES.lowerChars),
        palette = member(LOWER, ROLES.lowerPalette),
        screen = member(LOWER, MENU_GROUPS[1].members[1]),
      },
      parameters = { transparentZero = true, backdrop = false, renders = renders },
      outputs = {
        renders = rendersKeyBinding(".g4im"),
        sourceIndices = rendersKeyBinding(".source-index.rgba8"),
      },
      size = "heavy",
    })
  end

  -- Background variants: every menu screen re-rendered through each
  -- background's base and touch lower palettes, deduplicated by raster
  -- exactly like the oracle staging.
  do
    local renders = {}
    for _, group in ipairs(MENU_GROUPS) do
      for index, memberId in ipairs(group.members) do
        local name = group.names[index]
        for backgroundId = 0, 17 do
          local background = Sources.BACKGROUNDS[backgroundId + 1]
          local dashed = background:gsub("_", "-")
          local clearedEdits = group.groupKey == "target"
              and index == Sources.TARGET_BUTTONS.frameScreenIndex
              and targetClearEdits()
            or nil
          renders[#renders + 1] = {
            key = name .. "-" .. dashed,
            screen = member(LOWER, memberId),
            edits = clearedEdits,
            paletteOverlay = member(LOWER, Sources.lowerBasePaletteMember(backgroundId)),
            paletteLoads = { { source = 0, colors = 16, dest = 0, fromAlternate = true } },
          }
          renders[#renders + 1] = {
            key = name .. "-touch-" .. dashed,
            screen = member(LOWER, memberId),
            edits = clearedEdits,
            paletteOverlay = member(LOWER, Sources.lowerTouchPaletteMember(backgroundId)),
            paletteLoads = { { source = 8, colors = 8, dest = 8, fromAlternate = true } },
          }
        end
      end
    end
    addLeaf({
      name = "battle-global.variants",
      operation = "nitro.g2d.screen",
      sources = {
        character = member(LOWER, ROLES.lowerChars),
        palette = member(LOWER, ROLES.lowerPalette),
        screen = member(LOWER, MENU_GROUPS[1].members[1]),
      },
      parameters = {
        transparentZero = true,
        backdrop = false,
        renders = renders,
        dedupeRenders = true,
      },
      outputs = { renders = rendersKeyBinding(".g4im") },
      size = "heavy",
    })
  end

  -- Move-type buttons: every slot re-rendered per type palette in its
  -- bank (normal and pressed), plus the blank empty-slot button. The
  -- type palettes resolve through the overlay scan inside the job.
  do
    local buttonSource = Sources.MOVE_BUTTONS
    local feedback = Sources.MENU_FEEDBACK.moves
    local fightScreen = ROLES.fightScreens[1]
    local typeOrder = {}
    for typeId = 0, buttonSource.typePalettes.count - 1 do
      typeOrder[#typeOrder + 1] = { typeIndex = typeId, typeKey = MonSources.typeKeys[typeId] }
    end
    local renders = {}
    for slot = 0, 3 do
      local button = feedback.buttons[slot + 1]
      local bank = buttonSource.firstBank + slot
      for _, typeRow in ipairs(typeOrder) do
        for _, stateRow in ipairs({ { "normal", 0 }, { "pressed", feedback.states.pressed } }) do
          local state, offset = stateRow[1], stateRow[2]
          renders[#renders + 1] = {
            key = "menu-fight-move-" .. slot .. "-" .. typeRow.typeKey .. "-" .. state,
            edits = rectOffsetEdits(button, offset, 32),
            region = rectRegion(button),
            bankPalette = { typeIndex = typeRow.typeIndex, bank = bank },
            sourceIndex = { paletteBase = 0 },
          }
        end
      end
      local empty = buttonSource.empty[slot + 1]
      renders[#renders + 1] = {
        key = "menu-fight-move-" .. slot .. "-empty",
        edits = rectOffsetEdits(empty, empty.offset, 32),
        region = rectRegion(button),
        paletteLoads = { { source = buttonSource.emptyBank * 16, colors = 16, dest = bank * 16 } },
        sourceIndex = { paletteBase = 0 },
      }
    end
    addLeaf({
      name = "battle-global.move-buttons",
      operation = "nitro.g2d.screen",
      sources = {
        character = member(LOWER, ROLES.lowerChars),
        palette = member(LOWER, ROLES.lowerPalette),
        screen = member(LOWER, fightScreen),
      },
      parameters = {
        transparentZero = true,
        backdrop = false,
        renders = renders,
        overlayPaletteScan = {
          cpu = buttonSource.typePalettes.cpu,
          overlayId = buttonSource.typePalettes.overlayId,
          count = buttonSource.typePalettes.count,
        },
      },
      outputs = {
        renders = rendersKeyBinding(".g4im"),
        sourceIndices = rendersKeyBinding(".source-index.rgba8"),
      },
      size = "heavy",
    })
  end

  -- HUD triples: one tile-strip leaf (with appended health-box
  -- components/digits where staged) and one animation-metadata leaf
  -- per triple; cells arrive through the grouped catalog leaf below.
  local hudMainBase = Sources.MAIN_OBJ_PALETTE_BASE.hud
  local subObjLowerBase = 3 * 16
  local subObjCursorBase = subObjLowerBase + 112
  local hudSpecs = {
    {
      name = "hud-player",
      role = ROLES.playerHud,
      paletteMember = ROLES.hudPalette,
      image = "hud-player-chars",
      appends = true,
      sourceBase = hudMainBase,
      mainObj = true,
    },
    {
      name = "hud-enemy",
      role = ROLES.enemyHud,
      paletteMember = ROLES.hudPalette,
      image = "hud-enemy-chars",
      appends = true,
      sourceBase = hudMainBase,
      mainObj = true,
    },
    {
      name = "hud-doubles-player-left",
      role = ROLES.playerHudDoubleLeft,
      paletteMember = ROLES.hudPalette,
      image = "hud-doubles-player-left-chars",
      appends = true,
      sourceBase = hudMainBase,
      mainObj = true,
    },
    {
      name = "hud-doubles-player-right",
      role = ROLES.playerHudDoubleRight,
      paletteMember = ROLES.hudPalette,
      image = "hud-doubles-player-right-chars",
      appends = true,
      sourceBase = hudMainBase,
      mainObj = true,
    },
    {
      name = "hud-doubles-enemy-left",
      role = ROLES.enemyHudDoubleLeft,
      paletteMember = ROLES.hudPalette,
      image = "hud-doubles-enemy-left-chars",
      appends = true,
      sourceBase = hudMainBase,
      mainObj = true,
    },
    {
      name = "hud-doubles-enemy-right",
      role = ROLES.enemyHudDoubleRight,
      paletteMember = ROLES.hudPalette,
      image = "hud-doubles-enemy-right-chars",
      appends = true,
      sourceBase = hudMainBase,
      mainObj = true,
    },
    {
      name = "hud-safari",
      role = ROLES.safariHud,
      paletteMember = ROLES.safariHudPalette,
      image = "hud-safari-chars",
      sourceBase = Sources.MAIN_OBJ_PALETTE_BASE.safariHud,
      mainObj = true,
    },
    {
      name = "arrow",
      role = ROLES.arrow,
      paletteMember = ROLES.lowerObjPalette,
      image = "arrow-chars",
    },
    {
      name = "cursor",
      role = ROLES.cursor,
      paletteMember = ROLES.cursorPalette,
      image = "cursor-chars",
      sourceBase = subObjCursorBase,
      animIndex = 1,
    },
  }
  for index, gauge in ipairs(ROLES.gauges) do
    hudSpecs[#hudSpecs + 1] = {
      name = "gauge-" .. (index - 1),
      role = gauge,
      paletteMember = ROLES.lowerObjPalette,
      image = "gauges-" .. (index - 1) .. "-chars",
      sourceBase = subObjLowerBase,
      animIndex = 1,
    }
  end
  local hudComponentBytes
  do
    local hex = Sources.HUD_COMPONENTS.hex
    local parts = {}
    for index = 1, #hex, 2 do
      parts[#parts + 1] = string.char(tonumber(hex:sub(index, index + 1), 16))
    end
    hudComponentBytes = table.concat(parts)
    assert(
      #hudComponentBytes == Sources.HUD_COMPONENTS.tileCount * 32,
      "grouped HUD component bytes match their published tile count"
    )
  end
  local function hudAppends()
    local digits = Sources.HUD_DIGITS
    local nibbleMap = {}
    for value = 0, 15 do
      nibbleMap[value + 1] = 0
    end
    nibbleMap[1] = digits.background
    nibbleMap[2] = digits.foreground
    nibbleMap[3] = digits.shadow
    return {
      {
        source = { kind = "bytes", data = hudComponentBytes },
        form = "rawTiles",
      },
      {
        source = member(digits.narc, digits.member),
        form = "character",
        nibbleMap = nibbleMap,
        byteLimit = 320,
      },
    }
  end
  for _, spec in ipairs(hudSpecs) do
    local parameters = { allTiles = true, paletteBank = 0, pixelsSha1 = true }
    if spec.appends then
      parameters.appendTiles = hudAppends()
      parameters.appendFillTile = { byte = Sources.HUD_DIGITS.background * 17, bytes = 32 }
    end
    if spec.sourceBase ~= nil then
      parameters.sourceIndex = { paletteBase = spec.sourceBase, perTile = true }
    end
    local outputs = { image = imageFile(spec.image) }
    if spec.sourceBase ~= nil then
      outputs.sourceIndex = sourceIndexFile(spec.image)
    end
    addLeaf({
      name = "battle-global." .. spec.name,
      operation = "nitro.g2d.tiles",
      sources = {
        character = member(SCENE, spec.role.ncgr),
        palette = member(SCENE, spec.paletteMember),
      },
      parameters = parameters,
      outputs = outputs,
      size = "normal",
    })
    addLeaf({
      name = "battle-global." .. spec.name .. "-meta",
      operation = "nitro.g2d.animation_metadata",
      sources = { animation = member(SCENE, spec.role.nanr) },
      parameters = {},
      outputs = {},
      size = "normal",
    })
  end
  addLeaf({
    name = "battle-global.palette-hud",
    operation = "nitro.g2d.palette",
    sources = { palette = member(SCENE, ROLES.hudPalette) },
    parameters = { banks = { 0 }, allEntries = true },
    outputs = {},
    size = "normal",
  })
  -- Safari projectile flight/landed cell sets (staged color rasters
  -- only; no palette banks or source indices ride these roles).
  for _, projectileKey in ipairs({ "bait", "mud" }) do
    local projectile = Sources.SAFARI_PROJECTILES[projectileKey]
    for _, clip in ipairs({ { name = "flight", sequenceId = 0 }, { name = "landed", sequenceId = 1 } }) do
      addLeaf({
        name = "battle-global.safari-projectile-" .. projectileKey .. "-" .. clip.name,
        operation = "nitro.g2d.animation",
        sources = {
          character = member(SCENE, projectile.characterMember),
          palette = member(SCENE, projectile.paletteMember),
          cells = member(SCENE, projectile.cellMember),
          animation = member(SCENE, projectile.animationMember),
        },
        parameters = { sequenceId = clip.sequenceId, pixelsSha1 = true },
        outputs = {
          frames = {
            kind = "id",
            directory = BattlePresentationCache.assetDir()
              .. "/safari-projectile-"
              .. projectileKey
              .. "-"
              .. clip.name
              .. "-",
            suffix = ".g4im",
            minDigits = 1,
          },
        },
        size = "normal",
      })
    end
  end
  addLeaf({
    name = "battle-global.palette-safari-hud",
    operation = "nitro.g2d.palette",
    sources = { palette = member(SCENE, ROLES.safariHudPalette) },
    parameters = { banks = { 0 }, allEntries = true },
    outputs = {},
    size = "normal",
  })
  addLeaf({
    name = "battle-global.palette-lower-obj",
    operation = "nitro.g2d.palette",
    sources = { palette = member(SCENE, ROLES.lowerObjPalette) },
    parameters = { banks = { 0 }, allEntries = true },
    outputs = {},
    size = "normal",
  })
  addLeaf({
    name = "battle-global.palette-cursor",
    operation = "nitro.g2d.palette",
    sources = { palette = member(SCENE, ROLES.cursorPalette) },
    parameters = { banks = { 0 }, allEntries = true },
    outputs = {},
    size = "normal",
  })

  -- Text palette source members in first-seen order over sorted roles
  -- (the finalize builder enumerates the same order).
  do
    local seen = {}
    local ordered = {}
    local function noteMember(archive, memberId)
      local key = archive .. "|" .. memberId
      if not seen[key] then
        seen[key] = true
        ordered[#ordered + 1] = { archive = archive, memberId = memberId, key = key }
      end
    end
    for _, role in ipairs(sortedKeys(Sources.TEXT_PALETTES)) do
      local source = Sources.TEXT_PALETTES[role]
      local base = source.base or source
      noteMember(base.narc, base.member)
      if source.fontBank ~= nil then
        noteMember(source.fontBank.narc, source.fontBank.member)
      end
      if source.patch ~= nil then
        noteMember(source.patch.archive, source.patch.member)
      end
    end
    for index, sourceRow in ipairs(ordered) do
      addLeaf({
        name = "battle-global.text-palette-" .. index,
        operation = "nitro.g2d.palette",
        sources = { palette = member(sourceRow.archive, sourceRow.memberId) },
        parameters = { banks = { 0 }, allEntries = true },
        outputs = {},
        size = "normal",
      })
    end
  end

  local function catalogLeaf(name, archiveSymbol, selections, directory)
    addLeaf({
      name = name,
      operation = "nitro.g2d.catalog_resource",
      sources = { archive = { kind = "rom_file", path = archivePath(archiveSymbol), lz10 = "auto" } },
      parameters = { selections = selections },
      outputs = {
        resources = {
          kind = "key",
          directory = directory or "data/generated/battle/resources/",
          suffix = ".lua",
        },
      },
      size = "heavy",
    })
  end

  -- Menu tilemap catalog resources.
  do
    local selections = {}
    for _, group in ipairs(MENU_GROUPS) do
      for index, memberId in ipairs(group.members) do
        selections[#selections + 1] = {
          key = menuTilemapKey(group.names[index]),
          kind = "map",
          memberId = memberId,
        }
      end
    end
    catalogLeaf("battle-global.catalog-tilemaps", LOWER, selections)
  end
  -- Menu layout catalog resources, grouped by archive.
  do
    local function layoutSelections(layoutKey, resources)
      local selections = {}
      for slot, source in pairs(resources) do
        local pathSlot = slot:gsub("%u", function(letter)
          return "-" .. letter:lower()
        end)
        selections[#selections + 1] = {
          key = "menu/layout/" .. layoutKey .. "/" .. pathSlot,
          kind = source.kind,
          memberId = source.memberId,
        }
      end
      table.sort(selections, function(left, right)
        return left.key < right.key
      end)
      return selections
    end
    local lowerSelections = {}
    for _, selection in ipairs(layoutSelections("frontier", Sources.MENU_LAYOUT_RESOURCES.frontier)) do
      lowerSelections[#lowerSelections + 1] = selection
    end
    for _, selection in ipairs(layoutSelections("vs-recorder", Sources.MENU_LAYOUT_RESOURCES.vsRecorder)) do
      lowerSelections[#lowerSelections + 1] = selection
    end
    catalogLeaf("battle-global.catalog-layouts-lower", LOWER, lowerSelections)
    catalogLeaf(
      "battle-global.catalog-layouts-scene",
      SCENE,
      layoutSelections("bug-contest", Sources.MENU_LAYOUT_RESOURCES.bugContest)
    )
    -- Bug-contest net/sport-ball sprite frames: each source sequence
    -- is a single cell frame staged beside the decoded catalog
    -- records; the renderer paints it at the sprite anchor plus the
    -- cell offset (oracle BattleInput_CreateBugContestGraphics).
    local bugContest = Sources.MENU_LAYOUT_RESOURCES.bugContest
    for _, role in ipairs({ "bugNet", "sportBall" }) do
      local sprite = Sources.BUG_CONTEST_SPRITES[role]
      local slice = role == "bugNet" and "menu-bug-contest-bug-net" or "menu-bug-contest-sport-ball"
      addLeaf({
        name = "battle-global.bug-contest-sprite-" .. role,
        operation = "nitro.g2d.animation",
        sources = {
          character = member(bugContest.character.archive, bugContest.character.memberId),
          palette = member(bugContest.palette.archive, bugContest.palette.memberId),
          cells = member(bugContest.cell.archive, bugContest.cell.memberId),
          animation = member(bugContest.animation.archive, bugContest.animation.memberId),
        },
        parameters = { sequenceId = sprite.animation, frameIds = { 0 }, pixelsSha1 = true },
        outputs = { atlas = imageFile(slice) },
        size = "normal",
      })
    end
  end
  -- HUD cell banks (normalized like decodeTriple) in one grouped job.
  do
    local selections = {}
    for _, spec in ipairs(hudSpecs) do
      selections[#selections + 1] = {
        key = "hud-cells/" .. spec.name,
        kind = "cell",
        memberId = spec.role.ncer,
        normalizeDepth = 3,
      }
    end
    selections[#selections + 1] = { key = "terrain-cells-0", kind = "cell", memberId = ROLES.terrainCells0 }
    selections[#selections + 1] = { key = "terrain-cells-1", kind = "cell", memberId = ROLES.terrainCells1 }
    addLeaf({
      name = "battle-global.catalog-hud-cells",
      operation = "nitro.g2d.catalog_resource",
      sources = { archive = { kind = "rom_file", path = archivePath(SCENE), lz10 = "auto" } },
      parameters = { selections = selections },
      outputs = {},
      size = "normal",
    })
  end
  -- Transition resource sets: cell normalization against the sibling
  -- character selection decoded earlier in the same job.
  do
    local selections = {}
    for _, set in ipairs(Sources.TRANSITION_RESOURCE_SETS) do
      for _, resource in ipairs(set.resources) do
        local selection = {
          key = set.key .. "/" .. resource.key,
          kind = resource.kind,
          memberId = resource.member,
        }
        if resource.kind == "cell" then
          selection.normalizeSibling = set.key .. "/characters"
        end
        selections[#selections + 1] = selection
      end
    end
    catalogLeaf("battle-global.catalog-transition-sets", Sources.TRANSITION_ARCHIVE, selections)
  end
  -- Typed transition resources and particle sets, content-addressed.
  do
    local selections = {}
    local seen = {}
    for _, source in ipairs(Sources.TRANSITION_TYPED_RESOURCES) do
      local key = source.kind .. ":" .. source.memberId
      if not seen[key] then
        seen[key] = true
        selections[#selections + 1] = {
          key = key,
          kind = source.kind,
          memberId = source.memberId,
          publishContentKey = true,
        }
      end
    end
    for _, memberId in ipairs(Sources.TRANSITION_PARTICLE_MEMBERS) do
      selections[#selections + 1] = {
        key = "particle:" .. memberId,
        kind = "particle",
        memberId = memberId,
        publishContentKey = true,
      }
    end
    catalogLeaf(
      "battle-global.catalog-transitions",
      Sources.TRANSITION_ARCHIVE,
      selections,
      "data/generated/battle/resources/transition/content/"
    )
  end
  -- Trainer message index tables.
  do
    local tables = Sources.TRAINER_MESSAGE_TABLES
    catalogLeaf("battle-global.catalog-trainer-offsets", tables.offsetsArchive, {
      {
        key = "trainer-message-index/offsets",
        kind = "trainer-offsets",
        memberId = tables.memberId,
      },
    })
    catalogLeaf("battle-global.catalog-trainer-pairs", tables.pairsArchive, {
      {
        key = "trainer-message-index/pairs",
        kind = "trainer-pairs",
        memberId = tables.memberId,
      },
    })
  end
  -- Terrain animation summaries and shadow provenance facts.
  addLeaf({
    name = "battle-global.terrain0-meta",
    operation = "nitro.g2d.animation_metadata",
    sources = { animation = member(SCENE, ROLES.terrainAnim0) },
    parameters = {},
    outputs = {},
    size = "normal",
  })
  addLeaf({
    name = "battle-global.terrain1-meta",
    operation = "nitro.g2d.animation_metadata",
    sources = { animation = member(SCENE, ROLES.terrainAnim1) },
    parameters = {},
    outputs = {},
    size = "normal",
  })
  addLeaf({
    name = "battle-global.shadow-facts",
    operation = "hgss.source_facts",
    sources = {},
    parameters = {
      facts = {
        {
          role = "character",
          source = member(Sources.POKE_SHADOW.archive, Sources.POKE_SHADOW.characterMember),
        },
        {
          role = "palette",
          source = member(Sources.POKE_SHADOW.archive, Sources.POKE_SHADOW.paletteMember),
        },
      },
    },
    outputs = {},
    size = "normal",
  })

  -- Wild cell grid orders: a pure config payload at its
  -- content-addressed path.
  do
    local Hashing = require("romdump.src.build.Hashing")
    local orders = Sources.WILD_CELL_GRID_ORDERS
    local ordersKey = "transition/data/wild-cell-grid-orders/" .. Hashing.sha1hex(Hashing.hashLua(orders))
    addLeaf({
      name = "battle-global.wild-cell-orders",
      operation = "emit.lua_data",
      sources = {},
      parameters = { value = literalValue(orders) },
      outputs = {
        file = { kind = "file", path = BattlePresentationCache.globalResourcePath(ordersKey) },
      },
      size = "normal",
    })
  end

  -- Message banks: one bank-mode leaf per role publishing its
  -- tokenized payload at the semantic resource path.
  do
    local glyphs, controls = charmapRecords()
    local charmapParam = {
      schema = FieldMessages.charmapVersion,
      glyphs = (function()
        local rows = {}
        for _, glyph in ipairs(glyphs) do
          rows[#rows + 1] = { id = glyph.code, value = glyph.text }
        end
        return rows
      end)(),
      controlNames = (function()
        local rows = {}
        for _, control in ipairs(controls) do
          rows[#rows + 1] = { id = control.code, value = control.name }
        end
        return rows
      end)(),
    }
    -- The message-entries charmap schema field is a version number the
    -- native decoder pins to 1; FieldMessages.charmapVersion carries it.
    charmapParam.schema = 1
    for _, role in ipairs(sortedKeys(Sources.MESSAGE_BANKS)) do
      addLeaf({
        name = "battle-global.message-" .. role,
        operation = "hgss.message_entries",
        sources = { archive = romFile(Sources.MENU_MESSAGE_BANK) },
        parameters = {
          bankId = Sources.MESSAGE_BANKS[role],
          bankMode = true,
          resourceKey = Sources.MESSAGE_BANK_RESOURCE_KEYS[role],
          charmapVersion = FieldMessages.charmapVersion,
          charmap = charmapParam,
        },
        outputs = {
          resources = {
            kind = "key",
            directory = "data/generated/battle/resources/",
            suffix = ".lua",
          },
        },
        size = "normal",
      })
    end
  end

  -- Pictures: one tracks job over every species plus chunked facts
  -- for portrait existence and height bytes.
  do
    local selections = {}
    for speciesId = 1, MonSources.MAX_SPECIES do
      local speciesKey = MonSources.speciesKeys[speciesId]
      if speciesKey ~= nil then
        selections[#selections + 1] = { key = speciesKey, species = speciesId }
      end
    end
    addLeaf({
      name = "battle-global.pictures-tracks",
      operation = "nitro.g2d.picture_tracks",
      sources = {
        metadata = romFile(Sources.PICTURE_ANIMATION_NARC),
        motion = romFile(Sources.PICTURE_MOTION_NARC),
      },
      parameters = {
        selections = selections,
        projectScript = true,
        projectHeaders = true,
      },
      outputs = {},
      size = "heavy",
    })
    local combos = {}
    for speciesId = 1, MonSources.MAX_SPECIES do
      local speciesKey = MonSources.speciesKeys[speciesId]
      if speciesKey ~= nil then
        for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
          for _, gender in ipairs({ "male", "female" }) do
            for _, facing in ipairs({ 0, 2 }) do
              local portrait = MonSources.portraitIds(speciesId, gender, facing, false, form)
              local facingKey = facing == 2 and "front" or "back"
              local comboKey = "pokemon/" .. speciesKey .. "/form-" .. form .. "/" .. gender .. "/" .. facingKey
              local charSymbol = portrait.narc == "pokemon_graphics_other" and "NARC_poketool_pokegra_otherpoke"
                or "NARC_poketool_pokegra_pokegra"
              local heightSymbol, heightMember =
                Sources.pictureHeightSource(speciesId, speciesKey, form, facing, gender)
              combos[#combos + 1] = {
                key = comboKey,
                charSymbol = charSymbol,
                charMemberId = portrait.charMemberId,
                heightSymbol = heightSymbol,
                heightMemberId = heightMember,
              }
            end
          end
        end
      end
    end
    local function factsLeaf(name, facts, extra)
      local parameters = { facts = facts }
      for key, value in pairs(extra or {}) do
        parameters[key] = value
      end
      addLeaf({
        name = name,
        operation = "hgss.source_facts",
        sources = {},
        parameters = parameters,
        outputs = {},
        size = "normal",
      })
    end
    for chunkStart = 1, #combos, 128 do
      local facts = {}
      for index = chunkStart, math.min(chunkStart + 127, #combos) do
        local combo = combos[index]
        facts[#facts + 1] = {
          role = combo.key,
          source = member(combo.charSymbol, combo.charMemberId),
        }
      end
      factsLeaf("battle-global.picture-char-facts-" .. chunkStart, facts)
    end
    local heightSeen = {}
    local heightSelections = {}
    for _, combo in ipairs(combos) do
      local key = combo.heightSymbol .. "|" .. combo.heightMemberId
      if not heightSeen[key] then
        heightSeen[key] = true
        heightSelections[#heightSelections + 1] = combo
      end
    end
    table.sort(heightSelections, function(left, right)
      if left.heightSymbol ~= right.heightSymbol then
        return left.heightSymbol < right.heightSymbol
      end
      return left.heightMemberId < right.heightMemberId
    end)
    for chunkStart = 1, #heightSelections, 128 do
      local facts = {}
      for index = chunkStart, math.min(chunkStart + 127, #heightSelections) do
        local combo = heightSelections[index]
        facts[#facts + 1] = {
          role = combo.heightSymbol .. ":" .. combo.heightMemberId,
          source = member(combo.heightSymbol, combo.heightMemberId),
          values = true,
          optionalValues = true,
        }
      end
      factsLeaf("battle-global.picture-height-facts-" .. chunkStart, facts, { maxValueBytes = 4096 })
    end
  end

  -- Battle bag: pages and button faces in one multi-render job,
  -- finger/cursor animation leaves, and overlay word tables.
  do
    local bag = Sources.BAG_SCREEN
    local renders = {}
    local pageOrigins = { { x = 0, y = 0 }, { x = 32, y = 0 }, { x = 0, y = 32 } }
    for index, origin in ipairs(pageOrigins) do
      renders[#renders + 1] = {
        key = "bag-page-" .. index,
        region = { x = origin.x, y = origin.y, widthTiles = 32, heightTiles = 24 },
      }
    end
    local faceSource = Sources.BAG_BUTTON_FACES
    local function faceFamily(button)
      for _, family in pairs(faceSource.families) do
        for _, memberId in ipairs(family.buttons) do
          if memberId == button then
            return family
          end
        end
      end
      error("every staged bag button belongs to a tilemap family")
    end
    for _, staged in ipairs(faceSource.staged) do
      local family = faceFamily(staged.button)
      for _, frame in ipairs(staged.frames) do
        local sx = family.source.x + (family.strideX or 0) * frame
        local sy = family.source.y + (family.strideY or 0) * frame
        for _, bank in ipairs(staged.banks) do
          local edits = {}
          for ty = 0, family.h - 1 do
            for tx = 0, family.w - 1 do
              edits[#edits + 1] = { index = (sy + ty) * 32 + (sx + tx), palette = bank }
            end
          end
          if family.icons == true then
            local icons = faceSource.icons
            local iconSx = icons.source.x + icons.strideX * frame
            local iconSy = icons.source.y + icons.strideY * staged.button
            for ty = 0, icons.h - 1 do
              for tx = 0, icons.w - 1 do
                local destIndex = (sy + icons.atY + ty) * 32 + (sx + icons.atX + tx)
                edits[#edits + 1] = {
                  index = destIndex,
                  sourceIndex = (iconSy + ty) * 32 + (iconSx + tx),
                }
                edits[#edits + 1] = { index = destIndex, palette = bank }
              end
            end
          end
          renders[#renders + 1] = {
            key = "bag-button-" .. staged.button .. "-" .. frame .. "-" .. bank,
            screen = member(faceSource.archive, faceSource.atlasScreen),
            edits = edits,
            region = { x = sx, y = sy, widthTiles = family.w, heightTiles = family.h },
          }
        end
      end
    end
    addLeaf({
      name = "battle-global.bag-screens",
      operation = "nitro.g2d.screen",
      sources = {
        character = member(bag.archive, bag.character),
        palette = member(bag.archive, bag.palette),
        screen = member(bag.archive, bag.screen),
      },
      parameters = {
        transparentZero = true,
        backdrop = false,
        renders = renders,
      },
      outputs = { renders = rendersKeyBinding(".g4im") },
      size = "heavy",
    })
    local finger = Sources.BATTLE_FINGER
    addLeaf({
      name = "battle-global.bag-finger",
      operation = "nitro.g2d.animation",
      sources = {
        character = member(finger.archive, finger.character),
        palette = member(finger.archive, finger.palette),
        cells = member(finger.archive, finger.cell),
        animation = member(finger.archive, finger.animation),
      },
      parameters = { sequenceId = 0, frameIds = { 0 }, pixelsSha1 = true },
      outputs = { atlas = imageFile("battle-finger") },
      size = "normal",
    })
    local cursor = Sources.BATTLE_CURSOR
    local cursorNames = { "tl", "tr", "bl", "br" }
    for corner = 1, 4 do
      addLeaf({
        name = "battle-global.bag-cursor-" .. cursorNames[corner],
        operation = "nitro.g2d.animation",
        sources = {
          character = member(cursor.archive, cursor.character),
          palette = member(cursor.archive, cursor.palette),
          cells = member(cursor.archive, cursor.cell),
          animation = member(cursor.archive, cursor.animation),
        },
        parameters = {
          sequenceId = corner - 1,
          frameIds = { 0 },
          pixelsSha1 = true,
        },
        outputs = { atlas = imageFile("battle-cursor-" .. cursorNames[corner]) },
        size = "normal",
      })
    end
    addLeaf({
      name = "battle-global.bag-cursor-meta",
      operation = "nitro.g2d.animation_metadata",
      sources = { animation = member(cursor.archive, cursor.animation) },
      parameters = {},
      outputs = {},
      size = "normal",
    })
    local function overlayLeaf(name, group, entryKey)
      local entry = group[entryKey]
      addLeaf({
        name = name,
        operation = "hgss.overlay_words",
        sources = {},
        parameters = {
          cpu = group.cpu,
          overlayId = group.overlayId,
          address = entry.address,
          count = entry.count * group.structBytes / 2,
        },
        outputs = {},
        size = "normal",
      })
    end
    local bagWindowKeys = {}
    for entryKey in pairs(Sources.BAG_WINDOWS) do
      bagWindowKeys[#bagWindowKeys + 1] = entryKey
    end
    table.sort(bagWindowKeys)
    for _, entryKey in ipairs(bagWindowKeys) do
      if type(Sources.BAG_WINDOWS[entryKey]) == "table" then
        overlayLeaf("battle-global.bag-window-" .. entryKey, Sources.BAG_WINDOWS, entryKey)
      end
    end
    local bagHitboxKeys = {}
    for entryKey in pairs(Sources.BAG_HITBOXES) do
      bagHitboxKeys[#bagHitboxKeys + 1] = entryKey
    end
    table.sort(bagHitboxKeys)
    for _, entryKey in ipairs(bagHitboxKeys) do
      if type(Sources.BAG_HITBOXES[entryKey]) == "table" then
        overlayLeaf("battle-global.bag-hitbox-" .. entryKey, Sources.BAG_HITBOXES, entryKey)
      end
    end
    local bagEntryKeys = {}
    for entryKey in pairs(Sources.BAG_ITEM_ENTRY_IDS) do
      bagEntryKeys[#bagEntryKeys + 1] = entryKey
    end
    table.sort(bagEntryKeys)
    for _, entryKey in ipairs(bagEntryKeys) do
      if type(Sources.BAG_ITEM_ENTRY_IDS[entryKey]) == "table" then
        overlayLeaf("battle-global.bag-entry-" .. entryKey, Sources.BAG_ITEM_ENTRY_IDS, entryKey)
      end
    end
    overlayLeaf("battle-global.bag-icons", Sources.BAG_ICON_POSITIONS, "list")
    overlayLeaf("battle-global.bag-finger-spots", Sources.BAG_TUTORIAL_FINGER, "fingers")
  end

  -- Battle party: page layers, exp tiles, and button faces in one
  -- multi-render job.
  do
    local party = Sources.PARTY_SCREEN
    local renders = {}
    for _, page in ipairs(party.pages) do
      local slug = assert(page.key:match("^party:page/(.+)$"))
      for layerIndex, memberId in ipairs(page.screens) do
        renders[#renders + 1] = {
          key = "party-page-" .. slug .. "-" .. layerIndex,
          screen = member(party.archive, memberId),
          region = { x = 0, y = 0, widthTiles = 32, heightTiles = 24 },
        }
      end
    end
    for level = 0, 8 do
      local tile = level >= 8 and 0x1E or 0x16 + level
      renders[#renders + 1] = {
        key = "party-exp-" .. level,
        edits = { { index = 0, tile = tile, palette = 5 } },
        region = { x = 0, y = 0, widthTiles = 1, heightTiles = 1 },
      }
    end
    local faceSource = Sources.PARTY_BUTTON_FACES
    local function partyFaceFamily(button)
      for _, family in pairs(faceSource.families) do
        for _, memberId in ipairs(family.buttons) do
          if memberId == button then
            return family
          end
        end
      end
      error("every staged party button belongs to a face family")
    end
    for _, staged in ipairs(faceSource.staged) do
      local family = partyFaceFamily(staged.button)
      local atlas = faceSource[family.atlas]
      for _, frame in ipairs(staged.frames) do
        for _, variant in ipairs(staged.variants) do
          local origin
          if variant == "partner" and family.partnerFrames ~= nil then
            origin = family.partnerFrames[frame + 1]
          else
            origin = family.frames[frame + 1]
          end
          renders[#renders + 1] = {
            key = "party-button-" .. staged.button .. "-" .. frame .. (variant == "partner" and "p" or ""),
            screen = member(atlas.archive, atlas.member),
            region = { x = origin.x, y = origin.y, widthTiles = family.w, heightTiles = family.h },
          }
        end
      end
    end
    addLeaf({
      name = "battle-global.party-screens",
      operation = "nitro.g2d.screen",
      sources = {
        character = member(party.archive, party.character),
        palette = member(party.archive, party.palette),
        screen = member(party.archive, party.pages[1].screens[1]),
      },
      parameters = { transparentZero = true, backdrop = false, renders = renders },
      outputs = { renders = rendersKeyBinding(".g4im") },
      size = "heavy",
    })
  end

  -- Frontier and VS-recorder menu layout screens.
  do
    local frontier = Sources.MENU_LAYOUT_RESOURCES.frontier
    addLeaf({
      name = "battle-global.menu-frontier",
      operation = "nitro.g2d.screen",
      sources = {
        character = member(frontier.character.archive, frontier.character.memberId),
        palette = member(frontier.palette.archive, frontier.palette.memberId),
        screen = member(frontier.tilemap.archive, frontier.tilemap.memberId),
      },
      parameters = { transparentZero = true, backdrop = false, pixelsSha1 = true },
      outputs = { image = imageFile("menu-frontier-layout") },
      size = "normal",
    })
    local vsTilemap = Sources.MENU_LAYOUT_RESOURCES.vsRecorder.tilemap
    addLeaf({
      name = "battle-global.menu-vs-recorder",
      operation = "nitro.g2d.screen",
      sources = {
        character = member(LOWER, ROLES.lowerChars),
        palette = member(LOWER, ROLES.lowerPalette),
        screen = member(vsTilemap.archive, vsTilemap.memberId),
      },
      parameters = { transparentZero = true, backdrop = false, pixelsSha1 = true },
      outputs = { image = imageFile("menu-vs-recorder-layout") },
      size = "normal",
    })
  end

  -- Variant base/touch palettes for the lower-variant records.
  do
    local selections = {}
    for backgroundId = 0, 17 do
      selections[#selections + 1] = {
        key = "base-" .. backgroundId,
        kind = "palette",
        memberId = Sources.lowerBasePaletteMember(backgroundId),
      }
      selections[#selections + 1] = {
        key = "touch-" .. backgroundId,
        kind = "palette",
        memberId = Sources.lowerTouchPaletteMember(backgroundId),
      }
    end
    addLeaf({
      name = "battle-global.catalog-variant-palettes",
      operation = "nitro.g2d.catalog_resource",
      sources = { archive = { kind = "rom_file", path = archivePath(LOWER), lz10 = "auto" } },
      parameters = { selections = selections },
      outputs = {},
      size = "normal",
    })
  end

  BattleGlobal._LEAF_NAMES = leafNames
  return families
end
-- Pure normalization helpers shared with the oracle compiler: copied
-- logic over frozen config tables and leaf projections (message and
-- transition route normalization, semantic coverage closure, intro
-- music selection, provenance roles).
local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.build.Hashing")
local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
local TrainerCatalogCompiler = require("romdump.src.build.recipes.support.TrainerCatalogCompiler")

local TRANSITION_ROUTE_GROUPS = Sources.TRANSITION_ROUTE_GROUPS
local TRANSITION_FAMILY_CONTEXT = Sources.TRANSITION_FAMILY_CONTEXT
local TRANSITION_INTERNAL_KINDS = Sources.TRANSITION_INTERNAL_KINDS
local TRANSITION_KIND_BY_ROLE = Sources.TRANSITION_KIND_BY_ROLE
local MESSAGE_SOURCE_ROUTE_FIELDS = Sources.MESSAGE_SOURCE_ROUTE_FIELDS
local MENU_FONT_IDS = Sources.MENU_FONT_IDS

local function copyStrings(values)
  local copied = {}
  for index, value in ipairs(values) do
    copied[index] = value
  end
  return copied
end

local function sortedSetValues(values)
  local result = {}
  for value in pairs(values) do
    result[#result + 1] = value
  end
  table.sort(result)
  return result
end

local function copyMenuContext(value)
  if type(value) ~= "table" then
    return value
  end
  local copy = {}
  for key, nested in pairs(value) do
    if key ~= "sourceSelector" and key ~= "predicate" then
      copy[key] = copyMenuContext(nested)
    end
  end
  return copy
end

local function normalizeMenuRoute(route, textSet, menuLayouts, resourceCatalog)
  local normalized = {
    screenGroup = route.screenGroup,
    textSet = route.textSet,
    mode = route.mode,
    phase = route.phase,
    messageEntries = copyStrings(textSet.entries),
    messageRoutes = copyStrings(textSet.routes),
    fontRoles = copyStrings(textSet.fonts),
    assetRoles = {},
    assetBindings = {},
    requiredContext = {},
    resources = {},
  }
  local function addLayoutResources(layout)
    for _, key in ipairs(sortedKeys(layout)) do
      local resource = layout[key]
      if type(resource) == "string" and resourceCatalog[resource] ~= nil then
        normalized.resources[#normalized.resources + 1] = resource
      end
    end
  end
  if route.screenGroup == "command" then
    normalized.requiredContext[#normalized.requiredContext + 1] = "main"
    normalized.requiredContext[#normalized.requiredContext + 1] = "frontier"
    addLayoutResources(menuLayouts.frontier)
    normalized.assetRoles[#normalized.assetRoles + 1] = "frontierMenuLayout"
  elseif route.screenGroup == "fight" then
    normalized.requiredContext[#normalized.requiredContext + 1] = "moveSelection"
    normalized.assetRoles[#normalized.assetRoles + 1] = "moveTypeIcon"
  elseif route.screenGroup == "target" then
    normalized.requiredContext[#normalized.requiredContext + 1] = "targetSelection"
    normalized.assetRoles[#normalized.assetRoles + 1] = "pokemonIcon"
    normalized.assetBindings.pokemonIcon = {
      catalog = "mon-icons",
      selector = "species-form",
      context = { "targetSelection.candidate.species", "targetSelection.candidate.form" },
      when = "candidate-enabled-and-hit",
    }
    normalized.assetRoles[#normalized.assetRoles + 1] = "battleCondition"
  elseif route.screenGroup == "vs-recorder" then
    normalized.requiredContext[#normalized.requiredContext + 1] = "vsRecorder"
    normalized.resources[#normalized.resources + 1] = menuLayouts.vsRecorder.tilemap
  end
  if route.mode == "bug-contest" then
    normalized.requiredContext[#normalized.requiredContext + 1] = "bugContest"
    normalized.assetRoles[#normalized.assetRoles + 1] = "pokemonIcon"
    normalized.assetBindings.pokemonIcon = {
      catalog = "mon-icons",
      selector = "species-form",
      context = { "bugContest.caughtPokemon.species", "bugContest.caughtPokemon.form" },
      when = "caught-mon-present",
    }
    normalized.fontRoles[#normalized.fontRoles + 1] = "bugContest"
    for _, messageRouteKey in ipairs({
      "menu/bug-contest-caught-gender",
      "menu/bug-contest-level",
      "menu/bug-contest-remaining-balls",
    }) do
      normalized.messageRoutes[#normalized.messageRoutes + 1] = messageRouteKey
    end
    addLayoutResources(menuLayouts.bugContest)
  end
  table.sort(normalized.messageEntries)
  table.sort(normalized.messageRoutes)
  table.sort(normalized.fontRoles)
  table.sort(normalized.assetRoles)
  table.sort(normalized.requiredContext)
  table.sort(normalized.resources)
  for index = #normalized.resources, 2, -1 do
    if normalized.resources[index] == normalized.resources[index - 1] then
      table.remove(normalized.resources, index)
    end
  end
  return normalized
end

local function semanticBankReferences(sourceRoute, messageBanks, resourceCatalog, bankRoleByResourceKey)
  local references = {}
  local function addReference(reference)
    if bankRoleByResourceKey[reference] ~= nil or resourceCatalog[reference] ~= nil then
      references[#references + 1] = reference
      return
    end
    local resourceKey = messageBanks[reference]
    if resourceKey == nil then
      error(
        Errors.new("BATTLE_MESSAGE_ROUTE_INVALID", "source message route references an unstaged bank key", {
          bank = reference,
        }),
        0
      )
    end
    references[#references + 1] = resourceKey
  end
  if sourceRoute.bankRole ~= nil then
    addReference(sourceRoute.bankRole)
  elseif sourceRoute.banks ~= nil then
    for _, bank in ipairs(sourceRoute.banks) do
      addReference(bank)
    end
  end
  return references
end

local function compileMessageSourceRoutes(messageBanks, resourceCatalog)
  local bankRoleByResourceKey = {}
  for role, resourceKey in pairs(Sources.MESSAGE_BANK_RESOURCE_KEYS) do
    bankRoleByResourceKey[resourceKey] = role
  end
  local sourceMessageRoutes = Sources.MESSAGE_ROUTES
  local routes = {}
  for sourceName, sourceRoute in pairs(Sources.MESSAGE_SOURCE_ROUTES) do
    local key = assert(sourceRoute.key, "message source route has a semantic key")
    local inputs = sourceRoute.inputs or sourceRoute.operands
    if inputs == nil and sourceRoute.input ~= nil then
      inputs = { sourceRoute.input }
    end
    local route = {
      banks = semanticBankReferences(sourceRoute, messageBanks, resourceCatalog, bankRoleByResourceKey),
      inputs = inputs or {},
    }
    for sourceField, field in pairs(MESSAGE_SOURCE_ROUTE_FIELDS) do
      route[field] = sourceRoute[sourceField]
    end
    if sourceName == "frontierTrainerSpeech" then
      route.recordFormula = sourceMessageRoutes.frontierTrainerSpeech.recordFormula
      route.profilePredicate = sourceMessageRoutes.frontierTrainerSpeech.profilePredicate
    elseif sourceName == "trainerPairSpeech" then
      route.recordSelection = sourceMessageRoutes.trainerPairSpeech.recordSelection
    elseif sourceName == "recorderFeedback" then
      route.routes = { "menu/vs-recorder-feedback" }
    end
    routes[key] = route
  end
  return routes
end

local function transitionResourcesForSelectors(sourceResources, selectors)
  local wanted = {}
  for _, selector in ipairs(selectors) do
    wanted[selector] = true
  end
  local selected = {}
  for _, source in ipairs(Sources.TRANSITION_TYPED_RESOURCES) do
    for _, sourceSelector in ipairs(source.selectors) do
      if wanted[sourceSelector] then
        selected[sourceResources[source.kind .. ":" .. source.memberId]] = true
        break
      end
    end
  end
  return sortedSetValues(selected)
end

local function compileTransitionMessageRoutes(messageKey, sourceResources)
  local routes = {}
  for routeName, sourceRoute in pairs(Sources.TRANSITION_MESSAGE_SOURCE_ROUTES) do
    local input = routeName == "trainerName" and "trainerName" or "rivalName"
    routes[routeName] = {
      message = messageKey,
      inputs = { input },
      resources = transitionResourcesForSelectors(sourceResources, sourceRoute.selectors),
    }
  end
  return routes
end

local function compileTransitionInternalResources(sourceResources)
  local internalResources = {}
  for routeName, sourceRoleMembers in pairs(Sources.TRANSITION_INTERNAL_RESOURCES) do
    local resourceKeys = {}
    for role, memberId in pairs(sourceRoleMembers) do
      local resourceKey = sourceResources[TRANSITION_INTERNAL_KINDS[role] .. ":" .. memberId]
      if resourceKey == nil then
        error(
          Errors.new("BATTLE_TRANSITION_RESOURCE_UNRESOLVED", "internal transition resource has no staged member", {
            route = routeName,
            role = role,
          }),
          0
        )
      end
      resourceKeys[role] = resourceKey
    end
    internalResources[routeName] = resourceKeys
  end
  return internalResources
end

local function transitionResourceForRole(sourceResources, role, memberId, routeKey)
  local kind = TRANSITION_KIND_BY_ROLE[role]
  if kind == nil then
    error(
      Errors.new("BATTLE_TRANSITION_RESOURCE_UNRESOLVED", "transition route has an unknown resource role", {
        role = role,
      }),
      0
    )
  end
  local resourceKey = sourceResources[kind .. ":" .. memberId]
  if resourceKey == nil then
    error(
      Errors.new(
        "BATTLE_TRANSITION_RESOURCE_UNRESOLVED",
        "transition route " .. routeKey .. " references unstaged " .. role .. " member " .. memberId,
        { role = role, memberId = memberId, route = routeKey }
      ),
      0
    )
  end
  return resourceKey
end

local function normalizeTransitionResourceGroup(sourceResources, group, routeKey)
  if type(group) == "string" then
    return assert(sourceResources[group], "transition route names a staged semantic resource")
  end
  assert(type(group) == "table", "transition route asset group is a table or semantic resource key")
  local normalized = {}
  for role, value in pairs(group) do
    if type(value) == "number" then
      normalized[role] = transitionResourceForRole(sourceResources, role, value, routeKey)
    elseif type(value) == "string" then
      normalized[role] = assert(sourceResources[value], "transition route names a staged semantic resource")
    elseif type(value) == "table" then
      local entries = {}
      for index, entry in ipairs(value) do
        entries[index] = type(entry) == "number" and transitionResourceForRole(sourceResources, role, entry, routeKey)
          or normalizeTransitionResourceGroup(sourceResources, entry, routeKey)
      end
      normalized[role] = #entries > 0 and entries or normalizeTransitionResourceGroup(sourceResources, value, routeKey)
    else
      error(
        Errors.new("BATTLE_TRANSITION_RESOURCE_UNRESOLVED", "transition route resource group is malformed", {
          role = role,
        }),
        0
      )
    end
  end
  return normalized
end

local function transitionRouteContext(sourceRoute)
  local context = {}
  for _, family in ipairs(TRANSITION_FAMILY_CONTEXT) do
    if sourceRoute.key:match(family.prefix) then
      for _, input in ipairs(family.inputs) do
        context[input] = true
      end
      break
    end
  end
  if sourceRoute.context ~= nil and sourceRoute.context.playerGender == true then
    context.playerGender = true
  end
  if sourceRoute.trainer ~= nil then
    context.transitionTrainer = true
  end
  if sourceRoute.messageRoute ~= nil and sourceRoute.trainerId == nil then
    context[sourceRoute.messageRoute == "transition/rival-name" and "rivalName" or "trainerName"] = true
  end
  return context
end

local function transitionRouteConsumesNameMessage(sourceRoute)
  local task = sourceRoute.task
  return type(task) == "table" and (task.kind == "overlay115-gym-rival-intro" or task.kind == "overlay115-elite-intro")
end

local function collectStrings(value, set)
  if type(value) == "string" then
    set[value] = true
  elseif type(value) == "table" then
    for _, nested in pairs(value) do
      collectStrings(nested, set)
    end
  end
end

local function normalizeTransitionRoute(sourceRoute, selector, sourceResources)
  local resourceSet = {}
  for _, resourceKey in ipairs(transitionResourcesForSelectors(sourceResources, { selector })) do
    resourceSet[resourceKey] = true
  end
  local groups = {}
  for _, groupName in ipairs(TRANSITION_ROUTE_GROUPS) do
    local sourceGroup = sourceRoute[groupName]
    if sourceGroup ~= nil then
      groups[groupName] = normalizeTransitionResourceGroup(sourceResources, sourceGroup, sourceRoute.key)
    end
  end
  if sourceRoute.particles ~= nil then
    local particles = {}
    for role, memberId in pairs(sourceRoute.particles) do
      local resourceKey = sourceResources["particle:" .. memberId]
      if resourceKey == nil then
        error(
          Errors.new("BATTLE_TRANSITION_RESOURCE_UNRESOLVED", "transition route particle payload is not staged", {
            memberId = memberId,
            route = sourceRoute.key,
          }),
          0
        )
      end
      particles[role] = resourceKey
    end
    groups.particles = particles
  end
  collectStrings(groups, resourceSet)
  local contextSet = transitionRouteContext(sourceRoute)
  local route = {
    role = sourceRoute.role,
    requiredContext = sortedSetValues(contextSet),
    resources = sortedSetValues(resourceSet),
    assetGroups = groups,
    trainer = sourceRoute.trainer ~= nil and { key = sourceRoute.trainer.key } or nil,
    task = sourceRoute.task,
    messages = transitionRouteConsumesNameMessage(sourceRoute) and sourceRoute.trainerId ~= nil and {
      sourceRoute.messageRoute .. "/" .. sourceRoute.trainerId,
    } or transitionRouteConsumesNameMessage(sourceRoute) and sourceRoute.messageRoute ~= nil and {
      sourceRoute.messageRoute,
    } or nil,
  }
  return route, resourceSet, contextSet
end

local function mergeTransitionRoute(routeKey, prior, route, resourceSet, contextSet)
  if prior.role ~= route.role then
    error(
      Errors.new("BATTLE_TRANSITION_ROUTE_CONFLICT", "semantic transition key has conflicting source roles", {
        route = routeKey,
      }),
      0
    )
  end
  if prior.task ~= nil and route.task ~= nil then
    error(
      Errors.new("BATTLE_TRANSITION_ROUTE_CONFLICT", "semantic transition key has conflicting source tasks", {
        route = routeKey,
      }),
      0
    )
  end
  route.task = route.task or prior.task
  for _, resourceKey in ipairs(prior.resources) do
    resourceSet[resourceKey] = true
  end
  route.resources = sortedSetValues(resourceSet)
  for _, input in ipairs(prior.requiredContext) do
    contextSet[input] = true
  end
  route.requiredContext = sortedSetValues(contextSet)
  if route.messages == nil then
    route.messages = prior.messages
  end
end

local function compileTransitionRoutes(sourceResources)
  local routes = {}
  local selectors = {}
  for selector in pairs(Sources.TRANSITION_SELECTOR_ROUTES) do
    selectors[#selectors + 1] = selector
  end
  table.sort(selectors)
  for _, selector in ipairs(selectors) do
    local sourceRoute = Sources.TRANSITION_SELECTOR_ROUTES[selector]
    local route, resourceSet, contextSet = normalizeTransitionRoute(sourceRoute, selector, sourceResources)
    local prior = routes[sourceRoute.key]
    if prior ~= nil then
      mergeTransitionRoute(sourceRoute.key, prior, route, resourceSet, contextSet)
    end
    routes[sourceRoute.key] = route
  end
  return routes
end

local function semanticCategoryRoute(category)
  local route = Sources.TRANSITION_PRESELECTION.categoryRoutes[category]
  if type(route) == "table" and route.fallback == true then
    return "setup-fallback"
  end
  if type(route) ~= "string" then
    error(
      Errors.new("BATTLE_TRANSITION_ROUTE_UNRESOLVED", "source category has no semantic transition route", {
        category = category,
      }),
      0
    )
  end
  return route
end

local function musicRoleForCategory(category)
  local sequenceSymbol = Sources.INTRO_MUSIC.rows[category + 1]
  assert(sequenceSymbol ~= nil, "every source category selects an intro sequence")
  local role = Sources.INTRO_MUSIC.roles[sequenceSymbol]
  if role == nil and sequenceSymbol == Sources.AUDIO_ROLES.kantoTrainer then
    role = "kanto-trainer"
  end
  assert(type(role) == "string", "every selected intro sequence has a semantic role")
  return role
end

local function normalizeInputRoutes(sourceRoutes, categories)
  local routes = {}
  for inputKey, routeKey in pairs(sourceRoutes) do
    local category = categories[routeKey]
    if category == nil then
      error(
        Errors.new("BATTLE_TRANSITION_ROUTE_UNRESOLVED", "source input has no semantic category route", {
          input = inputKey,
        }),
        0
      )
    end
    routes[inputKey] = semanticCategoryRoute(category)
  end
  return routes
end

local function normalizeInputMusicRoles(sourceRoutes, categories)
  local roles = {}
  for inputKey, routeKey in pairs(sourceRoutes) do
    local category = assert(categories[routeKey], "every source trainer or species route has a category")
    roles[inputKey] = musicRoleForCategory(category)
  end
  return roles
end

local function categoryRoutesForList(categories)
  local routes = {}
  for _, category in ipairs(categories) do
    routes[#routes + 1] = semanticCategoryRoute(category)
  end
  return routes
end

local function compileTransitionSelection()
  local sourcePreselection = Sources.TRANSITION_PRESELECTION
  local trainerClassRoutes =
    normalizeInputRoutes(sourcePreselection.trainerClasses, sourcePreselection.trainerCategoryByKey)
  local wildSpeciesRoutes = normalizeInputRoutes(sourcePreselection.wildSpecies, sourcePreselection.wildCategoryByKey)
  local trainerClassMusicRoles =
    normalizeInputMusicRoles(sourcePreselection.trainerClasses, sourcePreselection.trainerCategoryByKey)
  local wildSpeciesMusicRoles =
    normalizeInputMusicRoles(sourcePreselection.wildSpecies, sourcePreselection.wildCategoryByKey)
  local sourceRules = sourcePreselection.selectionRules
  local specialBattle = sourceRules.trainer.specialBattle
  local selection = {
    trainerClassRoutes = trainerClassRoutes,
    wildSpeciesRoutes = wildSpeciesRoutes,
    trainerClassMusicRoles = trainerClassMusicRoles,
    wildSpeciesMusicRoles = wildSpeciesMusicRoles,
    trainerRules = {
      inputs = { "trainerClass", "battleType" },
      specialBattle = {
        preserveRoute = semanticCategoryRoute(specialBattle.preserveCategory),
        preserveMusicRole = musicRoleForCategory(specialBattle.preserveCategory),
        defaultRoute = semanticCategoryRoute(specialBattle.defaultCategory),
        defaultMusicRole = musicRoleForCategory(specialBattle.defaultCategory),
        doublesRoute = semanticCategoryRoute(specialBattle.doublesCategory),
        doublesMusicRole = musicRoleForCategory(specialBattle.doublesCategory),
      },
      preserveRoutes = categoryRoutesForList(sourceRules.trainer.preserveCategories),
      doublesRoute = semanticCategoryRoute(sourceRules.trainer.doublesCategory),
      alternateTransitionRoute = semanticCategoryRoute(sourceRules.trainer.alternateCategory),
      unknownRoute = semanticCategoryRoute(41),
      unknownMusicRole = musicRoleForCategory(41),
      doublesMusicRole = musicRoleForCategory(sourceRules.trainer.doublesCategory),
      alternateMusicRole = musicRoleForCategory(sourceRules.trainer.alternateCategory),
    },
    wildRules = {
      inputs = { "wildSpecies", "battleType", "transitionMode" },
      specialMode = "wild-transition-special-case",
      fallbackRoute = semanticCategoryRoute(sourceRules.wild.fallbackCategory),
      fallbackMusicRole = musicRoleForCategory(sourceRules.wild.fallbackCategory),
      doublesRoute = semanticCategoryRoute(sourceRules.wild.doublesCategoryWhenCategoryAtLeast.category),
      doublesMusicRole = musicRoleForCategory(sourceRules.wild.doublesCategoryWhenCategoryAtLeast.category),
    },
    fallbackRoutes = {},
  }
  for selector = 0, 11 do
    local sourceRoute = Sources.TRANSITION_SELECTOR_ROUTES[selector]
    local context = assert(sourceRoute.context)
    selection.fallbackRoutes[selector + 1] = {
      route = sourceRoute.key,
      terrain = context.terrain,
      timeOfDay = context.timeOfDay,
      battleKind = context.isTrainer and "trainer" or "wild",
    }
  end
  return selection
end

local function transitionRouteCoverage(routes, resourceCatalog, messageEntries)
  local coverage = {}
  for routeKey, route in pairs(routes) do
    local identityParts = { "transition-route", routeKey, route.role }
    for _, input in ipairs(route.requiredContext) do
      identityParts[#identityParts + 1] = "context=" .. input
    end
    for _, resourceKey in ipairs(route.resources) do
      local descriptor = assert(resourceCatalog[resourceKey], "transition route resource is staged")
      identityParts[#identityParts + 1] = resourceKey .. "=" .. descriptor.contentIdentity
    end
    for _, messageKey in ipairs(route.messages or {}) do
      identityParts[#identityParts + 1] = messageKey .. "=" .. Hashing.hashLua(messageEntries[messageKey])
    end
    coverage["transition/" .. routeKey] = {
      kind = "transition-route",
      route = routeKey,
      closureIdentity = Hashing.sha1hex(table.concat(identityParts, "\n")),
      resources = route.resources,
      operations = { route.role },
    }
  end
  return coverage
end

local function collectSemanticResources(sources, closure, value)
  if type(value) == "string" then
    if sources.resourceCatalog[value] ~= nil then
      closure.resources[value] = true
    end
  elseif type(value) == "table" then
    for _, nested in pairs(value) do
      collectSemanticResources(sources, closure, nested)
    end
  end
end

local function collectMessageClosure(sources, closure, value, visited)
  if type(value) == "string" then
    if sources.resourceCatalog[value] ~= nil then
      closure.resources[value] = true
      return
    end
    if sources.messageEntries[value] ~= nil then
      closure.messages[value] = true
      return
    end
    local routeKey = sources.sourceMessageRouteKeys[value] or value
    local route = sources.normalizedMessageSourceRoutes[routeKey]
      or sources.messageRoutes[routeKey]
      or sources.dynamicMessageRoutes[value]
    if route ~= nil then
      closure.routes[routeKey] = true
      if not visited[routeKey] then
        visited[routeKey] = true
        collectMessageClosure(sources, closure, route, visited)
        return
      end
    end
    local dynamic = sources.dynamicMessageRoutes[value]
    if dynamic ~= nil and not visited[value] then
      visited[value] = true
      closure.routes[value] = true
      collectMessageClosure(sources, closure, dynamic, visited)
    end
  elseif type(value) == "table" then
    local firstRecord = value.firstRecord
    local recordCount = value.recordCount
    if type(firstRecord) == "string" and type(recordCount) == "number" then
      local prefix, firstIndex = firstRecord:match("^(.*)/(%d+)$")
      if prefix ~= nil then
        for offset = 0, recordCount - 1 do
          collectMessageClosure(sources, closure, prefix .. "/" .. (tonumber(firstIndex) + offset), visited)
        end
      end
    end
    for key, nested in pairs(value) do
      if key == "placeholderPlan" and nested == "battleMessageTags" then
        collectMessageClosure(sources, closure, "battle/message-template", visited)
      else
        collectMessageClosure(sources, closure, nested, visited)
      end
    end
  end
end

---@class BattleSemanticClosure
---@field resources table<string, boolean>
---@field messages table<string, boolean>
---@field routes table<string, boolean>

local function semanticRootClosure(sources, root)
  ---@type BattleSemanticClosure
  local closure = { resources = {}, messages = {}, routes = {} }
  local routeValue
  if root.kind == "menu-route" then
    routeValue = sources.menuRoutes[root.sourceRouteKey]
    if routeValue ~= nil then
      collectSemanticResources(sources, closure, routeValue.resources)
      collectMessageClosure(sources, closure, routeValue.messageEntries, {})
      collectMessageClosure(sources, closure, routeValue.messageRoutes, {})
    end
  elseif root.kind == "message-route" then
    routeValue = sources.normalizedMessageSourceRoutes[root.key]
      or sources.messageRoutes[root.sourceRouteKey]
      or sources.transitionMessageRoutes[root.sourceRouteKey]
    if routeValue ~= nil then
      collectMessageClosure(sources, closure, routeValue, { [root.key] = true })
    end
  elseif root.kind == "transition-route" then
    routeValue = sources.transitionRoutes[root.sourceRouteKey]
    if routeValue ~= nil then
      collectSemanticResources(sources, closure, routeValue.resources)
      collectMessageClosure(sources, closure, routeValue.messages, {})
    end
  end
  return routeValue, closure
end

local function semanticRootCoverage(sources, root, routeValue, closure)
  local resourceKeys = sortedSetValues(closure.resources)
  local identityParts = { root.kind, root.key, Hashing.hashLua(routeValue) }
  for _, resourceKey in ipairs(resourceKeys) do
    identityParts[#identityParts + 1] = resourceKey .. "=" .. sources.resourceCatalog[resourceKey].contentIdentity
  end
  for messageKey in pairs(closure.messages) do
    if sources.messageEntries[messageKey] ~= nil then
      identityParts[#identityParts + 1] = messageKey .. "=" .. Hashing.hashLua(sources.messageEntries[messageKey])
    end
  end
  for routeKey in pairs(closure.routes) do
    local closureRoute = sources.normalizedMessageSourceRoutes[routeKey]
      or sources.messageRoutes[routeKey]
      or sources.dynamicMessageRoutes[routeKey]
    if closureRoute ~= nil then
      identityParts[#identityParts + 1] = routeKey .. "=" .. Hashing.hashLua(closureRoute)
    end
  end
  local isMenu = root.kind == "menu-route"
  if isMenu then
    for _, fontRole in ipairs(routeValue.fontRoles) do
      identityParts[#identityParts + 1] = fontRole
        .. "="
        .. FieldFontCache.defPath(MENU_FONT_IDS[fontRole] or Sources.MENU_TEXT_FONT_ID)
    end
  end
  table.sort(identityParts)
  return {
    kind = root.kind,
    route = root.key,
    closureIdentity = Hashing.sha1hex(table.concat(identityParts, "\n")),
    resources = resourceKeys,
    operations = { root.kind },
    messageEntries = sortedSetValues(closure.messages),
    messageRoutes = sortedSetValues(closure.routes),
    fontRoles = isMenu and routeValue.fontRoles or {},
    assetRoles = isMenu and routeValue.assetRoles or {},
    assetBindings = isMenu and routeValue.assetBindings or {},
    requiredContext = isMenu and routeValue.requiredContext or {},
    programContext = root.kind == "message-route" and routeValue.programContext or nil,
  }
end

local function closeSemanticRoots(sources, semanticRoots, coverage)
  local failures = {}
  for _, root in ipairs(semanticRoots) do
    if coverage[root.key] == nil then
      local routeValue, closure = semanticRootClosure(sources, root)
      if routeValue == nil then
        failures[#failures + 1] = root.key .. ": source semantic route is not normalized"
      else
        coverage[root.key] = semanticRootCoverage(sources, root, routeValue, closure)
      end
    end
  end
  return failures
end

local function coverageBlockers(rootFailures, semanticRoots, coverage)
  local blockers = {}
  if #rootFailures > 0 then
    blockers[#blockers + 1] = "roots: " .. #rootFailures .. " source semantic roots did not close"
    for _, failure in ipairs(rootFailures) do
      blockers[#blockers + 1] = "roots: " .. failure
    end
  end
  local uncoveredRoots = 0
  for _, root in ipairs(semanticRoots) do
    if coverage[root.key] == nil then
      uncoveredRoots = uncoveredRoots + 1
    end
  end
  if uncoveredRoots > 0 then
    blockers[#blockers + 1] = "coverage: " .. uncoveredRoots .. " semantic roots have no closure identity"
  end
  return blockers
end

local function battlefieldSlots()
  local slots = {}
  for index, row in ipairs(Sources.SLOT_GEOMETRY) do
    slots[index] = {
      sideType = row.sideType,
      settledX = row.settledX,
      settledY = row.settledY,
      entryX = row.entryX,
      entryY = row.entryY,
      depth = row.depth,
      hudX = row.hudX,
      hudY = row.hudY,
      hudPriority = row.hudPriority,
      hudBgPriority = row.hudBgPriority,
    }
  end
  return slots
end

local function menuLayoutLayers()
  local layers = {}
  local indices = {}
  for _, layer in ipairs(Sources.MENU_LAYOUT.layers) do
    layers[#layers + 1] = { key = layer.key, x = layer.x, y = layer.y }
    indices[layer.key] = layer.index
  end
  return layers, indices
end

local function introSequenceKey(sequenceSymbol)
  return "audio/sequence/" .. sequenceSymbol
end

local function compileIntroMusic()
  local source = Sources.INTRO_MUSIC
  local routes = {}
  local routeKeys = {}
  local sourceRoutes = {}
  local function addRoute(sequenceSymbol, role)
    local routeKey = "battle/music/" .. role
    local sequenceKey = introSequenceKey(sequenceSymbol)
    if routeKeys[routeKey] == nil then
      local context = source.routeContexts[role]
      assert(context ~= nil, "every intro music role has a source context")
      routeKeys[routeKey] = true
      routes[#routes + 1] = {
        key = routeKey,
        sequenceKey = sequenceKey,
        context = copyStrings(context),
      }
    end
    return routeKey, sequenceKey
  end

  for rowIndex, sequenceSymbol in ipairs(source.rows) do
    local role = assert(source.roles[sequenceSymbol], "every source music row has a semantic role")
    local routeKey, sequenceKey = addRoute(sequenceSymbol, role)
    sourceRoutes[rowIndex] = {
      sequenceSymbol = sequenceSymbol,
      routeKey = routeKey,
      sequenceKey = sequenceKey,
      transitionFallback = source.transitionFallbackCategories[rowIndex - 1] == true,
    }
  end

  local kantoTrainerSymbol = Sources.AUDIO_ROLES.kantoTrainer
  local kantoTrainerRole = assert(source.roles[kantoTrainerSymbol], "Kanto trainer sequence has a semantic role")
  addRoute(kantoTrainerSymbol, kantoTrainerRole)

  local selection = source.selectionSound
  local selectionSequenceKey = introSequenceKey(selection.sequenceSymbol)
  return {
    inputs = copyStrings(source.inputs),
    inputTypes = source.inputTypes,
    routes = routes,
    sourceRoutes = sourceRoutes,
    kantoOverrides = copyStrings(source.kantoOverrides),
    kantoSelection = source.selectionRules.kantoOverride,
    selectionRules = {
      trainer = source.selectionRules.trainer,
      wild = source.selectionRules.wild,
    },
    transitionFallbackIndependent = source.transitionFallbackIndependent,
    selectionSound = {
      key = "battle/music/menu-selection",
      eventInput = selection.eventInput,
      sequenceKey = selectionSequenceKey,
    },
  }
end

local function provenanceRoles()
  local roles = {
    lowerChars = { narc = Sources.LOWER_NARC, member = ROLES.lowerChars },
    lowerPalette = { narc = Sources.LOWER_NARC, member = ROLES.lowerPalette },
    hudPalette = { narc = Sources.SCENE_NARC, member = ROLES.hudPalette },
    lowerObjPalette = { narc = Sources.SCENE_NARC, member = ROLES.lowerObjPalette },
    backdropScreen = { narc = Sources.LOWER_NARC, member = ROLES.backdropScreen },
    terrainCells0 = { narc = Sources.SCENE_NARC, member = ROLES.terrainCells0 },
    terrainAnim0 = { narc = Sources.SCENE_NARC, member = ROLES.terrainAnim0 },
    terrainCells1 = { narc = Sources.SCENE_NARC, member = ROLES.terrainCells1 },
    terrainAnim1 = { narc = Sources.SCENE_NARC, member = ROLES.terrainAnim1 },
    battleFont = { narc = "font", member = Sources.BATTLE_FONT_ID },
  }
  local function screenRoles(field, members, narc)
    local list = {}
    for _, memberId in ipairs(members) do
      list[#list + 1] = { narc = narc, member = memberId }
    end
    roles[field] = list
  end
  screenRoles("commandScreens", ROLES.commandScreens, Sources.LOWER_NARC)
  screenRoles("fightScreens", ROLES.fightScreens, Sources.LOWER_NARC)
  screenRoles("targetScreens", ROLES.targetScreens, Sources.LOWER_NARC)
  screenRoles("twoOptionScreens", ROLES.twoOptionScreens, Sources.LOWER_NARC)
  local function tripleRoles(field, role)
    roles[field] = {
      nanr = { narc = Sources.SCENE_NARC, member = role.nanr },
      ncer = { narc = Sources.SCENE_NARC, member = role.ncer },
      ncgr = { narc = Sources.SCENE_NARC, member = role.ncgr },
    }
  end
  tripleRoles("playerHud", ROLES.playerHud)
  tripleRoles("enemyHud", ROLES.enemyHud)
  roles.doublesHud = {
    playerLeft = {
      nanr = { narc = Sources.SCENE_NARC, member = ROLES.playerHudDoubleLeft.nanr },
      ncer = { narc = Sources.SCENE_NARC, member = ROLES.playerHudDoubleLeft.ncer },
      ncgr = { narc = Sources.SCENE_NARC, member = ROLES.playerHudDoubleLeft.ncgr },
    },
    playerRight = {
      nanr = { narc = Sources.SCENE_NARC, member = ROLES.playerHudDoubleRight.nanr },
      ncer = { narc = Sources.SCENE_NARC, member = ROLES.playerHudDoubleRight.ncer },
      ncgr = { narc = Sources.SCENE_NARC, member = ROLES.playerHudDoubleRight.ncgr },
    },
    enemyLeft = {
      nanr = { narc = Sources.SCENE_NARC, member = ROLES.enemyHudDoubleLeft.nanr },
      ncer = { narc = Sources.SCENE_NARC, member = ROLES.enemyHudDoubleLeft.ncer },
      ncgr = { narc = Sources.SCENE_NARC, member = ROLES.enemyHudDoubleLeft.ncgr },
    },
    enemyRight = {
      nanr = { narc = Sources.SCENE_NARC, member = ROLES.enemyHudDoubleRight.nanr },
      ncer = { narc = Sources.SCENE_NARC, member = ROLES.enemyHudDoubleRight.ncer },
      ncgr = { narc = Sources.SCENE_NARC, member = ROLES.enemyHudDoubleRight.ncgr },
    },
  }
  tripleRoles("arrow", ROLES.arrow)
  tripleRoles("cursor", ROLES.cursor)
  roles.gauges = {}
  for _, family in ipairs(ROLES.gauges) do
    roles.gauges[#roles.gauges + 1] = {
      nanr = { narc = Sources.SCENE_NARC, member = family.nanr },
      ncer = { narc = Sources.SCENE_NARC, member = family.ncer },
      ncgr = { narc = Sources.SCENE_NARC, member = family.ncgr },
    }
  end
  roles.baseChars = {}
  roles.basePalettes = {}
  for backgroundId = 0, 17 do
    roles.baseChars[#roles.baseChars + 1] = { narc = Sources.LOWER_NARC, member = Sources.baseCharMember(backgroundId) }
    local variants = backgroundId < Sources.OUTDOOR_BACKGROUNDS and 2 or 0
    for variant = 0, variants do
      roles.basePalettes[#roles.basePalettes + 1] =
        { narc = Sources.LOWER_NARC, member = Sources.basePaletteMember(backgroundId, variant) }
    end
  end
  return roles
end

local Rgb555 = require("libs.codec.src.Rgb555")
local BattlePresentationSchema = require("libs.assets.src.battle.BattlePresentationSchema")
local FieldMessageTokenizer = require("romdump.src.build.recipes.support.FieldMessageTokenizer")

local function bundleLiteral(value)
  local valueType = type(value)
  if valueType == "boolean" or valueType == "number" or valueType == "string" then
    return { kind = valueType, value = value }
  end
  assert(valueType == "table", "battle-global finalize contains an unsupported literal value")
  local keys = {}
  for key in pairs(value) do
    assert(type(key) == "number" or type(key) == "string", "battle-global finalize has an unsupported table key")
    keys[#keys + 1] = key
  end
  table.sort(keys, function(left, right)
    if type(left) ~= type(right) then
      return type(left) == "number"
    end
    return left < right
  end)
  local entries = {}
  for _, key in ipairs(keys) do
    local keyType = type(key)
    entries[#entries + 1] = {
      key = { kind = keyType, value = key },
      value = bundleLiteral(value[key]),
    }
  end
  return { kind = "table", entries = entries }
end

-- Builds the battle-presentation emit.bundle finalize payload from the
-- adopted grouped-leaf projections. The manifest, provenance, and
-- marker mirror the oracle compileGlobal bundle field-for-field;
-- coverage blockers fail closed here so no ready root can publish.
function BattleGlobal.buildBattleGlobalFinalize(results, romSha1, versionId)
  local function result(name)
    return assert(results[name], "battle-global finalize needs the adopted leaf result for " .. name)
  end
  local references = {}
  local referenceSeen = {}
  local function addReference(path)
    assert(type(path) == "string" and path ~= "", "battle-global finalize reference is required")
    if not referenceSeen[path] then
      referenceSeen[path] = true
      references[#references + 1] = path
    end
  end
  local images = {}
  local function registerImage(path, width, height, pixelsSha1)
    assert(
      type(pixelsSha1) == "string" and #pixelsSha1 == 40,
      "battle-global finalize image lacks its pixels sha1: " .. tostring(path)
    )
    addReference(path)
    if images[path] == nil then
      images[path] = { width = width, height = height, pixelsSha1 = pixelsSha1 }
    end
  end
  local rawFiles = {}
  local function registerRaw(path, sha1)
    addReference(path)
    rawFiles[path] = sha1
  end
  local resourceCatalog = {}
  local resourcePayloads = {}
  local function stageCatalogResource(resourceKey, descriptor, payload)
    local path = BattlePresentationCache.globalResourcePath(resourceKey)
    resourceCatalog[resourceKey] = {
      kind = descriptor.kind,
      contentIdentity = descriptor.contentIdentity,
      format = descriptor.format,
      geometry = descriptor.geometry,
      path = path,
    }
    resourcePayloads[path] = payload
    addReference(path)
  end
  local function payloadColors(payload)
    local colors = {}
    for index, color in ipairs(payload.colors) do
      colors[index] = { r = color.r, g = color.g, b = color.b }
    end
    return colors
  end
  local function paletteColors(paletteResult)
    local colors = {}
    for index, entry in ipairs(paletteResult.entries) do
      colors[index] = { r = entry.r, g = entry.g, b = entry.b }
    end
    return colors
  end
  local function paletteWords(colors)
    local words = {}
    for index, color in ipairs(colors) do
      local r = math.floor((color.r * 31 + 127) / 255)
      local g = math.floor((color.g * 31 + 127) / 255)
      local b = math.floor((color.b * 31 + 127) / 255)
      local word = Rgb555.encode(r, g, b)
      local decoded = Rgb555.decode(word)
      assert(
        decoded.r == color.r and decoded.g == color.g and decoded.b == color.b,
        "decoded palette preserves its source RGB555 word at " .. index
      )
      words[index] = word
    end
    return words
  end
  local function rendersByKey(leafName)
    local byKey = {}
    for _, entry in ipairs(result(leafName).renders) do
      byKey[entry.key] = entry
      registerImage(entry.path, entry.width, entry.height, entry.pixelsSha1)
      if entry.sourceIndexPath ~= nil then
        registerRaw(entry.sourceIndexPath, entry.sourceIndexSha1)
      end
    end
    return byKey
  end
  local function catalogByKey(leafName)
    local byKey = {}
    for _, entry in ipairs(result(leafName).resources) do
      byKey[entry.key] = entry
    end
    return byKey
  end

  -- Lower strip, shadow, and pulse slices.
  do
    local strip = result("battle-global.lower-strip")
    registerImage(strip.path, strip.width, strip.height, strip.pixelsSha1)
    local shadow = result("battle-global.shadow")
    registerImage(shadow.path, shadow.width, shadow.height, shadow.pixelsSha1)
  end
  local lowerPaletteColors = paletteColors(result("battle-global.lower-palette"))
  local pulseResult = result("battle-global.pulse")
  registerImage(pulseResult.maskPath, pulseResult.width, pulseResult.height, pulseResult.maskSha1)
  addReference(pulseResult.path)
  local pulseMaskPath = pulseResult.maskPath

  -- Background variant palettes and the lower-variant records.
  local lowerVariants = {}
  do
    local byKey = catalogByKey("battle-global.catalog-variant-palettes")
    for backgroundId = 0, 17 do
      local background = Sources.BACKGROUNDS[backgroundId + 1]
      local base = payloadColors(byKey["base-" .. backgroundId].payload)
      local touch = payloadColors(byKey["touch-" .. backgroundId].payload)
      lowerVariants[background] = { base = { colors = base }, touch = { colors = touch } }
    end
  end

  -- Menus, tilemap catalog, backgrounds, and feedback patches.
  local menuTilemapProvenance = {}
  local menusByKey = rendersByKey("battle-global.menus")
  local variantsByKey = {}
  for _, entry in ipairs(result("battle-global.variants").renders) do
    variantsByKey[entry.key] = entry
  end
  do
    local tilemaps = catalogByKey("battle-global.catalog-tilemaps")
    for _, group in ipairs(MENU_GROUPS) do
      for index, memberId in ipairs(group.members) do
        local name = group.names[index]
        local tilemapKey = menuTilemapKey(name)
        local entry = tilemaps[tilemapKey]
        assert(entry ~= nil, "menu tilemap catalog carries " .. tilemapKey)
        stageCatalogResource(
          tilemapKey,
          { kind = "map", contentIdentity = entry.contentIdentity, format = entry.format, geometry = entry.geometry },
          entry.payload
        )
        menuTilemapProvenance[tilemapKey] = { archive = LOWER, memberId = memberId }
      end
    end
  end
  local function sourceIndexRecord(entry, plane)
    return {
      path = entry.sourceIndexPath,
      format = "source-index-rgba8",
      plane = plane,
      width = entry.width,
      height = entry.height,
    }
  end
  local function compileMenu(group)
    local feedback = Sources.MENU_FEEDBACK[group.feedbackKey]
    local planes = Sources.MENU_PLANES[group.groupKey]
    local templates = Sources.MENU_TEMPLATES[group.groupKey]
    local screens = {}
    for index, memberId in ipairs(group.members) do
      local name = group.names[index]
      local base = assert(menusByKey[name], "menu render carries " .. name)
      local backgrounds, touchBackgrounds
      for backgroundId = 0, 17 do
        local background = Sources.BACKGROUNDS[backgroundId + 1]
        local dashed = background:gsub("_", "-")
        local variant = variantsByKey[name .. "-" .. dashed]
        if variant ~= nil and variant.pixelsSha1 ~= base.pixelsSha1 then
          registerImage(variant.path, variant.width, variant.height, variant.pixelsSha1)
          backgrounds = backgrounds or {}
          backgrounds[background] = variant.path
        end
        local touch = variantsByKey[name .. "-touch-" .. dashed]
        if touch ~= nil and touch.pixelsSha1 ~= base.pixelsSha1 then
          registerImage(touch.path, touch.width, touch.height, touch.pixelsSha1)
          touchBackgrounds = touchBackgrounds or {}
          touchBackgrounds[background] = touch.path
        end
      end
      local entry = {
        image = BattlePresentationCache.globalImagePath(name),
        sourceIndices = sourceIndexRecord(base, "subBg"),
        width = base.width,
        height = base.height,
        tilemapKey = menuTilemapKey(name),
        plane = planes[index],
        template = templates.templates[index],
        priority = templates.priorities[index],
        backgrounds = backgrounds,
        touchBackgrounds = touchBackgrounds,
        pulse = memberId == Sources.MENU_PULSE_SCREEN,
      }
      if feedback ~= nil and index == feedback.screenIndex then
        entry.feedback = {}
        for _, button in ipairs(feedback.buttons) do
          local states = {}
          for state in pairs(feedback.states) do
            local variantName = name .. "-" .. button.id:gsub("[^%w]+", "-"):gsub("%-+$", "") .. "-" .. state
            local patch = assert(menusByKey[variantName], "menu feedback render carries " .. variantName)
            states[state] = {
              image = patch.path,
              x = button.left * 8,
              y = button.top * 8,
              width = patch.width,
              height = patch.height,
              sourceIndices = sourceIndexRecord(patch, "subBg"),
            }
          end
          entry.feedback[button.id] = states
        end
      end
      screens[#screens + 1] = entry
    end
    return { image = screens[1].image, screens = screens }
  end
  local command = compileMenu(MENU_GROUPS[1])
  local moves = compileMenu(MENU_GROUPS[2])
  local target = compileMenu(MENU_GROUPS[3])
  do
    local buttonSource = Sources.TARGET_BUTTONS
    local function patchRecord(key, rect)
      local patch = assert(menusByKey[key], "menu target patch carries " .. key)
      registerImage(patch.path, patch.width, patch.height, patch.pixelsSha1)
      return {
        image = patch.path,
        x = rect.left * 8,
        y = rect.top * 8,
        width = patch.width,
        height = patch.height,
        sourceIndices = sourceIndexRecord(patch, "subBg"),
      }
    end
    local cleared = assert(
      menusByKey[MENU_GROUPS[3].names[buttonSource.frameScreenIndex] .. "-cleared"],
      "menu target frame screen stages cleared"
    )
    registerImage(cleared.path, cleared.width, cleared.height, cleared.pixelsSha1)
    local frameEntry = target.screens[buttonSource.frameScreenIndex]
    frameEntry.image = cleared.path
    frameEntry.sourceIndices = sourceIndexRecord(cleared, "subBg")
    local empty = {}
    for _, button in ipairs(buttonSource.empty) do
      empty[button.id] = patchRecord("menu-target-empty-" .. button.id:gsub("[^%w]+", "-"), button)
    end
    target.screens[buttonSource.buttonScreenIndex].targetButtons = { empty = empty }
    local frames = {}
    for _, button in ipairs(buttonSource.empty) do
      frames[button.id] = patchRecord("menu-target-frame-" .. button.id:gsub("[^%w]+", "-"), button)
    end
    local links = {}
    for _, link in ipairs(buttonSource.links) do
      links[link.id] = patchRecord("menu-target-link-" .. link.id:gsub("[^%w]+", "-"), link)
    end
    target.screens[buttonSource.frameScreenIndex].targetButtons = { frames = frames, links = links }
  end
  local twoOption = compileMenu(MENU_GROUPS[4])

  -- Move-type buttons from the scan-backed grouped job.
  do
    local buttonSource = Sources.MOVE_BUTTONS
    local feedback = Sources.MENU_FEEDBACK.moves
    local moveRenders = rendersByKey("battle-global.move-buttons")
    local typeButtons = {}
    for slot = 0, 3 do
      local button = feedback.buttons[slot + 1]
      assert(button.id == "move:" .. slot, "fight feedback lists the move buttons in slot order")
      local types, typeSourceIndices = {}, {}
      for typeId = 0, buttonSource.typePalettes.count - 1 do
        local typeKey = MonSources.typeKeys[typeId]
        local states, indexStates = {}, {}
        for _, state in ipairs({ "normal", "pressed" }) do
          local key = "menu-fight-move-" .. slot .. "-" .. typeKey .. "-" .. state
          local entry = assert(moveRenders[key], "move button render carries " .. key)
          states[state] = entry.path
          indexStates[state] = sourceIndexRecord(entry, "subBg")
        end
        types[typeKey] = states
        typeSourceIndices[typeKey] = indexStates
      end
      local emptyEntry =
        assert(moveRenders["menu-fight-move-" .. slot .. "-empty"], "move button empty render carries slot " .. slot)
      typeButtons[slot + 1] = {
        x = button.left * 8,
        y = button.top * 8,
        width = emptyEntry.width,
        height = emptyEntry.height,
        types = types,
        empty = emptyEntry.path,
        sourceIndices = {
          empty = sourceIndexRecord(emptyEntry, "subBg"),
          types = typeSourceIndices,
        },
      }
    end
    moves.screens[1].moveButtons = typeButtons
  end

  -- HUD sprites from tile strips, animation metadata, and catalog cells.
  local hudCellsByKey = catalogByKey("battle-global.catalog-hud-cells")
  local function summarizeMeta(sequence)
    local frames = {}
    for index, frame in ipairs(sequence.frames) do
      frames[index] = {
        cell = frame.cell,
        duration = frame.duration,
        x = frame.translateX,
        y = frame.translateY,
      }
    end
    return { playMode = sequence.playMode, loopStartFrameIdx = sequence.loopStartFrameIdx, frames = frames }
  end
  local function metaSequences(leafName)
    return result(leafName).sequences
  end
  local function selectMetaAnimation(leafName, animIndex)
    local sequences = metaSequences(leafName)
    if animIndex == nil then
      assert(#sequences == 1, "sprite keeps " .. #sequences .. " animations, expected exactly one")
      animIndex = 1
    end
    local sequence = sequences[animIndex]
    assert(sequence ~= nil, "sprite animation is missing")
    return summarizeMeta(sequence)
  end
  local function checkHudTileBanks(cells, label)
    local tileBanks = {}
    for _, cell in ipairs(cells) do
      for _, obj in ipairs(cell.objs) do
        if not obj.disabled then
          local tilesWide, tilesHigh = obj.width / 8, obj.height / 8
          assert(tilesWide % 1 == 0 and tilesHigh % 1 == 0, label .. " OAM sprites use complete tiles")
          for tileIndex = obj.tile, obj.tile + tilesWide * tilesHigh - 1 do
            local previousBank = tileBanks[tileIndex]
            assert(
              previousBank == nil or previousBank == obj.palette,
              label .. " reuses a source tile across OBJ palette banks"
            )
            tileBanks[tileIndex] = obj.palette
          end
        end
      end
    end
  end
  local hudComponentBytes
  do
    local hex = Sources.HUD_COMPONENTS.hex
    local parts = {}
    for index = 1, #hex, 2 do
      parts[#parts + 1] = string.char(tonumber(hex:sub(index, index + 1), 16))
    end
    hudComponentBytes = table.concat(parts)
  end
  local function compileHudSprite(spec)
    local tiles = result("battle-global." .. spec.name)
    registerImage(tiles.path, tiles.width, tiles.height, tiles.pixelsSha1)
    if tiles.sourceIndexPath ~= nil then
      registerRaw(tiles.sourceIndexPath, tiles.sourceIndexSha1)
    end
    local palette = paletteColors(result("battle-global.palette-" .. spec.paletteLeaf))
    local cells = hudCellsByKey["hud-cells/" .. spec.name].payload.cells
    checkHudTileBanks(cells, spec.name)
    local section = {
      image = tiles.path,
      cells = cells,
      animation = selectMetaAnimation("battle-global." .. spec.name .. "-meta", spec.animIndex),
      palette = { colors = palette },
    }
    if spec.appends then
      local totalTiles = tiles.width / 8
      local componentBase = totalTiles - Sources.HUD_COMPONENTS.tileCount - 11
      section.componentBase = componentBase
      section.componentCount = Sources.HUD_COMPONENTS.tileCount
      section.digitBase = componentBase + Sources.HUD_COMPONENTS.tileCount
    end
    if spec.mainObj then
      section.paletteSource = { firstSlot = spec.sourceBase, words = paletteWords(palette) }
    end
    if spec.sourceBase ~= nil then
      section.sourceIndices = {
        path = tiles.sourceIndexPath,
        format = "source-index-rgba8",
        plane = spec.plane or "subObj",
        width = tiles.width,
        height = tiles.height,
      }
    end
    return section
  end
  local hudSpecs = {
    {
      name = "hud-player",
      paletteLeaf = "hud",
      appends = true,
      sourceBase = Sources.MAIN_OBJ_PALETTE_BASE.hud,
      plane = "mainObj",
      mainObj = true,
    },
    {
      name = "hud-enemy",
      paletteLeaf = "hud",
      appends = true,
      sourceBase = Sources.MAIN_OBJ_PALETTE_BASE.hud,
      plane = "mainObj",
      mainObj = true,
    },
    {
      name = "hud-doubles-player-left",
      paletteLeaf = "hud",
      appends = true,
      sourceBase = Sources.MAIN_OBJ_PALETTE_BASE.hud,
      plane = "mainObj",
      mainObj = true,
    },
    {
      name = "hud-doubles-player-right",
      paletteLeaf = "hud",
      appends = true,
      sourceBase = Sources.MAIN_OBJ_PALETTE_BASE.hud,
      plane = "mainObj",
      mainObj = true,
    },
    {
      name = "hud-doubles-enemy-left",
      paletteLeaf = "hud",
      appends = true,
      sourceBase = Sources.MAIN_OBJ_PALETTE_BASE.hud,
      plane = "mainObj",
      mainObj = true,
    },
    {
      name = "hud-doubles-enemy-right",
      paletteLeaf = "hud",
      appends = true,
      sourceBase = Sources.MAIN_OBJ_PALETTE_BASE.hud,
      plane = "mainObj",
      mainObj = true,
    },
    {
      name = "hud-safari",
      paletteLeaf = "safari-hud",
      sourceBase = Sources.MAIN_OBJ_PALETTE_BASE.safariHud,
      plane = "mainObj",
      mainObj = true,
    },
    { name = "arrow", paletteLeaf = "lower-obj" },
    {
      name = "cursor",
      paletteLeaf = "cursor",
      sourceBase = 3 * 16 + 112,
      animIndex = 1,
    },
  }
  for index = 0, 1 do
    hudSpecs[#hudSpecs + 1] = {
      name = "gauge-" .. index,
      paletteLeaf = "lower-obj",
      sourceBase = 3 * 16,
      animIndex = 1,
    }
  end
  local hudSections = {}
  for _, spec in ipairs(hudSpecs) do
    hudSections[spec.name] = compileHudSprite(spec)
  end
  do
    local sequences = metaSequences("battle-global.arrow-meta")
    assert(#sequences == 1, "arrow keeps " .. #sequences .. " animations, expected one")
    local frames = sequences[1].frames
    assert(#frames == #Sources.ARROW_DURATIONS, "arrow keeps " .. #frames .. " cells, expected six")
    for index, frame in ipairs(frames) do
      assert(
        frame.cell == index - 1 and frame.duration == Sources.ARROW_DURATIONS[index],
        "arrow frame " .. index .. " duration does not match the source table"
      )
    end
    local cursor = hudSections.cursor
    cursor.animations = {}
    for index, sequence in ipairs(metaSequences("battle-global.cursor-meta")) do
      cursor.animations[index] = summarizeMeta(sequence)
    end
    for index = 0, 1 do
      local section = hudSections["gauge-" .. index]
      section.animations = {}
      for animIndex, sequence in ipairs(metaSequences("battle-global.gauge-" .. index .. "-meta")) do
        section.animations[animIndex] = summarizeMeta(sequence)
      end
    end
  end
  local safariProjectiles = {}
  for _, projectileKey in ipairs({ "bait", "mud" }) do
    safariProjectiles[projectileKey] = {}
    for _, clipName in ipairs({ "flight", "landed" }) do
      local leafResult = result("battle-global.safari-projectile-" .. projectileKey .. "-" .. clipName)
      local frames = {}
      for index, frame in ipairs(leafResult.frames) do
        registerImage(frame.path, frame.width, frame.height, frame.pixelsSha1)
        frames[index] = {
          drawableKey = "safari-projectile:" .. projectileKey .. ":" .. clipName .. ":" .. frame.frameId,
          image = frame.path,
          width = frame.width,
          height = frame.height,
          durationTicks = frame.duration,
        }
      end
      assert(#frames >= 1, "safari projectile " .. projectileKey .. " " .. clipName .. " exposes cells")
      safariProjectiles[projectileKey][clipName] = {
        playMode = leafResult.playMode,
        loopStartFrameIdx = leafResult.loopStartFrameIdx,
        frames = frames,
      }
    end
  end
  local doublesHud = {
    playerLeft = hudSections["hud-doubles-player-left"],
    playerRight = hudSections["hud-doubles-player-right"],
    enemyLeft = hudSections["hud-doubles-enemy-left"],
    enemyRight = hudSections["hud-doubles-enemy-right"],
  }
  local partyGauges = { hudSections["gauge-0"], hudSections["gauge-1"] }
  local terrainHud = {
    type0 = {
      cells = hudCellsByKey["terrain-cells-0"].payload.cells,
      animation = selectMetaAnimation("battle-global.terrain0-meta"),
    },
    type1 = {
      cells = hudCellsByKey["terrain-cells-1"].payload.cells,
      animation = selectMetaAnimation("battle-global.terrain1-meta"),
    },
  }

  -- Text palettes spliced from their source-member palette leaves.
  local textPalettes = {}
  do
    local byMember = {}
    local ordered = {}
    local function noteMember(archive, memberId, leafIndex)
      local key = archive .. "|" .. memberId
      if byMember[key] == nil then
        byMember[key] = paletteColors(result("battle-global.text-palette-" .. leafIndex))
        ordered[#ordered + 1] = key
      end
    end
    local leafIndex = 0
    local memberLeaf = {}
    for _, role in ipairs(sortedKeys(Sources.TEXT_PALETTES)) do
      local source = Sources.TEXT_PALETTES[role]
      local base = source.base or source
      local function leafFor(archive, memberId)
        local key = archive .. "|" .. memberId
        if memberLeaf[key] == nil then
          leafIndex = leafIndex + 1
          memberLeaf[key] = leafIndex
        end
        return memberLeaf[key]
      end
      noteMember(base.narc, base.member, leafFor(base.narc, base.member))
      if source.fontBank ~= nil then
        noteMember(source.fontBank.narc, source.fontBank.member, leafFor(source.fontBank.narc, source.fontBank.member))
      end
      if source.patch ~= nil then
        noteMember(source.patch.archive, source.patch.member, leafFor(source.patch.archive, source.patch.member))
      end
    end
    for role, source in pairs(Sources.TEXT_PALETTES) do
      local base = source.base or source
      local baseColors = byMember[base.narc .. "|" .. base.member]
      local colors = {}
      for index = 1, source.banks * 16 do
        local color = baseColors[index]
        assert(color ~= nil, role .. " text palette carries its source banks")
        colors[index] = { r = color.r, g = color.g, b = color.b }
      end
      local patchBank = 0
      if source.fontBank ~= nil then
        local bank = source.fontBank.bank
        local fontColors = byMember[source.fontBank.narc .. "|" .. source.fontBank.member]
        for slot = 0, 15 do
          colors[bank * 16 + slot + 1] =
            { r = fontColors[slot + 1].r, g = fontColors[slot + 1].g, b = fontColors[slot + 1].b }
        end
        patchBank = bank
      end
      if source.patch ~= nil then
        local patched = byMember[source.patch.archive .. "|" .. source.patch.member]
        for slot, sourceIndex in pairs(source.patch.slots) do
          local replacement = patched[sourceIndex + 1]
          colors[patchBank * 16 + slot + 1] = { r = replacement.r, g = replacement.g, b = replacement.b }
        end
      end
      textPalettes[role] = { colors = colors }
    end
  end

  -- Messages: bank payloads staged by the bank leaves; entries and
  -- routes rebuilt from their token projections.
  local messageBanks = {}
  local bankProvenance = {}
  local messageDependencies = {}
  local bankEntriesByRole = {}
  for _, role in ipairs(sortedSetValues(Sources.MESSAGE_BANKS)) do
    local bankResult = result("battle-global.message-" .. role)
    local entriesById = {}
    local records = {}
    local tokenCount = 0
    for index, entry in ipairs(bankResult.entries) do
      assert(entry.tokenRecords ~= nil, "message bank entry lacks token records: " .. role)
      entriesById[entry.id] = entry
      records[index] = { tokens = entry.tokenRecords }
      tokenCount = tokenCount + #entry.tokenRecords
    end
    bankEntriesByRole[role] = entriesById
    local resourceKey = Sources.MESSAGE_BANK_RESOURCE_KEYS[role]
    messageBanks[role] = resourceKey
    stageCatalogResource(resourceKey, {
      kind = "message",
      contentIdentity = bankResult.bankSha1,
      format = "hgss-message-bank-tokens-v1",
      geometry = { recordCount = bankResult.bankEntryCount, tokenCount = tokenCount },
    }, { format = "HGSS_MSG_BANK", records = records })
    bankProvenance[role] = {
      archive = Sources.MENU_MESSAGE_BANK,
      memberId = Sources.MESSAGE_BANKS[role],
      contentIdentity = bankResult.bankSha1,
    }
    messageDependencies[#messageDependencies + 1] = {
      name = "messages:member:" .. Sources.MESSAGE_BANKS[role],
      role = role,
      sha1 = bankResult.bankSha1,
    }
  end

  -- Trainer message index tables (offsets validated against pairs).
  local trainerTableProvenance, trainerPairs
  do
    local tables = Sources.TRAINER_MESSAGE_TABLES
    local offsetsEntry = catalogByKey("battle-global.catalog-trainer-offsets")["trainer-message-index/offsets"]
    local pairsEntry = catalogByKey("battle-global.catalog-trainer-pairs")["trainer-message-index/pairs"]
    stageCatalogResource("trainer-message-index/offsets", {
      kind = "message",
      contentIdentity = offsetsEntry.contentIdentity,
      format = offsetsEntry.format,
      geometry = offsetsEntry.geometry,
    }, offsetsEntry.payload)
    stageCatalogResource("trainer-message-index/pairs", {
      kind = "message",
      contentIdentity = pairsEntry.contentIdentity,
      format = pairsEntry.format,
      geometry = pairsEntry.geometry,
    }, pairsEntry.payload)
    local offsets = offsetsEntry.payload.offsets
    trainerPairs = pairsEntry.payload.records
    assert(
      offsetsEntry.payload.format == "HGSS_TRAINER_MESSAGE_OFFSETS"
        and pairsEntry.payload.format == "HGSS_TRAINER_MESSAGE_PAIRS",
      "trainer message tables carry their payload formats"
    )
    for index, offset in ipairs(offsets) do
      assert(
        offset % 4 == 0 and offset <= #trainerPairs * 4,
        "trainer offset escapes its pair table at trainer index " .. (index - 1)
      )
    end
    trainerTableProvenance = {
      offsets = {
        archive = tables.offsetsArchive,
        memberId = tables.memberId,
        contentIdentity = offsetsEntry.contentIdentity,
        recordCount = offsetsEntry.geometry.recordCount,
      },
      pairs = {
        archive = tables.pairsArchive,
        memberId = tables.memberId,
        contentIdentity = pairsEntry.contentIdentity,
        recordCount = pairsEntry.geometry.recordCount,
      },
    }
  end

  local messageEntries = {}
  local messageProvenance = {}
  local evolutionProvenance = {}
  do
    local scriptEntries = bankEntriesByRole.scriptController
    for _, key in ipairs(sortedSetValues(Sources.MENU_MESSAGES)) do
      local messageId = Sources.MENU_MESSAGES[key]
      local entry = assert(scriptEntries[messageId], "menu message entry exists: " .. key)
      messageEntries[key] = { tokens = entry.tokenRecords }
      messageProvenance[key] = messageId
    end
    for _, key in ipairs(sortedSetValues(Sources.MESSAGE_RECORDS)) do
      local source = Sources.MESSAGE_RECORDS[key]
      local entry = assert(bankEntriesByRole[source.bank][source.messageId], "message record entry exists: " .. key)
      messageEntries[key] = { tokens = entry.tokenRecords }
      messageProvenance[key] = { bankRole = source.bank, messageId = source.messageId }
    end
    for _, messageId in ipairs(Sources.EVOLUTION_MESSAGE_IDS) do
      local key = "evolution/" .. tostring(messageId)
      local entry = assert(scriptEntries[messageId], "evolution message entry exists: " .. key)
      messageEntries[key] = { tokens = entry.tokenRecords }
      evolutionProvenance[key] = {
        bankRole = "scriptController",
        memberId = Sources.MESSAGE_BANKS.scriptController,
        messageId = messageId,
      }
      messageProvenance[key] = evolutionProvenance[key]
    end
    local battleSpeechKinds =
      { [1] = true, [4] = true, [8] = true, [13] = true, [14] = true, [15] = true, [16] = true, [20] = true }
    for pairIndex, pair in ipairs(trainerPairs) do
      local key = nil
      if battleSpeechKinds[pair.messageKind] then
        key = "battle/trainer-speech/"
          .. TrainerCatalogCompiler.speechSelector(pair.trainerIndex)
          .. "/"
          .. tostring(pair.messageKind)
      end
      if key ~= nil and messageEntries[key] == nil then
        local messageId = pairIndex - 1
        local entry = assert(
          bankEntriesByRole.trainerPairLookup[messageId],
          "trainer battle speech record exists for pair " .. pairIndex
        )
        messageEntries[key] = { tokens = entry.tokenRecords }
        messageProvenance[key] = { bankRole = "trainerPairLookup", messageId = messageId }
      end
    end
  end
  local messageRoutes = {}
  for routeKey, route in pairs(Sources.MENU_MESSAGE_ROUTES) do
    messageRoutes[routeKey] = {
      inputs = route.inputs,
      template = route.template,
      templates = route.templates,
      variants = route.variants,
      branches = route.branches,
    }
  end
  local dynamicMessageRoutes = {
    captureShake = {
      bank = messageBanks[Sources.MESSAGE_ROUTES.captureShake.bank],
      input = Sources.MESSAGE_ROUTES.captureShake.input,
      firstRecord = Sources.MESSAGE_ROUTES.captureShake.firstRecord,
      minimum = Sources.MESSAGE_ROUTES.captureShake.minimum,
      maximum = Sources.MESSAGE_ROUTES.captureShake.maximum,
      recordCount = Sources.MESSAGE_ROUTES.captureShake.recordCount,
    },
    metBillPCTransfer = {
      banks = { messageBanks.scriptController },
      inputs = Sources.MESSAGE_ROUTES.metBillPCTransfer.inputs,
      cases = Sources.MESSAGE_ROUTES.metBillPCTransfer.cases,
    },
    frontierTrainerSpeech = {
      banks = {
        messageBanks.frontierTrainerProfileZero,
        messageBanks.frontierTrainerProfileFallback,
      },
      inputs = Sources.MESSAGE_ROUTES.frontierTrainerSpeech.inputs,
      profilePredicate = Sources.MESSAGE_ROUTES.frontierTrainerSpeech.profilePredicate,
      recordFormula = Sources.MESSAGE_ROUTES.frontierTrainerSpeech.recordFormula,
    },
    trainerPairSpeech = {
      bank = messageBanks.trainerPairLookup,
      inputs = Sources.MESSAGE_ROUTES.trainerPairSpeech.inputs,
      selection = {
        lookup = Sources.MESSAGE_ROUTES.trainerPairSpeech.selection.lookup,
        offsetsResource = Sources.TRAINER_MESSAGE_TABLES.offsetsResource,
        pairsResource = Sources.TRAINER_MESSAGE_TABLES.pairsResource,
        offsetSelection = Sources.TRAINER_MESSAGE_TABLES.offsetSelection,
        pairSelection = Sources.TRAINER_MESSAGE_TABLES.pairSelection,
      },
    },
    tutorialAuthor = {
      bank = messageBanks.tutorialAuthor,
      input = Sources.MESSAGE_ROUTES.tutorialAuthor.input,
      variants = Sources.MESSAGE_ROUTES.tutorialAuthor.variants,
    },
  }
  local normalizedMessageSourceRoutes = compileMessageSourceRoutes(messageBanks, resourceCatalog)
  local placeholderBanks = {}
  for placeholderRole, bankRole in pairs(Sources.MESSAGE_PLACEHOLDER_BANKS) do
    placeholderBanks[placeholderRole] = messageBanks[bankRole]
  end
  local placeholderSchemas = {}
  for role, sourceSchema in pairs(Sources.MESSAGE_PLACEHOLDER_SCHEMAS) do
    placeholderSchemas[role] = { bank = messageBanks[sourceSchema.bankRole], input = sourceSchema.input }
  end
  local messageTagSchemas = {}
  for sourceTag, slots in pairs(Sources.MESSAGE_TAG_SCHEMAS) do
    local key = sourceTag:gsub("^TAG_", ""):lower():gsub("_", "-")
    messageTagSchemas[key] = slots
  end
  local messageTagInputs = {}
  for role, resolver in pairs(Sources.MESSAGE_TAG_CONTEXT_RESOLVERS) do
    messageTagInputs[role] = { input = resolver.input, output = resolver.result, selection = resolver.selectors }
  end
  local messageTemplateInputs = {}
  for role, sourceInput in pairs(Sources.MESSAGE_TEMPLATE_INPUTS) do
    messageTemplateInputs[role] = {
      input = sourceInput.input,
      dependency = sourceInput.dependency,
      supported = sourceInput.supported,
      reason = sourceInput.reason,
    }
  end
  local transitionNameKey = "transition/trainer-name"
  local transitionMessageProvenance = {
    archive = Sources.MENU_MESSAGE_BANK,
    memberId = Sources.TRANSITION_MESSAGE_MEMBER,
    messageId = Sources.TRANSITION_MESSAGE_ID,
  }
  do
    local nameEntry =
      assert(bankEntriesByRole.transitionName[Sources.TRANSITION_MESSAGE_ID], "transition name text exists")
    local transitionNameTokens = nameEntry.tokenRecords
    messageEntries[transitionNameKey] = { tokens = transitionNameTokens }
    for _, sourceRoute in pairs(Sources.TRANSITION_SELECTOR_ROUTES) do
      local trainerId = sourceRoute.trainerId
      if trainerId ~= nil then
        local nameTokensEntry = assert(
          bankEntriesByRole.trainerNamePlaceholder[trainerId],
          "transition trainer name exists: " .. tostring(trainerId)
        )
        local nameGlyphs, glyphFailure =
          FieldMessageTokenizer.trainerNameGlyphArray(nameTokensEntry.tokenRecords, charmap)
        assert(nameGlyphs ~= nil, "transition trainer name is a glyph sequence: " .. tostring(glyphFailure))
        local expanded = {}
        for _, token in ipairs(transitionNameTokens) do
          if token.kind == "substitution" then
            for _, glyph in ipairs(nameGlyphs) do
              expanded[#expanded + 1] = glyph
            end
          else
            expanded[#expanded + 1] = token
          end
        end
        messageEntries[transitionNameKey .. "/" .. trainerId] = { tokens = expanded }
      end
    end
    messageRoutes[transitionNameKey] = { template = transitionNameKey, inputs = { "trainerName" } }
    messageRoutes["transition/rival-name"] = { template = transitionNameKey, inputs = { "rivalName" } }
  end

  -- Menu layouts from catalog entries plus the two layout screens.
  local menuLayouts = {}
  local menuLayoutProvenance = {}
  do
    local function stageLayout(layoutKey, resources, byKey)
      local keys = {}
      for slot, source in pairs(resources) do
        local pathSlot = slot:gsub("%u", function(letter)
          return "-" .. letter:lower()
        end)
        local resourceKey = "menu/layout/" .. layoutKey .. "/" .. pathSlot
        local entry = assert(byKey[resourceKey], "menu layout catalog carries " .. resourceKey)
        stageCatalogResource(resourceKey, {
          kind = source.kind,
          contentIdentity = entry.contentIdentity,
          format = entry.format,
          geometry = entry.geometry,
        }, entry.payload)
        menuLayoutProvenance[resourceKey] = { archive = source.archive, memberId = source.memberId }
        keys[slot] = resourceKey
      end
      return keys
    end
    local lowerLayouts = catalogByKey("battle-global.catalog-layouts-lower")
    local frontierKeys = stageLayout("frontier", Sources.MENU_LAYOUT_RESOURCES.frontier, lowerLayouts)
    local frontierScreen = result("battle-global.menu-frontier")
    registerImage(frontierScreen.path, frontierScreen.width, frontierScreen.height, frontierScreen.pixelsSha1)
    menuLayouts.frontier = {
      image = BattlePresentationCache.globalImagePath("menu-frontier-layout"),
      character = frontierKeys.character,
      palette = frontierKeys.palette,
      tilemap = frontierKeys.tilemap,
      touchPalette = frontierKeys.touchPalette,
    }
    local vsKeys = stageLayout("vs-recorder", Sources.MENU_LAYOUT_RESOURCES.vsRecorder, lowerLayouts)
    local vsScreen = result("battle-global.menu-vs-recorder")
    registerImage(vsScreen.path, vsScreen.width, vsScreen.height, vsScreen.pixelsSha1)
    menuLayouts.vsRecorder = {
      image = BattlePresentationCache.globalImagePath("menu-vs-recorder-layout"),
      tilemap = vsKeys.tilemap,
    }
    local bugKeys = stageLayout(
      "bug-contest",
      Sources.MENU_LAYOUT_RESOURCES.bugContest,
      catalogByKey("battle-global.catalog-layouts-scene")
    )
    local bugContestSprites = {}
    for _, role in ipairs({ "bugNet", "sportBall" }) do
      local spriteSource = Sources.BUG_CONTEST_SPRITES[role]
      local spriteResult = result("battle-global.bug-contest-sprite-" .. role)
      assert(#spriteResult.frames == 1, "bug contest " .. role .. " sequence carries its single source frame")
      local frame = spriteResult.frames[1]
      registerImage(frame.path, frame.width, frame.height, frame.pixelsSha1)
      bugContestSprites[role] = {
        x = spriteSource.x,
        y = spriteSource.y,
        palette = spriteSource.palette,
        animation = spriteSource.animation,
        image = frame.path,
        width = frame.width,
        height = frame.height,
        offset = { x = frame.originX, y = frame.originY },
      }
    end
    menuLayouts.bugContest = {
      character = bugKeys.character,
      palette = bugKeys.palette,
      cell = bugKeys.cell,
      animation = bugKeys.animation,
      sprites = bugContestSprites,
    }
  end

  -- Battle bag assembly.
  local bagSection, bagProvenanceEntry
  do
    local bagRenders = rendersByKey("battle-global.bag-screens")
    local function wordsBytes(leafName)
      local words = result(leafName).words
      local parts = {}
      for index, word in ipairs(words) do
        parts[index] = string.char(word % 256, math.floor(word / 256) % 256)
      end
      return table.concat(parts)
    end
    local function decodeWindowTemplates(bytes, count)
      local out = {}
      for index = 0, count - 1 do
        local base = index * 8
        local bgId, left, top, width, height, palette = string.byte(bytes, base + 1, base + 6)
        local low, high = string.byte(bytes, base + 7, base + 8)
        out[index + 1] = {
          bgId = bgId,
          left = left,
          top = top,
          width = width,
          height = height,
          palette = palette,
          baseTile = low + high * 0x100,
        }
      end
      return out
    end
    local function decodeHitboxes(bytes, count)
      local out = {}
      for index = 0, count - 1 do
        local base = index * 4
        local top, bottom, left, right = string.byte(bytes, base + 1, base + 4)
        out[index + 1] = { top = top, bottom = bottom, left = left, right = right }
      end
      return out
    end
    local function decodeU32Table(bytes, count)
      local out = {}
      for index = 0, count - 1 do
        local base = index * 4
        local b1, b2, b3, b4 = string.byte(bytes, base + 1, base + 4)
        out[index + 1] = b1 + b2 * 0x100 + b3 * 0x10000 + b4 * 0x1000000
      end
      return out
    end
    local function signedPairs(leafName, count)
      local words = result(leafName).words
      local out = {}
      local function coordinate(low, high)
        local unsigned = low + high * 0x10000
        if unsigned >= 0x80000000 then
          return unsigned - 0x100000000
        end
        return unsigned
      end
      for index = 0, count - 1 do
        local base = index * 4
        out[index + 1] = {
          x = coordinate(words[base + 1], words[base + 2]),
          y = coordinate(words[base + 3], words[base + 4]),
        }
      end
      return out
    end
    local bagPages = {}
    local pageOrigins = { { x = 0, y = 0 }, { x = 256, y = 0 }, { x = 0, y = 256 } }
    for index, origin in ipairs(pageOrigins) do
      local entry = assert(bagRenders["bag-page-" .. index], "bag page render exists: " .. index)
      bagPages[index] = { image = entry.path, x = origin.x, y = origin.y, width = 256, height = 192 }
    end
    local bagWindows = {}
    for key, entry in pairs(Sources.BAG_WINDOWS) do
      if type(entry) == "table" and type(entry.address) == "number" then
        bagWindows[key] = decodeWindowTemplates(wordsBytes("battle-global.bag-window-" .. key), entry.count)
      end
    end
    local bagHitboxes = {}
    for key, entry in pairs(Sources.BAG_HITBOXES) do
      if type(entry) == "table" and type(entry.address) == "number" then
        bagHitboxes[key] = decodeHitboxes(wordsBytes("battle-global.bag-hitbox-" .. key), entry.count)
      end
    end
    local bagEntryIds = {}
    for key, entry in pairs(Sources.BAG_ITEM_ENTRY_IDS) do
      if type(entry) == "table" and type(entry.address) == "number" then
        bagEntryIds[key] = decodeU32Table(wordsBytes("battle-global.bag-entry-" .. key), entry.count)
      end
    end
    local iconList = signedPairs("battle-global.bag-icons", Sources.BAG_ICON_POSITIONS.list.count)
    local bagIcons = {
      list = iconList,
      lastUsed = { x = Sources.BAG_ICON_POSITIONS.lastUsed.x, y = Sources.BAG_ICON_POSITIONS.lastUsed.y },
      useItem = { x = Sources.BAG_ICON_POSITIONS.useItem.x, y = Sources.BAG_ICON_POSITIONS.useItem.y },
    }
    local tutorialFinger = signedPairs("battle-global.bag-finger-spots", Sources.BAG_TUTORIAL_FINGER.fingers.count)
    local fingerResult = result("battle-global.bag-finger")
    local fingerFrame = assert(fingerResult.frames[1], "battle finger stages its idle frame")
    registerImage(fingerFrame.path, fingerFrame.width, fingerFrame.height, fingerFrame.pixelsSha1)
    local finger = { image = fingerFrame.path, width = fingerFrame.width, height = fingerFrame.height }
    local cursorNames = { "tl", "tr", "bl", "br" }
    local cursorMeta = metaSequences("battle-global.bag-cursor-meta")
    local cursorCorners = {}
    for corner = 1, 4 do
      local leafResult = result("battle-global.bag-cursor-" .. cursorNames[corner])
      local frame = assert(leafResult.frames[1], "battle cursor stages its corner frame")
      registerImage(frame.path, frame.width, frame.height, frame.pixelsSha1)
      local stagedFrames = {}
      for frameIndex, metaFrame in ipairs(cursorMeta[corner].frames) do
        stagedFrames[frameIndex] = {
          duration = metaFrame.duration,
          x = metaFrame.translateX,
          y = metaFrame.translateY,
        }
      end
      assert(#stagedFrames >= 1, "the battle cursor stages at least one corner frame")
      cursorCorners[cursorNames[corner]] = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        frames = stagedFrames,
      }
    end
    local bagFaces = {}
    for _, staged in ipairs(Sources.BAG_BUTTON_FACES.staged) do
      for _, frame in ipairs(staged.frames) do
        for _, bank in ipairs(staged.banks) do
          local key = "bag-button-" .. staged.button .. "-" .. frame .. "-" .. bank
          local entry = assert(bagRenders[key], "bag button face render exists: " .. key)
          bagFaces[#bagFaces + 1] = {
            button = staged.button,
            frame = frame,
            bank = bank,
            image = entry.path,
          }
        end
      end
    end
    bagSection = {
      pages = bagPages,
      windows = bagWindows,
      hitboxes = bagHitboxes,
      entryIds = bagEntryIds,
      icons = bagIcons,
      tutorialFinger = tutorialFinger,
      finger = finger,
      cursor = cursorCorners,
      buttons = bagFaces,
    }
    bagProvenanceEntry = {
      archive = Sources.BAG_SCREEN.archive,
      character = Sources.BAG_SCREEN.character,
      screen = Sources.BAG_SCREEN.screen,
      palette = Sources.BAG_SCREEN.palette,
      overlayId = Sources.BAG_WINDOWS.overlayId,
      windows = Sources.BAG_WINDOWS,
      hitboxes = Sources.BAG_HITBOXES,
      entryIds = Sources.BAG_ITEM_ENTRY_IDS,
      iconPositions = Sources.BAG_ICON_POSITIONS,
      tutorialFinger = Sources.BAG_TUTORIAL_FINGER,
      finger = Sources.BATTLE_FINGER,
      cursor = Sources.BATTLE_CURSOR,
      buttonFaces = Sources.BAG_BUTTON_FACES,
    }
  end

  -- Battle party assembly.
  local partySection, partyProvenanceEntry
  do
    local partyRenders = rendersByKey("battle-global.party-screens")
    local partyPages = {}
    for _, page in ipairs(Sources.PARTY_SCREEN.pages) do
      local slug = assert(page.key:match("^party:page/(.+)$"))
      local layers = {}
      for layerIndex in ipairs(page.screens) do
        local key = "party-page-" .. slug .. "-" .. layerIndex
        local entry = assert(partyRenders[key], "party page render exists: " .. key)
        layers[layerIndex] = { image = entry.path, x = 0, y = 0, width = entry.width, height = entry.height }
      end
      partyPages[#partyPages + 1] = { key = page.key, layers = layers }
    end
    local partyExpTiles = {}
    for level = 0, 8 do
      local key = "party-exp-" .. level
      local entry = assert(partyRenders[key], "party exp render exists: " .. key)
      partyExpTiles[#partyExpTiles + 1] = { level = level, image = entry.path }
    end
    local partyFaces = {}
    for _, staged in ipairs(Sources.PARTY_BUTTON_FACES.staged) do
      for _, frame in ipairs(staged.frames) do
        for _, variant in ipairs(staged.variants) do
          local suffix = variant == "partner" and "p" or ""
          local key = "party-button-" .. staged.button .. "-" .. frame .. suffix
          local entry = assert(partyRenders[key], "party button face render exists: " .. key)
          partyFaces[#partyFaces + 1] = {
            button = staged.button,
            frame = frame,
            variant = variant,
            image = entry.path,
          }
        end
      end
    end
    partySection = {
      pages = partyPages,
      windows = Sources.PARTY_WINDOWS,
      hitboxes = Sources.PARTY_HITBOXES,
      buttonRects = Sources.PARTY_BUTTON_RECTS,
      cursorBoxes = Sources.PARTY_CURSOR_BOXES,
      spritePositions = Sources.PARTY_SPRITE_POSITIONS,
      buttons = partyFaces,
      expTiles = partyExpTiles,
    }
    partyProvenanceEntry = {
      archive = Sources.PARTY_SCREEN.archive,
      character = Sources.PARTY_SCREEN.character,
      palette = Sources.PARTY_SCREEN.palette,
      buttonSmallScreen = Sources.PARTY_SCREEN.buttonSmallScreen,
      buttonLargeScreen = Sources.PARTY_SCREEN.buttonLargeScreen,
      pages = Sources.PARTY_SCREEN.pages,
      buttonFaces = Sources.PARTY_BUTTON_FACES,
    }
  end

  -- Pictures from chunked facts and the tracks projection.
  local pictureAttributes, pictureSelectors, pictureMotionSpecies, pictureMotionPrograms
  do
    local combos = {}
    for speciesId = 1, MonSources.MAX_SPECIES do
      local speciesKey = MonSources.speciesKeys[speciesId]
      if speciesKey ~= nil then
        for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
          for _, gender in ipairs({ "male", "female" }) do
            for _, facing in ipairs({ 0, 2 }) do
              local portrait = MonSources.portraitIds(speciesId, gender, facing, false, form)
              local facingKey = facing == 2 and "front" or "back"
              local comboKey = "pokemon/" .. speciesKey .. "/form-" .. form .. "/" .. gender .. "/" .. facingKey
              local charSymbol = portrait.narc == "pokemon_graphics_other" and "NARC_poketool_pokegra_otherpoke"
                or "NARC_poketool_pokegra_pokegra"
              local heightSymbol, heightMember =
                Sources.pictureHeightSource(speciesId, speciesKey, form, facing, gender)
              combos[#combos + 1] = {
                key = comboKey,
                speciesKey = speciesKey,
                form = form,
                gender = gender,
                facingKey = facingKey,
                charSymbol = charSymbol,
                charMemberId = portrait.charMemberId,
                heightSymbol = heightSymbol,
                heightMemberId = heightMember,
              }
            end
          end
        end
      end
    end
    local charFacts = {}
    for chunkStart = 1, #combos, 128 do
      local chunkResult = result("battle-global.picture-char-facts-" .. chunkStart)
      for _, fact in ipairs(chunkResult.facts) do
        charFacts[fact.role] = fact
      end
    end
    local deduped = {}
    local heightSeen = {}
    for _, combo in ipairs(combos) do
      local key = combo.heightSymbol .. "|" .. combo.heightMemberId
      if not heightSeen[key] then
        heightSeen[key] = true
        deduped[#deduped + 1] = combo
      end
    end
    table.sort(deduped, function(left, right)
      if left.heightSymbol ~= right.heightSymbol then
        return left.heightSymbol < right.heightSymbol
      end
      return left.heightMemberId < right.heightMemberId
    end)
    local heightFacts = {}
    for chunkStart = 1, #deduped, 128 do
      local chunkResult = result("battle-global.picture-height-facts-" .. chunkStart)
      for _, fact in ipairs(chunkResult.facts) do
        heightFacts[fact.role] = fact
      end
    end
    local tracksResult = result("battle-global.pictures-tracks")
    local tracksByKey = {}
    for _, track in ipairs(tracksResult.tracks) do
      tracksByKey[track.key] = track
    end
    pictureAttributes = {}
    pictureSelectors = {}
    pictureMotionSpecies = {}
    pictureMotionPrograms = {}
    for _, track in ipairs(tracksResult.headerPrograms or {}) do
      local samples = {}
      for index, sample in ipairs(track.samples) do
        samples[index] = {
          durationTicks = sample.durationTicks,
          dx = sample.offsetX,
          dy = sample.offsetY,
          scaleX = sample.scaleX,
          scaleY = sample.scaleY,
          rotationTurns = sample.rotationTurns,
          visible = sample.visible,
          paletteBlend = sample.paletteBlend,
        }
      end
      pictureMotionPrograms[track.programId] = { samples = samples }
    end
    for _, combo in ipairs(combos) do
      local fact = charFacts[combo.key]
      assert(fact ~= nil, "picture char fact exists: " .. combo.key)
      if fact.size > 0 then
        local heightFact = assert(
          heightFacts[combo.heightSymbol .. ":" .. combo.heightMemberId],
          "picture height fact exists: " .. combo.key
        )
        assert(
          heightFact.size == 1 and heightFact.values ~= nil,
          "picture height member must contain one byte: " .. combo.key
        )
        local track = assert(tracksByKey[combo.speciesKey], "picture track exists: " .. combo.speciesKey)
        local script = combo.facingKey == "front" and track.frontScript or track.backScript
        local steps = {}
        for index, step in ipairs(script.steps) do
          steps[index] = {
            next = step.next,
            duration = step.duration,
            xOffset = step.xOffset,
            auxiliary = step.auxiliary,
          }
        end
        pictureAttributes[combo.key] = {
          height = heightFact.values[1],
          animation = { steps = steps },
          shadow = combo.facingKey == "front" and {
            height = track.placement.offsetX,
            xOffset = track.placement.offsetY,
            size = track.shadowSize,
          } or nil,
        }
        pictureSelectors[combo.key] = {
          species = combo.speciesKey,
          form = combo.form,
          gender = combo.gender,
          facing = combo.facingKey,
          attributes = combo.key,
        }
      end
    end
    for speciesId = 1, MonSources.MAX_SPECIES do
      local speciesKey = MonSources.speciesKeys[speciesId]
      if speciesKey ~= nil then
        local track = assert(tracksByKey[speciesKey], "picture motion track exists: " .. speciesKey)
        local function headerRecord(header)
          return {
            program = header.programId,
            delay = header.delay,
            cryDelay = header.cryDelay,
            totalTicks = header.totalTicks,
          }
        end
        pictureMotionSpecies[speciesKey .. "/front"] = headerRecord(track.frontHeader)
        pictureMotionSpecies[speciesKey .. "/back"] = headerRecord(track.backHeader)
      end
    end
  end

  -- Menu routes, text sets, selectors, and contexts.
  local menuSelectors = {}
  local menuSelectorProvenance = {}
  for routeKey, route in pairs(Sources.MENU_ROUTES) do
    menuSelectors[routeKey] = {
      screenGroup = route.screenGroup,
      textSet = route.textSet,
      mode = route.mode,
      phase = route.phase,
    }
    menuSelectorProvenance[routeKey] = route.sourceSelector
  end
  local menuRuntimeContexts = {}
  for contextKey, route in pairs(Sources.MENU_RUNTIME_CONTEXTS) do
    menuRuntimeContexts[contextKey] = {
      inputs = copyStrings(route.inputs),
      assetRoles = copyStrings(route.assetRoles),
    }
  end
  local menuContexts = {}
  for key, sourceContext in pairs(Sources.MENU_CONTEXTS) do
    menuContexts[key] = copyMenuContext(sourceContext)
  end
  menuContexts.frontier.input = "frontierBattle"
  local menuTextSets = Sources.MENU_TEXT_SETS()
  local menuRoutes = {}
  for routeKey, route in pairs(Sources.MENU_ROUTES) do
    local textSet = assert(menuTextSets[route.textSet], "menu text set is source-defined")
    menuRoutes[routeKey] = normalizeMenuRoute(route, textSet, menuLayouts, resourceCatalog)
  end
  local menuModeRules = {}
  for mode, rule in pairs(Sources.MENU_MODE_RULES) do
    local labels = {}
    for slot, key in pairs(rule.labels) do
      labels[slot] = key
    end
    menuModeRules[mode] = { labels = labels, dynamicFields = copyStrings(rule.dynamicFields) }
  end

  -- Transitions: staged sets, typed content resources, particles,
  -- routes, selection, and coverage.
  local transition = {
    resourceSets = {},
    provenance = {},
    sourceResources = {},
    resourceMembers = {},
    keySet = {},
    particleMembers = {},
  }
  do
    local setsByKey = catalogByKey("battle-global.catalog-transition-sets")
    for _, set in ipairs(Sources.TRANSITION_RESOURCE_SETS) do
      local resourceKeys = {}
      for _, resource in ipairs(set.resources) do
        local resourceKey = set.key .. "/" .. resource.key
        local entry = assert(setsByKey[resourceKey], "transition set catalog carries " .. resourceKey)
        stageCatalogResource(resourceKey, {
          kind = resource.kind,
          contentIdentity = entry.contentIdentity,
          format = entry.format,
          geometry = entry.geometry,
        }, entry.payload)
        resourceKeys[resource.key] = resourceKey
        transition.provenance[resourceKey] = {
          archive = Sources.TRANSITION_ARCHIVE,
          memberId = resource.member,
        }
      end
      transition.resourceSets[set.key] = resourceKeys
    end
    local typedByKey = catalogByKey("battle-global.catalog-transitions")
    for _, source in ipairs(Sources.TRANSITION_TYPED_RESOURCES) do
      local provenanceKey = source.kind .. ":" .. source.memberId
      if transition.sourceResources[provenanceKey] == nil then
        local entry = assert(typedByKey[provenanceKey], "transition typed catalog carries " .. provenanceKey)
        local resourceKey = "transition/content/" .. source.kind .. "/" .. entry.contentIdentity
        stageCatalogResource(resourceKey, {
          kind = source.kind,
          contentIdentity = entry.contentIdentity,
          format = entry.format,
          geometry = entry.geometry,
        }, entry.payload)
        transition.keySet[resourceKey] = true
        if transition.resourceMembers[resourceKey] == nil then
          transition.resourceMembers[resourceKey] = {
            archive = Sources.TRANSITION_ARCHIVE,
            members = {},
          }
        end
        transition.sourceResources[provenanceKey] = resourceKey
      end
      local memberProvenance = transition.resourceMembers[transition.sourceResources[provenanceKey]]
      for _, sourceSelector in ipairs(source.selectors) do
        local sourceProvenance = memberProvenance.members[source.memberId]
        if sourceProvenance == nil then
          sourceProvenance = { selectors = {} }
          memberProvenance.members[source.memberId] = sourceProvenance
        end
        sourceProvenance.selectors[sourceSelector] = true
      end
    end
    local orders = Sources.WILD_CELL_GRID_ORDERS
    local ordersIdentity = Hashing.sha1hex(Hashing.hashLua(orders))
    local orderKey = "transition/data/wild-cell-grid-orders/" .. ordersIdentity
    stageCatalogResource(orderKey, {
      kind = "transition-data",
      contentIdentity = ordersIdentity,
      format = "hgss-wild-cell-grid-orders-v1",
      geometry = { gridWidth = 8, gridHeight = 6, orderCount = 24 },
    }, orders)
    transition.sourceResources["wild-cell-orders"] = orderKey
    transition.keySet[orderKey] = true
    for _, memberId in ipairs(Sources.TRANSITION_PARTICLE_MEMBERS) do
      local entry = assert(typedByKey["particle:" .. memberId], "transition particle catalog carries " .. memberId)
      local resourceKey = "transition/content/particle/" .. entry.contentIdentity
      stageCatalogResource(resourceKey, {
        kind = "particle",
        contentIdentity = entry.contentIdentity,
        format = entry.format,
        geometry = entry.geometry,
      }, entry.payload)
      transition.keySet[resourceKey] = true
      transition.sourceResources["particle:" .. memberId] = resourceKey
      transition.particleMembers[resourceKey] = {
        archive = Sources.TRANSITION_ARCHIVE,
        memberId = memberId,
      }
    end
  end
  local transitionMessageRoutes = compileTransitionMessageRoutes(transitionNameKey, transition.sourceResources)
  local transitionInternalResources = compileTransitionInternalResources(transition.sourceResources)
  local transitionRoutes = compileTransitionRoutes(transition.sourceResources)
  local transitionSelection = compileTransitionSelection()
  local transitionCatalogKeys = sortedSetValues(transition.keySet)
  local transitionCoverage = transitionRouteCoverage(transitionRoutes, resourceCatalog, messageEntries)
  local introMusic = compileIntroMusic()
  local sourceMessageRouteKeys = {}
  for sourceName, sourceRoute in pairs(Sources.MESSAGE_SOURCE_ROUTES) do
    sourceMessageRouteKeys[sourceName] = sourceRoute.key
  end
  local semanticRoots = Sources.listSemanticRoots()
  local rootFailures = closeSemanticRoots({
    resourceCatalog = resourceCatalog,
    messageEntries = messageEntries,
    messageRoutes = messageRoutes,
    dynamicMessageRoutes = dynamicMessageRoutes,
    normalizedMessageSourceRoutes = normalizedMessageSourceRoutes,
    sourceMessageRouteKeys = sourceMessageRouteKeys,
    menuRoutes = menuRoutes,
    transitionMessageRoutes = transitionMessageRoutes,
    transitionRoutes = transitionRoutes,
  }, semanticRoots, transitionCoverage)
  local blockers = coverageBlockers(rootFailures, semanticRoots, transitionCoverage)
  if #blockers > 0 then
    error(
      Errors.new(
        "BATTLE_MANIFEST_INCOMPLETE",
        "source-backed battle presentation sections are available, but semantic root coverage closure remains unresolved",
        { version = versionId, blockers = blockers }
      ),
      0
    )
  end
  local transitionSelectorFamilies = {}
  for selector, family in pairs(Sources.TRANSITION_SELECTOR_FAMILIES) do
    transitionSelectorFamilies[selector] = family
  end

  -- Manifest and provenance assembly.
  local imageManifest = {}
  for path, image in pairs(images) do
    imageManifest[path] = { width = image.width, height = image.height }
  end
  local menuLayers, menuLayerIndices = menuLayoutLayers()
  local narrationFont = FieldFontCache.defPath(Sources.BATTLE_FONT_ID)
  local shadowRaster = result("battle-global.shadow")
  local shadowRegions = {}
  for index, sourceRegion in ipairs(Sources.POKE_SHADOW.regions) do
    shadowRegions[index] = {
      size = sourceRegion.size,
      x = 0,
      y = (index - 1) * sourceRegion.height,
      width = sourceRegion.width,
      height = sourceRegion.height,
    }
  end
  local manifest = {
    schema = BattlePresentationSchema.MANIFEST_SCHEMA,
    version = { id = versionId, language = assert(MonSources.versionLanguages[versionId]) },
    catalogIdentity = versionId .. ":" .. romSha1,
    verified = true,
    scenes = BattlePresentationCache.sceneInventory(),
    battlefield = { slots = battlefieldSlots() },
    layouts = {
      menu = {
        width = Sources.MENU_LAYOUT.width,
        height = Sources.MENU_LAYOUT.height,
        tilemapWidth = Sources.MENU_LAYOUT.tilemapWidth,
        tilemapHeight = Sources.MENU_LAYOUT.tilemapHeight,
        layers = menuLayers,
      },
    },
    safariProjectiles = safariProjectiles,
    hud = {
      player = hudSections["hud-player"],
      safari = hudSections["hud-safari"],
      enemy = hudSections["hud-enemy"],
      doubles = doublesHud,
      arrow = hudSections.arrow,
      cursor = hudSections.cursor,
      partyGauges = partyGauges,
      patchSpans = Sources.HUD_PATCH_SPANS,
      terrain = terrainHud,
      roles = {
        player = "hud/player",
        safari = "hud/safari",
        enemy = "hud/enemy",
        playerLeft = "hud/doubles/player-left",
        playerRight = "hud/doubles/player-right",
        enemyLeft = "hud/doubles/enemy-left",
        enemyRight = "hud/doubles/enemy-right",
        arrow = "hud/arrow",
        cursor = "hud/cursor",
        gauges = { "hud/gauge/health", "hud/gauge/experience" },
      },
      selectors = {
        single = { player = "player", opponent = "enemy" },
        double = {
          playerLeft = "playerLeft",
          playerRight = "playerRight",
          enemyLeft = "enemyLeft",
          enemyRight = "enemyRight",
        },
      },
    },
    pictures = {
      attributes = pictureAttributes,
      selectors = pictureSelectors,
      motion = { species = pictureMotionSpecies, programs = pictureMotionPrograms },
      shadow = {
        image = BattlePresentationCache.globalImagePath("pokepic-shadow"),
        width = shadowRaster.width,
        height = shadowRaster.height,
        regions = shadowRegions,
      },
    },
    menus = {
      images = imageManifest,
      layouts = menuLayouts,
      routes = menuRoutes,
      command = command,
      moves = moves,
      target = target,
      twoOption = twoOption,
      lower = {
        image = BattlePresentationCache.globalImagePath("lower-chars"),
        pulseMask = pulseMaskPath,
        palette = { colors = lowerPaletteColors },
        variants = lowerVariants,
      },
      roles = {
        command = "menu/command",
        moves = "menu/moves",
        target = "menu/target",
        twoOption = "menu/two-option",
      },
      selectors = menuSelectors,
      modeRules = menuModeRules,
      runLabelSelector = { cancel = "label/cancel", ordinary = "label/run" },
      runtimeContexts = menuRuntimeContexts,
      contexts = menuContexts,
    },
    bag = bagSection,
    party = partySection,
    messages = {
      roles = {
        narration = { font = narrationFont, palette = textPalettes.narration },
        trainerNarration = { font = narrationFont, palette = textPalettes.narration },
        hud = { font = FieldFontCache.defPath(Sources.HUD_MESSAGE_FONT_ID), palette = textPalettes.hud },
        menu = { font = FieldFontCache.defPath(Sources.MENU_TEXT_FONT_ID), palette = textPalettes.menu },
        bag = { font = FieldFontCache.defPath(Sources.MENU_TEXT_FONT_ID), palette = textPalettes.bag },
        party = { font = FieldFontCache.defPath(Sources.MENU_TEXT_FONT_ID), palette = textPalettes.party },
        bugContest = { font = FieldFontCache.defPath(Sources.BUG_CONTEST_FONT_ID) },
        recorderFeedback = { font = FieldFontCache.defPath(Sources.RECORDER_FEEDBACK_FONT_ID) },
      },
      entries = messageEntries,
      routes = messageRoutes,
      banks = messageBanks,
      dynamicRoutes = dynamicMessageRoutes,
      placeholderBanks = placeholderBanks,
      sourceRoutes = normalizedMessageSourceRoutes,
      placeholders = placeholderSchemas,
      tagSchemas = messageTagSchemas,
      tagInputs = messageTagInputs,
      templateInputs = messageTemplateInputs,
      templateExpansion = { input = Sources.MESSAGE_TEMPLATE_EXPANSION.input },
    },
    transitions = {
      selectors = {
        trainerEncounter = { inputs = { "trainerClass", "battleType" }, resolved = false },
        wildEncounter = { inputs = { "wildSpecies", "battleType" }, resolved = false },
        setupFallback = {
          inputs = { "battleType", "terrain", "timeOfDay" },
          terrainOffset = Sources.TRANSITION_FALLBACK.terrainOffset,
          offsetTimes = Sources.TRANSITION_FALLBACK.offsetTimes,
          trainerOffset = Sources.TRANSITION_FALLBACK.trainerOffset,
          resolved = false,
        },
      },
      resourceSets = transition.resourceSets,
      resources = transitionCatalogKeys,
      messageRoutes = transitionMessageRoutes,
      internalResources = transitionInternalResources,
      routes = transitionRoutes,
      selection = transitionSelection,
    },
    audioRoles = {
      wild = Sources.AUDIO_ROLES.wild,
      trainer = Sources.AUDIO_ROLES.trainer,
      rival = Sources.AUDIO_ROLES.rival,
      select = Sources.AUDIO_ROLES.select,
      gymLeader = Sources.AUDIO_ROLES.gymLeader,
      rocket = Sources.AUDIO_ROLES.rocket,
      suicune = Sources.AUDIO_ROLES.suicune,
      entei = Sources.AUDIO_ROLES.entei,
      raikou = Sources.AUDIO_ROLES.raikou,
      champion = Sources.AUDIO_ROLES.champion,
      kantoWild = Sources.AUDIO_ROLES.kantoWild,
      kantoTrainer = Sources.AUDIO_ROLES.kantoTrainer,
      kantoGymLeader = Sources.AUDIO_ROLES.kantoGymLeader,
      cries = "species",
      introMusic = introMusic,
    },
    resources = resourceCatalog,
    coverage = transitionCoverage,
  }
  local shadowFacts = {}
  for _, fact in ipairs(result("battle-global.shadow-facts").facts) do
    shadowFacts[fact.role] = fact
  end
  local provenance = {
    source = Sources.provenance,
    rom = { version = versionId, sha1 = romSha1 },
    roles = provenanceRoles(),
    menuSelectors = menuSelectorProvenance,
    menuMessageIds = messageProvenance,
    messageBanks = bankProvenance,
    messageSourceResources = Sources.MESSAGE_SOURCE_ROUTES,
    trainerMessageTables = trainerTableProvenance,
    recorderFeedbackFlags = Sources.RECORDER_FEEDBACK_SOURCE_FLAGS,
    recorderFeedbackUnreachableFlags = Sources.RECORDER_FEEDBACK_UNREACHABLE_FLAGS,
    frontierTrainerMessageRoute = Sources.FRONTIER_TRAINER_MESSAGE_ROUTE,
    transitionMessage = transitionMessageProvenance,
    evolutionMessages = evolutionProvenance,
    transitionMessageRoutes = Sources.TRANSITION_MESSAGE_SOURCE_ROUTES,
    messageDependencies = messageDependencies,
    transitionResources = transition.provenance,
    wildCellGridOrders = {
      file = "asm/encounter_effect_wild_data.s",
      symbols = {
        rows = "gWildEffectCellGridRows",
        rowsReverse = "gWildEffectCellGridRowsReverse",
        diagonalsA = "gWildEffectCellGridDiagonalsA",
        diagonalsB = "gWildEffectCellGridDiagonalsB",
      },
    },
    transitionSelectorFamilies = transitionSelectorFamilies,
    transitionSelectorRoutes = Sources.TRANSITION_SELECTOR_ROUTES,
    transitionPreselection = Sources.TRANSITION_PRESELECTION,
    transitionSourceResources = transition.sourceResources,
    transitionResourceMembers = transition.resourceMembers,
    transitionParticleMembers = transition.particleMembers,
    menuTilemaps = menuTilemapProvenance,
    menuLayouts = menuLayoutProvenance,
    menuLayerIndices = menuLayerIndices,
    bag = bagProvenanceEntry,
    party = partyProvenanceEntry,
    hudComponents = {
      source = Sources.HUD_COMPONENTS.source,
      contentIdentity = Hashing.sha1hex(hudComponentBytes),
    },
    pokepicShadow = {
      source = {
        archive = Sources.POKE_SHADOW.archive,
        characterMember = Sources.POKE_SHADOW.characterMember,
        paletteMember = Sources.POKE_SHADOW.paletteMember,
        file = "src/pokepic.c",
        symbol = "PokepicManager_Create / PokepicManager_BufferPlttData / sPokepicShadowUVParams",
      },
      characterIdentity = assert(shadowFacts.character, "shadow character fact exists").sha1,
      paletteIdentity = assert(shadowFacts.palette, "shadow palette fact exists").sha1,
    },
    introMusicSources = Sources.INTRO_MUSIC,
  }

  local imageHashes = {}
  for path, image in pairs(images) do
    local name = assert(path:match("([^/]+)%.g4im$"), "global image path names its slice: " .. path)
    imageHashes[name] = image.pixelsSha1
  end
  local resourceHashes = {}
  for path, payload in pairs(resourcePayloads) do
    resourceHashes[path] = Hashing.hashLua(payload)
  end
  local marker = BattlePresentationCache.marker(
    romSha1,
    Hashing.hashLua({
      manifest = manifest,
      images = imageHashes,
      rasterImages = {},
      rawFiles = rawFiles,
      resources = resourceHashes,
    })
  )
  local valid, schemaErr = pcall(BattlePresentationSchema.assertManifest, manifest)
  assert(valid, "battle-presentation manifest violates its generated contract: " .. tostring(schemaErr))
  table.sort(references)
  addReference(BattlePresentationCache.manifestPath())
  addReference(BattlePresentationCache.provenancePath())
  addReference(BattlePresentationCache.markerPath())
  table.sort(references)
  return {
    records = {
      { role = "manifest", kind = "lua", value = bundleLiteral(manifest) },
      { role = "provenance", kind = "lua", value = bundleLiteral(provenance) },
      { role = "marker", kind = "bytes", value = marker },
    },
    references = references,
  }
end

function BattleGlobal.leafNames()
  if BattleGlobal._LEAF_NAMES == nil then
    BattleGlobal.families({ id = "heartgold" })
  end
  return BattleGlobal._LEAF_NAMES
end

return BattleGlobal
