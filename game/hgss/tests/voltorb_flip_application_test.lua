-- The retail card game application: entry gates, menus and tutorials,
-- the board focus graph and memo panel, flip/win/loss/quit timing at the
-- fixed tick, live-wallet award payout, terminal reveal and column clear,
-- and the per-open preparation, layout, and disposal lifetime. The real
-- session model, live profile, screen owner, and controller compose
-- behind a synthetic presentation manifest; only the image pool, cue
-- sink, score owner, and draw stream are recording doubles at the host
-- boundary. No ROM data; paint is witnessed through a recording fake.

local Assert = require("tests.support.Assert")
local FieldSaveCoordinator = require("game.hgss.src.field.FieldSaveCoordinator")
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
  }
end

---@return table options the saved presentation options record, a sibling of the profile
local function savedOptions()
  return {
    textFrame = 0,
    textSpeed = "mid",
    battleStyle = "shift",
    battleScene = true,
    soundMode = "stereo",
    battleSpeed = 1,
  }
end

local PROMPT_ASSET = "voltorb-test-prompt-atlas"
local PROMPT_PATH = "assets/generated/voltorb-flip/prompt-test.g4im"
local CURSOR_ASSET = "voltorb-test-continue-cursor-atlas"
local CURSOR_PATH = "assets/generated/voltorb-flip/continue-cursor-test.g4im"
local CURSOR_STYLE_COUNT = 20

-- The prepared continuation-cursor record in its published bundle shape:
-- one pooled atlas path with the source cycle, timing, and placement,
-- and one distinct quad per frame style and cycle phase.
---@return table continuationCursor
local function continuationCursorRecord()
  local quads = {}
  for style = 0, CURSOR_STYLE_COUNT - 1 do
    local phases = {}
    for phase = 0, 2 do
      local quad = { style = style, phase = phase, x = phase * 16, y = style * 16, width = 16, height = 16 }
      function quad:getViewport()
        return self.x, self.y, self.width, self.height
      end
      function quad:getTextureDimensions()
        return 48, CURSOR_STYLE_COUNT * 16
      end
      quad.releases = 0
      function quad:release()
        self.releases = self.releases + 1
      end
      phases[phase] = quad
    end
    quads[style] = phases
  end
  return {
    path = CURSOR_PATH,
    cycle = { 0, 1, 2, 1 },
    framePrinterTicks = 9,
    placement = { x = 240, y = 168, width = 16, height = 16 },
    quads = quads,
  }
end

-- One recording pool-lease double: draws record through the lease draw
-- surface (draw / drawQuad) into the caller's recorder, in the same
-- shape the old graphics.draw recorder captured, so paint assertions
-- keep their meaning while the seam follows production leases.
---@param calls table[] recorder sink for draw calls
---@param image unknown artwork identity recorded as the drawn image
---@return table lease pool-lease-shaped recording double
local function recordingLease(calls, image)
  local lease = { image = image }
  function lease:draw(_, x, y, ...)
    calls[#calls + 1] = { kind = "draw", image = image, x = x, y = y, args = { ... } }
  end
  function lease:drawQuad(_, quad, x, y, ...)
    calls[#calls + 1] = { kind = "draw", image = image, quad = quad, x = x, y = y, args = { quad, x, y, ... } }
  end
  return lease
end

---@return table uiManifest
local function promptUiManifest()
  local function visual()
    return { asset = PROMPT_ASSET, rect = { x = 0, y = 0, width = 48, height = 32 } }
  end
  local styles = {}
  for style = 0, CURSOR_STYLE_COUNT - 1 do
    local phases = {}
    for phase = 0, 2 do
      phases[phase] = { x = phase * 16, y = style * 16, width = 16, height = 16 }
    end
    styles[style] = { phases = phases }
  end
  return {
    assets = {
      [PROMPT_ASSET] = { image = PROMPT_PATH, width = 48, height = 32 },
      [CURSOR_ASSET] = { image = CURSOR_PATH, width = 48, height = CURSOR_STYLE_COUNT * 16 },
    },
    dialogueFrames = {
      count = CURSOR_STYLE_COUNT,
      continueCursor = {
        asset = CURSOR_ASSET,
        cycle = { 0, 1, 2, 1 },
        framePrinterTicks = 9,
        placement = { x = 240, y = 168, width = 16, height = 16 },
        styles = styles,
      },
    },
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
  -- Source-shaped token programs for the messages whose breaks,
  -- substitutions, and lengths drive workflow waits (bank 39
  -- shapes): a one-glyph receipt cannot witness the award
  -- acknowledgment, the quit page break, or the tutorial pages.
  local function glyphs(text)
    local tokens = {}
    for index = 1, #text do
      tokens[#tokens + 1] = { kind = "glyph", code = text:byte(index), text = text:sub(index, index) }
    end
    return tokens
  end
  local function substitution(field, slot)
    return { kind = "substitution", control = 0x0100 + field, args = { slot, 0 } }
  end
  local function cat(...)
    local tokens = {}
    for _, part in ipairs({ ... }) do
      for _, token in ipairs(part) do
        tokens[#tokens + 1] = token
      end
    end
    tokens[#tokens + 1] = { kind = "eos" }
    return tokens
  end
  local promptBreak = { { kind = "prompt_break" } }
  local pageBreak = { { kind = "page_break" } }
  local lineBreak = { { kind = "line_break" } }
  local messages = {}
  for messageId = 0, 43 do
    messages[messageId] = { { kind = "glyph", code = 65, text = "A" }, { kind = "eos" } }
  end
  messages[0] = cat(glyphs("VOLTORB Flip Lv. "), { substitution(50, 0) })
  messages[4] = cat({ substitution(3, 0) }, glyphs("'s"), lineBreak, glyphs("Collected Coins"))
  messages[14] = cat(glyphs("You've gathered 50,000 Coins. You cannot gather any more."), promptBreak)
  messages[15] = cat(glyphs("Play VOLTORB Flip Lv. "), { substitution(50, 0) }, glyphs("?"))
  messages[16] = messages[15]
  messages[20] = cat(glyphs("Which set of info?"))
  messages[25] = cat(
    glyphs("VOLTORB Flip is a game in which you flip over cards."),
    pageBreak,
    glyphs("The first number you flip gives you that many Coins."),
    promptBreak,
    glyphs("From then on, the next number multiplies your total."),
    pageBreak,
    glyphs("But if you flip over a VOLTORB, it is game over."),
    promptBreak
  )
  messages[26] = cat(
    glyphs("The numbers at the side of the board give you a clue."),
    pageBreak,
    glyphs("Consider the hidden totals carefully as you flip."),
    promptBreak
  )
  messages[27] = cat(
    glyphs("Select Open Memo to mark the cards."),
    promptBreak,
    glyphs("Touch the mark again and it will disappear."),
    promptBreak
  )
  messages[33] = cat(
    glyphs("Game clear!"),
    promptBreak,
    glyphs("You've found all the hidden cards."),
    promptBreak,
    glyphs("The game is now over."),
    promptBreak
  )
  messages[34] = cat(
    glyphs("If you quit now, you will receive "),
    { substitution(53, 0) },
    glyphs(" Coin(s)."),
    pageBreak,
    glyphs("Will you quit?")
  )
  messages[37] = cat(glyphs("You haven't found any Coins!"), lineBreak, glyphs("Are you sure you want to quit?"))
  messages[40] = cat(
    { substitution(3, 1) },
    lineBreak,
    glyphs("received "),
    { substitution(53, 0) },
    glyphs(" Coin(s)!"),
    promptBreak
  )
  messages[41] = cat(glyphs("Advanced to Game Lv. "), { substitution(50, 0) }, glyphs("!"), promptBreak)
  local listTiles = {}
  for tileId = 0, 26 do
    listTiles[tileId] = imageRecord(2, 8, 8)
  end
  local ink = { r = 1, g = 2, b = 3 }
  local manifest = {
    schema = "g4-voltorb-flip-v1",
    versionId = "heartgold",
    screens = screens,
    cards = {
      shared = { back = imageRecord(2, 24, 24), edge = imageRecord(2, 24, 24), backAngle = imageRecord(2, 24, 24) },
      faces = faces,
    },
    memo = memo,
    list = { tiles = listTiles },
    hint = { pointsDigits = pointsDigits, voltorbDigits = voltorbDigits },
    coinDigits = coinDigits,
    animations = { main = main, cursor = cursor, sub = { [0] = sequenceRecord(3) } },
    messages = messages,
    palette = {
      main = { foreground = ink, shadow = { r = 4, g = 5, b = 6 }, background = { r = 7, g = 8, b = 9, a = 1 } },
      subLabel = { foreground = ink, shadow = { r = 4, g = 5, b = 6 }, background = { r = 7, g = 8, b = 9, a = 1 } },
      title = { foreground = ink, shadow = { r = 4, g = 5, b = 6 }, background = { r = 7, g = 8, b = 9, a = 1 } },
      boardLabel = { foreground = ink, shadow = { r = 4, g = 5, b = 6 }, background = { r = 7, g = 8, b = 9, a = 1 } },
      listNormal = { foreground = ink, shadow = { r = 4, g = 5, b = 6 }, background = { r = 7, g = 8, b = 9 } },
      listSelected = {
        foreground = { r = 10, g = 11, b = 12 },
        shadow = { r = 13, g = 14, b = 15 },
        background = { r = 16, g = 17, b = 18 },
      },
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
        "SEQ_SE_DP_BUTTON9",
      },
    },
  }
  -- The fixture satisfies the closed manifest contract (known
  -- version, canonical per-role paths) so real-lease tests load it
  -- through the same validation as a compiled bundle. Animation
  -- frames keep the shared test image: the contract does not
  -- canonicalize frame paths.
  local dir = "assets/generated/voltorb-flip"
  local function setPath(record, stem)
    record.path = dir .. "/" .. stem .. ".g4im"
  end
  for role, record in pairs(manifest.screens) do
    setPath(record, "screen-" .. role)
  end
  setPath(manifest.cards.shared.back, "card-back")
  setPath(manifest.cards.shared.edge, "card-edge")
  setPath(manifest.cards.shared.backAngle, "card-back-angle")
  for face = 0, 3 do
    setPath(manifest.cards.faces[face].angle, "card-face-" .. face .. "-angle")
    setPath(manifest.cards.faces[face].front, "card-face-" .. face .. "-front")
  end
  for flag, record in pairs(manifest.memo) do
    setPath(record, "memo-" .. flag)
  end
  for digit = 0, 9 do
    setPath(manifest.hint.pointsDigits[digit], "hint-points-" .. digit)
    setPath(manifest.coinDigits[digit], "coin-digit-" .. digit)
  end
  for digit = 0, 5 do
    setPath(manifest.hint.voltorbDigits[digit], "hint-voltorb-" .. digit)
  end
  for tileId, record in pairs(manifest.list.tiles) do
    setPath(record, "list-tile-" .. tileId)
  end
  return manifest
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
    local lease = { _pool = pool, _released = false, path = record.path, image = image, width = 48, height = 32 }
    function lease:draw(graphics, x, y, ...)
      graphics.draw(self.image, x, y, ...)
    end
    function lease:drawQuad(graphics, quad, x, y, ...)
      graphics.draw(self.image, quad, x, y, ...)
    end
    return lease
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
        local assets = {
          manifest = harness.manifest,
          images = { [CURSOR_PATH] = recordingLease({}, "continue-cursor-image") },
          continuationCursor = continuationCursorRecord(),
          renderer = { drawPair = function() end },
          prompt = { draw = function() end, release = function() end },
          text0 = {},
          text1 = {},
          text4 = {},
          window = {},
        }
        if harness.omitCursor == true then
          assets.continuationCursor = nil
        end
        return { kind = "ready", assets = assets }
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
  if root.promptPending == true then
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
    omitCursor = opts.omitCursor == true,
  }
  local stream = drawStream()
  harness.stream = stream
  stream.beginRound(opts.selection or 0)
  harness.profile = liveProfile(opts.coins or 100)
  harness.options = opts.options or savedOptions()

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

  local messages = harness.manifest.messages

  local Controller = controllerModule()
  -- The audio playing gates are required collaborators: the fake
  -- answers idle unless the scenario blocks a sequence/fanfare for
  -- a tick window (opts.blockEffect / opts.blockEffectUntil /
  -- opts.blockFanfareUntil).
  local function isEffectPlaying(sequence)
    if opts.blockEffect ~= nil and sequence == opts.blockEffect and harness.tick < (opts.blockEffectUntil or 0) then
      return true
    end
    return false
  end
  local function isFanfarePlaying()
    return harness.tick < (opts.blockFanfareUntil or 0)
  end
  -- The all-SE query behind the flip-outcome and award waits: blocked
  -- independently of any named sequence via opts.blockAnyEffectUntil.
  local function isAnyEffectPlaying()
    return harness.tick < (opts.blockAnyEffectUntil or 0)
  end
  harness.controller = Controller.new({
    model = harness.model,
    draw = draw,
    profile = harness.profile,
    gameStats = stats,
    effect = cueEffect,
    isEffectPlaying = isEffectPlaying,
    isAnyEffectPlaying = isAnyEffectPlaying,
    isFanfarePlaying = isFanfarePlaying,
    messages = messages,
    promptShape = promptShape(),
    uiManifest = opts.uiManifest or promptUiManifest(),
    text = textFake,
    options = harness.options,
  })

  if opts.realResources == true then
    local Resources = resourcesModule()
    harness.pool = recordingPool(opts.failPath)
    local derived = {
      requestVoltorbFlip = function()
        harness.derivedRequests = (harness.derivedRequests or 0) + 1
        if opts.derivedFailure ~= nil then
          return nil, opts.derivedFailure
        end
        return true
      end,
    }
    harness.derived = derived
    harness.paintCalls = {}
    local function recordingText(name)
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
      function renderer:drawLineWithPalette(tokens, x, y, palette)
        harness.paintCalls[#harness.paintCalls + 1] = { kind = "text", font = name, x = x, y = y, palette = palette }
      end
      return renderer
    end
    harness.text0 = recordingText("text0")
    harness.text1 = recordingText("text1")
    harness.text4 = recordingText("text4")
    harness.windowRenderer = {
      drawWindow = function(_, box)
        harness.paintCalls[#harness.paintCalls + 1] = { kind = "window", box = box }
      end,
    }
    local manifestForFs = harness.manifest
    if opts.incompleteManifest == true then
      manifestForFs = { schema = harness.manifest.schema }
    end
    local owner = Resources.new({
      cacheFs = manifestCacheFs(manifestForFs),
      graphics = opts.graphics or (love and love.graphics or nil),
      imagePool = harness.pool,
      derivedAssets = derived,
      uiManifest = opts.uiManifest or promptUiManifest(),
      text0 = harness.text0,
      text1 = harness.text1,
      text4 = harness.text4,
      window = harness.windowRenderer,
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
    overrides = opts.overrides or {},
  })
  return harness
end

---@param harness table
---@param events table[]?
local function step(harness, events)
  -- Input is admitted only on a fully visible, settled plan: while
  -- the entry fade or a memo panel animation runs, idle ticks pass
  -- first (the production screen drops input in those windows).
  if events ~= nil and #events > 0 then
    for _ = 1, 40 do
      local status = harness.screen:status()
      local view = status.view
      local panel = type(view) == "table" and type(view.sprites) == "table" and view.sprites.panel or nil
      local busy = type(status.brightness) == "number" and status.brightness > 0
      if type(view) == "table" and view.memoPending == true then
        busy = true
      end
      if type(panel) == "table" and (panel.seq == 20 or panel.seq == 21) and (panel.ticks or 0) < 8 then
        busy = true
      end
      if not busy then
        break
      end
      harness.tick = harness.tick + 1
      harness.screen:updateFixed({})
    end
  end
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

-- Sends one sampled tick built by a real field input: UI directions are
-- pressed in the given callback order (with any fresh buttons), snapped
-- through the screen's own input profile, and delivered that same tick.
local CHORD_FIELD_DIRECTIONS = {
  up = { "north", "key:w" },
  down = { "south", "key:s" },
  left = { "west", "key:a" },
  right = { "east", "key:d" },
}

---@param harness table
---@param snapshot table[]
local function deliverSnapshot(harness, snapshot)
  harness.tick = harness.tick + 1
  harness.screen:updateFixed(snapshot)
end

---@param harness table
---@param directions string[] UI directions in physical press order
---@param extras table<string, boolean>? fresh confirm, cancel, and X presses in the same tick
---@return table input the field input that sampled the chord, still holding its sources
local function sendDirectionChord(harness, directions, extras)
  local FieldInput = require("libs.hgss.src.field.FieldInput")
  local input = FieldInput.new()
  input:beginUi(harness.tick)
  for _, direction in ipairs(directions) do
    local mapping = CHORD_FIELD_DIRECTIONS[direction]
    Assert.notNil(mapping, "chord directions are known")
    assert(mapping ~= nil, "chord direction asserted above")
    input:pressDirection(mapping[1], mapping[2])
  end
  if extras ~= nil and extras.confirm == true then
    input:pressAction("key:z")
  end
  if extras ~= nil and extras.cancel == true then
    input:pressCancel("key:backspace")
  end
  if extras ~= nil and extras.x == true then
    input:pressUiButton("x", "key:x")
  end
  local snapshot = input:uiSnapshot(harness.tick, harness.screen.uiInput)
  deliverSnapshot(harness, snapshot)
  return input
end

-- Delivers one held snapshot per tick so a chord's repeat cadence lands
-- on the screen exactly as the host would sample it.
---@param harness table
---@param input table
---@param ticks integer
local function advanceHeldChord(harness, input, ticks)
  for _ = 1, ticks do
    deliverSnapshot(harness, input:uiSnapshot(harness.tick, harness.screen.uiInput))
  end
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

-- Waits for a message id, acknowledging prompt/page printer waits
-- along the way (the win and award receipts wait at each break).
---@param harness table
---@param messageId integer
---@param label string
---@return table view
local function waitMessageThroughPrompts(harness, messageId, label)
  attach(harness)
  for _ = 1, 6000 do
    local view = harness:view()
    if currentMessageId(view) == messageId then
      return view
    end
    if view.printerWaiting == true then
      confirmPress(harness)
    else
      step(harness, {})
    end
  end
  Assert.isTrue(false, label .. " (last: " .. viewSummary(harness:view()) .. ")")
  return harness:view()
end

-- Waits until the shared quit prompt itself is open (its message
-- finished printing), the first moment prompt input is admitted.
-- A page break inside the message waits for acknowledgment first:
-- press confirm only while the printer is actually waiting, never
-- once the prompt itself owns the press.
---@param harness table
---@param label string
local function waitPrompt(harness, label)
  attach(harness)
  for _ = 1, 4000 do
    local view = harness:view()
    if promptSelectedOf(view) ~= nil and type(view.prompt) == "table" and view.prompt.active == true then
      return view
    end
    if view.printerWaiting == true then
      confirmPress(harness)
    else
      step(harness, {})
    end
  end
  local view = harness:view()
  Assert.isTrue(promptSelectedOf(view) ~= nil, label .. " (last: " .. viewSummary(view) .. ")")
  return view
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

-- Every cue that reaches the audio dispatcher is a real catalog
-- sequence: synthetic scene tokens and bank/group identities never
-- cross the effect sink, and no music replaces a resource-only load.
---@param harness table
---@param label string
local function assertEffectCuesAreRealSequences(harness, label)
  local real = {}
  for _, symbol in ipairs(harness.manifest.audio.sequences) do
    real[symbol] = true
  end
  Assert.equal(cueCount(harness, "effect:scene:"), 0, label .. ": no synthetic scene cue reaches the dispatcher")
  for _, cue in ipairs(harness.cues) do
    if cue.name:sub(1, 7) == "effect:" then
      local sequence = cue.name:sub(8)
      Assert.isTrue(
        real[sequence] == true,
        label .. ": dispatched cue is a real sequence, not a scene or bank identity: " .. sequence
      )
    end
  end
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
    if harness:view().printerWaiting == true then
      confirmPress(harness)
    else
      step(harness, {})
    end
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
    if card == nil or cardArtOf(card) ~= "front" then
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
  -- The award receipt's trailing prompt waits for acknowledgment
  -- before the reveal can start: press only while waiting.
  attach(harness)
  for _ = 1, 4000 do
    local view = harness:view()
    if allFacesShown(view) then
      break
    end
    if view.printerWaiting == true then
      confirmPress(harness)
    else
      step(harness, {})
    end
  end
  Assert.isTrue(allFacesShown(harness:view()), label .. ": every hidden face is revealed at the terminal")
  for cardId = 0, 24 do
    Assert.deepEqual(
      memoFlagsOf(cardOf(harness:view(), cardId)),
      { voltorb = false, one = false, two = false, three = false },
      label .. ": the terminal reveal clears memo paint on card " .. cardId
    )
  end
  confirmPress(harness)
  for _ = 1, 6000 do
    local view = harness:view()
    local message = currentMessageId(view)
    if message == 14 or message == 15 or message == 16 or #menuOptionsOf(view) > 0 then
      return view
    end
    if view.printerWaiting == true then
      confirmPress(harness)
    else
      step(harness, {})
    end
  end
  Assert.isTrue(false, label .. ": the cleared board reaches the next gate")
  return harness:view()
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
  Assert.equal(cueCount(harness, "effect:scene:"), 0, "entry emits no synthetic scene cue to the audio dispatcher")
  Assert.equal(cueCount(harness, "BANK_SE_COIN"), 0, "the sound-only scene never plays a bank as music")
  assertEffectCuesAreRealSequences(harness, "entry")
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
    Assert.equal(focusOf(harness:view()), want, label)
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
  Assert.equal(focusOf(harness:view()), 0, "X from a side control resets the grid cursor to the first card")
  Assert.isTrue(memoFocusedOf(harness:view()), "X from a side control enters the flag selector on the same press")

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
  touchCard(harness, 5)
  Assert.equal(focusOf(harness:view()), 0, "touching a card in the selector changes no selection")
  Assert.equal(harness.stream.count, drawsBefore, "dead touches draw nothing")

  -- Touch memo mode: flag touches toggle independently on the selected
  -- card, and touching another card only moves the selection. The
  -- selector X opened above closes on the memo control touch, and a
  -- second touch reopens the panel in touch play.
  touchNative(harness, 224, 40)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == false
  end, 60, "touching Open Memo in selector play closes the panel")
  touchNative(harness, 224, 40)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == true
  end, 60, "touching Open Memo opens the panel")
  Assert.isFalse(memoFocusedOf(harness:view()), "touching Open Memo opens touch memo play, not the selector")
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
  -- closing the panel. Touch memo play carries no mode-switch lag
  -- in the source (the grid handler's lag flag is never enabled), so
  -- the first A edge after touch play opens the selector at once.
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
  navigatePress(harness, "right")
  Assert.equal(memoSelectorOf(harness:view()), 3, "right reaches the three flag")
  navigatePress(harness, "down")
  Assert.equal(memoSelectorOf(harness:view()), 4, "down from the three flag reaches the selector exit")
  navigatePress(harness, "up")
  Assert.equal(
    memoSelectorOf(harness:view()),
    3,
    "up from the exit restores the three flag when it was the predecessor"
  )
  navigatePress(harness, "left")
  Assert.equal(memoSelectorOf(harness:view()), 2, "left steps back to the two flag")
  navigatePress(harness, "left")
  Assert.equal(memoSelectorOf(harness:view()), 1, "left steps to the one flag")
  confirmPress(harness)
  Assert.isFalse(memoFlagsOf(cardOf(harness:view(), 9)).one, "confirming a flag in the selector toggles it")
  -- A successful toggle stays in selector play on the same flag:
  -- the source memo-buttons loop leaves only via exit/B/X/quit.
  Assert.isTrue(memoFocusedOf(harness:view()), "a successful selector toggle stays in selector play")
  Assert.equal(memoSelectorOf(harness:view()), 1, "the selector stays on the toggled flag")
  Assert.isTrue(memoOpenOf(harness:view()) == true, "the toggled selector keeps the panel open")
  confirmPress(harness)
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 9)).one, "confirming again toggles the same flag back on")
  Assert.isTrue(memoFocusedOf(harness:view()), "the second toggle also stays in the selector")
  cancelPress(harness)
  Assert.isFalse(memoFocusedOf(harness:view()), "B leaves the flag selector")
  Assert.isTrue(memoOpenOf(harness:view()) == true, "B from the selector keeps the memo panel open")
  Assert.equal(focusOf(harness:view()), 9, "leaving the selector returns to the selected card")
  -- Wait out the selector exit tidy before touching Quit: input
  -- during the exit feedback is dropped by the source handler.
  for _ = 1, 12 do
    step(harness, {})
  end
  touchNative(harness, 224, 176)
  waitMessage(harness, 37, "touching Quit in memo play opens the empty-payout confirmation")
  waitPrompt(harness, "the quit prompt opens after its message")
  cancelPress(harness)
  waitFor(harness, function(view)
    return view.boardActive == true
  end, 300, "answering No in memo play restores the closed board")
  Assert.isTrue(memoOpenOf(harness:view()) == false, "answering No from memo play returns to the closed board")
  Assert.equal(focusOf(harness:view()), "quit", "answering No from memo play keeps the quit plate focus the touch set")
  Assert.equal(harness.stream.count, drawsBefore, "memo work draws nothing")

  -- B from open memo touch play closes the panel; B from plain board
  -- play opens the quit confirmation and its No restores play.
  touchNative(harness, 224, 40)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == true
  end, 60, "the panel reopens by touch")
  cancelPress(harness)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == false
  end, 60, "B from open memo play closes the panel")
  cancelPress(harness)
  waitMessage(harness, 37, "B from board play opens the empty-payout quit confirmation")
  waitPrompt(harness, "the quit prompt opens after its message")
  cancelPress(harness)
  waitFor(harness, function(view)
    return view.boardActive == true
  end, 300, "declining the quit restores board play")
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
-- column clear, and a win with its live award payout and level advance.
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
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == false
  end, 60, "setup closes the panel before play")

  -- Flip stages advance on the source frame pattern: stages appear in
  -- order, one idle tick sits between the edge and the first face, and
  -- the model flip commits exactly at that first face stage. The memo
  -- touches above carry no mode-switch lag, so this first A edge
  -- starts the flip.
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
  Assert.equal(
    cueCount(harness, "SEQ_SE_GS_PANERU_MEKURU", flipAt),
    2,
    "the flip plays its source turn cue at anim begin and first step"
  )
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
  assertEffectCuesAreRealSequences(harness, "loss journey")
  harness.screen:dispose()

  -- A win: fanfare and message, then the award paying the live wallet
  -- one coin per tick under its count, then the level advance.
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
  waitMessageThroughPrompts(win, 40, "the award prints its earned message")
  for _ = 1, 3 do
    step(win, {})
  end
  Assert.isTrue(win.profile.coins > 100 and win.profile.coins < 124, "the award is still paying the live wallet before counting completes")
  Assert.equal(totalDisplayOf(win:view()), win.profile.coins, "the displayed wallet is the live wallet mid-count")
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
  -- The final cue plays on the tick after the display reaches zero.
  step(win, {})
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
  Assert.equal(cueCount(win, "effect:scene:", winAt), 0, "the award emits no synthetic scene cue to the dispatcher")
  local firstPayoutOne, payoutLast = nil, nil
  for index = winAt + 1, #win.cues do
    local name = win.cues[index].name
    if firstPayoutOne == nil and name:find("SEQ_SE_GS_COIN_PAYOUT_ONE", 1, true) ~= nil then
      firstPayoutOne = index
    end
    if name:find("SEQ_SE_GS_COIN_PAYOUT_LAST", 1, true) ~= nil then
      payoutLast = index
    end
  end
  Assert.notNil(firstPayoutOne, "award counting starts with its first payout cue")
  Assert.notNil(payoutLast, "award counting ends with its final payout cue")
  assert(firstPayoutOne ~= nil and payoutLast ~= nil, "payout cue order asserted above")
  Assert.isTrue(
    firstPayoutOne < payoutLast,
    "the first payout cue precedes the final payout cue in the award sequence"
  )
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
  assertEffectCuesAreRealSequences(win, "win, level advance, and level drop journey")
  win.screen:dispose()
end

-- A won board advances the game to its second level with the title
-- matching it. Returning from a tutorial repaints the title as the
-- first level exactly at the black swap, while the actual level, the
-- printed messages, the draw stream, the wallet, and the score stay
-- put; the next generated round repaints the actual level again,
-- even when the level itself did not change.
function T.tests.tutorial_return_repaints_the_level_label_without_changing_the_game()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "tutorial label journey entry")
  flipByTouch(harness, 2, "winning flip one")
  flipByTouch(harness, 7, "winning flip two")
  flipByTouch(harness, 10, "winning flip three")
  flipByTouch(harness, 21, "winning flip four")
  waitMessage(harness, 33, "the win prints its clear message")
  waitMessageThroughPrompts(harness, 40, "the award prints its earned message")
  local awardShown = false
  for _ = 1, 300 do
    step(harness, {})
    local view = harness:view()
    if payoutDisplayOf(view) == 0 and totalDisplayOf(view) == 124 then
      awardShown = true
      break
    end
  end
  Assert.isTrue(awardShown, "the award count reaches the settled wallet")
  Assert.equal(harness.profile.coins, 124, "the won board pays its award once")
  harness.stream.beginRound(0)
  revealAndClear(harness, "the won board reveals and clears")
  enterMainMenu(harness, "the advanced session returns to the main menu")
  local advanced = harness:view()
  Assert.isTrue(advanced.level >= 2, "the won board advances the actual level")
  Assert.equal(advanced.levelDisplay, advanced.level, "the level label matches the actual level before any tutorial")
  Assert.equal(advanced.substitution0, advanced.level, "the main menu message prints the actual level")

  local drawsBefore = harness.stream.count
  local statsBefore = #harness.statsEvents
  navigatePress(harness, "down")
  confirmPress(harness)
  waitMenu(harness, { 21, 22, 23, 24 }, "Game Info lists its four choices")
  Assert.equal(
    harness:view().levelDisplay,
    harness:view().level,
    "the level label still matches the actual level in Game Info"
  )

  -- The first tutorial, watched tick by tick through both fades: the
  -- label holds through entry and through the partial return fade,
  -- then repaints as the first level at the black swap alone.
  confirmPress(harness)
  waitFor(harness, function(view)
    return view.screenRole == "howToPlay" and view.subBrightness == 0
  end, 2000, "the first tutorial fades in")
  Assert.equal(harness:view().levelDisplay, harness:view().level, "entering a tutorial does not repaint the level label")
  waitMessage(harness, 25, "the first tutorial prints its message")
  local sawReturnFade = false
  for _ = 1, 6000 do
    local view = harness:view()
    if view.screenRole == "howToPlay" and type(view.subBrightness) == "number" and view.subBrightness > 0 then
      sawReturnFade = true
      break
    end
    if view.printerWaiting == true then
      confirmPress(harness)
    else
      step(harness, {})
    end
  end
  Assert.isTrue(sawReturnFade, "completing the tutorial starts the return fade")
  Assert.equal(
    harness:view().levelDisplay,
    harness:view().level,
    "a partial return fade does not repaint the level label"
  )
  waitFor(harness, function(view)
    return view.screenRole == "coins"
  end, 200, "the return fade reaches the black swap")
  local atBlack = harness:view()
  Assert.equal(atBlack.subBrightness, 16, "the screen role swaps at black")
  Assert.equal(atBlack.levelDisplay, 1, "returning from a tutorial repaints the level label as the first level at black")
  Assert.isTrue(atBlack.level >= 2, "the tutorial return leaves the actual level unchanged")
  waitMenu(harness, { 21, 22, 23, 24 }, "the return reaches Game Info")
  for _ = 1, 5 do
    local repeated = harness:view()
    Assert.equal(repeated.levelDisplay, 1, "repeated projection keeps the repainted level label")
    Assert.isTrue(repeated.level >= 2, "repeated projection leaves the actual level alone")
  end
  Assert.equal(harness.stream.count, drawsBefore, "the tutorial draws nothing")
  Assert.equal(harness.profile.coins, 124, "the tutorial moves no coins")
  Assert.equal(#harness.statsEvents, statsBefore, "the tutorial awards no score")

  -- Every remaining tutorial returns to Game Info the same way, with
  -- the repainted label and the actual game state untouched.
  local function acknowledgeUntilCoinsMessage(label)
    for _ = 1, 6000 do
      if currentMessageId(harness:view()) == 20 then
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
  local function visitTutorial(downs, messageId, label)
    for _ = 1, downs do
      navigatePress(harness, "down")
    end
    confirmPress(harness)
    waitMessage(harness, messageId, label .. " prints its message")
    acknowledgeUntilCoinsMessage(label .. " returns to Game Info")
    waitMenu(harness, { 21, 22, 23, 24 }, label .. " returns to Game Info")
    Assert.equal(harness:view().levelDisplay, 1, label .. " keeps the repainted first-level label")
    Assert.isTrue(harness:view().level >= 2, label .. " leaves the actual level unchanged")
    Assert.equal(harness.stream.count, drawsBefore, label .. " draws nothing")
    Assert.equal(harness.profile.coins, 124, label .. " moves no coins")
    Assert.equal(#harness.statsEvents, statsBefore, label .. " awards no score")
  end
  visitTutorial(1, 26, "Hint")
  visitTutorial(2, 27, "About Memos")

  -- The repainted label stands through the main menu and the board,
  -- while the printed menu message still carries the actual level.
  navigatePress(harness, "down")
  navigatePress(harness, "down")
  navigatePress(harness, "down")
  confirmPress(harness)
  enterMainMenu(harness, "Return from Game Info reaches the main menu")
  local menuView = harness:view()
  Assert.equal(menuView.levelDisplay, 1, "the repainted label stands at the main menu")
  Assert.isTrue(menuView.level >= 2, "the actual level stands at the main menu")
  Assert.equal(menuView.substitution0, menuView.level, "the main menu message still prints the actual level")
  enterBoard(harness, "the board opens after the tutorials")
  Assert.equal(harness:view().levelDisplay, 1, "the repainted label stands on the board")
  Assert.isTrue(harness:view().level >= 2, "the actual level stands on the board")

  -- Losing this board after safe reveals holds the level; generating
  -- the next round repaints the label with that unchanged level.
  flipByTouch(harness, 2, "holding flip one")
  flipByTouch(harness, 17, "holding flip two")
  touchCard(harness, 12)
  waitMessage(harness, 32, "the Voltorb prints the zero-coins message")
  harness.stream.beginRound(0)
  revealAndClear(harness, "the held board reveals and clears")
  enterMainMenu(harness, "the held level returns to the main menu")
  local held = harness:view()
  Assert.isTrue(held.level >= 2, "the lost board holds its level")
  Assert.equal(
    held.levelDisplay,
    held.level,
    "the next generated round repaints the actual level even when it is unchanged"
  )
  Assert.equal(held.substitution0, held.level, "the returning main menu message prints the actual level")
  Assert.equal(harness.profile.coins, 124, "the lost board deposits nothing")

  -- A second tutorial return repaints the label again.
  local drawsBeforeSecond = harness.stream.count
  navigatePress(harness, "down")
  confirmPress(harness)
  waitMenu(harness, { 21, 22, 23, 24 }, "Game Info lists its four choices again")
  navigatePress(harness, "down")
  confirmPress(harness)
  waitMessage(harness, 26, "Hint prints its message again")
  acknowledgeUntilCoinsMessage("Hint returns to Game Info again")
  waitMenu(harness, { 21, 22, 23, 24 }, "Hint returns to Game Info again")
  Assert.equal(harness:view().levelDisplay, 1, "a repeated tutorial return repaints the first-level label again")
  Assert.isTrue(harness:view().level >= 2, "the repeated tutorial leaves the actual level unchanged")
  Assert.equal(harness.stream.count, drawsBeforeSecond, "the repeated tutorial draws nothing")
  Assert.equal(harness.profile.coins, 124, "the repeated tutorial moves no coins")
  harness.screen:dispose()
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
    waitPrompt(harness, label .. ": the prompt opens after its message prints")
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
  waitPrompt(harness, "the control-opened prompt opens after its message")
  Assert.equal(promptSelectedOf(harness:view()), "yes", "the control-opened prompt starts on Yes")
  cancelPress(harness)
  -- Declining preserves the quit-plate cursor (source behavior);
  -- step back onto the grid before settling so the helper's
  -- periodic confirm cannot reopen the quit prompt.
  advanceUntil(harness, function(view)
    return view.boardActive == true
  end, 120, "the second decline returns to board play")
  Assert.equal(focusOf(harness:view()), "quit", "declining keeps the cursor on the Quit control")
  navigatePress(harness, "left")
  settleBoard(harness, "the second decline: B answers No in the prompt")
  Assert.equal(harness.profile.coins, 49990, "answering No moves no coins")

  openQuit("the confirming quit opening")
  confirmPress(harness)
  waitMessage(harness, 40, "a confirmed quit prints its award message")
  for _ = 1, 3 do
    step(harness, {})
  end
  Assert.equal(harness.profile.coins, 49993, "a confirmed quit credits its earned payout into the live wallet")
  harness.stream.beginRound(0)
  revealAndClear(harness, "the quit board reveals and clears")
  enterMainMenu(harness, "the quit returns to the main menu")
  Assert.equal(harness.profile.coins, 49993, "the quit award lands exactly once")

  enterBoard(harness, "the zero-payout quit journey")
  cancelPress(harness)
  waitMessage(harness, 37, "quitting with no payout prints its empty message")
  waitPrompt(harness, "the empty-quit prompt opens after its message")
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
  waitMessageThroughPrompts(harness, 40, "the capped win prints its earned message")
  for _ = 1, 3 do
    step(harness, {})
  end
  Assert.isTrue(harness.profile.coins < 50000, "the capped award is still paying the live wallet")
  Assert.equal(totalDisplayOf(harness:view()), harness.profile.coins, "the capped display is the live wallet mid-count")
  local drawsAtCap = harness.stream.count
  revealAndClear(harness, "the capped board reveals and clears")
  waitMessage(harness, 14, "a wallet filled by the award prints the full message after clearing")
  Assert.equal(harness.stream.count, drawsAtCap, "the filled wallet generates no next board")
  Assert.equal(totalDisplayOf(harness:view()), 50000, "the capped display stops at the wallet cap")
  takeClosedResult(harness, "the capped session exits after the reveal")
  Assert.equal(harness.profile.coins, 50000, "the capped balance is preserved")
  harness.screen:dispose()
end

-- A wallet one award below the cap: the displayed total fills on
-- its own tick, the next tick finishes the count, and no skip press
-- is involved. Exactly one final payout cue plays and the settled
-- balance never moves again.
function T.tests.capped_award_count_ends_on_the_tick_after_the_wallet_fills()
  local harness = openHarness({ coins = 49993 })
  attach(harness)
  enterBoard(harness, "capped award entry")
  flipByTouch(harness, 2, "capped award flip one")
  flipByTouch(harness, 7, "capped award flip two")
  flipByTouch(harness, 10, "capped award flip three")
  flipByTouch(harness, 21, "capped award flip four")
  waitMessageThroughPrompts(harness, 40, "the capped award prints its earned message")
  Assert.equal(harness.profile.coins, 49994, "the first award coin is live at award start, not the whole capped payout")
  local earned = harness:view().earnedDisplay
  Assert.isTrue(type(earned) == "number" and earned > 7, "the capped journey earns more than the fitting part")
  local totals = {}
  local steps = 0
  while cueCount(harness, "SEQ_SE_GS_COIN_PAYOUT_LAST") == 0 and steps < 30 do
    step(harness, {})
    steps = steps + 1
    totals[#totals + 1] = totalDisplayOf(harness:view())
  end
  Assert.equal(totals[1], 49995, "the first award tick after entry shows the next fitting coin")
  Assert.isTrue(steps <= 8, "the count ends the tick after the displayed wallet fills, took " .. steps)
  Assert.equal(cueCount(harness, "SEQ_SE_GS_COIN_PAYOUT_LAST"), 1, "the final payout cue plays exactly once")
  Assert.isTrue(cueCount(harness, "SEQ_SE_GS_COIN_PAYOUT_ONE") <= 3, "no long invisible count plays tick cues")
  Assert.equal(totalDisplayOf(harness:view()), 50000, "the displayed wallet stays at the cap")
  Assert.equal(harness.profile.coins, 50000, "no duplicate credit follows the capped count")
  assertEffectCuesAreRealSequences(harness, "capped award")
  harness.screen:dispose()
end

-- Display loss mid-round: when the resolver returns the valid
-- inactive plan (empty panes), painting draws nothing instead of
-- asserting a missing token, direct commands and prompt input
-- mutate nothing, and restoring a usable layout resumes the round.
function T.tests.inactive_layout_paints_nothing_and_mutates_nothing()
  local Interface = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipInterface",
    "the card game interface paints the committed preparation"
  )
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "inactive layout entry")
  flipByTouch(harness, 0, "inactive layout setup flip")
  local focusBefore = focusOf(harness:view())
  local faceBefore = cardOf(harness:view(), 0).face
  local blockedTopology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 512, height = 192 },
    role = "world",
    touch = true,
    occupiedRegions = { { x = 0, y = 0, width = 512, height = 192 } },
  })
  local blocked = {
    width = 512,
    height = 192,
    topology = blockedTopology,
    pixelRatio = 1,
    signature = "voltorb-test-blocked",
  }
  harness.measurement = blocked
  step(harness, {})
  local plan = getPlan(harness)
  Assert.notNil(plan, "the blocked layout still publishes a plan")
  Assert.equal(#plan.panes, 0, "the blocked layout publishes the inactive empty plan")
  local status = harness:status()
  local paintOk, paintErr = pcall(Interface.paint, {}, status.assets, status, plan)
  Assert.isTrue(paintOk, "the inactive plan paints nothing instead of throwing: " .. tostring(paintErr))
  cancelPress(harness)
  xPress(harness)
  confirmPress(harness)
  navigatePress(harness, "right")
  local view = harness:view()
  Assert.equal(focusOf(view), focusBefore, "no direct command moves focus under an inactive plan")
  Assert.equal(cardOf(view, 0).face, faceBefore, "no direct command flips under an inactive plan")
  Assert.isNil(promptSelectedOf(view), "cancel under an inactive plan opens no quit prompt")
  harness.measurement = dualMeasurement("voltorb-test-dual-restored")
  step(harness, {})
  Assert.isTrue(#getPlan(harness).panes > 0, "restoring the layout republishes panes")
  Assert.equal(cardOf(harness:view(), 0).face, faceBefore, "the same round resumes after restoration")
  cancelPress(harness)
  waitPrompt(harness, "the restored layout opens the quit prompt")
  harness.measurement = blocked
  step(harness, {})
  confirmPress(harness)
  Assert.equal(promptSelectedOf(harness:view()), "yes", "prompt input under an inactive plan accepts nothing")
  Assert.isNil(harness.screen:takeResult(), "the unaccepted prompt exits nothing")
  harness.measurement = dualMeasurement("voltorb-test-dual-restored-again")
  step(harness, {})
  navigatePress(harness, "down")
  confirmPress(harness)
  settleBoard(harness, "declining the prompt after restoration")
  Assert.isNil(promptSelectedOf(harness:view()), "the prompt declines normally once presentation is active")
  harness.screen:dispose()
end

-- A ready plan with panes but no genuine menu token is malformed:
-- publication rejects it before adoption instead of adopting a
-- board the painter and interaction cannot agree on.
function T.tests.ready_plan_without_token_is_rejected_before_adoption()
  local Interface = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipInterface",
    "the card game interface paints the committed preparation"
  )
  local harness = openHarness({
    coins = 100,
    overrides = {
      dualDisplay = function(context, view)
        local plan = Interface.dualDisplay(context, view)
        if view.preparing ~= true then
          plan.content = {}
        end
        return plan
      end,
    },
  })
  attach(harness)
  Assert.throws(function()
    step(harness, {})
  end, "a ready tokenless plan is rejected at publication")
  Assert.deepEqual(harness.statsEvents, {}, "the rejected plan never initializes the workflow")
  Assert.equal(harness.lease._releases(), 0, "the rejected publication releases nothing")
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
  advanceUntil(layoutHarness, function(view)
    return memoOpenOf(view) == true
  end, 60, "layout journey opens memo touch play")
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
  advanceUntil(layoutHarness, function(view)
    return memoOpenOf(view) == false
  end, 60, "layout journey returns to plain board play")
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

  -- Forced teardown during an award keeps the credited coin and
  -- releases the open cleanly.
  local teardown = openHarness({ coins = 100 })
  attach(teardown)
  enterBoard(teardown, "teardown journey entry")
  flipByTouch(teardown, 0, "teardown journey flip")
  cancelPress(teardown)
  waitMessage(teardown, 34, "teardown journey quit message")
  waitPrompt(teardown, "teardown journey prompt opens")
  confirmPress(teardown)
  waitMessage(teardown, 40, "teardown journey award message")
  Assert.equal(teardown.profile.coins, 101, "the award's first coin is live when teardown strikes")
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
  local targetIndex = "assets/generated/voltorb-flip/screen-board.g4im"
  Assert.isTrue(realHarness.pool._byPath()[targetIndex] == 1, "each distinct manifest path borrows exactly once")
  realHarness.screen:dispose()
  Assert.equal(realHarness.pool._live(), 0, "disposal returns every borrowed image")
  Assert.equal(realHarness.pool._released(), borrowed, "every borrow releases exactly once")
  local ownerRelease = realHarness.owner:release()
  Assert.isNil(ownerRelease, "owner release after screen disposal is clean")
  Assert.equal(realHarness.pool._live(), 0, "owner release leaks no image")

  -- A pool failure discards the candidate: the lease reports the
  -- failure and hands every borrow back.
  local failing = openHarness({ coins = 100, realResources = true, failPath = "assets/generated/voltorb-flip/screen-board.g4im" })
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

-- The production draw path: the real scoped lease's committed bundle
-- reaches the painter unchanged, so its fonts, window, and prompt
-- actually draw — including the quit prompt's full shared status
-- inside the board pane transform at a nonzero origin.
function T.tests.production_lease_draws_through_the_committed_bundle()
  local harness = openHarness({ coins = 100, realResources = true })
  attach(harness)
  enterBoard(harness, "production draw board entry")
  local status = harness:status()
  local assets = assert(status.assets, "the ready screen commits its bundle")
  Assert.isTrue(assets.text0 == harness.text0, "the committed bundle carries the prepared Font0 unchanged")
  Assert.isTrue(assets.text4 == harness.text4, "the committed bundle carries the prepared Font4 unchanged")
  Assert.isTrue(assets.window == harness.windowRenderer, "the committed bundle carries the window renderer unchanged")
  local plan = assert(status.presentation, "the ready screen publishes its plan")
  local boardFrame = nil
  for _, pane in ipairs(plan.panes) do
    if pane.id == "controls" then
      boardFrame = pane.placement.frame
    end
  end
  assert(boardFrame ~= nil, "the plan carries the board pane")
  local transforms = {}
  local graphics = {
    draw = function() end,
    setColor = function() end,
    rectangle = function() end,
    push = function()
      transforms[#transforms + 1] = { kind = "push" }
    end,
    pop = function()
      transforms[#transforms + 1] = { kind = "pop" }
    end,
    origin = function()
      transforms[#transforms + 1] = { kind = "origin" }
    end,
    intersectScissor = function()
      transforms[#transforms + 1] = { kind = "scissor" }
    end,
    translate = function(x, y)
      transforms[#transforms + 1] = { kind = "translate", x = x, y = y }
    end,
    scale = function(x, y)
      transforms[#transforms + 1] = { kind = "scale", x = x, y = y }
    end,
  }
  assets.renderer:drawPair(graphics, status, plan)
  local sawBoardLabel, sawFrame = false, false
  for _, call in ipairs(harness.paintCalls) do
    if call.kind == "text" and call.font == "text4" then
      sawBoardLabel = true
    end
    if call.kind == "window" then
      sawFrame = true
    end
  end
  Assert.isTrue(sawBoardLabel, "production paint draws the board memo/quit labels through Font4")
  -- Open the quit prompt and prove its full status paints inside the
  -- board transform at the board pane's origin.
  cancelPress(harness)
  waitMessage(harness, 37, "production draw quit message")
  waitPrompt(harness, "production draw prompt opens")
  local promptDraw = nil
  assets.prompt.draw = function(_, promptStatus)
    promptDraw = { status = promptStatus, transforms = #transforms }
  end
  harness.paintCalls = {}
  transforms = {}
  assets.renderer:drawPair(graphics, harness:status(), harness:status().presentation)
  Assert.notNil(promptDraw, "production paint draws the active quit prompt")
  assert(promptDraw ~= nil, "prompt draw recorded above")
  Assert.isTrue(promptDraw.status.active == true, "the painted prompt status is active")
  Assert.isTrue(
    type(promptDraw.status.selectionHighlighted) == "boolean",
    "the painted prompt carries its highlight phase"
  )
  Assert.notNil(promptDraw.status.buttons, "the painted prompt carries its button rows")
  local sawQuitFrame = false
  for _, call in ipairs(harness.paintCalls) do
    if call.kind == "window" then
      sawQuitFrame = true
    end
  end
  Assert.isTrue(sawQuitFrame, "production paint draws the framed quit message window")
  local promptTransform = nil
  for index = promptDraw.transforms - 1, 1, -1 do
    if transforms[index].kind == "translate" then
      promptTransform = transforms[index]
      break
    end
  end
  Assert.notNil(promptTransform, "the prompt draws inside a transform")
  assert(promptTransform ~= nil, "prompt transform recorded above")
  Assert.equal(promptTransform.x, boardFrame.x, "the prompt paints at the board pane origin")
  Assert.equal(promptTransform.y, boardFrame.y, "the prompt paints at the board pane origin")
  harness.screen:dispose()
  harness.owner:release()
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
  local MenuSurfaceLeaf = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipMenuSurface",
    "the card game menu surface composes the admitted plan"
  )
  local drawn = {}
  local graphics = {
    push = function() end,
    pop = function() end,
    origin = function() end,
    intersectScissor = function() end,
    translate = function() end,
    scale = function() end,
    setColor = function() end,
    rectangle = function() end,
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
    images[path] = recordingLease(drawn, path)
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
    content = { menuSurface = MenuSurfaceLeaf.build(inner) },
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
  -- in native board coordinates inside the pane's logical surface.
  Assert.isTrue(hasDraw("points-1", 176, 8), "the row points draw their tens digit")
  Assert.isTrue(hasDraw("points-2", 184, 8), "the row points draw their ones digit")
  Assert.isTrue(hasDraw("volt-2", 184, 16), "the row voltorb count draws below its points")
  -- Column two hints: points 07 at tiles (10,21), voltorb count 1 at (11,22).
  Assert.isTrue(hasDraw("points-0", 80, 168), "the column points zero-pad at tile row 21")
  Assert.isTrue(hasDraw("points-7", 88, 168), "the column points draw their ones digit")
  Assert.isTrue(hasDraw("volt-1", 88, 176), "the column voltorb count draws below its points")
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
    images[path] = recordingLease(calls, path)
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
  recordPath("card-back", images)
  recordPath("card-edge", images)
  recordPath("card-back-angle", images)
  local listTiles = {}
  for tileId = 0, 26 do
    listTiles[tileId] = frameRecord("list-tile-" .. tileId)
    recordPath("list-tile-" .. tileId, images)
  end
  local hintPoints, hintVoltorb, coinDigitRecords = {}, {}, {}
  for digit = 0, 9 do
    hintPoints[digit] = frameRecord("hint-points-" .. digit)
    recordPath("hint-points-" .. digit, images)
    coinDigitRecords[digit] = frameRecord("coin-digit-" .. digit)
    recordPath("coin-digit-" .. digit, images)
  end
  for digit = 0, 5 do
    hintVoltorb[digit] = frameRecord("hint-voltorb-" .. digit)
    recordPath("hint-voltorb-" .. digit, images)
  end
  local function strvar(field, slot)
    return { kind = "substitution", control = 0x0100 + field, args = { slot, 0 } }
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
  messages[0] = cat({ alignCenter }, glyphTokens("Lv."), { strvar(50, 0) })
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
  messages[31] = cat(
    glyphTokens("x"),
    { strvar(50, 0) },
    glyphTokens("! Received "),
    { strvar(53, 1) },
    glyphTokens(" Coins!")
  )
  plain(32, "Oh no!")
  plain(33, "Game clear!")
  messages[34] = cat(glyphTokens("receive "), { strvar(53, 0) })
  plain(37, "Sure quit?")
  messages[40] = cat(
    { strvar(3, 1) },
    { { kind = "line_break" } },
    glyphTokens("received "),
    { strvar(53, 0) },
    glyphTokens(" Coin(s)!")
  )
  plain(41, "Advanced!")
  plain(42, "Congrats!")
  plain(43, "Dropped.")
  local manifest = {
    screens = screens,
    cards = {
      shared = {
        back = frameRecord("card-back"),
        edge = frameRecord("card-edge"),
        backAngle = frameRecord("card-back-angle"),
      },
      faces = {},
    },
    memo = {},
    list = { tiles = listTiles },
    hint = { pointsDigits = hintPoints, voltorbDigits = hintVoltorb },
    coinDigits = coinDigitRecords,
    animations = { main = main, cursor = cursor, sub = sub },
    messages = messages,
    palette = {
      main = {
        foreground = { r = 255, g = 255, b = 255 },
        shadow = { r = 80, g = 80, b = 80 },
        background = { r = 10, g = 20, b = 30, a = 1 },
      },
      subLabel = {
        foreground = { r = 255, g = 255, b = 255 },
        shadow = { r = 80, g = 80, b = 80 },
        background = { r = 10, g = 20, b = 30, a = 1 },
      },
      title = {
        foreground = { r = 255, g = 255, b = 255 },
        shadow = { r = 80, g = 80, b = 80 },
        background = { r = 10, g = 20, b = 30, a = 1 },
      },
      boardLabel = {
        foreground = { r = 255, g = 255, b = 255 },
        shadow = { r = 80, g = 80, b = 80 },
        background = { r = 10, g = 20, b = 30, a = 1 },
      },
      listNormal = {
        foreground = { r = 255, g = 255, b = 255 },
        shadow = { r = 80, g = 80, b = 80 },
        background = { r = 10, g = 20, b = 30 },
      },
      listSelected = {
        foreground = { r = 1, g = 2, b = 3 },
        shadow = { r = 4, g = 5, b = 6 },
        background = { r = 7, g = 8, b = 9 },
      },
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
    setColor = function(r, g, b, a)
      calls[#calls + 1] = { kind = "color", r = r, g = g, b = b, a = a }
    end,
    rectangle = function(_, x, y, w, h)
      calls[#calls + 1] = { kind = "rect", x = x, y = y, w = w, h = h }
    end,
    push = function() end,
    pop = function() end,
    origin = function() end,
    intersectScissor = function(x, y, w, h)
      calls[#calls + 1] = { kind = "scissor", x = x, y = y, w = w, h = h }
    end,
    transformPoint = function(x, y)
      return x, y
    end,
    translate = function() end,
    scale = function() end,
    newQuad = function()
      error("paint must not create quads", 0)
    end,
    newImage = function()
      error("paint must not create images", 0)
    end,
  }
  recordPath(CURSOR_PATH, images)
  local assets = {
    manifest = manifest,
    images = images,
    continuationCursor = continuationCursorRecord(),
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

-- A direct paint plan carrying the genuine admitted token composed
-- from the same inner view the painter consumes, exactly as the
-- host publishes it.
---@param fixture table paint fixture
---@param inner table inner view projection
---@return table plan
local function planFor(fixture, inner)
  local MenuSurfaceLeaf = require("game.hgss.src.voltorbflip.VoltorbFlipMenuSurface")
  return { panes = fixture.plan.panes, content = { menuSurface = MenuSurfaceLeaf.build(inner) } }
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
  Interface.paint(fixture.graphics, fixture.assets, { view = inner }, planFor(fixture, inner))
  local calls = fixture.calls
  -- Wide window at tile (2,19) on the board pane; two glyphs revealed.
  Assert.isTrue(
    drewWindowBox(calls, { x = 16, y = 152, width = 216, height = 32 }),
    "the main message prints in the wide source window"
  )
  local sliced = textAt(calls, "text1", 16, 152)
  Assert.notNil(sliced, "the printer draws through the first font")
  Assert.equal(joinedGlyphText(sliced.tokens), "Pl", "the printer slice reveals exactly the counted glyphs")
  -- Level label on the information pane expands the level display
  -- as transparent text: label windows carry no drawn frame.
  Assert.isFalse(
    drewWindowBox(calls, { x = 8, y = 8, width = 240, height = 16 }),
    "the level label window draws no frame chrome"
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
  local play = textAt(calls, "text4", 144 + 36, 72)
  Assert.notNil(play, "the first option centers in its template row")
  Assert.equal(joinedGlyphText(play.tokens), "Play", "the first option prints its message")
  Assert.notNil(textAt(calls, "text4", 144 + 16, 96), "the second option centers in its row")
  Assert.notNil(textAt(calls, "text4", 144 + 36, 120), "the third option centers in its row")
  -- Award message: the name (field 3, slot 1) and earned amount
  -- (field 53, slot 0) substitutions splice by buffer slot.
  local award = paintFixture()
  local awardInner = {
    screenRole = "coins",
    cards = blankPaintCards(),
    messageId = 40,
    substitution0 = 124,
    playerName = "GOLD",
    levelDisplay = 6,
  }
  Interface.paint(award.graphics, award.assets, { view = awardInner }, planFor(award, awardInner))
  local awardName = textAt(award.calls, "text1", 16, 152)
  Assert.notNil(awardName, "the award message prints through the first font")
  Assert.equal(joinedGlyphText(awardName.tokens), "GOLD", "the award name substitution splices the player name")
  local awardLine = textAt(award.calls, "text1", 16, 168)
  Assert.notNil(awardLine, "the award amount line prints")
  Assert.equal(
    joinedGlyphText(awardLine.tokens),
    "received 124 Coin(s)!",
    "the award amount substitution splices the earned coins by slot"
  )
  -- The persistent level heading still binds the round level, never
  -- the award message's slot 0 (124): it must not read Lv.124.
  local awardLevelText = nil
  for _, call in ipairs(award.calls) do
    if call.kind == "text" and call.font == "text0" and call.y == 8 then
      awardLevelText = joinedGlyphText(call.tokens)
    end
  end
  Assert.equal(awardLevelText, "Lv.6", "the level heading keeps the round level during the award message")
  -- List chrome: source frame tiles at the admitted row geometry
  -- (top row, side tiles, below-selection separator) and the
  -- selected row's fill in its own palette role.
  Assert.isTrue(drewImageAt(calls, "list-tile-0", 136, 64), "the list top frame draws its normal tiles")
  Assert.isTrue(drewImageAt(calls, "list-tile-24", 136, 88), "the separator below the cursor entry highlights")
  local sawSelectedFill = false
  for index, call in ipairs(calls) do
    local before = calls[index - 1]
    if
      call.kind == "rect"
      and call.x == 144
      and call.y == 96
      and before ~= nil
      and before.kind == "color"
      and math.abs(before.r - 7 / 255) < 0.001
    then
      sawSelectedFill = true
    end
  end
  Assert.isTrue(sawSelectedFill, "the selected row fills with the selected list palette")
  -- During the press-feedback blink-off half, the clicked row
  -- fills and prints in the normal palette instead.
  local blink = paintFixture()
  local blinkInner = {
    screenRole = "coins",
    cards = blankPaintCards(),
    options = { 17, 18, 19 },
    menuCursor = 1,
    listFeedback = { index = 1, selected = false },
    levelDisplay = 3,
    playerName = "GOLD",
  }
  Interface.paint(blink.graphics, blink.assets, { view = blinkInner }, planFor(blink, blinkInner))
  local sawBlinkFill = false
  for index, call in ipairs(blink.calls) do
    local before = blink.calls[index - 1]
    if
      call.kind == "rect"
      and call.x == 144
      and call.y == 96
      and before ~= nil
      and before.kind == "color"
      and math.abs(before.r - 10 / 255) < 0.001
    then
      sawBlinkFill = true
    end
  end
  Assert.isTrue(sawBlinkFill, "the blinking row falls back to the normal list palette")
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
  Interface.paint(small.graphics, small.assets, { view = smallInner }, planFor(small, smallInner))
  Assert.isTrue(
    drewWindowBox(small.calls, { x = 16, y = 168, width = 216, height = 16 }),
    "the payout popup prints in the small source window"
  )
  local smallText = textAt(small.calls, "text1", 16, 168)
  Assert.notNil(smallText, "the small window draws through the first font")
  Assert.equal(
    joinedGlyphText(smallText.tokens),
    "x3! Received 42 Coins!",
    "the small window substitutes face by slot 0 and payout by slot 1 instantly"
  )
  -- Each tutorial screen paints its own information label set.
  local how = paintFixture()
  local howInner = { screenRole = "howToPlay", cards = blankPaintCards() }
  Interface.paint(how.graphics, how.assets, { view = howInner }, planFor(how, howInner))
  Assert.isFalse(
    drewWindowBox(how.calls, { x = 8, y = 120, width = 56, height = 16 }),
    "the how-to-play quit label draws no frame chrome"
  )
  Assert.notNil(textAt(how.calls, "text4", 8, 120), "the how-to-play screen paints its quit label text")
  Assert.isFalse(
    drewWindowBox(how.calls, { x = 8, y = 40, width = 240, height = 48 }),
    "the how-to-play lesson draws no frame chrome"
  )
  Assert.notNil(textAt(how.calls, "text0", 8, 40), "the how-to-play screen paints its first lesson text")
  local memo = paintFixture()
  local memoInner = {
    screenRole = "memoTutorial",
    cards = blankPaintCards(),
    sprites = { subSprites = { { x = 72, y = 56, ticks = 0 }, { x = 136, y = 40, ticks = 32 } } },
  }
  Interface.paint(memo.graphics, memo.assets, { view = memoInner }, planFor(memo, memoInner))
  Assert.isFalse(
    drewWindowBox(memo.calls, { x = 16, y = 56, width = 48, height = 48 }),
    "the memo tutorial label draws no frame chrome"
  )
  Assert.notNil(textAt(memo.calls, "text4", 16, 56), "the memo tutorial paints its open-memo label text")
  Assert.isTrue(drewImageAt(memo.calls, "sub-0-0", 72, 56), "the first tutorial sprite draws at its anchor")
  Assert.isTrue(drewImageAt(memo.calls, "sub-0-0", 136, 40), "the offset tutorial sprite draws its phase frame")
end

-- Page-scroll paint: during a page-break scroll the whole outgoing
-- two-line window (both distinctive lines) stands translated by the
-- traveled pixels and clipped to the window; the acknowledgment tick
-- shows it unmoved, the settled tick keeps only the retained last
-- line, a consecutive scroll carries that page's own visible window,
-- and a prompt break retains nothing.
function T.tests.page_scroll_paints_the_outgoing_window_translated_and_clipped()
  local Interface = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipInterface",
    "the card game interface paints the committed preparation"
  )
  local fixture = paintFixture()
  local function join(parts)
    local out = {}
    for _, part in ipairs(parts) do
      for _, token in ipairs(part) do
        out[#out + 1] = token
      end
    end
    return out
  end
  fixture.assets.manifest.messages[25] = join({
    glyphTokens("AAAA"),
    { { kind = "line_break" } },
    glyphTokens("BBBB"),
    { { kind = "page_break" } },
    glyphTokens("CCCC"),
    { { kind = "line_break" } },
    glyphTokens("DDDD"),
    { { kind = "page_break" } },
    glyphTokens("EEEE"),
    { { kind = "prompt_break" } },
    glyphTokens("FFFF"),
  })
  local function renderWith(extra)
    local inner = {
      screenRole = "coins",
      cards = blankPaintCards(),
      messageId = 25,
      frameIndex = 0,
      playerName = "GOLD",
      levelDisplay = 1,
      printerPage = 0,
      printerRevealed = 8,
    }
    for key, value in pairs(extra) do
      inner[key] = value
    end
    for index = #fixture.calls, 1, -1 do
      fixture.calls[index] = nil
    end
    Interface.paint(fixture.graphics, fixture.assets, { view = inner }, planFor(fixture, inner))
    return fixture.calls
  end
  local function textAtLine(calls, text, x, y)
    for _, call in ipairs(calls) do
      if
        call.kind == "text"
        and call.font == "text1"
        and call.x == x
        and call.y == y
        and joinedGlyphText(call.tokens) == text
      then
        return true
      end
    end
    return false
  end
  local function anyText(calls, text)
    for _, call in ipairs(calls) do
      if call.kind == "text" and call.font == "text1" and joinedGlyphText(call.tokens) == text then
        return true
      end
    end
    return false
  end
  -- Acknowledgment tick: the outgoing window stands unmoved.
  local ackCalls = renderWith({ printerPage = 1, printerRevealed = 0, printerScrolling = true, printerScrollOffset = 0 })
  Assert.isTrue(textAtLine(ackCalls, "AAAA", 16, 152), "the acknowledgment tick keeps the outgoing upper line")
  Assert.isTrue(textAtLine(ackCalls, "BBBB", 16, 168), "the acknowledgment tick keeps the outgoing lower line")
  Assert.isFalse(anyText(ackCalls, "CCCC"), "no new-page glyph admits on the acknowledgment tick")
  -- First scroll step: both outgoing lines travel together, clipped
  -- to the window content rect (16,152,216,32).
  local stepCalls = renderWith({ printerPage = 1, printerRevealed = 0, printerScrolling = true, printerScrollOffset = 4 })
  Assert.isTrue(textAtLine(stepCalls, "AAAA", 16, 148), "the upper outgoing line travels up four pixels")
  Assert.isTrue(textAtLine(stepCalls, "BBBB", 16, 164), "the lower outgoing line travels up four pixels")
  Assert.isFalse(anyText(stepCalls, "CCCC"), "no new-page glyph admits mid-scroll")
  local sawWindowClip = false
  for _, call in ipairs(stepCalls) do
    if call.kind == "scissor" and call.x == 16 and call.y == 152 and call.w == 216 and call.h == 32 then
      sawWindowClip = true
    end
  end
  Assert.isTrue(sawWindowClip, "scrolling lines paint under the window clip")
  -- Settled: only the retained last line stands at the top.
  local settledCalls = renderWith({ printerPage = 1, printerRevealed = 0 })
  Assert.isTrue(textAtLine(settledCalls, "BBBB", 16, 152), "the retained line settles at the window top")
  Assert.isFalse(anyText(settledCalls, "AAAA"), "the scrolled-away line is gone once settled")
  Assert.isFalse(anyText(settledCalls, "CCCC"), "no new glyph shows before the resume reveal")
  -- Consecutive page break: the second page's own visible window
  -- (its two lines, retained predecessor already scrolled away)
  -- is the outgoing window of the next scroll.
  local secondScroll = renderWith({ printerPage = 2, printerRevealed = 0, printerScrolling = true, printerScrollOffset = 8 })
  Assert.isTrue(textAtLine(secondScroll, "CCCC", 16, 144), "the consecutive scroll carries the second page upper line")
  Assert.isTrue(textAtLine(secondScroll, "DDDD", 16, 160), "the consecutive scroll carries the second page lower line")
  Assert.isFalse(anyText(secondScroll, "BBBB"), "the first retained line has scrolled away by the second page")
  Assert.isFalse(anyText(secondScroll, "EEEE"), "no third-page glyph admits during the second scroll")
  -- Prompt break: the next page clears, retaining nothing.
  local clearCalls = renderWith({ printerPage = 3, printerRevealed = 2 })
  Assert.isTrue(textAtLine(clearCalls, "FF", 16, 152), "the page after a prompt break reveals at the top")
  Assert.isFalse(anyText(clearCalls, "EEEE"), "a prompt break retains no line")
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
    local inner = {
      screenRole = "coins",
      boardVisible = true,
      cards = blankPaintCards(),
      sprites = sprites,
      levelDisplay = 7,
      playerName = "GOLD",
    }
    if type(extra) == "table" then
      for key, value in pairs(extra) do
        inner[key] = value
      end
    end
    Interface.paint(fixture.graphics, fixture.assets, { view = inner }, planFor(fixture, inner))
    return fixture.calls
  end
  -- Normal board cursor, bank two, advancing frames.
  local calls = paintWith({ cursor = { seq = 18, bank = 2, x = 8, y = 8, ticks = 0, target = "card:0" } })
  Assert.isTrue(drewImageAt(calls, "cursor-2-18-0", 8, 8), "the normal cursor draws bank two sequence 18")
  calls = paintWith({ cursor = { seq = 18, bank = 2, x = 8, y = 8, ticks = 2, target = "card:0" } })
  Assert.isTrue(drewImageAt(calls, "cursor-2-18-1", 8, 8), "the cursor clock advances its frame")
  -- Pencil cursor in the open panel, bank four.
  calls = paintWith(
    { cursor = { seq = 23, bank = 4, x = 40, y = 40, ticks = 0, target = "card:6" } },
    { memoOpen = true }
  )
  Assert.isTrue(drewImageAt(calls, "cursor-4-23-0", 40, 40), "the pencil cursor draws bank four sequence 23")
  -- Side cursors and side icons.
  calls = paintWith({
    cursor = { seq = 7, bank = 2, x = 224, y = 40, ticks = 0, target = "memoSide" },
    memoIcon = { seq = 5, x = 224, y = 40, ticks = 0, target = "memoSide" },
    quitIcon = { seq = 2, x = 224, y = 176, ticks = 0, target = "quitSide" },
  })
  Assert.isTrue(drewImageAt(calls, "cursor-2-7-0", 224, 40), "the memo side cursor draws sequence 7")
  Assert.isTrue(drewImageAt(calls, "main-5-0", 224, 40), "the memo side icon draws its rest sequence")
  Assert.isTrue(drewImageAt(calls, "main-2-0", 224, 176), "the quit side icon draws its rest sequence")
  calls = paintWith({
    cursor = { seq = 4, bank = 4, x = 224, y = 176, ticks = 0, target = "quitSide" },
    memoIcon = { seq = 6, x = 224, y = 40, ticks = 0, target = "memoSide" },
    quitIcon = { seq = 3, x = 224, y = 176, ticks = 0, target = "quitSide" },
  })
  Assert.isTrue(drewImageAt(calls, "cursor-4-4-0", 224, 176), "the quit side cursor draws sequence 4")
  Assert.isTrue(drewImageAt(calls, "main-6-0", 224, 40), "the memo icon draws its press sequence")
  Assert.isTrue(drewImageAt(calls, "main-3-0", 224, 176), "the quit icon draws its press sequence")
  -- While the panel is still opening, its flag faces do not stand.
  local opening = paintWith({
    panel = { seq = 20, x = 128, y = 96, ticks = 0 },
    flags = { { seq = 8, x = 200, y = 80, ticks = 0, target = "flag:0" } },
  }, { memoOpen = true, memoFocused = true })
  Assert.isFalse(drewImageAt(opening, "main-8-0", 200, 80), "flag faces wait for the panel to settle")
  -- Selector: disabled pencil, selector cursor, exit sprite, flags.
  calls = paintWith({
    cursor = { seq = 24, bank = 4, x = 8, y = 8, ticks = 0, target = "card:0" },
    memoCursor = { seq = 18, bank = 4, x = 224, y = 128, ticks = 0, target = "memoExit" },
    exitSprite = { seq = 16, x = 224, y = 128, ticks = 0, target = "memoExit" },
    panel = { seq = 20, x = 128, y = 96, ticks = 4 },
    flags = {
      { seq = 8, x = 200, y = 80, ticks = 0, target = "flag:0" },
      { seq = 15, x = 224, y = 80, ticks = 0, target = "flag:1" },
      { seq = 10, x = 200, y = 104, ticks = 0, target = "flag:2" },
      { seq = 13, x = 224, y = 104, ticks = 0, target = "flag:3" },
    },
  }, { memoOpen = true, memoFocused = true, memoIndex = 4 })
  Assert.isTrue(drewImageAt(calls, "cursor-4-24-0", 8, 8), "the disabled pencil draws in the selector")
  Assert.isTrue(drewImageAt(calls, "cursor-4-18-0", 224, 128), "the selector cursor draws bank four at the exit")
  Assert.isTrue(drewImageAt(calls, "main-16-0", 224, 128), "the exit sprite draws sequence 16")
  Assert.isTrue(drewImageAt(calls, "main-20-0", 128, 96), "the panel draws its open sequence")
  Assert.isTrue(drewImageAt(calls, "main-8-0", 200, 80), "the voltorb flag draws its on sequence")
  Assert.isTrue(drewImageAt(calls, "main-15-0", 224, 80), "the one flag draws its off sequence")
  Assert.isTrue(drewImageAt(calls, "main-10-0", 200, 104), "the two flag draws its on sequence")
  Assert.isTrue(drewImageAt(calls, "main-13-0", 224, 104), "the three flag draws its off sequence")
  -- Exit feedback and the closing panel.
  calls = paintWith(
    { exitSprite = { seq = 17, x = 224, y = 128, ticks = 0, target = "memoExit" } },
    { memoOpen = true }
  )
  Assert.isTrue(drewImageAt(calls, "main-17-0", 224, 128), "the exit feedback draws sequence 17")
  calls = paintWith({ panel = { seq = 21, x = 128, y = 96, ticks = 0 } })
  Assert.isTrue(drewImageAt(calls, "main-21-0", 128, 96), "the panel draws its close sequence")
  calls = paintWith({ panel = { seq = 21, x = 128, y = 96, ticks = 99 } })
  Assert.isFalse(drewImageAt(calls, "main-21-1", 128, 96), "the finished close sequence hides the panel")
  -- Flip effects at the card center: safe sequence 0, bomb sequence 1.
  calls = paintWith({ flipEffect = { seq = 0, x = 84, y = 52, ticks = 0, target = "card:7" } })
  Assert.isTrue(drewImageAt(calls, "main-0-0", 84, 52), "the safe flip effect draws sequence 0 at the center")
  calls = paintWith({ flipEffect = { seq = 1, x = 84, y = 52, ticks = 0, target = "card:7" } })
  Assert.isTrue(drewImageAt(calls, "main-1-0", 84, 52), "the bomb flip effect draws sequence 1 at the center")
end

-- Paint adds each frame's signed bounding-box origin to its source
-- anchor (raster crops start at the box's cell-local origin) and paints
-- the side labels above their opaque button plates.
function T.tests.paint_places_signed_sprite_origins_and_labels_over_plates()
  local Interface = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipInterface",
    "the card game interface paints the committed preparation"
  )
  local fixture = paintFixture()
  fixture.manifest.animations.main[5].frames[1].origin = { x = -32, y = -32 }
  fixture.manifest.animations.main[2].frames[1].origin = { x = -32, y = -16 }
  fixture.manifest.animations.main[20].frames[1].origin = { x = 112, y = -24 }
  fixture.manifest.animations.main[0].frames[1].origin = { x = -20, y = -20 }
  for _, bank in ipairs({ 2, 4 }) do
    fixture.manifest.animations.cursor[bank][18].frames[1].origin = { x = -8, y = -8 }
  end
  local inner = {
    screenRole = "coins",
    boardVisible = true,
    boardActive = true,
    cards = blankPaintCards(),
    memoOpen = true,
    memoFocused = true,
    focus = "memo",
    lastRow = 0,
    levelDisplay = 7,
    playerName = "GOLD",
    sprites = {
      panel = { seq = 20, x = 128, y = 96, ticks = 0 },
      memoIcon = { seq = 5, x = 224, y = 40, ticks = 0, target = "memoSide" },
      quitIcon = { seq = 2, x = 224, y = 176, ticks = 0, target = "quitSide" },
      cursor = { seq = 18, bank = 2, x = 8, y = 8, ticks = 0, target = "card:0" },
      memoCursor = { seq = 18, bank = 4, x = 200, y = 80, ticks = 0, target = "flag:0" },
      flipEffect = { seq = 0, x = 20, y = 20, ticks = 0, target = "card:0" },
    },
  }
  Interface.paint(fixture.graphics, fixture.assets, { view = inner }, planFor(fixture, inner))
  local calls = fixture.calls
  Assert.isTrue(drewImageAt(calls, "main-5-0", 192, 8), "the memo button plate lands at its 192,8 rect")
  Assert.isTrue(drewImageAt(calls, "main-2-0", 192, 160), "the quit button plate lands at its 192,160 rect")
  Assert.isTrue(drewImageAt(calls, "cursor-2-18-0", 0, 0), "the card cursor centers on card 0 at 0,0")
  Assert.isTrue(drewImageAt(calls, "cursor-4-18-0", 192, 72), "the selector cursor centers on flag 0")
  Assert.isTrue(drewImageAt(calls, "main-20-0", 240, 72), "the panel frame keeps its source slide offset")
  Assert.isTrue(drewImageAt(calls, "main-0-0", 0, 0), "the flip effect centers on its card anchor")
  local function firstIndex(predicate)
    for index, call in ipairs(calls) do
      if predicate(call) then
        return index
      end
    end
    return nil
  end
  local memoPlate = assert(firstIndex(function(call)
    return call.kind == "draw" and call.image == "main-5-0"
  end))
  local quitPlate = assert(firstIndex(function(call)
    return call.kind == "draw" and call.image == "main-2-0"
  end))
  local memoLabel = assert(firstIndex(function(call)
    return call.kind == "text" and call.font == "text4" and joinedGlyphText(call.tokens) == "Close Memo"
  end))
  local quitLabel = assert(firstIndex(function(call)
    return call.kind == "text" and call.font == "text4" and joinedGlyphText(call.tokens) == "Quit"
  end))
  Assert.isTrue(memoPlate < memoLabel, "the memo label paints over its button plate")
  Assert.isTrue(quitPlate < quitLabel, "the quit label paints over its button plate")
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
    boardVisible = true,
    cards = blankPaintCards(),
    messageId = 15,
    printerRevealed = 99,
    dimBG0 = -6,
    dimMain = -8,
    levelDisplay = 7,
    playerName = "GOLD",
    sprites = { cursor = { seq = 18, bank = 2, x = 8, y = 8, ticks = 0, target = "card:0" } },
  }
  Interface.paint(fixture.graphics, fixture.assets, { view = inner }, planFor(fixture, inner))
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
      if call.kind == "rect" and call.x == 0 and call.y == 0 then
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
    return call.kind == "window" and call.box.y == 152 and call.box.x == 16
  end)
  Assert.notNil(dimBG0Index, "the selector dim covers the board pane")
  Assert.notNil(dimMainIndex, "the menu dim covers the board pane")
  Assert.notNil(cursorAt, "the cursor draws")
  Assert.notNil(windowAt, "the message window draws")
  Assert.isTrue(dimBG0Index < cursorAt, "the backdrop dim lands before the sprites")
  Assert.isTrue(cursorAt < dimMainIndex, "the menu dim covers the sprites")
  Assert.isTrue(dimMainIndex < windowAt, "the message window stays lit over the menu dim")
  local lit = paintFixture()
  local litInner = { screenRole = "coins", cards = blankPaintCards(), levelDisplay = 7, playerName = "GOLD" }
  Interface.paint(lit.graphics, lit.assets, { view = litInner }, planFor(lit, litInner))
  for _, call in ipairs(lit.calls) do
    Assert.isFalse(call.kind == "rect" and call.x == 0 and call.y == 0, "an undimmed board draws no dim cover")
  end
end

-- A positive cashout whose receipt carries the source trailing
-- prompt: the count finishes (or is skipped) long before the
-- receipt prints, and the game must wait in that acknowledgment
-- state for exactly one fresh press instead of deadlocking.
function T.tests.award_receipt_prompt_releases_on_one_fresh_press()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "award prompt journey entry")
  flipByTouch(harness, 0, "earning a single coin")
  cancelPress(harness)
  waitPrompt(harness, "the quit prompt opens after its amount message")
  confirmPress(harness)
  waitMessage(harness, 40, "the award prints its earned receipt")
  Assert.equal(harness.profile.coins, 101, "the award's single coin is live at award start")
  confirmPress(harness)
  Assert.equal(payoutDisplayOf(harness:view()), 0, "an early press skips the payout count")
  for _ = 1, 2000 do
    local view = harness:view()
    if view.printerWaiting == true then
      break
    end
    step(harness, {})
  end
  local waiting = harness:view()
  Assert.isTrue(waiting.printerWaiting == true, "the finished count waits at the receipt prompt")
  Assert.isFalse(allFacesShown(waiting), "the reveal has not started before acknowledgment")
  -- The wallet is already settled (the count finished and granted);
  -- B still acknowledges the waiting receipt exactly like A.
  local receiptAckMark = cueMark(harness)
  cancelPress(harness)
  Assert.isFalse(harness:view().printerWaiting == true, "B acknowledges the settled award receipt")
  Assert.equal(
    cueCount(harness, "SEQ_SE_DP_SELECT", receiptAckMark),
    1,
    "the receipt B acknowledgment plays the continuation cue once"
  )
  revealAndClear(harness, "the acknowledged award reveals and clears")
  enterMainMenu(harness, "the awarded quit returns to the main menu")
  Assert.equal(harness.profile.coins, 101, "the wallet still changed exactly once")
  harness.screen:dispose()
end

-- List choices admit only after the menu message fully prints:
-- a confirm during the typewriter opens nothing.
function T.tests.list_choices_wait_for_the_menu_message()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  for _ = 1, 200 do
    if currentMessageId(harness:view()) == 15 then
      break
    end
    step(harness, {})
  end
  Assert.equal(currentMessageId(harness:view()), 15, "setup reaches the printing main menu")
  Assert.isTrue(harness:view().printerComplete == false, "setup catches the menu message still printing")
  Assert.equal(#menuOptionsOf(harness:view()), 0, "no list rows project while the message prints")
  confirmPress(harness)
  Assert.equal(currentMessageId(harness:view()), 15, "an early confirm admits no list choice")
  enterMainMenu(harness, "the list appears once the message finishes")
  harness.screen:dispose()
end

-- One fixed-tick batch retires its stage at the first mutating
-- edge: X opens the selector and a confirm in the same batch must
-- not toggle a flag through the ended board stage. Malformed list
-- rows reject at the command boundary instead of closing the game.
function T.tests.fixed_tick_batch_retires_the_ended_stage()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterMainMenu(harness, "batch journey entry")
  local MenuSurfaceModule = require("libs.ui.src.MenuSurface")
  Assert.isFalse(
    pcall(function()
      harness.controller:menuCommand({ kind = "menuChoose", index = 7 }, "focused")
    end),
    "an out-of-range menu row is rejected"
  )
  navigatePress(harness, "down")
  confirmPress(harness)
  waitMenu(harness, { 21, 22, 23, 24 }, "the batch journey reaches Game Info")
  Assert.isFalse(
    pcall(function()
      harness.controller:menuCommand({ kind = "infoChoose", index = 9 }, "focused")
    end),
    "an out-of-range info row is rejected"
  )
  cancelPress(harness)
  enterMainMenu(harness, "the batch journey returns to the main menu")
  confirmPress(harness)
  waitFor(harness, function(view)
    return focusOf(view) == 0 and cardOf(view, 0) ~= nil
  end, 2000, "the batch journey opens the board")
  step(harness, { { type = "button", button = "x" }, { type = "confirm" } })
  step(harness, {})
  step(harness, {})
  local view = harness:view()
  -- Retail order: the grid returns the focused card on A before the
  -- outer X test is read, so the batch flips card 0 and the X never
  -- opens the selector (one activation per tick, never two).
  Assert.isTrue(flipStageOf(view, 0) ~= nil, "confirm plus X flips the focused card before X is read")
  Assert.isFalse(memoFocusedOf(view), "the same-batch X stays unread after the flip")
  Assert.isFalse(memoFlagsOf(cardOf(view, 0)).voltorb, "the same-batch confirm toggles nothing")
  Assert.isTrue(MenuSurfaceModule.isPlan(getPlan(harness).content.menuSurface), "the published token is genuine")
  harness.screen:dispose()
end

-- Paint and hit admission read one admitted token: a relocated
-- card paints at its admitted rectangle and is hit there (and
-- nowhere else), and the inert panel-busy build paints while
-- admitting no input.
function T.tests.moved_control_paints_and_hits_where_admitted()
  local Interface = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipInterface",
    "the card game interface paints the committed preparation"
  )
  local MenuSurfaceModule = require("libs.ui.src.MenuSurface")
  local MenuSurfaceLeaf = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipMenuSurface",
    "the card game menu surface composes the admitted plan"
  )
  local fixture = paintFixture()
  local movedRect = { x = 100, y = 100, width = 24, height = 24 }
  local token = MenuSurfaceModule.build(
    { "board", "list" },
    MenuSurfaceModule.group({
      children = {
        MenuSurfaceModule.control({
          id = "card:0",
          layer = "board",
          rect = movedRect,
          hitRect = movedRect,
          gesture = "activateOnDown",
          action = { kind = "cardPress", cardId = 0 },
          children = {
            MenuSurfaceModule.custom({
              layer = "board",
              name = "card",
              rect = movedRect,
              value = { cardId = 0 },
            }),
          },
        }),
      },
    }),
    { customOps = { card = true } }
  )
  local hit = MenuSurfaceModule.hitTest(token, 112, 112)
  Assert.notNil(hit, "the relocated card is hit at its admitted rect")
  assert(hit ~= nil, "hit asserted above")
  Assert.equal(hit.id, "card:0", "the relocated hit names the moved card")
  Assert.isNil(MenuSurfaceModule.hitTest(token, 20, 20), "the card's original spot admits nothing")
  local inner = { screenRole = "coins", cards = blankPaintCards(), levelDisplay = 1, playerName = "GOLD" }
  local plan = { panes = fixture.plan.panes, content = { menuSurface = token } }
  Interface.paint(fixture.graphics, fixture.assets, { view = inner }, plan)
  Assert.isTrue(drewImageAt(fixture.calls, "card-back", 100, 100), "the card paints at its admitted rect")
  local inert = MenuSurfaceLeaf.build({ boardActive = true, lastRow = 0, memoOpen = true }, nil, { inert = true })
  Assert.isNil(MenuSurfaceModule.hitTest(inert, 20, 20), "the inert build admits no press")
  Assert.equal(#MenuSurfaceModule.targets(inert), 0, "the inert build carries no activatable targets")
end

-- The production screen plan paints the card layer through every
-- animated and terminal stage: flip angles, the counting advance,
-- the award wait, the full terminal reveal, and the column clear.
-- Painting reads the screen's published token each tick, so a
-- builder that composes cards only while the board accepts input
-- fails here even though controller projections look right.
function T.tests.production_plan_paints_cards_through_flip_award_reveal_and_clear()
  local Interface = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipInterface",
    "the card game interface paints the committed preparation"
  )
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "production paint journey entry")
  local fixture = paintFixture()
  for face = 0, 3 do
    for _, kind in ipairs({ "angle", "front" }) do
      local path = "card-face-" .. face .. "-" .. kind
      fixture.images[path] = recordingLease(fixture.calls, path)
    end
    fixture.manifest.cards.faces[face] = {
      angle = { path = "card-face-" .. face .. "-angle", width = 24, height = 24, origin = { x = 0, y = 0 } },
      front = { path = "card-face-" .. face .. "-front", width = 24, height = 24, origin = { x = 0, y = 0 } },
    }
  end
  fixture.assets.prompt = { draw = function() end }
  local function paintNow()
    for index = #fixture.calls, 1, -1 do
      fixture.calls[index] = nil
    end
    local status = harness:status()
    Interface.paint(fixture.graphics, fixture.assets, status, assert(status.presentation, "a plan publishes"))
    local snapshot = {}
    for index, call in ipairs(fixture.calls) do
      snapshot[index] = call
    end
    return snapshot
  end
  local function drew(calls, image, x, y)
    return drewImageAt(calls, image, x, y)
  end
  touchCard(harness, 0)
  local sawBackAngle, sawEdge, sawFront = false, false, false
  local face = nil
  for _ = 1, 600 do
    step(harness, {})
    local view = harness:view()
    local calls = paintNow()
    sawBackAngle = sawBackAngle or drew(calls, "card-back-angle", 8, 8)
    sawEdge = sawEdge or drew(calls, "card-edge", 8, 8)
    local card = cardOf(view, 0)
    if card ~= nil and type(card.face) == "number" then
      face = card.face
      if view.advanceActive == true then
        sawFront = sawFront or drew(calls, "card-face-" .. face .. "-front", 8, 8)
      end
    end
    if boardReady(view) and face ~= nil then
      break
    end
  end
  Assert.isTrue(sawBackAngle, "the flip paints the back angle through the production plan")
  Assert.isTrue(sawEdge, "the flip paints the edge through the production plan")
  Assert.isTrue(sawFront, "the revealed face paints during the counting advance")
  settleBoard(harness, "production paint journey settles the flip")
  -- Quit for the small award, then sample the reveal and clear.
  cancelPress(harness)
  waitPrompt(harness, "the production paint quit prompt opens")
  confirmPress(harness)
  local allFrontsAt, clearedAt = nil, nil
  for tick = 1, 3000 do
    local view = harness:view()
    if view.printerWaiting == true or (allFrontsAt ~= nil and view.advanceActive == true) then
      confirmPress(harness)
    else
      step(harness, {})
    end
    local calls = paintNow()
    local settled = harness:view()
    if allFrontsAt == nil then
      local every = true
      for cardId = 0, 24 do
        local entry = cardOf(settled, cardId)
        local fx = 8 + 32 * (cardId % 5)
        local fy = 8 + 32 * math.floor(cardId / 5)
        if
          entry == nil
          or type(entry.face) ~= "number"
          or not drew(calls, "card-face-" .. entry.face .. "-front", fx, fy)
        then
          every = false
          break
        end
      end
      if every then
        allFrontsAt = tick
      end
    elseif clearedAt == nil and drew(calls, "card-back", 8, 8) then
      clearedAt = tick
    end
    if clearedAt ~= nil and (type(settled.options) == "table" or currentMessageId(settled) == 16) then
      break
    end
  end
  Assert.notNil(allFrontsAt, "the terminal reveal paints every hidden face through the production plan")
  Assert.notNil(clearedAt, "the column clear paints cleared cards back through the production plan")
  harness.screen:dispose()
end

-- An override group offset and clip move every control-associated
-- visual: the card art, its cursor and flip effect, the relocated
-- memo plate icon and its multi-line label (relocation by a full
-- line keeps every line); the label draws under the plate clip
-- exactly like its sprite; an omitted quit plate hides its icon
-- and label, and a plan omitting every board control hides all
-- side labels. Paint and hits stop at the clip boundary.
function T.tests.override_group_moves_sprites_and_labels_and_clips_paint()
  local Interface = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipInterface",
    "the card game interface paints the committed preparation"
  )
  local MenuSurfaceModule = require("libs.ui.src.MenuSurface")
  local fixture = paintFixture()
  local scissors = {}
  fixture.graphics.intersectScissor = function(x, y, width, height)
    scissors[#scissors + 1] = { x = x, y = y, width = width, height = height }
    fixture.calls[#fixture.calls + 1] = { kind = "scissor", x = x, y = y, width = width, height = height }
  end
  fixture.graphics.transformPoint = function(x, y)
    return x, y
  end
  local cardRect = { x = 100, y = 100, width = 24, height = 24 }
  local memoRect = { x = 192, y = 8, width = 64, height = 64 }
  local function control(id, rect, action, paintName, paintValue)
    return MenuSurfaceModule.control({
      id = id,
      layer = "board",
      rect = rect,
      hitRect = rect,
      gesture = "activateOnDown",
      action = action,
      children = {
        MenuSurfaceModule.custom({ layer = "board", name = paintName, rect = rect, value = paintValue }),
      },
    })
  end
  local token = MenuSurfaceModule.build(
    { "board", "list" },
    MenuSurfaceModule.group({
      children = {
        MenuSurfaceModule.group({
          offset = { x = 10, y = 6 },
          clip = { x = 0, y = 0, width = 115, height = 140 },
          children = {
            control("card:0", cardRect, { kind = "cardPress", cardId = 0 }, "card", { cardId = 0 }),
          },
        }),
        MenuSurfaceModule.group({
          offset = { x = 10, y = 22 },
          clip = { x = 180, y = 0, width = 76, height = 110 },
          children = {
            control("memoSide", memoRect, { kind = "memoSide" }, "sprite", { role = "memoSide" }),
          },
        }),
      },
    }),
    { customOps = { card = true, sprite = true } }
  )
  Assert.isTrue(MenuSurfaceModule.hitTest(token, 115, 110) ~= nil, "the relocated card hits inside the clip")
  Assert.isNil(MenuSurfaceModule.hitTest(token, 130, 110), "the clip cuts hit admission past its edge")
  Assert.isNil(MenuSurfaceModule.hitTest(token, 20, 20), "the card's native spot admits nothing after the move")
  local inner = {
    screenRole = "coins",
    boardVisible = true,
    cards = blankPaintCards(),
    memoOpen = false,
    focus = 0,
    levelDisplay = 1,
    playerName = "GOLD",
    sprites = {
      cursor = { seq = 18, bank = 2, ticks = 0, target = "card:0" },
      memoIcon = { seq = 5, ticks = 0, target = "memoSide" },
      quitIcon = { seq = 2, ticks = 0, target = "quitSide" },
      flipEffect = { seq = 0, ticks = 0, target = "card:0" },
    },
  }
  local memoLabel = {}
  for _, part in ipairs({
    glyphTokens("Open"),
    { { kind = "line_break" } },
    glyphTokens("Memo"),
    { { kind = "line_break" } },
    glyphTokens("Quit"),
  }) do
    for _, token in ipairs(part) do
      memoLabel[#memoLabel + 1] = token
    end
  end
  fixture.manifest.messages[6] = memoLabel
  local plan = { panes = fixture.plan.panes, content = { menuSurface = token } }
  Interface.paint(fixture.graphics, fixture.assets, { view = inner }, plan)
  local calls = fixture.calls
  Assert.isTrue(drewImageAt(calls, "card-back", 110, 106), "the card paints at its offset admitted rect")
  Assert.isTrue(drewImageAt(calls, "cursor-2-18-0", 110, 106), "the cursor follows the relocated card")
  Assert.isTrue(drewImageAt(calls, "main-0-0", 122, 118), "the flip effect follows the relocated card")
  Assert.isTrue(drewImageAt(calls, "main-5-0", 234, 62), "the memo icon centers on the relocated plate")
  for _, call in ipairs(calls) do
    Assert.isFalse(call.kind == "draw" and call.image == "main-2-0", "the omitted quit plate hides its icon")
  end
  -- The memo label relocates a full line and more (22px) with its
  -- plate: all three lines keep their source pitch below the
  -- relocated origin instead of the tail being cut to capacity.
  local firstLine = textAt(calls, "text4", 210, 54)
  Assert.notNil(firstLine, "the memo label rides the relocated plate")
  assert(firstLine ~= nil, "first line asserted above")
  Assert.equal(joinedGlyphText(firstLine.tokens), "Open", "the first memo label line rides the plate")
  local secondLine = textAt(calls, "text4", 210, 70)
  Assert.notNil(secondLine, "the second memo label line survives relocation")
  assert(secondLine ~= nil, "second line asserted above")
  Assert.equal(joinedGlyphText(secondLine.tokens), "Memo", "the second memo label line keeps its pitch")
  local thirdLine = textAt(calls, "text4", 210, 86)
  Assert.notNil(thirdLine, "the third memo label line survives relocation")
  assert(thirdLine ~= nil, "third line asserted above")
  Assert.equal(joinedGlyphText(thirdLine.tokens), "Quit", "the third memo label line keeps its pitch")
  Assert.isNil(textAt(calls, "text4", 200, 168), "the omitted quit plate hides its label")
  -- The label draws immediately inside its plate's clip, the same
  -- scissor its sprite draws inside.
  local firstLineIndex = nil
  for index, call in ipairs(calls) do
    if call == firstLine then
      firstLineIndex = index
      break
    end
  end
  Assert.notNil(firstLineIndex, "the relocated memo label is located in the paint stream")
  assert(firstLineIndex ~= nil, "first line index asserted above")
  local clipBefore = calls[firstLineIndex - 1]
  Assert.isTrue(
    clipBefore ~= nil
      and clipBefore.kind == "scissor"
      and clipBefore.x == 190
      and clipBefore.y == 22
      and clipBefore.width == 76
      and clipBefore.height == 110,
    "the memo label draws under its plate clip"
  )
  -- A plan omitting every board visual control hides every side
  -- label and icon: an absent plate is never inferred from an
  -- operation count.
  local omitted = paintFixture()
  local emptyToken = MenuSurfaceModule.build(
    { "board", "list" },
    MenuSurfaceModule.group({ children = {} }),
    { customOps = { card = true, listRow = true, sprite = true } }
  )
  Interface.paint(
    omitted.graphics,
    omitted.assets,
    { view = inner },
    { panes = omitted.plan.panes, content = { menuSurface = emptyToken } }
  )
  Assert.isNil(textAt(omitted.calls, "text4", 200, 32), "an omitted memo plate hides its label")
  Assert.isNil(textAt(omitted.calls, "text4", 200, 160), "an omitted quit plate hides its label")
  for _, call in ipairs(omitted.calls) do
    Assert.isFalse(
      call.kind == "draw"
        and (
          call.image == "main-5-0"
          or call.image == "main-5-1"
          or call.image == "main-2-0"
          or call.image == "main-2-1"
        ),
      "omitted side plates hide their icons"
    )
  end
  local sawClip = false
  for _, scissor in ipairs(scissors) do
    if scissor.x == 10 and scissor.y == 6 and scissor.width == 115 and scissor.height == 140 then
      sawClip = true
    end
  end
  Assert.isTrue(sawClip, "card paint runs under the admitted group clip")
end

-- Persistent side art and clue totals follow their own lifecycles
-- across the workflow: the memo/quit icons stand (without
-- interactive side targets) through the main menu, Game Info, and
-- the tutorial; clue digits read reset zeroes before Play renders
-- the board, the round's actual totals on the board, and reset
-- zeroes again at the next main menu after the clear.
function T.tests.side_icons_persist_and_clues_follow_the_render_boundaries()
  local Interface = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipInterface",
    "the card game interface paints the committed preparation"
  )
  local MenuSurfaceModule = require("libs.ui.src.MenuSurface")
  local harness = openHarness({ coins = 100 })
  attach(harness)
  local fixture = paintFixture()
  fixture.assets.prompt = { draw = function() end }
  local function paintNow()
    for index = #fixture.calls, 1, -1 do
      fixture.calls[index] = nil
    end
    local status = harness:status()
    Interface.paint(fixture.graphics, fixture.assets, status, assert(status.presentation, "a plan publishes"))
    local snapshot = {}
    for index, call in ipairs(fixture.calls) do
      snapshot[index] = call
    end
    return snapshot, status
  end
  local function assertSideIcons(calls, label)
    Assert.isTrue(
      drewImageAt(calls, "main-5-0", 224, 40) or drewImageAt(calls, "main-5-1", 224, 40),
      label .. ": the memo icon persists"
    )
    Assert.isTrue(
      drewImageAt(calls, "main-2-0", 224, 176)
        or drewImageAt(calls, "main-2-1", 224, 176)
        or drewImageAt(calls, "main-3-0", 224, 176)
        or drewImageAt(calls, "main-3-1", 224, 176),
      label .. ": the quit icon persists"
    )
  end
  local function assertSideTargets(status, interactive, label)
    local token = status.presentation.content.menuSurface
    Assert.notNil(token, label .. ": the published plan carries its token")
    assert(token ~= nil, "token asserted above")
    local memo = MenuSurfaceModule.targetById(token, "memoSide")
    local quit = MenuSurfaceModule.targetById(token, "quitSide")
    if interactive then
      Assert.isTrue(memo ~= nil and memo.touchable == true, label .. ": the memo side admits input on the board")
      Assert.isTrue(quit ~= nil and quit.touchable == true, label .. ": the quit side admits input on the board")
    else
      Assert.isTrue(memo == nil or memo.touchable ~= true, label .. ": the memo side admits no input off the board")
      Assert.isTrue(quit == nil or quit.touchable ~= true, label .. ": the quit side admits no input off the board")
    end
  end
  local function assertZeroClues(calls, label)
    Assert.isTrue(drewImageAt(calls, "hint-points-0", 176, 8), label .. ": row clue points read reset zero")
    Assert.isTrue(drewImageAt(calls, "hint-voltorb-0", 184, 16), label .. ": row clue voltorbs read reset zero")
    Assert.isTrue(drewImageAt(calls, "hint-points-0", 16, 168), label .. ": column clue points read reset zero")
  end
  enterMainMenu(harness, "side art journey opens the main menu")
  local calls, status = paintNow()
  assertSideIcons(calls, "initial main menu")
  assertSideTargets(status, false, "initial main menu")
  assertZeroClues(calls, "initial main menu")
  navigatePress(harness, "down")
  confirmPress(harness)
  waitMenu(harness, { 21, 22, 23, 24 }, "side art journey reaches Game Info")
  calls, status = paintNow()
  assertSideIcons(calls, "Game Info")
  assertSideTargets(status, false, "Game Info")
  assertZeroClues(calls, "Game Info")
  confirmPress(harness)
  waitFor(harness, function(view)
    return view.screenRole == "howToPlay"
  end, 2000, "side art journey reaches the tutorial screen")
  calls, status = paintNow()
  assertSideIcons(calls, "tutorial")
  assertSideTargets(status, false, "tutorial")
  -- The tutorial message waits at its break for acknowledgment
  -- before returning to Game Info.
  for tick = 1, 6000 do
    if #menuOptionsOf(harness:view()) == 4 then
      break
    end
    if tick % 40 == 0 then
      confirmPress(harness)
    else
      step(harness, {})
    end
  end
  waitMenu(harness, { 21, 22, 23, 24 }, "side art journey returns from the tutorial")
  cancelPress(harness)
  enterMainMenu(harness, "side art journey returns to the main menu")
  confirmPress(harness)
  waitFor(harness, function(view)
    return focusOf(view) == 0 and cardOf(view, 0) ~= nil
  end, 2000, "side art journey renders the first board")
  calls, status = paintNow()
  assertSideIcons(calls, "first board")
  assertSideTargets(status, true, "first board")
  local firstRow = harness:view().rows[1]
  Assert.isTrue(
    drewImageAt(calls, "hint-points-" .. math.floor(firstRow.points / 10), 176, 8),
    "the rendered board paints its actual row points tens"
  )
  Assert.isTrue(
    drewImageAt(calls, "hint-points-" .. (firstRow.points % 10), 184, 8),
    "the rendered board paints its actual row points ones"
  )
  Assert.isTrue(
    drewImageAt(calls, "hint-voltorb-" .. firstRow.voltorbs, 184, 16),
    "the rendered board paints its actual row voltorbs"
  )
  touchCard(harness, 0)
  settleBoard(harness, "side art journey settles the flip")
  cancelPress(harness)
  waitPrompt(harness, "side art journey opens the quit prompt")
  confirmPress(harness)
  revealAndClear(harness, "side art journey clears the round")
  calls, status = paintNow()
  assertSideIcons(calls, "next main menu")
  assertSideTargets(status, false, "next main menu")
  assertZeroClues(calls, "next main menu")
  harness.screen:dispose()
end

-- While the memo panel animates, the screen marks the candidate
-- inert before resolution: a press delivered on the actual busy
-- tick (bypassing the helper's idle drain) toggles nothing and
-- leaks nothing after the animation, the published token is the
-- override's own token with no targets, and the identical press
-- after the animation toggles the flag.
function T.tests.panel_busy_candidate_is_inert_before_resolution()
  local Interface = requireFeature(
    "game.hgss.src.voltorbflip.VoltorbFlipInterface",
    "the card game interface paints the committed preparation"
  )
  local MenuSurfaceModule = require("libs.ui.src.MenuSurface")
  local sawInert, sawActive = false, false
  local returnedToken = nil
  local harness = openHarness({
    coins = 100,
    overrides = {
      dualDisplay = function(context, view)
        local plan = Interface.dualDisplay(context, view)
        if view.menuInert == true then
          sawInert = true
        else
          sawActive = true
        end
        if type(plan.content) == "table" then
          returnedToken = plan.content.menuSurface
        end
        return plan
      end,
    },
  })
  attach(harness)
  enterBoard(harness, "panel busy inert board entry")
  touchNative(harness, 224, 40)
  advanceUntil(harness, function(view)
    local panel = type(view.sprites) == "table" and view.sprites.panel or nil
    return panel ~= nil and panel.seq == 20
  end, 60, "setup opens the memo panel")
  Assert.isTrue(memoOpenOf(harness:view()), "setup opens the memo panel")
  Assert.isTrue(sawInert, "the override observes the inert status during the panel animation")
  local busyToken = getPlan(harness).content.menuSurface
  Assert.equal(busyToken, returnedToken, "the published busy token is the token the override returned")
  Assert.equal(#MenuSurfaceModule.targets(busyToken), 0, "the busy token carries no activatable targets")
  Assert.isNil(MenuSurfaceModule.hitTest(busyToken, 212, 92), "the busy token admits no press on the memo flag")
  Assert.isFalse(memoFlagsOf(cardOf(harness:view(), 0)).voltorb, "setup leaves the voltorb flag off")
  -- Deliver the press on the busy tick itself, mapped through the
  -- current published placement: accepted, it would toggle the
  -- voltorb flag on the selected card.
  local hostX, hostY = hostPoint(harness, 212, 92)
  harness.tick = harness.tick + 1
  harness.screen:updateFixed({ { type = "pointer_down", x = hostX, y = hostY, pointerId = 7 } })
  Assert.isFalse(
    memoFlagsOf(cardOf(harness:view(), 0)).voltorb,
    "the press delivered during the panel animation toggles nothing"
  )
  Assert.isTrue(memoOpenOf(harness:view()), "the busy press leaves the memo panel open")
  for _ = 1, 40 do
    step(harness, {})
  end
  Assert.isFalse(memoFlagsOf(cardOf(harness:view(), 0)).voltorb, "no busy command leaks after the animation")
  touchNative(harness, 212, 92)
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 0)).voltorb, "the same press after the animation toggles the flag")
  Assert.isTrue(sawActive, "ordinary stages resolve without the inert mark")
  local activeToken = getPlan(harness).content.menuSurface
  Assert.equal(activeToken, returnedToken, "the published active token is the token the override returned")
  local flagTarget = MenuSurfaceModule.targetById(activeToken, "flag:0")
  Assert.isTrue(flagTarget ~= nil and flagTarget.touchable == true, "the settled token admits the memo flag again")
  harness.screen:dispose()
end

-- Cancel during a list message's typewriter is no list cancellation
-- in either list, exactly like an early confirm; once the printer
-- finishes, cancel exits and returns as the source routes do.
function T.tests.cancel_waits_for_the_list_message_in_main_menu_and_game_info()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  for _ = 1, 200 do
    if currentMessageId(harness:view()) == 15 and harness:view().printerComplete == false then
      break
    end
    step(harness, {})
  end
  Assert.equal(currentMessageId(harness:view()), 15, "setup catches the main menu still printing")
  cancelPress(harness)
  Assert.equal(currentMessageId(harness:view()), 15, "an early cancel does not exit the main menu")
  enterMainMenu(harness, "the main list appears once the message finishes")
  navigatePress(harness, "down")
  confirmPress(harness)
  for _ = 1, 200 do
    if currentMessageId(harness:view()) == 20 and harness:view().printerComplete == false then
      break
    end
    step(harness, {})
  end
  Assert.equal(currentMessageId(harness:view()), 20, "setup catches Game Info still printing")
  cancelPress(harness)
  Assert.equal(currentMessageId(harness:view()), 20, "an early cancel does not leave Game Info")
  waitMenu(harness, { 21, 22, 23, 24 }, "the info list appears once its message finishes")
  cancelPress(harness)
  enterMainMenu(harness, "a finished info message cancels back to the main menu")
  harness.screen:dispose()
end

-- A focused memo-side activation resets the grid cursor to the first
-- card before the selector opens (retail SetGridCursor0), while a
-- touch activation keeps the selected card.
function T.tests.focused_memo_side_resets_to_first_card_and_touch_side_keeps_selection()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "memo side reset board entry")
  navigatePress(harness, "right")
  navigatePress(harness, "right")
  navigatePress(harness, "down")
  Assert.equal(focusOf(harness:view()), 7, "setup focuses a nonzero card")
  local cuesBefore = cueMark(harness)
  touchNative(harness, 224, 40)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == true
  end, 60, "a touch on the memo side opens touch memo play")
  Assert.isFalse(memoFocusedOf(harness:view()), "the touch route stays out of the selector")
  Assert.equal(focusOf(harness:view()), 7, "the touch route retains the selected card")
  Assert.isTrue(cueCount(harness, "SEQ_SE_DP_SELECT", cuesBefore) >= 1, "opening the memo plays select")
  touchNative(harness, 224, 40)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == false
  end, 60, "the memo side closes the panel again")
  touchNative(harness, 224, 40)
  touchNative(harness, 212, 92)
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 7)).voltorb, "setup marks the retained card")
  -- Close the panel, focus the memo side from card 7's row, and open
  -- it with the button: the selector must land on card zero. The
  -- touches carry no mode-switch lag, so navigation acts at once.
  touchNative(harness, 224, 40)
  navigatePress(harness, "right")
  navigatePress(harness, "right")
  navigatePress(harness, "right")
  Assert.equal(focusOf(harness:view()), "memo", "setup focuses the memo side")
  local openMark = cueMark(harness)
  confirmPress(harness)
  Assert.isTrue(memoFocusedOf(harness:view()), "the focused route opens the flag selector")
  Assert.equal(focusOf(harness:view()), 0, "the focused route resets the cursor to the first card")
  Assert.isTrue(cueCount(harness, "SEQ_SE_DP_SELECT", openMark) >= 1, "the focused open plays select")
  confirmPress(harness)
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 0)).voltorb, "the selector toggles the first card")
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 7)).voltorb, "the retained card keeps its earlier mark")
  harness.screen:dispose()
end

-- Quitting from either memo submode closes the panel first with the
-- decide cue; declining returns to the closed board with marks and
-- selection intact.
function T.tests.quit_from_either_memo_submode_closes_the_panel_and_declining_restores_the_closed_board()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "memo quit board entry")
  touchNative(harness, 224, 40)
  touchNative(harness, 212, 92)
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 0)).voltorb, "setup marks a card in Case touch memo")
  local touchMark = cueMark(harness)
  touchNative(harness, 224, 176)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == false
  end, 90, "quitting from touch memo closes the panel")
  Assert.isTrue(cueCount(harness, "SEQ_SE_DP_DECIDE", touchMark) >= 1, "the quit route plays decide")
  waitPrompt(harness, "the touch-memo quit prompt opens")
  navigatePress(harness, "down")
  confirmPress(harness)
  waitFor(harness, function(view)
    return view.boardActive == true
  end, 300, "declining the touch-memo quit restores play")
  Assert.isFalse(memoOpenOf(harness:view()), "the declined quit stays on the closed board")
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 0)).voltorb, "the marks survive the declined quit")
  -- Now the selector submode: X opens it, then the quit side closes
  -- everything before the confirmation.
  xPress(harness)
  Assert.isTrue(memoFocusedOf(harness:view()), "setup opens the selector")
  local selectorMark = cueMark(harness)
  touchNative(harness, 224, 176)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == false
  end, 90, "quitting from the selector closes the panel")
  Assert.isFalse(memoFocusedOf(harness:view()), "quitting from the selector closes the selector")
  Assert.isTrue(cueCount(harness, "SEQ_SE_DP_DECIDE", selectorMark) >= 1, "the selector quit plays decide")
  waitPrompt(harness, "the selector quit prompt opens")
  navigatePress(harness, "down")
  confirmPress(harness)
  waitFor(harness, function(view)
    return view.boardActive == true
  end, 300, "declining the selector quit restores play")
  Assert.isFalse(memoOpenOf(harness:view()), "the second decline also stays closed")
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 0)).voltorb, "the marks survive both declines")
  harness.screen:dispose()
end

-- One real FieldInput snapshot per fixed tick: X plus confirm in a
-- single batch flips the focused card (the grid returns the
-- selection on A before the outer X test) and retires the X; X on
-- its own tick then opens the selector, and a later
-- navigate-plus-confirm snapshot confirms the flag it started on,
-- because in the memo selector the button route wins over direction.
-- Navigating to the exit and confirming it on separate ticks still
-- leaves the selector.
function T.tests.field_input_snapshot_batch_confirms_before_memo_navigation()
  local FieldInput = require("libs.hgss.src.field.FieldInput")
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "field input batch board entry")
  local input = FieldInput.new()
  input:beginUi(harness.tick)
  input:pressUiButton("x", "key:x")
  input:pressAction("key:z")
  local snapshot = input:uiSnapshot(harness.tick, harness.screen.uiInput)
  input:releaseAction("key:z")
  harness.tick = harness.tick + 1
  harness.screen:updateFixed(snapshot)
  step(harness, {})
  step(harness, {})
  local view = harness:view()
  Assert.isTrue(flipStageOf(view, 0) ~= nil, "the snapshot confirm flips the focused card before X is read")
  Assert.isFalse(memoFocusedOf(view), "the same-batch X does not open the selector after the flip")
  Assert.isFalse(memoFlagsOf(cardOf(view, 0)).voltorb, "the same-batch confirm toggles through no ended stage")
  settleBoard(harness, "the snapshot-flipped card settles")
  navigatePress(harness, "down")
  Assert.equal(focusOf(harness:view()), 5, "setup focuses covered card 5 for the selector segment")
  xPress(harness)
  Assert.isTrue(memoFocusedOf(harness:view()), "X on its own tick opens the selector")
  view = harness:view()
  for _ = 1, 40 do
    if not (type(view.sprites) == "table" and type(view.sprites.panel) == "table" and view.sprites.panel.ticks < 8) then
      break
    end
    step(harness, {})
    view = harness:view()
  end
  navigatePress(harness, "down")
  Assert.equal(memoSelectorOf(harness:view()), 2, "setup puts the selector on the two flag")
  input:beginUi(harness.tick)
  input:pressDirection("south", "key:s")
  input:pressAction("key:z")
  local confirmSnapshot = input:uiSnapshot(harness.tick, harness.screen.uiInput)
  harness.tick = harness.tick + 1
  harness.screen:updateFixed(confirmSnapshot)
  view = harness:view()
  Assert.isTrue(memoFocusedOf(view), "the same-batch confirm stays in the selector")
  Assert.equal(memoSelectorOf(view), 2, "the same-batch confirm beats the memo direction")
  Assert.isTrue(memoFlagsOf(cardOf(view, 5)).two, "the same-batch confirm toggles the flag it started on")
  Assert.isFalse(memoFlagsOf(cardOf(view, 5)).voltorb, "the same-batch confirm toggles no other flag")
  navigatePress(harness, "down")
  Assert.equal(memoSelectorOf(harness:view()), 4, "a separate navigate reaches the selector exit")
  confirmPress(harness)
  view = harness:view()
  Assert.isFalse(memoFocusedOf(view), "confirming the exit on its own tick leaves the selector")
  Assert.isTrue(memoOpenOf(view), "leaving the selector returns to touch memo play")
  Assert.isTrue(memoFlagsOf(cardOf(view, 5)).two, "the exit activation toggles no flag")
  harness.screen:dispose()
end

-- A same-tick board chord moves the grid cursor once, to the neighbor
-- the retail board priority names, whichever physical source lands
-- first. The centre card's four neighbors are all distinct, so each
-- pair proves its winner; a held chord repeats the same choice.
function T.tests.board_direction_chords_choose_retail_priority_once()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "board chord entry")
  navigatePress(harness, "right")
  navigatePress(harness, "right")
  navigatePress(harness, "down")
  navigatePress(harness, "down")
  Assert.equal(focusOf(harness:view()), 12, "setup centres the grid cursor")
  local inverse = { [7] = "down", [17] = "up", [11] = "right", [13] = "left" }
  local cases = {
    { first = "up", second = "down", want = 7 },
    { first = "up", second = "left", want = 7 },
    { first = "up", second = "right", want = 7 },
    { first = "down", second = "left", want = 17 },
    { first = "down", second = "right", want = 17 },
    { first = "left", second = "right", want = 11 },
  }
  for _, case in ipairs(cases) do
    for _, order in ipairs({ { case.first, case.second }, { case.second, case.first } }) do
      sendDirectionChord(harness, order)
      Assert.equal(
        focusOf(harness:view()),
        case.want,
        "board chord " .. order[1] .. " plus " .. order[2] .. " moves once to the priority neighbor"
      )
      navigatePress(harness, inverse[case.want])
      Assert.equal(focusOf(harness:view()), 12, "setup recentres the grid cursor")
    end
  end
  local held = sendDirectionChord(harness, { "left", "down" })
  Assert.equal(focusOf(harness:view()), 17, "the fresh held chord picks down over left")
  advanceHeldChord(harness, held, 7)
  Assert.equal(focusOf(harness:view()), 17, "no repeat lands before its delay")
  deliverSnapshot(harness, held:uiSnapshot(harness.tick, harness.screen.uiInput))
  Assert.equal(focusOf(harness:view()), 22, "the held repeat chord picks down over left exactly once")
  harness.screen:dispose()
end

-- The memo selector reads the same chord through its own priority:
-- down, then left, then up, then right. The two flag's four neighbors
-- are all distinct, and a held chord repeats the same choice.
function T.tests.memo_direction_chords_choose_the_memo_priority_once()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "memo chord entry")
  xPress(harness)
  Assert.isTrue(memoFocusedOf(harness:view()), "setup opens the flag selector")
  navigatePress(harness, "down")
  Assert.equal(memoSelectorOf(harness:view()), 2, "setup centres the selector on the two flag")
  local function recentreSelector()
    local current = memoSelectorOf(harness:view())
    if current == 4 then
      navigatePress(harness, "up")
    elseif current == 1 then
      navigatePress(harness, "right")
    elseif current == 0 then
      navigatePress(harness, "right")
      navigatePress(harness, "right")
    elseif current == 3 then
      navigatePress(harness, "left")
    end
    Assert.equal(memoSelectorOf(harness:view()), 2, "setup recentres the selector")
  end
  local cases = {
    { first = "down", second = "left", want = 4 },
    { first = "down", second = "up", want = 4 },
    { first = "down", second = "right", want = 4 },
    { first = "left", second = "up", want = 1 },
    { first = "left", second = "right", want = 1 },
    { first = "up", second = "right", want = 0 },
  }
  for _, case in ipairs(cases) do
    for _, order in ipairs({ { case.first, case.second }, { case.second, case.first } }) do
      sendDirectionChord(harness, order)
      Assert.equal(
        memoSelectorOf(harness:view()),
        case.want,
        "memo chord " .. order[1] .. " plus " .. order[2] .. " moves once to the memo priority neighbor"
      )
      recentreSelector()
    end
  end
  local held = sendDirectionChord(harness, { "up", "left" })
  Assert.equal(memoSelectorOf(harness:view()), 1, "the fresh held chord picks left over up in the selector")
  advanceHeldChord(harness, held, 7)
  Assert.equal(memoSelectorOf(harness:view()), 1, "no selector repeat lands before its delay")
  deliverSnapshot(harness, held:uiSnapshot(harness.tick, harness.screen.uiInput))
  Assert.equal(memoSelectorOf(harness:view()), 0, "the held repeat chord picks left over up exactly once")
  harness.screen:dispose()
end

-- When the priority winner's edge is blocked, the cursor stays put:
-- the chord never falls back to its other candidate and never plays
-- the cursor cue for a move that did not happen.
function T.tests.blocked_direction_chords_do_not_fall_back_or_cue()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "blocked chord entry")
  navigatePress(harness, "left")
  Assert.equal(focusOf(harness:view()), "memo", "setup focuses the memo side above the board")
  local boardMark = cueMark(harness)
  sendDirectionChord(harness, { "up", "right" })
  Assert.equal(focusOf(harness:view()), "memo", "the blocked board winner leaves focus on the memo side")
  Assert.equal(cueCount(harness, "SEQ_SE_DP_SELECT", boardMark), 0, "the blocked board chord plays no cursor cue")
  confirmPress(harness)
  Assert.isTrue(memoFocusedOf(harness:view()), "setup opens the flag selector")
  Assert.equal(memoSelectorOf(harness:view()), 0, "setup starts the selector on the voltorb flag")
  navigatePress(harness, "right")
  navigatePress(harness, "left")
  Assert.equal(memoSelectorOf(harness:view()), 0, "setup returns the selector to its blocked edge")
  local memoMark = cueMark(harness)
  sendDirectionChord(harness, { "left", "right" })
  Assert.equal(memoSelectorOf(harness:view()), 0, "the blocked memo winner leaves the selector in place")
  Assert.equal(cueCount(harness, "SEQ_SE_DP_SELECT", memoMark), 0, "the blocked memo chord plays no cursor cue")
  harness.screen:dispose()
end

-- In the memo selector a fresh button in the same sampled tick wins
-- over direction, in X, then B, then A order, through the existing
-- routes exactly once: A toggles the flag it started on, B leaves the
-- selector with the panel open, and X closes the panel.
function T.tests.memo_buttons_precede_direction_in_the_same_snapshot()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "memo button chord entry")
  xPress(harness)
  navigatePress(harness, "down")
  Assert.equal(memoSelectorOf(harness:view()), 2, "setup centres the selector on the two flag")
  sendDirectionChord(harness, { "down" }, { confirm = true })
  Assert.isTrue(memoFocusedOf(harness:view()), "confirm plus direction stays in the selector")
  Assert.equal(memoSelectorOf(harness:view()), 2, "confirm plus direction does not move the selector")
  Assert.deepEqual(
    memoFlagsOf(cardOf(harness:view(), 0)),
    { voltorb = false, one = false, two = true, three = false },
    "confirm plus direction toggles only the flag it started on"
  )
  local cancelMark = cueMark(harness)
  sendDirectionChord(harness, { "up" }, { cancel = true })
  Assert.isFalse(memoFocusedOf(harness:view()), "cancel plus direction leaves the selector")
  Assert.isTrue(memoOpenOf(harness:view()), "cancel plus direction keeps the panel open")
  Assert.equal(cueCount(harness, "SEQ_SE_DP_SELECT", cancelMark), 0, "cancel plus direction plays no cursor cue")
  Assert.deepEqual(
    memoFlagsOf(cardOf(harness:view(), 0)),
    { voltorb = false, one = false, two = true, three = false },
    "cancel plus direction toggles nothing"
  )
  -- Wait out the selector exit tidy before reopening the selector.
  for _ = 1, 12 do
    step(harness, {})
  end
  confirmPress(harness)
  Assert.isTrue(memoFocusedOf(harness:view()), "setup reopens the selector for the X chord")
  navigatePress(harness, "down")
  sendDirectionChord(harness, { "right" }, { x = true })
  Assert.isFalse(memoFocusedOf(harness:view()), "X plus direction leaves the selector")
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == false
  end, 90, "X plus direction closes the panel")
  Assert.deepEqual(
    memoFlagsOf(cardOf(harness:view(), 0)),
    { voltorb = false, one = false, two = true, three = false },
    "X plus direction toggles nothing"
  )
  xPress(harness)
  Assert.isTrue(memoFocusedOf(harness:view()), "setup reopens the selector for the combined chord")
  navigatePress(harness, "down")
  sendDirectionChord(harness, { "down" }, { x = true, confirm = true, cancel = true })
  Assert.isFalse(memoFocusedOf(harness:view()), "the combined button chord leaves the selector")
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == false
  end, 90, "the combined chord closes the panel through X, not B or A")
  Assert.deepEqual(
    memoFlagsOf(cardOf(harness:view(), 0)),
    { voltorb = false, one = false, two = true, three = false },
    "the combined chord toggles nothing"
  )
  harness.screen:dispose()
end

-- Any-key waits read fresh keys only: a repeated direction chord
-- during payout counting neither snaps nor acknowledges the count.
function T.tests.repeated_direction_does_not_acknowledge_a_counting_wait()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "repeated wait entry")
  touchCard(harness, 2)
  confirmPress(harness)
  advanceUntil(harness, function(view)
    return (payoutDisplayOf(view) or 0) >= 1
  end, 400, "counting starts")
  Assert.equal(payoutDisplayOf(harness:view()), 1, "setup catches the count at its first step")
  send(harness, { { type = "navigate", direction = "down", ["repeat"] = true, directions = { down = true, left = true } } })
  Assert.isTrue(
    (payoutDisplayOf(harness:view()) or 0) < 3,
    "a repeated direction does not snap the counting display to its target"
  )
  harness.screen:dispose()
end

-- Outside the board and memo selector a list chord applies the
-- source's independent Up then Down checks in that order (not the
-- board priority and not latest-press wins), and a chord sampled
-- while the panel animates or the plan is inactive moves nothing
-- and replays nothing later.
function T.tests.direction_chords_apply_up_then_down_in_lists_and_stay_inert_while_busy_or_inactive()
  local menu = openHarness({ coins = 100 })
  attach(menu)
  enterMainMenu(menu, "list chord menu entry")
  Assert.equal(menu:view().menuCursor, 0, "setup starts the list on its first row")
  sendDirectionChord(menu, { "up", "down" })
  Assert.equal(menu:view().menuCursor, 0, "a list chord applies Up then Down in source order, netting the start row")
  menu.screen:dispose()

  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "inert chord entry")
  navigatePress(harness, "right")
  navigatePress(harness, "right")
  navigatePress(harness, "down")
  navigatePress(harness, "down")
  Assert.equal(focusOf(harness:view()), 12, "setup centres the grid cursor")
  local blockedTopology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 512, height = 192 },
    role = "world",
    touch = true,
    occupiedRegions = { { x = 0, y = 0, width = 512, height = 192 } },
  })
  harness.measurement = {
    width = 512,
    height = 192,
    topology = blockedTopology,
    pixelRatio = 1,
    signature = "voltorb-test-blocked-chord",
  }
  step(harness, {})
  Assert.equal(#getPlan(harness).panes, 0, "setup publishes the inactive empty plan")
  sendDirectionChord(harness, { "down", "right" })
  Assert.equal(focusOf(harness:view()), 12, "a chord under the inactive plan moves nothing")
  harness.measurement = dualMeasurement("voltorb-test-dual-restored-chord")
  step(harness, {})
  Assert.isTrue(#getPlan(harness).panes > 0, "restoring the layout republishes panes")
  Assert.equal(focusOf(harness:view()), 12, "the inactive chord never replays after restoration")
  touchNative(harness, 224, 40)
  advanceUntil(harness, function(view)
    local panel = type(view.sprites) == "table" and view.sprites.panel or nil
    return panel ~= nil and panel.seq == 20
  end, 60, "setup starts the memo panel animation")
  Assert.isTrue(memoOpenOf(harness:view()), "setup opens the memo panel by touch")
  sendDirectionChord(harness, { "down", "left" })
  Assert.equal(focusOf(harness:view()), 12, "a chord during the panel animation moves nothing")
  for _ = 1, 40 do
    step(harness, {})
  end
  Assert.equal(focusOf(harness:view()), 12, "the busy chord never replays after the panel settles")
  Assert.isTrue(memoOpenOf(harness:view()), "the busy chord leaves the settled panel open")
  harness.screen:dispose()
end

-- The turn-effect playing gate holds the flip outcome branch: while
-- the turn cue still plays, the committed face stands but counting
-- (and its message) does not start; once it ends, counting begins.
function T.tests.audio_playing_gate_holds_the_flip_outcome()
  -- The flip outcome waits for ALL SE players (GF_IsAnySEPlaying),
  -- not the turn cue's own player: block the all-SE query while the
  -- named turn cue reports idle, and the count still cannot start.
  -- The earned popup, however, already dispatched with the effect
  -- sprite at flip completion, ahead of the wait.
  local opts = { coins = 100, blockAnyEffectUntil = 1000000000 }
  local harness = openHarness(opts)
  attach(harness)
  enterBoard(harness, "audio gate board entry")
  touchCard(harness, 2)
  confirmPress(harness)
  for _ = 1, 24 do
    step(harness, {})
  end
  local held = harness:view()
  Assert.isTrue(cardOf(held, 2).face ~= nil, "the flip commits its face while the all-SE gate holds")
  Assert.isTrue(messageSeenSince(harness, 30, 1), "the earned popup dispatches at flip completion, ahead of the SE wait")
  Assert.equal(payoutDisplayOf(held) or 0, 0, "the payout display holds during the gate: counting has not started")
  opts.blockAnyEffectUntil = harness.tick
  settleBoard(harness, "the flip outcome proceeds once no SE plays")
  Assert.isTrue(messageSeenSince(harness, 30, 1), "counting starts after the gate releases")
  harness.screen:dispose()
end

-- The fanfare playing gate holds the win announcement before the
-- award: while the win fanfare plays, no award settles; once it
-- ends, the award proceeds.
function T.tests.fanfare_playing_gate_holds_the_win_award()
  -- The fanfare gate is armed only once the win message is up: every
  -- flip's suspense setup also waits fanfare-idle, so blocking the
  -- fanfare from the start would hold the flips themselves.
  local opts = { coins = 100 }
  local harness = openHarness(opts)
  attach(harness)
  enterBoard(harness, "fanfare gate board entry")
  flipByTouch(harness, 2, "fanfare gate flip one")
  flipByTouch(harness, 7, "fanfare gate flip two")
  flipByTouch(harness, 10, "fanfare gate flip three")
  flipByTouch(harness, 21, "fanfare gate winning flip")
  waitMessage(harness, 33, "the win message prints under the held fanfare")
  opts.blockFanfareUntil = 1000000000
  for _ = 1, 24 do
    step(harness, {})
  end
  Assert.isFalse(messageSeenSince(harness, 40, 1), "the award does not start while the win fanfare plays")
  Assert.equal(harness.profile.coins, 100, "no settlement lands during the fanfare gate")
  opts.blockFanfareUntil = harness.tick
  waitMessageThroughPrompts(harness, 40, "the award prints once the fanfare ends")
  Assert.equal(harness.profile.coins, 101, "the first award coin lands after the fanfare gate releases, not the whole payout")
  Assert.equal(totalDisplayOf(harness:view()), 101, "the displayed wallet is the live wallet after the gate releases")
  harness.screen:dispose()
end

-- Any fresh key advances the source waits: B snaps the payout count,
-- Y snaps the award count, and held-direction repeats never cycle a
-- list menu.
function T.tests.any_key_waits_and_list_repeat_rules()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterMainMenu(harness, "any-key menu opens")
  advanceUntil(harness, function(view)
    return view.options ~= nil
  end, 3000, "the main menu lists its choices")
  for _ = 1, 3 do
    send(harness, { { type = "navigate", direction = "down", ["repeat"] = true } })
  end
  Assert.equal(harness:view().menuCursor, 0, "held-direction repeats never cycle the list")
  navigatePress(harness, "down")
  Assert.equal(harness:view().menuCursor, 1, "a fresh navigate still moves the list")
  navigatePress(harness, "up")
  confirmPress(harness)
  waitFor(harness, function(view)
    return view.boardActive == true
  end, 3000, "Play opens the board")
  touchCard(harness, 2)
  confirmPress(harness)
  advanceUntil(harness, function(view)
    return (payoutDisplayOf(view) or 0) >= 1
  end, 400, "counting starts")
  local before = payoutDisplayOf(harness:view())
  cancelPress(harness)
  Assert.equal(payoutDisplayOf(harness:view()), 3, "B snaps the counting display to its target")
  Assert.isTrue(before < 3, "the count was still climbing before B")
  confirmPress(harness)
  settleBoard(harness, "the acknowledged flip returns to board play")
  harness.screen:dispose()

  local win = openHarness({ coins = 100 })
  attach(win)
  enterBoard(win, "any-key award entry")
  flipByTouch(win, 2, "any-key flip one")
  flipByTouch(win, 7, "any-key flip two")
  flipByTouch(win, 10, "any-key flip three")
  flipByTouch(win, 21, "any-key winning flip")
  waitMessageThroughPrompts(win, 40, "the award prints its earned message")
  advanceUntil(win, function(view)
    return (payoutDisplayOf(view) or 0) < 24
  end, 400, "the award count is running")
  send(win, { { type = "button", button = "y" } })
  Assert.equal(payoutDisplayOf(win:view()) or 0, 0, "Y snaps the award count to its end")
  Assert.equal(win.profile.coins, 124, "the snapped award keeps its settled balance")
  win.screen:dispose()
end

-- The quit prompt stands at the source template position: Yes at
-- tile y=10 (80 px), No directly below it.
function T.tests.quit_prompt_stands_at_the_source_position()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "prompt position board entry")
  cancelPress(harness)
  local view = waitPrompt(harness, "the quit prompt opens")
  Assert.isTrue(
    type(view.prompt) == "table" and type(view.prompt.buttons) == "table",
    "the prompt projects its buttons"
  )
  Assert.equal(view.prompt.buttons.yes.y, 80, "Yes stands at tile row 10")
  Assert.equal(view.prompt.buttons.no.y, 112, "No stands directly below Yes")
  cancelPress(harness)
  settleBoard(harness, "declining restores board play")
  harness.screen:dispose()
end

-- A fresh confirm while a slow page prints latches the AB speed-up:
-- the current glyph lands at once and held confirm prints one glyph
-- per tick afterwards.
function T.tests.fresh_and_held_confirm_speed_up_slow_printing()
  local harness = openHarness({
    coins = 100,
    options = { textSpeed = "slow", textFrame = 0 },
  })
  attach(harness)
  advanceUntil(harness, function(view)
    return view.messageId == 15
  end, 400, "the slow main menu message starts")
  step(harness, {})
  local revealed = harness:view().printerRevealed or 0
  Assert.isTrue(revealed <= 1, "slow printing starts at the retail cadence")
  confirmPress(harness)
  local sped = harness:view().printerRevealed or 0
  Assert.isTrue(sped > revealed, "a fresh confirm lands the current glyph at once")
  for _ = 1, 3 do
    send(harness, { { type = "held", confirm = true, directions = {} } })
  end
  local held = harness:view().printerRevealed or 0
  Assert.isTrue(held >= sped + 3, "held confirm prints one glyph per tick after the latch")
  harness.screen:dispose()
end

-- The real source MT stream drives the controller across rounds:
-- flipping the suspense-checked Voltorb consumes the same discarded
-- draw at controller level as at model level, so the next board's
-- hints match a model-only replay of the same stream.
function T.tests.real_mt_stream_matches_model_across_rounds()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local rng = PokegearRandom.new(987654321)
  local labels = {}
  harness.stream.beginRound = function() end
  harness.stream.draw = function(label)
    labels[#labels + 1] = label
    return rng:mt(label)
  end
  enterBoard(harness, "real MT board entry")
  touchCard(harness, 9)
  confirmPress(harness)
  waitFor(harness, allFacesShown, 3000, "the MT Voltorb ends the round into the reveal")
  revealAndClear(harness, "the MT round clears")
  enterMainMenu(harness, "the MT session returns to the menu")
  enterBoard(harness, "the MT second board opens")
  local controllerHints = harness:view().rows

  local VoltorbFlip = require("libs.hgss.src.field.VoltorbFlip")
  local modelRng = PokegearRandom.new(987654321)
  local modelLabels = {}
  local function modelDraw(label)
    modelLabels[#modelLabels + 1] = label
    return modelRng:mt(label)
  end
  local model = VoltorbFlip.new(modelDraw)
  local roundId = model:newRound()
  Assert.isTrue(type(roundId) == "number", "the model round starts")
  -- The model's flip itself burns the suspense draw, exactly as the
  -- controller's flip sequence does: no replay-side draw is needed.
  local flipped = model:flip(roundId, 9)
  Assert.isTrue(type(flipped) == "table", "the model Voltorb flip lands")
  local receipt = model:settle(roundId, { coins = 100, name = "GOLD" })
  Assert.isTrue(type(receipt) == "table", "the model round settles")
  local secondRoundId, secondView = model:newRound()
  Assert.isTrue(type(secondRoundId) == "number", "the model second round starts")
  for axis = 1, 5 do
    Assert.equal(
      controllerHints[axis].points,
      secondView.rows[axis].points,
      "row " .. axis .. " hints match across layers"
    )
    Assert.equal(
      controllerHints[axis].voltorbs,
      secondView.rows[axis].voltorbs,
      "row " .. axis .. " Voltorb hints match"
    )
    Assert.equal(harness:view().cols[axis].points, secondView.cols[axis].points, "column " .. axis .. " hints match")
    Assert.equal(
      harness:view().cols[axis].voltorbs,
      secondView.cols[axis].voltorbs,
      "column " .. axis .. " Voltorb hints match"
    )
  end
  Assert.equal(#labels, #modelLabels, "both layers consume the same draw count")
  for index = 1, #labels do
    Assert.equal(labels[index], modelLabels[index], "draw " .. index .. " carries the same label in both layers")
  end
  harness.screen:dispose()
end

-- Real-lease failure branches: a refused derived-asset demand and
-- an incomplete published manifest both fail preparation and hand
-- every image borrow back, never committing a partial bundle.
function T.tests.real_lease_failures_release_every_borrow()
  local derivedFail =
    openHarness({ coins = 100, realResources = true, derivedFailure = "fixture derived demand refused" })
  local derivedOutcome = nil
  for _ = 1, 20 do
    derivedOutcome = derivedFail.lease:prepare()
    if derivedOutcome.kind ~= "pending" then
      break
    end
  end
  assert(derivedOutcome ~= nil, "derived failure outcome asserted above")
  Assert.equal(derivedOutcome.kind, "failed", "a refused derived demand fails preparation")
  Assert.isTrue(
    tostring(derivedOutcome.error):find("fixture derived demand refused", 1, true) ~= nil,
    "the derived failure names its cause"
  )
  derivedFail.lease:release()
  Assert.equal(derivedFail.pool._live(), 0, "the derived failure borrows nothing")
  derivedFail.screen:dispose()
  derivedFail.owner:release()

  local manifestFail = openHarness({ coins = 100, realResources = true, incompleteManifest = true })
  local manifestOutcome = nil
  for _ = 1, 20 do
    manifestOutcome = manifestFail.lease:prepare()
    if manifestOutcome.kind ~= "pending" then
      break
    end
  end
  assert(manifestOutcome ~= nil, "manifest failure outcome asserted above")
  Assert.equal(manifestOutcome.kind, "failed", "an incomplete manifest fails preparation")
  Assert.isTrue(
    tostring(manifestOutcome.error):find("manifest is unavailable", 1, true) ~= nil,
    "the manifest failure names its cause"
  )
  manifestFail.lease:release()
  Assert.equal(manifestFail.pool._live(), 0, "the manifest failure borrows nothing")
  manifestFail.screen:dispose()
  manifestFail.owner:release()
end

-- Paint-side recording graphics over the host namespace: every draw,
-- color reset, and pane transform is captured, and any quad or image
-- construction during paint is counted so draw-time allocation shows.
---@return table recorder { graphics, calls, translates, counts }
local function recordingPaintGraphics()
  local calls, translates = {}, {}
  local counts = { newQuad = 0, newImage = 0 }
  local graphics = {
    draw = function(image, ...)
      calls[#calls + 1] = { kind = "draw", image = image, args = { ... } }
    end,
    setColor = function(r, g, b, a)
      calls[#calls + 1] = { kind = "color", r = r, g = g, b = b, a = a }
    end,
    rectangle = function(...)
      calls[#calls + 1] = { kind = "rect", args = { ... } }
    end,
    push = function() end,
    pop = function() end,
    origin = function() end,
    intersectScissor = function() end,
    translate = function(x, y)
      translates[#translates + 1] = { x = x, y = y }
    end,
    scale = function() end,
    transformPoint = function(x, y)
      return x, y
    end,
    newQuad = function(...)
      counts.newQuad = counts.newQuad + 1
      local real = love and love.graphics or nil
      assert(real ~= nil and real.newQuad ~= nil, "the host graphics namespace constructs quads")
      return real.newQuad(...)
    end,
    newImage = function(...)
      counts.newImage = counts.newImage + 1
      local real = love and love.graphics or nil
      assert(real ~= nil and real.newImage ~= nil, "the host graphics namespace constructs images")
      return real.newImage(...)
    end,
  }
  if love and love.graphics then
    setmetatable(graphics, { __index = love.graphics })
  end
  return { graphics = graphics, calls = calls, translates = translates, counts = counts }
end

-- The continuation draws in one recorded paint: draws of the borrowed
-- cursor atlas that carry a quad rather than bare image coordinates.
---@param recorder table
---@param cursorImage unknown
---@return table[] draws { index, quad, x, y }
local function cursorDrawsIn(recorder, cursorImage)
  local draws = {}
  for index, call in ipairs(recorder.calls) do
    if call.kind == "draw" and call.image == cursorImage and type(call.args[1]) ~= "number" then
      draws[#draws + 1] = { index = index, quad = call.args[1], x = call.args[2], y = call.args[3] }
    end
  end
  return draws
end

-- A waiting page publishes its wait age from zero, advances one tick per
-- fixed step at the source nine-tick phase cadence, draws the selected
-- style's phase quad at the right frame edge, and clears on
-- acknowledgment so the next wait restarts at phase zero.
function T.tests.waiting_message_page_shows_the_animated_continuation_arrow()
  local options = savedOptions()
  options.textFrame = 3
  local harness = openHarness({ coins = 100, realResources = true, options = options })
  attach(harness)
  enterMainMenu(harness, "continuation journey entry")
  navigatePress(harness, "down")
  confirmPress(harness)
  waitMenu(harness, { 21, 22, 23, 24 }, "continuation journey reaches Game Info")
  confirmPress(harness)
  waitMessage(harness, 25, "continuation journey long message prints")

  local function paintOnce(planOverride, viewOverride)
    local status = harness:status()
    local assets = assert(status.assets, "the ready screen commits its bundle")
    local recorder = recordingPaintGraphics()
    assets.renderer:drawPair(recorder.graphics, viewOverride or status, planOverride or status.presentation)
    Assert.equal(recorder.counts.newQuad, 0, "painting creates no quads")
    Assert.equal(recorder.counts.newImage, 0, "painting creates no images")
    local cursorImage = assets.images[CURSOR_PATH] and assets.images[CURSOR_PATH].image or nil
    return recorder, cursorDrawsIn(recorder, cursorImage), status
  end

  local function assertCursorDrawn(recorder, draws, status, expectedPhase, label)
    local assets = assert(status.assets, "the ready screen commits its bundle")
    local cursor = assert(assets.continuationCursor, "the ready bundle carries the prepared continuation cursor")
    Assert.equal(#draws, 1, label .. ": exactly one continuation quad draws")
    local drawn = draws[1]
    Assert.isTrue(
      drawn.quad == cursor.quads[3][expectedPhase],
      label .. ": the drawn quad is frame style 3 phase " .. expectedPhase
    )
    Assert.equal(drawn.x, 240, label .. ": the arrow anchors at the right frame edge")
    Assert.equal(drawn.y, 168, label .. ": the arrow anchors at the main window bottom")
    if type(drawn.quad.getViewport) == "function" then
      local vx, vy, vw, vh = drawn.quad:getViewport()
      Assert.equal(vx, expectedPhase * 16, label .. ": the phase column matches the cycle")
      Assert.equal(vy, 48, label .. ": the style row matches the selected frame")
      Assert.equal(vw, 16, label .. ": the arrow is one tile wide")
      Assert.equal(vh, 16, label .. ": the arrow is one tile tall")
    end
    local white = false
    for index = 1, drawn.index - 1 do
      local call = recorder.calls[index]
      if call.kind == "color" then
        white = call.r == 1 and call.g == 1 and call.b == 1 and call.a == 1
      end
    end
    Assert.isTrue(white, label .. ": the arrow draws at the reset white color")
  end

  -- No arrow stands while the page is still printing.
  local _, printingDraws = paintOnce()
  Assert.equal(#printingDraws, 0, "no continuation arrow draws while the page prints")
  Assert.isTrue(harness:view().printerWaiting ~= true, "the tutorial page is still printing")

  waitFor(harness, function(view)
    return view.printerWaiting == true
  end, 4000, "the tutorial page reaches its break")

  -- Sample the wait at the source cadence boundaries: phase changes land
  -- only on whole nine-tick framePrinterTicks multiples.
  local samples = { { 0, 0 }, { 8, 0 }, { 9, 1 }, { 17, 1 }, { 18, 2 }, { 26, 2 }, { 27, 1 }, { 35, 1 }, { 36, 0 } }
  local current = 0
  for _, sample in ipairs(samples) do
    local target, expectedPhase = sample[1], sample[2]
    for _ = current + 1, target do
      step(harness, {})
    end
    current = target
    local view = harness:view()
    Assert.isTrue(view.printerWaiting == true, "the page still waits at tick " .. target)
    Assert.equal(view.printerWaitTicks, target, "the published wait age at tick " .. target)
    local firstRecorder, firstDraws, status = paintOnce()
    assertCursorDrawn(firstRecorder, firstDraws, status, expectedPhase, "wait tick " .. target)
    -- A repeated draw of the same fixed snapshot is identical and
    -- mutates neither the snapshot nor the wait clock.
    local _, secondDraws = paintOnce()
    Assert.equal(#secondDraws, 1, "wait tick " .. target .. ": the redraw draws the arrow once")
    Assert.isTrue(secondDraws[1].quad == firstDraws[1].quad, "wait tick " .. target .. ": the redraw reuses the quad")
    Assert.equal(secondDraws[1].x, firstDraws[1].x, "wait tick " .. target .. ": the redraw keeps the anchor")
    Assert.equal(secondDraws[1].y, firstDraws[1].y, "wait tick " .. target .. ": the redraw keeps the anchor")
    Assert.equal(harness:view().printerWaitTicks, target, "painting advances no wait age")
  end

  -- The same snapshot paints under a relocated board pane with the
  -- anchor still in native coordinates: the pane transform applies
  -- once, never twice.
  local status = harness:status()
  local plan = assert(status.presentation, "the ready screen publishes its plan")
  local shiftedPanes = {}
  local shiftedOrigin = nil
  for _, pane in ipairs(plan.panes) do
    if pane.id == "controls" then
      local placement = {}
      for key, value in pairs(pane.placement) do
        placement[key] = value
      end
      local function shiftedRect(rect)
        return { x = rect.x + 300, y = rect.y + 40, width = rect.width, height = rect.height }
      end
      placement.frame = shiftedRect(pane.placement.frame)
      if type(pane.placement.origin) == "table" then
        placement.origin = shiftedRect(pane.placement.origin)
      end
      if type(pane.placement.clipRect) == "table" then
        placement.clipRect = shiftedRect(pane.placement.clipRect)
      end
      local origin = placement.origin or placement.frame
      shiftedOrigin = { x = origin.x, y = origin.y }
      shiftedPanes[#shiftedPanes + 1] = { id = pane.id, placement = placement, interactive = pane.interactive }
    else
      shiftedPanes[#shiftedPanes + 1] = pane
    end
  end
  local shiftedRecorder, shiftedDraws, shiftedStatus = paintOnce({ panes = shiftedPanes, content = plan.content })
  assertCursorDrawn(shiftedRecorder, shiftedDraws, shiftedStatus, 0, "relocated board pane")
  local sawShiftedOrigin = false
  for _, translate in ipairs(shiftedRecorder.translates) do
    if translate.x == shiftedOrigin.x and translate.y == shiftedOrigin.y then
      sawShiftedOrigin = true
    end
  end
  Assert.isTrue(sawShiftedOrigin, "the relocated pane transform reaches the painter")

  -- The small instant window never carries the arrow, even on a waiting
  -- snapshot: only the main message window owns the decoration.
  local smallView = {}
  for key, value in pairs(harness:view()) do
    smallView[key] = value
  end
  smallView.messageId = 30
  smallView.printerWaiting = true
  smallView.printerWaitTicks = 0
  local _, smallDraws = paintOnce(nil, { view = smallView })
  Assert.equal(#smallDraws, 0, "the small instant window never carries the continuation arrow")

  -- Acknowledgment hides the arrow and clears the wait age; the next
  -- page break starts a fresh wait at phase zero.
  confirmPress(harness)
  local afterAck = harness:view()
  Assert.isTrue(afterAck.printerWaiting ~= true, "acknowledgement ends the wait")
  Assert.isTrue(
    afterAck.printerWaitTicks == nil or afterAck.printerWaitTicks == 0,
    "acknowledgement clears the wait age"
  )
  local _, ackDraws = paintOnce()
  Assert.equal(#ackDraws, 0, "no continuation arrow draws after acknowledgement")
  waitFor(harness, function(view)
    return view.printerWaiting == true
  end, 4000, "the next tutorial page reaches its break")
  local nextWait = harness:view()
  Assert.equal(nextWait.printerWaitTicks, 0, "the next wait starts at age zero")
  local restartRecorder, restartDraws, restartStatus = paintOnce()
  assertCursorDrawn(restartRecorder, restartDraws, restartStatus, 0, "the next wait")
  harness.screen:dispose()
  harness.owner:release()
  Assert.equal(harness.pool._live(), 0, "the waiting journey returns every borrow")
end

-- Preparation-side recording graphics: quads are plain records carrying
-- their atlas rect, so construction counts, cursor failures, and
-- exactly-once releases stay observable per quad.
---@param failCursorAfter integer? fail the cursor quad after this many successes
---@return table graphics
local function recordingQuadGraphics(failCursorAfter)
  local created = {}
  local cursorCreated = 0
  local graphics = { created = created }
  function graphics.newQuad(x, y, width, height, textureWidth, textureHeight)
    if width == 16 and height == 16 then
      cursorCreated = cursorCreated + 1
      if failCursorAfter ~= nil and cursorCreated > failCursorAfter then
        error("injected continuation quad failure", 0)
      end
    end
    local quad = {
      x = x,
      y = y,
      width = width,
      height = height,
      textureWidth = textureWidth,
      textureHeight = textureHeight,
      releases = 0,
    }
    function quad:getViewport()
      return self.x, self.y, self.width, self.height
    end
    function quad:getTextureDimensions()
      return self.textureWidth, self.textureHeight
    end
    function quad:release()
      self.releases = self.releases + 1
    end
    created[#created + 1] = quad
    return quad
  end
  function graphics.newImage()
    error("preparation borrows images through the pool", 0)
  end
  graphics._cursorCreated = function()
    return cursorCreated
  end
  if love and love.graphics then
    setmetatable(graphics, { __index = love.graphics })
  end
  return graphics
end

---@param harness table
---@return table outcome
local function prepareRealLease(harness)
  local outcome = nil
  for _ = 1, 200 do
    outcome = harness.lease:prepare()
    if outcome.kind ~= "pending" then
      break
    end
  end
  assert(outcome ~= nil, "the real lease settles its preparation")
  return outcome
end

-- The continuation cursor is part of the one ready bundle: its path
-- borrows exactly once beside the prompt set, every style and phase
-- quad is prepared before commit at the nonzero selected style, paint
-- allocates nothing, and close or reopen returns each quad and borrow
-- once. A missing cursor asset or a partial quad failure fails
-- preparation by name and unwinds every construction.
function T.tests.card_game_preparation_owns_the_continuation_cursor()
  local options = savedOptions()
  options.textFrame = 3

  local graphics = recordingQuadGraphics()
  local harness = openHarness({ coins = 100, realResources = true, options = options, graphics = graphics })
  attach(harness)
  local outcome = prepareRealLease(harness)
  Assert.equal(outcome.kind, "ready", "the real lease prepares the synthetic closure")
  local assets = assert(outcome.assets, "a ready preparation commits its bundle")
  Assert.equal(harness.pool._byPath()[CURSOR_PATH], 1, "the continuation cursor path borrows exactly once")
  local cursor = assert(assets.continuationCursor, "the ready bundle carries the prepared continuation cursor")
  Assert.equal(cursor.path, CURSOR_PATH, "the cursor record names its pooled atlas path")
  Assert.deepEqual(cursor.cycle, { 0, 1, 2, 1 }, "the cursor record carries the source cycle")
  Assert.equal(cursor.framePrinterTicks, 9, "the cursor record carries the source phase timing")
  Assert.deepEqual(cursor.placement, { x = 240, y = 168, width = 16, height = 16 }, "the cursor record placement")
  for style = 0, CURSOR_STYLE_COUNT - 1 do
    local phases = assert(cursor.quads[style], "every frame style prepares cursor quads")
    for phase = 0, 2 do
      local quad = assert(phases[phase], "every phase prepares a cursor quad")
      local vx, vy, vw, vh = quad:getViewport()
      Assert.equal(vx, phase * 16, "style " .. style .. " phase " .. phase .. " column")
      Assert.equal(vy, style * 16, "style " .. style .. " phase " .. phase .. " row")
      Assert.equal(vw, 16, "style " .. style .. " phase " .. phase .. " width")
      Assert.equal(vh, 16, "style " .. style .. " phase " .. phase .. " height")
    end
  end
  Assert.equal(graphics._cursorCreated(), CURSOR_STYLE_COUNT * 3, "all styles and phases prepare before commit")
  local createdBeforePaint = #graphics.created
  enterMainMenu(harness, "preparation journey entry")
  local status = harness:status()
  local recorder = recordingPaintGraphics()
  assert(status.assets, "the ready screen commits its bundle")
  status.assets.renderer:drawPair(recorder.graphics, status, status.presentation)
  Assert.equal(recorder.counts.newQuad, 0, "painting creates no quads")
  Assert.equal(recorder.counts.newImage, 0, "painting creates no images")
  Assert.equal(#graphics.created, createdBeforePaint, "painting prepares no geometry")
  harness.screen:dispose()
  Assert.equal(harness.pool._live(), 0, "close returns every borrow")
  for _, quad in ipairs(graphics.created) do
    Assert.equal(quad.releases, 1, "every prepared quad releases exactly once on close")
  end
  Assert.isNil(harness.owner:release(), "owner release after close is clean")
  Assert.equal(harness.pool._live(), 0, "owner release leaks no image")

  -- Reopen prepares the same complete cursor set again.
  local reopened = openHarness({
    coins = 100,
    realResources = true,
    options = options,
    graphics = recordingQuadGraphics(),
  })
  local reopenedOutcome = prepareRealLease(reopened)
  Assert.equal(reopenedOutcome.kind, "ready", "reopen prepares the closure again")
  Assert.equal(reopened.pool._byPath()[CURSOR_PATH], 1, "reopen borrows the cursor exactly once")
  reopened.lease:release()
  Assert.equal(reopened.pool._live(), 0, "reopen close returns every borrow")
  reopened.screen:dispose()
  reopened.owner:release()

  -- A missing cursor asset fails preparation by name: no ready bundle
  -- silently omits the arrow, and every borrow already taken returns.
  local missingManifest = promptUiManifest()
  missingManifest.assets[CURSOR_ASSET] = nil
  local missing = openHarness({
    coins = 100,
    realResources = true,
    options = options,
    uiManifest = missingManifest,
    graphics = recordingQuadGraphics(),
  })
  local missingOutcome = prepareRealLease(missing)
  Assert.equal(missingOutcome.kind, "failed", "a missing cursor asset fails preparation")
  local missingError = tostring(missingOutcome.error):lower()
  Assert.isTrue(
    missingError:find("cursor", 1, true) ~= nil or missingError:find("continuation", 1, true) ~= nil,
    "the missing-cursor failure names the cursor: " .. tostring(missingOutcome.error)
  )
  Assert.isNil(missingOutcome.assets, "a failed preparation commits no bundle")
  Assert.isTrue(
    (missing.pool._byPath()[CURSOR_PATH] or 0) == 0,
    "the missing cursor never borrows"
  )
  missing.lease:release()
  Assert.equal(missing.pool._live(), 0, "the missing-cursor failure returns every borrow")
  missing.screen:dispose()
  missing.owner:release()

  -- A quad failure mid-construction unwinds the partial set: the
  -- primary cause survives, no bundle commits, and every quad and
  -- borrow constructed so far releases exactly once.
  local failingGraphics = recordingQuadGraphics(5)
  local failing = openHarness({
    coins = 100,
    realResources = true,
    options = options,
    graphics = failingGraphics,
  })
  local failingOutcome = prepareRealLease(failing)
  Assert.equal(failingOutcome.kind, "failed", "partial quad construction fails preparation")
  Assert.isTrue(
    tostring(failingOutcome.error):find("injected continuation quad failure", 1, true) ~= nil,
    "the primary quad failure survives cleanup: " .. tostring(failingOutcome.error)
  )
  Assert.isNil(failingOutcome.assets, "a failed preparation commits no bundle")
  Assert.equal(failing.pool._byPath()[CURSOR_PATH], 1, "the cursor path entered the demand set")
  for _, quad in ipairs(failingGraphics.created) do
    Assert.equal(quad.releases, 1, "every quad built before the failure releases exactly once")
  end
  local borrowedTotal = 0
  for _, count in pairs(failing.pool._byPath()) do
    borrowedTotal = borrowedTotal + count
  end
  failing.lease:release()
  Assert.equal(failing.pool._live(), 0, "the quad failure returns every borrow")
  Assert.equal(failing.pool._released(), borrowedTotal, "every borrow releases exactly once after the fault")
  failing.screen:dispose()
  failing.owner:release()
end

-- The award count is the wallet itself: paying four coins into a wallet
-- of one hundred moves the live balance one coin per award tick, the
-- displayed total always equals the live balance, the displayed
-- remainder mirrors the unpaid coins, and the final cue lands on the
-- tick after the last coin with no further grant.
function T.tests.award_ticks_credit_the_live_wallet_one_coin_at_a_time()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "live award entry")
  flipByTouch(harness, 7, "live award first flip")
  flipByTouch(harness, 10, "live award second flip")
  local awardCueAt = cueMark(harness)
  cancelPress(harness)
  waitPrompt(harness, "live award quit prompt opens")
  confirmPress(harness)
  waitMessage(harness, 40, "live award prints its earned message")
  Assert.isTrue(harness.profile.coins <= 101, "the award moves at most the first coin before any counting tick")
  local previousCoins = harness.profile.coins
  local previousPayout = payoutDisplayOf(harness:view())
  local reachedFullAtTick = nil
  for tick = 1, 12 do
    if cueCount(harness, "SEQ_SE_GS_COIN_PAYOUT_LAST", awardCueAt) > 0 then
      break
    end
    step(harness, {})
    local view = harness:view()
    local coinsNow = harness.profile.coins
    Assert.isTrue(
      coinsNow >= previousCoins and coinsNow - previousCoins <= 1,
      "an award tick grants at most one coin"
    )
    Assert.equal(totalDisplayOf(view), coinsNow, "the displayed wallet is the live wallet after every award tick")
    local payoutNow = payoutDisplayOf(view)
    if payoutNow ~= nil and previousPayout ~= nil then
      Assert.isTrue(payoutNow <= previousPayout, "the displayed remainder never grows during the award")
    end
    if payoutNow ~= nil then
      Assert.equal(coinsNow + payoutNow, 104, "live wallet plus displayed remainder stays the full payout")
    end
    previousCoins, previousPayout = coinsNow, payoutNow
    if coinsNow == 104 and payoutNow == 0 then
      reachedFullAtTick = tick
    end
  end
  Assert.equal(harness.profile.coins, 104, "the award credits every earned coin into the live wallet")
  Assert.equal(payoutDisplayOf(harness:view()), 0, "the completed award displays no remainder")
  Assert.isTrue(reachedFullAtTick ~= nil, "the wallet fills before the finalizing tick")
  Assert.equal(
    cueCount(harness, "SEQ_SE_GS_COIN_PAYOUT_LAST", awardCueAt),
    1,
    "the final payout cue plays exactly once"
  )
  Assert.equal(
    cueCount(harness, "SEQ_SE_GS_COIN_PAYOUT_ONE", awardCueAt),
    2,
    "the initial cue and the pre-remainder-four cue play once each"
  )
  local drawsAtDone = harness.stream.count
  harness.stream.beginRound(0)
  revealAndClear(harness, "the live-credited award reveals and clears")
  enterMainMenu(harness, "the live-credited award returns to the main menu")
  Assert.equal(harness.stream.count, drawsAtDone + 11, "exactly one new board follows the completed award")
  Assert.equal(harness.profile.coins, 104, "the completed award pays exactly once")
  harness.screen:dispose()
end

-- Skipping the count grants the fitting remainder in the one model call:
-- mid-count, and again while the receipt printer itself is waiting, one
-- fresh press lands every remaining fitting coin, plays the final cue
-- once, acknowledges the printer, and no later tick pays or cues again.
function T.tests.skipping_an_award_grants_the_fitting_remainder_once()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "skip award entry")
  flipByTouch(harness, 2, "skip award flip one")
  flipByTouch(harness, 7, "skip award flip two")
  flipByTouch(harness, 10, "skip award flip three")
  local awardCueAt = cueMark(harness)
  cancelPress(harness)
  waitPrompt(harness, "skip award quit prompt opens")
  confirmPress(harness)
  waitMessage(harness, 40, "skip award prints its earned message")
  step(harness, {})
  step(harness, {})
  Assert.isTrue(
    harness.profile.coins > 100 and harness.profile.coins < 112,
    "the count is still paying the live wallet before the skip"
  )
  Assert.equal(totalDisplayOf(harness:view()), harness.profile.coins, "the displayed wallet matches the live wallet mid-count")
  Assert.equal(cueCount(harness, "SEQ_SE_GS_COIN_PAYOUT_LAST", awardCueAt), 0, "no final cue plays before the skip")
  confirmPress(harness)
  Assert.equal(harness.profile.coins, 112, "the skip grants the fitting remainder in one tick")
  Assert.equal(payoutDisplayOf(harness:view()), 0, "the skip clears the displayed remainder")
  Assert.equal(totalDisplayOf(harness:view()), 112, "the skip displays the granted wallet")
  Assert.equal(cueCount(harness, "SEQ_SE_GS_COIN_PAYOUT_LAST", awardCueAt), 1, "the skip plays the final cue once")
  local oneCuesAtSkip = cueCount(harness, "SEQ_SE_GS_COIN_PAYOUT_ONE", awardCueAt)
  for _ = 1, 3 do
    step(harness, {})
  end
  Assert.equal(harness.profile.coins, 112, "no tick after the skip pays again")
  Assert.equal(cueCount(harness, "SEQ_SE_GS_COIN_PAYOUT_LAST", awardCueAt), 1, "no tick after the skip repeats the final cue")
  Assert.equal(cueCount(harness, "SEQ_SE_GS_COIN_PAYOUT_ONE", awardCueAt), oneCuesAtSkip, "no tick after the skip repeats a count cue")
  harness.stream.beginRound(0)
  revealAndClear(harness, "the skipped award reveals and clears")
  enterMainMenu(harness, "the skipped award returns to the main menu")
  Assert.equal(harness.profile.coins, 112, "the skipped award lands exactly once")
  harness.screen:dispose()

  -- The same skip under a waiting receipt printer, on the advanced
  -- board whose longer count outlives the fast printer: one press must
  -- acknowledge the printer and grant the remainder, never re-route.
  local options = savedOptions()
  options.textSpeed = "fast"
  local waiting = openHarness({ coins = 100, options = options })
  attach(waiting)
  enterBoard(waiting, "printer-wait skip entry")
  flipByTouch(waiting, 2, "printer-wait skip flip one")
  flipByTouch(waiting, 7, "printer-wait skip flip two")
  flipByTouch(waiting, 10, "printer-wait skip flip three")
  flipByTouch(waiting, 21, "printer-wait skip winning flip")
  waitMessageThroughPrompts(waiting, 40, "printer-wait skip first award prints")
  confirmPress(waiting)
  Assert.equal(waiting.profile.coins, 124, "skipping the first award grants its payout")
  Assert.equal(payoutDisplayOf(waiting:view()), 0, "skipping the first award clears its remainder")
  local advanceMark = #waiting.messagesLog
  waiting.stream.beginRound(0)
  revealAndClear(waiting, "the first skipped award reveals and clears")
  waitFor(waiting, function()
    return messageSeenSince(waiting, 41, advanceMark) and messageSeenSince(waiting, 42, advanceMark)
  end, 4000, "the level advances after the first skipped award")
  enterMainMenu(waiting, "the advanced session returns to the main menu")
  enterBoard(waiting, "the advanced board opens for the printer-wait skip")
  flipByTouch(waiting, 2, "advanced award flip one")
  flipByTouch(waiting, 10, "advanced award flip two")
  flipByTouch(waiting, 18, "advanced award flip three")
  flipByTouch(waiting, 21, "advanced award winning flip")
  local awardMark = cueMark(waiting)
  waitMessageThroughPrompts(waiting, 40, "the advanced award prints its earned message")
  advanceUntil(waiting, function(view)
    return view.printerWaiting == true and (payoutDisplayOf(view) or 0) > 0
  end, 300, "the advanced award count runs under the waiting receipt printer")
  local waitingView = waiting:view()
  Assert.isTrue(waiting.profile.coins < 178, "the advanced count is still paying the live wallet while the printer waits")
  Assert.equal(
    waiting.profile.coins + (payoutDisplayOf(waitingView) or 0),
    178,
    "live wallet plus displayed remainder is the full advanced payout"
  )
  Assert.equal(cueCount(waiting, "SEQ_SE_GS_COIN_PAYOUT_LAST", awardMark), 0, "no final cue plays while the printer waits")
  confirmPress(waiting)
  Assert.equal(waiting.profile.coins, 178, "one press under the waiting printer grants the fitting remainder")
  Assert.equal(payoutDisplayOf(waiting:view()), 0, "the printer-wait skip clears the displayed remainder")
  Assert.equal(totalDisplayOf(waiting:view()), 178, "the printer-wait skip displays the granted wallet")
  Assert.isFalse(waiting:view().printerWaiting, "the skipping press also acknowledges the waiting printer")
  Assert.equal(cueCount(waiting, "SEQ_SE_GS_COIN_PAYOUT_LAST", awardMark), 1, "the printer-wait skip plays the final cue once")
  step(waiting, {})
  step(waiting, {})
  Assert.equal(waiting.profile.coins, 178, "no tick after the printer-wait skip pays again")
  Assert.equal(cueCount(waiting, "SEQ_SE_GS_COIN_PAYOUT_LAST", awardMark), 1, "no tick after the printer-wait skip repeats the final cue")
  waiting.screen:dispose()
end

-- A grant refused after the first award coin propagates out of the tick
-- and changes nothing: the live coin stays, the remainder is never
-- granted by disposal or later ticks, and no save captures under the
-- live card game while the partial award stands.
function T.tests.a_refused_award_grant_keeps_the_first_coin_and_dispose_pays_no_more()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "refused award entry")
  flipByTouch(harness, 7, "refused award first flip")
  flipByTouch(harness, 10, "refused award second flip")
  local awardCueAt = cueMark(harness)
  cancelPress(harness)
  waitPrompt(harness, "refused award quit prompt opens")
  confirmPress(harness)
  waitMessage(harness, 40, "refused award prints its earned message")
  local guard = 0
  while harness.profile.coins < 101 and guard < 5 do
    step(harness, {})
    guard = guard + 1
  end
  Assert.equal(harness.profile.coins, 101, "the first award grant is live before the refusal")
  Assert.equal(payoutDisplayOf(harness:view()), 3, "one coin of the remainder is retired")
  Assert.equal(totalDisplayOf(harness:view()), 101, "the displayed wallet is the live wallet after the first grant")
  local awardActive = true
  local coordinator = FieldSaveCoordinator.new({
    voltorbFlipScriptHost = {
      isActive = function()
        return awardActive
      end,
    },
    overworld = {
      isStableForSave = function()
        return true
      end,
    },
    battleCoordinator = {
      activeBattle = function()
        return nil
      end,
      hasLaunch = function()
        return false
      end,
    },
  })
  local snapshot, reason = coordinator:capture(false)
  Assert.isNil(snapshot, "no save is captured while the partial award is live")
  Assert.equal(reason, "Save deferred: a card game is active", "the save refusal names the live card game")
  harness.model.settle = function()
    return false, "injected grant refusal"
  end
  Assert.throws(function()
    step(harness, {})
  end, "a refused award grant propagates out of the award tick")
  Assert.equal(harness.profile.coins, 101, "the refused grant changes no coins")
  Assert.equal(cueCount(harness, "SEQ_SE_GS_COIN_PAYOUT_LAST", awardCueAt), 0, "the refused grant plays no final cue")
  harness.model.settle = nil
  awardActive = false
  harness.screen:dispose()
  Assert.equal(harness.lease._releases(), 1, "disposal after the fault releases the lease once")
  Assert.equal(harness.profile.coins, 101, "disposal grants none of the remaining award")
  step(harness, {})
  Assert.equal(harness.profile.coins, 101, "ticks after disposal replay no part of the faulted award")
end

-- Printer eligibility is A/B/new-touch only: X, directions, and extra
-- buttons never ack a waiting break (the arrow survives), while the
-- same fresh edges still snap any-key waits. B acks exactly like A
-- (and touch acks the prompt break). A page break then scrolls
-- before the next page reveals a single glyph; a prompt break clears
-- immediately.
function T.tests.printer_eligibility_and_page_scroll_follow_the_source()
  local harness = openHarness({ coins = 100, options = { textSpeed = "fastest", textFrame = 0 } })
  attach(harness)
  enterMainMenu(harness, "eligibility menu entry")
  navigatePress(harness, "down")
  confirmPress(harness)
  waitMenu(harness, { 21, 22, 23, 24 }, "eligibility reaches Game Info")
  confirmPress(harness)
  waitMessage(harness, 25, "eligibility tutorial message prints")
  waitFor(harness, function(view)
    return view.printerWaiting == true and view.printerPage == 0
  end, 4000, "the first tutorial page waits at its page break")

  -- Ineligible fresh edges keep the wait (and arrow) alive.
  xPress(harness)
  Assert.isTrue(harness:view().printerWaiting == true, "X never acknowledges the printer")
  send(harness, { { type = "button", button = "l" } })
  Assert.isTrue(harness:view().printerWaiting == true, "a fresh shoulder never acknowledges the printer")
  send(harness, { { type = "button", button = "y" } })
  Assert.isTrue(harness:view().printerWaiting == true, "Y never acknowledges the printer")
  navigatePress(harness, "down")
  Assert.isTrue(harness:view().printerWaiting == true, "a fresh direction never acknowledges the printer")
  Assert.equal(harness:view().printerPage, 0, "ineligible edges never advance the page")

  -- B acks the page break exactly like A (one SELECT continuation
  -- cue) into the scroll state: the acknowledgment tick displays
  -- the outgoing window unmoved, then four pixels travel per tick
  -- with no glyph revealed and no second continuation consumed.
  local ackMark = cueMark(harness)
  cancelPress(harness)
  local scrolling = harness:view()
  Assert.isFalse(scrolling.printerWaiting == true, "B acknowledges the waiting page break")
  Assert.equal(cueCount(harness, "SEQ_SE_DP_SELECT", ackMark), 1, "the B acknowledgment plays the continuation cue once")
  Assert.equal(scrolling.printerScrollOffset, 0, "the acknowledgment tick scrolls nothing yet")
  Assert.equal(scrolling.printerRevealed or 0, 0, "no glyph reveals on the acknowledgment tick")
  step(harness, {})
  Assert.equal(harness:view().printerScrollOffset, 4, "the first scroll step travels four pixels")
  confirmPress(harness)
  Assert.equal(harness:view().printerScrollOffset, 8, "a press during the scroll advances only the scroll")
  Assert.equal(harness:view().printerRevealed or 0, 0, "a press during the scroll advances no glyph and skips nothing")
  step(harness, {})
  step(harness, {})
  Assert.equal(harness:view().printerScrollOffset, 16, "the scroll completes one line")
  Assert.isTrue(harness:view().printerScrolling == true, "the completed distance still owns its resume tick")
  Assert.equal(harness:view().printerRevealed or 0, 0, "no glyph reveals on the final scroll step")
  step(harness, {})
  Assert.isNil(harness:view().printerScrollOffset, "the zero-distance tick leaves the scroll state")
  Assert.equal(harness:view().printerRevealed or 0, 0, "the resume tick itself reveals nothing")
  waitFor(harness, function(view)
    return view.printerScrollOffset == nil and (view.printerRevealed or 0) > 0
  end, 400, "the second page reveals only after the scroll settles")
  Assert.equal(harness:view().printerPage, 1, "the scrolled-to page is the tutorial second page")

  -- The next break is a prompt (clear) break: a new touch acks it
  -- and reveals the following page immediately, with no scroll.
  waitFor(harness, function(view)
    return view.printerWaiting == true and view.printerPage == 1
  end, 4000, "the second tutorial page waits at its prompt break")
  local touchAckMark = cueMark(harness)
  touchNative(harness, 128, 96)
  Assert.isFalse(harness:view().printerWaiting == true, "a new touch acknowledges the prompt break")
  Assert.equal(cueCount(harness, "SEQ_SE_DP_SELECT", touchAckMark), 1, "the touch acknowledgment plays the cue")
  Assert.isNil(harness:view().printerScrollOffset, "a prompt break clears without scrolling")
  step(harness, {})
  Assert.isTrue((harness:view().printerRevealed or 0) > 0, "the page after a prompt break reveals at once")
  harness.screen:dispose()
end

-- A nonzero quit payout page waits at its page break: X keeps the
-- break alive (it is not a printer key), B advances it like A.
function T.tests.quit_payout_page_awaits_only_printer_keys()
  local harness = openHarness({ coins = 100, options = { textSpeed = "fastest", textFrame = 0 } })
  attach(harness)
  enterBoard(harness, "quit payout page entry")
  flipByTouch(harness, 2, "quit payout setup flip")
  settleBoard(harness, "quit payout setup settles")
  cancelPress(harness)
  waitMessage(harness, 34, "the nonzero quit message prints")
  waitFor(harness, function(view)
    return view.printerWaiting == true
  end, 4000, "the quit payout page waits at its break")
  xPress(harness)
  Assert.isTrue(harness:view().printerWaiting == true, "X keeps the quit payout break waiting")
  local quitAckMark = cueMark(harness)
  cancelPress(harness)
  Assert.isFalse(harness:view().printerWaiting == true, "B advances the quit payout break")
  Assert.equal(cueCount(harness, "SEQ_SE_DP_SELECT", quitAckMark), 1, "the B acknowledgment plays the continuation cue once")
  harness.screen:dispose()
end

-- Held touch speeds printing on its own (the source enables touch
-- print speed-up for this game), one glyph per tick at slow speed.
function T.tests.held_touch_speeds_slow_printing()
  local harness = openHarness({
    coins = 100,
    options = { textSpeed = "slow", textFrame = 0 },
  })
  attach(harness)
  advanceUntil(harness, function(view)
    return view.messageId == 15
  end, 400, "the slow main menu message starts for held touch")
  step(harness, {})
  local revealed = harness:view().printerRevealed or 0
  for _ = 1, 3 do
    send(harness, { { type = "held", touch = true, directions = {} } })
  end
  local held = harness:view().printerRevealed or 0
  Assert.isTrue(held >= revealed + 3, "held touch prints one glyph per tick without any latch")
  harness.screen:dispose()
end

-- Same-tick board arbitration follows the source handler order: a
-- grid touch hit or a direction with a neighbor consumes the tick
-- (A never flips the destination or the old focus). Touch play
-- carries no mode-switch lag: the first fresh direction and the
-- first A after a touch flip act immediately.
function T.tests.board_same_tick_priority_never_activates_twice()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "same-tick board entry")
  navigatePress(harness, "down")
  Assert.equal(focusOf(harness:view()), 5, "setup focuses card 5")
  sendDirectionChord(harness, { "down" }, { confirm = true })
  Assert.equal(focusOf(harness:view()), 10, "direction plus A in one snapshot moves the cursor only")
  Assert.isNil(cardOf(harness:view(), 10).face, "the destination card is not flipped by the same-tick A")
  Assert.isTrue(boardReady(harness:view()), "the board stays in play after the ignored A")

  -- Touch plus A in one batch: the touch hitbox wins and flips its
  -- own card (11); the A never flips the previously focused card (10).
  local cx, cy = cardCenter(11)
  local hostX, hostY = hostPoint(harness, cx, cy)
  send(harness, {
    { type = "confirm" },
    { type = "pointer_down", x = hostX, y = hostY, pointerId = 7 },
  })
  settleBoard(harness, "the touched card settles after touch plus A")
  Assert.equal(cardOf(harness:view(), 11).face, 1, "the touched card flips")
  Assert.isNil(cardOf(harness:view(), 10).face, "the previously focused card is not flipped by the same-tick A")

  -- No touch-to-button lag: the first fresh direction after the
  -- touch flip moves the cursor at once, and the first A starts
  -- the flip of the newly focused card (12) on that single press.
  navigatePress(harness, "right")
  Assert.equal(focusOf(harness:view()), 12, "the first fresh direction after touch play moves at once")
  confirmPress(harness)
  step(harness, {})
  step(harness, {})
  Assert.isTrue(
    flipStageOf(harness:view(), 12) ~= nil or cardOf(harness:view(), 12).face ~= nil,
    "the first A after touch play flips its card"
  )
  harness.screen:dispose()
end

-- Board chords in the source handler order (grid handler, then the
-- outer X/B tests, then the memo flag hitboxes): an inert shoulder
-- never swallows a confirm; A on a covered card beats same-tick B
-- and X (neither quit nor memo play opens); a touch in a gap
-- between cards hits no grid hitbox, so a same-tick A still flips;
-- and in touch memo play B/X beat a memo flag touch, which toggles
-- nothing. The scripted board's cards 10 and 11 are safe flips;
-- card 12 is a Voltorb, so its chord proves the flip starts and
-- the loss then deals a fresh round at card 0.
function T.tests.board_chords_follow_the_source_handler_order()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "same-tick chord board entry")
  navigatePress(harness, "down")
  navigatePress(harness, "down")
  Assert.equal(focusOf(harness:view()), 10, "setup focuses covered card 10")

  -- An inert shoulder in the same batch never retires a confirm.
  send(harness, { { type = "button", button = "l" }, { type = "confirm" } })
  step(harness, {})
  step(harness, {})
  Assert.isTrue(
    flipStageOf(harness:view(), 10) ~= nil or cardOf(harness:view(), 10).face ~= nil,
    "shoulder plus confirm flips the focused card"
  )
  settleBoard(harness, "card 10 settles after the shoulder chord")
  Assert.isTrue(cardOf(harness:view(), 10).face ~= nil, "the shoulder chord flip lands on card 10")

  -- A plus B on covered card 11: the grid selection wins, the quit
  -- prompt never opens.
  navigatePress(harness, "right")
  Assert.equal(focusOf(harness:view()), 11, "setup focuses covered card 11 for the A plus B chord")
  send(harness, { { type = "confirm" }, { type = "cancel" } })
  step(harness, {})
  step(harness, {})
  Assert.isTrue(
    flipStageOf(harness:view(), 11) ~= nil or cardOf(harness:view(), 11).face ~= nil,
    "A plus B flips the selected card instead of opening quit"
  )
  Assert.isFalse(harness:view().promptPending == true, "A plus B never opens the quit prompt")
  settleBoard(harness, "card 11 settles after the A plus B chord")
  Assert.equal(cardOf(harness:view(), 11).face, 1, "the A plus B flip lands on card 11")

  -- A plus X on covered card 12: the grid selection wins, memo
  -- play never opens. Card 12 is a Voltorb, so the started flip
  -- ends the round and a fresh board deals at card 0.
  navigatePress(harness, "right")
  Assert.equal(focusOf(harness:view()), 12, "setup focuses covered card 12 for the A plus X chord")
  send(harness, { { type = "confirm" }, { type = "button", button = "x" } })
  step(harness, {})
  step(harness, {})
  Assert.isTrue(
    flipStageOf(harness:view(), 12) ~= nil or cardOf(harness:view(), 12).face ~= nil,
    "A plus X flips the selected card instead of opening memo play"
  )
  Assert.isFalse(memoOpenOf(harness:view()) == true, "A plus X never opens the memo panel")
  settleBoard(harness, "the Voltorb flip ends the round and a fresh board settles")
  Assert.equal(focusOf(harness:view()), 0, "the fresh round starts focused on card 0")

  -- A touch-down in a gap between hitboxes hits nothing, so the
  -- same-tick A still flips the focused card (10 in the new round).
  navigatePress(harness, "down")
  navigatePress(harness, "down")
  Assert.equal(focusOf(harness:view()), 10, "setup focuses covered card 10 for the gap-touch chord")
  local gapX, gapY = hostPoint(harness, 36, 116)
  send(harness, {
    { type = "confirm" },
    { type = "pointer_down", x = gapX, y = gapY, pointerId = 7 },
  })
  step(harness, {})
  step(harness, {})
  Assert.isTrue(
    flipStageOf(harness:view(), 10) ~= nil or cardOf(harness:view(), 10).face ~= nil,
    "A after a gap touch flips the focused card"
  )
  settleBoard(harness, "card 10 settles after the gap-touch chord")
  Assert.isTrue(cardOf(harness:view(), 10).face ~= nil, "the gap-touch A flip lands on card 10")
  navigatePress(harness, "right")
  Assert.equal(focusOf(harness:view()), 11, "setup focuses covered card 11 for the flag chords")

  -- Memo flag touches read after the outer X/B tests in touch memo
  -- play: B closes the panel, X closes it too, and neither toggles
  -- the touched flag.
  touchNative(harness, 224, 40)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == true
  end, 120, "touch memo play opens for the flag chords")
  Assert.isFalse(memoFocusedOf(harness:view()), "the touch route opens touch memo play, not the selector")
  local flagX, flagY = hostPoint(harness, 212, 92)
  send(harness, {
    { type = "pointer_down", x = flagX, y = flagY, pointerId = 7 },
    { type = "cancel" },
  })
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == false
  end, 120, "B beats the memo flag touch and closes the panel")
  Assert.isFalse(memoFlagsOf(cardOf(harness:view(), 11)).voltorb, "B plus a flag touch toggles no flag")
  touchNative(harness, 224, 40)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == true
  end, 120, "touch memo play reopens for the flag plus X chord")
  send(harness, {
    { type = "pointer_down", x = flagX, y = flagY, pointerId = 7 },
    { type = "button", button = "x" },
  })
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == false
  end, 120, "X beats the memo flag touch and closes the panel")
  Assert.isFalse(memoFlagsOf(cardOf(harness:view(), 11)).voltorb, "X plus a flag touch toggles no flag")

  -- In the memo selector, direction and a valid memo touch are
  -- independent decisions in one sampled tick: the pad moves first,
  -- then the touch toggles its flag and lands the selector on it.
  xPress(harness)
  Assert.isTrue(memoFocusedOf(harness:view()), "setup opens the flag selector")
  Assert.equal(memoSelectorOf(harness:view()), 0, "setup starts the selector on the voltorb flag")
  local oneX, oneY = hostPoint(harness, 236, 92)
  send(harness, {
    { type = "navigate", direction = "down" },
    { type = "pointer_down", x = oneX, y = oneY, pointerId = 7 },
  })
  Assert.isTrue(memoFlagsOf(cardOf(harness:view(), 11)).one, "the same-tick flag touch toggles its flag")
  Assert.equal(memoSelectorOf(harness:view()), 1, "the same-tick touch lands the selector on its flag")
  Assert.isTrue(memoFocusedOf(harness:view()), "direction plus touch stays in the selector")
  harness.screen:dispose()
end

-- Snapping the potential-payout count is latched inside counting:
-- the snap tick sets the display only, the completion tick after it
-- plays the final cue exactly once, and only then does a fresh press
-- acknowledge. A second snap press in between is consumed as a snap.
function T.tests.counting_snap_latches_and_the_final_cue_waits()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "count snap entry")
  flipByTouch(harness, 7, "count snap first flip")
  touchCard(harness, 2)
  advanceUntil(harness, function(view)
    local shown = payoutDisplayOf(view)
    return shown ~= nil and shown > 2 and shown < 6
  end, 400, "the second flip counts toward its target")
  local cueAtSnap = cueMark(harness)
  xPress(harness)
  Assert.equal(payoutDisplayOf(harness:view()), 6, "the snap sets the display to the payout target")
  Assert.isFalse(boardReady(harness:view()), "the snap edge itself never acknowledges the result")
  -- A second fresh edge while still counting is another snap, not
  -- the acknowledgment.
  xPress(harness)
  Assert.equal(payoutDisplayOf(harness:view()), 6, "a consecutive snap keeps the target display")
  Assert.isFalse(boardReady(harness:view()), "a consecutive snap still waits inside counting")
  local cuesBeforeFinal = cueCount(harness, "SEQ_SE_GS_OKOZUKAI", cueAtSnap)
  step(harness, {})
  Assert.equal(
    cueCount(harness, "SEQ_SE_GS_OKOZUKAI", cueAtSnap),
    cuesBeforeFinal + 1,
    "the idle completion tick plays the final count cue exactly once"
  )
  step(harness, {})
  Assert.equal(
    cueCount(harness, "SEQ_SE_GS_OKOZUKAI", cueAtSnap),
    cuesBeforeFinal + 1,
    "no second final cue follows the completion tick"
  )
  confirmPress(harness)
  settleBoard(harness, "the distinct press after completion acknowledges the count")
  Assert.equal(harness.profile.coins, 100, "the display-only snap credits no wallet coins")
  harness.screen:dispose()
end

-- The suspense setup wait gates every flip, decided suspense or not:
-- while a fanfare plays, a plain flip never starts.
function T.tests.suspense_setup_waits_out_a_fanfare_for_every_flip()
  local opts = { coins = 100, blockFanfareUntil = 1000000000 }
  local harness = openHarness(opts)
  attach(harness)
  enterBoard(harness, "suspense wait entry")
  touchCard(harness, 2)
  for _ = 1, 24 do
    step(harness, {})
  end
  Assert.isNil(cardOf(harness:view(), 2).face, "no flip begins while the setup fanfare gate holds")
  opts.blockFanfareUntil = harness.tick
  settleBoard(harness, "the flip proceeds once the fanfare ends")
  Assert.equal(cardOf(harness:view(), 2).face, 3, "the held flip shows its face after the gate releases")
  harness.screen:dispose()
end

-- A ready bundle without the mandatory continuation cursor fails at
-- commit, before any interaction, and releases its lease.
function T.tests.ready_bundle_without_the_continuation_cursor_never_commits()
  local harness = openHarness({ coins = 100, omitCursor = true })
  attach(harness)
  local ok, err = pcall(function()
    for _ = 1, 10 do
      step(harness, {})
    end
  end)
  Assert.isFalse(ok, "a cursor-less ready bundle fails instead of publishing")
  Assert.isTrue(
    tostring(err):find("continuationCursor", 1, true) ~= nil,
    "the failure names the missing continuation cursor: " .. tostring(err)
  )
  Assert.equal(harness.lease._releases(), 1, "the failed commit releases the lease exactly once")
  harness.screen:dispose()
end

-- Board direction chords fall through in the source handler: the
-- grid move applies first, then X, B, and memo flag touches still
-- read in the same tick (only A is preempted by a direction move).
function T.tests.board_direction_chord_opens_the_selector_on_the_moved_card()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "direction plus X chord entry")
  send(harness, { { type = "navigate", direction = "right" }, { type = "button", button = "x" } })
  Assert.isTrue(memoFocusedOf(harness:view()), "direction plus X still opens the flag selector")
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == true
  end, 120, "the selector panel opens after the chord")
  confirmPress(harness)
  Assert.isTrue(
    memoFlagsOf(cardOf(harness:view(), 1)).voltorb,
    "the selector toggles on the post-move card 1, not the pre-move card 0"
  )
  Assert.isFalse(memoFlagsOf(cardOf(harness:view(), 0)).voltorb, "the pre-move card keeps no memo mark")
  harness.screen:dispose()
end

function T.tests.board_direction_chord_opens_the_quit_confirmation()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "direction plus B chord entry")
  send(harness, { { type = "navigate", direction = "right" }, { type = "cancel" } })
  waitMessage(harness, 37, "direction plus B still opens the empty-payout quit confirmation")
  harness.screen:dispose()
end

function T.tests.board_direction_chord_toggles_the_flag_on_the_moved_card()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "direction plus flag chord entry")
  touchNative(harness, 224, 40)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == true
  end, 120, "touch memo play opens for the direction flag chord")
  local flagX, flagY = hostPoint(harness, 212, 92)
  send(harness, {
    { type = "navigate", direction = "down" },
    { type = "pointer_down", x = flagX, y = flagY, pointerId = 7 },
  })
  Assert.isTrue(
    memoFlagsOf(cardOf(harness:view(), 5)).voltorb,
    "the flag touch toggles on the post-move card 5"
  )
  Assert.isFalse(memoFlagsOf(cardOf(harness:view(), 0)).voltorb, "the pre-move card keeps no memo mark")
  harness.screen:dispose()
end

-- A touch on an already flipped card still moves the grid cursor
-- there (the source plays only the error cue for the flip itself):
-- later memo work must name the touched card, not the stale one.
function T.tests.touch_on_a_flipped_card_moves_the_cursor()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "flipped touch entry")
  flipByTouch(harness, 2, "card 2 flips by touch")
  navigatePress(harness, "right")
  Assert.equal(focusOf(harness:view()), 3, "setup moves the cursor off the flipped card")
  touchCard(harness, 2)
  Assert.equal(focusOf(harness:view()), 2, "touching the flipped card moves the cursor onto it")
  harness.screen:dispose()
end

-- Touching Quit moves the grid focus onto the quit plate, and
-- answering No to the confirmation leaves it there: the source
-- performs no cursor reset on the NO branch.
function T.tests.touch_quit_keeps_focus_on_the_quit_plate_after_no()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "touch quit focus entry")
  touchNative(harness, 224, 176)
  waitMessage(harness, 37, "touching Quit opens the empty-payout confirmation")
  waitPrompt(harness, "the quit prompt opens after its message")
  cancelPress(harness)
  waitFor(harness, function(view)
    return view.boardActive == true
  end, 300, "answering No restores board play")
  Assert.equal(focusOf(harness:view()), "quit", "the cursor stays on the quit plate after No")
  harness.screen:dispose()
end

-- Touch memo side presses never move the grid cursor: opening or
-- closing by touch preserves a side focus, while X from a side
-- focus resets the grid cursor to the first card as the source
-- no-memo handler does.
function T.tests.touch_memo_side_preserves_side_focus_and_x_resets_it()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "side focus memo entry")
  navigatePress(harness, "down")
  navigatePress(harness, "down")
  navigatePress(harness, "down")
  navigatePress(harness, "left")
  Assert.equal(focusOf(harness:view()), "quit", "setup focuses the quit plate")
  touchNative(harness, 224, 40)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == true
  end, 120, "touching the memo plate opens touch memo play")
  Assert.equal(focusOf(harness:view()), "quit", "touch memo open preserves the side focus")
  xPress(harness)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == false
  end, 120, "X closes touch memo play")
  Assert.equal(focusOf(harness:view()), 0, "X from a side focus resets the grid cursor to card 0")
  harness.screen:dispose()
end

-- selectedRow is key-move memory only: touch selection and side
-- excursions never rewrite it, and it survives the round change.
-- Key-navigating row 0, touching card 20, stepping out to Quit and
-- back must land on card 0; after a lost round the remembered row
-- is still the last key-navigated one.
function T.tests.selected_row_is_key_move_memory_across_touch_and_rounds()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "selected row entry")
  touchNative(harness, 224, 40)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == true
  end, 120, "touch memo play opens for the touch select")
  touchCard(harness, 20)
  Assert.equal(focusOf(harness:view()), 20, "touch selects card 20 in memo play")
  touchNative(harness, 224, 40)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == false
  end, 120, "touching the memo plate closes memo play")
  navigatePress(harness, "left")
  Assert.equal(focusOf(harness:view()), "quit", "left from card 20 reaches the quit plate")
  navigatePress(harness, "right")
  Assert.equal(focusOf(harness:view()), 0, "right from Quit returns to the key-navigated row 0, not the touch row")
  -- Lose the round on card 12 from row 2, then prove the row memory
  -- survives into the next round.
  navigatePress(harness, "down")
  navigatePress(harness, "down")
  navigatePress(harness, "right")
  navigatePress(harness, "right")
  Assert.equal(focusOf(harness:view()), 12, "setup focuses the Voltorb card")
  confirmPress(harness)
  revealAndClear(harness, "the lost round reveals and clears")
  enterBoard(harness, "the next round opens")
  navigatePress(harness, "left")
  navigatePress(harness, "right")
  Assert.equal(focusOf(harness:view()), 10, "the remembered row 2 survives the round change")
  harness.screen:dispose()
end

-- The memo selector's effective state latches at the source setup
-- and tidy boundaries: BG0 dims only once the panel setup runs (not
-- during the icon press), stays dimmed with the selector cursor
-- parked on the exit while the exit feedback animates, and input
-- during that tidy is dropped.
function T.tests.selector_dim_and_exit_tidy_follow_the_source_boundaries()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "selector latch entry")
  xPress(harness)
  Assert.equal(harness:view().dimBG0, 0, "the board is not dimmed during the memo icon press")
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == true
  end, 120, "the memo panel opens")
  advanceUntil(harness, function(view)
    return view.dimBG0 == -6
  end, 120, "BG0 dims once the selector setup runs")
  cancelPress(harness)
  Assert.isFalse(memoFocusedOf(harness:view()), "B leaves selector play")
  Assert.equal(harness:view().dimBG0, -6, "BG0 stays dimmed while the exit feedback runs")
  local memoCursor = harness:view().sprites ~= nil and harness:view().sprites.memoCursor or nil
  Assert.isTrue(type(memoCursor) == "table", "the memo cursor stays drawn during the exit tidy")
  Assert.equal(memoCursor.x, 224, "the memo cursor parks on the exit plate during the tidy")
  Assert.equal(memoCursor.y, 128, "the memo cursor parks on the exit plate row during the tidy")
  xPress(harness)
  for _ = 1, 12 do
    step(harness, {})
  end
  Assert.isTrue(memoOpenOf(harness:view()) == true, "input during the exit tidy is dropped, never closing the panel")
  Assert.equal(harness:view().dimBG0, 0, "BG0 undims once the exit tidy completes")
  harness.screen:dispose()
end

-- A touch card press in touch memo play plays the case-1 select cue
-- in addition to any focus-change cue.
function T.tests.touch_card_in_touch_memo_plays_the_select_cue()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "touch memo select cue entry")
  touchNative(harness, 224, 40)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == true
  end, 120, "touch memo play opens")
  local mark = cueMark(harness)
  touchCard(harness, 7)
  Assert.equal(
    cueCount(harness, "SEQ_SE_DP_SELECT", mark),
    2,
    "a focus-changing touch card press plays the focus cue and the case-1 select cue"
  )
  local markAgain = cueMark(harness)
  touchCard(harness, 7)
  Assert.equal(
    cueCount(harness, "SEQ_SE_DP_SELECT", markAgain),
    1,
    "a same-card touch press plays only the case-1 select cue"
  )
  harness.screen:dispose()
end

-- The list press feedback blinks selected, selected, unselected,
-- unselected from the press tick (the source timer returns the
-- selection only when it reaches zero, eight ticks later).
function T.tests.list_press_feedback_blinks_from_the_press_tick()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterMainMenu(harness, "list feedback entry")
  confirmPress(harness)
  local function feedbackSelected()
    local feedback = harness:view().listFeedback
    if type(feedback) ~= "table" then
      return nil
    end
    return feedback.selected
  end
  Assert.equal(feedbackSelected(), true, "the pressed row paints selected on the press tick")
  local expected = { true, true, false, false, true, true, false, false }
  for tick, selected in ipairs(expected) do
    step(harness, {})
    Assert.equal(feedbackSelected(), selected, "feedback tick " .. tick .. " paints the source timer phase")
  end
  step(harness, {})
  Assert.isNil(feedbackSelected(), "the choice commits when the feedback timer reaches zero")
  Assert.equal(focusOf(harness:view()), 0, "the committed Play choice opens the board")
  harness.screen:dispose()
end

-- Selector and board cursor clocks never restart on movement: the
-- memo cursor free-runs across flag moves, and each flag face runs
-- its own clock from its on/off sequence change.
function T.tests.sprite_clocks_do_not_restart_on_movement()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "sprite clock entry")
  xPress(harness)
  advanceUntil(harness, function(view)
    return memoOpenOf(view) == true
  end, 120, "the selector panel opens")
  for _ = 1, 10 do
    step(harness, {})
  end
  local function memoCursorTicks()
    local sprites = harness:view().sprites
    local cursor = type(sprites) == "table" and sprites.memoCursor or nil
    return type(cursor) == "table" and cursor.ticks or nil
  end
  local before = memoCursorTicks()
  Assert.isTrue(type(before) == "number" and before >= 8, "the selector cursor clock has been running")
  navigatePress(harness, "right")
  local after = memoCursorTicks()
  Assert.isTrue(type(after) == "number" and after > before, "moving the selector does not restart its clock")
  local flags = harness:view().sprites.flags
  Assert.isTrue(type(flags) == "table" and #flags == 4, "the memo panel paints four flag faces")
  confirmPress(harness)
  local toggled = harness:view().sprites.flags
  Assert.isTrue(
    toggled[2].ticks < toggled[1].ticks,
    "the toggled flag face restarts its own clock while untouched faces keep theirs"
  )
  harness.screen:dispose()
end

-- The flip effect sprite persists after its flip: through the
-- terminal reveal and clear the source never clears its draw flag.
function T.tests.flip_effect_sprite_persists_through_the_reveal()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "flip effect persistence entry")
  navigatePress(harness, "down")
  navigatePress(harness, "down")
  navigatePress(harness, "right")
  navigatePress(harness, "right")
  confirmPress(harness)
  advanceUntil(harness, function(view)
    return allFacesShown(view) == true
  end, 3000, "the lost round reveals every face")
  local sprites = harness:view().sprites
  Assert.isTrue(
    type(sprites) == "table" and type(sprites.flipEffect) == "table",
    "the flip effect sprite stays drawn through the reveal"
  )
  harness.screen:dispose()
end

-- The standing message survives the exit latch: the source clears
-- nothing until the overlay is freed after the six-tick fade.
function T.tests.exit_message_survives_the_exit_fade()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterMainMenu(harness, "exit message entry")
  cancelPress(harness)
  step(harness, {})
  step(harness, {})
  Assert.equal(currentMessageId(harness:view()), 15, "the menu message stays printed through the exit fade")
  harness.screen:dispose()
end

-- Disposing mid-award finishes the payout instead of stranding the
-- stepped remainder: cancellation reads like the source press-skip,
-- which bulk-finishes the award before anything else happens.
function T.tests.dispose_mid_award_finishes_the_payout()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterBoard(harness, "mid-award dispose entry")
  flipByTouch(harness, 2, "card 2 earns its face")
  cancelPress(harness)
  waitMessage(harness, 34, "the quit confirmation carries the earned payout")
  waitPrompt(harness, "the quit prompt opens after its message")
  confirmPress(harness)
  advanceUntil(harness, function()
    return harness.profile.coins > 100
  end, 200, "the award starts paying into the live wallet")
  Assert.isTrue(harness.profile.coins < 103, "the award is still paying when disposal lands")
  harness.screen:dispose()
  Assert.equal(harness.profile.coins, 103, "disposal finishes the in-flight award exactly once")
  Assert.equal(harness.lease._releases(), 1, "the lease still releases exactly once")
end

-- The manifest contract is closed: a known version id, canonical
-- per-role paths, integer origins, and no unknown top-level roles.
-- A same-size role swap (board/coins screens) must fail validation
-- instead of silently mis-rendering.
function T.tests.manifest_validation_is_closed()
  local VoltorbFlipCache = require("libs.assets.src.VoltorbFlipCache")
  local dir = VoltorbFlipCache.assetDir()
  local manifest = syntheticManifest()
  manifest.versionId = "heartgold"
  for messageId = 0, 43 do
    local tokens = manifest.messages[messageId]
    if type(tokens) ~= "table" then
      tokens = {}
      manifest.messages[messageId] = tokens
    end
    if type(tokens[#tokens]) ~= "table" or tokens[#tokens].kind ~= "eos" then
      tokens[#tokens + 1] = { kind = "eos" }
    end
  end
  local function setPath(record, stem)
    record.path = dir .. "/" .. stem .. ".g4im"
  end
  for role, record in pairs(manifest.screens) do
    setPath(record, "screen-" .. role)
  end
  setPath(manifest.cards.shared.back, "card-back")
  setPath(manifest.cards.shared.edge, "card-edge")
  setPath(manifest.cards.shared.backAngle, "card-back-angle")
  for face = 0, 3 do
    setPath(manifest.cards.faces[face].angle, "card-face-" .. face .. "-angle")
    setPath(manifest.cards.faces[face].front, "card-face-" .. face .. "-front")
  end
  for flag, record in pairs(manifest.memo) do
    setPath(record, "memo-" .. flag)
  end
  for digit = 0, 9 do
    setPath(manifest.hint.pointsDigits[digit], "hint-points-" .. digit)
  end
  for digit = 0, 5 do
    setPath(manifest.hint.voltorbDigits[digit], "hint-voltorb-" .. digit)
  end
  for tileId, record in pairs(manifest.list.tiles) do
    setPath(record, "list-tile-" .. tileId)
  end
  for digit = 0, 9 do
    setPath(manifest.coinDigits[digit], "coin-digit-" .. digit)
  end
  local ok, reason = VoltorbFlipCache.validateManifest(manifest)
  Assert.isTrue(ok, "the canonical manifest validates: " .. tostring(reason))
  manifest.versionId = nil
  Assert.isFalse(VoltorbFlipCache.validateManifest(manifest), "a manifest without a version id is refused")
  manifest.versionId = "emerald"
  Assert.isFalse(VoltorbFlipCache.validateManifest(manifest), "an unknown version id is refused")
  manifest.versionId = "soulsilver"
  Assert.isTrue(VoltorbFlipCache.validateManifest(manifest), "the other edition validates")
  local boardPath = manifest.screens.board.path
  manifest.screens.board.path = manifest.screens.coins.path
  manifest.screens.coins.path = boardPath
  Assert.isFalse(VoltorbFlipCache.validateManifest(manifest), "swapped same-size screen paths are refused")
  manifest.screens.coins.path = manifest.screens.board.path
  manifest.screens.board.path = boardPath
  manifest.screens.board.origin.x = 0.5
  Assert.isFalse(VoltorbFlipCache.validateManifest(manifest), "a fractional origin is refused")
  manifest.screens.board.origin.x = 0
  manifest.bogusRole = {}
  Assert.isFalse(VoltorbFlipCache.validateManifest(manifest), "an unknown top-level role is refused")
  manifest.bogusRole = nil
  Assert.isTrue(VoltorbFlipCache.validateManifest(manifest), "the restored manifest validates again")
end

-- Disposal attempts every owned cleanup even when the controller
-- faults: the lease still releases exactly once and the failure
-- returns instead of latching a clean close.
function T.tests.dispose_releases_the_lease_even_when_controller_disposal_faults()
  local harness = openHarness({ coins = 100 })
  attach(harness)
  enterMainMenu(harness, "dispose fault menu entry")
  harness.controller.dispose = function()
    error("injected controller disposal failure", 0)
  end
  local failure = harness.screen:dispose()
  Assert.isTrue(
    type(failure) == "string" and failure:find("injected controller disposal failure", 1, true) ~= nil,
    "the disposal failure surfaces instead of a clean release"
  )
  Assert.equal(harness.lease._releases(), 1, "the lease released exactly once despite the fault")
  Assert.isNil(harness.screen:dispose(), "a second disposal is a no-op")
  Assert.equal(harness.lease._releases(), 1, "the lease is not released twice")
end

return T
