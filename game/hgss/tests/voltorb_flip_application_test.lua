-- The retail card game application: entry gates, menus and tutorials,
-- the board focus graph and memo panel, flip/win/loss/quit timing at the
-- fixed tick, atomic award display, terminal reveal and column clear,
-- and the per-open preparation, layout, and disposal lifetime. The real
-- session model, live profile, screen owner, and controller compose
-- behind a synthetic presentation manifest; only the image pool, cue
-- sink, score owner, and draw stream are recording doubles at the host
-- boundary. No ROM data; paint is witnessed through a recording fake.

local Assert = require("tests.support.Assert")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local VoltorbFlip = require("libs.hgss.src.field.VoltorbFlip")

local T = {
  metadata = {
    tags = { "voltorb_flip" },
  },
  tests = {},
}

local PLACEMENT = { 14, 15, 12, 3, 22, 16, 7, 21, 10, 2, 18, 4, 19, 17, 1, 20, 5, 24, 8, 6, 11, 9, 0, 23, 13 }

-- The opening board the placement stream generates for selection zero:
-- model faces in row-major order, zero for a Voltorb.
local BOARD = { 1, 1, 3, 0, 1, 1, 1, 2, 1, 1, 2, 1, 0, 1, 0, 0, 0, 1, 1, 1, 1, 2, 0, 1, 1 }

local loaded = {}

-- Loads an application leaf that does not exist yet at this baseline.
-- The failure names the missing behaviour instead of surfacing as a
-- suite load error, so the pre-implementation red stays attributable.
---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  if loaded[moduleName] ~= nil then
    return loaded[moduleName]
  end
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage .. ": " .. tostring(mod), 0)
  end
  assert(type(mod) == "table", missingMessage)
  loaded[moduleName] = mod --[[@as table]]
  return mod --[[@as table]]
end

---@param message string
---@return table
local function controllerModule()
  return requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipController",
    "the card game has no controller yet: menus, board play, memo, award, and reveal cannot run"
  )
end

---@param message string
---@return table
local function screenModule()
  return requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipScreenState",
    "the card game has no screen owner yet: preparation cannot publish one playable plan"
  )
end

---@param message string
---@return table
local function resourcesModule()
  return requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipPresentationResources",
    "the card game has no presentation resource lease yet: no scoped asset set can commit or release"
  )
end

-- A draw stream that returns a fixed placement order after one queued
-- board-selection value, recording every label for the ledger checks.
---@return table stream
local function drawStream()
  local stream = { count = 0, labels = {}, selection = nil, place = 1 }
  function stream.beginRound(selection)
    stream.selection = selection
    stream.place = 1
  end
  function stream.draw(label)
    Assert.isTrue(type(label) == "string" and label ~= "", "every source draw carries a label")
    stream.count = stream.count + 1
    stream.labels[#stream.labels + 1] = label
    if stream.selection ~= nil then
      local selection = stream.selection
      stream.selection = nil
      return selection
    end
    local value = PLACEMENT[stream.place]
    Assert.notNil(value, "the scripted placement stream is not exhausted")
    stream.place = stream.place + 1
    return value --[[@as integer]]
  end
  return stream
end

---@param stream table
---@param label string
---@return integer
local function drawsWithLabel(stream, label)
  local found = 0
  for _, entry in ipairs(stream.labels) do
    if entry == label then
      found = found + 1
    end
  end
  return found
end

---@param coins integer
---@return table profile
local function liveProfile(coins)
  return {
    name = "GOLD",
    rivalName = "HIKARI",
    gender = 0,
    trainerId = 1,
    money = 3000,
    coins = coins,
    badges = {},
    nationalDex = false,
    runningShoes = false,
    runningShoesLock = false,
    unionAvatar = 0,
    options = {
      textFrame = 0,
      textSpeed = "mid",
      battleStyle = "shift",
      battleScene = true,
      soundMode = "stereo",
      battleSpeed = 1,
    },
  }
end

local PROMPT_ASSET = "voltorb-test-prompt-atlas"
local PROMPT_PATH = "assets/generated/voltorb-flip/prompt-test.g4im"

---@return table uiManifest
local function promptUiManifest()
  local function visual()
    return { asset = PROMPT_ASSET, rect = { x = 0, y = 0, width = 48, height = 32 } }
  end
  return {
    assets = { [PROMPT_ASSET] = { image = PROMPT_PATH, width = 48, height = 32 } },
    yesNoPrompt = {
      shapes = {
        compact = {
          yes = { normal = visual(), selected = visual() },
          no = { normal = visual(), selected = visual() },
        },
      },
    },
  }
end

---@return table promptShape
local function promptShape()
  local row = { normal = {}, selected = {} }
  return { width = 48, height = 32, yes = row, no = row }
end

local MANIFEST_PATHS = {
  "assets/generated/voltorb-flip/screen-test.g4im",
  "assets/generated/voltorb-flip/cards-test.g4im",
  "assets/generated/voltorb-flip/sprites-test.g4im",
}

---@param pathIndex integer
---@param width integer
---@param height integer
---@return table image record
local function imageRecord(pathIndex, width, height)
  return { path = MANIFEST_PATHS[pathIndex], width = width, height = height, origin = { x = 0, y = 0 } }
end

---@param pathIndex integer
---@return table animation sequence
local function sequenceRecord(pathIndex)
  return {
    playMode = "forward_loop",
    loopStartFrameIdx = 0,
    frames = {
      { path = MANIFEST_PATHS[pathIndex], width = 8, height = 8, origin = { x = 0, y = 0 }, duration = 4 },
      { path = MANIFEST_PATHS[pathIndex], width = 8, height = 8, origin = { x = 0, y = 0 }, duration = 4 },
    },
  }
end

-- A complete synthetic presentation closure in the published manifest
-- shape: every screen, card, memo, digit, animation, message, palette,
-- and audio role resolves to a small set of shared test images.
---@return table manifest
local function syntheticManifest()
  local screens = {}
  for _, role in ipairs({ "board", "coins", "hint", "howToPlay", "memoTutorial" }) do
    screens[role] = imageRecord(1, 256, 192)
  end
  local faces = {}
  for face = 0, 3 do
    faces[face] = { angle = imageRecord(2, 24, 24), front = imageRecord(2, 24, 24) }
  end
  local memo = {}
  for _, flag in ipairs({ "voltorb", "one", "two", "three" }) do
    memo[flag] = imageRecord(2, 8, 8)
  end
  local pointsDigits, voltorbDigits, coinDigits = {}, {}, {}
  for digit = 0, 9 do
    pointsDigits[digit] = imageRecord(2, 8, 8)
    coinDigits[digit] = imageRecord(2, 16, 32)
  end
  for digit = 0, 5 do
    voltorbDigits[digit] = imageRecord(2, 8, 16)
  end
  local main = {}
  for sequenceId = 0, 24 do
    main[sequenceId] = sequenceRecord(3)
  end
  local cursor = {}
  for _, bank in ipairs({ 2, 4 }) do
    local bySequence = {}
    for _, sequenceId in ipairs({ 4, 7, 18, 23, 24 }) do
      bySequence[sequenceId] = sequenceRecord(3)
    end
    cursor[bank] = bySequence
  end
  local messages = {}
  for messageId = 0, 43 do
    messages[messageId] = { { kind = "glyph", code = 65, text = "A" } }
  end
  local ink = { r = 1, g = 2, b = 3 }
  return {
    schema = "g4-voltorb-flip-v1",
    screens = screens,
    cards = {
      shared = { back = imageRecord(2, 24, 24), edge = imageRecord(2, 24, 24), backAngle = imageRecord(2, 24, 24) },
      faces = faces,
    },
    memo = memo,
    hint = { pointsDigits = pointsDigits, voltorbDigits = voltorbDigits },
    coinDigits = coinDigits,
    animations = { main = main, cursor = cursor, sub = { [0] = sequenceRecord(3) } },
    messages = messages,
    palette = {
      foreground = ink,
      shadow = { r = 4, g = 5, b = 6 },
      background = { r = 7, g = 8, b = 9, a = 1 },
    },
    audio = {
      sequences = {
        "SEQ_SE_GS_SLOT01",
        "SEQ_SE_GS_SLOT02",
        "SEQ_SE_GS_SLOT03",
        "SEQ_SE_DP_BOX03",
        "SEQ_SE_DP_SELECT",
        "SEQ_SE_DP_DECIDE",
        "SEQ_ME_CARDGAME1",
        "SEQ_SE_GS_PANERU_MEKURUMAE",
        "SEQ_SE_GS_PANERU_MEKURU",
        "SEQ_SE_GS_COIN_HAZURE",
        "SEQ_ME_CARDGAME2",
        "SEQ_ME_MUSHITORI3",
        "SEQ_SE_GS_COIN_PAYOUT_ONE",
        "SEQ_SE_GS_COIN_PAYOUT_LAST",
        "SEQ_SE_GS_OKOZUKAI",
        "SEQ_SE_DP_BUTTON3",
        "SEQ_SE_DP_CARD2",
        "SEQ_SE_DP_BOX01",
      },
      scenes = {
        { sceneId = 64, sequences = { "GROUP_SE_SLOT" } },
        { sceneId = 70, sequences = { "BANK_SE_COIN" } },
      },
    },
  }
end

-- A recording image pool at the host boundary: borrows stay live until
-- released exactly once, and a scripted failure can refuse one path.
---@param failPath string?
---@return table pool
local function recordingPool(failPath)
  local nextToken, live, byPath = 0, {}, {}
  local released = 0
  local pool = { requests = {} }
  function pool:request(path)
    nextToken = nextToken + 1
    live[nextToken] = { path = path }
    byPath[path] = (byPath[path] or 0) + 1
    self.requests[#self.requests + 1] = path
    return nextToken
  end
  function pool:poll(token)
    local record = live[token]
    assert(record ~= nil, "unknown image request token")
    if failPath ~= nil and record.path == failPath then
      return "failed"
    end
    return "ready"
  end
  function pool:acquire(token)
    local record = live[token]
    assert(record ~= nil, "unknown image request token")
    live[token] = nil
    local image = {
      setFilter = function() end,
      setWrap = function() end,
      getWidth = function()
        return 48
      end,
      getHeight = function()
        return 32
      end,
    }
    return { _pool = pool, _released = false, path = record.path, image = image, width = 48, height = 32 }
  end
  function pool:release(lease)
    assert(lease ~= nil and lease._pool == pool, "image lease belongs to another pool")
    if lease._released then
      return false
    end
    lease._released = true
    released = released + 1
    return true
  end
  function pool:cancel(token)
    if live[token] == nil then
      return false
    end
    live[token] = nil
    return true
  end
  function pool._live()
    local count = 0
    for _ in pairs(live) do
      count = count + 1
    end
    return count
  end
  function pool._released()
    return released
  end
  function pool._byPath()
    return byPath
  end
  return pool
end

---@param manifest table
---@return table cacheFs
local function manifestCacheFs(manifest)
  return {
    read = function()
      return ""
    end,
    loadLua = function()
      return manifest
    end,
    exists = function()
      return true
    end,
  }
end

-- A scripted preparation lease behind the documented screen seam: each
-- prepare consumes the next step, releases count exactly once, and a
-- ready step commits a whole bundle carrying the synthetic manifest.
---@param script string[] "pending", "ready", or "failed" per prepare call
---@param harness table
---@return table lease
local function scriptedLease(script, harness)
  local calls, releases = 0, 0
  local lease = {
    prepare = function()
      calls = calls + 1
      local stepName = script[math.min(calls, #script)]
      if stepName == "failed" then
        return { kind = "failed", error = "fixture image pool failure" }
      end
      if stepName == "ready" then
        return {
          kind = "ready",
          assets = {
            manifest = harness.manifest,
            images = {},
            renderer = { drawPair = function() end },
            prompt = { release = function() end },
            text0 = {},
            text1 = {},
            text4 = {},
            window = {},
          },
        }
      end
      return { kind = "pending" }
    end,
    release = function()
      releases = releases + 1
      return nil
    end,
  }
  lease._releases = function()
    return releases
  end
  lease._calls = function()
    return calls
  end
  return lease
end

---@param name string
---@return table measurement
local function dualMeasurement(name)
  local topology = ScreenTopology.dualDisplay(
    { id = "world", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
    { id = "aux", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
  )
  return { width = 512, height = 384, topology = topology, pixelRatio = 1, signature = name }
end

---@param name string
---@param width integer
---@param height integer
---@param x integer
---@param y integer
---@return table measurement
local function singleMeasurement(name, width, height, x, y)
  local topology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = x, y = y, width = width, height = height },
    role = "world",
    touch = true,
  })
  return {
    width = (x or 0) + width,
    height = (y or 0) + height,
    topology = topology,
    pixelRatio = 1,
    signature = name,
  }
end

-- Recursive tolerant search over a detached projection: the first value
-- stored under any listed key, skipping board card arrays and cycles.
---@param root table
---@param keys table<string, boolean>
---@param skipCards boolean
---@return unknown value
local function findKey(root, keys, skipCards)
  local seen = {}
  local function visit(value, depth)
    if type(value) ~= "table" or depth > 4 or seen[value] then
      return nil
    end
    seen[value] = true
    for key, child in pairs(value) do
      if keys[key] then
        return child
      end
    end
    for key, child in pairs(value) do
      local skip = skipCards and (key == "cards" or key == "rows" or key == "cols")
      if type(child) == "table" and not skip then
        local found = visit(child, depth + 1)
        if found ~= nil then
          return found
        end
      end
    end
    return nil
  end
  return visit(root, 0)
end

---@param value unknown
---@return integer?
local function asMessageId(value)
  if type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 43 then
    return value
  end
  if type(value) == "string" then
    local digits = value:match("^(%d+)$")
    if digits ~= nil then
      return tonumber(digits)
    end
  end
  if type(value) == "table" then
    return asMessageId(value.id or value.messageId or value.msgId or value.message or value.msg)
  end
  return nil
end

---@param root table
---@return integer?
local function currentMessageId(root)
  if type(root) ~= "table" then
    return nil
  end
  local keys = {
    messageId = true,
    currentMessage = true,
    currentMessageId = true,
    message = true,
    msgId = true,
    msg = true,
    textMessageId = true,
  }
  local value = findKey(root, keys, true)
  local id = asMessageId(value)
  if id ~= nil then
    return id
  end
  local text = findKey(root, { text = true }, true)
  return asMessageId(text)
end

---@param value unknown
---@return integer|string?
local function normalizeFocusValue(value)
  if type(value) == "number" and value % 1 == 0 then
    if value >= 0 and value <= 24 then
      return value
    end
    if value == 25 then
      return "memo"
    end
    if value == 26 then
      return "quit"
    end
    return nil
  end
  if type(value) == "string" then
    local lowered = value:lower()
    if lowered:find("memo", 1, true) ~= nil then
      return "memo"
    end
    if lowered:find("quit", 1, true) ~= nil then
      return "quit"
    end
    local card = lowered:match("^card(%d+)$") or lowered:match("^grid(%d+)$")
    if card ~= nil then
      return tonumber(card)
    end
    local digits = lowered:match("^(%d+)$")
    if digits ~= nil then
      return normalizeFocusValue(tonumber(digits))
    end
    return nil
  end
  if type(value) == "table" then
    local inner = normalizeFocusValue(value.cardId or value.card or value.id or value.index)
    if inner ~= nil then
      return inner
    end
    return normalizeFocusValue(value.kind or value.type or value.name)
  end
  return nil
end

---@param root table
---@return integer|string?
local function focusOf(root)
  local keys = {
    focus = true,
    focused = true,
    focusedCard = true,
    focusCard = true,
    selectedCard = true,
    selected = true,
    cursor = true,
    cursorCard = true,
    gridFocus = true,
    cardFocus = true,
    currentCard = true,
  }
  local value = findKey(root, keys, true)
  return normalizeFocusValue(value)
end

---@param root table
---@return integer?
local function memoSelectorOf(root)
  local keys = {
    memoFocus = true,
    memoCursor = true,
    memoButton = true,
    memoButtonId = true,
    memoButtonID = true,
    flagFocus = true,
    selectedFlag = true,
    memoIndex = true,
  }
  local value = findKey(root, keys, true)
  if type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 4 then
    return value
  end
  if type(value) == "string" then
    local names = { voltorb = 0, one = 1, two = 2, three = 3, exit = 4 }
    return names[value:lower()]
  end
  return nil
end

---@param root table
---@return boolean
local function memoFocusedOf(root)
  local value = findKey(
    root,
    { memoFocused = true, memoSelectorActive = true, selectorActive = true, flagSelectorActive = true },
    true
  )
  return value == true
end

---@param root table
---@return boolean?
local function memoOpenOf(root)
  local value = findKey(root, { memoOpen = true, memoVisible = true, panelOpen = true, memoPanelOpen = true }, true)
  if type(value) == "boolean" then
    return value
  end
  if memoFocusedOf(root) then
    return true
  end
  return nil
end

---@param root table
---@return table?
local function cardsOf(root)
  if type(root) ~= "table" then
    return nil
  end
  if type(root.cards) == "table" then
    return root.cards
  end
  if type(root.board) == "table" and type(root.board.cards) == "table" then
    return root.board.cards
  end
  if type(root.round) == "table" and type(root.round.cards) == "table" then
    return root.round.cards
  end
  return nil
end

---@param root table
---@param cardId integer
---@return table?
local function cardOf(root, cardId)
  local cards = cardsOf(root)
  if cards == nil then
    return nil
  end
  local card = cards[cardId + 1] or cards[cardId]
  if type(card) == "table" then
    return card
  end
  return nil
end

---@param card table
---@return table<string, boolean> flags
local function memoFlagsOf(card)
  local flags = { voltorb = false, one = false, two = false, three = false }
  if type(card) ~= "table" then
    return flags
  end
  local memo = card.memo
  if type(memo) == "table" then
    for key, value in pairs(memo) do
      if type(key) == "string" and value == true and flags[key] ~= nil then
        flags[key] = true
      elseif type(value) == "string" and flags[value] ~= nil then
        flags[value] = true
      end
    end
  elseif type(memo) == "number" then
    flags.voltorb = memo % 2 >= 1
    flags.one = math.floor(memo / 2) % 2 == 1
    flags.two = math.floor(memo / 4) % 2 == 1
    flags.three = math.floor(memo / 8) % 2 == 1
  end
  return flags
end

---@param root table
---@return integer?
local function payoutDisplayOf(root)
  local value =
    findKey(root, { payoutDisplay = true, displayedPayout = true, displayPayout = true, payoutShown = true }, true)
  if type(value) == "number" then
    return value
  end
  return nil
end

---@param root table
---@return integer?
local function totalDisplayOf(root)
  local value = findKey(
    root,
    { totalDisplay = true, displayedCoins = true, displayCoins = true, coinsDisplay = true, balanceDisplay = true },
    true
  )
  if type(value) == "number" then
    return value
  end
  return nil
end

---@param value unknown
---@return string?
local function normalizeArt(value)
  if type(value) == "number" then
    if value == 119 then
      return "backAngle"
    end
    if value == 26 then
      return "edge"
    end
    if value == 23 then
      return "back"
    end
    if value >= 0 and value <= 3 then
      return ({ "backAngle", "edge", "faceAngle", "front" })[value + 1]
    end
    return "front"
  end
  if type(value) == "string" then
    local lowered = value:lower()
    if lowered:find("backangle", 1, true) ~= nil or lowered:find("back_angle", 1, true) ~= nil then
      return "backAngle"
    end
    if lowered:find("faceangle", 1, true) ~= nil or lowered:find("face_angle", 1, true) ~= nil then
      return "faceAngle"
    end
    if lowered:find("edge", 1, true) ~= nil then
      return "edge"
    end
    if lowered:find("front", 1, true) ~= nil then
      return "front"
    end
    if lowered:find("back", 1, true) ~= nil or lowered:find("down", 1, true) ~= nil then
      return "back"
    end
    if lowered:find("face", 1, true) ~= nil or lowered:find("angle", 1, true) ~= nil then
      return "faceAngle"
    end
  end
  return nil
end

---@param card table?
---@return string?
local function cardArtOf(card)
  if type(card) ~= "table" then
    return nil
  end
  local value = card.art
    or card.stage
    or card.flipStage
    or card.tile
    or card.displayState
    or card.faceState
    or card.kind
  local art = normalizeArt(value)
  if art ~= nil then
    return art
  end
  if card.flipped == true or card.face ~= nil then
    return "front"
  end
  return "back"
end

---@param root table
---@param cardId integer
---@return integer? stage zero-based flip stage
local function flipStageOf(root, cardId)
  local keys = { flipStage = true, stage = true, step = true, phaseStep = true }
  local anim =
    findKey(root, { flip = true, flipAnim = true, cardFlip = true, flipAnimation = true, animation = true }, true)
  if type(anim) == "table" then
    local stageValue = anim.stage or anim.step or anim.phase or anim.index
    local art = normalizeArt(stageValue)
    if art ~= nil then
      local order = { backAngle = 0, edge = 1, faceAngle = 2, front = 3 }
      return order[art]
    end
  end
  local direct = findKey(root, keys, true)
  local directArt = normalizeArt(direct)
  if directArt ~= nil and (directArt == "backAngle" or directArt == "edge" or directArt == "faceAngle") then
    local order = { backAngle = 0, edge = 1, faceAngle = 2, front = 3 }
    return order[directArt]
  end
  local art = cardArtOf(cardOf(root, cardId))
  if art == "backAngle" or art == "edge" or art == "faceAngle" then
    local order = { backAngle = 0, edge = 1, faceAngle = 2, front = 3 }
    return order[art]
  end
  return nil
end

---@param root table
---@return integer[] message ids
local function menuOptionsOf(root)
  local options = { 17, 18, 19, 21, 22, 23, 24 }
  local found = {}
  local function collect(list)
    if type(list) ~= "table" then
      return
    end
    for _, entry in ipairs(list) do
      local id = asMessageId(entry)
      if id ~= nil then
        found[#found + 1] = id
      end
    end
  end
  collect(findKey(root, { options = true, menuItems = true, items = true }, true))
  if #found == 0 then
    return {}
  end
  for _, id in ipairs(found) do
    local known = false
    for _, option in ipairs(options) do
      if option == id then
        known = true
        break
      end
    end
    if not known then
      return {}
    end
  end
  return found
end

---@param root table
---@return string?
local function promptSelectedOf(root)
  local value = findKey(root, { selected = true, selection = true }, true)
  -- The board focus also answers to "selected"; only the prompt subtree
  -- is authoritative when present.
  local prompt = findKey(root, { prompt = true, yesNo = true, choice = true, confirm = true }, true)
  if type(prompt) == "table" then
    value = prompt.selected or prompt.selection or prompt.cursor
  end
  if value == "yes" or value == "no" then
    return value
  end
  if value == 0 then
    return "yes"
  end
  if value == 1 then
    return "no"
  end
  return nil
end

---@param root table
---@return boolean board play accepts a fresh command
local function boardReady(root)
  if type(root) ~= "table" then
    return false
  end
  local focus = focusOf(root)
  if type(focus) ~= "number" then
    return false
  end
  if flipStageOf(root, focus) ~= nil then
    return false
  end
  if memoFocusedOf(root) then
    return false
  end
  local message = currentMessageId(root)
  if message == 29 or message == 30 or message == 31 or message == 32 then
    return false
  end
  if promptSelectedOf(root) ~= nil then
    -- A prompt selection projection only counts while a prompt table is
    -- present in the view.
    local prompt = findKey(root, { prompt = true, yesNo = true, choice = true }, true)
    if type(prompt) == "table" and prompt.active ~= false then
      return false
    end
  end
  return true
end

---@param root table
---@return string concise diagnostic summary
local function viewSummary(root)
  if type(root) ~= "table" then
    return "no view"
  end
  return "message="
    .. tostring(currentMessageId(root))
    .. " focus="
    .. tostring(focusOf(root))
    .. " memoOpen="
    .. tostring(memoOpenOf(root))
    .. " selector="
    .. tostring(memoSelectorOf(root))
    .. " payoutDisplay="
    .. tostring(payoutDisplayOf(root))
end

-- One independent open: a real model on a scripted draw stream, a live
-- profile, recording score and cue ledgers, one controller, one lease,
-- and one screen stepped only through its fixed-tick surface.
---@param opts table { coins, script, failPath, realResources }
---@return table harness
local function openHarness(opts)
  opts = opts or {}
  local harness = {
    tick = 0,
    cues = {},
    statsEvents = {},
    messagesLog = {},
    manifest = syntheticManifest(),
    measurement = dualMeasurement("voltorb-test-dual"),
  }
  local stream = drawStream()
  harness.stream = stream
  stream.beginRound(opts.selection or 0)
  harness.profile = liveProfile(opts.coins or 100)

  local function recordCue(name)
    harness.cues[#harness.cues + 1] = { tick = harness.tick, name = name }
  end
  harness.recordCue = recordCue
  local function cueEffect(sequence)
    recordCue("effect:" .. tostring(sequence))
  end
  harness.cueEffect = cueEffect

  local audio = setmetatable({
    play = function(_, sequence)
      recordCue("play:" .. tostring(sequence))
    end,
  }, {
    __index = function(_, key)
      return function(_, ...)
        local parts = { tostring(key) }
        for _, arg in ipairs({ ... }) do
          parts[#parts + 1] = tostring(arg)
        end
        recordCue(table.concat(parts, ":"))
      end
    end,
  })
  harness.audio = audio

  local stats = setmetatable({
    awardScriptScoreEvent = function(self, eventId)
      harness.statsEvents[#harness.statsEvents + 1] = eventId
      return true
    end,
  }, {
    __index = function(_, key)
      return function(...)
        recordCue("stats:" .. tostring(key))
        return true
      end
    end,
  })
  harness.stats = stats

  local textFake = setmetatable({}, {
    __index = function()
      return function()
        return true
      end
    end,
  })

  local function draw(label)
    return stream.draw(label)
  end
  harness.draw = draw
  harness.model = VoltorbFlip.new(draw)

  local messages = {}
  for messageId = 0, 43 do
    messages[messageId] = { { kind = "glyph", code = 65, text = "A" } }
  end

  local Controller = controllerModule()
  harness.controller = Controller.new({
    model = harness.model,
    draw = draw,
    profile = harness.profile,
    gameStats = stats,
    effect = cueEffect,
    messages = messages,
    promptShape = promptShape(),
    uiManifest = promptUiManifest(),
    text = textFake,
    options = harness.profile.options,
    observe = function()
      return nil
    end,
  })

  if opts.realResources == true then
    local Resources = resourcesModule()
    harness.pool = recordingPool(opts.failPath)
    local derived = {
      requestVoltorbFlip = function()
        harness.derivedRequests = (harness.derivedRequests or 0) + 1
        return true
      end,
    }
    harness.derived = derived
    local owner = Resources.new({
      cacheFs = manifestCacheFs(harness.manifest),
      graphics = love and love.graphics or nil,
      imagePool = harness.pool,
      derivedAssets = derived,
      uiManifest = promptUiManifest(),
      text0 = {},
      text1 = {},
      text4 = {},
      window = {},
      promptShape = promptShape(),
      effect = cueEffect,
      audio = audio,
    })
    harness.owner = owner
    harness.lease = owner:acquire()
  else
    harness.lease = scriptedLease(opts.script or { "ready" }, harness)
  end

  local measureDisplay = function()
    return harness.measurement
  end
  harness.measureDisplay = measureDisplay
  local Screen = screenModule()
  harness.screen = Screen.new({
    controller = harness.controller,
    lease = harness.lease,
    measureDisplay = measureDisplay,
    effect = cueEffect,
    overrides = {},
  })
  return harness
end

---@param harness table
---@param events table[]?
local function step(harness, events)
  harness.tick = harness.tick + 1
  harness.screen:updateFixed(events or {})
  local message = currentMessageId(harness:view())
  if message ~= nil and harness.messagesLog[#harness.messagesLog] ~= message then
    harness.messagesLog[#harness.messagesLog + 1] = message
  end
end

---@param harness table
---@return table status
local function harnessStatus(harness)
  return harness.screen:status()
end

---@param harness table
---@return table view
local function harnessView(harness)
  local status = harness.screen:status()
  if type(status) == "table" and type(status.view) == "table" then
    return status.view
  end
  return status
end

-- Harness methods are attached after construction so the extraction
-- helpers above stay plain functions over detached projections.
local function attach(harness)
  harness.status = function(self)
    return harnessStatus(self)
  end
  harness.view = function(self)
    return harnessView(self)
  end
  harness.step = function(self, events)
    step(self, events)
  end
  return harness
end

---@param harness table
---@param budget integer
---@param label string
---@param predicate fun(view: table, status: table): boolean
---@return table view
local function advanceUntil(harness, predicate, budget, label)
  attach(harness)
  for _ = 1, budget do
    local view = harness:view()
    local status = harness:status()
    if predicate(view, status) then
      return view
    end
    step(harness, {})
  end
  local view = harness:view()
  Assert.isTrue(predicate(view, harness:status()), label .. " (last: " .. viewSummary(view) .. ")")
  return view
end

---@param harness table
---@param events table[]
local function send(harness, events)
  attach(harness)
  step(harness, events)
end

---@param harness table
local function confirmPress(harness)
  send(harness, { { type = "confirm" } })
end

---@param harness table
local function cancelPress(harness)
  send(harness, { { type = "cancel" } })
end

---@param harness table
local function xPress(harness)
  send(harness, { { type = "button", button = "x" } })
end

---@param harness table
---@param direction string
local function navigatePress(harness, direction)
  send(harness, { { type = "navigate", direction = direction } })
end

---@param harness table
---@return table? plan
local function getPlan(harness)
  local screen = harness.screen
  if type(screen.presentationPlan) == "function" then
    local ok, plan = pcall(screen.presentationPlan, screen)
    if ok and type(plan) == "table" then
      return plan
    end
    local okAgain, planAgain = pcall(screen.presentationPlan, screen, false)
    if okAgain and type(planAgain) == "table" then
      return planAgain
    end
  end
  local status = harness:status()
  if type(status) == "table" and type(status.presentation) == "table" then
    return status.presentation
  end
  if type(status) == "table" and type(status.plan) == "table" then
    return status.plan
  end
  return nil
end

---@param harness table
---@return table placement interactive pane placement
local function interactivePlacement(harness)
  local plan = getPlan(harness)
  Assert.notNil(plan, "the ready screen publishes a presentation plan")
  assert(plan ~= nil, "plan asserted above")
  local panes = plan.panes
  Assert.isTrue(type(panes) == "table" and #panes > 0, "the published plan carries panes")
  assert(panes ~= nil, "panes asserted above")
  -- The information pane is never interactive; the board pane is the
  -- interactive one, found by its plan flag rather than by position.
  for index = #panes, 1, -1 do
    if panes[index].interactive == true then
      return panes[index].placement
    end
  end
  Assert.isTrue(false, "the published plan carries an interactive board pane")
  return nil --[[@as table]]
end

---@param harness table
---@param nativeX number
---@param nativeY number
---@return number hostX, number hostY
local function hostPoint(harness, nativeX, nativeY)
  local placement = interactivePlacement(harness)
  return LayoutGeometry.logicalToHost(placement, nativeX, nativeY)
end

---@param harness table
---@param x number host coordinate
---@param y number host coordinate
---@param pointerId integer?
local function pointerDown(harness, x, y, pointerId)
  send(harness, { { type = "pointer_down", x = x, y = y, pointerId = pointerId or 7 } })
end

---@param harness table
---@param x number native board coordinate
---@param y number native board coordinate
local function touchNative(harness, x, y)
  local hostX, hostY = hostPoint(harness, x, y)
  pointerDown(harness, hostX, hostY)
end

---@param cardId integer
---@return number native center x, number native center y
local function cardCenter(cardId)
  local col = cardId % 5
  local row = math.floor(cardId / 5)
  return 8 + 32 * col + 12, 8 + 32 * row + 12
end

---@param harness table
---@param cardId integer
local function touchCard(harness, cardId)
  local x, y = cardCenter(cardId)
  touchNative(harness, x, y)
end

---@param harness table
---@param predicate fun(view: table, status: table): boolean
---@param budget integer
---@param label string
---@return table view
local function waitFor(harness, predicate, budget, label)
  return advanceUntil(harness, predicate, budget, label)
end

---@param harness table
---@param messageId integer
---@param label string
---@return table view
local function waitMessage(harness, messageId, label)
  return waitFor(harness, function(view)
    return currentMessageId(view) == messageId
  end, 4000, label)
end

---@param harness table
---@param ids integer[]
---@param label string
---@return table view
local function waitMenu(harness, ids, label)
  return waitFor(harness, function(view)
    local options = menuOptionsOf(view)
    if #options ~= #ids then
      return false
    end
    for index, id in ipairs(ids) do
      if options[index] ~= id then
        return false
      end
    end
    return true
  end, 4000, label)
end

-- Presses acknowledgement again whenever the board has not settled back
-- into interactive play: a press skips counting, the next distinct
-- press acknowledges, and presses during animation are locked out.
---@param harness table
---@param label string
local function settleBoard(harness, label)
  attach(harness)
  for _ = 1, 1200 do
    local view = harness:view()
    if boardReady(view) then
      return view
    end
    if _ % 12 == 0 then
      confirmPress(harness)
    else
      step(harness, {})
    end
  end
  local view = harness:view()
  Assert.isTrue(boardReady(view), label .. " (last: " .. viewSummary(view) .. ")")
  return view
end

---@param harness table
---@param cardId integer
---@param label string
---@return table view
local function flipByTouch(harness, cardId, label)
  touchCard(harness, cardId)
  confirmPress(harness)
  return settleBoard(harness, label)
end

---@param harness table
---@param symbolPart string
---@param since integer?
---@return integer count
local function cueCount(harness, symbolPart, since)
  local found = 0
  for index, cue in ipairs(harness.cues) do
    if (since == nil or index > since) and cue.name:find(symbolPart, 1, true) ~= nil then
      found = found + 1
    end
  end
  return found
end

---@param harness table
---@return integer mark
local function cueMark(harness)
  return #harness.cues
end

---@param harness table
---@param messageId integer
---@param since integer
---@return boolean
local function messageSeenSince(harness, messageId, since)
  for index = since, #harness.messagesLog do
    if harness.messagesLog[index] == messageId then
      return true
    end
  end
  return false
end

---@param harness table
---@param label string
---@return table result
local function takeClosedResult(harness, label)
  attach(harness)
  for _ = 1, 3000 do
    local result = harness.screen:takeResult()
    if type(result) == "table" then
      Assert.equal(result.kind, "closed", label .. ": the terminal result is the closed kind")
      Assert.isNil(harness.screen:takeResult(), label .. ": the closed result publishes exactly once")
      return result
    end
    step(harness, {})
  end
  Assert.isTrue(false, label .. ": the exit fade publishes the closed result")
  return {} --[[@as table]]
end

---@param harness table
---@param label string
---@return table view at the main menu
local function enterMainMenu(harness, label)
  return waitMenu(harness, { 17, 18, 19 }, label)
end

---@param harness table
---@param label string
---@return table view playing the opening board
local function enterBoard(harness, label)
  enterMainMenu(harness, label .. ": the main menu opens")
  confirmPress(harness)
  return waitFor(harness, function(view)
    return focusOf(view) == 0 and cardOf(view, 0) ~= nil
  end, 2000, label .. ": play opens the board on the first card")
end

---@param root table
---@return boolean every card presently shows a face
local function allFacesShown(root)
  for cardId = 0, 24 do
    local card = cardOf(root, cardId)
    if card == nil or (card.face == nil and cardArtOf(card) ~= "front") then
      return false
    end
  end
  return true
end

-- Drives a finished round through its terminal reveal and column clear
-- back to whichever gate follows: the main menu or the full-wallet exit.
---@param harness table
---@param label string
---@return table view
local function revealAndClear(harness, label)
  waitFor(harness, allFacesShown, 2000, label .. ": every hidden face is revealed at the terminal")
  for cardId = 0, 24 do
    Assert.deepEqual(
      memoFlagsOf(cardOf(harness:view(), cardId)),
      { voltorb = false, one = false, two = false, three = false },
      label .. ": the terminal reveal clears memo paint on card " .. cardId
    )
  end
  confirmPress(harness)
  return waitFor(harness, function(view)
    local message = currentMessageId(view)
    if message == 14 or message == 15 or message == 16 then
      return true
    end
    return #menuOptionsOf(view) > 0
  end, 4000, label .. ": the cleared board reaches the next gate")
end

-- Entry, menus, tutorials, and the full-wallet gate: one board is
-- generated before the first main menu, tutorials change nothing, and
-- quitting before play settles nothing.
function T.tests.main_menu_tutorials_and_full_wallet_gate_the_first_board()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  local view = enterMainMenu(harness, "entry reaches the main menu")
  Assert.equal(currentMessageId(view), 15, "the first main menu prints its opening message")
  Assert.equal(harness.stream.count, 11, "one board is generated before the main menu")
  Assert.equal(
    harness.stream.labels[1],
    "voltorb_flip.board_selection",
    "board generation starts with its selection draw"
  )
  Assert.deepEqual(harness.statsEvents, { 6 }, "successful initialization awards the flip score event once")
  Assert.isTrue(
    cueCount(harness, "70") + cueCount(harness, "0x46") + cueCount(harness, "BANK_SE_COIN") >= 1,
    "entry begins the coin scene music"
  )
  Assert.equal(harness.profile.coins, 100, "entry moves no coins")

  -- Game Info and its three tutorials, each returning to Game Info.
  navigatePress(harness, "down")
  confirmPress(harness)
  waitMenu(harness, { 21, 22, 23, 24 }, "Game Info lists its four choices")
  Assert.equal(currentMessageId(harness:view()), 20, "Game Info prints its heading message")

  local function acknowledgeUntil(targetMessage, label)
    for _ = 1, 6000 do
      if currentMessageId(harness:view()) == targetMessage then
        return
      end
      if _ % 40 == 0 then
        confirmPress(harness)
      else
        step(harness, {})
      end
    end
    Assert.isTrue(false, label .. " (last: " .. viewSummary(harness:view()) .. ")")
  end

  -- The tutorial information screens and their painted labels are the
  -- visual gate; the component contract proves the message flow, the
  -- return to Game Info, and the untouched draw and coin ledgers.
  local function visitTutorial(downs, messageId, label)
    for _ = 1, downs do
      navigatePress(harness, "down")
    end
    confirmPress(harness)
    waitMessage(harness, messageId, label .. ": its long message prints")
    acknowledgeUntil(20, label .. ": acknowledgement returns to Game Info")
    waitMenu(harness, { 21, 22, 23, 24 }, label .. ": acknowledgement returns to Game Info, not the main menu")
  end

  visitTutorial(0, 25, "How to Play")
  visitTutorial(1, 26, "Hint")
  visitTutorial(2, 27, "About Memos")
  Assert.equal(harness.stream.count, 11, "tutorials draw no board and no random values")
  Assert.equal(harness.profile.coins, 100, "tutorials move no coins")
  Assert.deepEqual(harness.statsEvents, { 6 }, "tutorials award no further score")

  navigatePress(harness, "down")
  navigatePress(harness, "down")
  navigatePress(harness, "down")
  confirmPress(harness)
  local backAtMain = enterMainMenu(harness, "Return from Game Info reaches the main menu")
  Assert.equal(currentMessageId(backAtMain), 15, "the first main menu message repeats before any round is played")
  Assert.equal(harness.stream.count, 11, "returning from Game Info generates no new board")

  -- Quit before play from the main menu settles nothing.
  navigatePress(harness, "down")
  navigatePress(harness, "down")
  confirmPress(harness)
  takeClosedResult(harness, "quitting before play")
  Assert.equal(harness.profile.coins, 100, "quitting before play settles no board")
  Assert.equal(harness.stream.count, 11, "quitting before play draws nothing more")
  harness.screen:dispose()
  harness.screen:dispose()

  -- B at the main menu is the Quit choice.
  local quitByCancel = openHarness({ coins = 100 })
  attach(quitByCancel)
  enterMainMenu(quitByCancel, "cancel journey entry")
  cancelPress(quitByCancel)
  takeClosedResult(quitByCancel, "B at the main menu")
  Assert.equal(quitByCancel.profile.coins, 100, "B at the main menu settles nothing")
  Assert.equal(quitByCancel.stream.count, 11, "B at the main menu draws nothing more")
  quitByCancel.screen:dispose()

  -- A full wallet gates entry: the refusal message prints, no board is
  -- generated, and the initialized launch still awards its one score.
  local full = openHarness({ coins = 50000 })
  attach(full)
  waitMessage(full, 14, "a full wallet prints its refusal")
  Assert.equal(full.stream.count, 0, "a full wallet generates no board")
  Assert.deepEqual(full.statsEvents, { 6 }, "a full-wallet launch still initializes its score once")
  takeClosedResult(full, "full wallet exit")
  Assert.equal(full.profile.coins, 50000, "a full wallet stays untouched")
  full.screen:dispose()
end

-- The source focus graph, touch and button memo routing, independent
-- marks, invalid-card feedback, and the memo submode keys.
function T.tests.board_focus_touch_and_memo_controls_follow_the_source_graph()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "board entry")
  Assert.equal(focusOf(harness:view()), 0, "board play starts focused on the first card")
  Assert.equal(payoutDisplayOf(harness:view()) or 0, 0, "board play starts with no displayed payout")

  local function expectFocusAfter(direction, want, label)
    navigatePress(harness, direction)
    local view = harness:view()
    Assert.equal(focusOf(view), want, label)
  end

  -- The authored graph: rows wrap in their column and the side controls
  -- answer only from their own rows. 25 is Open Memo, 26 is Quit.
  expectFocusAfter("up", 20, "up from the first row wraps within its column")
  expectFocusAfter("up", 15, "up again climbs the same column")
  expectFocusAfter("down", 20, "down returns within the column")
  expectFocusAfter("right", 21, "right moves to the adjacent card")
  expectFocusAfter("left", 20, "left returns to the adjacent card")
  expectFocusAfter("left", "quit", "left from the last row first column reaches Quit")
  expectFocusAfter("up", "memo", "up from Quit reaches Open Memo")
  expectFocusAfter("down", "quit", "down from Open Memo reaches Quit")
  expectFocusAfter("up", "memo", "up from Quit reaches Open Memo again")
  expectFocusAfter("left", 24, "left from Open Memo restores the remembered last row at its last column")
  expectFocusAfter("right", "quit", "right from the last row last column reaches Quit")
  expectFocusAfter("left", 24, "left from Quit restores the remembered last row at its last column")
  expectFocusAfter("up", 19, "up climbs within the last column")
  expectFocusAfter("right", "quit", "right from the fourth row last column reaches Quit")
  expectFocusAfter("up", "memo", "up from Quit reaches Open Memo")
  expectFocusAfter("right", 15, "right from Open Memo restores the remembered row at its first column")
  expectFocusAfter("up", 10, "up climbs to the third row")
  expectFocusAfter("left", "memo", "left from the third row first column reaches Open Memo")
  expectFocusAfter("down", "quit", "down from Open Memo reaches Quit")
  expectFocusAfter("right", 10, "right from Quit restores the remembered third row at its first column")
  expectFocusAfter("right", 11, "right resumes across the row")
  expectFocusAfter("right", 12, "right continues across the row")
  expectFocusAfter("right", 13, "right continues across the row")
  expectFocusAfter("right", 14, "right reaches the last column")
  expectFocusAfter("right", "memo", "right from the third row last column reaches Open Memo")
  expectFocusAfter("left", 14, "left from Open Memo restores the remembered third row at its last column")
  expectFocusAfter("right", "memo", "right returns focus to Open Memo")
  xPress(harness)
  Assert.equal(focusOf(harness:view()), 0, "X from a side control resets focus to the first card")

  -- Dead touches activate nothing in gaps, in the hint strip, or on
  -- the information pane. Touching a card flips it in plain board
  -- play; only memo touch play turns a card touch into a selection.
  local drawsBefore = harness.stream.count
  touchNative(harness, 36, 20)
  Assert.equal(focusOf(harness:view()), 0, "touching the gap between cards activates nothing")
  touchNative(harness, 168, 20)
  Assert.equal(focusOf(harness:view()), 0, "touching the hint strip activates nothing")
  local infoPlacement = nil
  local plan = getPlan(harness)
  assert(plan ~= nil and plan.panes ~= nil, "the plan carries its panes")
  for _, pane in ipairs(plan.panes) do
    if pane.interactive ~= true then
      infoPlacement = pane.placement
    end
  end
  Assert.notNil(infoPlacement, "the plan carries the information pane")
  assert(infoPlacement ~= nil, "information placement asserted above")
  local infoX, infoY = LayoutGeometry.logicalToHost(infoPlacement, 128, 96)
  pointerDown(harness, infoX, infoY)
  Assert.equal(focusOf(harness:view()), 0, "touching the information pane activates nothing on the board")
  Assert.equal(harness.stream.count, drawsBefore, "dead touches draw nothing")

  -- Touch memo mode: flag touches toggle independently on the selected
  -- card, and touching another card only moves the selection.
  touchNative(harness, 224, 40)
  Assert.isTrue(memoOpenOf(harness:view()) == true, "touching Open Memo opens the panel")
  touchCard(harness, 7)
  Assert.equal(focusOf(harness:view()), 7, "touching a card in memo mode selects it")
  Assert.isNil(cardOf(harness:view(), 7).face, "touching a card in memo mode flips nothing")
  local upX, upY = hostPoint(harness, 84, 84)
  send(harness, { { type = "pointer_up", x = upX, y = upY, pointerId = 7 } })
  Assert.isNil(cardOf(harness:view(), 7).face, "releasing over the touched card flips nothing")
  local cuesBefore = cueMark(harness)
  touchNative(harness, 212, 92)
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 7)).voltorb, "the voltorb flag touch marks the selected card")
  Assert.isTrue(cueCount(harness, "SEQ_SE_DP_BOX01", cuesBefore) >= 1, "a valid mark plays its source cue")
  touchNative(harness, 212, 92)
  Assert.isFalse(memoFlagsOf(cardOf(harness:view(), 7)).voltorb, "touching the flag again clears only that mark")
  touchNative(harness, 212, 116)
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 7)).two, "the two flag toggles independently")
  Assert.isNil(cardOf(harness:view(), 7).face, "memo work never flips a card")
  touchCard(harness, 9)
  Assert.equal(focusOf(harness:view()), 9, "touching another card in memo mode only selects it")
  Assert.isTrue(memoOpenOf(harness:view()) == true, "selecting another card keeps the panel open")
  touchNative(harness, 236, 92)
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 9)).one, "the one flag marks the newly selected card")
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 7)).two, "marks on the earlier card survive selection changes")

  -- The dedicated flag selector: movement clamps and remembers, a flag
  -- confirm toggles in place, and B leaves the selector without
  -- closing the panel.
  confirmPress(harness)
  Assert.isTrue(memoFocusedOf(harness:view()), "confirm in memo mode opens the flag selector")
  Assert.equal(memoSelectorOf(harness:view()), 0, "the flag selector starts on the voltorb flag")
  navigatePress(harness, "right")
  Assert.equal(memoSelectorOf(harness:view()), 1, "right steps the flag selector")
  navigatePress(harness, "down")
  Assert.equal(memoSelectorOf(harness:view()), 3, "down jumps two flags in the selector")
  navigatePress(harness, "left")
  Assert.equal(memoSelectorOf(harness:view()), 2, "left steps back in the selector")
  navigatePress(harness, "up")
  Assert.equal(memoSelectorOf(harness:view()), 0, "up jumps two flags in the selector")
  navigatePress(harness, "down")
  Assert.equal(memoSelectorOf(harness:view()), 2, "down returns to the two flag")
  navigatePress(harness, "down")
  Assert.equal(memoSelectorOf(harness:view()), 4, "down from the two flag reaches the selector exit")
  navigatePress(harness, "up")
  Assert.equal(memoSelectorOf(harness:view()), 2, "up from the exit restores the remembered lower flag")
  navigatePress(harness, "left")
  Assert.equal(memoSelectorOf(harness:view()), 1, "left steps to the one flag")
  confirmPress(harness)
  Assert.isFalse(memoFlagsOf(cardOf(harness:view(), 9)).one, "confirming a flag in the selector toggles it")
  Assert.isTrue(memoFocusedOf(harness:view()), "toggling from the selector stays in the selector")
  cancelPress(harness)
  Assert.isFalse(memoFocusedOf(harness:view()), "B leaves the flag selector")
  Assert.isTrue(memoOpenOf(harness:view()) == true, "B from the selector keeps the memo panel open")
  Assert.equal(focusOf(harness:view()), 9, "leaving the selector returns to the selected card")
  touchNative(harness, 224, 176)
  waitMessage(harness, 37, "touching Quit in memo play opens the empty-payout confirmation")
  cancelPress(harness)
  settleBoard(harness, "answering No in memo play restores the panel")
  Assert.isTrue(memoOpenOf(harness:view()) == true, "answering No from memo play returns to the open panel")
  Assert.equal(focusOf(harness:view()), 9, "answering No from memo play keeps the selected card")
  xPress(harness)
  Assert.isTrue(memoOpenOf(harness:view()) == false, "X closes the memo panel")
  Assert.equal(harness.stream.count, drawsBefore, "memo work draws nothing")

  -- B from open memo touch play closes the panel; B from plain board
  -- play opens the quit confirmation and its No restores play.
  touchNative(harness, 224, 40)
  Assert.isTrue(memoOpenOf(harness:view()) == true, "the panel reopens by touch")
  cancelPress(harness)
  Assert.isTrue(memoOpenOf(harness:view()) == false, "B from open memo play closes the panel")
  cancelPress(harness)
  waitMessage(harness, 37, "B from board play opens the empty-payout quit confirmation")
  cancelPress(harness)
  settleBoard(harness, "declining the quit restores board play")
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 7)).two, "board play resumes with its marks intact")

  -- A revealed card refuses flips and marks with the error cue.
  flipByTouch(harness, 7, "flipping the marked card")
  Assert.equal(cardOf(harness:view(), 7).face, 2, "the flipped card shows its face")
  local refusedAt = cueMark(harness)
  local drawsAtRefusal = harness.stream.count
  confirmPress(harness)
  step(harness, {})
  Assert.isTrue(cueCount(harness, "SEQ_SE_DP_BOX03", refusedAt) >= 1, "confirming a revealed card plays the error cue")
  Assert.equal(harness.stream.count, drawsAtRefusal, "a refused flip draws nothing")
  touchNative(harness, 224, 40)
  local markAt = cueMark(harness)
  touchNative(harness, 236, 92)
  Assert.isTrue(cueCount(harness, "SEQ_SE_DP_BOX03", markAt) >= 1, "marking a revealed card plays the error cue")
  Assert.deepEqual(
    memoFlagsOf(cardOf(harness:view(), 7)),
    { voltorb = false, one = false, two = false, three = false },
    "a flip clears the card marks and refused marks stay clear"
  )
  Assert.equal(harness.stream.count, drawsAtRefusal, "refused memo work draws nothing")
  harness.screen:dispose()
end

-- Flip timing and suspense draws, payout counting with its skip and
-- acknowledge, a loss with zero settlement, the terminal reveal and
-- column clear, and a win with its atomic award and level advance.
function T.tests.flip_counts_loss_and_win_follow_the_source_timing()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "loss journey entry")

  -- Mark the first card before flipping it: the reveal clears its memo.
  touchNative(harness, 224, 40)
  touchCard(harness, 6)
  touchNative(harness, 236, 92)
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 6)).one, "setup marks the card to flip")
  touchNative(harness, 224, 40)
  Assert.isTrue(memoOpenOf(harness:view()) == false, "setup closes the panel before play")

  -- Flip stages advance on the source frame pattern: stages appear in
  -- order, one idle tick sits between the edge and the first face, and
  -- the model flip commits exactly at that first face stage.
  local flipAt = cueMark(harness)
  local drawsBefore = harness.stream.count
  confirmPress(harness)
  local stageTicks, flippedTick, sampledStages = {}, nil, {}
  for tickIndex = 1, 14 do
    step(harness, {})
    local view = harness:view()
    local stage = flipStageOf(view, 6)
    local card = cardOf(view, 6)
    if stage ~= nil and stageTicks[stage] == nil then
      stageTicks[stage] = tickIndex
    end
    if card ~= nil and card.flipped == true and flippedTick == nil then
      flippedTick = tickIndex
      Assert.equal(stage, 2, "the model flip commits at the first face-dependent stage")
    end
    if card ~= nil and card.flipped == true and flippedTick ~= nil and tickIndex == flippedTick then
      sampledStages[#sampledStages + 1] = stage
    end
  end
  Assert.notNil(stageTicks[0], "the back-angle stage appears")
  Assert.notNil(stageTicks[1], "the edge stage appears")
  Assert.notNil(stageTicks[2], "the face-angle stage appears")
  Assert.notNil(stageTicks[3], "the face-front stage appears")
  assert(
    stageTicks[0] ~= nil and stageTicks[1] ~= nil and stageTicks[2] ~= nil and stageTicks[3] ~= nil,
    "stages asserted above"
  )
  Assert.equal(stageTicks[1] - stageTicks[0], 1, "edge follows back-angle on the next tick")
  Assert.equal(stageTicks[2] - stageTicks[1], 2, "one idle frame sits between edge and the first face")
  Assert.equal(stageTicks[3] - stageTicks[2], 1, "face-front follows face-angle on the next tick")
  Assert.equal(flippedTick, stageTicks[2], "the flip commits in the face-angle tick, not before")
  Assert.equal(cueCount(harness, "SEQ_SE_GS_PANERU_MEKURU", flipAt), 1, "the flip plays its source turn cue once")
  Assert.equal(harness.stream.count, drawsBefore, "this card faces no suspense draw")
  settleBoard(harness, "the first safe flip settles to board play")
  Assert.equal(cardOf(harness:view(), 6).face, 1, "the first card shows its one face")
  Assert.deepEqual(
    memoFlagsOf(cardOf(harness:view(), 6)),
    { voltorb = false, one = false, two = false, three = false },
    "flipping clears only that card memo paint"
  )
  Assert.isTrue(messageSeenSince(harness, 30, 1), "the first safe card prints its received-coins message")

  -- Counting: the display climbs one per tick, a fresh press snaps it
  -- to the target, and a distinct press acknowledges.
  touchCard(harness, 2)
  confirmPress(harness)
  local countingSeen, skipped = {}, false
  for _ = 1, 60 do
    step(harness, {})
    local view = harness:view()
    local card = cardOf(view, 2)
    if card ~= nil and card.flipped == true then
      local shown = payoutDisplayOf(view)
      if shown ~= nil then
        countingSeen[#countingSeen + 1] = shown
      end
      if not skipped and shown ~= nil and shown > 1 and shown < 3 then
        confirmPress(harness)
        skipped = true
        Assert.equal(payoutDisplayOf(harness:view()), 3, "a fresh press snaps the counting display to its target")
        break
      end
    end
    if boardReady(view) then
      break
    end
  end
  Assert.isTrue(#countingSeen >= 2, "payout counting is observable between ticks")
  for index = 2, #countingSeen do
    Assert.isTrue(
      countingSeen[index] - countingSeen[index - 1] <= 1,
      "the counting display never jumps by more than one per tick without a skip press"
    )
  end
  step(harness, {})
  step(harness, {})
  Assert.isFalse(boardReady(harness:view()), "snapping the count still waits for a distinct acknowledgement")
  confirmPress(harness)
  waitFor(harness, function(view)
    return boardReady(view) and cardOf(view, 2).face == 3
  end, 600, "acknowledgement returns to board play after counting")
  Assert.isTrue(messageSeenSince(harness, 31, 1), "a multiplier card prints its multiplied message")

  -- Suspense draws only when both axes of the selected card hold a
  -- Voltorb, and suspense itself only at the source ratio.
  local function flipAndSettle(cardId, label)
    local suspenseBefore = drawsWithLabel(harness.stream, "voltorb_flip.suspense")
    local fanfareBefore = cueCount(harness, "SEQ_ME_CARDGAME1")
    flipByTouch(harness, cardId, label)
    return {
      suspenseDraws = drawsWithLabel(harness.stream, "voltorb_flip.suspense") - suspenseBefore,
      fanfare = cueCount(harness, "SEQ_ME_CARDGAME1") - fanfareBefore,
    }
  end

  local first = flipAndSettle(10, "flipping into the suspense axis check")
  Assert.equal(first.suspenseDraws, 1, "both axes holding a Voltorb consumes exactly one suspense draw")
  Assert.equal(first.fanfare, 0, "a low Voltorb ratio plays no suspense fanfare")
  local second = flipAndSettle(13, "flipping the one card in the suspense row")
  Assert.equal(second.suspenseDraws, 1, "the next axis flip consumes its one suspense draw")
  Assert.equal(second.fanfare, 0, "a half ratio still plays no suspense fanfare")
  local messagesBeforeOne = #harness.messagesLog
  -- Card 11 still consumes its draw (both axes hold a Voltorb), but
  -- the ratios are row 200/3=66 and column 100/4=25, both under the
  -- source 75 threshold: no fanfare and no suspense message on this
  -- board. The fanfare-positive axis is proven on the advanced board.
  local third = flipAndSettle(11, "flipping into the suspense ratio check")
  Assert.equal(third.suspenseDraws, 1, "the suspense check consumes exactly one unused draw")
  Assert.equal(third.fanfare, 0, "ratios under the source threshold play no suspense fanfare")
  Assert.isFalse(messageSeenSince(harness, 29, 1), "no suspense message prints on this board")

  -- No draw and no second flip for an invalid or repeated activation.
  confirmPress(harness)
  step(harness, {})
  Assert.equal(
    drawsWithLabel(harness.stream, "voltorb_flip.suspense"),
    4,
    "repeating a revealed card consumes no suspense draw"
  )

  -- The Voltorb: explosion, loss fanfare, zero payout, one zero
  -- settlement, then the terminal reveal of every face.
  local lossAt = cueMark(harness)
  touchCard(harness, 3)
  confirmPress(harness)
  waitMessage(harness, 32, "the Voltorb prints the zero-coins message")
  Assert.isTrue(cueCount(harness, "SEQ_SE_GS_COIN_HAZURE", lossAt) >= 1, "the Voltorb plays its explosion cue")
  Assert.isTrue(cueCount(harness, "SEQ_ME_CARDGAME2", lossAt) >= 1, "the loss plays its fanfare")
  Assert.equal(payoutDisplayOf(harness:view()) or 0, 0, "the loss display zeroes the payout")
  Assert.equal(harness.profile.coins, 100, "the loss deposits nothing")
  local drawsAtLoss = harness.stream.count
  waitFor(harness, allFacesShown, 2000, "the terminal reveal shows every face")
  Assert.equal(harness.stream.count, drawsAtLoss, "the terminal reveal draws nothing and flips nothing in the model")
  Assert.equal(harness.profile.coins, 100, "the settled loss leaves the wallet alone")

  -- Clear runs in vertical columns, each column taking the same six
  -- ticks of the continuous frame pattern, with its turn cue once per
  -- column.
  local clearCueMark = cueMark(harness)
  confirmPress(harness)
  local columnDoneAt = {}
  for tickIndex = 1, 80 do
    step(harness, {})
    local view = harness:view()
    for col = 0, 4 do
      if columnDoneAt[col] == nil then
        local cleared = true
        for row = 0, 4 do
          if cardArtOf(cardOf(view, col + 5 * row)) ~= "back" then
            cleared = false
            break
          end
        end
        if cleared then
          columnDoneAt[col] = tickIndex
          for earlier = 0, col - 1 do
            Assert.notNil(columnDoneAt[earlier], "columns clear in order from the first column")
          end
        end
      end
    end
    if columnDoneAt[4] ~= nil then
      break
    end
  end
  Assert.notNil(columnDoneAt[0], "the first column clears")
  assert(columnDoneAt[0] ~= nil, "column completion asserted above")
  for col = 1, 4 do
    Assert.notNil(columnDoneAt[col], "column " .. col .. " clears")
    assert(columnDoneAt[col] ~= nil, "column completion asserted above")
    Assert.equal(
      columnDoneAt[col] - columnDoneAt[col - 1],
      6,
      "each clearing column takes six ticks of the continuous frame pattern"
    )
  end
  Assert.equal(
    cueCount(harness, "SEQ_SE_GS_PANERU_MEKURU", clearCueMark),
    5,
    "clearing plays its turn cue once per column"
  )
  harness.stream.beginRound(0)
  enterMainMenu(harness, "after the loss the session returns to the main menu")
  Assert.equal(currentMessageId(harness:view()), 16, "later main menus print their returning message")
  Assert.equal(harness.stream.count, drawsAtLoss + 11, "exactly one new board follows the settled loss")
  Assert.equal(harness.profile.coins, 100, "the new round carries no settlement")
  harness.screen:dispose()

  -- A win: fanfare and message, one atomic settlement at award start
  -- with the count presented afterwards, then the level advance.
  local win = openHarness({ coins = 100 })
  attach(win)
  enterBoard(win, "win journey entry")
  flipByTouch(win, 2, "winning flip one")
  flipByTouch(win, 7, "winning flip two")
  flipByTouch(win, 10, "winning flip three")
  local winAt = cueMark(win)
  flipByTouch(win, 21, "winning flip four")
  waitMessage(win, 33, "the win prints its clear message")
  Assert.isTrue(cueCount(win, "SEQ_ME_MUSHITORI3", winAt) >= 1, "the win plays its fanfare")
  waitMessage(win, 40, "the award prints its earned message")
  for _ = 1, 3 do
    step(win, {})
  end
  Assert.equal(win.profile.coins, 124, "the award settles atomically at award start, before counting completes")
  local awardAt = cueMark(win)
  local lastPayout, lastTotal, oneTicks = nil, nil, {}
  for _ = 1, 200 do
    step(win, {})
    local view = win:view()
    local shownPayout, shownTotal = payoutDisplayOf(view), totalDisplayOf(view)
    if shownPayout ~= nil then
      if lastPayout ~= nil then
        Assert.equal(lastPayout - shownPayout, 1, "award counting lowers the payout display one per tick")
      end
      lastPayout = shownPayout
    end
    if shownTotal ~= nil then
      Assert.isTrue(shownTotal <= 124, "the award display never exceeds the settled balance")
      if lastTotal ~= nil and shownTotal ~= lastTotal then
        Assert.equal(shownTotal - lastTotal, 1, "award counting raises the total display one per tick")
      end
      lastTotal = shownTotal
    end
    if shownPayout == 0 and shownTotal == 124 then
      break
    end
  end
  Assert.equal(lastPayout, 0, "award counting reaches zero displayed payout")
  Assert.equal(lastTotal, 124, "award counting reaches the settled balance")
  for index = awardAt + 1, #win.cues do
    if win.cues[index].name:find("SEQ_SE_GS_COIN_PAYOUT_ONE", 1, true) ~= nil then
      oneTicks[#oneTicks + 1] = win.cues[index].tick
    end
  end
  Assert.isTrue(#oneTicks >= 4 and #oneTicks <= 8, "award counting plays its tick cue at the source cadence")
  for index = 3, #oneTicks do
    Assert.equal(oneTicks[index] - oneTicks[index - 1], 4, "award tick cues space every four ticks")
  end
  Assert.equal(cueCount(win, "SEQ_SE_GS_COIN_PAYOUT_LAST", awardAt), 1, "award counting ends with its final cue once")
  Assert.isTrue(cueCount(win, "64") >= 1, "the award runs under the paused slot scene")
  win.stream.beginRound(0)
  local messagesBeforeAdvance = #win.messagesLog
  revealAndClear(win, "the won board reveals and clears")
  waitFor(win, function(view)
    return messageSeenSince(win, 41, messagesBeforeAdvance) and messageSeenSince(win, 42, messagesBeforeAdvance)
  end, 4000, "advancing first prints the level-up message and its first-advance message")
  Assert.isTrue(cueCount(win, "SEQ_SE_GS_SLOT01") >= 1, "the level advance plays its source cue")
  enterMainMenu(win, "the advanced session returns to the main menu")
  Assert.equal(currentMessageId(win:view()), 16, "the advanced main menu prints its returning message")

  -- The advanced board's third column holds three Voltorbs: after
  -- its two safe cards are revealed the source ratio reaches the
  -- suspense threshold exactly, and the Voltorb flip still draws.
  -- That loss holds the level, so the drop is proven on the next
  -- advanced board, lost after a single safe reveal.
  enterBoard(win, "the advanced board opens")
  local segmentMark = #win.messagesLog
  local firstDraws = drawsWithLabel(win.stream, "voltorb_flip.suspense")
  local firstFanfare = cueCount(win, "SEQ_ME_CARDGAME1")
  flipByTouch(win, 2, "clearing the first safe column card")
  Assert.equal(
    drawsWithLabel(win.stream, "voltorb_flip.suspense") - firstDraws,
    1,
    "the safe column flip consumes its suspense check draw"
  )
  Assert.equal(
    cueCount(win, "SEQ_ME_CARDGAME1", firstFanfare),
    0,
    "a 60 percent column ratio plays no suspense fanfare"
  )
  local secondDraws = drawsWithLabel(win.stream, "voltorb_flip.suspense")
  local secondFanfare = cueCount(win, "SEQ_ME_CARDGAME1")
  flipByTouch(win, 17, "clearing the second safe column card")
  Assert.equal(
    drawsWithLabel(win.stream, "voltorb_flip.suspense") - secondDraws,
    1,
    "the second safe column flip consumes its suspense check draw"
  )
  Assert.equal(
    cueCount(win, "SEQ_ME_CARDGAME1", secondFanfare),
    1,
    "a 75 percent column ratio plays the suspense fanfare"
  )
  Assert.isTrue(messageSeenSince(win, 29, segmentMark), "the suspense flip prints its suspense message")
  local suspenseAt = cueMark(win)
  local suspenseDraws = drawsWithLabel(win.stream, "voltorb_flip.suspense")
  touchCard(win, 12)
  waitMessage(win, 32, "the advanced Voltorb prints the zero-coins message")
  Assert.equal(
    drawsWithLabel(win.stream, "voltorb_flip.suspense") - suspenseDraws,
    1,
    "the Voltorb flip still runs its suspense setup draw"
  )
  Assert.equal(
    cueCount(win, "SEQ_ME_CARDGAME1", suspenseAt),
    1,
    "a 100 percent column ratio plays the suspense fanfare"
  )
  win.stream.beginRound(0)
  revealAndClear(win, "the held-level board reveals and clears")
  enterMainMenu(win, "the held level returns to the main menu")
  Assert.equal(currentMessageId(win:view()), 16, "holding the level returns to the returning main menu")
  Assert.isFalse(messageSeenSince(win, 43, segmentMark), "holding the level prints no drop message")

  -- Losing the advanced board after one safe reveal drops one level,
  -- with its own message and no second first-advance message.
  enterBoard(win, "the advanced board opens again")
  local dropMark = #win.messagesLog
  local safeAt = cueMark(win)
  local safeDraws = drawsWithLabel(win.stream, "voltorb_flip.suspense")
  flipByTouch(win, 13, "clearing one safe card on the suspense column")
  Assert.equal(
    drawsWithLabel(win.stream, "voltorb_flip.suspense") - safeDraws,
    1,
    "the safe column flip consumes its suspense check draw"
  )
  Assert.equal(cueCount(win, "SEQ_ME_CARDGAME1", safeAt), 0, "a low column ratio plays no suspense fanfare")
  local dropSuspenseAt = cueMark(win)
  local dropSuspenseDraws = drawsWithLabel(win.stream, "voltorb_flip.suspense")
  touchCard(win, 3)
  waitMessage(win, 32, "the dropped Voltorb prints the zero-coins message")
  Assert.equal(
    drawsWithLabel(win.stream, "voltorb_flip.suspense") - dropSuspenseDraws,
    1,
    "the Voltorb flip still runs its suspense setup draw"
  )
  Assert.equal(
    cueCount(win, "SEQ_ME_CARDGAME1", dropSuspenseAt),
    0,
    "a 25 percent column ratio plays no suspense fanfare"
  )
  win.stream.beginRound(0)
  revealAndClear(win, "the dropped board reveals and clears")
  waitFor(win, function(view)
    return messageSeenSince(win, 43, dropMark)
  end, 4000, "dropping a level prints its dropped message")
  Assert.isFalse(messageSeenSince(win, 42, dropMark), "the first-advance message prints only once per launch")
  Assert.isTrue(cueCount(win, "SEQ_SE_GS_SLOT03") >= 1, "the level drop plays its source cue")
  enterMainMenu(win, "the dropped session returns to the main menu")
  win.screen:dispose()
end

-- Quit confirmation both ways, the earned-message award, a zero quit,
-- and the wallet cap ending the session after the reveal.
function T.tests.quit_confirmation_award_and_wallet_cap()
  local harness = openHarness({ coins = 49990 })
  attach(harness)
  enterBoard(harness, "quit journey entry")
  flipByTouch(harness, 0, "earning the first coin")
  flipByTouch(harness, 2, "multiplying the earned payout")
  touchNative(harness, 224, 40)
  touchCard(harness, 1)
  touchNative(harness, 236, 92)
  touchNative(harness, 224, 40)
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 1)).one, "setup marks a card before quitting")

  local function openQuit(label)
    cancelPress(harness)
    waitMessage(harness, 34, label .. ": quitting with a payout prints its amount message")
    Assert.equal(promptSelectedOf(harness:view()), "yes", label .. ": the quit prompt starts on Yes")
  end

  local function declineByToggle(label)
    navigatePress(harness, "down")
    confirmPress(harness)
    settleBoard(harness, label .. ": declining by toggle restores play")
  end

  openQuit("the first quit opening")
  declineByToggle("the first decline")
  Assert.equal(harness.profile.coins, 49990, "declining a quit moves no coins")
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 1)).one, "declining a quit preserves marks")
  Assert.equal(cardOf(harness:view(), 2).face, 3, "declining a quit preserves revealed cards")
  Assert.equal(cardOf(harness:view(), 0).face, 1, "declining a quit preserves the earned payout cards")

  -- The bottom Quit control opens the same confirmation.
  navigatePress(harness, "right")
  navigatePress(harness, "right")
  navigatePress(harness, "right")
  navigatePress(harness, "right")
  navigatePress(harness, "down")
  Assert.equal(focusOf(harness:view()), "quit", "setup focuses the Quit control")
  confirmPress(harness)
  waitMessage(harness, 34, "the Quit control opens the amount confirmation")
  Assert.equal(promptSelectedOf(harness:view()), "yes", "the control-opened prompt starts on Yes")
  cancelPress(harness)
  settleBoard(harness, "the second decline: B answers No in the prompt")
  Assert.equal(harness.profile.coins, 49990, "answering No moves no coins")

  openQuit("the confirming quit opening")
  confirmPress(harness)
  waitMessage(harness, 40, "a confirmed quit prints its award message")
  for _ = 1, 3 do
    step(harness, {})
  end
  Assert.equal(harness.profile.coins, 49993, "a confirmed quit settles its earned payout atomically")
  harness.stream.beginRound(0)
  revealAndClear(harness, "the quit board reveals and clears")
  enterMainMenu(harness, "the quit returns to the main menu")
  Assert.equal(harness.profile.coins, 49993, "the quit award lands exactly once")

  enterBoard(harness, "the zero-payout quit journey")
  cancelPress(harness)
  waitMessage(harness, 37, "quitting with no payout prints its empty message")
  confirmPress(harness)
  local awardlessAt = #harness.messagesLog
  harness.stream.beginRound(0)
  revealAndClear(harness, "the empty quit reveals and clears")
  enterMainMenu(harness, "the empty quit returns to the main menu")
  Assert.isFalse(messageSeenSince(harness, 40, awardlessAt), "an empty quit prints no award message")
  Assert.equal(harness.profile.coins, 49993, "an empty quit deposits nothing")

  -- Winning into the cap: only the fitting part lands, the display
  -- never passes the cap, and the session ends after the clear.
  enterBoard(harness, "the capped win journey")
  flipByTouch(harness, 2, "cap journey flip one")
  flipByTouch(harness, 7, "cap journey flip two")
  flipByTouch(harness, 10, "cap journey flip three")
  flipByTouch(harness, 21, "cap journey flip four")
  waitMessage(harness, 40, "the capped win prints its earned message")
  for _ = 1, 3 do
    step(harness, {})
  end
  Assert.equal(harness.profile.coins, 50000, "the capped award settles only the fitting part")
  local drawsAtCap = harness.stream.count
  waitFor(harness, allFacesShown, 3000, "the capped board still reveals every face")
  confirmPress(harness)
  waitMessage(harness, 14, "a wallet filled by the award prints the full message after clearing")
  Assert.equal(harness.stream.count, drawsAtCap, "the filled wallet generates no next board")
  Assert.equal(totalDisplayOf(harness:view()) or 50000, 50000, "the capped display stops at the wallet cap")
  takeClosedResult(harness, "the capped session exits after the reveal")
  Assert.equal(harness.profile.coins, 50000, "the capped balance is preserved")
  harness.screen:dispose()
end

-- Preparation gating, layouts, capture cancellation, disposal, and
-- teardown during an award, plus the real scoped resource lease.
function T.tests.preparation_layouts_disposal_and_resource_lease()
  -- Pending preparation admits no input, draw, or score, and presses
  -- sent while pending never replay after ready.
  local pendingHarness = openHarness({ coins = 100, script = { "pending", "pending", "pending", "ready" } })
  attach(pendingHarness)
  confirmPress(pendingHarness)
  pointerDown(pendingHarness, 20, 220)
  local pendingStatus = pendingHarness:status()
  Assert.isTrue(pendingStatus.preparing == true, "the screen reports preparing while its lease pends")
  Assert.equal(pendingHarness.stream.count, 0, "pending preparation draws nothing")
  Assert.deepEqual(pendingHarness.statsEvents, {}, "pending preparation awards no score")
  enterMainMenu(pendingHarness, "the prepared screen reaches the main menu")
  Assert.equal(pendingHarness.stream.count, 11, "ready preparation generates its one board")
  Assert.deepEqual(pendingHarness.statsEvents, { 6 }, "ready preparation awards its score once")
  confirmPress(pendingHarness)
  waitFor(pendingHarness, function(view)
    return focusOf(view) == 0 and cardOf(view, 0) ~= nil and cardOf(view, 0).face == nil
  end, 2000, "the pending-era presses never replay into a flip")
  pendingHarness.screen:dispose()

  -- A failed preparation propagates its cause, releases once, and
  -- publishes nothing.
  local failedHarness = openHarness({ coins = 100, script = { "failed" } })
  attach(failedHarness)
  local failOk, failErr = pcall(function()
    step(failedHarness, {})
  end)
  Assert.isFalse(failOk, "a failed preparation surfaces instead of pending forever")
  Assert.isTrue(
    tostring(failErr):find("fixture image pool failure", 1, true) ~= nil,
    "the failure names its pool cause: " .. tostring(failErr)
  )
  Assert.equal(failedHarness.lease._releases(), 1, "a failed preparation releases its lease exactly once")
  Assert.isNil(failedHarness.screen:takeResult(), "a failed preparation publishes no result")
  Assert.equal(failedHarness.stream.count, 0, "a failed preparation draws nothing")
  Assert.deepEqual(failedHarness.statsEvents, {}, "a failed preparation awards no score")
  failedHarness.screen:dispose()
  Assert.equal(failedHarness.lease._releases(), 1, "disposal after failure never releases twice")

  -- Every layout keeps the board under one native geometry: touch on
  -- the interactive pane maps once, touch on the information pane
  -- never reaches the board.
  local layoutHarness = openHarness({ coins = 100 })
  attach(layoutHarness)
  enterBoard(layoutHarness, "layout journey entry")
  -- Memo touch play turns card touches into selections, so the layout
  -- walk moves focus without flipping under every topology.
  touchNative(layoutHarness, 224, 40)
  Assert.isTrue(memoOpenOf(layoutHarness:view()) == true, "layout journey opens memo touch play")
  local layouts = {
    { measurement = singleMeasurement("voltorb-test-stacked", 256, 384, 0, 0), label = "stacked" },
    { measurement = singleMeasurement("voltorb-test-wide", 512, 192, 0, 0), label = "wide" },
    {
      measurement = (function()
        local topology = ScreenTopology.dualDisplay(
          { id = "world", rect = { x = 400, y = 100, width = 256, height = 192 }, touch = false, role = "world" },
          { id = "aux", rect = { x = 100, y = 300, width = 256, height = 192 }, touch = true, role = "auxiliary" }
        )
        return { width = 800, height = 600, topology = topology, pixelRatio = 1, signature = "voltorb-test-dual-offset" }
      end)(),
      label = "dual display",
    },
  }
  for _, layout in ipairs(layouts) do
    layoutHarness.measurement = layout.measurement
    step(layoutHarness, {})
    step(layoutHarness, {})
    touchCard(layoutHarness, 1)
    Assert.equal(focusOf(layoutHarness:view()), 1, layout.label .. ": board touch maps through the published plan")
    local plan = getPlan(layoutHarness)
    assert(plan ~= nil and plan.panes ~= nil, "the layout plan carries panes")
    for _, pane in ipairs(plan.panes) do
      if pane.interactive ~= true then
        local infoX, infoY = LayoutGeometry.logicalToHost(pane.placement, 128, 96)
        pointerDown(layoutHarness, infoX, infoY)
      end
    end
    Assert.equal(focusOf(layoutHarness:view()), 1, layout.label .. ": information-pane touch never reaches the board")
    touchCard(layoutHarness, 0)
    Assert.equal(
      focusOf(layoutHarness:view()),
      0,
      layout.label .. ": board touch keeps one native geometry after resize"
    )
  end

  -- Resize during a pointer capture cancels the stale release: the
  -- press on the way down flips once and the release adds nothing.
  xPress(layoutHarness)
  Assert.isTrue(memoOpenOf(layoutHarness:view()) == false, "layout journey returns to plain board play")
  local captureX, captureY = hostPoint(layoutHarness, 84, 20)
  pointerDown(layoutHarness, captureX, captureY, 9)
  layoutHarness.measurement = singleMeasurement("voltorb-test-resized", 512, 192, 100, 50)
  layoutHarness.screen:cancelPointerCapture()
  send(layoutHarness, { { type = "pointer_up", x = captureX, y = captureY, pointerId = 9 } })
  settleBoard(layoutHarness, "the single captured press settles")
  Assert.equal(cardOf(layoutHarness:view(), 2).face, 3, "the captured press flips its card exactly once")
  Assert.deepEqual(layoutHarness.statsEvents, { 6 }, "resizing awards no further score")
  local disposedLease = layoutHarness.lease._releases()
  layoutHarness.screen:dispose()
  layoutHarness.screen:dispose()
  Assert.equal(layoutHarness.lease._releases(), disposedLease + 1, "disposal releases the lease exactly once")
  step(layoutHarness, {})
  Assert.isNil(layoutHarness.screen:takeResult(), "a disposed screen publishes nothing")
  layoutHarness.screen:dispose()

  -- Forced teardown during an award keeps the settled balance and
  -- releases the open cleanly.
  local teardown = openHarness({ coins = 100 })
  attach(teardown)
  enterBoard(teardown, "teardown journey entry")
  flipByTouch(teardown, 0, "teardown journey flip")
  cancelPress(teardown)
  waitMessage(teardown, 34, "teardown journey quit message")
  confirmPress(teardown)
  waitMessage(teardown, 40, "teardown journey award message")
  Assert.equal(teardown.profile.coins, 101, "the award is already settled when teardown strikes")
  teardown.screen:dispose()
  Assert.equal(teardown.lease._releases(), 1, "teardown during award releases its lease")
  Assert.equal(teardown.profile.coins, 101, "teardown during award manufactures no further payout")
  step(teardown, {})
  Assert.equal(teardown.profile.coins, 101, "ticks after disposal change nothing")

  -- The real scoped lease commits one deduped image set through the
  -- borrowed pool and returns every borrow exactly once.
  local realHarness = openHarness({ coins = 100, realResources = true })
  attach(realHarness)
  local lease = realHarness.lease
  local outcome = nil
  for _ = 1, 200 do
    outcome = lease:prepare()
    if outcome.kind ~= "pending" then
      break
    end
  end
  Assert.notNil(outcome, "the real lease settles its preparation")
  assert(outcome ~= nil, "lease outcome asserted above")
  Assert.equal(outcome.kind, "ready", "the real lease prepares the synthetic closure")
  Assert.isTrue((realHarness.derivedRequests or 0) >= 1, "the real lease demands the presentation artifact")
  local borrowed = 0
  for _ in pairs(realHarness.pool._byPath()) do
    borrowed = borrowed + realHarness.pool._byPath()[_] --[[@as integer]]
  end
  Assert.isTrue(borrowed >= 4, "the committed set borrows its distinct manifest and prompt images")
  enterMainMenu(realHarness, "the real lease reaches the main menu")
  local targetIndex = MANIFEST_PATHS[1]
  Assert.isTrue(realHarness.pool._byPath()[targetIndex] == 1, "each distinct manifest path borrows exactly once")
  realHarness.screen:dispose()
  Assert.equal(realHarness.pool._live(), 0, "disposal returns every borrowed image")
  Assert.equal(realHarness.pool._released(), borrowed, "every borrow releases exactly once")
  local ownerRelease = realHarness.owner:release()
  Assert.isNil(ownerRelease, "owner release after screen disposal is clean")
  Assert.equal(realHarness.pool._live(), 0, "owner release leaks no image")

  -- A pool failure discards the candidate: the lease reports the
  -- failure and hands every borrow back.
  local failing = openHarness({ coins = 100, realResources = true, failPath = MANIFEST_PATHS[1] })
  local failingLease = failing.lease
  local failingOutcome = nil
  for _ = 1, 200 do
    failingOutcome = failingLease:prepare()
    if failingOutcome.kind ~= "pending" then
      break
    end
  end
  Assert.notNil(failingOutcome, "the failing lease settles its preparation")
  assert(failingOutcome ~= nil, "failing outcome asserted above")
  Assert.equal(failingOutcome.kind, "failed", "a pool failure fails preparation instead of committing")
  Assert.notNil(failingOutcome.error, "the failed preparation names its cause")
  failingLease:release()
  Assert.equal(failing.pool._live(), 0, "a discarded candidate returns every borrow")
  failing.screen:dispose()
  failing.owner:release()
end

-- Paint witnesses the dynamic digits over both screens: the wallet and
-- payout counts as five zero-padded coin digits on the information
-- pane, and the row/column hint totals at their source tile anchors on
-- the board pane. Recording graphics capture image and native anchor.
function T.tests.paint_draws_wallet_payout_and_hint_digits()
  local Interface = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipInterface",
    "the card game interface paints the committed preparation"
  )
  local drawn = {}
  local graphics = {
    draw = function(image, x, y)
      drawn[#drawn + 1] = { image = image, x = x, y = y }
    end,
  }
  local function record(path)
    return { path = path, width = 8, height = 8, origin = { x = 0, y = 0 } }
  end
  local coinDigits, pointsDigits, voltorbDigits = {}, {}, {}
  for digit = 0, 9 do
    coinDigits[digit] = record("coin-" .. digit)
    pointsDigits[digit] = record("points-" .. digit)
  end
  for digit = 0, 5 do
    voltorbDigits[digit] = record("volt-" .. digit)
  end
  local manifest = {
    screens = { board = record("board-screen"), coins = record("coins-screen") },
    cards = { shared = {}, faces = {} },
    memo = {},
    hint = { pointsDigits = pointsDigits, voltorbDigits = voltorbDigits },
    coinDigits = coinDigits,
  }
  local images = {}
  local function borrow(path)
    images[path] = { image = path }
  end
  for _, path in ipairs({ "board-screen", "coins-screen" }) do
    borrow(path)
  end
  for digit = 0, 9 do
    borrow("coin-" .. digit)
    borrow("points-" .. digit)
  end
  for digit = 0, 5 do
    borrow("volt-" .. digit)
  end
  local empty = { points = 0, voltorbs = 0 }
  local inner = {
    screenRole = "coins",
    state = "playing",
    cards = {},
    rows = { { points = 12, voltorbs = 2 }, empty, empty, empty, empty },
    cols = { empty, empty, { points = 7, voltorbs = 1 }, empty, empty },
    totalDisplay = 123,
    payoutDisplay = 45,
  }
  local plan = {
    panes = {
      { id = "information", placement = { frame = { x = 0, y = 0, width = 256, height = 192 } } },
      { id = "controls", placement = { frame = { x = 256, y = 0, width = 256, height = 192 } } },
    },
  }
  Interface.paint(graphics, { manifest = manifest, images = images }, { view = inner }, plan)
  local function hasDraw(image, x, y)
    for _, call in ipairs(drawn) do
      if call.image == image and call.x == x and call.y == y then
        return true
      end
    end
    return false
  end
  -- Wallet 00123 at tile row 14 from tile column 21; payout 00045 at row 19.
  Assert.isTrue(hasDraw("coin-0", 168, 112), "the wallet count zero-pads its first digit")
  Assert.isTrue(hasDraw("coin-0", 184, 112), "the wallet count zero-pads its second digit")
  Assert.isTrue(hasDraw("coin-1", 200, 112), "the wallet count draws its hundreds digit")
  Assert.isTrue(hasDraw("coin-2", 216, 112), "the wallet count draws its tens digit")
  Assert.isTrue(hasDraw("coin-3", 232, 112), "the wallet count draws its ones digit")
  Assert.isTrue(hasDraw("coin-0", 168, 152), "the payout count zero-pads at tile row 19")
  Assert.isTrue(hasDraw("coin-5", 232, 152), "the payout count draws its ones digit")
  -- Row zero hints: points 12 at tiles (22,1), voltorb count 2 at (23,2),
  -- offset by the board pane frame at x=256.
  Assert.isTrue(hasDraw("points-1", 256 + 176, 8), "the row points draw their tens digit")
  Assert.isTrue(hasDraw("points-2", 256 + 184, 8), "the row points draw their ones digit")
  Assert.isTrue(hasDraw("volt-2", 256 + 184, 16), "the row voltorb count draws below its points")
  -- Column two hints: points 07 at tiles (10,21), voltorb count 1 at (11,22).
  Assert.isTrue(hasDraw("points-0", 256 + 80, 168), "the column points zero-pad at tile row 21")
  Assert.isTrue(hasDraw("points-7", 256 + 88, 168), "the column points draw their ones digit")
  Assert.isTrue(hasDraw("volt-1", 256 + 88, 176), "the column voltorb count draws below its points")
end

-- Paint fixture helpers: one recording graphics namespace, recording
-- font renderers, and a manifest whose every animation sequence
-- frames carry distinct paths so the drawn role is identifiable.
---@param text string
---@return table tokens
local function glyphTokens(text)
  local tokens = {}
  for index = 1, #text do
    tokens[index] = { kind = "glyph", code = text:byte(index), text = text:sub(index, index) }
  end
  return tokens
end

---@param tokens table[]
---@return string
local function joinedGlyphText(tokens)
  local parts = {}
  for _, token in ipairs(tokens) do
    if token.kind == "glyph" and type(token.text) == "string" then
      parts[#parts + 1] = token.text
    end
  end
  return table.concat(parts)
end

---@return table fixture { manifest, images, assets, calls, graphics }
local function paintFixture()
  local calls = {}
  local function recordPath(path, images)
    images[path] = { image = path }
  end
  local function frameRecord(path)
    return { path = path, width = 8, height = 8, origin = { x = 0, y = 0 } }
  end
  local function sequenceFrames(prefix)
    return {
      playMode = "forward_loop",
      loopStartFrameIdx = 0,
      frames = {
        { path = prefix .. "-0", width = 8, height = 8, origin = { x = 0, y = 0 }, duration = 2 },
        { path = prefix .. "-1", width = 8, height = 8, origin = { x = 0, y = 0 }, duration = 2 },
      },
    }
  end
  local images = {}
  local screens = {}
  for _, role in ipairs({ "board", "coins", "hint", "howToPlay", "memoTutorial" }) do
    screens[role] = frameRecord("screen-" .. role)
    recordPath("screen-" .. role, images)
  end
  local main = {}
  for sequenceId = 0, 24 do
    main[sequenceId] = sequenceFrames("main-" .. sequenceId)
    recordPath("main-" .. sequenceId .. "-0", images)
    recordPath("main-" .. sequenceId .. "-1", images)
  end
  main[21] = {
    playMode = "forward",
    loopStartFrameIdx = 0,
    frames = {
      { path = "main-21-0", width = 8, height = 8, origin = { x = 0, y = 0 }, duration = 2 },
      { path = "main-21-1", width = 8, height = 8, origin = { x = 0, y = 0 }, duration = 2 },
    },
  }
  local cursor = {}
  for _, bank in ipairs({ 2, 4 }) do
    local bySequence = {}
    for _, sequenceId in ipairs({ 4, 7, 18, 23, 24 }) do
      bySequence[sequenceId] = sequenceFrames("cursor-" .. bank .. "-" .. sequenceId)
      recordPath("cursor-" .. bank .. "-" .. sequenceId .. "-0", images)
      recordPath("cursor-" .. bank .. "-" .. sequenceId .. "-1", images)
    end
    cursor[bank] = bySequence
  end
  local sub = { [0] = sequenceFrames("sub-0") }
  recordPath("sub-0-0", images)
  recordPath("sub-0-1", images)
  local function strvar(selector)
    return { kind = "substitution", control = 0x0100 + selector, args = {} }
  end
  local function cat(...)
    local out = {}
    for _, part in ipairs({ ... }) do
      for _, token in ipairs(part) do
        out[#out + 1] = token
      end
    end
    return out
  end
  local alignCenter = { kind = "unsupported_control", control = 0x0205, args = {} }
  local messages = {}
  local function plain(messageId, text)
    messages[messageId] = glyphTokens(text)
  end
  messages[0] = cat({ alignCenter }, glyphTokens("Lv."), { strvar(0) })
  plain(1, "Flip the Cards!")
  plain(2, "Win!")
  plain(3, "Game Over!")
  plain(4, "Collected")
  plain(5, "Current Game")
  plain(6, "Open Memo")
  plain(7, "Close Memo")
  plain(8, "Quit")
  plain(9, "Hint text")
  plain(10, "Touch memo")
  plain(11, "If you flip")
  plain(12, "If you quit")
  plain(13, "If Voltorb")
  plain(15, "PlayGame")
  plain(16, "PlayAgain")
  plain(17, "Play")
  plain(18, "Game Info")
  plain(19, "Quit")
  plain(20, "Which info?")
  plain(21, "How to Play")
  plain(22, "Hint!")
  plain(23, "About Memos")
  plain(24, "Return")
  plain(25, "Tutorial long")
  plain(29, "Expecting?")
  plain(30, "Got coins")
  messages[31] = cat({ strvar(0) }, glyphTokens("x"), { strvar(1) })
  plain(32, "Oh no!")
  plain(33, "Game clear!")
  messages[34] = cat(glyphTokens("receive "), { strvar(0) })
  plain(37, "Sure quit?")
  messages[40] = cat({ strvar(0) }, glyphTokens(" coins, "), { { kind = "substitution", control = 0xF100, args = {} } })
  plain(41, "Advanced!")
  plain(42, "Congrats!")
  plain(43, "Dropped.")
  local manifest = {
    screens = screens,
    cards = { shared = {}, faces = {} },
    memo = {},
    hint = { pointsDigits = {}, voltorbDigits = {} },
    coinDigits = {},
    animations = { main = main, cursor = cursor, sub = sub },
    messages = messages,
    palette = {
      foreground = { r = 255, g = 255, b = 255 },
      shadow = { r = 80, g = 80, b = 80 },
      background = { r = 10, g = 20, b = 30, a = 1 },
    },
  }
  local function fakeText(name)
    local renderer = { fontDef = { charmap = {} } }
    function renderer:lineWidth(tokens)
      local width = 0
      for _, token in ipairs(tokens) do
        if token.kind == "glyph" then
          width = width + 8
        end
      end
      return width
    end
    function renderer:drawLineWithPalette(tokens, x, y)
      calls[#calls + 1] = { kind = "text", font = name, tokens = tokens, x = x, y = y }
    end
    return renderer
  end
  local window = {}
  function window:drawWindow(box)
    calls[#calls + 1] = { kind = "window", box = box }
  end
  local graphics = {
    draw = function(image, x, y)
      calls[#calls + 1] = { kind = "draw", image = image, x = x, y = y }
    end,
    setColor = function(r, g, b, a)
      calls[#calls + 1] = { kind = "color", r = r, g = g, b = b, a = a }
    end,
    rectangle = function(_, x, y, w, h)
      calls[#calls + 1] = { kind = "rect", x = x, y = y, w = w, h = h }
    end,
  }
  local assets = {
    manifest = manifest,
    images = images,
    text0 = fakeText("text0"),
    text1 = fakeText("text1"),
    text4 = fakeText("text4"),
    window = window,
  }
  local plan = {
    panes = {
      { id = "information", placement = { frame = { x = 0, y = 0, width = 256, height = 192 } } },
      { id = "controls", placement = { frame = { x = 256, y = 0, width = 256, height = 192 } } },
    },
  }
  return { manifest = manifest, images = images, assets = assets, calls = calls, graphics = graphics, plan = plan }
end

---@param calls table[]
---@param image string
---@param x number
---@param y number
---@return boolean
local function drewImageAt(calls, image, x, y)
  for _, call in ipairs(calls) do
    if call.kind == "draw" and call.image == image and call.x == x and call.y == y then
      return true
    end
  end
  return false
end

---@param calls table[]
---@param box table
---@return boolean
local function drewWindowBox(calls, box)
  for _, call in ipairs(calls) do
    if
      call.kind == "window"
      and call.box.x == box.x
      and call.box.y == box.y
      and call.box.width == box.width
      and call.box.height == box.height
    then
      return true
    end
  end
  return false
end

---@param calls table[]
---@param font string
---@param x number
---@param y number
---@return table?
local function textAt(calls, font, x, y)
  for _, call in ipairs(calls) do
    if call.kind == "text" and call.font == font and call.x == x and call.y == y then
      return call
    end
  end
  return nil
end

---@return table cards
local function blankPaintCards()
  local cards = {}
  for cardId = 0, 24 do
    cards[cardId + 1] = { flipped = false, memo = { voltorb = false, one = false, two = false, three = false } }
  end
  return cards
end

-- Paint witnesses the bank text layer: the wide message window
-- typewriter slice and its dim order, the small instant window, the
-- award substitution with the player name, the information labels
-- with the level display, the option list rows at the template
-- rectangles, and each tutorial screen's own label set.
function T.tests.paint_draws_bank_text_windows_lists_and_substitutions()
  local Interface = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipInterface",
    "the card game interface paints the committed preparation"
  )
  local fixture = paintFixture()
  local inner = {
    screenRole = "coins",
    state = "playing",
    cards = blankPaintCards(),
    messageId = 15,
    printerRevealed = 2,
    options = { 17, 18, 19 },
    menuCursor = 1,
    levelDisplay = 7,
    dimMain = -8,
    frameIndex = 0,
    playerName = "GOLD",
  }
  Interface.paint(fixture.graphics, fixture.assets, { view = inner }, fixture.plan)
  local calls = fixture.calls
  -- Wide window at tile (2,19) on the board pane; two glyphs revealed.
  Assert.isTrue(
    drewWindowBox(calls, { x = 256 + 16, y = 152, width = 216, height = 32 }),
    "the main message prints in the wide source window"
  )
  local sliced = textAt(calls, "text1", 256 + 16, 152)
  Assert.notNil(sliced, "the printer draws through the first font")
  Assert.equal(joinedGlyphText(sliced.tokens), "Pl", "the printer slice reveals exactly the counted glyphs")
  -- Level label on the information pane expands the level display.
  Assert.isTrue(
    drewWindowBox(calls, { x = 8, y = 8, width = 240, height = 16 }),
    "the level label rides the first information window"
  )
  local levelText = nil
  for _, call in ipairs(calls) do
    if call.kind == "text" and call.font == "text0" and call.y == 8 then
      levelText = joinedGlyphText(call.tokens)
    end
  end
  Assert.equal(levelText, "Lv.7", "the level label substitutes the display level")
  -- Option rows at the template rectangles: tile x18 width13, rows at
  -- y72/96/120 for three options, labels centered through font four.
  local play = textAt(calls, "text4", 256 + 144 + 36, 72)
  Assert.notNil(play, "the first option centers in its template row")
  Assert.equal(joinedGlyphText(play.tokens), "Play", "the first option prints its message")
  Assert.notNil(textAt(calls, "text4", 256 + 144 + 16, 96), "the second option centers in its row")
  Assert.notNil(textAt(calls, "text4", 256 + 144 + 36, 120), "the third option centers in its row")
  -- Award message: earned value and player name substitutions splice.
  local award = paintFixture()
  local awardInner = {
    screenRole = "coins",
    cards = blankPaintCards(),
    messageId = 40,
    substitution0 = 124,
    playerName = "GOLD",
    levelDisplay = 6,
  }
  Interface.paint(award.graphics, award.assets, { view = awardInner }, award.plan)
  local awardText = nil
  for _, call in ipairs(award.calls) do
    if call.kind == "text" and call.font == "text1" and call.y == 152 then
      awardText = joinedGlyphText(call.tokens)
    end
  end
  Assert.equal(awardText, "124 coins, GOLD", "the award message substitutes the earned amount and player name")
  -- Small window prints instantly regardless of the printer count.
  local small = paintFixture()
  local smallInner = {
    screenRole = "coins",
    cards = blankPaintCards(),
    messageId = 31,
    substitution0 = 3,
    substitution1 = 42,
    printerRevealed = 0,
  }
  Interface.paint(small.graphics, small.assets, { view = smallInner }, small.plan)
  Assert.isTrue(
    drewWindowBox(small.calls, { x = 256 + 16, y = 168, width = 216, height = 16 }),
    "the payout popup prints in the small source window"
  )
  local smallText = textAt(small.calls, "text1", 256 + 16, 168)
  Assert.notNil(smallText, "the small window draws through the first font")
  Assert.equal(joinedGlyphText(smallText.tokens), "3x42", "the small window substitutes face and payout instantly")
  -- Each tutorial screen paints its own information label set.
  local how = paintFixture()
  Interface.paint(
    how.graphics,
    how.assets,
    { view = { screenRole = "howToPlay", cards = blankPaintCards() } },
    how.plan
  )
  Assert.isTrue(
    drewWindowBox(how.calls, { x = 8, y = 120, width = 56, height = 16 }),
    "the how-to-play screen paints its quit label window"
  )
  Assert.isTrue(
    drewWindowBox(how.calls, { x = 8, y = 40, width = 240, height = 48 }),
    "the how-to-play screen paints its first lesson window"
  )
  local memo = paintFixture()
  local memoInner = {
    screenRole = "memoTutorial",
    cards = blankPaintCards(),
    sprites = { subSprites = { { x = 72, y = 56, ticks = 0 }, { x = 136, y = 40, ticks = 32 } } },
  }
  Interface.paint(memo.graphics, memo.assets, { view = memoInner }, memo.plan)
  Assert.isTrue(
    drewWindowBox(memo.calls, { x = 16, y = 56, width = 48, height = 48 }),
    "the memo tutorial paints its open-memo label window"
  )
  Assert.isTrue(drewImageAt(memo.calls, "sub-0-0", 72, 56), "the first tutorial sprite draws at its anchor")
  Assert.isTrue(drewImageAt(memo.calls, "sub-0-0", 136, 40), "the offset tutorial sprite draws its phase frame")
end

-- Paint witnesses every manifest sprite role in its phase: board and
-- side cursors in both palette banks, the pencil variants, the flip
-- effect safe and bomb sequences, the memo panel open and close,
-- flag faces, the selector cursor and exit sprite, and side icons.
function T.tests.paint_draws_manifest_sprites_in_their_phases()
  local Interface = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipInterface",
    "the card game interface paints the committed preparation"
  )
  local function paintWith(sprites, extra)
    local fixture = paintFixture()
    local inner = { screenRole = "coins", cards = blankPaintCards(), sprites = sprites }
    if type(extra) == "table" then
      for key, value in pairs(extra) do
        inner[key] = value
      end
    end
    Interface.paint(fixture.graphics, fixture.assets, { view = inner }, fixture.plan)
    return fixture.calls
  end
  -- Normal board cursor, bank two, advancing frames.
  local calls = paintWith({ cursor = { seq = 18, bank = 2, x = 8, y = 8, ticks = 0 } })
  Assert.isTrue(drewImageAt(calls, "cursor-2-18-0", 256 + 8, 8), "the normal cursor draws bank two sequence 18")
  calls = paintWith({ cursor = { seq = 18, bank = 2, x = 8, y = 8, ticks = 2 } })
  Assert.isTrue(drewImageAt(calls, "cursor-2-18-1", 256 + 8, 8), "the cursor clock advances its frame")
  -- Pencil cursor in the open panel, bank four.
  calls = paintWith({ cursor = { seq = 23, bank = 4, x = 40, y = 40, ticks = 0 } }, { memoOpen = true })
  Assert.isTrue(drewImageAt(calls, "cursor-4-23-0", 256 + 40, 40), "the pencil cursor draws bank four sequence 23")
  -- Side cursors and side icons.
  calls = paintWith({
    cursor = { seq = 7, bank = 2, x = 224, y = 40, ticks = 0 },
    memoIcon = { seq = 5, x = 224, y = 40, ticks = 0 },
    quitIcon = { seq = 2, x = 224, y = 176, ticks = 0 },
  })
  Assert.isTrue(drewImageAt(calls, "cursor-2-7-0", 256 + 224, 40), "the memo side cursor draws sequence 7")
  Assert.isTrue(drewImageAt(calls, "main-5-0", 256 + 224, 40), "the memo side icon draws its rest sequence")
  Assert.isTrue(drewImageAt(calls, "main-2-0", 256 + 224, 176), "the quit side icon draws its rest sequence")
  calls = paintWith({
    cursor = { seq = 4, bank = 4, x = 224, y = 176, ticks = 0 },
    memoIcon = { seq = 6, x = 224, y = 40, ticks = 0 },
    quitIcon = { seq = 3, x = 224, y = 176, ticks = 0 },
  })
  Assert.isTrue(drewImageAt(calls, "cursor-4-4-0", 256 + 224, 176), "the quit side cursor draws sequence 4")
  Assert.isTrue(drewImageAt(calls, "main-6-0", 256 + 224, 40), "the memo icon draws its press sequence")
  Assert.isTrue(drewImageAt(calls, "main-3-0", 256 + 224, 176), "the quit icon draws its press sequence")
  -- Selector: disabled pencil, selector cursor, exit sprite, flags.
  calls = paintWith({
    cursor = { seq = 24, bank = 4, x = 8, y = 8, ticks = 0 },
    memoCursor = { seq = 18, bank = 4, x = 224, y = 128, ticks = 0 },
    exitSprite = { seq = 16, x = 224, y = 128, ticks = 0 },
    panel = { seq = 20, x = 128, y = 96, ticks = 0 },
    flags = {
      { seq = 8, x = 200, y = 80, ticks = 0 },
      { seq = 15, x = 224, y = 80, ticks = 0 },
      { seq = 10, x = 200, y = 104, ticks = 0 },
      { seq = 13, x = 224, y = 104, ticks = 0 },
    },
  }, { memoOpen = true, memoFocused = true })
  Assert.isTrue(drewImageAt(calls, "cursor-4-24-0", 256 + 8, 8), "the disabled pencil draws in the selector")
  Assert.isTrue(drewImageAt(calls, "cursor-4-18-0", 256 + 224, 128), "the selector cursor draws bank four at the exit")
  Assert.isTrue(drewImageAt(calls, "main-16-0", 256 + 224, 128), "the exit sprite draws sequence 16")
  Assert.isTrue(drewImageAt(calls, "main-20-0", 256 + 128, 96), "the panel draws its open sequence")
  Assert.isTrue(drewImageAt(calls, "main-8-0", 256 + 200, 80), "the voltorb flag draws its on sequence")
  Assert.isTrue(drewImageAt(calls, "main-15-0", 256 + 224, 80), "the one flag draws its off sequence")
  Assert.isTrue(drewImageAt(calls, "main-10-0", 256 + 200, 104), "the two flag draws its on sequence")
  Assert.isTrue(drewImageAt(calls, "main-13-0", 256 + 224, 104), "the three flag draws its off sequence")
  -- Exit feedback and the closing panel.
  calls = paintWith({ exitSprite = { seq = 17, x = 224, y = 128, ticks = 0 } })
  Assert.isTrue(drewImageAt(calls, "main-17-0", 256 + 224, 128), "the exit feedback draws sequence 17")
  calls = paintWith({ panel = { seq = 21, x = 128, y = 96, ticks = 0 } })
  Assert.isTrue(drewImageAt(calls, "main-21-0", 256 + 128, 96), "the panel draws its close sequence")
  calls = paintWith({ panel = { seq = 21, x = 128, y = 96, ticks = 99 } })
  Assert.isFalse(drewImageAt(calls, "main-21-1", 256 + 128, 96), "the finished close sequence hides the panel")
  -- Flip effects at the card center: safe sequence 0, bomb sequence 1.
  calls = paintWith({ flipEffect = { seq = 0, x = 84, y = 52, ticks = 0 } })
  Assert.isTrue(drewImageAt(calls, "main-0-0", 256 + 84, 52), "the safe flip effect draws sequence 0 at the center")
  calls = paintWith({ flipEffect = { seq = 1, x = 84, y = 52, ticks = 0 } })
  Assert.isTrue(drewImageAt(calls, "main-1-0", 256 + 84, 52), "the bomb flip effect draws sequence 1 at the center")
end

-- Paint witnesses the source brightness layers: the selector dim
-- covers the board backdrop before sprites and text, and the menu
-- dim covers board layers and sprites while the message window
-- stays lit over it.
function T.tests.paint_dims_board_layers_behind_the_message()
  local Interface = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipInterface",
    "the card game interface paints the committed preparation"
  )
  local fixture = paintFixture()
  local inner = {
    screenRole = "coins",
    cards = blankPaintCards(),
    messageId = 15,
    printerRevealed = 99,
    dimBG0 = -6,
    dimMain = -8,
    sprites = { cursor = { seq = 18, bank = 2, x = 8, y = 8, ticks = 0 } },
  }
  Interface.paint(fixture.graphics, fixture.assets, { view = inner }, fixture.plan)
  local function firstIndex(predicate)
    for index, call in ipairs(fixture.calls) do
      if predicate(call) then
        return index
      end
    end
    return nil
  end
  local function dimRectAt(alpha)
    for index, call in ipairs(fixture.calls) do
      if call.kind == "rect" and call.x == 256 and call.y == 0 then
        local before = fixture.calls[index - 1]
        if before ~= nil and before.kind == "color" and before.a == alpha then
          return index
        end
      end
    end
    return nil
  end
  local dimBG0Index = dimRectAt(6 / 16)
  local dimMainIndex = dimRectAt(8 / 16)
  local cursorAt = firstIndex(function(call)
    return call.kind == "draw" and call.image == "cursor-2-18-0"
  end)
  local windowAt = firstIndex(function(call)
    return call.kind == "window" and call.box.y == 152 and call.box.x == 256 + 16
  end)
  Assert.notNil(dimBG0Index, "the selector dim covers the board pane")
  Assert.notNil(dimMainIndex, "the menu dim covers the board pane")
  Assert.notNil(cursorAt, "the cursor draws")
  Assert.notNil(windowAt, "the message window draws")
  Assert.isTrue(dimBG0Index < cursorAt, "the backdrop dim lands before the sprites")
  Assert.isTrue(cursorAt < dimMainIndex, "the menu dim covers the sprites")
  Assert.isTrue(dimMainIndex < windowAt, "the message window stays lit over the menu dim")
  local lit = paintFixture()
  Interface.paint(lit.graphics, lit.assets, { view = { screenRole = "coins", cards = blankPaintCards() } }, lit.plan)
  for _, call in ipairs(lit.calls) do
    Assert.isFalse(call.kind == "rect" and call.x == 256 and call.y == 0, "an undimmed board draws no dim cover")
  end
end

return T
