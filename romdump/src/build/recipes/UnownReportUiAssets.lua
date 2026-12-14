-- Pure Unown Report declaration and fragment assembly over the
-- overlay-113 resource closure: both BG panes with their base and
-- cover/form/research overlays, the book and arrow sprite clips,
-- the twenty-eight static Unown form icons, and the bank-1
-- messages. Source selection follows UnownReportSources (the
-- retail report task loads); assembly only projects compact
-- executor results into the semantic manifest fragments. No
-- source is read or decoded here.

local MonSources = require("romdump.src.config.MonSources")
local UnownReportCache = require("libs.assets.src.UnownReportCache")
local UnownReportSources = require("romdump.src.config.UnownReportSources")
local UiAssets = require("romdump.src.build.recipes.UiAssets")

---@class UnownReportUiAssets
local UnownReportUiAssets = {}

local SCREEN_STEMS = {
  main = "main",
  mainCover = "main-cover",
  mainForms = "main-forms",
  mainInfo = "main-info",
  sub = "sub",
  subCover = "sub-cover",
  subForms = "sub-forms",
  subInfo = "sub-info",
}
local SCREEN_FAMILIES = {
  main = "unown.main",
  mainCover = "unown.mainCover",
  mainForms = "unown.mainForms",
  mainInfo = "unown.mainInfo",
  sub = "unown.sub",
  subCover = "unown.subCover",
  subForms = "unown.subForms",
  subInfo = "unown.subInfo",
}
local SCREEN_MEMBERS = {
  main = { character = "mainCharacter", palette = "mainPalette", screen = "mainBaseScreen" },
  mainCover = { character = "mainCharacter", palette = "mainPalette", screen = "mainCoverScreen" },
  mainForms = { character = "mainCharacter", palette = "mainPalette", screen = "mainFormsScreen" },
  mainInfo = { character = "mainCharacter", palette = "mainPalette", screen = "mainInfoScreen" },
  sub = { character = "subCharacter", palette = "subPalette", screen = "subBaseScreen" },
  subCover = { character = "subCharacter", palette = "subPalette", screen = "subCoverScreen" },
  subForms = { character = "subCharacter", palette = "subPalette", screen = "subFormsScreen" },
  subInfo = { character = "subCharacter", palette = "subPalette", screen = "subInfoScreen" },
}

local function bookFamily(sequenceId)
  return "unown.book." .. sequenceId
end

local function prevFamily(sequenceId)
  return "unown.prev." .. sequenceId
end

local function nextFamily(sequenceId)
  return "unown.next." .. sequenceId
end

local function iconFamily(formId)
  return "unown.icon." .. formId
end

local FONT_PALETTE_FAMILY = "unown.fontPalette"
local MESSAGES_FAMILY = "unown.messages"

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

-- The one icon palette the retail report selects for every form:
-- GetMonIconPaletteEx(Unown, 0, FALSE). The shared mon-icon
-- catalog resolves every Unown form to that same palette slot, so
-- the compiled report icons and the shared atlas icons are the
-- same art; the declaration fails loudly if that ever stops
-- holding instead of silently recoloring a form.
---@return integer paletteSlot
local function reportIconPalette()
  local unownId = assert(MonSources.speciesId("UNOWN"), "the Unown species identity resolves")
  local base = MonSources.iconPalette(unownId, 0, false)
  for form = 1, 27 do
    assert(MonSources.iconPalette(unownId, form, false) == base, "every Unown form shares the report icon palette")
  end
  return base
end

---@param versionId string active version selecting catalog archives
---@return table<string, unknown>[] dense frozen descriptor list
function UnownReportUiAssets.declare(versionId)
  assert(type(versionId) == "string" and #versionId > 0, "report recipe declaration requires a version")
  local directory = UnownReportCache.assetDir()
  local alias = UnownReportSources.archive.alias
  local members = UnownReportSources.archive.members
  local descriptors = {}

  local function screen(role)
    local selection = SCREEN_MEMBERS[role]
    descriptors[#descriptors + 1] = UiAssets.screen(SCREEN_FAMILIES[role], {
      character = UiAssets.member(versionId, alias, members[selection.character]),
      palette = UiAssets.member(versionId, alias, members[selection.palette]),
      screen = UiAssets.member(versionId, alias, members[selection.screen]),
    }, { transparentZero = true, backdrop = false }, directory .. "/" .. SCREEN_STEMS[role] .. ".g4im")
  end
  for _, role in ipairs({ "main", "mainCover", "mainForms", "mainInfo", "sub", "subCover", "subForms", "subInfo" }) do
    screen(role)
  end

  local function spriteClip(family, sequenceId, stem)
    descriptors[#descriptors + 1] = UiAssets.animation(family, {
      character = UiAssets.member(versionId, alias, members.spriteCharacter),
      palette = UiAssets.member(versionId, alias, members.spritePalette),
      cells = UiAssets.member(versionId, alias, members.spriteCells),
      animation = UiAssets.member(versionId, alias, members.spriteAnim),
    }, { sequenceId = sequenceId, mapping = 0, emptyCell = "transparent_pixel" }, {
      kind = "id",
      directory = directory,
      prefix = stem .. "-",
      suffix = ".g4im",
      minDigits = 0,
    })
  end
  for sequenceId = 0, 1 do
    spriteClip(bookFamily(sequenceId), sequenceId, "book-" .. sequenceId)
  end
  for sequenceId = 2, 4 do
    spriteClip(prevFamily(sequenceId), sequenceId, "prev-" .. sequenceId)
  end
  for sequenceId = 5, 7 do
    spriteClip(nextFamily(sequenceId), sequenceId, "next-" .. sequenceId)
  end

  local unownId = assert(MonSources.speciesId("UNOWN"), "the Unown species identity resolves")
  local icons = UnownReportSources.icons
  local iconPalette = reportIconPalette()
  for form = 0, 27 do
    descriptors[#descriptors + 1] = UiAssets.animation(iconFamily(form), {
      character = UiAssets.member(versionId, icons.archive.alias, MonSources.iconNaix(unownId, false, form)),
      palette = UiAssets.member(versionId, icons.archive.alias, icons.paletteMember),
      cells = UiAssets.member(versionId, icons.archive.alias, icons.cellMember),
      animation = UiAssets.member(versionId, icons.archive.alias, icons.animMember),
    }, {
      sequenceId = 0,
      mapping = 0,
      emptyCell = "transparent_pixel",
      paletteOverride = iconPalette,
    }, {
      kind = "id",
      directory = directory,
      prefix = "icon-" .. form .. "-",
      suffix = ".g4im",
      minDigits = 0,
    })
  end

  local fontPalette = UnownReportSources.fontPalette
  local fontEntries = {}
  for index = 0, fontPalette.count - 1 do
    fontEntries[#fontEntries + 1] = { bank = 0, index = index }
  end
  descriptors[#descriptors + 1] = UiAssets.palette(FONT_PALETTE_FAMILY, {
    palette = UiAssets.member(versionId, fontPalette.archive.alias, fontPalette.memberId),
  }, { entries = fontEntries })

  descriptors[#descriptors + 1] = UiAssets.messages(MESSAGES_FAMILY, {
    bank = UiAssets.member(versionId, UnownReportSources.messages.archive.alias, UnownReportSources.messages.bank),
  }, { messageIds = UnownReportSources.messages.messageIds })

  return descriptors
end

local function requireResult(results, family)
  assert(type(results) == "table", "report assembly requires the compact result map")
  local result = results[family]
  assert(type(result) == "table", "report assembly is missing the projection for " .. family)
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
  local directory = UnownReportCache.assetDir()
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
function UnownReportUiAssets.assemble(results)
  local directory = UnownReportCache.assetDir()

  local backgrounds = {}
  for _, role in ipairs({ "main", "mainCover", "mainForms", "mainInfo", "sub", "subCover", "subForms", "subInfo" }) do
    local family = SCREEN_FAMILIES[role]
    backgrounds[role] =
      imageRecord(requireResult(results, family), family, directory .. "/" .. SCREEN_STEMS[role] .. ".g4im")
  end

  local book = {}
  for sequenceId = 0, 1 do
    local family = bookFamily(sequenceId)
    book[sequenceId] = clipRecord(requireResult(results, family), family, "book-" .. sequenceId)
  end
  local previous = {}
  for sequenceId = 2, 4 do
    local family = prevFamily(sequenceId)
    previous[sequenceId] = clipRecord(requireResult(results, family), family, "prev-" .. sequenceId)
  end
  local nextClips = {}
  for sequenceId = 5, 7 do
    local family = nextFamily(sequenceId)
    nextClips[sequenceId] = clipRecord(requireResult(results, family), family, "next-" .. sequenceId)
  end

  local icons = {}
  for form = 0, 27 do
    local family = iconFamily(form)
    local result = requireResult(results, family)
    assert(type(result.frames) == "table" and #result.frames > 0, family .. " projection frames are missing")
    local frame = result.frames[1]
    assert(type(frame) == "table", family .. " projection frame is malformed")
    local expectedPath = directory .. "/icon-" .. form .. "-" .. frame.frameId .. ".g4im"
    assert(frame.path == expectedPath, family .. " projection frame path does not match its declaration")
    assert(isInteger(frame.width) and frame.width > 0, family .. " projection frame width is invalid")
    assert(isInteger(frame.height) and frame.height > 0, family .. " projection frame height is invalid")
    assert(type(frame.origin) == "table", family .. " projection frame origin is missing")
    assert(isInteger(frame.origin.x) and isInteger(frame.origin.y), family .. " projection frame origin is invalid")
    icons[form] = {
      image = frame.path,
      width = frame.width,
      height = frame.height,
      offsetX = frame.origin.x,
      offsetY = frame.origin.y,
    }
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
  for _, messageId in ipairs(UnownReportSources.messages.messageIds) do
    assert(messages[messageId] ~= nil, MESSAGES_FAMILY .. " projection is missing message " .. messageId)
  end

  -- Semantic window colors from the loaded FontPal1 palette
  -- (member 8, loaded on both panes): body and inscription print
  -- (1,2,0), the title (7,15,0), and the page footer (15,2,0),
  -- never against the generic field font palette.
  local fontPalette = UnownReportSources.fontPalette
  local fontResult = requireResult(results, FONT_PALETTE_FAMILY)
  assert(
    type(fontResult.entries) == "table" and #fontResult.entries == fontPalette.count,
    "font palette projection carries its entries"
  )
  local fontColors = {}
  for position, entry in ipairs(fontResult.entries) do
    assert(
      type(entry) == "table" and entry.bank == 0 and entry.index == position - 1,
      "font palette entries keep bank order"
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
      "font palette entry carries its color"
    )
    fontColors[position - 1] = { r = entry.r, g = entry.g, b = entry.b }
  end
  local function fontTriple(foreground, shadow, background)
    return {
      foreground = assert(fontColors[foreground], "font palette carries its foreground entry"),
      shadow = assert(fontColors[shadow], "font palette carries its shadow entry"),
      background = assert(fontColors[background], "font palette carries its background entry"),
    }
  end
  local textColors = {
    body = fontTriple(1, 2, 0),
    inscription = fontTriple(1, 2, 0),
    title = fontTriple(7, 15, 0),
    footer = fontTriple(15, 2, 0),
  }

  return {
    backgrounds = backgrounds,
    clips = { book = book, previous = previous, next = nextClips },
    icons = icons,
    messages = messages,
    textColors = textColors,
    audio = deepCopy(UnownReportSources.audio),
  }
end

return UnownReportUiAssets
