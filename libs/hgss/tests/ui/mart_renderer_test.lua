-- Mart painting contracts against the source windows: the upper
-- description prints with no dialogue frame, and the quantity panel prints
-- its digits, owned readout, and total through the stock palette.

local Assert = require("tests.support.Assert")
local MartFixture = require("tests.support.MartFixture")
local MartRenderer = require("libs.hgss.src.ui.MartRenderer")
local RasterEncoder = require("tests.support.RasterEncoder")

local T = {}
local PROMPT_PATH = "assets/generated/field/ui/yes-no-prompt-atlas.g4im"
local IMAGE_BYTES = RasterEncoder.encode(8, 8, string.rep(string.char(40, 180, 80, 255), 64))

local function copy(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, child in pairs(value) do
    result[key] = copy(child)
  end
  return result
end

local function palette()
  local entries = {}
  for index = 1, 16 do
    entries[index] = { r = index * 11 % 256, g = index * 57 % 256, b = index * 91 % 256 }
  end
  return entries
end

local function text()
  local recorded = {}
  local entries = palette()
  local fake = { recorded = recorded, fontDef = { palette = entries } }
  function fake:drawTextWithPalette(content, x, y, colors)
    recorded[#recorded + 1] = { text = content, x = x, y = y, palette = colors }
  end
  function fake:drawLineWithPalette(tokens, x, y, colors)
    recorded[#recorded + 1] = { tokens = tokens, x = x, y = y, palette = colors }
  end
  function fake:textWidth(content)
    return #content * 8
  end
  function fake:windowBackgroundColor()
    return { 1, 1, 1, 1 }
  end
  return fake
end

local function graphics()
  local fake = { drawn = {} }
  function fake.newImage(_)
    local image = {}
    function image:getDimensions()
      return 8, 8
    end
    function image:getWidth()
      return 8
    end
    function image:getHeight()
      return 8
    end
    function image:setFilter() end
    return image
  end
  function fake.newQuad()
    return {}
  end
  function fake.push() end
  function fake.pop() end
  function fake.origin() end
  function fake.intersectScissor() end
  function fake.translate() end
  function fake.scale() end
  function fake.setColor(...)
    fake.colors[#fake.colors + 1] = { ... }
  end
  fake.colors = {}
  function fake.draw(_, ...)
    fake.drawn[#fake.drawn + 1] = { ... }
  end
  function fake.rectangle(_, ...)
    fake.drawn[#fake.drawn + 1] = { rectangle = true, ... }
  end
  return fake
end

local function cacheFs()
  local fake = { reads = 0 }
  function fake:read(path)
    fake.reads = fake.reads + 1
    Assert.equal(path:sub(-5), ".g4im", "mart and prompt fixtures carry canonical raster paths")
    return IMAGE_BYTES
  end
  return fake
end

local function window()
  local calls = {}
  local fake = { calls = calls }
  function fake:drawWindow(box, frameIndex, background)
    calls[#calls + 1] = { box = box, frameIndex = frameIndex, background = background }
  end
  return fake
end

local function icons()
  return {
    quadFor = function()
      return {}
    end,
    dimensions = function()
      return { width = 32, height = 32 }
    end,
    handle = function()
      return nil
    end,
    image = function()
      return "atlas"
    end,
  }
end

local function recordingIcons(record)
  return {
    quadFor = function(_, key)
      record[#record + 1] = key
      return {}
    end,
    dimensions = function()
      return { width = 32, height = 32 }
    end,
    handle = function()
      return nil
    end,
    image = function()
      return "atlas"
    end,
  }
end

local function uiManifest()
  local function row()
    return {
      normal = { asset = "prompt-atlas", rect = { x = 0, y = 0, width = 8, height = 8 } },
      selected = { asset = "prompt-atlas", rect = { x = 0, y = 8, width = 8, height = 8 } },
    }
  end
  return {
    assets = { ["prompt-atlas"] = { image = PROMPT_PATH } },
    yesNoPrompt = {
      shapes = { compact = { yes = row(), no = row() } },
    },
  }
end

local function manifest()
  local manifested = MartFixture.manifest()
  manifested.text.labels.ownedLabel = "In Bag"
  manifested.text.labels.buyLabel = "BUY"
  manifested.text.labels.cancelLabel = "CANCEL"
  manifested.text.labels.moneyLabel = "Money"
  manifested.text.labels.pointsLabel = "Points"
  return manifested
end

local function lowerPlan()
  return {
    panes = {
      {
        id = "lower",
        placement = {
          origin = { x = 0, y = 0 },
          clipRect = { x = 0, y = 0, width = 256, height = 192 },
          scale = 1,
        },
        interactive = true,
      },
    },
  }
end

local function planWithSurface(status, plan)
  plan = plan or lowerPlan()
  local ok, MartMenuSurface = pcall(require, "libs.hgss.src.ui.MartMenuSurface")
  if not ok then
    return plan
  end
  local surfaceStatus = {}
  for key, value in pairs(status) do
    surfaceStatus[key] = value
  end
  surfaceStatus.pageTokens = surfaceStatus.pageTokens or {}
  surfaceStatus.balanceTokens = surfaceStatus.balanceTokens or {}
  surfaceStatus.ownedTokens = surfaceStatus.ownedTokens or {}
  surfaceStatus.totalTokens = surfaceStatus.totalTokens or {}
  surfaceStatus.entries = surfaceStatus.entries or {}
  local slotGeometry = manifest().lower.slots
  for slotIndex, entry in ipairs(surfaceStatus.entries) do
    local geometry = slotGeometry[slotIndex]
    if geometry ~= nil and type(entry) == "table" then
      entry.iconAnchor = entry.iconAnchor or geometry.iconAnchor
      entry.focusAnchor = entry.focusAnchor or geometry.focusAnchor
      entry.labelBox = entry.labelBox or geometry.labelBox
      entry.priceAt = entry.priceAt or geometry.priceAt
    end
  end
  surfaceStatus.amountAnimations = surfaceStatus.amountAnimations or {}
  plan.content = plan.content or {}
  plan.content.menuSurface = MartMenuSurface.resolve(MartMenuSurface.prepare(manifest()), surfaceStatus)
  return plan
end

local function resolveSurface(manifested, status)
  local ok, mod = pcall(require, "libs.hgss.src.ui.MartMenuSurface")
  Assert.isTrue(ok, "the mart menu surface projection is missing: " .. tostring(mod))
  return mod.resolve(mod.prepare(manifested), status)
end

local function stockForeground(content)
  return content.fontDef.palette[2]
end

local function systemForeground(content)
  return content.fontDef.palette[16]
end

local function textsWith(content, needle)
  local found = {}
  for _, entry in ipairs(content.recorded) do
    if entry.text == needle then
      found[#found + 1] = entry
    end
  end
  return found
end

function T.upper_description_draws_without_a_dialogue_frame()
  local content = text()
  local framed = window()
  local renderer = MartRenderer.new({
    cacheFs = cacheFs(),
    manifest = manifest(),
    uiManifest = uiManifest(),
    text = content,
    window = framed,
    frameIndex = 0,
    graphics = graphics(),
  })
  local status = {
    open = true,
    state = "browse",
    presentationKind = "items",
    lowerMode = "browse",
    page = 0,
    pageCount = 1,
    selection = 0,
    entryCount = 1,
    entries = {
      { entryIndex = 1 },
      { entryIndex = 2 },
      { entryIndex = 3 },
      { entryIndex = 4 },
      { entryIndex = 5 },
      { entryIndex = 6 },
    },
    currentEntry = {
      displayItemKey = "POTION",
      descriptionText = "Restores HP.",
      bindings = { itemName = "Potion", pocketName = "Medicine" },
    },
    description = "Restores HP.",
    balance = 1000,
    currency = "money",
    quantity = 1,
    maxQuantity = 1,
    messageLines = {},
    prompt = nil,
    controlFeedback = nil,
    amountAnimations = {},
    animationFrame = 0,
    animationRemaining = 0,
  }
  local full = lowerPlan()
  full.panes[#full.panes + 1] = {
    id = "upper",
    placement = {
      origin = { x = 0, y = 0 },
      clipRect = { x = 0, y = 0, width = 256, height = 192 },
      scale = 1,
    },
    interactive = false,
  }
  renderer:draw(status, planWithSurface(status, full), { icons = icons() })
  Assert.equal(#framed.calls, 0, "the upper description prints with no dialogue frame")
  local descriptions = textsWith(content, "Restores HP.")
  Assert.isTrue(#descriptions > 0, "the upper description still prints its text")
  renderer:release()
end

-- The layout pads the opaque strip down to the 8px frame grid: the
-- renderer paints those rows with the per-family strip background blue
-- so the padded two-pane slot shows no transparent air.
function T.upper_strip_pads_down_with_the_background_blue()
  local content = text()
  local framed = window()
  local hostGraphics = graphics()
  local manifested = manifest()
  local renderer = MartRenderer.new({
    cacheFs = cacheFs(),
    manifest = manifested,
    uiManifest = uiManifest(),
    text = content,
    window = framed,
    frameIndex = 0,
    graphics = hostGraphics,
  })
  local function browseStatus(family)
    return {
      open = true,
      state = "browse",
      presentationKind = family,
      lowerMode = "browse",
      page = 0,
      pageCount = 1,
      selection = 0,
      entryCount = 1,
      entries = {
        { entryIndex = 1 },
        { entryIndex = 2 },
        { entryIndex = 3 },
        { entryIndex = 4 },
        { entryIndex = 5 },
        { entryIndex = 6 },
      },
      currentEntry = {
        displayItemKey = "POTION",
        descriptionText = "Restores HP.",
        bindings = { itemName = "Potion", pocketName = "Medicine" },
      },
      description = "Restores HP.",
      balance = 1000,
      currency = "money",
      quantity = 1,
      maxQuantity = 1,
      messageLines = {},
      prompt = nil,
      controlFeedback = nil,
      amountAnimations = {},
      animationFrame = 0,
      animationRemaining = 0,
    }
  end
  local full = lowerPlan()
  full.panes[#full.panes + 1] = {
    id = "upper",
    placement = {
      origin = { x = 0, y = 0 },
      clipRect = { x = 0, y = 0, width = 256, height = 192 },
      scale = 1,
    },
    interactive = false,
  }
  local function fills()
    local found = {}
    for _, call in ipairs(hostGraphics.drawn) do
      if call.rectangle == true then
        found[#found + 1] = call
      end
    end
    return found
  end
  local itemsStatus = browseStatus("items")
  renderer:draw(itemsStatus, planWithSurface(itemsStatus, full), { icons = icons() })
  local pad = assert(fills()[1], "the items strip pads its grid rows")
  Assert.deepEqual({ pad[1], pad[2], pad[3], pad[4] }, { 0, 192, 256, 5 }, "the pad sits below the strip")
  local padColor = assert(manifested.upper.padColor.items, "the fixture carries the items pad shade")
  local painted = false
  for _, color in ipairs(hostGraphics.colors) do
    if
      math.abs(color[1] - padColor.r / 255) < 0.01
      and math.abs(color[2] - padColor.g / 255) < 0.01
      and math.abs(color[3] - padColor.b / 255) < 0.01
    then
      painted = true
    end
  end
  Assert.isTrue(painted, "the pad uses the strip background shade of blue")
  local legacyStatus = browseStatus("legacy_decorations")
  renderer:draw(legacyStatus, planWithSurface(legacyStatus, full), { icons = icons() })
  local legacyPadColor = assert(manifested.upper.padColor.legacy, "the fixture carries the legacy pad shade")
  local legacyPainted = false
  for _, color in ipairs(hostGraphics.colors) do
    if
      math.abs(color[1] - legacyPadColor.r / 255) < 0.01
      and math.abs(color[2] - legacyPadColor.g / 255) < 0.01
      and math.abs(color[3] - legacyPadColor.b / 255) < 0.01
    then
      legacyPainted = true
    end
  end
  Assert.isTrue(legacyPainted, "the legacy strip pads with its own background shade")
  renderer:release()
end

-- The retail message windows fill white and print through the default
-- dark font colors (font 1 defaults fg 1, bg 15, shadow 2), so the
-- printer text uses the stock palette on both message boxes.
function T.message_prints_use_the_stock_palette_on_the_white_fill()
  local content = text()
  local renderer = MartRenderer.new({
    cacheFs = cacheFs(),
    manifest = manifest(),
    uiManifest = uiManifest(),
    text = content,
    window = window(),
    frameIndex = 0,
    graphics = graphics(),
  })
  local glyph = function(character)
    return { kind = "glyph", text = character }
  end
  local status = {
    open = true,
    state = "confirm",
    presentationKind = "items",
    lowerMode = "quantity",
    page = 0,
    pageCount = 1,
    selection = 0,
    entryCount = 1,
    entries = {
      { entryIndex = 1 },
      { entryIndex = 2 },
      { entryIndex = 3 },
      { entryIndex = 4 },
      { entryIndex = 5 },
      { entryIndex = 6 },
    },
    currentEntry = {
      displayItemKey = "POTION",
      descriptionText = "Restores HP.",
      bindings = { itemName = "Potion", pocketName = "Medicine" },
    },
    balance = 1000,
    currency = "money",
    quantity = 1,
    maxQuantity = 99,
    ownedTokens = { glyph("3") },
    totalTokens = { glyph("5") },
    messageRole = "moneyConfirm",
    messageLines = { { tokens = { glyph("F"), glyph("o"), glyph("r") } } },
    prompt = nil,
    controlFeedback = nil,
    amountAnimations = {},
    animationFrame = 0,
    animationRemaining = 0,
  }
  renderer:draw(status, planWithSurface(status), { icons = icons() })
  local expected = stockForeground(content)
  local found = 0
  for _, entry in ipairs(content.recorded) do
    if entry.tokens ~= nil then
      found = found + 1
      Assert.deepEqual(entry.palette.foreground, expected, "message lines use the stock palette")
    end
  end
  Assert.isTrue(found > 0, "the confirmation message prints")
  renderer:release()
end

function T.quantity_panel_uses_the_stock_palette()
  local content = text()
  local renderer = MartRenderer.new({
    cacheFs = cacheFs(),
    manifest = manifest(),
    uiManifest = uiManifest(),
    text = content,
    window = window(),
    frameIndex = 0,
    graphics = graphics(),
  })
  local glyph = function(character)
    return { kind = "glyph", text = character }
  end
  local status = {
    open = true,
    state = "quantity",
    presentationKind = "items",
    lowerMode = "quantity",
    page = 0,
    pageCount = 1,
    selection = 0,
    entryCount = 1,
    entries = {
      { entryIndex = 1 },
      { entryIndex = 2 },
      { entryIndex = 3 },
      { entryIndex = 4 },
      { entryIndex = 5 },
      { entryIndex = 6 },
    },
    currentEntry = {
      displayItemKey = "POTION",
      descriptionText = "Restores HP.",
      bindings = { itemName = "Potion", pocketName = "Medicine" },
    },
    balance = 1000,
    currency = "money",
    quantity = 5,
    maxQuantity = 99,
    ownedTokens = { glyph("3") },
    totalTokens = { glyph("5"), glyph("0"), glyph("0") },
    messageLines = {},
    prompt = nil,
    controlFeedback = nil,
    amountAnimations = {},
    animationFrame = 0,
    animationRemaining = 0,
  }
  renderer:draw(status, planWithSurface(status), { icons = icons() })
  local expected = stockForeground(content)
  local unexpected = systemForeground(content)
  local digits = textsWith(content, "0")
  Assert.isTrue(#digits > 0, "the quantity digits print")
  for _, entry in ipairs(digits) do
    Assert.deepEqual(entry.palette.foreground, expected, "quantity digits use the stock palette")
    Assert.isFalse(
      entry.palette.foreground.r == unexpected.r
        and entry.palette.foreground.g == unexpected.g
        and entry.palette.foreground.b == unexpected.b,
      "quantity digits avoid the system palette"
    )
  end
  local owned = textsWith(content, "In Bag")
  Assert.isTrue(#owned > 0, "the owned readout prints its label")
  for _, entry in ipairs(owned) do
    Assert.deepEqual(entry.palette.foreground, expected, "the owned label uses the stock palette")
  end
  local totals = 0
  for _, entry in ipairs(content.recorded) do
    if entry.tokens ~= nil then
      totals = totals + 1
      Assert.deepEqual(entry.palette.foreground, expected, "token readouts use the stock palette")
    end
  end
  Assert.isTrue(totals >= 2, "owned and total token readouts print")
  renderer:release()
end

-- The compact single-pane layout reuses the top-screen segment exactly:
-- the opaque strip art blits behind the description with the selected
-- item icon, and the text prints in the upper style at the strip-relative
-- position. The strip flips above the grid for the bottom row; two-pane
-- plans keep the natural upper strip.
local function drawsAt(drawn, x, y)
  -- Fake host draws record dot-call arguments: image, quad, x, y.
  local found = {}
  for _, call in ipairs(drawn) do
    if call[2] == x and call[3] == y then
      found[#found + 1] = call
    end
  end
  return found
end

function T.compact_browse_reuses_the_top_screen_segment()
  local content = text()
  local framed = window()
  local hostGraphics = graphics()
  local renderer = MartRenderer.new({
    cacheFs = cacheFs(),
    manifest = manifest(),
    uiManifest = uiManifest(),
    text = content,
    window = framed,
    frameIndex = 0,
    graphics = hostGraphics,
  })
  local function browseStatus(selection, boxY)
    return {
      open = true,
      state = "browse",
      presentationKind = "items",
      lowerMode = "browse",
      page = 0,
      pageCount = 1,
      selection = selection,
      entryCount = 1,
      entries = {
        { entryIndex = 1 },
        { entryIndex = 2 },
        { entryIndex = 3 },
        { entryIndex = 4 },
        { entryIndex = 5 },
        { entryIndex = 6 },
      },
      currentEntry = {
        displayItemKey = "POTION",
        descriptionText = "Restores HP.",
        bindings = { itemName = "Potion", pocketName = "Medicine" },
      },
      description = "Restores HP.",
      descriptionBox = {
        x = 0,
        y = boxY,
        width = 256,
        height = 51,
        fontId = 0,
        textX = 0,
        textY = 0,
        alignment = "left",
        paletteRole = "foreground",
      },
      balance = 1000,
      currency = "money",
      quantity = 1,
      maxQuantity = 1,
      messageLines = {},
      prompt = nil,
      controlFeedback = nil,
      amountAnimations = {},
      animationFrame = 0,
      animationRemaining = 0,
    }
  end
  local compactTop = browseStatus(0, 141)
  renderer:draw(compactTop, planWithSurface(compactTop), { icons = icons() })
  Assert.equal(#framed.calls, 0, "the compact description reuses segment art, not a generic window")
  Assert.isTrue(#drawsAt(hostGraphics.drawn, 0, 0) > 0, "the bottom strip blits the source segment at its natural rows")
  Assert.isTrue(
    #drawsAt(hostGraphics.drawn, 6, 156) > 0,
    "the bottom strip carries the selected icon at its source anchor"
  )
  local descriptions = textsWith(content, "Restores HP.")
  Assert.isTrue(#descriptions > 0, "the compact description prints its text")
  for _, entry in ipairs(descriptions) do
    Assert.equal(entry.x, 40, "the compact text keeps the source items text column")
    Assert.equal(entry.y, 144, "the bottom compact text keeps the source text row")
    Assert.deepEqual(
      entry.palette.foreground,
      systemForeground(content),
      "the compact description uses the upper system palette"
    )
  end
  local compactLifted = browseStatus(4, 32)
  renderer:draw(compactLifted, planWithSurface(compactLifted), { icons = icons() })
  Assert.equal(#framed.calls, 0, "the lifted strip still avoids generic windows")
  Assert.isTrue(
    #drawsAt(hostGraphics.drawn, 0, -109) > 0,
    "the lifted strip relocates the source segment above the grid"
  )
  Assert.isTrue(#drawsAt(hostGraphics.drawn, 6, 47) > 0, "the lifted strip keeps the icon at the relocated anchor")
  -- The text fake accumulates across draws: one bottom row plus the lift.
  local liftedRows = {}
  for _, entry in ipairs(textsWith(content, "Restores HP.")) do
    liftedRows[#liftedRows + 1] = entry.y
  end
  Assert.deepEqual(liftedRows, { 144, 35 }, "the lifted text keeps the strip-relative row")
  local full = lowerPlan()
  full.panes[#full.panes + 1] = {
    id = "upper",
    placement = {
      origin = { x = 0, y = 0 },
      clipRect = { x = 0, y = 0, width = 256, height = 192 },
      scale = 1,
    },
    interactive = false,
  }
  local compactTwoPane = browseStatus(0, 141)
  renderer:draw(compactTwoPane, planWithSurface(compactTwoPane, full), { icons = icons() })
  Assert.equal(#framed.calls, 0, "two-pane plans keep the natural upper strip")
  renderer:release()
end

local function paintEntry(key, itemKey, name)
  return {
    entryKey = key,
    entryIndex = 1,
    displayItemKey = itemKey,
    bindings = { itemName = name, pocketName = "Pocket" },
    priceTokens = { { kind = "glyph", text = "100" } },
    priceVisible = true,
  }
end

local function emptySlots()
  local entries = {}
  for slot = 1, 6 do
    entries[slot] = { entryIndex = slot }
  end
  return entries
end

function T.lower_painting_follows_the_published_surface_not_the_status_geometry()
  local content = text()
  local hostGraphics = graphics()
  local manifested = manifest()
  local renderer = MartRenderer.new({
    cacheFs = cacheFs(),
    manifest = manifested,
    uiManifest = uiManifest(),
    text = content,
    window = window(),
    frameIndex = 0,
    graphics = hostGraphics,
  })
  local drawnEntry = paintEntry("offer-a", "ITEM-A", "Alpha")
  local drawnEntries = emptySlots()
  drawnEntries[1] = drawnEntry
  local drawStatus = {
    open = true,
    state = "browse",
    presentationKind = "items",
    lowerMode = "browse",
    page = 0,
    pageCount = 1,
    selection = 0,
    entryCount = 1,
    entries = drawnEntries,
    currentEntry = drawnEntry,
    balance = 1000,
    currency = "money",
    quantity = 1,
    maxQuantity = 1,
    ownedTokens = {},
    totalTokens = {},
    balanceTokens = {},
    pageTokens = {},
    messageLines = {},
    prompt = nil,
    controlFeedback = nil,
    amountAnimations = {},
    animationFrame = 0,
    animationRemaining = 0,
  }
  local surfaceEntry = paintEntry("offer-c", "ITEM-C", "Gamma")
  local surfaceEntries = emptySlots()
  surfaceEntries[3] = surfaceEntry
  local surfaceStatus = {
    open = true,
    state = "browse",
    presentationKind = "items",
    lowerMode = "browse",
    page = 0,
    pageCount = 2,
    selection = 2,
    entryCount = 8,
    entries = surfaceEntries,
    currentEntry = surfaceEntry,
    balance = 1000,
    currency = "money",
    quantity = 1,
    maxQuantity = 99,
    ownedTokens = {},
    totalTokens = {},
    balanceTokens = {},
    pageTokens = {},
    messageLines = {},
    prompt = nil,
    controlFeedback = nil,
    amountAnimations = {},
    animationFrame = 0,
    animationRemaining = 0,
  }
  local plan = lowerPlan()
  plan.content = { menuSurface = resolveSurface(manifested, surfaceStatus) }
  local iconKeys = {}
  renderer:draw(drawStatus, plan, { icons = recordingIcons(iconKeys) })
  Assert.deepEqual(iconKeys, { "ITEM-C" }, "lower icons come from the published surface entries")
  local publishedFocus = manifested.lower.slots[3].focusAnchor
  Assert.isTrue(
    #drawsAt(hostGraphics.drawn, publishedFocus.x, publishedFocus.y) > 0,
    "focus art lands on the published selection"
  )
  local statusFocus = manifested.lower.slots[1].focusAnchor
  Assert.equal(
    #drawsAt(hostGraphics.drawn, statusFocus.x, statusFocus.y),
    0,
    "focus art does not fall back to the draw status selection"
  )
  Assert.isTrue(#textsWith(content, "Gamma") > 0, "the published entry label paints")
  Assert.equal(#textsWith(content, "Alpha"), 0, "the draw status entry label does not paint")
  renderer:release()
end

function T.quantity_steppers_and_digits_follow_the_published_surface()
  local content = text()
  local hostGraphics = graphics()
  local manifested = manifest()
  local cache = cacheFs()
  local renderer = MartRenderer.new({
    cacheFs = cache,
    manifest = manifested,
    uiManifest = uiManifest(),
    text = content,
    window = window(),
    frameIndex = 0,
    graphics = hostGraphics,
  })
  local currentEntry = paintEntry("offer-q", "ITEM-Q", "Name Q")
  local function quantityStatus(quantity, maximum)
    return {
      open = true,
      state = "quantity",
      presentationKind = "items",
      lowerMode = "quantity",
      page = 0,
      pageCount = 1,
      selection = 0,
      entryCount = 1,
      entries = emptySlots(),
      currentEntry = currentEntry,
      balance = 1000,
      currency = "money",
      quantity = quantity,
      maxQuantity = maximum,
      ownedTokens = { { kind = "glyph", text = "3" } },
      totalTokens = { { kind = "glyph", text = "5" } },
      balanceTokens = {},
      pageTokens = {},
      messageLines = {},
      prompt = nil,
      controlFeedback = nil,
      amountAnimations = {},
      animationFrame = 0,
      animationRemaining = 0,
    }
  end
  local plan = lowerPlan()
  plan.content = { menuSurface = resolveSurface(manifested, quantityStatus(5, 1)) }
  local readsBeforeDraw = cache.reads
  local iconKeys = {}
  renderer:draw(quantityStatus(9, 99), plan, { icons = recordingIcons(iconKeys) })
  Assert.deepEqual(iconKeys, { "ITEM-Q" }, "the selected item icon paints from the published surface")
  local quantity = manifested.lower.quantity
  for _, name in ipairs({ "increment10", "increment1", "decrement10", "decrement1" }) do
    Assert.equal(
      #drawsAt(hostGraphics.drawn, quantity[name].anchor.x, quantity[name].anchor.y),
      0,
      name .. " does not paint when the published surface hides it"
    )
  end
  Assert.isTrue(
    #drawsAt(hostGraphics.drawn, quantity.confirm.anchor.x, quantity.confirm.anchor.y) > 0,
    "confirm paints from the published surface"
  )
  Assert.equal(#textsWith(content, "9"), 0, "the draw status digit does not paint")
  local fives = textsWith(content, "5")
  Assert.isTrue(#fives > 0, "the published units digit paints")
  Assert.equal(fives[1].x, 168, "the published digit keeps the units box column")
  Assert.equal(cache.reads, readsBeforeDraw, "drawing the surface reads no new image bytes")
  renderer:release()
end

function T.lower_surface_paints_before_printer_and_prompt_and_reads_no_new_images()
  local content = text()
  local hostGraphics = graphics()
  local framed = window()
  local manifested = manifest()
  local cache = cacheFs()
  local renderer = MartRenderer.new({
    cacheFs = cache,
    manifest = manifested,
    uiManifest = uiManifest(),
    text = content,
    window = framed,
    frameIndex = 0,
    graphics = hostGraphics,
  })
  local events = {}
  local rawDraw = hostGraphics.draw
  hostGraphics.draw = function(image, quad, x, y)
    events[#events + 1] = { what = "image", x = x, y = y }
    return rawDraw(image, quad, x, y)
  end
  local rawLine = content.drawLineWithPalette
  content.drawLineWithPalette = function(_, tokens, x, y, palette)
    events[#events + 1] = { what = "tokens", x = x, y = y }
    return rawLine(content, tokens, x, y, palette)
  end
  local rawWindow = framed.drawWindow
  framed.drawWindow = function(_, box, frameIndex, background)
    events[#events + 1] = { what = "window" }
    return rawWindow(framed, box, frameIndex, background)
  end
  local glyph = function(character)
    return { kind = "glyph", text = character }
  end
  local status = {
    open = true,
    state = "confirm",
    presentationKind = "items",
    lowerMode = "quantity",
    page = 0,
    pageCount = 1,
    selection = 0,
    entryCount = 1,
    entries = emptySlots(),
    currentEntry = paintEntry("offer-q", "ITEM-Q", "Name Q"),
    balance = 1000,
    currency = "money",
    quantity = 5,
    maxQuantity = 99,
    ownedTokens = { glyph("3") },
    totalTokens = { glyph("5") },
    balanceTokens = {},
    pageTokens = {},
    messageRole = "moneyConfirm",
    messageLines = { { tokens = { glyph("F"), glyph("o"), glyph("r") } } },
    prompt = {
      active = true,
      selected = "yes",
      selectionHighlighted = true,
      buttons = {
        yes = { x = 208, y = 48, width = 32, height = 16 },
        no = { x = 208, y = 64, width = 32, height = 16 },
      },
    },
    controlFeedback = nil,
    amountAnimations = {},
    animationFrame = 0,
    animationRemaining = 0,
  }
  local plan = lowerPlan()
  plan.content = { menuSurface = resolveSurface(manifested, status) }
  local readsBeforeDraw = cache.reads
  renderer:draw(status, plan, { icons = recordingIcons({}) })
  Assert.equal(cache.reads, readsBeforeDraw, "drawing with overlays reads no new image bytes")
  local function eventAt(predicate)
    for index, event in ipairs(events) do
      if predicate(event) then
        return index
      end
    end
    return 0
  end
  local itemAt = eventAt(function(event)
    return event.what == "image" and event.x == 70 and event.y == 60
  end)
  local windowAt = eventAt(function(event)
    return event.what == "window"
  end)
  local tokensAt = eventAt(function(event)
    return event.what == "tokens" and event.x == 96 and event.y == 8
  end)
  local promptAt = eventAt(function(event)
    return event.what == "image" and event.x == 208 and event.y == 48
  end)
  Assert.isTrue(itemAt > 0, "the published lower item paints")
  Assert.isTrue(windowAt > itemAt, "the printer window paints after the lower surface")
  Assert.isTrue(tokensAt > windowAt, "the printer text paints inside its window")
  Assert.isTrue(promptAt > tokensAt, "the prompt paints after the printer")
  renderer:release()
end

return { tests = T }
