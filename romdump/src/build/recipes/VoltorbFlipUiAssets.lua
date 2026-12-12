-- Pure Voltorb Flip declaration and fragment assembly over the archive
-- screens, sprite sequences, text palette, and message bank. Source
-- selection follows VoltorbFlipSources; assembly only projects compact
-- executor results into the manifest fragments the compiler publishes.
-- No source is read or decoded here, and the bespoke tile fragments
-- (cards, memo marks, digits) stay with the compiler.

local VoltorbFlipCache = require("libs.assets.src.VoltorbFlipCache")
local VoltorbFlipSources = require("romdump.src.config.VoltorbFlipSources")
local UiAssets = require("romdump.src.build.recipes.UiAssets")

---@class VoltorbFlipUiAssets
local VoltorbFlipUiAssets = {}

local SCREEN_ROLES = {
  { role = "board", engine = "main", screen = "boardScreen" },
  { role = "coins", engine = "sub", screen = "coinsScreen" },
  { role = "hint", engine = "sub", screen = "hintScreen" },
  { role = "howToPlay", engine = "sub", screen = "howToPlayScreen" },
  { role = "memoTutorial", engine = "sub", screen = "memoTutorialScreen" },
}

local function screenFamily(role)
  return "voltorbFlip.screen." .. role
end

local function mainAnimationFamily(sequenceId)
  return "voltorbFlip.animation.main." .. sequenceId
end

local function cursorFamily(bank, sequenceId)
  return "voltorbFlip.animation.cursor." .. bank .. "." .. sequenceId
end

local SUB_ANIMATION_FAMILY = "voltorbFlip.animation.sub.0"
local PALETTE_FAMILIES = {
  main = "voltorbFlip.palette.main",
  subLabel = "voltorbFlip.palette.subLabel",
  title = "voltorbFlip.palette.title",
  boardLabel = "voltorbFlip.palette.boardLabel",
  listNormal = "voltorbFlip.palette.listNormal",
  listSelected = "voltorbFlip.palette.listSelected",
}
local MESSAGES_FAMILY = "voltorbFlip.messages"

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
function VoltorbFlipUiAssets.declare(versionId)
  assert(type(versionId) == "string" and #versionId > 0, "voltorb flip recipe declaration requires a version")
  local directory = VoltorbFlipCache.assetDir()
  local alias = VoltorbFlipSources.archive.alias
  local members = VoltorbFlipSources.archive.members
  local descriptors = {}

  local function member(memberId)
    return UiAssets.member(versionId, alias, memberId)
  end

  for _, screen in ipairs(SCREEN_ROLES) do
    local charMember = screen.engine == "main" and members.mainChar or members.subChar
    local paletteMember = screen.engine == "main" and members.mainPalette or members.subPalette
    descriptors[#descriptors + 1] = UiAssets.screen(screenFamily(screen.role), {
      character = member(charMember),
      palette = member(paletteMember),
      screen = member(members[screen.screen]),
      -- Screens are the base BG layer: index-0 pixels show the
      -- hardware backdrop color, never a hole.
    }, { transparentZero = true, backdrop = true }, directory .. "/screen-" .. screen.role .. ".g4im")
  end

  local function declareAnimation(family, paletteMember, charMember, cellsMember, animationMember, parameters, prefix)
    descriptors[#descriptors + 1] = UiAssets.animation(
      family,
      {
        character = member(charMember),
        palette = member(paletteMember),
        cells = member(cellsMember),
        animation = member(animationMember),
      },
      parameters,
      {
        kind = "id",
        directory = directory,
        prefix = prefix,
        suffix = ".g4im",
        minDigits = 0,
      }
    )
  end

  local animations = VoltorbFlipSources.animations
  for sequenceId = animations.mainFirstSequenceId, animations.mainLastSequenceId do
    declareAnimation(
      mainAnimationFamily(sequenceId),
      members.mainObjPalette,
      members.mainObjChar,
      members.mainCells,
      members.mainAnimation,
      { sequenceId = sequenceId, mapping = VoltorbFlipSources.archive.cellMapping, emptyCell = "transparent_pixel" },
      "main-" .. sequenceId .. "-"
    )
  end
  for _, bank in ipairs(animations.cursorPaletteBanks) do
    for _, sequenceId in ipairs(animations.cursorSequences) do
      declareAnimation(
        cursorFamily(bank, sequenceId),
        members.mainObjPalette,
        members.mainObjChar,
        members.mainCells,
        members.mainAnimation,
        {
          sequenceId = sequenceId,
          paletteOverride = bank,
          mapping = VoltorbFlipSources.archive.cellMapping,
          emptyCell = "transparent_pixel",
        },
        "cursor-" .. bank .. "-" .. sequenceId .. "-"
      )
    end
  end
  declareAnimation(
    SUB_ANIMATION_FAMILY,
    members.subObjPalette,
    members.subObjChar,
    members.subCells,
    members.subAnimation,
    {
      sequenceId = animations.subSequenceId,
      mapping = VoltorbFlipSources.archive.cellMapping,
      emptyCell = "transparent_pixel",
    },
    "sub-0-"
  )

  for role, family in pairs(PALETTE_FAMILIES) do
    local ink = VoltorbFlipSources.textInk[role]
    descriptors[#descriptors + 1] = UiAssets.palette(family, {
      palette = UiAssets.member(versionId, ink.archive, ink.member),
    }, {
      entries = {
        { bank = 0, index = ink.foreground },
        { bank = 0, index = ink.shadow },
        { bank = 0, index = ink.background },
      },
    })
  end

  local messageIds = {}
  for messageId = VoltorbFlipSources.messages.firstId, VoltorbFlipSources.messages.lastId do
    messageIds[#messageIds + 1] = messageId
  end
  descriptors[#descriptors + 1] = UiAssets.messages(MESSAGES_FAMILY, {
    bank = UiAssets.member(versionId, VoltorbFlipSources.messages.archive.alias, VoltorbFlipSources.messages.bank),
  }, { messageIds = messageIds })

  return descriptors
end

local function requireResult(results, family)
  assert(type(results) == "table", "voltorb flip assembly requires the compact result map")
  local result = results[family]
  assert(type(result) == "table", "voltorb flip assembly is missing the projection for " .. family)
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
    path = image.path,
    width = image.width,
    height = image.height,
    origin = { x = image.origin.x, y = image.origin.y },
  }
end

local function sequenceRecord(result, family)
  assert(type(result) == "table", family .. " projection is missing")
  assert(type(result.playMode) == "string" and result.playMode ~= "", family .. " projection play mode is missing")
  assert(
    isInteger(result.loopStartFrameIdx) and result.loopStartFrameIdx >= 0,
    family .. " projection loop origin is invalid"
  )
  assert(type(result.frames) == "table" and #result.frames > 0, family .. " projection frames are missing")
  local frames = {}
  for position, frame in ipairs(result.frames) do
    assert(type(frame) == "table", family .. " projection frame is malformed")
    assert(type(frame.path) == "string" and frame.path ~= "", family .. " projection frame path is missing")
    assert(isInteger(frame.frameId) and frame.frameId >= 0, family .. " projection frame id is invalid")
    assert(frame.frameId == position - 1, family .. " projection frames keep source order")
    assert(isInteger(frame.width) and frame.width > 0, family .. " projection frame width is invalid")
    assert(isInteger(frame.height) and frame.height > 0, family .. " projection frame height is invalid")
    assert(type(frame.origin) == "table", family .. " projection frame origin is missing")
    assert(isInteger(frame.origin.x) and isInteger(frame.origin.y), family .. " projection frame origin is invalid")
    assert(isInteger(frame.duration) and frame.duration > 0, family .. " projection frame duration must be positive")
    frames[position] = {
      path = frame.path,
      width = frame.width,
      height = frame.height,
      origin = { x = frame.origin.x, y = frame.origin.y },
      duration = frame.duration,
    }
  end
  assert(result.loopStartFrameIdx < #frames, family .. " projection loop origin is outside the sequence")
  return { frames = frames, playMode = result.playMode, loopStartFrameIdx = result.loopStartFrameIdx }
end

---@param results table<string, unknown> compact projections keyed by declared family name
---@return table<string, unknown> semantic manifest fragments
function VoltorbFlipUiAssets.assemble(results)
  local directory = VoltorbFlipCache.assetDir()

  local screens = {}
  for _, screen in ipairs(SCREEN_ROLES) do
    screens[screen.role] = imageRecord(
      requireResult(results, screenFamily(screen.role)),
      screenFamily(screen.role),
      directory .. "/screen-" .. screen.role .. ".g4im"
    )
  end

  local animations = VoltorbFlipSources.animations
  local main = {}
  for sequenceId = animations.mainFirstSequenceId, animations.mainLastSequenceId do
    main[sequenceId] =
      sequenceRecord(requireResult(results, mainAnimationFamily(sequenceId)), mainAnimationFamily(sequenceId))
  end
  local cursor = {}
  for _, bank in ipairs(animations.cursorPaletteBanks) do
    local byBank = {}
    for _, sequenceId in ipairs(animations.cursorSequences) do
      byBank[sequenceId] =
        sequenceRecord(requireResult(results, cursorFamily(bank, sequenceId)), cursorFamily(bank, sequenceId))
    end
    cursor[bank] = byBank
  end
  local sub = {}
  sub[animations.subSequenceId] = sequenceRecord(requireResult(results, SUB_ANIMATION_FAMILY), SUB_ANIMATION_FAMILY)

  local palette = {}
  for role, family in pairs(PALETTE_FAMILIES) do
    local paletteResult = requireResult(results, family)
    local ink = VoltorbFlipSources.textInk[role]
    local expectedEntries = {
      { bank = 0, index = ink.foreground },
      { bank = 0, index = ink.shadow },
      { bank = 0, index = ink.background },
    }
    assert(
      type(paletteResult.entries) == "table" and #paletteResult.entries == #expectedEntries,
      family .. " projection entries do not match its declaration"
    )
    local colors = {}
    for position, expected in ipairs(expectedEntries) do
      local entry = paletteResult.entries[position]
      assert(type(entry) == "table", family .. " projection entry is malformed")
      assert(entry.bank == expected.bank and entry.index == expected.index, family .. " projection entry order changed")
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
        family .. " projection entry bytes are invalid"
      )
      colors[position] = { r = entry.r, g = entry.g, b = entry.b }
    end
    palette[role] = { foreground = colors[1], shadow = colors[2], background = colors[3] }
  end

  local messagesResult = requireResult(results, MESSAGES_FAMILY)
  assert(
    type(messagesResult.entries) == "table" and #messagesResult.entries > 0,
    MESSAGES_FAMILY .. " projection entries are missing"
  )
  local tokensByMessageId = {}
  for _, entry in ipairs(messagesResult.entries) do
    assert(type(entry) == "table" and isInteger(entry.messageId), MESSAGES_FAMILY .. " projection entry is malformed")
    assert(type(entry.tokens) == "table", MESSAGES_FAMILY .. " projection tokens are missing")
    tokensByMessageId[entry.messageId] = deepCopy(entry.tokens)
  end
  local messages = {}
  for messageId = VoltorbFlipSources.messages.firstId, VoltorbFlipSources.messages.lastId do
    local tokens = tokensByMessageId[messageId]
    assert(tokens ~= nil, MESSAGES_FAMILY .. " projection is missing message " .. messageId)
    messages[messageId] = tokens
  end

  return {
    screens = screens,
    animations = { main = main, cursor = cursor, sub = sub },
    messages = messages,
    palette = palette,
  }
end

return VoltorbFlipUiAssets
