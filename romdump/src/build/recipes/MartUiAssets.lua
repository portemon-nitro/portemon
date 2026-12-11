-- Pure mart declaration and fragment assembly over the lower-screen,
-- control, animation, text-palette, and selected-message witnesses. Source
-- selection follows the retail mart resources in MartSources; assembly only
-- projects compact executor results into the manifest fragments the mart
-- compiler has always published. No source is read or decoded here.

local MartCache = require("libs.assets.src.MartCache")
local MartSources = require("romdump.src.config.MartSources")
local UiAssets = require("romdump.src.build.recipes.UiAssets")

---@class MartUiAssets
local MartUiAssets = {}

-- Hardware OBJ palette slots 6-7 select the two banks of the SUB control
-- palette loaded at VRAM slots 6-7: slot 6 (restored) is file bank 0 and
-- slot 7 (focus/selected) is file bank 1. File banks 6-7 are unpopulated
-- black, so the raw hardware slot must never rasterize directly.
local function paletteBank(slot)
  assert(slot == 6 or slot == 7, "mart control palette slot is a populated SUB bank")
  return slot - 6
end

local CONTROL_PAIRS = {
  { name = "pagePrevious", feedback = true },
  { name = "pageNext", feedback = true },
  { name = "cancel", feedback = true },
  { name = "increment", feedback = false },
  { name = "decrement", feedback = false },
  { name = "confirm", feedback = true },
  { name = "quantityCancel", feedback = true },
}

local ANIMATIONS = {
  { key = "selectionEntry", stem = "selection-entry" },
  { key = "increment", stem = "increment" },
  { key = "decrement", stem = "decrement" },
}

local BACKGROUND_FAMILIES = { quantity = "mart.quantity", confirm = "mart.confirm" }
local FOCUS_FAMILIES = { item = "mart.focus.item", cancel = "mart.focus.cancel" }
local PALETTE_FAMILY = "mart.textPalette"
local MESSAGES_FAMILY = "mart.messages"

local function controlFamily(pairName, state)
  return "mart.control." .. pairName .. "." .. state
end

local function animationFamily(key)
  return "mart.animation." .. key
end

local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

local function deepCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local copied = {}
  for key, entry in pairs(value) do
    copied[key] = deepCopy(entry)
  end
  return copied
end

---@param versionId string active version selecting catalog archives
---@return table<string, unknown>[] dense frozen descriptor list
function MartUiAssets.declare(versionId)
  assert(type(versionId) == "string" and #versionId > 0, "mart recipe declaration requires a version")
  local directory = MartCache.assetDir()
  local alias = MartSources.archive.alias
  local lower = MartSources.archive.resources.lower
  local controlMembers = MartSources.archive.resources.controls
  local controls = MartSources.controls
  local overrides = controls.paletteOverrides
  local descriptors = {}

  for _, role in ipairs({ "quantity", "confirm" }) do
    descriptors[#descriptors + 1] = UiAssets.screen(BACKGROUND_FAMILIES[role], {
      character = UiAssets.member(versionId, alias, lower.char),
      palette = UiAssets.member(versionId, alias, lower.palette),
      screen = UiAssets.member(versionId, alias, role == "quantity" and lower.quantityScreen or lower.confirmScreen),
    }, { transparentZero = true, backdrop = false }, directory .. "/" .. role .. ".g4im")
  end

  local function controlSources()
    return {
      character = UiAssets.member(versionId, alias, controlMembers.char),
      palette = UiAssets.member(versionId, alias, controlMembers.palette),
      cells = UiAssets.member(versionId, alias, controlMembers.cell),
    }
  end

  local function declareCell(family, stem, cellId, paletteOverride)
    local parameters = { cellId = cellId, mapping = 0, emptyCell = "transparent_pixel" }
    if paletteOverride ~= nil then
      parameters.paletteOverride = paletteOverride
    end
    descriptors[#descriptors + 1] =
      UiAssets.cell(family, controlSources(), parameters, directory .. "/" .. stem .. ".g4im")
  end

  declareCell(FOCUS_FAMILIES.item, "focus-item", controls.browseFocus.cell, paletteBank(overrides.focus))
  declareCell(FOCUS_FAMILIES.cancel, "focus-cancel", controls.cancelFocus.cell, paletteBank(overrides.focus))

  local pairCells = {
    pagePrevious = { normal = controls.pagePrevious.cell, selected = controls.pagePrevious.cell },
    pageNext = { normal = controls.pageNext.cell, selected = controls.pageNext.cell },
    cancel = { normal = controls.cancel.cell, selected = controls.cancel.cell },
    increment = { normal = controls.increment.cell, selected = controls.incrementSelected.cell },
    decrement = { normal = controls.decrement.cell, selected = controls.decrementSelected.cell },
    confirm = { normal = controls.confirm.cell, selected = controls.confirm.cell },
    quantityCancel = { normal = controls.quantityCancel.cell, selected = controls.quantityCancel.cell },
  }
  for _, pair in ipairs(CONTROL_PAIRS) do
    local cells = pairCells[pair.name]
    assert(cells ~= nil, "mart control pair cells are declared for " .. pair.name)
    declareCell(
      controlFamily(pair.name, "normal"),
      pair.name .. "-normal",
      cells.normal,
      pair.feedback and paletteBank(overrides.restored) or nil
    )
    declareCell(
      controlFamily(pair.name, "selected"),
      pair.name .. "-selected",
      cells.selected,
      pair.feedback and paletteBank(overrides.selected) or nil
    )
  end

  for _, animation in ipairs(ANIMATIONS) do
    local sequenceId = controls.animations[animation.key]
    assert(isInteger(sequenceId), "mart animation sequence is declared for " .. animation.key)
    sequenceId = sequenceId --[[@as integer]]
    descriptors[#descriptors + 1] = UiAssets.animation(animationFamily(animation.key), {
      character = UiAssets.member(versionId, alias, controlMembers.char),
      palette = UiAssets.member(versionId, alias, controlMembers.palette),
      cells = UiAssets.member(versionId, alias, controlMembers.cell),
      animation = UiAssets.member(versionId, alias, controlMembers.animation),
    }, { sequenceId = sequenceId, mapping = 0, emptyCell = "transparent_pixel" }, {
      kind = "id",
      directory = directory,
      prefix = animation.stem .. "-",
      suffix = ".g4im",
      minDigits = 0,
    })
  end

  descriptors[#descriptors + 1] = UiAssets.palette(
    PALETTE_FAMILY,
    { palette = UiAssets.member(versionId, alias, controlMembers.palette) },
    { entries = { { bank = 0, index = 13 }, { bank = 0, index = 12 }, { bank = 0, index = 15 } } }
  )

  local messageIds, seen = {}, {}
  for _, messageId in pairs(MartSources.messages.roles) do
    if not seen[messageId] then
      seen[messageId] = true
      messageIds[#messageIds + 1] = messageId
    end
  end
  table.sort(messageIds)
  descriptors[#descriptors + 1] = UiAssets.messages(
    MESSAGES_FAMILY,
    { bank = UiAssets.member(versionId, MartSources.messages.archive.alias, MartSources.messages.bank) },
    { messageIds = messageIds }
  )

  return descriptors
end

local function requireResult(results, family)
  assert(type(results) == "table", "mart assembly requires the compact result map")
  local result = results[family]
  assert(type(result) == "table", "mart assembly is missing the projection for " .. family)
  return result
end

local function imageRecord(result, family, expectedPath, keepOrigin)
  assert(type(result) == "table" and type(result.image) == "table", family .. " projection carries an image")
  local image = result.image
  assert(image.path == expectedPath, family .. " projection path does not match its declaration")
  assert(isInteger(image.width) and image.width > 0, family .. " projection width is invalid")
  assert(isInteger(image.height) and image.height > 0, family .. " projection height is invalid")
  assert(type(image.origin) == "table", family .. " projection origin is missing")
  assert(isInteger(image.origin.x) and isInteger(image.origin.y), family .. " projection origin is invalid")
  return {
    image = image.path,
    width = image.width,
    height = image.height,
    offsetX = keepOrigin and image.origin.x or 0,
    offsetY = keepOrigin and image.origin.y or 0,
  }
end

local PLAYBACK_BY_MODE = { forward = "once", forward_loop = "loop", reverse = "once", reverse_loop = "loop" }

local function clipRecord(result, family, stem)
  local playback = PLAYBACK_BY_MODE[result.playMode]
  assert(playback ~= nil, family .. " projection carries an unsupported source play mode")
  assert(type(result.frames) == "table" and #result.frames > 0, family .. " projection frames are missing")
  local reverse = result.playMode == "reverse" or result.playMode == "reverse_loop"
  local directory = MartCache.assetDir()
  local frames, totalTicks = {}, 0
  for position = #result.frames, 1, -1 do
    local frame = result.frames[position]
    assert(type(frame) == "table", family .. " projection frame is malformed")
    assert(isInteger(frame.frameId) and frame.frameId >= 0, family .. " projection frame id is invalid")
    local expectedPath = directory .. "/" .. stem .. "-" .. frame.frameId .. ".g4im"
    assert(frame.path == expectedPath, family .. " projection frame path does not match its declaration")
    assert(isInteger(frame.width) and frame.width > 0, family .. " projection frame width is invalid")
    assert(isInteger(frame.height) and frame.height > 0, family .. " projection frame height is invalid")
    assert(type(frame.origin) == "table", family .. " projection frame origin is missing")
    assert(isInteger(frame.origin.x) and isInteger(frame.origin.y), family .. " projection frame origin is invalid")
    assert(isInteger(frame.duration) and frame.duration > 0, family .. " projection frame duration must be positive")
    frames[#frames + 1] = {
      visual = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        offsetX = frame.origin.x,
        offsetY = frame.origin.y,
      },
      ticks = frame.duration,
    }
    totalTicks = totalTicks + frame.duration
  end
  if not reverse then
    local ordered = {}
    for position = #frames, 1, -1 do
      ordered[#ordered + 1] = frames[position]
    end
    frames = ordered
  end
  return { playback = playback, frames = frames, totalTicks = totalTicks }
end

---@param results table<string, unknown> compact projections keyed by declared family name
---@return table<string, unknown> semantic manifest fragments
function MartUiAssets.assemble(results)
  local directory = MartCache.assetDir()

  local quantity = imageRecord(
    requireResult(results, BACKGROUND_FAMILIES.quantity),
    BACKGROUND_FAMILIES.quantity,
    directory .. "/quantity.g4im",
    false
  )
  local confirm = imageRecord(
    requireResult(results, BACKGROUND_FAMILIES.confirm),
    BACKGROUND_FAMILIES.confirm,
    directory .. "/confirm.g4im",
    false
  )
  local lowerBackgrounds = { quantity, confirm }
  lowerBackgrounds.quantity = quantity
  lowerBackgrounds.confirm = confirm

  local focus = {
    item = imageRecord(
      requireResult(results, FOCUS_FAMILIES.item),
      FOCUS_FAMILIES.item,
      directory .. "/focus-item.g4im",
      true
    ),
    cancel = imageRecord(
      requireResult(results, FOCUS_FAMILIES.cancel),
      FOCUS_FAMILIES.cancel,
      directory .. "/focus-cancel.g4im",
      true
    ),
  }

  local controlRecords = {}
  for _, pair in ipairs(CONTROL_PAIRS) do
    controlRecords[pair.name] = {
      normal = imageRecord(
        requireResult(results, controlFamily(pair.name, "normal")),
        controlFamily(pair.name, "normal"),
        directory .. "/" .. pair.name .. "-normal.g4im",
        true
      ),
      selected = imageRecord(
        requireResult(results, controlFamily(pair.name, "selected")),
        controlFamily(pair.name, "selected"),
        directory .. "/" .. pair.name .. "-selected.g4im",
        true
      ),
    }
  end

  local animations = {}
  for _, animation in ipairs(ANIMATIONS) do
    animations[animation.key] =
      clipRecord(requireResult(results, animationFamily(animation.key)), animationFamily(animation.key), animation.stem)
  end

  local paletteResult = requireResult(results, PALETTE_FAMILY)
  local expectedEntries = { { bank = 0, index = 13 }, { bank = 0, index = 12 }, { bank = 0, index = 15 } }
  assert(
    type(paletteResult.entries) == "table" and #paletteResult.entries == #expectedEntries,
    PALETTE_FAMILY .. " projection entries do not match its declaration"
  )
  local colors = {}
  for position, expected in ipairs(expectedEntries) do
    local entry = paletteResult.entries[position]
    assert(type(entry) == "table", PALETTE_FAMILY .. " projection entry is malformed")
    assert(
      entry.bank == expected.bank and entry.index == expected.index,
      PALETTE_FAMILY .. " projection entry order changed"
    )
    assert(
      isInteger(entry.r)
        and entry.r >= 0
        and entry.r <= 255
        and isInteger(entry.g)
        and entry.g >= 0
        and entry.g <= 255
        and isInteger(entry.b)
        and entry.b >= 0
        and entry.b <= 255,
      PALETTE_FAMILY .. " projection entry bytes are invalid"
    )
    colors[position] = { entry.r, entry.g, entry.b, 255 }
  end
  local textPalettes = { foreground = colors[1], shadow = colors[2], background = colors[3] }

  local messagesResult = requireResult(results, MESSAGES_FAMILY)
  assert(
    type(messagesResult.entries) == "table" and #messagesResult.entries > 0,
    MESSAGES_FAMILY .. " projection entries are missing"
  )
  local tokensByMessageId = {}
  for _, entry in ipairs(messagesResult.entries) do
    assert(type(entry) == "table" and isInteger(entry.messageId), MESSAGES_FAMILY .. " projection entry is malformed")
    assert(type(entry.tokens) == "table", MESSAGES_FAMILY .. " projection tokens are missing")
    tokensByMessageId[entry.messageId] = entry.tokens
  end
  local messageTokensByRole = {}
  for role, messageId in pairs(MartSources.messages.roles) do
    local tokens = tokensByMessageId[messageId]
    assert(
      tokens ~= nil,
      MESSAGES_FAMILY .. " projection is missing message " .. tostring(messageId) .. " for role " .. role
    )
    messageTokensByRole[role] = deepCopy(tokens)
  end

  return {
    lowerBackgrounds = lowerBackgrounds,
    focus = focus,
    controls = controlRecords,
    animations = animations,
    textPalettes = textPalettes,
    messageTokensByRole = messageTokensByRole,
  }
end

return MartUiAssets
