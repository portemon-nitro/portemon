-- Pure Ruins of Alph picture-puzzle declaration and fragment
-- assembly over the overlay-110 resource closure: both BG panes,
-- the hover-patch screen, the four boards' sixteen tile animation
-- sequences each, the cursor clips, the clear-pulse palette
-- subset, and the bank-2 messages. Source selection follows
-- AlphPuzzleSources (the retail puzzle task loads); assembly only
-- projects compact executor results into the semantic manifest
-- fragments. No source is read or decoded here.

local AlphPuzzleCache = require("libs.assets.src.AlphPuzzleCache")
local AlphPuzzleSources = require("romdump.src.config.AlphPuzzleSources")
local UiAssets = require("romdump.src.build.recipes.UiAssets")

---@class AlphPuzzleUiAssets
local AlphPuzzleUiAssets = {}

local SCREEN_STEMS = {
  main = "main",
  sub = "sub",
  subOverlay = "sub-overlay",
  hover = "hover",
}
local SCREEN_FAMILIES = {
  main = "alph.main",
  sub = "alph.sub",
  subOverlay = "alph.subOverlay",
  hover = "alph.hover",
}

local function tileFamily(puzzleId, sequenceId)
  return "alph.tile." .. puzzleId .. "." .. sequenceId
end

local function cursorFamily(sequenceId)
  return "alph.cursor." .. sequenceId
end

local PALETTE_FAMILY = "alph.clearPulsePalette"
local WINDOW_PALETTE_FAMILY = "alph.windowTextPalette"
local FONT_PALETTE_FAMILY = "alph.fontPalette"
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
function AlphPuzzleUiAssets.declare(versionId)
  assert(type(versionId) == "string" and #versionId > 0, "puzzle recipe declaration requires a version")
  local directory = AlphPuzzleCache.assetDir()
  local alias = AlphPuzzleSources.archive.alias
  local members = AlphPuzzleSources.archive.members
  local descriptors = {}

  local function screen(role, screenMember)
    descriptors[#descriptors + 1] = UiAssets.screen(SCREEN_FAMILIES[role], {
      character = UiAssets.member(versionId, alias, members.bgChar),
      palette = UiAssets.member(versionId, alias, members.bgPalette),
      screen = UiAssets.member(versionId, alias, screenMember),
    }, { transparentZero = true, backdrop = false }, directory .. "/" .. SCREEN_STEMS[role] .. ".g4im")
  end
  screen("main", members.mainScreen)
  screen("sub", members.subScreen)
  screen("subOverlay", members.subOverlayScreen)
  screen("hover", members.hoverScreen)

  for puzzleId = 0, 3 do
    for sequenceId = 0, 15 do
      descriptors[#descriptors + 1] = UiAssets.animation(tileFamily(puzzleId, sequenceId), {
        character = UiAssets.member(versionId, alias, members.firstTileChar + puzzleId),
        palette = UiAssets.member(versionId, alias, members.objPalette),
        cells = UiAssets.member(versionId, alias, members.tileCells),
        animation = UiAssets.member(versionId, alias, members.tileAnim),
      }, { sequenceId = sequenceId, mapping = 0, emptyCell = "transparent_pixel" }, {
        kind = "id",
        directory = directory,
        prefix = "tile-" .. puzzleId .. "-" .. sequenceId .. "-",
        suffix = ".g4im",
        minDigits = 0,
      })
    end
  end

  for sequenceId = 0, 3 do
    descriptors[#descriptors + 1] = UiAssets.animation(cursorFamily(sequenceId), {
      character = UiAssets.member(versionId, alias, members.cursorChar),
      palette = UiAssets.member(versionId, alias, members.objPalette),
      cells = UiAssets.member(versionId, alias, members.cursorCells),
      animation = UiAssets.member(versionId, alias, members.cursorAnim),
    }, { sequenceId = sequenceId, mapping = 0, emptyCell = "transparent_pixel" }, {
      kind = "id",
      directory = directory,
      prefix = "cursor-" .. sequenceId .. "-",
      suffix = ".g4im",
      minDigits = 0,
    })
  end

  local pulse = AlphPuzzleSources.clearPulse
  local paletteEntries = {}
  for index = 0, pulse.count - 1 do
    paletteEntries[#paletteEntries + 1] = { bank = pulse.bank, index = pulse.firstIndex + index }
  end
  descriptors[#descriptors + 1] = UiAssets.palette(PALETTE_FAMILY, {
    palette = UiAssets.member(versionId, alias, members.objPalette),
  }, { entries = paletteEntries })

  local windowPalette = AlphPuzzleSources.windowTextPalette
  local windowEntries = {}
  for index = 0, windowPalette.count - 1 do
    windowEntries[#windowEntries + 1] = { bank = windowPalette.bank, index = index }
  end
  descriptors[#descriptors + 1] = UiAssets.palette(WINDOW_PALETTE_FAMILY, {
    palette = UiAssets.member(versionId, alias, members.bgPalette),
  }, { entries = windowEntries })

  local fontPalette = AlphPuzzleSources.fontPalette
  local fontEntries = {}
  for index = 0, fontPalette.count - 1 do
    fontEntries[#fontEntries + 1] = { bank = 0, index = index }
  end
  descriptors[#descriptors + 1] = UiAssets.palette(FONT_PALETTE_FAMILY, {
    palette = UiAssets.member(versionId, fontPalette.archive.alias, fontPalette.memberId),
  }, { entries = fontEntries })

  descriptors[#descriptors + 1] = UiAssets.messages(MESSAGES_FAMILY, {
    bank = UiAssets.member(versionId, AlphPuzzleSources.messages.archive.alias, AlphPuzzleSources.messages.bank),
  }, { messageIds = AlphPuzzleSources.messages.messageIds })

  return descriptors
end

local function requireResult(results, family)
  assert(type(results) == "table", "puzzle assembly requires the compact result map")
  local result = results[family]
  assert(type(result) == "table", "puzzle assembly is missing the projection for " .. family)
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
  -- A reversed loop's origin cannot reuse the forward loop index
  -- in reversed frame order; refuse it at compile time instead
  -- of publishing a silently wrong loop point.
  assert(result.playMode ~= "reverse_loop", family .. " projection carries an unsupported reverse-loop play mode")
  local directory = AlphPuzzleCache.assetDir()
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
function AlphPuzzleUiAssets.assemble(results)
  local directory = AlphPuzzleCache.assetDir()

  local screens = {}
  for _, role in ipairs({ "main", "sub", "subOverlay", "hover" }) do
    local family = SCREEN_FAMILIES[role]
    screens[role] =
      imageRecord(requireResult(results, family), family, directory .. "/" .. SCREEN_STEMS[role] .. ".g4im")
  end

  -- The hover screen carries its three 32x32 marks along its first
  -- row; the retail task copies each mark rectangle onto the board
  -- background (valid-cell, origin-left, source-over roles).
  local hoverScreen = screens.hover
  assert(hoverScreen.width >= 96 and hoverScreen.height >= 32, "hover projection carries its three marks")
  local hoverPatches = {}
  for role = 1, 3 do
    hoverPatches[role] = {
      image = hoverScreen.image,
      width = 32,
      height = 32,
      offsetX = 0,
      offsetY = 0,
      region = { x = (role - 1) * 32, y = 0, width = 32, height = 32 },
    }
  end

  local puzzles = {}
  for puzzleId = 0, 3 do
    local tiles = {}
    for sequenceId = 0, 15 do
      local family = tileFamily(puzzleId, sequenceId)
      local result = requireResult(results, family)
      assert(type(result.frames) == "table" and #result.frames > 0, family .. " projection frames are missing")
      -- Tiles publish their first frame only; a multi-frame tile
      -- sequence must fail here rather than freeze silently.
      assert(#result.frames == 1, family .. " tile sequence must carry exactly one frame")
      local frame = result.frames[1]
      assert(type(frame) == "table", family .. " projection frame is malformed")
      local expectedPath = directory .. "/tile-" .. puzzleId .. "-" .. sequenceId .. "-" .. frame.frameId .. ".g4im"
      assert(frame.path == expectedPath, family .. " projection frame path does not match its declaration")
      assert(isInteger(frame.width) and frame.width > 0, family .. " projection frame width is invalid")
      assert(isInteger(frame.height) and frame.height > 0, family .. " projection frame height is invalid")
      assert(type(frame.origin) == "table", family .. " projection frame origin is missing")
      assert(isInteger(frame.origin.x) and isInteger(frame.origin.y), family .. " projection frame origin is invalid")
      tiles[sequenceId + 1] = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        offsetX = frame.origin.x,
        offsetY = frame.origin.y,
      }
    end
    puzzles[puzzleId] = { tiles = tiles }
  end

  local cursor = {}
  for sequenceId = 0, 3 do
    local family = cursorFamily(sequenceId)
    cursor[sequenceId] = clipRecord(requireResult(results, family), family, "cursor-" .. sequenceId)
  end

  local paletteResult = requireResult(results, PALETTE_FAMILY)
  local pulse = AlphPuzzleSources.clearPulse
  assert(
    type(paletteResult.entries) == "table" and #paletteResult.entries == pulse.count,
    "clear-pulse palette projection carries its subset"
  )
  local pulseEntries = {}
  for position, entry in ipairs(paletteResult.entries) do
    assert(
      type(entry) == "table" and entry.bank == pulse.bank and entry.index == pulse.firstIndex + position - 1,
      "clear-pulse palette entries keep bank order"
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
      "clear-pulse palette entry carries its color"
    )
    pulseEntries[position] = { r = entry.r, g = entry.g, b = entry.b }
  end
  local clearPulse = {
    offset = pulse.offset,
    count = pulse.count,
    entries = pulseEntries,
    rampUpTicks = pulse.rampUpTicks,
    rampDownTicks = pulse.rampDownTicks,
  }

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
  for _, messageId in ipairs(AlphPuzzleSources.messages.messageIds) do
    assert(messages[messageId] ~= nil, MESSAGES_FAMILY .. " projection is missing message " .. messageId)
  end
  local hints = {}
  for puzzleId = 0, 3 do
    hints[puzzleId] = messages[puzzleId + 1]
  end
  local texts = { quit = messages[0], confirmQuit = messages[5], hints = hints }

  -- Semantic hint/Quit colors from the BG bank-3 entries: the
  -- retail pairs are palette indices in the window's own bank --
  -- hint (2,1,0) and Quit by cursor sequence (1,2,0), (3,4,0),
  -- (5,6,0) -- never the generic font palette.
  local windowResult = requireResult(results, WINDOW_PALETTE_FAMILY)
  local windowSpec = AlphPuzzleSources.windowTextPalette
  assert(
    type(windowResult.entries) == "table" and #windowResult.entries == windowSpec.count,
    "window palette projection carries its bank"
  )
  local bankColors = {}
  for position, entry in ipairs(windowResult.entries) do
    assert(
      type(entry) == "table" and entry.bank == windowSpec.bank and entry.index == position - 1,
      "window palette entries keep bank order"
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
      "window palette entry carries its color"
    )
    bankColors[position - 1] = { r = entry.r, g = entry.g, b = entry.b }
  end
  local function textColorTriple(foreground, shadow, background)
    return {
      foreground = assert(bankColors[foreground], "window palette carries its foreground entry"),
      shadow = assert(bankColors[shadow], "window palette carries its shadow entry"),
      background = assert(bankColors[background], "window palette carries its background entry"),
    }
  end
  -- Semantic confirmation colors from the loaded FontPal1
  -- palette: the retail confirmation window's (1,2,15) triple
  -- resolves against member 8 loaded into main BG bank 4, never
  -- the generic field font palette.
  local fontPalette = AlphPuzzleSources.fontPalette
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
  local confirmTriple = {
    foreground = assert(fontColors[1], "font palette carries its foreground entry"),
    shadow = assert(fontColors[2], "font palette carries its shadow entry"),
    background = assert(fontColors[15], "font palette carries its background entry"),
  }

  local textColors = {
    hint = textColorTriple(2, 1, 0),
    quit = {
      [0] = textColorTriple(1, 2, 0),
      [1] = textColorTriple(3, 4, 0),
      [2] = textColorTriple(5, 6, 0),
    },
    confirm = confirmTriple,
  }

  local audio = deepCopy(AlphPuzzleSources.audio)

  return {
    backgrounds = {
      main = screens.main,
      sub = screens.sub,
      subOverlay = screens.subOverlay,
      hoverScreen = screens.hover,
      hoverPatches = hoverPatches,
    },
    puzzles = puzzles,
    clips = { cursor = cursor },
    clearPulse = clearPulse,
    textColors = textColors,
    texts = texts,
    audio = audio,
  }
end

return AlphPuzzleUiAssets
