-- Pure Ruins of Alph inscription declaration and fragment assembly over
-- the legend BG screen, its palette, and the bank-198 messages. Source
-- selection follows AlphInscriptionSources (the retail
-- Task_OpenAlphHiddenRoom loads); assembly only projects compact
-- executor results into the semantic manifest fragments. No source is
-- read or decoded here.

local AlphInscriptionCache = require("libs.assets.src.AlphInscriptionCache")
local AlphInscriptionSources = require("romdump.src.config.AlphInscriptionSources")
local UiAssets = require("romdump.src.build.recipes.UiAssets")

---@class AlphInscriptionUiAssets
local AlphInscriptionUiAssets = {}

local SCREEN_FAMILY = "alph.screen"
local PALETTE_FAMILY = "alph.palette"
local MESSAGES_FAMILY = "alph.messages"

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
function AlphInscriptionUiAssets.declare(versionId)
  assert(type(versionId) == "string" and #versionId > 0, "inscription recipe declaration requires a version")
  local directory = AlphInscriptionCache.assetDir()
  local alias = AlphInscriptionSources.archive.alias
  local members = AlphInscriptionSources.archive.members
  local descriptors = {}

  descriptors[#descriptors + 1] = UiAssets.screen(SCREEN_FAMILY, {
    character = UiAssets.member(versionId, alias, members.character),
    palette = UiAssets.member(versionId, alias, members.palette),
    screen = UiAssets.member(versionId, alias, members.screen),
  }, { transparentZero = true, backdrop = false }, directory .. "/screen.g4im")

  local paletteEntries = {}
  for index = 0, 15 do
    paletteEntries[#paletteEntries + 1] = { bank = 0, index = index }
  end
  descriptors[#descriptors + 1] = UiAssets.palette(PALETTE_FAMILY, {
    palette = UiAssets.member(versionId, alias, members.palette),
  }, { entries = paletteEntries })

  descriptors[#descriptors + 1] = UiAssets.messages(MESSAGES_FAMILY, {
    bank = UiAssets.member(
      versionId,
      AlphInscriptionSources.messages.archive.alias,
      AlphInscriptionSources.messages.bank
    ),
  }, { messageIds = AlphInscriptionSources.messages.messageIds })

  return descriptors
end

local function requireResult(results, family)
  assert(type(results) == "table", "inscription assembly requires the compact result map")
  local result = results[family]
  assert(type(result) == "table", "inscription assembly is missing the projection for " .. family)
  return result
end

---@param results table<string, unknown> compact projections keyed by declared family name
---@return table<string, unknown> semantic manifest fragments
function AlphInscriptionUiAssets.assemble(results)
  local directory = AlphInscriptionCache.assetDir()

  local screenResult = requireResult(results, SCREEN_FAMILY)
  assert(type(screenResult.image) == "table", SCREEN_FAMILY .. " projection carries an image")
  local image = screenResult.image
  local expectedPath = directory .. "/screen.g4im"
  assert(image.path == expectedPath, SCREEN_FAMILY .. " projection path does not match its declaration")
  assert(isInteger(image.width) and image.width > 0, SCREEN_FAMILY .. " projection width is invalid")
  assert(isInteger(image.height) and image.height > 0, SCREEN_FAMILY .. " projection height is invalid")
  assert(type(image.origin) == "table", SCREEN_FAMILY .. " projection origin is missing")
  assert(isInteger(image.origin.x) and isInteger(image.origin.y), SCREEN_FAMILY .. " projection origin is invalid")
  local screen = {
    image = image.path,
    width = image.width,
    height = image.height,
    offsetX = 0,
    offsetY = 0,
  }

  local paletteResult = requireResult(results, PALETTE_FAMILY)
  assert(
    type(paletteResult.entries) == "table" and #paletteResult.entries == 16,
    "inscription palette projection carries its bank"
  )
  local palette = {}
  for position, entry in ipairs(paletteResult.entries) do
    assert(
      type(entry) == "table" and entry.bank == 0 and entry.index == position - 1,
      "inscription palette entries keep bank order"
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
      "inscription palette entry carries its color"
    )
    palette[position] = { r = entry.r, g = entry.g, b = entry.b }
  end

  local messagesResult = requireResult(results, MESSAGES_FAMILY)
  assert(
    type(messagesResult.entries) == "table" and #messagesResult.entries > 0,
    MESSAGES_FAMILY .. " projection entries are missing"
  )
  local messages = {}
  for _, entry in ipairs(messagesResult.entries) do
    assert(type(entry) == "table" and isInteger(entry.messageId), MESSAGES_FAMILY .. " projection entry is malformed")
    assert(type(entry.tokens) == "table", MESSAGES_FAMILY .. " projection tokens are missing")
    messages[entry.messageId] = deepCopy(entry.tokens)
  end
  for _, messageId in ipairs(AlphInscriptionSources.messages.messageIds) do
    assert(messages[messageId] ~= nil, MESSAGES_FAMILY .. " projection is missing message " .. messageId)
  end

  local windowSource = AlphInscriptionSources.window
  local window = {
    x = windowSource.x,
    y = windowSource.y,
    width = windowSource.width,
    height = windowSource.height,
    fillIndex = windowSource.fillIndex,
    foregroundIndex = windowSource.foregroundIndex,
    shadowIndex = windowSource.shadowIndex,
    backgroundIndex = windowSource.backgroundIndex,
  }

  return { screen = screen, palette = palette, messages = messages, window = window }
end

return AlphInscriptionUiAssets
