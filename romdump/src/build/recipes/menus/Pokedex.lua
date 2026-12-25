-- Pokedex recipe: the semantic dex catalog is the native

local HgssArchives = require("romdump.src.config.HgssArchives")
local MonSources = require("romdump.src.config.MonSources")
local PokedexCache = require("libs.assets.src.PokedexCache")
local PokedexAssetSchema = require("libs.assets.src.PokedexAssetSchema")
local PokedexSources = require("romdump.src.config.PokedexSources")
local MapCatalog = require("romdump.src.config.MapSources").catalog


-- Pokedex recipe: the semantic dex catalog is the native
-- hgss.pokedex_data domain operation (dex source tables joined to the
-- typed mon-catalog result, compact Pokedex projection for finalize);
-- the browser presentation is generic G2D leaves under one emit.bundle
-- root. The screen plan simulation below mirrors the predecessor
-- compiler's staging/dedup order over config only, so the frozen leaf
-- set and the finalize builder agree role-for-role.

local function pokedexSortedKeys(set)
  local keys = {}
  for key in pairs(set) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  return keys
end

local function pokedexInventory()
  local chars, palettes, screens, cells, anims = {}, {}, {}, {}, {}
  local function markCells(list)
    for _, cell in ipairs(list or {}) do
      screens[cell.screen] = true
    end
  end
  local banksByCover = {}
  local function requestBank(cover, bank)
    local banks = banksByCover[cover]
    if banks == nil then
      banks = {}
      banksByCover[cover] = banks
    end
    banks[bank] = true
  end
  local coverKeys = pokedexSortedKeys(PokedexSources.objPalettes)
  local function coverOf(cellMember)
    local cover = nil
    for _, key in ipairs(coverKeys) do
      if key < cellMember then
        cover = key
      end
    end
    assert(cover ~= nil, "pokedex cell member has no covering character member: " .. cellMember)
    return cover
  end
  local function specBankValues(spec)
    local values = {}
    if type(spec) ~= "table" then
      return values
    end
    for key, value in pairs(spec) do
      if type(key) == "number" then
        values[#values + 1] = value
      end
    end
    values[#values + 1] = type(spec.default) == "number" and spec.default or 0
    return values
  end
  for _, role in ipairs(PokedexSources.requiredPages) do
    for _, entry in ipairs(PokedexSources.pageLayers[role]) do
      if entry.char ~= nil then
        chars[entry.char] = true
      end
      if entry.charSummary ~= nil then
        chars[entry.charSummary] = true
      end
      if entry.palette ~= nil then
        palettes[entry.palette] = true
      end
      if entry.paletteSummary ~= nil then
        palettes[entry.paletteSummary] = true
      end
      for _, field in ipairs({
        "screen",
        "screenJapanese",
        "screenEmpty",
        "screenSummary",
        "screenNational",
        "screenPatch",
      }) do
        if entry[field] ~= nil then
          screens[entry[field]] = true
        end
      end
      markCells(entry.cells)
      markCells(entry.unknownCells)
    end
    for _, flash in ipairs(PokedexSources.pageFlashes[role] or {}) do
      chars[flash.char] = true
      palettes[flash.palette] = true
      if flash.screen ~= nil then
        screens[flash.screen] = true
      end
      markCells(flash.cells)
    end
    local bankSpecs = PokedexSources.spriteBanks[role] or {}
    for _, pair in ipairs(PokedexSources.pageObjs[role]) do
      cells[pair.cells] = true
      anims[pair.anims] = true
      local cover = coverOf(pair.cells)
      for _, bank in ipairs(specBankValues(bankSpecs[pair.anims])) do
        requestBank(cover, bank)
      end
    end
    local subjects = PokedexSources.nativeSpriteSubjects[role]
    if type(subjects) == "table" then
      for _, choices in pairs(subjects) do
        for _, entry in pairs(choices) do
          if type(entry.cells) == "number" then
            cells[entry.cells] = true
            anims[entry.anims] = true
            local bank = entry.bank
            if bank == nil then
              bank = PokedexSources.spriteSpecValue(bankSpecs[entry.anims], entry.seq)
            end
            requestBank(coverOf(entry.cells), bank)
          elseif entry.anims ~= nil then
            anims[entry.anims] = true
          end
        end
      end
    end
  end
  for cover, palette in pairs(PokedexSources.objPalettes) do
    chars[cover] = true
    palettes[palette] = true
  end
  for _, art in pairs(PokedexSources.typeIconArt) do
    chars[art.char] = true
  end
  for _, art in pairs(PokedexSources.trainerArt) do
    chars[art.char] = true
    chars[art.standingChar] = true
    palettes[art.palette] = true
    cells[art.standingCells] = true
  end
  local geometry = PokedexSources.subjectGeometry
  palettes[geometry.type.palette] = true
  cells[geometry.type.cells] = true
  anims[geometry.type.anims] = true
  cells[geometry.trainer.cells] = true
  anims[geometry.trainer.anims] = true
  anims[geometry.standingAnims] = true
  chars[PokedexSources.numberAtlas.char] = true
  palettes[PokedexSources.numberAtlas.palette] = true
  palettes[PokedexSources.countAtlas.palette] = true
  chars[PokedexSources.countBacking.char] = true
  palettes[PokedexSources.countBacking.palette] = true
  for _, mode in ipairs({ "johto", "national" }) do
    local label = PokedexSources.dexModeLabel[mode]
    chars[label.char] = true
    palettes[label.palette] = true
    screens[label.screen] = true
  end
  local locked = PokedexSources.dexModeLabel.locked
  chars[locked.char] = true
  palettes[locked.palette] = true
  screens[locked.screen] = true
  for _, window in pairs(PokedexSources.windows) do
    palettes[window.ink.member] = true
  end
  local cellMembers = pokedexSortedKeys(cells)
  local cellOrdinal = {}
  for ordinal, memberId in ipairs(cellMembers) do
    cellOrdinal[memberId] = ordinal
  end
  local banks = {}
  for cover, set in pairs(banksByCover) do
    local list = pokedexSortedKeys(set)
    -- Bank 0 is always staged, matching the oracle staging default.
    banks[cover] = list[1] == 0 and list or { 0, unpack(list) }
  end
  -- First covering character (by member id, starting at the by-id
  -- cover) whose frozen tile count covers the cell bank's maximum
  -- scaled tile reference. Only the type-icon cells advance past
  -- their by-id cover; their per-type characters carry the tiles
  -- the generic staging references.
  local function charForCell(cellMember)
    local char = coverOf(cellMember)
    local need = PokedexSources.cellMaxTiles[cellMember]
    if need == nil then
      return char
    end
    local sortedChars = pokedexSortedKeys(PokedexSources.objCharTiles)
    local index = 1
    while sortedChars[index] ~= nil and sortedChars[index] < char do
      index = index + 1
    end
    while sortedChars[index] ~= nil and (PokedexSources.objCharTiles[sortedChars[index]] or 0) < need do
      index = index + 1
    end
    assert(sortedChars[index] ~= nil, "pokedex cell member has no tile-sufficient character: " .. cellMember)
    return sortedChars[index]
  end
  return {
    charMembers = pokedexSortedKeys(chars),
    paletteMembers = pokedexSortedKeys(palettes),
    screenMembers = pokedexSortedKeys(screens),
    cellMembers = cellMembers,
    animMembers = pokedexSortedKeys(anims),
    cellOrdinal = cellOrdinal,
    coverOf = coverOf,
    charForCell = charForCell,
    banksByCover = banks,
  }
end

local function pokedexPageSlug(role)
  return (role:gsub("%.", "-"))
end

local function pokedexRectEdits(x0, x1, y0, y1, palette)
  local edits = {}
  for ty = y0, y1 do
    for tx = x0, x1 do
      edits[#edits + 1] = { index = ty * 32 + tx, palette = palette }
    end
  end
  return edits
end

local function pokedexRowEdits(rows, palette)
  local edits = {}
  for _, ty in ipairs(rows or {}) do
    for tx = 0, 31 do
      edits[#edits + 1] = { index = ty * 32 + tx, palette = palette }
    end
  end
  return edits
end

-- Config-only simulation of the predecessor staging order: returns
-- the ordered screen leaves plus the resolved per-page background and
-- flash role bindings. Families and finalize both consume this plan.
local function pokedexScreenPlan()
  local leaves = {}
  local roleLeaf = {}
  local function stage(leaf)
    leaf.name = "pokedex.screen-" .. string.format("%03d", #leaves + 1)
    leaves[#leaves + 1] = leaf
    roleLeaf[leaf.role] = leaf
    return leaf
  end
  local bgRoleByTriple = {}
  local function composedRole(pageRole, pane, layer, char, screen, palette, nameTag)
    local key = char .. ":" .. screen .. ":" .. palette
    local role = bgRoleByTriple[key]
    if role == nil then
      role = "bg-" .. pokedexPageSlug(pageRole) .. "-" .. pane .. "-l" .. layer
      if nameTag ~= nil then
        role = role .. "-" .. nameTag
      end
      stage({ role = role, kind = "screen", char = char, screen = screen, palette = palette })
      bgRoleByTriple[key] = role
    end
    return role
  end
  local fillRoleByPair = {}
  local function fillRole(pageRole, pane, layer, char, palette)
    local key = char .. ":" .. palette
    local role = fillRoleByPair[key]
    if role == nil then
      role = "bg-" .. pokedexPageSlug(pageRole) .. "-" .. pane .. "-l" .. layer .. "-fill"
      stage({ role = role, kind = "fill", char = char, palette = palette, bank = 0 })
      fillRoleByPair[key] = role
    end
    return role
  end
  local cellRoleByKey = {}
  local function cellSignature(char, base, palette, cells)
    local parts = { tostring(char), tostring(base), tostring(palette) }
    for _, cell in ipairs(cells) do
      parts[#parts + 1] = tostring(cell.screen) .. "@" .. tostring(cell.x or 0) .. "," .. tostring(cell.y or 0)
    end
    return table.concat(parts, ":")
  end
  local function composedCellRole(pageRole, pane, layer, char, base, palette, cells)
    local key = cellSignature(char, base, palette, cells)
    local role = cellRoleByKey[key]
    if role == nil then
      role = "bg-" .. pokedexPageSlug(pageRole) .. "-" .. pane .. "-l" .. layer .. "-cells"
      stage({
        role = role,
        kind = "compose",
        char = char,
        palette = palette,
        base = base,
        overlays = cells,
      })
      cellRoleByKey[key] = role
    end
    return role
  end
  local dimmedRoleByKey = {}
  local function dimmedTabRole(char, palette, cells)
    local key = cellSignature(char, nil, palette, cells) .. ":dim11"
    local role = dimmedRoleByKey[key]
    if role == nil then
      role = "bg-entry-tabs-controls-l1-uncaught"
      assert(roleLeaf[role] == nil, "pokedex dimmed tab role collides across signatures")
      stage({
        role = role,
        kind = "compose",
        char = char,
        palette = palette,
        overlays = cells,
        edits = pokedexRectEdits(8, 15, 20, 23, 11),
      })
      dimmedRoleByKey[key] = role
    end
    return role
  end
  local buttonRoleByKey = {}
  local function buttonCellRole(pageRole, char, palette, cells, targetPalette)
    local key = pageRole .. ":" .. cellSignature(char, nil, palette, cells) .. ":" .. targetPalette
    local role = buttonRoleByKey[key]
    if role == nil then
      local suffix = targetPalette == 0 and "cells" or "disabled"
      role = "bg-" .. pageRole .. "-controls-l2-" .. suffix
      stage({
        role = role,
        kind = "compose",
        char = char,
        palette = palette,
        overlays = cells,
        edits = pokedexRectEdits(8, 23, 19, 23, targetPalette),
      })
      buttonRoleByKey[key] = role
    end
    return role
  end
  local pages = {}
  for _, role in ipairs(PokedexSources.requiredPages) do
    local backgrounds = { information = {}, controls = {} }
    for _, entry in ipairs(PokedexSources.pageLayers[role]) do
      local chromeRole
      local variants = nil
      local function bindVariant(state, variantRole)
        if variants == nil then
          variants = {}
        end
        variants[state] = variantRole
      end
      if entry.cells ~= nil then
        if (role == "grid" or role == "results") and entry.pane == "controls" and entry.layer == 2 then
          chromeRole = buttonCellRole(role, entry.char, entry.palette, entry.cells, 0)
        else
          chromeRole =
            composedCellRole(role, entry.pane, entry.layer, entry.char, entry.screen, entry.palette, entry.cells)
        end
      elseif entry.screen == nil then
        chromeRole = fillRole(role, entry.pane, entry.layer, entry.char, entry.palette)
      else
        chromeRole = composedRole(role, entry.pane, entry.layer, entry.char, entry.screen, entry.palette)
      end
      if entry.screen ~= nil and entry.screenEmpty ~= nil then
        bindVariant("native", composedRole(role, entry.pane, entry.layer, entry.char, entry.screen, entry.palette))
        if entry.screenJapanese ~= nil then
          bindVariant(
            "foreign",
            composedRole(role, entry.pane, entry.layer, entry.char, entry.screenJapanese, entry.palette, "foreign")
          )
        end
        bindVariant(
          "empty",
          composedRole(role, entry.pane, entry.layer, entry.char, entry.screenEmpty, entry.palette, "empty")
        )
      end
      if entry.screenSummary ~= nil then
        bindVariant(
          "summary",
          composedRole(
            role,
            entry.pane,
            entry.layer,
            entry.charSummary,
            entry.screenSummary,
            entry.paletteSummary,
            "summary"
          )
        )
      end
      local record = { entry = entry, chrome = chromeRole }
      if entry.screen ~= nil and entry.screenNational ~= nil then
        local nationalRole = "bg-" .. pokedexPageSlug(role) .. "-" .. entry.pane .. "-l" .. entry.layer .. "-national"
        assert(roleLeaf[nationalRole] == nil, "pokedex national variant role collides: " .. nationalRole)
        stage({
          role = nationalRole,
          kind = "screen",
          char = entry.char,
          screen = entry.screenNational,
          palette = entry.palette,
        })
        record.variants = record.variants or {}
        record.variants.national = nationalRole
      end
      if entry.mirrorUnlock == true then
        record.variants = record.variants or {}
        record.variants.national = chromeRole
      end
      if entry.screen ~= nil and entry.screenPatch ~= nil then
        record.variants = record.variants or {}
        record.variants.single = composedCellRole(
          role,
          entry.pane,
          entry.layer,
          entry.char,
          entry.screen,
          entry.palette,
          { { screen = entry.screenPatch, x = 16, y = 16 } }
        )
      end
      if entry.dimsSize == true and entry.cells ~= nil then
        record.variants = record.variants or {}
        record.variants.uncaught = dimmedTabRole(entry.char, entry.palette, entry.cells)
      end
      if
        (role == "grid" or role == "results")
        and entry.pane == "controls"
        and entry.layer == 2
        and entry.cells ~= nil
      then
        record.variants = record.variants or {}
        record.variants.disabled = buttonCellRole(role, entry.char, entry.palette, entry.cells, 11)
      end
      if entry.screen ~= nil and type(entry.unknownCells) == "table" then
        record.variants = record.variants or {}
        record.variants.unknown =
          composedCellRole(role, entry.pane, entry.layer, entry.char, entry.screen, entry.palette, entry.unknownCells)
      end
      if variants ~= nil then
        record.variants = record.variants or {}
        for state, variantRole in pairs(variants) do
          record.variants[state] = variantRole
        end
      end
      backgrounds[entry.pane][#backgrounds[entry.pane] + 1] = record
    end
    local flashes = {}
    local flashPatchRoles = {}
    for _, spec in ipairs(PokedexSources.pageFlashes[role] or {}) do
      local rowsKey = table.concat(spec.bankRows or {}, ",")
      local cellsKey = ""
      if type(spec.cells) == "table" then
        local parts = {}
        for _, cell in ipairs(spec.cells) do
          parts[#parts + 1] = tostring(cell.screen) .. "@" .. tostring(cell.x or 0) .. "," .. tostring(cell.y or 0)
        end
        cellsKey = table.concat(parts, ";")
      end
      local patchKey = spec.char
        .. ":"
        .. tostring(spec.screen)
        .. ":"
        .. cellsKey
        .. ":"
        .. spec.palette
        .. ":flash"
        .. tostring(spec.flashBank)
        .. ":rows"
        .. rowsKey
      local patchRole = flashPatchRoles[patchKey]
      if patchRole == nil then
        local rowsSuffix = rowsKey:gsub(",", "-")
        if rowsSuffix == "" then
          rowsSuffix = "full"
        end
        patchRole = "bg-"
          .. pokedexPageSlug(role)
          .. "-"
          .. spec.pane
          .. "-l"
          .. spec.layer
          .. "-flash"
          .. tostring(spec.flashBank)
          .. "-r"
          .. rowsSuffix
        local edits = pokedexRowEdits(spec.bankRows, spec.flashBank)
        if type(spec.cells) == "table" then
          stage({
            role = patchRole,
            kind = "compose",
            char = spec.char,
            palette = spec.palette,
            overlays = spec.cells,
            edits = edits,
          })
        elseif spec.screen == nil then
          stage({
            role = patchRole,
            kind = "fill",
            char = spec.char,
            palette = spec.palette,
            bank = spec.flashBank,
          })
        else
          stage({
            role = patchRole,
            kind = "screen",
            char = spec.char,
            screen = spec.screen,
            palette = spec.palette,
            edits = edits,
          })
        end
        flashPatchRoles[patchKey] = patchRole
      end
      flashes[spec.action] = {
        pane = spec.pane,
        layer = spec.layer,
        chrome = patchRole,
        x = spec.x,
        y = spec.y,
        width = spec.width,
        height = spec.height,
      }
    end
    pages[role] = { backgrounds = backgrounds, flashes = flashes }
  end
  -- Registration banner flash strip (first registration screen layer).
  local bannerLayer = nil
  for _, entry in ipairs(PokedexSources.pageLayers.registration) do
    if entry.screen ~= nil then
      bannerLayer = entry
      break
    end
  end
  assert(bannerLayer ~= nil, "registration page layers carry their banner screen")
  stage({
    role = "bg-registration-banner7",
    kind = "screen",
    char = bannerLayer.char,
    screen = bannerLayer.screen,
    palette = bannerLayer.palette,
    edits = pokedexRowEdits({ 0, 1 }, 7),
    region = { x = 0, y = 0, widthTiles = 32, heightTiles = 2 },
  })
  return { leaves = leaves, roleLeaf = roleLeaf, pages = pages, bannerLayer = bannerLayer }
end

local function pokedexAreaRecords(versionId)
  local symbols = PokedexSources.areaMapSymbols()
  local landmarkBanks = PokedexSources.textBindings(versionId).landmarks
  local function resolveName(kind, id)
    local symbol = symbols[kind][id]
    if symbol == nil then
      return { bankId = 0, messageId = 0 }
    end
    local headerId = MapCatalog.idForSymbol(symbol)
    assert(headerId ~= nil, "pokedex area names an unknown retail map " .. symbol)
    local record = MapCatalog.get(headerId)
    assert(record ~= nil, "pokedex area resolves no map record for " .. symbol)
    local sectionId = record.mapSectionNativeId
    if type(sectionId) ~= "number" or sectionId % 1 ~= 0 or sectionId == 0 then
      return { bankId = landmarkBanks.fallbackBankId, messageId = landmarkBanks.fallbackMessageId }
    end
    return { bankId = landmarkBanks.bankId, messageId = sectionId }
  end
  local outdoor = {}
  for id = 1, 68 do
    local name = resolveName("outdoor", id)
    local record = { bankId = name.bankId, messageId = name.messageId }
    local symbol = symbols.outdoor[id]
    if symbol == "MAP_ROUTE_2" or symbol == "MAP_ROUTE_2_EAST" then
      record.rectX, record.rectY, record.rectWidth, record.rectHeight = 32, 4, 1, 3
    elseif symbol == "MAP_ROUTE_10" then
      record.rectWidth, record.rectHeight = 1, 2
    elseif symbol == "MAP_ROUTE_16" or symbol == "MAP_ROUTE_16_EAST" then
      record.rectX, record.rectY, record.rectWidth, record.rectHeight = 35, 8, 2, 1
    end
    outdoor[#outdoor + 1] = record
  end
  local dungeon = {}
  for id = 1, 25 do
    local name = resolveName("dungeon", id)
    local symbol = symbols.dungeon[id]
    local nativeMapId = nil
    if symbol ~= nil then
      nativeMapId = MapCatalog.idForSymbol(symbol)
    end
    local shape, offsetX, offsetY = 0, 0, 0
    if
      nativeMapId == 0x7C
      or nativeMapId == 0xB2
      or nativeMapId == 0xB3
      or nativeMapId == 0x71
      or nativeMapId == 0x13B
      or (nativeMapId ~= nil and nativeMapId >= 0x1EA and nativeMapId <= 0x1EC)
    then
      shape, offsetY = 6, 4
    elseif nativeMapId == 0x60 or nativeMapId == 0x1E7 then
      offsetX, offsetY = 4, 4
    end
    dungeon[#dungeon + 1] = {
      bankId = name.bankId,
      messageId = name.messageId,
      shape = shape,
      offsetX = offsetX,
      offsetY = offsetY,
    }
  end
  return outdoor, dungeon
end

-- The area list sorts by the retail alphabetical map order, mixing
-- overworld and dungeon rows instead of grouping by namespace.
local function pokedexAreaOrder()
  local symbols = PokedexSources.areaMapSymbols()
  local keyBySymbol = {}
  for id, symbol in pairs(symbols.outdoor) do
    keyBySymbol[symbol] = "dex-outdoor-" .. id
  end
  for id, symbol in pairs(symbols.dungeon) do
    keyBySymbol[symbol] = "dex-dungeon-" .. id
  end
  local order = {}
  local seen = {}
  for _, symbol in ipairs(PokedexSources.areaAlphabeticalSymbols) do
    local key = keyBySymbol[symbol]
    assert(key ~= nil, "pokedex area order names no habitat geometry: " .. symbol)
    assert(seen[key] == nil, "pokedex area order repeats " .. key)
    seen[key] = true
    order[#order + 1] = key
  end
  for _, key in pairs(keyBySymbol) do
    assert(seen[key] == true, "pokedex area order leaves out " .. key)
  end
  return order
end

local function pokedexPaletteGroups()
  local groups = {}
  for _, window in pairs(PokedexSources.windows) do
    local ink = window.ink
    local key = ink.member .. ":" .. ink.bank
    local group = groups[key]
    if group == nil then
      group = { member = ink.member, bank = ink.bank, slots = {} }
      groups[key] = group
    end
    group.slots[ink.fg] = true
    group.slots[ink.sh] = true
  end
  local ordered = {}
  for _, group in pairs(groups) do
    group.slotList = pokedexSortedKeys(group.slots)
    ordered[#ordered + 1] = group
  end
  table.sort(ordered, function(left, right)
    if left.member ~= right.member then
      return left.member < right.member
    end
    return left.bank < right.bank
  end)
  return ordered
end

local function pokedexLeafNames()
  local inventory = pokedexInventory()
  local plan = pokedexScreenPlan()
  local names = { "pokedex.scan", "pokedex.source-facts" }
  for _, leaf in ipairs(plan.leaves) do
    names[#names + 1] = leaf.name
  end
  for _, memberId in ipairs(inventory.cellMembers) do
    local cover = inventory.coverOf(memberId)
    for _, bank in ipairs(inventory.banksByCover[cover] or { 0 }) do
      names[#names + 1] = "pokedex.cell-" .. memberId .. "-b" .. bank
    end
  end
  for _, typeName in ipairs(PokedexSources.typeOrder) do
    names[#names + 1] = "pokedex.art-type-" .. typeName
  end
  for _, gender in ipairs({ "female", "male" }) do
    names[#names + 1] = "pokedex.art-trainer-figure-" .. gender
    names[#names + 1] = "pokedex.art-trainer-height-" .. gender
  end
  for _, memberId in ipairs(inventory.animMembers) do
    names[#names + 1] = "pokedex.anim-" .. memberId
  end
  for _, group in ipairs(pokedexPaletteGroups()) do
    names[#names + 1] = "pokedex.palette-" .. group.member .. "-b" .. group.bank
  end
  names[#names + 1] = "pokedex.footprint-atlas"
  for _, gender in ipairs({ "female", "male" }) do
    names[#names + 1] = "pokedex.spinda-" .. gender .. "-normal"
    names[#names + 1] = "pokedex.spinda-" .. gender .. "-shiny"
  end
  for digit = 0, PokedexSources.numberAtlas.digits - 1 do
    names[#names + 1] = "pokedex.number-caught-" .. digit
    names[#names + 1] = "pokedex.number-seen-" .. digit
    names[#names + 1] = "pokedex.number-count-" .. digit
  end
  names[#names + 1] = "pokedex.number-marker"
  names[#names + 1] = "pokedex.count-label-backing"
  names[#names + 1] = "pokedex.count-number-backing"
  names[#names + 1] = "pokedex.dexmode-johto"
  names[#names + 1] = "pokedex.dexmode-national"
  names[#names + 1] = "pokedex.dexmode-locked"
  return names
end

local function pokedexFamilies(version)
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local archives = PokedexSources.archives
  local graphicsPath = archives.graphics.path
  local inventory = pokedexInventory()
  local plan = pokedexScreenPlan()
  local function member(memberId)
    return { kind = "narc_member", path = graphicsPath, memberId = memberId, lz10 = "auto" }
  end
  local function fileOutput(role)
    return { kind = "file", path = PokedexCache.assetDir() .. "/" .. role .. ".g4im" }
  end

  do
    local speciesKeys = {}
    for id = 0, PokedexSources.speciesSlots - 1 do
      speciesKeys[#speciesKeys + 1] = MonSources.speciesKeys[id] or ""
    end
    local orderedPolicies = {}
    for key in pairs(PokedexSources.orderedPolicies) do
      local policy = PokedexSources.orderedPolicies[key]
      orderedPolicies[#orderedPolicies + 1] = {
        key = key,
        capacity = policy.capacity,
        rememberCaughtVariants = policy.rememberCaughtVariants == true,
        gendered = policy.gendered == true,
      }
    end
    table.sort(orderedPolicies, function(left, right)
      return left.key < right.key
    end)
    local automaticFamilies = {}
    for key, count in pairs(PokedexSources.automaticFamilies) do
      automaticFamilies[#automaticFamilies + 1] = { key = key, count = count }
    end
    table.sort(automaticFamilies, function(left, right)
      return left.key < right.key
    end)
    local personalityFamilies = {}
    for key, enabled in pairs(PokedexSources.personalityFamilies) do
      if enabled == true then
        personalityFamilies[#personalityFamilies + 1] = key
      end
    end
    table.sort(personalityFamilies)
    local altHeightFamilies = {}
    for key, family in pairs(PokedexSources.altHeightFamilies) do
      altHeightFamilies[#altHeightFamilies + 1] = {
        key = key,
        base = family.base,
        forms = family.forms,
        halfFacing = family.halfFacing == true,
        doubleFacing = family.doubleFacing == true,
        stride = family.stride,
      }
    end
    table.sort(altHeightFamilies, function(left, right)
      return left.key < right.key
    end)
    local areaOutdoor, areaDungeon = pokedexAreaRecords(version.id)
    add({
      name = "pokedex-data",
      operation = "hgss.pokedex_data",
      sources = {
        measuresBase = { kind = "rom_file", path = archives.measuresBase.path },
        measuresOrigin = { kind = "rom_file", path = archives.measuresOrigin.path },
        slider = { kind = "rom_file", path = archives.slider.path },
        habitat = { kind = "rom_file", path = archives.habitat.path },
        johtoInverse = { kind = "rom_file", path = archives.johtoInverse.path },
        portraitY = { kind = "rom_file", path = archives.portraitY.path },
        portraitYAlt = { kind = "rom_file", path = archives.portraitYAlt.path },
      },
      parameters = {
        versionId = version.id,
        language = assert(MonSources.versionLanguages[version.id]),
        cacheFormat = PokedexCache.FORMAT,
        catalogSchema = PokedexCache.CATALOG_SCHEMA,
        provenanceSource = PokedexSources.provenance,
        measuresMemberCount = archives.measuresBase.memberCount,
        sliderMemberCount = archives.slider.memberCount,
        habitatMemberCount = archives.habitat.memberCount,
        inverseMemberCount = archives.johtoInverse.memberCount,
        portraitYMemberCount = archives.portraitY.memberCount,
        portraitYAltMemberCount = archives.portraitYAlt.memberCount,
        speciesKeys = speciesKeys,
        speciesSlots = PokedexSources.speciesSlots,
        sliderRows = PokedexSources.sliderRows,
        johtoCount = PokedexSources.johtoCount,
        letterOrder = PokedexSources.letterOrder,
        typeOrder = PokedexSources.typeOrder,
        shapeOrder = PokedexSources.shapeOrder,
        habitatBases = PokedexSources.habitatBases,
        maskBits = PokedexSources.maskBits,
        completionExclusions = PokedexSources.completionExclusions,
        orderedPolicies = orderedPolicies,
        automaticFamilies = automaticFamilies,
        personalityFamilies = personalityFamilies,
        pichuVariants = PokedexSources.pichuVariants,
        altHeightFamilies = altHeightFamilies,
        areaOutdoor = areaOutdoor,
        areaDungeon = areaDungeon,
        areaFallback = PokedexSources.areaMapFallback,
        evaluation = PokedexSources.evaluation,
        shapeOptionOrder = PokedexSources.shapeOptionOrder,
        areaOrder = pokedexAreaOrder(),
        textBindings = PokedexSources.textBindings(version.id),
        searchText = PokedexSources.searchText(),
        entryText = PokedexSources.entryText(),
        formNames = PokedexSources.formNameMessages(),
      },
      outputs = {
        catalog = { kind = "file", path = PokedexCache.catalogPath() },
        provenance = { kind = "file", path = PokedexCache.provenancePath("data") },
        marker = { kind = "file", path = PokedexCache.dataMarkerPath() },
      },
      size = "normal",
    })
  end

  add({
    name = "pokedex.scan",
    operation = "nitro.g2d.archive_scan",
    sources = { archive = { kind = "rom_file", path = graphicsPath } },
    parameters = {
      memberCount = archives.graphics.memberCount,
      expectedCharacters = #inventory.charMembers,
      expectedCells = #inventory.cellMembers,
      expectedAnimations = #inventory.animMembers,
      expectedScreens = #inventory.screenMembers,
    },
    outputs = {},
    size = "normal",
  })
  add({
    name = "pokedex.source-facts",
    operation = "hgss.source_facts",
    sources = {},
    parameters = {
      facts = {
        { role = "graphics", source = { kind = "rom_file", path = archives.graphics.path } },
        { role = "footprints", source = { kind = "rom_file", path = archives.footprints.path } },
        { role = "font", source = { kind = "rom_file", path = archives.font.path } },
      },
    },
    outputs = {},
    size = "normal",
  })

  local function fillEntries(bank, columns, rows, tileOf)
    local entries = {}
    for ty = 0, rows - 1 do
      for tx = 0, columns - 1 do
        entries[#entries + 1] = {
          sourceIndex = tileOf(tx, ty),
          destX = tx,
          destY = ty,
          bank = bank,
          flipH = false,
          flipV = false,
        }
      end
    end
    return entries
  end

  for _, leaf in ipairs(plan.leaves) do
    local outputPath = PokedexCache.assetDir() .. "/" .. leaf.role .. ".g4im"
    if leaf.kind == "fill" then
      add({
        name = leaf.name,
        operation = "nitro.g2d.tiles",
        sources = {
          character = member(leaf.char),
          palette = member(leaf.palette),
        },
        parameters = {
          widthTiles = 32,
          heightTiles = 24,
          entries = fillEntries(leaf.bank, 32, 24, function()
            return 0
          end),
        },
        outputs = { image = { kind = "file", path = outputPath } },
        size = "normal",
      })
    elseif leaf.kind == "compose" then
      local overlays = {}
      for _, cell in ipairs(leaf.overlays) do
        overlays[#overlays + 1] = { screen = member(cell.screen), x = cell.x or 0, y = cell.y or 0 }
      end
      local sources = {
        character = member(leaf.char),
        palette = member(leaf.palette),
      }
      if leaf.base ~= nil then
        sources.screen = member(leaf.base)
      end
      local parameters = {
        transparentZero = true,
        backdrop = false,
        compose = {
          widthTiles = 32,
          heightTiles = 24,
          blank = leaf.base == nil,
          overlays = overlays,
        },
      }
      if leaf.edits ~= nil then
        parameters.edits = leaf.edits
      end
      add({
        name = leaf.name,
        operation = "nitro.g2d.screen",
        sources = sources,
        parameters = parameters,
        outputs = { image = { kind = "file", path = outputPath } },
        size = "normal",
      })
    else
      local parameters = { transparentZero = true, backdrop = false }
      if leaf.edits ~= nil then
        parameters.edits = leaf.edits
      end
      if leaf.region ~= nil then
        parameters.region = leaf.region
      end
      add({
        name = leaf.name,
        operation = "nitro.g2d.screen",
        sources = {
          character = member(leaf.char),
          palette = member(leaf.palette),
          screen = member(leaf.screen),
        },
        parameters = parameters,
        outputs = { image = { kind = "file", path = outputPath } },
        size = "normal",
      })
    end
  end

  for _, memberId in ipairs(inventory.cellMembers) do
    local cover = inventory.coverOf(memberId)
    local ordinal = inventory.cellOrdinal[memberId]
    for _, bank in ipairs(inventory.banksByCover[cover] or { 0 }) do
      add({
        name = "pokedex.cell-" .. memberId .. "-b" .. bank,
        operation = "nitro.g2d.cell_bank",
        sources = {
          character = member(inventory.charForCell(memberId)),
          palette = member(PokedexSources.objPalettes[cover]),
          cells = member(memberId),
        },
        parameters = { paletteOverride = bank },
        outputs = {
          cells = {
            kind = "id",
            directory = PokedexCache.assetDir() .. "/cell-" .. string.format("%02d", ordinal) .. "-",
            suffix = bank == 0 and "-img.g4im" or "-b" .. bank .. "-img.g4im",
            idBase = 1,
          },
        },
        size = "normal",
      })
    end
  end

  local geometry = PokedexSources.subjectGeometry
  for _, typeName in ipairs(PokedexSources.typeOrder) do
    local art = PokedexSources.typeIconArt[typeName]
    add({
      name = "pokedex.art-type-" .. typeName,
      operation = "nitro.g2d.cell_bank",
      sources = {
        character = member(art.char),
        palette = member(geometry.type.palette),
        cells = member(geometry.type.cells),
      },
      parameters = { paletteOverride = art.paletteBank },
      outputs = {
        cells = {
          kind = "id",
          directory = PokedexCache.assetDir() .. "/type-" .. typeName .. "-img-",
          suffix = ".g4im",
          idBase = 1,
        },
      },
      size = "normal",
    })
  end
  for _, gender in ipairs({ "female", "male" }) do
    local art = PokedexSources.trainerArt[gender]
    add({
      name = "pokedex.art-trainer-figure-" .. gender,
      operation = "nitro.g2d.cell_bank",
      sources = {
        character = member(art.char),
        palette = member(art.palette),
        cells = member(geometry.trainer.cells),
      },
      parameters = { paletteOverride = 0 },
      outputs = {
        cells = {
          kind = "id",
          directory = PokedexCache.assetDir() .. "/trainer-figure-" .. gender .. "-img-",
          suffix = ".g4im",
          idBase = 1,
        },
      },
      size = "normal",
    })
    add({
      name = "pokedex.art-trainer-height-" .. gender,
      operation = "nitro.g2d.cell_bank",
      sources = {
        character = member(art.standingChar),
        palette = member(art.palette),
        cells = member(art.standingCells),
      },
      parameters = { paletteOverride = 0 },
      outputs = {
        cells = {
          kind = "id",
          directory = PokedexCache.assetDir() .. "/trainer-height-" .. gender .. "-img-",
          suffix = ".g4im",
          idBase = 1,
        },
      },
      size = "normal",
    })
  end

  for _, memberId in ipairs(inventory.animMembers) do
    add({
      name = "pokedex.anim-" .. memberId,
      operation = "nitro.g2d.animation_metadata",
      sources = { animation = member(memberId) },
      parameters = {},
      outputs = {},
      size = "normal",
    })
  end

  for _, group in ipairs(pokedexPaletteGroups()) do
    add({
      name = "pokedex.palette-" .. group.member .. "-b" .. group.bank,
      operation = "nitro.g2d.palette",
      sources = { palette = member(group.member) },
      parameters = { banks = { group.bank }, entries = group.slotList },
      outputs = {},
      size = "normal",
    })
  end

  add({
    name = "pokedex.footprint-atlas",
    operation = "hgss.mon_footprint_atlas",
    sources = { footprints = { kind = "rom_file", path = archives.footprints.path } },
    parameters = { cols = 32, memberBase = 3 },
    outputs = { image = fileOutput("footprints") },
    size = "normal",
  })

  for _, gender in ipairs({ "female", "male" }) do
    for _, shiny in ipairs({ "normal", "shiny" }) do
      add({
        name = "pokedex.spinda-" .. gender .. "-" .. shiny,
        operation = "hgss.mon_indexed_portrait",
        sources = {
          pokemonGraphics = {
            kind = "rom_file",
            path = HgssArchives.resolve("pokemon_graphics", version.id).path,
          },
          pokemonGraphicsOther = {
            kind = "rom_file",
            path = HgssArchives.resolve("pokemon_graphics_other", version.id).path,
          },
        },
        parameters = {},
        outputs = {},
        size = "normal",
      })
    end
  end

  local numberSpec = PokedexSources.numberAtlas
  local function numberLeaf(name, tileIndex, specChar, specPalette, bank, remap)
    local entry = {
      sourceIndex = tileIndex,
      destX = 0,
      destY = 0,
      bank = bank,
      flipH = false,
      flipV = false,
    }
    if remap ~= nil and #remap > 0 then
      entry.remap = remap
    end
    local parameters = {
      widthTiles = 1,
      heightTiles = 1,
      entries = { entry },
    }
    add({
      name = name,
      operation = "nitro.g2d.tiles",
      sources = {
        character = specChar,
        palette = specPalette,
      },
      parameters = parameters,
      outputs = { image = fileOutput(name:gsub("^pokedex%.", "")) },
      size = "normal",
    })
  end
  for digit = 0, numberSpec.digits - 1 do
    numberLeaf(
      "pokedex.number-caught-" .. digit,
      numberSpec.caughtBase + digit,
      member(numberSpec.char),
      member(numberSpec.palette),
      numberSpec.bank,
      {}
    )
    numberLeaf(
      "pokedex.number-seen-" .. digit,
      numberSpec.seenBase + digit,
      member(numberSpec.char),
      member(numberSpec.palette),
      numberSpec.bank,
      {}
    )
    local countSpec = PokedexSources.countAtlas
    numberLeaf(
      "pokedex.number-count-" .. digit,
      digit,
      {
        kind = "narc_member",
        path = archives.font.path,
        memberId = countSpec.char,
        lz10 = "auto",
      },
      member(countSpec.palette),
      countSpec.bank,
      {
        { value = 0, mapped = countSpec.background },
        { value = 1, mapped = countSpec.foreground },
        { value = 2, mapped = countSpec.shadow },
      }
    )
  end
  numberLeaf(
    "pokedex.number-marker",
    numberSpec.marker,
    member(numberSpec.char),
    member(numberSpec.palette),
    numberSpec.bank,
    {}
  )

  local backingSpec = PokedexSources.countBacking
  add({
    name = "pokedex.count-label-backing",
    operation = "nitro.g2d.tiles",
    sources = {
      character = member(backingSpec.char),
      palette = member(backingSpec.palette),
    },
    parameters = {
      widthTiles = backingSpec.labelColumns,
      heightTiles = backingSpec.labelRows,
      entries = fillEntries(backingSpec.bank, backingSpec.labelColumns, backingSpec.labelRows, function()
        return backingSpec.labelTile
      end),
    },
    outputs = { image = fileOutput("count-label-backing") },
    size = "normal",
  })
  add({
    name = "pokedex.count-number-backing",
    operation = "nitro.g2d.tiles",
    sources = {
      character = member(backingSpec.char),
      palette = member(backingSpec.palette),
    },
    parameters = {
      widthTiles = backingSpec.numberColumns,
      heightTiles = backingSpec.labelRows,
      entries = fillEntries(backingSpec.bank, backingSpec.numberColumns, backingSpec.labelRows, function(_, ty)
        return ty == 0 and backingSpec.numberTopTile or backingSpec.labelTile
      end),
    },
    outputs = { image = fileOutput("count-number-backing") },
    size = "normal",
  })

  for _, mode in ipairs({ "johto", "national" }) do
    local label = PokedexSources.dexModeLabel[mode]
    add({
      name = "pokedex.dexmode-" .. mode,
      operation = "nitro.g2d.screen",
      sources = {
        character = member(label.char),
        palette = member(label.palette),
        screen = member(label.screen),
      },
      parameters = { transparentZero = true, backdrop = false },
      outputs = { image = fileOutput("bg-dex-mode-" .. mode) },
      size = "normal",
    })
  end
  do
    local lock = PokedexSources.dexModeLabel.locked
    local edits = {}
    for ty = lock.tileY, lock.tileY + lock.tilesHigh - 1 do
      for tx = lock.tileX, lock.tileX + lock.tilesWide - 1 do
        edits[#edits + 1] = { index = ty * 32 + tx, tile = lock.tile, flipH = false, flipV = false }
      end
    end
    add({
      name = "pokedex.dexmode-locked",
      operation = "nitro.g2d.screen",
      sources = {
        character = member(lock.char),
        palette = member(lock.palette),
        screen = member(lock.screen),
      },
      parameters = {
        transparentZero = true,
        backdrop = false,
        edits = edits,
        region = {
          x = lock.tileX,
          y = lock.tileY,
          widthTiles = lock.tilesWide,
          heightTiles = lock.tilesHigh,
        },
      },
      outputs = { image = fileOutput("bg-dex-mode-locked") },
      size = "normal",
    })
  end

  add({
    name = "pokedex",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = PokedexCache.manifestPath() },
      provenance = { kind = "file", path = PokedexCache.provenancePath("presentation") },
      marker = { kind = "file", path = PokedexCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

local function buildPokedexFinalize(results, romSha1, versionId)
  local Hashing = require("romdump.src.build.Hashing")
  local function resultOf(name)
    return assert(results[name], "pokedex finalize needs adopted results for " .. name)
  end
  local function rgba(r, g, b, a)
    return { r = r, g = g, b = b, a = a }
  end
  local projection = resultOf("pokedex-data")
  local inventory = pokedexInventory()
  local plan = pokedexScreenPlan()
  local assetDir = PokedexCache.assetDir()
  local chrome = {}
  local function stageChrome(role, result)
    local expected = assetDir .. "/" .. role .. ".g4im"
    assert(result.path == expected, "pokedex leaf path drift for role " .. role)
    chrome[role] = { path = result.path, width = result.width, height = result.height }
  end

  -- Archive scan: inventory must match the frozen config derivation.
  local scan = resultOf("pokedex.scan")
  local scanSets = { character = {}, palette = {}, cell = {}, animation = {}, screen = {} }
  local selections = { characters = 0, palettes = 0, cells = 0, animations = 0, compressed = 0, raw = 0 }
  for _, member in ipairs(scan.members) do
    scanSets[member.kind][member.id] = true
    if member.kind == "character" then
      selections.characters = selections.characters + 1
    elseif member.kind == "palette" then
      selections.palettes = selections.palettes + 1
    elseif member.kind == "cell" then
      selections.cells = selections.cells + 1
    elseif member.kind == "animation" then
      selections.animations = selections.animations + 1
    end
    if member.compressed then
      selections.compressed = selections.compressed + 1
    else
      selections.raw = selections.raw + 1
    end
  end
  local function assertSetEqual(actual, expected, label)
    for _, memberId in ipairs(expected) do
      assert(actual[memberId], "pokedex scan misses " .. label .. " member " .. memberId)
    end
    for memberId in pairs(actual) do
      local found = false
      for _, expectedId in ipairs(expected) do
        if expectedId == memberId then
          found = true
          break
        end
      end
      assert(found, "pokedex scan carries unexpected " .. label .. " member " .. memberId)
    end
  end
  assertSetEqual(scanSets.character, inventory.charMembers, "character")
  -- Palette members may exceed the config inventory (unreferenced
  -- banks); every referenced palette must be present.
  for _, memberId in ipairs(inventory.paletteMembers) do
    assert(scanSets.palette[memberId], "pokedex scan misses palette member " .. memberId)
  end
  assertSetEqual(scanSets.cell, inventory.cellMembers, "cell")
  assertSetEqual(scanSets.animation, inventory.animMembers, "animation")
  -- Screen members may exceed the config inventory (the archive
  -- carries screens no loader references); every referenced screen
  -- must be present.
  for _, memberId in ipairs(inventory.screenMembers) do
    assert(scanSets.screen[memberId], "pokedex scan misses screen member " .. memberId)
  end

  -- Cells section.
  local cells = {}
  local cellRolesByMemberBank = {}
  local cellRolesByMember = {}
  for _, memberId in ipairs(inventory.cellMembers) do
    local ordinal = inventory.cellOrdinal[memberId]
    local cover = inventory.coverOf(memberId)
    cellRolesByMemberBank[memberId] = {}
    for _, bank in ipairs(inventory.banksByCover[cover] or { 0 }) do
      local leafResult = resultOf("pokedex.cell-" .. memberId .. "-b" .. bank)
      local roles = {}
      for index, cellResult in ipairs(leafResult.cells) do
        local cellRole = bank == 0 and string.format("cell-%02d-%d", ordinal, index)
          or string.format("cell-%02d-%d-b%d", ordinal, index, bank)
        local chromeRole = cellRole .. "-img"
        stageChrome(chromeRole, cellResult)
        cells[cellRole] = {
          bounds = {
            x = cellResult.originX,
            y = cellResult.originY,
            width = cellResult.width,
            height = cellResult.height,
          },
          parts = {
            {
              chrome = chromeRole,
              source = { x = 0, y = 0, width = cellResult.width, height = cellResult.height },
              x = cellResult.originX,
              y = cellResult.originY,
              flipX = false,
              flipY = false,
              priority = 0,
              paletteGroup = "cell",
            },
          },
        }
        roles[#roles + 1] = cellRole
      end
      cellRolesByMemberBank[memberId][bank] = roles
      if bank == 0 then
        cellRolesByMember[memberId] = roles
      end
    end
  end

  -- Animations section (records reference cell roles; no images).
  local animations = {}
  local animRolesByMemberBank = {}
  local animRolesByMember = {}
  local metadataByMember = {}
  for _, memberId in ipairs(inventory.animMembers) do
    local metadata = resultOf("pokedex.anim-" .. memberId)
    metadataByMember[memberId] = metadata
  end
  for ordinal, memberId in ipairs(inventory.animMembers) do
    local cellMember = memberId - 1
    local cellRoles = cellRolesByMemberBank[cellMember]
    assert(cellRoles ~= nil, "pokedex animation member has no preceding cell member: " .. memberId)
    local cover = inventory.coverOf(cellMember)
    local metadata = metadataByMember[memberId]
    local sequences = {}
    for _, sequence in ipairs(metadata.sequences) do
      sequences[#sequences + 1] = sequence
    end
    table.sort(sequences, function(left, right)
      return left.sequenceId < right.sequenceId
    end)
    animRolesByMemberBank[memberId] = {}
    for _, bank in ipairs(inventory.banksByCover[cover] or { 0 }) do
      local bankCellRoles = cellRoles[bank]
      assert(bankCellRoles ~= nil, "pokedex animation bank cells are unstaged")
      local roles = {}
      for _, sequence in ipairs(sequences) do
        local frames = {}
        for _, frame in ipairs(sequence.frames) do
          local cellRole = bankCellRoles[frame.cell + 1]
          assert(cellRole ~= nil, "pokedex animation frame references an unknown cell")
          frames[#frames + 1] = {
            cell = cellRole,
            duration = frame.duration,
            offsetX = frame.translateX,
            offsetY = frame.translateY,
            rotation = frame.rotation,
            scaleX = frame.scaleX,
            scaleY = frame.scaleY,
          }
        end
        local once
        if sequence.playMode == "forward" then
          once = true
        elseif sequence.playMode == "forward_loop" then
          once = false
        else
          error("pokedex animation member uses an unsupported play mode: " .. memberId, 0)
        end
        local animRole = bank == 0 and string.format("anim-%02d-%d", ordinal, sequence.sequenceId + 1)
          or string.format("anim-%02d-%d-b%d", ordinal, sequence.sequenceId + 1, bank)
        animations[animRole] = {
          frames = frames,
          loopFrom = sequence.loopStartFrameIdx + 1,
          direction = "forward",
          once = once,
        }
        roles[#roles + 1] = animRole
      end
      animRolesByMemberBank[memberId][bank] = roles
      if bank == 0 then
        animRolesByMember[memberId] = roles
      end
    end
  end

  -- Windows with source-resolved ink.
  local function inkColor(memberId, bank, slot)
    local leafResult = resultOf("pokedex.palette-" .. memberId .. "-b" .. bank)
    for _, entry in ipairs(leafResult.entries) do
      if entry.bank == bank and entry.index - bank * 16 == slot then
        return rgba(entry.r, entry.g, entry.b, 255)
      end
    end
    error("pokedex window names an unresolvable color", 0)
  end
  local windows = {}
  for key, record in pairs(PokedexSources.windows) do
    local ink = record.ink
    windows[key] = {
      pane = record.pane,
      layer = record.layer,
      x = record.x,
      y = record.y,
      width = record.width,
      height = record.height,
      font = record.font,
      foreground = inkColor(ink.member, ink.bank, ink.fg),
      shadow = inkColor(ink.member, ink.bank, ink.sh),
      background = rgba(record.background.r, record.background.g, record.background.b, record.background.a),
      align = record.align,
      paletteGroup = record.paletteGroup,
      printX = record.printX,
      printY = record.printY,
      lineAdvance = record.lineAdvance,
      textRole = record.textRole,
    }
  end

  -- Screen leaves staged the plan roles.
  for _, leaf in ipairs(plan.leaves) do
    stageChrome(leaf.role, resultOf(leaf.name))
  end

  -- Pages.
  local sprites = {}
  local pages = {}
  local roleByTriple = {}
  local pageSpriteFor = {}
  local function densePriorities(role, pane)
    local pagePriorities = PokedexSources.pagePriorities[role]
    assert(pagePriorities ~= nil, "pokedex source map misses priorities: " .. role)
    local panePriorities = pagePriorities[pane]
    assert(panePriorities ~= nil, "pokedex source map misses priorities: " .. role .. " " .. pane)
    local dense = {}
    for layer = 0, 3 do
      local priority = panePriorities[layer]
      assert(
        type(priority) == "number" and priority % 1 == 0 and priority >= 0 and priority <= 3,
        "pokedex source map carries an invalid priority"
      )
      dense[layer + 1] = priority
    end
    return dense
  end
  for _, role in ipairs(PokedexSources.requiredPages) do
    local planPage = plan.pages[role]
    local backgrounds = { information = {}, controls = {} }
    for _, record in ipairs(planPage.backgrounds.information) do
      backgrounds.information[#backgrounds.information + 1] = record
    end
    for _, record in ipairs(planPage.backgrounds.controls) do
      backgrounds.controls[#backgrounds.controls + 1] = record
    end
    local function backgroundRecord(record)
      local entry = record.entry
      local pagePriority = PokedexSources.pagePriorities[role]
      local panePriority = (pagePriority and pagePriority[entry.pane]) or PokedexSources.bgPriority[entry.pane]
      local built = {
        chrome = record.chrome,
        layer = entry.layer,
        x = 0,
        y = 0,
        priority = panePriority[entry.layer],
        paletteGroup = "chrome",
        scroll = entry.scroll,
      }
      if record.variants ~= nil then
        local variants = {}
        for state, variantRole in pairs(record.variants) do
          variants[state] = variantRole
        end
        built.variants = variants
      end
      return built
    end
    local builtBackgrounds = { information = {}, controls = {} }
    for _, pane in ipairs({ "information", "controls" }) do
      for _, record in ipairs(backgrounds[pane]) do
        builtBackgrounds[pane][#builtBackgrounds[pane] + 1] = backgroundRecord(record)
      end
    end

    local pageSprites = {}
    local tripleRoles = {}
    local usedBanks = {}
    local usedBankSeen = {}
    local bankSpecs = PokedexSources.spriteBanks[role] or {}
    local prioritySpecs = PokedexSources.spritePriorities[role] or {}
    for _, pair in ipairs(PokedexSources.pageObjs[role]) do
      local metadata = metadataByMember[pair.anims]
      assert(metadata ~= nil, "pokedex OBJ map references an unknown animation member: " .. role)
      local sequenceCount = #metadata.sequences
      local spec = bankSpecs[pair.anims]
      local prioritySpec = prioritySpecs[pair.anims]
      local anchors = (PokedexSources.spriteAnchors[role] or {})[pair.anims] or {}
      for seqIndex = 1, sequenceCount do
        local bank = PokedexSources.spriteSpecValue(spec, seqIndex)
        local bankKey = pair.cells .. ":" .. bank
        if not usedBankSeen[bankKey] then
          usedBankSeen[bankKey] = true
          usedBanks[#usedBanks + 1] = bankKey
        end
        local bankedAnims = animRolesByMemberBank[pair.anims] and animRolesByMemberBank[pair.anims][bank]
        assert(bankedAnims ~= nil, "pokedex OBJ map requests an unstaged animation bank: " .. role)
        local animRole = bankedAnims[seqIndex]
        assert(animRole ~= nil, "pokedex OBJ map requests an unknown sequence: " .. role)
        local spriteRole = "sprite-" .. pokedexPageSlug(role) .. "-" .. (#pageSprites + 1)
        local anchor = anchors[seqIndex]
        local x, y, pane = 0, 0, "information"
        if anchor ~= nil then
          x, y, pane = anchor.x, anchor.y, anchor.pane
        end
        sprites[spriteRole] = {
          pane = pane,
          animation = animRole,
          x = x,
          y = y,
          priority = PokedexSources.spriteSpecValue(prioritySpec, seqIndex),
          drawPriority = #pageSprites + 1,
          paletteGroup = "sprite",
        }
        pageSprites[#pageSprites + 1] = spriteRole
        tripleRoles[pair.cells .. ":" .. pair.anims .. ":" .. seqIndex .. ":" .. bank] = spriteRole
      end
    end
    local pageCells = {}
    for _, key in ipairs(usedBanks) do
      local cellsMember, bank = key:match("^(%d+):(%d+)$")
      local roles = cellRolesByMemberBank[tonumber(cellsMember)][tonumber(bank)]
      assert(roles ~= nil, "used cell bank staged")
      for _, cellRole in ipairs(roles) do
        pageCells[#pageCells + 1] = cellRole
      end
    end
    local function spriteFor(cellsMember, animsMember, seqIndex, bank)
      local key = cellsMember .. ":" .. animsMember .. ":" .. seqIndex .. ":" .. bank
      local existing = tripleRoles[key]
      if existing ~= nil then
        return existing
      end
      local bankedAnims = animRolesByMemberBank[animsMember] and animRolesByMemberBank[animsMember][bank]
      assert(bankedAnims ~= nil, "pokedex subject requests an unstaged animation bank: " .. role)
      local animRole = bankedAnims[seqIndex]
      assert(animRole ~= nil, "pokedex subject requests an unknown sequence: " .. role)
      local spriteRole = "sprite-" .. pokedexPageSlug(role) .. "-" .. (#pageSprites + 1)
      sprites[spriteRole] = {
        pane = "information",
        animation = animRole,
        x = 0,
        y = 0,
        priority = 0,
        drawPriority = #pageSprites + 1,
        paletteGroup = "sprite",
      }
      pageSprites[#pageSprites + 1] = spriteRole
      tripleRoles[key] = spriteRole
      return spriteRole
    end
    pageSpriteFor[role] = spriteFor
    roleByTriple[role] = tripleRoles
    local windowKeys = PokedexSources.pageWindows[role]
    assert(windowKeys ~= nil, "pokedex window map misses the page: " .. role)
    local pageWindows = {}
    for _, key in ipairs(windowKeys) do
      assert(windows[key] ~= nil, "pokedex window map references an unknown window: " .. role)
      pageWindows[#pageWindows + 1] = key
    end
    local priorityVariants = {}
    if role == "results" then
      local information = densePriorities(role, "information")
      local controls = densePriorities(role, "controls")
      local function withSub(informationVector, sub2, sub3)
        return { informationVector[1], informationVector[2], sub2, sub3 }
      end
      priorityVariants = {
        summary = { information = withSub(information, 2, 3), controls = controls },
        detail = { information = withSub(information, 3, 2), controls = controls },
      }
    end
    pages[role] = {
      backdrop = {
        information = rgba(0, 0, 0, 255),
        controls = rgba(16, 16, 16, 255),
      },
      backgrounds = builtBackgrounds,
      layerPriorities = {
        information = densePriorities(role, "information"),
        controls = densePriorities(role, "controls"),
      },
      priorityVariants = priorityVariants,
      bgFlashes = planPage.flashes,
      cells = pageCells,
      sprites = pageSprites,
      windows = pageWindows,
    }
  end

  -- Registration banner flash.
  do
    local bannerResult = resultOf(plan.roleLeaf["bg-registration-banner7"].name)
    pages.registration.bannerFlash = {
      chrome = "bg-registration-banner7",
      layer = plan.bannerLayer.layer,
      x = 0,
      y = 0,
      width = bannerResult.width,
      height = bannerResult.height,
    }
    assert(bannerResult.height == 16, "registration banner carries two tile rows")
  end

  -- Synthesized subject art.
  local synthesizedRoles = {}
  local function synthesizeArt(name, leafName, geometryMember, sequenceRole)
    local leafResult = resultOf(leafName)
    local sourceCells = cellRolesByMember[geometryMember]
    assert(sourceCells ~= nil, "pokedex subject art references an unknown cell member: " .. name)
    local copiedCells = {}
    local copiedBySource = {}
    for index, cellResult in ipairs(leafResult.cells) do
      local copiedRole = name .. "-cell-" .. index
      local chromeRole = name .. "-img-" .. index
      stageChrome(chromeRole, cellResult)
      cells[copiedRole] = {
        bounds = {
          x = cellResult.originX,
          y = cellResult.originY,
          width = cellResult.width,
          height = cellResult.height,
        },
        parts = {
          {
            chrome = chromeRole,
            source = { x = 0, y = 0, width = cellResult.width, height = cellResult.height },
            x = cellResult.originX,
            y = cellResult.originY,
            flipX = false,
            flipY = false,
            priority = 0,
            paletteGroup = "cell",
          },
        },
      }
      copiedCells[#copiedCells + 1] = copiedRole
      copiedBySource[sourceCells[index]] = copiedRole
    end
    assert(#copiedCells == #sourceCells, "pokedex subject art geometry drifts from its staged cells: " .. name)
    local sourceAnimation = animations[sequenceRole]
    assert(sourceAnimation ~= nil, "pokedex subject art references an unknown animation: " .. name)
    local copiedFrames = {}
    for _, frame in ipairs(sourceAnimation.frames) do
      copiedFrames[#copiedFrames + 1] = {
        cell = assert(copiedBySource[frame.cell], "subject frames resolve their copied cell"),
        duration = frame.duration,
        offsetX = frame.offsetX,
        offsetY = frame.offsetY,
        rotation = frame.rotation,
        scaleX = frame.scaleX,
        scaleY = frame.scaleY,
      }
    end
    local copiedAnimRole = name .. "-anim"
    animations[copiedAnimRole] = {
      frames = copiedFrames,
      loopFrom = sourceAnimation.loopFrom,
      direction = sourceAnimation.direction,
      once = sourceAnimation.once,
    }
    return copiedAnimRole
  end
  local geometry = PokedexSources.subjectGeometry
  local typeGeometryAnims = animRolesByMember[geometry.type.anims]
  assert(typeGeometryAnims ~= nil and #typeGeometryAnims == 1, "pokedex type icon geometry needs one sequence")
  local trainerGeometryAnims = animRolesByMember[geometry.trainer.anims]
  assert(trainerGeometryAnims ~= nil and #trainerGeometryAnims == 1, "pokedex trainer geometry needs one sequence")
  local standingGeometryAnims = animRolesByMember[geometry.standingAnims]
  assert(
    standingGeometryAnims ~= nil and #standingGeometryAnims == 1,
    "pokedex standing trainer geometry needs one sequence"
  )
  local typePages = { grid = true, results = true, registration = true }
  for _, typeName in ipairs(PokedexSources.typeOrder) do
    local animRole =
      synthesizeArt("type-" .. typeName, "pokedex.art-type-" .. typeName, geometry.type.cells, typeGeometryAnims[1])
    for pageRole in pairs(typePages) do
      local spriteRole = "sprite-" .. pokedexPageSlug(pageRole) .. "-type-" .. typeName
      sprites[spriteRole] = {
        pane = "information",
        animation = animRole,
        x = 0,
        y = 0,
        priority = 0,
        drawPriority = 0,
        paletteGroup = "sprite",
      }
      synthesizedRoles[pageRole] = synthesizedRoles[pageRole] or {}
      for _, subject in ipairs({ "type-1", "type-2" }) do
        synthesizedRoles[pageRole][subject] = synthesizedRoles[pageRole][subject] or {}
        synthesizedRoles[pageRole][subject][typeName] = spriteRole
      end
    end
  end
  for _, gender in ipairs({ "female", "male" }) do
    local figureAnim = synthesizeArt(
      "trainer-figure-" .. gender,
      "pokedex.art-trainer-figure-" .. gender,
      geometry.trainer.cells,
      trainerGeometryAnims[1]
    )
    local figureRole = "sprite-entry-size-trainer-figure-" .. gender
    sprites[figureRole] = {
      pane = "information",
      animation = figureAnim,
      x = 0,
      y = 0,
      priority = 0,
      drawPriority = 0,
      paletteGroup = "sprite",
    }
    synthesizedRoles["entry.size"] = synthesizedRoles["entry.size"] or {}
    synthesizedRoles["entry.size"]["trainer-figure"] = synthesizedRoles["entry.size"]["trainer-figure"] or {}
    synthesizedRoles["entry.size"]["trainer-figure"][gender] = figureRole
    synthesizedRoles["entry.size"]["trainer-copy"] = synthesizedRoles["entry.size"]["trainer-copy"] or {}
    synthesizedRoles["entry.size"]["trainer-copy"][gender] = figureRole
    local standingAnim = synthesizeArt(
      "trainer-height-" .. gender,
      "pokedex.art-trainer-height-" .. gender,
      PokedexSources.trainerArt[gender].standingCells,
      standingGeometryAnims[1]
    )
    local standingRole = "sprite-entry-size-trainer-" .. gender
    sprites[standingRole] = {
      pane = "information",
      animation = standingAnim,
      x = 0,
      y = 0,
      priority = 1,
      drawPriority = 0,
      paletteGroup = "sprite",
    }
    synthesizedRoles["entry.size"].trainer = synthesizedRoles["entry.size"].trainer or {}
    synthesizedRoles["entry.size"].trainer[gender] = standingRole
  end

  -- Semantic subject bindings. Iteration is sorted throughout:
  -- on-demand sprite naming counts creations, so pairs order would
  -- renumber sprite roles between processes.
  for _, pageRole in ipairs(pokedexSortedKeys(PokedexSources.nativeSpriteSubjects)) do
    local subjects = PokedexSources.nativeSpriteSubjects[pageRole]
    local page = pages[pageRole]
    assert(page ~= nil, "pokedex subject map names an unknown page: " .. tostring(pageRole))
    local triples = roleByTriple[pageRole]
    assert(triples ~= nil, "pokedex subject map names a page without sprite roles: " .. tostring(pageRole))
    local bound = {}
    for _, subject in ipairs(pokedexSortedKeys(subjects)) do
      local choices = subjects[subject]
      local boundChoices = {}
      for _, choice in ipairs(pokedexSortedKeys(choices)) do
        local entry = choices[choice]
        local role, pane
        if entry.typeIcon ~= nil then
          local pageSynthesized = synthesizedRoles[pageRole] or {}
          local subjectSynthesized = pageSynthesized[subject] or {}
          role = subjectSynthesized[entry.typeIcon]
          pane = entry.pane
          assert(role ~= nil, "pokedex subject map names an unsynthesized type icon")
        elseif entry.trainer ~= nil then
          local pageSynthesized = synthesizedRoles[pageRole] or {}
          local subjectSynthesized = pageSynthesized[subject] or {}
          role = subjectSynthesized[entry.trainer]
          pane = entry.pane
          assert(role ~= nil, "pokedex subject map names an unsynthesized trainer")
        else
          local bankSpec = (PokedexSources.spriteBanks[pageRole] or {})[entry.anims]
          local bank = entry.bank
          if bank == nil then
            bank = PokedexSources.spriteSpecValue(bankSpec, entry.seq)
          end
          role = triples[entry.cells .. ":" .. entry.anims .. ":" .. entry.seq .. ":" .. bank]
          pane = entry.pane
          if role == nil then
            role = pageSpriteFor[pageRole](entry.cells, entry.anims, entry.seq, bank)
          end
          assert(role ~= nil, "pokedex subject map references an unplaced sequence")
        end
        assert(pane == "information" or pane == "controls", "pokedex subject map names an unknown pane")
        boundChoices[choice] = {
          sprite = role,
          pane = pane,
          priority = type(entry.priority) == "number" and entry.priority or 0,
        }
      end
      bound[subject] = boundChoices
    end
    page.spriteSubjects = bound
  end

  -- Footprints.
  local footprints = {}
  local atlasResult = resultOf("pokedex.footprint-atlas")
  assert(atlasResult.path == assetDir .. "/footprints.g4im", "footprint atlas path drift")
  chrome["footprints"] = {
    path = atlasResult.path,
    width = atlasResult.width,
    height = atlasResult.height,
  }
  local anchor = PokedexSources.footprintAnchor
  local cols = 32
  for index, key in ipairs(projection.speciesOrder) do
    footprints[key] = {
      chrome = "footprints",
      source = {
        x = ((index - 1) % cols) * 16,
        y = math.floor((index - 1) / cols) * 16,
        width = 16,
        height = 16,
      },
      anchorX = anchor.x,
      anchorY = anchor.y,
    }
  end

  -- Area maps from the projection region bounds.
  local areaMaps = {}
  local boundsByRegion = {}
  for _, bounds in ipairs(projection.regionBounds) do
    boundsByRegion[bounds.region] = bounds
  end
  for _, region in ipairs({ "johto", "kanto" }) do
    local bounds = assert(boundsByRegion[region], "pokedex projection carries region bounds")
    local cropSpec = PokedexSources.areaMapCrop
    areaMaps[region] = {
      role = "map",
      extent = { x = bounds.x, y = bounds.y, width = bounds.width, height = bounds.height },
      scrollBounds = { x = bounds.x, y = bounds.y, width = bounds.width, height = bounds.height },
      crop = { x = cropSpec.x, y = cropSpec.y, width = cropSpec.width, height = cropSpec.height },
    }
  end

  -- Number atlas, count backings, dex mode label.
  local numberAtlasResult = { caught = {}, seen = {}, count = {} }
  for digit = 0, PokedexSources.numberAtlas.digits - 1 do
    local caughtRole = "number-caught-" .. digit
    stageChrome(caughtRole, resultOf("pokedex.number-caught-" .. digit))
    numberAtlasResult.caught[#numberAtlasResult.caught + 1] = caughtRole
    local seenRole = "number-seen-" .. digit
    stageChrome(seenRole, resultOf("pokedex.number-seen-" .. digit))
    numberAtlasResult.seen[#numberAtlasResult.seen + 1] = seenRole
    local countRole = "number-count-" .. digit
    stageChrome(countRole, resultOf("pokedex.number-count-" .. digit))
    numberAtlasResult.count[#numberAtlasResult.count + 1] = countRole
  end
  stageChrome("number-marker", resultOf("pokedex.number-marker"))
  numberAtlasResult.marker = "number-marker"
  numberAtlasResult.digits = PokedexSources.numberAtlas.digits

  stageChrome("count-label-backing", resultOf("pokedex.count-label-backing"))
  stageChrome("count-number-backing", resultOf("pokedex.count-number-backing"))
  for key, backingKind in pairs(PokedexSources.countBacking.backingWindows) do
    local record = assert(windows[key], "count windows carry their inventory record: " .. key)
    record.backing = backingKind == "label" and "count-label-backing" or "count-number-backing"
  end

  local dexModeResults = {}
  for _, mode in ipairs({ "johto", "national" }) do
    local role = "bg-dex-mode-" .. mode
    stageChrome(role, resultOf("pokedex.dexmode-" .. mode))
    dexModeResults[mode] = role
  end
  stageChrome("bg-dex-mode-locked", resultOf("pokedex.dexmode-locked"))
  local lockSpec = PokedexSources.dexModeLabel.locked
  local dexModeLabel = {
    johto = dexModeResults.johto,
    national = dexModeResults.national,
    x = PokedexSources.dexModeLabel.x,
    y = PokedexSources.dexModeLabel.y,
    locked = {
      role = "bg-dex-mode-locked",
      x = lockSpec.tileX * 8,
      y = lockSpec.tileY * 8,
      width = lockSpec.tilesWide * 8,
      height = lockSpec.tilesHigh * 8,
    },
  }

  -- Spinda personalization from indexed portrait leaves.
  local spinda = (function()
    local spec = PokedexSources.spinda
    local eligibility = {}
    local firstPlanes = nil
    local normals = {}
    for _, gender in ipairs({ "male", "female" }) do
      local indexed = resultOf("pokedex.spinda-" .. gender .. "-normal")
      normals[gender] = indexed
      local frames = {}
      for _, plane in ipairs(indexed.frames) do
        assert(#plane == 6400, "pokedex spinda plane must cover its 80x80 frame")
        local rows = {}
        for y = 0, 79 do
          local chars = {}
          for x = 0, 79 do
            local value = string.byte(plane, y * 80 + x + 1)
            assert(value >= 0 and value <= 15, "pokedex spinda plane carries an out-of-range index")
            chars[#chars + 1] = value <= 3 and tostring(value) or "0"
          end
          rows[#rows + 1] = table.concat(chars)
        end
        frames[#frames + 1] = rows
      end
      eligibility[gender] = { frames = frames }
      if firstPlanes == nil then
        firstPlanes = indexed.frames[1]
      end
    end
    local function replacementColors(indexed)
      local colors = {}
      for slot = 0, 2 do
        local entry = indexed.palette[slot + spec.replacementSlotBase]
        assert(type(entry) == "table", "pokedex spinda palette carries no replacement entry")
        colors[#colors + 1] = rgba(entry.r or 0, entry.g or 0, entry.b or 0, 255)
      end
      return colors
    end
    local shinyMale = resultOf("pokedex.spinda-male-shiny")
    local replacement = {
      normal = replacementColors(normals.male),
      shiny = replacementColors(shinyMale),
    }
    local plane = assert(firstPlanes, "pokedex spinda has no reference frame")
    local allowed = { [1] = true, [2] = true, [3] = true }
    local seenPixels, found = {}, {}
    for y = 0, 79 do
      for x = 0, 79 do
        local i = y * 80 + x + 1
        if allowed[string.byte(plane, i)] and not seenPixels[i] then
          local points = {}
          local stack = { i }
          seenPixels[i] = true
          while #stack > 0 do
            local c = table.remove(stack)
            local cx = (c - 1) % 80
            local cy = math.floor((c - 1) / 80)
            points[#points + 1] = { x = cx, y = cy }
            for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
              local nx, ny = cx + d[1], cy + d[2]
              if nx >= 0 and nx < 80 and ny >= 0 and ny < 80 then
                local ni = ny * 80 + nx + 1
                if allowed[string.byte(plane, ni)] and not seenPixels[ni] then
                  seenPixels[ni] = true
                  stack[#stack + 1] = ni
                end
              end
            end
          end
          found[#found + 1] = points
        end
      end
    end
    table.sort(found, function(left, right)
      return #left > #right
    end)
    assert(#found >= 5, "pokedex spinda portrait carries no four separable spots")
    local spots = {}
    for index = 2, 5 do
      local points = found[index]
      table.sort(points, function(left, right)
        if left.y == right.y then
          return left.x < right.x
        end
        return left.y < right.y
      end)
      spots[#spots + 1] = points
    end
    return {
      eligibility = eligibility,
      replacementColors = replacement,
      spots = spots,
      secondFrameXOffset = spec.secondFrameXOffset,
    }
  end)()

  -- Back-Y offset selector map from projection rows.
  local backYOffset = {}
  for _, row in ipairs(projection.backYOffset) do
    local selector = row.key .. "/f" .. row.form .. "/" .. (row.female and "female" or "male") .. "/plain/back"
    backYOffset[selector] = row.offset
  end

  local manifest = {
    schema = PokedexCache.SCHEMA,
    versionId = versionId,
    fonts = { body = 0, header = 4 },
    pages = pages,
    chrome = chrome,
    cells = cells,
    animations = animations,
    windows = windows,
    sprites = sprites,
    pictures = { backYOffset = backYOffset },
    footprints = footprints,
    areaMaps = areaMaps,
    spinda = spinda,
    numberAtlas = numberAtlasResult,
    dexModeLabel = dexModeLabel,
    text = projection.textBindings,
  }
  local validated, schemaErr =
    PokedexAssetSchema.validateManifest(manifest, { versionId = versionId, textBindings = projection.textBindings })
  assert(validated ~= nil, "pokedex manifest is invalid: " .. tostring(schemaErr and schemaErr.message or schemaErr))

  local factByRole = {}
  for _, fact in ipairs(resultOf("pokedex.source-facts").facts) do
    factByRole[fact.role] = fact.sha1
  end
  local dependencies = {
    { kind = "pokedex-data", key = "global" },
    { kind = "mon-layout", key = "global" },
    { kind = "field-font", key = "global" },
  }
  for _, bankId in ipairs(PokedexSources.messageBankIds()) do
    if not PokedexSources.unbuildableMessageBanks[bankId] then
      dependencies[#dependencies + 1] = { kind = "message-bank", key = tostring(bankId) }
    end
  end
  table.sort(dependencies, function(left, right)
    if left.kind == right.kind then
      return left.key < right.key
    end
    return left.kind < right.kind
  end)
  local provenance = {
    schema = PokedexCache.SCHEMA,
    cacheFormat = PokedexCache.FORMAT,
    versionId = versionId,
    versionRomSha1 = romSha1,
    source = PokedexSources.provenance,
    selections = selections,
    entries = {
      { path = PokedexSources.archives.graphics.path, sha1 = assert(factByRole.graphics) },
      { path = PokedexSources.archives.footprints.path, sha1 = assert(factByRole.footprints) },
      { path = PokedexSources.archives.font.path, sha1 = assert(factByRole.font) },
    },
    dependencies = dependencies,
  }
  provenance.dependencyHash = Hashing.hashLua(provenance)
  provenance.marker = PokedexCache.marker(romSha1, provenance.dependencyHash)

  return {
    records = {
      { role = "manifest", kind = "lua", value = manifest },
      { role = "marker", kind = "bytes", value = provenance.marker },
      { role = "provenance", kind = "lua", value = provenance },
    },
    references = PokedexCache.referencedPaths(manifest),
  }
end

return {
  families = pokedexFamilies,
  buildPokedexFinalize = buildPokedexFinalize,
  pokedexLeafNames = pokedexLeafNames,
}
