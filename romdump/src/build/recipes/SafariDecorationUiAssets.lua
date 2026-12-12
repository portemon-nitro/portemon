-- Pure Safari decoration declaration and fragment assembly over the
-- overlay-108 BG screens and bank-430 messages. Source selection
-- follows SafariDecorationSources (the retail LoadBgGraphics loads);
-- assembly only projects compact executor results into the semantic
-- manifest fragments. No source is read or decoded here.

local SafariDecorationCache = require("libs.assets.src.SafariDecorationCache")
local SafariDecorationSources = require("romdump.src.config.SafariDecorationSources")
local UiAssets = require("romdump.src.build.recipes.UiAssets")

---@class SafariDecorationUiAssets
local SafariDecorationUiAssets = {}

local SCREEN_FAMILIES = {
  model = "safariDecoration.model",
  backdrop = "safariDecoration.backdrop",
  list = "safariDecoration.list",
  confirm = "safariDecoration.confirm",
  listFrame = "safariDecoration.listFrame",
}
local SCREEN_STEMS = {
  model = "model",
  backdrop = "backdrop",
  list = "list",
  confirm = "confirm",
  listFrame = "list-frame",
}

local MESSAGES_FAMILY = "safariDecoration.messages"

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
function SafariDecorationUiAssets.declare(versionId)
  assert(type(versionId) == "string" and #versionId > 0, "decoration recipe declaration requires a version")
  local directory = SafariDecorationCache.assetDir()
  local alias = SafariDecorationSources.archive.alias
  local members = SafariDecorationSources.archive.members
  local descriptors = {}

  local function screenFamily(role, charMember, paletteMember, screenMember)
    descriptors[#descriptors + 1] = UiAssets.screen(SCREEN_FAMILIES[role], {
      character = UiAssets.member(versionId, alias, charMember),
      palette = UiAssets.member(versionId, alias, paletteMember),
      screen = UiAssets.member(versionId, alias, screenMember),
    }, { transparentZero = true, backdrop = false }, directory .. "/" .. SCREEN_STEMS[role] .. ".g4im")
  end

  screenFamily("model", members.mainChar, members.mainPalette, members.modelScreen)
  screenFamily("backdrop", members.mainChar, members.mainPalette, members.backdropScreen)
  screenFamily("list", members.subChar, members.subPalette, members.listScreen)
  screenFamily("confirm", members.subChar, members.subPalette, members.confirmScreen)
  screenFamily("listFrame", members.subChar, members.subPalette, members.listFrameScreen)

  descriptors[#descriptors + 1] = UiAssets.messages(MESSAGES_FAMILY, {
    bank = UiAssets.member(
      versionId,
      SafariDecorationSources.messages.archive.alias,
      SafariDecorationSources.messages.bank
    ),
  }, { messageIds = SafariDecorationSources.messages.messageIds })

  return descriptors
end

local function requireResult(results, family)
  assert(type(results) == "table", "decoration assembly requires the compact result map")
  local result = results[family]
  assert(type(result) == "table", "decoration assembly is missing the projection for " .. family)
  return result
end

local function imageRecord(result, family, expectedPath)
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
    offsetX = 0,
    offsetY = 0,
  }
end

---@param results table<string, unknown> compact projections keyed by declared family name
---@return table<string, unknown> semantic manifest fragments
function SafariDecorationUiAssets.assemble(results)
  local directory = SafariDecorationCache.assetDir()

  local screens = {}
  for _, role in ipairs({ "model", "backdrop", "list", "confirm", "listFrame" }) do
    local family = SCREEN_FAMILIES[role]
    screens[role] =
      imageRecord(requireResult(results, family), family, directory .. "/" .. SCREEN_STEMS[role] .. ".g4im")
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
  for _, messageId in ipairs(SafariDecorationSources.messages.messageIds) do
    assert(messages[messageId] ~= nil, MESSAGES_FAMILY .. " projection is missing message " .. messageId)
  end

  return { screens = screens, messages = messages }
end

return SafariDecorationUiAssets
