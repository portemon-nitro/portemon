-- Mart recipe: Lua-owned composition over generic operations. Leaf jobs

local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldMessages = require("romdump.src.config.FieldMessages")
local MartCache = require("libs.assets.src.MartCache")
local MartAssetSchema = require("libs.assets.src.MartAssetSchema")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local MartSources = require("romdump.src.config.MartSources")
local ItemSources = require("romdump.src.config.ItemSources")

-- Mart recipe: Lua-owned composition over generic operations. Leaf jobs
-- render the shop screens/controls/animations and project the compact
-- facts (sizes, bounds, palette, message words, source hashes) that
-- buildMartFinalize consumes to assemble the catalog, manifest,
-- provenance and marker emitted by the emit.bundle root.

local function martCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, entry in pairs(value) do
    result[key] = martCopy(entry)
  end
  return result
end

-- Tagged literal encoding consumed by the bundle finalizer bridge.
local function martLiteral(value)
  local valueType = type(value)
  if valueType == "boolean" or valueType == "number" or valueType == "string" then
    return { kind = valueType, value = value }
  end
  assert(valueType == "table", "mart finalize contains an unsupported literal value")
  local keys = {}
  for key in pairs(value) do
    assert(type(key) == "number" or type(key) == "string", "mart finalize has an unsupported table key")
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
      value = martLiteral(value[key]),
    }
  end
  return { kind = "table", entries = entries }
end

local function martNarcMember(path, memberId)
  return { kind = "narc_member", path = path, memberId = memberId, lz10 = "auto" }
end

local function martScreenLayer(character, palette, screen)
  return {
    kind = "screen",
    character = character,
    palette = palette,
    screen = screen,
    transparentZero = true,
    backdrop = false,
  }
end

local function martMessageCharmap()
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

local MART_DESCRIPTION_FIELDS = {
  seals = { ids = "sealIds", stocks = "sealStocks" },
  decorations = { ids = "decorationIds", stocks = "decorationStocks" },
}

local function martDescriptionIds(kind)
  local source = MartSources.messages.descriptionSources[kind]
  local fields = MART_DESCRIPTION_FIELDS[kind]
  local idsByKey = MartSources.stockTables[fields.ids]
  local stocks = MartSources.stockTables[fields.stocks]
  local seen, ids = {}, {}
  for _, stockList in ipairs(stocks) do
    for _, key in ipairs(stockList) do
      local sourceId = assert(idsByKey[key], "mart description key has no source id: " .. key)
      local id = sourceId + source.indexOffset
      if not seen[id] then
        seen[id] = true
        ids[#ids + 1] = id
      end
    end
  end
  table.sort(ids)
  return ids
end

local function martFamilies(version)
  local archive = HgssArchives.resolve(MartSources.archive.symbol, version.id)
  local resdat = HgssArchives.resolve(MartSources.resdat.symbol, version.id)
  local messages = HgssArchives.resolve(MartSources.messages.archive.alias, version.id)
  local members = MartSources.archive.resources
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function screenFamily(name, characterId, paletteId, screenId, imageName)
    add({
      name = name,
      operation = "nitro.g2d.screen",
      sources = {
        character = martNarcMember(archive.path, characterId),
        palette = martNarcMember(archive.path, paletteId),
        screen = martNarcMember(archive.path, screenId),
      },
      parameters = { transparentZero = true, backdrop = false },
      outputs = { image = { kind = "file", path = MartCache.assetDir() .. "/" .. imageName .. ".g4im" } },
      size = "normal",
    })
  end
  screenFamily("mart.upper-items", members.main.char, members.main.palette, members.main.itemsScreen, "upper-items")
  screenFamily("mart.upper-legacy", members.main.char, members.main.palette, members.main.legacyScreen, "upper-legacy")
  screenFamily(
    "mart.lower-quantity",
    members.lower.char,
    members.lower.palette,
    members.lower.quantityScreen,
    "quantity"
  )
  screenFamily("mart.lower-confirm", members.lower.char, members.lower.palette, members.lower.confirmScreen, "confirm")

  local function lowerScreenLayer(screenId)
    return martScreenLayer(
      martNarcMember(archive.path, members.lower.char),
      martNarcMember(archive.path, members.lower.palette),
      martNarcMember(archive.path, screenId)
    )
  end
  local canvasWidth = MartSources.windows.screenWidthTiles * MartSources.windows.tileSize
  local canvasHeight = MartSources.windows.screenHeightTiles * MartSources.windows.tileSize
  for count = 0, 6 do
    local overlayName = "mart.browse-" .. count .. "-overlay"
    local overlayPath = MartCache.assetDir() .. "/browse-" .. count .. "-overlay.g4im"
    local tileColumns = MartSources.windows.screenWidthTiles
    local edits = {}
    for _, patch in ipairs(MartSources.countPatches[count]) do
      if patch.kind == "fill" then
        for y = patch.y, patch.y + patch.height - 1 do
          for x = patch.x, patch.x + patch.width - 1 do
            edits[#edits + 1] = {
              index = y * tileColumns + x,
              tile = 0,
              palette = 0,
              flipH = false,
              flipV = false,
            }
          end
        end
      elseif patch.kind == "copy" then
        for y = 0, patch.height - 1 do
          for x = 0, patch.width - 1 do
            edits[#edits + 1] = {
              index = (patch.destY + y) * tileColumns + patch.destX + x,
              sourceIndex = (patch.sourceY + y) * tileColumns + patch.sourceX + x,
            }
          end
        end
      else
        error("mart count patch kind is unknown: " .. tostring(patch.kind))
      end
    end
    add({
      name = overlayName,
      operation = "nitro.g2d.screen",
      sources = {
        character = martNarcMember(archive.path, members.lower.char),
        palette = martNarcMember(archive.path, members.lower.palette),
        screen = martNarcMember(archive.path, members.lower.countLayerScreen),
      },
      parameters = { transparentZero = true, backdrop = false, edits = edits },
      outputs = { image = { kind = "file", path = overlayPath } },
      size = "normal",
    })
    local browseLayer = lowerScreenLayer(members.lower.browseScreen)
    browseLayer.composition = "replace"
    add({
      name = "mart.browse-" .. count,
      operation = "raster.compose",
      sources = {},
      parameters = {
        width = canvasWidth,
        height = canvasHeight,
        layers = {
          browseLayer,
          {
            kind = "asset",
            asset = { job = { family = overlayName, selector = "" }, path = overlayPath },
            composition = "alpha-over",
          },
        },
      },
      outputs = { image = { kind = "file", path = MartCache.assetDir() .. "/browse-" .. count .. ".g4im" } },
      size = "normal",
    })
  end

  local function controlBank(slot)
    assert(slot == 6 or slot == 7, "mart control palette slot is a populated SUB bank")
    return slot - 6
  end
  local function cellFamily(name, cellId, paletteOverride, imageName)
    local parameters = { cellId = cellId, emptyCell = "transparent_pixel" }
    if paletteOverride ~= nil then
      parameters.paletteOverride = paletteOverride
    end
    add({
      name = name,
      operation = "nitro.g2d.cell",
      sources = {
        character = martNarcMember(archive.path, members.controls.char),
        palette = martNarcMember(archive.path, members.controls.palette),
        cells = martNarcMember(archive.path, members.controls.cell),
      },
      parameters = parameters,
      outputs = { image = { kind = "file", path = MartCache.assetDir() .. "/" .. imageName .. ".g4im" } },
      size = "normal",
    })
  end
  local controls = MartSources.controls
  cellFamily("mart.focus-item", controls.browseFocus.cell, controlBank(controls.paletteOverrides.focus), "focus-item")
  cellFamily(
    "mart.focus-cancel",
    controls.cancelFocus.cell,
    controlBank(controls.paletteOverrides.focus),
    "focus-cancel"
  )
  local pairNames = {}
  for name in pairs(controls.visualPairs) do
    pairNames[#pairNames + 1] = name
  end
  table.sort(pairNames)
  for _, name in ipairs(pairNames) do
    local pair = controls.visualPairs[name]
    cellFamily(
      "mart.control-" .. name .. "-normal",
      pair.normal,
      pair.feedback and controlBank(controls.paletteOverrides.restored) or nil,
      name .. "-normal"
    )
    cellFamily(
      "mart.control-" .. name .. "-selected",
      pair.selected,
      pair.feedback and controlBank(controls.paletteOverrides.selected) or nil,
      name .. "-selected"
    )
  end

  local function animationFamily(name, sequenceId, clipName)
    add({
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = martNarcMember(archive.path, members.controls.char),
        palette = martNarcMember(archive.path, members.controls.palette),
        cells = martNarcMember(archive.path, members.controls.cell),
        animation = martNarcMember(archive.path, members.controls.animation),
      },
      parameters = { sequenceId = sequenceId, emptyCell = "transparent_pixel" },
      outputs = {
        frames = {
          kind = "id",
          directory = MartCache.assetDir() .. "/" .. clipName .. "-",
          suffix = ".g4im",
          minDigits = 1,
        },
      },
      size = "normal",
    })
  end
  animationFamily("mart.animation-selection-entry", controls.animations.selectionEntry, "selection-entry")
  animationFamily("mart.animation-increment", controls.animations.increment, "increment")
  animationFamily("mart.animation-decrement", controls.animations.decrement, "decrement")

  local function upperScreenLayer(screenId)
    return martScreenLayer(
      martNarcMember(archive.path, members.main.char),
      martNarcMember(archive.path, members.main.palette),
      martNarcMember(archive.path, screenId)
    )
  end
  add({
    name = "mart.metrics-upper",
    operation = "raster.metrics",
    sources = {},
    parameters = {
      images = {
        upperScreenLayer(members.main.itemsScreen),
        upperScreenLayer(members.main.legacyScreen),
      },
      opaqueBounds = true,
      bottomEdgeColors = true,
    },
    outputs = {},
    size = "normal",
  })
  add({
    name = "mart.metrics-lower",
    operation = "raster.metrics",
    sources = {},
    parameters = {
      images = {
        lowerScreenLayer(members.lower.quantityScreen),
        lowerScreenLayer(members.lower.confirmScreen),
      },
    },
    outputs = {},
    size = "normal",
  })
  add({
    name = "mart.palette",
    operation = "nitro.g2d.palette",
    sources = { palette = martNarcMember(archive.path, members.controls.palette) },
    parameters = { banks = { 0 }, entries = { 12, 13, 15 } },
    outputs = {},
    size = "normal",
  })

  local charmap = martMessageCharmap()
  local function messageFamily(name, bankId, messageIds)
    add({
      name = name,
      operation = "hgss.message_entries",
      sources = { archive = martNarcMember(messages.path, bankId) },
      parameters = {
        messageIds = messageIds,
        charmapVersion = FieldMessages.charmapVersion,
        charmap = charmap,
      },
      outputs = {},
      size = "normal",
    })
  end
  local roleIds = {}
  for _, messageId in pairs(MartSources.messages.roles) do
    roleIds[#roleIds + 1] = messageId
  end
  table.sort(roleIds)
  messageFamily("mart.messages", MartSources.messages.bank, roleIds)
  messageFamily("mart.messages-seals", MartSources.messages.descriptionSources.seals.bank, martDescriptionIds("seals"))
  messageFamily(
    "mart.messages-decorations",
    MartSources.messages.descriptionSources.decorations.bank,
    martDescriptionIds("decorations")
  )

  local factSelections = {
    { role = "archive-narc", source = { kind = "rom_file", path = archive.path } },
    { role = "resdat-narc", source = { kind = "rom_file", path = resdat.path } },
  }
  for _, memberId in ipairs({
    MartSources.resdat.members.animation,
    MartSources.resdat.members.cell,
    MartSources.resdat.members.char,
    MartSources.resdat.members.palette,
    MartSources.resdat.members.header,
  }) do
    factSelections[#factSelections + 1] = {
      role = "resdat-correlation-" .. memberId,
      source = martNarcMember(resdat.path, memberId),
    }
  end
  local memberFacts = {
    { role = "main-char", memberId = members.main.char },
    { role = "main-palette", memberId = members.main.palette },
    { role = "lower-char", memberId = members.lower.char },
    { role = "lower-palette", memberId = members.lower.palette },
    { role = "control-char", memberId = members.controls.char },
    { role = "control-palette", memberId = members.controls.palette },
    { role = "control-cell", memberId = members.controls.cell },
    { role = "control-animation", memberId = members.controls.animation },
    { role = "main-items-screen", memberId = members.main.itemsScreen },
    { role = "main-legacy-screen", memberId = members.main.legacyScreen },
    { role = "main-chrome-char-primary", memberId = members.main.chromeChars[1] },
    { role = "main-chrome-screen-items", memberId = members.main.chromeScreens[1] },
    { role = "main-chrome-screen-legacy", memberId = members.main.chromeScreens[2] },
    { role = "main-chrome-char-secondary", memberId = members.main.chromeChars[2] },
    { role = "main-chrome-screen-secondary-items", memberId = members.main.chromeScreens[3] },
    { role = "main-chrome-screen-secondary-legacy", memberId = members.main.chromeScreens[4] },
    { role = "main-chrome-palette", memberId = members.main.chromePalette },
    { role = "lower-browse", memberId = members.lower.browseScreen },
    { role = "lower-count-layer", memberId = members.lower.countLayerScreen },
    { role = "lower-quantity", memberId = members.lower.quantityScreen },
    { role = "lower-confirm", memberId = members.lower.confirmScreen },
  }
  for _, fact in ipairs(memberFacts) do
    factSelections[#factSelections + 1] = {
      role = fact.role,
      source = martNarcMember(archive.path, fact.memberId),
    }
  end
  factSelections[#factSelections + 1] = {
    role = "mart-message-bank",
    source = martNarcMember(messages.path, MartSources.messages.bank),
  }
  factSelections[#factSelections + 1] = {
    role = "seals-descriptions",
    source = martNarcMember(messages.path, MartSources.messages.descriptionSources.seals.bank),
  }
  factSelections[#factSelections + 1] = {
    role = "decorations-descriptions",
    source = martNarcMember(messages.path, MartSources.messages.descriptionSources.decorations.bank),
  }
  add({
    name = "mart.source-facts",
    operation = "hgss.source_facts",
    sources = {},
    parameters = { facts = factSelections },
    outputs = {},
    size = "normal",
  })

  add({
    name = "mart",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = MartCache.manifestPath() },
      catalog = { kind = "file", path = MartCache.catalogPath() },
      provenance = { kind = "file", path = MartCache.provenancePath() },
      marker = { kind = "file", path = MartCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

-- Decodes one normalized message word stream (the message_entries
-- projection) into token records mirroring the field tokenizer kinds.
local function martTokenize(words)
  local charmap = require("romdump.src.catalog.hgss.charmap")
  local tokens = {}
  local index = 1
  while index <= #words do
    local word = words[index]
    if word == 0xFFFF then
      local kind = assert(words[index + 1], "mart message token is truncated")
      if kind == 1 then
        tokens[#tokens + 1] = { kind = "eos" }
        index = index + 2
      elseif kind == 2 then
        tokens[#tokens + 1] = { kind = "line_break" }
        index = index + 2
      elseif kind == 3 then
        tokens[#tokens + 1] = { kind = "prompt_break" }
        index = index + 2
      elseif kind == 4 then
        tokens[#tokens + 1] = { kind = "page_break" }
        index = index + 2
      elseif kind == 5 then
        local control = assert(words[index + 2], "mart message control is truncated")
        local argumentCount = assert(words[index + 3], "mart message control is truncated")
        local args = {}
        for offset = 1, argumentCount do
          args[offset] = assert(words[index + 3 + offset], "mart message control argument is truncated")
        end
        tokens[#tokens + 1] = {
          kind = FieldMessageText.controlKind(control),
          control = control,
          name = FieldMessageText.controlName(control),
          args = args,
        }
        index = index + 4 + argumentCount
      elseif kind == 6 then
        local length = assert(words[index + 2], "mart message trainer name is truncated")
        tokens[#tokens + 1] = { kind = "substitution", control = FieldMessageText.TRNAME, name = "TRNAME", args = {} }
        index = index + 3 + length
      elseif kind == 7 then
        tokens[#tokens + 1] = {
          kind = "unsupported_control",
          control = assert(words[index + 2], "mart message control is truncated"),
          args = {},
        }
        index = index + 3
      else
        error("mart message token kind is unknown: " .. tostring(kind))
      end
    else
      local text = charmap.glyphs[word]
      assert(text ~= nil, "mart message glyph is absent from the charmap")
      tokens[#tokens + 1] = { kind = "glyph", code = word, text = text }
      index = index + 1
    end
  end
  return tokens
end

local function martSameArguments(actual, expected)
  if #actual ~= #expected then
    return false
  end
  for index, value in ipairs(expected) do
    if actual[index] ~= value then
      return false
    end
  end
  return true
end

local function martCompileProgram(tokens, role)
  local parts, literal = {}, {}
  local bindings = MartSources.messages.bindings[role] or {}
  local substitutionIndex = 0
  local function flush()
    if #literal > 0 then
      parts[#parts + 1] = { kind = "literal", value = table.concat(literal) }
      literal = {}
    end
  end
  for _, token in ipairs(tokens) do
    if token.kind == "glyph" then
      literal[#literal + 1] = token.text
    elseif token.kind == "line_break" then
      flush()
      parts[#parts + 1] = { kind = "line" }
    elseif token.kind == "prompt_break" then
      flush()
      parts[#parts + 1] = { kind = "clear" }
    elseif token.kind == "page_break" then
      flush()
      parts[#parts + 1] = { kind = "scroll" }
    elseif token.kind == "substitution" then
      flush()
      substitutionIndex = substitutionIndex + 1
      local expected = bindings[substitutionIndex]
      local actualVariable = token.control - FieldMessageText.STRVAR_1
      assert(
        expected ~= nil
          and token.name == "STRVAR_1"
          and actualVariable == expected.variable
          and martSameArguments(token.args, expected.args),
        "mart message substitution does not match its role specification: " .. role
      )
      parts[#parts + 1] = { kind = "binding", name = expected.name }
    elseif token.kind == "wait" then
      flush()
      parts[#parts + 1] = { kind = "callback", name = "transaction_received" }
    elseif token.kind == "printer_callback" and token.control == MartSources.messages.transactionReceivedControl then
      flush()
      parts[#parts + 1] = { kind = "callback", name = "transaction_received" }
    elseif token.kind == "style" then
      -- Encoded by the owning textbox palette and alignment.
    elseif token.kind ~= "eos" then
      error("mart message contains an unsupported control in role " .. role)
    end
  end
  flush()
  assert(substitutionIndex == #bindings, "mart message is missing a role substitution in role " .. role)
  return { parts = parts }
end

local function martDescriptionText(tokens, role)
  local text = {}
  for _, token in ipairs(tokens) do
    if token.kind == "glyph" then
      text[#text + 1] = token.text
    elseif token.kind == "line_break" then
      text[#text + 1] = "\n"
    elseif token.kind == "prompt_break" then
      text[#text + 1] = "\r"
    elseif token.kind == "page_break" then
      text[#text + 1] = "\f"
    elseif token.kind == "eos" or token.kind == "style" then
      -- No display content.
    else
      error("mart description message contains an unsupported control in role " .. role)
    end
  end
  return table.concat(text)
end

local function martEntriesById(results, familyName)
  local metadata = assert(results[familyName], "mart finalize needs adopted results for " .. familyName)
  local byId = {}
  for _, entry in ipairs(metadata.entries) do
    byId[entry.id] = entry
  end
  return byId
end

local function martCatalog(results)
  local source = MartSources.stockTables
  local catalog = {
    schema = MartCache.CATALOG_SCHEMA,
    normalTiers = martCopy(source.normalTiers),
    specialStocks = {},
    athleteStocks = {},
    dataCardStocks = {},
    sealStocks = {},
    decorationStocks = {},
    cards = {},
    apricorns = {},
    seals = {},
    decorations = {},
  }
  local function catalogPrices(sourceLists)
    local lists = {}
    for listIndex, sourceList in ipairs(sourceLists) do
      local list = {}
      for _, itemKey in ipairs(sourceList) do
        list[#list + 1] = { subjectKey = itemKey, price = { kind = "catalog" } }
      end
      lists[listIndex] = list
    end
    return lists
  end
  local function fixedPrices(sourceLists)
    local lists = {}
    for listIndex, sourceList in ipairs(sourceLists) do
      local list = {}
      for _, entry in ipairs(sourceList) do
        list[#list + 1] = { subjectKey = entry[1], price = { kind = "fixed", value = entry[2] } }
      end
      lists[listIndex] = list
    end
    return lists
  end
  catalog.specialStocks = catalogPrices(source.specialStocks)
  catalog.athleteStocks = fixedPrices(source.athleteStocks)
  catalog.dataCardStocks = fixedPrices(source.dataCardStocks)
  catalog.sealStocks = catalogPrices(source.sealStocks)
  catalog.decorationStocks = catalogPrices(source.decorationStocks)
  for ownershipIndex = 0, 26 do
    local itemKey = assert(ItemSources.itemKeys[505 + ownershipIndex], "Data Card source identity has no semantic key")
    catalog.cards[itemKey] = { itemKey = itemKey, ownershipIndex = ownershipIndex }
  end
  for _, itemKey in ipairs(source.apricornKeys) do
    catalog.apricorns[itemKey] = itemKey:lower()
  end
  local function describe(kind, key)
    local sourceId =
      assert(source[MART_DESCRIPTION_FIELDS[kind].ids][key], "mart " .. kind .. " has no audited semantic source id")
    local displayItemKey = assert(ItemSources.itemKeys[sourceId], "mart " .. kind .. " has no source item-art alias")
    local descriptionSource = MartSources.messages.descriptionSources[kind]
    local entry = martEntriesById(results, "mart.messages-" .. kind)[sourceId + descriptionSource.indexOffset]
    assert(entry ~= nil, "mart " .. kind .. " description entry is absent")
    return {
      displayItemKey = displayItemKey,
      description = martDescriptionText(martTokenize(entry.tokens), kind .. ":" .. key),
    }
  end
  for _, sealList in ipairs(source.sealStocks) do
    for _, sealKey in ipairs(sealList) do
      if catalog.seals[sealKey] == nil then
        catalog.seals[sealKey] = describe("seals", sealKey)
      end
    end
  end
  for _, decorationList in ipairs(source.decorationStocks) do
    for _, decorationKey in ipairs(decorationList) do
      if catalog.decorations[decorationKey] == nil then
        catalog.decorations[decorationKey] = describe("decorations", decorationKey)
      end
    end
  end
  return catalog
end

-- Builds the mart emit.bundle finalize payload from adopted leaf
-- projections. `results` maps leaf family names to their typed metadata;
-- `romSha1` is the verified source identity from the frozen profile.
local function buildMartFinalize(results, romSha1)
  local Hashing = require("romdump.src.build.Hashing")
  local function factSha1(role)
    local metadata = assert(results["mart.source-facts"], "mart finalize needs source facts")
    for _, fact in ipairs(metadata.facts) do
      if fact.role == role then
        return assert(fact.sha1, "mart source fact is missing its hash: " .. role)
      end
    end
    error("mart source fact is absent: " .. role)
  end
  local archiveAlias = MartSources.archive.alias
  local resdatAlias = MartSources.resdat.alias
  local messagesAlias = MartSources.messages.archive.alias
  local members = MartSources.archive.resources
  local dependencies = {
    {
      name = "assetContract",
      sha1 = MartCache.FORMAT .. ":" .. MartCache.CATALOG_SCHEMA .. ":" .. MartCache.SCHEMA,
    },
    { name = "martSources", sha1 = Hashing.hashLua(MartSources) },
    { name = "itemKeys", sha1 = Hashing.hashLua(ItemSources.itemKeys) },
  }
  local function addNarcDependency(alias, role)
    dependencies[#dependencies + 1] = { name = alias .. ":narc", sha1 = factSha1(role) }
  end
  local function addMemberDependency(alias, memberId, role)
    dependencies[#dependencies + 1] = {
      name = alias .. ":member:" .. memberId,
      role = role,
      sha1 = factSha1(role),
    }
  end
  addNarcDependency(archiveAlias, "archive-narc")
  for _, memberId in ipairs({
    MartSources.resdat.members.animation,
    MartSources.resdat.members.cell,
    MartSources.resdat.members.char,
    MartSources.resdat.members.palette,
    MartSources.resdat.members.header,
  }) do
    addMemberDependency(resdatAlias, memberId, "resdat-correlation-" .. memberId)
  end
  addNarcDependency(resdatAlias, "resdat-narc")
  local archiveFacts = {
    { role = "main-char", memberId = members.main.char },
    { role = "main-palette", memberId = members.main.palette },
    { role = "lower-char", memberId = members.lower.char },
    { role = "lower-palette", memberId = members.lower.palette },
    { role = "control-char", memberId = members.controls.char },
    { role = "control-palette", memberId = members.controls.palette },
    { role = "control-cell", memberId = members.controls.cell },
    { role = "control-animation", memberId = members.controls.animation },
    { role = "main-items-screen", memberId = members.main.itemsScreen },
    { role = "main-legacy-screen", memberId = members.main.legacyScreen },
    { role = "main-chrome-char-primary", memberId = members.main.chromeChars[1] },
    { role = "main-chrome-screen-items", memberId = members.main.chromeScreens[1] },
    { role = "main-chrome-screen-legacy", memberId = members.main.chromeScreens[2] },
    { role = "main-chrome-char-secondary", memberId = members.main.chromeChars[2] },
    { role = "main-chrome-screen-secondary-items", memberId = members.main.chromeScreens[3] },
    { role = "main-chrome-screen-secondary-legacy", memberId = members.main.chromeScreens[4] },
    { role = "main-chrome-palette", memberId = members.main.chromePalette },
    { role = "lower-browse", memberId = members.lower.browseScreen },
    { role = "lower-count-layer", memberId = members.lower.countLayerScreen },
    { role = "lower-quantity", memberId = members.lower.quantityScreen },
    { role = "lower-confirm", memberId = members.lower.confirmScreen },
  }
  for _, fact in ipairs(archiveFacts) do
    addMemberDependency(archiveAlias, fact.memberId, fact.role)
  end
  addMemberDependency(messagesAlias, MartSources.messages.bank, "mart-message-bank")
  addMemberDependency(messagesAlias, MartSources.messages.descriptionSources.seals.bank, "seals-descriptions")
  addMemberDependency(
    messagesAlias,
    MartSources.messages.descriptionSources.decorations.bank,
    "decorations-descriptions"
  )
  local dependencyHash = Hashing.hashLua(dependencies)
  local provenance = {
    cacheFormat = MartCache.FORMAT,
    catalogSchema = MartCache.CATALOG_SCHEMA,
    schema = MartCache.SCHEMA,
    versionRomSha1 = romSha1,
    source = martCopy(MartSources.provenance),
    dependencies = dependencies,
    dependencyHash = dependencyHash,
  }

  local function assetVisual(imageName, width, height)
    return {
      image = MartCache.assetDir() .. "/" .. imageName .. ".g4im",
      width = width,
      height = height,
      offsetX = 0,
      offsetY = 0,
    }
  end
  local function cellVisual(familyName, imageName)
    local metadata = assert(results[familyName], "mart finalize needs adopted results for " .. familyName)
    local visual = assetVisual(imageName, metadata.width, metadata.height)
    assert(metadata.path == visual.image, "mart cell result path does not match its binding: " .. familyName)
    visual.offsetX = metadata.originX
    visual.offsetY = metadata.originY
    return visual
  end
  local upperMetrics = assert(results["mart.metrics-upper"], "mart finalize needs upper metrics")
  local lowerMetrics = assert(results["mart.metrics-lower"], "mart finalize needs lower metrics")
  local function animationClip(familyName, clipName)
    local metadata = assert(results[familyName], "mart finalize needs adopted results for " .. familyName)
    local reverse = metadata.playMode == "reverse" or metadata.playMode == "reverse_loop"
    local looping = metadata.playMode == "forward_loop" or metadata.playMode == "reverse_loop"
    assert(
      reverse or metadata.playMode == "forward" or metadata.playMode == "forward_loop",
      "mart animation play mode is unsupported: " .. tostring(metadata.playMode)
    )
    local frames, totalTicks = {}, 0
    for playbackIndex = 1, #metadata.frames do
      local frame = reverse and metadata.frames[#metadata.frames - playbackIndex + 1] or metadata.frames[playbackIndex]
      local visual = assetVisual(clipName .. "-" .. frame.frameId, frame.width, frame.height)
      assert(frame.path == visual.image, "mart animation frame path does not match its binding: " .. familyName)
      visual.offsetX = frame.originX
      visual.offsetY = frame.originY
      frames[#frames + 1] = { visual = visual, ticks = frame.duration }
      totalTicks = totalTicks + frame.duration
    end
    return { playback = looping and "loop" or "once", frames = frames, totalTicks = totalTicks }
  end

  local messageEntries = martEntriesById(results, "mart.messages")
  local templates, labels = {}, {}
  for role, messageId in pairs(MartSources.messages.roles) do
    local entry = assert(messageEntries[messageId], "mart message role is absent: " .. role)
    local tokens = martTokenize(entry.tokens)
    templates[role] = martCompileProgram(tokens, role)
    labels[role] = FieldMessageText.tokensToText(tokens)
  end
  local paletteByIndex = {}
  local paletteMetadata = assert(results["mart.palette"], "mart finalize needs the control palette projection")
  for _, entry in ipairs(paletteMetadata.entries) do
    paletteByIndex[entry.index] = { entry.r, entry.g, entry.b, 255 }
  end
  local textColors = {
    foreground = assert(paletteByIndex[13], "mart text foreground color is absent"),
    shadow = assert(paletteByIndex[12], "mart text shadow color is absent"),
    background = assert(paletteByIndex[15], "mart text background color is absent"),
  }

  local geometry = MartSources.geometry
  local browse = {}
  for count = 0, 6 do
    local metadata = assert(results["mart.browse-" .. count], "mart finalize needs browse variant " .. count)
    local visual = assetVisual("browse-" .. count, metadata.width, metadata.height)
    assert(metadata.path == visual.image, "mart browse result path does not match its binding")
    browse[count] = visual
  end
  local controls = {}
  local pairNames = {}
  for name in pairs(MartSources.controls.visualPairs) do
    pairNames[#pairNames + 1] = name
  end
  table.sort(pairNames)
  for _, name in ipairs(pairNames) do
    controls[name] = {
      normal = cellVisual("mart.control-" .. name .. "-normal", name .. "-normal"),
      selected = cellVisual("mart.control-" .. name .. "-selected", name .. "-selected"),
    }
  end
  local quantityGeometry = martCopy(geometry.quantity)
  quantityGeometry.messages = nil
  local manifest = {
    schema = MartCache.SCHEMA,
    upper = {
      backgrounds = {
        items = assetVisual("upper-items", upperMetrics.imageSizes[1].width, upperMetrics.imageSizes[1].height),
        legacy = assetVisual("upper-legacy", upperMetrics.imageSizes[2].width, upperMetrics.imageSizes[2].height),
      },
      description = martCopy(geometry.upper.description),
      itemAnchor = martCopy(geometry.upper.itemAnchor),
      visibleRect = martCopy(upperMetrics.opaqueBounds),
      padColor = {
        items = martCopy(upperMetrics.bottomEdgeColors[1]),
        legacy = martCopy(upperMetrics.bottomEdgeColors[2]),
      },
    },
    lower = {
      backgrounds = {
        browse = browse,
        quantity = assetVisual("quantity", lowerMetrics.imageSizes[1].width, lowerMetrics.imageSizes[1].height),
        confirm = assetVisual("confirm", lowerMetrics.imageSizes[2].width, lowerMetrics.imageSizes[2].height),
      },
      focus = {
        item = cellVisual("mart.focus-item", "focus-item"),
        cancel = cellVisual("mart.focus-cancel", "focus-cancel"),
      },
      slots = martCopy(geometry.browse.slots),
      pagePrevious = martCopy(geometry.browse.pagePrevious),
      pageNext = martCopy(geometry.browse.pageNext),
      cancel = martCopy(geometry.browse.cancel),
      balance = martCopy(geometry.browse.balance),
      cancelLabelBox = martCopy(geometry.browse.cancelLabelBox),
      pageBox = martCopy(geometry.browse.pageBox),
      messages = {
        short = martCopy(geometry.browse.messages.short),
        tall = martCopy(geometry.browse.messages.tall),
        confirm = martCopy(geometry.quantity.messages.confirm),
      },
      yesNo = martCopy(geometry.browse.yesNo),
      quantity = quantityGeometry,
    },
    controls = controls,
    animations = {
      selectionEntry = animationClip("mart.animation-selection-entry", "selection-entry"),
      increment = animationClip("mart.animation-increment", "increment"),
      decrement = animationClip("mart.animation-decrement", "decrement"),
    },
    feedback = martCopy(MartSources.controls.feedback),
    text = { palettes = textColors, labels = labels, templates = templates },
  }
  local function validateWith(schemaFn, record, roleName)
    local ok, err = pcall(schemaFn, record)
    assert(ok, "mart " .. roleName .. " violates its generated contract: " .. tostring(err))
  end
  local catalog = martCatalog(results)
  validateWith(MartAssetSchema.assertCatalog, catalog, "catalog")
  validateWith(MartAssetSchema.assertManifest, manifest, "manifest")
  local marker = MartCache.marker(romSha1, dependencyHash)
  return {
    records = {
      { role = "catalog", kind = "lua", value = martLiteral(catalog) },
      { role = "manifest", kind = "lua", value = martLiteral(manifest) },
      { role = "marker", kind = "bytes", value = marker },
      { role = "provenance", kind = "lua", value = martLiteral(provenance) },
    },
    references = MartCache.referencedPaths(manifest),
  }
end

return {
  families = martFamilies,
  buildMartFinalize = buildMartFinalize,
  martCopy = martCopy,
  martLiteral = martLiteral,
  martNarcMember = martNarcMember,
  martScreenLayer = martScreenLayer,
  martMessageCharmap = martMessageCharmap,
  martTokenize = martTokenize,
}
