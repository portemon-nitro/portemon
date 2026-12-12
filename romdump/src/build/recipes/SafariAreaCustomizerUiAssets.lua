-- Pure Safari area customizer declaration and fragment assembly over
-- the overlay-108 BG screens, area pictures, cursor sprites, and the
-- bank-429 messages. Source selection follows SafariAreaCustomizer-
-- Sources (the retail LoadBgGraphics and sprite-resource loads);
-- assembly only projects compact executor results into the semantic
-- manifest fragments. No source is read or decoded here.

local SafariAreaCustomizerCache = require("libs.assets.src.SafariAreaCustomizerCache")
local SafariAreaCustomizerSources = require("romdump.src.config.SafariAreaCustomizerSources")
local UiAssets = require("romdump.src.build.recipes.UiAssets")

---@class SafariAreaCustomizerUiAssets
local SafariAreaCustomizerUiAssets = {}

local SCREEN_FAMILIES = {
  main = "safari.main",
  locked = "safari.subLocked",
  unlocked = "safari.subUnlocked",
  page = "safari.page",
}
local SCREEN_STEMS = { main = "main", locked = "sub-locked", unlocked = "sub-unlocked", page = "page" }

local function areaFamily(areaType)
  return "safari.area." .. areaType
end

local function cursorFamily(sequenceId)
  return "safari.cursor." .. sequenceId
end

local MESSAGES_FAMILY = "safari.messages"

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
function SafariAreaCustomizerUiAssets.declare(versionId)
  assert(type(versionId) == "string" and #versionId > 0, "customizer recipe declaration requires a version")
  local directory = SafariAreaCustomizerCache.assetDir()
  local alias = SafariAreaCustomizerSources.archive.alias
  local members = SafariAreaCustomizerSources.archive.members
  local descriptors = {}

  local function screenFamily(role, charMember, paletteMember, screenMember)
    descriptors[#descriptors + 1] = UiAssets.screen(SCREEN_FAMILIES[role], {
      character = UiAssets.member(versionId, alias, charMember),
      palette = UiAssets.member(versionId, alias, paletteMember),
      screen = UiAssets.member(versionId, alias, screenMember),
    }, { transparentZero = true, backdrop = false }, directory .. "/" .. SCREEN_STEMS[role] .. ".g4im")
  end

  screenFamily("main", members.mainChar, members.mainPalette, members.mainScreen)
  screenFamily("locked", members.subChar, members.subPalette, members.subLockedScreen)
  screenFamily("unlocked", members.subChar, members.subPalette, members.subUnlockedScreen)
  screenFamily("page", members.mainChar, members.mainPalette, members.pageScreen)

  for areaType = 0, 11 do
    descriptors[#descriptors + 1] = UiAssets.cell(areaFamily(areaType), {
      character = UiAssets.member(versionId, alias, members.firstAreaChar + areaType),
      palette = UiAssets.member(versionId, alias, members.areaPalette),
      cells = UiAssets.member(versionId, alias, members.areaCells),
    }, { cellId = 0, mapping = 0, emptyCell = "transparent_pixel" }, directory .. "/area-" .. areaType .. ".g4im")
  end

  for _, sequenceId in ipairs(SafariAreaCustomizerSources.cursorSequences) do
    descriptors[#descriptors + 1] = UiAssets.animation(cursorFamily(sequenceId), {
      character = UiAssets.member(versionId, alias, members.cursorChar),
      palette = UiAssets.member(versionId, alias, members.cursorPalette),
      cells = UiAssets.member(versionId, alias, members.cursorCells),
      animation = UiAssets.member(versionId, alias, members.cursorAnimation),
    }, { sequenceId = sequenceId, mapping = 0, emptyCell = "transparent_pixel" }, {
      kind = "id",
      directory = directory,
      prefix = "cursor-" .. sequenceId .. "-",
      suffix = ".g4im",
      minDigits = 0,
    })
  end

  descriptors[#descriptors + 1] = UiAssets.messages(MESSAGES_FAMILY, {
    bank = UiAssets.member(
      versionId,
      SafariAreaCustomizerSources.messages.archive.alias,
      SafariAreaCustomizerSources.messages.bank
    ),
  }, { messageIds = SafariAreaCustomizerSources.messages.messageIds })

  return descriptors
end

local function requireResult(results, family)
  assert(type(results) == "table", "customizer assembly requires the compact result map")
  local result = results[family]
  assert(type(result) == "table", "customizer assembly is missing the projection for " .. family)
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
  assert(
    isInteger(result.loopStartFrameIdx) and result.loopStartFrameIdx >= 0 and result.loopStartFrameIdx < #result.frames,
    family .. " projection loop origin is outside the sequence"
  )
  local reverse = result.playMode == "reverse" or result.playMode == "reverse_loop"
  local directory = SafariAreaCustomizerCache.assetDir()
  local frames, totalTicks = {}, 0
  local first, last, step = 1, #result.frames, 1
  if reverse then
    first, last, step = #result.frames, 1, -1
  end
  for position = first, last, step do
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
      image = frame.path,
      width = frame.width,
      height = frame.height,
      offsetX = frame.origin.x,
      offsetY = frame.origin.y,
      ticks = frame.duration,
    }
    totalTicks = totalTicks + frame.duration
  end
  if #frames == 1 then
    playback = "static"
  end
  return { playback = playback, loopFrom = result.loopStartFrameIdx + 1, totalTicks = totalTicks, frames = frames }
end

---@param results table<string, unknown> compact projections keyed by declared family name
---@return table<string, unknown> semantic manifest fragments
function SafariAreaCustomizerUiAssets.assemble(results)
  local directory = SafariAreaCustomizerCache.assetDir()

  local screens = {}
  for _, role in ipairs({ "main", "locked", "unlocked", "page" }) do
    local family = SCREEN_FAMILIES[role]
    screens[role] =
      imageRecord(requireResult(results, family), family, directory .. "/" .. SCREEN_STEMS[role] .. ".g4im", false)
  end

  local areas = {}
  for areaType = 0, 11 do
    local family = areaFamily(areaType)
    local record =
      imageRecord(requireResult(results, family), family, directory .. "/area-" .. areaType .. ".g4im", true)
    record.areaType = areaType
    areas[areaType + 1] = record
  end

  local cursors = {}
  for _, sequenceId in ipairs(SafariAreaCustomizerSources.cursorSequences) do
    local family = cursorFamily(sequenceId)
    cursors[sequenceId + 1] = clipRecord(requireResult(results, family), family, "cursor-" .. sequenceId)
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
  for _, messageId in ipairs(SafariAreaCustomizerSources.messages.messageIds) do
    assert(messages[messageId] ~= nil, MESSAGES_FAMILY .. " projection is missing message " .. messageId)
  end

  return { screens = screens, areas = areas, cursors = cursors, messages = messages }
end

return SafariAreaCustomizerUiAssets
