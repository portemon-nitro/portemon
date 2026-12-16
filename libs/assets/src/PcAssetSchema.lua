-- Strict source-independent manifest shape for the HGSS PC presentation.

local Contract = require("libs.assets.src.DerivedAssetContract")

local PcAssetSchema = { SCHEMA = Contract.pc.schema }

local function fail(message)
  error("invalid PC asset manifest: " .. message, 0)
end

local function exactKeys(value, allowed, label)
  if type(value) ~= "table" then
    fail(label .. " must be a record")
  end
  for key in pairs(value) do
    if not allowed[key] then
      fail(label .. " has unexpected key " .. tostring(key))
    end
  end
  for key in pairs(allowed) do
    if value[key] == nil then
      fail(label .. " is missing " .. key)
    end
  end
end

local function checkAssetPath(path, label)
  local prefix = "assets/generated/pc/"
  if type(path) ~= "string" or path:sub(1, #prefix) ~= prefix then
    fail(label .. " must reference a PC-owned asset")
  end
  if path:find("\\", 1, true) then
    fail(label .. " must use canonical asset path separators")
  end
  for component in (path:sub(#prefix + 1) .. "/"):gmatch("(.-)/") do
    if component == "" or component == "." or component == ".." or component:find("\0", 1, true) then
      fail(label .. " must stay within the PC asset family")
    end
  end
end

local function checkVisual(visual, label)
  exactKeys(visual, { image = true, width = true, height = true, anchorX = true, anchorY = true }, label)
  checkAssetPath(visual.image, label .. ".image")
  for _, key in ipairs({ "width", "height" }) do
    if type(visual[key]) ~= "number" or visual[key] % 1 ~= 0 or visual[key] <= 0 then
      fail(label .. "." .. key .. " must be a positive integer")
    end
  end
  for _, key in ipairs({ "anchorX", "anchorY" }) do
    if type(visual[key]) ~= "number" or visual[key] % 1 ~= 0 then
      fail(label .. "." .. key .. " must be an integer")
    end
  end
end

local function checkRenderedFrame(frame, label, requireDuration)
  if type(frame) ~= "table" then
    fail(label .. " must be a rendered frame")
  end
  local allowed = { image = true, width = true, height = true, anchorX = true, anchorY = true, duration = true }
  for key in pairs(frame) do
    if not allowed[key] then
      fail(label .. " has unexpected key " .. tostring(key))
    end
  end
  checkVisual({
    image = frame.image,
    width = frame.width,
    height = frame.height,
    anchorX = frame.anchorX,
    anchorY = frame.anchorY,
  }, label)
  if requireDuration and (type(frame.duration) ~= "number" or frame.duration % 1 ~= 0 or frame.duration <= 0) then
    fail(label .. ".duration must be positive ticks")
  end
  if frame.duration ~= nil and (type(frame.duration) ~= "number" or frame.duration % 1 ~= 0 or frame.duration <= 0) then
    fail(label .. ".duration must be positive ticks")
  end
end

local function checkVisualMap(value, label, count)
  if type(value) ~= "table" then
    fail(label .. " must be a record")
  end
  local seen = 0
  for key, child in pairs(value) do
    local childLabel = label .. "." .. tostring(key)
    if type(child) == "table" and child.image ~= nil then
      checkRenderedFrame(child, childLabel)
      seen = seen + 1
    elseif type(child) == "table" then
      seen = seen + checkVisualMap(child, childLabel)
    else
      fail(childLabel .. " must be a visual or visual map")
    end
  end
  if count ~= nil and seen ~= count then
    fail(label .. " has " .. seen .. " roles; expected " .. count)
  end
  return seen
end

local function checkColor(color, label)
  exactKeys(color, { r = true, g = true, b = true }, label)
  for _, channel in ipairs({ "r", "g", "b" }) do
    local value = color[channel]
    if type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value > 255 then
      fail(label .. "." .. channel .. " must be a byte")
    end
  end
end

local function checkWallpaperSwatchArt(art)
  exactKeys(art, { variants = true, locked = true }, "storage.wallpaperSwatchArt")
  for logicalId = 0, 23 do
    checkVisual(art.variants[logicalId], "storage.wallpaperSwatchArt.variants[" .. logicalId .. "]")
    if art.variants[logicalId].width ~= 24 or art.variants[logicalId].height ~= 24 then
      fail("storage.wallpaperSwatchArt.variants[" .. logicalId .. "] must be 24x24")
    end
  end
  checkVisual(art.locked, "storage.wallpaperSwatchArt.locked")
  if art.locked.width ~= 24 or art.locked.height ~= 24 then
    fail("storage.wallpaperSwatchArt.locked must be 24x24")
  end
end

local function checkBoxThumbnail(thumbnail)
  exactKeys(
    thumbnail,
    { variants = true, locked = true, dots = true, dotOrigin = true, dotStep = true },
    "storage.boxThumbnail"
  )
  for logicalId = 0, 23 do
    checkVisual(thumbnail.variants[logicalId], "storage.boxThumbnail.variants[" .. logicalId .. "]")
    if thumbnail.variants[logicalId].width ~= 32 or thumbnail.variants[logicalId].height ~= 32 then
      fail("storage.boxThumbnail.variants[" .. logicalId .. "] must be 32x32")
    end
  end
  checkVisual(thumbnail.locked, "storage.boxThumbnail.locked")
  if thumbnail.locked.width ~= 32 or thumbnail.locked.height ~= 32 then
    fail("storage.boxThumbnail.locked must be 32x32")
  end
  for color = 0, 9 do
    checkColor(thumbnail.dots[color], "storage.boxThumbnail.dots[" .. color .. "]")
  end
  exactKeys(thumbnail.dotOrigin, { x = true, y = true }, "storage.boxThumbnail.dotOrigin")
  if
    type(thumbnail.dotOrigin.x) ~= "number"
    or thumbnail.dotOrigin.x % 1 ~= 0
    or type(thumbnail.dotOrigin.y) ~= "number"
    or thumbnail.dotOrigin.y % 1 ~= 0
  then
    fail("storage.boxThumbnail.dotOrigin must carry integer coordinates")
  end
  if type(thumbnail.dotStep) ~= "number" or thumbnail.dotStep % 1 ~= 0 or thumbnail.dotStep <= 0 then
    fail("storage.boxThumbnail.dotStep must be a positive integer")
  end
end

local function checkWallpaperSwatches(swatches)
  exactKeys(swatches, { colors = true, locked = true }, "storage.wallpaperSwatches")
  for logicalId = 0, 23 do
    checkColor(swatches.colors[logicalId], "storage.wallpaperSwatches.colors[" .. logicalId .. "]")
  end
  checkColor(swatches.locked, "storage.wallpaperSwatches.locked")
end

local function checkLabelColors(colors)
  exactKeys(colors, { button = true, plate = true, panel = true, trayName = true }, "storage.ui.labelColors")
  for role, record in pairs(colors) do
    local label = "storage.ui.labelColors." .. role
    if type(record) ~= "table" then
      fail(label .. " must be a record")
    end
    local allowed = { ink = true, shadow = true, background = role == "panel" or nil }
    exactKeys(record, allowed, label)
    for key in pairs(allowed) do
      checkColor(record[key], label .. "." .. key)
    end
  end
end

local function checkWallpaperNameColors(colors, wallpapers)
  if type(colors) ~= "table" then
    fail("storage.wallpaperNameColors must be a record")
  end
  for wallpaperId in pairs(colors) do
    if wallpapers[wallpaperId] == nil then
      fail("storage.wallpaperNameColors names an unknown wallpaper " .. tostring(wallpaperId))
    end
  end
  for wallpaperId in pairs(wallpapers) do
    local label = "storage.wallpaperNameColors[" .. tostring(wallpaperId) .. "]"
    exactKeys(colors[wallpaperId], { ink = true, shadow = true }, label)
    checkColor(colors[wallpaperId].ink, label .. ".ink")
    checkColor(colors[wallpaperId].shadow, label .. ".shadow")
  end
end

local function checkTextBanks(value)
  if type(value) ~= "table" then
    fail("text.banks must be a record")
  end
  for _, requiredBank in ipairs({ 0, 279 }) do
    if type(value[requiredBank]) ~= "table" then
      fail("text.banks is missing source bank " .. requiredBank)
    end
  end
  for bankId, bank in pairs(value) do
    if type(bankId) ~= "number" or bankId % 1 ~= 0 or bankId < 0 or type(bank) ~= "table" then
      fail("text.banks contains an invalid source bank")
    end
    local messageCount = 0
    for messageId, tokens in pairs(bank) do
      if type(messageId) ~= "number" or messageId % 1 ~= 0 or messageId < 0 or type(tokens) ~= "table" then
        fail("text.banks." .. bankId .. " contains an invalid message")
      end
      local tokenCount = 0
      for index, token in pairs(tokens) do
        if
          type(index) ~= "number"
          or index % 1 ~= 0
          or index < 1
          or type(token) ~= "table"
          or type(token.kind) ~= "string"
        then
          fail("text.banks." .. bankId .. "." .. messageId .. " contains an invalid token")
        end
        tokenCount = tokenCount + 1
      end
      if tokenCount == 0 or tokenCount ~= #tokens then
        fail("text.banks." .. bankId .. "." .. messageId .. " must contain source tokens")
      end
      for index = 1, tokenCount do
        if tokens[index] == nil then
          fail("text.banks." .. bankId .. "." .. messageId .. " has a missing token " .. index)
        end
      end
      messageCount = messageCount + 1
    end
    if messageCount == 0 then
      fail("text.banks." .. bankId .. " must contain source messages")
    end
    for messageId = 0, messageCount - 1 do
      if bank[messageId] == nil then
        fail("text.banks." .. bankId .. " has a missing message " .. messageId)
      end
    end
  end
end

local function checkTerminal(value)
  exactKeys(value, { slots = true }, "terminal")
  exactKeys(value.slots, { [0] = true, [1] = true }, "terminal.slots")
  for _, expected in ipairs({
    { slot = 0, role = "terminal.on" },
    { slot = 1, role = "terminal.off" },
  }) do
    local playback = value.slots[expected.slot]
    exactKeys(playback, { role = true, playMode = true }, "terminal.slots." .. expected.slot)
    if playback.role ~= expected.role or playback.playMode ~= "forward" then
      fail("terminal.slots." .. expected.slot .. " must be the source one-shot forward role")
    end
  end
end

local function checkMessageTokens(value, label)
  if type(value) ~= "table" or #value == 0 then
    fail(label .. " must contain compiled message tokens")
  end
  for index, token in ipairs(value) do
    if type(token) ~= "table" or type(token.kind) ~= "string" then
      fail(label .. "[" .. index .. "] is not a compiled message token")
    end
  end
end

-- Strict write-chrome record for one stationery type: the native write
-- composite, the top-display backdrop, five cursor-ordered highlight
-- frame sets of fourteen RGB5-blended levels each, and five rect-local
-- binary touch masks.
---@param write table<string, unknown>
---@param label string
local function checkStationeryWrite(write, label)
  exactKeys(write, { background = true, backdrop = true, highlights = true, hitMasks = true }, label)
  checkVisual(write.background, label .. ".background")
  if write.background.width ~= 256 or write.background.height ~= 192 then
    fail(label .. ".background must be the native 256x192 write composite")
  end
  checkVisual(write.backdrop, label .. ".backdrop")
  if write.backdrop.width ~= 256 or write.backdrop.height ~= 192 then
    fail(label .. ".backdrop must be the native 256x192 top-display raster")
  end
  if type(write.highlights) ~= "table" or #write.highlights ~= 5 then
    fail(label .. ".highlights must carry five cursor-ordered entries")
  end
  for position, highlight in ipairs(write.highlights) do
    local highlightLabel = label .. ".highlights[" .. position .. "]"
    exactKeys(highlight, { x = true, y = true, width = true, height = true, frames = true }, highlightLabel)
    for _, key in ipairs({ "x", "y", "width", "height" }) do
      if type(highlight[key]) ~= "number" or highlight[key] % 1 ~= 0 or highlight[key] < 0 then
        fail(highlightLabel .. "." .. key .. " must be a non-negative integer")
      end
    end
    if highlight.width <= 0 or highlight.height <= 0 then
      fail(highlightLabel .. " must crop a non-empty changed-pixel rectangle")
    end
    if type(highlight.frames) ~= "table" or #highlight.frames ~= 14 then
      fail(highlightLabel .. ".frames must carry fourteen blend levels")
    end
    for level, frame in ipairs(highlight.frames) do
      checkVisual(frame, highlightLabel .. ".frames[" .. level .. "]")
      if frame.width ~= highlight.width or frame.height ~= highlight.height then
        fail(highlightLabel .. ".frames[" .. level .. "] must match the cropped rectangle")
      end
    end
  end
  if type(write.hitMasks) ~= "table" or #write.hitMasks ~= 5 then
    fail(label .. ".hitMasks must carry five cursor-ordered masks")
  end
  for position, mask in ipairs(write.hitMasks) do
    local maskLabel = label .. ".hitMasks[" .. position .. "]"
    exactKeys(mask, { x = true, y = true, width = true, height = true, rows = true }, maskLabel)
    for _, key in ipairs({ "x", "y", "width", "height" }) do
      if type(mask[key]) ~= "number" or mask[key] % 1 ~= 0 or mask[key] < 0 then
        fail(maskLabel .. "." .. key .. " must be a non-negative integer")
      end
    end
    if mask.width <= 0 or mask.height <= 0 then
      fail(maskLabel .. " must cover a non-empty control rectangle")
    end
    if type(mask.rows) ~= "table" or #mask.rows ~= mask.height then
      fail(maskLabel .. ".rows must carry exactly height binary strings")
    end
    for row, bits in ipairs(mask.rows) do
      if type(bits) ~= "string" or #bits ~= mask.width or bits:find("[^01]") ~= nil then
        fail(maskLabel .. ".rows[" .. row .. "] must be a binary string of exactly width characters")
      end
    end
  end
end

local function checkStationery(value)
  if type(value) ~= "table" then
    fail("mail.stationery must be a record")
  end
  local itemKeys = {
    "GRASS_MAIL",
    "FLAME_MAIL",
    "BUBBLE_MAIL",
    "BLOOM_MAIL",
    "TUNNEL_MAIL",
    "STEEL_MAIL",
    "HEART_MAIL",
    "SNOW_MAIL",
    "SPACE_MAIL",
    "AIR_MAIL",
    "MOSAIC_MAIL",
    "BRICK_MAIL",
  }
  local count = 0
  for stationeryType = 0, 11 do
    local stationery = value[stationeryType]
    exactKeys(stationery, { background = true, itemKey = true, write = true }, "mail.stationery." .. stationeryType)
    checkVisual(stationery.background, "mail.stationery." .. stationeryType .. ".background")
    if stationery.itemKey ~= itemKeys[stationeryType + 1] then
      fail("mail.stationery." .. stationeryType .. ".itemKey has an invalid semantic item key")
    end
    checkStationeryWrite(stationery.write, "mail.stationery." .. stationeryType .. ".write")
    count = count + 1
  end
  for stationeryType in pairs(value) do
    if type(stationeryType) ~= "number" or stationeryType % 1 ~= 0 or stationeryType < 0 or stationeryType > 11 then
      fail("mail.stationery contains an unsupported type key")
    end
  end
  if count ~= 12 then
    fail("mail.stationery must contain twelve semantic stationery records")
  end
end

local function checkAnimationMap(value, label, count)
  if type(value) ~= "table" then
    fail(label .. " must be a record")
  end
  local seen = 0
  for animationId, animation in pairs(value) do
    if type(animationId) ~= "number" or animationId % 1 ~= 0 or animationId < 0 then
      fail(label .. " has a nonnumeric source animation key")
    end
    if type(animation) ~= "table" or type(animation.frames) ~= "table" or #animation.frames == 0 then
      fail(label .. "." .. animationId .. " must contain rendered frames")
    end
    for index, frame in ipairs(animation.frames) do
      checkRenderedFrame(frame, label .. "." .. animationId .. ".frames[" .. index .. "]", true)
    end
    seen = seen + 1
  end
  if seen ~= count then
    fail(label .. " has " .. seen .. " animations; expected " .. count)
  end
end

local function checkSequences(value, label)
  if type(value) ~= "table" then
    fail(label .. " must be a record")
  end
  for name, sequence in pairs(value) do
    exactKeys(sequence, { frames = true, loop = true }, label .. "." .. tostring(name))
    if type(sequence.frames) ~= "table" or #sequence.frames == 0 or type(sequence.loop) ~= "boolean" then
      fail(label .. "." .. tostring(name) .. " must carry frames and a loop flag")
    end
    for index, frame in ipairs(sequence.frames) do
      checkRenderedFrame(frame, label .. "." .. tostring(name) .. ".frames[" .. index .. "]", true)
    end
  end
end

-- Normalized retail photo locations: one dense source-indexed record per
-- native photo row. Coordinates are chosen-cell locals (a source global
-- minus the map record's chosen-cell world origin), the difference of two
-- unsigned 16-bit field coordinates, so they range over the signed domain
-- -65535..65535 and may be negative at a cell edge; hidden props name their
-- building model by the shared kind:member:hash identity the field scene
-- carries, and the special subject is a decimal sprite id or absent.
local function checkPhotoLocations(locations)
  if type(locations) ~= "table" then
    fail("photoAlbum.photoLocations must be a record")
  end
  local count = 0
  for index in pairs(locations) do
    if type(index) ~= "number" or index % 1 ~= 0 or index < 0 then
      fail("photoAlbum.photoLocations has a non-source index")
    end
    count = count + 1
  end
  if count ~= 93 then
    fail("photoAlbum.photoLocations must carry the 93 source photo rows")
  end
  for index = 0, 92 do
    if locations[index] == nil then
      fail("photoAlbum.photoLocations is missing source photo " .. index)
    end
    local label = "photoAlbum.photoLocations[" .. index .. "]"
    local location = locations[index]
    if type(location) ~= "table" then
      fail(label .. " must be a record")
    end
    local allowed = {
      icon = true,
      mapSymbol = true,
      fieldX = true,
      fieldZ = true,
      hiddenPropModels = true,
      subjectSprite = true,
    }
    for key in pairs(location) do
      if not allowed[key] then
        fail(label .. " has unexpected key " .. tostring(key))
      end
    end
    for _, key in ipairs({ "icon", "mapSymbol", "fieldX", "fieldZ", "hiddenPropModels" }) do
      if location[key] == nil then
        fail(label .. " is missing " .. key)
      end
    end
    if type(location.icon) ~= "number" or location.icon % 1 ~= 0 or location.icon < 0 or location.icon > 127 then
      fail(label .. ".icon must be a 7-bit icon id")
    end
    if type(location.mapSymbol) ~= "string" or location.mapSymbol == "" then
      fail(label .. ".mapSymbol must be a semantic map symbol")
    end
    for _, key in ipairs({ "fieldX", "fieldZ" }) do
      local value = location[key]
      if type(value) ~= "number" or value % 1 ~= 0 or value < -65535 or value > 65535 then
        fail(label .. "." .. key .. " must be a signed chosen-cell local coordinate")
      end
    end
    local hidden = location.hiddenPropModels
    if type(hidden) ~= "table" then
      fail(label .. ".hiddenPropModels must carry both source selectors")
    end
    local hiddenEntries = 0
    for key in pairs(hidden) do
      hiddenEntries = hiddenEntries + 1
      if key ~= 1 and key ~= 2 then
        fail(label .. ".hiddenPropModels has an unexpected selector index")
      end
    end
    if hiddenEntries ~= 2 or hidden[1] == nil or hidden[2] == nil then
      fail(label .. ".hiddenPropModels must carry both source selectors")
    end
    for position = 1, 2 do
      local model = hidden[position]
      if model ~= false then
        local kind, digest
        if type(model) == "string" then
          kind, digest = model:match("^(indoor):%d+:([0-9a-f]+)$")
          if kind == nil then
            kind, digest = model:match("^(outdoor):%d+:([0-9a-f]+)$")
          end
        end
        if kind == nil or digest == nil or #digest ~= 12 then
          fail(label .. ".hiddenPropModels[" .. position .. "] must be a building model identity or false")
        end
      end
    end
    if location.subjectSprite ~= nil then
      local subject = location.subjectSprite
      if type(subject) ~= "string" or subject:match("^[1-9][0-9]*$") == nil or tonumber(subject) > 65535 then
        fail(label .. ".subjectSprite must be a canonical u16 sprite id")
      end
    end
  end
end

---@param manifest unknown
function PcAssetSchema.assertManifest(manifest)
  if type(manifest) ~= "table" then
    fail("root must be a record")
  end
  local root = manifest --[[@as table<string, unknown>]]
  exactKeys(root, {
    schema = true,
    storage = true,
    mailbox = true,
    mail = true,
    photoAlbum = true,
    text = true,
    sequences = true,
    terminal = true,
  }, "root")
  if root.schema ~= PcAssetSchema.SCHEMA then
    fail("schema does not match " .. PcAssetSchema.SCHEMA)
  end
  local storage = root.storage --[[@as table<string, unknown>]]
  exactKeys(storage, {
    backgrounds = true,
    wallpapers = true,
    wallpaperNameColors = true,
    wallpaperSwatches = true,
    wallpaperSwatchArt = true,
    boxThumbnail = true,
    ui = true,
    boxNames = true,
    expansionNameFormat = true,
    geometry = true,
  }, "storage")
  checkVisualMap(storage.backgrounds, "storage.backgrounds", 1)
  checkVisualMap(storage.wallpapers, "storage.wallpapers", 24)
  checkWallpaperNameColors(storage.wallpaperNameColors, storage.wallpapers)
  exactKeys(storage.ui, {
    boxPane = true,
    infoPane = true,
    partyTray = true,
    partyTrayMove = true,
    markingPanel = true,
    plates = true,
    panelMarkings = true,
    wallpaperBar = true,
    movesPanel = true,
    itemPanel = true,
    boxTray = true,
    depositBoxTray = true,
    itemPanelFill = true,
    labelColors = true,
    selectionOutline = true,
    wallpaperGap = true,
    arrows = true,
    cursors = true,
    tray = true,
    infoGlyphs = true,
    yesNo = true,
    windowFrames = true,
    markings = true,
  }, "storage.ui")
  checkWallpaperSwatches(storage.wallpaperSwatches)
  checkWallpaperSwatchArt(storage.wallpaperSwatchArt)
  checkBoxThumbnail(storage.boxThumbnail)
  exactKeys(storage.ui.arrows, { left = true, right = true }, "storage.ui.arrows")
  checkVisual(storage.ui.arrows.left, "storage.ui.arrows.left")
  checkVisual(storage.ui.arrows.right, "storage.ui.arrows.right")
  exactKeys(storage.ui.cursors, { browse = true, menu = true, carry = true, grab = true }, "storage.ui.cursors")
  for _, pose in ipairs({ "browse", "menu", "carry", "grab" }) do
    local label = "storage.ui.cursors." .. pose
    local sequence = storage.ui.cursors[pose]
    exactKeys(sequence, { frames = true, loop = true }, label)
    if type(sequence.frames) ~= "table" or #sequence.frames == 0 then
      fail(label .. ".frames must contain rendered frames")
    end
    if type(sequence.loop) ~= "boolean" then
      fail(label .. ".loop must be a boolean")
    end
    for index, frame in ipairs(sequence.frames) do
      checkRenderedFrame(frame, label .. ".frames[" .. index .. "]", true)
    end
  end
  exactKeys(
    storage.ui.tray,
    { prev = true, next = true, marker = true, cursor = true, wallpaperCursor = true, label = true },
    "storage.ui.tray"
  )
  for _, role in ipairs({ "prev", "next", "marker", "cursor", "wallpaperCursor", "label" }) do
    checkVisual(storage.ui.tray[role], "storage.ui.tray." .. role)
  end
  exactKeys(storage.ui.infoGlyphs, { lv = true, no = true }, "storage.ui.infoGlyphs")
  for _, role in ipairs({ "lv", "no" }) do
    local label = "storage.ui.infoGlyphs." .. role
    checkVisual(storage.ui.infoGlyphs[role], label)
    if storage.ui.infoGlyphs[role].width ~= 16 or storage.ui.infoGlyphs[role].height ~= 8 then
      fail(label .. " must be the 16x8 source bitmap")
    end
  end
  exactKeys(
    storage.ui.yesNo,
    { yesNormal = true, yesSelected = true, noNormal = true, noSelected = true },
    "storage.ui.yesNo"
  )
  for _, key in ipairs({ "yesNormal", "yesSelected", "noNormal", "noSelected" }) do
    local label = "storage.ui.yesNo." .. key
    checkVisual(storage.ui.yesNo[key], label)
    if storage.ui.yesNo[key].width ~= 48 or storage.ui.yesNo[key].height ~= 32 then
      fail(label .. " must be the compact 48x32 button surface")
    end
  end
  checkVisual(storage.ui.wallpaperBar, "storage.ui.wallpaperBar")
  checkVisual(storage.ui.boxPane, "storage.ui.boxPane")
  checkVisual(storage.ui.infoPane, "storage.ui.infoPane")
  checkVisual(storage.ui.partyTray, "storage.ui.partyTray")
  checkVisual(storage.ui.partyTrayMove, "storage.ui.partyTrayMove")
  checkVisual(storage.ui.markingPanel, "storage.ui.markingPanel")
  checkVisual(storage.ui.movesPanel, "storage.ui.movesPanel")
  checkVisual(storage.ui.itemPanel, "storage.ui.itemPanel")
  checkVisual(storage.ui.boxTray, "storage.ui.boxTray")
  checkVisual(storage.ui.depositBoxTray, "storage.ui.depositBoxTray")
  checkColor(storage.ui.itemPanelFill, "storage.ui.itemPanelFill")
  checkLabelColors(storage.ui.labelColors)
  checkColor(storage.ui.selectionOutline, "storage.ui.selectionOutline")
  checkVisual(storage.ui.wallpaperGap, "storage.ui.wallpaperGap")
  if storage.ui.movesPanel.width ~= 96 or storage.ui.movesPanel.height ~= 80 then
    fail("storage.ui.movesPanel must be the 96x80 Move info panel")
  end
  if storage.ui.itemPanel.width ~= 256 or storage.ui.itemPanel.height ~= 72 then
    fail("storage.ui.itemPanel must be the 256x72 Item info panel")
  end
  if storage.ui.boxTray.width ~= 256 or storage.ui.boxTray.height ~= 48 then
    fail("storage.ui.boxTray must be the 256x48 box tray strip")
  end
  if storage.ui.depositBoxTray.width ~= 256 or storage.ui.depositBoxTray.height ~= 56 then
    fail("storage.ui.depositBoxTray must be the 256x56 Depot selector strip")
  end
  exactKeys(
    storage.ui.windowFrames,
    { standard = true, accent = true, fill = true, accentFill = true },
    "storage.ui.windowFrames"
  )
  checkColor(storage.ui.windowFrames.fill, "storage.ui.windowFrames.fill")
  checkColor(storage.ui.windowFrames.accentFill, "storage.ui.windowFrames.accentFill")
  for _, style in ipairs({ "standard", "accent" }) do
    local banks = storage.ui.windowFrames[style]
    exactKeys(banks, { paletteBank0 = true, paletteBank1 = true }, "storage.ui.windowFrames." .. style)
    for _, bank in ipairs({ "paletteBank0", "paletteBank1" }) do
      local frame = banks[bank]
      checkVisual(frame, "storage.ui.windowFrames." .. style .. "." .. bank)
      if frame.width ~= 96 or frame.height ~= 8 then
        fail("storage.ui.windowFrames." .. style .. "." .. bank .. " must preserve twelve 8x8 source cells")
      end
    end
  end
  exactKeys(storage.ui.plates, { tab = true, summary = true }, "storage.ui.plates")
  for _, role in ipairs({ "tab", "summary" }) do
    exactKeys(storage.ui.plates[role], { left = true, middle = true, right = true }, "storage.ui.plates." .. role)
    for _, part in ipairs({ "left", "middle", "right" }) do
      local visual = storage.ui.plates[role][part]
      checkVisual(visual, "storage.ui.plates." .. role .. "." .. part)
      local columns = part == "left" and visual.width % 8 == 0 or visual.width == 8
      if not columns or visual.height ~= 24 then
        fail("storage.ui.plates." .. role .. "." .. part .. " must preserve whole 8x24 plate columns")
      end
    end
  end
  local markingBits = {}
  for bit = 0, 5 do
    markingBits[bit] = true
  end
  exactKeys(storage.ui.markings, markingBits, "storage.ui.markings")
  exactKeys(storage.ui.panelMarkings, markingBits, "storage.ui.panelMarkings")
  for bit = 0, 5 do
    local pair = storage.ui.panelMarkings[bit]
    exactKeys(pair, { clear = true, set = true }, "storage.ui.panelMarkings." .. bit)
    for _, state in ipairs({ "clear", "set" }) do
      local visual = pair[state]
      checkVisual(visual, "storage.ui.panelMarkings." .. bit .. "." .. state)
      if visual.width ~= 8 or visual.height ~= 8 then
        fail("storage.ui.panelMarkings." .. bit .. "." .. state .. " must preserve one source tile")
      end
    end
  end
  for bit = 0, 5 do
    local pair = storage.ui.markings[bit]
    exactKeys(pair, { clear = true, set = true }, "storage.ui.markings." .. bit)
    for _, state in ipairs({ "clear", "set" }) do
      local visual = pair[state]
      checkVisual(visual, "storage.ui.markings." .. bit .. "." .. state)
      if visual.width ~= 8 or visual.height ~= 8 then
        fail("storage.ui.markings." .. bit .. "." .. state .. " must preserve one source tile")
      end
    end
  end
  if type(storage.boxNames) ~= "table" or #storage.boxNames ~= 18 then
    fail("storage.boxNames must carry the eighteen source labels")
  end
  exactKeys(
    storage.expansionNameFormat,
    { prefix = true, suffix = true, firstNumber = true },
    "storage.expansionNameFormat"
  )
  if
    type(storage.expansionNameFormat.prefix) ~= "string"
    or type(storage.expansionNameFormat.suffix) ~= "string"
    or type(storage.expansionNameFormat.firstNumber) ~= "number"
    or storage.expansionNameFormat.firstNumber % 1 ~= 0
  then
    fail("storage.expansionNameFormat must describe a source-derived ordinal label")
  end
  exactKeys(storage.geometry, { wallpaperMap = true }, "storage.geometry")
  exactKeys(storage.geometry.wallpaperMap, {
    width = true,
    height = true,
    columns = true,
    rows = true,
    tileIdWrap = true,
  }, "storage.geometry.wallpaperMap")
  if
    storage.geometry.wallpaperMap.width ~= 168
    or storage.geometry.wallpaperMap.height ~= 160
    or storage.geometry.wallpaperMap.columns ~= 21
    or storage.geometry.wallpaperMap.rows ~= 20
    or storage.geometry.wallpaperMap.tileIdWrap ~= 64
  then
    fail("storage.geometry.wallpaperMap does not match the source BG3 map")
  end

  local mailbox = root.mailbox --[[@as table<string, unknown>]]
  exactKeys(mailbox, { background = true, ui = true, geometry = true, pageSize = true }, "mailbox")
  checkVisualMap(mailbox.background, "mailbox.background", 1)
  local mailboxUi = mailbox.ui --[[@as table<string, unknown>]]
  exactKeys(mailboxUi, { animations = true, backgrounds = true, listMenu = true }, "mailbox.ui")
  -- The mailbox UI carries exactly one background (the sub-screen BG7);
  -- a manifest missing it must fail here, not at render time.
  checkVisualMap(mailboxUi.backgrounds, "mailbox.ui.backgrounds", 1)
  checkVisualMap(mailboxUi.animations, "mailbox.ui.animations")
  local listMenu = mailboxUi.listMenu --[[@as table<string, unknown>]]
  exactKeys(listMenu, { tiles = true, palette = true }, "mailbox.ui.listMenu")
  checkVisual({
    image = listMenu.tiles.image,
    width = listMenu.tiles.width,
    height = listMenu.tiles.height,
    anchorX = listMenu.tiles.anchorX,
    anchorY = listMenu.tiles.anchorY,
  }, "mailbox.ui.listMenu.tiles")
  for index = 1, 16 do
    checkColor(listMenu.palette[index], "mailbox.ui.listMenu.palette[" .. index .. "]")
  end
  local mailboxAnimations = mailboxUi.animations
  if type(mailboxAnimations) ~= "table" then
    fail("mailbox.ui.animations must be a record")
  end
  for animationId in pairs(mailboxAnimations) do
    if type(animationId) ~= "number" or animationId % 1 ~= 0 or animationId < 0 then
      fail("mailbox.ui.animations has a nonnumeric source animation key")
    end
  end
  -- The drawn Mailbox sprite roles: previous arrow 0, next arrow 1,
  -- static close 2, CLOSE cursor 4, row cursor 5. Each carries at least
  -- one rendered frame; further produced entries stay permitted without
  -- pinning an exact total count.
  for _, animationId in ipairs({ 0, 1, 2, 4, 5 }) do
    local animation = mailboxAnimations[animationId]
    if type(animation) ~= "table" or type(animation.frames) ~= "table" or #animation.frames == 0 then
      fail("mailbox.ui.animations." .. animationId .. " must contain rendered frames")
    end
    for index, frame in ipairs(animation.frames) do
      checkRenderedFrame(frame, "mailbox.ui.animations." .. animationId .. ".frames[" .. index .. "]", true)
    end
  end
  exactKeys(mailbox.geometry, { visibleLetters = true }, "mailbox.geometry")
  if mailbox.pageSize ~= 10 or mailbox.geometry.visibleLetters ~= 10 then
    fail("mailbox page size must retain ten source-visible records")
  end

  local mail = root.mail --[[@as table<string, unknown>]]
  exactKeys(mail, { stationery = true, geometry = true }, "mail")
  checkStationery(mail.stationery)
  if type(mail.geometry) ~= "table" then
    fail("mail geometry record is required")
  end
  if
    mail.geometry.iconSlots ~= 3
    or type(mail.geometry.iconLocations) ~= "table"
    or #mail.geometry.iconLocations ~= 3
  then
    fail("mail geometry must retain its three source icon locations")
  end
  for index, point in ipairs(mail.geometry.iconLocations) do
    exactKeys(point, { x = true, y = true }, "mail.geometry.iconLocations[" .. index .. "]")
    if type(point.x) ~= "number" or point.x % 1 ~= 0 or type(point.y) ~= "number" or point.y % 1 ~= 0 then
      fail("mail.geometry.iconLocations[" .. index .. "] must use logical pixel coordinates")
    end
  end
  -- The MailView chrome rides the ordinary text banks: bank 233 carries
  -- exactly its four source messages and no Easy Chat catalog.
  if type(root.text) ~= "table" or type(root.text.banks) ~= "table" then
    fail("text.banks are required for the MailView chrome")
  end
  local mailViewBank = root.text.banks[233]
  if type(mailViewBank) ~= "table" then
    fail("text.banks.233 must carry the four MailView messages")
  end
  local mailViewCount = 0
  for messageId, tokens in pairs(mailViewBank) do
    if type(messageId) ~= "number" or messageId % 1 ~= 0 or messageId < 0 then
      fail("text.banks.233 has a non-source message key")
    end
    checkMessageTokens(tokens, "text.banks.233." .. messageId)
    mailViewCount = mailViewCount + 1
  end
  if mailViewCount ~= 4 then
    fail("text.banks.233 must carry the four MailView messages")
  end
  for messageId = 0, 3 do
    if mailViewBank[messageId] == nil then
      fail("text.banks.233 is missing MailView message " .. messageId)
    end
  end

  local photoAlbum = root.photoAlbum --[[@as table<string, unknown>]]
  exactKeys(photoAlbum, { ui = true, photoLocations = true, capture = true }, "photoAlbum")
  checkPhotoLocations(photoAlbum.photoLocations)
  exactKeys(photoAlbum.ui, {
    sprites = true,
    animations = true,
    backgrounds = true,
    locationIcons = true,
    blankIcon = true,
    pageArt = true,
    viewerBackground = true,
  }, "photoAlbum.ui")
  checkVisualMap(photoAlbum.ui.backgrounds, "photoAlbum.ui.backgrounds", 2)
  -- Location icons cover exactly the saved icon ids the compiled photo
  -- locations use, keyed by that saved id; the blank icon is sheet entry 0.
  local wantedIcons = {}
  for _, location in pairs(photoAlbum.photoLocations) do
    wantedIcons[location.icon] = true
  end
  if type(photoAlbum.ui.locationIcons) ~= "table" then
    fail("photoAlbum.ui.locationIcons must be a record")
  end
  for iconId, visual in pairs(photoAlbum.ui.locationIcons) do
    if not wantedIcons[iconId] then
      fail("photoAlbum.ui.locationIcons has an icon no photo location uses: " .. tostring(iconId))
    end
    checkVisual(visual, "photoAlbum.ui.locationIcons[" .. tostring(iconId) .. "]")
    if visual.width ~= 40 or visual.height ~= 40 then
      fail("photoAlbum.ui.locationIcons[" .. tostring(iconId) .. "] must be 40x40")
    end
  end
  for iconId in pairs(wantedIcons) do
    if photoAlbum.ui.locationIcons[iconId] == nil then
      fail("photoAlbum.ui.locationIcons is missing saved icon " .. tostring(iconId))
    end
  end
  checkVisual(photoAlbum.ui.blankIcon, "photoAlbum.ui.blankIcon")
  if photoAlbum.ui.blankIcon.width ~= 40 or photoAlbum.ui.blankIcon.height ~= 40 then
    fail("photoAlbum.ui.blankIcon must be 40x40")
  end
  if type(photoAlbum.ui.pageArt) ~= "table" then
    fail("photoAlbum.ui.pageArt must be a record")
  end
  for page, visual in pairs(photoAlbum.ui.pageArt) do
    if type(page) ~= "number" or page % 1 ~= 0 or page < 0 or page > 2 then
      fail("photoAlbum.ui.pageArt has an unsupported page variant: " .. tostring(page))
    end
    checkVisual(visual, "photoAlbum.ui.pageArt[" .. tostring(page) .. "]")
    if visual.width ~= 256 or visual.height ~= 192 then
      fail("photoAlbum.ui.pageArt[" .. tostring(page) .. "] must be a full 256x192 surface")
    end
  end
  for page = 0, 2 do
    if photoAlbum.ui.pageArt[page] == nil then
      fail("photoAlbum.ui.pageArt is missing variant " .. page)
    end
  end
  checkVisual(photoAlbum.ui.viewerBackground, "photoAlbum.ui.viewerBackground")
  if photoAlbum.ui.viewerBackground.width ~= 256 or photoAlbum.ui.viewerBackground.height ~= 192 then
    fail("photoAlbum.ui.viewerBackground must be a full 256x192 surface")
  end
  if type(photoAlbum.ui.sprites) ~= "table" or #photoAlbum.ui.sprites ~= 5 then
    fail("photoAlbum.ui.sprites must retain the five source sprite roles")
  end
  for index, sprite in ipairs(photoAlbum.ui.sprites) do
    exactKeys(
      sprite,
      { animationSpeed = true, initiallyAnimating = true, initiallyVisible = true },
      "photoAlbum.ui.sprites[" .. index .. "]"
    )
    if
      sprite.animationSpeed ~= 0x1000
      or type(sprite.initiallyAnimating) ~= "boolean"
      or type(sprite.initiallyVisible) ~= "boolean"
    then
      fail("photoAlbum.ui.sprites[" .. index .. "] has invalid source initial state")
    end
  end
  checkAnimationMap(photoAlbum.ui.animations, "photoAlbum.ui.animations", 10)
  exactKeys(photoAlbum.capture, { viewfinder = true, idleChoiceBackground = true }, "photoAlbum.capture")
  checkVisual(photoAlbum.capture.viewfinder, "photoAlbum.capture.viewfinder")
  if photoAlbum.capture.viewfinder.width ~= 256 or photoAlbum.capture.viewfinder.height ~= 192 then
    fail("photoAlbum.capture.viewfinder must be a full 256x192 surface")
  end
  checkVisual(photoAlbum.capture.idleChoiceBackground, "photoAlbum.capture.idleChoiceBackground")
  if photoAlbum.capture.idleChoiceBackground.width ~= 256 or photoAlbum.capture.idleChoiceBackground.height ~= 192 then
    fail("photoAlbum.capture.idleChoiceBackground must be a full 256x192 surface")
  end
  exactKeys(root.text, { banks = true }, "text")
  checkTextBanks(root.text.banks)
  checkSequences(root.sequences, "sequences")
  checkTerminal(root.terminal)
end

---@param manifest unknown
---@return boolean
function PcAssetSchema.isValidManifest(manifest)
  return pcall(PcAssetSchema.assertManifest, manifest)
end

return PcAssetSchema
