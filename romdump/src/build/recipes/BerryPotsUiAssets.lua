-- Pure Berry Pots declaration and fragment assembly over the planter
-- application's resource closure: both native panes, the ten common
-- sprite clips, the three shared plant clips per berry (each berry's
-- own palette/character members over the shared cells/animation), the
-- shared list-menu tile strip, the bank-248 messages, and the window
-- ink palettes. Source selection follows BerryPotsSources; assembly
-- only projects compact executor results into semantic fragments. No
-- source is read or decoded here.

local BerryPotsCache = require("libs.assets.src.BerryPotsCache")
local BerryPotsSources = require("romdump.src.config.BerryPotsSources")
local UiAssets = require("romdump.src.build.recipes.UiAssets")

---@class BerryPotsUiAssets
local BerryPotsUiAssets = {}

local SCREEN_ROLES = {
  top = { stem = "background-top", palette = "topPalette", character = "topCharacter", screen = "topScreen" },
  bottom = {
    stem = "background-bottom",
    palette = "bottomPalette",
    character = "bottomCharacter",
    screen = "bottomScreen",
  },
}

local function commonFamily(role)
  return "berrypots.common." .. role
end

local function plantFamily(ordinal, stage)
  return "berrypots.plant." .. ordinal .. "." .. stage
end

local LIST_STRIP_FAMILY = "berrypots.listStrip"
local FONT_PALETTE_FAMILY = "berrypots.fontPalette"
local LOWER_PALETTE_FAMILY = "berrypots.lowerPalette"
local SBOX_PALETTE_FAMILY = "berrypots.sboxPalette"
local MESSAGES_FAMILY = "berrypots.messages"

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
function BerryPotsUiAssets.declare(versionId)
  assert(type(versionId) == "string" and #versionId > 0, "berry pots recipe declaration requires a version")
  local directory = BerryPotsCache.assetDir()
  local alias = BerryPotsSources.archive.alias
  local members = BerryPotsSources.archive.members
  local descriptors = {}

  for _, role in ipairs({ "top", "bottom" }) do
    local selection = SCREEN_ROLES[role]
    descriptors[#descriptors + 1] = UiAssets.screen("berrypots.background." .. role, {
      character = UiAssets.member(versionId, alias, members[selection.character]),
      palette = UiAssets.member(versionId, alias, members[selection.palette]),
      screen = UiAssets.member(versionId, alias, members[selection.screen]),
    }, { transparentZero = true, backdrop = false }, directory .. "/" .. selection.stem .. ".g4im")
  end

  local function spriteClip(family, sources, sequenceId, stem)
    descriptors[#descriptors + 1] = UiAssets.animation(family, sources, {
      sequenceId = sequenceId,
      mapping = 0,
      emptyCell = "transparent_pixel",
    }, {
      kind = "id",
      directory = directory,
      prefix = stem .. "-",
      suffix = ".g4im",
      minDigits = 0,
    })
  end

  for _, clip in ipairs(BerryPotsSources.commonSequences) do
    spriteClip(commonFamily(clip.role), {
      character = UiAssets.member(versionId, alias, members.commonCharacter),
      palette = UiAssets.member(versionId, alias, members.commonPalette),
      cells = UiAssets.member(versionId, alias, members.commonCells),
      animation = UiAssets.member(versionId, alias, members.commonAnimation),
    }, clip.sequenceId, "common-" .. clip.role)
  end

  for ordinal = 0, BerryPotsSources.berryCount - 1 do
    for _, clip in ipairs(BerryPotsSources.plantSequences) do
      spriteClip(plantFamily(ordinal, clip.role), {
        character = UiAssets.member(versionId, alias, members.firstPlantCharacter + ordinal),
        palette = UiAssets.member(versionId, alias, members.firstPlantPalette + ordinal),
        cells = UiAssets.member(versionId, alias, members.plantCells),
        animation = UiAssets.member(versionId, alias, members.plantAnimation),
      }, clip.sequenceId, "plant-" .. ordinal .. "-" .. clip.role)
    end
  end

  local listMenu = BerryPotsSources.listMenu
  descriptors[#descriptors + 1] = UiAssets.tiles(LIST_STRIP_FAMILY, {
    character = UiAssets.member(versionId, listMenu.archive.alias, listMenu.charMember),
    palette = UiAssets.member(versionId, listMenu.archive.alias, listMenu.paletteMember),
  }, directory .. "/list-strip.g4im")

  local function paletteDescriptor(family, archiveAlias, memberId, bank, count)
    local entries = {}
    for index = 0, count - 1 do
      entries[#entries + 1] = { bank = bank, index = index }
    end
    descriptors[#descriptors + 1] = UiAssets.palette(family, {
      palette = UiAssets.member(versionId, archiveAlias, memberId),
    }, { entries = entries })
  end
  paletteDescriptor(
    FONT_PALETTE_FAMILY,
    BerryPotsSources.fontPalette.archive.alias,
    BerryPotsSources.fontPalette.memberId,
    0,
    BerryPotsSources.fontPalette.count
  )
  local closeInk = BerryPotsSources.textInk.close
  paletteDescriptor(LOWER_PALETTE_FAMILY, alias, closeInk.memberId, closeInk.bank, 16)
  paletteDescriptor(SBOX_PALETTE_FAMILY, listMenu.archive.alias, listMenu.paletteMember, 0, 16)

  local messageIds = {}
  for index = 1, #BerryPotsSources.messages.roles do
    messageIds[index] = index - 1
  end
  descriptors[#descriptors + 1] = UiAssets.messages(MESSAGES_FAMILY, {
    bank = UiAssets.member(versionId, BerryPotsSources.messages.archive.alias, BerryPotsSources.messages.bank),
  }, { messageIds = messageIds })

  return descriptors
end

---@param results table<string, unknown>
---@param family string
---@return table<string, unknown>
local function requireResult(results, family)
  assert(type(results) == "table", "berry pots assembly requires the compact result map")
  local result = results[family]
  assert(type(result) == "table", "berry pots assembly is missing the projection for " .. family)
  return result
end

---@param result table<string, unknown>
---@param family string
---@param expectedPath string
---@return table<string, unknown> image record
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

local PLAYBACK_BY_MODE = { forward = "once", forward_loop = "loop", reverse = "once", reverse_loop = "loop" }

---@param result table<string, unknown>
---@param family string
---@param stem string
---@return table<string, unknown> clip record
local function clipRecord(result, family, stem)
  local playback = PLAYBACK_BY_MODE[result.playMode]
  assert(playback ~= nil, family .. " projection carries an unsupported source play mode")
  assert(type(result.frames) == "table" and #result.frames > 0, family .. " projection frames are missing")
  assert(
    isInteger(result.loopStartFrameIdx) and result.loopStartFrameIdx >= 0 and result.loopStartFrameIdx < #result.frames,
    family .. " projection loop origin is outside the sequence"
  )
  local reverse = result.playMode == "reverse" or result.playMode == "reverse_loop"
  local directory = BerryPotsCache.assetDir()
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
  local loopFrom = reverse and (#frames - result.loopStartFrameIdx) or (result.loopStartFrameIdx + 1)
  return { playback = playback, loopFrom = loopFrom, totalTicks = totalTicks, frames = frames }
end

-- Palette projection colors keyed by entry index, in bank order.
---@param result table<string, unknown>
---@param family string
---@param expectedBank integer
---@param count integer
---@return table<integer, table<string, unknown>>
local function paletteColors(result, family, expectedBank, count)
  assert(
    type(result.entries) == "table" and #result.entries == count,
    family .. " palette projection carries its entries"
  )
  local colors = {}
  for position, entry in ipairs(result.entries) do
    assert(
      type(entry) == "table" and entry.bank == expectedBank and entry.index == position - 1,
      family .. " palette entries keep bank order"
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
      family .. " palette entry carries its color"
    )
    colors[position - 1] = { r = entry.r, g = entry.g, b = entry.b }
  end
  return colors
end

---@param results table<string, unknown> compact projections keyed by declared family name
---@return table<string, unknown> semantic manifest fragments
function BerryPotsUiAssets.assemble(results)
  local directory = BerryPotsCache.assetDir()

  local backgrounds = {}
  for _, role in ipairs({ "top", "bottom" }) do
    local family = "berrypots.background." .. role
    backgrounds[role] =
      imageRecord(requireResult(results, family), family, directory .. "/" .. SCREEN_ROLES[role].stem .. ".g4im")
  end

  local common = {}
  for _, clip in ipairs(BerryPotsSources.commonSequences) do
    local family = commonFamily(clip.role)
    common[clip.role] = clipRecord(requireResult(results, family), family, "common-" .. clip.role)
  end

  local plants = {}
  for ordinal = 0, BerryPotsSources.berryCount - 1 do
    local entry = {}
    for _, clip in ipairs(BerryPotsSources.plantSequences) do
      local family = plantFamily(ordinal, clip.role)
      entry[clip.role] = clipRecord(requireResult(results, family), family, "plant-" .. ordinal .. "-" .. clip.role)
    end
    plants[ordinal] = entry
  end

  local listStripFamily = LIST_STRIP_FAMILY
  local listStrip =
    imageRecord(requireResult(results, listStripFamily), listStripFamily, directory .. "/list-strip.g4im")

  local messagesResult = requireResult(results, MESSAGES_FAMILY)
  assert(
    type(messagesResult.entries) == "table" and #messagesResult.entries > 0,
    MESSAGES_FAMILY .. " projection entries are missing"
  )
  local byMessageId = {}
  for _, entry in ipairs(messagesResult.entries) do
    assert(type(entry) == "table" and isInteger(entry.messageId), MESSAGES_FAMILY .. " projection entry is malformed")
    assert(type(entry.tokens) == "table", MESSAGES_FAMILY .. " projection tokens are missing")
    byMessageId[entry.messageId] = deepCopy(entry.tokens)
  end
  local messages = {}
  for position, role in ipairs(BerryPotsSources.messages.roles) do
    local messageId = position - 1
    assert(byMessageId[messageId] ~= nil, MESSAGES_FAMILY .. " projection is missing message " .. messageId)
    messages[role] = byMessageId[messageId]
  end

  local fontColors = paletteColors(
    requireResult(results, FONT_PALETTE_FAMILY),
    FONT_PALETTE_FAMILY,
    0,
    BerryPotsSources.fontPalette.count
  )
  local closeInk = BerryPotsSources.textInk.close
  local lowerColors =
    paletteColors(requireResult(results, LOWER_PALETTE_FAMILY), LOWER_PALETTE_FAMILY, closeInk.bank, 16)
  local sboxColors = paletteColors(requireResult(results, SBOX_PALETTE_FAMILY), SBOX_PALETTE_FAMILY, 0, 16)
  local function triple(colors, selection, role)
    return {
      foreground = assert(colors[selection.foreground], role .. " ink carries its foreground entry"),
      shadow = assert(colors[selection.shadow], role .. " ink carries its shadow entry"),
      background = assert(colors[selection.background], role .. " ink carries its background entry"),
    }
  end
  local textColors = {
    status = triple(fontColors, BerryPotsSources.textInk.status, "status"),
    close = triple(lowerColors, closeInk, "close"),
    listNormal = triple(sboxColors, BerryPotsSources.textInk.listNormal, "list normal"),
    listSelected = triple(sboxColors, BerryPotsSources.textInk.listSelected, "list selected"),
  }

  return {
    backgrounds = backgrounds,
    common = common,
    plants = plants,
    messages = messages,
    textColors = textColors,
    listStrip = listStrip,
  }
end

return BerryPotsUiAssets
