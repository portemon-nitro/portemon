-- Pure egg-hatch declaration and fragment assembly over the source resource
-- closure: the main scene background and its egg/reveal-bar sprite clips, the
-- touch screen's background and button overlay, the Yes/No cursor clips, the
-- message token templates, the two text palettes, and the window rectangles.
-- Source selection follows PokemonCareSources; assembly only projects compact
-- executor results into the semantic manifest fragments. No source is read or
-- decoded here.

local PokemonCareCache = require("libs.assets.src.PokemonCareCache")
local PokemonCareSources = require("romdump.src.config.PokemonCareSources")
local UiAssets = require("romdump.src.build.recipes.UiAssets")

---@class EggHatchUiAssets
local EggHatchUiAssets = {}

local BACKGROUND_FAMILY = "hatch.background"
local EGG_FAMILY = "hatch.egg"
local BARS_FAMILY = "hatch.bars"
local SUB_BACKGROUND_FAMILY = "hatch.subBackground"
local SUB_OVERLAY_FAMILY = "hatch.subOverlay"
local CURSOR_IDLE_FAMILY = "hatch.cursorIdle"
local CURSOR_PRESS_FAMILY = "hatch.cursorPress"
local WINDOW_PALETTE_FAMILY = "hatch.windowPalette"
local ANSWER_PALETTE_FAMILY = "hatch.answerPalette"
local MESSAGES_FAMILY = "hatch.messages"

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
function EggHatchUiAssets.declare(versionId)
  assert(type(versionId) == "string" and #versionId > 0, "hatch recipe declaration requires a version")
  local directory = PokemonCareCache.hatchDir()
  local art = PokemonCareSources.hatchArt
  local sub = PokemonCareSources.hatchSub
  local descriptors = {}

  local function screen(family, alias, character, palette, screenMember, stem)
    descriptors[#descriptors + 1] = UiAssets.screen(family, {
      character = UiAssets.member(versionId, alias, character),
      palette = UiAssets.member(versionId, alias, palette),
      screen = UiAssets.member(versionId, alias, screenMember),
    }, { transparentZero = true, backdrop = false }, directory .. "/" .. stem .. ".g4im")
  end

  screen(BACKGROUND_FAMILY, art.alias, art.background.char, art.background.palette, art.background.screen, "background")
  screen(SUB_BACKGROUND_FAMILY, sub.alias, sub.character, sub.palette, sub.backScreen, "sub-background")
  screen(SUB_OVERLAY_FAMILY, sub.alias, sub.character, sub.palette, sub.overlayScreen, "sub-overlay")

  local function spriteClip(family, alias, group, sequenceId, stem)
    descriptors[#descriptors + 1] = UiAssets.animation(family, {
      character = UiAssets.member(versionId, alias, group.char),
      palette = UiAssets.member(versionId, alias, group.palette),
      cells = UiAssets.member(versionId, alias, group.cell),
      animation = UiAssets.member(versionId, alias, group.anim),
    }, {
      sequenceId = sequenceId,
      paletteOverride = group.paletteBank,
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

  spriteClip(EGG_FAMILY, art.alias, art.egg, art.egg.sequence, "egg")
  spriteClip(BARS_FAMILY, art.alias, art.bars, art.bars.sequence, "bars")

  local cursorGroup = {
    char = sub.cursorCharacter,
    palette = sub.cursorPalette,
    cell = sub.cursorCell,
    anim = sub.cursorAnimation,
    paletteBank = 0,
  }
  spriteClip(CURSOR_IDLE_FAMILY, sub.alias, cursorGroup, sub.idleSequence, "cursor-idle")
  spriteClip(CURSOR_PRESS_FAMILY, sub.alias, cursorGroup, sub.pressSequence, "cursor-press")

  local function paletteDescriptor(family, source)
    local entries = {}
    for index = 0, source.count - 1 do
      entries[#entries + 1] = { bank = 0, index = index }
    end
    descriptors[#descriptors + 1] = UiAssets.palette(family, {
      palette = UiAssets.member(versionId, source.archive.alias, source.memberId),
    }, { entries = entries })
  end
  paletteDescriptor(WINDOW_PALETTE_FAMILY, PokemonCareSources.hatchWindowPalette)
  paletteDescriptor(ANSWER_PALETTE_FAMILY, PokemonCareSources.hatchAnswerPalette)

  local messageIds = {}
  for _, key in ipairs({ "hatched", "nicknameQuestion", "yes", "no" }) do
    messageIds[#messageIds + 1] = assert(PokemonCareSources.hatchMessages[key])
  end
  descriptors[#descriptors + 1] = UiAssets.messages(MESSAGES_FAMILY, {
    bank = UiAssets.member(
      versionId,
      PokemonCareSources.hatchMessages.alias,
      PokemonCareSources.hatchMessages.memberId
    ),
  }, { messageIds = messageIds })

  return descriptors
end

---@param results table<string, unknown>
---@param family string
---@return table<string, unknown>
local function requireResult(results, family)
  assert(type(results) == "table", "hatch assembly requires the compact result map")
  local result = results[family]
  assert(type(result) == "table", "hatch assembly is missing the projection for " .. family)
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
  return { image = image.path, width = image.width, height = image.height }
end

local function framePath(directory, stem, frameId)
  return directory .. "/" .. stem .. "-" .. frameId .. ".g4im"
end

---@param result table<string, unknown>
---@param family string
---@param stem string
---@param position integer
---@return table<string, unknown> frame record
local function frameRecord(result, family, stem, position)
  assert(type(result.frames) == "table" and result.frames[position] ~= nil, family .. " projection frame is missing")
  local frame = result.frames[position]
  assert(type(frame) == "table", family .. " projection frame is malformed")
  assert(isInteger(frame.frameId) and frame.frameId >= 0, family .. " projection frame id is invalid")
  local directory = PokemonCareCache.hatchDir()
  local expectedPath = framePath(directory, stem, frame.frameId)
  assert(frame.path == expectedPath, family .. " projection frame path does not match its declaration")
  assert(isInteger(frame.width) and frame.width > 0, family .. " projection frame width is invalid")
  assert(isInteger(frame.height) and frame.height > 0, family .. " projection frame height is invalid")
  assert(type(frame.origin) == "table", family .. " projection frame origin is missing")
  assert(isInteger(frame.origin.x) and isInteger(frame.origin.y), family .. " projection frame origin is invalid")
  assert(isInteger(frame.duration) and frame.duration > 0, family .. " projection frame duration is invalid")
  return {
    image = frame.path,
    width = frame.width,
    height = frame.height,
    offsetX = frame.origin.x,
    offsetY = frame.origin.y,
    durationTicks = frame.duration,
  }
end

---@param result table<string, unknown>
---@param family string
---@param stem string
---@return { frames: table<string, unknown>[] }
local function frameGroup(result, family, stem)
  assert(type(result.frames) == "table" and #result.frames > 0, family .. " projection frames are missing")
  local frames = {}
  for position = 1, #result.frames do
    frames[position] = frameRecord(result, family, stem, position)
  end
  return { frames = frames }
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
  local frames, totalTicks = {}, 0
  for position = 1, #result.frames do
    local frame = frameRecord(result, family, stem, position)
    frames[#frames + 1] = {
      image = frame.image,
      width = frame.width,
      height = frame.height,
      offsetX = frame.offsetX,
      offsetY = frame.offsetY,
      durationTicks = frame.durationTicks,
    }
    totalTicks = totalTicks + frame.durationTicks
  end
  return {
    playback = playback,
    loopFrom = result.loopStartFrameIdx + 1,
    totalTicks = totalTicks,
    frames = frames,
  }
end

---@param result table<string, unknown>
---@param family string
---@param count integer
---@return table<integer, { r: integer, g: integer, b: integer }>
local function paletteColors(result, family, count)
  assert(type(result) == "table" and type(result.entries) == "table", family .. " projection carries entries")
  assert(#result.entries == count, family .. " projection entry count disagrees with its declaration")
  local colors = {}
  for position, entry in ipairs(result.entries) do
    assert(type(entry) == "table" and entry.bank == 0 and entry.index == position - 1, family .. " entries keep order")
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
      family .. " entry carries byte RGB"
    )
    colors[position - 1] = { r = entry.r, g = entry.g, b = entry.b }
  end
  return colors
end

local function colorTriple(colors, foreground, shadow, background)
  return {
    foreground = assert(colors[foreground], "hatch palette carries its foreground slot"),
    shadow = assert(colors[shadow], "hatch palette carries its shadow slot"),
    background = assert(colors[background], "hatch palette carries its background slot"),
  }
end

---@param results table<string, unknown> compact projections keyed by declared family name
---@return table<string, unknown> semantic manifest fragments
function EggHatchUiAssets.assemble(results)
  local directory = PokemonCareCache.hatchDir()
  local background =
    imageRecord(requireResult(results, BACKGROUND_FAMILY), BACKGROUND_FAMILY, directory .. "/background.g4im")
  local egg = frameGroup(requireResult(results, EGG_FAMILY), EGG_FAMILY, "egg")
  local bars = frameGroup(requireResult(results, BARS_FAMILY), BARS_FAMILY, "bars")
  local subBackground = imageRecord(
    requireResult(results, SUB_BACKGROUND_FAMILY),
    SUB_BACKGROUND_FAMILY,
    directory .. "/sub-background.g4im"
  )
  local subOverlay =
    imageRecord(requireResult(results, SUB_OVERLAY_FAMILY), SUB_OVERLAY_FAMILY, directory .. "/sub-overlay.g4im")
  local cursor = {
    idle = clipRecord(requireResult(results, CURSOR_IDLE_FAMILY), CURSOR_IDLE_FAMILY, "cursor-idle"),
    press = clipRecord(requireResult(results, CURSOR_PRESS_FAMILY), CURSOR_PRESS_FAMILY, "cursor-press"),
  }

  local windowPalette = paletteColors(
    requireResult(results, WINDOW_PALETTE_FAMILY),
    WINDOW_PALETTE_FAMILY,
    PokemonCareSources.hatchWindowPalette.count
  )
  local answerPalette = paletteColors(
    requireResult(results, ANSWER_PALETTE_FAMILY),
    ANSWER_PALETTE_FAMILY,
    PokemonCareSources.hatchAnswerPalette.count
  )
  local textColors = {
    window = colorTriple(windowPalette, 1, 2, 15),
    answer = colorTriple(answerPalette, 1, 2, 0),
  }

  local messagesResult = requireResult(results, MESSAGES_FAMILY)
  assert(type(messagesResult.entries) == "table", MESSAGES_FAMILY .. " projection entries are missing")
  local byId = {}
  for _, entry in ipairs(messagesResult.entries) do
    assert(type(entry) == "table" and isInteger(entry.messageId), MESSAGES_FAMILY .. " projection entry is malformed")
    assert(type(entry.tokens) == "table" and #entry.tokens > 0, MESSAGES_FAMILY .. " projection tokens are missing")
    byId[entry.messageId] = deepCopy(entry.tokens)
  end
  local function textRecord(key)
    local id = assert(PokemonCareSources.hatchMessages[key], "hatch message role " .. key .. " has an id")
    return { id = id, tokens = assert(byId[id], "hatch message projection carries " .. key) }
  end
  local texts = {
    hatched = textRecord("hatched"),
    nicknameQuestion = textRecord("nicknameQuestion"),
    yes = textRecord("yes"),
    no = textRecord("no"),
  }

  local window = PokemonCareSources.hatchWindow
  local subWindows = PokemonCareSources.hatchSubWindows
  return {
    background = background,
    window = {
      x = window.x * 8,
      y = window.y * 8,
      width = window.width * 8,
      height = window.height * 8,
    },
    egg = egg,
    bars = bars,
    sub = {
      background = subBackground,
      overlay = subOverlay,
      windows = {
        yes = {
          x = subWindows.yes.x * 8,
          y = subWindows.yes.y * 8,
          width = subWindows.yes.width * 8,
          height = subWindows.yes.height * 8,
        },
        no = {
          x = subWindows.no.x * 8,
          y = subWindows.no.y * 8,
          width = subWindows.no.width * 8,
          height = subWindows.no.height * 8,
        },
      },
      cursor = cursor,
    },
    texts = texts,
    textColors = textColors,
  }
end

return EggHatchUiAssets
